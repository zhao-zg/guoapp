package core

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestStreamMetricsSummary(t *testing.T) {
	directory := t.TempDir()
	stream := &nativeStreamServer{downloader: &Downloader{diagnostics: newDiagnosticLog(directory)}}
	stream.downloader.setIncognitoMode("off")
	session := &nativeStreamSession{source: "streamtest"}

	session.recordSegmentRequest()
	session.recordSegmentRequest()
	session.recordSegmentHit(true)
	session.recordReadAheadRequest()
	session.recordReadAheadBytes(2048)
	session.recordPreloadRequest()
	session.recordPreloadBytes(4096)
	session.recordUpstream(100 * time.Millisecond)
	session.recordUpstream(300 * time.Millisecond)
	stream.recordStreamSummary(session, "release")
	stream.recordStreamSummary(session, "release")

	data, err := os.ReadFile(filepath.Join(directory, "logs", "app.log"))
	if err != nil {
		t.Fatal(err)
	}
	lines := strings.Split(strings.TrimSpace(string(data)), "\n")
	if len(lines) != 1 {
		t.Fatalf("summary lines = %d, want 1", len(lines))
	}
	for _, want := range []string{
		`"event":"playback.perf"`,
		"phase=stream_summary reason=release",
		"segment_requests=2",
		"cache_hits=1",
		"cache_misses=1",
		"readahead_req=1",
		"readahead_bytes=2048",
		"preload_req=1",
		"preload_bytes=4096",
		"upstream_req=2",
		"upstream_ttfb_ms=200",
		"upstream_ttfb_max_ms=300",
	} {
		if !strings.Contains(lines[0], want) {
			t.Fatalf("summary missing %q: %s", want, lines[0])
		}
	}
}
