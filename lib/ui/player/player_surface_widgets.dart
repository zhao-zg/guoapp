part of 'player_surface.dart';

class PlaybackProgressBuilder extends StatefulWidget {
  const PlaybackProgressBuilder({
    super.key,
    required this.player,
    required this.builder,
    this.active = true,
    this.listenBuffer = true,
    this.minInterval = Duration.zero,
  });
  final Player player;
  final WidgetBuilder builder;
  final bool active;
  final bool listenBuffer;
  final Duration minInterval;

  @override
  State<PlaybackProgressBuilder> createState() =>
      _PlaybackProgressBuilderState();
}

class _PlaybackProgressBuilderState extends State<PlaybackProgressBuilder> {
  final Stopwatch _throttle = Stopwatch();
  PlaybackTimeline? _timeline;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(PlaybackProgressBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.player, widget.player) ||
        oldWidget.active != widget.active ||
        oldWidget.listenBuffer != widget.listenBuffer ||
        oldWidget.minInterval != widget.minInterval) {
      _listen();
    }
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  void _listen() {
    _cancel();
    if (!widget.active) return;
    _timeline = PlaybackTimeline.of(widget.player)
      ..retain()
      ..progress.addListener(_onProgress)
      ..state.addListener(_onProgress);
    if (widget.listenBuffer) _timeline!.bufferTick.addListener(_onProgress);
  }

  void _onProgress() {
    if (!mounted) return;
    final interval = widget.minInterval;
    if (interval > Duration.zero) {
      if (_throttle.isRunning && _throttle.elapsed < interval) return;
      _throttle
        ..reset()
        ..start();
    }
    setState(() {});
  }

  void _cancel() {
    final timeline = _timeline;
    _timeline = null;
    if (timeline != null) {
      timeline.progress.removeListener(_onProgress);
      timeline.bufferTick.removeListener(_onProgress);
      timeline.state.removeListener(_onProgress);
      timeline.release();
    }
    _throttle
      ..stop()
      ..reset();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

class PlaybackLoading extends StatelessWidget {
  const PlaybackLoading({super.key, required this.session});
  final PlaybackSession session;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black.withValues(alpha: .78),
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(
            session.loadingMessage,
            style: const TextStyle(color: Colors.white, fontSize: 14),
          ),
        ],
      ),
    ),
  );
}

class PlaybackFailure extends StatelessWidget {
  const PlaybackFailure({
    super.key,
    required this.session,
    required this.error,
    this.retryFocus,
  });
  final PlaybackSession session;
  final String error;
  final FocusNode? retryFocus;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: Colors.black.withValues(alpha: .9),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.play_disabled_rounded,
                size: 48,
                color: colors.primary,
              ),
              const SizedBox(height: 16),
              Text(
                tr('暂时无法播放'),
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Text(
                  error,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: .78),
                    fontSize: 14,
                    height: 1.5,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  if (session.loginRequired &&
                      sourceAccountAvailable(session.detail.drama.source))
                    FilledButton(
                      focusNode: retryFocus,
                      onPressed: () async {
                        if (await showSourceAccountLogin(
                              context,
                              source: session.detail.drama.source,
                            ) !=
                            null) {
                          await session.retry();
                        }
                      },
                      child: Text(tr('去登录')),
                    )
                  else
                    FilledButton(
                      focusNode: retryFocus,
                      onPressed: session.retry,
                      child: Text(
                        session.localFailure ? tr('重试本地播放') : tr('刷新重试'),
                      ),
                    ),
                  if (!session.loginRequired &&
                      session.live &&
                      session.canSwitchRoute)
                    TextButton(
                      onPressed: () => unawaited(session.switchRoute()),
                      child: Text(tr('换一条线路')),
                    ),
                  if (!session.loginRequired && !session.live)
                    TextButton(
                      onPressed: () => unawaited(
                        showSourceSwitchSheet(context, session: session),
                      ),
                      child: Text(tr('换源')),
                    ),
                  if (!session.loginRequired &&
                      !session.live &&
                      session.currentPosition > 0)
                    TextButton(
                      onPressed: session.retryFromStart,
                      child: Text(tr('从头播放')),
                    ),
                  if (session.localFailure)
                    TextButton(
                      onPressed: session.switchOnline,
                      child: Text(tr('改为在线播放')),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HoverScale extends StatefulWidget {
  const _HoverScale({required this.enabled, required this.child});
  final bool enabled;
  final Widget child;

  @override
  State<_HoverScale> createState() => _HoverScaleState();
}

class _HoverScaleState extends State<_HoverScale> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: AnimatedScale(
      scale: _hovered && widget.enabled ? 1.15 : 1,
      duration: const Duration(milliseconds: 120),
      child: widget.child,
    ),
  );
}

class _PopupEnter extends StatelessWidget {
  const _PopupEnter({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final duration = Motion.of(context, Motion.short);
    if (duration == Duration.zero) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: duration,
      curve: Motion.enter,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.scale(
          scale: .9 + .1 * t,
          alignment: Alignment.bottomCenter,
          child: child,
        ),
      ),
      child: child,
    );
  }
}
