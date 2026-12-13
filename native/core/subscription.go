package core

import (
	"context"
	"crypto/sha1"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

const (
	subscriptionBytes   = 4 << 20
	subscriptionFile    = "subscription.json"
	subscriptionGroup   = "subscription"
	subscriptionGroupCN = "订阅站源"
)

var subscriptionUserAgents = []string{
	"okhttp/3.12.11",
	"Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36",
}

var subscriptionMu sync.Mutex

type subscriptionType int

func (value *subscriptionType) UnmarshalJSON(data []byte) error {
	text := strings.Trim(strings.TrimSpace(string(data)), `"`)
	if text == "" || text == "null" {
		*value = 0
		return nil
	}
	*value = subscriptionType(cmsNumeric(text))
	return nil
}

type subscriptionSite struct {
	Key       string           `json:"key"`
	Name      string           `json:"name"`
	Type      subscriptionType `json:"type"`
	API       string           `json:"api"`
	Ext       json.RawMessage  `json:"ext,omitempty"`
	PlayURL   string           `json:"playUrl,omitempty"`
	Kind      string           `json:"kind,omitempty"`
	Supported bool             `json:"supported"`
	Reason    string           `json:"reason,omitempty"`
}

type subscriptionConfig struct {
	URL       string             `json:"url"`
	UpdatedAt string             `json:"updatedAt,omitempty"`
	Sites     []subscriptionSite `json:"sites"`
}

type subscriptionDocument struct {
	Sites []subscriptionSite `json:"sites"`
}

type nativeSubscriptionSite struct {
	Key       string `json:"key"`
	Name      string `json:"name"`
	Type      int    `json:"type"`
	API       string `json:"api"`
	Kind      string `json:"kind"`
	Supported bool   `json:"supported"`
	Reason    string `json:"reason,omitempty"`
}

type nativeSubscriptionStatus struct {
	URL            string                   `json:"url"`
	UpdatedAt      string                   `json:"updatedAt,omitempty"`
	SupportedCount int                      `json:"supportedCount"`
	SkippedCount   int                      `json:"skippedCount"`
	Sites          []nativeSubscriptionSite `json:"sites"`
	Sources        []nativeSourceInfo       `json:"sources,omitempty"`
}

func classifySubscriptionSite(site subscriptionSite) (string, bool, string) {
	api := strings.TrimSpace(site.API)
	lower := strings.ToLower(api)
	path := lower
	if index := strings.Index(lower, "?"); index >= 0 {
		path = lower[:index]
	}
	switch {
	case api == "":
		return "", false, "接口地址为空"
	case strings.HasPrefix(lower, "csp_"):
		return "java", false, "jar 爬虫站源，本版本不支持"
	case strings.HasSuffix(path, ".js"):
		return "js", false, "JS 规则站源，本版本不支持"
	case strings.HasSuffix(path, ".py"):
		return "python", false, "Python 爬虫站源，本版本不支持"
	case !strings.HasPrefix(lower, "http://") && !strings.HasPrefix(lower, "https://"):
		return "", false, "接口地址不是 http/https"
	}
	switch int(site.Type) {
	case 0, 1, 4:
		return "cms", true, ""
	}
	return "", false, fmt.Sprintf("站源类型 %d 不支持", int(site.Type))
}

func subscriptionSiteName(site subscriptionSite) string {
	if name := strings.TrimSpace(site.Name); name != "" {
		return name
	}
	if key := strings.TrimSpace(site.Key); key != "" {
		return key
	}
	return "订阅站源"
}

func subscriptionSourceID(site subscriptionSite) string {
	key := strings.TrimSpace(site.Key)
	if key == "" {
		key = strings.TrimSpace(site.Name)
	}
	sum := sha1.Sum([]byte(key + "|" + strings.TrimSpace(site.API)))
	return "sub_" + hex.EncodeToString(sum[:6])
}

func classifySubscriptionSites(sites []subscriptionSite) []subscriptionSite {
	out := make([]subscriptionSite, 0, len(sites))
	for _, site := range sites {
		kind, supported, reason := classifySubscriptionSite(site)
		site.Kind = kind
		site.Supported = supported
		site.Reason = reason
		out = append(out, site)
	}
	return out
}

func registerSubscriptionSites(sites []subscriptionSite) []string {
	ids := make([]string, 0, len(sites))
	seen := map[string]bool{}
	for _, site := range sites {
		if !site.Supported {
			continue
		}
		id := subscriptionSourceID(site)
		if seen[id] {
			continue
		}
		seen[id] = true
		siteCopy := site
		api := strings.TrimSpace(siteCopy.API)
		var aliases []string
		if parsed, err := url.Parse(api); err == nil && parsed.Hostname() != "" {
			aliases = []string{strings.ToLower(parsed.Hostname())}
		}
		Unregister(id)
		Register(SourceDescriptor{
			ID:             id,
			Name:           subscriptionSiteName(siteCopy),
			Description:    "订阅站源",
			Group:          subscriptionGroup,
			GroupName:      subscriptionGroupCN,
			Aliases:        aliases,
			BaseURL:        api,
			SkipVIPPrompt:  true,
			NoHostRotation: true,
			ValidCategory:  validSubscriptionCategory,
		}, func(host Host) Provider {
			return &cmsProvider{id: id, site: siteCopy, host: host}
		})
		ids = append(ids, id)
	}
	return ids
}

func validSubscriptionCategory(category string) bool {
	return strings.TrimSpace(category) != ""
}

func unregisterSubscriptionSites(sites []subscriptionSite) {
	for _, site := range sites {
		if !site.Supported {
			continue
		}
		Unregister(subscriptionSourceID(site))
	}
}

func subscriptionStatusOf(config *subscriptionConfig) nativeSubscriptionStatus {
	status := nativeSubscriptionStatus{URL: config.URL, UpdatedAt: config.UpdatedAt}
	for _, site := range config.Sites {
		entry := nativeSubscriptionSite{
			Key: site.Key, Name: subscriptionSiteName(site), Type: int(site.Type),
			API: site.API, Kind: site.Kind, Supported: site.Supported, Reason: site.Reason,
		}
		status.Sites = append(status.Sites, entry)
		if site.Supported {
			status.SupportedCount++
		} else {
			status.SkippedCount++
		}
	}
	return status
}

func (engine *nativeEngine) subscriptionPath() string {
	if engine.directory == "" {
		return ""
	}
	return filepath.Join(engine.directory, subscriptionFile)
}

func (engine *nativeEngine) subscriptionEnsureLoaded() {
	subscriptionMu.Lock()
	defer subscriptionMu.Unlock()
	if engine.subscriptionLoaded {
		return
	}
	engine.subscriptionLoaded = true
	path := engine.subscriptionPath()
	if path == "" {
		return
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return
	}
	var config subscriptionConfig
	if err := json.Unmarshal(raw, &config); err != nil {
		return
	}
	config.Sites = classifySubscriptionSites(config.Sites)
	registerSubscriptionSites(config.Sites)
	engine.subscription = &config
}

func (engine *nativeEngine) subscriptionStatus() nativeSubscriptionStatus {
	engine.subscriptionEnsureLoaded()
	subscriptionMu.Lock()
	defer subscriptionMu.Unlock()
	if engine.subscription == nil {
		return nativeSubscriptionStatus{}
	}
	status := subscriptionStatusOf(engine.subscription)
	status.Sources = engine.sourceList()
	return status
}

func (engine *nativeEngine) subscriptionImport(ctx context.Context, address string) (nativeSubscriptionStatus, error) {
	address = strings.TrimSpace(address)
	parsed, err := url.Parse(address)
	if err != nil || parsed.Host == "" {
		return nativeSubscriptionStatus{}, errors.New("订阅地址无效，需要以 http:// 或 https:// 开头")
	}
	if !strings.EqualFold(parsed.Scheme, "http") && !strings.EqualFold(parsed.Scheme, "https") {
		return nativeSubscriptionStatus{}, errors.New("订阅地址无效，需要以 http:// 或 https:// 开头")
	}
	body, err := engine.fetchSubscription(ctx, address)
	if err != nil {
		return nativeSubscriptionStatus{}, fmt.Errorf("订阅拉取失败：%w", err)
	}
	var document subscriptionDocument
	if err := json.Unmarshal(body, &document); err != nil {
		return nativeSubscriptionStatus{}, errors.New("订阅不是可识别的 JSON 配置（需要 sites 列表）")
	}
	if len(document.Sites) == 0 {
		return nativeSubscriptionStatus{}, errors.New("订阅里没有站点")
	}
	config := &subscriptionConfig{
		URL:       address,
		UpdatedAt: time.Now().UTC().Format(time.RFC3339),
		Sites:     classifySubscriptionSites(document.Sites),
	}
	status, err := engine.applySubscription(config)
	if err != nil {
		return nativeSubscriptionStatus{}, err
	}
	return status, nil
}

func (engine *nativeEngine) subscriptionRefresh(ctx context.Context) (nativeSubscriptionStatus, error) {
	engine.subscriptionEnsureLoaded()
	subscriptionMu.Lock()
	current := engine.subscription
	subscriptionMu.Unlock()
	if current == nil || strings.TrimSpace(current.URL) == "" {
		return nativeSubscriptionStatus{}, errors.New("还没有订阅，先填地址导入")
	}
	return engine.subscriptionImport(ctx, current.URL)
}

func (engine *nativeEngine) subscriptionClear() (nativeSubscriptionStatus, error) {
	engine.subscriptionEnsureLoaded()
	subscriptionMu.Lock()
	current := engine.subscription
	subscriptionMu.Unlock()
	if current == nil {
		return nativeSubscriptionStatus{Sources: engine.sourceList()}, nil
	}
	unregisterSubscriptionSites(current.Sites)
	subscriptionMu.Lock()
	engine.subscription = nil
	subscriptionMu.Unlock()
	if path := engine.subscriptionPath(); path != "" {
		_ = os.Remove(path)
	}
	return nativeSubscriptionStatus{Sources: engine.sourceList()}, nil
}

func (engine *nativeEngine) applySubscription(config *subscriptionConfig) (nativeSubscriptionStatus, error) {
	engine.subscriptionEnsureLoaded()
	subscriptionMu.Lock()
	previous := engine.subscription
	engine.subscription = config
	subscriptionMu.Unlock()
	if previous != nil {
		unregisterSubscriptionSites(previous.Sites)
	}
	registerSubscriptionSites(config.Sites)
	status := subscriptionStatusOf(config)
	if path := engine.subscriptionPath(); path != "" {
		if encoded, err := json.MarshalIndent(config, "", "  "); err == nil {
			_ = os.WriteFile(path, encoded, 0o600)
		}
	}
	status.Sources = engine.sourceList()
	return status, nil
}

func (engine *nativeEngine) fetchSubscription(ctx context.Context, address string) ([]byte, error) {
	var lastErr error
	for _, userAgent := range subscriptionUserAgents {
		body, err := engine.fetchSubscriptionWithAgent(ctx, address, userAgent)
		if err == nil {
			return cleanSubscriptionJSON(body), nil
		}
		lastErr = err
	}
	if lastErr == nil {
		lastErr = errors.New("订阅请求失败")
	}
	return nil, lastErr
}

func (engine *nativeEngine) fetchSubscriptionWithAgent(ctx context.Context, address, userAgent string) ([]byte, error) {
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, address, nil)
	if err != nil {
		return nil, err
	}
	request.Header.Set("User-Agent", userAgent)
	response, err := engine.downloader.client.Do(request)
	if err != nil {
		return nil, err
	}
	defer response.Body.Close()
	if response.StatusCode < 200 || response.StatusCode >= 300 {
		return nil, fmt.Errorf("HTTP %d", response.StatusCode)
	}
	return readLimitedBody(response.Body, subscriptionBytes)
}

func cleanSubscriptionJSON(raw []byte) []byte {
	text := strings.TrimPrefix(strings.TrimSpace(string(raw)), "\ufeff")
	text = strings.TrimSpace(text)
	if text == "" {
		return []byte(text)
	}
	var builder strings.Builder
	builder.Grow(len(text))
	inString := false
	escaped := false
	for index := 0; index < len(text); index++ {
		char := text[index]
		if inString {
			builder.WriteByte(char)
			switch {
			case escaped:
				escaped = false
			case char == '\\':
				escaped = true
			case char == '"':
				inString = false
			}
			continue
		}
		if char == '"' {
			inString = true
			builder.WriteByte(char)
			continue
		}
		if char == '/' && index+1 < len(text) {
			if text[index+1] == '/' {
				for index < len(text) && text[index] != '\n' {
					index++
				}
				builder.WriteByte('\n')
				continue
			}
			if text[index+1] == '*' {
				index += 2
				for index+1 < len(text) && !(text[index] == '*' && text[index+1] == '/') {
					index++
				}
				index++
				continue
			}
		}
		builder.WriteByte(char)
	}
	return []byte(builder.String())
}
