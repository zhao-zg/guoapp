import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../local_store.dart';
import '../../models.dart';

enum LiveSectionKind { favorites, recent, category }

@immutable
class LiveSection {
  const LiveSection({required this.kind, required this.id, required this.name});
  final LiveSectionKind kind;
  final String id;
  final String name;

  bool get pinned => kind != LiveSectionKind.category;

  @override
  bool operator ==(Object other) =>
      other is LiveSection && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);
}

/// 直播页的数据层：站源、分区、频道、节目单，手机与电视两套界面共用。
class LiveCatalog extends ChangeNotifier {
  LiveCatalog({
    required this.store,
    required this.repository,
    this.initialSource,
    this.preferPinned = false,
  });

  static const favoritesId = 'favorites';
  static const recentId = 'recent';

  final LocalStore store;
  final AppRepository repository;
  final String? initialSource;

  /// 电视端优先停在「我的频道 / 最近观看」；手机端上面已有这两排，直接从第一个分区开始。
  final bool preferPinned;

  List<SourceSite> sources = const [];
  String source = '';
  List<LiveCategory> categories = const [];
  LiveSection? section;
  List<LiveChannel> channels = const [];
  Map<String, LiveWindow> windows = const {};
  bool loading = true;
  bool failed = false;

  int _ticket = 0;
  bool _disposed = false;
  Timer? _windowTimer;
  final Map<String, List<LiveProgram>> _programs = {};
  final Set<String> _programRequests = {};
  final Map<String, DateTime> _programDays = {};

  bool get hasSource => source.isNotEmpty;

  String get sourceName =>
      sources
          .where((site) => site.id == source)
          .map((site) => site.name)
          .firstOrNull ??
      source;

  List<LiveSection> get sections => [
    if (store.liveFavorites.isNotEmpty)
      LiveSection(
        kind: LiveSectionKind.favorites,
        id: favoritesId,
        name: tr('我的频道'),
      ),
    if (store.liveRecent.isNotEmpty)
      LiveSection(kind: LiveSectionKind.recent, id: recentId, name: tr('最近观看')),
    for (final category in categories)
      LiveSection(
        kind: LiveSectionKind.category,
        id: category.id,
        name: category.name.isEmpty ? tr('未命名分区') : category.name,
      ),
  ];

  LiveWindow? windowOf(String channelId) => windows[channelId];

  LiveSection? get _entrySection {
    final all = sections;
    if (preferPinned) return all.firstOrNull;
    return all.where((item) => !item.pinned).firstOrNull ?? all.firstOrNull;
  }

  LiveChannel? channelById(String id) =>
      channels.where((channel) => channel.id == id).firstOrNull;

  Future<void> start() async {
    sources = SourceSite.values
        .where((site) => site.live && store.allowsSource(site.id))
        .toList(growable: false);
    source = _pickSource();
    await _loadCategories();
  }

  String _pickSource() {
    final preferred = initialSource;
    if (preferred != null && sources.any((site) => site.id == preferred)) {
      return preferred;
    }
    if (sources.any((site) => site.id == store.source)) return store.source;
    return sources.isEmpty ? '' : sources.first.id;
  }

  Future<void> _loadCategories() async {
    final ticket = ++_ticket;
    section = null;
    categories = const [];
    channels = const [];
    windows = const {};
    loading = true;
    failed = false;
    _clearPrograms();
    _notify();
    if (source.isEmpty) {
      loading = false;
      _notify();
      return;
    }
    final List<LiveCategory> loaded;
    try {
      loaded = await repository.liveCategories(source);
    } catch (_) {
      if (_disposed || ticket != _ticket) return;
      loading = false;
      failed = true;
      _notify();
      return;
    }
    if (_disposed || ticket != _ticket) return;
    categories = loaded;
    final first = _entrySection;
    if (first == null) {
      loading = false;
      _notify();
      return;
    }
    await _loadSection(first, ticket: ticket);
  }

  Future<void> _loadSection(LiveSection target, {int? ticket}) async {
    final current = ticket ?? ++_ticket;
    section = target;
    channels = const [];
    windows = const {};
    loading = true;
    failed = false;
    _notify();
    final List<LiveChannel> loaded;
    try {
      loaded = switch (target.kind) {
        LiveSectionKind.category => await repository.liveChannels(
          source,
          category: target.id,
        ),
        LiveSectionKind.favorites => [
          for (final mark in store.liveFavorites) mark.toChannel(),
        ],
        LiveSectionKind.recent => [
          for (final mark in store.liveRecent) mark.toChannel(),
        ],
      };
    } catch (_) {
      if (_disposed || current != _ticket) return;
      loading = false;
      failed = true;
      _notify();
      return;
    }
    if (_disposed || current != _ticket) return;
    if (loaded.isEmpty && target.pinned) {
      final fallback = sections.where((item) => !item.pinned).firstOrNull;
      if (fallback != null) {
        await _loadSection(fallback, ticket: current);
        return;
      }
    }
    channels = loaded;
    loading = false;
    _notify();
    final loadedWindows = await _fetchWindows(loaded);
    if (_disposed || current != _ticket) return;
    windows = loadedWindows;
    _notify();
    _scheduleWindowRefresh();
  }

  Future<void> selectSection(LiveSection target, {bool force = false}) async {
    if (!force && target == section && channels.isNotEmpty) return;
    await _loadSection(target);
  }

  Future<void> selectSource(String id) async {
    if (id == source) return;
    source = id;
    await _loadCategories();
  }

  Future<void> refresh() async {
    final current = section;
    if (current == null) {
      await _loadCategories();
      return;
    }
    await _loadSection(current, ticket: ++_ticket);
  }

  /// 只刷新节目单：从播放页换台回来时用，不重建频道列表。
  Future<void> refreshWindows() async {
    if (_disposed || channels.isEmpty) return;
    await _refreshWindows();
  }

  /// 频道当前节目单。缓存到当天结束，切到没有缓存的频道时按需拉取并通知。
  List<LiveProgram> programs(LiveChannel channel) {
    final key = _programKey(channel);
    final today = _dayOf(DateTime.now());
    if (_programDays[key] != today) {
      _programs.remove(key);
      _programDays[key] = today;
      _requestPrograms(channel, key);
    }
    return _programs[key] ?? const [];
  }

  /// 只读缓存，不发起请求；界面按焦点停在哪个频道再决定要不要拉。
  List<LiveProgram> cachedPrograms(LiveChannel channel) =>
      _programs[_programKey(channel)] ?? const [];

  bool programsLoading(LiveChannel channel) =>
      _programRequests.contains(_programKey(channel));

  Future<Map<String, LiveWindow>> _fetchWindows(List<LiveChannel> list) async {
    final groups = <String, List<String>>{};
    for (final channel in list) {
      if (!channel.epg) continue;
      (groups[channel.source] ??= <String>[]).add(channel.id);
    }
    final merged = <String, LiveWindow>{};
    await Future.wait([
      for (final entry in groups.entries)
        () async {
          try {
            merged.addAll(await repository.liveNow(entry.key, entry.value));
          } catch (_) {
            // 没有节目单不影响看台。
          }
        }(),
    ]);
    return merged;
  }

  Future<void> _refreshWindows() async {
    final ticket = _ticket;
    final loaded = await _fetchWindows(channels);
    if (_disposed || ticket != _ticket) return;
    windows = loaded;
    _notify();
    _scheduleWindowRefresh();
  }

  void _scheduleWindowRefresh() {
    _windowTimer?.cancel();
    if (_disposed || windows.isEmpty) return;
    final now = DateTime.now();
    DateTime? next;
    for (final window in windows.values) {
      final end = window.now?.end;
      if (end == null) continue;
      if (next == null || end.isBefore(next)) next = end;
    }
    if (next == null) return;
    final delay = next.difference(now) + const Duration(seconds: 2);
    _windowTimer = Timer(
      delay.isNegative ? const Duration(seconds: 30) : delay,
      () {
        if (_disposed || channels.isEmpty) return;
        unawaited(_refreshWindows());
      },
    );
  }

  void _requestPrograms(LiveChannel channel, String key) {
    if (_programRequests.contains(key)) return;
    _programRequests.add(key);
    unawaited(_loadPrograms(channel, key));
  }

  Future<void> _loadPrograms(LiveChannel channel, String key) async {
    final from = _dayOf(DateTime.now());
    try {
      final result = await repository.livePrograms(
        channel.source,
        [channel.id],
        from: from,
        to: from.add(const Duration(days: 2)),
      );
      if (_disposed) return;
      _programs[key] = result[channel.id] ?? const [];
    } catch (_) {
      if (_disposed) return;
      _programs[key] = const [];
    } finally {
      _programRequests.remove(key);
      _notify();
    }
  }

  void _clearPrograms() {
    _programs.clear();
    _programRequests.clear();
    _programDays.clear();
  }

  String _programKey(LiveChannel channel) => '${channel.source}:${channel.id}';

  static DateTime _dayOf(DateTime time) =>
      DateTime(time.year, time.month, time.day);

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _windowTimer?.cancel();
    super.dispose();
  }
}
