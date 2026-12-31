package core

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"testing/fstest"
)

func catalogTestManifest(t *testing.T, fields map[string]any) []byte {
	t.Helper()
	manifest := map[string]any{
		"id":                "catalogdemo",
		"name":              "目录测试",
		"version":           "1.0.0",
		"description":       "测试模块",
		"runtime":           "js",
		"api":               1,
		"adult":             false,
		"hosts":             []string{},
		"capabilities":      []string{"search", "suggestions"},
		"allowEmptyCatalog": true,
	}
	for key, value := range fields {
		manifest[key] = value
	}
	raw, err := json.Marshal(manifest)
	if err != nil {
		t.Fatal(err)
	}
	return raw
}

func catalogTestExampleCode(t *testing.T) []byte {
	t.Helper()
	code, err := os.ReadFile(filepath.Join("..", "module_example", "jsexample", moduleEntry))
	if err != nil {
		t.Fatal(err)
	}
	return code
}

func catalogTestIndexEntry(t *testing.T, id, version, category, kind string, manifest, code []byte) moduleIndexEntry {
	t.Helper()
	manifestSum := sha256.Sum256(manifest)
	codeSum := sha256.Sum256(code)
	return moduleIndexEntry{
		ID:          id,
		Name:        id,
		Version:     version,
		Description: "测试模块",
		Category:    category,
		Kind:        kind,
		API:         moduleAPIVersion,
		Repo:        "owner/" + id,
		Tag:         "v" + version,
		SHA256: map[string]string{
			moduleManifest: hex.EncodeToString(manifestSum[:]),
			moduleEntry:    hex.EncodeToString(codeSum[:]),
		},
	}
}

func catalogTestIndexJSON(t *testing.T, entries ...moduleIndexEntry) []byte {
	t.Helper()
	raw, err := json.Marshal(map[string]any{"format": moduleIndexFormat, "modules": entries})
	if err != nil {
		t.Fatal(err)
	}
	return raw
}

func catalogTestServer(t *testing.T, indexes, files map[string][]byte) *httptest.Server {
	t.Helper()
	server := httptest.NewServer(http.HandlerFunc(func(writer http.ResponseWriter, request *http.Request) {
		switch {
		case strings.HasPrefix(request.URL.Path, "/index/"):
			data, ok := indexes[strings.TrimPrefix(request.URL.Path, "/index/")]
			if !ok {
				http.NotFound(writer, request)
				return
			}
			_, _ = writer.Write(data)
		case strings.HasPrefix(request.URL.Path, "/files/owner/catalogdemo/"):
			data, ok := files[strings.TrimPrefix(request.URL.Path, "/files/owner/catalogdemo/")]
			if !ok {
				http.NotFound(writer, request)
				return
			}
			_, _ = writer.Write(data)
		default:
			http.NotFound(writer, request)
		}
	}))
	t.Cleanup(server.Close)
	return server
}

func useCatalogIndexAddresses(t *testing.T, server *httptest.Server, names ...string) {
	t.Helper()
	previousIndexes, previousFiles := moduleIndexAddresses, moduleCDNAddresses
	addresses := make([]string, len(names))
	for index, name := range names {
		addresses[index] = testModuleFixtureOrigin + "/index/" + name
	}
	moduleIndexAddresses = addresses
	moduleCDNAddresses = []string{testModuleFixtureOrigin + "/files/%s/%s/%s"}
	t.Cleanup(func() {
		moduleIndexAddresses, moduleCDNAddresses = previousIndexes, previousFiles
	})
}

func catalogSourceInfo(t *testing.T, engine *nativeEngine, id string) nativeSourceInfo {
	t.Helper()
	for _, source := range engine.sourceList() {
		if source.ID == id {
			return source
		}
	}
	t.Fatalf("sourceList 中没有 %s", id)
	return nativeSourceInfo{}
}

func catalogModuleInfo(t *testing.T, engine *nativeEngine, id string) nativeModuleInfo {
	t.Helper()
	items, err := engine.modules()
	if err != nil {
		t.Fatal(err)
	}
	for _, item := range items {
		if item.ID == id {
			return item
		}
	}
	t.Fatalf("modules 中没有 %s", id)
	return nativeModuleInfo{}
}

func catalogReadManifest(t *testing.T, engine *nativeEngine, id string) []byte {
	t.Helper()
	raw, err := os.ReadFile(filepath.Join(engine.downloader.moduleRoot(), id, moduleManifest))
	if err != nil {
		t.Fatal(err)
	}
	return raw
}

func catalogAssertAbsent(t *testing.T, paths ...string) {
	t.Helper()
	for _, path := range paths {
		if _, err := os.Stat(path); !os.IsNotExist(err) {
			t.Fatalf("%s 应已清理：%v", path, err)
		}
	}
}

func catalogAssertSidecar(t *testing.T, engine *nativeEngine, id, category, kind string) {
	t.Helper()
	catalog := readModuleCatalog(filepath.Join(engine.downloader.moduleRoot(), id))
	if catalog.Category != category || catalog.Kind != kind {
		t.Fatalf("%s sidecar = (%q, %q), want (%q, %q)", id, catalog.Category, catalog.Kind, category, kind)
	}
}

func catalogAssertEffective(t *testing.T, engine *nativeEngine, id, category, kind string) {
	t.Helper()
	source := catalogSourceInfo(t, engine, id)
	if source.Category != category || source.Kind != kind {
		t.Fatalf("%s sourceList = (%q, %q), want (%q, %q)", id, source.Category, source.Kind, category, kind)
	}
	info := catalogModuleInfo(t, engine, id)
	if info.Category != category || info.Kind != kind {
		t.Fatalf("%s modules = (%q, %q), want (%q, %q)", id, info.Category, info.Kind, category, kind)
	}
}

func catalogAssertCatalog(t *testing.T, engine *nativeEngine, id, category, kind string) {
	t.Helper()
	catalogAssertSidecar(t, engine, id, category, kind)
	catalogAssertEffective(t, engine, id, category, kind)
}

func catalogRestartEngine(t *testing.T, dataDir string) *nativeEngine {
	t.Helper()
	engine := &nativeEngine{downloader: &Downloader{cfg: Config{dataDir: dataDir}}, cacheDirectory: t.TempDir()}
	engine.downloader.loadModules()
	loadedModules.Lock()
	ids := make([]string, 0, len(loadedModules.ids))
	for id := range loadedModules.ids {
		ids = append(ids, id)
	}
	loadedModules.Unlock()
	t.Cleanup(func() {
		for _, id := range ids {
			_, _ = engine.uninstallModule(id)
		}
	})
	return engine
}

func TestModuleContentKindRule(t *testing.T) {
	cases := []struct {
		name         string
		comic        bool
		novel        bool
		capabilities []string
		want         string
	}{
		{name: "empty", want: contentKindVideo},
		{name: "comic-flag", comic: true, capabilities: []string{"search", "comic"}, want: contentKindComic},
		{name: "comic-flag-both-capabilities", comic: true, capabilities: []string{"comic", "novel"}, want: contentKindMixed},
		{name: "novel-flag-both-capabilities", novel: true, capabilities: []string{"comic", "novel"}, want: contentKindMixed},
		{name: "novel-flag", novel: true, capabilities: []string{"novel"}, want: contentKindNovel},
		{name: "both-flags", comic: true, novel: true, capabilities: []string{"comic", "novel"}, want: contentKindMixed},
		{name: "both-capabilities", capabilities: []string{"search", "comic", "novel"}, want: contentKindMixed},
		{name: "both-flags-one-capability", comic: true, novel: true, capabilities: []string{"comic"}, want: contentKindMixed},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			manifest := ModuleManifest{Comic: tc.comic, Novel: tc.novel, Capabilities: tc.capabilities}
			if got := moduleContentKind(manifest, moduleManifestCapabilities(manifest)); got != tc.want {
				t.Fatalf("moduleContentKind = %q, want %q", got, tc.want)
			}
		})
	}
}

func TestModuleCatalogNormalization(t *testing.T) {
	for input, want := range map[string]string{
		" drama ": "drama",
		"OTHER":   "other",
		"service": "service",
		"bogus":   "",
		"":        "",
	} {
		if got := normalizeModuleCategory(input); got != want {
			t.Fatalf("normalizeModuleCategory(%q) = %q, want %q", input, got, want)
		}
	}
	for input, want := range map[string]string{
		" MIXED ": "mixed",
		"Comic":   "comic",
		"novel":   "novel",
		"video":   "video",
		"bogus":   "",
		"":        "",
	} {
		if got := normalizeModuleKind(input); got != want {
			t.Fatalf("normalizeModuleKind(%q) = %q, want %q", input, got, want)
		}
	}
	if catalog := parseModuleCatalog([]byte(`not json`)); catalog != (moduleCatalog{}) {
		t.Fatalf("invalid catalog = %+v", catalog)
	}
	if catalog := parseModuleCatalog([]byte(`{"category":" Drama ","kind":" MIXED "}`)); catalog.Category != "drama" || catalog.Kind != "mixed" {
		t.Fatalf("normalized catalog = %+v", catalog)
	}
	if catalog := parseModuleCatalog([]byte(`{"category":"bogus","kind":"bogus"}`)); catalog.Category != "" || catalog.Kind != "" {
		t.Fatalf("invalid catalog fields = %+v", catalog)
	}

	resolved := []struct {
		name             string
		manifestCategory string
		catalogCategory  string
		want             string
	}{
		{name: "catalog wins", manifestCategory: "video", catalogCategory: "anime", want: "anime"},
		{name: "invalid catalog falls back", manifestCategory: "video", catalogCategory: "bogus", want: "video"},
		{name: "missing catalog falls back", manifestCategory: " audio ", catalogCategory: "", want: "audio"},
		{name: "both missing", manifestCategory: "bogus", catalogCategory: "", want: ""},
	}
	for _, tc := range resolved {
		t.Run(tc.name, func(t *testing.T) {
			catalog := moduleCatalog{Category: tc.catalogCategory, Kind: contentKindVideo}
			if got := resolveModuleCategory(tc.manifestCategory, catalog); got != tc.want {
				t.Fatalf("resolveModuleCategory = %q, want %q", got, tc.want)
			}
		})
	}

	mixedManifest := ModuleManifest{Category: " Drama ", Comic: true, Capabilities: []string{"search", "comic", "novel"}}
	catalog := moduleCatalogForManifest(mixedManifest)
	if catalog.Category != "drama" || catalog.Kind != contentKindMixed {
		t.Fatalf("moduleCatalogForManifest = %+v", catalog)
	}
	invalidManifest := ModuleManifest{Category: "bogus", Novel: true, Capabilities: []string{"search", "comic", "novel"}}
	catalog = moduleCatalogForManifest(invalidManifest)
	if catalog.Category != "" || catalog.Kind != contentKindMixed {
		t.Fatalf("invalid category catalog = %+v", catalog)
	}

	directory := t.TempDir()
	if catalog := readModuleCatalog(directory); catalog != (moduleCatalog{}) {
		t.Fatalf("missing catalog = %+v", catalog)
	}
	if err := writeModuleCatalog(directory, moduleCatalog{Category: " DRAMA ", Kind: " MIXED "}); err != nil {
		t.Fatal(err)
	}
	raw, err := os.ReadFile(filepath.Join(directory, moduleCatalogFile))
	if err != nil {
		t.Fatal(err)
	}
	var fields map[string]any
	if err := json.Unmarshal(raw, &fields); err != nil {
		t.Fatal(err)
	}
	if fields["category"] != "drama" || fields["kind"] != "mixed" {
		t.Fatalf("catalog file = %s", raw)
	}
	if catalog := readModuleCatalog(directory); catalog.Category != "drama" || catalog.Kind != "mixed" {
		t.Fatalf("read catalog = %+v", catalog)
	}
}

func TestParseModuleIndexCategoryKind(t *testing.T) {
	if moduleIndexFormat != 1 {
		t.Fatalf("moduleIndexFormat = %d", moduleIndexFormat)
	}
	hash := strings.Repeat("a", 64)
	entry := func(id, category, kind string) moduleIndexEntry {
		return moduleIndexEntry{
			ID:       id,
			Name:     id,
			Version:  "1.0.0",
			API:      moduleAPIVersion,
			Repo:     "owner/" + id,
			Tag:      "v1.0.0",
			Category: category,
			Kind:     kind,
			SHA256:   map[string]string{moduleManifest: hash, moduleEntry: hash},
		}
	}
	entries, err := parseModuleIndex(catalogTestIndexJSON(t,
		entry("drama-module", "  Drama ", " MIXED "),
		entry("invalid-fields", "unknown", "weird"),
		entry("missing-fields", "", ""),
		entry("comic-fields", "COMIC", "Comic"),
	))
	if err != nil || len(entries) != 4 {
		t.Fatalf("entries = %+v, %v", entries, err)
	}
	wants := []struct{ id, category, kind string }{
		{"drama-module", "drama", "mixed"},
		{"invalid-fields", "", ""},
		{"missing-fields", "", ""},
		{"comic-fields", "comic", "comic"},
	}
	for index, want := range wants {
		if entries[index].ID != want.id || entries[index].Category != want.category || entries[index].Kind != want.kind {
			t.Fatalf("entry[%d] = %+v, want %+v", index, entries[index], want)
		}
	}
	raw, err := json.Marshal(moduleIndexEntry{ID: "fields", Category: "drama", Kind: "mixed"})
	if err != nil {
		t.Fatal(err)
	}
	var fields map[string]any
	if err := json.Unmarshal(raw, &fields); err != nil {
		t.Fatal(err)
	}
	if fields["category"] != "drama" || fields["kind"] != "mixed" {
		t.Fatalf("index entry fields = %s", raw)
	}
	raw, err = json.Marshal(moduleIndexEntry{ID: "fields"})
	if err != nil {
		t.Fatal(err)
	}
	fields = nil
	if err := json.Unmarshal(raw, &fields); err != nil {
		t.Fatal(err)
	}
	if _, exists := fields["category"]; exists {
		t.Fatalf("empty category was serialized: %s", raw)
	}
	if _, exists := fields["kind"]; exists {
		t.Fatalf("empty kind was serialized: %s", raw)
	}
}

func TestModuleIndexInstallPersistsCatalog(t *testing.T) {
	ctx := context.Background()
	manifest := catalogTestManifest(t, map[string]any{
		"category":     "video",
		"comic":        true,
		"capabilities": []string{"search", "comic", "novel"},
	})
	code := []byte(readingMixedScript)
	entry := catalogTestIndexEntry(t, "catalogdemo", "1.0.0", "drama", "mixed", manifest, code)
	server := catalogTestServer(t,
		map[string][]byte{"v1.json": catalogTestIndexJSON(t, entry)},
		map[string][]byte{"v1.0.0/manifest.json": manifest, "v1.0.0/main.js": code},
	)
	useCatalogIndexAddresses(t, server, "v1.json")
	previousBundled := bundledModules
	bundledModules = fstest.MapFS{}
	t.Cleanup(func() { bundledModules = previousBundled })
	dataDir := t.TempDir()
	engine := &nativeEngine{downloader: &Downloader{cfg: Config{dataDir: dataDir}, client: server.Client()}, moduleTransport: testModuleFixtureTransport(server), cacheDirectory: t.TempDir()}
	t.Cleanup(func() { _, _ = engine.uninstallModule("catalogdemo") })

	entries, mirror, err := engine.moduleIndex(ctx)
	if err != nil || mirror != 0 || len(entries) != 1 || entries[0].Category != "drama" || entries[0].Kind != "mixed" {
		t.Fatalf("index = %+v, mirror %d, %v", entries, mirror, err)
	}

	fallback, err := engine.prepareLegacyModule(ctx, "", "", "catalogdemo", false, "not-a-category")
	if err != nil || fallback.Category != "video" || fallback.Kind != contentKindMixed || fallback.Token == "" {
		t.Fatalf("invalid requested category prepare = %+v, %v", fallback, err)
	}
	if catalog := readModulePackageCatalog(engine.cacheDirectory, fallback.Token); catalog.Category != "video" || catalog.Kind != contentKindMixed {
		t.Fatalf("fallback staged catalog = %+v", catalog)
	}

	request, err := json.Marshal(map[string]any{"source": "catalogdemo", "category": entries[0].Category})
	if err != nil {
		t.Fatal(err)
	}
	prepared, err := nativeActions["prepareModule"].invoke(engine, ctx, actionEnvelope{}, request)
	if err != nil {
		t.Fatal(err)
	}
	info, ok := prepared.(nativeModuleInfo)
	if !ok || info.Category != "drama" || info.Kind != contentKindMixed || info.Installed || info.Token == "" {
		t.Fatalf("prepared = %#v, %v", prepared, err)
	}
	if catalog := readModulePackageCatalog(engine.cacheDirectory, info.Token); catalog.Category != "drama" || catalog.Kind != contentKindMixed {
		t.Fatalf("staged catalog = %+v", catalog)
	}

	result, err := engine.installModule(info.Token, false)
	if err != nil || result["source"] != "catalogdemo" || result["category"] != "drama" || result["kind"] != contentKindMixed {
		t.Fatalf("install = %v, %v", result, err)
	}
	catalogAssertCatalog(t, engine, "catalogdemo", "drama", contentKindMixed)
	if source := catalogSourceInfo(t, engine, "catalogdemo"); !source.Comic || !source.Novel || source.Bundled {
		t.Fatalf("source capabilities = %+v", source)
	}
	if installed := catalogReadManifest(t, engine, "catalogdemo"); string(installed) != string(manifest) {
		t.Fatalf("installed manifest changed:\n%s", installed)
	}
	catalogAssertAbsent(t,
		filepath.Join(engine.cacheDirectory, modulePackageFolder, info.Token+".zip"),
		modulePackageCatalogPath(engine.cacheDirectory, info.Token),
	)

	restarted := catalogRestartEngine(t, dataDir)
	catalogAssertCatalog(t, restarted, "catalogdemo", "drama", contentKindMixed)

	directory := filepath.Join(engine.downloader.moduleRoot(), "catalogdemo")
	sidecar := filepath.Join(directory, moduleCatalogFile)
	if err := os.WriteFile(sidecar, []byte(`{"category":"anime","kind":"bogus"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	loadedModules.Lock()
	engine.downloader.reloadModuleLocked("catalogdemo")
	loadedModules.Unlock()
	catalogAssertEffective(t, engine, "catalogdemo", "anime", contentKindMixed)

	if err := os.WriteFile(sidecar, []byte(`{"category":"bogus","kind":"mixed"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	loadedModules.Lock()
	engine.downloader.reloadModuleLocked("catalogdemo")
	loadedModules.Unlock()
	catalogAssertEffective(t, engine, "catalogdemo", "video", contentKindMixed)

	if err := os.Remove(sidecar); err != nil {
		t.Fatal(err)
	}
	loadedModules.Lock()
	engine.downloader.reloadModuleLocked("catalogdemo")
	loadedModules.Unlock()
	catalogAssertEffective(t, engine, "catalogdemo", "video", contentKindMixed)
}

func TestModuleUpdateRefreshesCatalog(t *testing.T) {
	ctx := context.Background()
	manifestV1 := catalogTestManifest(t, map[string]any{"version": "1.0.0", "category": "video"})
	manifestV2 := catalogTestManifest(t, map[string]any{"version": "1.1.0", "category": "video"})
	code := catalogTestExampleCode(t)
	entryV1 := catalogTestIndexEntry(t, "catalogdemo", "1.0.0", "drama", "video", manifestV1, code)
	entryV2 := catalogTestIndexEntry(t, "catalogdemo", "1.1.0", "anime", "video", manifestV2, code)
	server := catalogTestServer(t,
		map[string][]byte{
			"v1.json": catalogTestIndexJSON(t, entryV1),
			"v2.json": catalogTestIndexJSON(t, entryV2),
		},
		map[string][]byte{
			"v1.0.0/manifest.json": manifestV1,
			"v1.0.0/main.js":       code,
			"v1.1.0/manifest.json": manifestV2,
			"v1.1.0/main.js":       code,
		},
	)
	useCatalogIndexAddresses(t, server, "v1.json")
	previousBundled := bundledModules
	bundledModules = fstest.MapFS{}
	t.Cleanup(func() { bundledModules = previousBundled })
	dataDir := t.TempDir()
	engine := &nativeEngine{downloader: &Downloader{cfg: Config{dataDir: dataDir}, client: server.Client()}, moduleTransport: testModuleFixtureTransport(server), cacheDirectory: t.TempDir()}
	t.Cleanup(func() { _, _ = engine.uninstallModule("catalogdemo") })

	entries, _, err := engine.moduleIndex(ctx)
	if err != nil || len(entries) != 1 || entries[0].Category != "drama" {
		t.Fatalf("index v1 = %+v, %v", entries, err)
	}
	first, err := engine.prepareLegacyModule(ctx, "", "", "catalogdemo", false, entries[0].Category)
	if err != nil || first.Category != "drama" || first.Kind != contentKindVideo {
		t.Fatalf("prepare v1 = %+v, %v", first, err)
	}
	if _, err := engine.installModule(first.Token, false); err != nil {
		t.Fatal(err)
	}
	catalogAssertCatalog(t, engine, "catalogdemo", "drama", contentKindVideo)

	moduleIndexAddresses = []string{testModuleFixtureOrigin + "/index/v2.json"}
	entries, _, err = engine.moduleIndex(ctx)
	if err != nil || len(entries) != 1 || entries[0].Version != "1.1.0" || entries[0].Category != "anime" {
		t.Fatalf("index v2 = %+v, %v", entries, err)
	}
	updated, err := engine.prepareLegacyModule(ctx, "", "", "catalogdemo", false, entries[0].Category)
	if err != nil || !updated.Installed || updated.Previous != "1.0.0" || updated.Category != "anime" || updated.Kind != contentKindVideo {
		t.Fatalf("prepare v2 = %+v, %v", updated, err)
	}
	result, err := engine.installModule(updated.Token, false)
	if err != nil || result["category"] != "anime" || result["kind"] != contentKindVideo {
		t.Fatalf("install v2 = %v, %v", result, err)
	}
	catalogAssertCatalog(t, engine, "catalogdemo", "anime", contentKindVideo)
	if installed := catalogReadManifest(t, engine, "catalogdemo"); string(installed) != string(manifestV2) {
		t.Fatalf("installed manifest = %s", installed)
	}
	restarted := catalogRestartEngine(t, dataDir)
	catalogAssertCatalog(t, restarted, "catalogdemo", "anime", contentKindVideo)
}

func TestModuleBundledPrepareCarriesCategory(t *testing.T) {
	ctx := context.Background()
	id := "catalogbundled"
	manifest := catalogTestManifest(t, map[string]any{
		"id":           id,
		"category":     "video",
		"comic":        true,
		"capabilities": []string{"search", "comic", "novel"},
	})
	code := []byte(readingMixedScript)
	previousBundled := bundledModules
	bundledModules = fstest.MapFS{
		id + "/" + moduleManifest: {Data: manifest},
		id + "/" + moduleEntry:    {Data: code},
	}
	t.Cleanup(func() { bundledModules = previousBundled })
	engine := &nativeEngine{downloader: &Downloader{cfg: Config{dataDir: t.TempDir()}}, cacheDirectory: t.TempDir()}
	t.Cleanup(func() { _, _ = engine.uninstallModule(id) })

	entries := bundledIndexEntries()
	if len(entries) != 1 || entries[0].ID != id || entries[0].Category != "video" || entries[0].Kind != contentKindMixed || !entries[0].Bundled {
		t.Fatalf("bundled entries = %+v", entries)
	}
	prepared, err := engine.prepareLegacyModule(ctx, "", "", id, true, "anime")
	if err != nil || prepared.Category != "anime" || prepared.Kind != contentKindMixed {
		t.Fatalf("bundled prepare = %+v, %v", prepared, err)
	}
	if catalog := readModulePackageCatalog(engine.cacheDirectory, prepared.Token); catalog.Category != "anime" || catalog.Kind != contentKindMixed {
		t.Fatalf("bundled staged catalog = %+v", catalog)
	}
	result, err := engine.installModule(prepared.Token, false)
	if err != nil || result["category"] != "anime" || result["kind"] != contentKindMixed {
		t.Fatalf("bundled install = %v, %v", result, err)
	}
	catalogAssertCatalog(t, engine, id, "anime", contentKindMixed)
	source := catalogSourceInfo(t, engine, id)
	if !source.Bundled || !source.Comic || !source.Novel {
		t.Fatalf("bundled source = %+v", source)
	}
	if installed := catalogReadManifest(t, engine, id); string(installed) != string(manifest) {
		t.Fatalf("bundled manifest changed:\n%s", installed)
	}
}

func TestModuleSideloadCategoryFallback(t *testing.T) {
	ctx := context.Background()
	code := catalogTestExampleCode(t)
	urlManifest := catalogTestManifest(t, map[string]any{
		"id":           "catalogurl",
		"comic":        true,
		"capabilities": []string{"search", "comic"},
	})
	urlCode := []byte(readingComicScript)
	urlPackage := testModuleZipBytes(t, "catalogurl/", map[string]string{
		moduleManifest: string(urlManifest),
		moduleEntry:    string(urlCode),
	})
	server := httptest.NewServer(http.HandlerFunc(func(writer http.ResponseWriter, request *http.Request) {
		if request.URL.Path != "/packages/catalogurl.zip" {
			http.NotFound(writer, request)
			return
		}
		_, _ = writer.Write(urlPackage)
	}))
	t.Cleanup(server.Close)

	previousBundled := bundledModules
	bundledModules = fstest.MapFS{}
	t.Cleanup(func() { bundledModules = previousBundled })
	dataDir := t.TempDir()
	engine := &nativeEngine{downloader: &Downloader{cfg: Config{dataDir: dataDir}, client: server.Client()}, moduleTransport: testModuleFixtureTransport(server), cacheDirectory: t.TempDir()}
	t.Cleanup(func() {
		for _, id := range []string{"catalogfile", "catalogurl", "cataloginvalid"} {
			_, _ = engine.uninstallModule(id)
		}
	})

	fileManifest := catalogTestManifest(t, map[string]any{"id": "catalogfile", "category": "audio"})
	filePackage := testModulePackage(t, "catalogfile/", map[string]string{
		moduleManifest: string(fileManifest),
		moduleEntry:    string(code),
	})
	fileInfo, err := engine.prepareLegacyModule(ctx, filePackage, "", "", false, "drama")
	if err != nil || fileInfo.Category != "audio" || fileInfo.Kind != contentKindVideo {
		t.Fatalf("file prepare = %+v, %v", fileInfo, err)
	}
	if catalog := readModulePackageCatalog(engine.cacheDirectory, fileInfo.Token); catalog.Category != "audio" || catalog.Kind != contentKindVideo {
		t.Fatalf("file staged catalog = %+v", catalog)
	}
	if err := os.Remove(modulePackageCatalogPath(engine.cacheDirectory, fileInfo.Token)); err != nil {
		t.Fatal(err)
	}
	result, err := engine.installModule(fileInfo.Token, false)
	if err != nil || result["category"] != "audio" || result["kind"] != contentKindVideo {
		t.Fatalf("file install = %v, %v", result, err)
	}
	catalogAssertCatalog(t, engine, "catalogfile", "audio", contentKindVideo)
	if installed := catalogReadManifest(t, engine, "catalogfile"); string(installed) != string(fileManifest) {
		t.Fatalf("file manifest changed:\n%s", installed)
	}

	urlInfo, err := engine.prepareLegacyModule(ctx, "", server.URL+"/packages/catalogurl.zip", "", false, "drama")
	if err != nil || urlInfo.Category != "" || urlInfo.Kind != contentKindComic {
		t.Fatalf("url prepare = %+v, %v", urlInfo, err)
	}
	if catalog := readModulePackageCatalog(engine.cacheDirectory, urlInfo.Token); catalog.Category != "" || catalog.Kind != contentKindComic {
		t.Fatalf("url staged catalog = %+v", catalog)
	}
	result, err = engine.installModule(urlInfo.Token, false)
	if err != nil || result["category"] != "" || result["kind"] != contentKindComic {
		t.Fatalf("url install = %v, %v", result, err)
	}
	catalogAssertCatalog(t, engine, "catalogurl", "", contentKindComic)
	if source := catalogSourceInfo(t, engine, "catalogurl"); !source.Comic || source.Novel {
		t.Fatalf("url source = %+v", source)
	}
	if installed := catalogReadManifest(t, engine, "catalogurl"); string(installed) != string(urlManifest) {
		t.Fatalf("url manifest changed:\n%s", installed)
	}

	invalidManifest := catalogTestManifest(t, map[string]any{"id": "cataloginvalid", "category": "bogus"})
	invalidPackage := testModulePackage(t, "cataloginvalid/", map[string]string{
		moduleManifest: string(invalidManifest),
		moduleEntry:    string(code),
	})
	invalidInfo, err := engine.prepareLegacyModule(ctx, invalidPackage, "", "", false, "drama")
	if err != nil || invalidInfo.Category != "" || invalidInfo.Kind != contentKindVideo {
		t.Fatalf("invalid prepare = %+v, %v", invalidInfo, err)
	}
	if catalog := readModulePackageCatalog(engine.cacheDirectory, invalidInfo.Token); catalog.Category != "" || catalog.Kind != contentKindVideo {
		t.Fatalf("invalid staged catalog = %+v", catalog)
	}
	result, err = engine.installModule(invalidInfo.Token, false)
	if err != nil || result["category"] != "" || result["kind"] != contentKindVideo {
		t.Fatalf("invalid install = %v, %v", result, err)
	}
	catalogAssertCatalog(t, engine, "cataloginvalid", "", contentKindVideo)
	if installed := catalogReadManifest(t, engine, "cataloginvalid"); string(installed) != string(invalidManifest) {
		t.Fatalf("invalid manifest changed:\n%s", installed)
	}
}

func TestModulePackInstallPersistsManifestCatalog(t *testing.T) {
	ctx := context.Background()
	code := catalogTestExampleCode(t)
	mixedCode := []byte(readingMixedScript)
	comicManifest := catalogTestManifest(t, map[string]any{
		"id":           "catalogpack1",
		"category":     "anime",
		"comic":        true,
		"capabilities": []string{"search", "comic", "novel"},
	})
	novelManifest := catalogTestManifest(t, map[string]any{
		"id":           "catalogpack2",
		"category":     "novel",
		"novel":        true,
		"capabilities": []string{"search", "comic", "novel"},
	})
	invalidManifest := catalogTestManifest(t, map[string]any{"id": "catalogpack3", "category": "bogus"})
	pack := testModulePack(t, map[string]map[string]string{
		"catalogpack1/": {moduleManifest: string(comicManifest), moduleEntry: string(mixedCode)},
		"catalogpack2/": {moduleManifest: string(novelManifest), moduleEntry: string(mixedCode)},
		"catalogpack3/": {moduleManifest: string(invalidManifest), moduleEntry: string(code)},
	})
	previousBundled := bundledModules
	bundledModules = fstest.MapFS{}
	t.Cleanup(func() { bundledModules = previousBundled })
	engine := &nativeEngine{downloader: &Downloader{cfg: Config{dataDir: t.TempDir()}}, cacheDirectory: t.TempDir()}
	t.Cleanup(func() {
		for _, id := range []string{"catalogpack1", "catalogpack2", "catalogpack3"} {
			_, _ = engine.uninstallModule(id)
		}
	})

	prepared, err := engine.prepareModuleRequest(ctx, pack, "", "", false, "drama")
	if err != nil {
		t.Fatal(err)
	}
	data, ok := prepared.(map[string]any)
	if !ok || data["pack"] != true {
		t.Fatalf("pack prepare = %#v", prepared)
	}
	token, _ := data["token"].(string)
	entries, ok := data["modules"].([]nativeModulePackEntry)
	if !ok || len(entries) != 3 || token == "" {
		t.Fatalf("pack entries = %#v", data["modules"])
	}
	for _, entry := range entries {
		if entry.Error != "" {
			t.Fatalf("pack entry error = %+v", entry)
		}
	}
	if _, err := os.Stat(modulePackageCatalogPath(engine.cacheDirectory, token)); !os.IsNotExist(err) {
		t.Fatalf("pack unexpectedly wrote a staged catalog: %v", err)
	}
	result, err := engine.installModulePack(token)
	if err != nil {
		t.Fatal(err)
	}
	if failed := result["failures"].([]nativeModulePackFailure); len(failed) != 0 {
		t.Fatalf("pack failures = %+v", failed)
	}
	installed, ok := result["installed"].([]string)
	if !ok || len(installed) != 3 {
		t.Fatalf("pack installed = %v", result["installed"])
	}
	for _, id := range []string{"catalogpack1", "catalogpack2", "catalogpack3"} {
		if !slicesContains(installed, id) {
			t.Fatalf("pack installed missing %s: %v", id, installed)
		}
	}
	catalogAssertCatalog(t, engine, "catalogpack1", "anime", contentKindMixed)
	catalogAssertCatalog(t, engine, "catalogpack2", "novel", contentKindMixed)
	catalogAssertCatalog(t, engine, "catalogpack3", "", contentKindVideo)
	if source := catalogSourceInfo(t, engine, "catalogpack1"); !source.Comic || !source.Novel {
		t.Fatalf("pack1 source = %+v", source)
	}
	if source := catalogSourceInfo(t, engine, "catalogpack2"); !source.Comic || !source.Novel {
		t.Fatalf("pack2 source = %+v", source)
	}
	if installed := catalogReadManifest(t, engine, "catalogpack1"); string(installed) != string(comicManifest) {
		t.Fatalf("pack1 manifest changed:\n%s", installed)
	}
	if installed := catalogReadManifest(t, engine, "catalogpack2"); string(installed) != string(novelManifest) {
		t.Fatalf("pack2 manifest changed:\n%s", installed)
	}
	if installed := catalogReadManifest(t, engine, "catalogpack3"); string(installed) != string(invalidManifest) {
		t.Fatalf("pack3 manifest changed:\n%s", installed)
	}
	catalogAssertAbsent(t,
		filepath.Join(engine.cacheDirectory, modulePackageFolder, token+".zip"),
		modulePackageCatalogPath(engine.cacheDirectory, token),
	)
}

func slicesContains(values []string, target string) bool {
	for _, value := range values {
		if value == target {
			return true
		}
	}
	return false
}
