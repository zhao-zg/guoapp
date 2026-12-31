import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import '../../core/app_language.dart';
import '../../features/player/android_exo_player.dart';
import '../../features/player/drama_skip_range.dart';
import '../../core/models.dart';
import '../../features/player/native_playback.dart';
import '../../features/player/playback_preferences.dart';
import '../../features/player/playback_session.dart';
import '../../features/player/playback_timeline.dart';
import '../app_scope.dart';
import '../live/live_channel_logo.dart';
import '../theme/motion.dart';
import '../widgets/motion/motion_widgets.dart';
import 'danmaku_overlay.dart';
import 'fade_presence.dart';
import 'live_channel_panel.dart';
import '../../features/player/playback_handle.dart';
import 'playback_sheets.dart';
import 'player_feedback.dart';
import 'player_status.dart';
import 'live_guide.dart';
import 'live_switch.dart';
import 'player_surface.dart';
import 'player_timeline_binding.dart';
import 'player_video.dart';
import 'skip_settings.dart';
import '../../features/storage/local_store.dart';

part 'tv_input.dart';
part 'tv_controls.dart';
part 'tv_progress.dart';
part 'tv_menus.dart';
part 'tv_widgets.dart';

enum _Menu { speed, quality, fit, skip, audio, subtitle }

enum _SkipItem { intro, outro, clear }

final _arrows = {
  LogicalKeyboardKey.arrowUp,
  LogicalKeyboardKey.arrowDown,
  LogicalKeyboardKey.arrowLeft,
  LogicalKeyboardKey.arrowRight,
};

final _confirms = {
  LogicalKeyboardKey.enter,
  LogicalKeyboardKey.numpadEnter,
  LogicalKeyboardKey.select,
  LogicalKeyboardKey.gameButtonA,
};

class TelevisionPlayerPage extends StatefulWidget {
  const TelevisionPlayerPage({super.key, required this.handle});
  final PlaybackHandle handle;

  @override
  State<TelevisionPlayerPage> createState() => _TelevisionPlayerPageState();
}

class _TelevisionPlayerPageState extends State<TelevisionPlayerPage>
    with
        WidgetsBindingObserver,
        SingleTickerProviderStateMixin,
        PlaybackTimelineBinding,
        PlaybackTimelineAdapter {
  final _surface = FocusNode(debugLabel: 'tv-player');
  final _bar = FocusNode(debugLabel: 'tv-player-bar');
  final _previous = FocusNode();
  final _play = FocusNode();
  final _next = FocusNode();
  final _danmaku = FocusNode();
  final _speed = FocusNode();
  final _quality = FocusNode();
  final _fit = FocusNode();
  final _audio = FocusNode();
  final _subtitle = FocusNode();
  final _skip = FocusNode();
  final _retry = FocusNode();
  final _channels = FocusNode();
  final _guide = FocusNode();
  final _favorite = FocusNode();
  final _options = <FocusNode>[];
  final _links = {for (final menu in _Menu.values) menu: LayerLink()};
  Player? _bound;
  Timer? _hideTimer;
  Timer? _seekCommit;
  Timer? _seekDisplay;
  Timer? _osdTimer;
  Timer? _liveInfoTimer;
  Timer? _noticeTimer;
  String _notice = '';
  bool _visible = true;
  bool _failed = false;
  _Menu? _menu;
  _Menu? _displayedMenu;
  late final AnimationController _menuController;
  late final CurvedAnimation _menuAnimation;
  Duration? _seekTarget;
  Duration _seekFrom = Duration.zero;
  int _seekOffset = 0;
  bool _seekShown = false;
  bool _nativeLaunched = false;
  LiveChannel? _osdChannel;
  LiveWindow? _liveWindow;
  int _liveInfoTicket = 0;

  PlaybackSession get _session => widget.handle.session;

  void _setState(VoidCallback fn) => setState(fn);

  bool _videoMounted = false;

  @override
  void initState() {
    super.initState();
    _menuController = AnimationController(vsync: this);
    _menuAnimation = CurvedAnimation(
      parent: _menuController,
      curve: Motion.enter,
      reverseCurve: Motion.exit,
    );
    _menuController.addStatusListener(_menuAnimationStatusChanged);
    WidgetsBinding.instance.addObserver(this);
    _session.addListener(_changed);
    _session.skipNotice.addListener(_onSkipNotice);
    _changed();
    _scheduleHide();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _videoMounted = true);
      _play.requestFocus();
      unawaited(_launchNativeTelevision());
      if (_session.live) {
        unawaited(_loadLiveInfo());
      }
      _onSkipNotice();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final duration = Motion.of(context, Motion.short);
    _menuController
      ..duration = duration
      ..reverseDuration = duration;
  }

  void _menuAnimationStatusChanged(AnimationStatus status) {
    if (status != AnimationStatus.dismissed ||
        _menu != null ||
        _displayedMenu == null ||
        !mounted) {
      return;
    }
    setState(() => _displayedMenu = null);
  }

  @override
  void didUpdateWidget(TelevisionPlayerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.handle.session, _session)) {
      oldWidget.handle.session.removeListener(_changed);
      oldWidget.handle.session.skipNotice.removeListener(_onSkipNotice);
      _session.addListener(_changed);
      _session.skipNotice.addListener(_onSkipNotice);
      _changed();
      WidgetsBinding.instance.addPostFrameCallback((_) => _onSkipNotice());
    }
  }

  void _onSkipNotice() {
    if (!mounted) return;
    final message = _session.takePendingSkipNotice();
    if (message != null) _sayNotice(message);
  }

  void _sayNotice(String text) {
    _noticeTimer?.cancel();
    setState(() => _notice = text);
    _noticeTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _notice = '');
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _session.removeListener(_changed);
    _session.skipNotice.removeListener(_onSkipNotice);
    releasePlaybackTimeline();
    _hideTimer?.cancel();
    _seekCommit?.cancel();
    _seekDisplay?.cancel();
    _osdTimer?.cancel();
    _liveInfoTimer?.cancel();
    _noticeTimer?.cancel();
    _menuController.removeStatusListener(_menuAnimationStatusChanged);
    _menuAnimation.dispose();
    _menuController.dispose();
    for (final node in [
      _surface,
      _bar,
      _previous,
      _play,
      _next,
      _danmaku,
      _speed,
      _quality,
      _fit,
      _audio,
      _subtitle,
      _skip,
      _retry,
      _channels,
      _guide,
      _favorite,
      ..._options,
    ]) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _session.setForeground(state == AppLifecycleState.resumed);
  }

  void _changed() {
    final player = _session.player;
    if (!identical(player, _bound)) {
      _bound = player;
      bindPlaybackTimeline(player);
    }
    if (!_nativeLaunched && _session.plan != null && _session.error == null) {
      unawaited(_launchNativeTelevision());
    }
    final failed = _session.error != null;
    if (failed == _failed) return;
    _failed = failed;
    _closeMenu(refocus: false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (failed) {
        _retry.requestFocus();
      } else {
        _reveal(force: true);
      }
    });
  }

  Future<void> _launchNativeTelevision() async {
    if (_nativeLaunched) return;
    // 原生页绕过 PlaybackSession：换线、换台、无进度这些直播语义都会失效，直播留在 Flutter 页。
    if (_session.live) return;
    final preferences = _session.store.playbackPreferences;
    if (!NativePlayback.supported || !preferences.nativeTelevisionPage) return;
    final plan = _session.plan;
    if (plan == null || plan.url.isEmpty || _session.error != null) return;
    _nativeLaunched = true;
    final position = _session.player.state.position;
    final next = _session.nextPlan;
    unawaited(_session.player.pause());
    _session.setForeground(false);
    NativePlaybackResult? result;
    try {
      result = await NativePlayback.open(
        url: plan.url,
        title: _session.episode.title,
        position: position,
        bufferLevel: preferences.bufferLevel,
        headers: plan.headers,
        tunnel: preferences.televisionTunnel,
        dolbyVisionPolicy: preferences.dolbyVisionPolicy.wire,
        audioPassthrough: preferences.audioPassthrough.wire,
        nextUrl: next?.url ?? '',
        nextTitle: next == null || !_session.hasNext
            ? ''
            : _session.detail.episodes[_session.index + 1].title,
        nextHeaders: next?.headers ?? const {},
      );
    } catch (_) {
      result = null;
    } finally {
      _session.setForeground(true);
    }
    if (!mounted || result == null) return;
    if (result.episodeOffset > 0) {
      var advanced = false;
      try {
        advanced = await _session.next();
      } catch (_) {
        advanced = false;
      }
      if (!advanced || !mounted) return;
    }
    if (result.completed) {
      _episode(1);
      return;
    }
    unawaited(_session.seekTo(result.position));
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted ||
          !_visible ||
          _menu != null ||
          !_session.player.state.playing ||
          _session.error != null) {
        return;
      }
      _hide();
    });
  }

  void _hide() {
    _hideTimer?.cancel();
    _surface.requestFocus();
    setState(() => _visible = false);
  }

  void _reveal({bool force = false}) {
    if (_visible && !force) return _scheduleHide();
    setState(() => _visible = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _visible && _menu == null) _play.requestFocus();
    });
    _scheduleHide();
  }

  void _back() {
    if (_menu != null) {
      _closeMenu();
    } else if (_visible) {
      _hide();
    }
  }

  @override
  void onPlaybackPlaying(bool playing) {
    if (!mounted) return;
    if (playing) {
      _scheduleHide();
    } else if (_session.paused || !_session.hasNext) {
      _reveal();
    }
    setState(() {});
  }

  void _tapSurface() {
    if (_menu != null) {
      _closeMenu();
    } else if (_visible) {
      _hide();
    } else {
      _reveal();
    }
  }

  void _doubleTapSurface() {
    if (_menu != null) _closeMenu();
    _session.togglePlayback();
  }

  Duration? _seekFraction(double dx, double width) {
    final duration = _session.player.state.duration;
    if (!_session.ready || duration <= Duration.zero || width <= 0) return null;
    final fraction = (dx / width).clamp(0.0, 1.0);
    return Duration(milliseconds: (duration.inMilliseconds * fraction).round());
  }

  void _previewSeekAt(double dx, double width) {
    final target = _seekFraction(dx, width);
    if (target == null) return;
    _seekDisplay?.cancel();
    _seekCommit?.cancel();
    _scheduleHide();
    setState(() {
      _seekTarget = target;
      _seekShown = true;
    });
  }

  void _commitPointerSeek([Duration? target]) {
    final resolved = target ?? _seekTarget;
    if (resolved == null) return;
    _seekDisplay?.cancel();
    _seekCommit?.cancel();
    _scheduleHide();
    setState(() {
      _seekTarget = resolved;
      _seekShown = false;
    });
    unawaited(_session.seekTo(resolved));
    _seekDisplay = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _seekTarget = null);
    });
  }

  void _step(int seconds) {
    final state = _session.player.state;
    final duration = state.duration;
    if (!_session.ready || duration <= Duration.zero) return;
    if (!(_seekCommit?.isActive ?? false)) {
      _seekFrom = _seekTarget ?? state.position;
      _seekOffset = 0;
    }
    _seekOffset += seconds;
    final target = _seekFrom.inMilliseconds + _seekOffset * 1000;
    _seekDisplay?.cancel();
    _seekCommit?.cancel();
    _seekCommit = Timer(const Duration(milliseconds: 500), _commitSeek);
    setState(() {
      _seekTarget = Duration(
        milliseconds: target.clamp(0, duration.inMilliseconds),
      );
      _seekShown = true;
    });
    if (_visible) _scheduleHide();
  }

  void _commitSeek() {
    final target = _seekTarget;
    if (target == null) return;
    unawaited(_session.seekTo(target));
    _seekDisplay = Timer(const Duration(milliseconds: 1500), () {
      if (!mounted) return;
      setState(() {
        _seekShown = false;
        _seekTarget = null;
      });
    });
  }

  void _episode(int direction) {
    if (_session.live) {
      _switchChannel(direction);
      return;
    }
    if (direction < 0) {
      unawaited(_session.previous());
    } else {
      unawaited(_session.next());
    }
    _reveal();
  }

  LiveChannel? get _currentChannel {
    final neighbors = widget.handle.neighbors;
    if (neighbors == null) return null;
    return neighbors.channels
        .where((channel) => channel.id == neighbors.currentId)
        .firstOrNull;
  }

  bool get _currentFavorite {
    final channel = _currentChannel;
    if (channel == null) return false;
    return _session.store.isLiveFavorite(channel.source, channel.id);
  }

  void _switchChannel(int step) {
    if (widget.handle.neighbors == null) return;
    unawaited(_switchChannelStep(step));
  }

  Future<void> _switchChannelStep(int step) async {
    final target = await switchLiveChannel(widget.handle, step, onHint: _say);
    if (!mounted) return;
    if (target == null) {
      unawaited(_loadLiveInfo());
      return;
    }
    setState(() {});
    _loadLiveInfo(channel: target, showOsd: true);
  }

  Future<void> _openChannelList() async {
    final neighbors = widget.handle.neighbors;
    if (neighbors == null) return;
    final channels = neighbors.channels;
    if (channels.isEmpty) return;
    final windows = await _liveWindows(
      channels,
    ).timeout(const Duration(milliseconds: 1500), onTimeout: () => const {});
    if (!mounted) return;
    final chosen = await showLiveChannelPanel(
      context,
      channels: channels,
      windows: windows,
      currentId: widget.handle.neighbors?.currentId ?? '',
    );
    if (chosen == null || !mounted) return;
    final target = await switchToChannel(widget.handle, chosen);
    if (!mounted) return;
    if (target == null) {
      _say(tr('换台失败，请重试'));
      unawaited(_loadLiveInfo());
      return;
    }
    setState(() {});
    _reveal(force: true);
    _loadLiveInfo(channel: target, showOsd: true);
  }

  Future<void> _toggleLiveFavorite() async {
    final channel = _currentChannel;
    if (channel == null) return;
    try {
      await _session.store.toggleLiveFavorite(
        LiveMark(
          source: channel.source,
          id: channel.id,
          name: channel.name,
          logo: channel.logo,
        ),
      );
    } catch (_) {
      _say(tr('收藏失败，请重试'));
      return;
    }
    if (mounted) setState(() {});
  }

  Future<Map<String, LiveWindow>> _liveWindows(
    List<LiveChannel> channels,
  ) async {
    final groups = <String, List<String>>{};
    for (final channel in channels) {
      if (!channel.epg) continue;
      (groups[channel.source] ??= <String>[]).add(channel.id);
    }
    final merged = <String, LiveWindow>{};
    await Future.wait([
      for (final entry in groups.entries)
        () async {
          try {
            merged.addAll(
              await _session.repository.liveNow(entry.key, entry.value),
            );
          } catch (_) {}
        }(),
    ]);
    return merged;
  }

  Future<void> _loadLiveInfo({
    LiveChannel? channel,
    bool showOsd = false,
  }) async {
    final target = channel ?? _currentChannel;
    if (target == null) return;
    final ticket = ++_liveInfoTicket;
    if (showOsd) {
      _liveInfoTimer?.cancel();
      setState(() {
        _liveWindow = null;
        _osdChannel = target;
      });
      _osdTimer?.cancel();
      _osdTimer = Timer(const Duration(milliseconds: 2600), () {
        if (!mounted) return;
        setState(() => _osdChannel = null);
      });
    }
    try {
      final windows = await _session.repository.liveNow(target.source, [
        target.id,
      ]);
      if (!mounted || ticket != _liveInfoTicket) return;
      setState(() => _liveWindow = windows[target.id]);
      _scheduleLiveInfoRefresh();
    } catch (_) {
      if (!mounted || ticket != _liveInfoTicket) return;
      setState(() => _liveWindow = null);
    }
  }

  void _scheduleLiveInfoRefresh() {
    _liveInfoTimer?.cancel();
    final end = _liveWindow?.now?.end;
    if (end == null) return;
    final delay = end.difference(DateTime.now()) + const Duration(seconds: 2);
    _liveInfoTimer = Timer(
      delay.isNegative ? const Duration(seconds: 30) : delay,
      () {
        if (mounted) unawaited(_loadLiveInfo());
      },
    );
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 2)),
      );
  }

  Future<void> _openGuide() async {
    final channel = _currentChannel;
    if (channel == null) return;
    await showLiveGuide(
      context,
      repository: _session.repository,
      source: channel.source,
      channelId: channel.id,
      title: channel.name,
    );
    if (mounted) _reveal(force: true);
  }

  Future<void> _change(Future<void> Function() change) =>
      changePlaybackPreference(context, change);

  @override
  Widget build(BuildContext context) {
    final dark = playerTheme(context, television: true);
    return Theme(
      data: dark,
      child: ListenableBuilder(
        listenable: _session,
        builder: (context, _) {
          final failed = _session.error != null;
          return PopScope(
            canPop: failed || !_visible && _menu == null,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) _back();
            },
            child: Focus(
              focusNode: _surface,
              autofocus: true,
              onKeyEvent: _key,
              child: Scaffold(
                backgroundColor: Colors.black,
                body: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (_videoMounted)
                      PlayerVideo(
                        key: ValueKey(_session.player),
                        handle: widget.handle,
                        player: _session.player,
                        fit: _session.videoFit,
                      ),
                    DanmakuOverlay(
                      controller: _session.danmaku,
                      video: _session.videoSize,
                      fit: _session.videoFit,
                      style: _session.danmakuStyle,
                      surfaceViewActive:
                          _session.player.platform is AndroidExoPlayer &&
                          (_session.player.platform as AndroidExoPlayer)
                              .useSurfaceView,
                    ),
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: failed ? null : _tapSurface,
                        onDoubleTap: failed ? null : _doubleTapSurface,
                      ),
                    ),
                    FadePresence(
                      duration: Motion.medium,
                      child: _session.loading
                          ? PlaybackLoading(session: _session)
                          : null,
                    ),
                    FadePresence(
                      duration: Motion.medium,
                      child: _session.ready && _session.stalled
                          ? const Center(child: CircularProgressIndicator())
                          : null,
                    ),
                    FadePresence(
                      child: !_visible && _seekShown
                          ? const _Shade(top: false)
                          : null,
                    ),
                    FadePresence(
                      child: !_visible && _seekShown ? _bubble() : null,
                    ),
                    FadePresence(
                      child: _notice.isNotEmpty ? _noticeBubble() : null,
                    ),
                    if (!_visible && _seekShown)
                      _progress(bottom: 27, focusable: false),
                    IgnorePointer(
                      ignoring: !_visible || failed,
                      child: ExcludeFocus(
                        excluding: !_visible || failed,
                        child: AnimatedOpacity(
                          opacity: _visible ? 1 : 0,
                          duration: Motion.of(context, Motion.short),
                          curve: _visible ? Motion.enter : Motion.exit,
                          child: _controls(context),
                        ),
                      ),
                    ),
                    if (!_visible && _osdChannel != null)
                      _liveOsd(_osdChannel!),
                    if (_session.saveWarning case final warning?)
                      _saveWarning(warning),
                    if (_session.error case final error?)
                      PlaybackFailure(
                        session: _session,
                        error: error,
                        retryFocus: _retry,
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
