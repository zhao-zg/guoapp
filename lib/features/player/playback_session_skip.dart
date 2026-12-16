part of 'playback_session.dart';

extension _SessionSkipMethods on PlaybackSession {
  int _effectiveEndMs(int durationMs) {
    if (durationMs <= 0 || _skipRange.outroSeconds <= 0) return durationMs;
    final trigger = outroTriggerSeconds(
      introSeconds: _skipRange.introSeconds,
      outroSeconds: _skipRange.outroSeconds,
      durationSeconds: durationMs ~/ 1000,
    );
    return trigger != null ? trigger * 1000 : durationMs;
  }

  void _emitSkipNotice(String message) {
    if (_closed) return;
    skipNotice.value = (id: ++_skipNoticeId, message: message);
  }

  bool get _awaitingIosQueuedPosition {
    final platform = player.platform;
    return platform is IOSMpvQueuePlayer && platform.awaitingQueuedPosition;
  }

  void _releaseQueuedDurationIfChanged() {
    if (!_awaitingQueuedDuration || _awaitingIosQueuedPosition) return;
    final duration = player.state.duration;
    if (duration > Duration.zero && duration != _queuedPreviousDuration) {
      _awaitingQueuedDuration = false;
    }
  }

  void _applyIntroNotice(int introSeconds, {bool deferGuard = false}) {
    final fromOutro = _outroAdvancing;
    _outroAdvancing = false;
    if (introSeconds <= 0) return;
    _appliedIntroSeconds = introSeconds;
    if (!deferGuard) _guardAppliedIntro();
    if (_appliedIntroSeconds > 0 && _engaged) {
      _emitSkipNotice(fromOutro ? tr('已跳过片尾并跳过片头') : tr('已跳过片头'));
    }
  }

  void _resetSkipEpisodeState() {
    _appliedIntroSeconds = 0;
    _awaitingQueuedDuration = false;
    _queuedPreviousDuration = Duration.zero;
    _outroArmed = false;
    _outroSkipped = false;
    _outroSuppressedBySeek = false;
  }

  void _syncOutroStateAfterRangeChange() {
    _outroSuppressedBySeek = false;
    final trigger = outroTriggerSeconds(
      introSeconds: _skipRange.introSeconds,
      outroSeconds: _skipRange.outroSeconds,
      durationSeconds: player.state.duration.inSeconds,
    );
    if (trigger == null) {
      _outroArmed = false;
      _outroSkipped = false;
    } else if (currentPosition < trigger - 1) {
      _outroArmed = true;
      _outroSkipped = false;
    } else {
      _outroArmed = false;
    }
  }

  void _guardAppliedIntro() {
    if (_closed ||
        !ready ||
        _openedIndex != _index ||
        _appliedIntroSeconds <= 0 ||
        _awaitingQueuedDuration) {
      return;
    }
    final duration = player.state.duration;
    if (duration <= Duration.zero) return;
    if (duration.inSeconds <=
        _appliedIntroSeconds + dramaSkipIntroTailGuardSeconds) {
      _appliedIntroSeconds = 0;
      unawaited(seekTo(Duration.zero));
    }
  }

  void _checkOutroSkip(Duration position) {
    if (_closed ||
        !ready ||
        _openedIndex != _index ||
        !_playIntent ||
        player.state.buffering ||
        player.state.completed ||
        _outroSkipped ||
        _outroSuppressedBySeek ||
        _skipRange.outroSeconds <= 0) {
      return;
    }
    final trigger = outroTriggerSeconds(
      introSeconds: _skipRange.introSeconds,
      outroSeconds: _skipRange.outroSeconds,
      durationSeconds: player.state.duration.inSeconds,
    );
    if (trigger == null) return;
    final posSec = _effectivePosition(position).inMilliseconds / 1000.0;
    if (posSec < trigger - 1) {
      _outroArmed = true;
      return;
    }
    if (!_outroArmed || posSec < trigger) return;
    _outroSkipped = true;
    final canAdvance =
        _foreground &&
        store.playbackPreferences.autoAdvance &&
        !_sleepAtEpisodeEnd &&
        (hasNext || detail.nextSeason != null);
    if (!canAdvance) return;
    _outroAdvancing = true;
    _emitSkipNotice(tr('已跳过片尾'));
    if (hasNext) {
      unawaited(play(_index + 1));
    } else {
      unawaited(_playNextSeason());
    }
  }
}
