package core

import (
	"context"
	"errors"
	"strings"
)

type nativeCatalogResult struct {
	Items         []LibraryDrama    `json:"items"`
	HasMore       bool              `json:"hasMore"`
	Page          int               `json:"page"`
	Warning       string            `json:"warning,omitempty"`
	LocalSearch   bool              `json:"localSearch"`
	Fresh         bool              `json:"fresh"`
	VerifiedItems int               `json:"verifiedItems,omitempty"`
	CoverPaths    map[string]string `json:"coverPaths,omitempty"`
	saveError     error
}

func (engine *nativeEngine) nativeCatalog(ctx context.Context, input catalogRequest) (nativeCatalogResult, error) {
	source := canonicalProviderSource(input.Source)
	if !registeredProviderSource(source) {
		return nativeCatalogResult{}, errors.New("请选择有效站源")
	}
	category := strings.TrimSpace(input.Category)
	query := strings.TrimSpace(input.Query)
	if query != "" {
		ctx = WithSearchLane(ctx)
		if !ValidNativeSearchCategory(source, category) {
			return nativeCatalogResult{}, errors.New("搜索分类无效")
		}
	} else if !ValidNativeCategory(source, category) {
		return nativeCatalogResult{}, errors.New("内容分类无效")
	}
	cacheKey := nativeCatalogKey(source, category)
	if err := ctx.Err(); err != nil {
		return nativeCatalogResult{}, err
	}
	page := max(1, input.Page)
	if query == "" && !engine.downloader.isIncognito(source) {
		if retried, err := engine.retryCatalogSave(); retried {
			cached := engine.nativeCached(cacheKey, false)
			if err != nil || len(cached.Items) > 0 {
				return cached, nil
			}
		}
	}
	if query == "" && page == 1 && !input.Force {
		if cached := engine.readCatalogCache(cacheKey, false, true); cached.Fresh {
			return cached, nil
		}
	}
	d := engine.downloader
	result := nativeCatalogResult{Items: []LibraryDrama{}, Page: page}
	registered, hasProvider := d.provider(source)
	if searcher, ok := providerAs[CategorySearcher](registered); ok && query != "" {
		items, more, warning, err := searcher.SearchInCategory(ctx, page, query, category)
		if err != nil {
			return result, err
		}
		for _, drama := range items {
			result.Items = append(result.Items, engine.catalogItem(source, drama))
		}
		result.Warning, result.HasMore = warning, more
		result.VerifiedItems = verifiedCatalogItems(result.Items)
		result.CoverPaths = engine.covers.cachedPaths(result.Items)
		return result, nil
	}
	if searcher, ok := providerAs[WarningSearcher](registered); ok && query != "" {
		items, more, warning, err := searcher.SearchWithWarning(ctx, page, query)
		if err != nil {
			return result, err
		}
		for _, drama := range items {
			result.Items = append(result.Items, engine.catalogItem(source, drama))
		}
		result.Warning, result.HasMore = warning, more
		result.VerifiedItems = verifiedCatalogItems(result.Items)
		result.CoverPaths = engine.covers.cachedPaths(result.Items)
		return result, nil
	}
	if searcher, ok := providerAs[Searcher](registered); ok && query != "" {
		items, more, err := searcher.Search(ctx, page, query)
		if err != nil {
			return result, err
		}
		for _, drama := range items {
			result.Items = append(result.Items, engine.catalogItem(source, drama))
		}
		result.HasMore = more
		result.VerifiedItems = verifiedCatalogItems(result.Items)
		result.CoverPaths = engine.covers.cachedPaths(result.Items)
		return result, nil
	}
	if query != "" {
		engine.mu.Lock()
		items := engine.shareCatalogLocked(source)
		engine.mu.Unlock()
		fields := strings.Fields(query)
		words := make([]string, len(fields))
		for index, word := range fields {
			words[index] = NativeSearchText(word)
		}
		for _, item := range items {
			text := engine.dramaSearchText(item)
			matches := true
			for _, word := range words {
				if !strings.Contains(text, word) {
					matches = false
					break
				}
			}
			if matches {
				result.Items = append(result.Items, item)
			}
		}
		result.LocalSearch = true
		result.CoverPaths = engine.covers.cachedPaths(result.Items)
		return result, nil
	}
	unlock, lockErr := engine.lockSourceCatalog(ctx, source)
	if lockErr != nil {
		return nativeCatalogResult{}, lockErr
	}
	defer unlock()
	if err := ctx.Err(); err != nil {
		return result, err
	}
	var items []Drama
	var err error
	if !hasProvider {
		return result, errors.New("请选择有效站源")
	}
	descriptor := registered.Descriptor()
	allowEmptyCatalog := descriptor.AllowEmptyCatalog
	if descriptor.ContinuousFeed {
		engine.mu.Lock()
		known := make(map[string]bool, len(engine.catalogs[cacheKey]))
		for _, drama := range engine.catalogs[cacheKey] {
			known[drama.ID] = true
		}
		engine.mu.Unlock()
		ctx = context.WithValue(ctx, LibraryKnownKey{}, known)
		if page > 1 {
			ctx = context.WithValue(ctx, LibraryMoreKey{}, true)
		}
	}
	items, result.HasMore, err = registered.CatalogPage(ctx, page, category)
	if err != nil && len(items) == 0 {
		return result, err
	}
	if len(items) == 0 && page == 1 && !allowEmptyCatalog {
		return result, errors.New("站源暂未返回剧集，请稍后刷新")
	}
	if err != nil {
		result.Warning = PublicError(err).Error()
	}
	seen := map[string]bool{}
	for _, drama := range items {
		if drama.ID == "" || seen[drama.ID] {
			continue
		}
		seen[drama.ID] = true
		result.Items = append(result.Items, engine.catalogItem(source, drama))
	}
	// Capture the network response before it is merged with older cached items.
	result.VerifiedItems = verifiedCatalogItems(result.Items)
	engine.saveCatalogCache(cacheKey, &result)
	result.CoverPaths = engine.covers.cachedPaths(result.Items)
	return result, nil
}

func verifiedCatalogItems(items []LibraryDrama) int {
	seen := make(map[string]bool, len(items))
	for _, item := range items {
		if id := strings.TrimSpace(item.ID); id != "" {
			seen[id] = true
		}
	}
	return len(seen)
}
