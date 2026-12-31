package core

import (
	"context"
	"encoding/json"
	"errors"
	"time"
)

type readMode int

const (
	readNone readMode = iota
	readAlways
	readWithSession
)

type actionSpec struct {
	timeout time.Duration
	read    readMode
	invoke  func(*nativeEngine, context.Context, actionEnvelope, json.RawMessage) (any, error)
}

var nativeActions = map[string]actionSpec{}

func registerAction[Request any, Response any](
	name string,
	timeout time.Duration,
	read readMode,
	handle func(*nativeEngine, context.Context, actionEnvelope, Request) (Response, error),
) {
	if _, exists := nativeActions[name]; exists {
		panic("重复注册应用操作: " + name)
	}
	nativeActions[name] = actionSpec{
		timeout: timeout,
		read:    read,
		invoke: func(engine *nativeEngine, ctx context.Context, envelope actionEnvelope, raw json.RawMessage) (any, error) {
			var request Request
			if len(raw) > 0 {
				if err := json.Unmarshal(raw, &request); err != nil {
					return nil, errors.New("请求格式无效")
				}
			}
			return handle(engine, ctx, envelope, request)
		},
	}
}

func init() {
	registerAction("initialize", 0, readNone, func(_ *nativeEngine, _ context.Context, _ actionEnvelope, request initializeRequest) (any, error) {
		return nativeInitialize(request)
	})
	registerAction("release", 0, readNone, func(engine *nativeEngine, _ context.Context, envelope actionEnvelope, _ emptyRequest) (bool, error) {
		engine.nativeReleasePlayback(envelope.Session)
		return true, nil
	})
	registerAction("cancelPlayback", 0, readNone, func(engine *nativeEngine, _ context.Context, envelope actionEnvelope, _ emptyRequest) (bool, error) {
		engine.nativeCancelPlayback(envelope.Sequence)
		return true, nil
	})
	registerAction("cancelRead", 0, readNone, func(engine *nativeEngine, _ context.Context, envelope actionEnvelope, _ emptyRequest) (bool, error) {
		engine.cancelRead(envelope.Session, envelope.Sequence)
		return true, nil
	})
	registerAction("updateSystemProxy", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, request systemProxyRequest) (map[string]bool, error) {
		changed, err := engine.updateSystemProxy(request.SystemProxy)
		return map[string]bool{"changed": changed}, err
	})
	registerAction("resetNetwork", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, request resetNetworkRequest) (bool, error) {
		engine.resetNetwork()
		reason := request.Reason
		if reason != "network_changed" && reason != "resumed" {
			reason = "manual"
		}
		engine.downloader.recordDiagnostic(diagnosticEvent{Event: "network.reset", Level: "info", Message: "reason=" + reason})
		return true, nil
	})
	registerAction("recordVideoDiagnostic", 0, readNone, dispatchDiagnostics)
	registerAction("recordDiagnostics", 0, readNone, dispatchDiagnostics)
	registerAction("clearDiagnostics", 0, readNone, dispatchDiagnostics)
	registerAction("setIncognito", 0, readNone, func(_ *nativeEngine, _ context.Context, _ actionEnvelope, _ emptyRequest) (bool, error) {
		return true, nil
	})
	registerAction("resourceSettings", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, _ emptyRequest) (nativeResourceSettings, error) {
		return engine.resourceSettings(), nil
	})
	registerAction("moduleSettings", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, request moduleSettingsRequest) (map[string]any, error) {
		return engine.moduleSettings(request.Source)
	})
	registerAction("saveModuleSettings", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, request saveModuleSettingsRequest) (map[string]any, error) {
		return engine.saveModuleSettings(request.Source, request.Values)
	})
	registerAction("saveResourceSettings", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, request saveResourceSettingsRequest) (nativeResourceSettings, error) {
		return engine.saveResourceSettings(request.Settings)
	})
	registerAction("controlDownloadBatch", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request controlDownloadBatchRequest) (nativeDownloadControlResult, error) {
		return engine.downloads.controlBatch(ctx, request.JobIDs, request.Command)
	})
	registerAction("preload", 15*time.Second, readAlways, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request resolveRequest) (nativePlan, error) {
		return engine.nativePreload(ctx, request)
	})
	registerAction("danmaku", 10*time.Second, readAlways, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request danmakuRequest) (DanmakuPage, error) {
		return engine.nativeDanmaku(ctx, request)
	})
	registerAction("recommendations", 0, readWithSession, func(engine *nativeEngine, ctx context.Context, envelope actionEnvelope, request recommendationsRequest) (nativeCatalogResult, error) {
		request.Source = actionSource(envelope, request.Source)
		return engine.nativeRecommendations(ctx, request)
	})
	registerAction("cachedRecommendations", 0, readNone, func(engine *nativeEngine, _ context.Context, envelope actionEnvelope, request cachedRecommendationsRequest) (nativeCatalogResult, error) {
		return engine.cachedRecommendations(actionSource(envelope, request.Source), request.Category)
	})
	registerAction("modules", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, _ emptyRequest) (map[string]any, error) {
		items, err := engine.modules()
		return map[string]any{"items": items}, err
	})
	registerAction("moduleIndex", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request moduleIndexRequest) (map[string]any, error) {
		if request.IndexURL != "" {
			return engine.moduleStore(ctx, request.IndexURL)
		}
		return engine.defaultModuleStore(ctx)
	})
	registerAction("moduleProbe", moduleProbeDeepBudget, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request moduleProbeRequest) (moduleProbeResult, error) {
		return engine.probeModule(ctx, request.Source, request.Deep)
	})
	registerAction("moduleRepository", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, _ emptyRequest) (map[string]any, error) {
		return engine.moduleRepositoryStatus(), nil
	})
	registerAction("switchModuleRepository", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request switchModuleRepositoryRequest) (map[string]any, error) {
		return engine.switchModuleRepository(ctx, request.URL)
	})
	registerAction("forgetModuleRepository", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, request urlRequest) (map[string]any, error) {
		return engine.forgetModuleRepository(request.URL)
	})
	registerAction("webVerifyStatus", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, _ emptyRequest) (map[string]any, error) {
		return engine.webVerifyStatus(), nil
	})
	registerAction("webVerifyRegister", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request webVerifyRegisterRequest) (map[string]any, error) {
		return engine.webVerifyRegister(ctx, request)
	})
	registerAction("webVerifyUserAgent", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, request sourceRequest) (map[string]any, error) {
		return engine.webVerifyUserAgent(request.Source), nil
	})
	registerAction("webVerifyClear", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, request sourceRequest) (map[string]any, error) {
		webVerify.clear(request.Source)
		return engine.webVerifyStatus(), nil
	})
	registerAction("prepareModule", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request prepareModuleRequest) (any, error) {
		if request.IndexURL != "" || request.Revision != "" {
			return engine.prepareModule(ctx, request.File, request.URL, request.Source, request.Bundled, request.IndexURL, request.Revision)
		}
		return engine.prepareModuleRequest(ctx, request.File, request.URL, request.Source, request.Bundled, request.Category)
	})
	registerAction("installModule", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, request tokenRequest) (map[string]any, error) {
		return engine.installModule(request.Token, request.AllowSourceChange)
	})
	registerAction("installModulePack", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, request tokenRequest) (map[string]any, error) {
		return engine.installModulePack(request.Token)
	})
	registerAction("uninstallModule", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, request sourceRequest) (map[string]any, error) {
		return engine.uninstallModule(request.Source)
	})
	registerAction("updateBundledModules", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, _ emptyRequest) (managedModuleUpdateResult, error) {
		return engine.updateBundledModules(ctx)
	})
	registerAction("sourceDevices", 0, readNone, func(engine *nativeEngine, ctx context.Context, envelope actionEnvelope, request sourceDevicesRequest) (any, error) {
		return engine.sourceDevices(ctx, actionSource(envelope, request.Source), request.Command == "register")
	})
	registerAction("sourceAccount", 0, readNone, func(engine *nativeEngine, ctx context.Context, envelope actionEnvelope, request sourceAccountRequest) (any, error) {
		return engine.sourceAccount(ctx, actionSource(envelope, request.Source), request.Command, request.Account)
	})
	registerAction("rankingBoards", 0, readNone, func(_ *nativeEngine, _ context.Context, _ actionEnvelope, _ emptyRequest) (map[string]any, error) {
		boards := []RankingBoard{}
		for _, board := range allRankingBoards() {
			if nativeSourceAvailable(board.Source) {
				boards = append(boards, board)
			}
		}
		return map[string]any{"items": boards}, nil
	})
	registerAction("rankings", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request rankingRequest) (any, error) {
		return engine.nativeRanking(ctx, request)
	})
	registerAction("suggestions", 0, readWithSession, func(engine *nativeEngine, ctx context.Context, envelope actionEnvelope, request suggestionsRequest) (map[string]any, error) {
		items, err := engine.suggestions(ctx, actionSource(envelope, request.Source), request.Query)
		return map[string]any{"items": items}, err
	})
	registerAction("liveCategories", 0, readNone, func(engine *nativeEngine, ctx context.Context, envelope actionEnvelope, request sourceRequest) (map[string]any, error) {
		items, err := engine.liveCategories(ctx, actionSource(envelope, request.Source))
		return map[string]any{"items": items}, err
	})
	registerAction("liveChannels", 0, readNone, func(engine *nativeEngine, ctx context.Context, envelope actionEnvelope, request liveChannelsRequest) (map[string]any, error) {
		items, err := engine.liveChannels(ctx, actionSource(envelope, request.Source), request.Category)
		return map[string]any{"items": items}, err
	})
	registerAction("liveNow", 0, readNone, func(engine *nativeEngine, ctx context.Context, envelope actionEnvelope, request liveNowRequest) (map[string]any, error) {
		windows, err := engine.liveNow(ctx, actionSource(envelope, request.Source), request.ChannelIDs)
		return map[string]any{"windows": windows}, err
	})
	registerAction("livePrograms", 0, readNone, func(engine *nativeEngine, ctx context.Context, envelope actionEnvelope, request liveProgramsRequest) (map[string]any, error) {
		programs, err := engine.livePrograms(ctx, actionSource(envelope, request.Source), request.ChannelIDs, request.From, request.To)
		return map[string]any{"programs": programs}, err
	})
	registerAction("downloadDirectory", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, _ emptyRequest) (map[string]string, error) {
		engine.downloads.mu.Lock()
		root := engine.downloads.root
		engine.downloads.mu.Unlock()
		return map[string]string{"directory": root}, nil
	})
	registerAction("storage", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, _ emptyRequest) (nativeStorageInfo, error) {
		return engine.storage()
	})
	registerAction("installId", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, _ emptyRequest) (map[string]string, error) {
		id, err := engine.installID()
		return map[string]string{"id": id}, err
	})
	registerAction("cache", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, _ emptyRequest) (map[string]int64, error) {
		return map[string]int64{"bytes": engine.cacheBytes()}, nil
	})
	registerAction("clearCache", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, _ emptyRequest) (bool, error) {
		return true, engine.clearCache()
	})
	registerAction("deleteAllData", 10*time.Minute, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, _ emptyRequest) (map[string]any, error) {
		leftover, err := engine.deleteAllData()
		return map[string]any{"leftover": leftover}, err
	})
	registerAction("moveDownloads", 10*time.Minute, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request moveDownloadsRequest) (map[string]string, error) {
		leftover, reason, err := engine.moveDownloads(ctx, request.Directory)
		return map[string]string{"leftover": leftover, "leftoverReason": reason}, err
	})
	registerAction("workLease", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, request workLeaseRequest) (map[string]int, error) {
		count, err := engine.workLease(request.JobID, request.Command)
		return map[string]int{"count": count}, err
	})
	registerAction("downloads", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, request downloadsRequest) (any, error) {
		return engine.downloads.snapshotSince(request.Since)
	})
	registerAction("enqueueDownloads", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request enqueueDownloadsRequest) (map[string]int, error) {
		added, err := engine.downloads.enqueueContext(ctx, request)
		return map[string]int{"added": added}, err
	})
	registerAction("controlDownloads", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, request controlDownloadsRequest) (bool, error) {
		return true, engine.downloads.control(request.JobID, request.Command)
	})
	registerAction("beginConversion", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, request jobRequest) (any, error) {
		return engine.downloads.beginConversion(request.JobID)
	})
	registerAction("finishConversion", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, request finishConversionRequest) (bool, error) {
		return true, engine.downloads.finishConversion(request.JobID, request.Command, request.DurationMS)
	})
	registerAction("cacheDownloadDanmaku", 2*time.Minute, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request cacheDownloadDanmakuRequest) (any, error) {
		return engine.cacheDownloadDanmaku(ctx, request.JobID, request.DurationMS)
	})
	registerAction("localPlayback", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request localPlaybackRequest) (nativePlan, error) {
		plan, _, err := engine.downloads.localPlan(request.Drama.ID, request.Index)
		if err == nil {
			plan = engine.attachLocalPlayback(ctx, plan, request.Drama.ID, request.Index)
		}
		return plan, err
	})
	registerAction("catalog", 0, readWithSession, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request catalogRequest) (nativeCatalogResult, error) {
		return engine.nativeCatalog(ctx, request)
	})
	registerAction("cached", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, request cachedRequest) (any, error) {
		if !ValidNativeCategory(canonicalProviderSource(request.Source), request.Category) {
			return nil, errors.New("内容分类无效")
		}
		return engine.nativeCached(nativeCatalogKey(request.Source, request.Category), request.AllCategories && request.Category == ""), nil
	})
	registerAction("categories", 0, readWithSession, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request categoriesRequest) (map[string]any, error) {
		items, err := engine.nativeCategories(ctx, request.Source, request.Force)
		return map[string]any{"items": items}, err
	})
	registerAction("cover", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request dramaForceRequest) (any, error) {
		return engine.loadCover(ctx, request.Drama, request.Force)
	})
	registerAction("prepareCover", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request dramaRequest) (any, error) {
		return engine.prepareCover(ctx, request.Drama)
	})
	registerAction("detail", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request dramaRequest) (any, error) {
		return engine.nativeDetail(ctx, request.Drama)
	})
	registerAction("comicPages", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request readingContentRequest) (ComicPages, error) {
		return engine.readingComicPages(ctx, request)
	})
	registerAction("comicImage", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request comicImageRequest) (map[string]any, error) {
		return engine.readingComicImage(ctx, request)
	})
	registerAction("novelText", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request readingContentRequest) (NovelChapter, error) {
		return engine.readingNovelText(ctx, request)
	})
	registerAction("libraryKinds", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, request sourceRequest) (map[string]any, error) {
		return engine.readingLibraryKinds(request.Source)
	})
	registerAction("libraryItems", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request libraryItemsRequest) (map[string]any, error) {
		return engine.readingLibraryItems(ctx, request)
	})
	registerAction("libraryWrite", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request libraryWriteRequest) (map[string]any, error) {
		return engine.readingLibraryWrite(ctx, request)
	})
	registerAction("seasons", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request dramaRequest) (any, error) {
		return engine.nativeSeasons(ctx, request.Drama)
	})
	registerAction("metadata", 0, readWithSession, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request dramaRequest) (any, error) {
		return engine.nativeMetadata(ctx, request.Drama)
	})
	registerAction("followCheck", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request dramaForceRequest) (any, error) {
		return engine.nativeFollowCheck(ctx, request.Drama, request.Force)
	})
	registerAction("followSeasons", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request dramaForceRequest) (any, error) {
		return engine.nativeFollowSeasons(ctx, request.Drama, request.Force)
	})
	registerAction("resolve", 0, readNone, func(engine *nativeEngine, ctx context.Context, envelope actionEnvelope, request resolveRequest) (nativePlan, error) {
		playback, finish, err := engine.nativeBeginPlayback(ctx, envelope.Sequence)
		if err != nil {
			return nativePlan{}, err
		}
		defer finish()
		return engine.nativeResolve(playback, request)
	})
	registerAction("fallback", 0, readNone, func(engine *nativeEngine, ctx context.Context, envelope actionEnvelope, _ emptyRequest) (nativePlan, error) {
		playback, finish, err := engine.nativeBeginPlayback(ctx, envelope.Sequence)
		if err != nil {
			return nativePlan{}, err
		}
		defer finish()
		return engine.nativeNextPlayback(playback, envelope.Session)
	})
	registerAction("cast", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request castRequest) (any, error) {
		return engine.nativeCast(ctx, request)
	})
	registerAction("checkUpdate", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request versionRequest) (any, error) {
		return engine.checkUpdate(ctx, request.Version, request.Prerelease)
	})
	registerAction("resolveUpdateDownload", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request urlRequest) (map[string]string, error) {
		resolved, err := engine.resolveUpdateDownload(ctx, request.URL)
		if err != nil {
			return nil, err
		}
		return map[string]string{"url": resolved}, nil
	})
	registerAction("reportUsage", 0, readNone, func(engine *nativeEngine, ctx context.Context, _ actionEnvelope, request versionRequest) (bool, error) {
		return true, engine.reportUsage(ctx, request.Version)
	})
	registerAction("downloadUpdate", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, request updateDownloadRequest) (any, error) {
		return engine.startUpdateDownload(request)
	})
	registerAction("updateDownloadStatus", 0, readNone, func(engine *nativeEngine, _ context.Context, _ actionEnvelope, _ emptyRequest) (any, error) {
		return engine.updateDownloadSnapshot(), nil
	})
}
