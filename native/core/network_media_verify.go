package core

import (
	"context"
	"net/http"
	"strings"
)

type mediaSourceKey struct{}

type mediaRequestState struct {
	verified bool
}

type mediaRequestStateKey struct{}

func mediaSourceContext(ctx context.Context, source string) context.Context {
	if strings.TrimSpace(source) == "" {
		return ctx
	}
	return context.WithValue(ctx, mediaSourceKey{}, source)
}

func mediaSourceFromContext(ctx context.Context) string {
	if source, _ := ctx.Value(mediaSourceKey{}).(string); source != "" {
		return source
	}
	source, _ := ctx.Value(proxySourceKey{}).(string)
	return source
}

func applyMediaVerifiedHeaders(request *http.Request) bool {
	source := mediaSourceFromContext(request.Context())
	if source == "" {
		return false
	}
	header := make(map[string]string, len(request.Header))
	for key, values := range request.Header {
		if len(values) > 0 {
			header[key] = values[0]
		}
	}
	merged, injected := webVerifyHeaders(source, request.URL.String(), header)
	if !injected {
		return false
	}
	for key, value := range merged {
		if strings.EqualFold(key, "Cookie") || strings.EqualFold(key, "User-Agent") {
			request.Header.Set(key, value)
		}
	}
	return true
}
