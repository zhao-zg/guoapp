part of 'playback_session.dart';

extension _SessionPlaybackMethods on PlaybackSession {
  void _pause() {
    if (!_usable || !_playIntent) return;
    if (ready && player.state.playing) {
      togglePlayback();
      return;
    }
    _stop();
    _cancelResumeWatchdog();
    _pausedSince = DateTime.now();
    _scheduleStandbyIdle();
    _notify();
  }

  void _stop() {
    _playIntent = false;
    _syncHealthTimer();
    endBoost();
    unawaited(player.pause());
    unawaited(saveProgress());
    _flushTrace('pause');
  }

  Future<void> _playNextSeason() async {
    final season = detail.nextSeason;
    if (season == null) return;
    _diary('[Play] 本季播完，切换到${season.label}');
    await _switchSeason(season, resume: false);
  }

  Future<bool> _switchSeason(DramaSeason season, {required bool resume}) async {
    if (_advancingSeason || !_usable) return false;
    _advancingSeason = true;
    final ticket = _generation;
    _dropStandby();
    _preloader.clear();
    _notify();
    try {
      await saveProgress();
      final next = await repository.detail(season.drama);
      if (!_current(ticket) || !_foreground) return false;
      if (next.episodes.isEmpty) {
        throw AppFailure(tr('{0}暂时没有可播放的分集', [season.label]));
      }
      final watch = resume ? store.watched(season.drama.id) : null;
      final index = resumeEpisodeIndex(next.episodes, watch);
      final position =
          watch != null &&
              !watch.finished &&
              watch.episode == next.episodes[index].number
          ? watch.position
          : 0.0;
      detail = DramaDetail(
        repository.catalogUpdates.current(season.drama).merge(next.drama),
        next.episodes,
        warning: next.warning,
        seasons: detail.seasons,
      );
      _skipRange = store.dramaSkip(detail.drama.id);
      _resetSkipEpisodeState();
      _dropQueuedNext();
      _openedIndex = -1;
      _index = index;
      _online = false;
      _notify();
      await play(index, position: position);
      return true;
    } catch (error) {
      _outroAdvancing = false;
      _diary('[Play] 切换${season.label}失败：${_diagnostic(error)}');
      if (_current(ticket)) _stop();
      _notify();
      return false;
    } finally {
      _advancingSeason = false;
    }
  }

  Future<void> _release(String session) async {
    if (session.isEmpty) return;
    await repository.release(session).catchError((Object _) {});
  }

  Future<void> _serialize(Future<void> Function() operation) {
    final next = _operations.catchError((Object _) {}).then((_) => operation());
    _operations = next;
    return next;
  }

  Future<void> _configure(Player target, PlaybackPlan plan) async {
    final platform = target.platform;
    if (platform is! NativePlayer) return;
    final decoder = store.playbackPreferences.televisionDecoder;
    final hwdec = switch (decoder) {
      TelevisionDecoder.software => 'no',
      TelevisionDecoder.hardwareDirect when Platform.isAndroid => 'mediacodec',
      TelevisionDecoder.hardware when Platform.isAndroid => 'mediacodec-copy',
      TelevisionDecoder.hardware when Platform.isIOS || Platform.isMacOS =>
        'videotoolbox-copy',
      TelevisionDecoder.hardware when Platform.isLinux => 'auto-copy',
      TelevisionDecoder.optimized || TelevisionDecoder.hardwareDirect
          when Platform.isIOS =>
        'videotoolbox,videotoolbox-copy',
      _ when Platform.isIOS => 'videotoolbox-copy',
      _ when Platform.isWindows => 'd3d11va',
      _ when Platform.isAndroid => 'auto-safe',
      _ when Platform.isMacOS => 'auto-safe',
      _ when Platform.isLinux => 'auto-safe',
      _ => null,
    };
    if (hwdec != null) {
      await platform.setProperty('hwdec', hwdec);
      if (Platform.isIOS) {
        String configured;
        try {
          configured = await platform.getProperty('hwdec');
          if (configured.isEmpty) configured = 'unavailable';
        } catch (error) {
          configured = tr('读取失败({0})', [error.runtimeType]);
        }
        final role = identical(target, _player) ? 'active' : 'standby';
        unawaited(
          _recordVideoDiagnostic(
            'configure player=$role session=${plan.session} '
            'decoder=${decoder.name} hwdec_requested=$hwdec '
            'hwdec_option=$configured',
          ),
        );
      }
    }
    if (Platform.isAndroid) {
      await platform.setProperty('hwdec-codecs', 'all');
      await platform.setProperty('vd-lavc-skiploopfilter', 'nonkey');
      await platform.setProperty('vd-lavc-threads', '0');
      await platform.setProperty('vd-lavc-fast', 'yes');
      await platform.setProperty('video-sync', 'audio');
      await platform.setProperty('framedrop', 'vo');
    }
    await platform.setProperty(
      'demuxer-lavf-o',
      [
        'seg_max_retry=3',
        'strict=experimental',
        'allowed_extensions=ALL',
        plan.local
            ? 'protocol_whitelist=[file,crypto,data]'
            : 'protocol_whitelist=[http,https,tcp,tls,crypto,data,file]',
        if (plan.decryptionKey.isNotEmpty)
          'decryption_key=${plan.decryptionKey}',
      ].join(','),
    );
    await platform.setProperty('network-timeout', '20');
    if (Platform.isLinux) {
      await platform.setProperty('audio-stream-silence', 'yes');
    }
    if (Platform.isIOS) {
      await platform.setProperty('vid', _videoHidden ? 'no' : 'auto');
    }
  }

  Future<void> _swap(int index, bool playWhenReady) async {
    _trace.beginOpen();
    final plan = _standbyPlan!;
    final next = _standby!;
    final introSeconds = _standbyIntroSeconds;
    final previous = _player;
    final previousPlan = _plan;
    final volume = previous.state.volume;
    unawaited(saveProgress());
    _preloader.clear();
    final ticket = ++_generation;
    _seekSequence++;
    _seekWatchdog?.cancel();
    _pendingError = false;
    _errorTimer?.cancel();
    _health.reset();
    _recovery.reset();
    _resetSkipEpisodeState();
    _playIntent = playWhenReady;
    _requestedStart = 0;
    _resumePosition = introSeconds.toDouble();
    _seekAllowDropUntil = null;
    _index = index;
    _audioDetected = false;
    _error = null;
    _localFailure = false;
    _loginRequired = false;
    _loading = false;
    _standbyPlan = null;
    _standbyIndex = -1;
    _standbyIntroSeconds = 0;
    _standbyOpen = false;
    _player = next;
    _standby = previous;
    _plan = plan;
    _bind();
    _openedIndex = index;
    _acceptErrors = true;
    _applyIntroNotice(introSeconds);
    final stopping = previous.stop().catchError((Object _) {});
    if (previousPlan != null) unawaited(_release(previousPlan.session));
    danmaku.setPlan(plan);
    _notify();
    _syncDanmaku();
    try {
      await _limitCache(next, false);
      await next.setVolume(volume);
      await _setRate(_rate);
      await stopping;
      await _selectAudio(next, true);
      if (_current(ticket) && _foreground && _playIntent) await next.play();
    } catch (error, stack) {
      if (_current(ticket)) {
        _logOpenFailure('swap', error, stack, plan);
        _queueRecovery('open_exception');
      }
    } finally {
      _trace.endOpen();
      _trace.endSwitch();
    }
  }

  void _prime() {
    final next = _index + 1;
    if (_closed || !_preloader.ready || next >= detail.episodes.length) {
      return;
    }
    final queue = _queuePlayer;
    if (queue != null) {
      if (_queuedIndex >= 0 ||
          _sleepAtEpisodeEnd ||
          !store.playbackPreferences.autoAdvance ||
          !ready ||
          _openedIndex != _index) {
        return;
      }
      final plan = _preloader.take(
        detail.drama,
        detail.episodes[next],
        quality: _quality,
        online: _online,
      );
      if (plan == null) return;
      final tag = 'ep:$next:${++_queueSequence}';
      final intro = _skipRange.intro;
      _queuedIndex = next;
      _queuedIntroSeconds = _skipRange.introSeconds;
      _queuedPlan = plan;
      _queuedTag = tag;
      _queuedAt = DateTime.now();
      unawaited(
        (queue is IOSMpvQueuePlayer
                ? queue.setNextPlan(plan, tag: tag, start: intro)
                : queue.setNextItem(
                    _mediaUrl(player, plan),
                    headers: plan.headers,
                    tag: tag,
                    start: intro,
                  ))
            .then((_) {
              if (queue is IOSMpvQueuePlayer && _queuedTag == tag) {
                _diary('[Play] mpv 下一集已提前入队 index=$next');
                unawaited(
                  _recordVideoDiagnostic(
                    'queue ready index=$next prefetched_bytes=${plan.prefetchedBytes} mpv=${queue.runtimeVersion}',
                  ).catchError((Object _) {}),
                );
              }
            })
            .catchError((Object error) {
              unawaited(
                _recordVideoDiagnostic(
                  'queue failed index=$next error=${_diagnostic(error)}',
                ).catchError((Object _) {}),
              );
              if (_queuedTag == tag) {
                _queueRetryAt = DateTime.now().add(const Duration(seconds: 30));
                _dropQueuedNext();
              }
            }),
      );
      return;
    }
    final standby = _standby;
    if (standby == null || _standbyIndex >= 0) {
      return;
    }
    _standbyIndex = next;
    final plan = _preloader.take(
      detail.drama,
      detail.episodes[next],
      quality: _quality,
      online: _online,
    );
    if (plan == null) {
      _standbyIndex = -1;
      return;
    }
    _standbyPlan = plan;
    final intro = _skipRange.intro;
    _standbyIntroSeconds = _skipRange.introSeconds;
    unawaited(_open(standby, plan, start: intro));
  }

  void _commitQueuedTransition({
    required int index,
    required bool playWhenReady,
    required bool auto,
  }) {
    final plan = _queuedPlan;
    if (plan == null || _closed) return;
    _trace.preloadHit();
    _trace.beginOpen();
    final introSeconds = _queuedIntroSeconds;
    _queueRetryAt = DateTime(2000);
    final previousPlan = _plan;
    if (auto) {
      unawaited(saveProgress());
    }
    _queuedPlan = null;
    _queuedIndex = -1;
    _queuedIntroSeconds = 0;
    _queuedTag = '';
    _preloader.clear();
    ++_generation;
    _seekSequence++;
    _seekWatchdog?.cancel();
    _pendingError = false;
    _errorTimer?.cancel();
    _health.reset();
    _recovery.reset();
    _resetSkipEpisodeState();
    _playIntent = playWhenReady;
    _requestedStart = 0;
    _resumePosition = introSeconds.toDouble();
    _seekAllowDropUntil = null;
    _index = index;
    _openedIndex = index;
    _audioDetected = false;
    _error = null;
    _localFailure = false;
    _loginRequired = false;
    _loading = false;
    _plan = plan;
    _acceptErrors = true;
    if (introSeconds > 0) {
      _awaitingQueuedDuration = true;
      _queuedPreviousDuration = player.state.duration;
    }
    _applyIntroNotice(introSeconds, deferGuard: true);
    if (previousPlan != null) unawaited(_release(previousPlan.session));
    danmaku.setPlan(plan);
    _notify();
    _syncDanmaku();
    _trace.endOpen();
    _trace.endSwitch();
  }

  Future<void> _open(
    Player standby,
    PlaybackPlan plan, {
    Duration start = Duration.zero,
  }) async {
    try {
      await _configure(standby, plan);
      await _limitCache(standby, true);
      await _selectAudio(standby, false);
      await standby.open(
        Media(
          plan.url,
          httpHeaders: plan.headers,
          start: start > Duration.zero ? start : null,
        ),
        play: false,
      );
    } catch (_) {
      if (identical(_standbyPlan, plan)) _dropStandby();
      return;
    }
    if (_closed || !identical(_standbyPlan, plan)) return;
    _standbyOpen = true;
    _standbyAt = DateTime.now();
    _notify();
  }

  void _dropStandby() {
    _cancelStandbyIdle();
    final plan = _standbyPlan;
    final opened = _standbyOpen || plan != null;
    _standbyPlan = null;
    _standbyIndex = -1;
    _standbyIntroSeconds = 0;
    _standbyOpen = false;
    if (opened) unawaited(_standby?.stop().catchError((Object _) {}));
    if (plan != null) unawaited(_release(plan.session));
  }

  Future<void> _limitCache(Player target, bool limited) async {
    final platform = target.platform;
    if (platform is! NativePlayer) return;
    await platform.setProperty(
      'demuxer-max-bytes',
      '${(limited ? 4 : 32) * 1024 * 1024}',
    );
  }

  Future<void> _selectAudio(Player target, bool enabled) async {
    final platform = target.platform;
    if (platform is! NativePlayer || (!Platform.isIOS && !Platform.isLinux)) {
      return;
    }
    await platform.setProperty('aid', enabled ? 'auto' : 'no');
  }

  void _setPlaying(bool playing, {bool toggle = false}) {
    if (!_usable) return;
    if (!ready) {
      if (!toggle && _loading && _error == null && _playIntent != playing) {
        _playIntent = playing;
        _notify();
      }
      return;
    }
    endBoost();
    _playIntent = playing;
    _health.reset();
    if (_playIntent) {
      _cancelStandbyIdle();
      final paused = _takePausedSeconds();
      if (paused >= 5) _diary('[Play] 恢复播放，已暂停 $paused 秒');
      if (!local && paused >= 5) _armResumeWatchdog();
      _holdNetworkSpeed();
    } else {
      _cancelResumeWatchdog();
      _pausedSince = DateTime.now();
      _scheduleStandbyIdle();
    }
    if (_playIntent && player.state.completed) {
      unawaited(play(_index));
      return;
    }
    if (_playIntent && _staleAudio) {
      _staleAudio = false;
      final position = _effectivePosition(player.state.position);
      if (player.state.duration > Duration.zero && position > Duration.zero) {
        final target = player;
        final generation = _generation;
        unawaited(
          target
              .seek(position)
              .then((_) async {
                if (_current(generation) &&
                    _playIntent &&
                    !target.state.playing) {
                  await target.play();
                }
              })
              .catchError((Object _) {}),
        );
      } else {
        unawaited(player.play());
      }
    } else if (toggle) {
      unawaited(player.playOrPause());
    } else {
      unawaited(playing ? player.play() : player.pause());
    }
    if (!_playIntent) unawaited(saveProgress());
    _syncDanmaku();
    _notify();
  }

  int _takePausedSeconds() {
    final since = _pausedSince;
    _pausedSince = null;
    if (since == null) return 0;
    return DateTime.now().difference(since).inSeconds;
  }

  void _armResumeWatchdog() {
    _cancelResumeWatchdog();
    final position = player.state.position;
    _resumeTimer = Timer(const Duration(seconds: 5), () {
      _resumeTimer = null;
      if (_closed || !_playIntent) return;
      final current = player.state.position;
      if (current > position) return;
      if (current != position &&
          _isUnexpectedPositionDrop(current) &&
          current > const Duration(seconds: 1)) {
        return;
      }
      _diary('[Play] 恢复后 5 秒没有进展，重新加载当前集');
      unawaited(_reviveCurrent());
    });
  }

  void _cancelResumeWatchdog() {
    _resumeTimer?.cancel();
    _resumeTimer = null;
  }

  Future<void> _reviveCurrent() =>
      _reopen(Duration(milliseconds: (_resumePosition * 1000).round()));

  Future<void> _reopen(Duration target) async {
    final position = target.inMilliseconds / 1000;
    _resumePosition = position;
    _seekAllowDropUntil = null;
    final plan = _plan;
    if (plan == null || plan.local || plan.url.isEmpty) {
      if (!local) await play(_index, position: position);
      return;
    }
    try {
      _health.reset();
      _staleAudio = false;
      await player.open(
        Media(
          _mediaUrl(player, plan),
          httpHeaders: plan.headers,
          start: position > 0
              ? Duration(milliseconds: (position * 1000).round())
              : null,
          extras: {'tag': 'ep:$_index:${++_queueSequence}'},
        ),
        play: _foreground && _playIntent,
      );
      _dropQueuedNext();
      _openedIndex = _index;
    } catch (_) {
      if (_closed) return;
      await play(_index, position: position);
    }
  }

  void _scheduleStandbyIdle() {
    _cancelStandbyIdle();
    if (_standby == null) return;
    _standbyIdleTimer = Timer(const Duration(minutes: 1), () {
      _standbyIdleTimer = null;
      if (_closed || _playIntent || _standbyIndex < 0) return;
      _dropStandby();
    });
  }

  void _cancelStandbyIdle() {
    _standbyIdleTimer?.cancel();
    _standbyIdleTimer = null;
  }

  Future<void> _setRate(double value) {
    _rates = _rates
        .catchError((Object _) {})
        .then((_) => player.setRate(value));
    return _rates.catchError((Object _) {});
  }

  Future<void> _savePreferences(PlaybackPreferences preferences) async {
    if (!_usable) throw StateError(tr('当前用户已变更'));
    await store.setPlaybackPreferences(preferences);
    if (!_usable) throw StateError(tr('当前用户已变更'));
  }

  void _setVisible(bool visible) {
    if (_visible == visible) return;
    _visible = visible;
    if (!visible && _backgroundPlayback) {
      _diary('[Play] 应用不可见，后台继续播放');
    }
    if (!Platform.isIOS) return;
    if (visible) {
      _dropStandby();
      _preloader.clear();
    }
    _syncVideoVisibility();
  }

  void _syncVideoVisibility() {
    if (!Platform.isIOS) return;
    for (final target in [_player, ?_standby]) {
      final platform = target.platform;
      if (platform is! NativePlayer) continue;
      unawaited(
        platform
            .setProperty('vid', _videoHidden ? 'no' : 'auto')
            .catchError((Object _) {}),
      );
    }
  }
}
