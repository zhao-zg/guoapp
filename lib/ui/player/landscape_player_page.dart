import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import '../../features/system/app_device.dart';
import '../../core/app_language.dart';
import '../../features/player/android_exo_player.dart';
import '../../features/player/desktop_player_bindings.dart';
import '../../features/storage/local_store.dart';
import '../../core/models.dart';
import '../../features/player/playback_preferences.dart';
import '../../features/player/playback_session.dart';
import '../../features/player/playback_timeline.dart';
import '../app_scope.dart';
import '../detail/season_strip.dart';
import '../downloads/download_actions.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../widgets/contained_slider.dart';
import '../widgets/motion/motion_widgets.dart';
import 'cast_page.dart';
import 'danmaku_overlay.dart';
import 'danmaku_settings.dart';
import '../widgets/follow_button.dart';
import 'episode_grid.dart';
import 'mini_player.dart';
import '../../features/player/playback_handle.dart';
import 'playback_sheets.dart';
import 'player_feedback.dart';
import 'player_home_button.dart';
import 'player_lock.dart';
import 'player_status.dart';
import 'fade_presence.dart';
import 'live_switch.dart';
import 'player_surface.dart';
import 'player_timeline_binding.dart';
import 'player_video.dart';
import 'skip_settings.dart';
import 'swipe_controls.dart';
import 'window_fullscreen.dart';
import 'player_input.dart';

part 'landscape_controls.dart';
part 'landscape_panels.dart';
part 'landscape_widgets.dart';

enum _Panel { episodes, settings, danmaku, skip, speed, quality, fit }

class LandscapePlayerPage extends StatefulWidget {
  const LandscapePlayerPage({
    super.key,
    required this.store,
    required this.handle,
    this.onFullscreen,
    this.onMiniWindow,
    this.followSensor = true,
  });
  final LocalStore store;
  final PlaybackHandle handle;
  final VoidCallback? onFullscreen;
  final bool followSensor;
  final VoidCallback? onMiniWindow;

  @override
  State<LandscapePlayerPage> createState() => _LandscapePlayerPageState();
}

class _LandscapePlayerPageState extends State<LandscapePlayerPage>
    with
        WidgetsBindingObserver,
        SingleTickerProviderStateMixin,
        PlaybackTimelineBinding,
        PlaybackTimelineAdapter {
  late final _tabs = TabController(length: 2, initialIndex: 1, vsync: this);
  final _selected = <int>{};
  final _links = {
    _Panel.speed: LayerLink(),
    _Panel.quality: LayerLink(),
    _Panel.fit: LayerLink(),
  };
  Player? _bound;
  Timer? _hideTimer;
  Timer? _tapTimer;
  Timer? _streakTimer;
  Timer? _seekTimer;
  Timer? _hintTimer;
  String _hint = '';
  bool? _full;
  bool _visible = true;
  bool _selecting = false;
  bool _holding = false;
  bool _dragging = false;
  double? _seekValue;
  double? _seekTarget;
  int _streak = 0;
  int _streakTaps = 0;
  _Panel? _panel;
  int _sidePanelMount = 0;
  int _sheets = 0;
  bool _sidePanelShown = false;

  PlaybackSession get _session => widget.handle.session;

  void _setState(VoidCallback fn) => setState(fn);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.onFullscreen == null && widget.followSensor) {
      unawaited(AppDevice.setPlayerOrientation(PlayerOrientation.auto));
    }
    _session.addListener(_bind);
    _session.skipNotice.addListener(_onSkipNotice);
    _tabs.addListener(_tabChanged);
    _bind();
    _scheduleHide();
    WidgetsBinding.instance.addPostFrameCallback((_) => _onSkipNotice());
  }

  @override
  void didUpdateWidget(LandscapePlayerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.handle.session, _session)) {
      oldWidget.handle.session.removeListener(_bind);
      oldWidget.handle.session.skipNotice.removeListener(_onSkipNotice);
      _session.addListener(_bind);
      _session.skipNotice.addListener(_onSkipNotice);
      _bind();
      WidgetsBinding.instance.addPostFrameCallback((_) => _onSkipNotice());
    }
  }

  void _onSkipNotice() {
    if (!mounted) return;
    final message = _session.takePendingSkipNotice();
    if (message != null) _say(message);
  }

  void _tabChanged() => setState(() {
    _selecting = false;
    _selected.clear();
  });

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final full = MediaQuery.orientationOf(context) == Orientation.landscape;
    if (full == _full) return;
    _full = full;
    _panel = null;
    _visible = true;
    _scheduleHide();
    unawaited(
      SystemChrome.setEnabledSystemUIMode(
        full ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      ).catchError((Object _) {}),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _session.removeListener(_bind);
    _session.skipNotice.removeListener(_onSkipNotice);
    releasePlaybackTimeline();
    _hideTimer?.cancel();
    _tapTimer?.cancel();
    _streakTimer?.cancel();
    _seekTimer?.cancel();
    _hintTimer?.cancel();
    _tabs.dispose();
    if (_holding) _session.endBoost();
    if (widget.onFullscreen == null) {
      if (_full == true && desktopPlatform) {
        unawaited(setWindowFullScreen(false));
      }
      unawaited(AppDevice.releaseOrientation());
      unawaited(
        SystemChrome.setEnabledSystemUIMode(
          SystemUiMode.edgeToEdge,
        ).catchError((Object _) {}),
      );
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _session.setForeground(playerVisible(state));

  void _bind() {
    final player = _session.player;
    if (identical(player, _bound)) {
      _refresh();
      return;
    }
    _bound = player;
    bindPlaybackTimeline(player);
    _refresh();
  }

  @override
  void onPlaybackPosition(Duration position) {
    final target = _seekTarget;
    if (target != null && (position.inMilliseconds - target).abs() < 1000) {
      _endSeek();
    }
  }

  @override
  void onPlaybackPlaying(bool playing) {
    if (playing) _scheduleHide();
    _refresh();
  }

  @override
  void onPlaybackBuffering(bool buffering) => _refresh();

  @override
  void onPlaybackDuration(Duration duration) => _refresh();

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _endSeek() {
    _seekTimer?.cancel();
    _seekTarget = null;
    _seekValue = null;
  }

  bool get _pinned =>
      _session.paused ||
      !_session.ready ||
      _dragging ||
      _panel != null ||
      _sheets > 0;

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted || _pinned || !_visible) return;
      setState(() => _visible = false);
    });
  }

  void _show() {
    if (!_visible) setState(() => _visible = true);
    _scheduleHide();
  }

  void _toggleControls() {
    if (_visible && !_pinned) {
      _hideTimer?.cancel();
      setState(() => _visible = false);
    } else {
      _show();
    }
  }

  void _switchChannel(int step) =>
      unawaited(switchLiveChannel(widget.handle, step, onHint: _say));

  void _say(String text) {
    _hintTimer?.cancel();
    setState(() => _hint = text);
    _hintTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _hint = '');
    });
  }

  void _lock() {
    if (_holding) _pressEnd();
    _hideTimer?.cancel();
    _tapTimer?.cancel();
    _streakTimer?.cancel();
    _streak = 0;
    unawaited(HapticFeedback.selectionClick());
    setState(() => _panel = null);
    _session.setLocked(true);
    _say(tr('已锁定，点屏幕显示锁图标'));
  }

  void _unlock() {
    unawaited(HapticFeedback.selectionClick());
    _session.setLocked(false);
    _show();
    _say(tr('已解锁'));
  }

  void _tapUp(TapUpDetails details, double width, bool full) {
    if (_session.locked) {
      _say(tr('已锁定，点屏幕显示锁图标'));
      return;
    }
    final x = details.localPosition.dx;
    final side =
        !full && widget.onFullscreen == null ||
            !_session.store.playbackPreferences.doubleTapSeek
        ? 0
        : x < width / 4
        ? -1
        : x > width * 3 / 4
        ? 1
        : 0;
    if (_streak != 0) {
      if (side == _streak.sign) return _streakTap(side);
      setState(_commitStreak);
    }
    if (_tapTimer?.isActive ?? false) {
      _tapTimer!.cancel();
      if (side == 0) {
        _session.togglePlayback();
      } else {
        _startStreak(side);
      }
      return;
    }
    _tapTimer = Timer(const Duration(milliseconds: 300), _toggleControls);
  }

  void _startStreak(int side) {
    final duration = _session.player.state.duration;
    if (!_session.ready || duration <= Duration.zero) return;
    _streak = side;
    _streakTaps = 0;
    unawaited(HapticFeedback.selectionClick());
    _armStreak();
  }

  void _streakTap(int side) {
    _streakTaps++;
    if (_streakTaps.isEven) {
      _streak += side;
      unawaited(HapticFeedback.selectionClick());
    }
    _armStreak();
  }

  void _armStreak() {
    _streakTimer?.cancel();
    _streakTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(_commitStreak);
    });
    setState(() {});
  }

  void _commitStreak() {
    _streakTimer?.cancel();
    final steps = _streak;
    _streak = 0;
    final state = _session.player.state;
    if (steps == 0 || !_session.ready || state.duration <= Duration.zero) {
      return;
    }
    final target = (state.position.inMilliseconds + steps * 10000).clamp(
      0,
      state.duration.inMilliseconds,
    );
    unawaited(_session.seekTo(Duration(milliseconds: target)));
  }

  void _pressStart() {
    if (!_session.ready || _session.locked) return;
    _session.holdBoost();
    unawaited(HapticFeedback.selectionClick());
    setState(() => _holding = true);
  }

  void _pressEnd() {
    if (!_holding) return;
    _session.endBoost();
    setState(() => _holding = false);
  }

  void _rotate(bool full) => unawaited(
    desktopPlatform
        ? setWindowFullScreen(!full)
        : AppDevice.setPlayerOrientation(
            full ? PlayerOrientation.portrait : PlayerOrientation.landscape,
          ),
  );

  void _back(bool full) {
    if (_session.locked) {
      _say(tr('已锁定，点屏幕显示锁图标'));
      return;
    }
    if (_panel != null) {
      setState(() => _panel = null);
      _scheduleHide();
    } else if (full) {
      _rotate(true);
    } else if (_selecting) {
      _select(false);
    }
  }

  void _openPanel(_Panel panel) {
    _hideTimer?.cancel();
    setState(() => _panel = panel);
  }

  void _closePanel() {
    setState(() => _panel = null);
    _scheduleHide();
  }

  void _select(bool selecting) => setState(() {
    _selecting = selecting;
    _selected.clear();
  });

  void _saveFailed() {
    showPlaybackSaveFailed(context);
  }

  Future<void> _change(Future<void> Function() change) =>
      changePlaybackPreference(context, change);

  Future<void> _sheet(WidgetBuilder builder) async {
    _hideTimer?.cancel();
    setState(() => _sheets++);
    try {
      await showPlayerSheet(context, builder, dark: false);
    } finally {
      if (mounted) {
        setState(() {
          _sheets--;
          _visible = true;
        });
        _scheduleHide();
      }
    }
  }

  Future<void> _openSettings() => _sheet(
    (_) => PlaybackSettings(session: _session, onFailure: _saveFailed),
  );

  Future<void> _openDanmakuSettings() => _sheet(
    (_) => DanmakuSettingsSheet(session: _session, onFailure: _saveFailed),
  );

  bool get _canDownload =>
      AppScope.of(context).repository.supportsDownloads &&
      widget.store.canDownload;

  void _download() {
    final detail = _session.detail;
    final episodes = [
      for (final index in _selected.toList()..sort()) detail.episodes[index],
    ];
    _select(false);
    unawaited(downloadEpisodes(context, widget.store, detail, episodes));
  }

  @override
  Widget build(BuildContext context) {
    final full = MediaQuery.orientationOf(context) == Orientation.landscape;
    final theme = Theme.of(context);
    final dark = playerTheme(context);
    final video = Theme(
      data: dark,
      child: Builder(builder: (context) => _video(context, full)),
    );
    return DesktopPlayerShortcuts(
      controller: _inputs,
      repeatSeek: false,
      child: PopScope(
        canPop: !full && !_selecting && _panel == null && !_session.locked,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _back(full);
        },
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: full
              ? AppTheme.systemBars(Brightness.dark)
              : AppTheme.systemBars(theme.brightness).copyWith(
                  statusBarIconBrightness: Brightness.light,
                  statusBarBrightness: Brightness.dark,
                ),
          child: full
              ? Scaffold(backgroundColor: Colors.black, body: video)
              : Scaffold(
                  backgroundColor: theme.colorScheme.surface,
                  body: Column(
                    children: [
                      ColoredBox(
                        color: Colors.black,
                        child: SizedBox(
                          width: double.infinity,
                          height: MediaQuery.paddingOf(context).top,
                        ),
                      ),
                      AspectRatio(aspectRatio: 16 / 9, child: video),
                      Expanded(
                        child: RepaintBoundary(child: _details(context)),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  Widget _video(BuildContext context, bool full) {
    return PlayerPointerRegion(
      controller: _inputs,
      enabled: _panel == null,
      child: _videoBody(context, full),
    );
  }

  late final _inputs = PlayerInputController(
    session: () => _session,
    scope: PlayerInputScope.video,
    onHint: _say,
    onSwitchChannel: _switchChannel,
    onFullscreen:
        widget.onFullscreen ??
        () => _rotate(
          MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height,
        ),
  );

  Widget _videoBody(BuildContext context, bool full) {
    final session = _session;
    final locked = session.locked;
    final visible = !locked && (_visible || _pinned);
    final sidePanel = switch (_panel) {
      final panel? when full && _sidePanel(panel) => _panelBody(context, panel),
      _ => null,
    };
    if (sidePanel != null && !_sidePanelShown) _sidePanelMount++;
    _sidePanelShown = sidePanel != null;
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: PlayerVideo(
            key: ValueKey(session.player),
            handle: widget.handle,
            player: session.player,
            fit: session.videoFit,
          ),
        ),
        DanmakuOverlay(
          controller: session.danmaku,
          video: session.videoSize,
          fit: session.videoFit,
          style: session.danmakuStyle,
          surfaceViewActive:
              session.player.platform is AndroidExoPlayer &&
              (session.player.platform as AndroidExoPlayer).useSurfaceView,
        ),
        SwipeControls(
          session: session,
          enabled: full && !locked,
          levels: session.store.playbackPreferences.swipeLevels,
          episodes: session.store.playbackPreferences.swipeEpisodes,
          child: LayoutBuilder(
            builder: (context, constraints) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: locked
                  ? null
                  : (details) => _tapUp(details, constraints.maxWidth, full),
              onLongPressStart: locked ? null : (_) => _pressStart(),
              onLongPressEnd: locked ? null : (_) => _pressEnd(),
              onLongPressCancel: locked ? null : _pressEnd,
            ),
          ),
        ),
        FadePresence(
          duration: Motion.medium,
          child: session.ready && session.stalled
              ? const IgnorePointer(
                  child: Center(child: CircularProgressIndicator()),
                )
              : null,
        ),
        FadePresence(
          duration: Motion.medium,
          child: session.loading ? PlaybackLoading(session: session) : null,
        ),
        FadePresence(
          duration: Motion.medium,
          child: switch (session.error) {
            final error? => PlaybackFailure(session: session, error: error),
            null => null,
          },
        ),
        FadePresence(
          scaleFrom: .9,
          child: _streak != 0 ? _streakBadge(full) : null,
        ),
        RepaintBoundary(
          child: IgnorePointer(
            ignoring: !visible,
            child: AnimatedOpacity(
              opacity: visible ? 1 : 0,
              duration: const Duration(milliseconds: 180),
              child: Listener(
                onPointerDown: (_) => _scheduleHide(),
                child: full
                    ? _fullControls(context, visible)
                    : _miniControls(context, visible),
              ),
            ),
          ),
        ),
        if (full && !visible && session.store.playbackPreferences.progressLine)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 2,
            child: RepaintBoundary(
              child: IgnorePointer(child: _thinProgress(context)),
            ),
          ),
        Positioned(
          left: 0,
          right: 0,
          top: full ? 24 : 12,
          child: FadePresence(
            child: session.boosting
                ? IgnorePointer(child: Center(child: _boostBadge()))
                : null,
          ),
        ),
        if (session.saveWarning case final warning?)
          Positioned(
            left: 12,
            right: 12,
            bottom: full ? 120 : 64,
            child: _saveWarning(warning),
          ),
        Positioned.fill(
          child: FadePresence(
            child: switch (_panel) {
              final panel? when full => GestureDetector(
                onTap: _closePanel,
                child: ColoredBox(
                  color: _sidePanel(panel)
                      ? const Color(0x4D000000)
                      : Colors.transparent,
                ),
              ),
              _ => null,
            },
          ),
        ),
        Positioned(
          top: 0,
          right: 0,
          bottom: 0,
          width: 360,
          child: FadePresence(
            // A fresh key on every show keeps reopen-during-fade from reusing
            // the closing panel's state, matching the old unmount behavior.
            key: ValueKey(_sidePanelMount),
            duration: Motion.long,
            slideFrom: const Offset(1, 0),
            child: sidePanel,
          ),
        ),
        if (_panel case final panel? when full)
          if (!_sidePanel(panel))
            Positioned(
              left: 0,
              top: 0,
              child: CompositedTransformFollower(
                link: _links[panel]!,
                showWhenUnlinked: false,
                targetAnchor: Alignment.topCenter,
                followerAnchor: Alignment.bottomCenter,
                offset: const Offset(0, -6),
                child: _popup(context, panel),
              ),
            ),
        FadePresence(
          duration: Motion.medium,
          child: _hint.isEmpty
              ? null
              : IgnorePointer(
                  child: Align(
                    alignment: const Alignment(0, -.5),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: .72),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        _hint,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
                ),
        ),
        PlayerLockOverlay(
          locked: locked,
          alignments: [Alignment.centerLeft, Alignment.centerRight],
          padding: EdgeInsets.only(
            left: full
                ? math.max(MediaQuery.viewPaddingOf(context).left, 20)
                : 6,
            right: full
                ? math.max(MediaQuery.viewPaddingOf(context).right, 20)
                : 6,
          ),
          onUnlock: _unlock,
          onBlocked: () => _say(tr('已锁定，点击锁图标解锁')),
        ),
      ],
    );
  }

  bool _sidePanel(_Panel panel) =>
      panel == _Panel.episodes ||
      panel == _Panel.settings ||
      panel == _Panel.danmaku ||
      panel == _Panel.skip;
}
