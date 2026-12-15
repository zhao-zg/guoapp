part of 'danmaku_overlay.dart';

class _BakedDanmaku {
  _BakedDanmaku({
    required this.image,
    required this.pad,
    required this.complete,
  });
  final ui.Image image;
  final double pad;
  final bool complete;
}

class _RenderDanmakuCanvas extends RenderBox {
  _RenderDanmakuCanvas(
    this._schedule,
    this._window,
    this._clockMs,
    this._laneWidth,
    this._rowHeight,
    this._lifetimeMs,
    this._fontSize,
    this._style,
    this._fill,
    this._outline,
    this._scaler,
    this._dpr,
  );

  final _sprites = <String, _BakedDanmaku>{};
  final _fillPainter = TextPainter(
    textDirection: TextDirection.ltr,
    maxLines: 1,
  );
  final _strokePainter = TextPainter(
    textDirection: TextDirection.ltr,
    maxLines: 1,
  );
  final _fallbackPainter = TextPainter(
    textDirection: TextDirection.ltr,
    maxLines: 1,
  );
  final _spritePaint = Paint()..filterQuality = FilterQuality.low;
  final _emojiPaint = Paint()..filterQuality = FilterQuality.medium;

  List<DanmakuFlight> _schedule;
  (int, int) _window;
  double _clockMs;
  double _laneWidth;
  double _rowHeight;
  int _lifetimeMs;
  double _fontSize;
  DanmakuStyle _style;
  TextStyle _fill;
  TextStyle? _outline;
  TextScaler _scaler;
  double _dpr;
  bool _awaitingEmoji = false;

  @override
  bool get isRepaintBoundary => true;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _EmojiImageCache.addListener(_onEmojiLoaded);
  }

  @override
  void detach() {
    _EmojiImageCache.removeListener(_onEmojiLoaded);
    super.detach();
  }

  @override
  void dispose() {
    _EmojiImageCache.removeListener(_onEmojiLoaded);
    _clearSprites();
    _fillPainter.dispose();
    _strokePainter.dispose();
    _fallbackPainter.dispose();
    super.dispose();
  }

  void _onEmojiLoaded() {
    if (!_awaitingEmoji || !attached) return;
    _awaitingEmoji = false;
    var invalidated = false;
    _sprites.removeWhere((_, sprite) {
      if (sprite.complete) return false;
      sprite.image.dispose();
      invalidated = true;
      return true;
    });
    if (invalidated) markNeedsPaint();
  }

  void _clearSprites() {
    for (final sprite in _sprites.values) {
      sprite.image.dispose();
    }
    _sprites.clear();
    _awaitingEmoji = false;
  }

  void _evictOutOfWindow() {
    if (_sprites.isEmpty) return;
    final (first, last) = _window;
    if (first >= last || _schedule.isEmpty) {
      _clearSprites();
      return;
    }
    final activeIds = <String>{};
    for (var i = first; i < last; i++) {
      activeIds.add(_schedule[i].item.id);
    }
    _sprites.removeWhere((id, sprite) {
      if (activeIds.contains(id)) return false;
      sprite.image.dispose();
      return true;
    });
  }

  void updateMotion(double clockMs, (int, int) window) {
    final changed = clockMs != _clockMs || window != _window;
    _clockMs = clockMs;
    if (window != _window) {
      _window = window;
      _evictOutOfWindow();
    }
    if (changed) markNeedsPaint();
  }

  void updateConfig({
    required List<DanmakuFlight> schedule,
    required (int, int) window,
    required double clockMs,
    required double laneWidth,
    required double rowHeight,
    required int lifetimeMs,
    required double fontSize,
    required DanmakuStyle style,
    required TextStyle fill,
    required TextStyle? outline,
    required TextScaler scaler,
    required double dpr,
  }) {
    final visualChanged =
        fontSize != _fontSize ||
        style != _style ||
        scaler != _scaler ||
        dpr != _dpr;
    final scheduleChanged = !identical(schedule, _schedule);
    final geometryChanged =
        laneWidth != _laneWidth ||
        rowHeight != _rowHeight ||
        lifetimeMs != _lifetimeMs;
    final motionChanged = clockMs != _clockMs || window != _window;

    _schedule = schedule;
    _window = window;
    _clockMs = clockMs;
    _laneWidth = laneWidth;
    _rowHeight = rowHeight;
    _lifetimeMs = lifetimeMs;
    _fontSize = fontSize;
    _style = style;
    _fill = fill;
    _outline = outline;
    _scaler = scaler;
    _dpr = dpr;

    if (visualChanged) {
      _clearSprites();
    } else if (scheduleChanged || motionChanged) {
      _evictOutOfWindow();
    }
    if (visualChanged || scheduleChanged || geometryChanged || motionChanged) {
      markNeedsPaint();
    }
  }

  _BakedDanmaku? _bake(DanmakuFlight flight) {
    final extent = danmakuEmojiExtent(fontSize: _fontSize, textScaler: _scaler);
    final segments = flight.segments;
    final emojiAssets = <String>[];
    final fillSpans = <InlineSpan>[];
    final strokeStyle = _outline;
    final strokeSpans = strokeStyle != null ? <InlineSpan>[] : null;
    for (final segment in segments) {
      final text = segment.text;
      if (text != null) {
        if (text.isEmpty) continue;
        fillSpans.add(TextSpan(text: text, style: _fill));
        strokeSpans?.add(TextSpan(text: text, style: strokeStyle));
        continue;
      }
      emojiAssets.add(segment.asset!);
      final placeholder = WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: SizedBox(width: extent, height: extent),
      );
      fillSpans.add(placeholder);
      strokeSpans?.add(placeholder);
    }
    if (fillSpans.isEmpty) return null;

    final placeholders = emojiAssets.isEmpty
        ? null
        : List<PlaceholderDimensions>.filled(
            emojiAssets.length,
            PlaceholderDimensions(
              size: Size(extent, extent),
              alignment: PlaceholderAlignment.middle,
            ),
          );

    _fillPainter
      ..text = TextSpan(style: _fill, children: fillSpans)
      ..textScaler = _scaler
      ..setPlaceholderDimensions(placeholders)
      ..layout();

    final textWidth = _fillPainter.width;
    final textHeight = _fillPainter.height;
    if (textWidth <= 0 || textHeight <= 0) return null;

    if (strokeSpans != null) {
      _strokePainter
        ..text = TextSpan(style: strokeStyle, children: strokeSpans)
        ..textScaler = _scaler
        ..setPlaceholderDimensions(placeholders)
        ..layout();
    }

    final pad =
        (_style.stroke * 0.5 + (_style.hasShadow ? _style.shadow * 2.5 : 0) + 2)
            .ceilToDouble();
    final logicalW = textWidth + pad * 2;
    final logicalH = textHeight + pad * 2;
    final pixelW = (logicalW * _dpr).ceil().clamp(1, 4096);
    final pixelH = (logicalH * _dpr).ceil().clamp(1, 512);

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, pixelW.toDouble(), pixelH.toDouble()),
    );
    canvas.scale(_dpr, _dpr);
    canvas.translate(pad, pad);
    if (strokeSpans != null) {
      _strokePainter.paint(canvas, Offset.zero);
    }
    _fillPainter.paint(canvas, Offset.zero);

    var complete = true;
    if (emojiAssets.isNotEmpty) {
      final boxes = _fillPainter.inlinePlaceholderBoxes ?? const [];
      final count = math.min(emojiAssets.length, boxes.length);
      for (var i = 0; i < count; i++) {
        final asset = emojiAssets[i];
        final dst = boxes[i].toRect();
        final emojiImage = _EmojiImageCache.imageFor(asset);
        if (emojiImage != null) {
          canvas.drawImageRect(
            emojiImage,
            Rect.fromLTWH(
              0,
              0,
              emojiImage.width.toDouble(),
              emojiImage.height.toDouble(),
            ),
            dst,
            _emojiPaint,
          );
        } else if (_EmojiImageCache.isFailed(asset)) {
          _fallbackPainter
            ..text = TextSpan(text: '🙂', style: _fill)
            ..textScaler = _scaler
            ..layout();
          _fallbackPainter.paint(
            canvas,
            Offset(
              dst.left + (dst.width - _fallbackPainter.width) / 2,
              dst.top + (dst.height - _fallbackPainter.height) / 2,
            ),
          );
        } else {
          complete = false;
          _awaitingEmoji = true;
        }
      }
    }

    final picture = recorder.endRecording();
    final image = picture.toImageSync(pixelW, pixelH);
    picture.dispose();
    return _BakedDanmaku(image: image, pad: pad, complete: complete);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final (first, last) = _window;
    if (first >= last || _schedule.isEmpty) return;
    final canvas = context.canvas;
    final dpr = _dpr;
    final invDpr = 1.0 / dpr;
    final lifetime = _lifetimeMs;
    final laneWidth = _laneWidth;
    final rowHeight = _rowHeight;
    final now = _clockMs;

    canvas.save();
    canvas.clipRect(offset & size);
    canvas.translate(offset.dx, offset.dy);
    canvas.scale(invDpr, invDpr);
    for (var i = first; i < last; i++) {
      final flight = _schedule[i];
      var sprite = _sprites[flight.item.id];
      if (sprite == null) {
        sprite = _bake(flight);
        if (sprite == null) continue;
        _sprites[flight.item.id] = sprite;
      }
      final progress = ((now - flight.item.timeMs) / lifetime).clamp(0.0, 1.0);
      final x = laneWidth - (laneWidth + flight.width) * progress;
      final y = 8.0 + flight.lane * rowHeight;
      canvas.drawImage(
        sprite.image,
        Offset(
          ((x - sprite.pad) * dpr).roundToDouble(),
          ((y - sprite.pad) * dpr).roundToDouble(),
        ),
        _spritePaint,
      );
    }
    canvas.restore();
  }
}
