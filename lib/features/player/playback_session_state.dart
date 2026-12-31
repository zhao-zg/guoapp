part of 'playback_session.dart';

extension PlaybackSessionState on PlaybackSession {
  Player get player => _player;

  Player? get standby => _standbyOpen ? _standby : null;
  int get standbyIndex => _standbyOpen ? _standbyIndex : -1;
  int get index => _index;
  Episode get episode => detail.episodes[_index];
  bool get loading => _loading;
  String get loadingMessage => _loadingMessage;
  String? get error => _error;
  bool get localFailure => _localFailure;
  bool get loginRequired => _loginRequired;
  String? get saveWarning => _saveWarning;
  bool get ready => !_loading && _error == null;
  @visibleForTesting
  bool get healthTimerActive => _healthTimer?.isActive ?? false;
  int get videoGeneration => _generation;
  bool get openingVideo => _openingVideoGeneration == _generation;
  bool get videoOpened {
    final platform = player.platform;
    return ready &&
        _openedIndex == _index &&
        !(platform is IOSMpvQueuePlayer &&
            (platform.awaitingQueuedPosition ||
                platform.hasQueuedNext &&
                    _isUnexpectedPositionDrop(player.state.position)));
  }

  bool get stalled => _stalled;

  bool get paused => !_playIntent;
  bool get boosting => _boosting;
  bool get boostLocked => _boostLocked;
  bool get locked => _locked;
  Size? get videoSize => _videoSize;
  double get aspectRatio => switch (_videoSize) {
    final size? => size.width / size.height,
    null => 9 / 16,
  };
  bool get aspectKnown => _videoSize != null;
  bool get audio => episode.audio || _audioDetected;
  bool get live => episode.live;
  bool get canSwitchRoute => _plan?.hasAlternative ?? false;
  VideoFit get videoFit => _videoFit;
  DramaSkipRange get skipRange => _skipRange;
  double get speed => _speed;
  DateTime? get sleepAt => _sleepAt;
  int get sleepMinutes => _sleepMinutes;
  bool get sleepAtEpisodeEnd => _sleepAtEpisodeEnd;
  int get quality => _quality;
  bool get local => _plan?.local == true;
  PlaybackPlan? get plan => _plan;
  PlaybackPlan? get nextPlan => _queuedPlan ?? _preloader.readyPlan;
  List<int> get qualities => _plan?.qualities ?? const [];
  List<Map<String, Object?>> get audioTracks =>
      _player.platform is AndroidExoPlayer
      ? (_player.platform as AndroidExoPlayer).audioTracks
      : const [];
  List<Map<String, Object?>> get subtitleTracks =>
      _player.platform is AndroidExoPlayer
      ? (_player.platform as AndroidExoPlayer).subtitleTracks
      : const [];
  int get selectedAudioIndex => _player.platform is AndroidExoPlayer
      ? (_player.platform as AndroidExoPlayer).selectedAudioIndex
      : -1;
  int get selectedSubtitleIndex => _player.platform is AndroidExoPlayer
      ? (_player.platform as AndroidExoPlayer).selectedSubtitleIndex
      : -1;
  bool get hasMultipleAudio => audioTracks.length > 1;
  bool get hasSubtitleTracks => subtitleTracks.isNotEmpty;
  bool get danmakuSupported =>
      _plan?.hasDanmaku == true || SourceSite.byId(detail.drama.source).danmaku;
  bool get danmakuEnabled => _danmakuEnabled;
  bool get backgroundPlayback => _backgroundPlayback;
  bool get keepPlayingOnExit => store.playbackPreferences.keepPlayingOnExit;
  bool get docked => _docked;
  bool get usable => _usable;
  PlaybackPreferences get preferences => _preferences;
  DanmakuStyle get danmakuStyle => DanmakuStyle.of(store.playbackPreferences);
  bool get hasPrevious => _index > 0;
  bool get hasNext => _index + 1 < detail.episodes.length;
  String get qualityLabel => formatQualityLabel();

  double get currentPosition =>
      _openedIndex == _index &&
          player.state.position > Duration.zero &&
          !_isUnexpectedPositionDrop(player.state.position)
      ? player.state.position.inMilliseconds / 1000
      : _resumePosition;

  String formatQualityLabel({bool compact = false}) {
    final plan = _plan;
    if (plan != null && plan.local) {
      return plan.quality > 0 ? tr('本地 {0}P', [plan.quality]) : tr('本地');
    }
    if (_quality > 0) return '${_quality}P';
    if (plan == null || plan.quality <= 0) return tr('自动');
    return compact
        ? tr('自动 {0}P', [plan.quality])
        : tr('自动（{0}P）', [plan.quality]);
  }
}
