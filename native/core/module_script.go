package core

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"maps"
	"net/http"
	"net/url"
	"reflect"
	"strings"
	"sync"
	"time"

	"github.com/dop251/goja"
)

const (
	moduleInstanceLimit = 4
	moduleCallTimeout   = 60 * time.Second
	moduleQuickTimeout  = 5 * time.Second
	moduleRedirectLimit = 512
)

var moduleInvoker = goja.MustCompile("module-invoker", `(function(exports) {
	return function(name, encoded) {
		var target = exports[name];
		if (typeof target !== "function") throw new Error("模块未导出函数 " + name);
		var result = target.apply(exports, JSON.parse(encoded));
		if (result instanceof Promise) throw new Error("模块函数 " + name + " 不能是异步函数");
		return JSON.stringify(result === undefined ? null : result);
	};
})`, true)

type jsProvider struct {
	module    *jsModule
	host      Host
	exclusive chan struct{}
	slots     chan struct{}
	idle      chan *jsInstance
	warmMu    sync.Mutex
	warmed    bool
	cacheMu   sync.Mutex
	cache     map[string]moduleCacheEntry
}

type moduleWarmHost interface {
	moduleWarmAllowed(source string) bool
}

func (d *Downloader) moduleWarmAllowed(source string) bool {
	return d != nil && d.incognitoMode() != "all" && !d.isIncognito(source)
}

type jsInstance struct {
	vm        *goja.Runtime
	invoke    goja.Callable
	ctx       context.Context
	exclusive bool
}

type jsFetchRequest struct {
	Method          string            `json:"method"`
	URL             string            `json:"url"`
	Headers         map[string]string `json:"headers"`
	Body            goja.Value        `json:"body"`
	Binary          bool              `json:"binary"`
	TimeoutMS       int64             `json:"timeoutMs"`
	Limit           int64             `json:"limit"`
	FollowRedirects bool              `json:"followRedirects"`
	NoRedirect      bool              `json:"noRedirect"`
	AnyStatus       bool              `json:"anyStatus"`
	AcceptStatus    []int             `json:"acceptStatus"`
	Ticket          uint64            `json:"ticket"`
	Background      bool              `json:"background"`
	Direct          bool              `json:"direct"`
}

type jsFetchResponse struct {
	Status    int                 `json:"status"`
	Headers   map[string][]string `json:"headers"`
	Body      any                 `json:"body"`
	URL       string              `json:"url"`
	Blocked   bool                `json:"blocked"`
	Oversized bool                `json:"oversized"`
}

type jsDramaPage struct {
	Items   []Drama `json:"items"`
	HasMore bool    `json:"hasMore"`
	Warning string  `json:"warning"`
}

type jsDetail struct {
	Drama    Drama     `json:"drama"`
	Chapters []Chapter `json:"chapters"`
}

type jsTextRequest struct {
	URL       string   `json:"url"`
	Referer   string   `json:"referer"`
	UserAgent string   `json:"userAgent"`
	Cookie    string   `json:"cookie"`
	NoCache   bool     `json:"noCache"`
	Body      string   `json:"body"`
	Mirrors   []string `json:"mirrors"`
}

type jsTextResponse struct {
	Body string `json:"body"`
	URL  string `json:"url"`
}

type jsPlaylistRequest struct {
	MediaTransform MediaTransform `json:"mediaTransform"`
	URL            string         `json:"url"`
	Referer        string         `json:"referer"`
	Credentials    *jsCredentials `json:"credentials"`
}

type jsPlaylist struct {
	Playlist   string `json:"playlist"`
	URL        string `json:"url"`
	DurationMS int64  `json:"durationMs"`
}

type jsURL struct {
	Scheme   string `json:"scheme"`
	Host     string `json:"host"`
	Hostname string `json:"hostname"`
	Port     string `json:"port"`
	Path     string `json:"path"`
	Query    string `json:"query"`
	Fragment string `json:"fragment"`
	UserInfo bool   `json:"userInfo"`
	Href     string `json:"href"`
}

type jsCredentials struct {
	Cookie    string `json:"cookie"`
	Origin    string `json:"origin"`
	Referer   string `json:"referer"`
	UserAgent string `json:"userAgent"`
	ExpiresMS int64  `json:"expiresMs"`

	OmitFetchMetadata bool `json:"omitFetchMetadata"`
}

type jsMedia struct {
	MediaTransform MediaTransform `json:"mediaTransform"`
	Credentials    *jsCredentials `json:"credentials"`
	URL            string         `json:"url"`
	Referer        string         `json:"referer"`
	Playlist       string         `json:"playlist"`
	HLSKey         []byte         `json:"hlsKey"`
	CENCKey        []byte         `json:"cencKey"`
	Quality        int            `json:"quality"`
	DurationMS     int64          `json:"durationMs"`
	Variants       []jsMedia      `json:"variants"`
}

func (media jsMedia) providerMedia() ProviderMedia {
	converted := ProviderMedia{MediaTransform: media.MediaTransform, URL: media.URL, Referer: media.Referer, Playlist: media.Playlist, Quality: media.Quality,
		HLSKey: media.HLSKey, CENCKey: media.CENCKey, Duration: time.Duration(media.DurationMS) * time.Millisecond}
	if credentials := media.Credentials; credentials != nil {
		converted.Credentials = &MediaCredentials{Cookie: credentials.Cookie, Origin: credentials.Origin,
			Referer: credentials.Referer, UserAgent: credentials.UserAgent, OmitFetchMetadata: credentials.OmitFetchMetadata}
		if credentials.ExpiresMS > 0 {
			converted.Credentials.Expires = time.UnixMilli(credentials.ExpiresMS)
		}
	}
	for _, variant := range media.Variants {
		converted.Variants = append(converted.Variants, variant.providerMedia())
	}
	return converted
}

func moduleMedia(media ProviderMedia) jsMedia {
	converted := jsMedia{MediaTransform: media.MediaTransform, URL: media.URL, Referer: media.Referer, Playlist: media.Playlist, Quality: media.Quality,
		HLSKey: media.HLSKey, CENCKey: media.CENCKey, DurationMS: media.Duration.Milliseconds()}
	if credentials := media.Credentials; credentials != nil {
		converted.Credentials = &jsCredentials{Cookie: credentials.Cookie, Origin: credentials.Origin,
			Referer: credentials.Referer, UserAgent: credentials.UserAgent, OmitFetchMetadata: credentials.OmitFetchMetadata}
		if !credentials.Expires.IsZero() {
			converted.Credentials.ExpiresMS = credentials.Expires.UnixMilli()
		}
	}
	for _, variant := range media.Variants {
		converted.Variants = append(converted.Variants, moduleMedia(variant))
	}
	return converted
}

func (module *jsModule) provider(host Host) Provider {
	limit := moduleInstanceLimit
	if module.capabilities[reflect.TypeFor[CatalogStateful]()] {
		limit = 1
	}
	p := &jsProvider{module: module, host: host, exclusive: make(chan struct{}, 1), cache: map[string]moduleCacheEntry{},
		slots: make(chan struct{}, limit), idle: make(chan *jsInstance, limit)}
	module.active.Store(p)
	return p
}

func (module *jsModule) validCategory(category string) bool {
	p := module.active.Load()
	if p == nil {
		return false
	}
	ctx, cancel := context.WithTimeout(context.Background(), moduleQuickTimeout)
	defer cancel()
	var valid bool
	return p.call(ctx, "validCategory", &valid, category) == nil && valid
}

func (p *jsProvider) Descriptor() SourceDescriptor { return p.module.descriptor() }

func (p *jsProvider) normalizeDrama(drama *Drama) {
	if drama == nil {
		return
	}
	drama.Kind = contentKindForDrama(*drama, p.module.descriptor().Kind)
}

func (p *jsProvider) ProvidesCapability(capability reflect.Type) bool {
	return p.module.capabilities[capability]
}

func (p *jsProvider) Categories(ctx context.Context, force bool) ([]Category, error) {
	var raw json.RawMessage
	if err := p.call(ctx, "categories", &raw, force); err != nil {
		return nil, err
	}
	var categories []Category
	if json.Unmarshal(raw, &categories) == nil {
		return categories, nil
	}
	var partial struct {
		Items      []Category `json:"items"`
		Incomplete bool       `json:"incomplete"`
	}
	if err := json.Unmarshal(raw, &partial); err != nil {
		return nil, err
	}
	if partial.Incomplete {
		return partial.Items, ErrCategoriesIncomplete
	}
	return partial.Items, nil
}

func (p *jsProvider) CatalogPage(ctx context.Context, page int, category string) ([]Drama, bool, error) {
	var result jsDramaPage
	if err := p.call(ctx, "catalogPage", &result, page, category); err != nil {
		return nil, false, err
	}
	for i := range result.Items {
		p.normalizeDrama(&result.Items[i])
	}
	if result.Warning != "" {
		return result.Items, result.HasMore, errors.New(result.Warning)
	}
	return result.Items, result.HasMore, nil
}

func (p *jsProvider) Search(ctx context.Context, page int, query string) ([]Drama, bool, error) {
	items, more, _, err := p.SearchInCategory(ctx, page, query, "")
	return items, more, err
}

func (p *jsProvider) SearchWithWarning(ctx context.Context, page int, query string) ([]Drama, bool, string, error) {
	return p.SearchInCategory(ctx, page, query, "")
}

func (p *jsProvider) SearchInCategory(ctx context.Context, page int, query, category string) ([]Drama, bool, string, error) {
	var result jsDramaPage
	var err error
	if category == "" {
		err = p.call(ctx, "search", &result, page, query)
	} else {
		err = p.call(ctx, "search", &result, page, query, category)
	}
	for i := range result.Items {
		p.normalizeDrama(&result.Items[i])
	}
	return result.Items, result.HasMore, result.Warning, err
}

func (p *jsProvider) Detail(ctx context.Context, sourceID string) (Drama, []Chapter, error) {
	var result jsDetail
	err := p.call(ctx, "detail", &result, sourceID)
	p.normalizeDrama(&result.Drama)
	return result.Drama, result.Chapters, err
}

func (p *jsProvider) Account(ctx context.Context, command string, payload json.RawMessage) (any, error) {
	var result any
	return result, p.call(ctx, "account", &result, command, payload)
}

func (p *jsProvider) ResolveMedia(ctx context.Context, task Task) (ProviderMedia, error) {
	var media jsMedia
	if err := p.call(ctx, "resolveMedia", &media, task); err != nil {
		return ProviderMedia{}, err
	}
	result := media.providerMedia()
	if err := result.validateTransforms(); err != nil {
		return ProviderMedia{}, err
	}
	return result, nil
}

func (p *jsProvider) call(ctx context.Context, function string, result any, arguments ...any) (retErr error) {
	started := time.Now()
	ctx, cancel := context.WithTimeout(p.module.requestContext(ctx), moduleCallTimeout)
	defer cancel()
	encoded, err := json.Marshal(arguments)
	if err != nil {
		return err
	}
	instance, err := p.acquire(ctx)
	acquired := time.Now()
	stats := &moduleCallStats{}
	defer func() {
		if retErr == nil {
			p.warm()
		}
	}()
	defer func() {
		if downloader, ok := p.host.(*Downloader); ok {
			status := "ok"
			if retErr != nil {
				status = "error"
			}
			recordPlaybackPerf(downloader, p.module.manifest.ID, fmt.Sprintf("phase=module function=%s acquire_ms=%d invoke_ms=%d fetch_count=%d fetch_ms=%d status=%s", function, acquired.Sub(started).Milliseconds(), time.Since(acquired).Milliseconds(), stats.fetchCount, stats.fetchNanos/1e6, status))
		}
	}()
	if err != nil {
		return err
	}
	defer func() { p.idle <- instance }()
	instance.ctx = context.WithValue(ctx, moduleCallStatsKey{}, stats)
	interrupted := make(chan struct{})
	stop := context.AfterFunc(ctx, func() {
		instance.vm.Interrupt(ctx.Err())
		close(interrupted)
	})
	value, err := instance.invoke(goja.Undefined(), instance.vm.ToValue(function), instance.vm.ToValue(string(encoded)))
	if !stop() {
		<-interrupted
		instance.vm.ClearInterrupt()
	}
	if err != nil {
		return moduleError(ctx, err)
	}
	return json.Unmarshal([]byte(value.String()), result)
}

func moduleError(ctx context.Context, err error) error {
	var interrupted *goja.InterruptedError
	if errors.As(err, &interrupted) && ctx.Err() != nil {
		return ctx.Err()
	}
	var exception *goja.Exception
	if !errors.As(err, &exception) {
		return err
	}
	if cause := exception.Unwrap(); cause != nil {
		return cause
	}
	if thrown, ok := exception.Value().(*goja.Object); ok {
		if message := thrown.Get("message"); message != nil && !goja.IsUndefined(message) {
			if unsupported := thrown.Get("notImplemented"); unsupported != nil && unsupported.ToBoolean() {
				return fmt.Errorf("%w：%s", ErrLibraryWriteUnsupported, message.String())
			}
			if login := thrown.Get("loginRequired"); login != nil && login.ToBoolean() {
				return SourceLoginError(message.String())
			}
			if unavailable := thrown.Get("sourceUnavailable"); unavailable != nil && unavailable.ToBoolean() {
				return SourceUnavailableError(message.String())
			}
			return errors.New(message.String())
		}
	}
	return errors.New(exception.Value().String())
}

func (p *jsProvider) acquire(ctx context.Context) (*jsInstance, error) {
	select {
	case instance := <-p.idle:
		return instance, nil
	default:
	}
	select {
	case instance := <-p.idle:
		return instance, nil
	case p.slots <- struct{}{}:
		instance, err := p.newInstance(ctx)
		if err != nil {
			<-p.slots
		}
		return instance, err
	case <-ctx.Done():
		return nil, ctx.Err()
	}
}

func (p *jsProvider) newInstance(ctx context.Context) (*jsInstance, error) {
	program, err := p.module.compiledProgram()
	if err != nil {
		return nil, err
	}
	vm := goja.New()
	vm.SetFieldNameMapper(goja.TagFieldNameMapper("json", true))
	instance := &jsInstance{vm: vm, ctx: p.module.requestContext(ctx)}
	stop := context.AfterFunc(ctx, func() { vm.Interrupt(ctx.Err()) })
	defer stop()
	module, exports := vm.NewObject(), vm.NewObject()
	if err := module.Set("exports", exports); err != nil {
		return nil, err
	}
	wrapper, err := vm.RunProgram(program)
	if err != nil {
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		return nil, moduleError(instance.ctx, err)
	}
	load, _ := goja.AssertFunction(wrapper)
	if _, err := load(goja.Undefined(), module, exports, p.hostObject(instance)); err != nil {
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		return nil, moduleError(instance.ctx, err)
	}
	invoker, err := vm.RunProgram(moduleInvoker)
	if err != nil {
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		return nil, err
	}
	bind, _ := goja.AssertFunction(invoker)
	bound, err := bind(goja.Undefined(), module.Get("exports"))
	if err != nil {
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		return nil, moduleError(instance.ctx, err)
	}
	instance.invoke, _ = goja.AssertFunction(bound)
	return instance, nil
}

func (p *jsProvider) warmable() bool {
	if p == nil || p.module == nil || p.module.active.Load() != p {
		return false
	}
	host, ok := p.host.(moduleWarmHost)
	return ok && host.moduleWarmAllowed(p.module.manifest.ID)
}

func (p *jsProvider) warm() {
	p.warmMu.Lock()
	if p.warmed || !p.warmable() {
		p.warmMu.Unlock()
		return
	}
	p.warmed = true
	p.warmMu.Unlock()
	go func() {
		select {
		case p.slots <- struct{}{}:
		default:
			return
		}
		ctx, cancel := context.WithTimeout(context.Background(), moduleCallTimeout)
		defer cancel()
		instance, err := p.newInstance(ctx)
		if err != nil {
			<-p.slots
			return
		}
		if !p.warmable() {
			<-p.slots
			return
		}
		select {
		case p.idle <- instance:
		default:
			<-p.slots
		}
	}()
}

func (p *jsProvider) hostObject(instance *jsInstance) *goja.Object {
	id := p.module.manifest.ID
	statePrefix := moduleStatePrefix + id + "-"
	if p.module.origin.StateID != "" {
		statePrefix = "modstate-" + p.module.origin.StateID + "-"
	}
	host := instance.vm.NewObject()
	members := map[string]any{
		"source":    id,
		"settings":  func() map[string]any { return moduleSettingsValues(p.module.manifest.Settings.Defaults, id) },
		"dramaId":   func(sourceID string) string { return ProviderDramaID(id, sourceID) },
		"chapterId": func(sourceID, key string) string { return ProviderChapterID(id, sourceID, key) },
		"fetch": func(request jsFetchRequest) jsFetchResponse {
			var body []byte
			if request.Body != nil && !goja.IsUndefined(request.Body) && !goja.IsNull(request.Body) {
				body = instance.bytesOf(request.Body)
			}
			response, err := p.fetch(instance.ctx, request, body)
			result := jsFetchResponse{Status: response.Status, URL: response.URL, Blocked: response.Blocked, Oversized: response.Oversized}
			if !request.Binary || err != nil {
				result.Body = string(response.Body)
			}
			if err != nil {
				instance.failResponse(err, result)
			}
			result.Headers = response.Header
			if request.Binary {
				result.Body = instance.bytesValue(response.Body)
			}
			return result
		},
		"fetchText": func(request jsTextRequest) jsTextResponse {
			response, err := p.fetchText(instance.ctx, request)
			if err != nil {
				instance.fail(err, false)
			}
			return response
		},
		"parseUrl":      parseModuleURL,
		"preferredSite": func() string { return p.host.PreferredSite(p.module.stateKey()) },
		"resolveRedirects": func(urls goja.Value) goja.Value {
			var list []string
			if err := instance.decode(urls, &list); err != nil {
				instance.fail(err, false)
			}
			if len(list) > moduleRedirectLimit {
				instance.fail(fmt.Errorf("重定向解析数量超过上限 %d", moduleRedirectLimit), false)
			}
			dynamicFlags := make([]bool, len(list))
			for index, raw := range list {
				dynamic, err := p.allowedAddress(raw)
				if err != nil {
					instance.fail(err, false)
				}
				dynamicFlags[index] = dynamic
			}
			resolved := make([]string, len(list))
			copy(resolved, list)
			if len(list) == 0 {
				return instance.vm.ToValue(resolved)
			}
			var wait sync.WaitGroup
			limit := make(chan struct{}, 8)
			for index := range list {
				select {
				case limit <- struct{}{}:
				case <-instance.ctx.Done():
					wait.Wait()
					instance.fail(instance.ctx.Err(), false)
				}
				wait.Add(1)
				go func(index int) {
					defer wait.Done()
					defer func() { <-limit }()
					reqCtx := instance.ctx
					if dynamicFlags[index] {
						reqCtx = withPublicNetworkOnly(reqCtx)
					}
					if final, err := p.host.ResolveRedirect(reqCtx, list[index]); err == nil && final != "" {
						resolved[index] = final
						if p.isDiscoverySource(list[index]) {
							p.recordDiscoveredURL(list[index], final)
						}
					}
				}(index)
			}
			wait.Wait()
			return instance.vm.ToValue(resolved)
		},
		"fetchPlaylist": func(request jsPlaylistRequest) (jsPlaylist, error) {
			return p.fetchPlaylist(instance.ctx, request)
		},
		"exclusive": func(call goja.FunctionCall) goja.Value {
			critical, ok := goja.AssertFunction(call.Argument(0))
			if !ok {
				panic(instance.vm.NewTypeError("exclusive 需要一个函数"))
			}
			if instance.exclusive {
				panic(instance.vm.NewTypeError("exclusive 不可重入"))
			}
			select {
			case p.exclusive <- struct{}{}:
			case <-instance.ctx.Done():
				panic(instance.vm.NewGoError(instance.ctx.Err()))
			}
			instance.exclusive = true
			defer func() {
				instance.exclusive = false
				<-p.exclusive
			}()
			value, err := critical(goja.Undefined())
			if err != nil {
				panic(err)
			}
			return value
		},
		"prepareWebMedia": func(media jsMedia, sourceName string) (jsMedia, error) {
			ctx := mediaSourceContext(instance.ctx, p.module.manifest.ID)
			prepared, err := p.host.PrepareWebMedia(ctx, media.providerMedia(), sourceName)
			return moduleMedia(prepared), err
		},
		"loadState": func(name string) (string, error) {
			data, err := p.host.LoadState(statePrefix + name)
			return string(data), err
		},
		"saveState": func(name, value string) error {
			return p.host.SaveState(statePrefix+name, []byte(value))
		},
		"log": func(message string) {
			if downloader, ok := p.host.(*Downloader); ok {
				downloader.recordDiagnostic(diagnosticEvent{Time: time.Now(), Level: "info", Event: "module", Source: id, Message: message})
			}
		},
	}
	maps.Copy(members, p.hostUtilities(instance))
	if p.module.manifest.API >= 2 {
		members["setDynamicHosts"] = func(value goja.Value) goja.Value {
			var hosts []string
			if err := instance.decode(value, &hosts); err != nil {
				instance.fail(err, false)
			}
			updated, err := p.setDynamicHosts(hosts)
			if err != nil {
				instance.fail(err, false)
			}
			if updated == nil {
				updated = []string{}
			}
			return instance.vm.ToValue(updated)
		}
		members["dynamicHosts"] = func() goja.Value {
			hosts := p.module.dynamicHostsSnapshot()
			if hosts == nil {
				hosts = []string{}
			}
			return instance.vm.ToValue(hosts)
		}
		members["discoveredHosts"] = func() goja.Value {
			hosts := p.module.discoveredHostsSnapshot()
			if hosts == nil {
				hosts = []string{}
			}
			return instance.vm.ToValue(hosts)
		}
	}
	for name, member := range members {
		_ = host.Set(name, member)
	}
	return host
}

func (instance *jsInstance) fail(err error, oversized bool) {
	instance.failResponse(err, jsFetchResponse{Oversized: oversized})
}

func (instance *jsInstance) failResponse(err error, response jsFetchResponse) {
	failure := instance.vm.NewGoError(err)
	var backoff *RequestBackoff
	_ = failure.Set("backoff", errors.As(err, &backoff))
	_ = failure.Set("oversized", response.Oversized)
	_ = failure.Set("status", response.Status)
	_ = failure.Set("body", response.Body)
	_ = failure.Set("blocked", response.Blocked)
	panic(failure)
}

func moduleBody(body string) []byte {
	if body == "" {
		return nil
	}
	return []byte(body)
}

func parseModuleURL(raw string) (jsURL, error) {
	address, err := url.Parse(raw)
	if err != nil {
		return jsURL{}, errors.New("地址无效")
	}
	return jsURL{Scheme: address.Scheme, Host: address.Host, Hostname: address.Hostname(), Port: address.Port(),
		Path: address.Path, Query: address.RawQuery, Fragment: address.Fragment, UserInfo: address.User != nil, Href: address.String()}, nil
}

func (p *jsProvider) allowedAddress(raw string) (bool, error) {
	address, err := url.Parse(raw)
	if err != nil || address.Scheme != "https" && address.Scheme != "http" || address.Hostname() == "" {
		return false, errors.New("请求地址无效")
	}
	if allowed, dynamic := p.module.allowsURL(address); allowed {
		return dynamic, nil
	}
	if p.module.allowsDynamicHost(address.Hostname()) {
		if address.User != nil {
			return false, errors.New("动态域名请求不能包含认证信息")
		}
		if p.module.manifest.DynamicHosts.httpsOnly() && !strings.EqualFold(address.Scheme, "https") {
			return false, fmt.Errorf("动态域名 %s 仅允许 HTTPS 访问", address.Hostname())
		}
		if !isStandardPort(strings.ToLower(address.Scheme), address.Port()) {
			return false, fmt.Errorf("动态域名 %s 不支持非标准端口", address.Hostname())
		}
	}
	return false, fmt.Errorf("模块清单未声明访问 %s", address.Hostname())
}

func (p *jsProvider) isDiscoverySource(rawURL string) bool {
	cfg := p.module.manifest.DynamicHosts
	return cfg != nil && cfg.Mode == dynamicHostModeDiscovered && sourceMatchesURL(cfg.Sources, rawURL)
}

func (p *jsProvider) recordDiscoveredURL(baseURL, rawRef string) {
	cfg := p.module.manifest.DynamicHosts
	if cfg == nil || cfg.Mode != dynamicHostModeDiscovered {
		return
	}
	if host := extractDiscoveredHostFromURL(baseURL, rawRef, cfg.httpsOnly()); host != "" {
		p.module.recordDiscoveredHosts(host)
	}
}

func (p *jsProvider) recordDiscoveredResponse(requestURL string, response HTTPResponse, binary bool) {
	cfg := p.module.manifest.DynamicHosts
	if cfg == nil || cfg.Mode != dynamicHostModeDiscovered {
		return
	}
	base := response.URL
	if base == "" {
		base = requestURL
	}
	headers := http.Header(response.Header)
	for _, location := range headers.Values("Location") {
		p.recordDiscoveredURL(base, location)
	}
	p.recordDiscoveredURL("", response.URL)
	if !binary && len(response.Body) > 0 {
		p.module.recordDiscoveredHosts(extractDiscoveredHosts(response.Body, headers.Get("Content-Type"), cfg.httpsOnly())...)
	}
}

func (p *jsProvider) setDynamicHosts(rawHosts []string) ([]string, error) {
	var persist func([]string) error
	downloader, hasDownloader := p.host.(*Downloader)
	if hasDownloader {
		persist = func(hosts []string) error {
			return downloader.saveModuleDynamicHosts(p.module, hosts)
		}
	}
	updated, err := p.module.setDynamicHosts(rawHosts, persist)
	if err != nil {
		return nil, err
	}
	if hasDownloader {
		if preferred := downloader.PreferredSite(p.module.stateKey()); preferred != "" {
			if _, allowedErr := p.allowedAddress(preferred); allowedErr != nil {
				downloader.RememberSite(p.module.stateKey(), "")
			}
		}
	}
	return updated, nil
}

func (p *jsProvider) redirectValidator() func(*http.Request, []*http.Request) error {
	return func(next *http.Request, via []*http.Request) error {
		if next == nil || next.URL == nil {
			return errors.New("重定向目标地址无效")
		}
		startURL := ""
		if len(via) > 0 && via[0].URL != nil {
			startURL = via[0].URL.String()
		}
		if p.isDiscoverySource(startURL) {
			if len(via) >= dynamicRedirectHopLimit {
				return errors.New("导航源重定向次数过多")
			}
			cfg := p.module.manifest.DynamicHosts
			if allowed, dynamic := p.module.allowsURL(next.URL); allowed {
				p.recordDiscoveredURL("", next.URL.String())
				if dynamic {
					*next = *next.WithContext(withPublicNetworkOnly(next.Context()))
				}
				return nil
			}
			host := extractDiscoveredHostFromURL("", next.URL.String(), cfg.httpsOnly())
			if host == "" {
				return fmt.Errorf("导航源重定向目标不允许：%s", next.URL.Hostname())
			}
			p.module.recordDiscoveredHosts(host)
			*next = *next.WithContext(withPublicNetworkOnly(next.Context()))
			return nil
		}
		dynamic, err := p.allowedAddress(next.URL.String())
		if err != nil {
			return err
		}
		if dynamic {
			*next = *next.WithContext(withPublicNetworkOnly(next.Context()))
		}
		return nil
	}
}
