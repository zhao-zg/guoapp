part of 'local_store.dart';

extension LocalStoreSettings on LocalStore {
  Future<void> setSourceEnabled(String source, bool enabled) {
    if (!SourceSite.isAvailable(source)) {
      return Future.error(StateError(tr('站源无效')));
    }
    final epoch = _epoch;
    return _queue(() async {
      _requireAdmin();
      if (epoch != _epoch) throw StateError(tr('当前用户已变更，请重试'));
      final switches = {..._map(_settings['sourceSwitches']), source: enabled};
      await _saveSettings({..._settings, 'sourceSwitches': switches});
    });
  }

  Future<void> setSourcesEnabled(Iterable<String> sources, bool enabled) {
    final valid = [
      for (final source in sources)
        if (SourceSite.isAvailable(source)) source,
    ];
    if (valid.isEmpty) return Future.value();
    final epoch = _epoch;
    return _queue(() async {
      _requireAdmin();
      if (epoch != _epoch) throw StateError(tr('当前用户已变更，请重试'));
      final switches = {
        ..._map(_settings['sourceSwitches']),
        for (final source in valid) source: enabled,
      };
      await _saveSettings({..._settings, 'sourceSwitches': switches});
    });
  }

  List<String> get sourceOrder =>
      _list(_settings['sourceOrder']).whereType<String>().toList();

  Future<void> setSourceOrder(List<String> order) {
    if (order.any((id) => !validSourceId(id))) {
      return Future.error(StateError(tr('站源无效')));
    }
    final epoch = _epoch;
    return _queue(() async {
      _requireAdmin();
      if (epoch != _epoch) throw StateError(tr('当前用户已变更，请重试'));
      final merged = {...order, ...sourceOrder}.take(100).toList();
      await _saveSettings({..._settings, 'sourceOrder': merged});
    });
  }

  String get displayMode {
    final value = _settings['displayMode'];
    return _displayModes.contains(value) ? value as String : 'auto';
  }

  String get themeMode {
    final value = _settings['themeMode'];
    return _themeModes.contains(value) ? value as String : 'system';
  }

  String get language {
    final value = _settings['language'];
    return _languages.contains(value) ? value as String : 'zh';
  }

  bool get followSystemColor => _backupFlag('followSystemColor');
  ThemeColor get themeColor =>
      ThemeColor.byName(_settings['themeColor']) ?? ThemeColor.orange;
  bool get desktopSidebar => preferences.getBool('desktopSidebar') ?? false;
  bool get sideBarExpanded => preferences.getBool('sideBarExpanded') ?? true;
  PageAnimation get pageAnimation =>
      PageAnimation.values.asNameMap()[preferences.getString(
        'pageAnimation',
      )] ??
      PageAnimation.defaultMode;
  bool get playerWide => preferences.getBool('playerWide') ?? false;
  double get playerVolume => preferences.getDouble('playerVolume') ?? 100;
  ({double left, double top, double extent})? get miniWindow {
    final values = preferences
        .getString('miniWindow')
        ?.split(',')
        .map(double.tryParse)
        .toList();
    if (values == null || values.length != 3 || values.contains(null)) {
      return null;
    }
    return (left: values[0]!, top: values[1]!, extent: values[2]!);
  }

  bool get televisionKeyboard => _backupFlag('televisionKeyboard');
  bool get historyTab => _backupFlag('historyTab');
  bool get exploreBanner => _backupFlag('exploreBanner');
  bool get pureBlack => _backupFlag('pureBlack');
  DockPreferences get dockPreferences =>
      _cachedDock ??= DockPreferences.fromJson(_map(_settings['dock']));
  HeaderPreferences get headerPreferences =>
      _cachedHeader ??= HeaderPreferences.fromJson(_map(_settings['header']));
  bool get translateContent => _backupFlag('translateContent');
  bool get adultContent => _backupFlag('adultContent');
  bool get blurCoversButton => _backupFlag('blurCoversButton');
  String get blurCoversLaunch => switch (_settings['blurCoversLaunch']) {
    final String mode when coverBlurLaunchModes.containsKey(mode) => mode,
    _ => switch (_settings['blurCoversOnLaunch']) {
      true => 'all',
      false => 'off',
      _ => 'adult',
    },
  };
  bool get blurAllCovers => _backupFlag('blurAllCovers');
  bool get checkUpdates => _backupFlag('checkUpdates');
  bool get prereleaseUpdates => _backupFlag('prereleaseUpdates');
  bool get autoExport => _backupFlag('exportAfterDownload');
  bool get deleteAfterAutoExport => _backupFlag('deleteAfterAutoExport');
  bool get deleteAfterManualExport => _backupFlag('deleteAfterManualExport');
  bool get shareUsage => _backupFlag('shareUsage');
  int get acceptedTerms => switch (_settings['acceptedTerms']) {
    final int version => version,
    _ => 0,
  };
  String get ignoredUpdate => switch (_settings['ignoredUpdate']) {
    final String version => version,
    _ => '',
  };

  String get incognitoBrowse {
    if (locked) return 'off';
    final value = _userSettings['incognitoBrowse'];
    return value is String && incognitoBrowseModes.containsKey(value)
        ? value
        : 'off';
  }

  bool isIncognito(String source) => switch (incognitoBrowse) {
    'all' => true,
    'adult' => SourceSite.isAdult(source),
    _ => false,
  };

  String get source {
    if (locked) return '';
    final transient = _incognitoSource;
    if (transient != null && allowsBrowsing(transient)) return transient;
    final value = _userSettings['source'];
    final saved = value is String && allowsBrowsing(value) ? value : null;
    if (saved != null &&
        !(incognitoBrowse == 'adult' && SourceSite.isAdult(saved))) {
      return saved;
    }
    if (incognitoBrowse == 'adult') {
      final safe = browseSources.where((site) => !site.adult).firstOrNull?.id;
      if (safe != null) return safe;
    }
    return browseSources.firstOrNull?.id ?? '';
  }

  DownloadPreferences get downloadPreferences {
    if (locked) return const DownloadPreferences();
    if (_cachedDownload case final cached?) return cached;
    try {
      return _cachedDownload = DownloadPreferences.fromJson(
        Map<String, dynamic>.from(_userSettings['downloadPreferences'] as Map),
      );
    } catch (_) {
      return _cachedDownload = const DownloadPreferences();
    }
  }

  PlaybackPreferences get playbackPreferences {
    if (locked) return const PlaybackPreferences();
    if (_cachedPlayback case final cached?) return cached;
    try {
      return _cachedPlayback = PlaybackPreferences.fromJson(
        Map<String, dynamic>.from(_userSettings['playback'] as Map),
      );
    } catch (_) {
      return _cachedPlayback = const PlaybackPreferences();
    }
  }

  List<String> get recentSearches {
    if (locked) return const [];
    return _list(
      _userSettings['recentSearches'],
    ).whereType<String>().take(webDavMaxRecentSearches).toList();
  }

  DramaSkipRange dramaSkip(String dramaId) {
    if (locked || dramaId.isEmpty) return DramaSkipRange.none;
    final raw = _userSettings['dramaSkips'];
    if (raw is! Map) return DramaSkipRange.none;
    final entry = raw[dramaId];
    if (entry is! Map) return DramaSkipRange.none;
    try {
      return DramaSkipRange.fromJson(Map<String, dynamic>.from(entry));
    } catch (_) {
      return DramaSkipRange.none;
    }
  }

  Future<void> setDramaSkip(
    String dramaId,
    DramaSkipRange range, {
    String source = '',
  }) {
    final epoch = _epoch;
    return _queue(() async {
      if (locked || epoch != _epoch) throw StateError(tr('当前用户已变更，请重试'));
      if (dramaId.isEmpty) return;
      if (source.isNotEmpty && isIncognito(source)) return;
      final clean = range.normalized();
      final next = <String, Map<String, int>>{};
      if (!clean.isEmpty) next[dramaId] = clean.toJson();
      final existing = _cleanDramaSkips(_userSettings['dramaSkips']);
      for (final entry in existing.entries) {
        if (entry.key == dramaId) continue;
        if (next.length >= dramaSkipMaxEntries) break;
        next[entry.key] = entry.value;
      }
      final settings = {..._userSettings, 'dramaSkips': next};
      await _write(_userFile(_current, 'settings'), settings);
      _userSettings = settings;
      _notify();
    });
  }

  Future<void> rememberSearch(String text, {String source = ''}) {
    final query = text.trim();
    if (query.isEmpty || query.runes.length > webDavMaxSearchRunes) {
      return Future.value();
    }
    final epoch = _epoch;
    return _queue(() async {
      final incognito = source.isNotEmpty
          ? isIncognito(source)
          : incognitoBrowse == 'all';
      if (locked || incognito || epoch != _epoch) return;
      final key = recentSearchKey(query);
      final entries = [
        query,
        ...recentSearches.where((entry) => recentSearchKey(entry) != key),
      ].take(webDavMaxRecentSearches).toList();
      final settings = {..._userSettings, 'recentSearches': entries};
      await _write(_userFile(_current, 'settings'), settings);
      _userSettings = settings;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final maxUpdated = _syncMeta.searchUpdatedAt.values.fold(
        _syncMeta.searchClearedAt,
        (prev, value) => value > prev ? value : prev,
      );
      final updatedAt = nowMs > maxUpdated ? nowMs : maxUpdated + 1;
      final searchUpdated = Map<String, int>.of(_syncMeta.searchUpdatedAt);
      final searchDeleted = Map<String, int>.of(_syncMeta.searchDeletedAt);
      searchUpdated[key] = updatedAt;
      searchDeleted.remove(key);
      await _saveSyncMeta(
        _syncMeta.copyWith(
          searchUpdatedAt: searchUpdated,
          searchDeletedAt: searchDeleted,
        ),
      );
      _notify();
      _notifySync();
    });
  }

  Future<void> clearRecentSearches() {
    final epoch = _epoch;
    return _queue(() async {
      if (locked || epoch != _epoch) throw StateError(tr('当前用户已变更，请重试'));
      final settings = {..._userSettings, 'recentSearches': const <String>[]};
      await _write(_userFile(_current, 'settings'), settings);
      _userSettings = settings;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final maxExisting = _syncMeta.searchUpdatedAt.values.fold(
        _syncMeta.searchClearedAt,
        (prev, value) => value > prev ? value : prev,
      );
      final clearedAt = nowMs > maxExisting ? nowMs : maxExisting + 1;
      await _saveSyncMeta(
        _syncMeta.copyWith(
          searchUpdatedAt: const {},
          searchDeletedAt: const {},
          searchClearedAt: clearedAt,
        ),
      );
      _notify();
      _notifySync();
    });
  }

  Future<void> forgetSearch(String query) {
    final epoch = _epoch;
    return _queue(() async {
      if (locked || epoch != _epoch) throw StateError(tr('当前用户已变更，请重试'));
      final current = recentSearches;
      final entries = [
        for (final entry in current)
          if (entry != query) entry,
      ];
      if (entries.length == current.length) return;
      final settings = {..._userSettings, 'recentSearches': entries};
      await _write(_userFile(_current, 'settings'), settings);
      _userSettings = settings;
      final trimmed = query.trim();
      if (trimmed.isNotEmpty) {
        final key = recentSearchKey(trimmed);
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final searchUpdated = Map<String, int>.of(_syncMeta.searchUpdatedAt);
        final searchDeleted = Map<String, int>.of(_syncMeta.searchDeletedAt);
        final prevAt = searchUpdated.remove(key) ?? 0;
        searchDeleted[key] = nowMs > prevAt ? nowMs : prevAt + 1;
        await _saveSyncMeta(
          _syncMeta.copyWith(
            searchUpdatedAt: searchUpdated,
            searchDeletedAt: searchDeleted,
          ),
        );
      }
      _notify();
      _notifySync();
    });
  }

  Future<void> setForceLogin(bool value) => _queue(() async {
    _requireAdmin();
    await _saveUsers(_profiles, _current, value);
    _forceLogin = value;
    _notify();
  });

  Future<void> setSource(String value) {
    if (!allowsSource(value)) {
      return Future.error(StateError(tr('当前用户没有此站源权限')));
    }
    final epoch = _epoch;
    return _queue(() async {
      if (locked || epoch != _epoch) throw StateError(tr('当前用户已变更，请重试'));
      if (!allowsSource(value)) throw StateError(tr('当前用户没有此站源权限'));
      if (isIncognito(value)) {
        _incognitoSource = value;
        _notify();
        return;
      }
      final settings = {..._userSettings, 'source': value};
      await _write(_userFile(_current, 'settings'), settings);
      _userSettings = settings;
      _incognitoSource = null;
      if (!SourceSite.isAdult(value)) _lastNonAdultSource = value;
      _notify();
    });
  }

  Future<void> setIncognitoBrowse(String value) {
    if (!incognitoBrowseModes.containsKey(value)) return Future.value();
    final epoch = _epoch;
    return _queue(() async {
      if (locked || epoch != _epoch) throw StateError(tr('当前用户已变更，请重试'));
      final settings = {..._userSettings, 'incognitoBrowse': value};
      var nextTransient = _incognitoSource;
      if (value == 'adult') {
        final saved = _userSettings['source'];
        if (saved is String && SourceSite.isAdult(saved)) {
          final fallback =
              _lastNonAdultSource != null &&
                  allowsSource(_lastNonAdultSource!) &&
                  !SourceSite.isAdult(_lastNonAdultSource!)
              ? _lastNonAdultSource
              : sources.where((site) => !site.adult).firstOrNull?.id;
          if (fallback != null) {
            settings['source'] = fallback;
            if (nextTransient == null && allowsSource(saved)) {
              nextTransient = saved;
            }
          }
        }
      }
      await _write(_userFile(_current, 'settings'), settings);
      _userSettings = settings;
      _incognitoSource =
          nextTransient != null &&
              allowsSource(nextTransient) &&
              isIncognito(nextTransient)
          ? nextTransient
          : null;
      _notify();
    });
  }

  Future<void> setDisplayMode(String value) => _displayModes.contains(value)
      ? _setting('displayMode', value)
      : Future.value();
  Future<void> setThemeMode(String value) => _themeModes.contains(value)
      ? _setting('themeMode', value)
      : Future.value();
  Future<void> setLanguage(String value) =>
      _languages.contains(value) ? _setting('language', value) : Future.value();
  Future<void> setFollowSystemColor(bool value) =>
      _setting('followSystemColor', value);
  Future<void> setThemeColor(ThemeColor value, {bool usePreset = false}) =>
      _queue(
        () => _saveSettings({
          ..._settings,
          'themeColor': value.name,
          if (usePreset) 'followSystemColor': false,
        }),
      );
  Future<void> setDesktopSidebar(bool value) => _queue(() async {
    await preferences.setBool('desktopSidebar', value);
    _notify();
  });
  Future<void> setSideBarExpanded(bool value) => _queue(() async {
    await preferences.setBool('sideBarExpanded', value);
    _notify();
  });
  Future<void> setPageAnimation(PageAnimation value) => _queue(() async {
    await preferences.setString('pageAnimation', value.name);
    _notify();
  });
  Future<void> setPlayerWide(bool value) => _queue(() async {
    await preferences.setBool('playerWide', value);
    _notify();
  });
  Future<void> setPlayerVolume(double value) =>
      _queue(() => preferences.setDouble('playerVolume', value));
  Future<void> setMiniWindow(
    ({double left, double top, double extent}) value,
  ) => _queue(
    () => preferences.setString(
      'miniWindow',
      '${value.left},${value.top},${value.extent}',
    ),
  );
  Future<void> setTelevisionKeyboard(bool value) =>
      _setting('televisionKeyboard', value);
  Future<void> setHistoryTab(bool value) => _setting('historyTab', value);
  Future<void> setExploreBanner(bool value) => _setting('exploreBanner', value);
  Future<void> setPureBlack(bool value) => _setting('pureBlack', value);
  Future<void> setDockPreferences(DockPreferences value) =>
      _setting('dock', value.toJson());
  Future<void> setHeaderPreferences(HeaderPreferences value) =>
      _setting('header', value.toJson());
  Future<void> setTranslateContent(bool value) =>
      _setting('translateContent', value);
  Future<void> setAdultContent(bool value) => _setting('adultContent', value);
  Future<void> setBlurCoversButton(bool value) =>
      _setting('blurCoversButton', value);
  Future<void> setBlurCoversLaunch(String value) =>
      coverBlurLaunchModes.containsKey(value)
      ? _setting('blurCoversLaunch', value)
      : Future.value();
  Future<void> setBlurAllCovers(bool value) => _setting('blurAllCovers', value);
  Future<void> setCheckUpdates(bool value) => _setting('checkUpdates', value);
  Future<void> setPrereleaseUpdates(bool value) =>
      _setting('prereleaseUpdates', value);
  Future<void> setAutoExport(bool value) =>
      _setting('exportAfterDownload', value);
  Future<void> setDeleteAfterAutoExport(bool value) =>
      _setting('deleteAfterAutoExport', value);
  Future<void> setDeleteAfterManualExport(bool value) =>
      _setting('deleteAfterManualExport', value);
  Future<void> setShareUsage(bool value) => _setting('shareUsage', value);
  Future<void> setAcceptedTerms(int version) =>
      _setting('acceptedTerms', version);
  Future<void> setIgnoredUpdate(String version) =>
      _setting('ignoredUpdate', version);
  Future<void> setPlaybackPreferences(PlaybackPreferences value) {
    PlaybackPreferences.fromJson(value.toJson());
    return _userSetting('playback', value.toJson());
  }

  Future<void> setDownloadPreferences(DownloadPreferences value) {
    DownloadPreferences.fromJson(value.toJson());
    return _userSetting('downloadPreferences', value.toJson());
  }
}
