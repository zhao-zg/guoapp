package core

import (
	"encoding/json"
	"strings"
)

// moduleRequirements 是索引条目里可选的静态依赖提示，由索引生成器从 manifest 推导。
// 解析时容错：非字符串项和未知值直接丢弃，避免一条脏数据让整个索引不可用。
type moduleRequirements []string

var moduleRequirementNames = []string{"login", "settings"}

func (list *moduleRequirements) UnmarshalJSON(raw []byte) error {
	var values []any
	if err := json.Unmarshal(raw, &values); err != nil {
		*list = nil
		return nil
	}
	items := make([]string, 0, len(values))
	for _, value := range values {
		if text, ok := value.(string); ok {
			items = append(items, text)
		}
	}
	*list = normalizeModuleRequirements(items)
	return nil
}

func normalizeModuleRequirements(raw []string) []string {
	present := map[string]bool{}
	for _, item := range raw {
		name := strings.ToLower(strings.TrimSpace(item))
		for _, allowed := range moduleRequirementNames {
			if name == allowed {
				present[name] = true
			}
		}
	}
	var out []string
	for _, name := range moduleRequirementNames {
		if present[name] {
			out = append(out, name)
		}
	}
	return out
}

// moduleManifestRequirements 从清单推导需登录、需配置，与 index/scripts/update_index.py 保持一致。
func moduleManifestRequirements(manifest ModuleManifest) []string {
	var requirements []string
	if manifest.Auth != nil && strings.TrimSpace(manifest.Auth.URL) != "" {
		requirements = append(requirements, "login")
	}
	if len(manifest.Settings.Defaults) > 0 || len(manifest.Settings.Schema) > 0 {
		requirements = append(requirements, "settings")
	}
	return requirements
}
