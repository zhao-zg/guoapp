package core

import (
	"fmt"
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
