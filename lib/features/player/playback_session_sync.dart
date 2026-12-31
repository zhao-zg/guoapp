part of 'playback_session.dart';

extension _SessionSyncMethods on PlaybackSession {
  bool _isUnexpectedPositionDrop(Duration position) {
    if (_openedIndex != _index || _resumePosition < 15) return false;
    final allowUntil = _seekAllowDropUntil;
    if (allowUntil != null && DateTime.now().isBefore(allowUntil)) {
      return false;
    }
    return position.inMilliseconds / 1000 < _resumePosition - 10;
  }

  Duration _effectivePosition(Duration position) =>
      _isUnexpectedPositionDrop(position)
      ? Duration(milliseconds: (_resumePosition * 1000).round())
      : position;

  PlaybackPreferences get _preferences => store.playbackPreferences.copyWith(
    speed: _speed,
    quality: _quality,
    danmaku: _danmakuEnabled,
    videoFit: _videoFit,
  );

  double get _rate => _boosting ? store.playbackPreferences.boostSpeed : _speed;

  void _syncDanmakuOptions() {
    if (_closed) return;
    final preferences = store.playbackPreferences;
    danmaku.setMergeWindow(preferences.danmakuMerge);
    danmaku.setBlockedWords(preferences.danmakuWords);
    danmaku.setBlockEnabled(preferences.danmakuBlockEnabled);
    final exoPlatform = player.platform;
    final useSurfaceView =
        exoPlatform is AndroidExoPlayer && exoPlatform.useSurfaceView;
    danmaku.setSurfaceViewMode(useSurfaceView);
    if (useSurfaceView) {
      final style = DanmakuStyle.of(preferences);
      danmaku.setStyle(
        scale: style.scale,
        color: style.color.toARGB32(),
        opacity: style.opacity,
        bold: style.bold,
        stroke: style.stroke,
        shadow: style.shadow,
        coverage: style.coverage.fraction,
        speed: style.speed,
      );
      final videoSize = _videoSize;
      danmaku.setGeometry(
        videoWidth: videoSize?.width.round() ?? 0,
        videoHeight: videoSize?.height.round() ?? 0,
        fit: _videoFit.name,
      );
    }
    if (!preferences.preload) {
      _preloader.clear();
      _dropStandby();
      _dropQueuedNext();
    } else if (!preferences.autoAdvance) {
      _dropQueuedNext();
    }
  }

  void _sync() {
    _syncDanmaku();
    _syncPreload();
    _syncMedia();
  }

  bool get _backgroundPlayback => store.playbackPreferences.backgroundPlayback;

  bool get _videoHidden =>
      Platform.isIOS && (_docked || !_visible && _backgroundPlayback);

  void _syncMedia() {
    if (_closed) return;
    final controls = MediaControls.instance;
    if (!_engaged || !_usable || store.locked) {
      controls.release(this);
      return;
    }
    if (!_playIntent && !controls.owns(this)) return;
    final state = player.state;
    final playing = _playIntent && state.playing;
    if (!_backgroundPlayback) {
      controls.track(this, playing, _mediaCommand);
      return;
    }
    final opened = ready && _openedIndex == _index;
    controls.update(
      this,
      MediaState(
        title: detail.drama.title,
        subtitle: episode.title,
        artwork: repository.knownCover(detail.drama) ?? '',
        active: _playIntent && _error == null,
        playing: playing,
        position: opened ? state.position : Duration.zero,
        duration: opened ? state.duration : Duration.zero,
        rate: state.rate,
        hasPrevious: hasPrevious,
        hasNext: hasNext,
      ),
      _mediaCommand,
    );
  }

  void _mediaCommand(MediaCommand command, Duration? position) {
    if (_closed) return;
    switch (command) {
      case MediaCommand.play:
        if (paused) togglePlayback();
      case MediaCommand.pause:
        _pause();
      case MediaCommand.toggle:
        if (paused) {
          togglePlayback();
        } else {
          _pause();
        }
      case MediaCommand.next:
        unawaited(next());
      case MediaCommand.previous:
        unawaited(previous());
      case MediaCommand.seek:
        if (position != null) unawaited(seekTo(position));
    }
  }

  void _syncDanmaku() {
    if (_closed) return;
    final state = player.state;
    danmaku.update(
      position: state.position,
      duration: state.duration,
      speed: state.rate,
      playing: state.playing && _playIntent && !state.completed,
      buffering: state.buffering,
      foreground: _foreground && !_docked,
      available:
          ready &&
          _openedIndex == _index &&
          _usable &&
          !store.locked &&
          store.allowsSource(detail.drama.source),
    );
  }

  void _syncPreload() {
    if (_closed) return;
    final preferences = store.playbackPreferences;
    if (!preferences.preload) {
      _tracePreload('ineligible');
      _preloader.clear();
      _dropStandby();
      _dropQueuedNext();
      return;
    }
    if (_loading && _preloader.handingOff) return;
    if (!_foreground ||
        !ready ||
        _openedIndex != _index ||
        !_usable ||
        !_engaged ||
        live ||
        store.locked ||
        !hasNext) {
      _tracePreload('ineligible');
      _preloader.clear();
      return;
    }
    final state = player.state;
    final duration = state.duration.inMilliseconds;
    final effectiveEnd = _effectiveEndMs(duration);
    final position = state.position.inMilliseconds;
    final ahead = state.buffer.inMilliseconds - position;
    final localReady = !state.buffering && !state.completed;
    var preloadDelay = const Duration(milliseconds: 600);
    var queueManaged = false;
    if (_standby != null) {
      if (_standbyOpen && !DateTime.now().isBefore(_standbyDeadline)) {
        _failStandby('expired');
      }
      if (_standbyIndex >= 0 ||
          DateTime.now().isBefore(_queueRetryAt) ||
          duration <= 0 ||
          effectiveEnd - position > 45000 ||
          (local ? !localReady : ahead < 3000)) {
        return;
      }
    } else if (_queuePlayer != null) {
      if (DateTime.now().isBefore(_queueRetryAt)) {
        _tracePreload('queue_retry_wait');
        return;
      }
      if (_sleepAtEpisodeEnd || !preferences.autoAdvance) {
        _preloader.clear();
        _dropQueuedNext();
        return;
      }
      if (_queuedExpired && (duration > 0 || !_exoQueue)) {
        _dropQueuedNext();
      }
      final iosQueue = player.platform is IOSMpvQueuePlayer;
      final remaining = effectiveEnd - position;
      final bufferedToEnd =
          duration > 0 && state.buffer.inMilliseconds >= effectiveEnd - 100;
      if (!iosQueue && !local && state.buffering && ahead < 1000) {
        _preloader.pause();
        return;
      }
      final canPrepare = iosQueue
          ? state.playing && !state.buffering && _playIntent && position >= 2000
          : localReady && (local || bufferedToEnd || ahead >= 3000);
      if (_queuedIndex >= 0 ||
          duration <= 0 ||
          remaining > 45000 ||
          !canPrepare) {
        _tracePreload(_queuedIndex >= 0 ? 'queued' : 'wait');
        return;
      }
      if (!iosQueue && remaining <= 12000) {
        queueManaged =
            effectiveEnd == duration ||
            state.buffer.inMilliseconds >= duration - 100;
        preloadDelay = bufferedToEnd
            ? Duration.zero
            : const Duration(milliseconds: 120);
      }
    } else {
      if (!state.playing || state.buffering || !_playIntent) {
        _preloader.pause();
        return;
      }
      if (duration <= 0 ||
          position < 2000 ||
          (position < effectiveEnd ~/ 2 && effectiveEnd - position > 45000) ||
          (!local && ahead < 5000)) {
        return;
      }
    }
    _tracePreload('schedule');
    _preloader.prepare(
      detail.drama,
      detail.episodes[_index + 1],
      quality: _quality,
      online: _online,
      delay: preloadDelay,
      queueManaged: queueManaged,
    );
  }

  void _tracePreload(String decision) {
    if (player.platform is! IOSMpvQueuePlayer) return;
    final key = '$_generation:$_index:$decision';
    if (_preloadDecision == key) return;
    _preloadDecision = key;
    unawaited(_recordVideoDiagnostic('preload $decision $_playbackSummary'));
  }
}
