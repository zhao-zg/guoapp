import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../../features/bridge/core_bridge.dart';
import '../../features/storage/local_store.dart';
import '../../core/models.dart';
import '../../features/sources/source_modules.dart';
import '../app_scope.dart';
import '../widgets/content_rating_badge.dart';
import '../widgets/focus_ring.dart';

Future<({String message, Map<String, String> failures})> applyModulePackInstall(
  AppRepository repository,
  LocalStore store,
  PreparedModulePack pack,
) async {
  final result = await repository.installModulePack(pack.token);
  final enabled = [
    for (final id in result.installed)
      if (SourceSite.isAvailable(id)) id,
  ];
  if (enabled.isNotEmpty) await store.setSourcesEnabled(enabled, true);
  final names = {for (final module in pack.modules) module.id: module.name};
  final failures = {
    for (final entry in result.failures.entries)
      names[entry.key] ?? entry.key: entry.value,
  };
  final message = [
    tr('已安装 {0} 个站源', [result.installed.length]),
    if (failures.isNotEmpty)
      tr('{0} 个失败：{1}', [
        failures.length,
        [
          for (final entry in failures.entries)
            tr('{0}：{1}', [entry.key, entry.value]),
        ].join(tr('；')),
      ]),
  ].join(tr('，'));
  return (message: message, failures: failures);
}

Future<String?> applyModuleInstall(
  AppRepository repository,
  LocalStore store,
  SourceModule module, {
  bool enable = true,
}) async {
  final id = await repository.installModule(module.token);
  if (enable && !module.installed) {
    await store.setSourceEnabled(id, true);
  }
  final site = SourceSite.byId(id);
  if (site.devices && !await repository.sourceDevices(id)) {
    try {
      if (!await repository.sourceDevices(id, register: true)) {
        throw AppFailure(tr('设备注册未完成'));
      }
    } catch (failure) {
      return tr('{0} 已安装，但{1}；下次打开应用时会再次注册', [module.name, failure]);
    }
  }
  if (site.account) {
    try {
      final account = await repository.sourceAccount(id);
      if (account.guest && !account.loggedIn) {
        final result = await repository.ensureGuestSourceAccount(id);
        if (!result.loggedIn) {
          throw AppFailure(tr('游客账号注册未完成'));
        }
      }
    } catch (failure) {
      return tr('{0} 已安装，但{1}；稍后可在模块页手动登录', [module.name, failure]);
    }
  }
  return null;
}

Future<({int succeeded, int failed, String message})> installIndexedModules(
  AppRepository repository,
  LocalStore store,
  List<ModuleIndexEntry> entries, {
  bool enable = true,
  String? verb,
  bool Function()? canContinue,
  void Function(ModuleIndexEntry entry, int done, int total)? onProgress,
}) async {
  final failures = <String>[];
  final notices = <String>[];
  var succeeded = 0;
  for (final entry in entries) {
    if (canContinue != null && !canContinue()) break;
    onProgress?.call(entry, succeeded + failures.length, entries.length);
    try {
      final prepared = await repository.prepareModule(
        indexed: entry.id,
        bundled: entry.bundled,
        category: entry.category,
      );
      if (prepared is! PreparedModule) {
        throw AppFailure(tr('仓库里返回了安装包，请改用本地安装包导入'));
      }
      final warning = await applyModuleInstall(
        repository,
        store,
        prepared.module,
        enable: enable,
      );
      succeeded++;
      if (warning != null) notices.add(warning);
    } catch (failure) {
      failures.add(tr('{0}：{1}', [entry.name, failure]));
    }
  }
  final message = succeeded == 0 && failures.isNotEmpty
      ? tr('站源{0}失败：{1}', [verb ?? tr('安装'), failures.join(tr('；'))])
      : [
          tr('已{0} {1} 个站源', [verb ?? tr('安装'), succeeded]),
          if (failures.isNotEmpty)
            tr('{0} 个失败：{1}', [failures.length, failures.join(tr('；'))]),
          ...notices,
        ].join(tr('，'));
  return (succeeded: succeeded, failed: failures.length, message: message);
}

Future<void> offerRestoredModules(
  BuildContext context,
  LocalStore store,
) async {
  final wanted = store.takeRestoredModules();
  if (wanted.isEmpty || !store.profile.admin || store.locked) return;
  final epoch = store.profileEpoch;
  final repository = AppScope.of(context).repository;
  final messenger = ScaffoldMessenger.of(context);
  final List<ModuleIndexEntry> entries;
  final List<String> unknown;
  try {
    final installed = {
      for (final module in await repository.modules()) module.id,
    };
    final index = (await repository.moduleIndex()).entries;
    final hidden = {
      for (final entry in index)
        if (!store.adultContent && entry.adult) entry.id,
    };
    final latest = <String, ModuleIndexEntry>{};
    for (final entry in index) {
      if (hidden.contains(entry.id)) continue;
      final current = latest[entry.id];
      if (current == null ||
          isNewerModuleVersion(entry.version, current.version)) {
        latest[entry.id] = entry;
      }
    }
    final missing = [
      for (final id in wanted)
        if (!installed.contains(id)) id,
    ];
    entries = [for (final id in missing) ?latest[id]];
    unknown = [
      for (final id in missing)
        if (!latest.containsKey(id) && !hidden.contains(id)) id,
    ];
  } catch (failure) {
    messenger.showSnackBar(
      SnackBar(content: Text(tr('无法读取模块仓库，备份里的模块未安装：{0}', [failure]))),
    );
    return;
  }
  if (entries.isEmpty ||
      !context.mounted ||
      !store.profile.admin ||
      store.locked ||
      store.profileEpoch != epoch) {
    return;
  }
  final accepted = await showDialog<bool>(
    context: context,
    builder: (_) => BatchInstallDialog(
      entries: entries,
      title: tr('安装备份里的模块？'),
      message: [
        tr('备份里有 {0} 个模块本机还没有安装，安装后按备份里的站源开关启用。', [entries.length]),
        if (unknown.isNotEmpty) tr('另有 {0} 个模块不在仓库里，需要手动安装。', [unknown.length]),
      ].join(''),
    ),
  );
  if (accepted != true ||
      !context.mounted ||
      !store.profile.admin ||
      store.locked ||
      store.profileEpoch != epoch) {
    return;
  }
  messenger.showSnackBar(
    SnackBar(content: Text(tr('正在安装 {0} 个模块', [entries.length]))),
  );
  final result = await installIndexedModules(
    repository,
    store,
    entries,
    enable: false,
    canContinue: () =>
        store.profile.admin && !store.locked && store.profileEpoch == epoch,
  );
  if (context.mounted && store.profileEpoch == epoch) {
    messenger.showSnackBar(SnackBar(content: Text(result.message)));
  }
}

class BatchInstallDialog extends StatelessWidget {
  const BatchInstallDialog({
    super.key,
    required this.entries,
    required this.title,
    required this.message,
  });
  final List<ModuleIndexEntry> entries;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final adult = entries.where((entry) => entry.adult).length;
    return AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Text(message),
            Text(tr('各站源可访问的域名和功能，安装后可在「已安装」里查看。')),
            for (final entry in entries)
              Row(
                spacing: 8,
                children: [
                  Expanded(child: Text('${entry.name} · ${entry.version}')),
                  ContentRatingBadge(adult: entry.adult, compact: true),
                ],
              ),
            if (adult > 0)
              Text(
                tr('包含 {0} 个限制级站源。', [adult]),
                style: TextStyle(color: colors.error),
              ),
            Text(tr('安装失败的会跳过，完成后提示结果。')),
          ],
        ),
      ),
      actions: [
        FocusRing(
          radius: 20,
          child: TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('取消')),
          ),
        ),
        FocusRing(
          radius: 20,
          child: FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('全部安装')),
          ),
        ),
      ],
    );
  }
}
