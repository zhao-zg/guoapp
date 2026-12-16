package core

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"strings"
)

type jsRecommendationPage struct {
	Items   []Drama         `json:"items"`
	Cursor  json.RawMessage `json:"cursor"`
	HasMore bool            `json:"hasMore"`
}

type jsDanmakuIDs struct {
	Series string `json:"series"`
	Video  string `json:"video"`
}

type jsMediaAuthorization struct {
	Header string `json:"header"`
	Value  string `json:"value"`
}

type jsSeason struct {
	Number int   `json:"number"`
	Drama  Drama `json:"drama"`
}

func moduleRaw(raw json.RawMessage) json.RawMessage {
	if len(raw) == 0 {
		return nil
	}
	return raw
}

func (p *jsProvider) quickCall(function string, result any, arguments ...any) error {
	ctx, cancel := context.WithTimeout(context.Background(), moduleQuickTimeout)
	defer cancel()
	return p.call(ctx, function, result, arguments...)
}

func (p *jsProvider) Suggestions(ctx context.Context, query string) ([]string, error) {
	var names []string
	return names, p.call(ctx, "suggestions", &names, query)
}

func (p *jsProvider) ValidRecommendation(genre string, cursor json.RawMessage) error {
	var ignored any
	return p.quickCall("validRecommendation", &ignored, genre, moduleRaw(cursor))
}

func (p *jsProvider) Recommendations(ctx context.Context, genre string, cursor json.RawMessage, seen []string) (RecommendationPage, error) {
	var page jsRecommendationPage
	if err := p.call(ctx, "recommendations", &page, genre, moduleRaw(cursor), seen); err != nil {
		return RecommendationPage{}, err
	}
	for i := range page.Items {
		p.normalizeDrama(&page.Items[i])
	}
	return RecommendationPage{Dramas: page.Items, Cursor: page.Cursor, HasMore: page.HasMore}, nil
}

func (p *jsProvider) DanmakuIDs(task Task) (string, string, bool) {
	var ids *jsDanmakuIDs
	if p.quickCall("danmakuIds", &ids, task) != nil || ids == nil || ids.Series == "" || ids.Video == "" {
		return "", "", false
	}
	return ids.Series, ids.Video, true
}

func (p *jsProvider) Danmaku(ctx context.Context, series, video string, startMS, durationMS int64) (DanmakuPage, error) {
	var page DanmakuPage
	return page, p.call(ctx, "danmaku", &page, series, video, startMS, durationMS)
}

func (p *jsProvider) Devices(ctx context.Context, register bool) (bool, error) {
	var ready bool
	return ready, p.call(ctx, "devices", &ready, register)
}

func (p *jsProvider) RankingPage(ctx context.Context, board RankingBoard, page int) (RankingPage, error) {
	var result RankingPage
	if err := p.call(ctx, "rankingPage", &result, board.ID, page); err != nil {
		return result, err
	}
	for i := range result.Items {
		p.normalizeDrama(&result.Items[i].Drama)
	}
	return result, nil
}

func (p *jsProvider) Seasons(ctx context.Context, sourceID string) ([]Season, error) {
	var found []jsSeason
	if err := p.call(ctx, "seasons", &found, sourceID); err != nil || len(found) == 0 {
		return nil, err
	}
	seasons := make([]Season, 0, len(found))
	for _, season := range found {
		p.normalizeDrama(&season.Drama)
		seasons = append(seasons, Season{Number: season.Number, Drama: season.Drama})
	}
	return seasons, nil
}

func (p *jsProvider) CoverAddress(ctx context.Context, drama LibraryDrama, sourceID string) (string, error) {
	var address string
	return address, p.call(ctx, "coverAddress", &address, drama, sourceID)
}

func (p *jsProvider) CoverDecrypt(ctx context.Context, address string) ([]CoverDecrypt, error) {
	var rules CoverDecryptList
	if err := p.call(ctx, "coverDecrypt", &rules, address); err != nil {
		return nil, err
	}
	if err := validateCoverDecryptRules(rules); err != nil {
		return nil, err
	}
	return rules, nil
}

func (p *jsProvider) NeedsExtraMetadata(drama LibraryDrama) bool {
	var needed bool
	return p.quickCall("needsExtraMetadata", &needed, drama) == nil && needed
}

func (p *jsProvider) ExtraMetadata(ctx context.Context, drama LibraryDrama, sourceID string) (LibraryDrama, error) {
	var patch *Drama
	if err := p.call(ctx, "extraMetadata", &patch, drama, sourceID); err != nil {
		return drama, err
	}
	if patch != nil && patch.ID == drama.ID {
		p.normalizeDrama(patch)
		drama = MergeNativeDrama(drama, NativeNormalize(*patch))
	}
	return drama, ctx.Err()
}

func (p *jsProvider) CatalogState() json.RawMessage {
	var state json.RawMessage
	if p.quickCall("catalogState", &state) != nil || string(state) == "null" {
		return nil
	}
	return state
}

func (p *jsProvider) RestoreCatalogState(raw json.RawMessage) {
	var ignored any
	_ = p.quickCall("restoreCatalogState", &ignored, moduleRaw(raw))
}

func (p *jsProvider) AuthorizesMedia(address *url.URL) bool {
	if allowed, _ := p.module.allowsURL(address); !allowed {
		return false
	}
	for _, path := range p.module.manifest.MediaAuthPaths {
		if strings.HasPrefix(address.Path, path) {
			return true
		}
	}
	return false
}

func (p *jsProvider) MediaAuthorization(ctx context.Context, address *url.URL, referer string) (string, string, error) {
	var result jsMediaAuthorization
	if err := p.call(ctx, "mediaAuthorization", &result, address.String(), referer); err != nil {
		return "", "", err
	}
	if strings.TrimSpace(result.Header) == "" || strings.ContainsAny(result.Header+result.Value, "\r\n") {
		return "", "", errors.New("模块返回的播放凭证无效")
	}
	return result.Header, result.Value, nil
}

func (p *jsProvider) RejectMediaAuthorization(address *url.URL, value string) {
	var ignored any
	_ = p.quickCall("rejectMediaAuthorization", &ignored, address.String(), value)
}

func (p *jsProvider) LiveCategories(ctx context.Context) ([]LiveCategory, error) {
	items := []LiveCategory{}
	return items, p.call(ctx, "liveCategories", &items)
}

func (p *jsProvider) LiveChannels(ctx context.Context, category string) ([]LiveChannel, error) {
	items := []LiveChannel{}
	return items, p.call(ctx, "liveChannels", &items, category)
}

func (p *jsProvider) LiveNow(ctx context.Context, channelIDs []string) (map[string]LiveWindow, error) {
	windows := map[string]LiveWindow{}
	return windows, p.call(ctx, "liveNow", &windows, channelIDs)
}

func (p *jsProvider) LivePrograms(ctx context.Context, channelIDs []string, startMS, endMS int64) (map[string][]LiveProgram, error) {
	programs := map[string][]LiveProgram{}
	return programs, p.call(ctx, "livePrograms", &programs, channelIDs, startMS, endMS)
}

func (p *jsProvider) ComicPages(ctx context.Context, task Task) (ComicPages, error) {
	pages := ComicPages{}
	return pages, p.call(ctx, "comicPages", &pages, task)
}

func (p *jsProvider) NovelText(ctx context.Context, task Task) (NovelChapter, error) {
	chapter := NovelChapter{}
	return chapter, p.call(ctx, "novelText", &chapter, task)
}

func (p *jsProvider) LibraryKinds() []LibraryKind {
	return append([]LibraryKind(nil), p.module.manifest.LibraryKinds...)
}

func (p *jsProvider) LibraryItems(ctx context.Context, kind string, page int) (LibraryPage, error) {
	result := LibraryPage{}
	if err := p.call(ctx, "libraryItems", &result, kind, page); err != nil {
		return result, err
	}
	for i := range result.Items {
		p.normalizeDrama(&result.Items[i])
	}
	return result, nil
}

func (p *jsProvider) LibraryWrite(ctx context.Context, kind string, drama Drama, add bool) error {
	var result map[string]any
	return p.call(ctx, "libraryWrite", &result, kind, drama, add)
}

func (p *jsProvider) AllowedAddress(raw string) (bool, error) {
	return p.allowedAddress(raw)
}

func (p *jsProvider) ComicImage(ctx context.Context, address, referer string) ([]byte, error) {
	dynamic, err := p.allowedAddress(address)
	if err != nil {
		return nil, err
	}
	header, injected := webVerifyHeaders(p.module.manifest.ID, address, map[string]string{
		"Accept":          "image/avif,image/webp,image/*,*/*;q=0.8",
		"Accept-Language": "zh-CN,zh;q=0.9",
	})
	if referer != "" {
		header["Referer"] = referer
	}
	if !webVerifyHeaderKey(header, "user-agent") {
		header["User-Agent"] = UserAgent
	}
	requestCtx := withRedirectValidator(ctx, p.redirectValidator())
	if dynamic {
		requestCtx = withPublicNetworkOnly(requestCtx)
	}
	response, err := p.host.Fetch(requestCtx, HTTPRequest{
		Label: "图片", Method: http.MethodGet, URL: address, Header: header,
		Limit: ProviderMaxBodyBytes, Timeout: readingImageTimeout, AnyStatus: true,
		PublicNetworkOnly: dynamic, ValidateRedirect: p.redirectValidator(),
	})
	if err != nil {
		return nil, err
	}
	if webVerifyChallengeResponse(response) {
		webVerify.recordChallengeFrom(p.module.manifest.ID, address, injected)
		return nil, errors.New("站源需要人机验证，请先在「站源人机验证」里完成验证")
	}
	if response.Status < 200 || response.Status >= 300 {
		return nil, fmt.Errorf("图片请求失败（HTTP %d）", response.Status)
	}
	if len(response.Body) == 0 {
		return nil, errors.New("图片内容为空")
	}
	if looksLikeHTML(response.Body) {
		webVerify.recordChallengeFrom(p.module.manifest.ID, address, injected)
		return nil, errors.New("图片地址返回了网页，可能需要在「站源人机验证」里完成验证")
	}
	return response.Body, nil
}
