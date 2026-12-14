package core

import (
	"context"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	fhttp "github.com/bogdanfinn/fhttp"
)

func TestBrowserFingerprintFollowsLoadedModules(t *testing.T) {
	data := t.TempDir()
	directory := filepath.Join(data, moduleDirectory, "fingerprinttest")
	if err := os.MkdirAll(directory, 0o700); err != nil {
		t.Fatal(err)
	}
	manifest := `{"id":"fingerprinttest","name":"指纹测试","version":"1.0.0","runtime":"js","api":1,"adult":false,
"hosts":["fp.example.invalid","www.fp.example.invalid"],"aliases":["www.fp.example.invalid"],
"baseUrl":"https://fp.example.invalid","browserFingerprint":true}`
	if err := os.WriteFile(filepath.Join(directory, moduleManifest), []byte(manifest), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(directory, moduleEntry), []byte(`module.exports = {};`), 0o600); err != nil {
		t.Fatal(err)
	}
	engine, err := newNativeEngine(data, t.TempDir(), "")
	if err != nil {
		t.Fatal(err)
	}
	defer Unregister("fingerprinttest")
	transport := engine.downloader.client.Transport.(*huangguoBrowserTransport)
	for _, host := range []string{"fp.example.invalid", "www.fp.example.invalid", "fp.example.invalid:443"} {
		if source := transport.source(&url.URL{Scheme: "https", Host: host}); source != "fingerprinttest" {
			t.Fatalf("%s 未走浏览器指纹，得到 %q", host, source)
		}
	}
	if source := transport.source(&url.URL{Scheme: "https", Host: "other.example.invalid"}); source != "" {
		t.Fatalf("未声明的域名走了浏览器指纹：%q", source)
	}
	Unregister("fingerprinttest")
	if source := transport.source(&url.URL{Scheme: "https", Host: "fp.example.invalid"}); source != "" {
		t.Fatalf("卸载后的模块仍走浏览器指纹：%q", source)
	}
}

type stubBrowserResponse struct {
	requests []*fhttp.Request
	body     string
	status   int
}

func (stub *stubBrowserResponse) Do(request *fhttp.Request) (*fhttp.Response, error) {
	stub.requests = append(stub.requests, request)
	return &fhttp.Response{
		Status: "HTTP/1.1 " + http.StatusText(stub.status), StatusCode: stub.status,
		Proto: "HTTP/1.1", ProtoMajor: 1, ProtoMinor: 1,
		Header: fhttp.Header{}, Body: io.NopCloser(strings.NewReader(stub.body)), ContentLength: -1,
	}, nil
}

func (stub *stubBrowserResponse) CloseIdleConnections() {}

const cloudflareBlockPage = `<!DOCTYPE html><html><head><title>Attention Required! | Cloudflare</title></head>` +
	`<body><h1>Sorry, you have been blocked</h1><p>You are unable to access this site.</p></body></html>`

func writeFingerprintTestModule(t *testing.T, data, id string, browserFingerprint bool) {
	t.Helper()
	directory := filepath.Join(data, moduleDirectory, id)
	if err := os.MkdirAll(directory, 0o700); err != nil {
		t.Fatal(err)
	}
	manifest := `{"id":"` + id + `","name":"指纹测试","version":"1.0.0","runtime":"js","api":1,"adult":false,` +
		`"hosts":["` + id + `.example.invalid"],"baseUrl":"https://` + id + `.example.invalid"`
	if browserFingerprint {
		manifest += `,"browserFingerprint":true`
	}
	manifest += `}`
	if err := os.WriteFile(filepath.Join(directory, moduleManifest), []byte(manifest), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(directory, moduleEntry), []byte(`module.exports = {};`), 0o600); err != nil {
		t.Fatal(err)
	}
}

func TestBrowserRetryRecoversCloudflareBlock(t *testing.T) {
	data := t.TempDir()
	writeFingerprintTestModule(t, data, "blkretry", false)
	engine, err := newNativeEngine(data, t.TempDir(), "")
	if err != nil {
		t.Fatal(err)
	}
	defer Unregister("blkretry")
	browser, ok := engine.downloader.client.Transport.(*huangguoBrowserTransport)
	if !ok {
		t.Fatalf("client transport = %T", engine.downloader.client.Transport)
	}
	baseCalls := 0
	browser.base = roundTripFunc(func(*http.Request) (*http.Response, error) {
		baseCalls++
		return &http.Response{StatusCode: http.StatusForbidden, Status: "403 Forbidden", Proto: "HTTP/1.1",
			ProtoMajor: 1, ProtoMinor: 1, Header: http.Header{"Content-Type": {"text/html"}},
			Body: io.NopCloser(strings.NewReader(cloudflareBlockPage))}, nil
	})
	stub := &stubBrowserResponse{body: "fresh page", status: http.StatusOK}
	browser.newClient = func(string) (browserHTTPClient, error) { return stub, nil }

	result, err := engine.downloader.Fetch(context.Background(), HTTPRequest{
		URL: "https://blkretry.example.invalid/bookinfo/1.html", Method: http.MethodGet, Label: "站源请求"})
	if err != nil {
		t.Fatalf("Fetch failed: %v", err)
	}
	if string(result.Body) != "fresh page" || result.Blocked {
		t.Fatalf("body = %q blocked = %v", result.Body, result.Blocked)
	}
	if baseCalls != 1 || len(stub.requests) != 1 {
		t.Fatalf("baseCalls = %d browserRequests = %d", baseCalls, len(stub.requests))
	}
	if agent := strings.Join(stub.requests[0].Header["user-agent"], ","); !strings.Contains(agent, "Chrome/150") {
		t.Fatalf("浏览器指纹请求 UA = %q", agent)
	}
}

func TestBrowserRetrySkipsCoveredRequests(t *testing.T) {
	data := t.TempDir()
	writeFingerprintTestModule(t, data, "blkfp", true)
	writeFingerprintTestModule(t, data, "blkplain", false)
	engine, err := newNativeEngine(data, t.TempDir(), "")
	if err != nil {
		t.Fatal(err)
	}
	defer Unregister("blkfp")
	defer Unregister("blkplain")
	deadline, cancel := context.WithTimeout(context.Background(), time.Minute)
	defer cancel()
	cases := []struct {
		name  string
		ctx   context.Context
		input HTTPRequest
	}{
		{"已声明指纹", deadline, HTTPRequest{URL: "https://blkfp.example.invalid/a", Method: http.MethodGet}},
		{"非 GET", deadline, HTTPRequest{URL: "https://blkplain.example.invalid/a", Method: http.MethodPost}},
		{"带请求体", deadline, HTTPRequest{URL: "https://blkplain.example.invalid/a", Method: http.MethodGet, Body: []byte("x")}},
		{"接受错误状态", deadline, HTTPRequest{URL: "https://blkplain.example.invalid/a", Method: http.MethodGet, AnyStatus: true}},
	}
	for _, tc := range cases {
		if engine.downloader.browserRetryAllowed(tc.ctx, engine.downloader.client, tc.input) {
			t.Fatalf("%s 不应触发指纹重试", tc.name)
		}
	}
	if !engine.downloader.browserRetryAllowed(deadline, engine.downloader.client,
		HTTPRequest{URL: "https://blkplain.example.invalid/a", Method: http.MethodGet}) {
		t.Fatal("未声明指纹的 GET 应触发指纹重试")
	}
	short, cancelShort := context.WithTimeout(context.Background(), time.Second)
	defer cancelShort()
	if engine.downloader.browserRetryAllowed(short, engine.downloader.client,
		HTTPRequest{URL: "https://blkplain.example.invalid/a", Method: http.MethodGet}) {
		t.Fatal("剩余时间不足时不应触发指纹重试")
	}
}
