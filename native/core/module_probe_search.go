package core

import (
	"context"
	"errors"
	"strings"
	"time"
)

// Never use a search miss as evidence of a broken provider. A genuine remote
// search hit is useful only as an extra positive signal for an otherwise empty
// or errored catalogue. No user history or personal query is used.
func probeModuleSearch(ctx context.Context, provider Provider, descriptor SourceDescriptor) (int, error) {
	if ctx.Err() != nil || descriptor.Adult || descriptor.LoginURL != "" || len(descriptor.LoginFields) > 0 || len(descriptor.SettingsSchema) > 0 || len(descriptor.Settings) > 0 {
		return 0, nil
	}
	query := "电影"
	switch {
	case descriptor.Kind == "comic" || descriptor.Category == "comic":
		query = "漫画"
	case descriptor.Kind == "novel" || descriptor.Category == "novel":
		query = "故事"
	case descriptor.Category == "anime":
		query = "动画"
	case descriptor.Category == "drama":
		query = "短剧"
	}
	callCtx, cancel := context.WithTimeout(ctx, 25*time.Second)
	defer cancel()
	var items []Drama
	var err error
	if searcher, ok := providerAs[CategorySearcher](provider); ok {
		items, _, _, err = searcher.SearchInCategory(callCtx, 1, query, "")
	} else if searcher, ok := providerAs[WarningSearcher](provider); ok {
		items, _, _, err = searcher.SearchWithWarning(callCtx, 1, query)
	} else if searcher, ok := providerAs[Searcher](provider); ok {
		items, _, err = searcher.Search(callCtx, 1, query)
	}
	if err != nil {
		return 0, err
	}
	seen := make(map[string]bool, len(items))
	for _, item := range items {
		if id := strings.TrimSpace(item.ID); id != "" {
			seen[id] = true
		}
	}
	return len(seen), nil
}

// Explicit access restrictions are not proof of a dead source. Stop extending
// the manual probe rather than sending additional requests into a backoff.
func stopDeepProbe(err error) bool {
	if err == nil {
		return false
	}
	var backoff *RequestBackoff
	if errors.Is(err, ErrSourceLogin) || errors.As(err, &backoff) {
		return true
	}
	message := strings.ToLower(err.Error())
	for _, marker := range []string{"http 401", "http 403", "http 429", "http 451", "需要登录", "浏览器验证", "人机验证", "cloudflare 拒绝", "access denied", "forbidden", "captcha"} {
		if strings.Contains(message, marker) {
			return true
		}
	}
	return false
}
