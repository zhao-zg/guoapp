part of 'local_store.dart';

extension _LocalStoreBootstrap on LocalStore {
  Future<void> _initialize() async {
    _lastWritten.clear();
    try {
      await _load();
    } on FileSystemException catch (error) {
      DiaryService.add('[存储] 读写本地记录失败，原有记录已保留：$error');
      _block(_unreadable);
    }
    _invalidateCaches();
    _appConfigKey = _appConfigSignature();
  }

  Future<void> _load() async {
    try {
      final exists = await files.exists();
      if (!exists) {
        var legacy = true;
        try {
          legacy = LocalSnapshot(preferences).values.isNotEmpty;
        } catch (_) {}
        _freshInstall = !legacy;
        await _migrate();
      }
    } on FileSystemException {
      rethrow;
    } catch (_) {
      _block(_blocked);
      return;
    }
    final loaded = await Future.wait<Object?>([
      _readMap(_settingsFile),
      files.read(_usersFile),
    ]);
    _settings = loaded[0] as Map<String, Object?>;
    final users = loaded[1];
    SourceSite.setShowAdult(adultContent);
    SourceSite.arrange(sourceOrder);
    try {
      if (users is! Map) throw FormatException(tr('用户配置无效'));
      _profiles = LocalStore._readProfiles(users['profiles']);
      _current = users['active'] is String
          ? users['active'] as String
          : 'default';
      _forceLogin = users['forceLogin'] is bool
          ? users['forceLogin'] as bool
          : null;
    } on FileSystemException {
      rethrow;
    } catch (_) {
      _block(_blocked);
      return;
    }
    if (!_profiles.any((profile) => profile.id == _current)) {
      _current = _profiles.firstWhere((profile) => profile.admin).id;
    }
    _configurationError = null;
    _locked =
        (forceLogin && profile.protected) ||
        (_forceLogin == true && _profiles.length > 1);
    await _loadUser();
  }

  Future<void> _migrate() async {
    final snapshot = LocalSnapshot(preferences);
    String? text(String key) => snapshot.getString(key);
    T decoded<T>(String? raw, T fallback) {
      try {
        final value = raw == null ? null : jsonDecode(raw);
        return value is T ? value : fallback;
      } catch (_) {
        return fallback;
      }
    }

    String key(String name, String id) =>
        id == 'default' ? name : 'profile.$id.$name';
    final rawProfiles = text('profiles');
    if (rawProfiles == null &&
        (text('activeProfile') != null ||
            snapshot.values.keys.any((key) => key.startsWith('profile.')))) {
      throw FormatException(tr('已有用户配置缺失'));
    }
    final profiles = rawProfiles == null
        ? [LocalProfile(id: 'default', name: tr('管理员'), admin: true)]
        : LocalStore._readProfiles(jsonDecode(rawProfiles));
    final contents = <String, Object?>{
      _settingsFile: {
        'displayMode': ?text('displayMode'),
        'themeMode': ?text('themeMode'),
        'sourceSwitches': decoded<Map>(text('sourceSwitches'), {}),
        'exportAfterDownload': ?snapshot.getBool('autoExport'),
        for (final entry in _movedFlags.entries)
          if (preferences.get(entry.key) case final bool value)
            entry.value: value,
        for (final name in _movedTexts)
          if (preferences.get(name) case final String value) name: value,
      },
      _usersFile: {
        'profiles': [for (final profile in profiles) profile.toJson()],
        'active': text('activeProfile') ?? 'default',
        'forceLogin': ?snapshot.getBool('forceLogin'),
      },
    };
    for (final profile in profiles) {
      final id = profile.id;
      final checks = preferences.get('followChecks.$id');
      contents.addAll({
        _userFile(id, 'history'): readJsonList(text(key('history', id))),
        _userFile(id, 'favorites'): {
          'favorites': readJsonList(text(key('favorites', id))),
          'followStates': decoded<Map>(text(key('followStates', id)), {}),
        },
        _userFile(id, 'followChecks'): decoded<Map>(
          checks is String ? checks : null,
          {},
        ),
        _userFile(id, 'settings'): {
          'source': ?text(key('source', id)),
          'playback': decoded<Map>(text(key('playback', id)), {}),
          'downloadPreferences': decoded<Map>(
            text(key('downloadPreferences', id)),
            {},
          ),
          'recentSearches': decoded<List>(text(key('recentSearches', id)), []),
        },
      });
    }
    await files.replaceAll(contents);
    await _removeLegacy();
  }

  Future<void> _removeLegacy() async {
    for (final key in preferences.getKeys().toList()) {
      if (LocalSnapshot.legacy(key) ||
          _movedFlags.containsKey(key) ||
          _movedTexts.contains(key)) {
        await preferences.remove(key);
      }
    }
  }

  Future<Object?> _readFile(String name) async {
    try {
      return await files.read(name);
    } on FormatException {
      DiaryService.add('[存储] $name 内容无法解析，已改名保留，按空记录继续');
      await files.quarantine(name).catchError((Object _) {});
      return null;
    }
  }

  Future<Map<String, Object?>> _readMap(String name) async =>
      _map(await _readFile(name));

  Future<({List<Object?> favorites, Map<String, Object?> states})>
  _readFavorites(String id) async {
    final data = await _readFile(_userFile(id, 'favorites'));
    if (data is Map) {
      return (
        favorites: _list(data['favorites']),
        states: _map(data['followStates']),
      );
    }
    return (
      favorites: _list(data),
      states: await _readMap(_userFile(id, 'followStates')),
    );
  }

  Future<void> _loadUser() async {
    _history.clear();
    _favorites.clear();
    _liveFavorites = {};
    _liveRecent = const [];
    _liveDeletedAt = {};
    _followStates.clear();
    _followChecks = {};
    _syncMeta = const SyncMeta();
    _userSettings = {};
    _incognitoSource = null;
    _lastNonAdultSource = null;
    _invalidateCaches();
    if (_configurationError != null) return;
    final id = _current;
    final loaded = await Future.wait<Object?>([
      _readMap(_userFile(id, 'settings')),
      _readFile(_userFile(id, 'history')),
      _readFavorites(id),
      _readFile(_userFile(id, 'followChecks')),
      _readFile(_userFile(id, 'syncMeta')),
      _readFile(_userFile(id, 'live')),
    ]);
    final userSettings = loaded[0] as Map<String, Object?>;
    final rawHistory = loaded[1];
    final collection =
        loaded[2] as ({List<Object?> favorites, Map<String, Object?> states});
    final rawChecks = loaded[3];
    final rawSyncMeta = loaded[4];
    final rawLive = loaded[5];
    _userSettings = userSettings;
    final savedSource = _userSettings['source'];
    if (savedSource is String &&
        allowsSource(savedSource) &&
        !SourceSite.isAdult(savedSource)) {
      _lastNonAdultSource = savedSource;
    }
    for (final row in _rows(rawHistory)) {
      try {
        final entry = WatchEntry.fromJson(row);
        _history[entry.drama.id] = entry;
      } catch (_) {}
    }
    for (final row in _rows(collection.favorites)) {
      try {
        final drama = Drama.fromJson(row);
        _favorites[drama.id] = drama;
      } catch (_) {}
    }
    for (final drama in _favorites.values) {
      try {
        _followStates[drama.id] = FollowState.fromJson(
          Map<String, dynamic>.from(collection.states[drama.id] as Map),
        );
      } catch (_) {
        _followStates[drama.id] = FollowState.initial(drama);
      }
    }
    if (rawLive is Map) {
      final favorites = <String, LiveMark>{};
      for (final row in _rows(rawLive['favorites'])) {
        if (LiveMark.fromJson(row) case final mark?) {
          favorites[mark.key] = mark;
        }
      }
      _liveFavorites = favorites;
      _liveRecent = [
        for (final row in _rows(rawLive['recent'])) ?LiveMark.fromJson(row),
      ];
      final deleted = <String, int>{};
      final rawDeleted = rawLive['deleted'];
      if (rawDeleted is Map) {
        for (final entry in rawDeleted.entries) {
          final at = intValue(entry.value);
          if (at > 0 && entry.key is String) {
            deleted[entry.key as String] = at;
          }
        }
      }
      _liveDeletedAt = deleted;
    }
    final checks = _map(rawChecks);
    for (final entry in checks.entries) {
      try {
        _followChecks[entry.key] = FollowCheck.fromJson(entry.value);
      } catch (_) {}
    }
    try {
      _syncMeta = SyncMeta.fromJson(rawSyncMeta);
    } catch (_) {
      _syncMeta = const SyncMeta();
    }
    _invalidateCaches();
  }

  void _block(String message) {
    _configurationError = message;
    _locked = true;
    _profiles = [
      LocalProfile(id: 'default', name: tr('配置待恢复'), download: false),
    ];
    _current = 'default';
    _forceLogin = null;
    _history.clear();
    _favorites.clear();
    _followStates.clear();
    _followChecks = {};
    _syncMeta = const SyncMeta();
    _userSettings = {};
    _incognitoSource = null;
    _lastNonAdultSource = null;
    SourceSite.setShowAdult(false);
    _epoch++;
    _invalidateCaches();
  }

  void _notifySync([SyncChange change = SyncChange.edit]) {
    if (_disposed) return;
    for (final listener in List.of(_syncListeners)) {
      listener(change);
    }
  }
}
