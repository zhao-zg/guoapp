package core

import (
	"context"
	"errors"
	"sort"
	"strings"
	"sync"
)

const (
	liveBatchSize  = 120
	liveBatchJobs  = 4
	liveMaxChannels = 2000
	liveMaxIDs     = 1000
)

func (engine *nativeEngine) liveProvider(source string) (Provider, LiveProvider, LiveGuide, error) {
	if strings.TrimSpace(source) == "" {
		return nil, nil, nil, errors.New("请选择有效站源")
	}
	p, ok := engine.downloader.provider(source)
	if !ok {
		return nil, nil, nil, errors.New("请选择有效站源")
	}
	channels, ok := providerAs[LiveProvider](p)
	if !ok {
		return nil, nil, nil, errors.New("该站源不支持直播")
	}
	guide, _ := providerAs[LiveGuide](p)
	return p, channels, guide, nil
}

func (engine *nativeEngine) liveCategories(ctx context.Context, source string) ([]LiveCategory, error) {
	_, provider, _, err := engine.liveProvider(source)
	if err != nil {
		return nil, err
	}
	items, err := provider.LiveCategories(ctx)
	if err != nil {
		return nil, err
	}
	out := make([]LiveCategory, 0, len(items))
	seen := map[string]bool{}
	for _, item := range items {
		id := strings.TrimSpace(item.ID)
		name := strings.TrimSpace(item.Name)
		if id == "" || name == "" || seen[id] {
			continue
		}
		seen[id] = true
		out = append(out, LiveCategory{ID: id, Name: name})
	}
	return out, nil
}

func (engine *nativeEngine) liveChannels(ctx context.Context, source, category string) ([]LiveChannel, error) {
	_, provider, _, err := engine.liveProvider(source)
	if err != nil {
		return nil, err
	}
	items, err := provider.LiveChannels(ctx, strings.TrimSpace(category))
	if err != nil {
		return nil, err
	}
	return sanitizeLiveChannels(source, items), nil
}

// sanitizeLiveChannels 丢弃坏数据，不让它流到播放链路。
//
// 关键约定：dramaId 必须是带站源前缀的 provider drama id（"<source>:<channelId>"），
// nativeDetail 会按 SplitProviderDramaID 反解。模块没给时按 source + id 兜底拼。
func sanitizeLiveChannels(source string, items []LiveChannel) []LiveChannel {
	out := make([]LiveChannel, 0, len(items))
	seen := map[string]bool{}
	for _, item := range items {
		id := strings.TrimSpace(item.ID)
		name := strings.TrimSpace(item.Name)
		if id == "" || name == "" || seen[id] {
			continue
		}
		dramaID := strings.TrimSpace(item.DramaID)
		if dramaID == "" {
			dramaID = ProviderDramaID(source, id)
		}
		// 这里只做前缀比对，不走 SplitProviderDramaID：后者要求站源已全局注册，
		// 在单元测试或模块刚装好尚未注册时会误判。真正的可用性由 nativeDetail 兜底校验。
		owner, channelSourceID, found := strings.Cut(dramaID, ":")
		if !found || strings.TrimSpace(channelSourceID) == "" ||
			canonicalProviderSource(owner) != canonicalProviderSource(source) {
			continue
		}
		seen[id] = true
		if len(item.Logo) > 2048 {
			item.Logo = ""
		}
		out = append(out, LiveChannel{
			ID:      id,
			DramaID: dramaID,
			Name:    name,
			Logo:    strings.TrimSpace(item.Logo),
			Group:   strings.TrimSpace(item.Group),
			Number:  strings.TrimSpace(item.Number),
			Lines:   item.Lines,
			EPG:     item.EPG,
		})
		if len(out) >= liveMaxChannels {
			break
		}
	}
	return out
}

func (engine *nativeEngine) liveNow(ctx context.Context, source string, ids []string) (map[string]LiveWindow, error) {
	_, _, guide, err := engine.liveProvider(source)
	if err != nil {
		return nil, err
	}
	if guide == nil {
		return map[string]LiveWindow{}, nil
	}
	batches := liveBatches(ids)
	result := make(map[string]LiveWindow, len(ids))
	var mu sync.Mutex
	var firstErr error
	var wait sync.WaitGroup
	limit := make(chan struct{}, liveBatchJobs)
	for _, batch := range batches {
		wait.Add(1)
		limit <- struct{}{}
		go func(batch []string) {
			defer wait.Done()
			defer func() { <-limit }()
			windows, err := guide.LiveNow(ctx, batch)
			mu.Lock()
			defer mu.Unlock()
			if err != nil {
				if firstErr == nil {
					firstErr = err
				}
				return
			}
			for key, window := range windows {
				result[key] = sanitizeLiveWindow(window)
			}
		}(batch)
	}
	wait.Wait()
	if firstErr != nil {
		return nil, firstErr
	}
	return result, nil
}

func (engine *nativeEngine) livePrograms(ctx context.Context, source string, ids []string, startMS, endMS int64) (map[string][]LiveProgram, error) {
	_, _, guide, err := engine.liveProvider(source)
	if err != nil {
		return nil, err
	}
	if guide == nil {
		return map[string][]LiveProgram{}, nil
	}
	if startMS <= 0 || endMS <= startMS {
		return nil, errors.New("节目单时间范围无效")
	}
	batches := liveBatches(ids)
	result := make(map[string][]LiveProgram, len(ids))
	var mu sync.Mutex
	var firstErr error
	var wait sync.WaitGroup
	limit := make(chan struct{}, liveBatchJobs)
	for _, batch := range batches {
		wait.Add(1)
		limit <- struct{}{}
		go func(batch []string) {
			defer wait.Done()
			defer func() { <-limit }()
			programs, err := guide.LivePrograms(ctx, batch, startMS, endMS)
			mu.Lock()
			defer mu.Unlock()
			if err != nil {
				if firstErr == nil {
					firstErr = err
				}
				return
			}
			for key, items := range programs {
				result[key] = sanitizeLivePrograms(items)
			}
		}(batch)
	}
	wait.Wait()
	if firstErr != nil {
		return nil, firstErr
	}
	return result, nil
}

func sanitizeLiveWindow(window LiveWindow) LiveWindow {
	clean := LiveWindow{Now: sanitizeLiveProgram(window.Now), Next: sanitizeLiveProgram(window.Next)}
	return clean
}

func sanitizeLiveProgram(program *LiveProgram) *LiveProgram {
	if program == nil {
		return nil
	}
	if program.Start <= 0 || program.End <= program.Start || strings.TrimSpace(program.Title) == "" {
		return nil
	}
	clean := *program
	clean.Title = strings.TrimSpace(clean.Title)
	clean.Description = strings.TrimSpace(clean.Description)
	return &clean
}

func sanitizeLivePrograms(items []LiveProgram) []LiveProgram {
	out := make([]LiveProgram, 0, len(items))
	for i := range items {
		if clean := sanitizeLiveProgram(&items[i]); clean != nil {
			out = append(out, *clean)
		}
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].Start < out[j].Start })
	return out
}

// liveBatches 去重、去空、限流后按 liveBatchSize 切片。
func liveBatches(ids []string) [][]string {
	seen := make(map[string]bool, len(ids))
	unique := make([]string, 0, len(ids))
	for _, id := range ids {
		id = strings.TrimSpace(id)
		if id == "" || seen[id] {
			continue
		}
		seen[id] = true
		unique = append(unique, id)
		if len(unique) >= liveMaxIDs {
			break
		}
	}
	batches := make([][]string, 0, (len(unique)+liveBatchSize-1)/liveBatchSize)
	for start := 0; start < len(unique); start += liveBatchSize {
		end := start + liveBatchSize
		if end > len(unique) {
			end = len(unique)
		}
		batches = append(batches, unique[start:end])
	}
	return batches
}
