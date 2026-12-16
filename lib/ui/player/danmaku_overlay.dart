import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../features/player/danmaku_controller.dart';
import '../../features/player/danmaku_emoji.dart';
import '../../core/danmaku_models.dart';
import '../../features/player/danmaku_style.dart';
import '../../features/player/playback_preferences.dart';
import '../theme/app_theme.dart';

part 'danmaku_overlay_model.dart';
part 'danmaku_overlay_painter.dart';

class DanmakuOverlay extends StatelessWidget {
  const DanmakuOverlay({
    super.key,
    required this.controller,
    required this.video,
    this.fit = VideoFit.auto,
    this.style = const DanmakuStyle(),
    this.topLimit,
    this.surfaceViewActive = false,
  });
  final DanmakuController controller;
  final Size? video;
  final VideoFit fit;
  final DanmakuStyle style;
  final double? topLimit;
  final bool surfaceViewActive;

  @override
  Widget build(BuildContext context) {
    if (surfaceViewActive) {
      return IgnorePointer(
        child: ExcludeSemantics(
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (!constraints.hasBoundedWidth ||
                  !constraints.hasBoundedHeight ||
                  constraints.maxWidth <= 0 ||
                  constraints.maxHeight <= 0) {
                return const SizedBox.shrink();
              }
              return const SizedBox.expand(
                child: AndroidView(viewType: 'duanju/danmaku_overlay'),
              );
            },
          ),
        ),
      );
    }
    return IgnorePointer(
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (!constraints.hasBoundedWidth ||
                !constraints.hasBoundedHeight ||
                constraints.maxWidth <= 0 ||
                constraints.maxHeight <= 0) {
              return const SizedBox.shrink();
            }
            final dpr = MediaQuery.devicePixelRatioOf(context);
            final box = constraints.biggest;
            final shown = (video == null ? VideoFit.auto : fit).size(
              box,
              video ?? const Size(9, 16),
              dpr,
            );
            final width = math.min(box.width, shown.width);
            final videoHeight = math.min(box.height, shown.height);
            final videoTop = (box.height - videoHeight) / 2;
            final top = switch (topLimit) {
              final limit? => math.min(limit, videoTop),
              null => videoTop,
            };
            final height = videoTop + videoHeight - top;
            final fontSize = (width < 600 ? 16.0 : 20.0) * style.scale;
            final scaler = MediaQuery.textScalerOf(context);
            final rowHeight = scaler.scale(fontSize) * 1.5;
            final rows = ((height * style.coverage.fraction - 8) / rowHeight)
                .floor()
                .clamp(0, danmakuMaxRows);
            return Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: EdgeInsets.only(top: top),
                child: SizedBox(
                  width: width,
                  height: height,
                  child: _DanmakuLayer(
                    controller: controller,
                    width: width,
                    rows: rows,
                    rowHeight: rowHeight,
                    fontSize: fontSize,
                    style: style,
                    scaler: scaler,
                    dpr: dpr.isFinite && dpr > 0 ? math.min(dpr, 2.5) : 1.0,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _DanmakuLayer extends StatefulWidget {
  const _DanmakuLayer({
    required this.controller,
    required this.width,
    required this.rows,
    required this.rowHeight,
    required this.fontSize,
    required this.style,
    required this.scaler,
    required this.dpr,
  });
  final DanmakuController controller;
  final double width;
  final int rows;
  final double rowHeight;
  final double fontSize;
  final DanmakuStyle style;
  final TextScaler scaler;
  final double dpr;

  @override
  State<_DanmakuLayer> createState() => _DanmakuLayerState();
}

typedef _MeasuredEntry = ({List<DanmakuSegment> segments, double width});

class _DanmakuLayerState extends State<_DanmakuLayer>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _elapsed = Stopwatch();
  final _measureCache = <(String, int), _MeasuredEntry>{};
  final _measurePainter = TextPainter(
    textDirection: TextDirection.ltr,
    maxLines: 1,
  );
  Timer? _nextFlight;
  _RenderDanmakuCanvas? _canvas;
  Object? _measureKey;
  Object? _layoutKey;
  List<DanmakuFlight> _schedule = const [];
  TextStyle _fillStyle = const TextStyle();
  TextStyle? _outlineStyle;
  int _revision = -1;
  int _anchorMs = 0;
  double _rate = 1;
  double _clockMs = 0;
  bool _visible = false;
  int _dataRevision = -1;
  (int, int) _window = (0, 0);
  double _windowNow = double.negativeInfinity;

  int get _lifetimeMs => (danmakuLifetimeMs / widget.style.speed).round();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    _sync();
  }

  @override
  void didUpdateWidget(_DanmakuLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
      _revision = -1;
    }
    _sync();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    _halt();
    _ticker.dispose();
    _measurePainter.dispose();
    _canvas = null;
    super.dispose();
  }

  void _changed() {
    if (_sync()) setState(() {});
  }

  bool _sync() {
    final controller = widget.controller;
    var changed = false;
    if (controller.motionRevision != _revision) {
      _revision = controller.motionRevision;
      _anchorMs = controller.positionMs;
      _rate = controller.rate;
      _elapsed
        ..reset()
        ..start();
      _clockMs = _anchorMs.toDouble();
      _window = _windowAt(_clockMs);
      _canvas?.updateMotion(_clockMs, _window);
    }
    _drive();
    if (_visible != controller.visible ||
        _dataRevision != controller.dataRevision) {
      _visible = controller.visible;
      _dataRevision = controller.dataRevision;
      changed = true;
    }
    return changed;
  }

  double get _nowMs => _anchorMs + _elapsed.elapsedMicroseconds / 1000 * _rate;

  void _tick([Object? _]) {
    final now = _nowMs;
    _clockMs = now;
    _window = _windowAt(now);
    _canvas?.updateMotion(now, _window);
    _drive();
  }

  void _halt() {
    _ticker.stop();
    _nextFlight?.cancel();
    _nextFlight = null;
  }

  void _drive() {
    final (first, last) = _window;
    final moving = widget.controller.moving && widget.rows > 0;
    if (moving && first < last) {
      _nextFlight?.cancel();
      _nextFlight = null;
      if (!_ticker.isActive) _ticker.start();
      return;
    }
    _halt();
    if (!moving || last >= _schedule.length) return;
    final wait = (_schedule[last].item.timeMs - _nowMs) / _rate;
    _nextFlight = Timer(
      Duration(milliseconds: math.max(0, wait.ceil())),
      _tick,
    );
  }

  int _lowerBoundFirst(double minTimeMs) {
    var low = 0;
    var high = _schedule.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (_schedule[mid].item.timeMs <= minTimeMs) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }

  int _upperBoundLast(int low, double now) {
    var high = _schedule.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (_schedule[mid].item.timeMs <= now) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }

  (int, int) _windowAt(double now) {
    final length = _schedule.length;
    if (length == 0) {
      _windowNow = now;
      return (0, 0);
    }
    final lifetime = _lifetimeMs;
    int first;
    int last;
    if (now >= _windowNow && _window.$1 <= length && _window.$2 <= length) {
      first = _window.$1;
      while (first < length && now >= _schedule[first].item.timeMs + lifetime) {
        first++;
      }
      last = math.max(first, _window.$2);
      while (last < length && _schedule[last].item.timeMs <= now) {
        last++;
      }
    } else {
      first = _lowerBoundFirst(now - lifetime);
      last = _upperBoundLast(first, now);
    }
    _windowNow = now;
    return (first, last);
  }

  double _measureFast(List<DanmakuSegment> segments, TextStyle style) {
    final extent = danmakuEmojiExtent(
      fontSize: widget.fontSize,
      textScaler: widget.scaler,
    );
    if (segments.length == 1 && segments.first.text != null) {
      final text = segments.first.text!;
      if (text.isEmpty) return 0;
      _measurePainter
        ..text = TextSpan(text: text, style: style)
        ..textScaler = widget.scaler
        ..setPlaceholderDimensions(null)
        ..layout();
      return _measurePainter.width;
    }
    final spans = <InlineSpan>[];
    var placeholders = 0;
    for (final segment in segments) {
      final text = segment.text;
      if (text != null) {
        if (text.isEmpty) continue;
        spans.add(TextSpan(text: text, style: style));
        continue;
      }
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: SizedBox(width: extent, height: extent),
        ),
      );
      placeholders++;
    }
    if (spans.isEmpty) return 0;
    _measurePainter
      ..text = TextSpan(style: style, children: spans)
      ..textScaler = widget.scaler
      ..setPlaceholderDimensions(
        placeholders > 0
            ? List<PlaceholderDimensions>.filled(
                placeholders,
                PlaceholderDimensions(
                  size: Size(extent, extent),
                  alignment: PlaceholderAlignment.middle,
                ),
              )
            : null,
      )
      ..layout();
    return _measurePainter.width;
  }

  List<DanmakuFlight> _planCached(
    List<DanmakuItem> items, {
    required double width,
    required int rows,
    required int lifetimeMs,
    required TextStyle fill,
  }) {
    if (!width.isFinite || width <= 0 || rows < 1 || items.isEmpty) {
      return const [];
    }
    final measureKey = (widget.fontSize, widget.scaler, widget.style.bold);
    if (_measureKey != measureKey) {
      _measureKey = measureKey;
      _measureCache.clear();
    } else if (_measureCache.length > 1024) {
      _measureCache.clear();
    }
    final lanes = List<DanmakuFlight?>.filled(
      rows.clamp(1, danmakuMaxRows),
      null,
    );
    var alreadySorted = true;
    for (var i = 1; i < items.length; i++) {
      if (items[i].timeMs < items[i - 1].timeMs) {
        alreadySorted = false;
        break;
      }
    }
    final sorted = alreadySorted
        ? items
        : (items.toList()..sort((a, b) => a.timeMs.compareTo(b.timeMs)));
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
      final cacheKey = (item.text, item.count);
      var measured = _measureCache[cacheKey];
      if (measured == null) {
        final trimmed = truncateDanmakuSegments(
          parseDanmakuSegments(item.text),
          100,
        );
        if (trimmed.isEmpty) continue;
        final segments = item.count > 1
            ? [...trimmed, DanmakuSegment.text(' ×${item.count}')]
            : trimmed;
        final size = _measureFast(segments, fill).ceilToDouble() + 8;
        measured = (segments: segments, width: size);
        _measureCache[cacheKey] = measured;
      }
      final size = measured.width;
      var lane = -1;
      for (var i = 0; i < lanes.length; i++) {
        final previous = lanes[i];
        if (previous == null) {
          lane = i;
          break;
        }
        final gap = item.timeMs - previous.item.timeMs;
        if (gap >= lifetimeMs ||
            ((width + previous.width) * gap / lifetimeMs - previous.width >=
                    24 &&
                width - (width + size) * (lifetimeMs - gap) / lifetimeMs >=
                    24)) {
          lane = i;
          break;
        }
      }
      if (lane < 0) continue;
      final flight = DanmakuFlight(item, measured.segments, lane, size);
      lanes[lane] = flight;
      flights.add(flight);
    }
    return flights;
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    if (!controller.visible || widget.rows == 0) {
      _canvas = null;
      return const SizedBox.shrink();
    }
    final style = widget.style;
    final layoutKey = (
      controller,
      controller.dataRevision,
      widget.width,
      widget.rows,
      widget.rowHeight,
      widget.fontSize,
      widget.scaler,
      style,
    );
    if (_layoutKey != layoutKey) {
      _layoutKey = layoutKey;
      _fillStyle = danmakuTextStyle(fontSize: widget.fontSize, style: style);
      _outlineStyle = style.hasStroke
          ? danmakuTextStyle(
              fontSize: widget.fontSize,
              style: style,
              stroke: true,
            )
          : null;
      _schedule = _planCached(
        controller.items,
        width: widget.width,
        rows: widget.rows,
        lifetimeMs: _lifetimeMs,
        fill: _fillStyle,
      );
      _windowNow = double.negativeInfinity;
      _window = _windowAt(_clockMs);
      _drive();
    }
    return _DanmakuCanvas(
      schedule: _schedule,
      window: _window,
      clockMs: _clockMs,
      width: widget.width,
      rowHeight: widget.rowHeight,
      lifetimeMs: _lifetimeMs,
      fontSize: widget.fontSize,
      style: style,
      fill: _fillStyle,
      outline: _outlineStyle,
      scaler: widget.scaler,
      dpr: widget.dpr,
      onAttach: (canvas) => _canvas = canvas,
    );
  }
}

class _DanmakuCanvas extends LeafRenderObjectWidget {
  const _DanmakuCanvas({
    required this.schedule,
    required this.window,
    required this.clockMs,
    required this.width,
    required this.rowHeight,
    required this.lifetimeMs,
    required this.fontSize,
    required this.style,
    required this.fill,
    required this.outline,
    required this.scaler,
    required this.dpr,
    required this.onAttach,
  });

  final List<DanmakuFlight> schedule;
  final (int, int) window;
  final double clockMs;
  final double width;
  final double rowHeight;
  final int lifetimeMs;
  final double fontSize;
  final DanmakuStyle style;
  final TextStyle fill;
  final TextStyle? outline;
  final TextScaler scaler;
  final double dpr;
  final ValueChanged<_RenderDanmakuCanvas?> onAttach;

  @override
  _RenderDanmakuCanvas createRenderObject(BuildContext context) {
    final renderObject = _RenderDanmakuCanvas(
      schedule,
      window,
      clockMs,
      width,
      rowHeight,
      lifetimeMs,
      fontSize,
      style,
      fill,
      outline,
      scaler,
      dpr,
    );
    onAttach(renderObject);
    return renderObject;
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderDanmakuCanvas renderObject,
  ) {
    onAttach(renderObject);
    renderObject.updateConfig(
      schedule: schedule,
      window: window,
      clockMs: clockMs,
      laneWidth: width,
      rowHeight: rowHeight,
      lifetimeMs: lifetimeMs,
      fontSize: fontSize,
      style: style,
      fill: fill,
      outline: outline,
      scaler: scaler,
      dpr: dpr,
    );
  }

  @override
  void didUnmountRenderObject(_RenderDanmakuCanvas renderObject) {
    onAttach(null);
  }
}
