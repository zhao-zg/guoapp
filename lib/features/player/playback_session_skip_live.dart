part of 'playback_session.dart';

extension PlaybackSessionSkipLive on PlaybackSession {
  void pause() => _pause();

  String? takePendingSkipNotice() {
    if (_closed) return null;
    final notice = skipNotice.value;
    if (notice == null || notice.id <= _consumedSkipNoticeId) return null;
    _consumedSkipNoticeId = notice.id;
    return notice.message;
  }

  int captureIntroSeconds() => _effectivePosition(
    player.state.position,
  ).inSeconds.clamp(0, dramaSkipMaxSeconds);

  int? captureOutroSeconds() {
    final duration = player.state.duration;
    if (duration <= Duration.zero) return null;
    return (duration - _effectivePosition(player.state.position)).inSeconds
        .clamp(0, dramaSkipMaxSeconds);
  }

  Future<void> setSkipRange(DramaSkipRange next) async {
    if (!_usable) throw StateError(tr('当前用户已变更'));
    final normalized = next.normalized();
    if (normalized == _skipRange) return;
    final previous = _skipRange;
    final introChanged = normalized.introSeconds != previous.introSeconds;
    _skipRange = normalized;
    _syncOutroStateAfterRangeChange();
    if (introChanged) {
      _dropStandby();
      _dropQueuedNext();
    }
    _syncPreload();
    _notify();
    try {
      await store.setDramaSkip(
        detail.drama.id,
        normalized,
        source: detail.drama.source,
      );
      if (!_usable) throw StateError(tr('当前用户已变更'));
    } catch (_) {
      if (_usable && _skipRange == normalized) {
        _skipRange = previous;
        _syncOutroStateAfterRangeChange();
        if (introChanged) {
          _dropStandby();
          _dropQueuedNext();
        }
        _syncPreload();
        _notify();
      }
      rethrow;
    }
  }

  Future<void> setIntroSeconds(int seconds) =>
      setSkipRange(_skipRange.copyWith(introSeconds: seconds));

  Future<void> setOutroSeconds(int seconds) =>
      setSkipRange(_skipRange.copyWith(outroSeconds: seconds));

  Future<void> clearSkipRange() => setSkipRange(DramaSkipRange.none);

  void syncSeasons(List<DramaSeason> seasons) {
    if (_closed ||
        seasons.isEmpty ||
        identical(seasons, detail.seasons) ||
        !seasons.any((season) => season.drama.id == detail.drama.id)) {
      return;
    }
    detail = DramaDetail(
      detail.drama,
      detail.episodes,
      warning: detail.warning,
      seasons: seasons,
    );
  }

  bool get switchingSeason => _advancingSeason;

  Future<bool> playSeason(DramaSeason season) async {
    if (season.drama.id == detail.drama.id) return true;
    _diary('[Play] 手动切季 season=${season.number}', event: 'play.season');
    return _switchSeason(season, resume: true);
  }

  /// 直播换台：保留会话与播放器，换 detail 后从 0 起播。
  ///
  /// 与 [switchRoute] 的区别：那个是同频道换线路，这个是换频道。
  /// 失败时**不换 detail**——画面停在旧台，用户可以再按一次。
  Future<bool> switchLive(Drama next) async {
    final now = DateTime.now();
    if (_advancingLive ||
        now.difference(_lastLiveSwitch) < const Duration(milliseconds: 300) ||
        !_usable ||
        _closed ||
        next.id == detail.drama.id) {
      return false;
    }
    _lastLiveSwitch = now;
    _advancingLive = true;
    final ticket = _generation;
    _dropStandby();
    _dropQueuedNext();
    _preloader.clear();
    _notify();
    try {
      final DramaDetail fetched;
      try {
        fetched = await repository.detail(next);
      } catch (error) {
        _diary('[Play] 换台失败：${_diagnostic(error)}');
        if (_current(ticket)) _stop();
        _notify();
        return false;
      }
      if (!_current(ticket)) return false;
      if (!_foreground) return false;
      if (fetched.episodes.isEmpty || !fetched.live) {
        _diary('[Play] 换台失败：目标频道不是直播');
        _stop();
        _notify();
        return false;
      }
      _index = 0;
      detail = fetched;
      _openedIndex = -1;
      _online = false;
      _localFailure = false;
      _loginRequired = false;
      _recovery.reset();
      _notify();
      await play(0, position: 0, playWhenReady: true);
      return true;
    } finally {
      _advancingLive = false;
    }
  }

  void setSleepTimer({int minutes = 0, bool episodeEnd = false}) {
    if (_closed) return;
    _clearSleep();
    if (episodeEnd) {
      _sleepAtEpisodeEnd = true;
      _dropQueuedNext();
    } else if (minutes > 0) {
      final after = Duration(minutes: minutes);
      _sleepMinutes = minutes;
      _sleepAt = DateTime.now().add(after);
      _sleepTimer = Timer(after, () {
        _clearSleep();
        if (!_closed) _stop();
        _notify();
      });
    }
    _notify();
  }
}
