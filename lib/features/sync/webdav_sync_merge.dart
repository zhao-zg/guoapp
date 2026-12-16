part of 'webdav_sync_data.dart';

class SyncMergeResult {
  const SyncMergeResult({
    required this.merged,
    required this.localChanged,
    required this.remoteChanged,
  });

  final SyncSnapshot merged;
  final bool localChanged;
  final bool remoteChanged;
}

SyncMergeResult mergeSyncSnapshots(
  SyncSnapshot local,
  SyncSnapshot remote, {
  DateTime? now,
}) {
  final timestamp = now ?? DateTime.now();

  final clearedAt = max(
    local.meta.historyClearedAt,
    remote.meta.historyClearedAt,
  );
  final historyDeletedAt = _maxMap(
    local.meta.historyDeletedAt,
    remote.meta.historyDeletedAt,
  );
  final localHistory = {for (final e in local.history) e.drama.id: e};
  final remoteHistory = {for (final e in remote.history) e.drama.id: e};
  final historyIds = {...localHistory.keys, ...remoteHistory.keys};
  final mergedHistoryList = <WatchEntry>[];
  for (final id in historyIds) {
    final a = localHistory[id];
    final b = remoteHistory[id];
    final candidate = _pickWatchEntry(a, b);
    final entryMs = candidate.updatedAt.millisecondsSinceEpoch;
    final cutoff = max(clearedAt, historyDeletedAt[id] ?? 0);
    if (entryMs <= cutoff) continue;
    historyDeletedAt.remove(id);
    mergedHistoryList.add(candidate);
  }
  mergedHistoryList.sort((a, b) {
    final cmp = b.updatedAt.compareTo(a.updatedAt);
    return cmp != 0 ? cmp : a.drama.id.compareTo(b.drama.id);
  });
  if (mergedHistoryList.length > webDavMaxHistory) {
    mergedHistoryList.removeRange(webDavMaxHistory, mergedHistoryList.length);
  }
  final watchedIds = {for (final entry in mergedHistoryList) entry.drama.id};

  final localFavMap = <String, Drama>{};
  final localAddAt = <String, int>{};
  for (var i = 0; i < local.favorites.length; i++) {
    final drama = local.favorites[i];
    localFavMap[drama.id] = drama;
    localAddAt[drama.id] = local.meta.favoriteUpdatedAt[drama.id] ?? (i + 1);
  }
  final remoteFavMap = <String, Drama>{};
  final remoteAddAt = <String, int>{};
  for (var i = 0; i < remote.favorites.length; i++) {
    final drama = remote.favorites[i];
    remoteFavMap[drama.id] = drama;
    remoteAddAt[drama.id] = remote.meta.favoriteUpdatedAt[drama.id] ?? (i + 1);
  }
  final mergedFavDeleted = _maxMap(
    local.meta.favoriteDeletedAt,
    remote.meta.favoriteDeletedAt,
  );
  final favIds = {
    ...localFavMap.keys,
    ...remoteFavMap.keys,
    ...mergedFavDeleted.keys,
  };
  final mergedFavEntries = <({Drama drama, int addedAt})>[];
  final mergedFavUpdated = <String, int>{};
  for (final id in favIds) {
    final lDrama = localFavMap[id];
    final rDrama = remoteFavMap[id];
    final lAt = localAddAt[id] ?? 0;
    final rAt = remoteAddAt[id] ?? 0;
    final addAt = max(lAt, rAt);
    final delAt = mergedFavDeleted[id] ?? 0;
    if ((lDrama != null || rDrama != null) && addAt > delAt) {
      final Drama drama;
      if (lDrama != null && rDrama != null) {
        drama = rAt >= lAt ? lDrama.merge(rDrama) : rDrama.merge(lDrama);
      } else {
        drama = (lDrama ?? rDrama)!;
      }
      mergedFavEntries.add((drama: drama, addedAt: addAt));
      mergedFavUpdated[id] = addAt;
      mergedFavDeleted.remove(id);
    }
  }
  mergedFavEntries.sort((a, b) {
    final cmp = a.addedAt.compareTo(b.addedAt);
    return cmp != 0 ? cmp : a.drama.id.compareTo(b.drama.id);
  });
  if (mergedFavEntries.length > webDavMaxFavorites) {
    final dropped = mergedFavEntries.sublist(
      0,
      mergedFavEntries.length - webDavMaxFavorites,
    );
    for (final item in dropped) {
      mergedFavUpdated.remove(item.drama.id);
    }
    mergedFavEntries.removeRange(
      0,
      mergedFavEntries.length - webDavMaxFavorites,
    );
  }
  final mergedFavorites = [for (final item in mergedFavEntries) item.drama];
  final mergedFavoriteIds = {for (final drama in mergedFavorites) drama.id};

  final mergedStates = <String, FollowState>{};
  for (final drama in mergedFavorites) {
    final a = local.followStates[drama.id];
    final b = remote.followStates[drama.id];
    var state = switch ((a, b)) {
      (null, null) => FollowState.initial(drama),
      (final only?, null) || (null, final only?) => only,
      (final left?, final right?) => _mergeFollowState(left, right),
    };
    state = _normalizeFollowState(
      state,
      anchorId: drama.id,
      favoriteIds: mergedFavoriteIds,
      watchedIds: watchedIds,
    );
    mergedStates[drama.id] = state;
  }

  final searchClearedAt = max(
    local.meta.searchClearedAt,
    remote.meta.searchClearedAt,
  );
  final searchDeletedAt = _maxMap(
    local.meta.searchDeletedAt,
    remote.meta.searchDeletedAt,
  );
  final localSearches = <String, ({String query, int updatedAt})>{};
  for (var i = 0; i < local.recentSearches.length; i++) {
    final query = local.recentSearches[i].trim();
    if (query.isEmpty || query.runes.length > webDavMaxSearchRunes) continue;
    final key = recentSearchKey(query);
    localSearches.putIfAbsent(
      key,
      () => (
        query: query,
        updatedAt:
            local.meta.searchUpdatedAt[key] ??
            (local.recentSearches.length - i),
      ),
    );
  }
  final remoteSearches = <String, ({String query, int updatedAt})>{};
  for (var i = 0; i < remote.recentSearches.length; i++) {
    final query = remote.recentSearches[i].trim();
    if (query.isEmpty || query.runes.length > webDavMaxSearchRunes) continue;
    final key = recentSearchKey(query);
    remoteSearches.putIfAbsent(
      key,
      () => (
        query: query,
        updatedAt:
            remote.meta.searchUpdatedAt[key] ??
            (remote.recentSearches.length - i),
      ),
    );
  }
  final searchKeys = {...localSearches.keys, ...remoteSearches.keys};
  final mergedSearchEntries = <({String key, String query, int updatedAt})>[];
  final mergedSearchUpdated = <String, int>{};
  for (final key in searchKeys) {
    final l = localSearches[key];
    final r = remoteSearches[key];
    final ({String query, int updatedAt}) picked;
    if (l != null && r != null) {
      if (l.updatedAt != r.updatedAt) {
        picked = l.updatedAt > r.updatedAt ? l : r;
      } else {
        picked = l.query.compareTo(r.query) <= 0 ? l : r;
      }
    } else {
      picked = (l ?? r)!;
    }
    final cutoff = max(searchClearedAt, searchDeletedAt[key] ?? 0);
    if (picked.updatedAt <= cutoff) continue;
    searchDeletedAt.remove(key);
    mergedSearchEntries.add((
      key: key,
      query: picked.query,
      updatedAt: picked.updatedAt,
    ));
    mergedSearchUpdated[key] = picked.updatedAt;
  }
  mergedSearchEntries.sort((a, b) {
    final cmp = b.updatedAt.compareTo(a.updatedAt);
    return cmp != 0 ? cmp : a.query.compareTo(b.query);
  });
  if (mergedSearchEntries.length > webDavMaxRecentSearches) {
    for (final dropped in mergedSearchEntries.sublist(
      webDavMaxRecentSearches,
    )) {
      mergedSearchUpdated.remove(dropped.key);
    }
    mergedSearchEntries.removeRange(
      webDavMaxRecentSearches,
      mergedSearchEntries.length,
    );
  }
  final mergedRecentSearches = [
    for (final item in mergedSearchEntries) item.query,
  ];
  final mergedSearchKeys = {for (final item in mergedSearchEntries) item.key};

  final mergedMeta =
      SyncMeta(
        favoriteUpdatedAt: mergedFavUpdated,
        favoriteDeletedAt: mergedFavDeleted,
        historyDeletedAt: historyDeletedAt,
        historyClearedAt: clearedAt,
        searchUpdatedAt: mergedSearchUpdated,
        searchDeletedAt: searchDeletedAt,
        searchClearedAt: searchClearedAt,
      ).prune(
        now: timestamp,
        activeFavoriteIds: mergedFavoriteIds,
        activeSearchKeys: mergedSearchKeys,
      );

  final mergedLiveDeleted = _maxMap(local.liveDeletedAt, remote.liveDeletedAt);
  final liveCandidates = <String, LiveMark>{
    for (final mark in remote.liveFavorites) mark.key: mark,
    for (final mark in local.liveFavorites) mark.key: mark,
  };
  final mergedLiveFavorites = <LiveMark>[];
  for (final entry in liveCandidates.entries) {
    final mark = entry.value;
    if ((mergedLiveDeleted[entry.key] ?? 0) >= mark.at) continue;
    mergedLiveDeleted.remove(entry.key);
    mergedLiveFavorites.add(mark);
  }
  mergedLiveFavorites.sort((a, b) {
    final cmp = a.at.compareTo(b.at);
    return cmp != 0 ? cmp : a.key.compareTo(b.key);
  });
  if (mergedLiveFavorites.length > webDavMaxLiveFavorites) {
    mergedLiveFavorites.removeRange(
      0,
      mergedLiveFavorites.length - webDavMaxLiveFavorites,
    );
  }
  final mergedLiveRecent = <String, LiveMark>{};
  for (final mark in [...remote.liveRecent, ...local.liveRecent]) {
    final existing = mergedLiveRecent[mark.key];
    if (existing == null || mark.at > existing.at) {
      mergedLiveRecent[mark.key] = mark;
    }
  }
  final mergedLiveRecentList = mergedLiveRecent.values.toList()
    ..sort((a, b) {
      final cmp = b.at.compareTo(a.at);
      return cmp != 0 ? cmp : a.key.compareTo(b.key);
    });

  final merged = SyncSnapshot(
    history: mergedHistoryList,
    favorites: mergedFavorites,
    followStates: mergedStates,
    recentSearches: mergedRecentSearches,
    liveFavorites: mergedLiveFavorites,
    liveRecent: mergedLiveRecentList.take(20).toList(),
    liveDeletedAt: mergedLiveDeleted,
    meta: mergedMeta,
    updatedAt: timestamp,
  );

  final mergedCanonical = _canonicalPayload(merged);
  return SyncMergeResult(
    merged: merged,
    localChanged: _canonicalPayload(local) != mergedCanonical,
    remoteChanged: _canonicalPayload(remote) != mergedCanonical,
  );
}
