part of 'desktop_detail.dart';

class _SeasonDropdownButton extends StatefulWidget {
  const _SeasonDropdownButton({
    required this.seasons,
    required this.currentId,
    required this.store,
    required this.onSelected,
  });

  final List<DramaSeason> seasons;
  final String currentId;
  final LocalStore store;
  final ValueChanged<DramaSeason> onSelected;

  @override
  State<_SeasonDropdownButton> createState() => _SeasonDropdownButtonState();
}

class _SeasonDropdownButtonState extends State<_SeasonDropdownButton> {
  bool _hovered = false;
  bool _open = false;

  String _seasonMeta(DramaSeason season) {
    final watched = widget.store.watched(season.drama.id);
    if (season.drama.id != widget.currentId &&
        watched != null &&
        !watched.finished) {
      return tr('看至第{0}集', [watched.episode]);
    }
    if (season.upcoming) return tr('待上线');
    if (season.drama.episodes > 0) return tr('{0} 集', [season.drama.episodes]);
    return '';
  }

  Future<void> _openMenu() async {
    final navigator = Navigator.of(context);
    final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
    final anchor = context.findRenderObject()! as RenderBox;
    final rect =
        anchor.localToGlobal(Offset.zero, ancestor: overlay) & anchor.size;
    setState(() => _open = true);
    final picked = await navigator.push<DramaSeason>(
      _SeasonMenuRoute(
        anchor: rect,
        seasons: widget.seasons,
        currentId: widget.currentId,
        metaOf: _seasonMeta,
        barrierLabel: MaterialLocalizations.of(
          context,
        ).modalBarrierDismissLabel,
        openDuration: Motion.of(context, const Duration(milliseconds: 190)),
        closeDuration: Motion.of(context, const Duration(milliseconds: 140)),
      ),
    );
    if (!mounted) return;
    setState(() => _open = false);
    if (picked != null && picked.drama.id != widget.currentId) {
      widget.onSelected(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final current = widget.seasons
        .where((s) => s.drama.id == widget.currentId)
        .firstOrNull;
    final label = current?.label ?? widget.seasons.first.label;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        onTap: () => unawaited(_openMenu()),
        child: AnimatedContainer(
          duration: Motion.of(context, const Duration(milliseconds: 140)),
          curve: Curves.easeOutCubic,
          height: 26,
          padding: const EdgeInsets.fromLTRB(9, 0, 6, 0),
          decoration: ShapeDecoration(
            color: _controlSurface(colors, hovered: _open || _hovered),
            shape: smoothShape(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 3,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: dark
                      ? colors.onSurface.withValues(
                          alpha: _open || _hovered ? 1 : .88,
                        )
                      : colors.onSurface,
                ),
              ),
              AnimatedRotation(
                turns: _open ? 0.5 : 0,
                duration: Motion.of(context, Motion.short),
                curve: Motion.standard,
                child: Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 15,
                  color: dark
                      ? colors.onSurface.withValues(alpha: .72)
                      : colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SeasonMenuRoute extends PopupRoute<DramaSeason> {
  _SeasonMenuRoute({
    required this.anchor,
    required this.seasons,
    required this.currentId,
    required this.metaOf,
    required this.barrierLabel,
    required this.openDuration,
    required this.closeDuration,
  });

  final Rect anchor;
  final List<DramaSeason> seasons;
  final String currentId;
  final String Function(DramaSeason) metaOf;
  final Duration openDuration;
  final Duration closeDuration;

  double _lastT = 0;
  double _lastOpacity = 0;
  double? _closeStartRaw;
  double _closeStartT = 1;
  double _closeStartOpacity = 1;

  @override
  final String barrierLabel;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  Duration get transitionDuration => openDuration;

  @override
  Duration get reverseTransitionDuration => closeDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final menu = Material(
      color: _menuSurface(colors),
      elevation: AppElevation.menu,
      shadowColor: Colors.black.withValues(alpha: dark ? .52 : .18),
      shape: smoothShape(
        AppRadius.item,
        side: BorderSide(color: _strongHairlineColor(colors)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 320),
        child: ListView.builder(
          shrinkWrap: true,
          padding: const EdgeInsets.all(5),
          itemCount: seasons.length,
          itemBuilder: (context, index) {
            final season = seasons[index];
            return _SeasonMenuOption(
              season: season,
              selected: season.drama.id == currentId,
              meta: metaOf(season),
              onTap: () => Navigator.pop(context, season),
            );
          },
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final delegate = _LeftAnchoredLayout(anchor, width: 224);
        final above = delegate._placeAbove(constraints.maxHeight);
        final animated =
            openDuration == Duration.zero && closeDuration == Duration.zero
            ? menu
            : AnimatedBuilder(
                animation: animation,
                child: menu,
                builder: (context, content) {
                  final raw = animation.value;
                  final closing =
                      animation.status == AnimationStatus.reverse ||
                      animation.status == AnimationStatus.dismissed;
                  if (!closing && raw >= 1.0) {
                    _lastT = 1;
                    _lastOpacity = 1;
                    _closeStartRaw = null;
                    return content!;
                  }
                  final double t;
                  final double opacity;
                  if (!closing) {
                    _closeStartRaw = null;
                    t = Curves.easeOutCubic.transform(raw);
                    opacity = Curves.easeOut.transform(
                      (raw / 0.70).clamp(0.0, 1.0),
                    );
                    _lastT = t;
                    _lastOpacity = opacity;
                  } else {
                    if (_closeStartRaw == null) {
                      _closeStartRaw = raw;
                      _closeStartT = raw >= 1.0 ? 1.0 : _lastT;
                      _closeStartOpacity = raw >= 1.0 ? 1.0 : _lastOpacity;
                    }
                    final p = _closeStartRaw! > 0
                        ? (raw / _closeStartRaw!).clamp(0.0, 1.0)
                        : 0.0;
                    t = _closeStartT * Curves.easeInCubic.transform(p);
                    opacity =
                        _closeStartOpacity * Curves.easeInQuad.transform(p);
                  }
                  final dy =
                      (above ? 1.0 : -1.0) * (closing ? 5.0 : 6.0) * (1 - t);
                  final scaleY = closing ? 0.94 + 0.06 * t : 0.92 + 0.08 * t;
                  final scaleX = closing ? 0.98 + 0.02 * t : 0.97 + 0.03 * t;
                  return ExcludeFocus(
                    excluding: closing,
                    child: IgnorePointer(
                      ignoring: closing,
                      child: Opacity(
                        opacity: opacity.clamp(0.0, 1.0),
                        child: Transform.translate(
                          offset: Offset(0, dy),
                          child: Transform.scale(
                            scaleX: scaleX,
                            scaleY: scaleY,
                            alignment: above
                                ? Alignment.bottomLeft
                                : Alignment.topLeft,
                            child: content,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              );
        return CustomSingleChildLayout(delegate: delegate, child: animated);
      },
    );
  }
}

class _SeasonMenuOption extends StatefulWidget {
  const _SeasonMenuOption({
    required this.season,
    required this.selected,
    required this.meta,
    required this.onTap,
  });

  final DramaSeason season;
  final bool selected;
  final String meta;
  final VoidCallback onTap;

  @override
  State<_SeasonMenuOption> createState() => _SeasonMenuOptionState();
}

class _SeasonMenuOptionState extends State<_SeasonMenuOption> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final selected = widget.selected;
    final bg = selected
        ? colors.primary.withValues(alpha: dark ? .18 : .11)
        : _hovered
        ? colors.onSurface.withValues(alpha: dark ? .08 : .05)
        : Colors.transparent;
    final fg = selected
        ? _accentForeground(colors)
        : (dark
              ? colors.onSurface.withValues(alpha: _hovered ? 1 : .86)
              : colors.onSurface);
    Widget row = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: Motion.of(context, const Duration(milliseconds: 120)),
          curve: Curves.easeOutCubic,
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: ShapeDecoration(
            color: bg,
            shape: smoothShape(DesktopTokens.controlRadius),
          ),
          child: Row(
            spacing: 12,
            children: [
              SizedBox(
                width: 14,
                child: selected
                    ? Icon(Icons.check_rounded, size: 14, color: colors.primary)
                    : null,
              ),
              Expanded(
                child: Text(
                  widget.season.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: fg,
                  ),
                ),
              ),
              if (widget.meta.isNotEmpty)
                Text(
                  widget.meta,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: selected
                        ? colors.primary.withValues(alpha: .82)
                        : colors.onSurfaceVariant.withValues(alpha: .8),
                    fontFeatures: _tabularFigures,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (widget.season.onlineLabel case final online?) {
      row = Tooltip(message: online, child: row);
    }
    return row;
  }
}

class _LeftAnchoredLayout extends SingleChildLayoutDelegate {
  const _LeftAnchoredLayout(this.anchor, {required this.width});

  final Rect anchor;
  final double width;
  static const _margin = 16.0;
  static const _gap = 6.0;

  bool _placeAbove(double maxHeight) {
    final below = maxHeight - anchor.bottom - _gap - _margin;
    final above = anchor.top - _gap - _margin;
    return below < 180 && above > below;
  }

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final maxWidth = math.min(width, constraints.maxWidth - _margin * 2);
    final above = _placeAbove(constraints.maxHeight);
    final available = above
        ? anchor.top - _gap - _margin
        : constraints.maxHeight - anchor.bottom - _gap - _margin;
    return BoxConstraints(
      minWidth: maxWidth,
      maxWidth: maxWidth,
      maxHeight: math.max(0, available),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final x = anchor.left.clamp(
      _margin,
      math.max(_margin, size.width - childSize.width - _margin),
    );
    final y = _placeAbove(size.height)
        ? math.max(_margin, anchor.top - _gap - childSize.height)
        : anchor.bottom + _gap;
    return Offset(x.toDouble(), y.toDouble());
  }

  @override
  bool shouldRelayout(_LeftAnchoredLayout oldDelegate) =>
      anchor != oldDelegate.anchor || width != oldDelegate.width;
}
