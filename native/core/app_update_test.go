package core

import (
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

func TestInstallIDConcurrentInitialization(t *testing.T) {
	dir := t.TempDir()
	engine := &nativeEngine{directory: dir}

	const workers = 16
	ids := make([]string, workers)
	errs := make([]error, workers)
	start := make(chan struct{})
	var wg sync.WaitGroup
	for i := 0; i < workers; i++ {
		wg.Add(1)
		go func(index int) {
			defer wg.Done()
			<-start
			ids[index], errs[index] = engine.installID()
		}(i)
	}
	close(start)
	wg.Wait()

	for i, err := range errs {
		if err != nil {
			t.Fatalf("worker %d returned error: %v", i, err)
		}
		if !nativeInstallIDPattern.MatchString(ids[i]) {
			t.Fatalf("worker %d returned invalid id %q", i, ids[i])
		}
		if ids[i] != ids[0] {
			t.Fatalf("worker %d returned id %q, want %q", i, ids[i], ids[0])
		}
	}

	raw, err := os.ReadFile(filepath.Join(dir, "install-id"))
	if err != nil {
		t.Fatalf("read install-id: %v", err)
	}
	if string(raw) != ids[0] {
		t.Fatalf("disk install-id = %q, want %q", string(raw), ids[0])
	}
}

func TestNativeReleaseDownloadURL(t *testing.T) {
	originalProject := nativeProjectURL
	t.Cleanup(func() { nativeProjectURL = originalProject })
	nativeProjectURL = "https://github.com/Xanerix/guoapp"

	cases := []struct {
		goos, goarch string
		portable     bool
		want         string
	}{
		{"android", "arm64", false, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/guoapp-2.0.7%2B120-arm64-v8a.apk"},
		{"android", "arm", false, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/guoapp-2.0.7%2B120-armeabi-v7a.apk"},
		{"android", "amd64", false, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/guoapp-2.0.7%2B120-x86_64.apk"},
		{"windows", "amd64", false, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/guoapp-2.0.7%2B120-windows-x64-setup.exe"},
		{"windows", "amd64", true, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/guoapp-2.0.7%2B120-windows-x64.zip"},
		{"darwin", "arm64", false, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/guoapp-2.0.7%2B120-macos-universal.dmg"},
		{"ios", "arm64", false, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/guoapp-2.0.7%2B120-ios-unsigned.ipa"},
		{"linux", "amd64", false, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/guoapp-2.0.7%2B120-linux-x86_64.AppImage"},
		{"linux", "arm64", false, ""},
	}
	releaseURL := "https://github.com/Xanerix/guoapp/releases/tag/app-v2.0.7-120"
	for _, tc := range cases {
		got := nativeReleaseDownloadURL("2.0.7+120", releaseURL, tc.goos, tc.goarch, tc.portable)
		if got != tc.want {
			t.Fatalf("nativeReleaseDownloadURL(%s/%s, portable=%v) = %q, want %q", tc.goos, tc.goarch, tc.portable, got, tc.want)
		}
	}
}

func TestResolveUpdateDownloadSelectsHealthyMirror(t *testing.T) {
	originalProject := nativeProjectURL
	originalMirrors := releaseMirrorPrefixes
	t.Cleanup(func() {
		nativeProjectURL = originalProject
		releaseMirrorPrefixes = originalMirrors
	})
	nativeProjectURL = "https://github.com/Xanerix/guoapp"

	htmlMirror := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte("<html>blocked</html>"))
	}))
	defer htmlMirror.Close()

	slowMirror := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		select {
		case <-r.Context().Done():
			return
		case <-time.After(300 * time.Millisecond):
		}
		w.Header().Set("Content-Type", "application/octet-stream")
		w.WriteHeader(http.StatusPartialContent)
	}))
	defer slowMirror.Close()

	fastMirror := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Range") != "bytes=0-0" {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		w.Header().Set("Content-Type", "application/vnd.android.package-archive")
		w.WriteHeader(http.StatusPartialContent)
		_, _ = w.Write([]byte("P"))
	}))
	defer fastMirror.Close()

	releaseMirrorPrefixes = []string{htmlMirror.URL + "/", slowMirror.URL + "/", fastMirror.URL + "/"}
	engine := &nativeEngine{downloader: &Downloader{client: fastMirror.Client()}}
	direct := "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/guoapp-2.0.7%2B120-arm64-v8a.apk"

	resolved, err := engine.resolveUpdateDownload(context.Background(), direct)
	if err != nil {
		t.Fatalf("resolveUpdateDownload failed: %v", err)
	}
	want := fastMirror.URL + "/" + direct
	if resolved != want {
		t.Fatalf("resolved = %q, want %q", resolved, want)
	}
}

func TestResolveUpdateDownloadRejectsForeignURL(t *testing.T) {
	originalProject := nativeProjectURL
	t.Cleanup(func() { nativeProjectURL = originalProject })
	nativeProjectURL = "https://github.com/Xanerix/guoapp"

	engine := &nativeEngine{downloader: &Downloader{client: http.DefaultClient}}
	_, err := engine.resolveUpdateDownload(context.Background(), "https://evil.example/releases/download/a/b.apk")
	if err == nil || !strings.Contains(err.Error(), "不属于本项目") {
		t.Fatalf("expected foreign URL rejection, got: %v", err)
	}
}

func TestFetchGitHubLatestPrefersWebRedirect(t *testing.T) {
	originalProject, originalWeb, originalAPI := nativeProjectURL, nativeGitHubWebBase, nativeGitHubAPIBase
	t.Cleanup(func() {
		nativeProjectURL, nativeGitHubWebBase, nativeGitHubAPIBase = originalProject, originalWeb, originalAPI
	})
	nativeProjectURL = "https://github.com/zhao-zg/guoapp"

	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/zhao-zg/guoapp/releases/latest" {
			w.Header().Set("Location", "/zhao-zg/guoapp/releases/tag/app-v2.0.8-121")
			w.WriteHeader(http.StatusFound)
			return
		}
		w.WriteHeader(http.StatusNotFound)
	}))
	defer server.Close()
	nativeGitHubWebBase = server.URL
	nativeGitHubAPIBase = server.URL

	engine := &nativeEngine{downloader: &Downloader{client: server.Client()}}
	latest, err := engine.fetchGitHubLatest(context.Background())
	if err != nil {
		t.Fatalf("fetchGitHubLatest failed: %v", err)
	}
	if latest.Version != "2.0.8+121" {
		t.Fatalf("version = %q, want 2.0.8+121", latest.Version)
	}
	if latest.URL != "https://github.com/zhao-zg/guoapp/releases/tag/app-v2.0.8-121" {
		t.Fatalf("url = %q", latest.URL)
	}
}

func TestFetchGitHubLatestFallsBackToAtom(t *testing.T) {
	originalProject, originalWeb, originalAPI := nativeProjectURL, nativeGitHubWebBase, nativeGitHubAPIBase
	t.Cleanup(func() {
		nativeProjectURL, nativeGitHubWebBase, nativeGitHubAPIBase = originalProject, originalWeb, originalAPI
	})
	nativeProjectURL = "https://github.com/zhao-zg/guoapp"

	feed := `<?xml version="1.0" encoding="UTF-8"?>
<feed>
  <entry><id>tag:github.com,2008:Repository/11/app-pre-release</id></entry>
  <entry><id>tag:github.com,2008:Repository/11/app-v2.0.7-119</id></entry>
  <entry><id>tag:github.com,2008:Repository/11/app-v2.0.8-121</id></entry>
</feed>`

	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/zhao-zg/guoapp/releases/latest":
			// 没有正式版时 GitHub 会跳回发布列表，取不到标签。
			w.Header().Set("Location", "/zhao-zg/guoapp/releases")
			w.WriteHeader(http.StatusFound)
		case "/zhao-zg/guoapp/releases.atom":
			w.Header().Set("Content-Type", "application/atom+xml")
			_, _ = w.Write([]byte(feed))
		default:
			w.WriteHeader(http.StatusNotFound)
		}
	}))
	defer server.Close()
	nativeGitHubWebBase = server.URL
	nativeGitHubAPIBase = server.URL

	engine := &nativeEngine{downloader: &Downloader{client: server.Client()}}
	latest, err := engine.fetchGitHubLatest(context.Background())
	if err != nil {
		t.Fatalf("fetchGitHubLatest failed: %v", err)
	}
	if latest.Version != "2.0.8+121" {
		t.Fatalf("version = %q, want highest stable 2.0.8+121", latest.Version)
	}
}

func TestFetchLatestFromAPIReportsRateLimit(t *testing.T) {
	originalAPI := nativeGitHubAPIBase
	t.Cleanup(func() { nativeGitHubAPIBase = originalAPI })

	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusForbidden)
	}))
	defer server.Close()
	nativeGitHubAPIBase = server.URL

	engine := &nativeEngine{downloader: &Downloader{client: server.Client()}}
	_, err := engine.fetchLatestFromAPI(context.Background(), "zhao-zg/guoapp")
	if err == nil || !strings.Contains(err.Error(), "请求过于频繁") {
		t.Fatalf("expected rate limit hint, got: %v", err)
	}
}

func TestNativeProjectSlugRejectsNonGitHub(t *testing.T) {
	originalProject := nativeProjectURL
	t.Cleanup(func() { nativeProjectURL = originalProject })
	if slug := nativeProjectSlug(); slug != "" && !strings.Contains(slug, "/") {
		t.Fatalf("unexpected slug %q", slug)
	}
	nativeProjectURL = "https://example.com/zhao-zg/guoapp"
	if slug := nativeProjectSlug(); slug != "" {
		t.Fatalf("slug = %q, want empty", slug)
	}
}
