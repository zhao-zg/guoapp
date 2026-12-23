package core

import (
	"bytes"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
)

func waitUpdateDownload(t *testing.T, engine *nativeEngine) nativeUpdateDownloadStatus {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		status := engine.updateDownloadSnapshot()
		if status.Status != "downloading" {
			return status
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("update download did not finish in time")
	return nativeUpdateDownloadStatus{}
}

func TestUpdateDownloadFileName(t *testing.T) {
	direct := "https://github.com/zhao-zg/guoapp/releases/download/app-v2.0.24-164/buliao-2.0.24%2B164-windows-x64-setup.exe"
	got := updateDownloadFileName("https://gh-proxy.org/"+direct, "2.0.24+164")
	if got != "buliao-2.0.24+164-windows-x64-setup.exe" {
		t.Fatalf("mirror filename = %q", got)
	}
	unsafe := updateDownloadFileName("https://github.com/o/r/releases/download/t/%2e%2e%2f%2e%2e%2fevil.exe", "")
	if unsafe == "" || strings.ContainsAny(unsafe, `/\`) || strings.Contains(unsafe, "..") {
		t.Fatalf("unsafe filename accepted: %q", unsafe)
	}
	fallback := updateDownloadFileName("not a url", "2.0.24+164")
	if fallback != "buliao-update-2.0.24+164.bin" {
		t.Fatalf("fallback filename = %q", fallback)
	}
}

func TestStartUpdateDownloadRejectsForeignURL(t *testing.T) {
	originalProject, originalMirrors := nativeProjectURL, releaseMirrorPrefixes
	t.Cleanup(func() {
		nativeProjectURL, releaseMirrorPrefixes = originalProject, originalMirrors
	})
	nativeProjectURL = "https://github.com/zhao-zg/guoapp"
	releaseMirrorPrefixes = nil
	engine := &nativeEngine{
		downloader:     &Downloader{client: http.DefaultClient},
		cacheDirectory: t.TempDir(),
	}
	_, err := engine.startUpdateDownload(updateDownloadRequest{
		URL:     "https://evil.example/releases/download/app-v1/buliao.exe",
		Version: "2.0.24+164",
	})
	if err == nil {
		t.Fatal("foreign download URL should be rejected")
	}
}

func TestUpdateDownloadFallsBackAndReportsProgress(t *testing.T) {
	originalProject, originalMirrors := nativeProjectURL, releaseMirrorPrefixes
	t.Cleanup(func() {
		nativeProjectURL, releaseMirrorPrefixes = originalProject, originalMirrors
	})
	payload := []byte(strings.Repeat("update-payload-", 4096))
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !strings.HasPrefix(r.URL.Path, "/releases/download/v1/") {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		if r.URL.Query().Get("broken") == "1" {
			w.WriteHeader(http.StatusBadGateway)
			return
		}
		w.Header().Set("Content-Type", "application/octet-stream")
		w.Header().Set("Content-Length", strconv.Itoa(len(payload)))
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write(payload)
	}))
	defer server.Close()
	nativeProjectURL = server.URL
	releaseMirrorPrefixes = []string{server.URL + "/"}

	direct := server.URL + "/releases/download/v1/buliao-2.0.24%2B164-windows-x64-setup.exe"
	engine := &nativeEngine{
		downloader:     &Downloader{client: server.Client()},
		cacheDirectory: t.TempDir(),
	}
	started, err := engine.startUpdateDownload(updateDownloadRequest{
		URL:         direct + "?broken=1",
		FallbackURL: direct,
		Version:     "2.0.24+164",
	})
	if err != nil {
		t.Fatalf("startUpdateDownload: %v", err)
	}
	if started.Status != "downloading" {
		t.Fatalf("initial status = %q", started.Status)
	}
	status := waitUpdateDownload(t, engine)
	if status.Status != "done" {
		t.Fatalf("download failed: %+v", status)
	}
	if status.Received != int64(len(payload)) || status.Total != int64(len(payload)) {
		t.Fatalf("progress = %d/%d, want %d", status.Received, status.Total, len(payload))
	}
	if filepath.Base(status.Path) != "buliao-2.0.24+164-windows-x64-setup.exe" {
		t.Fatalf("saved file = %q", status.Path)
	}
	data, err := os.ReadFile(status.Path)
	if err != nil {
		t.Fatalf("read downloaded file: %v", err)
	}
	if !bytes.Equal(data, payload) {
		t.Fatal("downloaded content mismatch")
	}
	if _, err := os.Stat(status.Path + ".part"); !os.IsNotExist(err) {
		t.Fatal("partial file should be removed after rename")
	}
}

func TestUpdateDownloadRejectsHTML(t *testing.T) {
	originalProject, originalMirrors := nativeProjectURL, releaseMirrorPrefixes
	t.Cleanup(func() {
		nativeProjectURL, releaseMirrorPrefixes = originalProject, originalMirrors
	})
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte("<html>blocked</html>"))
	}))
	defer server.Close()
	nativeProjectURL = server.URL
	releaseMirrorPrefixes = nil

	engine := &nativeEngine{
		downloader:     &Downloader{client: server.Client()},
		cacheDirectory: t.TempDir(),
	}
	if _, err := engine.startUpdateDownload(updateDownloadRequest{
		URL:     server.URL + "/releases/download/v1/buliao-2.0.24%2B164-windows-x64-setup.exe",
		Version: "2.0.24+164",
	}); err != nil {
		t.Fatalf("startUpdateDownload: %v", err)
	}
	status := waitUpdateDownload(t, engine)
	if status.Status != "error" || !strings.Contains(status.Error, "网页") {
		t.Fatalf("html response should fail with page error: %+v", status)
	}
}
