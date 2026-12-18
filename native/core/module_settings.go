package core

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"sync"
)

const (
	moduleSettingsFile    = "module-settings.json"
	moduleSettingsBytes   = 64 << 10
	moduleSettingsMaxKeys = 64
)

var moduleSettingsKeyPattern = regexp.MustCompile(`^[A-Za-z][A-Za-z0-9_.-]{0,63}$`)

// ModuleSetting 描述清单里的一项可配置参数，数组写法与对象写法共用这一结构。
type ModuleSetting struct {
	ID          string `json:"id"`
	Label       string `json:"label"`
	Type        string `json:"type"`
	Default     any    `json:"default"`
	Placeholder string `json:"placeholder"`
	Description string `json:"description"`
}

// ModuleSettings 同时接受 {"键": 默认值} 与 [{"id": …, "default": …}] 两种写法。
type ModuleSettings struct {
	Defaults map[string]any
	Schema   []ModuleSetting
}

func (settings *ModuleSettings) UnmarshalJSON(raw []byte) error {
	settings.Defaults = map[string]any{}
	settings.Schema = nil
	trimmed := bytes.TrimSpace(raw)
	if len(trimmed) == 0 || string(trimmed) == "null" {
		return nil
	}
	switch trimmed[0] {
	case '{':
		values := map[string]any{}
		if err := json.Unmarshal(trimmed, &values); err != nil {
			return err
		}
		keys := make([]string, 0, len(values))
		for key := range values {
			keys = append(keys, key)
		}
		sort.Strings(keys)
		for _, key := range keys {
			value := values[key]
			if object, ok := value.(map[string]any); ok {
				fallback, exists := object["default"]
				if !exists {
					return fmt.Errorf("模块设置项 %q 只能是文本、数字或开关", key)
				}
				value = fallback
			}
			if !moduleSettingScalar(value) && value != nil {
				return fmt.Errorf("模块设置项 %q 只能是文本、数字或开关", key)
			}
			settings.Defaults[key] = value
			settings.Schema = append(settings.Schema, ModuleSetting{ID: key, Label: key, Type: moduleSettingType(value), Default: value})
		}
	case '[':
		entries := []ModuleSetting{}
		if err := json.Unmarshal(trimmed, &entries); err != nil {
			return err
		}
		seen := map[string]bool{}
		for _, entry := range entries {
			id := strings.TrimSpace(entry.ID)
			if id == "" || seen[id] {
				continue
			}
			if !moduleSettingScalar(entry.Default) && entry.Default != nil {
				return fmt.Errorf("模块设置项 %q 的默认值只能是文本、数字或开关", id)
			}
			seen[id] = true
			if entry.Default == nil {
				entry.Default = ""
			}
			if entry.Label == "" {
				entry.Label = id
			}
			if entry.Type == "" {
				entry.Type = moduleSettingType(entry.Default)
			}
			settings.Defaults[id] = entry.Default
			settings.Schema = append(settings.Schema, entry)
		}
	default:
		return errors.New("模块设置须是对象或数组")
	}
	return nil
}

func moduleSettingScalar(value any) bool {
	switch value := value.(type) {
	case string, bool, float64, int, int64, json.Number:
		return true
	case []any:
		for _, item := range value {
			if !moduleSettingScalar(item) {
				return false
			}
		}
		return true
	}
	return false
}

func moduleSettingType(value any) string {
	switch value.(type) {
	case bool:
		return "bool"
	case float64, int, int64, json.Number:
		return "number"
	}
	return "text"
}

func validateModuleSettingsSchema(schema []ModuleSetting) error {
	for _, entry := range schema {
		if !moduleSettingsKeyPattern.MatchString(entry.ID) {
			return fmt.Errorf("模块设置项 %q 名称只能以字母开头，且只含字母、数字、下划线、点与连字符", entry.ID)
		}
		if len(entry.Label) > 64 {
			return fmt.Errorf("模块设置项 %q 的标题过长", entry.ID)
		}
	}
	return nil
}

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
		case string, bool, float64, int, int64, json.Number, []any:
		default:
			return fmt.Errorf("模块设置项 %q 只能是文本、数字或开关", key)
		}
		if !moduleSettingScalar(value) {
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
		if list, ok := value.([]any); ok {
			value = append([]any(nil), list...)
		}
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
	switch typed := original.(type) {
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
	case []any:
		other, ok := value.([]any)
		if !ok || len(other) != len(typed) {
			return false
		}
		for index := range typed {
			if !moduleSettingCompatible(typed[index], other[index]) {
				return false
			}
		}
		return true
	}
	return original == nil
}

func validateModuleAuth(manifest *ModuleManifest) error {
	if manifest.Auth == nil {
		return nil
	}
	auth := *manifest.Auth
	auth.Type = strings.ToLower(strings.TrimSpace(auth.Type))
	if auth.Type == "" {
		auth.Type = "browser"
	}
	if err := normalizeModuleAuthFields(&auth); err != nil {
		return err
	}
	switch auth.Type {
	case "browser":
	case "form", "captcha":
		auth.URL, auth.SaveMode = "", ""
	default:
		return fmt.Errorf("不支持的登录方式 %q", auth.Type)
	}
	if auth.Type == "browser" {
		auth.SaveMode = strings.ToLower(strings.TrimSpace(auth.SaveMode))
		if auth.SaveMode == "" {
			auth.SaveMode = "manual"
		}
		if auth.SaveMode != "manual" && auth.SaveMode != "auto" {
			return fmt.Errorf("不支持的登录保存方式 %q", auth.SaveMode)
		}
		var err error
		auth.URL, err = validateModuleAuthURL(manifest.Hosts, auth.URL, "登录地址")
		if err != nil {
			return err
		}
	}
	auth.RegisterURL = strings.TrimSpace(auth.RegisterURL)
	if auth.RegisterURL != "" {
		var err error
		auth.RegisterURL, err = validateModuleAuthURL(manifest.Hosts, auth.RegisterURL, "注册地址")
		if err != nil {
			return err
		}
	}
	manifest.Auth = &auth
	return nil
}

func validateModuleAuthURL(hosts []string, raw, label string) (string, error) {
	address, err := url.Parse(strings.TrimSpace(raw))
	if err != nil || address.Hostname() == "" || (address.Scheme != "https" && address.Scheme != "http") {
		return "", fmt.Errorf("%s必须是 http(s) 链接", label)
	}
	if !staticHostsAllow(hosts, address.Hostname()) {
		return "", fmt.Errorf("%s须位于模块 hosts 内", label)
	}
	return address.String(), nil
}

func normalizeModuleAuthFields(auth *ModuleAuth) error {
	if len(auth.Fields) > 8 {
		return errors.New("登录字段过多")
	}
	seen := make(map[string]bool, len(auth.Fields))
	for index := range auth.Fields {
		field := &auth.Fields[index]
		field.ID = strings.TrimSpace(field.ID)
		if !moduleSettingsKeyPattern.MatchString(field.ID) {
			return fmt.Errorf("登录字段名 %q 不合法", field.ID)
		}
		if seen[field.ID] {
			return fmt.Errorf("登录字段名 %q 重复", field.ID)
		}
		seen[field.ID] = true
		field.Label = strings.TrimSpace(field.Label)
		if len([]rune(field.Label)) > 64 {
			return fmt.Errorf("登录字段 %q 的标题太长", field.ID)
		}
		field.Type = strings.ToLower(strings.TrimSpace(field.Type))
		switch field.Type {
		case "", "text", "password", "url", "email", "multiline":
		default:
			return fmt.Errorf("登录字段 %q 的类型 %q 不受支持", field.ID, field.Type)
		}
		field.Hint = strings.TrimSpace(field.Hint)
		if len([]rune(field.Hint)) > 200 {
			return fmt.Errorf("登录字段 %q 的提示太长", field.ID)
		}
		if field.MaxLength < 0 || field.MaxLength > 4096 {
			return fmt.Errorf("登录字段 %q 的长度超出范围", field.ID)
		}
	}
	return nil
}
