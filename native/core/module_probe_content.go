package core

import (
	"context"
	"errors"
	"strings"
)

func probeModuleContent(ctx context.Context, source string, provider Provider) (int, error) {
	list := func(ctx context.Context, category string) (int, error) {
		items, _, err := provider.CatalogPage(ctx, 1, category)
		count := 0
		for _, item := range items {
			if strings.TrimSpace(item.ID) != "" {
				count++
			}
		}
		return count, err
	}
	categories := func(ctx context.Context) ([]Category, error) {
		return provider.Categories(ctx, false)
	}
	read := func(category string) (int, error) {
		callCtx, cancel := context.WithTimeout(ctx, moduleProbeCallTimeout)
		defer cancel()
		return list(callCtx, category)
	}
	var firstErr error
	// Continuous feeds (e.g. Hongguo) can load many home lanes at once.
	// Sample one category first instead of timing out on an expensive mixed feed.
	continuous := provider.Descriptor().ContinuousFeed
	if live, ok := providerAs[LiveProvider](provider); ok {
		continuous = false
		list = func(ctx context.Context, category string) (int, error) {
			items, err := live.LiveChannels(ctx, category)
			return len(sanitizeLiveChannels(source, items)), err
		}
		categories = func(ctx context.Context) ([]Category, error) {
			items, err := live.LiveCategories(ctx)
			result := make([]Category, 0, len(items))
			for _, item := range items {
				result = append(result, Category{ID: item.ID, Name: item.Name})
			}
			return result, err
		}
	} else if !continuous {
		count, err := read("")
		if count > 0 {
			return count, nil
		}
		firstErr = err
	}

	categoryCtx, cancel := context.WithTimeout(ctx, moduleProbeCallTimeout)
	options, err := categories(categoryCtx)
	cancel()
	if firstErr == nil && !errors.Is(err, ErrCategoriesIncomplete) {
		firstErr = err
	}
	seen := map[string]bool{}
	for _, option := range options {
		if len(seen) == moduleProbeCategoryLimit || ctx.Err() != nil {
			break
		}
		id := strings.TrimSpace(option.ID)
		if id == "" || seen[id] {
			continue
		}
		seen[id] = true
		count, err := read(id)
		if count > 0 {
			return count, nil
		}
		if firstErr == nil {
			firstErr = err
		}
	}
	if continuous && ctx.Err() == nil {
		count, err := read("")
		if count > 0 {
			return count, nil
		}
		if firstErr == nil {
			firstErr = err
		}
	}
	if firstErr == nil {
		firstErr = ctx.Err()
	}
	return 0, firstErr
}
