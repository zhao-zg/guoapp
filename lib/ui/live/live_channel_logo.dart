import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models.dart';
import '../app_scope.dart';
import '../widgets/cover_image.dart';

/// 频道台标：整张图按比例完整显示，不做裁切；没有台标或加载失败时退回电视图标。
class LiveChannelLogo extends StatelessWidget {
  const LiveChannelLogo({
    super.key,
    required this.channel,
    this.radius = 10,
    this.inset = 6,
    this.decodeWidth = 240,
  });

  final LiveChannel channel;
  final double radius;
  final double inset;
  final int decodeWidth;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fallback = _LogoFallback(color: colors.onSurfaceVariant);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: ColoredBox(
        color: colors.surfaceContainerHighest,
        child: Padding(
          padding: EdgeInsets.all(inset),
          child: channel.logo.isEmpty
              ? fallback
              : CoverImage(
                  key: ValueKey('${channel.drama.id}\u0000${channel.logo}'),
                  drama: channel.drama,
                  repository: AppScope.of(context).repository,
                  placeholder: fallback,
                  fit: BoxFit.contain,
                  retryable: false,
                  decodeWidth: decodeWidth,
                ),
        ),
      ),
    );
  }
}

class _LogoFallback extends StatelessWidget {
  const _LogoFallback({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final side = math.min(constraints.maxWidth, constraints.maxHeight);
      return Center(
        child: Icon(
          Icons.live_tv_rounded,
          size: side.isFinite && side > 0 ? side * .52 : 20,
          color: color,
        ),
      );
    },
  );
}
