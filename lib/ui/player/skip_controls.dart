part of 'skip_settings.dart';

class _SkipCard extends StatelessWidget {
  const _SkipCard({
    required this.icon,
    required this.accent,
    required this.title,
    required this.seconds,
    required this.detail,
    required this.warning,
    required this.captureLabel,
    required this.canCapture,
    required this.cardColor,
    required this.onStep,
    required this.onCapture,
    required this.onClear,
  });

  final IconData icon;
  final Color accent;
  final String title;
  final int seconds;
  final String? detail;
  final bool warning;
  final String captureLabel;
  final bool canCapture;
  final Color cardColor;
  final ValueChanged<int> onStep;
  final VoidCallback onCapture;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final active = seconds > 0;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(12),
        border: active
            ? Border.all(color: accent.withValues(alpha: .36))
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: Row(
                  spacing: 6,
                  children: [
                    Icon(
                      icon,
                      size: 17,
                      color: active ? accent : colors.onSurfaceVariant,
                    ),
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: active
                            ? accent.withValues(alpha: .18)
                            : colors.onSurface.withValues(alpha: .08),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        active ? formatSkipClock(seconds) : tr('关闭'),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: active
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: active ? accent : colors.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              _CapturePill(
                label: captureLabel,
                accent: accent,
                onPressed: canCapture ? onCapture : null,
              ),
            ],
          ),
          if (detail case final detail?)
            Text(
              detail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                color: warning ? colors.error : colors.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          Row(
            spacing: 6,
            children: [
              Expanded(
                child: Container(
                  height: 30,
                  decoration: BoxDecoration(
                    color: colors.onSurface.withValues(alpha: .07),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Row(
                    children: [
                      _RepeatStepButton(
                        label: '-15s',
                        enabled: seconds > 0,
                        onStep: () => onStep(-15),
                      ),
                      _StepDivider(),
                      _RepeatStepButton(
                        label: '-5s',
                        enabled: seconds > 0,
                        onStep: () => onStep(-5),
                      ),
                      _StepDivider(),
                      _RepeatStepButton(
                        label: '+5s',
                        enabled: seconds < dramaSkipMaxSeconds,
                        onStep: () => onStep(5),
                      ),
                      _StepDivider(),
                      _RepeatStepButton(
                        label: '+15s',
                        enabled: seconds < dramaSkipMaxSeconds,
                        onStep: () => onStep(15),
                      ),
                    ],
                  ),
                ),
              ),
              if (active)
                Tooltip(
                  message: tr('清除'),
                  child: Material(
                    color: colors.onSurface.withValues(alpha: .08),
                    borderRadius: BorderRadius.circular(8),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: onClear,
                      child: const SizedBox(
                        width: 30,
                        height: 30,
                        child: Icon(Icons.close_rounded, size: 16),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CapturePill extends StatelessWidget {
  const _CapturePill({
    required this.label,
    required this.accent,
    required this.onPressed,
  });

  final String label;
  final Color accent;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final enabled = onPressed != null;
    return Material(
      color: enabled
          ? accent.withValues(alpha: .2)
          : colors.onSurface.withValues(alpha: .06),
      borderRadius: BorderRadius.circular(999),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              Icon(
                Icons.my_location_rounded,
                size: 13,
                color: enabled
                    ? accent
                    : colors.onSurfaceVariant.withValues(alpha: .5),
              ),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: enabled
                      ? accent
                      : colors.onSurfaceVariant.withValues(alpha: .5),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StepDivider extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: 14,
    color: Theme.of(context).colorScheme.onSurface.withValues(alpha: .1),
  );
}

class _RepeatStepButton extends StatefulWidget {
  const _RepeatStepButton({
    required this.label,
    required this.enabled,
    required this.onStep,
  });

  final String label;
  final bool enabled;
  final VoidCallback onStep;

  @override
  State<_RepeatStepButton> createState() => _RepeatStepButtonState();
}

class _RepeatStepButtonState extends State<_RepeatStepButton> {
  Timer? _timer;

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }

  void _fire() {
    if (!widget.enabled) {
      _stop();
      return;
    }
    unawaited(HapticFeedback.selectionClick());
    widget.onStep();
  }

  void _startRepeat() {
    if (!widget.enabled) return;
    _stop();
    _fire();
    _timer = Timer.periodic(const Duration(milliseconds: 180), (_) => _fire());
  }

  @override
  void didUpdateWidget(_RepeatStepButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _stop();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPressStart: widget.enabled ? (_) => _startRepeat() : null,
        onLongPressEnd: (_) => _stop(),
        onLongPressCancel: _stop,
        child: InkWell(
          onTap: widget.enabled ? _fire : null,
          child: Center(
            child: Text(
              widget.label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: widget.enabled
                    ? colors.onSurface
                    : colors.onSurfaceVariant.withValues(alpha: .38),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
