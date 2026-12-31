import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_language.dart';
import '../features/update/app_update.dart';
import '../features/update/app_update_install.dart';
import '../features/bridge/core_bridge.dart';
import '../features/storage/local_store.dart';
import 'app_scope.dart';
import 'modules/module_update_prompt.dart';
import 'widgets/focus_ring.dart';

var _backgroundStarted = false;
var _checked = false;
const _manualCooldown = Duration(seconds: 30);
DateTime? _lastManualCheck;
AppUpdate? _lastManualUpdate;
bool _lastManualPrerelease = false;
StreamSubscription<UpdateInstallOutcome>? _installStatusSubscription;

enum _UpdateChoice { mute, skip, dismiss, openPage, install }

void startBackgroundStartupTasks(BuildContext context, LocalStore store) {
  final repository = AppScope.of(context).repository;
  repository.bundledUpdates.start();
  if (_backgroundStarted) return;
  _backgroundStarted = true;
  if (store.shareUsage) {
    unawaited(
      currentAppVersion(
        includeSuffix: false,
      ).then((current) => repository.reportUsage(current)).catchError((_) {}),
    );
  }
}

Future<void> runStartupChecks(
  BuildContext context,
  LocalStore store, {
  bool checkModules = true,
}) async {
  startBackgroundStartupTasks(context, store);
  await _checkAppUpdateAtStartup(context, store);
  if (checkModules && context.mounted) {
    await checkModuleUpdatesAtStartup(context, store);
  }
}

Future<void> _checkAppUpdateAtStartup(
  BuildContext context,
  LocalStore store,
) async {
  if (_checked) return;
  _checked = true;
  final repository = AppScope.of(context).repository;
  final String current;
  final AppUpdate update;
  try {
    current = await currentAppVersion();
    if (!store.checkUpdates) return;
    final latest = await repository.checkUpdate(
      current,
      includePrerelease: store.prereleaseUpdates,
    );
    if (latest == null) return;
    update = latest;
  } catch (_) {
    return;
  }
  if (update.version == store.ignoredUpdate || !context.mounted) return;
  final choice = await _askUpdate(context, current, update, manual: false);
  switch (choice) {
    case _UpdateChoice.mute:
      await store.setCheckUpdates(false);
    case _UpdateChoice.skip:
      await store.setIgnoredUpdate(update.version);
    case _UpdateChoice.openPage:
      if (context.mounted) await _openRelease(context, update.url);
    case _UpdateChoice.install:
      if (context.mounted) await _startUpdate(context, update);
    case _UpdateChoice.dismiss || null:
      return;
  }
}

Future<void> checkUpdateManually(
  BuildContext context, {
  bool includePrerelease = false,
}) async {
  final repository = AppScope.of(context).repository;
  final messenger = ScaffoldMessenger.of(context);
  final String current;
  final AppUpdate? update;
  try {
    current = await currentAppVersion();
    final last = _lastManualCheck;
    if (last != null &&
        DateTime.now().difference(last) < _manualCooldown &&
        _lastManualPrerelease == includePrerelease) {
      update = _lastManualUpdate;
    } else {
      update = await repository.checkUpdate(
        current,
        includePrerelease: includePrerelease,
      );
      _lastManualCheck = DateTime.now();
      _lastManualUpdate = update;
      _lastManualPrerelease = includePrerelease;
    }
  } catch (failure) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(switch (failure) {
          AppFailure() when failure.rawMessage.startsWith('检查更新失败：') =>
            failure.message,
          AppFailure() => tr('检查更新失败：{0}', [failure]),
          _ => tr('检查更新失败，请稍后再试'),
        }),
      ),
    );
    return;
  }
  if (update == null) {
    messenger.showSnackBar(SnackBar(content: Text(tr('已是最新版本'))));
    return;
  }
  if (!context.mounted) return;
  final choice = await _askUpdate(context, current, update, manual: true);
  if (!context.mounted) return;
  if (choice == _UpdateChoice.install) {
    await _startUpdate(context, update);
  } else if (choice == _UpdateChoice.openPage) {
    await _openRelease(context, update.url);
  }
}

Future<_UpdateChoice?> _askUpdate(
  BuildContext context,
  String current,
  AppUpdate update, {
  required bool manual,
}) {
  final hasDirect = update.downloadUrl.isNotEmpty;
  final television = AppScope.of(context).television;
  return showDialog<_UpdateChoice>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(tr('发现新版本 {0}', [update.version])),
      content: Text(
        manual
            ? tr('当前版本 {0}。', [current])
            : tr('当前版本 {0}。选「不再提醒」后可在设置 › 关于中重新打开检查更新。', [current]),
      ),
      actions: [
        for (final (choice, label) in [
          if (!manual) (_UpdateChoice.mute, tr('不再提醒')),
          if (!manual) (_UpdateChoice.skip, tr('忽略此版本')),
          (_UpdateChoice.dismiss, tr('忽略')),
          if (hasDirect && !television) (_UpdateChoice.openPage, tr('打开发布页')),
        ])
          FocusRing(
            child: TextButton(
              onPressed: () => Navigator.pop(dialogContext, choice),
              child: Text(label),
            ),
          ),
        FocusRing(
          child: FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(
              dialogContext,
              hasDirect || television
                  ? _UpdateChoice.install
                  : _UpdateChoice.openPage,
            ),
            child: Text(hasDirect ? tr('立即更新') : tr('更新')),
          ),
        ),
      ],
    ),
  );
}

Future<void> _startUpdate(BuildContext context, AppUpdate update) async {
  if (update.downloadUrl.isEmpty) {
    if (UpdateInstall.supported) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr('下载安装包失败，请稍后重试'))));
    } else {
      await _openRelease(context, update.url);
    }
    return;
  }
  if (!UpdateInstall.supported) {
    await _openMirrorDownload(context, update);
    return;
  }
  final repository = AppScope.of(context).repository;
  final messenger = ScaffoldMessenger.of(context);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(tr('正在选择可用镜像…'))));
  var url = update.downloadUrl;
  try {
    url = await repository.resolveUpdateDownload(url);
  } catch (_) {
    // 镜像探测失败时直接用原始地址下载。
  }
  if (!context.mounted) return;
  messenger.hideCurrentSnackBar();
  _installStatusSubscription?.cancel();
  _installStatusSubscription = UpdateInstall.status.listen((outcome) {
    if (!context.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            outcome == UpdateInstallOutcome.installing
                ? tr('已开始安装，请在系统弹窗里确认')
                : tr('未获得安装权限，请重新更新并允许安装未知应用'),
          ),
        ),
      );
  });
  final result = await showDialog<UpdateInstallResult>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _UpdateDownloadDialog(
      url: url,
      fallbackUrl: update.downloadUrl,
      version: update.version,
      repository: repository,
    ),
  );
  if (!context.mounted) return;
  switch (result?.outcome ?? UpdateInstallOutcome.failed) {
    case UpdateInstallOutcome.installing:
      final message = result?.message ?? '';
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(message.isEmpty ? tr('已开始安装，请在系统弹窗里确认') : message),
          ),
        );
    case UpdateInstallOutcome.permissionRequired:
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr('请允许安装未知应用，返回后会自动继续安装'))));
    case UpdateInstallOutcome.denied:
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr('未获得安装权限，请重新更新并允许安装未知应用'))));
    case UpdateInstallOutcome.failed:
      final message = result?.message ?? '';
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              message.isEmpty || message == 'unsupported'
                  ? tr('下载安装包失败，请稍后重试')
                  : tr('下载安装包失败：{0}', [message]),
            ),
          ),
        );
  }
}

class _UpdateDownloadDialog extends StatefulWidget {
  const _UpdateDownloadDialog({
    required this.url,
    required this.fallbackUrl,
    required this.version,
    required this.repository,
  });

  final String url;
  final String fallbackUrl;
  final String version;
  final AppRepository repository;

  @override
  State<_UpdateDownloadDialog> createState() => _UpdateDownloadDialogState();
}

class _UpdateDownloadDialogState extends State<_UpdateDownloadDialog> {
  StreamSubscription<UpdateInstallProgress>? _subscription;
  var _received = 0;
  var _total = 0;
  double? _fraction;

  @override
  void initState() {
    super.initState();
    _subscription = UpdateInstall.progress.listen((event) {
      if (!mounted) return;
      setState(() {
        _received = event.received;
        _total = event.total;
        _fraction = event.fraction;
      });
    });
    unawaited(_run());
  }

  Future<void> _run() async {
    final result = await UpdateInstall.install(
      url: widget.url,
      fallbackUrl: widget.fallbackUrl,
      version: widget.version,
      repository: widget.repository,
    );
    if (!mounted) return;
    Navigator.of(context).pop(result);
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  String get _detail {
    final percent = _fraction;
    if (percent == null) return tr('已下载 {0}', [_formatBytes(_received)]);
    return tr('已下载 {0} / {1}（{2}%）', [
      _formatBytes(_received),
      _formatBytes(_total),
      '${(percent * 100).round()}',
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('正在下载 {0}', [widget.version])),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LinearProgressIndicator(value: _fraction),
          const SizedBox(height: 14),
          Text(_detail),
        ],
      ),
    );
  }
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB'];
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit += 1;
  }
  return '${value.toStringAsFixed(value >= 100 ? 0 : 1)} ${units[unit]}';
}

Future<void> _openMirrorDownload(BuildContext context, AppUpdate update) async {
  final repository = AppScope.of(context).repository;
  final messenger = ScaffoldMessenger.of(context);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(tr('正在选择可用镜像…'))));
  try {
    final resolved = await repository.resolveUpdateDownload(update.downloadUrl);
    if (!context.mounted) return;
    messenger.hideCurrentSnackBar();
    await _openRelease(context, resolved);
  } catch (_) {
    if (!context.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(tr('镜像暂不可用，已改为打开 GitHub 发布页'))));
    await _openRelease(context, update.url);
  }
}

Future<void> _openRelease(BuildContext context, String url) async {
  final opened = await launchUrl(
    Uri.parse(url),
    mode: LaunchMode.externalApplication,
  ).catchError((_) => false);
  if (opened) return;
  await Clipboard.setData(ClipboardData(text: url));
  if (context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(tr('无法打开浏览器，链接已复制'))));
  }
}
