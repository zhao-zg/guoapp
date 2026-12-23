import '../bridge/core_bridge.dart';
import '../../core/models.dart';
import 'search_aggregate.dart';

/// 一个「这部剧在别的站源」的候选条目。
class SourceAlternative {
  const SourceAlternative(this.site, this.drama, this.rank);

  final SourceSite site;
  final Drama drama;

  /// 标题贴合度：0 完全一致，1 长度接近的包含关系，2 更松散的近似。
  final int rank;
}

/// 换源查找：在其它站源里搜同一个剧名，列出所有对得上的条目。
///
/// 各站源之间没有统一的剧集 id，只能按标题对齐，所以复用聚合搜索的标题
/// 归一化（`aggregateTitleKey`），保证「换源」和「聚合搜索」判断同一部剧的
/// 口径完全一致。同一个站源可能收录了同名剧的多条（不同季、不同写法），
/// 全部列出来由用户自己挑，而不是替用户猜一条。
class SourceSwitcher {
  SourceSwitcher({
    required this.repository,
    required this.sites,
    this.timeout = const Duration(seconds: 5),
    this.unavailable,
    this.onUpdate,
  });

  final AppRepository repository;
  final List<SourceSite> sites;
  final Duration timeout;

  /// 已知不可用的站源（模块健康检测结果）：换源查找时直接跳过，不白等超时。
  final bool Function(String source)? unavailable;

  /// 每有一个站源返回候选就回调一次当前合并结果，界面可以先展示先到的候选。
  final void Function(List<SourceAlternative> items)? onUpdate;

  /// 找出其它站源里的同一部剧，按贴合度、站源顺序、集数接近程度排序。
  ///
  /// [drama] 是当前正在播的条目，它所在的站源会被排除掉。
  Future<List<SourceAlternative>> find(Drama drama, {int limit = 24}) async {
    final key = aggregateTitleKey(drama.title);
    if (key.isEmpty) return const [];
    final targets = [
      for (final site in sites)
        if (site.available &&
            site.id != drama.source &&
            !(unavailable?.call(site.id) ?? false))
          site,
    ];
    if (targets.isEmpty) return const [];
    final order = {
      for (var index = 0; index < targets.length; index += 1)
        targets[index].id: index,
    };
    final rows = <SourceAlternative>[];
    List<SourceAlternative> sorted() {
      final list = [...rows];
      // 先按站源排（站源之间按各自最贴的一条），再在站源内部按贴合度排，
      // 这样列表读起来是「一个源一组」，而不是各源条目交叉出现。
      final best = <String, int>{};
      for (final item in list) {
        final current = best[item.site.id];
        if (current == null || item.rank < current) {
          best[item.site.id] = item.rank;
        }
      }
      list.sort((a, b) {
        final byBest = (best[a.site.id] ?? 0).compareTo(best[b.site.id] ?? 0);
        if (byBest != 0) return byBest;
        final bySite = (order[a.site.id] ?? 0).compareTo(order[b.site.id] ?? 0);
        if (bySite != 0) return bySite;
        if (a.rank != b.rank) return a.rank.compareTo(b.rank);
        final gapA = _episodeGap(a.drama, drama);
        final gapB = _episodeGap(b.drama, drama);
        if (gapA != gapB) return gapA.compareTo(gapB);
        return a.drama.title.compareTo(b.drama.title);
      });
      return list.length > limit ? list.sublist(0, limit) : list;
    }

    await Future.wait([
      for (final site in targets)
        _probe(site, drama, key).then((found) {
          if (found.isEmpty) return;
          rows.addAll(found);
          onUpdate?.call(sorted());
        }),
    ]);
    return sorted();
  }

  Future<List<SourceAlternative>> _probe(
    SourceSite site,
    Drama target,
    String key,
  ) async {
    try {
      final page = await repository
          .catalog(site.id, query: target.title)
          .timeout(timeout);
      final seen = <String>{};
      final rows = <SourceAlternative>[];
      for (final item in page.items) {
        if (!seen.add(item.id)) continue;
        final rank = titleMatchRank(aggregateTitleKey(item.title), key);
        if (rank < 0) continue;
        rows.add(SourceAlternative(site, item, rank));
      }
      return rows;
    } catch (_) {
      // 单个站源查不到、超时、报错都不该影响其它源的换源候选。
      return const [];
    }
  }
}

int _episodeGap(Drama candidate, Drama current) {
  if (candidate.episodes <= 0 || current.episodes <= 0) return 1 << 30;
  return (candidate.episodes - current.episodes).abs();
}

/// 标题贴合度：0 归一化后完全一致，1 长度接近的包含关系，2 共享较长前缀的
/// 近似（比如「庆余年」对「庆余年2019」），-1 不认作同一部剧。
///
/// 只认前缀，不认任意子串：「庆余年」不该放行「庆余年之少年江湖」这类衍生剧，
/// 宁可不给候选，也不能把明显不是同一部的塞进换源列表。
int titleMatchRank(String candidate, String target) {
  if (candidate.isEmpty || target.isEmpty) return -1;
  if (candidate == target) return 0;
  final shorter = candidate.length < target.length
      ? candidate.length
      : target.length;
  final longer = candidate.length < target.length
      ? target.length
      : candidate.length;
  if (candidate.contains(target) || target.contains(candidate)) {
    // 长度接近的互相包含，例如「庆余年第二季」对「庆余年第二季2024」。
    if (shorter * 10 >= longer * 6) return 1;
    // 差得远的包含关系只认共享较长前缀的：「庆余年」对「庆余年2019」放行，
    // 对「庆余年之少年江湖」这种衍生剧不放行。
    return shorter * 5 >= longer * 2 && _sharedPrefix(candidate, target) >= 3
        ? 2
        : -1;
  }
  return _sharedPrefix(candidate, target) >= 3 && shorter * 5 >= longer * 2
      ? 2
      : -1;
}

int _sharedPrefix(String a, String b) {
  final limit = a.length < b.length ? a.length : b.length;
  var index = 0;
  while (index < limit && a.codeUnitAt(index) == b.codeUnitAt(index)) {
    index += 1;
  }
  return index;
}
