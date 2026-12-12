package core

import (
	"context"
	"fmt"
	"reflect"
	"sort"
	"sync"
	"testing"
)

// 引擎层的 live 动作：分批、合并、清洗。jsProvider 单测覆盖不到这一层。

type liveEngineProvider struct {
	registryTestProvider
	mu       sync.Mutex
	nowBatch []int
	progBatch []int
	windows  map[string]LiveWindow
	programs map[string][]LiveProgram
	fail     error
}

func (p *liveEngineProvider) LiveCategories(context.Context) ([]LiveCategory, error) {
	return []LiveCategory{{ID: "ys", Name: "央卫视"}}, nil
}

func (p *liveEngineProvider) LiveChannels(_ context.Context, category string) ([]LiveChannel, error) {
	return []LiveChannel{
		{ID: "c1", Name: "频道一"},
		{ID: "c1", Name: "重复"},
		{ID: "c2", Name: "跨源", DramaID: "other:c2"},
		{ID: "c3", Name: ""},
	}, nil
}

func (p *liveEngineProvider) LiveNow(_ context.Context, ids []string) (map[string]LiveWindow, error) {
	p.mu.Lock()
	p.nowBatch = append(p.nowBatch, len(ids))
	p.mu.Unlock()
	if p.fail != nil {
		return nil, p.fail
	}
	out := make(map[string]LiveWindow, len(ids))
	for _, id := range ids {
		out[id] = LiveWindow{Now: &LiveProgram{Start: 1000, End: 2000, Title: "节目 " + id}}
	}
	return out, nil
}

func (p *liveEngineProvider) LivePrograms(_ context.Context, ids []string, startMS, endMS int64) (map[string][]LiveProgram, error) {
	p.mu.Lock()
	p.progBatch = append(p.progBatch, len(ids))
	p.mu.Unlock()
	if p.fail != nil {
		return nil, p.fail
	}
	out := make(map[string][]LiveProgram, len(ids))
	for _, id := range ids {
		out[id] = []LiveProgram{
			{Start: 3000, End: 2000, Title: "倒挂"},
			{Start: 1000, End: 2000, Title: "正常"},
		}
	}
	return out, nil
}

func registerLiveEngineTest(t *testing.T) *liveEngineProvider {
	t.Helper()
	descriptor := SourceDescriptor{ID: "liveengine"}
	fake := &liveEngineProvider{registryTestProvider: registryTestProvider{
		descriptor: descriptor,
		provided: map[reflect.Type]bool{
			reflect.TypeFor[LiveProvider](): true,
			reflect.TypeFor[LiveGuide]():    true,
		},
	}}
	Register(descriptor, func(Host) Provider { return fake })
	t.Cleanup(func() { Unregister("liveengine") })
	return fake
}

func liveEngine() *nativeEngine {
	return &nativeEngine{downloader: &Downloader{}}
}

func TestLiveEngineChannelsSanitized(t *testing.T) {
	registerLiveEngineTest(t)
	channels, err := liveEngine().liveChannels(context.Background(), "liveengine", "")
	if err != nil {
		t.Fatalf("liveChannels: %v", err)
	}
	if len(channels) != 1 || channels[0].ID != "c1" {
		t.Fatalf("channels = %+v", channels)
	}
	if channels[0].DramaID != "liveengine:c1" {
		t.Fatalf("dramaId = %q", channels[0].DramaID)
	}
}

func TestLiveEngineNowBatchesIds(t *testing.T) {
	fake := registerLiveEngineTest(t)
	ids := make([]string, 0, liveBatchSize*2+5)
	for index := 0; index < liveBatchSize*2+5; index++ {
		ids = append(ids, fmt.Sprintf("c%d", index))
	}
	// 重复与空值应先被去掉，再分批。
	ids = append(ids, "", ids[0], ids[1])

	engine := liveEngine()
	windows, err := engine.liveNow(context.Background(), "liveengine", ids)
	if err != nil {
		t.Fatalf("liveNow: %v", err)
	}
	want := liveBatchSize*2 + 5
	if len(windows) != want {
		t.Fatalf("windows = %d, want %d", len(windows), want)
	}
	if len(fake.nowBatch) != 3 {
		t.Fatalf("batches = %v, want 3 批", fake.nowBatch)
	}
	// 批是并发跑的，完成顺序不定，只比较批大小集合。
	sizes := append([]int(nil), fake.nowBatch...)
	sort.Ints(sizes)
	if sizes[0] != 5 || sizes[1] != liveBatchSize || sizes[2] != liveBatchSize {
		t.Fatalf("batch sizes = %v", sizes)
	}
	if windows["c0"].Now == nil || windows["c0"].Now.Title != "节目 c0" {
		t.Fatalf("window = %+v", windows["c0"])
	}
}

func TestLiveEngineProgramsValidated(t *testing.T) {
	registerLiveEngineTest(t)
	engine := liveEngine()
	programs, err := engine.livePrograms(context.Background(), "liveengine", []string{"c1"}, 1, 10_000)
	if err != nil {
		t.Fatalf("livePrograms: %v", err)
	}
	items := programs["c1"]
	if len(items) != 1 || items[0].Title != "正常" {
		t.Fatalf("programs = %+v", items)
	}
	if _, err := engine.livePrograms(context.Background(), "liveengine", []string{"c1"}, 5000, 4000); err == nil {
		t.Fatal("倒挂的时间范围应报错")
	}
}

func TestLiveEngineSurfacesModuleError(t *testing.T) {
	fake := registerLiveEngineTest(t)
	fake.fail = fmt.Errorf("模块炸了")
	if _, err := liveEngine().liveNow(context.Background(), "liveengine", []string{"c1"}); err == nil {
		t.Fatal("模块错误应向上抛")
	}
}

func TestLiveEngineRejectsUnknownSource(t *testing.T) {
	if _, err := liveEngine().liveChannels(context.Background(), "nope", ""); err == nil {
		t.Fatal("未知站源应报错")
	}
}
