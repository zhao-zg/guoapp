package core

import (
	"context"
	"errors"
	"time"
)

const (
	moduleProbeOK     = "ok"
	moduleProbeEmpty  = "empty"
	moduleProbeFailed = "failed"

	moduleProbeCallTimeout   = 10 * time.Second
	moduleProbeCategoryLimit = 2
	moduleProbeQuickBudget   = 45 * time.Second
	moduleProbeDeepBudget    = 90 * time.Second
)

type moduleProbeRequest struct {
	Source string `json:"source"`
	Deep   bool   `json:"deep,omitempty"`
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
func (engine *nativeEngine) probeModule(ctx context.Context, source string, deep bool) (moduleProbeResult, error) {
	source = canonicalProviderSource(source)
	if engine.downloader == nil {
		return moduleProbeResult{}, errors.New("模块未能加载")
	}
	provider, ok := engine.downloader.provider(source)
	if !ok {
		return moduleProbeResult{}, errors.New("模块未能加载")
	}
	budget := moduleProbeQuickBudget
	if deep {
		budget = moduleProbeDeepBudget
	}
	probeCtx, cancel := context.WithTimeout(ctx, budget)
	defer cancel()
	return probeProviderWithDepth(probeCtx, source, provider, deep), nil
}

// 首页没有内容时，抽查少量分类。直播站源走频道接口。
func probeProvider(ctx context.Context, source string, provider Provider) moduleProbeResult {
	return probeProviderWithDepth(ctx, source, provider, false)
}

func probeProviderWithDepth(ctx context.Context, source string, provider Provider, deep bool) (result moduleProbeResult) {
	result.Source = source
	started := time.Now()
	defer func() { result.ElapsedMS = time.Since(started).Milliseconds() }()
	if provider == nil {
		result.State = moduleProbeFailed
		result.Error = "模块未能加载"
		return result
	}
	items, err := probeModuleContent(ctx, source, provider, deep)
	if items > 0 {
		result.State, result.Items = moduleProbeOK, items
		return result
	}
	if err != nil {
		result.State = moduleProbeFailed
		result.Error = Truncate(PublicError(err).Error(), 200)
		return result
	}
	result.State = moduleProbeEmpty
	return result
}
