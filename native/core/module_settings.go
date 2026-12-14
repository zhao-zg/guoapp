package core

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
)

const (
	moduleSettingsFile    = "module-settings.json"
	moduleSettingsBytes   = 64 << 10
	moduleSettingsMaxKeys = 64
)

var moduleSettingsKeyPattern = regexp.MustCompile(`^[A-Za-z][A-Za-z0-9_.-]{0,63}$`)

type moduleSettingsStore struct {
	mu      sync.Mutex
	dir     string
	entries map[string]map[string]any
}

var moduleSettings = &moduleSettingsStore{entries: map[string]map[string]any{}}

func (store *moduleSettingsStore) path() string {
	if store.dir == "" {
		return ""
	}
	return filepath.Join(store.dir, moduleSettingsFile)
}

func (store *moduleSettingsStore) configure(dir string) {
	store.mu.Lock()
	store.dir = dir
	store.mu.Unlock()
	store.load()
}

func (store *moduleSettingsStore) load() {
	path := store.path()
	if path == "" {
		return
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return
	}
	rows := map[string]map[string]any{}
	if err := json.Unmarshal(raw, &rows); err != nil {
		return
	}
	for id, values := range rows {
		if err := validateModuleSettings(values); err != nil {
			delete(rows, id)
		}
	}
	store.mu.Lock()
	defer store.mu.Unlock()
	store.entries = rows
}

func (store *moduleSettingsStore) saveLocked() {
	path := store.path()
	if path == "" || len(store.entries) == 0 {
		if path != "" {
			_ = os.Remove(path)
		}
		return
	}
	raw, err := json.Marshal(store.entries)
	if err != nil {
		return
	}
	_ = os.WriteFile(path, raw, 0o644)
}

func (store *moduleSettingsStore) overrides(id string) map[string]any {
	id = strings.ToLower(strings.TrimSpace(id))
	store.mu.Lock()
	defer store.mu.Unlock()
	values := store.entries[id]
	result := make(map[string]any, len(values))
	for key, value := range values {
		result[key] = value
	}
	return result
}

func (store *moduleSettingsStore) update(id string, values map[string]any) error {
	id = strings.ToLower(strings.TrimSpace(id))
	if id == "" {
		return errors.New("模块标识为空")
	}
	if err := validateModuleSettings(values); err != nil {
		return err
	}
	store.mu.Lock()
	defer store.mu.Unlock()
	if len(values) == 0 {
		delete(store.entries, id)
	} else {
		store.entries[id] = values
	}
	store.saveLocked()
	return nil
}

func validateModuleSettings(values map[string]any) error {
	if len(values) > moduleSettingsMaxKeys {
		return fmt.Errorf("模块设置最多 %d 项", moduleSettingsMaxKeys)
	}
	for key, value := range values {
		if !moduleSettingsKeyPattern.MatchString(key) {
			return fmt.Errorf("模块设置项 %q 名称只能以字母开头，且只含字母、数字、下划线、点与连字符", key)
		}
		switch value.(type) {
		case string, bool, float64, int, int64, json.Number:
		default:
			return fmt.Errorf("模块设置项 %q 只能是文本、数字或开关", key)
		}
	}
	raw, err := json.Marshal(values)
	if err != nil {
		return errors.New("模块设置无法序列化")
	}
	if len(raw) > moduleSettingsBytes {
		return fmt.Errorf("模块设置超过 %d KB", moduleSettingsBytes>>10)
	}
	return nil
}

func moduleSettingsDefaultsCopy(defaults map[string]any) map[string]any {
	result := make(map[string]any, len(defaults))
	for key, value := range defaults {
		result[key] = value
	}
	return result
}

func moduleSettingsValues(defaults map[string]any, id string) map[string]any {
	values := moduleSettingsDefaultsCopy(defaults)
	for key, value := range moduleSettings.overrides(id) {
		values[key] = value
	}
	return values
}

func (engine *nativeEngine) moduleSettings(source string) (map[string]any, error) {
	provider, ok := engine.downloader.provider(strings.TrimSpace(source))
	if !ok {
		return nil, errors.New("请选择有效站源")
	}
	descriptor := provider.Descriptor()
	return map[string]any{"settings": moduleSettingsValues(descriptor.Settings, descriptor.ID)}, nil
}

func (engine *nativeEngine) saveModuleSettings(source string, values map[string]any) (map[string]any, error) {
	provider, ok := engine.downloader.provider(strings.TrimSpace(source))
	if !ok {
		return nil, errors.New("请选择有效站源")
	}
	descriptor := provider.Descriptor()
	picked := map[string]any{}
	for key, original := range descriptor.Settings {
		value, exists := values[key]
		if !exists {
			continue
		}
		if moduleSettingCompatible(original, value) {
			picked[key] = value
		}
	}
	if err := moduleSettings.update(descriptor.ID, picked); err != nil {
		return nil, err
	}
	return map[string]any{"settings": moduleSettingsValues(descriptor.Settings, descriptor.ID)}, nil
}

func moduleSettingCompatible(original, value any) bool {
	switch original.(type) {
	case string:
		_, ok := value.(string)
		return ok
	case bool:
		_, ok := value.(bool)
		return ok
	case float64, int, int64, json.Number:
		switch value.(type) {
		case float64, int, int64, json.Number:
			return true
		}
		return false
	}
	return original == nil
}

func validateModuleAuth(manifest *ModuleManifest) error {
	if manifest.Auth == nil {
		if manifest.BrowserFetch {
			return errors.New("声明 browserFetch 时须同时声明 auth")
		}
		return nil
	}
	auth := *manifest.Auth
	auth.Type = strings.ToLower(strings.TrimSpace(auth.Type))
	if auth.Type == "" {
		auth.Type = "browser"
	}
	if auth.Type != "browser" {
		return fmt.Errorf("不支持的登录方式 %q", auth.Type)
	}
	auth.SaveMode = strings.ToLower(strings.TrimSpace(auth.SaveMode))
	if auth.SaveMode == "" {
		auth.SaveMode = "manual"
	}
	if auth.SaveMode != "manual" && auth.SaveMode != "auto" {
		return fmt.Errorf("不支持的登录保存方式 %q", auth.SaveMode)
	}
	address, err := url.Parse(strings.TrimSpace(auth.URL))
	if err != nil || address.Hostname() == "" || (address.Scheme != "https" && address.Scheme != "http") {
		return errors.New("登录地址必须是 http(s) 链接")
	}
	if !staticHostsAllow(manifest.Hosts, address.Hostname()) {
		return errors.New("登录地址须位于模块 hosts 内")
	}
	auth.URL = address.String()
	manifest.Auth = &auth
	return nil
}
