abstract final class BridgeAction {
  static const String beginConversion = 'beginConversion';
  static const String cache = 'cache';
  static const String cacheDownloadDanmaku = 'cacheDownloadDanmaku';
  static const String cached = 'cached';
  static const String cachedRecommendations = 'cachedRecommendations';
  static const String cancelPlayback = 'cancelPlayback';
  static const String cancelRead = 'cancelRead';
  static const String cast = 'cast';
  static const String catalog = 'catalog';
  static const String categories = 'categories';
  static const String checkUpdate = 'checkUpdate';
  static const String clearCache = 'clearCache';
  static const String clearDiagnostics = 'clearDiagnostics';
  static const String comicImage = 'comicImage';
  static const String comicPages = 'comicPages';
  static const String controlDownloadBatch = 'controlDownloadBatch';
  static const String controlDownloads = 'controlDownloads';
  static const String cover = 'cover';
  static const String danmaku = 'danmaku';
  static const String deleteAllData = 'deleteAllData';
  static const String detail = 'detail';
  static const String downloadDirectory = 'downloadDirectory';
  static const String downloadUpdate = 'downloadUpdate';
  static const String downloads = 'downloads';
  static const String enqueueDownloads = 'enqueueDownloads';
  static const String fallback = 'fallback';
  static const String finishConversion = 'finishConversion';
  static const String followCheck = 'followCheck';
  static const String followSeasons = 'followSeasons';
  static const String forgetModuleRepository = 'forgetModuleRepository';
  static const String initialize = 'initialize';
  static const String installId = 'installId';
  static const String installModule = 'installModule';
  static const String installModulePack = 'installModulePack';
  static const String libraryItems = 'libraryItems';
  static const String libraryKinds = 'libraryKinds';
  static const String libraryWrite = 'libraryWrite';
  static const String liveCategories = 'liveCategories';
  static const String liveChannels = 'liveChannels';
  static const String liveNow = 'liveNow';
  static const String livePrograms = 'livePrograms';
  static const String localPlayback = 'localPlayback';
  static const String metadata = 'metadata';
  static const String moduleIndex = 'moduleIndex';
  static const String moduleProbe = 'moduleProbe';
  static const String moduleRepository = 'moduleRepository';
  static const String moduleSettings = 'moduleSettings';
  static const String modules = 'modules';
  static const String moveDownloads = 'moveDownloads';
  static const String novelText = 'novelText';
  static const String preload = 'preload';
  static const String prepareCover = 'prepareCover';
  static const String prepareModule = 'prepareModule';
  static const String rankingBoards = 'rankingBoards';
  static const String rankings = 'rankings';
  static const String recommendations = 'recommendations';
  static const String recordDiagnostics = 'recordDiagnostics';
  static const String recordVideoDiagnostic = 'recordVideoDiagnostic';
  static const String release = 'release';
  static const String reportUsage = 'reportUsage';
  static const String resetNetwork = 'resetNetwork';
  static const String resolve = 'resolve';
  static const String resolveUpdateDownload = 'resolveUpdateDownload';
  static const String resourceSettings = 'resourceSettings';
  static const String saveModuleSettings = 'saveModuleSettings';
  static const String saveResourceSettings = 'saveResourceSettings';
  static const String seasons = 'seasons';
  static const String setIncognito = 'setIncognito';
  static const String sourceAccount = 'sourceAccount';
  static const String sourceDevices = 'sourceDevices';
  static const String storage = 'storage';
  static const String suggestions = 'suggestions';
  static const String switchModuleRepository = 'switchModuleRepository';
  static const String uninstallModule = 'uninstallModule';
  static const String updateBundledModules = 'updateBundledModules';
  static const String updateDownloadStatus = 'updateDownloadStatus';
  static const String updateSystemProxy = 'updateSystemProxy';
  static const String webVerifyClear = 'webVerifyClear';
  static const String webVerifyRegister = 'webVerifyRegister';
  static const String webVerifyStatus = 'webVerifyStatus';
  static const String webVerifyUserAgent = 'webVerifyUserAgent';
  static const String workLease = 'workLease';
}

abstract final class BridgeActionSets {
  static const unrestricted = {
    BridgeAction.initialize,
    BridgeAction.release,
    BridgeAction.cancelPlayback,
    BridgeAction.cancelRead,
    BridgeAction.updateSystemProxy,
    BridgeAction.resetNetwork,
    BridgeAction.recordVideoDiagnostic,
    BridgeAction.recordDiagnostics,
    BridgeAction.clearDiagnostics,
    BridgeAction.setIncognito,
  };
  static const unrestrictedCastCommands = {'stop', 'active'};
  static const unrestrictedLanCommands = {
    'stop',
    'respond',
    'cancel',
    'disconnect',
  };
  static const live = {
    BridgeAction.liveCategories,
    BridgeAction.liveChannels,
    BridgeAction.liveNow,
    BridgeAction.livePrograms,
  };
  static const browse = {
    BridgeAction.catalog,
    BridgeAction.cached,
    BridgeAction.categories,
    BridgeAction.recommendations,
    BridgeAction.cachedRecommendations,
    BridgeAction.suggestions,
    BridgeAction.liveCategories,
    BridgeAction.liveChannels,
    BridgeAction.liveNow,
    BridgeAction.livePrograms,
    BridgeAction.comicPages,
    BridgeAction.comicImage,
    BridgeAction.novelText,
    BridgeAction.libraryKinds,
    BridgeAction.libraryItems,
    BridgeAction.libraryWrite,
    BridgeAction.moduleSettings,
    BridgeAction.saveModuleSettings,
  };
  static const drama = {
    BridgeAction.cover,
    BridgeAction.prepareCover,
    BridgeAction.detail,
    BridgeAction.seasons,
    BridgeAction.metadata,
    BridgeAction.resolve,
    BridgeAction.preload,
    BridgeAction.enqueueDownloads,
    BridgeAction.localPlayback,
  };
  static const download = {
    BridgeAction.downloads,
    BridgeAction.controlDownloads,
    BridgeAction.controlDownloadBatch,
    BridgeAction.beginConversion,
    BridgeAction.cacheDownloadDanmaku,
    BridgeAction.storage,
    BridgeAction.downloadDirectory,
    BridgeAction.moveDownloads,
    BridgeAction.workLease,
  };
  static const cancellableRead = {
    BridgeAction.catalog,
    BridgeAction.categories,
    BridgeAction.suggestions,
    BridgeAction.recommendations,
    BridgeAction.metadata,
    BridgeAction.danmaku,
    BridgeAction.preload,
    BridgeAction.liveCategories,
    BridgeAction.liveChannels,
    BridgeAction.liveNow,
    BridgeAction.livePrograms,
  };
  static const sourceTimeout = {
    BridgeAction.catalog,
    BridgeAction.categories,
    BridgeAction.suggestions,
    BridgeAction.recommendations,
    BridgeAction.rankings,
    BridgeAction.rankingBoards,
    BridgeAction.metadata,
    BridgeAction.danmaku,
    BridgeAction.preload,
    BridgeAction.detail,
    BridgeAction.seasons,
    BridgeAction.followCheck,
    BridgeAction.followSeasons,
    BridgeAction.resolve,
    BridgeAction.fallback,
    BridgeAction.comicPages,
    BridgeAction.comicImage,
    BridgeAction.novelText,
    BridgeAction.libraryItems,
    BridgeAction.moduleSettings,
    BridgeAction.saveModuleSettings,
    BridgeAction.liveCategories,
    BridgeAction.liveChannels,
    BridgeAction.liveNow,
    BridgeAction.livePrograms,
  };
}
