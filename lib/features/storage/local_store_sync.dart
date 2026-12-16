part of 'local_store.dart';

extension LocalStoreSync on LocalStore {
  Future<SyncSnapshot> exportSyncSnapshot() async {
    await _writes.catchError((Object _) {});
    await _flushPendingWrites();
    if (locked) throw StateError(tr('当前用户已锁定，无法同步'));
    final history = _history.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return SyncSnapshot(
      history: history,
      favorites: _favorites.values.toList(),
      followStates: Map<String, FollowState>.of(_followStates),
      recentSearches: recentSearches,
      liveFavorites: _liveFavorites.values.toList(),
      liveRecent: _liveRecent,
      liveDeletedAt: Map<String, int>.of(_liveDeletedAt),
      meta: _syncMeta,
      updatedAt: DateTime.now(),
    );
  }

  Future<bool> applySyncSnapshot(
    SyncSnapshot snapshot, {
    required int epoch,
  }) async {
    var applied = false;
    await _queue(() async {
      if (locked || epoch != _epoch) return;
      final favorites = {
        for (final drama in snapshot.favorites) drama.id: drama,
      };
      final states = <String, FollowState>{
        for (final drama in snapshot.favorites)
          drama.id:
              snapshot.followStates[drama.id] ?? FollowState.initial(drama),
      };
      final history = snapshot.history.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      final searches = snapshot.recentSearches
          .take(webDavMaxRecentSearches)
          .toList();
      final activeSearchKeys = {
        for (final entry in searches)
          if (entry.trim().isNotEmpty) recentSearchKey(entry),
      };
      final prunedMeta = snapshot.meta.prune(
        activeFavoriteIds: favorites.keys.toSet(),
        activeSearchKeys: activeSearchKeys,
      );
      final nextUserSettings = {..._userSettings, 'recentSearches': searches};
      await _write(_userFile(_current, 'favorites'), {
        'favorites': [for (final drama in favorites.values) drama.toJson()],
        'followStates': {
          for (final entry in states.entries) entry.key: entry.value.toJson(),
        },
      });
      await _write(_userFile(_current, 'history'), [
        for (final entry in history.take(webDavMaxHistory)) entry.toJson(),
      ]);
      await _write(_userFile(_current, 'settings'), nextUserSettings);
      await _write(_userFile(_current, 'syncMeta'), prunedMeta.toJson());
      final liveFavorites = {
        for (final mark in snapshot.liveFavorites) mark.key: mark,
      };
      final liveRecent = snapshot.liveRecent.take(20).toList();
      await _write(_userFile(_current, 'live'), {
        'favorites': [for (final mark in liveFavorites.values) mark.toJson()],
        'recent': [for (final mark in liveRecent) mark.toJson()],
        if (snapshot.liveDeletedAt.isNotEmpty)
          'deleted': snapshot.liveDeletedAt,
      });
      _liveFavorites = liveFavorites;
      _liveRecent = List.unmodifiable(liveRecent);
      _liveDeletedAt = Map.of(snapshot.liveDeletedAt);
      _followStates
        ..clear()
        ..addAll(states);
      _favorites
        ..clear()
        ..addAll(favorites);
      _history
        ..clear()
        ..addEntries(
          history
              .take(webDavMaxHistory)
              .map((entry) => MapEntry(entry.drama.id, entry)),
        );
      _userSettings = nextUserSettings;
      _syncMeta = prunedMeta;
      applied = true;
      _notify();
    });
    return applied;
  }
}
