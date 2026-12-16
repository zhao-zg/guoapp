part of 'local_store.dart';

extension LocalStoreLibrary on LocalStore {
  Map<String, FollowCheck> get followChecks => Map.of(_followChecks);

  Future<void> saveFollowChecks(
    Map<String, FollowCheck> checks, {
    required int epoch,
  }) => _queue(() async {
    if (locked || epoch != _epoch) return;
    final kept = {
      for (final entry in _followChecks.entries)
        if (_favorites[entry.key] case final drama?
            when isIncognito(drama.source))
          entry.key: entry.value,
      for (final entry in checks.entries)
        if (_favorites[entry.key] case final drama?
            when !isIncognito(drama.source))
          entry.key: entry.value,
    };
    await _write(_userFile(_current, 'followChecks'), {
      for (final entry in kept.entries) entry.key: entry.value.toJson(),
    });
    _followChecks = kept;
  });

  List<WatchEntry> get history {
    _ensureSourceCacheCurrent();
    return _cachedHistory ??= List.unmodifiable(
      _history.values
          .where((entry) => allowsSource(entry.drama.source))
          .toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)),
    );
  }

  List<Drama> get favorites {
    _ensureSourceCacheCurrent();
    return _cachedFavorites ??= List.unmodifiable(
      _favorites.values
          .where((drama) => allowsSource(drama.source))
          .toList()
          .reversed,
    );
  }

  WatchEntry? watched(String id) {
    final entry = _history[id];
    return entry != null && allowsSource(entry.drama.source) ? entry : null;
  }

  bool isFavorite(String id) =>
      _favorites[id] != null && allowsSource(_favorites[id]!.source);
  FollowState? following(String id) =>
      isFavorite(id) ? _followStates[id] : null;

  List<LiveMark> get liveFavorites => List.unmodifiable(
    _liveFavorites.values.where((mark) => allowsSource(mark.source)).toList(),
  );

  List<LiveMark> get liveRecent => List.unmodifiable(
    _liveRecent.where((mark) => allowsSource(mark.source)).take(20).toList(),
  );

  bool isLiveFavorite(String source, String id) =>
      _liveFavorites['$source:$id'] != null;

  Future<void> toggleLiveFavorite(LiveMark mark) {
    final epoch = _epoch;
    return _queue(() async {
      if (!allowsSource(mark.source) || epoch != _epoch) return;
      final favorites = Map<String, LiveMark>.of(_liveFavorites);
      final deleted = Map<String, int>.of(_liveDeletedAt);
      final now = DateTime.now().millisecondsSinceEpoch;
      if (favorites.remove(mark.key) == null) {
        if (favorites.length >= 500) {
          throw StateError(tr('收藏频道已达上限，请先整理'));
        }
        favorites[mark.key] = mark.copyWith(at: now);
        deleted.remove(mark.key);
      } else {
        deleted[mark.key] = now;
      }
      await _saveLive(favorites, _liveRecent, deleted);
    });
  }

  Future<void> recordLiveRecent(LiveMark mark) {
    final epoch = _epoch;
    return _queue(() async {
      if (!allowsSource(mark.source) || epoch != _epoch) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      final recent = [
        mark.copyWith(at: now),
        for (final item in _liveRecent)
          if (item.key != mark.key) item,
      ].take(20).toList();
      await _saveLive(_liveFavorites, recent, _liveDeletedAt);
    });
  }

  Future<void> clearLiveRecent() {
    final epoch = _epoch;
    return _queue(() async {
      if (epoch != _epoch) return;
      await _saveLive(_liveFavorites, const [], _liveDeletedAt);
    });
  }

  Future<void> toggleFavorite(Drama drama) {
    final epoch = _epoch;
    return _queue(() async {
      if (!allowsSource(drama.source) || epoch != _epoch) return;
      final entries = Map.of(_favorites);
      final states = Map.of(_followStates);
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final favUpdated = Map<String, int>.of(_syncMeta.favoriteUpdatedAt);
      final favDeleted = Map<String, int>.of(_syncMeta.favoriteDeletedAt);
      if (entries.containsKey(drama.id)) {
        entries.remove(drama.id);
        states.remove(drama.id);
        favUpdated.remove(drama.id);
        favDeleted[drama.id] = nowMs;
      } else {
        if (entries.length >= 20000) throw StateError(tr('追剧数量已达上限，请先整理追剧'));
        entries[drama.id] = drama;
        states[drama.id] = FollowState.initial(drama);
        favUpdated[drama.id] = nowMs;
        favDeleted.remove(drama.id);
        for (final entry in states.entries.toList()) {
          if (entry.key == drama.id) continue;
          final pruned = entry.value.removeSeriesSeason(drama.id);
          if (!identical(pruned, entry.value)) states[entry.key] = pruned;
        }
      }
      await _saveFavorites(entries, states);
      await _saveSyncMeta(
        _syncMeta.copyWith(
          favoriteUpdatedAt: favUpdated,
          favoriteDeletedAt: favDeleted,
        ),
      );
      _notify();
      _notifySync(immediate: true);
    });
  }

  Future<Set<String>> profilesFollowing(String dramaId) async {
    await _writes.catchError((Object _) {});
    await _flushPendingWrites();
    _requireAdmin();
    final followed = <String>{};
    for (final profile in _profiles) {
      if (profile.admin) continue;
      for (final row in _rows((await _readFavorites(profile.id)).favorites)) {
        try {
          if (Drama.fromJson(row).id == dramaId) {
            followed.add(profile.id);
            break;
          }
        } catch (_) {}
      }
    }
    return followed;
  }

  Future<void> setFavoriteForProfile(
    String profileId,
    Drama drama, {
    required bool following,
  }) => _queue(() async {
    _requireAdmin();
    final target = _profiles
        .where((profile) => !profile.admin && profile.id == profileId)
        .firstOrNull;
    if (target == null) throw StateError(tr('用户不存在'));
    if (following &&
        (!SourceSite.isAvailable(drama.source) ||
            !sourceEnabled(drama.source) ||
            !target.allows(drama.source))) {
      throw StateError(tr('该用户未开放此站源'));
    }
    final collection = await _readFavorites(target.id);
    final entries = <String, Drama>{};
    for (final row in _rows(collection.favorites)) {
      try {
        final item = Drama.fromJson(row);
        entries[item.id] = item;
      } catch (_) {}
    }
    final rawStates = collection.states;
    final states = <String, FollowState>{};
    for (final item in entries.values) {
      try {
        states[item.id] = FollowState.fromJson(
          Map<String, dynamic>.from(rawStates[item.id] as Map),
        );
      } catch (_) {
        states[item.id] = FollowState.initial(item);
      }
    }
    SyncMeta meta;
    try {
      meta = SyncMeta.fromJson(
        await _readFile(_userFile(target.id, 'syncMeta')),
      );
    } catch (_) {
      meta = const SyncMeta();
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final favUpdated = Map<String, int>.of(meta.favoriteUpdatedAt);
    final favDeleted = Map<String, int>.of(meta.favoriteDeletedAt);
    if (following) {
      if (!entries.containsKey(drama.id) && entries.length >= 20000) {
        throw StateError(tr('追剧数量已达上限，请先整理追剧'));
      }
      entries[drama.id] = drama;
      states.putIfAbsent(drama.id, () => FollowState.initial(drama));
      favUpdated[drama.id] = nowMs;
      favDeleted.remove(drama.id);
      for (final entry in states.entries.toList()) {
        if (entry.key == drama.id) continue;
        final pruned = entry.value.removeSeriesSeason(drama.id);
        if (!identical(pruned, entry.value)) states[entry.key] = pruned;
      }
    } else {
      entries.remove(drama.id);
      states.remove(drama.id);
      favUpdated.remove(drama.id);
      favDeleted[drama.id] = nowMs;
    }
    final pruned = meta
        .copyWith(favoriteUpdatedAt: favUpdated, favoriteDeletedAt: favDeleted)
        .prune(activeFavoriteIds: entries.keys.toSet());
    await _write(_userFile(target.id, 'favorites'), {
      'favorites': [for (final item in entries.values) item.toJson()],
      'followStates': {
        for (final entry in states.entries) entry.key: entry.value.toJson(),
      },
    });
    await _write(_userFile(target.id, 'syncMeta'), pruned.toJson());
  });

  Future<void> removeFavorites(Set<String> ids) {
    final epoch = _epoch;
    return _queue(() async {
      if (epoch != _epoch) return;
      final removed = {
        for (final id in ids)
          if (_favorites[id] case final drama? when allowsSource(drama.source))
            id,
      };
      if (removed.isEmpty) return;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final favUpdated = Map<String, int>.of(_syncMeta.favoriteUpdatedAt)
        ..removeWhere((id, _) => removed.contains(id));
      final favDeleted = Map<String, int>.of(_syncMeta.favoriteDeletedAt);
      for (final id in removed) {
        favDeleted[id] = nowMs;
      }
      await _saveFavorites(
        Map.of(_favorites)..removeWhere((id, _) => removed.contains(id)),
        Map.of(_followStates)..removeWhere((id, _) => removed.contains(id)),
      );
      await _saveSyncMeta(
        _syncMeta.copyWith(
          favoriteUpdatedAt: favUpdated,
          favoriteDeletedAt: favDeleted,
        ),
      );
      _notify();
      _notifySync(immediate: true);
    });
  }

  Future<void> markUpdatesRead(String id) => markUpdatesReadBatch([id]);

  Future<void> markUpdatesReadBatch(Iterable<String> ids) {
    final epoch = _epoch;
    final targets = ids.toSet();
    return _queue(() async {
      if (locked || epoch != _epoch || targets.isEmpty) return;
      final states = Map.of(_followStates);
      var changed = false;
      for (final id in targets) {
        if (!isFavorite(id)) continue;
        final favorite = _favorites[id];
        final current = states[id];
        if (favorite == null ||
            current == null ||
            isIncognito(favorite.source)) {
          continue;
        }
        final marked = current.markRead();
        if (!_sameFollowState(marked, current)) {
          states[id] = marked;
          changed = true;
        }
      }
      if (!changed) return;
      await _saveFavorites(_favorites, states);
      _notify();
      _notifySync(immediate: true);
    });
  }

  Future<void> observeFollowSeasons(
    String id,
    List<DramaSeason> seasons, {
    bool? baseline,
  }) => observeFollowSeasonsBatch({id: seasons}, baseline: baseline);

  Future<void> observeFollowSeasonsBatch(
    Map<String, List<DramaSeason>> batches, {
    bool? baseline,
  }) {
    final epoch = _epoch;
    final copied = Map<String, List<DramaSeason>>.of(batches);
    return _queue(() async {
      if (locked || epoch != _epoch) return;
      final expanded = Map<String, List<DramaSeason>>.of(copied);
      for (final list in copied.values) {
        if (list.length < 2) continue;
        for (final season in list) {
          final id = season.drama.id;
          if (_favorites.containsKey(id) && !expanded.containsKey(id)) {
            expanded[id] = list;
          }
        }
      }
      final states = Map.of(_followStates);
      final favoriteIds = _favorites.keys.toSet();
      final watchedIds = _history.keys.toSet();
      var changed = false;
      for (final entry in expanded.entries) {
        final favorite = _favorites[entry.key];
        final current = states[entry.key];
        if (favorite == null ||
            current == null ||
            !allowsSource(favorite.source) ||
            isIncognito(favorite.source)) {
          continue;
        }
        final updated = current.observeSeasons(
          anchorId: entry.key,
          seasons: entry.value,
          favoriteIds: favoriteIds,
          watchedIds: watchedIds,
          baseline: baseline,
        );
        if (!identical(updated, current)) {
          states[entry.key] = updated;
          changed = true;
        }
      }
      if (!changed) return;
      await _saveFavorites(_favorites, states);
      _notify();
      _notifySync(immediate: false);
    });
  }

  Future<void> saveWatch(WatchEntry entry, {bool quiet = false}) {
    final epoch = _epoch;
    return _queue(() async {
      if (!allowsSource(entry.drama.source) ||
          isIncognito(entry.drama.source) ||
          epoch != _epoch) {
        return;
      }
      final id = entry.drama.id;
      final latest = _history.values.firstOrNull;
      final previous = _history[id]?.drama;
      final current = previous == null
          ? entry
          : WatchEntry(
              drama: previous.merge(entry.drama),
              episode: entry.episode,
              position: entry.position,
              duration: entry.duration,
              updatedAt: entry.updatedAt,
            );
      final sorted = [
        for (final other in _history.values)
          if (other.drama.id != id) other,
        current,
      ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      await _saveHistory(sorted.take(300), flush: !quiet);
      if (_syncMeta.historyDeletedAt.containsKey(id)) {
        final historyDeleted = Map<String, int>.of(_syncMeta.historyDeletedAt)
          ..remove(id);
        await _saveSyncMeta(
          _syncMeta.copyWith(historyDeletedAt: historyDeleted),
        );
      }
      var changed =
          !quiet ||
          latest == null ||
          latest.drama.id != id ||
          latest.episode != current.episode ||
          !_sameDrama(latest.drama, current.drama);
      var favorites = _favorites;
      var states = _followStates;
      if (states[id] case final following?) {
        final state = following.observe(current.drama);
        if (!_sameFollowState(state, following)) {
          states = Map.of(states)..[id] = state;
        }
        final favorite = _favorites[id]!;
        final merged = favorite.merge(current.drama);
        if (!_sameDrama(merged, favorite)) {
          favorites = Map.of(_favorites)..[id] = merged;
        }
      }
      for (final item in states.entries.toList()) {
        if (item.key == id) continue;
        final marked = item.value.markSeriesSeasonRead(id);
        if (!identical(marked, item.value)) {
          if (identical(states, _followStates)) states = Map.of(states);
          states[item.key] = marked;
        }
      }
      if (!identical(states, _followStates) ||
          !identical(favorites, _favorites)) {
        await _saveFavorites(favorites, states);
        changed = true;
      }
      if (changed) _notify();
      _notifySync(immediate: !quiet);
    });
  }

  Future<void> clearHistory() {
    final epoch = _epoch;
    return _queue(() async {
      if (locked || epoch != _epoch) return;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final clearedAt = nowMs > _syncMeta.historyClearedAt
          ? nowMs
          : _syncMeta.historyClearedAt;
      await _saveHistory(const []);
      await _saveSyncMeta(
        _syncMeta.copyWith(
          historyClearedAt: clearedAt,
          historyDeletedAt: const {},
        ),
      );
      _notify();
      _notifySync(immediate: true);
    });
  }

  Future<void> removeHistory(Set<String> ids) {
    final epoch = _epoch;
    return _queue(() async {
      if (epoch != _epoch) return;
      final removed = {
        for (final id in ids)
          if (_history[id] case final entry?
              when allowsSource(entry.drama.source))
            id,
      };
      if (removed.isEmpty) return;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final historyDeleted = Map<String, int>.of(_syncMeta.historyDeletedAt);
      for (final id in removed) {
        historyDeleted[id] = nowMs;
      }
      await _saveHistory(
        _history.values.where((entry) => !removed.contains(entry.drama.id)),
      );
      await _saveSyncMeta(_syncMeta.copyWith(historyDeletedAt: historyDeleted));
      _notify();
      _notifySync(immediate: true);
    });
  }

  Future<void> refreshDrama(Drama drama) => refreshDramas([drama]);

  Future<void> refreshDramas(Iterable<Drama> dramas) {
    final epoch = _epoch;
    final updates = dramas.toList();
    return _queue(() async {
      if (locked || epoch != _epoch) return;
      Map<String, Drama>? favorites;
      Map<String, WatchEntry>? history;
      Map<String, FollowState>? states;
      for (final drama in updates) {
        if (!allowsSource(drama.source) || isIncognito(drama.source)) continue;
        if ((favorites?[drama.id] ?? _favorites[drama.id])
            case final favorite?) {
          final merged = favorite.merge(drama);
          if (!_sameDrama(merged, favorite)) {
            (favorites ??= Map.of(_favorites))[drama.id] = merged;
          }
          final previousState = states?[drama.id] ?? _followStates[drama.id]!;
          final nextState = previousState.observe(merged);
          if (!_sameFollowState(nextState, previousState)) {
            (states ??= Map.of(_followStates))[drama.id] = nextState;
          }
        }
        if ((history?[drama.id] ?? _history[drama.id]) case final watched?) {
          final merged = watched.drama.merge(drama);
          if (!_sameDrama(merged, watched.drama)) {
            (history ??= Map.of(_history))[drama.id] = WatchEntry(
              drama: merged,
              episode: watched.episode,
              position: watched.position,
              duration: watched.duration,
              updatedAt: watched.updatedAt,
            );
          }
        }
      }
      if (favorites == null && history == null && states == null) return;
      if (favorites != null || states != null) {
        await _saveFavorites(favorites ?? _favorites, states ?? _followStates);
      }
      if (history != null) await _saveHistory(history.values);
      _notify();
      _notifySync(immediate: false);
    });
  }
}
