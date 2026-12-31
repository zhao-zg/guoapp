package core

import (
	"archive/zip"
	"bytes"
	"context"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"testing"
	"time"
)

func testModulePackage(t *testing.T, folder string, files map[string]string) string {
	t.Helper()
	var buffer bytes.Buffer
	archive := zip.NewWriter(&buffer)
	for name, content := range files {
		writer, err := archive.Create(folder + name)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := writer.Write([]byte(content)); err != nil {
			t.Fatal(err)
		}
	}
	if err := archive.Close(); err != nil {
		t.Fatal(err)
	}
	file := filepath.Join(t.TempDir(), "module.zip")
	if err := os.WriteFile(file, buffer.Bytes(), 0o600); err != nil {
		t.Fatal(err)
	}
	return file
}

func testModuleZipBytes(t *testing.T, folder string, files map[string]string) []byte {
	t.Helper()
	var buffer bytes.Buffer
	archive := zip.NewWriter(&buffer)
	for name, content := range files {
		writer, err := archive.Create(folder + name)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := writer.Write([]byte(content)); err != nil {
			t.Fatal(err)
		}
	}
	if err := archive.Close(); err != nil {
		t.Fatal(err)
	}
	return buffer.Bytes()
}

func testZipOfModuleZips(t *testing.T, zips map[string][]byte) string {
	t.Helper()
	var buffer bytes.Buffer
	archive := zip.NewWriter(&buffer)
	for name, data := range zips {
		writer, err := archive.Create(name)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := writer.Write(data); err != nil {
			t.Fatal(err)
		}
	}
	if err := archive.Close(); err != nil {
		t.Fatal(err)
	}
	file := filepath.Join(t.TempDir(), "modules.zip")
	if err := os.WriteFile(file, buffer.Bytes(), 0o600); err != nil {
		t.Fatal(err)
	}
	return file
}

func TestModulePackOfModuleZips(t *testing.T) {
	example := filepath.Join("..", "module_example", "jsexample")
	manifest, err := os.ReadFile(filepath.Join(example, moduleManifest))
	if err != nil {
		t.Fatal(err)
	}
	code, err := os.ReadFile(filepath.Join(example, moduleEntry))
	if err != nil {
		t.Fatal(err)
	}
	second := strings.Replace(string(manifest), `"id": "jsexample"`, `"id": "jsexample2"`, 1)
	if second == string(manifest) {
		t.Fatal("example manifest format changed")
	}
	engine := &nativeEngine{downloader: &Downloader{cfg: Config{dataDir: t.TempDir()}}, cacheDirectory: t.TempDir()}
	ctx := context.Background()
	t.Cleanup(func() {
		_, _ = engine.uninstallModule("jsexample")
		_, _ = engine.uninstallModule("jsexample2")
	})

	pack := testZipOfModuleZips(t, map[string][]byte{
		"jsexample.zip":  testModuleZipBytes(t, "jsexample/", map[string]string{moduleManifest: string(manifest), moduleEntry: string(code)}),
		"jsexample2.zip": testModuleZipBytes(t, "", map[string]string{moduleManifest: second, moduleEntry: string(code)}),
	})
	prepared, err := engine.prepareModuleRequest(ctx, pack, "", "", false)
	if err != nil {
		t.Fatal(err)
	}
	data, ok := prepared.(map[string]any)
	if !ok || data["pack"] != true {
		t.Fatalf("prepare nested pack = %#v", prepared)
	}
	entries, ok := data["modules"].([]nativeModulePackEntry)
	if !ok || len(entries) != 2 {
		t.Fatalf("nested pack entries = %#v", data["modules"])
	}
	for _, entry := range entries {
		if entry.Error != "" || entry.Name == "" {
			t.Fatalf("nested pack entry = %+v", entry)
		}
	}
	result, err := engine.installModulePack(data["token"].(string))
	if err != nil {
		t.Fatal(err)
	}
	if ids := result["installed"].([]string); len(ids) != 2 || !nativeSourceAvailable("jsexample") || !nativeSourceAvailable("jsexample2") {
		t.Fatalf("nested pack install = %v", result)
	}

	single := testZipOfModuleZips(t, map[string][]byte{
		"wrapper/jsexample.zip": testModuleZipBytes(t, "jsexample/", map[string]string{moduleManifest: string(manifest), moduleEntry: string(code)}),
	})
	info, err := engine.prepareLegacyModule(ctx, single, "", "", false)
	if err != nil || info.ID != "jsexample" || info.Token == "" {
		t.Fatalf("single nested prepare = %+v, %v", info, err)
	}

	broken := testZipOfModuleZips(t, map[string][]byte{
		"jsexample.zip": testModuleZipBytes(t, "jsexample/", map[string]string{moduleManifest: string(manifest), moduleEntry: string(code)}),
		"broken.zip":    testModuleZipBytes(t, "broken/", map[string]string{moduleEntry: string(code)}),
	})
	prepared, err = engine.prepareModuleRequest(ctx, broken, "", "", false)
	if err != nil {
		t.Fatal(err)
	}
	entries = prepared.(map[string]any)["modules"].([]nativeModulePackEntry)
	if len(entries) != 2 {
		t.Fatalf("broken nested pack entries = %+v", entries)
	}
	result, err = engine.installModulePack(prepared.(map[string]any)["token"].(string))
	if err != nil {
		t.Fatal(err)
	}
	if ids := result["installed"].([]string); len(ids) != 1 || len(result["failures"].([]nativeModulePackFailure)) != 1 {
		t.Fatalf("broken nested pack install = %v", result)
	}
}

func TestModuleInstallUpdateAndUninstall(t *testing.T) {
	example := filepath.Join("..", "module_example", "jsexample")
	manifest, err := os.ReadFile(filepath.Join(example, moduleManifest))
	if err != nil {
		t.Fatal(err)
	}
	code, err := os.ReadFile(filepath.Join(example, moduleEntry))
	if err != nil {
		t.Fatal(err)
	}
	engine := &nativeEngine{downloader: &Downloader{cfg: Config{dataDir: t.TempDir()}}, cacheDirectory: t.TempDir()}
	ctx := context.Background()
	t.Cleanup(func() {
		if _, err := engine.uninstallModule("jsexample"); err != nil {
			t.Fatal(err)
		}
	})

	if _, err := engine.prepareModule(ctx, testModulePackage(t, "", map[string]string{moduleManifest: string(manifest)}), "", "", false, "", ""); err == nil || !strings.Contains(err.Error(), moduleEntry) {
		t.Fatalf("package without entry error = %v", err)
	}
	if _, err := engine.prepareModule(ctx, testModulePackage(t, "a/b/", map[string]string{moduleManifest: string(manifest), moduleEntry: string(code)}), "", "", false, "", ""); err == nil {
		t.Fatal("deeply nested package was accepted")
	}

	first, err := engine.prepareModule(ctx, testModulePackage(t, "jsexample/", map[string]string{moduleManifest: string(manifest), moduleEntry: string(code), "README.md": "x"}), "", "", false, "", "")
	if err != nil || first.ID != "jsexample" || first.Installed || first.Token == "" {
		t.Fatalf("prepare = %+v, %v", first, err)
	}
	if registeredProviderSource("jsexample") {
		t.Fatal("prepare registered the module")
	}
	result, err := engine.installModule(first.Token, false)
	if err != nil || result["source"] != "jsexample" || !nativeSourceAvailable("jsexample") {
		t.Fatalf("install = %v, %v", result, err)
	}
	if _, err := os.Stat(filepath.Join(engine.downloader.moduleRoot(), "jsexample", "README.md")); !os.IsNotExist(err) {
		t.Fatalf("extra file was extracted: %v", err)
	}
	if _, err := engine.installModule(first.Token, false); err == nil {
		t.Fatal("token was reusable")
	}
	before, _ := engine.downloader.provider("jsexample")

	updated := strings.Replace(string(manifest), `"id"`, `"aliases": ["jsexample-old"], "id"`, 1)
	second, err := engine.prepareModule(ctx, testModulePackage(t, "", map[string]string{moduleManifest: updated, moduleEntry: string(code)}), "", "", false, "", "")
	if err != nil || !second.Installed {
		t.Fatalf("update prepare = %+v, %v", second, err)
	}
	if _, err := engine.installModule(second.Token, false); err != nil {
		t.Fatal(err)
	}
	if after, _ := engine.downloader.provider("jsexample"); after == before || canonicalProviderSource("jsexample-old") != "jsexample" {
		t.Fatal("update did not replace the provider")
	}

	clash := strings.Replace(string(manifest), `"id": "jsexample"`, `"id": "other", "aliases": ["jsexample-old"]`, 1)
	if clash == string(manifest) {
		t.Fatal("example manifest format changed")
	}
	if _, err := engine.prepareModule(ctx, testModulePackage(t, "", map[string]string{moduleManifest: clash, moduleEntry: string(code)}), "", "", false, "", ""); err == nil || !strings.Contains(err.Error(), "重复") {
		t.Fatalf("alias conflict error = %v", err)
	}

	items, err := engine.modules()
	if err != nil || len(items) != 1 || items[0].ID != "jsexample" || items[0].Error != "" {
		t.Fatalf("modules = %+v, %v", items, err)
	}
	if _, err := engine.uninstallModule("../jsexample"); err == nil {
		t.Fatal("path traversal was accepted")
	}
	if _, err := engine.uninstallModule("jsexample"); err != nil || nativeSourceAvailable("jsexample") {
		t.Fatalf("uninstall left the module registered: %v", err)
	}
}

func testModulePack(t *testing.T, modules map[string]map[string]string) string {
	t.Helper()
	var buffer bytes.Buffer
	archive := zip.NewWriter(&buffer)
	folders := make([]string, 0, len(modules))
	for folder := range modules {
		folders = append(folders, folder)
	}
	sort.Strings(folders)
	for _, folder := range folders {
		for name, content := range modules[folder] {
			writer, err := archive.Create(folder + name)
			if err != nil {
				t.Fatal(err)
			}
			if _, err := writer.Write([]byte(content)); err != nil {
				t.Fatal(err)
			}
		}
	}
	if err := archive.Close(); err != nil {
		t.Fatal(err)
	}
	file := filepath.Join(t.TempDir(), "modules.zip")
	if err := os.WriteFile(file, buffer.Bytes(), 0o600); err != nil {
		t.Fatal(err)
	}
	return file
}

func TestModulePackInstall(t *testing.T) {
	example := filepath.Join("..", "module_example", "jsexample")
	manifest, err := os.ReadFile(filepath.Join(example, moduleManifest))
	if err != nil {
		t.Fatal(err)
	}
	code, err := os.ReadFile(filepath.Join(example, moduleEntry))
	if err != nil {
		t.Fatal(err)
	}
	second := strings.Replace(string(manifest), `"id": "jsexample"`, `"id": "jsexample2"`, 1)
	if second == string(manifest) {
		t.Fatal("example manifest format changed")
	}
	engine := &nativeEngine{downloader: &Downloader{cfg: Config{dataDir: t.TempDir()}}, cacheDirectory: t.TempDir()}
	ctx := context.Background()
	t.Cleanup(func() {
		_, _ = engine.uninstallModule("jsexample")
		_, _ = engine.uninstallModule("jsexample2")
	})

	pack := testModulePack(t, map[string]map[string]string{
		"jsexample/":  {moduleManifest: string(manifest), moduleEntry: string(code)},
		"jsexample2/": {moduleManifest: second, moduleEntry: string(code)},
	})
	if _, err := engine.prepareLegacyModule(ctx, pack, "", "", false); err == nil || !strings.Contains(err.Error(), "安装包") {
		t.Fatalf("multi module package was accepted as single: %v", err)
	}

	prepared, err := engine.prepareModuleRequest(ctx, pack, "", "", false)
	if err != nil {
		t.Fatal(err)
	}
	data, ok := prepared.(map[string]any)
	if !ok || data["pack"] != true {
		t.Fatalf("prepare pack = %#v", prepared)
	}
	entries, ok := data["modules"].([]nativeModulePackEntry)
	if !ok || len(entries) != 2 || entries[0].Error != "" || entries[1].Error != "" || entries[0].Installed {
		t.Fatalf("pack entries = %#v", data["modules"])
	}
	if registeredProviderSource("jsexample") || registeredProviderSource("jsexample2") {
		t.Fatal("prepare pack registered the modules")
	}
	result, err := engine.installModulePack(data["token"].(string))
	if err != nil {
		t.Fatal(err)
	}
	if failed := result["failures"].([]nativeModulePackFailure); len(failed) != 0 {
		t.Fatalf("pack failures = %+v", failed)
	}
	if ids := result["installed"].([]string); len(ids) != 2 || !nativeSourceAvailable("jsexample") || !nativeSourceAvailable("jsexample2") {
		t.Fatalf("pack install = %v", result)
	}
	if _, err := engine.installModulePack(data["token"].(string)); err == nil {
		t.Fatal("pack token was reusable")
	}

	broken := testModulePack(t, map[string]map[string]string{
		"jsexample/":  {moduleManifest: string(manifest), moduleEntry: string(code)},
		"jsexample2/": {moduleManifest: second},
	})
	prepared, err = engine.prepareModuleRequest(ctx, broken, "", "", false)
	if err != nil {
		t.Fatal(err)
	}
	entries = prepared.(map[string]any)["modules"].([]nativeModulePackEntry)
	if len(entries) != 2 || entries[1].Error == "" {
		t.Fatalf("broken pack entries = %+v", entries)
	}
	result, err = engine.installModulePack(prepared.(map[string]any)["token"].(string))
	if err != nil {
		t.Fatal(err)
	}
	if ids := result["installed"].([]string); len(ids) != 1 || result["failures"].([]nativeModulePackFailure)[0].ID != "jsexample2" {
		t.Fatalf("broken pack install = %v", result)
	}
}

func TestPrepareModulePreservesConcurrentStagedTokens(t *testing.T) {
	example := filepath.Join("..", "module_example", "jsexample")
	manifest, err := os.ReadFile(filepath.Join(example, moduleManifest))
	if err != nil {
		t.Fatal(err)
	}
	code, err := os.ReadFile(filepath.Join(example, moduleEntry))
	if err != nil {
		t.Fatal(err)
	}
	engine := &nativeEngine{downloader: &Downloader{cfg: Config{dataDir: t.TempDir()}}, cacheDirectory: t.TempDir()}
	ctx := context.Background()
	t.Cleanup(func() {
		_, _ = engine.uninstallModule("jsexample")
	})

	pkg := testModulePackage(t, "", map[string]string{moduleManifest: string(manifest), moduleEntry: string(code)})
	first, err := engine.prepareModule(ctx, pkg, "", "", false, "", "")
	if err != nil {
		t.Fatal(err)
	}
	stale := filepath.Join(engine.cacheDirectory, modulePackageFolder, "00000000000000000000000000000000.zip")
	if err := os.WriteFile(stale, []byte("old"), 0o600); err != nil {
		t.Fatal(err)
	}
	staleCatalog := modulePackageCatalogPath(engine.cacheDirectory, "00000000000000000000000000000000")
	if err := os.WriteFile(staleCatalog, []byte(`{"category":"video","kind":"video"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	expired := time.Now().Add(-2 * modulePackageTTL)
	if err := os.Chtimes(stale, expired, expired); err != nil {
		t.Fatal(err)
	}
	if err := os.Chtimes(staleCatalog, expired, expired); err != nil {
		t.Fatal(err)
	}

	second, err := engine.prepareModule(ctx, pkg, "", "", false, "", "")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(stale); !os.IsNotExist(err) {
		t.Fatalf("expired staged package was not cleaned: %v", err)
	}
	if _, err := os.Stat(staleCatalog); !os.IsNotExist(err) {
		t.Fatalf("expired staged catalog was not cleaned: %v", err)
	}
	if _, err := engine.installModule(first.Token, false); err != nil {
		t.Fatalf("first token invalidated by second prepare: %v", err)
	}
	if _, err := os.Stat(filepath.Join(engine.cacheDirectory, modulePackageFolder, first.Token+".zip")); !os.IsNotExist(err) {
		t.Fatalf("first staged package was not cleaned: %v", err)
	}
	if _, err := os.Stat(modulePackageCatalogPath(engine.cacheDirectory, first.Token)); !os.IsNotExist(err) {
		t.Fatalf("first staged catalog was not cleaned: %v", err)
	}
	if _, err := engine.installModule(second.Token, true); err == nil {
		t.Fatal("second token remained valid after installation changed")
	}
	if _, err := os.Stat(filepath.Join(engine.cacheDirectory, modulePackageFolder, second.Token+".zip")); !os.IsNotExist(err) {
		t.Fatalf("second staged package was not cleaned: %v", err)
	}
	if _, err := os.Stat(modulePackageCatalogPath(engine.cacheDirectory, second.Token)); !os.IsNotExist(err) {
		t.Fatalf("second staged catalog was not cleaned: %v", err)
	}
}
