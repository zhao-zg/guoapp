import 'dart:async';
import 'dart:io';
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import 'android_exo_player.dart';
import '../../core/app_language.dart';
import '../bridge/core_bridge.dart';
import 'danmaku_controller.dart';
import 'danmaku_style.dart';
import '../../core/diary_service.dart';
import 'drama_skip_range.dart';
import '../follow/follow_state.dart';
import 'ios_mpv_queue_player.dart';
import '../storage/local_store.dart';
import 'media_controls.dart';
import '../../core/models.dart';
import 'playback_loader.dart';
import 'playback_preferences.dart';
import 'playback_preloader.dart';
import 'playback_trace.dart';
import 'playback_recovery.dart';
import 'playback_timeline.dart';
import '../system/runtime_diagnostics.dart';

part 'playback_session_sync.dart';
part 'playback_session_playback.dart';
part 'playback_session_preload.dart';
part 'playback_session_health.dart';
part 'playback_session_skip.dart';
part 'playback_session_controls.dart';
part 'playback_session_video_output.dart';
part 'playback_session_state.dart';
part 'playback_session_skip_live.dart';
part 'playback_session_episodes.dart';
part 'playback_session_transport.dart';
part 'playback_session_settings.dart';
part 'playback_session_lifecycle.dart';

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
    this._hasVideoTexture,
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
    _saveTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      unawaited(saveProgress(quiet: true));
      if (_shouldMonitorHealth &&
          (player.state.playing || player.state.buffering)) {
        _diary('[Play] 播放状态 $_playbackSummary', event: 'play.progress');
        if (_usable &&
            !store.locked &&
            !incognito &&
            RuntimeDiagnostics.instance.enabled) {
          _sampleResources().ignore();
        }
      }
    });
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
      final clock = _switchClock;
      if (clock != null && position > Duration(seconds: _appliedIntroSeconds)) {
        _diary(
          '[Play] 切集进度开始 index=$_index elapsed_ms=${clock.elapsedMilliseconds}',
          event: 'play.switch_progress',
        );
        _queueStartup = null;
        _switchClock = null;
      }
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
    if (playing) _logPlaybackStart();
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
  final bool Function(Player)? _hasVideoTexture;
  bool _tempChecked = false;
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

  PlaybackPlan? _queuedPlan;
  int _queuedIndex = -1;
  int _queuedIntroSeconds = 0;
  String _queuedTag = '';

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

  bool get _usable => !_closed && store.profileEpoch == _epoch;
  bool _current(int ticket) => _usable && ticket == _generation;

  int _startedGeneration = -1;

  ({String key, bool quiet, Future<void> write})? _pendingProgress;

  StreamSubscription<String>? _standbyErrors;

  ({Duration position, DateTime deadline})? _swapStartup;

  DateTime _standbyDeadline = DateTime(2000);

  Duration _queuedSourceDuration = Duration.zero;

  DateTime _queuedDeadline = DateTime(2000);

  bool get _exoQueue =>
      _queuePlayer != null && player.platform is! IOSMpvQueuePlayer;

  bool get _queuedExpired =>
      _queuedPlan != null && !DateTime.now().isBefore(_queuedDeadline);

  Stopwatch? _queuedAdvanceClock;

  Stopwatch? _switchClock;

  QueueStartup? _queueStartup;

  @override
  void dispose() {
    if (_disposal != null) return;
    _disposal = _disposeSession();
    unawaited(_disposal);
    super.dispose();
  }
}
