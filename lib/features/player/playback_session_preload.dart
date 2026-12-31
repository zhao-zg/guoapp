part of 'playback_session.dart';

extension _SessionPreloadMethods on PlaybackSession {
  Future<void> _swap(int index, bool playWhenReady) async {
    _trace.beginOpen();
    final plan = _standbyPlan!;
    _diary('[Play] 预开切集 from=$_index index=$index', event: 'play.switch');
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
    _detachStandby();
    _player = next;
    _standby = previous;
    _plan = plan;
    _bind();
    _openedIndex = index;
    _acceptErrors = true;
    if (!plan.local && _foreground && _playIntent) {
      _swapStartup = (
        position: next.state.position,
        deadline: DateTime.now().add(const Duration(seconds: 5)),
      );
    }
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
      _queuedSourceDuration = player.state.duration;
      _queuedTag = tag;
      final limit = DateTime.now().add(const Duration(minutes: 8));
      _queuedDeadline = _exoQueue
          ? PlaybackPreloader.deadlineFor(plan, limit)
          : limit;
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
              if (_queuedTag != tag) return;
              final version = queue is IOSMpvQueuePlayer
                  ? ' mpv=${queue.runtimeVersion}'
                  : '';
              _diary(
                '[Play] 下一集已入队 index=$next prefetched_bytes=${plan.prefetchedBytes}$version',
                event: 'play.preload',
              );
            })
            .catchError((Object error) {
              if (_queuedTag == tag) {
                _diary(
                  '[Play] 下一集入队失败 index=$next error=${error.runtimeType}',
                  event: 'play.preload_failed',
                  level: 'warning',
                );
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
    if (_exoQueue && _queuedExpired) {
      if (auto) {
        unawaited(_saveProgress(completedDuration: _queuedSourceDuration));
        _openedIndex = -1;
      }
      _dropQueuedNext();
      _diary('[Play] 队列地址过期，重新获取 index=$index', event: 'play.switch');
      unawaited(play(index, playWhenReady: playWhenReady));
      return;
    }
    _diary(
      '[Play] 队列切集 from=$_index index=$index auto=$auto',
      event: 'play.switch',
    );
    final introSeconds = _queuedIntroSeconds;
    _queueRetryAt = DateTime(2000);
    final previousPlan = _plan;
    if (auto) {
      unawaited(_saveProgress(completedDuration: _queuedSourceDuration));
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
      _queuedPreviousDuration = _queuedSourceDuration;
    }
    _trace.preloadHit();
    _trace.beginOpen();
    _trace.endOpen();
    _trace.endSwitch();
    if (_exoQueue && !plan.local && playWhenReady && _visible && _foreground) {
      _switchClock = _queuedAdvanceClock ?? (Stopwatch()..start());
      _queueStartup = QueueStartup(DateTime.now());
    } else {
      _queueStartup = null;
      _switchClock = null;
    }
    _queuedAdvanceClock = null;
    _applyIntroNotice(introSeconds, deferGuard: true);
    if (previousPlan != null) unawaited(_release(previousPlan.session));
    danmaku.setPlan(plan);
    _notify();
    _syncDanmaku();
  }

  Future<void> _open(
    Player standby,
    PlaybackPlan plan, {
    Duration start = Duration.zero,
  }) async {
    bool current() =>
        _usable &&
        identical(_standbyPlan, plan) &&
        identical(_standby, standby);
    _standbyErrors = standby.stream.error.listen((message) {
      if (current() && message.trim().isNotEmpty) _failStandby('player_error');
    });
    try {
      await _configure(standby, plan);
      if (!current()) return;
      await _limitCache(standby, true);
      if (!current()) return;
      await _selectAudio(standby, false);
      if (!current()) return;
      await standby.open(
        Media(
          plan.url,
          httpHeaders: plan.headers,
          start: start > Duration.zero ? start : null,
        ),
        play: false,
      );
    } catch (_) {
      if (current()) _failStandby('open_exception');
      return;
    }
    if (!current()) return;
    final now = DateTime.now();
    _standbyDeadline = PlaybackPreloader.deadlineFor(
      plan,
      now.add(const Duration(minutes: 8)),
    );
    if (!now.isBefore(_standbyDeadline) || standby.state.completed) {
      _failStandby(standby.state.completed ? 'completed' : 'expired');
      return;
    }
    _standbyOpen = true;
    _diary('[Play] 下一集已预开 index=$_standbyIndex', event: 'play.preload');
    _notify();
  }

  void _dropStandby() {
    final plan = _standbyPlan;
    _detachStandby();
    if (plan == null) return;
    unawaited(_standby?.stop().catchError((Object _) {}));
    unawaited(_release(plan.session));
  }

  void _failStandby(String reason) {
    _diary(
      '[Play] 丢弃下一集预开结果 index=$_standbyIndex reason=$reason',
      event: 'play.preload_failed',
      level: 'warning',
    );
    _queueRetryAt = DateTime.now().add(const Duration(seconds: 30));
    _dropStandby();
    _notify();
  }

  void _detachStandby() {
    _cancelStandbyIdle();
    unawaited(_standbyErrors?.cancel());
    _standbyErrors = null;
    _standbyPlan = null;
    _standbyIndex = -1;
    _standbyIntroSeconds = 0;
    _standbyOpen = false;
  }
}
