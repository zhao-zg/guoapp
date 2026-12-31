part of 'playback_session.dart';

extension _SessionHealthMethods on PlaybackSession {
  void _holdNetworkSpeed() {
    _speedResumeAt = player.state.position;
    _speedResumeDeadline = DateTime.now().add(const Duration(seconds: 15));
  }

  void _diary(String message, {String? event, String? level}) {
    if (!_usable || store.locked || incognito) return;
    DiaryService.add(
      message,
      source: detail.drama.source,
      event: event,
      level: level,
    );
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
      _engineSummary,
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
      '${_diagnostic(frames, plan: plan, limit: 1500)}',
      event: 'play.open_failed',
      level: 'error',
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
    if (!_usable || store.locked || incognito) return Future<void>.value();
    return repository
        .recordVideoDiagnostic(
          DiaryService.sanitize(message),
          source: detail.drama.source,
        )
        .catchError((Object _) {});
  }

  void _logMpvHardware(Player target, PlayerLog log) {
    final message = log.text.trim();
    if (_closed ||
        (!_mpvHardwareLog.hasMatch(log.prefix) &&
            !_mpvHardwareLog.hasMatch(message))) {
      return;
    }
    final active = identical(target, _player);
    final role = active ? 'active' : 'standby';
    final line = _diagnostic(
      '[${log.prefix}/${log.level}] $message',
      plan: active ? _plan : _standbyPlan,
    );
    unawaited(_recordVideoDiagnostic('mpv player=$role $line'));
  }

  void _buffering(bool buffering) {
    _stallTimer?.cancel();
    if (buffering) {
      _stallTimer = Timer(const Duration(milliseconds: 500), () {
        if (_closed || !player.state.buffering) return;
        if (!_stalled && _shouldMonitorHealth) {
          _diary('[Play] 持续缓冲 $_playbackSummary', event: 'play.buffering');
        }
        _stalled = true;
        _trace.stallStart();
        _notify();
      });
    } else if (_stalled) {
      _stalled = false;
      _trace.stallEnd();
      if (_shouldMonitorHealth) {
        _diary('[Play] 缓冲结束 $_playbackSummary', event: 'play.buffered');
      }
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
      _logPlaybackStart();
      _healthTimer ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => _checkHealth(),
      );
    } else {
      _healthTimer?.cancel();
      _healthTimer = null;
      _queueStartup = null;
      _switchClock = null;
      _swapStartup = null;
      _health.reset();
    }
  }

  void _checkHealth() {
    if (!_shouldMonitorHealth) {
      _syncHealthTimer();
      return;
    }
    final state = player.state;
    final now = DateTime.now();
    final queued = _queueStartup;
    if (queued != null &&
        _visible &&
        queued.timedOut(
          now: now,
          buffer: state.buffer,
          playing: state.playing,
          buffering: state.buffering,
        )) {
      _diary('[Play] 队列切集起播超时 $_playbackSummary', event: 'play.queue_timeout');
      unawaited(_recover('queue_start_timeout'));
      return;
    }
    final startup = _swapStartup;
    if (startup != null) {
      if (state.position > startup.position) {
        _swapStartup = null;
      } else if (_visible &&
          !state.playing &&
          !state.buffering &&
          !now.isBefore(startup.deadline)) {
        _diary('[Play] 切集起播超时 episode=${detail.episodes[_index].number}');
        unawaited(_recover('standby_start_timeout'));
        return;
      }
    }
    if (_health.stalled(
      position: state.position,
      playing: state.playing || state.buffering,
      foreground: _foreground,
      now: now,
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
      '[Play] 播放器报错：${_diagnostic(error, plan: plan)} '
      'error_target=${_diagnosticPlaybackTarget(target)} plan_target=$planned $_playbackSummary',
      event: 'play.player_error',
      level: 'error',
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
    final queueTimeout = reason == 'queue_start_timeout';
    if (_canFallbackEngine && !queueTimeout) {
      await _fallbackEngine(reason);
      return;
    }
    final position = currentPosition;
    final action = current.local
        ? PlaybackRecoveryAction.stop
        : _recovery.next(
            current,
            preferRefresh: queueTimeout || reason == 'standby_start_timeout',
          );
    _diary(
      '[Play] 自动恢复 原因=$reason 处理=${action.name} 线路=${current.routeIndex + 1}/${current.routeCount}',
      event: 'play.recovery',
      level: action == PlaybackRecoveryAction.stop ? 'error' : 'warning',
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
    _commitQueuedTransition(
      index: _queuedIndex,
      playWhenReady: _playIntent,
      auto: event.auto,
    );
  }

  void _dropQueuedNext() {
    _queuedAdvanceClock = null;
    final plan = _queuedPlan;
    final hadQueued =
        _queuedIndex >= 0 || plan != null || _queuedTag.isNotEmpty;
    _queuedPlan = null;
    _queuedSourceDuration = Duration.zero;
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

  String _diagnostic(Object error, {PlaybackPlan? plan, int limit = 300}) {
    var text = DiaryService.sanitize(
      error is FileSystemException
          ? '${error.message} ${error.osError ?? ''}'.trim()
          : rawFailureMessage(error),
    );
    for (final value in [
      detail.drama.title,
      if (_index >= 0 && _index < detail.episodes.length) episode.title,
      if (plan != null) ...[
        plan.decryptionKey,
        plan.session,
        ...plan.headers.values,
      ],
    ]) {
      if (value.isNotEmpty) text = text.replaceAll(value, '[已隐藏]');
    }
    return text.length > limit ? text.substring(0, limit) : text;
  }

  String get _engineSummary {
    final platform = player.platform;
    if (platform is AndroidExoPlayer) {
      return 'backend=exoplayer software=${platform.software} low_memory=${platform.lowMemory}';
    }
    final backend = platform is NativePlayer ? 'mpv' : platform.runtimeType;
    return 'backend=$backend decoder=${store.playbackPreferences.televisionDecoder.name}';
  }

  String get _playbackSummary {
    final state = player.state;
    return 'index=$_index position_ms=${state.position.inMilliseconds} '
        'duration_ms=${state.duration.inMilliseconds} buffer_ms=${state.buffer.inMilliseconds} '
        'ahead_ms=${(state.buffer - state.position).inMilliseconds} '
        'playing=${state.playing} buffering=${state.buffering} foreground=$_foreground '
        'engaged=$_engaged local=${_plan?.local}';
  }

  void _logPlaybackStart() {
    if (_startedGeneration == _generation ||
        !_shouldMonitorHealth ||
        _openedIndex != _index ||
        !player.state.playing) {
      return;
    }
    _startedGeneration = _generation;
    _diary(
      '[Play] 开始播放 $_engineSummary $_playbackSummary',
      event: 'play.start',
    );
  }

  Future<void> _sampleResources() async {
    final generation = _generation;
    final speed = await networkSpeed().timeout(
      const Duration(seconds: 2),
      onTimeout: () => null,
    );
    if (!_current(generation) ||
        store.locked ||
        incognito ||
        !_shouldMonitorHealth) {
      return;
    }
    final backend = player.platform;
    int? dropped;
    try {
      if (backend is NativePlayer) {
        dropped = int.tryParse(
          await backend
              .getProperty('frame-drop-count')
              .timeout(const Duration(seconds: 1)),
        );
      } else if (backend is AndroidExoPlayer) {
        final info = await backend.videoDiagnostics().timeout(
          const Duration(seconds: 1),
        );
        dropped = (info?['droppedFrames'] as num?)?.toInt();
      }
    } catch (_) {
      dropped = null;
    }
    if (!_current(generation) ||
        store.locked ||
        incognito ||
        !_shouldMonitorHealth) {
      return;
    }
    await RuntimeDiagnostics.instance.sample(
      speed: speed,
      droppedFrames: dropped,
    );
  }
}
