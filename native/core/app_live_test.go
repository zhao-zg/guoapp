package core

import (
	"context"
	"strings"
	"testing"
)

const liveTestManifest = `{"id":"livetest","name":"直播测试","runtime":"js","api":3,"adult":false,"hosts":[],"capabilities":["live"]}`

const liveTestCode = `
const CHANNELS = [
  { id: "c1", name: "CCTV-1", logo: "https://logo.example/1.png", group: "央视", number: "1", lines: 3 },
  { id: "c2", name: "CCTV-2", group: "央视", number: "2" },
  { id: "", name: "缺少 id" },
  { id: "c3", name: "" },
  { id: "c1", name: "重复 id" },
  { id: "c4", name: "跨源 id", dramaId: "other:c4" },
];

module.exports = {
  liveCategories() {
    return [
      { id: "ys", name: "央卫视" },
      { id: "ys", name: "重复分区" },
      { id: "", name: "空分区" },
    ];
  },
  liveChannels() {
    return CHANNELS;
  },
  liveNow(ids) {
    const out = {};
    for (const id of ids) {
      out[id] = {
        now: { start: 1000, end: 2000, title: "新闻联播" },
        next: { start: 0, end: 0, title: "" },
      };
    }
    return out;
  },
  livePrograms(ids) {
    const out = {};
    for (const id of ids) {
      out[id] = [
        { start: 3000, end: 2000, title: "时间倒挂" },
        { start: 1000, end: 2000, title: "B" },
        { start: 900, end: 950, title: "A" },
        { start: 950, end: 1000, title: "   " },
      ];
    }
    return out;
  },
};
`

func liveTestProvider(t *testing.T) Provider {
	t.Helper()
	directory := writeTestModule(t, liveTestManifest, liveTestCode)
	module, err := readModule(directory)
	if err != nil {
		t.Fatalf("readModule: %v", err)
	}
	if len(module.capabilities) != 2 {
		t.Fatalf("live capability should map to two interfaces, got %d", len(module.capabilities))
	}
	return module.provider(&moduleTestHost{})
}

func TestLiveCapabilityExports(t *testing.T) {
	provider := liveTestProvider(t)
	live, ok := providerAs[LiveProvider](provider)
	if !ok {
		t.Fatal("live provider missing")
	}
	guide, ok := providerAs[LiveGuide](provider)
	if !ok {
		t.Fatal("live guide missing")
	}
	ctx := context.Background()

	categories, err := live.LiveCategories(ctx)
	if err != nil || len(categories) != 3 || categories[0].ID != "ys" {
		t.Fatalf("categories = %+v, %v", categories, err)
	}
	channels, err := live.LiveChannels(ctx, "ys")
	if err != nil || len(channels) != 6 {
		t.Fatalf("channels = %d, %v", len(channels), err)
	}
	if channels[0].ID != "c1" || channels[0].Lines != 3 || channels[0].Logo == "" {
		t.Fatalf("first channel = %+v", channels[0])
	}
	windows, err := guide.LiveNow(ctx, []string{"c1", "c2"})
	if err != nil || len(windows) != 2 || windows["c1"].Now == nil || windows["c1"].Now.Title != "新闻联播" {
		t.Fatalf("windows = %+v, %v", windows, err)
	}
	clean := sanitizeLiveWindow(windows["c1"])
	if clean.Next != nil || clean.Now == nil {
		t.Fatalf("空 next 应被清掉：%+v", clean)
	}
	programs, err := guide.LivePrograms(ctx, []string{"c1"}, 0, 10_000)
	if err != nil || len(programs["c1"]) != 4 {
		t.Fatalf("programs = %+v, %v", programs, err)
	}
}

func TestSanitizeLiveChannels(t *testing.T) {
	items := []LiveChannel{
		{ID: "c1", Name: "CCTV-1", Lines: 3},
		{ID: "c1", Name: "重复"},
		{ID: "", Name: "缺少 id"},
		{ID: "c3", Name: ""},
		{ID: "c4", Name: "跨源", DramaID: "other:c4"},
		{ID: "c5", Name: "外部 id", DramaID: "livetest:c5"},
		{ID: "c6", Name: "空前缀", DramaID: ":c6"},
	}
	got := sanitizeLiveChannels("livetest", items)
	if len(got) != 2 {
		t.Fatalf("kept %d channels, want 2: %+v", len(got), got)
	}
	if got[0].ID != "c1" || got[0].DramaID != "livetest:c1" {
		t.Fatalf("缺失 dramaId 时应按 source+id 兜底：%+v", got[0])
	}
	if got[1].ID != "c5" || got[1].DramaID != "livetest:c5" {
		t.Fatalf("second = %+v", got[1])
	}
}

func TestSanitizeLiveChannelsCapsTotal(t *testing.T) {
	items := make([]LiveChannel, 0, liveMaxChannels+10)
	for index := 0; index < liveMaxChannels+10; index++ {
		items = append(items, LiveChannel{ID: "c" + strings.Repeat("0", index%3) + itoa(index), Name: "n" + itoa(index)})
	}
	if got := sanitizeLiveChannels("livetest", items); len(got) > liveMaxChannels {
		t.Fatalf("kept %d channels, want <= %d", len(got), liveMaxChannels)
	}
}

func TestSanitizeLivePrograms(t *testing.T) {
	items := []LiveProgram{
		{Start: 3000, End: 2000, Title: "时间倒挂"},
		{Start: 1000, End: 2000, Title: "B"},
		{Start: 900, End: 950, Title: " A "},
		{Start: 950, End: 1000, Title: "   "},
	}
	got := sanitizeLivePrograms(items)
	if len(got) != 2 {
		t.Fatalf("kept %d programs, want 2: %+v", len(got), got)
	}
	if got[0].Title != "A" || got[0].Start != 900 || got[1].Title != "B" {
		t.Fatalf("programs 未排序或未裁剪：%+v", got)
	}
}

func TestLiveBatches(t *testing.T) {
	ids := make([]string, 0, liveBatchSize*2+1)
	for index := 0; index < liveBatchSize*2+1; index++ {
		ids = append(ids, itoa(index))
	}
	ids = append(ids, "", "0", "1")
	batches := liveBatches(ids)
	if len(batches) != 3 {
		t.Fatalf("batches = %d, want 3", len(batches))
	}
	if len(batches[0]) != liveBatchSize || len(batches[2]) != 1 {
		t.Fatalf("batch sizes = %d, %d", len(batches[0]), len(batches[2]))
	}
	if len(liveBatches(nil)) != 0 {
		t.Fatal("empty ids should produce no batch")
	}
}

func TestLiveGuideOptionalForChannelsOnlyModule(t *testing.T) {
	// 只声明 live 但不导出 liveNow/livePrograms 时，接口仍满足，调用返回模块错误而不是崩溃。
	manifest := `{"id":"liveonly","name":"只有频道","runtime":"js","api":3,"adult":false,"hosts":[],"capabilities":["live"]}`
	code := `
module.exports = {
  liveCategories() { return []; },
  liveChannels() { return [{ id: "c1", name: "n" }]; },
};`
	module, err := readModule(writeTestModule(t, manifest, code))
	if err != nil {
		t.Fatalf("readModule: %v", err)
	}
	provider := module.provider(&moduleTestHost{})
	live, ok := providerAs[LiveProvider](provider)
	if !ok {
		t.Fatal("live provider missing")
	}
	channels, err := live.LiveChannels(context.Background(), "")
	if err != nil || len(channels) != 1 {
		t.Fatalf("channels = %+v, %v", channels, err)
	}
}

func itoa(value int) string {
	if value == 0 {
		return "0"
	}
	var digits []byte
	for value > 0 {
		digits = append([]byte{byte('0' + value%10)}, digits...)
		value /= 10
	}
	return string(digits)
}
