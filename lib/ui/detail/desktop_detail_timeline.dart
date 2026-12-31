part of 'desktop_detail.dart';

class _TimelineStateNotifier extends ChangeNotifier {
  double lensCenter = 0;
  int windowStart = 0;
  double? aimRatio;
  int? aimEpisodeNumber;

  void emit() => notifyListeners();
}

class _EpisodeTimeline extends StatefulWidget {
  const _EpisodeTimeline({
    super.key,
    required this.dramaId,
    required this.episodes,
    required this.currentIndex,
    required this.windowSize,
    required this.windowStart,
    required this.onWindowChanged,
  });

  final String dramaId;
  final List<Episode> episodes;
  final int? currentIndex;
  final int windowSize;
  final int windowStart;
  final ValueChanged<int> onWindowChanged;

  @override
  State<_EpisodeTimeline> createState() => _EpisodeTimelineState();
}

class _EpisodeTimelineState extends State<_EpisodeTimeline>
    with SingleTickerProviderStateMixin {
  final _model = _TimelineStateNotifier();
  late final Ticker _ticker = createTicker(_onTick);
  Timer? _wheelSnapTimer;
  double _snapFrom = 0;
  double _snapTo = 0;
  Duration _snapDuration = Duration.zero;
  Curve _snapCurve = Curves.easeOutCubic;
  double _width = 1;
  bool _hovered = false;
  bool _dragging = false;

  int get _total => widget.episodes.length;

  double _centerForWindow(int start) {
    final end = math.min(_total, start + widget.windowSize);
    return (start + end - 1) / 2.0;
  }

  @override
  void initState() {
    super.initState();
    _model.windowStart = widget.windowStart;
    _model.lensCenter = _centerForWindow(widget.windowStart);
  }

  @override
  void didUpdateWidget(_EpisodeTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dramaId != widget.dramaId ||
        oldWidget.windowSize != widget.windowSize ||
        oldWidget.episodes.length != widget.episodes.length) {
      _stopMotion();
      _dragging = false;
      _model
        ..windowStart = widget.windowStart
        ..lensCenter = _centerForWindow(widget.windowStart)
        ..aimRatio = null
        ..aimEpisodeNumber = null
        ..emit();
      return;
    }
    if (oldWidget.windowStart != widget.windowStart &&
        widget.windowStart != _model.windowStart) {
      syncSnap(widget.windowStart);
    }
  }

  @override
  void dispose() {
    _wheelSnapTimer?.cancel();
    _ticker.dispose();
    _model.dispose();
    super.dispose();
  }

  void syncSnap(int start) {
    _stopMotion();
    if (_dragging) setState(() => _dragging = false);
    _model
      ..windowStart = start
      ..lensCenter = _centerForWindow(start)
      ..emit();
  }

  void _stopMotion() {
    if (_ticker.isActive) _ticker.stop();
    _wheelSnapTimer?.cancel();
  }

  int _snapFor(double index) {
    final clamped = index.round().clamp(0, math.max(0, _total - 1));
    return (clamped ~/ widget.windowSize) * widget.windowSize;
  }

  void _setAimFromX(double dx) {
    if (_total <= 0 || _width <= 0) return;
    final ratio = (dx / _width).clamp(0.0, 1.0);
    final idx = (ratio * (_total - 1)).round().clamp(0, _total - 1);
    _model
      ..aimRatio = ratio
      ..aimEpisodeNumber = widget.episodes[idx].number
      ..emit();
  }

  void _clearAim() {
    if (_model.aimRatio == null) return;
    _model
      ..aimRatio = null
      ..aimEpisodeNumber = null
      ..emit();
  }

  void _scrubToX(double dx) {
    if (_total <= 0 || _width <= 0) return;
    final ratio = (dx / _width).clamp(0.0, 1.0);
    final center = ratio * math.max(0, _total - 1);
    final idx = center.round().clamp(0, _total - 1);
    _model
      ..aimRatio = ratio
      ..aimEpisodeNumber = widget.episodes[idx].number;
    _moveLens(center);
  }

  void _onDragDown(DragDownDetails details) {
    _stopMotion();
    _scrubToX(details.localPosition.dx);
  }

  void _onDragStart(DragStartDetails details) {
    _stopMotion();
    if (!_dragging) setState(() => _dragging = true);
    _scrubToX(details.localPosition.dx);
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (_dragging) _scrubToX(details.localPosition.dx);
  }

  void _onDragEnd(DragEndDetails details) {
    if (!_dragging) return;
    setState(() => _dragging = false);
    _finishSnap(velocity: details.primaryVelocity ?? 0);
  }

  void _onDragCancel() {
    if (_dragging) setState(() => _dragging = false);
    _finishSnap();
  }

  void _finishSnap({double velocity = 0}) {
    if (_ticker.isActive || _total == 0) return;
    _wheelSnapTimer?.cancel();
    if (!_hovered) _clearAim();
    final reduced = Motion.reduced(context);
    final limit = widget.windowSize * .65;
    final travel = reduced
        ? 0.0
        : (velocity * .05 / _width * (_total - 1)).clamp(-limit, limit);
    final target = _snapFor(_model.lensCenter + travel);
    _snapFrom = _model.lensCenter;
    _snapTo = _centerForWindow(target);
    final distance = _snapTo - _snapFrom;
    if (reduced || distance.abs() < .001) {
      _moveLens(_snapTo);
      return;
    }
    final pages = (distance.abs() / widget.windowSize).clamp(0.0, 1.0);
    _snapDuration = Duration(milliseconds: (140 + 80 * pages).round());
    _snapCurve = velocity * distance > 0
        ? Curves.easeOutCubic
        : Curves.easeInOut;
    _ticker.start();
  }

  void _onTick(Duration elapsed) {
    final t = elapsed.inMicroseconds / _snapDuration.inMicroseconds;
    if (t >= 1) {
      _ticker.stop();
      _moveLens(_snapTo);
      return;
    }
    _moveLens(_snapFrom + (_snapTo - _snapFrom) * _snapCurve.transform(t));
  }

  void _moveLens(double center) {
    final snapped = _snapFor(center);
    final changed = snapped != _model.windowStart;
    _model
      ..lensCenter = center
      ..windowStart = snapped
      ..emit();
    if (changed) widget.onWindowChanged(snapped);
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || _total <= widget.windowSize) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (signal) {
      if (!mounted || signal is! PointerScrollEvent) return;
      _stopMotion();
      final delta = signal.scrollDelta.dx.abs() > signal.scrollDelta.dy.abs()
          ? signal.scrollDelta.dx
          : signal.scrollDelta.dy;
      final stepScale = math.max(widget.windowSize * 0.65, _total * 0.05);
      final nextCenter = (_model.lensCenter + (delta / 120.0) * stepScale)
          .clamp(0.0, math.max(0, _total - 1).toDouble());
      final idx = nextCenter.round().clamp(0, _total - 1);
      _model
        ..aimRatio = _total > 1 ? idx / (_total - 1) : 0
        ..aimEpisodeNumber = widget.episodes[idx].number;
      _moveLens(nextCenter);

      _wheelSnapTimer = Timer(const Duration(milliseconds: 100), () {
        if (!mounted) return;
        _finishSnap();
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final trackColor = dark
        ? (colors.surface == Colors.black
              ? const Color(0xFF0E0E11)
              : const Color(0xFF17181B))
        : (_tintedLightSurface(colors)
              ? Colors.white
              : const Color(0xFFF3F5F8));
    const height = 34.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        _width = math.max(1.0, constraints.maxWidth);
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Semantics(
              slider: true,
              label: tr('选集时间轴'),
              child: Listener(
                onPointerSignal: _onPointerSignal,
                child: MouseRegion(
                  cursor: _dragging
                      ? SystemMouseCursors.grabbing
                      : SystemMouseCursors.grab,
                  onEnter: (_) => setState(() => _hovered = true),
                  onHover: (e) {
                    if (!_dragging) _setAimFromX(e.localPosition.dx);
                  },
                  onExit: (_) {
                    setState(() => _hovered = false);
                    if (!_dragging) _clearAim();
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragDown: _onDragDown,
                    onHorizontalDragStart: _onDragStart,
                    onHorizontalDragUpdate: _onDragUpdate,
                    onHorizontalDragEnd: _onDragEnd,
                    onHorizontalDragCancel: _onDragCancel,
                    onTapUp: (_) => _finishSnap(),
                    child: ClipRSuperellipse(
                      borderRadius: BorderRadius.circular(
                        DesktopTokens.controlRadius,
                      ),
                      child: ColoredBox(
                        color: trackColor,
                        child: RepaintBoundary(
                          child: CustomPaint(
                            size: Size(_width, height),
                            painter: _TimelinePainter(
                              model: _model,
                              episodes: widget.episodes,
                              currentIndex: widget.currentIndex,
                              windowSize: widget.windowSize,
                              colors: colors,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            ListenableBuilder(
              listenable: _model,
              builder: (context, _) {
                final ratio = _model.aimRatio;
                final epNum = _model.aimEpisodeNumber;
                if (ratio == null || epNum == null) {
                  return const SizedBox.shrink();
                }
                const half = 36.0;
                final left = (ratio * _width).clamp(
                  half,
                  math.max(half, _width - half),
                );
                return Positioned(
                  left: left - half,
                  bottom: height + 4,
                  child: IgnorePointer(
                    child: Container(
                      width: half * 2,
                      height: 20,
                      alignment: Alignment.center,
                      decoration: ShapeDecoration(
                        color: _menuSurface(colors),
                        shape: smoothShape(
                          AppRadius.tag,
                          side: BorderSide(color: _strongHairlineColor(colors)),
                        ),
                        shadows: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: dark ? .45 : .14,
                            ),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: Text(
                        tr('第 {0} 集', [epNum]),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w500,
                          color: colors.onSurface,
                          fontFeatures: _tabularFigures,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }
}
