package core

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"golang.org/x/net/publicsuffix"
	"net/netip"
	"net/url"
	"path"
	"regexp"
	"slices"
	"strings"
	"sync"
)

type publicNetworkOnlyKey struct{}
type redirectValidatorKey struct{}

type publicNetworkGuard struct {
	mu      sync.Mutex
	proxies map[string]bool
}

func (guard *publicNetworkGuard) allowProxy(address string) {
	if address == "" {
		return
	}
	guard.mu.Lock()
	if guard.proxies == nil {
		guard.proxies = map[string]bool{}
	}
	guard.proxies[strings.ToLower(address)] = true
	guard.mu.Unlock()
}

func (guard *publicNetworkGuard) isAllowedProxy(address string) bool {
	guard.mu.Lock()
	defer guard.mu.Unlock()
	return guard.proxies[strings.ToLower(address)]
}

var (
	dynamicURLPattern      = regexp.MustCompile(`(?i)\b(https?)://([a-z0-9](?:[a-z0-9.-]*[a-z0-9])?)(?::(\d{1,5}))?(?:[/?#"'\\\s<>]|$)`)
	reservedDynamicDomains = map[string]bool{
		"localhost":   true,
		"local":       true,
		"localdomain": true,
		"internal":    true,
		"intranet":    true,
		"corp":        true,
		"home":        true,
		"lan":         true,
		"arpa":        true,
		"invalid":     true,
		"test":        true,
		"example":     true,
	}
	sensitiveRedirectHeaders = []string{
		"Authorization",
		"Cookie",
		"Proxy-Authorization",
		"X-Preview-Token",
	}
)

func (cfg *ModuleDynamicHosts) effectiveMax() int {
	if cfg == nil || cfg.Max <= 0 {
		return dynamicHostsDefaultMax
	}
	return cfg.Max
}

func (cfg *ModuleDynamicHosts) httpsOnly() bool {
	return cfg == nil || cfg.HTTPSOnly == nil || *cfg.HTTPSOnly
}

func (cfg *ModuleDynamicHosts) fingerprint() string {
	if cfg == nil {
		return ""
	}
	sources := slices.Clone(cfg.Sources)
	slices.Sort(sources)
	payload, _ := json.Marshal(struct {
		Mode              string   `json:"mode"`
		Sources           []string `json:"sources"`
		Max               int      `json:"max"`
		HTTPSOnly         bool     `json:"httpsOnly"`
		IncludeSubdomains bool     `json:"includeSubdomains"`
	}{
		Mode:              cfg.Mode,
		Sources:           sources,
		Max:               cfg.effectiveMax(),
		HTTPSOnly:         cfg.httpsOnly(),
		IncludeSubdomains: cfg.IncludeSubdomains,
	})
	sum := sha256.Sum256(payload)
	return hex.EncodeToString(sum[:])
}

func validateDynamicHosts(manifest *ModuleManifest) error {
	cfg := manifest.DynamicHosts
	if cfg == nil {
		return nil
	}
	if manifest.API < 2 {
		return errors.New("dynamicHosts 需要模块接口版本 2")
	}
	cfg.Mode = strings.ToLower(strings.TrimSpace(cfg.Mode))
	if cfg.Mode != dynamicHostModeDiscovered && cfg.Mode != dynamicHostModeScript {
		return fmt.Errorf("不支持的 dynamicHosts.mode %q", cfg.Mode)
	}
	if cfg.Max < 0 || cfg.Max > dynamicHostsMaxLimit {
		return fmt.Errorf("dynamicHosts.max 须在 1 到 %d 之间", dynamicHostsMaxLimit)
	}
	if cfg.Mode == dynamicHostModeScript {
		if len(cfg.Sources) > 0 {
			return errors.New("dynamicHosts 的 script 模式不能声明 sources")
		}
		return nil
	}
	if len(cfg.Sources) == 0 {
		return errors.New("dynamicHosts 的 discovered 模式须声明至少一个 sources")
	}
	normalized := make([]string, 0, len(cfg.Sources))
	seen := map[string]bool{}
	for _, raw := range cfg.Sources {
		entry, err := normalizeDynamicSource(raw, manifest.Hosts, cfg.httpsOnly())
		if err != nil {
			return err
		}
		if !seen[entry] {
			seen[entry] = true
			normalized = append(normalized, entry)
		}
	}
	cfg.Sources = normalized
	return nil
}

func normalizeDynamicSource(raw string, staticHosts []string, httpsOnly bool) (string, error) {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return "", errors.New("dynamicHosts.sources 包含空项")
	}
	if strings.Contains(trimmed, "://") {
		parsed, err := url.Parse(trimmed)
		if err != nil || parsed.User != nil || parsed.Hostname() == "" || parsed.RawQuery != "" || parsed.Fragment != "" {
			return "", fmt.Errorf("dynamicHosts.sources 地址无效：%s", raw)
		}
		scheme := strings.ToLower(parsed.Scheme)
		if scheme != "https" && (httpsOnly || scheme != "http") {
			return "", fmt.Errorf("dynamicHosts.sources 协议不允许：%s", raw)
		}
		host := strings.ToLower(strings.TrimSuffix(parsed.Hostname(), "."))
		if !staticHostsAllow(staticHosts, host) {
			return "", fmt.Errorf("dynamicHosts.sources 中的 %s 须同时声明在 hosts 中", host)
		}
		if port := parsed.Port(); port != "" && !isStandardPort(scheme, port) {
			return "", fmt.Errorf("dynamicHosts.sources 不支持非标准端口：%s", raw)
		}
		if hasDotPathSegment(parsed.Path) {
			return "", fmt.Errorf("dynamicHosts.sources 路径无效：%s", raw)
		}
		canonical := scheme + "://" + host
		if parsed.Path != "" {
			canonical += parsed.Path
		}
		return canonical, nil
	}
	pattern := strings.ToLower(strings.TrimSuffix(trimmed, "."))
	if strings.ContainsAny(pattern, "/:?# \t\r\n") {
		return "", fmt.Errorf("dynamicHosts.sources 格式无效：%s", raw)
	}
	if !staticHostsCoverPattern(staticHosts, pattern) {
		return "", fmt.Errorf("dynamicHosts.sources 中的 %s 须同时声明在 hosts 中", pattern)
	}
	return pattern, nil
}

func hasDotPathSegment(rawPath string) bool {
	for _, segment := range strings.Split(rawPath, "/") {
		if segment == "." || segment == ".." {
			return true
		}
	}
	return false
}

func isStandardPort(scheme, port string) bool {
	if port == "" {
		return true
	}
	return (scheme == "https" && port == "443") || (scheme == "http" && port == "80")
}

func staticHostsAllow(patterns []string, host string) bool {
	host = strings.ToLower(strings.TrimSuffix(strings.TrimSpace(host), "."))
	if host == "" {
		return false
	}
	for _, pattern := range patterns {
		pattern = strings.ToLower(strings.TrimSuffix(strings.TrimSpace(pattern), "."))
		if pattern == "*" {
			return true
		}
		if suffix, wildcard := strings.CutPrefix(pattern, "*"); wildcard && strings.HasPrefix(suffix, ".") && strings.HasSuffix(host, suffix) && len(host) > len(suffix) {
			return true
		}
		if pattern != "" && pattern == host {
			return true
		}
	}
	return false
}

func staticHostsCoverPattern(staticHosts []string, sourcePattern string) bool {
	if suffix, wildcard := strings.CutPrefix(sourcePattern, "*"); wildcard {
		if !strings.HasPrefix(suffix, ".") || len(suffix) <= 1 || strings.Contains(suffix, "*") {
			return false
		}
		for _, hostPattern := range staticHosts {
			hostPattern = strings.ToLower(strings.TrimSuffix(strings.TrimSpace(hostPattern), "."))
			if hostPattern == "*" {
				return true
			}
			hostSuffix, hostWildcard := strings.CutPrefix(hostPattern, "*")
			if hostWildcard && strings.HasPrefix(hostSuffix, ".") && (suffix == hostSuffix || strings.HasSuffix(suffix, hostSuffix)) {
				return true
			}
		}
		return false
	}
	return !strings.Contains(sourcePattern, "*") && staticHostsAllow(staticHosts, sourcePattern)
}

func sourceMatchesURL(sources []string, rawURL string) bool {
	parsed, err := url.Parse(strings.TrimSpace(rawURL))
	if err != nil || parsed.Hostname() == "" {
		return false
	}
	scheme := strings.ToLower(parsed.Scheme)
	host := strings.ToLower(strings.TrimSuffix(parsed.Hostname(), "."))
	port := parsed.Port()
	if !isStandardPort(scheme, port) {
		return false
	}
	cleanTargetPath := path.Clean("/" + parsed.Path)
	if strings.HasSuffix(parsed.Path, "/") && !strings.HasSuffix(cleanTargetPath, "/") {
		cleanTargetPath += "/"
	}
	for _, source := range sources {
		if strings.Contains(source, "://") {
			rule, err := url.Parse(source)
			if err != nil {
				continue
			}
			if !strings.EqualFold(rule.Scheme, scheme) || !strings.EqualFold(rule.Hostname(), host) {
				continue
			}
			if rule.Path == "" {
				return true
			}
			if strings.HasSuffix(rule.Path, "/") {
				if strings.HasPrefix(cleanTargetPath, rule.Path) {
					return true
				}
			} else if cleanTargetPath == rule.Path {
				return true
			}
			continue
		}
		if staticHostsAllow([]string{source}, host) {
			return true
		}
	}
	return false
}

func normalizeDynamicHost(raw string) (string, error) {
	host := strings.ToLower(strings.TrimSuffix(strings.TrimSpace(raw), "."))
	if host == "" || len(host) > 253 {
		return "", errors.New("动态域名无效")
	}
	if strings.ContainsAny(host, " \t\r\n/:?#*@[]") {
		return "", fmt.Errorf("动态域名格式无效：%s", raw)
	}
	if _, err := netip.ParseAddr(host); err == nil {
		return "", fmt.Errorf("动态域名不能使用 IP 地址：%s", raw)
	}
	labels := strings.Split(host, ".")
	if len(labels) < 2 {
		return "", fmt.Errorf("动态域名须包含完整域名后缀：%s", raw)
	}
	for _, label := range labels {
		if len(label) == 0 || len(label) > 63 || label[0] == '-' || label[len(label)-1] == '-' {
			return "", fmt.Errorf("动态域名格式无效：%s", raw)
		}
		for index := 0; index < len(label); index++ {
			ch := label[index]
			if !((ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch == '-') {
				return "", fmt.Errorf("动态域名包含非法字符：%s", raw)
			}
		}
	}
	if reservedDynamicDomains[labels[len(labels)-1]] {
		return "", fmt.Errorf("动态域名不能使用保留后缀：%s", raw)
	}
	suffix, icann := publicsuffix.PublicSuffix(host)
	if !icann && !strings.Contains(suffix, ".") {
		return "", fmt.Errorf("动态域名必须使用公网顶级域名：%s", raw)
	}
	etld1, err := publicsuffix.EffectiveTLDPlusOne(host)
	if err != nil || etld1 == "" {
		return "", fmt.Errorf("动态域名不能是公共后缀：%s", raw)
	}
	return host, nil
}

func dynamicHostScope(host string, includeSubdomains bool) string {
	if !includeSubdomains {
		return host
	}
	if trimmed, ok := strings.CutPrefix(host, "www."); ok {
		if _, err := normalizeDynamicHost(trimmed); err == nil {
			return trimmed
		}
	}
	return host
}

func buildDynamicHostEntries(hosts []string, includeSubdomains bool) []dynamicHostEntry {
	entries := make([]dynamicHostEntry, 0, len(hosts))
	for _, host := range hosts {
		entries = append(entries, dynamicHostEntry{
			host:  host,
			scope: dynamicHostScope(host, includeSubdomains),
		})
	}
	return entries
}

func dynamicHostMatches(entries []dynamicHostEntry, includeSubdomains bool, host string) bool {
	host = strings.ToLower(strings.TrimSuffix(strings.TrimSpace(host), "."))
	if host == "" {
		return false
	}
	for _, entry := range entries {
		if host == entry.host || host == entry.scope {
			return true
		}
		if includeSubdomains && strings.HasSuffix(host, "."+entry.scope) {
			return true
		}
	}
	return false
}
