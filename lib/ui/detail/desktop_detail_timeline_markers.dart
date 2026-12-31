part of 'desktop_detail.dart';

class _TimelinePainter extends CustomPainter {
  _TimelinePainter({
    required this.model,
    required this.episodes,
    required this.currentIndex,
    required this.windowSize,
    required this.colors,
  }) : super(repaint: model);

  final _TimelineStateNotifier model;
  final List<Episode> episodes;
  final int? currentIndex;
  final int windowSize;
  final ColorScheme colors;

  static int _labelStep(int total, double width) {
    if (total <= 300) return width < 520 ? 100 : 50;
    if (total <= 1200) return width < 520 ? 200 : 100;
    final raw = total / (width < 520 ? 5 : 9);
    final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toInt();
    return ((raw / mag).ceil() * mag).clamp(100, total);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final total = episodes.length;
    if (total <= 0 || size.width < 26 || size.height < 10) return;

    final w = size.width;
    final h = size.height;
    final dark = colors.brightness == Brightness.dark;
    final winStart = model.windowStart;
    final winEnd = math.min(total, winStart + windowSize);

    final lastStart = ((total - 1) ~/ windowSize) * windowSize;
    final lastSize = total - lastStart;
    final center = model.lensCenter + .5;
    final lastFraction =
        ((center - (lastStart - windowSize / 2)) /
                ((windowSize + lastSize) / 2))
            .clamp(0.0, 1.0);
    final span = windowSize + (lastSize - windowSize) * lastFraction;
    final lensW = (span / total * w).clamp(26.0, w);
    final lensLeft = (center / total * w - lensW / 2).clamp(0.0, w - lensW);
    final lensRect = Rect.fromLTWH(lensLeft, 0, lensW, h);
    final lens = RSuperellipse.fromRectAndRadius(
      lensRect.deflate(.5),
      const Radius.circular(DesktopTokens.controlRadius - .5),
    );
    canvas.drawRSuperellipse(
      lens,
      Paint()..color = colors.primary.withValues(alpha: dark ? .16 : .11),
    );
    canvas.drawRSuperellipse(
      lens,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = colors.primary.withValues(alpha: dark ? .68 : .62),
    );
    const inset = 8.0;
    final labelStep = _labelStep(total, w);
    final endLabel = _makeLabel(
      '${episodes.last.number}',
      inLens: winEnd == total,
      dark: dark,
    );
    final endLeft = w - inset - endLabel.width;
    var lastRight = 0.0;
    for (var i = 0; i < total - 1; i = i == 0 ? labelStep - 1 : i + labelStep) {
      final label = _makeLabel(
        '${episodes[i].number}',
        inLens: i >= winStart && i < winEnd,
        dark: dark,
      );
      final x = i == 0 ? inset : (i + .5) / total * w - label.width / 2;
      if (x >= lastRight + 8 && x + label.width <= endLeft - 8) {
        label.paint(canvas, Offset(x, 3));
        lastRight = x + label.width;
      }
      label.dispose();
    }
    endLabel.paint(canvas, Offset(endLeft, 3));
    endLabel.dispose();

    final y = h - 9;
    final cur = currentIndex;
    final track = Paint()
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..color = colors.onSurface.withValues(alpha: dark ? .34 : .28);
    final end = Offset(w - inset, y);
    if (cur != null && cur >= 0 && cur < total) {
      final x = ((cur + .5) / total * w).clamp(inset, w - inset);
      final current = Offset(x, y);
      canvas.drawLine(current, end, track);
      track.color = colors.onSurface.withValues(alpha: dark ? .11 : .10);
      canvas.drawLine(Offset(inset, y), current, track);
      canvas.drawCircle(current, 4, Paint()..color = colors.primary);
    } else {
      canvas.drawLine(Offset(inset, y), end, track);
    }
  }

  TextPainter _makeLabel(
    String text, {
    required bool inLens,
    required bool dark,
  }) => TextPainter(
    text: TextSpan(
      text: text,
      style: AppTheme.cjkTextStyle.copyWith(
        fontSize: 10,
        fontWeight: FontWeight.w500,
        fontFeatures: _tabularFigures,
        color: inLens
            ? (dark ? Colors.white : colors.onSurface)
            : (dark
                  ? Colors.white.withValues(alpha: .64)
                  : colors.onSurfaceVariant),
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  @override
  bool shouldRepaint(_TimelinePainter oldDelegate) =>
      oldDelegate.episodes != episodes ||
      oldDelegate.currentIndex != currentIndex ||
      oldDelegate.windowSize != windowSize ||
      oldDelegate.colors != colors;
}
