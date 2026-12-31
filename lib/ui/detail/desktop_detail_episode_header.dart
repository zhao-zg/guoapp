part of 'desktop_detail.dart';

class EpisodeSelectionHeader extends StatelessWidget {
  const EpisodeSelectionHeader({
    super.key,
    required this.details,
    required this.start,
    required this.windowSize,
    required this.onStep,
    this.onLocate,
    this.headingStyle,
    this.touch = false,
  });

  final DramaDetails details;
  final int start;
  final int windowSize;
  final ValueChanged<int> onStep;
  final ValueChanged<int>? onLocate;
  final TextStyle? headingStyle;
  final bool touch;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => _header(context, constraints.maxWidth),
  );

  Widget _header(BuildContext context, double availableWidth) {
    final episodes = details.episodes;
    final colors = Theme.of(context).colorScheme;
    final showPager = episodes.length > windowSize;
    final end = math.min(start + windowSize, episodes.length);
    final current = onLocate == null ? null : details.currentIndex;
    final titleStyle =
        headingStyle ??
        Theme.of(context).textTheme.titleLarge ??
        const TextStyle(fontSize: 18, fontWeight: FontWeight.w600);
    final rangeLabel = showPager
        ? '${episodes[start].number}–${episodes[end - 1].number}'
        : '';

    final titleW = _measureTextWidth(context, tr('选集'), titleStyle);
    final summary = episodes.isNotEmpty
        ? _episodeSummary(details.drama, episodes.length)
        : '';
    final metaW = summary.isNotEmpty
        ? 10 +
              _measureTextWidth(
                context,
                summary,
                const TextStyle(fontSize: 12.5, fontFeatures: _tabularFigures),
              )
        : details.loading
        ? 10 +
              14 +
              6 +
              _measureTextWidth(
                context,
                tr('正在加载'),
                const TextStyle(fontSize: 12.5),
              )
        : 0.0;
    final leftW = titleW + metaW + 4;

    final rangeW = showPager
        ? math.max(
            56.0,
            _measureTextWidth(
                  context,
                  rangeLabel,
                  const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    fontFeatures: _tabularFigures,
                  ),
                ) +
                4,
          )
        : 0.0;
    final stepSize = touch ? 48.0 : 26.0;
    final stepGap = touch ? 0.0 : 8.0;
    final pagerW = showPager ? 2 * (stepSize + stepGap) + rangeW + 4 : 0.0;

    final locateFullW = current != null
        ? 10 +
              13.5 +
              5 +
              _measureTextWidth(
                context,
                tr('定位当前'),
                const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
              ) +
              10 +
              4
        : 0.0;
    final locateIconW = current != null ? 30.0 : 0.0;
    final centeredFit =
        availableWidth >= math.max(leftW, locateFullW) * 2 + pagerW + 24;
    final inlineFullFit = availableWidth >= leftW + pagerW + locateFullW + 20;
    final inlineCompactFit =
        !inlineFullFit &&
        current != null &&
        availableWidth >= leftW + pagerW + locateIconW + 20;

    final titleGroup = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 10,
      children: [
        Semantics(header: true, child: Text(tr('选集'), style: titleStyle)),
        if (summary.isNotEmpty)
          Flexible(
            child: Text(
              summary,
              style: TextStyle(
                fontSize: 12.5,
                color: colors.onSurfaceVariant,
                fontFeatures: _tabularFigures,
              ),
            ),
          )
        else if (details.loading)
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              const SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              Text(
                tr('正在加载'),
                style: TextStyle(
                  fontSize: 12.5,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
      ],
    );

    final centerPager = showPager
        ? Row(
            mainAxisSize: MainAxisSize.min,
            spacing: stepGap,
            children: [
              _StepIconButton(
                touch: touch,
                tooltip: tr('上一组'),
                icon: Icons.chevron_left_rounded,
                onPressed: start > 0 ? () => onStep(start - windowSize) : null,
              ),
              Flexible(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 56),
                  child: Text(
                    rangeLabel,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: colors.brightness == Brightness.dark
                          ? colors.onSurface.withValues(alpha: .86)
                          : colors.onSurfaceVariant,
                      fontFeatures: _tabularFigures,
                    ),
                  ),
                ),
              ),
              _StepIconButton(
                touch: touch,
                tooltip: tr('下一组'),
                icon: Icons.chevron_right_rounded,
                onPressed: end < episodes.length
                    ? () => onStep(start + windowSize)
                    : null,
              ),
            ],
          )
        : null;

    if (touch) {
      if (centerPager == null) return titleGroup;
      if (availableWidth < leftW + 10 + pagerW) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            titleGroup,
            Align(alignment: Alignment.centerRight, child: centerPager),
          ],
        );
      }
      return Row(
        spacing: 10,
        children: [
          Expanded(child: titleGroup),
          centerPager,
        ],
      );
    }

    final locate = current == null
        ? null
        : _LocateButton(
            iconOnly: inlineCompactFit,
            onTap: () => onLocate!(current),
          );

    if (centeredFit) {
      return Row(
        spacing: 12,
        children: [
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: titleGroup,
            ),
          ),
          ?centerPager,
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: locate,
            ),
          ),
        ],
      );
    }

    if (inlineFullFit || inlineCompactFit) {
      return Row(
        children: [
          titleGroup,
          const Spacer(),
          if (centerPager != null) ...[centerPager, const Spacer()],
          ?locate,
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [titleGroup, ?locate],
        ),
        if (centerPager != null) Center(child: centerPager),
      ],
    );
  }
}

class _EpisodeLoadingGrid extends StatefulWidget {
  const _EpisodeLoadingGrid({required this.columns});

  final int columns;

  @override
  State<_EpisodeLoadingGrid> createState() => _EpisodeLoadingGridState();
}

class _EpisodeLoadingGridState extends State<_EpisodeLoadingGrid>
    with SingleTickerProviderStateMixin {
  AnimationController? _pulse;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.reduced(context)) {
      _pulse?.stop();
      return;
    }
    final pulse = _pulse ??= AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    if (!pulse.isAnimating) pulse.repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulse?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final baseAlpha = dark ? .05 : .06;
    const rows = 3;
    Widget buildGrid(double alpha) => ExcludeSemantics(
      child: Column(
        spacing: _episodeGridGap,
        children: [
          for (var r = 0; r < rows; r++)
            SizedBox(
              height: 44,
              child: Row(
                spacing: _episodeGridGap,
                children: [
                  for (var c = 0; c < widget.columns; c++)
                    Expanded(
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          color: colors.onSurface.withValues(alpha: alpha),
                          shape: smoothShape(AppRadius.control),
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
    final pulse = _pulse;
    if (pulse == null || !pulse.isAnimating) return buildGrid(baseAlpha);
    return AnimatedBuilder(
      animation: pulse,
      builder: (context, _) {
        final t = Curves.easeInOut.transform(pulse.value);
        return buildGrid(baseAlpha + (dark ? .035 : .04) * t);
      },
    );
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({
    required this.color,
    required this.label,
    required this.style,
    this.borderColor,
    this.circle = false,
  });

  final Color color;
  final String label;
  final TextStyle style;
  final Color? borderColor;
  final bool circle;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 6,
    children: [
      Container(
        width: 8,
        height: 8,
        decoration: ShapeDecoration(
          color: color,
          shape: circle
              ? const CircleBorder()
              : smoothShape(
                  2.5,
                  side: borderColor == null
                      ? BorderSide.none
                      : BorderSide(color: borderColor!),
                ),
        ),
      ),
      Text(label, style: style),
    ],
  );
}
