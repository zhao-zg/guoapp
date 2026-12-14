package core

import (
	"os"
	"path/filepath"
	"testing"
)

func TestModuleSettingsManifest(t *testing.T) {
	raw := []byte(`{"id":"demo","name":"Demo","runtime":"js","api":1,"adult":false,"hosts":["demo.example"],` +
		`"capabilities":["search"],"settings":{"region":"0","quality":1200},` +
		`"auth":{"bridge":true,"saveMode":"manual","type":"browser","url":"https://demo.example/login"},"browserFetch":true}`)
	module, err := parseModule(raw, []byte(""))
	if err != nil {
		t.Fatalf("合法清单被拒绝: %v", err)
	}
	if module.manifest.Auth == nil || module.manifest.Auth.URL != "https://demo.example/login" {
		t.Fatalf("登录地址未归一化: %+v", module.manifest.Auth)
	}
	if quality, ok := module.manifest.Settings.Defaults["quality"].(float64); !ok || quality != 1200 {
		t.Fatalf("设置默认值类型不对: %v", module.manifest.Settings.Defaults["quality"])
	}
	descriptor := module.descriptor()
	if descriptor.LoginURL != "https://demo.example/login" || descriptor.LoginSaveMode != "manual" || !descriptor.BrowserFetch {
		t.Fatalf("描述符未带登录信息: %+v", descriptor)
	}
	if descriptor.Settings["region"] != "0" {
		t.Fatalf("描述符未带设置默认值: %v", descriptor.Settings)
	}

	cases := []struct{ name, manifest string }{
		{"登录地址越界", `{"id":"demo","name":"Demo","runtime":"js","api":1,"adult":false,"hosts":["demo.example"],"capabilities":[],"auth":{"url":"https://evil.example/login"}}`},
		{"登录保存方式非法", `{"id":"demo","name":"Demo","runtime":"js","api":1,"adult":false,"hosts":["demo.example"],"capabilities":[],"auth":{"saveMode":"cookie","url":"https://demo.example/login"}}`},
		{"登录方式非法", `{"id":"demo","name":"Demo","runtime":"js","api":1,"adult":false,"hosts":["demo.example"],"capabilities":[],"auth":{"type":"api","url":"https://demo.example/login"}}`},
		{"登录地址非 http", `{"id":"demo","name":"Demo","runtime":"js","api":1,"adult":false,"hosts":["demo.example"],"capabilities":[],"auth":{"url":"ftp://demo.example/login"}}`},
		{"设置值非标量", `{"id":"demo","name":"Demo","runtime":"js","api":1,"adult":false,"hosts":["demo.example"],"capabilities":[],"settings":{"region":{"nested":true}}}`},
		{"设置项名非法", `{"id":"demo","name":"Demo","runtime":"js","api":1,"adult":false,"hosts":["demo.example"],"capabilities":[],"settings":{"1region":"0"}}`},
	}
	for _, case_ := range cases {
		if _, err := parseModule([]byte(case_.manifest), []byte("")); err == nil {
			t.Fatalf("%s 的清单被接受", case_.name)
		}
	}
}

func TestModuleManifestHopeCompatibility(t *testing.T) {
	const base = `{"id":"demo","name":"Demo","runtime":"js","api":1,"adult":false,"hosts":["demo.example"],"capabilities":[]`
	accepted := []string{
		base + `,"browserFetch":true}`,
		base + `,"auth":{"type":"form"}}`,
		base + `,"auth":{"type":"captcha"}}`,
	}
	for _, manifest := range accepted {
		if _, err := parseModule([]byte(manifest), []byte("")); err != nil {
			t.Fatalf("兼容清单被拒绝: %v (%s)", err, manifest)
		}
	}

	array := []byte(base + `,"settings":[{"id":"baseUrl","label":"站点域名","type":"text","default":"https://demo.example"},` +
		`{"id":"quality","label":"画质","type":"select","default":1200},{"id":"debug","label":"调试","type":"bool","default":false}]}`)
	module, err := parseModule(array, []byte(""))
	if err != nil {
		t.Fatalf("数组式设置被拒绝: %v", err)
	}
	if module.manifest.Settings.Defaults["baseUrl"] != "https://demo.example" ||
		module.manifest.Settings.Defaults["quality"] != float64(1200) ||
		module.manifest.Settings.Defaults["debug"] != false {
		t.Fatalf("数组式设置默认值不对: %v", module.manifest.Settings.Defaults)
	}
	if len(module.manifest.Settings.Schema) != 3 || module.manifest.Settings.Schema[0].Label != "站点域名" {
		t.Fatalf("数组式设置描述不对: %+v", module.manifest.Settings.Schema)
	}
	if module.descriptor().Settings["quality"] != float64(1200) {
		t.Fatal("描述符未带数组式设置默认值")
	}
	if _, err := parseModule([]byte(base+`,"settings":[{"id":"1bad","default":"x"}]}`), []byte("")); err == nil {
		t.Fatal("非法设置项标识被接受")
	}
}

func TestModuleSettingsStore(t *testing.T) {
	directory := t.TempDir()
	moduleSettings.configure(directory)
	t.Cleanup(func() {
		moduleSettings.configure("")
		moduleSettings.mu.Lock()
		moduleSettings.entries = map[string]map[string]any{}
		moduleSettings.mu.Unlock()
	})

	if err := moduleSettings.update("Demo", map[string]any{"region": "1", "quality": float64(1500)}); err != nil {
		t.Fatalf("保存模块设置失败: %v", err)
	}
	values := moduleSettingsValues(map[string]any{"region": "0", "quality": float64(1200)}, "demo")
	if values["region"] != "1" || values["quality"] != float64(1500) {
		t.Fatalf("设置未合并: %v", values)
	}
	if _, err := os.Stat(filepath.Join(directory, moduleSettingsFile)); err != nil {
		t.Fatalf("设置未落盘: %v", err)
	}

	moduleSettings.configure(directory)
	if got := moduleSettings.overrides("demo")["region"]; got != "1" {
		t.Fatalf("重启后设置丢失: %v", got)
	}
	if err := moduleSettings.update("demo", map[string]any{"region": []string{"x"}}); err == nil {
		t.Fatal("非标量设置被接受")
	}
	if err := moduleSettings.update("demo", map[string]any{}); err != nil {
		t.Fatalf("清空模块设置失败: %v", err)
	}
	if len(moduleSettings.overrides("demo")) != 0 {
		t.Fatal("清空后仍有设置残留")
	}
}
