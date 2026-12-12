package core

import (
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
