part of 'desktop_detail.dart';

class _DesktopEpisodeCell extends StatefulWidget {
  const _DesktopEpisodeCell({
    super.key,
    required this.episode,
    required this.named,
    required this.current,
    required this.watched,
    required this.flashNonce,
    required this.onPressed,
  });

  final Episode episode;
  final bool named;
  final bool current;
  final bool watched;
  final int flashNonce;
  final VoidCallback onPressed;

  @override
  State<_DesktopEpisodeCell> createState() => _DesktopEpisodeCellState();
}

class _DesktopEpisodeCellState extends State<_DesktopEpisodeCell> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final current = widget.current;
    final watched = widget.watched;
    final named = widget.named;
    final episode = widget.episode;

    final tintedLight = _tintedLightSurface(colors);
    final Color bg;
    final Color fg;

    if (current) {
      bg = _hovered
          ? Color.alphaBlend(
              colors.onPrimary.withValues(alpha: .08),
              colors.primary,
            )
          : colors.primary;
      fg = colors.onPrimary;
    } else if (watched) {
      bg = colors.onSurface.withValues(
        alpha: _hovered ? .085 : (dark ? .028 : (tintedLight ? .045 : .026)),
      );
      fg = _hovered
          ? colors.onSurface
          : colors.onSurfaceVariant.withValues(alpha: dark ? .74 : .86);
    } else {
      bg = tintedLight
          ? (_hovered
                ? Color.alphaBlend(
                    colors.onSurface.withValues(alpha: .045),
                    Colors.white,
                  )
                : Colors.white)
          : colors.onSurface.withValues(
              alpha: _hovered ? (dark ? .15 : .11) : (dark ? .085 : .06),
            );
      fg = dark
          ? (_hovered ? Colors.white : const Color(0xFFF2F3F5))
          : colors.onSurface;
    }

    final textStyle = TextStyle(
      fontSize: 13.5,
      fontWeight: current ? FontWeight.w600 : FontWeight.w500,
      color: fg,
      fontFeatures: _tabularFigures,
    );

    final semanticsLabel = [
      named ? episode.label : tr('第 {0} 集', [episode.number]),
      if (current) tr('当前'),
      if (episode.vip) 'VIP',
    ].join(tr('，'));

    final content = Stack(
      fit: StackFit.expand,
      children: [
        if (named)
          Padding(
            padding: EdgeInsets.fromLTRB(12, 0, episode.vip ? 32 : 12, 0),
            child: Row(
              spacing: 5,
              children: [
                if (current)
                  Icon(Icons.play_arrow_rounded, size: 14, color: fg),
                Expanded(
                  child: Text(
                    episode.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textStyle,
                  ),
                ),
              ],
            ),
          )
        else
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 3,
                children: [
                  if (current)
                    Icon(Icons.play_arrow_rounded, size: 13, color: fg),
                  Flexible(
                    child: Text(
                      '${episode.number}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textStyle,
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (episode.vip)
          Positioned(
            right: 4,
            top: 2,
            child: Text(
              'VIP',
              style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w800,
                height: 1.1,
                color: current
                    ? fg
                    : dark
                    ? vipGold
                    : const Color(0xFF8A6200),
              ),
            ),
          ),
      ],
    );

    Widget box = AnimatedContainer(
      duration: Motion.of(context, const Duration(milliseconds: 140)),
      curve: Curves.easeOutCubic,
      decoration: ShapeDecoration(
        color: bg,
        shape: smoothShape(AppRadius.control),
      ),
      child: content,
    );

    if (widget.flashNonce > 0) {
      final duration = Motion.of(context, const Duration(milliseconds: 720));
      final highlight = current ? colors.onPrimary : colors.primary;
      Widget flash(double value, Widget? child) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: ShapeDecoration(
          color: highlight.withValues(alpha: .22 * value),
          shape: smoothShape(AppRadius.control),
        ),
        child: child,
      );
      box = duration > Duration.zero
          ? TweenAnimationBuilder<double>(
              key: ValueKey(widget.flashNonce),
              tween: Tween(begin: 1, end: 0),
              duration: duration,
              curve: Curves.easeOutCubic,
              builder: (context, value, child) => flash(value, child),
              child: box,
            )
          : flash(1, box);
    }

    Widget cell = Semantics(
      button: true,
      selected: current,
      label: semanticsLabel,
      excludeSemantics: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) {
          if (!_hovered) setState(() => _hovered = true);
        },
        onExit: (_) {
          if (_hovered) setState(() => _hovered = false);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: box,
        ),
      ),
    );

    if (named) {
      cell = Tooltip(message: episode.label, child: cell);
    }
    return cell;
  }
}
