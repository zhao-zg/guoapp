package core

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

type Config struct {
	dataDir         string
	cacheDir        string
	MaxPagesPerSort int
	PageSize        int
	Retries         int
	InsecureTLS     bool
}

type Downloader struct {
	rankings           rankingCache
	cfg                Config
	client             *http.Client
	reserveMu          sync.Mutex
	reserveNext        uint64
	reservations       map[uint64]reservation
	providerMu         sync.Mutex
	providerHosts      map[string]string
	providersMu        sync.Mutex
	providers          map[string]Provider
	providerRevisions  map[string]uint64
	limiter            *requestLimiter
	proxyRouter        *proxyRouter
	directMu           sync.Mutex
	direct             *http.Client
	diagnostics        *diagnosticLog
	disableHLSAdFilter atomic.Bool
	incognito          atomic.Value
}

func (d *Downloader) filterHLSAdsEnabled() bool {
	return d == nil || !d.disableHLSAdFilter.Load()
}

func DefaultConfig() Config { return Config{MaxPagesPerSort: 50, PageSize: 30, Retries: 2} }

type LibraryDrama struct {
	MetadataSchema int      `json:"metadataSchema"`
	ID             string   `json:"id"`
	Source         string   `json:"source"`
	SourceID       string   `json:"sourceId"`
	Title          string   `json:"title"`
	Description    string   `json:"description"`
	Cover          string   `json:"cover"`
	Episodes       int      `json:"episodes"`
	Kind           string   `json:"kind,omitempty"`
	Category       string   `json:"category"`
	VIP            *bool    `json:"vip"`
	Heat           string   `json:"heat,omitempty"`
	Views          string   `json:"views,omitempty"`
	OnlineDate     string   `json:"onlineDate,omitempty"`
	Score          string   `json:"score,omitempty"`
	Tags           []string `json:"tags,omitempty"`
	ReleaseStatus  string   `json:"releaseStatus,omitempty"`
	Badge          string   `json:"badge,omitempty"`
	Remark         string   `json:"remark,omitempty"`
	Quality        string   `json:"quality,omitempty"`
}

type nativeInput struct {
	started      time.Time
	privacyEpoch uint64
	Diagnostics  []diagnosticEvent `json:"diagnostics"`
	Message      string            `json:"message"`
	Action       string            `json:"action"`
	Incognito    string            `json:"incognito"`
	Source       string            `json:"source"`
	Drama        LibraryDrama      `json:"drama"`
	Chapter      Chapter           `json:"chapter"`
}

type nativeCatalogResult struct {
	Items       []LibraryDrama    `json:"items"`
	HasMore     bool              `json:"hasMore"`
	Page        int               `json:"page"`
	Warning     string            `json:"warning,omitempty"`
	LocalSearch bool              `json:"localSearch"`
	Fresh       bool              `json:"fresh"`
	CoverPaths  map[string]string `json:"coverPaths,omitempty"`
	saveError   error
}

type nativeEnvelope struct {
	OK      bool       `json:"ok"`
	Data    any        `json:"data,omitempty"`
	Error   string     `json:"error,omitempty"`
	Code    string     `json:"code,omitempty"`
	RetryAt *time.Time `json:"retryAt,omitempty"`
}

type nativePlan struct {
	ExpiresAt       int64             `json:"expiresAt,omitempty"`
	PrefetchedBytes int64             `json:"prefetchedBytes,omitempty"`
	DanmakuID       string            `json:"danmakuId,omitempty"`
	DanmakuLocal    bool              `json:"danmakuLocal,omitempty"`
	Local           bool              `json:"local"`
	URL             string            `json:"url"`
	DecryptedURL    string            `json:"decryptedUrl,omitempty"`
	Headers         map[string]string `json:"headers"`
	Key             string            `json:"decryptionKey,omitempty"`
	Quality         int               `json:"quality"`
	Qualities       []int             `json:"qualities"`
	Session         string            `json:"session,omitempty"`
	RouteIndex      int               `json:"routeIndex"`
	RouteCount      int               `json:"routeCount"`
}

type nativeSearchEntry struct {
	title string
	desc  string
	tags  []string
	text  string
}

type nativeEngine struct {
	moduleIndexes         moduleIndexCache
	moduleTransport       http.RoundTripper
	modulePreviews        map[string]modulePreview
	settingsMu            sync.Mutex
	settings              nativeResourceSettings
	readMu                sync.Mutex
	reads                 map[string]nativeReadRequest
	readCount             int
	readsChanged          chan struct{}
	work                  map[string]bool
	downloads             *nativeDownloads
	downloader            *Downloader
	directory             string
	cacheDirectory        string
	videoCache            *videoCache
	defaultDownloads      string
	mu                    sync.Mutex
	installIDMu           sync.Mutex
	catalogs              map[string][]LibraryDrama
	sharedCatalogs        map[string]bool
	catalogIndex          map[string]map[string]int
	catalogStates         map[string]nativeCatalogState
	categoryOptions       map[string][]Category
	categoryVersions      map[string]string
	providerStates        map[string]json.RawMessage
	providerStatesSaved   []byte
	recommendations       map[string]nativeRecommendationState
	incognitoSources      map[string]bool
	catalogSaveError      error
	catalogSaveErrVersion uint64
	catalogDiskVersion    uint64
	catalogWrittenVersion uint64
	catalogWriteMu        sync.Mutex
	catalogFlushMu        sync.Mutex
	catalogFlushToken     uint64
	catalogFlushTimer     *time.Timer
	searchCacheMu         sync.RWMutex
	searchCache           map[string]nativeSearchEntry
	covers                *nativeCoverCache
	stream                *nativeStreamServer
	cast                  nativeCast
	playbacks             map[string]nativePlaybackChoice
	playbackMu            sync.Mutex
	playbackSequence      int64
	playbackCancel        context.CancelFunc
	sourceCatalogMu       sync.Mutex
	sourceCatalogs        map[string]chan struct{}
	repositoryMu          sync.Mutex
	repositoryLoaded      bool
	repository            moduleRepositoryConfig
	updateDownload        nativeUpdateDownload
}

var nativeState struct {
	sync.Mutex
	engine *nativeEngine
}

func NativeText(value any) string {
	switch v := value.(type) {
	case string:
		return strings.TrimSpace(v)
	case map[string]any:
		for _, key := range []string{"url", "src", "cover", "image", "pic"} {
			if text := NativeText(v[key]); text != "" {
				return text
			}
		}
	case []any:
		for _, entry := range v {
			if text := NativeText(entry); text != "" {
				return text
			}
		}
	case json.Number:
		return string(v)
	case float64:
		return strconv.Itoa(int(v))
	case int:
		return strconv.Itoa(v)
	}
	return ""
}

func NativeNormalize(drama Drama) LibraryDrama {
	cover := ""
	for _, value := range []any{drama.Cover, drama.CoverURL, drama.CoverURLSnake, drama.Image, drama.ImageURL, drama.ImageURLSnake, drama.Img, drama.Pic, drama.Picture, drama.Poster, drama.Thumb, drama.Thumbnail} {
		candidate := NativeText(value)
		if strings.HasPrefix(candidate, "//") {
			candidate = "https:" + candidate
		}
		if IsProviderHTTPMediaURL(candidate) {
			cover = candidate
			break
		}
	}
	episodes := 0
	for _, value := range []any{drama.TotalEpisode, drama.TotalEpisodeSnake, drama.EpisodeCount, drama.EpisodeCountSnake, drama.ChapterCount, drama.ChapterCountSnake, drama.Total, drama.Episodes} {
		if count, _ := strconv.Atoi(NativeText(value)); count > episodes {
			episodes = count
		}
	}
	source, sourceID, _ := SplitProviderDramaID(drama.ID)
	return LibraryDrama{MetadataSchema: 1, ID: drama.ID, Source: source, SourceID: sourceID, Title: drama.DisplayTitle(),
		Kind:        drama.Kind,
		Description: FirstNonEmpty(drama.Desc, drama.Intro), Cover: cover, Episodes: episodes,
		Category: nativeDramaCategory(drama), VIP: drama.VIP,
		Heat: drama.Heat, Views: drama.Views, OnlineDate: ProviderReleaseDate(drama.OnlineDate), Score: NativeDramaScore(drama.Score),
		Tags: append([]string(nil), drama.Tags...), ReleaseStatus: drama.ReleaseStatus, Badge: drama.Badge,
		Remark: drama.Remark, Quality: drama.Quality}
}

func NativeDramaScore(score string) string {
	score = strings.TrimSpace(strings.TrimSuffix(strings.TrimPrefix(strings.TrimSpace(score), "评分"), "分"))
	value, err := strconv.ParseFloat(score, 64)
	if err != nil || !(value > 0 && value <= 10) {
		return ""
	}
	return strconv.FormatFloat(value, 'f', 1, 64)
}

func nativeDramaCategory(drama Drama) string {
	category := FirstNonEmpty(drama.CategoryName, drama.CategoryNameSnake, drama.TypeName, drama.TypeNameSnake, drama.SortName, drama.SortNameSnake, drama.Category)
	if category != "" {
		return category
	}
	switch drama.ChannelName {
	case "真人剧", "短剧", "漫剧", "AI 剧", "AI剧", "AI 短剧", "AI 漫剧", "AI 换脸", "AI 魔改":
		return drama.ChannelName
	}
	return ""
}

func newNativeEngine(directory, cache, downloads string) (*nativeEngine, error) {
	if !filepath.IsAbs(directory) {
		return nil, errors.New("应用数据目录无效")
	}
	if !filepath.IsAbs(cache) {
		return nil, errors.New("应用缓存目录无效")
	}
	if err := os.MkdirAll(directory, 0700); err != nil {
		return nil, err
	}
	if err := os.MkdirAll(cache, 0700); err != nil {
		return nil, err
	}
	moveLegacyNativeCache(directory, cache)
	cfg := DefaultConfig()
	cfg.dataDir = directory
	cfg.cacheDir = cache
	router := &proxyRouter{}
	d := &Downloader{cfg: cfg, providerHosts: map[string]string{}, proxyRouter: router,
		limiter: newRequestLimiter(3, 0), diagnostics: newDiagnosticLog(directory)}
	router.record = d.recordDiagnostic
	transport := newCoreTransport(router.proxy, cfg.InsecureTLS)
	cdn := newCDNTransport(transport, newDNSResolver(transport))
	cdn.record = d.recordDiagnostic
	d.client = &http.Client{Transport: newHuangguoBrowserTransport(cdn, d), Timeout: 45 * time.Second,
		CheckRedirect: func(request *http.Request, via []*http.Request) error {
			if len(via) >= 10 {
				return errors.New("站源重定向次数过多")
			}
			if len(via) > 0 && !strings.EqualFold(request.URL.Host, via[0].URL.Host) {
				request.Header.Del("X-Preview-Token")
			}
			return nil
		}}
	engine := &nativeEngine{downloader: d, directory: directory, cacheDirectory: cache, defaultDownloads: nativeDefaultDownloads(directory), catalogs: map[string][]LibraryDrama{}, catalogStates: map[string]nativeCatalogState{}}
	if filepath.IsAbs(downloads) {
		engine.defaultDownloads = filepath.Clean(downloads)
	}
	engine.moduleTransport = newCoreTransport(nil, false)
	d.loadModules()
	webVerify.configure(directory)
	moduleSettings.configure(directory)
	engine.videoCache = newVideoCache(cache)
	engine.loadResourceSettings()
	engine.covers = newNativeCoverCache(cache, d)
	var initGroup sync.WaitGroup
	initGroup.Add(3)
	go func() {
		defer initGroup.Done()
		d.loadRankingCache()
	}()
	go func() {
		defer initGroup.Done()
		engine.loadCatalogCache()
	}()
	go func() {
		defer initGroup.Done()
		engine.downloads = newNativeDownloads(engine)
	}()
	initGroup.Wait()
	go engine.covers.scan()
	return engine, nil
}

func NativeRequest(raw string) (result string) {
	input := nativeInput{privacyEpoch: diagnosticEpoch.Load(), started: time.Now()}
	defer func() {
		if recover() != nil {
			result = `{"ok":false,"error":"本地核心处理失败，请重试"}`
			_ = json.Unmarshal([]byte(raw), &input)
			recordNativePanic(input)
		}
	}()
	var body map[string]json.RawMessage
	if len(raw) > 1<<20 || json.Unmarshal([]byte(raw), &body) != nil {
		return `{"ok":false,"error":"请求格式无效"}`
	}
	data, err := nativeDispatch(json.RawMessage(raw))
	envelope := nativeEnvelope{OK: err == nil}
	if err != nil {
		envelope.Error = PublicError(err).Error()
		if errors.Is(err, errUnknownModuleCapability) {
			envelope.Code = "unsupported_module_capability"
		}
		if errors.Is(err, errNativeLocalFile) {
			envelope.Code = "local_media"
		}
		if errors.Is(err, ErrSourceLogin) {
			envelope.Code = "source_login"
		}
		if errors.Is(err, ErrSourceUnavailable) {
			envelope.Code = "source_unavailable"
		}
		var backoff *RequestBackoff
		if errors.As(err, &backoff) {
			envelope.Code = "source_blocked"
			until := backoff.until
			envelope.RetryAt = &until
		}
	} else {
		envelope.Data = data
	}
	bodyBytes, marshalErr := json.Marshal(envelope)
	if marshalErr != nil {
		return `{"ok":false,"error":"无法读取站源返回的数据"}`
	}
	return string(bodyBytes)
}

func nativeInitialize(request initializeRequest) (any, error) {
	nativeState.Lock()
	if nativeState.engine == nil {
		engine, err := newNativeEngine(request.Directory, request.Cache, request.Downloads)
		if err != nil {
			nativeState.Unlock()
			return nil, err
		}
		nativeState.engine = engine
	}
	engine := nativeState.engine
	nativeState.Unlock()
	return map[string]any{"version": "0.2.17", "standalone": true, "sources": engine.sourceList()}, nil
}

func nativeDispatch(raw json.RawMessage) (any, error) {
	envelope := actionEnvelope{started: time.Now(), privacyEpoch: diagnosticEpoch.Load()}
	if err := json.Unmarshal(raw, &envelope); err != nil {
		return nil, errors.New("请求格式无效")
	}
	var authorization actionAuthorization
	if err := json.Unmarshal(raw, &authorization); err != nil {
		return nil, errors.New("请求格式无效")
	}
	if err := authorizeAction(envelope.Action, authorization); err != nil {
		return nil, err
	}
	actionName := envelope.Action
	if actionName == "soraniAccount" {
		actionName = "sourceAccount"
	}
	spec, supported := nativeActions[actionName]
	if envelope.Action == "initialize" {
		if !supported {
			return nil, errors.New("不支持的应用操作")
		}
		return spec.invoke(nil, context.Background(), envelope, raw)
	}
	nativeState.Lock()
	engine := nativeState.engine
	nativeState.Unlock()
	if engine == nil {
		return nil, errors.New("应用核心尚未就绪，请重新打开应用")
	}
	if validIncognitoMode(envelope.Incognito) && actionName != "recordDiagnostics" &&
		actionName != "recordVideoDiagnostic" && actionName != "clearDiagnostics" {
		engine.syncIncognito(envelope.Incognito, envelope.Action == "setIncognito" && envelope.Clear)
	}
	if envelope.Action == "setIncognito" && !validIncognitoMode(envelope.Incognito) {
		return nil, errors.New("无痕模式无效")
	}
	if !supported {
		return nil, errors.New("不支持的应用操作")
	}
	duration := spec.timeout
	if duration <= 0 {
		duration = 60 * time.Second
	}
	ctx, cancel := context.WithTimeout(context.Background(), duration)
	defer cancel()
	if spec.read == readAlways || spec.read == readWithSession && envelope.Session != "" {
		work, finish, err := engine.beginRead(ctx, envelope.Session, envelope.Sequence)
		if err != nil {
			return nil, err
		}
		defer finish()
		ctx = work
	}
	return spec.invoke(engine, ctx, envelope, raw)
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
	engine.saveCatalogCache(cacheKey, &result)
	result.CoverPaths = engine.covers.cachedPaths(result.Items)
	return result, nil
}

func (engine *nativeEngine) catalogItem(source string, drama Drama) LibraryDrama {
	item := NativeNormalize(drama)
	item.Kind = engine.itemContentKind(source, item.Kind)
	return item
}

func (engine *nativeEngine) providerKind(source string) string {
	provider, ok := engine.downloader.provider(canonicalProviderSource(source))
	if !ok {
		return contentKindVideo
	}
	return provider.Descriptor().Kind
}

func (engine *nativeEngine) nativeDetail(ctx context.Context, drama LibraryDrama) (any, error) {
	source, sourceID, valid := SplitProviderDramaID(drama.ID)
	if !valid {
		return nil, errors.New("剧集信息无效，请刷新剧库")
	}
	p, ok := engine.downloader.provider(source)
	if !ok {
		return nil, errors.New("请选择有效站源")
	}
	raw, chapters, err := p.Detail(ctx, sourceID)
	if err != nil {
		return nil, err
	}
	kind := normalizeContentKind(raw.Kind)
	if kind == "" {
		kind = normalizeContentKind(drama.Kind)
	}
	if kind == "" {
		kind = fallbackContentKind(p.Descriptor().Kind)
	}
	if len(chapters) == 0 {
		switch kind {
		case contentKindComic:
			return nil, errors.New("该漫画暂时没有可阅读的章节")
		case contentKindNovel:
			return nil, errors.New("该小说暂时没有可阅读的章节")
		}
		return nil, errors.New("该剧暂时没有可播放的分集")
	}
	if raw.ID == drama.ID {
		drama = MergeNativeDrama(drama, NativeNormalize(raw))
	}
	drama.Source, drama.SourceID, drama.Episodes = source, sourceID, len(chapters)
	drama.Kind = kind
	if p.Descriptor().KeepDetailEpisodes {
		drama.Episodes = max(drama.Episodes, NativeNormalize(raw).Episodes)
	}
	warning := ""
	if err := engine.saveDetailMetadata(drama); err != nil {
		warning = err.Error()
	}
	return map[string]any{"drama": drama, "chapters": chapters, "warning": warning}, nil
}

func (engine *nativeEngine) nativeResolve(ctx context.Context, input resolveRequest) (nativePlan, error) {
	started := time.Now()
	source := SourceFromDramaID(input.Drama.ID)
	if _, _, valid := SplitProviderDramaID(input.Drama.ID); !valid {
		return nativePlan{}, errors.New("剧集信息无效")
	}
	if p, ok := engine.downloader.provider(source); ok {
		kind := normalizeContentKind(input.Drama.Kind)
		if kind == "" {
			kind = fallbackContentKind(p.Descriptor().Kind)
		}
		if kind != contentKindVideo {
			return nativePlan{}, errors.New("该内容不是视频，无法播放")
		}
	}
	if !input.Force && engine.downloads != nil {
		if plan, found, err := engine.downloads.localPlan(input.Drama.ID, input.Index); found || err != nil {
			if err == nil {
				plan = engine.attachLocalPlayback(ctx, plan, input.Drama.ID, input.Index)
			}
			status := "ok"
			if err != nil {
				status = "error"
			}
			recordPlaybackPerf(engine.downloader, source, perfMessage("resolve", started, fmt.Sprintf("strategy=local status=%s", status)))
			return plan, err
		}
	}
	task := Task{DramaID: input.Drama.ID, DramaTitle: input.Drama.Title, Chapter: input.Chapter, Index: input.Index}
	media, err := engine.downloader.resolveProviderMedia(ctx, task)
	if err != nil {
		recordPlaybackPerf(engine.downloader, source, perfMessage("resolve", started, "strategy=provider status=error"))
		return nativePlan{}, err
	}
	choice := nativePlaybackChoices(media, input.Quality)
	choice.source = srcOr(source, SourceFromDramaID(task.DramaID))
	choice.episode = videoEpisode(task)
	if p, ok := engine.downloader.provider(choice.source); ok {
		if danmaku, ok := providerAs[DanmakuProvider](p); ok {
			if series, video, valid := danmaku.DanmakuIDs(task); valid {
				choice.danmakuSource, choice.danmakuSeries, choice.danmakuVideo = p.Descriptor().ID, series, video
			}
		}
	}
	plan, err := engine.nativeOpenPlayback(ctx, choice)
	status := "ok"
	if err != nil {
		status = "error"
	}
	recordPlaybackPerf(engine.downloader, source, perfMessage("resolve", started, fmt.Sprintf("strategy=provider status=%s", status)))
	return plan, err
}

func srcOr(value, fallback string) string {
	if value != "" {
		return value
	}
	return fallback
}
