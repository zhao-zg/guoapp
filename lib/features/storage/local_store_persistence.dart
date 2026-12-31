part of 'local_store.dart';

extension _LocalStorePersistence on LocalStore {
  Future<void> _write(String name, Object? value, {bool flush = true}) async {
    final encoded = jsonEncode(value);
    _pendingWrites.remove(name)?.timer?.cancel();
    if (_lastWritten[name] == encoded) return;
    await _writeEncoded(name, value, encoded, flush: flush);
  }

  Future<void> _writeEncoded(
    String name,
    Object? value,
    String encoded, {
    required bool flush,
  }) async {
    try {
      await (flush
          ? files.write(name, value)
          : files.writeUnflushed(name, value));
      _lastWritten[name] = encoded;
    } catch (_) {
      throw StateError(tr('未能保存，原有记录已保留；请检查存储空间和权限后重试'));
    }
  }

  void _writeLater(String name, Object? value) {
    final encoded = jsonEncode(value);
    if (_lastWritten[name] == encoded && !_pendingWrites.containsKey(name)) {
      return;
    }
    _pendingWrites.remove(name)?.timer?.cancel();
    final pending = _PendingWrite(value, encoded, false);
    _pendingWrites[name] = pending;
    pending.timer = Timer(const Duration(milliseconds: 120), () {
      unawaited(
        _flushPendingFile(name).catchError((Object error) {
          DiaryService.add('[存储] 后台保存失败：$error');
        }),
      );
    });
  }

  Future<void> _flushPendingFile(String name) async {
    final pending = _pendingWrites.remove(name);
    if (pending == null) return;
    pending.timer?.cancel();
    if (_erased || _lastWritten[name] == pending.encoded) return;
    await _writeEncoded(
      name,
      pending.value,
      pending.encoded,
      flush: pending.flush,
    );
  }

  Future<void> _flushPendingWrites() async {
    while (_pendingWrites.isNotEmpty) {
      for (final name in _pendingWrites.keys.toList()) {
        await _flushPendingFile(name);
      }
    }
  }

  void _discardPendingWrites() {
    for (final pending in _pendingWrites.values) {
      pending.timer?.cancel();
    }
    _pendingWrites.clear();
    _lastWritten.clear();
  }

  Future<void> _saveLive(
    Map<String, LiveMark> favorites,
    List<LiveMark> recent,
    Map<String, int> deleted,
  ) async {
    await _write(_userFile(_current, 'live'), {
      'favorites': [for (final mark in favorites.values) mark.toJson()],
      'recent': [for (final mark in recent) mark.toJson()],
      if (deleted.isNotEmpty) 'deleted': deleted,
    });
    _liveFavorites = favorites;
    _liveRecent = List.unmodifiable(recent);
    _liveDeletedAt = Map.unmodifiable(deleted);
    _notify();
    _notifySync(SyncChange.deferred);
  }

  bool _backupFlag(String key) => switch (_settings[key]) {
    final bool value => value,
    _ => _backupFlagDefaults[key]!,
  };

  Map<String, Map<String, int>> _cleanDramaSkips(Object? raw) {
    final cleaned = <String, Map<String, int>>{};
    if (raw is! Map) return cleaned;
    for (final entry in raw.entries) {
      if (cleaned.length >= dramaSkipMaxEntries) break;
      final key = entry.key;
      final value = entry.value;
      if (key is! String || key.isEmpty || value is! Map) continue;
      final range = DramaSkipRange.fromJson(Map<String, dynamic>.from(value));
      if (!range.isEmpty) cleaned[key] = range.toJson();
    }
    return cleaned;
  }

  Future<void> _saveSettings(Map<String, Object?> settings) async {
    final oldOrder = sourceOrder;
    final oldAdult = adultContent;
    final oldSwitches = _settings['sourceSwitches'];
    await _write(_settingsFile, settings);
    _settings = settings;
    final orderChanged = !listEquals(oldOrder, sourceOrder);
    final adultChanged = oldAdult != adultContent;
    if (adultChanged) SourceSite.setShowAdult(adultContent);
    if (orderChanged) SourceSite.arrange(sourceOrder);
    _notify(
      preserveLibrary:
          !orderChanged &&
          !adultChanged &&
          identical(oldSwitches, settings['sourceSwitches']),
    );
  }

  Future<void> _setting(String key, Object value) =>
      _queue(() => _saveSettings({..._settings, key: value}));

  Future<void> _userSetting(String key, Object value) {
    final epoch = _epoch;
    return _queue(() async {
      if (locked || epoch != _epoch) throw StateError(tr('当前用户已变更，请重试'));
      final settings = {..._userSettings, key: value};
      await _write(_userFile(_current, 'settings'), settings);
      _userSettings = settings;
      _notify(preserveLibrary: true);
    });
  }

  Future<void> _saveFavorites(
    Map<String, Drama> favorites,
    Map<String, FollowState> states,
  ) async {
    await _write(_userFile(_current, 'favorites'), {
      'favorites': [for (final drama in favorites.values) drama.toJson()],
      'followStates': {
        for (final entry in states.entries) entry.key: entry.value.toJson(),
      },
    });
    _favorites = favorites;
    _followStates = states;
    _cachedFavorites = null;
    _libraryRevision++;
  }

  Future<void> _saveHistory(
    Iterable<WatchEntry> entries, {
    bool flush = true,
  }) async {
    final rows = entries.toList();
    final name = _userFile(_current, 'history');
    final value = [for (final entry in rows) entry.toJson()];
    if (flush) {
      await _write(name, value);
    } else {
      _writeLater(name, value);
    }
    _history
      ..clear()
      ..addEntries(rows.map((entry) => MapEntry(entry.drama.id, entry)));
    _cachedHistory = null;
    _libraryRevision++;
  }

  Set<String> get _activeSearchKeys => {
    for (final entry in recentSearches)
      if (entry.trim().isNotEmpty) recentSearchKey(entry),
  };

  Future<void> _saveSyncMeta(SyncMeta meta) async {
    final pruned = meta.prune(
      activeFavoriteIds: _favorites.keys.toSet(),
      activeSearchKeys: _activeSearchKeys,
    );
    await _write(_userFile(_current, 'syncMeta'), pruned.toJson());
    _syncMeta = pruned;
  }

  void _requireAdmin() {
    if (locked || !profile.admin) throw StateError(tr('仅管理员可以修改此设置'));
  }

  Future<void> _checkPin(LocalProfile target, String pin) async {
    if (DateTime.now().isBefore(_retryAfter)) {
      throw StateError(tr('密码输入过于频繁，请稍后再试'));
    }
    if (!await checkProfilePin(target, pin)) {
      _failures++;
      if (_failures >= 3) {
        _retryAfter = DateTime.now().add(
          Duration(seconds: (_failures * 2).clamp(0, 30)),
        );
      }
      throw StateError(tr('密码不正确'));
    }
    _failures = 0;
  }

  Future<void> _saveUsers(
    List<LocalProfile> profiles,
    String active,
    bool? forceLogin,
  ) => _write(_usersFile, {
    'profiles': [for (final profile in profiles) profile.toJson()],
    'active': active,
    'forceLogin': ?forceLogin,
  });

  Future<void> _installBackup(Map<String, dynamic> data) async {
    final subscriptions = LocalStore._readModuleSubscriptions(
      data['moduleSubscriptions'] ?? const [],
    );
    final profiles = LocalStore._readProfiles(data['profiles']);
    final libraries = data['libraries'] as Map;
    final settings = _configurationError == null
        ? _settings
        : await _readMap(_settingsFile);
    final contents = <String, Object?>{
      _settingsFile: {
        ...settings,
        'displayMode': _displayModes.contains(data['displayMode'])
            ? data['displayMode']
            : 'auto',
        if (data['themeMode'] case final String mode) 'themeMode': mode,
        if (data['language'] case final String language) 'language': language,
        if (ThemeColor.byName(data['themeColor']) case final color?)
          'themeColor': color.name,
        for (final key in _backupFlagDefaults.keys)
          if (data[key] case final bool value) key: value,
        if (data['sourceSwitches'] case final Map switches)
          'sourceSwitches': switches,
        if (data['sourceOrder'] case final List order) 'sourceOrder': order,
        if (data['blurCoversLaunch'] case final String mode)
          'blurCoversLaunch': mode
        else if (data['blurCoversOnLaunch'] case final bool launch)
          'blurCoversLaunch': launch ? 'all' : 'off',
        if (data['dock'] case final Map dock)
          'dock': DockPreferences.fromJson(
            Map<String, dynamic>.from(dock),
          ).toJson(),
        if (data['header'] case final Map header)
          'header': HeaderPreferences.fromJson(
            Map<String, dynamic>.from(header),
          ).toJson(),
      },
      _usersFile: {
        'profiles': [for (final profile in profiles) profile.toJson()],
        'active': profiles.firstWhere((profile) => profile.admin).id,
        if (data['forceLogin'] case final bool force) 'forceLogin': force,
      },
    };
    for (final profile in profiles) {
      final library = libraries[profile.id] as Map;
      contents.addAll({
        _userFile(profile.id, 'history'): library['history'],
        _userFile(profile.id, 'favorites'): {
          'favorites': library['favorites'],
          'followStates': library['followStates'] ?? {},
        },
        _userFile(profile.id, 'followChecks'): const {},
        _userFile(profile.id, 'settings'): {
          'source': library['source'],
          if (library['incognitoBrowse'] case final String mode
              when incognitoBrowseModes.containsKey(mode))
            'incognitoBrowse': mode,
          'playback': library['playback'] ?? {},
          'downloadPreferences': library['downloadPreferences'] ?? {},
          'recentSearches': library['recentSearches'] ?? [],
          'dramaSkips': _cleanDramaSkips(library['dramaSkips']),
        },
      });
    }
    _discardPendingWrites();
    try {
      await files.replaceAll(contents);
    } catch (_) {
      throw StateError(tr('未能保存，原有记录已保留；请检查存储空间和权限后重试'));
    }
    await _removeLegacy();
    await _initialize();
    _restoredModules = [
      if (data['modules'] case final List modules) ...modules.cast<String>(),
    ];
    _restoredModuleOrigins =
        data['moduleOrigins'] as Map<String, String>? ?? const {};
    _restoredSubscriptions = subscriptions;
    _epoch++;
    _notify();
  }

  Future<LocalProfile?> _originalAdmin() async {
    Object? records;
    try {
      final users = await files.read(_usersFile);
      if (users is Map) records = users['profiles'];
    } catch (_) {}
    if (records == null) {
      try {
        final raw = preferences.getString(LocalSnapshot.storageKey);
        final values = raw == null
            ? null
            : (jsonDecode(raw) as Map)['values'] as Map;
        records = jsonDecode(
          (values?['profiles'] as String?) ??
              preferences.getString('profiles') ??
              '[]',
        );
      } catch (_) {}
    }
    for (final row in _list(records)) {
      if (row is Map && row['admin'] == true) {
        try {
          return LocalProfile.fromJson(Map<String, dynamic>.from(row));
        } catch (_) {}
      }
    }
    return null;
  }

  Future<void> _queue(Future<void> Function() action) {
    _writes = _writes.catchError((Object _) {}).then((_) async {
      if (_erased) return;
      final watch = Stopwatch()..start();
      try {
        await action();
      } finally {
        _writeOperations++;
        _writeDurationMs += watch.elapsedMilliseconds;
      }
    });
    return _writes;
  }
}
