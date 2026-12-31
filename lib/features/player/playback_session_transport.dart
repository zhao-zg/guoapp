part of 'playback_session.dart';

extension PlaybackSessionTransport on PlaybackSession {
  Future<bool> seekTo(Duration target) async {
    // 直播的时间轴是滚动的，seek 回过去只会拿到过期分片。
    if (!_usable || !ready || live) return false;
    _appliedIntroSeconds = 0;
    _awaitingQueuedDuration = false;
    final trigger = outroTriggerSeconds(
      introSeconds: _skipRange.introSeconds,
      outroSeconds: _skipRange.outroSeconds,
      durationSeconds: player.state.duration.inSeconds,
    );
    if (trigger != null) {
      final targetSec = target.inMilliseconds / 1000.0;
      if (targetSec >= trigger) {
        _outroArmed = false;
        _outroSuppressedBySeek = true;
      } else if (targetSec < trigger - 1) {
        _outroSuppressedBySeek = false;
        _outroArmed = true;
        _outroSkipped = false;
      }
    }
    _cancelResumeWatchdog();
    _swapStartup = null;
    _queueStartup = null;
    _switchClock = null;
    final ticket = ++_seekSequence;
    final generation = _generation;
    final previousResume = _resumePosition;
    _resumePosition = target.inMilliseconds / 1000;
    _trace.beginSeek(target);
    _seekAllowDropUntil = DateTime.now().add(const Duration(seconds: 3));
    danmaku.beginSeek();
    var succeeded = false;
    try {
      await player.seek(target);
      succeeded = true;
    } catch (error) {
      if (!_closed && ticket == _seekSequence && generation == _generation) {
        _resumePosition = previousResume;
        _seekAllowDropUntil = null;
      }
      _diary(
        '[Play] 跳转失败 目标=${target.inSeconds}s error=${error.runtimeType}',
        event: 'play.seek_failed',
        level: 'error',
      );
    } finally {
      if (!_closed && ticket == _seekSequence && generation == _generation) {
        danmaku.endSeek(succeeded ? target : player.state.position);
      }
    }
    if (succeeded && ticket == _seekSequence) _watchSeek(target);
    return succeeded;
  }

  Duration? seekBy(int seconds) {
    final duration = player.state.duration;
    if (!ready || live || duration <= Duration.zero) return null;
    final base = _effectivePosition(player.state.position);
    final target = Duration(
      milliseconds: (base.inMilliseconds + seconds * 1000).clamp(
        0,
        duration.inMilliseconds,
      ),
    );
    unawaited(seekTo(target));
    return target;
  }

  void beginBoost() {
    if (!ready || _boostTimer != null || _boosting) return;
    _boostTimer = Timer(const Duration(milliseconds: 350), () {
      _boostTimer = null;
      if (_closed ||
          !ready ||
          !player.state.playing ||
          player.state.completed) {
        return;
      }
      _boosting = true;
      unawaited(_setRate(_rate));
      _notify();
    });
  }

  void holdBoost() {
    if (!_usable || _boosting) return;
    _boostTimer?.cancel();
    _boostTimer = null;
    _boosting = true;
    unawaited(_setRate(_rate));
    _notify();
  }

  void setBoostLocked(bool locked) {
    if (_boostLocked == locked) return;
    if (locked) {
      holdBoost();
      _boostLocked = true;
      _notify();
    } else {
      _boostLocked = false;
      endBoost();
      _notify();
    }
  }

  void setLocked(bool locked) {
    if (_locked == locked) return;
    _locked = locked;
    _notify();
  }

  bool endBoost() {
    if (_boostLocked) return false;
    final boosted = _boosting;
    _boostTimer?.cancel();
    _boostTimer = null;
    _boosting = false;
    if (boosted) {
      unawaited(_setRate(_speed));
      _notify();
    }
    return boosted;
  }
}
