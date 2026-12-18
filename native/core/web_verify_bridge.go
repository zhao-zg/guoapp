package core

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"
)

func webVerifyChallengeHeader(response *http.Response) bool {
	if response == nil {
		return false
	}
	for key, values := range response.Header {
		if !strings.EqualFold(key, "cf-mitigated") {
			continue
		}
		for _, value := range values {
			if strings.EqualFold(strings.TrimSpace(value), "challenge") {
				return true
			}
		}
	}
	return false
}

func webVerifyHeaderKey(header map[string]string, name string) bool {
	for key := range header {
		if strings.EqualFold(key, name) {
			return true
		}
	}
	return false
}

func webVerifySetHeader(header map[string]string, name, value string) {
	for key := range header {
		if strings.EqualFold(key, name) && key != name {
			delete(header, key)
		}
	}
	header[name] = value
}

// webVerifyHeaders 把已验证的 Cookie 带到站源请求上。
//
// Cloudflare 的 cf_clearance 和完成人机验证时的 UA 绑定，所以注入这张
// Cookie 时必须同时用验证时的 UA：站源自己写死的 UA 会让 Cookie 失效，
// 请求依旧拿到验证页。站源自己带了 Cookie 时合并缺失项，不丢弃它自己的
// 会话 Cookie。
func webVerifyHeaders(source, address string, header map[string]string) (map[string]string, bool) {
	cookie, userAgent := webVerify.credentials(source, address)
	if cookie == "" && userAgent == "" {
		return header, false
	}
	clone := make(map[string]string, len(header)+2)
	for key, value := range header {
		clone[key] = value
	}
	injected := false
	if cookie != "" {
		existingKey := ""
		for key := range clone {
			if strings.EqualFold(key, "cookie") {
				existingKey = key
				break
			}
		}
		if existingKey == "" {
			clone["Cookie"] = cookie
			injected = true
		} else {
			merged, added := webVerifyMergeCookie(clone[existingKey], cookie)
			if added {
				webVerifySetHeader(clone, "Cookie", merged)
				injected = true
			}
		}
	}
	if userAgent != "" && (injected || !webVerifyHeaderKey(clone, "user-agent")) {
		webVerifySetHeader(clone, "User-Agent", userAgent)
	}
	return clone, injected
}

func webVerifyMergeCookie(existing, verified string) (string, bool) {
	present := map[string]bool{}
	for _, part := range strings.Split(existing, ";") {
		if name, _, ok := strings.Cut(strings.TrimSpace(part), "="); ok && name != "" {
			present[name] = true
		}
	}
	parts := []string{}
	if trimmed := strings.TrimSpace(existing); trimmed != "" {
		parts = append(parts, trimmed)
	}
	added := false
	for _, part := range strings.Split(verified, ";") {
		item := strings.TrimSpace(part)
		name, _, ok := strings.Cut(item, "=")
		if !ok || name == "" || present[name] {
			continue
		}
		present[name] = true
		parts = append(parts, item)
		added = true
	}
	if !added {
		return existing, false
	}
	return strings.Join(parts, "; "), true
}

func (engine *nativeEngine) webVerifyStatus() map[string]any {
	return map[string]any{"items": webVerify.status()}
}

func (engine *nativeEngine) webVerifyUserAgent(source string) map[string]any {
	source = canonicalProviderSource(strings.TrimSpace(source))
	if descriptor, ok := registeredDescriptor(source); ok && descriptor.BrowserFingerprint {
		return map[string]any{"userAgent": huangguoBrowserUserAgent}
	}
	return map[string]any{"userAgent": ""}
}

func (engine *nativeEngine) webVerifyRegister(ctx context.Context, input webVerifyRegisterRequest) (map[string]any, error) {
	host := strings.TrimSpace(input.Host)
	if host == "" {
		host = webVerifyHost(input.URL)
	}
	if err := webVerify.register(input.Source, host, input.Cookie, input.UserAgent); err != nil {
		return nil, err
	}
	if engine.downloader != nil && engine.downloader.limiter != nil {
		source := canonicalProviderSource(strings.TrimSpace(input.Source))
		if source == "" {
			source = ProviderSourceForURL("https://" + host)
		}
		engine.downloader.limiter.clearSource(source)
	}
	engine.syncModuleLoginCookies(ctx, input)
	return engine.webVerifyStatus(), nil
}

func (engine *nativeEngine) syncModuleLoginCookies(ctx context.Context, input webVerifyRegisterRequest) {
	if strings.TrimSpace(input.Cookie) == "" {
		return
	}
	if engine.downloader == nil {
		return
	}
	source := canonicalProviderSource(strings.TrimSpace(input.Source))
	provider, ok := engine.downloader.provider(source)
	if !ok {
		return
	}
	script, ok := provider.(*jsProvider)
	if !ok || script.module.manifest.Auth == nil {
		return
	}
	auth := script.module.manifest.Auth
	if auth.Type != "browser" || !auth.Bridge {
		return
	}
	payload, err := json.Marshal(map[string]string{
		"cookie": input.Cookie,
		"ua":     input.UserAgent,
	})
	if err != nil {
		return
	}
	_, _ = script.Account(ctx, "setCookies", payload)
}
