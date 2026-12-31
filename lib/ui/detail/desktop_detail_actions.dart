part of 'desktop_detail.dart';

class _DesktopFollowButton extends StatelessWidget {
  const _DesktopFollowButton({required this.store, required this.drama});

  final LocalStore store;
  final Drama drama;

  void _toggle(BuildContext context) {
    unawaited(
      store.toggleFavorite(drama).catchError((Object failure) {
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('$failure')));
        }
      }),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final colors = Theme.of(context).colorScheme;
      final dark = colors.brightness == Brightness.dark;
      final followed = store.isFavorite(drama.id);
      final background = followed
          ? colors.primary.withValues(alpha: dark ? .18 : .11)
          : _controlSurface(colors);
      final foreground = followed
          ? _accentForeground(colors)
          : (dark ? colors.onSurface.withValues(alpha: .88) : colors.onSurface);
      return FilledButton(
        key: const ValueKey('follow-toggle'),
        onPressed: () => _toggle(context),
        style: _actionButtonStyle(
          background: background,
          foreground: foreground,
          padding: const EdgeInsets.symmetric(horizontal: 11),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 5,
          children: [
            ToggleIconSwitcher(
              child: Icon(
                followed ? Icons.check_rounded : Icons.add_rounded,
                key: ValueKey(followed),
                size: 16,
              ),
            ),
            Stack(
              alignment: Alignment.center,
              children: [
                Visibility(
                  visible: false,
                  maintainSize: true,
                  maintainAnimation: true,
                  maintainState: true,
                  child: Text(
                    tr('已追剧'),
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  followed ? tr('已追剧') : tr('追剧'),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: followed ? FontWeight.w600 : FontWeight.w500,
                    color: foreground,
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
}

class _DesktopTagChip extends StatefulWidget {
  const _DesktopTagChip({required this.tag, this.onTap});

  final String tag;
  final VoidCallback? onTap;

  @override
  State<_DesktopTagChip> createState() => _DesktopTagChipState();
}

class _DesktopTagChipState extends State<_DesktopTagChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final interactive = widget.onTap != null;
    final bg = colors.onSurface.withValues(
      alpha: _hovered && interactive ? (dark ? .12 : .09) : (dark ? .062 : .05),
    );
    final style = TextStyle(
      fontSize: 11.5,
      height: 1.2,
      color: _hovered && interactive
          ? colors.onSurface
          : colors.onSurfaceVariant,
    );
    final label = TranslatedText(
      widget.tag,
      builder: (translation) =>
          Text('${widget.tag} · $translation', style: style),
      placeholder: Text(widget.tag, style: style),
    );
    final content = AnimatedContainer(
      duration: Motion.of(context, const Duration(milliseconds: 140)),
      curve: Curves.easeOutCubic,
      decoration: ShapeDecoration(color: bg, shape: smoothShape(AppRadius.tag)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        child: label,
      ),
    );
    if (!interactive) return content;
    return Tooltip(
      message: tr('搜索标签「{0}」', [widget.tag]),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) {
          if (!_hovered) setState(() => _hovered = true);
        },
        onExit: (_) {
          if (_hovered) setState(() => _hovered = false);
        },
        child: GestureDetector(onTap: widget.onTap, child: content),
      ),
    );
  }
}

class _TinyInlineButton extends StatefulWidget {
  const _TinyInlineButton({
    required this.label,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  State<_TinyInlineButton> createState() => _TinyInlineButtonState();
}

class _TinyInlineButtonState extends State<_TinyInlineButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    onEnter: (_) {
      if (!_hovered) setState(() => _hovered = true);
    },
    onExit: (_) {
      if (_hovered) setState(() => _hovered = false);
    },
    child: GestureDetector(
      onTap: widget.onTap,
      child: AnimatedContainer(
        duration: Motion.of(context, const Duration(milliseconds: 140)),
        curve: Curves.easeOutCubic,
        decoration: ShapeDecoration(
          color: _hovered
              ? widget.color.withValues(alpha: .10)
              : Colors.transparent,
          shape: smoothShape(AppRadius.tag),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 2,
            children: [
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: widget.color,
                ),
              ),
              Icon(widget.icon, size: 15, color: widget.color),
            ],
          ),
        ),
      ),
    ),
  );
}

class _StepIconButton extends StatefulWidget {
  const _StepIconButton({
    required this.touch,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final bool touch;
  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  State<_StepIconButton> createState() => _StepIconButtonState();
}

class _StepIconButtonState extends State<_StepIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final enabled = widget.onPressed != null;
    final bg = _controlSurface(colors, hovered: enabled && _hovered);
    if (widget.touch) {
      return Opacity(
        opacity: enabled ? 1 : .30,
        child: IconButton(
          tooltip: widget.tooltip,
          onPressed: widget.onPressed,
          style: IconButton.styleFrom(
            visualDensity: VisualDensity.standard,
            tapTargetSize: MaterialTapTargetSize.padded,
            minimumSize: Size.zero,
            fixedSize: const Size.square(26),
            padding: EdgeInsets.zero,
            shape: smoothShape(8),
            backgroundColor: bg,
            disabledBackgroundColor: bg,
            foregroundColor: colors.onSurface,
            disabledForegroundColor: colors.onSurfaceVariant,
          ),
          icon: Icon(widget.icon, size: 16),
        ),
      );
    }
    return Tooltip(
      message: widget.tooltip,
      child: Opacity(
        opacity: enabled ? 1 : 0.30,
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          onEnter: (_) {
            if (!_hovered) setState(() => _hovered = true);
          },
          onExit: (_) {
            if (_hovered) setState(() => _hovered = false);
          },
          child: GestureDetector(
            onTap: widget.onPressed,
            child: AnimatedContainer(
              duration: Motion.of(context, const Duration(milliseconds: 140)),
              curve: Curves.easeOutCubic,
              width: 26,
              height: 26,
              decoration: ShapeDecoration(color: bg, shape: smoothShape(8)),
              child: Icon(
                widget.icon,
                size: 16,
                color: enabled
                    ? (dark
                          ? colors.onSurface.withValues(
                              alpha: _hovered ? 1 : .82,
                            )
                          : colors.onSurface)
                    : colors.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LocateButton extends StatefulWidget {
  const _LocateButton({required this.onTap, this.iconOnly = false});

  final VoidCallback onTap;
  final bool iconOnly;

  @override
  State<_LocateButton> createState() => _LocateButtonState();
}

class _LocateButtonState extends State<_LocateButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final fg = dark
        ? colors.onSurface.withValues(alpha: _hovered ? 1 : .86)
        : colors.onSurface;
    final button = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: Motion.of(context, const Duration(milliseconds: 140)),
          curve: Curves.easeOutCubic,
          width: widget.iconOnly ? 30 : null,
          height: 30,
          padding: widget.iconOnly
              ? EdgeInsets.zero
              : const EdgeInsets.symmetric(horizontal: 10),
          alignment: widget.iconOnly ? Alignment.center : null,
          decoration: ShapeDecoration(
            color: _controlSurface(colors, hovered: _hovered),
            shape: smoothShape(DesktopTokens.controlRadius),
          ),
          child: widget.iconOnly
              ? Icon(Icons.my_location_rounded, size: 14, color: fg)
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 5,
                  children: [
                    Icon(Icons.my_location_rounded, size: 13.5, color: fg),
                    Text(
                      tr('定位当前'),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: fg,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
    return widget.iconOnly
        ? Tooltip(message: tr('定位当前'), child: button)
        : button;
  }
}

class _DesktopNavBar extends StatelessWidget {
  const _DesktopNavBar({this.trailing});

  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: DesktopTokens.headerHeight,
      child: Row(
        children: [
          DesktopToolbarButton(
            onPressed: () => Navigator.maybePop(context),
            color: colors.onSurface.withValues(
              alpha: colors.brightness == Brightness.dark ? .82 : .78,
            ),
            horizontalPadding: 8,
            child: Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  const Icon(Icons.chevron_left_rounded, size: 20),
                  Text(
                    tr('返回'),
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const Spacer(),
          ?trailing,
        ],
      ),
    );
  }
}
