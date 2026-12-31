package core

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"time"
)

const (
	dynamicHostModeDiscovered = "discovered"
	dynamicHostModeScript     = "script"
	dynamicHostsDefaultMax    = 4
	dynamicHostsMaxLimit      = 8
	dynamicDiscoveryMaxHosts  = 128
	dynamicDiscoveryTTL       = 24 * time.Hour
	dynamicDiscoveryScanBytes = 4 << 20
	dynamicHostsDirectory     = ".dynamic-hosts"
	dynamicRedirectHopLimit   = 5
)

type ModuleDynamicHosts struct {
	Mode              string   `json:"mode"`
	Sources           []string `json:"sources,omitempty"`
	Max               int      `json:"max,omitempty"`
	HTTPSOnly         *bool    `json:"httpsOnly,omitempty"`
	IncludeSubdomains bool     `json:"includeSubdomains,omitempty"`
}

type dynamicHostRecord struct {
	StateID     string   `json:"stateId,omitempty"`
	Fingerprint string   `json:"fingerprint"`
	Hosts       []string `json:"hosts"`
	UpdatedAt   string   `json:"updatedAt,omitempty"`
}

type dynamicHostEntry struct {
	host  string
	scope string
}

func extractDiscoveredHosts(body []byte, contentType string, httpsOnly bool) []string {
	if len(body) == 0 || !isDiscoverableContentType(contentType) {
		return nil
	}
	if len(body) > dynamicDiscoveryScanBytes {
		body = body[:dynamicDiscoveryScanBytes]
	}
	normalized := strings.ReplaceAll(string(body), `\/`, `/`)
	matches := dynamicURLPattern.FindAllStringSubmatch(normalized, -1)
	if len(matches) == 0 {
		return nil
	}
	found := make([]string, 0, min(len(matches), dynamicDiscoveryMaxHosts))
	seen := map[string]bool{}
	for _, match := range matches {
		if len(match) < 4 {
			continue
		}
		scheme := strings.ToLower(match[1])
		if httpsOnly && scheme != "https" {
			continue
		}
		if !isStandardPort(scheme, match[3]) {
			continue
		}
		host, err := normalizeDynamicHost(match[2])
		if err != nil || seen[host] {
			continue
		}
		seen[host] = true
		found = append(found, host)
		if len(found) >= dynamicDiscoveryMaxHosts {
			break
		}
	}
	return found
}

func isDiscoverableContentType(contentType string) bool {
	trimmed := strings.ToLower(strings.TrimSpace(contentType))
	if trimmed == "" {
		return true
	}
	if idx := strings.IndexByte(trimmed, ';'); idx >= 0 {
		trimmed = strings.TrimSpace(trimmed[:idx])
	}
	return strings.HasPrefix(trimmed, "text/") ||
		trimmed == "application/json" ||
		trimmed == "application/javascript" ||
		trimmed == "application/x-javascript" ||
		trimmed == "application/xml" ||
		trimmed == "application/xhtml+xml" ||
		strings.HasSuffix(trimmed, "+json") ||
		strings.HasSuffix(trimmed, "+xml")
}

func extractDiscoveredHostFromURL(baseURL, rawRef string, httpsOnly bool) string {
	rawRef = strings.TrimSpace(rawRef)
	if rawRef == "" {
		return ""
	}
	ref, err := url.Parse(rawRef)
	if err != nil {
		return ""
	}
	target := ref
	if !ref.IsAbs() && baseURL != "" {
		if base, baseErr := url.Parse(baseURL); baseErr == nil {
			target = base.ResolveReference(ref)
		}
	}
	scheme := strings.ToLower(target.Scheme)
	if scheme != "https" && (httpsOnly || scheme != "http") {
		return ""
	}
	if target.User != nil || !isStandardPort(scheme, target.Port()) {
		return ""
	}
	host, err := normalizeDynamicHost(target.Hostname())
	if err != nil {
		return ""
	}
	return host
}

func (module *jsModule) dynamicHostsSnapshot() []string {
	module.dynamicMu.RLock()
	defer module.dynamicMu.RUnlock()
	if len(module.dynamicEntries) == 0 {
		return nil
	}
	out := make([]string, len(module.dynamicEntries))
	for index, entry := range module.dynamicEntries {
		out[index] = entry.host
	}
	return out
}

func (module *jsModule) discoveredHostsSnapshot() []string {
	module.dynamicMu.Lock()
	defer module.dynamicMu.Unlock()
	now := time.Now()
	out := make([]string, 0, len(module.discovered))
	for host, expires := range module.discovered {
		if !now.Before(expires) {
			delete(module.discovered, host)
			continue
		}
		out = append(out, host)
	}
	slices.Sort(out)
	return out
}

func (module *jsModule) recordDiscoveredHosts(hosts ...string) {
	cfg := module.manifest.DynamicHosts
	if cfg == nil || cfg.Mode != dynamicHostModeDiscovered || len(hosts) == 0 {
		return
	}
	now := time.Now()
	expires := now.Add(dynamicDiscoveryTTL)
	module.dynamicMu.Lock()
	defer module.dynamicMu.Unlock()
	if module.discovered == nil {
		module.discovered = map[string]time.Time{}
	}
	for host, exp := range module.discovered {
		if !now.Before(exp) {
			delete(module.discovered, host)
		}
	}
	for _, raw := range hosts {
		host, err := normalizeDynamicHost(raw)
		if err != nil {
			continue
		}
		if _, exists := module.discovered[host]; !exists && len(module.discovered) >= dynamicDiscoveryMaxHosts {
			var oldestHost string
			var oldestTime time.Time
			for candidate, exp := range module.discovered {
				if oldestHost == "" || exp.Before(oldestTime) {
					oldestHost, oldestTime = candidate, exp
				}
			}
			if oldestHost != "" {
				delete(module.discovered, oldestHost)
			}
		}
		module.discovered[host] = expires
	}
}

func (module *jsModule) setDynamicHosts(rawHosts []string, persist func([]string) error) ([]string, error) {
	cfg := module.manifest.DynamicHosts
	if cfg == nil {
		return nil, errors.New("模块清单未声明 dynamicHosts")
	}
	if len(rawHosts) > cfg.effectiveMax() {
		return nil, fmt.Errorf("动态域名数量超过上限 %d", cfg.effectiveMax())
	}
	now := time.Now()
	module.dynamicMu.Lock()
	existing := make(map[string]bool, len(module.dynamicEntries))
	for _, entry := range module.dynamicEntries {
		existing[entry.host] = true
	}
	discovered := make(map[string]bool, len(module.discovered))
	for host, exp := range module.discovered {
		if now.Before(exp) {
			discovered[host] = true
		} else {
			delete(module.discovered, host)
		}
	}
	module.dynamicMu.Unlock()

	normalized := make([]string, 0, len(rawHosts))
	seen := map[string]bool{}
	for _, raw := range rawHosts {
		host, err := normalizeDynamicHost(raw)
		if err != nil {
			return nil, err
		}
		if seen[host] {
			continue
		}
		if owner, taken := staticOwnerForHost(host, module.manifest.ID); taken {
			return nil, fmt.Errorf("动态域名 %s 已被站源 %s 静态声明", host, owner)
		}
		if cfg.Mode == dynamicHostModeDiscovered && !discovered[host] && !existing[host] && !staticHostsAllow(module.manifest.Hosts, host) {
			return nil, fmt.Errorf("动态域名 %s 未由清单声明的导航源发现", host)
		}
		seen[host] = true
		normalized = append(normalized, host)
	}
	if len(normalized) > cfg.effectiveMax() {
		return nil, fmt.Errorf("动态域名数量超过上限 %d", cfg.effectiveMax())
	}
	if persist != nil {
		if err := persist(normalized); err != nil {
			return nil, err
		}
	}
	entries := buildDynamicHostEntries(normalized, cfg.IncludeSubdomains)
	module.dynamicMu.Lock()
	module.dynamicEntries = entries
	module.dynamicMu.Unlock()
	return normalized, nil
}

func (module *jsModule) restoreDynamicHosts(hosts []string) {
	cfg := module.manifest.DynamicHosts
	if cfg == nil || len(hosts) == 0 {
		return
	}
	normalized := make([]string, 0, min(len(hosts), cfg.effectiveMax()))
	seen := map[string]bool{}
	for _, raw := range hosts {
		host, err := normalizeDynamicHost(raw)
		if err != nil || seen[host] {
			continue
		}
		if _, taken := staticOwnerForHost(host, module.manifest.ID); taken {
			continue
		}
		seen[host] = true
		normalized = append(normalized, host)
		if len(normalized) >= cfg.effectiveMax() {
			break
		}
	}
	entries := buildDynamicHostEntries(normalized, cfg.IncludeSubdomains)
	module.dynamicMu.Lock()
	module.dynamicEntries = entries
	module.dynamicMu.Unlock()
}

func (module *jsModule) allowsStaticHost(host string) bool {
	return staticHostsAllow(module.manifest.Hosts, host)
}

func (module *jsModule) allowsDynamicHost(host string) bool {
	cfg := module.manifest.DynamicHosts
	if cfg == nil {
		return false
	}
	module.dynamicMu.RLock()
	defer module.dynamicMu.RUnlock()
	return dynamicHostMatches(module.dynamicEntries, cfg.IncludeSubdomains, host)
}

func (module *jsModule) allowsURL(address *url.URL) (allowed bool, dynamic bool) {
	if address == nil {
		return false, false
	}
	scheme := strings.ToLower(address.Scheme)
	if scheme != "https" && scheme != "http" {
		return false, false
	}
	host := strings.ToLower(strings.TrimSuffix(address.Hostname(), "."))
	if host == "" {
		return false, false
	}
	if module.allowsStaticHost(host) {
		return true, false
	}
	cfg := module.manifest.DynamicHosts
	if cfg == nil {
		return false, false
	}
	if address.User != nil {
		return false, false
	}
	if cfg.httpsOnly() && scheme != "https" {
		return false, false
	}
	if !isStandardPort(scheme, address.Port()) {
		return false, false
	}
	if module.allowsDynamicHost(host) {
		return true, true
	}
	return false, false
}

func (d *Downloader) dynamicHostsPath(id string) string {
	return filepath.Join(d.moduleRoot(), dynamicHostsDirectory, id+".json")
}

func (d *Downloader) loadModuleDynamicHosts(module *jsModule) {
	if d == nil || d.cfg.dataDir == "" || module == nil {
		return
	}
	file := d.dynamicHostsPath(module.manifest.ID)
	cfg := module.manifest.DynamicHosts
	if cfg == nil {
		_ = os.Remove(file)
		return
	}
	raw, err := os.ReadFile(file)
	if err != nil {
		return
	}
	var record dynamicHostRecord
	if json.Unmarshal(raw, &record) != nil || record.StateID != module.origin.StateID || record.Fingerprint != cfg.fingerprint() {
		_ = os.Remove(file)
		return
	}
	module.restoreDynamicHosts(record.Hosts)
}

func (d *Downloader) readStoredDynamicHosts(module *jsModule) []string {
	if d == nil || d.cfg.dataDir == "" || module == nil || module.manifest.DynamicHosts == nil {
		return nil
	}
	raw, err := os.ReadFile(d.dynamicHostsPath(module.manifest.ID))
	if err != nil {
		return nil
	}
	var record dynamicHostRecord
	if json.Unmarshal(raw, &record) != nil || record.StateID != module.origin.StateID || record.Fingerprint != module.manifest.DynamicHosts.fingerprint() {
		return nil
	}
	return record.Hosts
}

func (d *Downloader) saveModuleDynamicHosts(module *jsModule, hosts []string) error {
	if d == nil || d.cfg.dataDir == "" || module == nil || module.manifest.DynamicHosts == nil {
		return nil
	}
	loadedModules.files.RLock()
	defer loadedModules.files.RUnlock()
	origin, err := readModuleOrigin(filepath.Join(d.moduleRoot(), module.manifest.ID))
	if err != nil || origin != module.origin {
		return ErrSourceUnavailable
	}
	file := d.dynamicHostsPath(module.manifest.ID)
	if len(hosts) == 0 {
		if err := os.Remove(file); err != nil && !errors.Is(err, os.ErrNotExist) {
			return err
		}
		return nil
	}
	if err := os.MkdirAll(filepath.Dir(file), 0o700); err != nil {
		return err
	}
	data, err := json.Marshal(dynamicHostRecord{
		StateID:     module.origin.StateID,
		Fingerprint: module.manifest.DynamicHosts.fingerprint(),
		Hosts:       hosts,
		UpdatedAt:   time.Now().UTC().Format(time.RFC3339),
	})
	if err != nil {
		return err
	}
	return nativeDownloadWrite(file, data)
}

func (d *Downloader) removeModuleDynamicHosts(id string) {
	if d == nil || d.cfg.dataDir == "" || id == "" {
		return
	}
	_ = os.Remove(d.dynamicHostsPath(id))
}
