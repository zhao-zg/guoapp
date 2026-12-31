part of 'webdav_sync_data.dart';

class SyncMeta {
  const SyncMeta({
    this.favoriteUpdatedAt = const {},
    this.favoriteDeletedAt = const {},
    this.historyDeletedAt = const {},
    this.historyClearedAt = 0,
    this.searchUpdatedAt = const {},
    this.searchDeletedAt = const {},
    this.searchClearedAt = 0,
  });

  final Map<String, int> favoriteUpdatedAt;
  final Map<String, int> favoriteDeletedAt;
  final Map<String, int> historyDeletedAt;
  final int historyClearedAt;
  final Map<String, int> searchUpdatedAt;
  final Map<String, int> searchDeletedAt;
  final int searchClearedAt;

  bool get isEmpty =>
      favoriteUpdatedAt.isEmpty &&
      favoriteDeletedAt.isEmpty &&
      historyDeletedAt.isEmpty &&
      historyClearedAt == 0 &&
      searchUpdatedAt.isEmpty &&
      searchDeletedAt.isEmpty &&
      searchClearedAt == 0;

  SyncMeta copyWith({
    Map<String, int>? favoriteUpdatedAt,
    Map<String, int>? favoriteDeletedAt,
    Map<String, int>? historyDeletedAt,
    int? historyClearedAt,
    Map<String, int>? searchUpdatedAt,
    Map<String, int>? searchDeletedAt,
    int? searchClearedAt,
  }) => SyncMeta(
    favoriteUpdatedAt: favoriteUpdatedAt ?? this.favoriteUpdatedAt,
    favoriteDeletedAt: favoriteDeletedAt ?? this.favoriteDeletedAt,
    historyDeletedAt: historyDeletedAt ?? this.historyDeletedAt,
    historyClearedAt: historyClearedAt ?? this.historyClearedAt,
    searchUpdatedAt: searchUpdatedAt ?? this.searchUpdatedAt,
    searchDeletedAt: searchDeletedAt ?? this.searchDeletedAt,
    searchClearedAt: searchClearedAt ?? this.searchClearedAt,
  );

  SyncMeta prune({
    DateTime? now,
    Iterable<String>? activeFavoriteIds,
    Set<String>? activeSearchKeys,
  }) {
    final cutoff =
        (now ?? DateTime.now()).millisecondsSinceEpoch - _tombstoneMaxAgeMs;
    final keptFavUpdated = activeFavoriteIds == null
        ? Map<String, int>.of(favoriteUpdatedAt)
        : {
            for (final entry in favoriteUpdatedAt.entries)
              if (activeFavoriteIds.contains(entry.key)) entry.key: entry.value,
          };
    final keptSearchUpdated = activeSearchKeys == null
        ? Map<String, int>.of(searchUpdatedAt)
        : {
            for (final entry in searchUpdatedAt.entries)
              if (activeSearchKeys.contains(entry.key)) entry.key: entry.value,
          };
    return SyncMeta(
      favoriteUpdatedAt: keptFavUpdated,
      favoriteDeletedAt: _trimTombstones(favoriteDeletedAt, cutoff),
      historyDeletedAt: _trimTombstones(
        historyDeletedAt,
        max(cutoff, historyClearedAt),
      ),
      historyClearedAt: max(0, historyClearedAt),
      searchUpdatedAt: keptSearchUpdated,
      searchDeletedAt: _trimTombstones(
        searchDeletedAt,
        max(cutoff, searchClearedAt),
      ),
      searchClearedAt: max(0, searchClearedAt),
    );
  }

  static Map<String, int> _trimTombstones(Map<String, int> source, int cutoff) {
    final entries = [
      for (final entry in source.entries)
        if (entry.value > cutoff) entry,
    ];
    if (entries.length > _maxTombstones) {
      entries.sort((a, b) => b.value.compareTo(a.value));
      entries.removeRange(_maxTombstones, entries.length);
    }
    entries.sort((a, b) => a.key.compareTo(b.key));
    return {for (final entry in entries) entry.key: entry.value};
  }

  Map<String, dynamic> toJson() => {
    'favoriteUpdatedAt': _sortedIntMap(favoriteUpdatedAt),
    'favoriteDeletedAt': _sortedIntMap(favoriteDeletedAt),
    'historyDeletedAt': _sortedIntMap(historyDeletedAt),
    'historyClearedAt': historyClearedAt,
    'searchUpdatedAt': _sortedIntMap(searchUpdatedAt),
    'searchDeletedAt': _sortedIntMap(searchDeletedAt),
    'searchClearedAt': searchClearedAt,
  };

  factory SyncMeta.fromJson(Object? raw) {
    if (raw == null) return const SyncMeta();
    if (raw is! Map) throw FormatException(tr('同步元数据无效'));
    return SyncMeta(
      favoriteUpdatedAt: _parseIntMap(raw['favoriteUpdatedAt'], 25000),
      favoriteDeletedAt: _parseIntMap(raw['favoriteDeletedAt'], 10000),
      historyDeletedAt: _parseIntMap(raw['historyDeletedAt'], 10000),
      historyClearedAt: _parseTimestamp(raw['historyClearedAt']),
      searchUpdatedAt: _parseIntMap(raw['searchUpdatedAt'], 1000),
      searchDeletedAt: _parseIntMap(raw['searchDeletedAt'], 10000),
      searchClearedAt: _parseTimestamp(raw['searchClearedAt']),
    );
  }
}

Map<String, int> _sortedIntMap(Map<String, int> source) {
  final keys = source.keys.toList()..sort();
  return {for (final key in keys) key: source[key]!};
}

Map<String, int> _parseIntMap(Object? raw, int limit) {
  if (raw == null) return const {};
  if (raw is! Map || raw.length > limit) {
    throw FormatException(tr('同步时间戳记录无效'));
  }
  final result = <String, int>{};
  for (final entry in raw.entries) {
    if (entry.key is! String || (entry.key as String).isEmpty) {
      throw FormatException(tr('同步时间戳键无效'));
    }
    final value = entry.value;
    if (value is! int || value < 0) {
      throw FormatException(tr('同步时间戳值无效'));
    }
    result[entry.key as String] = value;
  }
  return result;
}

int _parseTimestamp(Object? raw) {
  if (raw == null) return 0;
  if (raw is int && raw >= 0) return raw;
  throw FormatException(tr('同步清除时间无效'));
}

class SyncSnapshot {
  const SyncSnapshot({
    required this.history,
    required this.favorites,
    required this.followStates,
    this.recentSearches = const [],
    this.liveFavorites = const [],
    this.liveRecent = const [],
    this.liveDeletedAt = const {},
    this.meta = const SyncMeta(),
    this.updatedAt,
  });

  final List<WatchEntry> history;
  final List<Drama> favorites;
  final Map<String, FollowState> followStates;
  final List<String> recentSearches;
  final List<LiveMark> liveFavorites;
  final List<LiveMark> liveRecent;
  final Map<String, int> liveDeletedAt;
  final SyncMeta meta;
  final DateTime? updatedAt;

  static SyncSnapshot empty() =>
      const SyncSnapshot(history: [], favorites: [], followStates: {});

  String get fingerprint =>
      sha256.convert(utf8.encode(_canonicalPayload(this))).toString();

  String encode() {
    final favoriteIds = {for (final drama in favorites) drama.id};
    final sortedStateKeys = [
      for (final key in followStates.keys)
        if (favoriteIds.contains(key)) key,
    ]..sort();
    final content = jsonEncode({
      'schema': _syncSchema,
      'app': _syncApp,
      'updatedAt': (updatedAt ?? DateTime.now()).toUtc().toIso8601String(),
      'history': [for (final entry in history) entry.toJson()],
      'favorites': [for (final drama in favorites) drama.toJson()],
      'followStates': {
        for (final key in sortedStateKeys) key: followStates[key]!.toJson(),
      },
      'recentSearches': recentSearches,
      if (liveFavorites.isNotEmpty)
        'liveFavorites': [for (final mark in liveFavorites) mark.toJson()],
      if (liveRecent.isNotEmpty)
        'liveRecent': [for (final mark in liveRecent) mark.toJson()],
      if (liveDeletedAt.isNotEmpty) 'liveDeletedAt': liveDeletedAt,
      'meta': meta.toJson(),
    });
    if (utf8.encode(content).length > webDavMaxSyncBytes) {
      throw StateError(tr('同步数据超过 8 MiB 上限，请先整理记录'));
    }
    return content;
  }

  static SyncSnapshot decode(String content) {
    if (utf8.encode(content).length > webDavMaxSyncBytes) {
      throw FormatException(tr('云端同步文件过大'));
    }
    final decoded = jsonDecode(content);
    if (decoded is! Map) throw FormatException(tr('云端同步文件格式无效'));
    final data = Map<String, dynamic>.from(decoded);
    if (data['schema'] != _syncSchema || data['app'] != _syncApp) {
      throw FormatException(tr('不支持的云端同步文件格式'));
    }
    final rawHistory = data['history'];
    final rawFavorites = data['favorites'];
    if (rawHistory is! List || rawFavorites is! List) {
      throw FormatException(tr('云端同步记录无效'));
    }
    if (rawHistory.length > webDavMaxHistory ||
        rawFavorites.length > webDavMaxFavorites) {
      throw FormatException(tr('云端同步记录数量超出上限'));
    }
    final history = <WatchEntry>[
      for (final row in rawHistory)
        WatchEntry.fromJson(Map<String, dynamic>.from(row as Map)),
    ];
    final favorites = <Drama>[
      for (final row in rawFavorites)
        Drama.fromJson(Map<String, dynamic>.from(row as Map)),
    ];
    final favoriteIds = {for (final drama in favorites) drama.id};
    final rawStates = data['followStates'];
    final followStates = <String, FollowState>{};
    if (rawStates != null) {
      if (rawStates is! Map || rawStates.length > webDavMaxFavorites) {
        throw FormatException(tr('云端追剧状态无效'));
      }
      for (final entry in rawStates.entries) {
        if (entry.key is! String || !favoriteIds.contains(entry.key)) continue;
        followStates[entry.key as String] = FollowState.fromJson(
          Map<String, dynamic>.from(entry.value as Map),
        );
      }
    }
    final rawSearches = data['recentSearches'];
    final recentSearches = <String>[];
    if (rawSearches != null) {
      if (rawSearches is! List ||
          rawSearches.length > webDavMaxRecentSearches) {
        throw FormatException(tr('云端搜索记录无效'));
      }
      for (final row in rawSearches) {
        if (row is! String) throw FormatException(tr('云端搜索记录无效'));
        final query = row.trim();
        if (query.isEmpty || query.runes.length > webDavMaxSearchRunes) {
          throw FormatException(tr('云端搜索记录无效'));
        }
        recentSearches.add(query);
      }
    }
    final liveFavorites = <LiveMark>[];
    final liveRecent = <LiveMark>[];
    final liveDeletedAt = <String, int>{};
    if (data['liveFavorites'] case final List rows) {
      if (rows.length > webDavMaxLiveFavorites) {
        throw FormatException(tr('云端直播收藏记录过多'));
      }
      for (final row in rows) {
        if (LiveMark.fromJson(row) case final mark?) liveFavorites.add(mark);
      }
    }
    if (data['liveRecent'] case final List rows) {
      for (final row in rows.take(20)) {
        if (LiveMark.fromJson(row) case final mark?) liveRecent.add(mark);
      }
    }
    if (data['liveDeletedAt'] case final Map rows) {
      for (final entry in rows.entries) {
        final at = intValue(entry.value);
        if (at > 0 && entry.key is String) {
          liveDeletedAt[entry.key as String] = at;
        }
      }
    }
    final meta = SyncMeta.fromJson(data['meta']);
    final updatedAt = data['updatedAt'] is String
        ? DateTime.tryParse(data['updatedAt'] as String)
        : null;
    return SyncSnapshot(
      history: history,
      favorites: favorites,
      followStates: followStates,
      recentSearches: recentSearches,
      liveFavorites: liveFavorites,
      liveRecent: liveRecent,
      liveDeletedAt: liveDeletedAt,
      meta: meta,
      updatedAt: updatedAt,
    );
  }
}
