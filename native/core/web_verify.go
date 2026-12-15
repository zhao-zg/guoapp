package core

import (
	"encoding/json"
	"errors"
	"net/url"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"
)

const (
	webVerifyFile        = "web-verify.json"
	webVerifyCookieBytes = 32 << 10
	webVerifyAgentBytes  = 512
)

type webVerifyEntry struct {
	Source       string `json:"source"`
	Host         string `json:"host"`
	Cookie       string `json:"cookie,omitempty"`
	UserAgent    string `json:"userAgent,omitempty"`
	VerifiedAt   string `json:"verifiedAt,omitempty"`
	ChallengedAt string `json:"challengedAt,omitempty"`
}

type nativeWebVerifyEntry struct {
	Source       string `json:"source"`
	Host         string `json:"host"`
	Verified     bool   `json:"verified"`
	VerifiedAt   string `json:"verifiedAt,omitempty"`
	ChallengedAt string `json:"challengedAt,omitempty"`
}

type webVerifyStore struct {
	mu      sync.Mutex
	dir     string
	entries map[string]webVerifyEntry
}

var webVerify = &webVerifyStore{entries: map[string]webVerifyEntry{}}

func (store *webVerifyStore) path() string {
	if store.dir == "" {
		return ""
	}
	return filepath.Join(store.dir, webVerifyFile)
}

func (store *webVerifyStore) configure(dir string) {
	store.mu.Lock()
	store.dir = dir
	store.mu.Unlock()
	store.load()
}

func (store *webVerifyStore) load() {
	path := store.path()
	if path == "" {
		return
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return
	}
	rows := []webVerifyEntry{}
	if err := json.Unmarshal(raw, &rows); err != nil {
		return
	}
	store.mu.Lock()
	defer store.mu.Unlock()
	for _, row := range rows {
		source := strings.ToLower(strings.TrimSpace(row.Source))
		if source == "" {
			continue
		}
		row.Source = source
		store.entries[source] = row
	}
}

func (store *webVerifyStore) saveLocked() {
	path := store.path()
	if path == "" {
		return
	}
	rows := make([]webVerifyEntry, 0, len(store.entries))
	for _, entry := range store.entries {
		rows = append(rows, entry)
	}
	sort.Slice(rows, func(i, j int) bool { return rows[i].Source < rows[j].Source })
	encoded, err := json.MarshalIndent(rows, "", "  ")
	if err != nil {
		return
	}
	_ = os.WriteFile(path, encoded, 0o600)
}

func webVerifyHost(address string) string {
	parsed, err := url.Parse(strings.TrimSpace(address))
	if err != nil || parsed.Hostname() == "" {
		return ""
	}
	return strings.ToLower(parsed.Hostname())
}

func webVerifyHostMatches(requestHost, storedHost string) bool {
	requestHost = strings.ToLower(strings.TrimSpace(requestHost))
	storedHost = strings.TrimSpace(strings.ToLower(storedHost))
	if requestHost == "" || storedHost == "" {
		return false
	}
	if requestHost == storedHost {
		return true
	}
	return strings.HasSuffix(requestHost, "."+storedHost) ||
		strings.HasSuffix(storedHost, "."+requestHost)
}

func (store *webVerifyStore) recordChallenge(source, address string) {
	source = strings.ToLower(strings.TrimSpace(source))
	host := webVerifyHost(address)
	if source == "" || host == "" {
		return
	}
	store.mu.Lock()
	entry, ok := store.entries[source]
	if ok && entry.Cookie != "" {
		if webVerifyHostMatches(host, entry.Host) {
			// 带着已验证的 Cookie 还是拿到验证页，说明这张通行证已经失效
			// （过期、换了出口 IP，或者请求 UA 和验证时对不上）。留着它
			// 界面会一直显示「已验证」，请求也会一直带着失败的 Cookie。
			entry.Cookie = ""
			entry.UserAgent = ""
			entry.VerifiedAt = ""
		}
		// 域名对不上（例如验证在 www、图片在 img）时不动已通过的凭证。
	} else {
		entry.Host = host
	}
	entry.Source = source
	entry.ChallengedAt = time.Now().UTC().Format(time.RFC3339)
	store.entries[source] = entry
	store.saveLocked()
	store.mu.Unlock()
}

func (store *webVerifyStore) register(source, host, cookie, userAgent string) error {
	source = strings.ToLower(strings.TrimSpace(source))
	host = strings.ToLower(strings.TrimSpace(host))
	cookie = strings.TrimSpace(cookie)
	userAgent = strings.TrimSpace(userAgent)
	if source == "" {
		return errors.New("站源标识为空")
	}
	if host == "" {
		return errors.New("验证域名不能为空")
	}
	if cookie == "" {
		return errors.New("没有取到验证后的 Cookie")
	}
	if len(cookie) > webVerifyCookieBytes {
		return errors.New("Cookie 过长")
	}
	if len(userAgent) > webVerifyAgentBytes {
		userAgent = userAgent[:webVerifyAgentBytes]
	}
	store.mu.Lock()
	store.entries[source] = webVerifyEntry{
		Source:     source,
		Host:       host,
		Cookie:     cookie,
		UserAgent:  userAgent,
		VerifiedAt: time.Now().UTC().Format(time.RFC3339),
	}
	store.saveLocked()
	store.mu.Unlock()
	return nil
}

func (store *webVerifyStore) credentials(source, address string) (cookie, userAgent string) {
	source = strings.ToLower(strings.TrimSpace(source))
	host := webVerifyHost(address)
	if source == "" || host == "" {
		return "", ""
	}
	store.mu.Lock()
	defer store.mu.Unlock()
	entry, ok := store.entries[source]
	if !ok || entry.Cookie == "" || !webVerifyHostMatches(host, entry.Host) {
		return "", ""
	}
	return entry.Cookie, entry.UserAgent
}

func (store *webVerifyStore) clear(source string) {
	source = strings.ToLower(strings.TrimSpace(source))
	store.mu.Lock()
	if _, ok := store.entries[source]; ok {
		delete(store.entries, source)
		store.saveLocked()
	}
	store.mu.Unlock()
}

func (store *webVerifyStore) status() []nativeWebVerifyEntry {
	store.mu.Lock()
	defer store.mu.Unlock()
	out := make([]nativeWebVerifyEntry, 0, len(store.entries))
	for _, entry := range store.entries {
		out = append(out, nativeWebVerifyEntry{
			Source:       entry.Source,
			Host:         entry.Host,
			Verified:     entry.Cookie != "",
			VerifiedAt:   entry.VerifiedAt,
			ChallengedAt: entry.ChallengedAt,
		})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Source < out[j].Source })
	return out
}

var webVerifyBodyMarkers = []string{
	"<title>Just a moment...</title>",
	"cf-browser-verification",
	"cf_chl_opt",
	"cf-challenge",
	"Attention Required! | Cloudflare",
	"Enable JavaScript and cookies to continue",
	"challenge-platform",
}

func webVerifyChallengeBody(body []byte) bool {
	if len(body) == 0 || len(body) > 512<<10 {
		return false
	}
	text := string(body)
	for _, marker := range webVerifyBodyMarkers {
		if strings.Contains(text, marker) {
			return true
		}
	}
	return false
}

func webVerifyChallengeResponse(response HTTPResponse) bool {
	if response.Status != 403 && response.Status != 429 && response.Status != 503 {
		return false
	}
	for key, values := range response.Header {
		if !strings.EqualFold(key, "server") {
			continue
		}
		for _, value := range values {
			if strings.Contains(strings.ToLower(value), "cloudflare") {
				return true
			}
		}
	}
	return webVerifyChallengeBody(response.Body)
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
// 请求依旧拿到验证页。站源自己带了 Cookie 时不改它的 UA。
func webVerifyHeaders(source, address string, header map[string]string) map[string]string {
	cookie, userAgent := webVerify.credentials(source, address)
	if cookie == "" && userAgent == "" {
		return header
	}
	clone := make(map[string]string, len(header)+2)
	for key, value := range header {
		clone[key] = value
	}
	injected := false
	if cookie != "" && !webVerifyHeaderKey(clone, "cookie") {
		clone["Cookie"] = cookie
		injected = true
	}
	if userAgent != "" && (injected || !webVerifyHeaderKey(clone, "user-agent")) {
		webVerifySetHeader(clone, "User-Agent", userAgent)
	}
	return clone
}

func (engine *nativeEngine) webVerifyStatus() map[string]any {
	return map[string]any{"items": webVerify.status()}
}

func (engine *nativeEngine) webVerifyRegister(input webVerifyRegisterRequest) (map[string]any, error) {
	host := strings.TrimSpace(input.Host)
	if host == "" {
		host = webVerifyHost(input.URL)
	}
	if err := webVerify.register(input.Source, host, input.Cookie, input.UserAgent); err != nil {
		return nil, err
	}
	return engine.webVerifyStatus(), nil
}
