package core

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"testing/fstest"
)

func TestSourceListMarksBundledSources(t *testing.T) {
	example := filepath.Join("..", "module_example", "jsexample")
	manifest, err := os.ReadFile(filepath.Join(example, moduleManifest))
	if err != nil {
		t.Fatal(err)
	}
	code, err := os.ReadFile(filepath.Join(example, moduleEntry))
	if err != nil {
		t.Fatal(err)
	}
	previous := bundledModules
	bundledModules = fstest.MapFS{
		"jsexample/" + moduleManifest: {Data: manifest},
		"jsexample/" + moduleEntry:    {Data: code},
	}
	t.Cleanup(func() { bundledModules = previous })

	engine := &nativeEngine{downloader: &Downloader{cfg: Config{dataDir: t.TempDir()}}, cacheDirectory: t.TempDir()}
	downloader := engine.downloader
	downloader.loadModules()
	t.Cleanup(func() {
		loadedModules.Lock()
		defer loadedModules.Unlock()
		for id := range loadedModules.ids {
			Unregister(id)
		}
		clear(loadedModules.ids)
	})

	local := []byte(strings.Replace(string(manifest), `"id": "jsexample"`, `"id": "localone"`, 1))
	loadedModules.Lock()
	err = downloader.writeModuleLocked("localone", local, code)
	loadedModules.Unlock()
	if err != nil {
		t.Fatal(err)
	}
	downloader.loadModules()

	bundled := map[string]bool{}
	for _, info := range engine.sourceList() {
		bundled[info.ID] = info.Bundled
	}
	if isBundled, ok := bundled["jsexample"]; !ok || !isBundled {
		t.Fatalf("bundled source list = %+v", bundled)
	}
	if isBundled, ok := bundled["localone"]; !ok || isBundled {
		t.Fatalf("local source list = %+v", bundled)
	}
}

func TestSourceListExposesSettingSchemaAndLoginFields(t *testing.T) {
	example := filepath.Join("..", "module_example", "jsexample")
	code, err := os.ReadFile(filepath.Join(example, moduleEntry))
	if err != nil {
		t.Fatal(err)
	}
	engine := &nativeEngine{downloader: &Downloader{cfg: Config{dataDir: t.TempDir()}}, cacheDirectory: t.TempDir()}
	downloader := engine.downloader
	t.Cleanup(func() {
		loadedModules.Lock()
		defer loadedModules.Unlock()
		for id := range loadedModules.ids {
			Unregister(id)
		}
		clear(loadedModules.ids)
	})

	manifest := []byte(`{"id":"formdemo","name":"表单演示","version":"1.0.0","runtime":"js","api":1,"adult":false,` +
		`"hosts":["*"],"capabilities":["search"],` +
		`"settings":[{"id":"startPath","label":"起始路径","type":"path","default":"/"}],` +
		`"auth":{"type":"form","fields":[{"id":"server","label":"服务器地址","type":"url","required":true,"hint":"http://192.168.1.10:8096"}],"registerUrl":"https://demo.example/register"}}`)
	loadedModules.Lock()
	err = downloader.writeModuleLocked("formdemo", manifest, code)
	loadedModules.Unlock()
	if err != nil {
		t.Fatal(err)
	}
	downloader.loadModules()

	var info nativeSourceInfo
	found := false
	for _, source := range engine.sourceList() {
		if source.ID == "formdemo" {
			info, found = source, true
		}
	}
	if !found {
		t.Fatal("表单演示模块未出现在站源列表")
	}
	if len(info.SettingSchema) != 1 || info.SettingSchema[0].Type != "path" || info.SettingSchema[0].Label != "起始路径" {
		t.Fatalf("设置描述未暴露: %+v", info.SettingSchema)
	}
	if len(info.LoginFields) != 1 || info.LoginFields[0].ID != "server" || info.LoginFields[0].Type != "url" {
		t.Fatalf("登录字段未暴露: %+v", info.LoginFields)
	}
	if info.RegisterURL != "https://demo.example/register" {
		t.Fatalf("注册地址未暴露: %+v", info)
	}
	raw, err := json.Marshal(info)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Contains(raw, []byte(`"settingSchema"`)) || !bytes.Contains(raw, []byte(`"loginFields"`)) || !bytes.Contains(raw, []byte(`"registerUrl"`)) {
		t.Fatalf("JSON 未带新字段: %s", raw)
	}
}
