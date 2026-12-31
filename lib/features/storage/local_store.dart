import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_language.dart';
import '../../core/diary_service.dart';
import '../../storage/dock_preferences.dart';
import '../../storage/download_preferences.dart';
import '../../storage/header_preferences.dart';
import '../player/drama_skip_range.dart';
import '../follow/follow_state.dart';
import '../../storage/local_files.dart';
import '../../storage/local_profiles.dart';
import '../../storage/local_snapshot.dart';
import '../../core/models.dart';
import '../../core/page_animation.dart';
import '../player/playback_preferences.dart';
import '../sources/module_probe.dart';
import '../sources/source_modules.dart';
import '../../core/theme_color.dart';
import '../sync/webdav_sync_data.dart';

part 'local_store_bootstrap.dart';
part 'local_store_persistence.dart';
part 'local_store_settings.dart';
part 'local_store_module_health.dart';
part 'local_store_library.dart';
part 'local_store_sync.dart';
part 'local_store_profiles.dart';

enum SyncChange { deferred, progress, edit }

enum DesktopCardSize {
  small(140),
  standard(164),
  large(196),
  extraLarge(228);

  const DesktopCardSize(this.columnStride);
  final double columnStride;
}

const _usersFile = LocalFiles.marker;
const _settingsFile = 'settings.json';
const _maxModuleEntries = 1024;
const _displayModes = {'auto', 'television', 'phone', 'pad', 'window'};
const _themeModes = {'light', 'dark', 'system'};
const _languages = {'system', 'zh', 'en'};
Map<String, String> get coverBlurLaunchModes => {
  'off': tr('关闭'),
  'adult': tr('仅限制级'),
  'all': tr('全部'),
};
Map<String, String> get incognitoBrowseModes => {
  'off': tr('关闭'),
  'adult': tr('仅限制级'),
  'all': tr('全部'),
};
const _movedFlags = {
  'followSystemColor': 'followSystemColor',
  'checkUpdates': 'checkUpdates',
  'shareUsage': 'shareUsage',
  'autoExport': 'exportAfterDownload',
  'deleteAfterAutoExport': 'deleteAfterAutoExport',
  'deleteAfterManualExport': 'deleteAfterManualExport',
  'televisionKeyboard': 'televisionKeyboard',
};
const _movedTexts = {'themeColor', 'ignoredUpdate'};
const _backupFlagDefaults = {
  'followSystemColor': true,
  'televisionKeyboard': false,
  'historyTab': true,
  'exploreBanner': true,
  'pureBlack': false,
  'translateContent': false,
  'adultContent': false,
  'blurCoversButton': true,
  'blurAllCovers': true,
  'checkUpdates': true,
  'prereleaseUpdates': false,
  'exportAfterDownload': false,
  'deleteAfterAutoExport': false,
  'deleteAfterManualExport': false,
  'shareUsage': true,
};
String get _blocked => tr('本地用户配置损坏，已锁定访问。原始记录已保留，请重新读取或从备份恢复。');
String get _unreadable =>
    tr('读写本地记录时系统报错，已锁定访问，原有记录已保留。请稍后重新读取；反复出现时请查看日记里的报错内容。');

String _userFile(String id, String name) => 'users/$id/$name.json';

List<Object?> _list(Object? value) => value is List ? value : const [];
Map<String, Object?> _map(Object? value) =>
    value is Map ? Map<String, Object?>.from(value) : {};
Iterable<Map<String, dynamic>> _rows(Object? value) =>
    _list(value).whereType<Map>().map(Map<String, dynamic>.from);

bool _sameDrama(Drama a, Drama b) =>
    identical(a, b) ||
    a.id == b.id &&
        a.source == b.source &&
        a.sourceId == b.sourceId &&
        a.title == b.title &&
        a.description == b.description &&
        a.cover == b.cover &&
        a.episodes == b.episodes &&
        a.category == b.category &&
        a.vipStatus == b.vipStatus &&
        a.heat == b.heat &&
        a.views == b.views &&
        a.onlineDate == b.onlineDate &&
        a.score == b.score &&
        a.releaseStatus == b.releaseStatus &&
        a.badge == b.badge &&
        a.remark == b.remark &&
        a.quality == b.quality &&
        listEquals(a.tags, b.tags);

bool _sameSeriesSeasonNotice(SeriesSeasonNotice a, SeriesSeasonNotice b) =>
    identical(a, b) ||
    a.id == b.id &&
        a.title == b.title &&
        a.season == b.season &&
        a.unit == b.unit &&
        a.read == b.read;

bool _sameSeriesSeasons(
  Map<String, SeriesSeasonNotice> a,
  Map<String, SeriesSeasonNotice> b,
) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    final other = b[entry.key];
    if (other == null || !_sameSeriesSeasonNotice(entry.value, other)) {
      return false;
    }
  }
  return true;
}

bool _sameFollowState(FollowState a, FollowState b) =>
    identical(a, b) ||
    a.knownEpisodes == b.knownEpisodes &&
        a.readEpisodes == b.readEpisodes &&
        a.seasonsSeeded == b.seasonsSeeded &&
        a.seasonsCataloged == b.seasonsCataloged &&
        _sameSeriesSeasons(a.seriesSeasons, b.seriesSeasons) &&
        sameSeriesCatalog(a.seriesCatalog, b.seriesCatalog);

class _PendingWrite {
  _PendingWrite(this.value, this.encoded, this.flush);

  final Object? value;
  final String encoded;
  final bool flush;
  Timer? timer;
}

class _SignalNotifier extends ChangeNotifier {
  void emit() => notifyListeners();
}

class LocalStore extends ChangeNotifier {
  LocalStore._(this.preferences, this.files, this._pinHasher);

  static Future<LocalStore> open(
    SharedPreferences preferences,
    LocalFiles files, {
    Future<String> Function(String, String)? pinHasher,
  }) async {
    final store = LocalStore._(preferences, files, pinHasher ?? hashProfilePin);
    await store._initialize();
    return store;
  }

  final SharedPreferences preferences;
  final LocalFiles files;
  final Future<String> Function(String pin, String salt) _pinHasher;
  final _appConfig = _SignalNotifier();
  Object? _appConfigKey;
  final Map<String, WatchEntry> _history = {};
  Map<String, Drama> _favorites = {};
  Map<String, LiveMark> _liveFavorites = {};
  List<LiveMark> _liveRecent = const [];
  Map<String, int> _liveDeletedAt = {};
  Map<String, FollowState> _followStates = {};
  Map<String, FollowCheck> _followChecks = {};
  SyncMeta _syncMeta = const SyncMeta();
  final List<void Function(SyncChange change)> _syncListeners = [];
  Map<String, Object?> _settings = {};
  Map<String, Object?> _userSettings = {};
  Future<void> _writes = Future<void>.value();
  final Map<String, String> _lastWritten = {};
  final Map<String, _PendingWrite> _pendingWrites = {};
  int _writeOperations = 0;
  int _writeDurationMs = 0;
  int _flushOperations = 0;
  int get writeOperations => _writeOperations;
  int get writeDurationMs => _writeDurationMs;
  int get flushOperations => _flushOperations;
  List<LocalProfile> _profiles = [];
  String _current = 'default';
  bool? _forceLogin;
  bool _locked = false;
  bool _disposed = false;
  bool _erased = false;
  bool _freshInstall = false;
  String? _configurationError;
  int _epoch = 0;
  int _failures = 0;
  DateTime _retryAfter = DateTime(2000);
  List<WatchEntry>? _cachedHistory;
  List<Drama>? _cachedFavorites;
  PlaybackPreferences? _cachedPlayback;
  DownloadPreferences? _cachedDownload;
  DockPreferences? _cachedDock;
  HeaderPreferences? _cachedHeader;
  LocalProfile? _cachedProfile;
  List<SourceSite>? _cachedSources;
  List<SourceSite>? _cachedSourceValues;

  Listenable get appConfig => _appConfig;

  var _libraryRevision = 0;
  int get libraryRevision => _libraryRevision;

  void _invalidateCaches({bool preserveLibrary = false}) {
    if (!preserveLibrary) {
      _libraryRevision++;
      _cachedHistory = null;
      _cachedFavorites = null;
      _cachedSources = null;
      _cachedSourceValues = null;
    }
    _cachedPlayback = null;
    _cachedDownload = null;
    _cachedDock = null;
    _cachedHeader = null;
    _cachedProfile = null;
  }

  Object _appConfigSignature() => (
    locked,
    _epoch,
    acceptedTerms,
    language,
    displayMode,
    themeMode,
    followSystemColor,
    themeColor,
    desktopCardSize,
    pureBlack,
    translateContent,
    adultContent,
    blurCoversButton,
    blurCoversLaunch,
    blurAllCovers,
    incognitoBrowse,
    canBrowse,
    historyTab,
    sideBarExpanded,
    desktopSidebar,
    pageAnimation,
    frameKeepAlive,
    dockPreferences,
    headerPreferences,
    source,
    SourceSite.values,
  );

  static List<LocalProfile> _readProfiles(dynamic records) {
    final profiles = (records as List)
        .map(
          (row) => LocalProfile.fromJson(Map<String, dynamic>.from(row as Map)),
        )
        .toList();
    if (profiles.isEmpty ||
        profiles.length > 20 ||
        profiles.map((profile) => profile.id).toSet().length !=
            profiles.length ||
        profiles.where((profile) => profile.admin).length != 1) {
      throw FormatException(tr('用户配置无效'));
    }
    return profiles;
  }

  void _notify({bool preserveLibrary = false}) {
    _invalidateCaches(preserveLibrary: preserveLibrary);
    if (_disposed) return;
    final nextConfig = _appConfigSignature();
    final configChanged = nextConfig != _appConfigKey;
    _appConfigKey = nextConfig;
    notifyListeners();
    if (configChanged) _appConfig.emit();
  }

  void addSyncListener(void Function(SyncChange change) listener) {
    _syncListeners.add(listener);
  }

  void removeSyncListener(void Function(SyncChange change) listener) {
    _syncListeners.remove(listener);
  }

  void sourcesChanged() {
    _notify();
  }

  ({Map<String, int> follows, Map<String, int> history})
  missingSourceRecords() {
    Map<String, int> count(Iterable<String> sources) {
      final counts = <String, int>{};
      for (final source in sources) {
        if (!SourceSite.isAvailable(source) && !SourceSite.isHidden(source)) {
          counts[source] = (counts[source] ?? 0) + 1;
        }
      }
      return counts;
    }

    if (locked) return (follows: const {}, history: const {});
    return (
      follows: count(_favorites.values.map((drama) => drama.source)),
      history: count(_history.values.map((entry) => entry.drama.source)),
    );
  }

  void _ensureSourceCacheCurrent() {
    final current = SourceSite.values;
    if (!identical(_cachedSourceValues, current)) {
      _cachedSourceValues = current;
      _cachedSources = null;
      _cachedHistory = null;
      _cachedFavorites = null;
      _libraryRevision++;
    }
  }

  String? get configurationError => _configurationError;
  List<LocalProfile> get profiles => List.unmodifiable(_profiles);
  LocalProfile get profile => _cachedProfile ??= _profiles.firstWhere(
    (profile) => profile.id == _current,
  );
  bool get locked => _locked || _configurationError != null;
  int get profileEpoch => _epoch;
  bool get forceLogin {
    if (_configurationError != null) return true;
    final admin = _profiles.firstWhere((profile) => profile.admin);
    return _forceLogin ?? admin.protected;
  }

  bool get canDownload => !locked && (profile.admin || profile.download);
  bool get canBrowse => !locked && (profile.admin || profile.browse);
  bool get freshInstall => _freshInstall;
  bool get canManageOtherFollows =>
      !locked && profile.admin && _profiles.any((profile) => !profile.admin);
  bool get adminProtected =>
      _profiles.firstWhere((profile) => profile.admin).protected;

  Future<void> verifyAdmin(String pin) => _queue(
    () => _checkPin(_profiles.firstWhere((profile) => profile.admin), pin),
  );

  Future<List<String>> eraseAll(Future<List<String>> Function() wipe) async {
    var leftover = const <String>[];
    await _queue(() async {
      _requireAdmin();
      _discardPendingWrites();
      leftover = await wipe();
      _erased = true;
      await preferences.clear();
    });
    return leftover;
  }

  bool allowsSource(String source) =>
      !locked &&
      !SourceSite.isHidden(source) &&
      SourceSite.isAvailable(source) &&
      profile.allows(source) &&
      sourceEnabled(source);
  List<SourceSite> get sources {
    _ensureSourceCacheCurrent();
    return _cachedSources ??= List.unmodifiable(
      SourceSite.values.where((site) => allowsSource(site.id)),
    );
  }

  /// 可以浏览内容的站源：直播类站源只用于「电视直播」页，不参与换源与发现页。
  List<SourceSite> get browseSources => [
    for (final site in sources)
      if (!site.live) site,
  ];

  bool allowsBrowsing(String source) =>
      allowsSource(source) && !SourceSite.byId(source).live;

  List<SourceSite> get permittedSources => [
    for (final site in SourceSite.values)
      if (!locked && profile.allows(site.id)) site,
  ];

  bool sourceEnabled(String source) => switch (_settings['sourceSwitches']) {
    final Map switches when switches[source] is bool =>
      switches[source] as bool,
    _ => true,
  };

  static List<ModuleSubscription> _readModuleSubscriptions(Object? rows) {
    if (rows is! List) throw FormatException(tr('仓库信息无效'));
    if (rows.length > maxModuleSubscriptions) {
      throw FormatException(tr('最多可订阅 {0} 个仓库', [maxModuleSubscriptions]));
    }
    final urls = <String>{};
    final subscriptions = <ModuleSubscription>[];
    for (final row in rows) {
      if (row is! Map) throw FormatException(tr('仓库信息无效'));
      final subscription = ModuleSubscription.fromJson(
        Map<String, dynamic>.from(row),
      );
      if (!urls.add(subscription.url)) {
        throw FormatException(tr('仓库地址重复'));
      }
      subscriptions.add(subscription);
    }
    return subscriptions;
  }

  List<ModuleSubscription> get moduleSubscriptions {
    final rows = _settings['moduleSubscriptions'];
    if (rows == null) return const [];
    try {
      return List.unmodifiable(_readModuleSubscriptions(rows));
    } on FormatException {
      return const [];
    }
  }

  String get selectedModuleIndexUrl {
    final selected = _settings['selectedModuleIndexUrl'];
    if (selected is! String || selected.isEmpty) return '';
    return moduleSubscriptions.any((item) => item.url == selected)
        ? selected
        : '';
  }

  Future<void> setModuleSubscriptions(
    List<ModuleSubscription> subscriptions, {
    required String selectedUrl,
  }) {
    final epoch = _epoch;
    final rows = [for (final item in subscriptions) item.toJson()];
    return _queue(() async {
      _requireAdmin();
      if (epoch != _epoch) throw StateError(tr('当前用户已变更，请重试'));
      final normalized = _readModuleSubscriptions(rows);
      final selected = selectedUrl.isEmpty
          ? ''
          : normalizeModuleIndexUrl(selectedUrl);
      if (selected.isNotEmpty &&
          !normalized.any((item) => item.url == selected)) {
        throw FormatException(tr('所选仓库未订阅'));
      }
      await _saveSettings({
        ..._settings,
        'moduleSubscriptions': [for (final item in normalized) item.toJson()],
        'selectedModuleIndexUrl': selected,
      });
    });
  }

  List<String> _restoredModules = const [];
  Map<String, String> _restoredModuleOrigins = const {};
  List<ModuleSubscription> _restoredSubscriptions = const [];

  List<String> takeRestoredModules() {
    if (locked || !profile.admin) return const [];
    final modules = _restoredModules;
    _restoredModules = const [];
    return modules;
  }

  Map<String, String> takeRestoredModuleOrigins() {
    if (locked || !profile.admin) return const {};
    final origins = _restoredModuleOrigins;
    _restoredModuleOrigins = const {};
    return origins;
  }

  List<ModuleSubscription> takeRestoredSubscriptions() {
    if (locked || !profile.admin) return const [];
    final existing = {for (final item in moduleSubscriptions) item.url};
    final pending = _restoredSubscriptions;
    _restoredSubscriptions = const [];
    return pending.where((item) => !existing.contains(item.url)).toList();
  }

  Future<void> reload() => _queue(() async {
    final previousProfiles = _configurationError == null
        ? jsonEncode(_profiles)
        : null;
    final previousId = _current;
    final previousLocked = locked;
    await _flushPendingWrites();
    await preferences.reload();
    await _initialize();
    if (_configurationError == null &&
        previousProfiles == jsonEncode(_profiles) &&
        previousId == _current) {
      _locked = previousLocked;
    } else {
      _epoch++;
    }
    _notify();
  });

  Future<void> flush() async {
    _flushOperations++;
    await _writes;
    await _flushPendingWrites();
  }

  @override
  void dispose() {
    if (_pendingWrites.isNotEmpty) {
      unawaited(_flushPendingWrites().catchError((Object _) {}));
    }
    _disposed = true;
    _syncListeners.clear();
    _appConfig.dispose();
    super.dispose();
  }
}
