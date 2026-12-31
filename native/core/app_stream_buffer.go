package core

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"sync/atomic"
	"time"
)

const (
	nativeStreamReadAheadDepth       = 1
	nativeStreamReadAheadConcurrency = 1
	nativeStreamSegmentLimit         = 32 << 20
	nativeStreamFetchAttempts        = 3
	nativeStreamFetchTimeout         = 20 * time.Second
	nativeStreamPrefetchMaxFetch     = 1500 * time.Millisecond
)

type nativeStreamPrefetch struct {
	ctx    context.Context
	cancel context.CancelFunc
	done   chan struct{}
}

var nativeStreamCacheLimit atomic.Int64

func init() {
	nativeStreamCacheLimit.Store(64 << 20)
}

var nativeStreamAwaitBudget = 300 * time.Millisecond

func (session *nativeStreamSession) recordOrder(playlist string, ids []string) {
	if playlist == "" || len(ids) == 0 {
		return
	}
	session.mu.Lock()
	if session.orders == nil {
		session.orders = make(map[string][]string)
	}
	session.orders[playlist] = ids
	session.mu.Unlock()
}

func (stream *nativeStreamServer) nativeReadAhead(session *nativeStreamSession, id string) {
	if len(session.cencKey) > 0 {
		return
	}
	session.mu.Lock()
	asset, found := session.assets[id]
	order := session.orders[asset.playlist]
	session.mu.Unlock()
	if !found || asset.kind != "segment" || len(order) == 0 {
		return
	}
	index := -1
	for position, candidate := range order {
		if candidate == id {
			index = position
			break
		}
	}
	if index < 0 {
		return
	}
	if fetch, slow := session.segmentFetchStatus(); slow {
		info := nativeStreamDiagnostic{session: session.diagnosticID, asset: "segment", source: session.source}
		stream.nativeLog(info, "prefetch_skip", asset.address, "reason=slow_fetch fetch="+fetch.Round(time.Millisecond).String(), 0, asset.contentType)
		return
	}
	for _, next := range order[index+1 : min(index+1+nativeStreamReadAheadDepth, len(order))] {
		select {
		case session.readahead <- struct{}{}:
		default:
			return
		}
		pending, claimed := stream.nativeClaimPrefetch(session, next)
		if !claimed {
			<-session.readahead
			continue
		}
		session.recordReadAheadRequest()
		go func(assetID string, prefetch *nativeStreamPrefetch) {
			defer func() { <-session.readahead }()
			stream.nativeWarmSegment(session, assetID, prefetch)
		}(next, pending)
	}
}

func (stream *nativeStreamServer) nativeClaimPrefetch(session *nativeStreamSession, id string) (*nativeStreamPrefetch, bool) {
	if session.ctx.Err() != nil {
		return nil, false
	}
	session.mu.Lock()
	defer session.mu.Unlock()
	asset, found := session.assets[id]
	if !found || asset.kind != "segment" || (asset.total > 0 && int64(len(asset.data)) >= asset.total) {
		return nil, false
	}
	if _, busy := session.fetching[id]; busy {
		return nil, false
	}
	ctx, cancel := context.WithTimeout(providerMediaContext(session.ctx, session.credentials), nativeStreamFetchTimeout)
	pending := &nativeStreamPrefetch{ctx: ctx, cancel: cancel, done: make(chan struct{})}
	session.fetching[id] = pending
	return pending, true
}

func (stream *nativeStreamServer) nativeAwaitSegment(session *nativeStreamSession, id string, ctx context.Context, info nativeStreamDiagnostic) {
	session.mu.Lock()
	pending, busy := session.fetching[id]
	session.mu.Unlock()
	if !busy || pending == nil {
		return
	}
	timer := time.NewTimer(nativeStreamAwaitBudget)
	defer timer.Stop()
	select {
	case <-pending.done:
	case <-ctx.Done():
	case <-session.ctx.Done():
	case <-timer.C:
		session.mu.Lock()
		current, still := session.fetching[id]
		session.mu.Unlock()
		if still && current == pending {
			pending.cancel()
			stream.nativeLog(info, "prefetch_timeout", "", "wait="+nativeStreamAwaitBudget.String(), 0, "")
		}
	}
}

func (stream *nativeStreamServer) nativeWarmSegment(session *nativeStreamSession, id string, pending *nativeStreamPrefetch) {
	defer func() {
		pending.cancel()
		session.mu.Lock()
		delete(session.fetching, id)
		close(pending.done)
		session.mu.Unlock()
	}()
	session.mu.Lock()
	asset, found := session.assets[id]
	session.mu.Unlock()
	if !found || asset.kind != "segment" {
		return
	}
	info := nativeStreamDiagnostic{session: session.diagnosticID, asset: asset.kind, source: session.source}
	started := time.Now()
	body, err := stream.nativeFetchSegment(pending.ctx, session, &asset)
	if err != nil || len(body) == 0 {
		if err != nil && !errors.Is(err, context.Canceled) && !errors.Is(err, context.DeadlineExceeded) {
			stream.nativeLog(info, "prefetch_failed", asset.address, "error="+nativeStreamError(err), 0, asset.contentType)
		}
		return
	}
	elapsed := time.Since(started)
	session.recordSegmentFetch(elapsed)
	session.recordReadAheadBytes(int64(len(body)))
	asset.data = body
	asset.total = int64(len(body))
	stream.nativeCacheSegment(session, id, asset)
	stream.nativeLog(info, "prefetch_ready", asset.address, fmt.Sprintf("bytes=%d fetch=%s", len(body), elapsed.Round(time.Millisecond)), 0, asset.contentType)
}

func (session *nativeStreamSession) recordSegmentFetch(elapsed time.Duration) {
	if elapsed <= 0 {
		return
	}
	session.mu.Lock()
	if session.segmentFetch <= 0 {
		session.segmentFetch = elapsed
	} else {
		session.segmentFetch = (session.segmentFetch*7 + elapsed*3) / 10
	}
	session.mu.Unlock()
}

func (session *nativeStreamSession) segmentFetchStatus() (time.Duration, bool) {
	session.mu.Lock()
	defer session.mu.Unlock()
	return session.segmentFetch, session.segmentFetch > nativeStreamPrefetchMaxFetch
}

func (stream *nativeStreamServer) nativeFetchSegment(ctx context.Context, session *nativeStreamSession, asset *nativeStreamAsset) ([]byte, error) {
	var lastErr error
	for attempt := 0; attempt < nativeStreamFetchAttempts; attempt++ {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		request, err := http.NewRequestWithContext(ctx, http.MethodGet, asset.address, nil)
		if err != nil {
			return nil, err
		}
		request.Header.Set("User-Agent", UserAgent)
		request.Header.Set("Referer", session.referer)
		requestStarted := time.Now()
		response, err := stream.nativeRequest(request)
		if err != nil {
			lastErr = err
			continue
		}
		session.recordUpstream(time.Since(requestStarted))
		body, readErr := io.ReadAll(io.LimitReader(response.Body, nativeStreamSegmentLimit+1))
		contentType := response.Header.Get("Content-Type")
		etag, modified := response.Header.Get("ETag"), response.Header.Get("Last-Modified")
		declared, _ := strconv.ParseInt(response.Header.Get("Content-Length"), 10, 64)
		status := response.StatusCode
		address := asset.address
		if response.Request != nil && response.Request.URL != nil {
			address = response.Request.URL.String()
		}
		response.Body.Close()
		switch {
		case readErr != nil:
			lastErr = readErr
		case status != http.StatusOK && status != http.StatusPartialContent:
			lastErr = fmt.Errorf("视频服务器返回 HTTP %d", status)
		case len(body) == 0:
			lastErr = errors.New("视频服务器返回空分片")
		case len(body) > nativeStreamSegmentLimit:
			return nil, errors.New("视频分片过大")
		case declared > 0 && int64(len(body)) != declared:
			lastErr = fmt.Errorf("视频分片不完整 %d/%d", len(body), declared)
		default:
			asset.address = address
			asset.contentType = contentType
			asset.etag, asset.modified = etag, modified
			return body, nil
		}
	}
	return nil, lastErr
}

func (stream *nativeStreamServer) nativeCacheSegment(session *nativeStreamSession, id string, asset nativeStreamAsset) {
	session.mu.Lock()
	session.assets[id] = asset
	session.cachedAt = nativeStreamTouch(session.cachedAt, id)
	session.cached = session.cachedBytesLocked()
	for session.cached > nativeStreamCacheLimit.Load() && len(session.cachedAt) > 1 {
		victim := session.cachedAt[0]
		if victim == id {
			session.cachedAt = append(session.cachedAt[1:], victim)
			continue
		}
		session.cachedAt = session.cachedAt[1:]
		entry, found := session.assets[victim]
		if !found {
			continue
		}
		session.cached -= int64(len(entry.data))
		entry.data, entry.total = nil, 0
		session.assets[victim] = entry
	}
	session.mu.Unlock()
}

func (session *nativeStreamSession) cachedBytesLocked() int64 {
	var total int64
	for _, asset := range session.assets {
		total += int64(len(asset.data))
	}
	return total
}

func nativeStreamTouch(ids []string, id string) []string {
	for position, candidate := range ids {
		if candidate == id {
			return append(append(ids[:position:position], ids[position+1:]...), id)
		}
	}
	return append(ids, id)
}

func (stream *nativeStreamServer) nativeSegmentRequest(request *http.Request) (*http.Response, error) {
	response, err := stream.nativeRequest(request)
	retry := func() (*http.Response, error) {
		if request.Context().Err() != nil || request.Body != nil {
			return response, err
		}
		return stream.nativeRequest(request.Clone(request.Context()))
	}
	if err != nil {
		return retry()
	}
	if response.StatusCode < 500 {
		return response, nil
	}
	response.Body.Close()
	return retry()
}

func (stream *nativeStreamServer) nativeCopySegment(writer io.Writer, body io.Reader, ctx context.Context, session *nativeStreamSession, asset nativeStreamAsset, declared int64, ranged bool) int64 {
	buf := getStreamCopyBuffer()
	defer putStreamCopyBuffer(buf)
	copied, _ := io.CopyBuffer(streamWriterOnly{writer}, streamReaderOnly{body}, buf[:])
	if ranged || declared <= 0 || copied >= declared || ctx.Err() != nil {
		return copied
	}
	for attempt := 0; attempt < 2 && copied < declared; attempt++ {
		request, err := http.NewRequestWithContext(ctx, http.MethodGet, asset.address, nil)
		if err != nil {
			break
		}
		request.Header.Set("User-Agent", UserAgent)
		request.Header.Set("Referer", session.referer)
		request.Header.Set("Range", "bytes="+strconv.FormatInt(copied, 10)+"-")
		response, err := stream.nativeRequest(request)
		if err != nil || response.StatusCode != http.StatusPartialContent {
			if response != nil {
				response.Body.Close()
			}
			break
		}
		chunk, _ := io.CopyN(streamWriterOnly{writer}, response.Body, declared-copied)
		response.Body.Close()
		copied += chunk
	}
	if copied < declared {
		info, _ := ctx.Value(nativeStreamDiagnosticKey{}).(nativeStreamDiagnostic)
		stream.nativeLog(info, "segment_short", asset.address, fmt.Sprintf("copied=%d total=%d", copied, declared), 0, asset.contentType)
	}
	return copied
}
