package core

import (
	"context"
	"errors"
	"strings"
	"time"
)

const (
	moduleProbeOK     = "ok"
	moduleProbeEmpty  = "empty"
	moduleProbeFailed = "failed"

	moduleProbeCallTimeout = 10 * time.Second
	moduleProbeCategories  = 2
)

type moduleProbeRequest struct {
	Source string `json:"source"`
}

type moduleProbeResult struct {
	Source    string `json:"source"`
	State     string `json:"state"`
	Items     int    `json:"items,omitempty"`
	Error     string `json:"error,omitempty"`
	ElapsedMS int64  `json:"elapsedMs"`
}

// probeModule 探测一个已安装模块能否返回内容。放在原生侧执行，
// 这样被关闭的站源也能检测，也不会占用目录读取的取消作用域。
func (engine *nativeEngine) probeModule(ctx context.Context, source string) (moduleProbeResult, error) {
	source = canonicalProviderSource(source)
	if engine.downloader == nil {
		return moduleProbeResult{}, errors.New("模块未能加载")
	}
	provider, ok := engine.downloader.provider(source)
	if !ok {
		return moduleProbeResult{}, errors.New("模块未能加载")
	}
	return probeProvider(ctx, source, provider), nil
}

// probeProvider 先看首页目录，没有内容再依次试最多两个分类，避免部分模块首页为空
// 但分类有内容时被误判。只要任何一处返回条目就算可用，保留首个错误用于失败说明。
func probeProvider(ctx context.Context, source string, provider Provider) moduleProbeResult {
	result := moduleProbeResult{Source: source}
	started := time.Now()
	defer func() { result.ElapsedMS = time.Since(started).Milliseconds() }()
	if provider == nil {
		result.State = moduleProbeFailed
		result.Error = "模块未能加载"
		return result
	}
	var lastErr error
	page := func(category string) []Drama {
		pageCtx, cancel := context.WithTimeout(ctx, moduleProbeCallTimeout)
		defer cancel()
		items, _, err := provider.CatalogPage(pageCtx, 1, category)
		if len(items) > 0 {
			return items
		}
		if err != nil {
			lastErr = err
		}
		return nil
	}
	if items := page(""); len(items) > 0 {
		result.State, result.Items = moduleProbeOK, len(items)
		return result
	}
	var categoriesErr error
	if ctx.Err() == nil {
		categoriesCtx, cancel := context.WithTimeout(ctx, moduleProbeCallTimeout)
		var categories []Category
		categories, categoriesErr = provider.Categories(categoriesCtx, true)
		cancel()
		tried := 0
		for _, category := range categories {
			id := strings.TrimSpace(category.ID)
			if id == "" || ctx.Err() != nil {
				continue
			}
			if items := page(id); len(items) > 0 {
				result.State, result.Items = moduleProbeOK, len(items)
				return result
			}
			tried++
			if tried >= moduleProbeCategories {
				break
			}
		}
	} else {
		categoriesErr = ctx.Err()
	}
	if lastErr == nil && categoriesErr != nil {
		lastErr = categoriesErr
	}
	if lastErr != nil {
		result.State = moduleProbeFailed
		result.Error = Truncate(PublicError(lastErr).Error(), 200)
		return result
	}
	result.State = moduleProbeEmpty
	return result
}
