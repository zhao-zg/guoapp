package core

import (
	"context"
	"encoding/json"
	"fmt"
	"net/url"
	"strings"
	"testing"
)

func TestCMSDramaCarriesProviderID(t *testing.T) {
	item := cmsItem{ID: "173717", Name: "女帝", Pic: "https://a/1.jpg", Remarks: "更新至08集", Category: "日本剧"}
	drama := cmsDrama(item.ID, "sub_abcd1234", item)
	if drama.ID != "sub_abcd1234:173717" {
		t.Fatalf("剧集 id 必须带站源前缀，实际 %q", drama.ID)
	}
	if drama.Source != "sub_abcd1234" || drama.SourceID != "173717" {
		t.Fatalf("站源/原始 id 不对: %q %q", drama.Source, drama.SourceID)
	}
	if !strings.HasPrefix(drama.ID, drama.Source+":") {
		t.Fatalf("前缀与 Source 不一致: %q vs %q", drama.ID, drama.Source)
	}
	if drama.Title != "女帝" || drama.Badge != "更新至08集" {
		t.Fatalf("字段映射不对: %+v", drama)
	}
}

func TestCMSChapterIDFollowsProviderConvention(t *testing.T) {
	id := cmsChapterID("sub_abcd1234", "173717", 0)
	if id != "sub_abcd1234:173717:E1" {
		t.Fatalf("章节 id 格式不对: %q", id)
	}
	parts := strings.Split(id, ":")
	if len(parts) != 3 || parts[0] != "sub_abcd1234" || parts[1] != "173717" || parts[2] != "E1" {
		t.Fatalf("章节 id 应能拆成 source:sourceId:key，实际 %q", id)
	}
}

func TestCMSDramaIDSplit(t *testing.T) {
	const source = "cmsidtest"
	Register(SourceDescriptor{ID: source, Name: "测试站源"}, func(host Host) Provider {
		return &cmsProvider{id: source, host: host}
	})
	t.Cleanup(func() { Unregister(source) })

	item := cmsItem{ID: "42", Name: "测试"}
	drama := cmsDrama(item.ID, source, item)
	gotSource, sourceID, ok := SplitProviderDramaID(drama.ID)
	if !ok {
		t.Fatalf("带前缀的 id 必须能被拆分: %q", drama.ID)
	}
	if gotSource != source || sourceID != "42" {
		t.Fatalf("拆分结果不对: %q %q", gotSource, sourceID)
	}
}

func TestCMSPlayLinesKeepsEpisodeOrder(t *testing.T) {
	episodes := cmsPlayLines("", "第1集$https://a/1.m3u8#第2集$https://a/2.m3u8#第3集$https://a/3.m3u8")
	if len(episodes) != 3 {
		t.Fatalf("集数不对: %d", len(episodes))
	}
	for index, episode := range episodes {
		want := cmsChapterID("s", "1", index)
		if want != fmt.Sprintf("s:1:E%d", index+1) {
			t.Fatalf("章节 id 生成不对: %q", want)
		}
		if episode.URL != fmt.Sprintf("https://a/%d.m3u8", index+1) {
			t.Fatalf("第 %d 集地址不对: %q", index+1, episode.URL)
		}
	}
}

func TestCMSPlayLinesPrefersDirectLine(t *testing.T) {
	playURL := strings.Join([]string{
		"第1集$https://a/play/1#第2集$https://a/play/2",
		"第1集$https://a/play/1/index.m3u8#第2集$https://a/play/2/index.m3u8",
	}, cmsEpisodeLineSep)
	episodes := cmsPlayLines("网页$$$直链", playURL)
	if len(episodes) != 2 {
		t.Fatalf("集数不对: %d", len(episodes))
	}
	if episodes[0].URL != "https://a/play/1/index.m3u8" {
		t.Fatalf("应选直链线路，实际 %q", episodes[0].URL)
	}
	if !strings.Contains(episodes[0].Name, "直链") {
		t.Fatalf("线路名没跟上所选线路: %q", episodes[0].Name)
	}
}

func TestCMSPlayLinesKeepsFirstLineWithoutDirectURLs(t *testing.T) {
	playURL := strings.Join([]string{
		"第1集$https://a/play/1#第2集$https://a/play/2",
		"第1集$https://b/play/1",
	}, cmsEpisodeLineSep)
	episodes := cmsPlayLines("网页$$$网页2", playURL)
	if len(episodes) != 2 || episodes[0].URL != "https://a/play/1" {
		t.Fatalf("无直链时应保留第一条线路: %+v", episodes)
	}
}

func TestCMSSearchMarksSearchLane(t *testing.T) {
	host := &cmsTestHost{bodies: map[string]string{
		"videolist||1": cmsTestPageJSON(1, 1, 1, []string{"9"}),
	}}
	provider := &cmsProvider{id: "sub_test", site: subscriptionSite{API: "https://cms.test/api.php/provide/vod/"}, host: host}
	dramas, _, err := provider.Search(context.Background(), 1, "女帝")
	if err != nil {
		t.Fatalf("搜索失败: %v", err)
	}
	if len(dramas) != 1 || dramas[0].SourceID != "9" {
		t.Fatalf("搜索结果不对: %+v", dramas)
	}
	if !host.searchLane {
		t.Fatal("搜索请求没有标上搜索车道")
	}
}

func TestCMSCatalogStaysOffSearchLane(t *testing.T) {
	host := &cmsTestHost{bodies: map[string]string{
		"list||":        `{"class":[],"list":[]}`,
		"videolist||1":  cmsTestPageJSON(1, 1, 1, []string{"7"}),
		"videolist|1|1": cmsTestPageJSON(1, 1, 1, []string{"7"}),
	}}
	provider := &cmsProvider{id: "sub_test", site: subscriptionSite{API: "https://cms.test/api.php/provide/vod/"}, host: host}
	if _, _, err := provider.CatalogPage(context.Background(), 1, "1"); err != nil {
		t.Fatalf("分类查询失败: %v", err)
	}
	if host.searchLane {
		t.Fatal("普通分类查询不应该走搜索车道")
	}
}

func TestCMSDecodeClassParents(t *testing.T) {
	body := []byte(`{"class":[{"type_id":1,"type_pid":0,"type_name":"电视剧"},{"type_id":20,"type_pid":1,"type_name":"内地剧"},{"type_id":2,"type_pid":"0","type_name":"电影"}],"list":[]}`)
	page, err := decodeCMSPage(body)
	if err != nil {
		t.Fatalf("解析失败: %v", err)
	}
	if len(page.Classes) != 3 {
		t.Fatalf("分类数量不对: %d", len(page.Classes))
	}
	if page.Classes[0].Parent != "" || page.Classes[1].Parent != "1" {
		t.Fatalf("父子关系解析不对: %+v", page.Classes)
	}
	if len(page.Categories) != 3 || page.Categories[1].Name != "内地剧" {
		t.Fatalf("分类列表不对: %+v", page.Categories)
	}
}

type cmsTestHost struct {
	Host
	bodies     map[string]string
	searchLane bool
}

func (h *cmsTestHost) FetchText(ctx context.Context, request TextRequest) (TextResponse, error) {
	if searchLaneRequest(ctx) {
		h.searchLane = true
	}
	parsed, err := url.Parse(request.URL)
	if err != nil {
		return TextResponse{}, err
	}
	query := parsed.Query()
	key := query.Get("ac") + "|" + query.Get("t") + "|" + query.Get("pg")
	body, ok := h.bodies[key]
	if !ok {
		return TextResponse{}, fmt.Errorf("未预期的请求: %s", request.URL)
	}
	return TextResponse{Body: body}, nil
}

func cmsTestPageJSON(total, page, pageCount int, ids []string) string {
	list := make([]map[string]any, 0, len(ids))
	for _, id := range ids {
		list = append(list, map[string]any{"vod_id": id, "vod_name": "剧" + id})
	}
	body, _ := json.Marshal(map[string]any{"total": total, "page": page, "pagecount": pageCount, "list": list})
	return string(body)
}

func cmsTestIDs(prefix string, from, to int) []string {
	ids := make([]string, 0, to-from+1)
	for index := from; index <= to; index++ {
		ids = append(ids, fmt.Sprintf("%s%d", prefix, index))
	}
	return ids
}

func TestCMSAggregatePaging(t *testing.T) {
	host := &cmsTestHost{bodies: map[string]string{
		"list||":        `{"class":[{"type_id":"1","type_pid":"0","type_name":"电视剧"},{"type_id":"3","type_pid":"1","type_name":"欧美剧"},{"type_id":"4","type_pid":"1","type_name":"香港剧"}],"list":[]}`,
		"videolist|1|1": cmsTestPageJSON(0, 1, 0, nil),
		"videolist|3|1": cmsTestPageJSON(25, 1, 3, cmsTestIDs("a", 1, 10)),
		"videolist|3|2": cmsTestPageJSON(25, 2, 3, cmsTestIDs("a", 11, 20)),
		"videolist|3|3": cmsTestPageJSON(25, 3, 3, cmsTestIDs("a", 21, 25)),
		"videolist|4|1": cmsTestPageJSON(5, 1, 1, cmsTestIDs("b", 1, 5)),
	}}
	provider := &cmsProvider{id: "sub_test", site: subscriptionSite{API: "https://cms.test/api.php/provide/vod/"}, host: host}
	first, more, err := provider.CatalogPage(context.Background(), 1, "1")
	if err != nil {
		t.Fatalf("第一页失败: %v", err)
	}
	if len(first) != cmsAggregatePageSize || !more {
		t.Fatalf("第一页应有 %d 条并还有更多，实际 %d/%v", cmsAggregatePageSize, len(first), more)
	}
	if first[0].SourceID != "a1" || first[len(first)-1].SourceID != "a20" {
		t.Fatalf("第一页顺序不对: %q … %q", first[0].SourceID, first[len(first)-1].SourceID)
	}
	second, more, err := provider.CatalogPage(context.Background(), 2, "1")
	if err != nil {
		t.Fatalf("第二页失败: %v", err)
	}
	if len(second) != 10 || more {
		t.Fatalf("第二页应有 10 条且没有更多，实际 %d/%v", len(second), more)
	}
	if second[0].SourceID != "a21" || second[4].SourceID != "a25" || second[5].SourceID != "b1" {
		t.Fatalf("子分类拼接顺序不对: %+v", []string{second[0].SourceID, second[4].SourceID, second[5].SourceID})
	}
	third, more, err := provider.CatalogPage(context.Background(), 3, "1")
	if err != nil {
		t.Fatalf("第三页失败: %v", err)
	}
	if len(third) != 0 || more {
		t.Fatalf("超出范围应为空: %d/%v", len(third), more)
	}
}

func TestCMSAggregateLeavesFlatCategory(t *testing.T) {
	host := &cmsTestHost{bodies: map[string]string{
		"list||":        `{"class":[{"type_id":"1","type_pid":"0","type_name":"电视剧"},{"type_id":"3","type_pid":"1","type_name":"欧美剧"}],"list":[]}`,
		"videolist|3|1": cmsTestPageJSON(1, 1, 1, cmsTestIDs("a", 1, 1)),
	}}
	provider := &cmsProvider{id: "sub_test", site: subscriptionSite{API: "https://cms.test/api.php/provide/vod/"}, host: host}
	dramas, more, err := provider.CatalogPage(context.Background(), 1, "3")
	if err != nil {
		t.Fatalf("分类查询失败: %v", err)
	}
	if len(dramas) != 1 || dramas[0].SourceID != "a1" || more {
		t.Fatalf("普通分类应直接走原接口: %+v/%v", dramas, more)
	}
}
