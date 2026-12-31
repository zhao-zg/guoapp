part of 'app_shell.dart';

class _RailDestination {
  const _RailDestination(
    this.name,
    this.label,
    this.icon,
    this.onTap, {
    this.selected = false,
    this.startsGroup = false,
    this.pinToBottom = false,
    this.selectedIcon,
    this.badge,
  });

  final String name;
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool selected;
  final bool startsGroup;
  final bool pinToBottom;
  final IconData? selectedIcon;
  final DownloadOverview? badge;
}

class _SideBar extends StatefulWidget {
  const _SideBar({
    required this.destinations,
    required this.metrics,
    required this.progress,
    this.onSettings,
  });

  final List<_RailDestination> destinations;
  final _RailMetrics metrics;
  final double progress;
  final VoidCallback? onSettings;

  @override
  State<_SideBar> createState() => _SideBarState();
}

typedef _IndicatorSpan = ({
  double left,
  double top,
  double bottom,
  bool inScroll,
});

class _SideBarState extends State<_SideBar>
    with SingleTickerProviderStateMixin {
  static const _lead = Interval(0.0, 0.64, curve: Curves.easeInOutCubic);
  static const _trail = Interval(0.28, 1.0, curve: Curves.easeInOutCubic);

  final _barKey = GlobalKey();
  final _scrollAreaKey = GlobalKey();
  final _scroll = ScrollController();
  final _itemKeys = <String, GlobalKey>{};

  AnimationController? _indicatorController;
  _IndicatorSpan? _from;
  _IndicatorSpan? _to;
  Rect? _scrollClip;
  String? _selectedName;
  Size _lastSize = Size.zero;
  bool _animating = false;
  bool _syncScheduled = false;

  String? _findSelected(List<_RailDestination> destinations) {
    for (final item in destinations) {
      if (item.selected) return item.name;
    }
    return null;
  }

  bool _isMainDestination(String name) {
    final pinUser = widget.metrics == _RailMetrics.desktop;
    final limit = pinUser
        ? widget.destinations.length - 1
        : widget.destinations.length;
    for (var i = 0; i < limit; i++) {
      final item = widget.destinations[i];
      if (item.name == name) return !item.pinToBottom;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    _selectedName = _findSelected(widget.destinations);
    _scroll.addListener(_onScroll);
    _scheduleSync(animate: false);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_animating && Motion.reduced(context)) {
      _finishIndicator();
    }
  }

  @override
  void didUpdateWidget(covariant _SideBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextSelected = _findSelected(widget.destinations);
    if (nextSelected != _selectedName) {
      _selectedName = nextSelected;
      if (nextSelected == null) {
        _finishIndicator();
        _from = null;
        _to = null;
      } else {
        final immediate = _measure(nextSelected);
        if (immediate != null && _to != null) {
          _startIndicator(immediate);
        }
        _scheduleSync(animate: immediate == null);
      }
      return;
    }
    if (oldWidget.progress != widget.progress ||
        oldWidget.metrics != widget.metrics ||
        oldWidget.destinations.length != widget.destinations.length) {
      _scheduleSync(animate: false);
    }
  }

  void _onScroll() {
    if (!mounted || _selectedName == null || _animating) return;
    final measured = _measure(_selectedName!);
    if (measured == null) return;
    if (_to != null &&
        (measured.top - _to!.top).abs() < 0.25 &&
        (measured.left - _to!.left).abs() < 0.25) {
      return;
    }
    setState(() {
      _from = measured;
      _to = measured;
      _scrollClip = _measureScrollClip();
    });
  }

  void _scheduleSync({required bool animate}) {
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (!mounted) return;
      final name = _selectedName;
      if (name == null) return;
      final measured = _measure(name);
      if (measured == null) return;
      final clip = _measureScrollClip();
      if (animate && _to != null) {
        _scrollClip = clip;
        _startIndicator(measured);
        setState(() {});
        return;
      }
      if (_animating) {
        if (_to != null &&
            ((measured.top - _to!.top).abs() > 0.5 ||
                (measured.left - _to!.left).abs() > 0.5)) {
          _to = measured;
          _scrollClip = clip;
          setState(() {});
        }
        return;
      }
      if (_to == null ||
          (measured.top - _to!.top).abs() > 0.25 ||
          (measured.left - _to!.left).abs() > 0.25 ||
          clip != _scrollClip) {
        setState(() {
          _from = measured;
          _to = measured;
          _scrollClip = clip;
        });
      }
    });
  }

  Rect? _measureScrollClip() {
    final bar = _barKey.currentContext?.findRenderObject();
    final area = _scrollAreaKey.currentContext?.findRenderObject();
    if (bar is! RenderBox ||
        area is! RenderBox ||
        !bar.attached ||
        !area.attached ||
        !area.hasSize) {
      return null;
    }
    final topLeft = area.localToGlobal(Offset.zero, ancestor: bar);
    return topLeft & area.size;
  }

  _IndicatorSpan? _measure(String name) {
    final bar = _barKey.currentContext?.findRenderObject();
    final item = _itemKeys[name]?.currentContext?.findRenderObject();
    if (bar is! RenderBox ||
        item is! RenderBox ||
        !bar.attached ||
        !item.attached ||
        !item.hasSize) {
      return null;
    }
    final offset = item.localToGlobal(Offset.zero, ancestor: bar);
    final height = widget.metrics.indicatorHeight;
    final top = offset.dy + (item.size.height - height) / 2;
    return (
      left: offset.dx,
      top: top,
      bottom: top + height,
      inScroll: _isMainDestination(name),
    );
  }

  _IndicatorSpan? _currentSpan() {
    final to = _to;
    if (to == null) return null;
    final from = _from;
    if (!_animating || from == null) return to;
    final t = (_indicatorController?.value ?? 1.0).clamp(0.0, 1.0);
    final down = to.top >= from.top;
    final topFactor = (down ? _trail : _lead).transform(t);
    final bottomFactor = (down ? _lead : _trail).transform(t);
    final rawTop = lerpDouble(from.top, to.top, topFactor)!;
    final rawBottom = lerpDouble(from.bottom, to.bottom, bottomFactor)!;
    final maxHeight = widget.metrics.indicatorHeight + 112.0;
    double top = rawTop;
    double bottom = rawBottom;
    if (bottom - top > maxHeight) {
      if (down) {
        top = bottom - maxHeight;
      } else {
        bottom = top + maxHeight;
      }
    }
    return (
      left: lerpDouble(from.left, to.left, Curves.easeOutCubic.transform(t))!,
      top: top,
      bottom: bottom,
      inScroll: to.inScroll,
    );
  }

  void _startIndicator(_IndicatorSpan target) {
    final current = _currentSpan() ?? target;
    final distance = (target.top - current.top).abs();
    final ms = (340 + (distance * 0.16).round()).clamp(340, 440);
    final duration = Motion.of(context, Duration(milliseconds: ms));
    if (duration == Duration.zero || distance < 0.5) {
      _finishIndicator();
      _from = target;
      _to = target;
      return;
    }
    _from = current;
    _to = target;
    _animating = true;
    final controller = _indicatorController ??=
        (AnimationController(vsync: this)..addStatusListener((status) {
          if (status != AnimationStatus.completed || !_animating) return;
          _finishIndicator();
          if (mounted) setState(() {});
        }));
    controller.duration = duration;
    unawaited(controller.forward(from: 0));
  }

  void _finishIndicator() {
    _animating = false;
    _indicatorController?.stop();
    if (_to != null) _from = _to;
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _animating = false;
    _indicatorController?.dispose();
    _indicatorController = null;
    super.dispose();
  }

  GlobalKey _keyFor(String name) => _itemKeys.putIfAbsent(name, GlobalKey.new);

  @override
  Widget build(BuildContext context) {
    final destinations = widget.destinations;
    final activeNames = {for (final item in destinations) item.name};
    _itemKeys.removeWhere((name, _) => !activeNames.contains(name));
    final pinUser = widget.metrics == _RailMetrics.desktop;
    final items = pinUser
        ? destinations.take(destinations.length - 1)
        : destinations;
    final mainItems = items.where((item) => !item.pinToBottom).toList();
    final bottomItems = items.where((item) => item.pinToBottom).toList();
    final groupCount =
        mainItems.skip(1).where((item) => item.startsGroup).length +
        (bottomItems.isEmpty ? 0 : 1);
    final footerRows = widget.onSettings == null
        ? 1.0
        : 2.0 -
              const Interval(
                0.4,
                1.0,
                curve: Curves.easeOutCubic,
              ).transform(widget.progress.clamp(0.0, 1.0));
    const listBottom = 4.0;
    const footerBottom = 12.0;
    final palette = Theme.of(context).colorScheme;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: ColoredBox(
        key: const ValueKey('side-bar'),
        color: palette.surface,
        child: SafeArea(
          right: false,
          child: FocusTraversalGroup(
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.biggest != _lastSize) {
                  _lastSize = constraints.biggest;
                  _scheduleSync(animate: false);
                }
                final rowHeight = widget.metrics.rowHeightFor(
                  availableHeight:
                      constraints.maxHeight -
                      groupCount * _RailMetrics.groupSpacing -
                      listBottom -
                      footerBottom,
                  rows: mainItems.length + bottomItems.length + footerRows,
                );
                return Stack(
                  key: _barKey,
                  fit: StackFit.expand,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          key: _scrollAreaKey,
                          child: SingleChildScrollView(
                            controller: _scroll,
                            padding: EdgeInsets.fromLTRB(
                              widget.metrics.horizontalPadding,
                              widget.metrics.listTop(rowHeight),
                              widget.metrics.horizontalPadding,
                              listBottom,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (final (index, item)
                                    in mainItems.indexed) ...[
                                  if (index > 0 && item.startsGroup)
                                    const SizedBox(
                                      height: _RailMetrics.groupSpacing,
                                    ),
                                  _RailItem(
                                    destination: item,
                                    progress: widget.progress,
                                    metrics: widget.metrics,
                                    rowHeight: rowHeight,
                                    itemKey: _keyFor(item.name),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        for (final item in bottomItems)
                          Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: widget.metrics.horizontalPadding,
                            ),
                            child: _RailItem(
                              destination: item,
                              progress: widget.progress,
                              metrics: widget.metrics,
                              rowHeight: rowHeight,
                              itemKey: _keyFor(item.name),
                            ),
                          ),
                        if (bottomItems.isNotEmpty)
                          const SizedBox(height: _RailMetrics.groupSpacing),
                        if (pinUser)
                          Padding(
                            padding: const EdgeInsets.only(
                              bottom: footerBottom,
                            ),
                            child: _UserSettingsFooter(
                              rowHeight: rowHeight,
                              rows: footerRows,
                              user: destinations.last,
                              userKey: _keyFor(destinations.last.name),
                              onSettings: widget.onSettings,
                              progress: widget.progress,
                            ),
                          ),
                      ],
                    ),
                    if (_selectedName != null)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: AnimatedBuilder(
                            animation:
                                _animating && _indicatorController != null
                                ? _indicatorController!
                                : kAlwaysCompleteAnimation,
                            builder: (context, _) {
                              final span = _currentSpan();
                              if (span == null) return const SizedBox.shrink();
                              final bar = DecoratedBox(
                                key: const ValueKey('nav-rail-indicator'),
                                decoration: ShapeDecoration(
                                  color: palette.primary,
                                  shape: smoothShape(2),
                                ),
                              );
                              final height = math.max(
                                2.0,
                                span.bottom - span.top,
                              );
                              final clip = _scrollClip;
                              if (!_animating &&
                                  span.inScroll &&
                                  clip != null) {
                                return Stack(
                                  children: [
                                    Positioned.fromRect(
                                      rect: clip,
                                      child: ClipRect(
                                        child: Stack(
                                          children: [
                                            Positioned(
                                              left: span.left - clip.left,
                                              top: span.top - clip.top,
                                              width:
                                                  _RailMetrics.indicatorWidth,
                                              height: height,
                                              child: bar,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              }
                              return Stack(
                                children: [
                                  Positioned(
                                    left: span.left,
                                    top: span.top,
                                    width: _RailMetrics.indicatorWidth,
                                    height: height,
                                    child: bar,
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _UserSettingsFooter extends StatelessWidget {
  const _UserSettingsFooter({
    required this.rowHeight,
    required this.rows,
    required this.user,
    required this.userKey,
    required this.onSettings,
    required this.progress,
  });

  final double rowHeight;
  final double rows;
  final _RailDestination user;
  final GlobalKey userKey;
  final VoidCallback? onSettings;
  final double progress;

  @override
  Widget build(BuildContext context) {
    const metrics = _RailMetrics.desktop;
    final open = onSettings;
    final expandedInner = metrics.expandedWidth - 2 * metrics.horizontalPadding;
    final account = _RailItem(
      destination: user,
      rowHeight: rowHeight,
      progress: progress,
      metrics: metrics,
      itemKey: userKey,
      expandedWidth: open == null
          ? expandedInner
          : expandedInner - metrics.itemHeight - 6,
    );
    if (open == null) {
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: metrics.horizontalPadding),
        child: account,
      );
    }
    final p = progress.clamp(0.0, 1.0);
    final settingsWidth = lerpDouble(metrics.iconWidth, metrics.itemHeight, p)!;
    final settings = _RailItem(
      destination: _RailDestination(
        'settings',
        tr('设置'),
        Icons.settings_outlined,
        open,
      ),
      progress: 0,
      metrics: metrics,
      rowHeight: rowHeight,
      rotateOnHover: true,
    );
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: metrics.horizontalPadding),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final innerWidth = constraints.maxWidth;
          final settingsLeft = math.max(0.0, innerWidth - settingsWidth);
          final accountWidth = math.max(
            metrics.iconWidth,
            innerWidth - settingsWidth - 6,
          );
          final footerHeight = rowHeight * rows;
          final settingsTop = footerHeight - rowHeight;
          return SizedBox(
            height: footerHeight,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  width: math.min(innerWidth, accountWidth),
                  height: rowHeight,
                  child: account,
                ),
                Positioned(
                  left: settingsLeft,
                  top: settingsTop,
                  width: settingsWidth,
                  height: rowHeight,
                  child: settings,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

enum _RailMetrics {
  desktop(
    expandedWidth: 208,
    compactWidth: 72,
    itemHeight: 46,
    iconSize: 22,
    indicatorHeight: 18,
  ),
  tablet(
    expandedWidth: 88,
    compactWidth: 88,
    itemHeight: 64,
    iconSize: 26,
    indicatorHeight: 22,
  );

  const _RailMetrics({
    required this.expandedWidth,
    required this.compactWidth,
    required this.itemHeight,
    required this.iconSize,
    required this.indicatorHeight,
  });

  static const double itemGap = 3;
  static const double groupSpacing = 20 - itemGap * 2;
  static const double indicatorWidth = 3;

  final double expandedWidth;
  final double compactWidth;
  final double itemHeight;
  final double iconSize;
  final double indicatorHeight;

  double get horizontalPadding => this == tablet ? 8 : 12;
  double get iconWidth => compactWidth - 2 * horizontalPadding;
  static const _headerCenter =
      DesktopTokens.headerTop + DesktopTokens.headerHeight / 2;

  double listTop(double rowHeight) =>
      this == desktop ? _headerCenter - rowHeight / 2 : 26.0 - itemGap;

  double rowHeightFor({required double availableHeight, required double rows}) {
    final normal = itemHeight + itemGap * 2;
    if (this != desktop) return normal;
    final fitted = (availableHeight - _headerCenter) / (rows - 0.5);
    return fitted.clamp(42.0 + itemGap * 2, normal);
  }
}

class _RailItem extends StatefulWidget {
  const _RailItem({
    required this.rowHeight,
    required this.destination,
    required this.progress,
    required this.metrics,
    this.itemKey,
    this.expandedWidth,
    this.rotateOnHover = false,
  });

  final double rowHeight;
  final _RailDestination destination;
  final double progress;
  final _RailMetrics metrics;
  final GlobalKey? itemKey;
  final double? expandedWidth;
  final bool rotateOnHover;

  @override
  State<_RailItem> createState() => _RailItemState();
}

class _RailItemState extends State<_RailItem> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final destination = widget.destination;
    final metrics = widget.metrics;
    final desktop = metrics == _RailMetrics.desktop;
    final selected = destination.selected;
    final theme = Theme.of(context);
    final palette = theme.colorScheme;
    final shape = smoothShape(AppRadius.item);
    final selectedColor = desktop
        ? palette.accentOn(palette.surface, dark: .12, light: .09)
        : palette.accentOn(palette.surface);
    final baseColor = selected ? selectedColor : selectedColor.withAlpha(0);
    final fillColor = !desktop
        ? baseColor
        : _pressed
        ? Color.alphaBlend(palette.onSurface.withValues(alpha: .12), baseColor)
        : _hovered
        ? Color.alphaBlend(palette.onSurface.withValues(alpha: .06), baseColor)
        : baseColor;
    final labelColor = selected
        ? palette.primary
        : desktop && !_hovered
        ? Color.lerp(palette.onSurface, palette.onSurfaceVariant, .5)!
        : palette.onSurface;
    final iconColor = selected
        ? palette.primary
        : desktop && _hovered
        ? Color.lerp(palette.onSurfaceVariant, palette.onSurface, .65)!
        : palette.onSurfaceVariant;
    final colorDuration = Motion.of(
      context,
      _pressed
          ? const Duration(milliseconds: 90)
          : const Duration(milliseconds: 170),
    );
    final pressDuration = Motion.of(context, const Duration(milliseconds: 90));
    final iconData = selected
        ? destination.selectedIcon ?? destination.icon
        : destination.icon;
    final hasDistinctIcon =
        destination.selectedIcon != null &&
        destination.selectedIcon != destination.icon;
    Widget iconWidget = TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: iconColor),
      duration: colorDuration,
      curve: Curves.easeOut,
      builder: (context, color, _) {
        final glyph = Icon(
          iconData,
          key: hasDistinctIcon ? ValueKey(selected) : null,
          color: color,
          size: metrics.iconSize,
        );
        if (!hasDistinctIcon) return glyph;
        return AnimatedSwitcher(
          duration: Motion.of(context, const Duration(milliseconds: 180)),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeOut,
          transitionBuilder: (child, animation) => ScaleTransition(
            scale: Tween(begin: 0.86, end: 1.0).animate(animation),
            child: FadeTransition(opacity: animation, child: child),
          ),
          child: glyph,
        );
      },
    );
    if (widget.rotateOnHover && desktop) {
      iconWidget = AnimatedRotation(
        turns: _hovered ? 0.125 : 0.0,
        duration: Motion.of(context, const Duration(milliseconds: 240)),
        curve: Curves.easeOutCubic,
        child: iconWidget,
      );
    }
    iconWidget = AnimatedScale(
      scale: _pressed ? 0.92 : 1.0,
      duration: pressDuration,
      curve: Curves.easeOutCubic,
      child: iconWidget,
    );
    final badge = destination.badge;
    final icon = badge == null
        ? iconWidget
        : _DownloadBadge(downloads: badge, child: iconWidget);
    final leading = desktop
        ? Center(child: icon)
        : Column(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 3,
            children: [
              icon,
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  destination.label,
                  maxLines: 1,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: iconColor,
                    height: 1.25,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          );
    final p = widget.progress.clamp(0.0, 1.0);
    final labelOpacity = const Interval(
      0.22,
      0.92,
      curve: Curves.easeOut,
    ).transform(p);
    final itemExpandedWidth =
        widget.expandedWidth ??
        (metrics.expandedWidth - 2 * metrics.horizontalPadding);
    final labelWidth = math.max(
      0.0,
      itemExpandedWidth - metrics.iconWidth - 12,
    );
    return Container(
      height: widget.rowHeight,
      padding: const EdgeInsets.symmetric(vertical: _RailMetrics.itemGap),
      child: Semantics(
        button: true,
        selected: selected,
        label: destination.label,
        onTap: destination.onTap,
        excludeSemantics: true,
        child: FocusRing(
          key: widget.itemKey,
          radius: AppRadius.item,
          child: AnimatedContainer(
            duration: colorDuration,
            curve: Curves.easeOutCubic,
            decoration: ShapeDecoration(color: fillColor, shape: shape),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                key: ValueKey('nav-${destination.name}'),
                onTap: destination.onTap,
                onHover: desktop
                    ? (value) {
                        if (_hovered != value) setState(() => _hovered = value);
                      }
                    : null,
                onHighlightChanged: (value) {
                  if (_pressed != value) setState(() => _pressed = value);
                },
                customBorder: shape,
                splashFactory: desktop ? NoSplash.splashFactory : null,
                overlayColor: desktop
                    ? const WidgetStatePropertyAll(Colors.transparent)
                    : null,
                child: ClipRect(
                  clipBehavior: p < 1 ? Clip.hardEdge : Clip.none,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Positioned(
                        left: 0,
                        top: 0,
                        bottom: 0,
                        width: metrics.iconWidth,
                        child: TooltipVisibility(
                          visible: desktop && p < 0.5,
                          child: Tooltip(
                            message: destination.label,
                            excludeFromSemantics: true,
                            child: leading,
                          ),
                        ),
                      ),
                      if (labelOpacity > 0)
                        Positioned(
                          left: metrics.iconWidth,
                          top: 0,
                          bottom: 0,
                          width: labelWidth,
                          child: Opacity(
                            opacity: labelOpacity,
                            child: Transform.translate(
                              offset: Offset(-6 * (1 - labelOpacity), 0),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: AnimatedDefaultTextStyle(
                                  duration: colorDuration,
                                  curve: Curves.easeOut,
                                  style: theme.textTheme.labelLarge!.copyWith(
                                    color: labelColor,
                                    fontWeight: selected
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                  ),
                                  child: Text(
                                    destination.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DownloadBadge extends StatelessWidget {
  const _DownloadBadge({required this.downloads, required this.child});
  final DownloadOverview downloads;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: downloads,
    builder: (context, child) {
      final count = downloads.active;
      return Badge(
        isLabelVisible: count > 0,
        label: ToggleIconSwitcher(
          child: Text(
            count > 99 ? '99+' : '$count',
            key: ValueKey(count > 99 ? 100 : count),
          ),
        ),
        child: child,
      );
    },
    child: child,
  );
}

class _TelevisionSearch extends StatelessWidget {
  const _TelevisionSearch({required this.focusNode, required this.onTap});

  final FocusNode focusNode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return FocusRing(
      radius: 999,
      child: InkWell(
        focusNode: focusNode,
        borderRadius: BorderRadius.circular(999),
        focusColor: Colors.transparent,
        onTap: onTap,
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              const Icon(Icons.search_rounded, size: 18),
              Text(
                tr('搜索'),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TelevisionTab extends StatelessWidget {
  const _TelevisionTab({
    required this.tab,
    required this.selected,
    required this.autofocus,
    required this.focusNode,
    required this.onTap,
  });
  final AppTab tab;
  final bool selected;
  final bool autofocus;
  final FocusNode focusNode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      selected: selected,
      child: FocusPill(
        focusNode: focusNode,
        selected: selected,
        textStyle: theme.textTheme.titleMedium?.copyWith(
          fontSize: 16,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        child: InkWell(
          key: ValueKey('nav-${tab.name}'),
          focusNode: focusNode,
          autofocus: autofocus,
          focusColor: Colors.transparent,
          onTap: onTap,
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            alignment: Alignment.center,
            child: Text(tab.label),
          ),
        ),
      ),
    );
  }
}
