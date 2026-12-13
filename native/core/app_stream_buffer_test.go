package core

import (
	"bytes"
	"context"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"
)

type streamBrokenReader struct{}

func (streamBrokenReader) Read([]byte) (int, error) { return 0, io.ErrUnexpectedEOF }

func streamTestHLSPlaylist(segments int) string {
	var body strings.Builder
	body.WriteString("#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:4\n")
	for index := 0; index < segments; index++ {
		fmt.Fprintf(&body, "#EXTINF:4.0,\nseg%d.ts\n", index)
	}
	body.WriteString("#EXT-X-ENDLIST\n")
	return body.String()
}

func streamTestWait(timeout time.Duration, check func() bool) bool {
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		if check() {
			return true
		}
		time.Sleep(20 * time.Millisecond)
	}
	return false
}

func TestStreamReadAheadWarmsFollowingSegments(t *testing.T) {
	const segments = 4
	var mu sync.Mutex
	hits := map[string]int{}
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		hits[r.URL.Path]++
		mu.Unlock()
		if strings.HasSuffix(r.URL.Path, ".m3u8") {
			w.Header().Set("Content-Type", "application/vnd.apple.mpegurl")
			_, _ = io.WriteString(w, streamTestHLSPlaylist(segments))
			return
		}
		body := bytes.Repeat([]byte("s"), 256<<10)
		w.Header().Set("Content-Type", "video/mp2t")
		w.Header().Set("Content-Length", strconv.Itoa(len(body)))
		w.Header().Set("ETag", `"`+r.URL.Path+`"`)
		_, _ = w.Write(body)
	}))
	defer upstream.Close()

	engine := &nativeEngine{downloader: &Downloader{client: upstream.Client()}}
	stream, err := engine.streamServer()
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = stream.server.Close() })
	choice := nativePlaybackChoices(ProviderMedia{URL: upstream.URL + "/vod.m3u8"}, 0)
	plan, err := engine.nativeOpenPlayback(context.Background(), choice)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { engine.nativeReleasePlayback(plan.Session) })

	playlist, err := http.Get(plan.URL)
	if err != nil {
		t.Fatal(err)
	}
	raw, _ := io.ReadAll(playlist.Body)
	playlist.Body.Close()
	var entries []string
	for _, line := range strings.Split(string(raw), "\n") {
		if line = strings.TrimSpace(line); line != "" && !strings.HasPrefix(line, "#") {
			entries = append(entries, line)
		}
	}
	if len(entries) != segments {
		t.Fatalf("播放列表条目数 %d，期望 %d", len(entries), segments)
	}

	first, err := http.Get(entries[0])
	if err != nil {
		t.Fatal(err)
	}
	firstBody, _ := io.ReadAll(first.Body)
	first.Body.Close()
	if len(firstBody) != 256<<10 {
		t.Fatalf("首片长度 %d", len(firstBody))
	}

	engine.mu.Lock()
	token := engine.playbacks[plan.Session].streamSession
	engine.mu.Unlock()
	stream.mu.Lock()
	session := stream.sessions[token]
	stream.mu.Unlock()
	cachedSegments := func() int {
		session.mu.Lock()
		defer session.mu.Unlock()
		count := 0
		for _, asset := range session.assets {
			if asset.kind == "segment" && asset.total > 0 && int64(len(asset.data)) == asset.total {
				count++
			}
		}
		return count
	}
	if !streamTestWait(5*time.Second, func() bool { return cachedSegments() >= 2 }) {
		t.Fatalf("预取后缓存分片数 %d，期望至少 2", cachedSegments())
	}
	if cachedSegments() != 2 {
		t.Fatalf("预取窗口缓存了 %d 片，期望只缓存后 2 片", cachedSegments())
	}

	for _, entry := range entries[1:3] {
		response, err := http.Get(entry)
		if err != nil {
			t.Fatal(err)
		}
		body, _ := io.ReadAll(response.Body)
		response.Body.Close()
		if len(body) != 256<<10 {
			t.Fatalf("预取分片长度 %d", len(body))
		}
	}
	mu.Lock()
	segmentHits := hits["/seg1.ts"]
	thirdHits := hits["/seg2.ts"]
	mu.Unlock()
	if segmentHits != 1 || thirdHits != 1 {
		t.Fatalf("命中缓存的分片仍请求了上游 seg1=%d seg2=%d", segmentHits, thirdHits)
	}
}

func TestStreamCacheEvictsOldestSegment(t *testing.T) {
	previous := nativeStreamCacheLimit
	nativeStreamCacheLimit = 3 << 20
	t.Cleanup(func() { nativeStreamCacheLimit = previous })

	stream := &nativeStreamServer{}
	session := &nativeStreamSession{assets: map[string]nativeStreamAsset{}, orders: map[string][]string{}, fetching: map[string]bool{}}
	for _, id := range []string{"a", "b", "c"} {
		data := bytes.Repeat([]byte("c"), 1<<20)
		stream.nativeCacheSegment(session, id, nativeStreamAsset{kind: "segment", address: id, data: data, total: int64(len(data))})
	}
	session.mu.Lock()
	cached := session.cached
	session.mu.Unlock()
	if cached != 3<<20 {
		t.Fatalf("缓存字节 %d，期望 %d", cached, 3<<20)
	}
	data := bytes.Repeat([]byte("d"), 1<<20)
	stream.nativeCacheSegment(session, "d", nativeStreamAsset{kind: "segment", address: "d", data: data, total: int64(len(data))})
	session.mu.Lock()
	oldest, newest, total := session.assets["a"], session.assets["d"], session.cached
	session.mu.Unlock()
	if len(oldest.data) != 0 || oldest.total != 0 {
		t.Fatal("最旧的分片没有被淘汰")
	}
	if len(newest.data) != 1<<20 {
		t.Fatal("刚写入的分片被淘汰了")
	}
	if total > nativeStreamCacheLimit {
		t.Fatalf("淘汰后缓存 %d 仍超过上限 %d", total, nativeStreamCacheLimit)
	}
}

func TestStreamCopySegmentResumesAfterShortBody(t *testing.T) {
	payload := bytes.Repeat([]byte("r"), 4096)
	var mu sync.Mutex
	resumed := 0
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		header := r.Header.Get("Range")
		if header == "" {
			w.Header().Set("Content-Type", "video/mp2t")
			w.Header().Set("Content-Length", strconv.Itoa(len(payload)))
			_, _ = w.Write(payload[:len(payload)/2])
			return
		}
		mu.Lock()
		resumed++
		mu.Unlock()
		start, _ := strconv.Atoi(strings.TrimSuffix(strings.TrimPrefix(header, "bytes="), "-"))
		rest := payload[start:]
		w.Header().Set("Content-Type", "video/mp2t")
		w.Header().Set("Content-Range", fmt.Sprintf("bytes %d-%d/%d", start, len(payload)-1, len(payload)))
		w.Header().Set("Content-Length", strconv.Itoa(len(rest)))
		w.WriteHeader(http.StatusPartialContent)
		_, _ = w.Write(rest)
	}))
	defer upstream.Close()

	stream := &nativeStreamServer{downloader: &Downloader{client: upstream.Client()}}
	session := &nativeStreamSession{assets: map[string]nativeStreamAsset{}, orders: map[string][]string{}, fetching: map[string]bool{}}
	asset := nativeStreamAsset{kind: "segment", address: upstream.URL + "/seg.ts", contentType: "video/mp2t"}
	body := io.MultiReader(bytes.NewReader(payload[:len(payload)/2]), streamBrokenReader{})
	var output bytes.Buffer
	stream.nativeCopySegment(&output, body, context.Background(), session, asset, int64(len(payload)), false)

	mu.Lock()
	attempts := resumed
	mu.Unlock()
	if attempts != 1 {
		t.Fatalf("断流后续传请求 %d 次，期望 1 次", attempts)
	}
	if !bytes.Equal(output.Bytes(), payload) {
		t.Fatalf("续传后内容长度 %d，期望 %d", output.Len(), len(payload))
	}
}
