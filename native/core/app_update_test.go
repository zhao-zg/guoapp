package core

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"sync/atomic"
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
		{"android", "arm64", false, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/buliao-2.0.7%2B120-arm64-v8a.apk"},
		{"android", "arm", false, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/buliao-2.0.7%2B120-armeabi-v7a.apk"},
		{"android", "amd64", false, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/buliao-2.0.7%2B120-x86_64.apk"},
		{"windows", "amd64", false, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/buliao-2.0.7%2B120-windows-x64-setup.exe"},
		{"windows", "amd64", true, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/buliao-2.0.7%2B120-windows-x64.zip"},
		{"darwin", "arm64", false, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/buliao-2.0.7%2B120-macos-universal.dmg"},
		{"ios", "arm64", false, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/buliao-2.0.7%2B120-ios-unsigned.ipa"},
		{"linux", "amd64", false, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/buliao-2.0.7%2B120-linux-x86_64.AppImage"},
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
	direct := "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/buliao-2.0.7%2B120-arm64-v8a.apk"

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
	originalProject, originalWeb, originalAPI, originalMirrors := nativeProjectURL, nativeGitHubWebBase, nativeGitHubAPIBase, releaseQueryMirrorPrefixes
	t.Cleanup(func() {
		nativeProjectURL, nativeGitHubWebBase, nativeGitHubAPIBase, releaseQueryMirrorPrefixes = originalProject, originalWeb, originalAPI, originalMirrors
	})
	nativeProjectURL = "https://github.com/zhao-zg/guoapp"
	releaseQueryMirrorPrefixes = nil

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
	originalProject, originalWeb, originalAPI, originalMirrors := nativeProjectURL, nativeGitHubWebBase, nativeGitHubAPIBase, releaseQueryMirrorPrefixes
	t.Cleanup(func() {
		nativeProjectURL, nativeGitHubWebBase, nativeGitHubAPIBase, releaseQueryMirrorPrefixes = originalProject, originalWeb, originalAPI, originalMirrors
	})
	nativeProjectURL = "https://github.com/zhao-zg/guoapp"
	releaseQueryMirrorPrefixes = nil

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

func TestNativeVersionOrdersPrerelease(t *testing.T) {
	stable, ok := parseNativeAppVersion("2.0.18+158")
	if !ok {
		t.Fatal("stable version rejected")
	}
	nightly, ok := parseNativeAppVersion("2.0.18+158-pre.20261216.abcdef0")
	if !ok {
		t.Fatal("prerelease version rejected")
	}
	olderNightly, ok := parseNativeAppVersion("2.0.18+158-pre.20261215.abcdef0")
	if !ok {
		t.Fatal("older prerelease version rejected")
	}
	newerBuildNightly, ok := parseNativeAppVersion("2.0.18+159-pre.20261215.abcdef0")
	if !ok {
		t.Fatal("newer build prerelease version rejected")
	}
	if compareNativeAppVersion(stable, nightly) <= 0 {
		t.Fatal("stable release should rank above prerelease of the same build")
	}
	if compareNativeAppVersion(nightly, olderNightly) <= 0 {
		t.Fatal("newer prerelease suffix should rank higher")
	}
	if compareNativeAppVersion(newerBuildNightly, nightly) <= 0 {
		t.Fatal("higher build should rank higher")
	}
	for _, invalid := range []string{"", "2.0.18", "2.0.18+158-pre", "2.0.18+158-pre.20261216", "2.0.18+158-pre.2026121.abcdef0"} {
		if _, ok := parseNativeAppVersion(invalid); ok {
			t.Fatalf("version %q unexpectedly accepted", invalid)
		}
	}
}

func prereleaseAssets(version string) []string {
	suffixes := []string{
		"arm64-v8a.apk",
		"armeabi-v7a.apk",
		"x86_64.apk",
		"windows-x64-setup.exe",
		"windows-x64.zip",
		"macos-universal.dmg",
		"ios-unsigned.ipa",
		"linux-x86_64.AppImage",
	}
	assets := make([]string, 0, len(suffixes)+1)
	assets = append(assets, "altstore.json")
	for _, suffix := range suffixes {
		assets = append(assets, "buliao-"+version+"-"+suffix)
	}
	return assets
}

func TestCheckUpdatePrereleaseOption(t *testing.T) {
	originalProject, originalWeb, originalAPI, originalServer, originalMirrors := nativeProjectURL, nativeGitHubWebBase, nativeGitHubAPIBase, nativeUpdateServer, releaseQueryMirrorPrefixes
	t.Cleanup(func() {
		nativeProjectURL, nativeGitHubWebBase, nativeGitHubAPIBase, nativeUpdateServer, releaseQueryMirrorPrefixes = originalProject, originalWeb, originalAPI, originalServer, originalMirrors
	})
	nativeProjectURL = "https://github.com/zhao-zg/guoapp"
	nativeUpdateServer = ""
	releaseQueryMirrorPrefixes = nil
	project := nativeProjectURL
	const stableVersion = "2.0.17+157"
	const preVersion = "2.0.18+158-pre.20261216.abcdef0"
	assets := prereleaseAssets(preVersion)

	var stableTag = "app-v2.0.17-157"
	prereleaseMissing := false
	mux := http.NewServeMux()
	mux.HandleFunc("/zhao-zg/guoapp/releases/latest", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Location", "/zhao-zg/guoapp/releases/tag/"+stableTag)
		w.WriteHeader(http.StatusFound)
	})
	mux.HandleFunc("/zhao-zg/guoapp/releases/expanded_assets/app-pre-release", func(w http.ResponseWriter, r *http.Request) {
		if prereleaseMissing {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		var page strings.Builder
		for _, asset := range assets {
			encoded := strings.ReplaceAll(asset, "+", "%2B")
			fmt.Fprintf(&page, `<a href="/zhao-zg/guoapp/releases/download/app-pre-release/%s">%s</a>`, encoded, asset)
		}
		_, _ = w.Write([]byte(page.String()))
	})
	mux.HandleFunc("/repos/zhao-zg/guoapp/releases/tags/app-pre-release", func(w http.ResponseWriter, r *http.Request) {
		if prereleaseMissing {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		type assetJSON struct {
			Name string `json:"name"`
		}
		payload := struct {
			TagName string      `json:"tag_name"`
			Assets  []assetJSON `json:"assets"`
		}{TagName: "app-pre-release"}
		for _, asset := range assets {
			payload.Assets = append(payload.Assets, assetJSON{Name: asset})
		}
		_ = json.NewEncoder(w).Encode(payload)
	})
	server := httptest.NewServer(mux)
	defer server.Close()
	nativeGitHubWebBase = server.URL
	nativeGitHubAPIBase = server.URL

	engine := &nativeEngine{downloader: &Downloader{client: server.Client()}}
	ctx := context.Background()

	latest, err := engine.checkUpdate(ctx, stableVersion, false)
	if err != nil {
		t.Fatalf("stable check without prerelease failed: %v", err)
	}
	if latest.Available {
		t.Fatalf("stable check without prerelease returned %+v", latest)
	}

	latest, err = engine.checkUpdate(ctx, stableVersion, true)
	if err != nil {
		t.Fatalf("prerelease check failed: %v", err)
	}
	if latest.Version != preVersion {
		t.Fatalf("prerelease version = %q, want %q", latest.Version, preVersion)
	}
	wantURL := project + "/releases/tag/app-pre-release"
	if latest.URL != wantURL {
		t.Fatalf("prerelease url = %q, want %q", latest.URL, wantURL)
	}
	wantDownload := nativeReleaseDownloadURL(preVersion, wantURL, runtime.GOOS, runtime.GOARCH, isPortableWindows())
	if latest.DownloadURL != wantDownload {
		t.Fatalf("prerelease download = %q, want %q", latest.DownloadURL, wantDownload)
	}
	if !strings.HasPrefix(latest.DownloadURL, project+"/releases/download/app-pre-release/") || !strings.Contains(latest.DownloadURL, "2.0.18%2B158-pre.20261216.abcdef0") {
		t.Fatalf("unexpected prerelease download URL %q", latest.DownloadURL)
	}

	latest, err = engine.checkUpdate(ctx, preVersion, true)
	if err != nil {
		t.Fatalf("same prerelease check failed: %v", err)
	}
	if latest.Available {
		t.Fatalf("same prerelease should not be offered: %+v", latest)
	}

	latest, err = engine.checkUpdate(ctx, "2.0.18+158-pre.20261215.abcdef0", true)
	if err != nil {
		t.Fatalf("older prerelease check failed: %v", err)
	}
	if latest.Version != preVersion {
		t.Fatalf("newer prerelease not offered: %+v", latest)
	}

	stableTag = "app-v2.0.18-158"
	latest, err = engine.checkUpdate(ctx, preVersion, false)
	if err != nil {
		t.Fatalf("stable upgrade from prerelease failed: %v", err)
	}
	if latest.Version != "2.0.18+158" || latest.URL != project+"/releases/tag/app-v2.0.18-158" {
		t.Fatalf("stable release should replace same-build prerelease: %+v", latest)
	}

	latest, err = engine.checkUpdate(ctx, "2.0.18+158", true)
	if err != nil {
		t.Fatalf("same-build prerelease check failed: %v", err)
	}
	if latest.Version != preVersion {
		t.Fatalf("same-build prerelease should be offered to stable: %+v", latest)
	}

	latest, err = engine.checkUpdate(ctx, preVersion, true)
	if err != nil {
		t.Fatalf("prerelease with stable same build check failed: %v", err)
	}
	if latest.Available {
		t.Fatalf("same-build stable should not replace prerelease when prerelease is enabled: %+v", latest)
	}

	latest, err = engine.checkUpdate(ctx, "2.0.18+158-pre.20261215.abcdef0", true)
	if err != nil {
		t.Fatalf("newer prerelease with stable same build check failed: %v", err)
	}
	if latest.Version != preVersion {
		t.Fatalf("newer prerelease should win over same-build stable: %+v", latest)
	}
	stableTag = "app-v2.0.17-157"

	prereleaseMissing = true
	latest, err = engine.checkUpdate(ctx, stableVersion, true)
	if err != nil {
		t.Fatalf("missing prerelease should be ignored: %v", err)
	}
	if latest.Available {
		t.Fatalf("missing prerelease returned %+v", latest)
	}
}

func TestCheckUpdatePrereleaseFallsBackToAPI(t *testing.T) {
	originalProject, originalWeb, originalAPI, originalServer, originalMirrors := nativeProjectURL, nativeGitHubWebBase, nativeGitHubAPIBase, nativeUpdateServer, releaseQueryMirrorPrefixes
	t.Cleanup(func() {
		nativeProjectURL, nativeGitHubWebBase, nativeGitHubAPIBase, nativeUpdateServer, releaseQueryMirrorPrefixes = originalProject, originalWeb, originalAPI, originalServer, originalMirrors
	})
	nativeProjectURL = "https://github.com/zhao-zg/guoapp"
	nativeUpdateServer = ""
	releaseQueryMirrorPrefixes = nil
	const preVersion = "2.0.18+158-pre.20261216.abcdef0"
	mux := http.NewServeMux()
	mux.HandleFunc("/zhao-zg/guoapp/releases/latest", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Location", "/zhao-zg/guoapp/releases/tag/app-v2.0.17-157")
		w.WriteHeader(http.StatusFound)
	})
	mux.HandleFunc("/zhao-zg/guoapp/releases/expanded_assets/app-pre-release", func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusNotFound)
	})
	mux.HandleFunc("/repos/zhao-zg/guoapp/releases/tags/app-pre-release", func(w http.ResponseWriter, r *http.Request) {
		type assetJSON struct {
			Name string `json:"name"`
		}
		payload := struct {
			TagName string      `json:"tag_name"`
			Assets  []assetJSON `json:"assets"`
		}{TagName: "app-pre-release"}
		for _, asset := range prereleaseAssets(preVersion) {
			payload.Assets = append(payload.Assets, assetJSON{Name: asset})
		}
		_ = json.NewEncoder(w).Encode(payload)
	})
	server := httptest.NewServer(mux)
	defer server.Close()
	nativeGitHubWebBase = server.URL
	nativeGitHubAPIBase = server.URL

	engine := &nativeEngine{downloader: &Downloader{client: server.Client()}}
	latest, err := engine.checkUpdate(context.Background(), "2.0.17+157", true)
	if err != nil {
		t.Fatalf("prerelease API fallback failed: %v", err)
	}
	if latest.Version != preVersion {
		t.Fatalf("prerelease version = %q, want %q", latest.Version, preVersion)
	}
}

func TestFetchGitHubLatestPrefersMirror(t *testing.T) {
	originalProject, originalWeb, originalAPI, originalMirrors := nativeProjectURL, nativeGitHubWebBase, nativeGitHubAPIBase, releaseQueryMirrorPrefixes
	t.Cleanup(func() {
		nativeProjectURL, nativeGitHubWebBase, nativeGitHubAPIBase, releaseQueryMirrorPrefixes = originalProject, originalWeb, originalAPI, originalMirrors
	})
	nativeProjectURL = "https://github.com/zhao-zg/guoapp"

	feed := `<?xml version="1.0" encoding="UTF-8"?>
<feed>
  <entry><id>tag:github.com,2008:Repository/11/app-pre-release</id></entry>
  <entry><id>tag:github.com,2008:Repository/11/app-v2.0.8-121</id></entry>
</feed>`

	var directHits atomic.Int32
	direct := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		directHits.Add(1)
		w.WriteHeader(http.StatusInternalServerError)
	}))
	defer direct.Close()
	nativeGitHubWebBase = direct.URL
	nativeGitHubAPIBase = direct.URL

	var mirrorHits atomic.Int32
	mirror := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mirrorHits.Add(1)
		if strings.HasSuffix(r.URL.Path, "/zhao-zg/guoapp/releases.atom") {
			w.Header().Set("Content-Type", "application/atom+xml")
			_, _ = w.Write([]byte(feed))
			return
		}
		w.WriteHeader(http.StatusNotFound)
	}))
	defer mirror.Close()
	releaseQueryMirrorPrefixes = []string{mirror.URL + "/"}

	engine := &nativeEngine{downloader: &Downloader{client: mirror.Client()}}
	latest, err := engine.fetchGitHubLatest(context.Background())
	if err != nil {
		t.Fatalf("fetchGitHubLatest via mirror failed: %v", err)
	}
	if latest.Version != "2.0.8+121" {
		t.Fatalf("version = %q, want 2.0.8+121", latest.Version)
	}
	if latest.URL != "https://github.com/zhao-zg/guoapp/releases/tag/app-v2.0.8-121" {
		t.Fatalf("url = %q", latest.URL)
	}
	if mirrorHits.Load() == 0 {
		t.Fatal("mirror was not queried")
	}
	if got := directHits.Load(); got != 0 {
		t.Fatalf("direct GitHub got %d requests, want 0", got)
	}
}

func TestFetchGitHubLatestFallsBackWhenMirrorsFail(t *testing.T) {
	originalProject, originalWeb, originalAPI, originalMirrors := nativeProjectURL, nativeGitHubWebBase, nativeGitHubAPIBase, releaseQueryMirrorPrefixes
	t.Cleanup(func() {
		nativeProjectURL, nativeGitHubWebBase, nativeGitHubAPIBase, releaseQueryMirrorPrefixes = originalProject, originalWeb, originalAPI, originalMirrors
	})
	nativeProjectURL = "https://github.com/zhao-zg/guoapp"

	direct := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/zhao-zg/guoapp/releases/latest" {
			w.Header().Set("Location", "/zhao-zg/guoapp/releases/tag/app-v2.0.8-121")
			w.WriteHeader(http.StatusFound)
			return
		}
		w.WriteHeader(http.StatusNotFound)
	}))
	defer direct.Close()
	nativeGitHubWebBase = direct.URL
	nativeGitHubAPIBase = direct.URL

	var mirrorHits atomic.Int32
	mirror := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mirrorHits.Add(1)
		w.WriteHeader(http.StatusBadGateway)
	}))
	defer mirror.Close()
	releaseQueryMirrorPrefixes = []string{mirror.URL + "/"}

	engine := &nativeEngine{downloader: &Downloader{client: direct.Client()}}
	latest, err := engine.fetchGitHubLatest(context.Background())
	if err != nil {
		t.Fatalf("fetchGitHubLatest fallback failed: %v", err)
	}
	if latest.Version != "2.0.8+121" {
		t.Fatalf("version = %q, want 2.0.8+121", latest.Version)
	}
	if mirrorHits.Load() == 0 {
		t.Fatal("mirror was not queried")
	}
}

func TestFetchGitHubPrereleasePrefersMirror(t *testing.T) {
	originalProject, originalWeb, originalAPI, originalMirrors := nativeProjectURL, nativeGitHubWebBase, nativeGitHubAPIBase, releaseQueryMirrorPrefixes
	t.Cleanup(func() {
		nativeProjectURL, nativeGitHubWebBase, nativeGitHubAPIBase, releaseQueryMirrorPrefixes = originalProject, originalWeb, originalAPI, originalMirrors
	})
	nativeProjectURL = "https://github.com/zhao-zg/guoapp"

	const preVersion = "2.0.18+158-pre.20261216.abcdef0"
	type assetJSON struct {
		Name string `json:"name"`
	}
	payload := struct {
		TagName string      `json:"tag_name"`
		Assets  []assetJSON `json:"assets"`
	}{TagName: "app-pre-release"}
	for _, asset := range prereleaseAssets(preVersion) {
		payload.Assets = append(payload.Assets, assetJSON{Name: asset})
	}

	var directHits atomic.Int32
	direct := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		directHits.Add(1)
		w.WriteHeader(http.StatusNotFound)
	}))
	defer direct.Close()
	nativeGitHubWebBase = direct.URL
	nativeGitHubAPIBase = direct.URL

	var mirrorHits atomic.Int32
	mirror := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mirrorHits.Add(1)
		if strings.HasSuffix(r.URL.Path, "/repos/zhao-zg/guoapp/releases/tags/app-pre-release") {
			_ = json.NewEncoder(w).Encode(payload)
			return
		}
		w.WriteHeader(http.StatusNotFound)
	}))
	defer mirror.Close()
	releaseQueryMirrorPrefixes = []string{mirror.URL + "/"}

	engine := &nativeEngine{downloader: &Downloader{client: mirror.Client()}}
	latest, err := engine.fetchGitHubPrerelease(context.Background())
	if err != nil {
		t.Fatalf("fetchGitHubPrerelease via mirror failed: %v", err)
	}
	if latest.Version != preVersion {
		t.Fatalf("prerelease version = %q, want %q", latest.Version, preVersion)
	}
	if mirrorHits.Load() == 0 {
		t.Fatal("mirror was not queried")
	}
	if got := directHits.Load(); got != 0 {
		t.Fatalf("direct GitHub got %d requests, want 0", got)
	}
}
