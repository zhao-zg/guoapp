package core

import (
	"context"
	"errors"
	"strings"
	"time"
)

func probeModuleContent(ctx context.Context, source string, provider Provider, deep bool) (int, error) {
	callTimeout, categoryTimeout, categoryLimit := moduleProbeCallTimeout, moduleProbeCallTimeout, moduleProbeCategoryLimit
	if deep {
		callTimeout, categoryTimeout, categoryLimit = 15*time.Second, 25*time.Second, 3
	}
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
		return provider.Categories(ctx, deep)
	}
	read := func(category string) (int, error) {
		callCtx, cancel := context.WithTimeout(ctx, callTimeout)
		defer cancel()
		return list(callCtx, category)
	}
	var firstErr error
	descriptor := provider.Descriptor()
	if deep && descriptor.ContinuousFeed && descriptor.Adult {
		// A continuous feed can require multiple upstream calls per category.
		callTimeout = 20 * time.Second
	}
	searchDone := false
	search := func() (int, error) {
		searchDone = true
		return probeModuleSearch(ctx, provider, descriptor)
	}
	// Continuous feeds (e.g. Hongguo) can load many home lanes at once.
	// Sample one category first instead of timing out on an expensive mixed feed.
	continuous := descriptor.ContinuousFeed
	if live, ok := providerAs[LiveProvider](provider); ok {
		continuous = false
		searchDone = true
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
		if deep && stopDeepProbe(err) {
			return 0, err
		}
	}

	categoryCtx, cancel := context.WithTimeout(ctx, categoryTimeout)
	options, err := categories(categoryCtx)
	cancel()
	if deep && stopDeepProbe(err) {
		return 0, err
	}
	if firstErr == nil && !errors.Is(err, ErrCategoriesIncomplete) {
		firstErr = err
	}
	seen := map[string]bool{}
	for _, option := range options {
		if len(seen) == categoryLimit || ctx.Err() != nil {
			break
		}
		id := strings.TrimSpace(option.ID)
		if id == "" || seen[id] {
			continue
		}
		if deep && len(seen) == 1 && !searchDone {
			count, searchErr := search()
			if count > 0 {
				return count, nil
			}
			if stopDeepProbe(searchErr) {
				return 0, searchErr
			}
		}
		if ctx.Err() != nil {
			break
		}
		seen[id] = true
		count, err := read(id)
		if count > 0 {
			return count, nil
		}
		if deep && stopDeepProbe(err) {
			return 0, err
		}
		if firstErr == nil {
			firstErr = err
		}
	}
	if deep && !searchDone && ctx.Err() == nil {
		count, searchErr := search()
		if count > 0 {
			return count, nil
		}
		if stopDeepProbe(searchErr) {
			return 0, searchErr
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
