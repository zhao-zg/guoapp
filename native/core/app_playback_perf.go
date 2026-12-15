package core

import (
	"fmt"
	"time"
)

func recordPlaybackPerf(downloader *Downloader, source, message string) {
	if downloader == nil {
		return
	}
	downloader.recordDiagnostic(diagnosticEvent{
		Level: "info", Event: "playback.perf", Source: source, Message: message,
	})
}

func perfMessage(phase string, started time.Time, fields string) string {
	message := fmt.Sprintf("phase=%s ms=%d", phase, time.Since(started).Milliseconds())
	if fields != "" {
		message += " " + fields
	}
	return message
}
