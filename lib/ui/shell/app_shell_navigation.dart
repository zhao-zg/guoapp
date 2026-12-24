part of 'app_shell.dart';

class _DesktopTab extends StatelessWidget {
  const _DesktopTab({
    required this.tab,
    required this.selected,
    required this.icon,
    required this.showIcon,
    required this.onTap,
  });
  final AppTab tab;
  final bool selected;
  final Widget icon;
  final bool showIcon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final ink = selected ? colors.onPrimary : colors.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: selected ? colors.primary : Colors.transparent,
          animationDuration: Duration.zero,
          borderRadius: BorderRadius.circular(14),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('nav-${tab.name}'),
            overlayColor: AppTheme.overlay(ink),
            onTap: onTap,
            child: SizedBox(
              height: 44,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 7,
                children: [
                  if (showIcon)
                    IconTheme.merge(
                      data: IconThemeData(color: ink),
                      child: icon,
                    ),
                  Flexible(
                    child: Text(
                      tab.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(
                        context,
                      ).textTheme.titleSmall?.copyWith(color: ink),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PhoneBottomBar extends StatelessWidget {
  const _PhoneBottomBar({
    required this.foreground,
    required this.covered,
    required this.store,
    required this.preferences,
    required this.dockBuilder,
  });

  final bool foreground;
  final bool covered;
  final LocalStore store;
  final DockPreferences preferences;
  final Widget Function(double bottomInset) dockBuilder;

  @override
  Widget build(BuildContext context) {
    final classic = preferences.style == DockStyle.classic;
    final hidden = preferences.autoHide
        ? context.dependOnInheritedWidgetOfExactType<ShellBars>()!.hidden
        : const AlwaysStoppedAnimation<double>(0.0);
    final extent = NavigationDock.extentOf(context, style: preferences.style);
    final animate = PageAnimationScope.of(context) != PageAnimation.none;
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final reserveDock = !covered && !keyboardOpen;
    final visible = foreground && reserveDock;
    final playback = DockedPlaybackBar(store: store);
    final bottomInset = keyboardOpen
        ? MediaQuery.paddingOf(context).bottom
        : MediaQuery.viewPaddingOf(context).bottom;
    final dock = dockBuilder(classic ? bottomInset : 0.0);
    final content = TweenAnimationBuilder<double>(
      tween: Tween(end: visible ? 1 : 0),
      duration: animate
          ? Motion.of(context, visible ? Motion.long : Motion.short)
          : Duration.zero,
      curve: Motion.standard,
      child: dock,
      builder: (context, shown, child) => AnimatedBuilder(
        animation: hidden,
        child: child,
        builder: (context, child) {
          final active = visible && hidden.value < 1;
          final scrolled = shown * hidden.value;
          final dockHidden = (1 - shown) + scrolled;
          final shift = extent * (reserveDock ? dockHidden : scrolled);
          return Transform.translate(
            offset: Offset(0, shift),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                playback,
                Align(
                  alignment: Alignment.topCenter,
                  heightFactor: reserveDock ? 1 : shown,
                  child: Transform.translate(
                    offset: Offset(0, bottomInset * dockHidden),
                    child: TickerMode(
                      enabled: active && shown == 1,
                      child: ExcludeFocus(
                        excluding: !active,
                        child: IgnorePointer(ignoring: !active, child: child),
                      ),
                    ),
                  ),
                ),
                if (classic && !reserveDock && bottomInset > 0)
                  SizedBox(height: bottomInset * (1 - shown)),
              ],
            ),
          );
        },
      ),
    );
    return ClipRect(
      child: classic
          ? content
          : SafeArea(
              top: false,
              left: false,
              right: false,
              maintainBottomViewPadding: !keyboardOpen,
              child: content,
            ),
    );
  }
}

class _SlidingContent extends StatefulWidget {
  const _SlidingContent({
    super.key,
    required this.expanded,
    required this.progress,
    required this.child,
  });

  final bool expanded;
  final double progress;
  final Widget child;

  @override
  State<_SlidingContent> createState() => _SlidingContentState();
}

class _SlidingContentState extends State<_SlidingContent> {
  final _viewport = GlobalKey();
  ui.Image? _previous;
  double _width = 0;
  double _start = 0;

  double get _remaining =>
      widget.expanded ? 1 - widget.progress : widget.progress;

  @override
  void didUpdateWidget(_SlidingContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_remaining == 0) {
      _previous?.dispose();
      _previous = null;
    } else if (oldWidget.expanded != widget.expanded) {
      final surface = _viewport.currentContext?.findRenderObject();
      if (surface is RenderRepaintBoundary &&
          surface.attached &&
          surface.hasSize &&
          !surface.size.isEmpty &&
          !surface.debugNeedsPaint) {
        try {
          final frame = surface.toImageSync(
            pixelRatio: View.of(context).devicePixelRatio,
          );
          _previous?.dispose();
          _previous = frame;
          _width = surface.size.width;
          _start = _remaining;
        } catch (_) {
          _previous?.dispose();
          _previous = null;
        }
      }
    }
  }

  @override
  void dispose() {
    _previous?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    key: _viewport,
    child: ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (_previous case final image?)
            IgnorePointer(
              child: Opacity(
                opacity: const Interval(
                  .15,
                  .85,
                ).transform((_remaining / _start).clamp(0.0, 1.0)),
                child: ColoredBox(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  child: OverflowBox(
                    alignment: Alignment.centerLeft,
                    minWidth: _width,
                    maxWidth: _width,
                    child: RawImage(
                      key: const ValueKey('rail-previous-frame'),
                      image: image,
                      fit: BoxFit.fill,
                      filterQuality: FilterQuality.low,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class ShellTabForeground extends InheritedWidget {
  const ShellTabForeground({
    super.key,
    required this.foreground,
    required super.child,
  });

  final bool foreground;

  static bool of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<ShellTabForeground>()
          ?.foreground ??
      true;

  @override
  bool updateShouldNotify(ShellTabForeground oldWidget) =>
      foreground != oldWidget.foreground;
}

class _FreezeOffstage extends StatefulWidget {
  const _FreezeOffstage({required this.frozen, required this.child});
  final bool frozen;
  final Widget child;

  @override
  State<_FreezeOffstage> createState() => _FreezeOffstageState();
}

class _FreezeOffstageState extends State<_FreezeOffstage> {
  MediaQueryData? _mediaQuery;

  @override
  Widget build(BuildContext context) {
    final live = !widget.frozen || _mediaQuery == null;
    if (live) {
      _mediaQuery = MediaQuery.of(context);
    }
    return ShellTabForeground(
      foreground: !widget.frozen,
      child: MediaQuery(
        data: _mediaQuery!,
        child: _FreezeLayoutOffstage(
          frozen: widget.frozen,
          child: widget.child,
        ),
      ),
    );
  }
}

class _FreezeLayoutOffstage extends SingleChildRenderObjectWidget {
  const _FreezeLayoutOffstage({required this.frozen, required super.child});
  final bool frozen;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFreezeLayoutOffstage(frozen);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderFreezeLayoutOffstage renderObject,
  ) {
    renderObject.frozen = frozen;
  }
}

class _RenderFreezeLayoutOffstage extends RenderProxyBox {
  _RenderFreezeLayoutOffstage(this._frozen);
  bool _frozen;
  bool _hasLaidOutChild = false;

  set frozen(bool value) {
    if (_frozen == value) return;
    _frozen = value;
    if (!_frozen) markNeedsLayout();
  }

  @override
  void adoptChild(RenderObject child) {
    _hasLaidOutChild = false;
    super.adoptChild(child);
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    final bounded = constraints.hasBoundedWidth && constraints.hasBoundedHeight;
    if (_frozen && _hasLaidOutChild && bounded) {
      size = constraints.biggest;
      return;
    }
    if (bounded) {
      size = constraints.biggest;
      child.layout(BoxConstraints.tight(size), parentUsesSize: false);
    } else {
      child.layout(constraints, parentUsesSize: true);
      size = child.size;
    }
    _hasLaidOutChild = true;
  }
}

// Adapted from LimbusCalc's lib/shell/navigation.dart (GPL-3.0).
