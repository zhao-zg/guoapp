import '../../core/app_language.dart';
import '../../core/models.dart';

/// 站源在用户权限里的分类：先按来源分为内置与在线仓库，限制级统一排在最后。
enum SourceKind { builtin, online, restricted }

String sourceKindLabel(SourceKind kind) => switch (kind) {
  SourceKind.restricted => tr('限制级'),
  SourceKind.builtin => tr('内置'),
  SourceKind.online => tr('在线仓库'),
};

SourceKind sourceKindOf(SourceSite site) => site.adult
    ? SourceKind.restricted
    : site.bundled
    ? SourceKind.builtin
    : SourceKind.online;

/// 按 [SourceKind.values] 的顺序分组，空分组不出现。
List<(SourceKind, List<SourceSite>)> groupSourcesByKind(
  Iterable<SourceSite> sites,
) {
  final groups = <SourceKind, List<SourceSite>>{};
  for (final site in sites) {
    (groups[sourceKindOf(site)] ??= []).add(site);
  }
  return [
    for (final kind in SourceKind.values)
      if (groups[kind] case final group?) (kind, group),
  ];
}
