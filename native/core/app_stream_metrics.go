package core

import (
	"fmt"
	"time"
)

type nativeStreamMetrics struct {
	segmentRequests   int64
	cacheHits         int64
	readAheadRequests int64
	readAheadBytes    int64
	preloadRequests   int64
	preloadBytes      int64
	upstreamRequests  int64
	upstreamTTFBTotal int64
	upstreamTTFBMax   int64
}

func (session *nativeStreamSession) recordStreamMetric(update func(*nativeStreamMetrics)) {
	session.mu.Lock()
	update(&session.metrics)
	session.mu.Unlock()
}

func (session *nativeStreamSession) recordSegmentRequest() {
	session.recordStreamMetric(func(metrics *nativeStreamMetrics) {
		metrics.segmentRequests++
	})
}

func (session *nativeStreamSession) recordSegmentHit(cached bool) {
	session.recordStreamMetric(func(metrics *nativeStreamMetrics) {
		if cached {
			metrics.cacheHits++
		}
	})
}

func (session *nativeStreamSession) recordReadAheadRequest() {
	session.recordStreamMetric(func(metrics *nativeStreamMetrics) {
		metrics.readAheadRequests++
	})
}

func (session *nativeStreamSession) recordReadAheadBytes(bytes int64) {
	session.recordStreamMetric(func(metrics *nativeStreamMetrics) {
		metrics.readAheadBytes += bytes
	})
}

func (session *nativeStreamSession) recordPreloadRequest() {
	session.recordStreamMetric(func(metrics *nativeStreamMetrics) {
		metrics.preloadRequests++
	})
}

func (session *nativeStreamSession) recordPreloadBytes(bytes int64) {
	session.recordStreamMetric(func(metrics *nativeStreamMetrics) {
		metrics.preloadBytes += bytes
	})
}

func (session *nativeStreamSession) recordUpstream(ttfb time.Duration) {
	milliseconds := ttfb.Milliseconds()
	session.recordStreamMetric(func(metrics *nativeStreamMetrics) {
		metrics.upstreamRequests++
		metrics.upstreamTTFBTotal += milliseconds
		if milliseconds > metrics.upstreamTTFBMax {
			metrics.upstreamTTFBMax = milliseconds
		}
	})
}

func (stream *nativeStreamServer) recordStreamSummary(session *nativeStreamSession, reason string) {
	if session == nil {
		return
	}
	session.mu.Lock()
	if session.metricsSummarized {
		session.mu.Unlock()
		return
	}
	session.metricsSummarized = true
	metrics := session.metrics
	session.mu.Unlock()
	avgTTFB := int64(0)
	if metrics.upstreamRequests > 0 {
		avgTTFB = metrics.upstreamTTFBTotal / metrics.upstreamRequests
	}
	cacheMisses := metrics.segmentRequests - metrics.cacheHits
	if cacheMisses < 0 {
		cacheMisses = 0
	}
	recordPlaybackPerf(stream.downloader, session.source, fmt.Sprintf(
		"phase=stream_summary reason=%s segment_requests=%d cache_hits=%d cache_misses=%d readahead_req=%d readahead_bytes=%d preload_req=%d preload_bytes=%d upstream_req=%d upstream_ttfb_ms=%d upstream_ttfb_max_ms=%d",
		reason, metrics.segmentRequests, metrics.cacheHits, cacheMisses,
		metrics.readAheadRequests, metrics.readAheadBytes, metrics.preloadRequests, metrics.preloadBytes,
		metrics.upstreamRequests, avgTTFB, metrics.upstreamTTFBMax,
	))
}
