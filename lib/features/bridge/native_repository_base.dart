part of 'core_bridge.dart';

abstract class _NativeRepositoryBase extends AppRepository {
  _NativeRepositoryBase({this.background = false, this.nativeRequest});
  final bool background;
  @visibleForTesting
  final Future<Map<String, dynamic>> Function(String body)? nativeRequest;
  LocalStore? access;
  final _readOwner = DateTime.now().microsecondsSinceEpoch.toString();
  int _readSequence = 0;
  final _activeReads = <String, int>{};
  bool _initialized = false;

  void attachDiagnostics({required Future<void> Function() clearRun}) {
    DiaryService.attach(
      background: background,
      hidden: (source) {
        final store = access;
        if (store == null) return !background;
        if (store.locked) return true;
        if (store.incognitoBrowse == 'adult' && !SourceSite.isKnown(source)) {
          return true;
        }
        return store.isIncognito(source);
      },
      write: (rows) async {
        await _call({
          'action': BridgeAction.recordDiagnostics,
          'diagnostics': rows,
        }).timeout(const Duration(seconds: 5));
      },
      erase: () async {
        await Future.wait([
          clearRun(),
          _call({
            'action': BridgeAction.clearDiagnostics,
          }).timeout(const Duration(seconds: 5)),
        ]);
      },
    );
  }

  void _adminPermission() {
    if (access != null && (access!.locked || !access!.profile.admin)) {
      throw AppFailure(tr('仅管理员可修改本机资源设置'));
    }
  }

  Future<Map<String, dynamic>> _read(
    String scope,
    Map<String, dynamic> input,
  ) async {
    var sequence = ++_readSequence;
    _activeReads[scope] = sequence;
    try {
      return await _call(
        {...input, 'session': '$_readOwner:$scope', 'sequence': sequence},
        renewSequence: () {
          sequence = ++_readSequence;
          _activeReads[scope] = sequence;
          return sequence;
        },
      );
    } finally {
      if (_activeReads[scope] == sequence) _activeReads.remove(scope);
    }
  }

  Future<void> _cancelReads(String prefix) =>
      _cancelReadsMatching((scope) => scope.startsWith(prefix));

  Future<void> _cancelReadsMatching(bool Function(String) match) async {
    final reads = _activeReads.entries
        .where((entry) => match(entry.key))
        .toList();
    await Future.wait(
      reads.map((entry) async {
        try {
          await _call({
            'action': BridgeAction.cancelRead,
            'session': '$_readOwner:${entry.key}',
            'sequence': entry.value,
          });
        } catch (_) {}
      }),
    );
  }

  void _authorize(String source, {bool download = false, bool browse = false}) {
    if (!SourceSite.isAvailable(source)) {
      throw AppFailure(tr('当前版本不包含此站源'));
    }
    if (access == null) return;
    if (access!.locked ||
        !access!.allowsSource(source) ||
        download && !access!.canDownload ||
        browse && !access!.canBrowse) {
      throw AppFailure(tr('当前用户没有此操作权限'));
    }
  }

  void _downloadPermission() {
    if (access != null && (access!.locked || !access!.canDownload)) {
      throw AppFailure(tr('当前用户仅支持在线观看'));
    }
  }

  bool _inputIncognito(Map<String, dynamic> input) {
    final store = access;
    if (store == null || store.locked) return false;
    if (store.incognitoBrowse == 'all') return true;
    final direct = input['source'];
    if (direct is String && direct.isNotEmpty) return store.isIncognito(direct);
    final drama = input['drama'];
    if (drama is Map && drama['source'] is String) {
      return store.isIncognito(drama['source'] as String);
    }
    return false;
  }

  Future<Map<String, dynamic>> _call(
    Map<String, dynamic> input, {
    int? Function()? renewSequence,
    bool retried = false,
  }) async {
    try {
      final action = input['action'] as String;
      final unrestricted =
          BridgeActionSets.unrestricted.contains(action) ||
          action == BridgeAction.workLease && input['command'] == 'end' ||
          action == BridgeAction.finishConversion ||
          action == BridgeAction.cast &&
              BridgeActionSets.unrestrictedCastCommands.contains(
                input['command'],
              ) ||
          action == 'lan' &&
              BridgeActionSets.unrestrictedLanCommands.contains(
                input['command'],
              );
      final epoch = access?.profileEpoch;
      if (!unrestricted && access?.locked == true) {
        throw AppFailure(tr('请先解锁当前用户'));
      }
      if (BridgeActionSets.browse.contains(action)) {
        _authorize(input['source'] as String, browse: true);
      }
      if (BridgeActionSets.drama.contains(action) ||
          action == BridgeAction.cast && input['command'] == 'play') {
        _authorize(
          (input['drama'] as Map)['source'] as String,
          download:
              action == BridgeAction.enqueueDownloads ||
              action == BridgeAction.localPlayback,
        );
      }
      if (!unrestricted && BridgeActionSets.download.contains(action)) {
        _downloadPermission();
      }
      if (action == BridgeAction.resolve &&
          access != null &&
          !access!.canDownload) {
        input['force'] = true;
      }
      if (!input.containsKey('incognito') && access != null) {
        input['incognito'] = access!.locked ? 'off' : access!.incognitoBrowse;
      }
      final body = jsonEncode(input);
      final response = await (nativeRequest ?? _NativeWorkers.request)(body)
          .timeout(
            Duration(
              seconds:
                  action == BridgeAction.moveDownloads ||
                      action == BridgeAction.deleteAllData
                  ? 620
                  : action == BridgeAction.cacheDownloadDanmaku
                  ? 130
                  : action == BridgeAction.danmaku
                  ? 15
                  : action == BridgeAction.preload
                  ? 20
                  // 直播页首帧不能被 EPG 拖住：这四个动作单独一档。
                  : BridgeActionSets.live.contains(action)
                  ? 12
                  : 70,
            ),
          );
      if (response['ok'] != true) {
        final failure = AppFailure.fromNative(response);
        final drama = input['drama'];
        final source =
            input['source'] as String? ??
            (drama is Map ? drama['source'] as String? : null) ??
            '';
        if (!retried &&
            source.isNotEmpty &&
            needsSourceVerify(failure.message)) {
          final verified = await SourceVerifyGate.verify(
            this,
            source,
            failure.message,
          );
          if (verified) {
            final retryInput = Map<String, dynamic>.of(input);
            final nextSequence = renewSequence?.call();
            if (nextSequence != null) retryInput['sequence'] = nextSequence;
            return await _call(retryInput, retried: true);
          }
        }
        throw failure;
      }
      final data = response['data'];
      if (!unrestricted && epoch != access?.profileEpoch) {
        if (data is Map && data['session'] is String) {
          await release(data['session'] as String);
        }
        if (action == BridgeAction.workLease && input['command'] == 'start') {
          await workLease(input['jobId'] as String, 'end');
        }
        throw AppFailure(tr('用户已切换，请重新操作'));
      }
      return data is Map ? _stringMap(data) : {};
    } on AppFailure {
      rethrow;
    } on TimeoutException {
      if (input['session'] is String &&
          input['sequence'] is int &&
          BridgeActionSets.cancellableRead.contains(input['action'])) {
        unawaited(
          _call({
            'action': BridgeAction.cancelRead,
            'session': input['session'],
            'sequence': input['sequence'],
          }).catchError((Object _) => <String, dynamic>{}),
        );
      }
      if (!_inputIncognito(input)) {
        DiaryService.add('[Core] ${input['action']} 超时');
      }
      throw AppFailure(
        BridgeActionSets.sourceTimeout.contains(input['action'])
            ? tr('站源响应超时，请重试')
            : tr('操作超时，请重试'),
      );
    } catch (error) {
      if (!_inputIncognito(input)) {
        DiaryService.add('[Core] ${input['action']} 调用异常：$error');
      }
      final text = '$error';
      throw AppFailure(
        error is UnsupportedError ||
                text.contains('Failed to load dynamic library') ||
                text.contains('Failed to lookup symbol')
            ? tr('本地核心加载失败，请使用完整安装包重新安装')
            : tr('应用内部出错，请重试；反复出现时请带上日记反馈'),
      );
    }
  }

  void _installSources(Object? rows) {
    SourceSite.install([
      for (final row in rows as List? ?? const [])
        SourceSite.fromJson(Map<String, dynamic>.from(row as Map)),
    ]);
    access?.sourcesChanged();
  }

  @override
  Future<void> release(String session);
  @override
  Future<int> workLease(String id, String command);
  void _ingestCoverPaths(Object? raw);
}
