import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../../features/storage/local_store.dart';
import '../../features/sources/module_category.dart';
import '../../features/sources/module_updates.dart';
import '../../features/sources/source_modules.dart';
import '../app_scope.dart';
import '../widgets/category_filter.dart';
import '../widgets/content_rating_badge.dart';
import '../widgets/focus_ring.dart';
import 'module_install.dart';

var _checked = false;
var _checking = false;

enum _ModuleUpdateChoice { later, ignore, update }

Future<void> checkModuleUpdatesAtStartup(
  BuildContext context,
  LocalStore store,
) async {
  bool allowed() =>
      context.mounted &&
      store.profile.admin &&
      !store.locked &&
      store.checkUpdates;
  if (_checked || _checking || !allowed()) return;
  _checking = true;
  final epoch = store.profileEpoch;
  final repository = AppScope.of(context).repository;
  final preferences = ModuleUpdatePreferences(store.preferences);
  final List<ModuleUpdate> updates;
  try {
    final installed = [
      for (final module in await repository.modules())
        if (store.adultContent || !module.adult) module,
    ];
    if (installed.isEmpty) {
      _checked = true;
      return;
    }
    if (!allowed() || store.profileEpoch != epoch) return;
    final sources = installed.map((module) => module.indexUrl).toSet();
    final indexes = await Future.wait([
      if (sources.contains(''))
        repository.moduleIndex().catchError(
          (Object _) => const ModuleStore([]),
        ),
      loadModuleIndexes(
        store.moduleSubscriptions.where((s) => sources.contains(s.url)),
        (url) => repository.moduleIndex(indexUrl: url),
      ),
    ]);
    updates = availableModuleUpdates(
      installed,
      [for (final index in indexes) ...index.entries],
      preferences.ignored,
    ).where((update) => store.adultContent || !update.latest.adult).toList();
    _checked = true;
  } catch (_) {
    return;
  } finally {
    _checking = false;
  }
  if (!context.mounted ||
      !allowed() ||
      store.profileEpoch != epoch ||
      updates.isEmpty) {
    return;
  }
  final groups = groupModulesByCategory(
    updates,
    (update) => moduleCategoryOfModule(update.module),
  );
  final choice = await showDialog<_ModuleUpdateChoice>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(tr('站源有新版本')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Text(tr('{0} 个已安装站源可以更新。', [updates.length])),
            Text(tr('站源更新可能修复播放、搜索等问题，建议及时更新。')),
            for (final (category, group) in groups)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 6,
                children: [
                  if (groups.length > 1)
                    CategorySectionHeader(
                      title: moduleCategoryLabel(category),
                      count: group.length,
                    ),
                  for (final update in group)
                    Row(
                      spacing: 8,
                      children: [
                        Expanded(
                          child: Text(
                            update.module.version.isEmpty
                                ? '${update.module.name}  → ${update.latest.version}'
                                : '${update.module.name}  ${update.module.version} → ${update.latest.version}',
                          ),
                        ),
                        ContentRatingBadge(
                          adult: update.latest.adult,
                          compact: true,
                        ),
                      ],
                    ),
                ],
              ),
          ],
        ),
      ),
      actions: [
        for (final (choice, label) in [
          (
            _ModuleUpdateChoice.ignore,
            updates.length == 1 ? tr('此版本不再提醒') : tr('这些版本不再提醒'),
          ),
          (_ModuleUpdateChoice.later, tr('稍后')),
        ])
          FocusRing(
            child: TextButton(
              onPressed: () => Navigator.pop(dialog, choice),
              child: Text(label),
            ),
          ),
        FocusRing(
          child: FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(dialog, _ModuleUpdateChoice.update),
            child: Text(updates.length == 1 ? tr('更新') : tr('全部更新')),
          ),
        ),
      ],
    ),
  );
  if (!context.mounted || !allowed() || store.profileEpoch != epoch) return;
  final messenger = ScaffoldMessenger.of(context);
  try {
    if (choice == _ModuleUpdateChoice.ignore) {
      await preferences.ignore(updates);
    } else if (choice == _ModuleUpdateChoice.update) {
      messenger.showSnackBar(
        SnackBar(content: Text(tr('正在更新 {0} 个站源', [updates.length]))),
      );
      final result = await installIndexedModules(
        repository,
        store,
        [for (final update in updates) update.latest],
        enable: false,
        updating: true,
        verb: tr('更新'),
        canContinue: () =>
            store.profile.admin && !store.locked && store.profileEpoch == epoch,
      );
      if (allowed() && store.profileEpoch == epoch) {
        final text = result.succeeded == 0
            ? result.message
            : tr('更新完成：{0}', [result.message]);
        messenger.showSnackBar(SnackBar(content: Text(text)));
      }
    }
  } catch (failure) {
    if (allowed() && store.profileEpoch == epoch) {
      messenger.showSnackBar(
        SnackBar(content: Text(tr('站源更新失败：{0}', [failure]))),
      );
    }
  }
}
