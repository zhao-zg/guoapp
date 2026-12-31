package core

import (
	"context"
	"encoding/json"
	"errors"
	"strings"
	"testing"
)

func TestModuleManifestRequirements(t *testing.T) {
	if got := moduleManifestRequirements(ModuleManifest{}); len(got) != 0 {
		t.Fatalf("empty manifest requirements = %v", got)
	}
	login := ModuleManifest{Auth: &ModuleAuth{URL: " https://x.example/login "}}
	if got := moduleManifestRequirements(login); len(got) != 1 || got[0] != "login" {
		t.Fatalf("login requirements = %v", got)
	}
	blank := ModuleManifest{Auth: &ModuleAuth{URL: "  "}}
	if got := moduleManifestRequirements(blank); len(got) != 0 {
		t.Fatalf("blank auth requirements = %v", got)
	}
	settings := ModuleManifest{Settings: ModuleSettings{Defaults: map[string]any{"baseUrl": "https://x.example"}}}
	if got := moduleManifestRequirements(settings); len(got) != 1 || got[0] != "settings" {
		t.Fatalf("settings requirements = %v", got)
	}
	schema := ModuleManifest{Settings: ModuleSettings{Schema: []ModuleSetting{{ID: "baseUrl"}}}}
	if got := moduleManifestRequirements(schema); len(got) != 1 || got[0] != "settings" {
		t.Fatalf("schema requirements = %v", got)
	}
	both := ModuleManifest{
		Auth:     &ModuleAuth{URL: "https://x.example/login"},
		Settings: ModuleSettings{Schema: []ModuleSetting{{ID: "baseUrl"}}},
	}
	if got := moduleManifestRequirements(both); len(got) != 2 || got[0] != "login" || got[1] != "settings" {
		t.Fatalf("combined requirements = %v", got)
	}
}

func TestParseModuleIndexRequirements(t *testing.T) {
	hash := strings.Repeat("a", 64)
	entry := func(id, requirements string) string {
		return `{"id":"` + id + `","name":"` + id + `","version":"1.0.0","api":1,"adult":false,` +
			`"repo":"owner/` + id + `","tag":"v1.0.0","sha256":{"manifest.json":"` + hash + `","main.js":"` + hash + `"},` +
			`"category":"video","kind":"video",` + requirements + `}`
	}
	raw := `{"format":1,"modules":[` +
		entry("reqtest", `"requirements":["settings","bogus","login","login",3]`) + `,` +
		entry("strreq", `"requirements":"login"`) + `,` +
		entry("numreq", `"requirements":5`) +
		`]}`
	entries, err := parseModuleIndex([]byte(raw))
	if err != nil || len(entries) != 3 {
		t.Fatalf("entries = %+v, %v", entries, err)
	}
	byID := map[string]moduleIndexEntry{}
	for _, item := range entries {
		byID[item.ID] = item
	}
	got := byID["reqtest"].Requirements
	if len(got) != 2 || got[0] != "login" || got[1] != "settings" {
		t.Fatalf("normalized requirements = %v", got)
	}
	if len(byID["strreq"].Requirements) != 0 || len(byID["numreq"].Requirements) != 0 {
		t.Fatalf("malformed requirements should be ignored: %+v", byID)
	}
	encoded, err := json.Marshal(byID["reqtest"])
	if err != nil || !strings.Contains(string(encoded), `"requirements":["login","settings"]`) {
		t.Fatalf("encoded entry = %s, %v", encoded, err)
	}
	if encoded, _ := json.Marshal(byID["strreq"]); strings.Contains(string(encoded), "requirements") {
		t.Fatalf("empty requirements should be omitted: %s", encoded)
	}
}

func probeTestProvider(t *testing.T, id, code string) Provider {
	t.Helper()
	directory := writeTestModule(t, `{"id":"`+id+`","name":"探测测试","runtime":"js","api":1,"adult":false,"hosts":["api.example.invalid"]}`, code)
	module, err := readModule(directory)
	if err != nil {
		t.Fatal(err)
	}
	return module.provider(&moduleTestHost{state: map[string][]byte{}})
}

func TestProbeProviderClassifiesModules(t *testing.T) {
	ctx := context.Background()
	home := probeTestProvider(t, "probehome", `
module.exports = {
  categories() { return []; },
  catalogPage() { return { items: [{ id: "home-1", title: "首页剧" }], hasMore: false }; },
};`)
	if got := probeProvider(ctx, "probehome", home); got.State != moduleProbeOK || got.Items != 1 || got.Error != "" {
		t.Fatalf("home probe = %+v", got)
	}
	fallback := probeTestProvider(t, "probefallback", `
module.exports = {
  categories() { return [{ id: "" }, { id: "c1" }, { id: "c1" }, { id: "c2" }]; },
  catalogPage(page, category) {
    if (category === "c2") return { items: [{ id: "i1", title: "剧一" }, { id: "i2", title: "剧二" }], hasMore: false };
    return { items: [], hasMore: false };
  },
};`)
	if got := probeProvider(ctx, "probefallback", fallback); got.State != moduleProbeOK || got.Items != 2 || got.Error != "" {
		t.Fatalf("category fallback probe = %+v", got)
	}
	partial := probeTestProvider(t, "probepartial", `
module.exports = {
  categories() { return { items: [{ id: "c1" }], incomplete: true }; },
  catalogPage(page, category) {
    if (!category) throw new Error("首页请求超时");
    return { items: [{ id: "i1", title: "剧一" }], hasMore: false };
  },
};`)
	if got := probeProvider(ctx, "probepartial", partial); got.State != moduleProbeOK || got.Items != 1 || got.Error != "" {
		t.Fatalf("home-error probe = %+v", got)
	}
	empty := probeTestProvider(t, "probeempty", `
module.exports = {
  categories() { return [{ id: "c1" }, { id: "c2" }, { id: "c3" }]; },
  catalogPage(page, category) {
    if (category === "c3") throw new Error("不应访问第三个分类");
    return { items: [], hasMore: false };
  },
};`)
	if got := probeProvider(ctx, "probeempty", empty); got.State != moduleProbeEmpty || got.Error != "" {
		t.Fatalf("empty probe = %+v", got)
	}
	failed := probeTestProvider(t, "probefailed", `
module.exports = {
  categories() { throw new Error("分类不可用"); },
  catalogPage() { throw new Error("首页不可用"); },
};`)
	if got := probeProvider(ctx, "probefailed", failed); got.State != moduleProbeFailed || !strings.Contains(got.Error, "首页不可用") {
		t.Fatalf("failed probe = %+v", got)
	}
	if got := probeProvider(ctx, "nilprovider", nil); got.State != moduleProbeFailed || got.Error == "" {
		t.Fatalf("nil provider probe = %+v", got)
	}
}

func TestProbeProviderUsesLiveChannels(t *testing.T) {
	provider := liveTestProvider(t)
	got := probeProvider(context.Background(), "livetest", provider)
	if got.State != moduleProbeOK || got.Items != 2 || got.Error != "" {
		t.Fatalf("live probe = %+v", got)
	}
}

// A continuous-feed home may make several upstream requests; a small category
// is enough to prove the provider can return content without loading the home.
type probeContinuousProvider struct {
	Provider
	calls []string
}

func (p *probeContinuousProvider) Descriptor() SourceDescriptor {
	return SourceDescriptor{ID: "continuous", ContinuousFeed: true}
}

func (p *probeContinuousProvider) Categories(context.Context, bool) ([]Category, error) {
	p.calls = append(p.calls, "categories")
	return []Category{{ID: "drama", Name: "剧集"}}, ErrCategoriesIncomplete
}

func (p *probeContinuousProvider) CatalogPage(_ context.Context, _ int, category string) ([]Drama, bool, error) {
	p.calls = append(p.calls, category)
	if category == "" {
		return nil, false, context.DeadlineExceeded
	}
	return []Drama{{ID: "continuous:demo", Title: "fixture"}}, false, nil
}

func TestProbeProviderContinuousFeedUsesCategoryFirst(t *testing.T) {
	provider := &probeContinuousProvider{}
	got := probeProvider(context.Background(), "continuous", provider)
	if got.State != moduleProbeOK || got.Items != 1 || strings.Join(provider.calls, ",") != "categories,drama" {
		t.Fatalf("continuous probe = %+v, calls = %v", got, provider.calls)
	}
}

func TestVerifiedCatalogItemsCountsOnlyUniqueValidIDs(t *testing.T) {
	items := []LibraryDrama{{ID: "a"}, {ID: "a"}, {ID: ""}, {ID: " "}, {ID: "b"}}
	if got := verifiedCatalogItems(items); got != 2 {
		t.Fatalf("verified item count = %d", got)
	}
	if got := verifiedCatalogItems(nil); got != 0 {
		t.Fatalf("empty verified item count = %d", got)
	}
}

type deepProbeProvider struct {
	Provider
	descriptor  SourceDescriptor
	calls       []string
	categoryHit bool
	searchHit   bool
	blocked     bool
}

func (p *deepProbeProvider) Descriptor() SourceDescriptor { return p.descriptor }
func (p *deepProbeProvider) Categories(context.Context, bool) ([]Category, error) {
	p.calls = append(p.calls, "categories")
	return []Category{{ID: "a"}, {ID: "b"}, {ID: "c"}, {ID: "d"}}, nil
}
func (p *deepProbeProvider) CatalogPage(_ context.Context, _ int, category string) ([]Drama, bool, error) {
	p.calls = append(p.calls, "catalog:"+category)
	if p.blocked {
		return nil, false, errors.New("upstream HTTP 403")
	}
	if p.categoryHit && category == "c" {
		return []Drama{{ID: "third"}}, false, nil
	}
	return nil, false, nil
}
func (p *deepProbeProvider) Search(_ context.Context, _ int, query string) ([]Drama, bool, error) {
	p.calls = append(p.calls, "search:"+query)
	if p.searchHit {
		return []Drama{{ID: "found"}, {ID: "found"}, {ID: " "}}, false, nil
	}
	return nil, false, nil
}

func TestDeepProbeSearchIsPositiveOnly(t *testing.T) {
	p := &deepProbeProvider{descriptor: SourceDescriptor{ID: "deepcomic", Kind: "comic"}, searchHit: true}
	if got := probeProvider(context.Background(), "deepcomic", p); got.State != moduleProbeEmpty || strings.Contains(strings.Join(p.calls, ","), "search:") {
		t.Fatalf("quick probe = %+v, calls %v", got, p.calls)
	}
	p.calls = nil
	if got := probeProviderWithDepth(context.Background(), "deepcomic", p, true); got.State != moduleProbeOK || got.Items != 1 || !strings.Contains(strings.Join(p.calls, ","), "search:漫画") {
		t.Fatalf("deep probe = %+v, calls %v", got, p.calls)
	}
	p.calls = nil
	p.searchHit = false
	if got := probeProviderWithDepth(context.Background(), "deepcomic", p, true); got.State != moduleProbeEmpty {
		t.Fatalf("empty search = %+v", got)
	}
}

func TestDeepProbeThirdCategoryWithoutAdultSearch(t *testing.T) {
	p := &deepProbeProvider{descriptor: SourceDescriptor{ID: "deepcategory", Adult: true}, categoryHit: true, searchHit: true}
	got := probeProviderWithDepth(context.Background(), "deepcategory", p, true)
	if got.State != moduleProbeOK || got.Items != 1 || strings.Join(p.calls, ",") != "catalog:,categories,catalog:a,catalog:b,catalog:c" {
		t.Fatalf("deep categories = %+v, calls %v", got, p.calls)
	}
}

func TestDeepProbeStopsOnRestriction(t *testing.T) {
	p := &deepProbeProvider{descriptor: SourceDescriptor{ID: "restricted"}, blocked: true, searchHit: true}
	got := probeProviderWithDepth(context.Background(), "restricted", p, true)
	if got.State != moduleProbeFailed || !strings.Contains(got.Error, "403") || len(p.calls) != 1 {
		t.Fatalf("restricted probe = %+v, calls %v", got, p.calls)
	}
}
