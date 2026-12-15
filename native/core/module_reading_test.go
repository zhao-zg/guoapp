package core

import (
	"context"
	"os"
	"reflect"
	"testing"
)

func TestModuleReadingManifestValidation(t *testing.T) {
	invalid := []string{
		`{"id":"badread1","name":"同时声明","runtime":"js","api":1,"adult":false,"comic":true,"novel":true,"capabilities":["comic","novel"]}`,
		`{"id":"badread2","name":"缺漫画能力","runtime":"js","api":1,"adult":false,"comic":true,"capabilities":["search"]}`,
		`{"id":"badread3","name":"缺小说能力","runtime":"js","api":1,"adult":false,"novel":true,"capabilities":["search"]}`,
		`{"id":"badread4","name":"缺书架能力","runtime":"js","api":1,"adult":false,"libraryKinds":[{"id":"favorites","name":"收藏"}],"capabilities":["search"]}`,
		`{"id":"badread5","name":"非法标识","runtime":"js","api":1,"adult":false,"libraryKinds":[{"id":"Fav|orites","name":"收藏"}],"capabilities":["library"]}`,
		`{"id":"badread6","name":"缺名称","runtime":"js","api":1,"adult":false,"libraryKinds":[{"id":"favorites"}],"capabilities":["library"]}`,
		`{"id":"badread7","name":"非法样式","runtime":"js","api":1,"adult":false,"libraryKinds":[{"id":"favorites","name":"收藏","style":"grid"}],"capabilities":["library"]}`,
		`{"id":"badread8","name":"重复分类","runtime":"js","api":1,"adult":false,"libraryKinds":[{"id":"favorites","name":"收藏"},{"id":"favorites","name":"收藏2"}],"capabilities":["library"]}`,
	}
	for _, raw := range invalid {
		if _, _, err := parseModuleManifest([]byte(raw)); err == nil {
			t.Fatalf("expected manifest error for %s", raw)
		}
	}

	valid := `{"id":"goodread","name":"合法","runtime":"js","api":1,"adult":false,"comic":true,"capabilities":["search","comic","library"],"libraryKinds":[{"id":"favorites","name":"收藏"},{"id":"history","name":"历史","style":"avatar"},{"id":"reservations","name":"预约","style":"cover"}]}`
	manifest, capabilities, err := parseModuleManifest([]byte(valid))
	if err != nil {
		t.Fatal(err)
	}
	if !capabilities[reflect.TypeFor[ComicProvider]()] || capabilities[reflect.TypeFor[LibraryProvider]()] == false {
		t.Fatalf("capabilities = %+v", capabilities)
	}
	if manifest.LibraryKinds[0].Style != "cover" || manifest.LibraryKinds[1].Style != "avatar" {
		t.Fatalf("libraryKinds = %+v", manifest.LibraryKinds)
	}
}

const readingComicManifest = `{"id":"comictest","name":"漫画测试","runtime":"js","api":1,"adult":false,"hosts":["example.com"],"capabilities":["search","comic"],"comic":true}`

const readingComicScript = `
module.exports = {
  catalogPage() { return { items: [{ id: host.dramaId("c1"), title: "漫画" }], hasMore: false }; },
  detail() { return { drama: { id: host.dramaId("c1"), title: "漫画" }, chapters: [{ id: "1", title: "第1话", pageUrl: "https://example.com/comic/1" }] }; },
  resolveMedia() { const e = new Error("漫画模组不支援播放"); e.notImplemented = true; throw e; },
  comicPages(task) { return { pages: [{ url: "https://example.com/1.jpg", referer: task.chapter.pageUrl }, { url: "" }] }; },
};
`

const readingNovelManifest = `{"id":"noveltest","name":"小说测试","runtime":"js","api":1,"adult":false,"hosts":["example.com"],"capabilities":["search","novel"],"novel":true}`

const readingNovelScript = `
module.exports = {
  catalogPage() { return { items: [], hasMore: false }; },
  detail() { return { drama: { id: host.dramaId("n1"), title: "小说" }, chapters: [{ id: "1", title: "第1章" }] }; },
  resolveMedia() { throw new Error("小说模组不支援播放"); },
  novelText(task) { return { title: task.chapter.title, paragraphs: ["第一段", "  ", "第二段"], nextId: host.chapterId(task.dramaId, 2) }; },
};
`

const readingLibraryManifest = `{"id":"librarytest","name":"书架测试","runtime":"js","api":1,"adult":false,"hosts":["example.com"],"capabilities":["search","library"],"libraryKinds":[{"id":"favorites","name":"收藏"},{"id":"history","name":"历史","style":"avatar"}]}`

const readingLibraryScript = `
module.exports = {
  catalogPage() { return { items: [], hasMore: false }; },
  detail() { return { drama: { id: host.dramaId("l1"), title: "作品" }, chapters: [{ id: "1", title: "第1集" }] }; },
  resolveMedia() { throw new Error("书架模组不支援播放"); },
  libraryItems(kind, page) { return { items: [{ id: host.dramaId("l1"), title: "作品-" + kind + "-" + page }], hasMore: page < 2 }; },
  libraryWrite() { const e = new Error("本站收藏需要浏览器登录"); e.notImplemented = true; throw e; },
};
`

func newReadingEngine(t *testing.T, directory string) *nativeEngine {
	t.Helper()
	return newReadingEngineWithHost(t, directory, &moduleTestHost{state: map[string][]byte{}})
}

func newReadingEngineWithHost(t *testing.T, directory string, host *moduleTestHost) *nativeEngine {
	t.Helper()
	module, err := readModule(directory)
	if err != nil {
		t.Fatal(err)
	}
	descriptor := module.descriptor()
	p := module.provider(host)
	Register(descriptor, func(Host) Provider { return p })
	t.Cleanup(func() { Unregister(descriptor.ID) })
	return &nativeEngine{
		downloader:     &Downloader{providers: map[string]Provider{descriptor.ID: p}},
		covers:         newNativeCoverCache(t.TempDir(), nil),
		cacheDirectory: t.TempDir(),
	}
}

func readingSourceInfo(t *testing.T, engine *nativeEngine, id string) nativeSourceInfo {
	t.Helper()
	for _, info := range engine.sourceList() {
		if info.ID == id {
			return info
		}
	}
	t.Fatalf("sourceList 中没有 %q", id)
	return nativeSourceInfo{}
}

func TestModuleComicProviderDispatch(t *testing.T) {
	directory := writeTestModule(t, readingComicManifest, readingComicScript)
	engine := newReadingEngine(t, directory)
	ctx := context.Background()

	p, descriptor, err := engine.readingProvider("comictest")
	if err != nil {
		t.Fatal(err)
	}
	if descriptor.Kind != contentKindComic {
		t.Fatalf("descriptor.Kind = %q", descriptor.Kind)
	}
	if _, ok := providerAs[ComicProvider](p); !ok {
		t.Fatal("comic capability does not expose ComicProvider")
	}
	if _, ok := providerAs[NovelProvider](p); ok {
		t.Fatal("comic module unexpectedly exposes NovelProvider")
	}

	pages, err := engine.readingComicPages(ctx, readingContentRequest{
		Source:  "comictest",
		Drama:   LibraryDrama{ID: "comictest:c1", SourceID: "c1"},
		Chapter: Chapter{ID: "1", PageURL: "https://example.com/comic/1"},
		Index:   1,
	})
	if err != nil || len(pages.Pages) != 1 || pages.Pages[0].Referer != "https://example.com/comic/1" {
		t.Fatalf("comicPages = %+v, %v", pages, err)
	}
	if _, err := engine.readingNovelText(ctx, readingContentRequest{Source: "comictest", Drama: LibraryDrama{ID: "comictest:c1"}}); err == nil {
		t.Fatal("comic source unexpectedly served novelText")
	}
	if !readingSourceInfo(t, engine, "comictest").Comic {
		t.Fatal("sourceList missing comic capability")
	}
	if _, err := engine.readingComicImage(ctx, comicImageRequest{Source: "comictest", URL: "https://evil.invalid/1.jpg"}); err == nil {
		t.Fatal("comicImage allowed non-whitelisted address")
	}
}

func TestModuleComicImageProxy(t *testing.T) {
	directory := writeTestModule(t, readingComicManifest, readingComicScript)
	host := &moduleTestHost{
		state:     map[string][]byte{},
		fetchBody: append([]byte{0xFF, 0xD8, 0xFF, 0xE0}, make([]byte, 32)...),
	}
	engine := newReadingEngineWithHost(t, directory, host)
	result, err := engine.readingComicImage(context.Background(), comicImageRequest{
		Source:  "comictest",
		URL:     "https://example.com/1.jpg",
		Referer: "https://example.com/comic/1",
	})
	if err != nil {
		t.Fatalf("comicImage = %v", err)
	}
	path, _ := result["path"].(string)
	body, readErr := os.ReadFile(path)
	if readErr != nil || !isImagePayload(body) {
		t.Fatalf("comicImage path = %q, %v", path, readErr)
	}
	if len(host.requests) == 0 {
		t.Fatal("comicImage 未经过站源请求链路")
	}
	header := host.requests[len(host.requests)-1].Header
	if header["User-Agent"] == "" || header["Referer"] != "https://example.com/comic/1" {
		t.Fatalf("headers = %+v", header)
	}
}

func TestModuleNovelProviderDispatch(t *testing.T) {
	directory := writeTestModule(t, readingNovelManifest, readingNovelScript)
	engine := newReadingEngine(t, directory)
	chapter, err := engine.readingNovelText(context.Background(), readingContentRequest{
		Source:  "noveltest",
		Drama:   LibraryDrama{ID: "noveltest:n1", SourceID: "n1"},
		Chapter: Chapter{ID: "1", Title: "第一章"},
		Index:   1,
	})
	if err != nil {
		t.Fatal(err)
	}
	if len(chapter.Paragraphs) != 2 || chapter.Paragraphs[1] != "第二段" || chapter.NextID == "" {
		t.Fatalf("novelText = %+v", chapter)
	}
	if _, err := engine.readingComicPages(context.Background(), readingContentRequest{Source: "noveltest", Drama: LibraryDrama{ID: "noveltest:n1"}}); err == nil {
		t.Fatal("novel source unexpectedly served comicPages")
	}
	if !readingSourceInfo(t, engine, "noveltest").Novel {
		t.Fatal("sourceList missing novel capability")
	}
}

func TestModuleLibraryProviderDispatch(t *testing.T) {
	directory := writeTestModule(t, readingLibraryManifest, readingLibraryScript)
	engine := newReadingEngine(t, directory)
	ctx := context.Background()

	kinds, err := engine.readingLibraryKinds("librarytest")
	rows := kinds["kinds"].([]LibraryKind)
	if err != nil || len(rows) != 2 || rows[1].Style != "avatar" {
		t.Fatalf("libraryKinds = %+v, %v", kinds, err)
	}
	page, err := engine.readingLibraryItems(ctx, libraryItemsRequest{Source: "librarytest", Kind: "favorites", Page: 1})
	if err != nil {
		t.Fatal(err)
	}
	items := page["items"].([]LibraryDrama)
	if len(items) != 1 || items[0].Title != "作品-favorites-1" {
		t.Fatalf("libraryItems = %+v", page)
	}
	written, err := engine.readingLibraryWrite(ctx, libraryWriteRequest{
		Source: "librarytest",
		Kind:   "favorites",
		Add:    true,
		Drama:  LibraryDrama{ID: "librarytest:l1", SourceID: "l1", Title: "作品"},
	})
	if err != nil || written["unsupported"] != true {
		t.Fatalf("libraryWrite = %+v, %v", written, err)
	}
	if kinds := readingSourceInfo(t, engine, "librarytest").LibraryKinds; len(kinds) != 2 || kinds[1].Style != "avatar" {
		t.Fatalf("sourceList libraryKinds = %+v", kinds)
	}
}
