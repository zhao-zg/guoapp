part of '../../core_bridge.dart';

mixin _DownloadsRepository on _NativeRepositoryBase {
  (String, List<DownloadJob>) _downloadCache = ('', const []);
  List<DownloadJob> _visibleDownloads = const [];

  @override
  Map<String, int> missingSourceDownloads() {
    final counts = <String, int>{};
    for (final job in _downloadCache.$2) {
      final source = job.drama.source;
      if (!SourceSite.isAvailable(source) && !SourceSite.isHidden(source)) {
        counts[source] = (counts[source] ?? 0) + 1;
      }
    }
    return counts;
  }

  @override
  bool get supportsDownloads => access?.canDownload ?? true;

  @override
  Future<List<DownloadJob>> downloads() async {
    final result = await _call({
      'action': BridgeAction.downloads,
      'since': _downloadCache.$1,
    });
    if (result['jobs'] case final List jobs) {
      _downloadCache = (
        result['fingerprint'] as String? ?? '',
        jobs
            .whereType<Map>()
            .map(
              (value) => DownloadJob.fromJson(Map<String, dynamic>.from(value)),
            )
            .toList(),
      );
    }
    final visible = _downloadCache.$2
        .where(
          (job) =>
              SourceSite.isAvailable(job.drama.source) &&
              (access == null || access!.allowsSource(job.drama.source)),
        )
        .toList();
    final previous = _visibleDownloads;
    if (visible.length == previous.length &&
        visible.indexed.every(
          (entry) => identical(entry.$2, previous[entry.$1]),
        )) {
      return previous;
    }
    return _visibleDownloads = List.unmodifiable(visible);
  }

  @override
  Future<int> enqueueDownloads(
    DramaDetail detail,
    List<Episode> episodes, {
    int quality = 0,
  }) async {
    _authorize(detail.drama.source, download: true);
    final epoch = access?.profileEpoch;
    await BackgroundDownloads.ensureStarted();
    if (epoch != access?.profileEpoch) throw AppFailure(tr('用户已切换，请重新操作'));
    final result = await _call({
      'action': BridgeAction.enqueueDownloads,
      'drama': detail.drama.toJson(),
      'quality': quality,
      'entries': episodes
          .map((episode) => {'chapter': episode.raw, 'index': episode.number})
          .toList(),
    });
    notifyDownloadsChanged();
    return intValue(result['added']);
  }

  @override
  Future<int> updateDownloadCollection(
    DramaDetail detail,
    List<Episode> episodes, {
    int quality = 0,
  }) async {
    _authorize(detail.drama.source, download: true);
    final epoch = access?.profileEpoch;
    await BackgroundDownloads.ensureStarted();
    if (epoch != access?.profileEpoch) throw AppFailure(tr('用户已切换，请重新操作'));
    final result = await _call({
      'action': BridgeAction.enqueueDownloads,
      'force': true,
      'drama': detail.drama.toJson(),
      'quality': quality,
      'entries': episodes
          .map((episode) => {'chapter': episode.raw, 'index': episode.number})
          .toList(),
    });
    notifyDownloadsChanged();
    return intValue(result['added']);
  }

  @override
  Future<DownloadBatchResult> controlDownloadBatch(
    String command,
    List<String> ids,
  ) async {
    _downloadPermission();
    final epoch = access?.profileEpoch;
    if (ids.isEmpty || ids.length > 500) {
      throw AppFailure(tr('每批请选择 1 至 500 个任务'));
    }
    final visible = (await downloads()).map((job) => job.id).toSet();
    if (ids.any((id) => !visible.contains(id))) {
      throw AppFailure(tr('部分任务已删除或当前用户无权操作，请刷新'));
    }
    if (command == 'resume') await BackgroundDownloads.ensureStarted();
    if (epoch != access?.profileEpoch) throw AppFailure(tr('用户已切换，请重新操作'));
    final result = DownloadBatchResult.fromJson(
      await _call({
        'action': BridgeAction.controlDownloadBatch,
        'command': command,
        'jobIds': ids,
      }),
    );
    notifyDownloadsChanged();
    return result;
  }

  @override
  Future<void> controlDownloads(String command, {String id = ''}) async {
    _downloadPermission();
    if (command == 'resume' || command == 'resumeAll') {
      await BackgroundDownloads.ensureStarted();
    }
    if (access != null && !access!.profile.admin) {
      final visible = await downloads();
      if (command == 'pauseAll' || command == 'resumeAll') {
        var changed = false;
        try {
          for (final job in visible.where(
            (job) => command == 'pauseAll' ? job.active : job.resumable,
          )) {
            await _call({
              'action': BridgeAction.controlDownloads,
              'command': command == 'pauseAll' ? 'pause' : 'resume',
              'jobId': job.id,
            });
            changed = true;
          }
        } finally {
          if (changed) notifyDownloadsChanged();
        }
        return;
      }
      if (!visible.any((job) => job.id == id)) {
        throw AppFailure(tr('当前用户没有此下载任务权限'));
      }
    }
    await _call({
      'action': BridgeAction.controlDownloads,
      'command': command,
      'jobId': id,
    });
    notifyDownloadsChanged();
  }

  @override
  Future<DownloadConversion> beginConversion(String id) async {
    final result = await _call({
      'action': BridgeAction.beginConversion,
      'jobId': id,
    });
    return (
      input: result['input'] as String? ?? '',
      key: result['key'] as String? ?? '',
      output: result['output'] as String? ?? '',
    );
  }

  @override
  Future<void> finishConversion(
    String id,
    String result, {
    int durationMs = 0,
  }) async {
    await _call({
      'action': BridgeAction.finishConversion,
      'jobId': id,
      'command': result,
      if (durationMs > 0) 'durationMs': durationMs,
    });
    notifyDownloadsChanged();
  }

  @override
  Future<int> cacheDownloadDanmaku(String id, {int durationMs = 0}) async {
    final result = await _call({
      'action': BridgeAction.cacheDownloadDanmaku,
      'jobId': id,
      if (durationMs > 0) 'durationMs': durationMs,
    });
    notifyDownloadsChanged();
    return intValue(result['count']);
  }
}
