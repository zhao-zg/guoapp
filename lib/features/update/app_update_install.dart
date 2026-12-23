import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../../core/app_language.dart';
import '../bridge/core_bridge.dart';
import 'app_update_download.dart';

part 'desktop_update_install.dart';

/// 应用内更新的下载进度。
class UpdateInstallProgress {
  const UpdateInstallProgress({this.received = 0, this.total = 0});

  final int received;
  final int total;

  /// 拿不到总大小时返回 null，界面显示为不确定进度。
  double? get fraction {
    if (total <= 0) return null;
    return (received / total).clamp(0.0, 1.0);
  }
}

enum UpdateInstallOutcome {
  /// 安装器已拉起，等用户在系统弹窗里确认。
  installing,

  /// 缺「安装未知应用」权限，已在原生侧打开授权页。
  permissionRequired,

  /// 授权页返回后仍未获得权限。
  denied,

  failed,
}

class UpdateInstallResult {
  const UpdateInstallResult(this.outcome, [this.message = '']);

  final UpdateInstallOutcome outcome;
  final String message;
}

/// 走原生通道下载 APK 并拉起系统安装器，不经过浏览器。
class UpdateInstall {
  UpdateInstall._();

  static const _channel = MethodChannel('duanju/update');

  static bool get supported =>
      Platform.isAndroid || DesktopUpdateInstall.supported;

  static final _progress = StreamController<UpdateInstallProgress>.broadcast();
  static final _status = StreamController<UpdateInstallOutcome>.broadcast();
  static var _listening = false;

  static Stream<UpdateInstallProgress> get progress => _progress.stream;

  /// 从授权页返回后的结果。
  static Stream<UpdateInstallOutcome> get status => _status.stream;

  static void _listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      final args = call.arguments;
      switch (call.method) {
        case 'progress':
          if (args is Map) {
            _progress.add(
              UpdateInstallProgress(
                received: (args['received'] as num?)?.toInt() ?? 0,
                total: (args['total'] as num?)?.toInt() ?? 0,
              ),
            );
          }
        case 'status':
          final value = args is Map ? args['status'] : null;
          _status.add(switch (value) {
            'installing' => UpdateInstallOutcome.installing,
            'failed' => UpdateInstallOutcome.failed,
            _ => UpdateInstallOutcome.denied,
          });
      }
      return null;
    });
  }

  static Future<bool> canInstall() async {
    if (!supported) return false;
    _listen();
    try {
      return await _channel.invokeMethod<bool>('canInstall') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<UpdateInstallResult> install({
    required String url,
    required String version,
    String fallbackUrl = '',
    AppRepository? repository,
  }) async {
    if (DesktopUpdateInstall.supported && repository != null) {
      return DesktopUpdateInstall.install(
        repository: repository,
        url: url,
        fallbackUrl: fallbackUrl,
        version: version,
        onProgress: _progress.add,
      );
    }
    if (!Platform.isAndroid) {
      return const UpdateInstallResult(
        UpdateInstallOutcome.failed,
        'unsupported',
      );
    }
    _listen();
    try {
      final result = await _channel.invokeMapMethod<String, Object?>(
        'install',
        {'url': url, 'version': version},
      );
      return switch (result?['status']) {
        'installing' => const UpdateInstallResult(
          UpdateInstallOutcome.installing,
        ),
        'permission' => const UpdateInstallResult(
          UpdateInstallOutcome.permissionRequired,
        ),
        _ => const UpdateInstallResult(UpdateInstallOutcome.failed),
      };
    } on PlatformException catch (failure) {
      return UpdateInstallResult(
        UpdateInstallOutcome.failed,
        failure.message ?? failure.code,
      );
    } on MissingPluginException {
      return const UpdateInstallResult(
        UpdateInstallOutcome.failed,
        'unsupported',
      );
    }
  }
}
