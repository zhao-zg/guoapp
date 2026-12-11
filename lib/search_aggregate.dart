import 'dart:async';

import 'package:flutter/foundation.dart';

import 'app_language.dart';
import 'core_bridge.dart';
import 'models.dart';
import 'source_switch.dart';

/// 标题归一化：全角转半角、去掉空白与标点、统一小写。
///
/// 聚合搜索靠它判断「不同站源的同一部剧」。采集站对同一个剧名的写法很随意
/// （`庆余年 第二季` / `庆余年第二季` / `庆余年第二季(2024)`），不归一化就只能
/// 按源拆成十几条重复卡片。逻辑与 native 的 NativeSearchText 保持一致，
/// 这样两边的去重口径不会打架。
final _punct = RegExp(
  r'[\s\u3000\-_,，。.、·・‧•!！?？:：;；'
  r"'"
  r'"“”‘’'
  '～〜'
  r'()（）\[\]【】《》<>\/\\|+&%$#@~`^*_]+',
);

String aggregateTitleKey(String title) {
  final buffer = StringBuffer();
  for (final rune in title.trim().runes) {
    // 全角 ASCII（！到 ～）折回半角，其余字符原样保留。
    final code = rune >= 0xFF01 && rune <= 0xFF5E ? rune - 0xFEE0 : rune;
    final char = String.fromCharCode(code).toLowerCase();
    if (_punct.hasMatch(char)) continue;
    buffer.write(char);
  }
  return buffer.toString();
}

/// 多路联想词合并：按名次轮流取（各源第一条先上），同名只留先到的那个。
///
/// 联想词量少、时效短，没有「谁更准」的绝对标准，轮流取至少保证每个站源的
/// 首选词都能出现在前面，而不是被第一个返回的源整屏占满。
List<String> mergeSuggestions(List<List<String>> lists, {int limit = 10}) {
  final seen = <String>{};
  final merged = <String>[];
  var longest = 0;
  for (final list in lists) {
    if (list.length > longest) longest = list.length;
  }
  for (var rank = 0; rank < longest; rank += 1) {
    for (final list in lists) {
      if (rank >= list.length) continue;
      final text = list[rank].trim();
      if (text.isEmpty) continue;
      final key = aggregateTitleKey(text);
      if (key.isEmpty || !seen.add(key)) continue;
      merged.add(text);
      if (merged.length >= limit) return merged;
    }
  }
  return merged;
}

/// 单个站源在一次聚合搜索里的状态。
class AggregateSourceResult {
  AggregateSourceResult(this.source);

  final SourceSite source;
  bool loading = true;
  String error = '';
  List<Drama> items = const [];

  int get count => items.length;
  bool get failed => error.isNotEmpty;
  bool get empty => !loading && !failed && items.isEmpty;
  bool get ok => !loading && !failed && items.isNotEmpty;

  String get statusLabel {
    if (loading) return tr('搜索中');
    if (failed) return tr('失败');
    return '$count';
  }
}

class _Hit {
  const _Hit(this.source, this.drama, this.rank);
  final SourceSite source;
  final Drama drama;
  final int rank;
}

class _Merged {
  final List<_Hit> hits = [];

  void add(SourceSite source, Drama drama, int rank) {
    for (final hit in hits) {
      if (hit.source.id == source.id) return;
    }
    hits.add(_Hit(source, drama, rank));
  }

  bool contains(String sourceId) =>
      sourceId.isEmpty || hits.any((hit) => hit.source.id == sourceId);

  int get rank => hits.map((hit) => hit.rank).reduce((a, b) => a < b ? a : b);
  String get title => hits.first.drama.title;
  int get count => hits.length;

  /// 按筛选条件排序后的命中：选中的站源排在最前，其余按优先级。
  ///
  /// 卡片上标注的来源、以及「换源」面板里列出的候选都取自这个顺序，
  /// 这样筛到某个源后，卡片不会仍然标着另一个源的名字。
  List<_Hit> ordered(String filter) {
    if (filter.isEmpty) return hits;
    return [
      for (final hit in hits)
        if (hit.source.id == filter) hit,
      for (final hit in hits)
        if (hit.source.id != filter) hit,
    ];
  }
}

/// 跨站源聚合搜索。
///
/// 在每个站源上并发跑一次 `catalog(query:)`，谁先回来谁先上榜（逐步渲染），
/// 然后按归一化标题合成一条，避免 5 个源把同一部剧铺满屏幕。
///
/// 为什么放在 Dart 而不是 Go：native 侧的 `host.fetch` 在 goja 里是同步的，
/// 一个模块内部没法并发请求；跨源并发只能在这一层用 Future 做。
class AggregateSearch extends ChangeNotifier {
  AggregateSearch({
    required this.repository,
    required this.sources,
    this.perSourceTimeout = const Duration(seconds: 10),
    this.minimumChars = 1,
  });

  final AppRepository repository;
  final List<SourceSite> sources;
  final Duration perSourceTimeout;
  final int minimumChars;

  final List<AggregateSourceResult> _results = [];
  final Map<String, List<SourceSite>> _origins = {};
  final Map<String, List<SourceAlternative>> _alternatives = {};
  List<Drama> _items = const [];
  int _total = 0;
  String _query = '';
  String _filter = '';
  int _generation = 0;
  bool _disposed = false;

  List<AggregateSourceResult> get results => List.unmodifiable(_results);
  List<Drama> get items => _items;

  /// 未按源过滤时的合并条数（用于「全部」chip 的计数）。
  int get totalCount => _total;
  String get query => _query;
  String get filter => _filter;
  bool get active => _query.isNotEmpty;

  bool get loading => _results.any((result) => result.loading);
  int get pendingCount => _results.where((result) => result.loading).length;
  int get failedCount => _results.where((result) => result.failed).length;
  int get doneCount => _results.where((result) => !result.loading).length;

  /// 结果里这条剧还被哪些站源收录（至少包含展示出来的那个源）。
  List<SourceSite> originsOf(Drama drama) => _origins[drama.id] ?? const [];

  /// 这条剧在各站源的条目，用于搜索页和详情页的站源选择。
  List<SourceAlternative> alternativesOf(Drama drama) =>
      _alternatives[drama.id] ?? const [];

  /// 有结果的站源，按结果数降序；用于源筛选 chip。
  List<AggregateSourceResult> get hitSources {
    final list = [
      for (final result in _results)
        if (result.items.isNotEmpty) result,
    ];
    list.sort((a, b) {
      final byCount = b.count.compareTo(a.count);
      return byCount != 0 ? byCount : _order(a).compareTo(_order(b));
    });
    return list;
  }

  int _order(AggregateSourceResult result) {
    final index = sources.indexWhere((site) => site.id == result.source.id);
    return index < 0 ? sources.length : index;
  }

  void setFilter(String sourceId) {
    if (_filter == sourceId) return;
    _filter = sourceId;
    _rebuild();
    notifyListeners();
  }

  Future<void> search(String query) async {
    final value = query.trim();
    if (value.length < minimumChars) return;
    final generation = ++_generation;
    _query = value;
    _filter = '';
    _items = const [];
    _total = 0;
    _origins.clear();
    _alternatives.clear();
    _results
      ..clear()
      ..addAll([for (final site in sources) AggregateSourceResult(site)]);
    _notify();
    if (_results.isEmpty) return;
    await Future.wait([
      for (final result in _results) _searchOne(result, generation),
    ]);
  }

  /// 重跑当前关键词（跳过已成功且有结果的源太复杂，直接全量重来）。
  Future<void> retry() => search(_query);

  Future<void> _searchOne(AggregateSourceResult result, int generation) async {
    try {
      final page = await repository
          .catalog(result.source.id, query: _query)
          .timeout(perSourceTimeout);
      if (generation != _generation || _disposed) return;
      result.items = page.items;
      // warning 且有结果说明是「部分结果」的提示，不当成失败；
      // 没结果又带 warning，才需要如实告诉用户这个源没搜到。
      if (page.items.isEmpty && page.warning.isNotEmpty) {
        result.error = page.warning;
      }
    } on TimeoutException {
      if (generation != _generation || _disposed) return;
      result.error = tr('超过 {0} 秒未响应', [perSourceTimeout.inSeconds]);
    } on Object catch (error) {
      if (generation != _generation || _disposed) return;
      result.error = '$error';
    } finally {
      if (generation == _generation && !_disposed) {
        result.loading = false;
        _rebuild();
        _notify();
      }
    }
  }

  void _rebuild() {
    final priority = <String, int>{
      for (var index = 0; index < sources.length; index += 1)
        sources[index].id: index,
    };
    final groups = <String, _Merged>{};
    for (final result in _results) {
      for (final drama in result.items) {
        final key = aggregateTitleKey(drama.title);
        if (key.isEmpty) continue;
        groups
            .putIfAbsent(key, _Merged.new)
            .add(
              result.source,
              drama,
              priority[result.source.id] ?? sources.length,
            );
      }
    }
    final merged = groups.values.toList()
      ..sort((a, b) {
        // 多个源都收录的优先：既能说明这部片热门，也意味着换源兜底的概率更高。
        final byCount = b.count.compareTo(a.count);
        if (byCount != 0) return byCount;
        final byRank = a.rank.compareTo(b.rank);
        return byRank != 0 ? byRank : a.title.compareTo(b.title);
      });
    final items = <Drama>[];
    final origins = <String, List<SourceSite>>{};
    final alternatives = <String, List<SourceAlternative>>{};
    for (final group in merged) {
      if (!group.contains(_filter)) continue;
      final hits = group.ordered(_filter);
      final drama = hits.first.drama;
      items.add(drama);
      origins[drama.id] = [for (final hit in hits) hit.source];
      alternatives[drama.id] = [
        for (final hit in hits) SourceAlternative(hit.source, hit.drama, 0),
      ];
    }
    _items = items;
    _total = merged.length;
    _origins
      ..clear()
      ..addAll(origins);
    _alternatives
      ..clear()
      ..addAll(alternatives);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation += 1;
    unawaited(repository.cancelCatalog().catchError((Object _) {}));
    super.dispose();
  }
}
