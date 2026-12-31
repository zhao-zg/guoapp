package core

import (
	"context"
	"time"
)

type moduleCallStatsKey struct{}

type moduleCallStats struct {
	fetchCount int
	fetchNanos int64
}

func moduleStats(ctx context.Context) *moduleCallStats {
	stats, _ := ctx.Value(moduleCallStatsKey{}).(*moduleCallStats)
	return stats
}

func (p *jsProvider) recordModuleFetch(ctx context.Context, started time.Time) {
	if stats := moduleStats(ctx); stats != nil {
		stats.fetchCount++
		stats.fetchNanos += time.Since(started).Nanoseconds()
	}
}

func (p *jsProvider) fetchPlaylist(ctx context.Context, request jsPlaylistRequest) (jsPlaylist, error) {
	media := jsMedia{Credentials: request.Credentials}.providerMedia()
	if err := request.MediaTransform.validate(); err != nil {
		return jsPlaylist{}, err
	}
	started := time.Now()
	ctx = mediaSourceContext(ctx, p.module.manifest.ID)
	playlist, address, err := p.host.FetchPlaylist(ctx, request.URL, request.Referer, media.Credentials, request.MediaTransform)
	p.recordModuleFetch(ctx, started)
	return jsPlaylist{Playlist: playlist, URL: address, DurationMS: M3u8Duration(playlist).Milliseconds()}, err
}

func (p *jsProvider) fetchText(ctx context.Context, request jsTextRequest) (jsTextResponse, error) {
	dynamic, err := p.allowedAddress(request.URL)
	if err != nil {
		return jsTextResponse{}, err
	}
	discoverySource := p.isDiscoverySource(request.URL)
	usePublicOnly := dynamic
	var mirrors []string
	for _, mirror := range request.Mirrors {
		mirrorDynamic, mirrorErr := p.allowedAddress(mirror)
		if mirrorErr != nil {
			continue
		}
		if discoverySource && !p.isDiscoverySource(mirror) {
			continue
		}
		if mirrorDynamic {
			usePublicOnly = true
		}
		mirrors = append(mirrors, mirror)
	}
	reqCtx := withRedirectValidator(ctx, p.redirectValidator())
	if usePublicOnly {
		reqCtx = withPublicNetworkOnly(reqCtx)
	}
	cookie, userAgent := webVerify.credentials(p.module.manifest.ID, request.URL)
	injected := false
	if request.Cookie == "" && cookie != "" {
		request.Cookie = cookie
		injected = true
	}
	if userAgent != "" && (injected || request.UserAgent == "") {
		request.UserAgent = userAgent
	}
	started := time.Now()
	response, err := p.host.FetchText(reqCtx, TextRequest{URL: request.URL, Referer: request.Referer, UserAgent: request.UserAgent,
		Cookie: request.Cookie, NoCache: request.NoCache, Body: moduleBody(request.Body), Mirrors: mirrors})
	p.recordModuleFetch(ctx, started)
	if err == nil && webVerifyChallengeBody([]byte(response.Body)) {
		webVerify.recordChallengeFrom(p.module.manifest.ID, request.URL, injected)
	}
	if err == nil && discoverySource {
		p.recordDiscoveredURL("", response.URL)
		if response.Body != "" {
			p.module.recordDiscoveredHosts(extractDiscoveredHosts([]byte(response.Body), "", p.module.manifest.DynamicHosts.httpsOnly())...)
		}
	}
	return jsTextResponse{Body: response.Body, URL: response.URL}, err
}

func (p *jsProvider) fetch(ctx context.Context, request jsFetchRequest, body []byte) (HTTPResponse, error) {
	dynamic, err := p.allowedAddress(request.URL)
	if err != nil {
		if releaser, ok := p.host.(interface{ ReleaseReservation(uint64) }); ok && request.Ticket != 0 {
			releaser.ReleaseReservation(request.Ticket)
		}
		return HTTPResponse{}, err
	}
	if request.Background {
		ctx = context.WithValue(ctx, BackgroundCatalogKey{}, true)
	}
	noRedirect := request.NoRedirect && p.module.manifest.API >= 2
	discoverySource := p.isDiscoverySource(request.URL)
	header, injected := webVerifyHeaders(p.module.manifest.ID, request.URL, request.Headers)
	started := time.Now()
	response, err := p.host.Fetch(ctx, HTTPRequest{
		Label: p.module.manifest.Name, Method: request.Method, URL: request.URL, Header: header,
		Body: body, Timeout: time.Duration(request.TimeoutMS) * time.Millisecond, Limit: request.Limit,
		FollowRedirects: request.FollowRedirects, NoRedirect: noRedirect, AnyStatus: request.AnyStatus,
		AcceptJSONStatus: request.AcceptStatus, Ticket: request.Ticket, Direct: request.Direct,
		PublicNetworkOnly: dynamic, ValidateRedirect: p.redirectValidator(),
	})
	p.recordModuleFetch(ctx, started)
	if moduleTracer.Load() != nil {
		traceModuleExchange(ModuleExchange{Module: p.module.manifest.ID, Method: request.Method, URL: request.URL, Header: request.Headers,
			Body: body, Status: response.Status, FinalURL: response.URL, ResponseHeader: response.Header, ResponseBody: response.Body,
			Elapsed: time.Since(started), Err: err})
	}
	if webVerifyChallengeResponse(response) {
		webVerify.recordChallengeFrom(p.module.manifest.ID, request.URL, injected)
	}
	if discoverySource {
		p.recordDiscoveredResponse(request.URL, response, request.Binary)
	}
	return response, err
}
