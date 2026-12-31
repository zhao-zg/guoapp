part of 'core_bridge.dart';

mixin _SettingsRepository on _NativeRepositoryBase {
  @override
  Future<ResourceSettings> resourceSettings() async {
    _adminPermission();
    return ResourceSettings.fromJson(
      await _call({'action': BridgeAction.resourceSettings}),
    );
  }

  @override
  Future<ResourceSettings> saveResourceSettings(
    ResourceSettings settings,
  ) async {
    _adminPermission();
    return ResourceSettings.fromJson(
      await _call({
        'action': BridgeAction.saveResourceSettings,
        'settings': settings.toJson(),
      }),
    );
  }

  @override
  Future<String> downloadDirectory() async {
    _downloadPermission();
    return (await _call({
              'action': BridgeAction.downloadDirectory,
            }))['directory']
            as String? ??
        '';
  }

  @override
  Future<Map<String, dynamic>> storage() async {
    _downloadPermission();
    return _call({'action': BridgeAction.storage});
  }

  @override
  Future<({String path, String reason})> moveDownloads(String directory) async {
    _downloadPermission();
    if (access != null && !access!.profile.admin) {
      throw AppFailure(tr('仅管理员可更改下载目录'));
    }
    await BackgroundDownloads.ensureStarted();
    await workLease('storage', 'start');
    try {
      final result = await _call({
        'action': BridgeAction.moveDownloads,
        'directory': directory,
      });
      notifyDownloadsChanged();
      return (
        path: result['leftover'] as String? ?? '',
        reason: result['leftoverReason'] as String? ?? '',
      );
    } finally {
      await workLease('storage', 'end');
    }
  }

  @override
  Future<int> workLease(String id, String command) async => intValue(
    (await _call({
      'action': BridgeAction.workLease,
      'jobId': id,
      'command': command,
    }))['count'],
  );

  @override
  Future<int> cacheBytes() async =>
      intValue((await _call({'action': BridgeAction.cache}))['bytes']);

  @override
  Future<void> clearCache() async {
    await _call({'action': BridgeAction.clearCache});
    _coverPaths.clear();
    _memoryCovers.clear();
  }

  @override
  Future<void> syncIncognito(String mode, {bool clear = false}) async {
    if (clear) _memoryCovers.clear();
    await _call({
      'action': BridgeAction.setIncognito,
      'incognito': mode,
      'clear': clear,
    });
  }

  @override
  Future<void> resetNetwork() => _resetNetwork();

  Future<void> _resetNetwork([String? reason]) async {
    if (!_initialized) return;
    await _call({'action': BridgeAction.resetNetwork, 'reason': ?reason});
  }

  @override
  Future<List<String>> deleteAllData() async {
    if (access != null && !access!.profile.admin) {
      throw AppFailure(tr('仅管理员可删除全部数据'));
    }
    await workLease('storage', 'start');
    try {
      final result = await _call({'action': BridgeAction.deleteAllData});
      notifyDownloadsChanged();
      return [
        for (final item in result['leftover'] as List? ?? const []) '$item',
      ];
    } catch (_) {
      await workLease('storage', 'end');
      rethrow;
    }
  }

  @override
  Future<AppUpdate?> checkUpdate(
    String version, {
    bool includePrerelease = false,
  }) async {
    final result = await _call({
      'action': BridgeAction.checkUpdate,
      'version': version,
      'prerelease': includePrerelease,
    });
    return result['available'] == true
        ? AppUpdate(
            version: result['version'] as String,
            url: result['url'] as String,
            downloadUrl: result['downloadUrl'] as String? ?? '',
          )
        : null;
  }

  @override
  Future<String> resolveUpdateDownload(String url) async {
    final result = await _call({
      'action': BridgeAction.resolveUpdateDownload,
      'url': url,
    });
    return result['url'] as String;
  }

  @override
  Future<AppUpdateDownloadStatus> startUpdateDownload(
    String url, {
    String fallbackUrl = '',
    String version = '',
  }) async {
    final result = await _call({
      'action': BridgeAction.downloadUpdate,
      'url': url,
      if (fallbackUrl.isNotEmpty) 'fallbackUrl': fallbackUrl,
      'version': version,
    });
    return AppUpdateDownloadStatus.fromMap(result);
  }

  @override
  Future<AppUpdateDownloadStatus> updateDownloadStatus() async {
    final result = await _call({'action': BridgeAction.updateDownloadStatus});
    return AppUpdateDownloadStatus.fromMap(result);
  }

  @override
  Future<void> reportUsage(String version) async {
    await _call({'action': BridgeAction.reportUsage, 'version': version});
  }

  @override
  Future<void> recordVideoDiagnostic(
    String message, {
    String source = '',
  }) async {
    final store = access;
    if (store != null &&
        !store.locked &&
        (source.isNotEmpty
            ? store.isIncognito(source)
            : store.incognitoBrowse == 'all')) {
      return;
    }
    debugPrint('[Diary] [Video] $message');
    try {
      await _call({
        'action': BridgeAction.recordVideoDiagnostic,
        'message': message,
        if (source.isNotEmpty) 'source': source,
      });
    } catch (_) {
      DiaryService.add('[Video] $message');
      DiaryService.add('[Video] 写入诊断文件失败');
    }
  }

  @override
  Future<void> initialize({
    Directory? supportDirectory,
    Directory? cacheDirectory,
    Directory? externalDirectory,
  }) async {
    final (directory, cache, external) = await (
      supportDirectory != null
          ? Future.value(supportDirectory)
          : getApplicationSupportDirectory(),
      cacheDirectory != null
          ? Future.value(cacheDirectory)
          : getApplicationCacheDirectory(),
      externalDirectory != null || !Platform.isAndroid
          ? Future<Directory?>.value(externalDirectory)
          : getExternalStorageDirectory(),
    ).wait;
    if (!background) {
      DiaryService.nativeLogPath = path.join(directory.path, 'logs', 'app.log');
    }
    final build = await _call({
      'action': BridgeAction.initialize,
      'directory': directory.path,
      'cache': cache.path,
      if (external != null) 'downloads': path.join(external.path, 'downloads'),
    });
    _initialized = true;
    _installSources(build['sources']);
    if (!background) {
      unawaited(BackgroundDownloads.prepare());
      await SystemProxyMonitor.start((value) async {
        final result = await _call({
          'action': BridgeAction.updateSystemProxy,
          'systemProxy': value,
        });
        return result['changed'] == true;
      }, resetNetwork: _resetNetwork);
    }
  }
}
