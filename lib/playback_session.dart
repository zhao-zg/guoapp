import 'dart:async';
import 'dart:io';
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import 'android_exo_player.dart';
import 'app_language.dart';
import 'core_bridge.dart';
import 'danmaku_controller.dart';
import 'danmaku_style.dart';
import 'diary_service.dart';
import 'drama_skip_range.dart';
import 'follow_state.dart';
import 'ios_mpv_queue_player.dart';
import 'local_store.dart';
import 'media_controls.dart';
import 'models.dart';
import 'playback_loader.dart';
import 'playback_preferences.dart';
import 'playback_preloader.dart';
import 'playback_trace.dart';
import 'playback_recovery.dart';
import 'playback_timeline.dart';

part 'playback_session_sync.dart';
part 'playback_session_playback.dart';
part 'playback_session_health.dart';
part 'playback_session_skip.dart';
part 'playback_session_controls.dart';
part 'features/player/playback_session_video_output.dart';

final _mpvHardwareLog = RegExp(
  r'hwdec|videotoolbox|hardware decod|software decoding|CVOpenGLESTexture',
  caseSensitive: false,
);

Size? videoDisplaySize(VideoParams parameters) {
  final width = (parameters.dw ?? 0) > 0 ? parameters.dw! : parameters.w ?? 0;
  final height = (parameters.dh ?? 0) > 0 ? parameters.dh! : parameters.h ?? 0;
  if (width <= 0 || height <= 0) return null;
  final rotation = (parameters.rotate ?? 0) % 180;
  return rotation == 90
      ? Size(height.toDouble(), width.toDouble())
      : Size(width.toDouble(), height.toDouble());
}

bool _hasVideoTrack(Tracks tracks) => tracks.video.any(
  (track) =>
      track.id != 'auto' &&
      track.id != 'no' &&
      track.albumart != true &&
      track.image != true,
);

bool audioOnly(Tracks tracks) {
  bool real(String id) => id != 'auto' && id != 'no';
  return tracks.audio.any((track) => real(track.id)) && !_hasVideoTrack(tracks);
}

final _diagnosticAddress = RegExp(r'[a-z]+://\S+', caseSensitive: false);

String _diagnostic(Object error) {
  final text = error.toString().replaceAll(_diagnosticAddress, '[地址]');
  return text.length > 300 ? text.substring(0, 300) : text;
}

String _diagnosticPlaybackTarget(String? address) {
  if (address == null || address.isEmpty) return 'unknown';
  final uri = Uri.tryParse(address);
  if (uri == null) return 'unknown';
  if (uri.scheme == 'file') return 'local_file';
  if (!const {'http', 'https', 'tcp', 'tls'}.contains(uri.scheme)) {
    return 'unknown';
  }
  final host = uri.host;
  if (host.isEmpty) return 'unknown';
  if (host.toLowerCase() == 'localhost' ||
      InternetAddress.tryParse(host)?.isLoopback == true) {
    return 'loopback port=${uri.port}';
  }
  return 'remote';
}

class PlaybackSession extends ChangeNotifier
    implements PlaybackTimelineHandler {
  PlaybackSession({
    required this.repository,
    required this.store,
    required this.detail,
    required this._player,
    this._standby,
    this._nativeFallback,
    required int index,
    double position = 0,
    bool autoplay = true,
  }) : _engaged = autoplay,
       _index = index,
       _epoch = store.profileEpoch {
    final preferences = store.playbackPreferences;
    _speed = preferences.speed;
    _quality = preferences.quality;
    _danmakuEnabled = preferences.danmaku;
    _videoFit = preferences.videoFit;
    _skipRange = store.dramaSkip(detail.drama.id);
    _unmutedVolume = store.playerVolume.clamp(1.0, 100.0);
    unawaited(_player.setVolume(_unmutedVolume));
    _loader = PlaybackLoader(repository);
    _trace = PlaybackTrace(store);
    _preloader = PlaybackPreloader(repository, isIncognito: store.isIncognito)
      ..addListener(_prime);
    danmaku = DanmakuController(repository)
      ..setEnabled(_danmakuEnabled)
      ..setMergeWindow(preferences.danmakuMerge)
      ..setBlockedWords(preferences.danmakuWords)
      ..setBlockEnabled(preferences.danmakuBlockEnabled);
    _syncDanmakuOptions();
    store.addListener(_accessChanged);
    store.addListener(_syncDanmakuOptions);
    store.addListener(_syncMedia);
    if (Platform.isIOS && !kReleaseMode) {
      for (final target in [_player, ?_standby]) {
        _mpvLogSubscriptions.add(
          target.stream.log.listen((log) => _logMpvHardware(target, log)),
        );
      }
    }
    _bind();
    _saveTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => saveProgress(quiet: true),
    );
    if (Platform.isMacOS || Platform.isLinux) _exitTrackedSessions.add(this);
    unawaited(play(index, position: position, playWhenReady: autoplay));
  }

  late final PlaybackTrace _trace;
  Duration _lastPreloadSample = Duration.zero;
  DateTime? _lastMediaPositionSample;
  static final _exitTrackedSessions = <PlaybackSession>{};
  Future<void>? _disposal;

  static Future<void> disposeForAppExit() async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (_exitTrackedSessions.isNotEmpty) {
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) break;
      try {
        await Future.wait([
          for (final session in _exitTrackedSessions.toList())
            session._disposeForAppExit().catchError((Object _) {}),
        ]).timeout(remaining);
      } on TimeoutException {
        break;
      }
    }
  }

  void _notify() {
    if (_closed) return;
    _syncHealthTimer();
    notifyListeners();
    _syncMedia();
  }

  void _bind() {
    _timeline?.removeHandler(this);
    _timeline?.release();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    final size = videoDisplaySize(player.state.videoParams);
    if (size != null) _videoSize = size;
    _audioDetected = audioOnly(player.state.tracks);
    _buffering(player.state.buffering);
    final queue = _queuePlayer;
    _subscriptions.addAll([
      if (queue != null) queue.onQueueTransition.listen(_handleQueueTransition),
      if (player.platform is AndroidExoPlayer)
        (player.platform as AndroidExoPlayer).onOutputFallback.listen(
          _handleOutputFallback,
        ),
    ]);
    _timeline = PlaybackTimeline.of(player)
      ..retain()
      ..addHandler(this);
  }

  PlaybackTimeline? _timeline;

  @override
  void onPlaybackPosition(Duration position) {
    _trace.position(position);
    if (!_closed && _openedIndex == _index && position > Duration.zero) {
      if (!_isUnexpectedPositionDrop(position)) {
        _resumePosition = position.inMilliseconds / 1000;
      }
      final session = _plan?.session;
      if (session != null &&
          session.isNotEmpty &&
          session != _videoOutputSession &&
          position >= const Duration(seconds: 2)) {
        unawaited(_logVideoOutput(player.state.videoParams));
      }
    }
    _releaseQueuedDurationIfChanged();
    _guardAppliedIntro();
    _checkOutroSkip(position);
    _syncDanmaku();
    if ((position - _lastPreloadSample).abs() >= const Duration(seconds: 1)) {
      _lastPreloadSample = position;
      _syncPreload();
    }
    if (_backgroundPlayback) {
      final now = DateTime.now();
      final last = _lastMediaPositionSample;
      if (last == null || now.difference(last) >= const Duration(seconds: 1)) {
        _lastMediaPositionSample = now;
        _syncMedia();
      }
    }
  }

  @override
  void onPlaybackPlaying(bool playing) {
    if (!playing) {
      endBoost();
      _networkSpeed = 0;
    }
    _sync();
  }

  @override
  void onPlaybackBuffering(bool buffering) {
    _buffering(buffering);
    _sync();
  }

  @override
  void onPlaybackBuffer(Duration buffer) {
    _syncPreload();
  }

  @override
  void onPlaybackDuration(Duration duration) {
    if (_awaitingQueuedDuration &&
        duration > Duration.zero &&
        !_awaitingIosQueuedPosition) {
      _awaitingQueuedDuration = false;
    }
    _guardAppliedIntro();
    _sync();
  }

  @override
  void onPlaybackRate(double rate) {
    _sync();
  }

  @override
  void onPlaybackTracks(Tracks tracks) {
    final next = _hasVideoTrack(tracks)
        ? false
        : audioOnly(tracks)
        ? true
        : _audioDetected;
    if (next == _audioDetected) return;
    _audioDetected = next;
    _notify();
  }

  @override
  void onPlaybackVideoParams(VideoParams parameters) {
    final size = videoDisplaySize(parameters);
    if (size == null || _closed) return;
    _videoSize = size;
    _audioDetected = false;
    _notify();
    unawaited(_logVideoOutput(parameters));
  }

  @override
  void onPlaybackCompleted(bool completed) {
    _syncHealthTimer();
    _completed(completed);
    if (completed) _flushTrace('completed');
  }

  @override
  void onPlaybackError(String error) {
    _playerError(error);
  }

  @override
  void onPlaybackVolume(double volume) {}

  int? _networkSpeed;
  bool _speedReading = false;
  Duration? _speedResumeAt;
  DateTime? _speedResumeDeadline;

  final _mpvLogSubscriptions = <StreamSubscription<PlayerLog>>[];
  String _videoOutputSession = '';
  String _videoOutputAttemptSession = '';
  int _videoOutputAttempts = 0;
  bool _videoOutputReading = false;

  bool get incognito => store.isIncognito(detail.drama.source);

  final AppRepository repository;
  final LocalStore store;
  DramaDetail detail;
  Player _player;
  Player? _standby;
  final Player Function()? _nativeFallback;
  bool _engineFellBack = false;
  late final DanmakuController danmaku;
  late final PlaybackLoader _loader;
  late final PlaybackPreloader _preloader;
  final _recovery = PlaybackRecovery();
  final _health = PlaybackHealth();
  final int _epoch;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  Timer? _saveTimer;
  Timer? _healthTimer;
  Timer? _errorTimer;
  Timer? _boostTimer;
  Timer? _stallTimer;
  Timer? _volumeTimer;
  Timer? _sleepTimer;
  Timer? _standbyIdleTimer;
  Timer? _resumeTimer;
  Timer? _seekWatchdog;
  DateTime? _pausedSince;
  DateTime? _sleepAt;
  int _sleepMinutes = 0;
  bool _sleepAtEpisodeEnd = false;
  bool _advancingSeason = false;
  bool _advancingLive = false;
  DateTime _lastLiveSwitch = DateTime.fromMillisecondsSinceEpoch(0);
  Future<void> _operations = Future<void>.value();
  Future<void> _rates = Future<void>.value();
  int _index;
  int _openedIndex = -1;
  int _generation = 0;
  int? _openingVideoGeneration;
  String _preloadDecision = '';
  DateTime _queueRetryAt = DateTime(2000);
  int _seekSequence = 0;
  bool _loading = true;
  bool _online = false;
  bool _localFailure = false;
  bool _loginRequired = false;
  bool _closed = false;
  bool _acceptErrors = false;
  bool _foreground = true;
  bool _visible = true;
  bool _docked = false;
  bool _playIntent = true;
  bool _pendingError = false;
  bool _boosting = false;
  bool _boostLocked = false;
  bool _locked = false;
  bool _engaged;
  bool _staleAudio = false;
  bool _audioDetected = false;
  bool _stalled = false;
  String _loadingMessage = tr('正在准备播放');
  String? _error;
  String? _saveWarning;
  String? _savedProgressKey;
  bool _savedQuietly = false;
  PlaybackPlan? _plan;
  PlaybackPlan? _standbyPlan;
  int _standbyIndex = -1;
  int _standbyIntroSeconds = 0;
  bool _standbyOpen = false;
  DateTime _standbyAt = DateTime(2000);
  PlaybackPlan? _queuedPlan;
  int _queuedIndex = -1;
  int _queuedIntroSeconds = 0;
  String _queuedTag = '';
  DateTime _queuedAt = DateTime(2000);
  int _queueSequence = 0;
  DramaSkipRange _skipRange = DramaSkipRange.none;
  final ValueNotifier<({int id, String message})?> skipNotice = ValueNotifier(
    null,
  );
  int _skipNoticeId = 0;
  int _consumedSkipNoticeId = 0;
  double _requestedStart = 0;
  int _appliedIntroSeconds = 0;
  bool _awaitingQueuedDuration = false;
  Duration _queuedPreviousDuration = Duration.zero;
  bool _outroArmed = false;
  bool _outroSkipped = false;
  bool _outroSuppressedBySeek = false;
  bool _outroAdvancing = false;

  double _speed = 1;
  int _quality = 0;
  bool _danmakuEnabled = true;
  Size? _videoSize;
  VideoFit _videoFit = VideoFit.auto;
  double _resumePosition = 0;
  DateTime? _seekAllowDropUntil;
  double _unmutedVolume = 100;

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
  String get qualityLabel {
    final plan = _plan;
    if (plan != null && plan.local) {
      return plan.quality > 0 ? tr('本地 {0}P', [plan.quality]) : tr('本地');
    }
    if (_quality > 0) return '${_quality}P';
    return plan != null && plan.quality > 0
        ? tr('自动（{0}P）', [plan.quality])
        : tr('自动');
  }

  double get currentPosition =>
      _openedIndex == _index &&
          player.state.position > Duration.zero &&
          !_isUnexpectedPositionDrop(player.state.position)
      ? player.state.position.inMilliseconds / 1000
      : _resumePosition;

  bool get _usable => !_closed && store.profileEpoch == _epoch;
  bool _current(int ticket) => _usable && ticket == _generation;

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
    _diary('[Play] 手动切换到${season.label}');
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
      _trace.preloadHit();
      return _swap(index, playWhenReady);
    }
    if (recovery == null &&
        position == 0 &&
        _queuedPlan != null &&
        _queuedIndex == index &&
        _queuedIntroSeconds == introSeconds &&
        !_online) {
      final queue = _queuePlayer;
      if (queue != null) {
        final advanced = await queue
            .advanceNextItem(play: _foreground && playWhenReady)
            .catchError((Object _) => false);
        if (advanced) {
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
    final warmed = recovery == null
        ? _preloader.take(
            detail.drama,
            detail.episodes[index],
            quality: _quality,
            online: _online,
          )
        : null;
    if (warmed != null) _trace.preloadHit();
    _preloader.clear();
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
    try {
      await _serialize(() async {
        if (!_current(ticket)) return;
        unawaited(saveProgress());
        _openedIndex = -1;
        await player.stop();
        final previous = _plan;
        _plan = null;
        if (recovery == PlaybackRecoveryAction.alternative) {
          retained = previous;
        } else if (previous != null) {
          unawaited(_release(previous.session));
        }
      });
      if (!_current(ticket)) return;
      _trace.beginResolve();
      prepared = retained != null
          ? await _loader.fallback(retained!)
          : warmed != null
          ? await _loader.use(warmed)
          : await _loader.load(
              detail.drama,
              detail.episodes[index],
              quality: _quality,
              online: _online,
            );
      _trace.endResolve();
      if (prepared == null) return;
      final plan = prepared;
      await _serialize(() async {
        if (!_current(ticket)) {
          await _release(plan.session);
          return;
        }
        if (plan.url.isEmpty) throw AppFailure(tr('站源未返回播放地址，请重试'));
        _trace.beginOpen();
        await _configure(player, plan);
        await _limitCache(player, !_engaged);
        await _selectAudio(player, true);
        _plan = plan;
        installed = true;
        _acceptErrors = true;
        if (Platform.isIOS) {
          _openingVideoGeneration = ticket;
          _notify();
        }
        final startPlaying = _foreground && _playIntent;
        await player.open(
          Media(
            _mediaUrl(player, plan),
            httpHeaders: plan.headers,
            start: effectivePosition > 0
                ? Duration(milliseconds: (effectivePosition * 1000).round())
                : null,
            extras: {'tag': 'ep:$index:${++_queueSequence}'},
          ),
          play: startPlaying,
        );
        _trace.endOpen();
        if (switched) _trace.endSwitch();
        if (!_current(ticket)) return;
        _openedIndex = index;
        _health.reset();
        await _setRate(_rate);
        if (!_current(ticket)) return;
        _loading = false;
        _applyIntroNotice(skipIntro ? introSeconds : 0);
        final keepPlaying = _foreground && _playIntent;
        if (Platform.isIOS && startPlaying != keepPlaying) {
          await (keepPlaying ? player.play() : player.pause());
          if (!_current(ticket)) return;
        }
        _notify();
        danmaku.setPlan(plan);
        _syncDanmaku();
      });
    } catch (error) {
      if (_current(ticket)) {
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
            _diary('[Play] 无法播放：${_diagnostic(error)}');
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
      if (warmed != null && !installed) await _release(warmed.session);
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
      _diary('[Play] 跳转失败 目标=${target.inSeconds}s：$error');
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

  void setVolume(double value) {
    final volume = value.clamp(0.0, 100.0);
    if (volume > 0) {
      _unmutedVolume = volume;
      _volumeTimer?.cancel();
      _volumeTimer = Timer(const Duration(milliseconds: 500), _saveVolume);
    }
    _applyVolume(volume);
  }

  double changeVolume(double delta) {
    final volume = (player.state.volume + delta).clamp(0.0, 100.0);
    setVolume(volume);
    return volume;
  }

  double toggleMute() {
    final current = player.state.volume;
    if (current > 0) _unmutedVolume = current;
    final target = current > 0 ? 0.0 : _unmutedVolume;
    _applyVolume(target);
    return target;
  }

  Future<void> setSpeed(double value) async {
    if (value == _speed) return;
    await _savePreferences(_preferences.copyWith(speed: value));
    _speed = value;
    _notify();
    if (!_boosting) await _setRate(value);
  }

  Future<void> setVideoFit(VideoFit value) async {
    if (value == _videoFit) return;
    final previous = _videoFit;
    _videoFit = value;
    _notify();
    try {
      await _savePreferences(_preferences);
    } catch (_) {
      if (_videoFit == value) {
        _videoFit = previous;
        _notify();
      }
      rethrow;
    }
  }

  Future<void> setQuality(int value) async {
    if (value == _quality) return;
    await _savePreferences(_preferences.copyWith(quality: value));
    _quality = value;
    _preloader.clear();
    if (_plan?.local == true) {
      _dropStandby();
      _dropQueuedNext();
      _notify();
      return;
    }
    _notify();
    await play(
      _index,
      position: currentPosition,
      playWhenReady: _error != null || player.state.playing,
    );
  }

  Future<void> setAudioTrack(int index) async {
    final platform = _player.platform;
    if (platform is AndroidExoPlayer) {
      await platform.setAudioTrack(AudioTrack(index.toString(), null, null));
      return;
    }
    if (platform is! NativePlayer) return;
    if (Platform.isIOS || Platform.isLinux) {
      await platform.setProperty('aid', index >= 0 ? index.toString() : 'no');
    }
  }

  Future<void> setSubtitleTrack(int index) async {
    final platform = _player.platform;
    if (platform is AndroidExoPlayer) {
      if (index < 0) {
        await platform.setSubtitleTrack(SubtitleTrack.no());
      } else {
        await platform.setSubtitleTrack(
          SubtitleTrack(index.toString(), null, null),
        );
      }
      return;
    }
    if (platform is! NativePlayer) return;
    if (Platform.isIOS || Platform.isLinux) {
      await platform.setProperty('sid', index >= 0 ? index.toString() : 'no');
    }
  }

  Future<void> toggleDanmaku() async {
    if (!danmakuSupported) return;
    final enabled = !_danmakuEnabled;
    await _savePreferences(_preferences.copyWith(danmaku: enabled));
    _danmakuEnabled = enabled;
    danmaku.setEnabled(enabled);
    _syncDanmaku();
    _notify();
  }

  Future<void> setDanmakuScale(double value) async {
    final scale = value.clamp(danmakuScaleMin, danmakuScaleMax);
    await _savePreferences(_preferences.copyWith(danmakuScale: scale));
    _notify();
  }

  Future<void> setDanmakuColor(int value) async {
    await _savePreferences(_preferences.copyWith(danmakuColor: value));
    _notify();
  }

  Future<void> setDanmakuOpacity(double value) async {
    final opacity = value.clamp(.1, 1.0);
    await _savePreferences(_preferences.copyWith(danmakuOpacity: opacity));
    _notify();
  }

  Future<void> setDanmakuBold(bool value) async {
    await _savePreferences(_preferences.copyWith(danmakuBold: value));
    _notify();
  }

  Future<void> setDanmakuStroke(double value) async {
    final stroke = value.clamp(danmakuStrokeMin, danmakuStrokeMax);
    await _savePreferences(_preferences.copyWith(danmakuStroke: stroke));
    _notify();
  }

  Future<void> setDanmakuShadow(double value) async {
    final shadow = value.clamp(danmakuShadowMin, danmakuShadowMax);
    await _savePreferences(_preferences.copyWith(danmakuShadow: shadow));
    _notify();
  }

  Future<void> setDanmakuSpeed(double value) async {
    final speed = value.clamp(danmakuSpeedMin, danmakuSpeedMax);
    await _savePreferences(_preferences.copyWith(danmakuSpeed: speed));
    _notify();
  }

  Future<void> setDanmakuCoverage(DanmakuCoverage value) async {
    await _savePreferences(_preferences.copyWith(danmakuCoverage: value));
    _notify();
  }

  Future<void> setDanmakuMerge(DanmakuMerge value) async {
    await _savePreferences(_preferences.copyWith(danmakuMerge: value));
    _notify();
  }

  Future<void> setDanmakuWords(List<String> words) async {
    final normalized = normalizeDanmakuWords(words);
    await _savePreferences(_preferences.copyWith(danmakuWords: normalized));
    _notify();
  }

  Future<void> setDanmakuBlockEnabled(bool enabled) async {
    await _savePreferences(_preferences.copyWith(danmakuBlockEnabled: enabled));
    _notify();
  }

  Future<void> setBackgroundPlayback(bool value) async {
    if (value == _backgroundPlayback) return;
    await _savePreferences(_preferences.copyWith(backgroundPlayback: value));
    _notify();
  }

  Future<void> setKeepPlayingOnExit(bool value) async {
    if (value == keepPlayingOnExit) return;
    await _savePreferences(_preferences.copyWith(keepPlayingOnExit: value));
    _notify();
  }

  void setDocked(bool docked) {
    if (_closed || _docked == docked) return;
    _docked = docked;
    _syncVideoVisibility();
    _sync();
  }

  void setForeground(bool visible) {
    if (_closed) return;
    _setVisible(visible);
    final foreground = visible || _backgroundPlayback;
    if (_foreground == foreground) return;
    _diary(foreground ? '[Play] 应用回到前台' : '[Play] 应用不可见，暂停播放');
    _foreground = foreground;
    _health.reset();
    _sync();
    if (!foreground) {
      endBoost();
      _playIntent = false;
      _pausedSince = DateTime.now();
      _cancelResumeWatchdog();
      _cancelStandbyIdle();
      _dropStandby();
      _dropQueuedNext();
      _preloader.clear();
      unawaited(player.pause());
      unawaited(saveProgress());
      _notify();
    } else {
      _syncHealthTimer();
      _holdNetworkSpeed();
      if (_pendingError) _queueRecovery('foreground_pending_error');
    }
  }

  Future<void> saveProgress({bool quiet = false}) async {
    if (!_engaged ||
        _openedIndex < 0 ||
        // 直播没有可续播的位置，写进历史只会让「继续观看」跳到一个毫无意义的时刻。
        live ||
        incognito ||
        store.profileEpoch != _epoch) {
      return;
    }
    final position =
        _effectivePosition(player.state.position).inMilliseconds / 1000;
    final duration = player.state.duration.inMilliseconds / 1000;
    if (position < .1) return;
    final key = '${detail.drama.id}:$_openedIndex:$position:$duration';
    if (_savedProgressKey == key &&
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

  @override
  void dispose() {
    if (_disposal != null) return;
    _disposal = _disposeSession();
    unawaited(_disposal);
    super.dispose();
  }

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
    _standbyIdleTimer?.cancel();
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
        _exitTrackedSessions.remove(this);
      }
    }
  }
}
