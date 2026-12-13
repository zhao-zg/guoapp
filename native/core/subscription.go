package core

import (
	"context"
	"crypto/sha1"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

const (
	subscriptionBytes        = 4 << 20
	subscriptionFile         = "subscription.json"
	subscriptionHistoryFile  = "subscription-history.json"
	subscriptionHistoryLimit = 10
	subscriptionGroup        = "subscription"
	subscriptionGroupCN      = "订阅站源"

	subscriptionProbeConcurrency = 32
	subscriptionProbeTimeout     = 8 * time.Second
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

type nativeSubscriptionHistoryEntry struct {
	URL            string `json:"url"`
	UpdatedAt      string `json:"updatedAt,omitempty"`
	SupportedCount int    `json:"supportedCount"`
	SkippedCount   int    `json:"skippedCount"`
	Current        bool   `json:"current"`
}

type nativeSubscriptionStatus struct {
	URL            string                           `json:"url"`
	UpdatedAt      string                           `json:"updatedAt,omitempty"`
	SupportedCount int                              `json:"supportedCount"`
	SkippedCount   int                              `json:"skippedCount"`
	Sites          []nativeSubscriptionSite         `json:"sites"`
	History        []nativeSubscriptionHistoryEntry `json:"history,omitempty"`
	Sources        []nativeSourceInfo               `json:"sources,omitempty"`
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

func (engine *nativeEngine) subscriptionProbeSites(ctx context.Context, sites []subscriptionSite) []subscriptionSite {
	return subscriptionProbeSites(ctx, engine.downloader.client, sites)
}

func subscriptionProbeSites(ctx context.Context, client *http.Client, sites []subscriptionSite) []subscriptionSite {
	out := make([]subscriptionSite, len(sites))
	copy(out, sites)
	semaphore := make(chan struct{}, subscriptionProbeConcurrency)
	var group sync.WaitGroup
	for index := range out {
		site := &out[index]
		if !site.Supported || site.Kind != "cms" {
			continue
		}
		group.Add(1)
		go func(site *subscriptionSite) {
			defer group.Done()
			semaphore <- struct{}{}
			defer func() { <-semaphore }()
			if err := probeSubscriptionSite(ctx, client, *site); err != nil {
				if errors.Is(err, context.Canceled) {
					return
				}
				site.Supported = false
				site.Reason = "接口不可用：" + subscriptionProbeReason(err)
			}
		}(site)
	}
	group.Wait()
	return out
}

func probeSubscriptionSite(ctx context.Context, client *http.Client, site subscriptionSite) error {
	listErr := probeSubscriptionPage(ctx, client, site.API, map[string]string{"ac": "list"})
	if listErr == nil {
		return nil
	}
	if subscriptionProbeUnreachable(listErr) {
		return listErr
	}
	videoErr := probeSubscriptionPage(ctx, client, site.API, map[string]string{"ac": "videolist", "pg": "1"})
	if videoErr == nil {
		return nil
	}
	return listErr
}

func subscriptionProbeUnreachable(err error) bool {
	if errors.Is(err, context.DeadlineExceeded) || errors.Is(err, context.Canceled) {
		return true
	}
	var urlError *url.Error
	if errors.As(err, &urlError) && urlError.Timeout() {
		return true
	}
	var dnsError *net.DNSError
	if errors.As(err, &dnsError) {
		return true
	}
	var operationError *net.OpError
	if errors.As(err, &operationError) {
		return true
	}
	return false
}

func probeSubscriptionPage(ctx context.Context, client *http.Client, api string, params map[string]string) error {
	address := cmsAPI(api, params)
	if address == "" {
		return errors.New("接口地址为空")
	}
	probeCtx, cancel := context.WithTimeout(ctx, subscriptionProbeTimeout)
	defer cancel()
	request, err := http.NewRequestWithContext(probeCtx, http.MethodGet, address, nil)
	if err != nil {
		return err
	}
	request.Header.Set("User-Agent", cmsUserAgent)
	request.Header.Set("Accept", "application/json, text/xml, */*")
	response, err := client.Do(request)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	body, err := io.ReadAll(io.LimitReader(response.Body, subscriptionBytes))
	if err != nil {
		return err
	}
	if response.StatusCode >= http.StatusBadRequest {
		return fmt.Errorf("接口返回 HTTP %d", response.StatusCode)
	}
	page, err := decodeCMSPage(body)
	if err != nil {
		return errors.New("接口返回网页或异常数据")
	}
	if len(page.Classes) == 0 {
		return errors.New("接口没有返回分类")
	}
	return nil
}

func subscriptionProbeReason(err error) string {
	message := err.Error()
	switch {
	case errors.Is(err, context.DeadlineExceeded), strings.Contains(message, "deadline exceeded"), strings.Contains(message, "timeout"):
		return "连接超时"
	case strings.Contains(message, "HTTP "):
		return message
	case strings.Contains(message, "网页"), strings.Contains(message, "分类"), strings.Contains(message, "JSON"):
		return message
	case strings.Contains(message, "no such host"):
		return "域名无法解析"
	default:
		return "无法连接"
	}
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

func subscriptionHistoryIndex(entries []subscriptionConfig, address string) int {
	for index, entry := range entries {
		if entry.URL == address {
			return index
		}
	}
	return -1
}

func subscriptionHistoryAdd(entries []subscriptionConfig, config subscriptionConfig) []subscriptionConfig {
	out := make([]subscriptionConfig, 0, len(entries)+1)
	out = append(out, config)
	for _, entry := range entries {
		if entry.URL == config.URL {
			continue
		}
		out = append(out, entry)
	}
	if len(out) > subscriptionHistoryLimit {
		out = out[:subscriptionHistoryLimit]
	}
	return out
}

func subscriptionHistoryMoveFront(entries []subscriptionConfig, address string) []subscriptionConfig {
	index := subscriptionHistoryIndex(entries, address)
	if index <= 0 {
		return entries
	}
	out := make([]subscriptionConfig, 0, len(entries))
	out = append(out, entries[index])
	out = append(out, entries[:index]...)
	out = append(out, entries[index+1:]...)
	return out
}

func subscriptionHistoryRemove(entries []subscriptionConfig, address string) []subscriptionConfig {
	out := make([]subscriptionConfig, 0, len(entries))
	for _, entry := range entries {
		if entry.URL == address {
			continue
		}
		out = append(out, entry)
	}
	return out
}

func subscriptionHistoryStatusOf(entries []subscriptionConfig, current *subscriptionConfig) []nativeSubscriptionHistoryEntry {
	result := make([]nativeSubscriptionHistoryEntry, 0, len(entries))
	for _, entry := range entries {
		item := nativeSubscriptionHistoryEntry{
			URL:       entry.URL,
			UpdatedAt: entry.UpdatedAt,
			Current:   current != nil && entry.URL == current.URL,
		}
		for _, site := range entry.Sites {
			if site.Supported {
				item.SupportedCount++
			} else {
				item.SkippedCount++
			}
		}
		result = append(result, item)
	}
	return result
}

func (engine *nativeEngine) subscriptionHistoryPath() string {
	if engine.directory == "" {
		return ""
	}
	return filepath.Join(engine.directory, subscriptionHistoryFile)
}

func (engine *nativeEngine) subscriptionHistoryEnsureLoaded() {
	subscriptionMu.Lock()
	defer subscriptionMu.Unlock()
	if engine.subscriptionHistoryLoaded {
		return
	}
	engine.subscriptionHistoryLoaded = true
	path := engine.subscriptionHistoryPath()
	if path == "" {
		return
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return
	}
	var entries []subscriptionConfig
	if err := json.Unmarshal(raw, &entries); err != nil {
		return
	}
	loaded := make([]subscriptionConfig, 0, subscriptionHistoryLimit)
	for _, entry := range entries {
		entry.URL = strings.TrimSpace(entry.URL)
		if entry.URL == "" {
			continue
		}
		entry.Sites = classifySubscriptionSites(entry.Sites)
		loaded = append(loaded, entry)
		if len(loaded) >= subscriptionHistoryLimit {
			break
		}
	}
	engine.subscriptionHistory = loaded
}

func (engine *nativeEngine) subscriptionHistorySaveLocked() {
	path := engine.subscriptionHistoryPath()
	if path == "" {
		return
	}
	if encoded, err := json.MarshalIndent(engine.subscriptionHistory, "", "  "); err == nil {
		_ = os.WriteFile(path, encoded, 0o600)
	}
}

func (engine *nativeEngine) subscriptionHistoryRemember(config subscriptionConfig) {
	engine.subscriptionHistoryEnsureLoaded()
	subscriptionMu.Lock()
	defer subscriptionMu.Unlock()
	engine.subscriptionHistory = subscriptionHistoryAdd(engine.subscriptionHistory, config)
	engine.subscriptionHistorySaveLocked()
}

func (engine *nativeEngine) subscriptionHistoryTouch(address string) {
	engine.subscriptionHistoryEnsureLoaded()
	subscriptionMu.Lock()
	defer subscriptionMu.Unlock()
	engine.subscriptionHistory = subscriptionHistoryMoveFront(engine.subscriptionHistory, address)
	engine.subscriptionHistorySaveLocked()
}

func (engine *nativeEngine) subscriptionHistorySeed() {
	engine.subscriptionEnsureLoaded()
	engine.subscriptionHistoryEnsureLoaded()
	subscriptionMu.Lock()
	current := engine.subscription
	if current == nil || subscriptionHistoryIndex(engine.subscriptionHistory, current.URL) >= 0 {
		subscriptionMu.Unlock()
		return
	}
	config := *current
	subscriptionMu.Unlock()
	engine.subscriptionHistoryRemember(config)
}

func (engine *nativeEngine) subscriptionStatusWithHistory(config *subscriptionConfig) nativeSubscriptionStatus {
	engine.subscriptionHistoryEnsureLoaded()
	subscriptionMu.Lock()
	status := nativeSubscriptionStatus{}
	if config != nil {
		status = subscriptionStatusOf(config)
	}
	status.History = subscriptionHistoryStatusOf(engine.subscriptionHistory, config)
	subscriptionMu.Unlock()
	status.Sources = engine.sourceList()
	return status
}

func (engine *nativeEngine) subscriptionStatus() nativeSubscriptionStatus {
	engine.subscriptionEnsureLoaded()
	engine.subscriptionHistorySeed()
	subscriptionMu.Lock()
	current := engine.subscription
	subscriptionMu.Unlock()
	return engine.subscriptionStatusWithHistory(current)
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
		Sites:     engine.subscriptionProbeSites(ctx, classifySubscriptionSites(document.Sites)),
	}
	if err := engine.applySubscription(config); err != nil {
		return nativeSubscriptionStatus{}, err
	}
	engine.subscriptionHistoryRemember(*config)
	return engine.subscriptionStatusWithHistory(config), nil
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

func (engine *nativeEngine) subscriptionSwitch(address string) (nativeSubscriptionStatus, error) {
	address = strings.TrimSpace(address)
	engine.subscriptionHistoryEnsureLoaded()
	subscriptionMu.Lock()
	index := subscriptionHistoryIndex(engine.subscriptionHistory, address)
	var entry subscriptionConfig
	if index >= 0 {
		entry = engine.subscriptionHistory[index]
	}
	subscriptionMu.Unlock()
	if index < 0 {
		return nativeSubscriptionStatus{}, errors.New("历史订阅里没有这个地址")
	}
	config := &subscriptionConfig{
		URL:       entry.URL,
		UpdatedAt: entry.UpdatedAt,
		Sites:     classifySubscriptionSites(entry.Sites),
	}
	if err := engine.applySubscription(config); err != nil {
		return nativeSubscriptionStatus{}, err
	}
	engine.subscriptionHistoryTouch(address)
	return engine.subscriptionStatusWithHistory(config), nil
}

func (engine *nativeEngine) subscriptionForget(address string) (nativeSubscriptionStatus, error) {
	address = strings.TrimSpace(address)
	engine.subscriptionHistoryEnsureLoaded()
	subscriptionMu.Lock()
	engine.subscriptionHistory = subscriptionHistoryRemove(engine.subscriptionHistory, address)
	engine.subscriptionHistorySaveLocked()
	current := engine.subscription
	subscriptionMu.Unlock()
	if current != nil && strings.TrimSpace(current.URL) == address {
		return engine.subscriptionClear()
	}
	return engine.subscriptionStatus(), nil
}

func (engine *nativeEngine) subscriptionClear() (nativeSubscriptionStatus, error) {
	engine.subscriptionEnsureLoaded()
	engine.subscriptionHistoryEnsureLoaded()
	subscriptionMu.Lock()
	current := engine.subscription
	engine.subscription = nil
	subscriptionMu.Unlock()
	if current != nil {
		unregisterSubscriptionSites(current.Sites)
	}
	if path := engine.subscriptionPath(); path != "" {
		_ = os.Remove(path)
	}
	return engine.subscriptionStatusWithHistory(nil), nil
}

func (engine *nativeEngine) applySubscription(config *subscriptionConfig) error {
	engine.subscriptionEnsureLoaded()
	subscriptionMu.Lock()
	previous := engine.subscription
	engine.subscription = config
	subscriptionMu.Unlock()
	if previous != nil {
		unregisterSubscriptionSites(previous.Sites)
	}
	registerSubscriptionSites(config.Sites)
	if path := engine.subscriptionPath(); path != "" {
		if encoded, err := json.MarshalIndent(config, "", "  "); err == nil {
			_ = os.WriteFile(path, encoded, 0o600)
		}
	}
	return nil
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
