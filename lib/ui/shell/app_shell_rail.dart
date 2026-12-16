part of 'app_shell.dart';

class _SideBar extends StatelessWidget {
  const _SideBar({
    required this.tabs,
    required this.badged,
    required this.selected,
    required this.onSelect,
    required this.expanded,
    required this.progress,
    this.onToggle,
  });

  final double progress;

  final List<AppTab> tabs;
  final Widget Function(AppTab tab, Widget icon) badged;
  final AppTab selected;
  final ValueChanged<AppTab> onSelect;
  final bool expanded;

  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: ColoredBox(
        key: const ValueKey('side-bar'),
        color: Theme.of(context).colorScheme.surface,
        child: SafeArea(
          right: false,
          child: FocusTraversalGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (onToggle != null)
                  _RailHeader(expanded: expanded, onToggle: onToggle!)
                else
                  const SizedBox(height: 12),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Stack(
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final d in tabs)
                              _RailItem(
                                destination: d,
                                progress: progress,
                                badged: badged,
                                selected: d == selected,
                                onTap: () => onSelect(d),
                              ),
                          ],
                        ),
                        _RailIndicator(
                          index: tabs.indexOf(selected),
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RailHeader extends StatelessWidget {
  const _RailHeader({required this.expanded, required this.onToggle});

  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: SizedBox(
          width: _RailMetrics.compactWidth,
          child: Center(
            child: FocusRing(
              radius: AppRadius.control,
              child: IconButton(
                key: const ValueKey('nav-rail-toggle'),
                tooltip: expanded ? tr('收起侧栏') : tr('展开侧栏'),
                onPressed: onToggle,
                icon: const Icon(Icons.menu),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

abstract final class _RailMetrics {
  static const double compactWidth = 80;
  static const double labelWidth = 232 - compactWidth;
  static const double iconWidth = compactWidth - 2 * horizontalPadding;
  static const double itemHeight = 52;
  static const double itemGap = 3;
  static const double horizontalPadding = 12;
  static const double indicatorHeight = 20;
  static const double indicatorWidth = 3;

  static const double extent = itemHeight + itemGap * 2;

  static (double, double) indicatorSpan(int index) {
    final center = index * extent + itemGap + itemHeight / 2;
    return (center - indicatorHeight / 2, center + indicatorHeight / 2);
  }
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.destination,
    required this.progress,
    required this.badged,
    required this.selected,
    required this.onTap,
  });

  final AppTab destination;
  final double progress;
  final Widget Function(AppTab tab, Widget icon) badged;
  final bool selected;
  final VoidCallback onTap;

  static const _fade = Duration(milliseconds: 220);

  @override
  Widget build(BuildContext context) {
    final palette = Theme.of(context).colorScheme;
    final color = selected ? palette.primary : palette.onSurfaceVariant;
    final shape = smoothShape(AppRadius.item);
    final selectedColor = palette.accentOn(palette.surface);
    final duration = Motion.of(context, _fade);
    final labelOpacity = const Interval(
      .18,
      .90,
      curve: Curves.easeOut,
    ).transform(progress);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: _RailMetrics.horizontalPadding,
        vertical: _RailMetrics.itemGap,
      ),
      child: Semantics(
        button: true,
        selected: selected,
        label: destination.label,
        onTap: onTap,
        excludeSemantics: true,
        child: FocusRing(
          radius: AppRadius.item,
          child: AnimatedContainer(
            duration: duration,
            curve: Curves.easeOut,
            height: _RailMetrics.itemHeight,
            decoration: ShapeDecoration(
              color: selected ? selectedColor : selectedColor.withAlpha(0),
              shape: shape,
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                key: ValueKey('nav-${destination.name}'),
                onTap: onTap,
                customBorder: shape,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      width: _RailMetrics.iconWidth,
                      child: TooltipVisibility(
                        visible: progress == 0,
                        child: Tooltip(
                          message: destination.label,
                          excludeFromSemantics: true,
                          child: Center(
                            child: TweenAnimationBuilder<Color?>(
                              tween: ColorTween(end: color),
                              duration: duration,
                              builder: (context, c, _) => badged(
                                destination,
                                Icon(
                                  selected
                                      ? destination.selectedIcon
                                      : destination.icon,
                                  color: c,
                                  size: 24,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: _RailMetrics.iconWidth,
                      top: 0,
                      bottom: 0,
                      width: _RailMetrics.labelWidth - 12,
                      child: Offstage(
                        offstage: labelOpacity == 0,
                        child: Opacity(
                          opacity: labelOpacity,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: AnimatedDefaultTextStyle(
                              duration: duration,
                              style: Theme.of(context).textTheme.labelLarge!
                                  .copyWith(
                                    color: selected
                                        ? palette.primary
                                        : palette.onSurface,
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
    );
  }
}

class _RailIndicator extends StatefulWidget {
  const _RailIndicator({required this.index, required this.color});

  final int index;
  final Color color;

  @override
  State<_RailIndicator> createState() => _RailIndicatorState();
}

class _RailIndicatorState extends State<_RailIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: PageMotion.railIndicatorDuration,
    value: 1,
  );

  late (double, double) _from = _RailMetrics.indicatorSpan(widget.index);
  late (double, double) _to = _from;

  static const _lead = Interval(0, 0.62);
  static const _trail = Interval(0.32, 1);

  (double, double) get _span {
    final t = _controller.value;
    double lerp(double a, double b, Interval interval) =>
        a +
        (b - a) *
            PageMotion.railIndicatorCurve.transform(interval.transform(t));
    final down = _to.$1 > _from.$1;
    return (
      lerp(_from.$1, _to.$1, down ? _trail : _lead),
      lerp(_from.$2, _to.$2, down ? _lead : _trail),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (PageAnimationScope.of(context) == PageAnimation.none) {
      _controller.value = 1;
    }
  }

  @override
  void didUpdateWidget(_RailIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index == widget.index) return;
    final target = _RailMetrics.indicatorSpan(widget.index);
    if (PageAnimationScope.of(context) == PageAnimation.none) {
      _from = _to = target;
      _controller.value = 1;
      return;
    }
    _from = _span;
    _to = target;
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final (top, bottom) = _span;
        return Positioned(
          left: _RailMetrics.horizontalPadding,
          top: top,
          width: _RailMetrics.indicatorWidth,
          height: bottom - top,
          child: IgnorePointer(
            child: DecoratedBox(
              key: const ValueKey('nav-rail-indicator'),
              decoration: ShapeDecoration(
                color: widget.color,
                shape: smoothShape(2),
              ),
            ),
          ),
        );
      },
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
