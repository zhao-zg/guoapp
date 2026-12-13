package core

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestClassifySubscriptionSites(t *testing.T) {
	cases := []struct {
		name      string
		site      subscriptionSite
		kind      string
		supported bool
	}{
		{"jar", subscriptionSite{API: "csp_FooGuard", Type: 3}, "java", false},
		{"js", subscriptionSite{API: "https://a.example.com/drpy2.min.js", Type: 3}, "js", false},
		{"js query", subscriptionSite{API: "https://a.example.com/x.js?v=1", Type: 3}, "js", false},
		{"py", subscriptionSite{API: "https://a.example.com/x.py", Type: 3}, "python", false},
		{"type0", subscriptionSite{API: "https://a.example.com/api.php/provide/vod/", Type: 0}, "cms", true},
		{"type1", subscriptionSite{API: "https://a.example.com/api.php/provide/vod/", Type: 1}, "cms", true},
		{"type4", subscriptionSite{API: "https://a.example.com/api", Type: 4}, "cms", true},
		{"unknown type", subscriptionSite{API: "https://a.example.com/api", Type: 9}, "", false},
		{"empty api", subscriptionSite{Type: 1}, "", false},
		{"relative api", subscriptionSite{API: "./api", Type: 1}, "", false},
	}
	for _, entry := range cases {
		kind, supported, _ := classifySubscriptionSite(entry.site)
		if kind != entry.kind || supported != entry.supported {
			t.Fatalf("%s: got kind=%q supported=%v, want kind=%q supported=%v", entry.name, kind, supported, entry.kind, entry.supported)
		}
	}
}

func TestClassifySubscriptionSitesFillsReason(t *testing.T) {
	sites := classifySubscriptionSites([]subscriptionSite{
		{Key: "a", Name: "A", API: "csp_Foo", Type: 3},
		{Key: "b", Name: "B", API: "https://x/api.php/provide/vod/", Type: 1},
	})
	if sites[0].Supported || sites[0].Reason == "" {
		t.Fatalf("跳过站点应带原因: %+v", sites[0])
	}
	if !sites[1].Supported || sites[1].Reason != "" {
		t.Fatalf("可用站点不该带原因: %+v", sites[1])
	}
}

func TestSubscriptionSourceID(t *testing.T) {
	site := subscriptionSite{Key: "玩偶", API: "https://a.example.com/api"}
	first := subscriptionSourceID(site)
	if !strings.HasPrefix(first, "sub_") || len(first) != 16 {
		t.Fatalf("标识格式不对: %q", first)
	}
	if first != subscriptionSourceID(site) {
		t.Fatal("同一站点标识必须稳定")
	}
	other := subscriptionSourceID(subscriptionSite{Key: "玩偶", API: "https://b.example.com/api"})
	if first == other {
		t.Fatal("接口不同的站点标识必须不同")
	}
	byName := subscriptionSourceID(subscriptionSite{Name: "无键站点", API: "https://c.example.com/api"})
	byKey := subscriptionSourceID(subscriptionSite{Key: "无键站点", API: "https://c.example.com/api"})
	if byName != byKey {
		t.Fatal("没有 key 时应退回显示名")
	}
}

func TestCleanSubscriptionJSON(t *testing.T) {
	raw := "\ufeff{\n  // 注释\n  \"sites\": [\n    {\"name\": \"a//b\", \"api\": \"https://x\"}\n  ]\n}\n"
	cleaned := string(cleanSubscriptionJSON([]byte(raw)))
	if strings.Contains(cleaned, "// 注释") {
		t.Fatalf("行注释应被去掉: %q", cleaned)
	}
	if !strings.Contains(cleaned, "a//b") {
		t.Fatalf("字符串里的 // 不能被误删: %q", cleaned)
	}
	if strings.HasPrefix(cleaned, "\ufeff") {
		t.Fatal("BOM 应被去掉")
	}
}

func TestSubscriptionTypeAcceptsString(t *testing.T) {
	config := &subscriptionConfig{}
	payload := `{"sites":[{"key":"a","type":"4","api":"https://x"}]}`
	if err := json.Unmarshal([]byte(payload), config); err != nil {
		t.Fatalf("字符串 type 应能解析: %v", err)
	}
	if int(config.Sites[0].Type) != 4 {
		t.Fatalf("type 解析错误: %d", int(config.Sites[0].Type))
	}
}

func TestSubscriptionHistoryAddKeepsOrderAndLimit(t *testing.T) {
	entries := []subscriptionConfig{}
	for index := 0; index < subscriptionHistoryLimit+2; index++ {
		entries = subscriptionHistoryAdd(entries, subscriptionConfig{
			URL: fmt.Sprintf("https://example.com/%d.json", index),
		})
	}
	if len(entries) != subscriptionHistoryLimit {
		t.Fatalf("历史数量应截断到 %d，实际 %d", subscriptionHistoryLimit, len(entries))
	}
	if got := entries[0].URL; got != "https://example.com/11.json" {
		t.Fatalf("最新订阅应排在最前: %q", got)
	}
	entries = subscriptionHistoryAdd(entries, subscriptionConfig{
		URL:       "https://example.com/10.json",
		UpdatedAt: "2026-12-13T00:00:00Z",
	})
	if len(entries) != subscriptionHistoryLimit {
		t.Fatalf("重复地址不该新增条目: %d", len(entries))
	}
	if entries[0].URL != "https://example.com/10.json" || entries[0].UpdatedAt == "" {
		t.Fatalf("重复地址应更新内容并置顶: %+v", entries[0])
	}
	seen := 0
	for _, entry := range entries {
		if entry.URL == "https://example.com/10.json" {
			seen++
		}
	}
	if seen != 1 {
		t.Fatalf("重复地址应只保留一条，实际 %d", seen)
	}
}

func TestSubscriptionHistoryMoveFront(t *testing.T) {
	entries := []subscriptionConfig{
		{URL: "https://a.example.com"},
		{URL: "https://b.example.com"},
		{URL: "https://c.example.com"},
	}
	moved := subscriptionHistoryMoveFront(entries, "https://c.example.com")
	if moved[0].URL != "https://c.example.com" || moved[1].URL != "https://a.example.com" || moved[2].URL != "https://b.example.com" {
		t.Fatalf("切换后应移到最前: %+v", moved)
	}
	if moved := subscriptionHistoryMoveFront(moved, "https://missing.example.com"); len(moved) != 3 {
		t.Fatalf("未知地址不该改动列表: %+v", moved)
	}
	if moved := subscriptionHistoryMoveFront(moved, "https://c.example.com"); moved[0].URL != "https://c.example.com" {
		t.Fatalf("已在最前的条目应保持不变: %+v", moved)
	}
}

func TestSubscriptionHistoryRemove(t *testing.T) {
	entries := []subscriptionConfig{{URL: "a"}, {URL: "b"}}
	rest := subscriptionHistoryRemove(entries, "a")
	if len(rest) != 1 || rest[0].URL != "b" {
		t.Fatalf("删除结果不对: %+v", rest)
	}
	if rest := subscriptionHistoryRemove(entries, "missing"); len(rest) != 2 {
		t.Fatalf("删除未知地址不该改动列表: %+v", rest)
	}
}

func TestSubscriptionHistoryStatusMarksCurrentAndCounts(t *testing.T) {
	entries := []subscriptionConfig{
		{URL: "https://a.example.com", UpdatedAt: "now", Sites: []subscriptionSite{{Supported: true}, {Supported: false}, {Supported: false}}},
		{URL: "https://b.example.com", Sites: []subscriptionSite{{Supported: true}}},
	}
	current := &subscriptionConfig{URL: "https://a.example.com"}
	status := subscriptionHistoryStatusOf(entries, current)
	if len(status) != 2 {
		t.Fatalf("历史条目数不对: %+v", status)
	}
	if !status[0].Current || status[0].SupportedCount != 1 || status[0].SkippedCount != 2 || status[0].UpdatedAt != "now" {
		t.Fatalf("当前条目统计不对: %+v", status[0])
	}
	if status[1].Current || status[1].SupportedCount != 1 {
		t.Fatalf("非当前条目统计不对: %+v", status[1])
	}
	if status := subscriptionHistoryStatusOf(entries, nil); status[0].Current || status[1].Current {
		t.Fatalf("没有当前订阅时不该标记 Current: %+v", status)
	}
}

func TestSubscriptionHistoryPersistsAndSwitches(t *testing.T) {
	dir := t.TempDir()
	engine, err := newNativeEngine(dir, dir, dir)
	if err != nil {
		t.Fatalf("engine: %v", err)
	}
	first := &subscriptionConfig{
		URL:       "https://a.example.com/config.json",
		UpdatedAt: "2026-12-13T00:00:00Z",
		Sites: classifySubscriptionSites([]subscriptionSite{
			{Key: "a", Name: "A", API: "https://a.example.com/api", Type: 1},
		}),
	}
	second := &subscriptionConfig{
		URL:       "https://b.example.com/config.json",
		UpdatedAt: "2026-12-13T01:00:00Z",
		Sites: classifySubscriptionSites([]subscriptionSite{
			{Key: "b", Name: "B", API: "https://b.example.com/api", Type: 1},
			{Key: "c", Name: "C", API: "csp_Foo", Type: 3},
		}),
	}
	if err := engine.applySubscription(first); err != nil {
		t.Fatalf("apply first: %v", err)
	}
	engine.subscriptionHistoryRemember(*first)
	if err := engine.applySubscription(second); err != nil {
		t.Fatalf("apply second: %v", err)
	}
	engine.subscriptionHistoryRemember(*second)

	status := engine.subscriptionStatus()
	if len(status.History) != 2 || status.History[0].URL != second.URL || !status.History[0].Current {
		t.Fatalf("历史顺序或当前标记不对: %+v", status.History)
	}
	if status.History[0].SupportedCount != 1 || status.History[0].SkippedCount != 1 {
		t.Fatalf("历史统计不对: %+v", status.History[0])
	}

	reloaded, err := newNativeEngine(dir, dir, dir)
	if err != nil {
		t.Fatalf("reload engine: %v", err)
	}
	loaded := reloaded.subscriptionStatus()
	if loaded.URL != second.URL || len(loaded.History) != 2 {
		t.Fatalf("重启后订阅或历史丢失: %+v", loaded)
	}

	switched, err := reloaded.subscriptionSwitch(first.URL)
	if err != nil {
		t.Fatalf("switch: %v", err)
	}
	if switched.URL != first.URL || switched.History[0].URL != first.URL || !switched.History[0].Current {
		t.Fatalf("切换结果不对: %+v", switched.History)
	}
	if switched.History[1].URL != second.URL || switched.History[1].Current {
		t.Fatalf("切换后旧订阅应保留且不再是当前: %+v", switched.History)
	}

	cleared, err := reloaded.subscriptionForget(first.URL)
	if err != nil {
		t.Fatalf("forget: %v", err)
	}
	if cleared.URL != "" || len(cleared.History) != 1 || cleared.History[0].URL != second.URL {
		t.Fatalf("删除当前订阅应清空当前但保留其它历史: %+v", cleared.History)
	}
}

func TestCMSAPIAppendsQuery(t *testing.T) {
	cases := map[string]string{
		cmsAPI("https://x/api.php/provide/vod/", map[string]string{"ac": "list"}): "https://x/api.php/provide/vod/?ac=list",
		cmsAPI("https://x/api?token=1", map[string]string{"ac": "list"}):          "https://x/api?token=1&ac=list",
		cmsAPI("https://x/api?", map[string]string{"ac": "list"}):                 "https://x/api?ac=list",
		cmsAPI("https://x/api", map[string]string{"wd": "斗罗", "pg": "2"}):         "https://x/api?pg=2&wd=%E6%96%97%E7%BD%97",
		cmsAPI("https://x/api", map[string]string{"t": "", "pg": "1"}):            "https://x/api?pg=1",
	}
	for got, want := range cases {
		if got != want {
			t.Fatalf("got %q, want %q", got, want)
		}
	}
}

func TestCMSPlayLines(t *testing.T) {
	episodes := cmsPlayLines("线路一$$$线路二", "第1集$https://a/1.m3u8#第2集$https://a/2.m3u8$$$第1集$https://b/1.m3u8")
	if len(episodes) != 2 {
		t.Fatalf("应只取第一条线路: %+v", episodes)
	}
	if episodes[0].URL != "https://a/1.m3u8" || !strings.Contains(episodes[0].Name, "线路一") {
		t.Fatalf("第一条线路解析错误: %+v", episodes[0])
	}
	bare := cmsPlayLines("", "https://a/1.m3u8#https://a/2.m3u8")
	if len(bare) != 2 || bare[1].Name != "第2集" {
		t.Fatalf("无名字的剧集应补默认标题: %+v", bare)
	}
	if got := cmsPlayLines("", "$"); len(got) != 0 {
		t.Fatalf("空地址不该产出剧集: %+v", got)
	}
	if got := cmsPlayLines("", "a$https://x/1 .m3u8"); len(got) != 0 {
		t.Fatalf("地址里带空格应被跳过: %+v", got)
	}
}

func TestCMSMediaURL(t *testing.T) {
	media := []string{
		"https://a/1.m3u8",
		"https://a/2.mp4",
		"https://a/play?id=1&format=m3u8",
		"https://a/3.MP4?sign=1",
	}
	for _, address := range media {
		if !cmsMediaURL(address) {
			t.Fatalf("应识别为直链: %s", address)
		}
	}
	pages := []string{"https://a/detail/1", "/local/1.m3u8", "", "https://a/1.jpg"}
	for _, address := range pages {
		if cmsMediaURL(address) {
			t.Fatalf("不该识别为直链: %s", address)
		}
	}
}

func TestDecodeCMSJSON(t *testing.T) {
	body := `{
		"class": [{"type_id": 1, "type_name": "电影"}, {"type_id": "2", "type_name": "剧集"}],
		"page": "1", "pagecount": "3", "total": 30,
		"list": [{
			"vod_id": 42, "vod_name": "一部剧", "vod_pic": "https://a/1.jpg",
			"vod_remarks": "更新至 3 集", "vod_content": "<p>简介</p>",
			"type_name": "剧集", "vod_year": "2026", "vod_area": "大陆",
			"vod_play_from": "ffm", "vod_play_url": "第1集$https://a/1.m3u8"
		}]
	}`
	page, err := decodeCMSPage([]byte(body))
	if err != nil {
		t.Fatalf("解析失败: %v", err)
	}
	if page.Page != 1 || page.PageCount != 3 || page.Total != 30 {
		t.Fatalf("分页解析错误: %+v", page)
	}
	if len(page.Categories) != 2 || page.Categories[1].ID != "2" {
		t.Fatalf("分类解析错误: %+v", page.Categories)
	}
	if len(page.Items) != 1 {
		t.Fatalf("条目数不对: %d", len(page.Items))
	}
	item := page.Items[0]
	if item.ID != "42" || item.Name != "一部剧" || item.Content != "简介" || item.Category != "剧集" {
		t.Fatalf("条目字段解析错误: %+v", item)
	}
	drama := cmsDrama(item.ID, "sub_abc", item)
	if drama.Title != "一部剧" || drama.Source != "sub_abc" || drama.Category != "剧集" || len(drama.Tags) != 2 {
		t.Fatalf("剧集映射错误: %+v", drama)
	}
}

func TestDecodeCMSXML(t *testing.T) {
	body := `<?xml version="1.0" encoding="utf-8"?>
	<rss version="5.0">
	  <list page="1" pagecount="2" pagesize="20" recordcount="40">
	    <video>
	      <id>7</id><name>另一部剧</name><pic>https://a/2.jpg</pic>
	      <note>更新至 2 集</note><des>简介</des><type>动作</type><year>2025</year>
	      <dl><dd flag="m3u8"><![CDATA[第1集$https://a/1.m3u8#第2集$https://a/2.m3u8]]></dd></dl>
	    </video>
	  </list>
	  <class><ty id="1">电影</ty></class>
	</rss>`
	page, err := decodeCMSPage([]byte(body))
	if err != nil {
		t.Fatalf("XML 解析失败: %v", err)
	}
	if page.PageCount != 2 || len(page.Items) != 1 {
		t.Fatalf("XML 分页或条目解析错误: %+v", page)
	}
	item := page.Items[0]
	if item.ID != "7" || item.PlayFrom != "m3u8" || !strings.Contains(item.PlayURL, "https://a/1.m3u8") {
		t.Fatalf("XML 播放信息解析错误: %+v", item)
	}
	episodes := cmsPlayLines(item.PlayFrom, item.PlayURL)
	if len(episodes) != 2 {
		t.Fatalf("XML 剧集解析错误: %+v", episodes)
	}
}

func TestDecodeCMSPageRejectsGarbage(t *testing.T) {
	for _, body := range []string{"", "   ", "<html><body>403</body></html>", "oops"} {
		if _, err := decodeCMSPage([]byte(body)); err == nil {
			t.Fatalf("应报错: %q", body)
		}
	}
}

func TestSubscriptionProbeSitesFiltersUnavailable(t *testing.T) {
	good := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("ac") != "list" {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"code":1,"class":[{"type_id":1,"type_name":"电影"}]}`))
	}))
	defer good.Close()
	page := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html")
		_, _ = w.Write([]byte("<html>domain parked</html>"))
	}))
	defer page.Close()
	dead := httptest.NewServer(http.NotFoundHandler())
	dead.Close()

	sites := classifySubscriptionSites([]subscriptionSite{
		{Name: "good", API: good.URL, Type: 1},
		{Name: "page", API: page.URL, Type: 1},
		{Name: "dead", API: dead.URL, Type: 1},
		{Name: "jar", API: "csp_FooGuard", Type: 3},
	})
	probed := subscriptionProbeSites(context.Background(), http.DefaultClient, sites)
	if len(probed) != len(sites) {
		t.Fatalf("probed %d sites, want %d", len(probed), len(sites))
	}
	if !probed[0].Supported {
		t.Fatalf("good site dropped: %s", probed[0].Reason)
	}
	for _, index := range []int{1, 2} {
		if probed[index].Supported {
			t.Fatalf("site %s kept", probed[index].Name)
		}
		if !strings.HasPrefix(probed[index].Reason, "接口不可用：") {
			t.Fatalf("site %s reason = %q", probed[index].Name, probed[index].Reason)
		}
	}
	if probed[3].Supported || probed[3].Reason != sites[3].Reason {
		t.Fatalf("jar site changed: %+v", probed[3])
	}
}
