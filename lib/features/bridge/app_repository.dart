part of 'core_bridge.dart';

abstract class AppRepository {
  Future<void> syncIncognito(String mode, {bool clear = false}) async {}
  Future<void> resetNetwork() async {}
  Future<void> recordVideoDiagnostic(
    String message, {
    String source = '',
  }) async {
    DiaryService.add('[Video] $message');
  }

  Future<ResourceSettings> resourceSettings() async => const ResourceSettings();
  Future<ResourceSettings> saveResourceSettings(
    ResourceSettings settings,
  ) async => throw AppFailure(tr('当前环境不支持资源设置'));
  final catalogUpdates = CatalogUpdates();
  final _downloadListeners = <VoidCallback>[];
  void addDownloadListener(VoidCallback listener) =>
      _downloadListeners.add(listener);
  void removeDownloadListener(VoidCallback listener) =>
      _downloadListeners.remove(listener);
  void notifyDownloadsChanged() {
    for (final listener in List.of(_downloadListeners)) {
      listener();
    }
  }

  Future<void> cancelPreload() async {}
  Future<PlaybackPlan?> preload(
    Drama drama,
    Episode episode, {
    int quality = 0,
    bool online = false,
    bool queueManaged = false,
  }) async => null;
  Future<List<CastDevice>> castDevices() async =>
      throw AppFailure(tr('当前环境不支持投屏'));
  Future<void> castPlay(
    CastDevice device,
    Drama drama,
    Episode episode, {
    int quality = 0,
    double position = 0,
  }) async => throw AppFailure(tr('当前环境不支持投屏'));
  Future<CastStatus> castStatus() async => throw AppFailure(tr('当前环境不支持投屏'));
  Future<void> castControl(String command, {double position = 0}) async {}
  Future<void> cancelDanmaku() async {}
  Future<DanmakuPage> danmaku(
    PlaybackPlan plan, {
    required int startMs,
    required int durationMs,
  }) async => throw AppFailure(tr('当前环境不支持弹幕'));
  Future<void> cancelCatalog() async {}
  Future<void> cancelCatalogSearches() async {}
  Future<void> cancelCatalogSearch(String source) async {}
  Future<void> cancelSuggestions() async {}
  Future<void> cancelRecommendations() async {}
  Future<Drama?> supplementMetadata(Drama drama) async => null;
  Future<List<DramaSeason>> seasons(Drama drama) async => const [];
  Future<Drama> followCheck(Drama drama, {bool force = false}) async =>
      (await detail(drama)).drama;
  Future<List<DramaSeason>> followSeasons(
    Drama drama, {
    bool force = false,
  }) async => seasons(drama);
  Future<CatalogPage> recommendations(
    String source,
    String genre, {
    bool more = false,
    bool force = false,
  }) async => throw AppFailure(tr('当前环境不支持推荐'));
  Future<List<RankingBoard>> rankingBoards() async => const [];
  Future<RankingPage> rankings(
    RankingBoard board, {
    int page = 1,
    bool force = false,
  }) async => throw AppFailure(tr('当前环境不支持榜单'));
  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  }) async => [CatalogCategory.all];
  bool get supportsSourceManagement => false;
  Future<List<SourceModule>> modules() async => const [];
  Future<ModuleStore> moduleIndex({String indexUrl = ''}) async =>
      throw AppFailure(tr('当前环境不支持模块商店'));
  Future<ModuleProbeResult> probeModule(
    String source, {
    bool deep = false,
  }) async => throw AppFailure(tr('当前环境不支持检测站源'));
  Future<ModulePreparation> prepareModule({
    String file = '',
    String url = '',
    String indexed = '',
    String indexUrl = '',
    String revision = '',
    bool bundled = false,
    String category = '',
  }) async => throw AppFailure(tr('当前环境不支持安装模块'));
  Future<String> installModule(
    String token, {
    bool allowSourceChange = false,
  }) async => throw AppFailure(tr('当前环境不支持安装模块'));
  Future<ModulePackResult> installModulePack(String token) async =>
      throw AppFailure(tr('当前环境不支持安装模块'));
  Future<void> uninstallModule(String id) async =>
      throw AppFailure(tr('当前环境不支持卸载模块'));
  late final bundledUpdates = BundledUpdateScheduler(updateBundledModules);
  Future<List<BundledUpdate>> updateBundledModules() async => const [];
  Future<ModuleRepository> moduleRepository() async =>
      throw AppFailure(tr('当前环境不支持模块商店'));
  Future<ModuleRepository> switchModuleRepository(String url) async =>
      throw AppFailure(tr('当前环境不支持模块商店'));
  Future<ModuleRepository> forgetModuleRepository(String url) async =>
      throw AppFailure(tr('当前环境不支持模块商店'));
  Future<List<SourceVerification>> webVerifyStatus() async => const [];
  Future<String> webVerifyUserAgent(String source) async => '';
  Future<void> webVerifyRegister({
    required String source,
    required String host,
    required String cookie,
    String userAgent = '',
  }) async => throw AppFailure(tr('当前环境不支持站源验证'));
  Future<void> webVerifyClear(String source) async {}
  Map<String, int> missingSourceDownloads() => const {};
  Future<List<String>> suggestions(String source, String query) async =>
      const [];
  Future<Map<String, dynamic>> storage() async => {};
  Future<String> downloadDirectory() async =>
      (await storage())['directory'] as String? ?? '';
  Future<({String path, String reason})> moveDownloads(
    String directory,
  ) async => throw AppFailure(tr('当前环境不支持迁移'));
  Future<int> workLease(String id, String command) async => 0;
  Future<int> cacheBytes() async => 0;
  Future<void> clearCache() async => throw AppFailure(tr('当前环境不支持清理缓存'));
  Future<List<String>> deleteAllData() async =>
      throw AppFailure(tr('当前环境不支持删除数据'));
  bool get supportsDownloads => false;
  Future<List<DownloadJob>> downloads() async => [];
  Future<int> enqueueDownloads(
    DramaDetail detail,
    List<Episode> episodes, {
    int quality = 0,
  }) async => throw AppFailure(tr('当前环境不支持下载'));
  Future<void> controlDownloads(String command, {String id = ''}) async {}
  Future<DownloadConversion> beginConversion(String id) async =>
      throw AppFailure(tr('当前环境不支持处理下载'));
  Future<void> finishConversion(
    String id,
    String result, {
    int durationMs = 0,
  }) async {}
  Future<int> cacheDownloadDanmaku(String id, {int durationMs = 0}) async =>
      throw AppFailure(tr('当前环境不支持缓存弹幕'));
  Future<DownloadBatchResult> controlDownloadBatch(
    String command,
    List<String> ids,
  ) async {
    final completed = <String>[], failures = <String, String>{};
    for (final id in ids.toSet()) {
      try {
        await controlDownloads(command, id: id);
        completed.add(id);
      } catch (error) {
        failures[id] = error.toString();
      }
    }
    return DownloadBatchResult(completed: completed, failures: failures);
  }

  Future<int> updateDownloadCollection(
    DramaDetail detail,
    List<Episode> episodes, {
    int quality = 0,
  }) => enqueueDownloads(detail, episodes, quality: quality);
  Future<PlaybackPlan?> localPlayback(Drama drama, Episode episode) async =>
      null;
  Future<PlaybackPlan> resolveOnline(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) => resolve(drama, episode, quality: quality);
  Future<AppUpdate?> checkUpdate(
    String version, {
    bool includePrerelease = false,
  }) async => null;
  Future<String> resolveUpdateDownload(String url) async => url;
  Future<AppUpdateDownloadStatus> startUpdateDownload(
    String url, {
    String fallbackUrl = '',
    String version = '',
  }) async => throw AppFailure(tr('当前环境不支持应用内更新'));
  Future<AppUpdateDownloadStatus> updateDownloadStatus() async =>
      throw AppFailure(tr('当前环境不支持应用内更新'));
  Future<void> reportUsage(String version) async {}
  Future<bool> sourceDevices(String source, {bool register = false}) async =>
      true;
  Future<SourceAccount> sourceAccount(String source) async =>
      const SourceAccount();
  Future<SliderCaptcha> sourceAccountCaptcha(String source) async =>
      throw AppFailure(tr('当前版本不支持登录此站源'));
  Future<SourceAccount> sourceAccountLogin(
    String source,
    Map<String, Object?> payload,
  ) async => throw AppFailure(tr('当前版本不支持登录此站源'));
  Future<SourceAccount> sourceAccountLogout(String source) async =>
      const SourceAccount();
  Future<String> installId() async => '';
  Future<SourceAccount> ensureGuestSourceAccount(String source) async =>
      sourceAccount(source);
  Future<void> initialize();
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    String lane = '',
    bool force = false,
  });
  Future<CatalogPage> cached(String source, {String category = ''});
  Future<CatalogPage> cachedForTagSearch(String source) => cached(source);
  Future<CoverAsset> cover(Drama drama, {bool force = false});
  bool coverCached(Drama drama) => false;
  String? knownCover(Drama drama) => null;
  CoverAsset? cachedCover(Drama drama) => null;
  void forgetCover(Drama drama) {}
  Future<DramaDetail> detail(Drama drama);
  Future<List<ComicPage>> comicPages(Drama drama, Episode episode) async =>
      const [];
  Future<String?> comicImage(
    String source,
    String url, {
    String referer = '',
  }) async => null;
  Future<NovelChapter> novelText(Drama drama, Episode episode) async =>
      const NovelChapter();
  Future<List<LibraryKind>> libraryKinds(String source) async => const [];
  Future<LibraryPage> libraryItems(
    String source,
    String kind, {
    int page = 1,
  }) async => const LibraryPage();
  Future<bool> libraryWrite(
    String source,
    String kind,
    Drama drama, {
    required bool add,
  }) async => false;
  Future<Map<String, Object?>> moduleSettings(String source) async => const {};
  Future<Map<String, Object?>> saveModuleSettings(
    String source,
    Map<String, Object?> values,
  ) async => const {};
  Future<PlaybackPlan> resolve(Drama drama, Episode episode, {int quality = 0});
  Future<PlaybackPlan> fallback(PlaybackPlan current);
  Future<void> cancelPlayback();
  Future<void> release(String session);

  Future<List<LiveCategory>> liveCategories(String source) async => const [];
  Future<List<LiveChannel>> liveChannels(
    String source, {
    String category = '',
  }) async => const [];
  Future<Map<String, LiveWindow>> liveNow(
    String source,
    List<String> channelIds,
  ) async => const {};
  Future<Map<String, List<LiveProgram>>> livePrograms(
    String source,
    List<String> channelIds, {
    required DateTime from,
    required DateTime to,
  }) async => const {};
}
