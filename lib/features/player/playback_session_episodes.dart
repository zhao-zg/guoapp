part of 'playback_session.dart';

extension PlaybackSessionEpisodes on PlaybackSession {
  Future<void> play(
    int index, {
    double position = 0,
    PlaybackRecoveryAction? recovery,
    bool playWhenReady = true,
    bool applyIntro = true,
  }) async {
    if (!_usable || index < 0 || index >= detail.episodes.length) return;
    final switched = _openedIndex >= 0;
    if (switched) {
      _flushTrace('switch');
      _trace.beginSwitch();
    }
    _queueRetryAt = DateTime(2000);
    _swapStartup = null;
    _queueStartup = null;
    final switching = index != _index;
    _switchClock = null;
    final clock = switching && _exoQueue ? (Stopwatch()..start()) : null;
    if (_exoQueue && _queuedExpired) _dropQueuedNext();
    endBoost();
    _staleAudio = false;
    _cancelResumeWatchdog();
    if (index != _index) _online = false;
    final skipIntro =
        applyIntro &&
        recovery == null &&
        position <= 0 &&
        _skipRange.introSeconds > 0;
    final introSeconds = skipIntro ? _skipRange.introSeconds : 0;
    final effectivePosition = skipIntro ? introSeconds.toDouble() : position;
    if (recovery == null &&
        position == 0 &&
        _standbyOpen &&
        _standbyIndex == index &&
        _standbyIntroSeconds == introSeconds &&
        !_online) {
      if (!_standby!.state.completed &&
          DateTime.now().isBefore(_standbyDeadline)) {
        _trace.preloadHit();
        return _swap(index, playWhenReady);
      }
      _diary('[Play] 丢弃已结束或过期的预开结果 episode=${detail.episodes[index].number}');
    }
    if (recovery == null &&
        position == 0 &&
        _queuedPlan != null &&
        _queuedIndex == index &&
        _queuedIntroSeconds == introSeconds &&
        !_online) {
      final queue = _queuePlayer;
      if (queue != null) {
        unawaited(saveProgress());
        final selectedTag = _queuedTag;
        final generation = _generation;
        _playIntent = playWhenReady;
        _queuedAdvanceClock = clock;
        final advanced = await queue
            .advanceNextItem(play: _foreground && playWhenReady)
            .catchError((Object _) => false);
        if (!_current(generation)) return;
        playWhenReady = _playIntent;
        if (advanced && _queuedTag == selectedTag) {
          _commitQueuedTransition(
            index: index,
            playWhenReady: playWhenReady,
            auto: false,
          );
          return;
        }
      }
    }
    _dropStandby();
    _dropQueuedNext();
    final handoff = switching && _exoQueue && recovery == null
        ? _preloader.beginHandoff(
            detail.drama,
            detail.episodes[index],
            quality: _quality,
            online: _online,
          )
        : null;
    PlaybackPlan? takePreload() => _preloader.take(
      detail.drama,
      detail.episodes[index],
      quality: _quality,
      online: _online,
    );
    var warmed = recovery == null && handoff == null ? takePreload() : null;
    if (recovery != null) _preloader.clear();
    final ticket = ++_generation;
    _seekSequence++;
    _seekWatchdog?.cancel();
    danmaku.setPlan(null);
    _acceptErrors = false;
    _pendingError = false;
    _errorTimer?.cancel();
    _health.reset();
    _resetSkipEpisodeState();
    if (recovery == null) {
      _recovery.reset();
      _playIntent = playWhenReady;
    }
    _diary(
      '[Play] ${switching ? '切集' : '准备播放'} from=$_index index=$index '
      'preloaded=${warmed != null} autoplay=$_playIntent $_engineSummary',
      event: switching ? 'play.switch' : 'play.open',
    );
    _requestedStart = position;
    _resumePosition = effectivePosition;
    _seekAllowDropUntil = null;
    _index = index;
    _audioDetected = false;
    _loading = true;
    _error = null;
    _localFailure = false;
    _loginRequired = false;
    _loadingMessage = switch (recovery) {
      PlaybackRecoveryAction.alternative => tr('正在切换备用线路'),
      PlaybackRecoveryAction.refresh => tr('正在重新获取播放地址'),
      _ => tr('正在准备播放'),
    };
    _notify();
    PlaybackPlan? prepared;
    PlaybackPlan? retained;
    var installed = false;
    var stage = 'player.stop';
    try {
      await _serialize(() async {
        if (!_current(ticket)) return;
        unawaited(saveProgress());
        final previousIndex = _openedIndex;
        _openedIndex = -1;
        final platform = player.platform;
        if (platform is AndroidExoPlayer) {
          if (previousIndex >= 0 || _plan != null) {
            await platform.stop(
              replacing:
                  previousIndex >= 0 &&
                  previousIndex != index &&
                  recovery == null &&
                  _visible,
            );
          }
        } else {
          await player.stop();
        }
        final previous = _plan;
        _plan = null;
        if (recovery == PlaybackRecoveryAction.alternative) {
          retained = previous;
        } else if (previous != null) {
          unawaited(_release(previous.session));
        }
      });
      if (!_current(ticket)) return;
      if (handoff != null) {
        await handoff;
        if (!_current(ticket)) return;
        warmed = takePreload();
        _diary(
          '[Play] 切集接管预加载 index=$index hit=${warmed != null} elapsed_ms=${clock?.elapsedMilliseconds}',
          event: 'play.preload',
        );
      }
      _trace.beginResolve();
      stage = 'prepare';
      final prepareAt = clock?.elapsedMilliseconds;
      if (retained != null) {
        prepared = await _loader.fallback(retained!);
      } else if (warmed != null) {
        _trace.preloadHit();
        final plan = warmed;
        warmed = null;
        prepared = await _loader.use(plan);
      } else {
        prepared = await _loader.load(
          detail.drama,
          detail.episodes[index],
          quality: _quality,
          online: _online,
        );
      }
      _trace.endResolve();
      if (prepared == null) return;
      final plan = prepared;
      final preparedAt = clock?.elapsedMilliseconds;
      await _serialize(() async {
        if (!_current(ticket)) {
          await _release(plan.session);
          return;
        }
        if (plan.url.isEmpty) throw AppFailure(tr('站源未返回播放地址，请重试'));
        stage = 'configure';
        await _configure(player, plan);
        stage = 'cache';
        await _limitCache(player, !_engaged);
        stage = 'audio';
        await _selectAudio(player, true);
        _plan = plan;
        installed = true;
        _acceptErrors = true;
        if (Platform.isIOS) {
          _openingVideoGeneration = ticket;
          _notify();
        }
        final startPlaying = _foreground && _playIntent;
        stage = 'media';
        final media = Media(
          _mediaUrl(player, plan),
          httpHeaders: plan.headers,
          start: effectivePosition > 0
              ? Duration(milliseconds: (effectivePosition * 1000).round())
              : null,
          extras: {'tag': 'ep:$index:${++_queueSequence}'},
        );
        _trace.beginOpen();
        stage = 'player.open';
        await player.open(media, play: startPlaying);
        if (!_current(ticket)) return;
        _trace.endOpen();
        if (switched) _trace.endSwitch();
        stage = 'after_open';
        if (clock != null && preparedAt != null && prepareAt != null) {
          _diary(
            '[Play] 切集打开 index=$index prepare_ms=${preparedAt - prepareAt} open_ms=${clock.elapsedMilliseconds - preparedAt}',
            event: 'play.open',
          );
        }
        _openedIndex = index;
        _health.reset();
        await _setRate(_rate);
        if (!_current(ticket)) return;
        _loading = false;
        _switchClock = _visible && _playIntent ? clock : null;
        _applyIntroNotice(skipIntro ? introSeconds : 0);
        final keepPlaying = _foreground && _playIntent;
        if (startPlaying != keepPlaying) {
          await (keepPlaying ? player.play() : player.pause());
          if (!_current(ticket)) return;
        }
        _notify();
        danmaku.setPlan(plan);
        _syncDanmaku();
      });
    } catch (error, stack) {
      if (_current(ticket)) {
        if (handoff != null && _preloader.handingOff) _preloader.clear();
        _logOpenFailure(stage, error, stack, prepared);
        if (prepared != null && identical(_plan, prepared)) {
          _acceptErrors = true;
          if (_canFallbackEngine) {
            await _fallbackEngine('open_exception');
          } else {
            _queueRecovery('open_exception');
          }
        } else {
          if (prepared != null) await _release(prepared.session);
          if (_current(ticket)) {
            _outroAdvancing = false;
            _loading = false;
            _localFailure = error is AppFailure && error.code == 'local_media';
            _loginRequired =
                error is AppFailure && error.code == 'source_login';
            _error = error is AppFailure
                ? error.message
                : tr('无法播放这一集，请重试或换一集。');
            _notify();
          }
        }
      } else if (prepared != null && !installed) {
        await _release(prepared.session);
      }
    } finally {
      if (_openingVideoGeneration == ticket) _openingVideoGeneration = null;
      if (warmed != null) await _release(warmed.session);
      if (retained != null) await _release(retained!.session);
    }
  }

  Future<int?> networkSpeed() async {
    final platform = player.platform;
    if (_closed || local) return null;
    if (platform is! NativePlayer && platform is! SeamlessQueuePlayer) {
      return null;
    }
    if (_speedReading || _loading || !_foreground || !player.state.playing) {
      return _networkSpeed;
    }
    final resumeAt = _speedResumeAt;
    if (resumeAt != null) {
      final progressed =
          player.state.position > resumeAt + const Duration(milliseconds: 500);
      if (!progressed && DateTime.now().isBefore(_speedResumeDeadline!)) {
        return _networkSpeed;
      }
      _speedResumeAt = null;
      _speedResumeDeadline = null;
    }
    if (player.state.buffering) return _networkSpeed;
    _speedReading = true;
    try {
      final int? speed;
      if (platform is SeamlessQueuePlayer) {
        speed = await (platform as SeamlessQueuePlayer)
            .networkSpeedBytesPerSecond();
      } else {
        final value = await (platform as NativePlayer).getProperty(
          'cache-speed',
        );
        speed = double.tryParse(value)?.round();
      }
      if (speed != null) _networkSpeed = speed;
      return _networkSpeed;
    } catch (_) {
      return _networkSpeed;
    } finally {
      _speedReading = false;
    }
  }

  void start(int index, {double position = 0}) {
    if (!_usable) return;
    final wasEngaged = _engaged;
    _engaged = true;
    if (index != _index ||
        (position - _requestedStart).abs() > .5 ||
        _error != null) {
      unawaited(play(index, position: position));
      return;
    }
    _playIntent = true;
    if (!wasEngaged) unawaited(_limitCache(player, false));
    if (ready) {
      unawaited(player.play());
      if (!wasEngaged && _appliedIntroSeconds > 0) {
        _emitSkipNotice(tr('已跳过片头'));
      }
    }
    _notify();
  }

  Future<void> retry() =>
      play(_index, position: currentPosition, playWhenReady: true);

  Future<void> retryFromStart() => play(_index, applyIntro: false);

  /// 手动切下一条线路：直播没有「进度」概念，重开时从 0 开始。
  Future<void> switchRoute() => play(
    _index,
    position: live ? 0 : currentPosition,
    recovery: PlaybackRecoveryAction.alternative,
  );

  Future<void> switchOnline() {
    _online = true;
    return retry();
  }

  /// 手动换源：把这部剧换成另一个站源的同名条目，接着播当前这一集。
  ///
  /// 只替换 [detail]，播放器实例不动，所以不会重建视频面、闪一下黑屏。
  /// 集数按「第几集」对齐，目标源没有这一集时退回按位置对齐。
  Future<void> switchSource(
    DramaDetail next, {
    bool playWhenReady = true,
  }) async {
    if (!_usable || next.episodes.isEmpty) return;
    if (next.drama.id == detail.drama.id &&
        identical(next.episodes, detail.episodes)) {
      return;
    }
    // 先按旧条目把进度记下来再换，否则 play() 里的 saveProgress 会把旧集数的
    // 位置记到新条目头上。
    await saveProgress(quiet: true);
    _openedIndex = -1;
    final current = _index >= 0 && _index < detail.episodes.length
        ? detail.episodes[_index]
        : null;
    var target = current == null
        ? -1
        : next.episodes.indexWhere((item) => item.number == current.number);
    if (target < 0) {
      target = _index < next.episodes.length
          ? _index
          : next.episodes.length - 1;
    }
    detail = next;
    _online = false;
    _localFailure = false;
    _loginRequired = false;
    _recovery.reset();
    _preloader.clear();
    _notify();
    await play(target, playWhenReady: playWhenReady);
  }

  Future<bool> next() async {
    if (!hasNext) return false;
    await play(_index + 1);
    return true;
  }

  Future<bool> previous() async {
    if (!hasPrevious) return false;
    await play(_index - 1);
    return true;
  }

  void togglePlayback() => _setPlaying(!player.state.playing, toggle: true);

  void setPlaying(bool playing) => _setPlaying(playing);
}
