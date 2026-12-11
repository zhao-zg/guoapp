package core

import (
	"strings"
	"testing"
)

func resetWebVerify(t *testing.T) {
	t.Helper()
	webVerify.mu.Lock()
	webVerify.entries = map[string]webVerifyEntry{}
	webVerify.mu.Unlock()
	webVerify.configure(t.TempDir())
}

func TestWebVerifyHostMatches(t *testing.T) {
	cases := []struct {
		request string
		stored  string
		want    bool
	}{
		{"a.example.com", "a.example.com", true},
		{"sub.a.example.com", "a.example.com", true},
		{"a.example.com", "example.com", true},
		{"b.example.com", "a.example.com", false},
		{"", "a.example.com", false},
		{"a.example.com", "", false},
	}
	for _, entry := range cases {
		if got := webVerifyHostMatches(entry.request, entry.stored); got != entry.want {
			t.Fatalf("hostMatches(%q, %q) = %v, want %v", entry.request, entry.stored, got, entry.want)
		}
	}
}

func TestWebVerifyChallengeBody(t *testing.T) {
	markers := []string{
		"<html><head><title>Just a moment...</title></head></html>",
		"<div id=\"cf-browser-verification\"></div>",
		"<script>window._cf_chl_opt = {}</script>",
		"Attention Required! | Cloudflare",
	}
	for _, body := range markers {
		if !webVerifyChallengeBody([]byte(body)) {
			t.Fatalf("应识别为验证页: %q", body)
		}
	}
	if webVerifyChallengeBody([]byte(`{"code":1,"list":[]}`)) {
		t.Fatal("正常 JSON 不该识别为验证页")
	}
	if webVerifyChallengeBody(nil) {
		t.Fatal("空响应不该识别为验证页")
	}
}

func TestWebVerifyChallengeResponse(t *testing.T) {
	cloudflare := HTTPResponse{Status: 403, Header: map[string][]string{"Server": {"cloudflare"}}}
	if !webVerifyChallengeResponse(cloudflare) {
		t.Fatal("403 + cloudflare 应识别")
	}
	ok := HTTPResponse{Status: 200, Header: map[string][]string{"Server": {"cloudflare"}}, Body: []byte("ok")}
	if webVerifyChallengeResponse(ok) {
		t.Fatal("200 不该识别为验证")
	}
	body := HTTPResponse{Status: 503, Body: []byte("<title>Just a moment...</title>")}
	if !webVerifyChallengeResponse(body) {
		t.Fatal("503 + 验证页正文应识别")
	}
	plain := HTTPResponse{Status: 403, Body: []byte("forbidden")}
	if webVerifyChallengeResponse(plain) {
		t.Fatal("普通 403 不该识别")
	}
}

func TestWebVerifyRegisterAndCredentials(t *testing.T) {
	resetWebVerify(t)
	webVerify.recordChallenge("demo", "https://api.demo-site.com/list")
	entries := webVerify.status()
	if len(entries) != 1 || entries[0].Verified {
		t.Fatalf("应记录一条未验证: %+v", entries)
	}
	if err := webVerify.register("demo", "demo-site.com", "cf_clearance=abc", "UA/1.0"); err != nil {
		t.Fatalf("登记失败: %v", err)
	}
	entries = webVerify.status()
	if len(entries) != 1 || !entries[0].Verified || entries[0].VerifiedAt == "" {
		t.Fatalf("登记后应为已验证: %+v", entries)
	}
	cookie, agent := webVerify.credentials("demo", "https://api.demo-site.com/x")
	if cookie != "cf_clearance=abc" || agent != "UA/1.0" {
		t.Fatalf("取回凭证不对: %q %q", cookie, agent)
	}
	if cookie, _ := webVerify.credentials("demo", "https://other.example.com/x"); cookie != "" {
		t.Fatal("不同域名不该套用凭证")
	}
	if cookie, _ := webVerify.credentials("other", "https://api.demo-site.com/x"); cookie != "" {
		t.Fatal("不同站源不该套用凭证")
	}
}

func TestWebVerifyPersistsAcrossReload(t *testing.T) {
	resetWebVerify(t)
	dir := webVerify.dir
	if err := webVerify.register("demo", "demo-site.com", "cf_clearance=abc", "UA/1.0"); err != nil {
		t.Fatalf("登记失败: %v", err)
	}
	webVerify.mu.Lock()
	webVerify.entries = map[string]webVerifyEntry{}
	webVerify.mu.Unlock()
	webVerify.configure(dir)
	if cookie, _ := webVerify.credentials("demo", "https://demo-site.com/"); cookie != "cf_clearance=abc" {
		t.Fatalf("重载后应保留凭证，实际 %q", cookie)
	}
}

func TestWebVerifyRegisterValidation(t *testing.T) {
	resetWebVerify(t)
	if err := webVerify.register("", "a.example.com", "c=1", ""); err == nil {
		t.Fatal("缺站源应报错")
	}
	if err := webVerify.register("demo", "", "c=1", ""); err == nil {
		t.Fatal("缺域名应报错")
	}
	if err := webVerify.register("demo", "a.example.com", "", ""); err == nil {
		t.Fatal("缺 Cookie 应报错")
	}
}

func TestWebVerifyClear(t *testing.T) {
	resetWebVerify(t)
	_ = webVerify.register("demo", "a.example.com", "c=1", "")
	webVerify.clear("demo")
	if len(webVerify.status()) != 0 {
		t.Fatal("清除后应没有记录")
	}
}

func TestWebVerifyHeadersInjection(t *testing.T) {
	resetWebVerify(t)
	_ = webVerify.register("demo", "demo-site.com", "cf_clearance=abc", "UA/1.0")

	original := map[string]string{"Accept": "application/json"}
	header := webVerifyHeaders("demo", "https://demo-site.com/api", original)
	if header["Cookie"] != "cf_clearance=abc" || header["User-Agent"] != "UA/1.0" {
		t.Fatalf("应注入 Cookie 与 UA: %+v", header)
	}
	if _, ok := original["Cookie"]; ok {
		t.Fatal("不该改动调用方传入的 header")
	}

	own := map[string]string{"cookie": "mine=1", "user-agent": "Mine/1.0"}
	header = webVerifyHeaders("demo", "https://demo-site.com/api", own)
	if header["Cookie"] != "" || header["cookie"] != "mine=1" {
		t.Fatalf("模块自己带的 Cookie 优先: %+v", header)
	}
	if _, ok := header["User-Agent"]; ok {
		t.Fatalf("模块自己带的 UA 优先: %+v", header)
	}

	if header := webVerifyHeaders("demo", "https://other.example.com/api", nil); len(header) != 0 {
		t.Fatalf("域名不匹配不该注入: %+v", header)
	}
}

func TestWebVerifyStatusSorted(t *testing.T) {
	resetWebVerify(t)
	webVerify.recordChallenge("b", "https://b.example.com/x")
	webVerify.recordChallenge("a", "https://a.example.com/x")
	entries := webVerify.status()
	if len(entries) != 2 || entries[0].Source != "a" || entries[1].Source != "b" {
		t.Fatalf("状态应稳定排序: %+v", entries)
	}
	if strings.Contains(entries[0].Host, "https://") {
		t.Fatalf("域名应只保留主机: %q", entries[0].Host)
	}
}
