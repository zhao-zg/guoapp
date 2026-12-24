import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../../features/storage/local_store.dart';
import '../../core/models.dart';
import '../../features/sources/module_category.dart';
import '../../features/sources/module_health_runner.dart';
import '../../features/sources/module_probe.dart';
import '../app_scope.dart';
import '../search/search_page.dart';
import '../modules/modules_page.dart';
import '../shell/app_shell.dart';
import '../widgets/choice_panel.dart';

Future<void> pickSource(BuildContext anchor, LocalStore store) async {
  final groups = groupModulesByCategory(
    store.browseSources,
    moduleCategoryOfSite,
  );
  final initial = store.moduleHealth;
  // 打开面板时按当前检测结果把不可用站源排到分类末尾；之后的实时刷新只更新标记，
  // 不再挪动位置，避免条目在手指底下跳。
  final arranged = [
    for (final (category, group) in groups)
      (
        category,
        [
          ...group.where((site) => !moduleHealthUnavailable(initial[site.id])),
          ...group.where((site) => moduleHealthUnavailable(initial[site.id])),
        ],
      ),
  ];
  List<ChoiceOption<String>> options() {
    final health = store.moduleHealth;
    return [
      for (final (category, group) in arranged)
        for (final source in group)
          ChoiceOption(
            source.id,
            source.name,
            group: moduleCategoryLabel(category),
            adult: source.adult,
            unavailable: moduleHealthUnavailable(health[source.id]),
          ),
    ];
  }

  // 打开面板时顺手把缺失或过期的站源健康记录补测一遍，测到结果立即刷新「不可用」标记。
  final runner = ModuleHealthRunner(
    repository: AppScope.of(anchor).repository,
    store: store,
  );
  if (store.profile.admin && !store.locked) {
    unawaited(runner.run([for (final site in store.browseSources) site.id]));
  }
  final String? value;
  try {
    value = await showChoicePanel<String>(
      context: anchor,
      title: tr('全部站源'),
      optionsBuilder: options,
      rebuild: Listenable.merge([runner, store]),
      selected: store.source,
      grid: ChoiceGrid.sources,
      action: store.profile.admin
          ? (
              label: tr('管理站源'),
              icon: Icons.tune_rounded,
              onPressed: () =>
                  openPage<void>(anchor, (_) => ModulesPage(store: store)),
            )
          : null,
    );
  } finally {
    runner.dispose();
  }
  if (value == null || value == store.source) return;
  try {
    await store.setSource(value);
  } catch (_) {
    if (!anchor.mounted) return;
    ScaffoldMessenger.maybeOf(
      anchor,
    )?.showSnackBar(SnackBar(content: Text(tr('未能切换站源，请重试'))));
  }
}

/// 默认搜索全部站源；需要只看某个站源时由搜索页内的范围开关切换。
Future<void> openSearch(
  BuildContext context,
  LocalStore store, {
  SourceSite? source,
  String query = '',
}) => openPage<void>(
  context,
  (_) => SearchPage(store: store, source: source, query: query),
);
