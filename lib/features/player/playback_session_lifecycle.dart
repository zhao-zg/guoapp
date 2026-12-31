part of 'playback_session.dart';

extension PlaybackSessionLifecycle on PlaybackSession {
  Future<void> saveProgress({bool quiet = false}) =>
      _saveProgress(quiet: quiet);

  Future<void> _disposeForAppExit() {
    dispose();
    return _disposal!;
  }

  Future<void> _disposeSession() async {
    final progress = saveProgress();
    _flushTrace('dispose');
    _closed = true;
    _timeline?.removeHandler(this);
    _timeline?.release();
    _timeline = null;
    skipNotice.dispose();
    _generation++;
    store.removeListener(_accessChanged);
    store.removeListener(_syncDanmakuOptions);
    store.removeListener(_syncMedia);
    MediaControls.instance.release(this);
    _saveTimer?.cancel();
    _saveTimer = null;
    _healthTimer?.cancel();
    _healthTimer = null;
    _errorTimer?.cancel();
    _boostTimer?.cancel();
    _stallTimer?.cancel();
    _seekWatchdog?.cancel();
    _volumeTimer?.cancel();
    _sleepTimer?.cancel();
    _resumeTimer?.cancel();
    if (_volumeTimer != null) _saveVolume();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    for (final subscription in _mpvLogSubscriptions) {
      unawaited(subscription.cancel());
    }
    danmaku.dispose();
    _preloader.dispose();
    final session = _plan?.session ?? '';
    unawaited(_release(session));
    final standbyPlan = _standbyPlan;
    _detachStandby();
    if (standbyPlan != null) unawaited(_release(standbyPlan.session));
    final queuedPlan = _queuedPlan;
    if (queuedPlan != null) unawaited(_release(queuedPlan.session));
    final standby = _standby;
    unawaited(_loader.close().catchError((Object _) {}));
    try {
      await _operations.catchError((Object _) {});
      await _rates.catchError((Object _) {});
      try {
        await player.dispose().catchError((Object _) {});
      } finally {
        await standby?.dispose().catchError((Object _) {});
      }
      await progress.catchError((Object _) {});
    } finally {
      if (Platform.isMacOS || Platform.isLinux) {
        PlaybackSession._exitTrackedSessions.remove(this);
      }
    }
  }

  Future<void> _saveProgress({
    bool quiet = false,
    Duration? completedDuration,
  }) async {
    if (!_engaged ||
        _openedIndex < 0 ||
        live ||
        incognito ||
        store.profileEpoch != _epoch) {
      return;
    }
    final progress =
        completedDuration ?? _effectivePosition(player.state.position);
    final total = completedDuration ?? player.state.duration;
    final position = progress.inMilliseconds / 1000;
    final duration = total.inMilliseconds / 1000;
    if (position < .1) return;
    final key = '${detail.drama.id}:$_openedIndex:$position:$duration';
    final pending = _pendingProgress;
    if (pending != null && pending.key == key && (quiet || !pending.quiet)) {
      return pending.write;
    }
    if (pending == null &&
        _savedProgressKey == key &&
        _saveWarning == null &&
        (quiet || !_savedQuietly)) {
      return;
    }
    final entry = WatchEntry(
      drama: repository.catalogUpdates.current(detail.drama),
      episode: detail.episodes[_openedIndex].number,
      position: position,
      duration: duration,
      updatedAt: DateTime.now(),
    );
    final write = _writeProgress(entry, key, quiet);
    _pendingProgress = (key: key, quiet: quiet, write: write);
    try {
      await write;
    } finally {
      if (identical(_pendingProgress?.write, write)) _pendingProgress = null;
    }
  }

  Future<void> _writeProgress(WatchEntry entry, String key, bool quiet) async {
    try {
      await store.saveWatch(entry, quiet: quiet);
      _savedProgressKey = key;
      _savedQuietly = quiet;
      if (_saveWarning != null) {
        _saveWarning = null;
        _notify();
      }
    } catch (_) {
      if (_saveWarning == null) {
        _saveWarning = tr('观看进度尚未保存，请检查存储空间后重试。');
        _notify();
      }
    }
  }
}
