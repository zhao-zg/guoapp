part of 'webdav_sync_data.dart';

WatchEntry _pickWatchEntry(WatchEntry? a, WatchEntry? b) {
  if (a == null) return b!;
  if (b == null) return a;
  final cmp = a.updatedAt.compareTo(b.updatedAt);
  final bool pickA;
  if (cmp != 0) {
    pickA = cmp > 0;
  } else if (a.episode != b.episode) {
    pickA = a.episode > b.episode;
  } else {
    pickA = a.position >= b.position;
  }
  final newer = pickA ? a : b;
  final older = pickA ? b : a;
  return WatchEntry(
    drama: older.drama.merge(newer.drama),
    episode: newer.episode,
    position: newer.position,
    duration: newer.duration,
    updatedAt: newer.updatedAt,
  );
}

FollowState _mergeFollowState(FollowState a, FollowState b) {
  final known = max(a.knownEpisodes, b.knownEpisodes);
  int? read;
  if (a.readEpisodes != null && b.readEpisodes != null) {
    read = max(a.readEpisodes!, b.readEpisodes!);
  } else {
    read = a.readEpisodes ?? b.readEpisodes;
  }
  if (read != null && read > known) read = known;

  final seasons = <String, SeriesSeasonNotice>{};
  for (final id in {...a.seriesSeasons.keys, ...b.seriesSeasons.keys}) {
    final left = a.seriesSeasons[id];
    final right = b.seriesSeasons[id];
    if (left == null) {
      seasons[id] = right!;
    } else if (right == null) {
      seasons[id] = left;
    } else {
      seasons[id] = SeriesSeasonNotice(
        id: id,
        title: right.title.trim().isNotEmpty ? right.title : left.title,
        season: max(left.season, right.season),
        unit: right.unit,
        read: left.read || right.read,
      );
    }
  }
  final catalog = normalizeSeriesCatalog([
    ...a.seriesCatalog,
    ...b.seriesCatalog,
  ]);
  return FollowState(
    knownEpisodes: known,
    readEpisodes: read,
    seriesSeasons: seasons,
    seriesCatalog: catalog.length >= 2 ? catalog : const [],
    seasonsSeeded: a.seasonsSeeded || b.seasonsSeeded,
    seasonsCataloged:
        a.seasonsCataloged || b.seasonsCataloged || catalog.length >= 2,
  );
}

FollowState _normalizeFollowState(
  FollowState state, {
  required String anchorId,
  required Set<String> favoriteIds,
  required Set<String> watchedIds,
}) {
  if (state.seriesSeasons.isEmpty) return state;
  var updated = state.seriesSeasons;
  for (final entry in state.seriesSeasons.entries) {
    final id = entry.key;
    if (id == anchorId || favoriteIds.contains(id)) {
      if (identical(updated, state.seriesSeasons)) {
        updated = Map.of(state.seriesSeasons);
      }
      updated.remove(id);
    } else if (watchedIds.contains(id) && !entry.value.read) {
      if (identical(updated, state.seriesSeasons)) {
        updated = Map.of(state.seriesSeasons);
      }
      updated[id] = entry.value.markRead();
    }
  }
  return identical(updated, state.seriesSeasons)
      ? state
      : state.copyWith(seriesSeasons: updated);
}

Map<String, int> _maxMap(Map<String, int> a, Map<String, int> b) {
  final result = <String, int>{...a};
  for (final entry in b.entries) {
    final current = result[entry.key];
    if (current == null || entry.value > current) {
      result[entry.key] = entry.value;
    }
  }
  return result;
}

String _canonicalPayload(SyncSnapshot snapshot) {
  final history = [...snapshot.history]
    ..sort((a, b) {
      final cmp = b.updatedAt.compareTo(a.updatedAt);
      return cmp != 0 ? cmp : a.drama.id.compareTo(b.drama.id);
    });
  final favoriteIds = {for (final drama in snapshot.favorites) drama.id};
  final stateKeys = [
    for (final key in snapshot.followStates.keys)
      if (favoriteIds.contains(key)) key,
  ]..sort();
  return jsonEncode({
    'history': [for (final entry in history) entry.toJson()],
    'favorites': [for (final drama in snapshot.favorites) drama.toJson()],
    'followStates': {
      for (final key in stateKeys) key: snapshot.followStates[key]!.toJson(),
    },
    'recentSearches': snapshot.recentSearches,
    'meta': snapshot.meta.toJson(),
  });
}
