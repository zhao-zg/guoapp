part of 'playback_session.dart';

extension _SessionHealthMethods on PlaybackSession {
  void _holdNetworkSpeed() {
    _speedResumeAt = player.state.position;
    _speedResumeDeadline = DateTime.now().add(const Duration(seconds: 15));
  }

  void _diary(String message) {
    if (!incognito) DiaryService.add(message);
  }

  void _flushTrace(String reason) {
    if (_closed || incognito) return;
    unawaited(
      _recordVideoDiagnostic(_trace.summary(reason)).catchError((Object _) {}),
    );
  }

  void _logOpenFailure(
    String stage,
    Object error,
    StackTrace stack,
    PlaybackPlan? plan,
  ) {
    if (incognito) return;
    final platform = player.platform;
    final target = plan?.local == true
        ? 'local_file'
        : _diagnosticPlaybackTarget(
            plan == null ? null : _mediaUrl(player, plan),
          );
    final frames = stack.toString().split('\n').take(10).join('\n');
    final context = [
      'stage=$stage',
      'target=$target',
      if (plan != null) '线路=${plan.routeIndex + 1}/${plan.routeCount}',
      if (platform != null) 'backend=${platform.runtimeType}',
      if (platform is NativePlayer) ...[
        'player_init_done=${platform.completer.isCompleted}',
        'video_attached=${platform.isVideoControllerAttached}',
        'video_init_done=${platform.videoControllerCompleter.isCompleted}',
        'texture=${_hasVideoTexture?.call(player) ?? 'unknown'}',
      ],
    ];
    _diary(
      '[Play] 无法播放：${context.join(' ')} '
      '${error.runtimeType}: ${_diagnostic(error, plan: plan)}\n'
      '${_diagnostic(frames, limit: 1500)}',
    );
    if (Platform.isWindows && stage == 'player.open' && !_tempChecked) {
      _tempChecked = true;
      unawaited(_checkTempDirectory());
    }
  }

  Future<void> _checkTempDirectory() async {
    var step = 'create';
    try {
      final directory = await Directory.systemTemp.createTemp('guoapp-');
      try {
        final file = File.fromUri(directory.uri.resolve('probe'));
        step = 'write';
        await file.writeAsString('ok');
        step = 'read';
        if (await file.readAsString() != 'ok') throw StateError('mismatch');
        step = 'delete';
      } finally {
        await directory.delete(recursive: true);
      }
      if (_usable) _diary('[Play] Windows 临时目录读写正常');
    } catch (error) {
      if (_usable) {
        _diary(
          '[Play] Windows 临时目录检查失败 step=$step '
          '${error.runtimeType}: ${_diagnostic(error)}',
        );
      }
    }
  }

  Future<void> _recordVideoDiagnostic(String message) {
    if (incognito) return Future<void>.value();
    return repository.recordVideoDiagnostic(
      message,
      source: detail.drama.source,
    );
  }

  void _logMpvHardware(Player target, PlayerLog log) {
    final message = log.text.trim();
    if (_closed ||
        (!_mpvHardwareLog.hasMatch(log.prefix) &&
            !_mpvHardwareLog.hasMatch(message))) {
      return;
    }
    final role = identical(target, _player) ? 'active' : 'standby';
    unawaited(
      _recordVideoDiagnostic(
        'mpv player=$role [${log.prefix}/${log.level}] $message',
      ),
    );
  }

  void _buffering(bool buffering) {
    _stallTimer?.cancel();
    if (buffering) {
      _stallTimer = Timer(const Duration(milliseconds: 500), () {
        if (_closed || !player.state.buffering) return;
        _stalled = true;
        _trace.stallStart();
        _notify();
      });
    } else if (_stalled) {
      _stalled = false;
      _trace.stallEnd();
      _notify();
    }
  }

  bool get _shouldMonitorHealth =>
      !_closed &&
      _acceptErrors &&
      _playIntent &&
      _foreground &&
      !_loading &&
      _error == null &&
      !player.state.completed;

  void _syncHealthTimer() {
    if (_shouldMonitorHealth) {
      _healthTimer ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => _checkHealth(),
      );
    } else {
      _healthTimer?.cancel();
      _healthTimer = null;
      _health.reset();
    }
  }

  void _checkHealth() {
    if (!_shouldMonitorHealth) {
      _syncHealthTimer();
      return;
    }
    if (_health.stalled(
      position: player.state.position,
      playing:
          (player.state.playing || player.state.buffering) &&
          _playIntent &&
          !player.state.completed,
      foreground: _foreground,
      now: DateTime.now(),
    )) {
      _diary(
        '[Play] 停滞检测 位置=${player.state.position.inSeconds}s '
        '播放=${player.state.playing} 缓冲=${player.state.buffering}',
      );
      unawaited(_recover('position_stalled_20s'));
    }
  }

  void _accessChanged() {
    if (_closed) return;
    if (store.profileEpoch != _epoch || store.locked) {
      _preloader.clear();
      _dropStandby();
      _dropQueuedNext();
      _playIntent = false;
      endBoost();
      unawaited(player.pause());
      _notify();
    }
    if (store.profileEpoch != _epoch ||
        store.locked ||
        !store.allowsSource(detail.drama.source)) {
      danmaku.setPlan(null);
    }
  }

  void _playerError(String error) {
    if (_closed || !_acceptErrors || error.trim().isEmpty) return;
    final target = _diagnosticAddress.firstMatch(error)?.group(0);
    final plan = _plan;
    final planned = plan?.local == true
        ? 'local_file'
        : _diagnosticPlaybackTarget(plan?.url);
    _diary(
      '[Play] 播放器报错：${_diagnostic(error)} '
      'error_target=${_diagnosticPlaybackTarget(target)} plan_target=$planned',
    );
    if (_canFallbackEngine) {
      unawaited(_fallbackEngine('player_error'));
      return;
    }
    _queueRecovery('player_error');
  }

  void _completed(bool completed) {
    if (!completed || _loading || _closed || !_acceptErrors || _error != null) {
      return;
    }
    final platform = player.platform;
    if (platform is IOSMpvQueuePlayer && platform.hasQueuedNext) return;
    final duration = player.state.duration;
    final position = player.state.position;
    if (_appliedIntroSeconds > 0 &&
        duration > Duration.zero &&
        duration.inSeconds <=
            _appliedIntroSeconds + dramaSkipIntroTailGuardSeconds) {
      _appliedIntroSeconds = 0;
      unawaited(play(_index, position: 0, applyIntro: false));
      return;
    }
    final autoAdvance = store.playbackPreferences.autoAdvance;
    if (duration <= Duration.zero
        ? position <= Duration.zero
        : position < duration - const Duration(seconds: 2)) {
      _queueRecovery('early_completion');
    } else if (_foreground && autoAdvance && hasNext && !_sleepAtEpisodeEnd) {
      unawaited(play(_index + 1));
    } else if (_foreground &&
        autoAdvance &&
        !_sleepAtEpisodeEnd &&
        detail.nextSeason != null) {
      unawaited(_playNextSeason());
    } else {
      if (_sleepAtEpisodeEnd) _clearSleep();
      _stop();
      _notify();
    }
  }

  void _queueRecovery(String reason) {
    if (_closed || !_acceptErrors || _error != null) return;
    _pendingError = true;
    if (!_foreground || (_errorTimer?.isActive ?? false)) return;
    final ticket = _generation;
    final position = player.state.position;
    _errorTimer = Timer(const Duration(milliseconds: 900), () {
      if (!_current(ticket) || !_foreground || !_acceptErrors) return;
      _pendingError = false;
      final state = player.state;
      if (state.playing &&
          !state.buffering &&
          (state.width ?? 0) > 0 &&
          state.position > position + const Duration(milliseconds: 300)) {
        return;
      }
      unawaited(_recover(reason));
    });
  }

  Future<void> _recover(String reason) async {
    final current = _plan;
    if (_closed ||
        !_acceptErrors ||
        !_foreground ||
        current == null ||
        _error != null) {
      return;
    }
    _acceptErrors = false;
    _syncHealthTimer();
    danmaku.setPlan(null);
    _errorTimer?.cancel();
    _pendingError = false;
    if (_canFallbackEngine) {
      await _fallbackEngine(reason);
      return;
    }
    final position = currentPosition;
    final action = current.local
        ? PlaybackRecoveryAction.stop
        : _recovery.next(current);
    _diary(
      '[Play] 自动恢复 原因=$reason 处理=${action.name} 线路=${current.routeIndex + 1}/${current.routeCount}',
    );
    if (action != PlaybackRecoveryAction.stop) {
      await play(_index, position: position, recovery: action);
      return;
    }
    _resumePosition = position;
    final ticket = _generation;
    try {
      await _serialize(() async {
        if (!_current(ticket)) return;
        try {
          await saveProgress();
          _openedIndex = -1;
          await player.stop();
        } finally {
          await _release(current.session);
        }
      });
    } catch (_) {}
    if (!_current(ticket)) return;
    _loading = false;
    _localFailure = current.local;
    _loginRequired = false;
    final symptom = switch (reason) {
      'position_stalled_20s' => tr('画面长时间没有进度'),
      'early_completion' => tr('视频提前结束'),
      'open_exception' => tr('视频打开失败'),
      _ => tr('播放器报错'),
    };
    _error = current.local
        ? tr('{0}，本地视频没能播放。可重试或重新下载，也可以改为在线播放。', [symptom])
        : tr('{0}，自动恢复未成功。可重试、换一集或选择其他清晰度。', [symptom]);
    _notify();
  }

  void _handleQueueTransition(({String tag, bool auto}) event) {
    if (_closed || _queuedPlan == null || event.tag != _queuedTag) return;
    if (player.platform is IOSMpvQueuePlayer) {
      _diary('[Play] mpv 队列切集 index=$_queuedIndex auto=${event.auto}');
      unawaited(
        _recordVideoDiagnostic(
          'queue transition index=$_queuedIndex auto=${event.auto}',
        ).catchError((Object _) {}),
      );
    }
    _flushTrace('switch');
    _trace.beginSwitch();
    _commitQueuedTransition(
      index: _queuedIndex,
      playWhenReady: _playIntent,
      auto: event.auto,
    );
  }

  void _dropQueuedNext() {
    final plan = _queuedPlan;
    final hadQueued =
        _queuedIndex >= 0 || plan != null || _queuedTag.isNotEmpty;
    _queuedPlan = null;
    _queuedIndex = -1;
    _queuedIntroSeconds = 0;
    _queuedTag = '';
    if (hadQueued) {
      unawaited(_queuePlayer?.clearNextItem().catchError((Object _) {}));
    }
    if (plan != null) unawaited(_release(plan.session));
  }

  Future<void> _handleOutputFallback(Map<String, Object?> event) async {
    if (_closed) return;
    final kind = event['kind'];
    final reason = event['reason'];
    final preferences = store.playbackPreferences;
    if (kind == 'dolbyVision' &&
        preferences.dolbyVisionPolicy != DolbyVisionPolicy.auto) {
      await store.setPlaybackPreferences(
        preferences.copyWith(dolbyVisionPolicy: DolbyVisionPolicy.auto),
      );
    }
    if (_closed) return;
    _diary('[Play] 输出策略回退（$kind/$reason），本次会话改用兼容输出');
    if (_canFallbackEngine) await _fallbackEngine('output_$kind');
  }

  Future<void> _fallbackEngine(String reason) async {
    final create = _nativeFallback;
    if (_closed || _engineFellBack || create == null || _queuePlayer == null) {
      return;
    }
    final ticket = ++_generation;
    _engineFellBack = true;
    _acceptErrors = false;
    _pendingError = false;
    _errorTimer?.cancel();
    final position = currentPosition;
    final plan = _plan;
    final previous = _player;
    _diary('[Play] ExoPlayer 播放失败（$reason），改用 mpv 继续播放');
    _dropQueuedNext();
    _dropStandby();
    final next = create();
    _player = next;
    _bind();
    _notify();
    var failed = false;
    try {
      await next.setVolume(_unmutedVolume);
      if (!_current(ticket)) return;
      if (plan != null) {
        await _configure(next, plan);
        if (!_current(ticket)) return;
        await _limitCache(next, !_engaged);
        if (!_current(ticket)) return;
        await next.open(
          Media(
            _mediaUrl(next, plan),
            httpHeaders: plan.headers,
            start: position > 0
                ? Duration(milliseconds: (position * 1000).round())
                : null,
          ),
          play: _foreground && _playIntent,
        );
        if (!_current(ticket)) return;
        _openedIndex = _index;
        _health.reset();
        await _setRate(_rate);
        if (!_current(ticket)) return;
        _loading = false;
        danmaku.setPlan(plan);
        _syncDanmaku();
      }
    } catch (error, stack) {
      failed = true;
      if (_current(ticket)) {
        _logOpenFailure('engine_fallback', error, stack, plan);
        _acceptErrors = true;
        _syncHealthTimer();
        _queueRecovery('engine_fallback');
      }
    } finally {
      unawaited(previous.dispose().catchError((Object _) {}));
    }
    if (failed || !_current(ticket)) return;
    _acceptErrors = true;
    _notify();
  }
}
