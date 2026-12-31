import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import '../../features/player/android_exo_player.dart';
import '../../core/app_language.dart';
import '../../features/player/media_controls.dart';
import '../../features/player/playback_preferences.dart';
import '../../features/player/playback_session.dart';
import '../../features/player/playback_timeline.dart';
import '../../features/sources/source_account.dart';
import 'player_timeline_binding.dart';
import '../../features/player/playback_seek_preview.dart';
import '../app_scope.dart';
import '../settings/source_account_view.dart';
import '../theme/motion.dart';
import '../widgets/contained_slider.dart';
import '../widgets/motion/motion_widgets.dart';
import 'cast_page.dart';
import 'danmaku_overlay.dart';
import 'fade_presence.dart';
import '../../features/player/playback_handle.dart';
import 'playback_sheets.dart';
import 'player_feedback.dart';
import 'player_lock.dart';
import 'player_status.dart';
import 'player_video.dart';
import 'skip_settings.dart';
import 'source_switch_sheet.dart';
import 'swipe_controls.dart';
import 'window_opacity.dart';
import '../../features/storage/local_store.dart';

part 'player_surface_controls.dart';
part 'player_surface_popups.dart';
part 'player_surface_widgets.dart';

String formatClock(Duration value) {
  final seconds = value.inSeconds;
  String two(int number) => number.toString().padLeft(2, '0');
  final clock = '${two(seconds ~/ 60 % 60)}:${two(seconds % 60)}';
  return seconds >= 3600 ? '${seconds ~/ 3600}:$clock' : clock;
}

/// 直播没有时长也没有进度，用这个角标替代进度条和时间。
class LiveBadge extends StatelessWidget {
  const LiveBadge({super.key, this.fontSize = 13});
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: .16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: colors.primary.withValues(alpha: .55)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: colors.primary,
              shape: BoxShape.circle,
            ),
          ),
          Text(
            tr('直播'),
            style: TextStyle(
              color: colors.primary,
              fontSize: fontSize,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

enum _Popup {
  quality,
  speed,
  fit,
  skip,
  sleep,
  volume,
  audio,
  subtitle,
  opacity,
}

class PlayerSurface extends StatefulWidget {
  const PlayerSurface({
    super.key,
    required this.handle,
    required this.hint,
    this.touch = false,
    required this.fullscreen,
    required this.wide,
    required this.onFullscreen,
    this.onWide,
    this.onWheel,
    this.onPointerDown,
    this.onMiniWindow,
    required this.onSurface,
    required this.onSay,
  });
  final PlaybackHandle handle;
  final ValueListenable<String> hint;
  final bool touch;
  final bool fullscreen;
  final bool wide;
  final VoidCallback onFullscreen;
  final VoidCallback? onWide;
  final bool Function(PointerSignalEvent)? onWheel;
  final bool Function(PointerDownEvent)? onPointerDown;
  final VoidCallback? onMiniWindow;
  final VoidCallback onSurface;
  final ValueChanged<String> onSay;

  @override
  State<PlayerSurface> createState() => PlayerSurfaceState();
}

class PlayerSurfaceState extends State<PlayerSurface>
    with PlaybackTimelineBinding, PlaybackTimelineAdapter {
  final _links = {for (final popup in _Popup.values) popup: LayerLink()};
  Timer? _hideTimer;
  Timer? _pointerTimer;
  Timer? _closeTimer;
  Timer? _tapTimer;
  Timer? _streakTimer;
  int? _primaryPointer;
  Offset? _primaryDown;
  int? _secondaryPointer;
  Offset? _secondaryDown;
  Offset? _lastDesktopTap;
  int _streak = 0;
  int _streakTaps = 0;
  bool _holding = false;
  bool _visible = true;
  bool _desktopPaused = false;
  bool _overBar = false;
  bool _draggingOpacity = false;
  bool _overOpacity = false;
  final _opacityClick = Stopwatch();
  bool _pointer = false;
  _Popup? _popup;
  bool _hoverPopup = false;
  late final _seek = PlaybackSeekPreview(
    () => _session,
    onSettled: () {
      if (_desktopPaused) _scheduleHide();
    },
  );
  Player? _bound;
  final _textWidthCache = <(String, bool, TextScaler), double>{};

  PlaybackSession get _session => widget.handle.session;

  @override
  void initState() {
    super.initState();
    _seek.addListener(_refresh);
    _session.addListener(_bind);
    _session.skipNotice.addListener(_onSkipNotice);
    _bind();
    WidgetsBinding.instance.addPostFrameCallback((_) => _onSkipNotice());
  }

  @override
  void didUpdateWidget(PlayerSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.handle.session, _session)) {
      oldWidget.handle.session.removeListener(_bind);
      oldWidget.handle.session.skipNotice.removeListener(_onSkipNotice);
      _session.addListener(_bind);
      _session.skipNotice.addListener(_onSkipNotice);
      _bind();
      WidgetsBinding.instance.addPostFrameCallback((_) => _onSkipNotice());
    } else if (oldWidget.touch != widget.touch) {
      _bind();
    }
  }

  void _onSkipNotice() {
    if (!mounted) return;
    final message = _session.takePendingSkipNotice();
    if (message != null) widget.onSay(message);
  }

  void _bind() {
    _seek.syncSource();
    final paused = !widget.touch && _session.ready && _session.paused;
    if (paused != _desktopPaused) {
      _desktopPaused = paused;
      if (paused) {
        _visible = true;
        _scheduleHide();
      }
    }
    final player = _session.player;
    if (identical(player, _bound)) return;
    _bound = player;
    bindPlaybackTimeline(player);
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

  @override
  void onPlaybackVolume(double volume) => _refresh();

  @override
  void dispose() {
    _session.removeListener(_bind);
    _session.skipNotice.removeListener(_onSkipNotice);
    _hideTimer?.cancel();
    _pointerTimer?.cancel();
    _closeTimer?.cancel();
    _seek.dispose();
    _tapTimer?.cancel();
    _streakTimer?.cancel();
    if (_holding) _session.endBoost();
    releasePlaybackTimeline();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  bool get _controlsVisible =>
      !_session.locked &&
      (_visible ||
          (widget.touch && _session.paused) ||
          _session.stalled ||
          !_session.ready);

  bool get _lockable => widget.touch && widget.fullscreen && !desktopPlatform;

  void _lock() {
    _pressEnd();
    _tapTimer?.cancel();
    _hideTimer?.cancel();
    if (_streak != 0) setState(_commitStreak);
    _close();
    unawaited(HapticFeedback.selectionClick());
    _session.setLocked(true);
    widget.onSay(tr('已锁定，点屏幕显示锁图标'));
  }

  void _unlock() {
    unawaited(HapticFeedback.selectionClick());
    _session.setLocked(false);
    _show();
    widget.onSay(tr('已解锁'));
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    final delay = _desktopPaused
        ? const Duration(seconds: 2)
        : Duration(milliseconds: widget.touch ? 3000 : 500);
    _hideTimer = Timer(delay, () {
      if (!mounted) return;
      final state = _session.player.state;
      if (_popup != null ||
          _seek.value != null ||
          (!_desktopPaused &&
              (_overBar || !state.playing || state.buffering)) ||
          _session.boosting) {
        return;
      }
      setState(() => _visible = false);
    });
  }

  void _movePointer() {
    if (_desktopPaused && !_overBar) _show();
    if (!_pointer) setState(() => _pointer = true);
    _pointerTimer?.cancel();
    _pointerTimer = Timer(const Duration(seconds: 1), () {
      if (mounted) setState(() => _pointer = false);
    });
  }

  void _show() {
    if (!mounted) return;
    if (!_visible) setState(() => _visible = true);
    _scheduleHide();
  }

  void _openOpacity() {
    if (_opacityClick.isRunning && _opacityClick.elapsed <= kDoubleTapTimeout) {
      _opacityClick.stop();
      resetWindowOpacity();
    } else {
      _opacityClick
        ..reset()
        ..start();
    }
    _open(_Popup.opacity);
  }

  void _open(_Popup popup, {bool hover = false}) {
    if (_draggingOpacity) return;
    _closeTimer?.cancel();
    if (_popup != popup) {
      setState(() {
        _popup = popup;
        _hoverPopup = hover;
      });
    }
    _show();
  }

  void _closeLater(_Popup popup) {
    if (_draggingOpacity || _popup != popup || (widget.touch && !_hoverPopup)) {
      return;
    }
    _closeTimer?.cancel();
    _closeTimer = Timer(const Duration(milliseconds: 200), _close);
  }

  bool dismissPopup() {
    if (_popup == null) return false;
    _close();
    return true;
  }

  void _close() {
    _closeTimer?.cancel();
    if (!mounted || _popup == null) return;
    _draggingOpacity = false;
    setState(() => _popup = null);
    _scheduleHide();
  }

  Widget _popupLayer(BuildContext context, _Popup anchor, bool active) {
    final verticalSlider = anchor == _Popup.volume || anchor == _Popup.opacity;
    final right = anchor == _Popup.skip || (!widget.touch && !verticalSlider);
    return LayoutBuilder(
      builder: (context, constraints) => Align(
        alignment: Alignment.topLeft,
        child: CompositedTransformFollower(
          link: _links[anchor]!,
          showWhenUnlinked: false,
          targetAnchor: right ? Alignment.topRight : Alignment.topCenter,
          followerAnchor: right
              ? Alignment.bottomRight
              : Alignment.bottomCenter,
          offset: const Offset(0, -6),
          child: FadePresence(
            scaleFrom: .92,
            alignment: Alignment.bottomCenter,
            child: !active
                ? null
                : MouseRegion(
                    onEnter: (_) {
                      if (anchor == _Popup.opacity) _overOpacity = true;
                      _closeTimer?.cancel();
                    },
                    onExit: (_) {
                      if (anchor == _Popup.opacity) _overOpacity = false;
                      _closeLater(anchor);
                    },
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: (constraints.maxHeight - 74).clamp(
                          0.0,
                          double.infinity,
                        ),
                      ),
                      child: _popupBody(context, anchor),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  void _toggleControls() {
    if (_visible && !_session.paused && _session.ready && !_session.stalled) {
      _hideTimer?.cancel();
      setState(() => _visible = false);
    } else {
      _show();
    }
  }

  void _tapUp(TapUpDetails details, double width) {
    widget.onSurface();
    final x = details.localPosition.dx;
    final side = !_session.store.playbackPreferences.doubleTapSeek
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

  void _wheel(PointerSignalEvent event) {
    if (_overBar || _popup != null) return;
    widget.onWheel?.call(event);
  }

  void _pointerDown(PointerDownEvent event) {
    if (_overBar || _popup != null) return;
    widget.onPointerDown?.call(event);
  }

  void _desktopPointerDown(PointerDownEvent event) {
    _pointerDown(event);
    if (dismissPopup()) return;
    if (event.buttons == kPrimaryMouseButton) {
      _primaryPointer = event.pointer;
      _primaryDown = event.position;
    } else if (event.buttons == kSecondaryMouseButton) {
      _secondaryPointer = event.pointer;
      _secondaryDown = event.position;
    }
  }

  void _desktopPointerMove(PointerMoveEvent event) {
    if (event.pointer == _primaryPointer &&
        _primaryDown != null &&
        (event.position - _primaryDown!).distance > kTouchSlop) {
      _primaryPointer = null;
      _primaryDown = null;
    }
    if (event.pointer == _secondaryPointer &&
        _secondaryDown != null &&
        (event.position - _secondaryDown!).distance > kTouchSlop) {
      _secondaryPointer = null;
      _secondaryDown = null;
    }
  }

  void _desktopPointerUp(PointerUpEvent event) {
    if (event.pointer == _primaryPointer) {
      final down = _primaryDown;
      _primaryPointer = null;
      _primaryDown = null;
      if (down == null || (event.position - down).distance > kTouchSlop) {
        return;
      }
      if ((_tapTimer?.isActive ?? false) &&
          _lastDesktopTap != null &&
          (event.position - _lastDesktopTap!).distance <= kDoubleTapSlop) {
        _tapTimer!.cancel();
        _lastDesktopTap = null;
        widget.onFullscreen();
        return;
      }
      _lastDesktopTap = event.position;
      _tapTimer?.cancel();
      _tapTimer = Timer(kDoubleTapTimeout, () {
        _lastDesktopTap = null;
        if (!mounted) return;
        widget.onSurface();
        _session.togglePlayback();
      });
      return;
    }
    if (event.pointer == _secondaryPointer) {
      final down = _secondaryDown;
      _secondaryPointer = null;
      _secondaryDown = null;
      if (down == null ||
          widget.fullscreen ||
          (event.position - down).distance > kTouchSlop) {
        return;
      }
      widget.onWide?.call();
    }
  }

  void _desktopPointerCancel(PointerCancelEvent event) {
    if (event.pointer == _primaryPointer) {
      _primaryPointer = null;
      _primaryDown = null;
    }
    if (event.pointer == _secondaryPointer) {
      _secondaryPointer = null;
      _secondaryDown = null;
    }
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
    if (!_session.ready) return;
    _session.holdBoost();
    unawaited(HapticFeedback.selectionClick());
    _holding = true;
  }

  void _pressEnd() {
    if (!_holding) return;
    _holding = false;
    _session.endBoost();
  }

  void _saveFailed() {
    showPlaybackSaveFailed(context);
  }

  Future<void> _change(Future<void> Function() change) async {
    _close();
    widget.onSurface();
    await changePlaybackPreference(context, change);
  }

  Future<void> _openDanmakuSettings() async {
    _close();
    _hideTimer?.cancel();
    _overBar = false;
    await showDanmakuSettingsDrawer(
      context,
      session: _session,
      onFailure: _saveFailed,
    );
    if (!mounted) return;
    widget.onSurface();
    _scheduleHide();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final state = _session.player.state;
      final locked = _session.locked;
      final visible = _controlsVisible;
      final popup = visible ? _popup : null;
      return MouseRegion(
        onHover: (_) => _movePointer(),
        cursor: visible || _pointer
            ? MouseCursor.defer
            : SystemMouseCursors.none,
        child: Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              child: PlayerVideo(
                key: ValueKey(_session.player),
                handle: widget.handle,
                player: _session.player,
                fit: _session.videoFit,
              ),
            ),
            DanmakuOverlay(
              controller: _session.danmaku,
              video: _session.videoSize,
              fit: _session.videoFit,
              style: _session.danmakuStyle,
              surfaceViewActive:
                  _session.player.platform is AndroidExoPlayer &&
                  (_session.player.platform as AndroidExoPlayer).useSurfaceView,
            ),
            if (widget.touch)
              Listener(
                behavior: HitTestBehavior.translucent,
                onPointerSignal: _wheel,
                onPointerDown: _pointerDown,
                child: SwipeControls(
                  session: _session,
                  enabled: !locked,
                  levels: _session.store.playbackPreferences.swipeLevels,
                  episodes:
                      widget.fullscreen &&
                      _session.store.playbackPreferences.swipeEpisodes,
                  child: LayoutBuilder(
                    builder: (context, constraints) => GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: locked
                          ? null
                          : (details) => _tapUp(details, constraints.maxWidth),
                      onLongPressStart: locked ? null : (_) => _pressStart(),
                      onLongPressEnd: locked ? null : (_) => _pressEnd(),
                      onLongPressCancel: locked ? null : _pressEnd,
                    ),
                  ),
                ),
              )
            else
              Listener(
                behavior: HitTestBehavior.opaque,
                onPointerSignal: _wheel,
                onPointerDown: _desktopPointerDown,
                onPointerMove: _desktopPointerMove,
                onPointerUp: _desktopPointerUp,
                onPointerCancel: _desktopPointerCancel,
              ),
            FadePresence(
              duration: Motion.medium,
              child: _session.ready && _session.stalled
                  ? const IgnorePointer(
                      child: Center(child: CircularProgressIndicator()),
                    )
                  : null,
            ),
            FadePresence(
              duration: Motion.medium,
              child: _session.loading
                  ? PlaybackLoading(session: _session)
                  : null,
            ),
            FadePresence(
              duration: Motion.medium,
              child: switch (_session.error) {
                final error? => PlaybackFailure(
                  session: _session,
                  error: error,
                ),
                null => null,
              },
            ),
            _pausedMark(
              _session.ready && _session.paused && (widget.touch || !visible),
            ),
            FadePresence(
              scaleFrom: .9,
              child: _streak != 0 ? _streakBadge() : null,
            ),
            RepaintBoundary(
              child: IgnorePointer(
                ignoring: !visible,
                child: ExcludeFocus(
                  excluding: !visible,
                  child: AnimatedOpacity(
                    opacity: visible ? 1 : 0,
                    duration: state.playing || _desktopPaused
                        ? Motion.of(context, const Duration(milliseconds: 180))
                        : Duration.zero,
                    child: Listener(
                      onPointerDown: widget.touch
                          ? (_) => _scheduleHide()
                          : null,
                      child: _controls(context, visible),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 80,
              child: MouseRegion(
                hitTestBehavior: HitTestBehavior.translucent,
                onEnter: (_) => _overBar = true,
                onHover: (_) => _show(),
                onExit: (_) {
                  _overBar = false;
                  _scheduleHide();
                },
              ),
            ),
            if (popup != null && widget.touch && !_hoverPopup)
              GestureDetector(behavior: HitTestBehavior.opaque, onTap: _close),
            for (final anchor in _Popup.values)
              Positioned.fill(
                key: ValueKey(anchor),
                child: _popupLayer(context, anchor, popup == anchor),
              ),
            _hint(),
            if (_session.saveWarning case final warning?) _saveWarning(warning),
            PlayerLockOverlay(
              locked: locked,
              alignments: [Alignment.centerLeft, Alignment.centerRight],
              padding: const EdgeInsets.only(left: 20, right: 20),
              onUnlock: _unlock,
              onBlocked: () => widget.onSay(tr('已锁定，点击锁图标解锁')),
            ),
          ],
        ),
      );
    },
  );
}
