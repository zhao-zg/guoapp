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

	moduleProbeCallTimeout = 6 * time.Second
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

// probeProvider 简化探测：只请求一次首页目录，返回任一条目即视为可用。
// 首页为空且没有报错记为未返回内容，报错记为检测失败。
// 不再额外拉分类列表，单模块最多一次 6 秒的网络调用。
func probeProvider(ctx context.Context, source string, provider Provider) moduleProbeResult {
	result := moduleProbeResult{Source: source}
	started := time.Now()
	defer func() { result.ElapsedMS = time.Since(started).Milliseconds() }()
	if provider == nil {
		result.State = moduleProbeFailed
		result.Error = "模块未能加载"
		return result
	}
	pageCtx, cancel := context.WithTimeout(ctx, moduleProbeCallTimeout)
	defer cancel()
	items, _, err := provider.CatalogPage(pageCtx, 1, "")
	if len(items) > 0 {
		result.State, result.Items = moduleProbeOK, len(items)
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