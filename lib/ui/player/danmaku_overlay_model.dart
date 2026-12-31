part of 'danmaku_overlay.dart';

const danmakuMaxRows = 64;

class DanmakuFlight {
  const DanmakuFlight(this.item, this.segments, this.lane, this.width);
  final DanmakuItem item;
  final List<DanmakuSegment> segments;
  final int lane;
  final double width;
}

List<DanmakuFlight> planDanmaku(
  List<DanmakuItem> items, {
  required double width,
  required int rows,
  required double Function(List<DanmakuSegment> segments) measure,
  int lifetimeMs = danmakuLifetimeMs,
}) {
  if (!width.isFinite || width <= 0 || rows < 1) return const [];
  final lanes = List<DanmakuFlight?>.filled(
    rows.clamp(1, danmakuMaxRows),
    null,
  );
  final sorted = items.toList()..sort((a, b) => a.timeMs.compareTo(b.timeMs));
  final seen = <String>{};
  final flights = <DanmakuFlight>[];
  var activeStart = 0;
  for (final item in sorted) {
    if (item.id.isEmpty ||
        item.text.trim().isEmpty ||
        item.timeMs < 0 ||
        !seen.add(item.id)) {
      continue;
    }
    while (activeStart < flights.length &&
        item.timeMs - flights[activeStart].item.timeMs >= lifetimeMs) {
      activeStart++;
    }
    if (flights.length - activeStart >= 24) {
      continue;
    }
    final trimmed = truncateDanmakuSegments(
      parseDanmakuSegments(item.text),
      100,
    );
    if (trimmed.isEmpty) continue;
    final segments = item.count > 1
        ? [...trimmed, DanmakuSegment.text(' ×${item.count}')]
        : trimmed;
    final size = measure(segments).ceilToDouble() + 8;
    final lane = lanes.indexWhere((previous) {
      if (previous == null) return true;
      final gap = item.timeMs - previous.item.timeMs;
      if (gap >= lifetimeMs) return true;
      return (width + previous.width) * gap / lifetimeMs - previous.width >=
              24 &&
          width - (width + size) * (lifetimeMs - gap) / lifetimeMs >= 24;
    });
    if (lane < 0) continue;
    final flight = DanmakuFlight(item, segments, lane, size);
    lanes[lane] = flight;
    flights.add(flight);
  }
  return flights;
}

TextStyle danmakuTextStyle({
  required double fontSize,
  required DanmakuStyle style,
  bool stroke = false,
}) {
  final weight = style.bold ? FontWeight.w700 : FontWeight.w500;
  final alpha = style.opacity;
  if (stroke) {
    return TextStyle(
      fontSize: fontSize,
      height: 1.2,
      fontWeight: weight,
      fontFamilyFallback: AppTheme.cjkTextStyle.fontFamilyFallback,
      foreground: Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = style.stroke
        ..strokeJoin = StrokeJoin.round
        ..color = Colors.black.withValues(alpha: alpha),
    );
  }
  return TextStyle(
    fontSize: fontSize,
    height: 1.2,
    fontWeight: weight,
    fontFamilyFallback: AppTheme.cjkTextStyle.fontFamilyFallback,
    color: style.color.withValues(alpha: alpha),
    shadows: style.hasShadow
        ? [
            Shadow(
              color: Colors.black.withValues(alpha: .72 * alpha),
              blurRadius: style.shadow,
              offset: Offset(style.shadow * .3, style.shadow * .3),
            ),
          ]
        : null,
  );
}

class _EmojiImageCache {
  static final _images = <String, ui.Image>{};
  static final _failed = <String>{};
  static final _loading = <String>{};
  static final _listeners = <VoidCallback>{};

  static void addListener(VoidCallback listener) => _listeners.add(listener);
  static void removeListener(VoidCallback listener) =>
      _listeners.remove(listener);

  static ui.Image? imageFor(String asset) {
    final image = _images[asset];
    if (image != null) return image;
    if (!_failed.contains(asset) && _loading.add(asset)) {
      unawaited(_load(asset));
    }
    return null;
  }

  static bool isFailed(String asset) => _failed.contains(asset);

  static Future<void> _load(String asset) async {
    ui.Codec? codec;
    try {
      final data = await rootBundle.load(asset);
      codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      final frame = await codec.getNextFrame();
      _images[asset] = frame.image;
    } catch (_) {
      _failed.add(asset);
    } finally {
      codec?.dispose();
      _loading.remove(asset);
      if (_listeners.isNotEmpty) {
        for (final listener in _listeners.toList()) {
          listener();
        }
      }
    }
  }
}
