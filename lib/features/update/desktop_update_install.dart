part of 'app_update_install.dart';

abstract final class DesktopUpdateInstall {
  DesktopUpdateInstall._();

  static bool get supported =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  static Future<UpdateInstallResult> install({
    required AppRepository repository,
    required String url,
    required String version,
    String fallbackUrl = '',
    required void Function(UpdateInstallProgress progress) onProgress,
  }) async {
    final AppUpdateDownloadStatus started;
    try {
      started = await repository.startUpdateDownload(
        url,
        fallbackUrl: fallbackUrl,
        version: version,
      );
    } catch (failure) {
      return UpdateInstallResult(UpdateInstallOutcome.failed, '$failure');
    }
    if (started.failed) {
      return UpdateInstallResult(UpdateInstallOutcome.failed, started.error);
    }
    onProgress(
      UpdateInstallProgress(received: started.received, total: started.total),
    );
    var status = started;
    final deadline = DateTime.now().add(const Duration(minutes: 30));
    while (!status.done && !status.failed) {
      if (DateTime.now().isAfter(deadline)) {
        return UpdateInstallResult(
          UpdateInstallOutcome.failed,
          tr('下载超时，请稍后重试'),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
      try {
        status = await repository.updateDownloadStatus();
      } catch (failure) {
        return UpdateInstallResult(UpdateInstallOutcome.failed, '$failure');
      }
      onProgress(
        UpdateInstallProgress(received: status.received, total: status.total),
      );
    }
    if (status.failed) {
      return UpdateInstallResult(UpdateInstallOutcome.failed, status.error);
    }
    if (status.path.trim().isEmpty) {
      return UpdateInstallResult(
        UpdateInstallOutcome.failed,
        tr('下载安装包失败，请稍后重试'),
      );
    }
    return _launch(status.path);
  }

  static Future<UpdateInstallResult> _launch(String path) async {
    final lower = path.toLowerCase();
    try {
      if (Platform.isWindows) {
        if (lower.endsWith('.exe')) {
          await Process.start(path, const [], mode: ProcessStartMode.detached);
          return UpdateInstallResult(
            UpdateInstallOutcome.installing,
            tr('安装程序已启动，请按提示完成更新'),
          );
        }
        await Process.start('explorer.exe', [
          '/select,',
          path,
        ], mode: ProcessStartMode.detached);
        return UpdateInstallResult(
          UpdateInstallOutcome.installing,
          tr('更新包已下载并在文件夹中选中，请关闭应用后解压覆盖'),
        );
      }
      if (Platform.isMacOS) {
        await Process.start('open', [path], mode: ProcessStartMode.detached);
        return UpdateInstallResult(
          UpdateInstallOutcome.installing,
          tr('已打开下载的安装镜像，请拖入「应用程序」完成更新'),
        );
      }
      if (lower.endsWith('.appimage')) {
        await Process.run('chmod', ['+x', path]);
        await Process.start(path, const [], mode: ProcessStartMode.detached);
        return UpdateInstallResult(
          UpdateInstallOutcome.installing,
          tr('已下载并启动新版，确认无误后可替换旧文件'),
        );
      }
      return UpdateInstallResult(
        UpdateInstallOutcome.installing,
        tr('更新包已下载，请手动安装'),
      );
    } catch (failure) {
      return UpdateInstallResult(
        UpdateInstallOutcome.failed,
        tr('启动安装程序失败：{0}', [failure]),
      );
    }
  }
}
