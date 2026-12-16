import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../../core/models.dart';
import 'live_channel_logo.dart';

/// 电视直播频道卡片：4:3 台标 + 台名 + 正在播 + 节目进度。
class LiveChannelTile extends StatelessWidget {
  const LiveChannelTile({
    super.key,
    required this.channel,
    required this.window,
    required this.onPlay,
    this.onGuide,
    this.onFavorite,
    this.favorite = false,
    this.focusNode,
    this.autofocus = false,
  });

  final LiveChannel channel;
  final LiveWindow? window;
  final VoidCallback onPlay;
  final VoidCallback? onGuide;
  final VoidCallback? onFavorite;
  final bool favorite;
  final FocusNode? focusNode;
  final bool autofocus;

  static const double _overlayMax = 32;
  static const double _overlayMin = 16;
  static const double _overlayInset = 4;
  static const double _overlayGap = 6;

  String get _now => window?.now?.title ?? '';

  @override
  Widget build(BuildContext context) {
    return FocusableActionDetector(
      focusNode: focusNode,
      autofocus: autofocus,
      mouseCursor: SystemMouseCursors.click,
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            onPlay();
            return null;
          },
        ),
      },
      child: GestureDetector(
        onTap: onPlay,
        onLongPress: onGuide,
        child: _buildCard(context),
      ),
    );
  }

  Widget _buildCard(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final badge = channel.lines > 1
        ? _badge(tr('{0} 线路', [channel.lines]))
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AspectRatio(
          aspectRatio: 4 / 3,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final side = math.min(
                _overlayMax,
                math.max(
                  _overlayMin,
                  (constraints.maxHeight - _overlayInset * 2 - _overlayGap) / 2,
                ),
              );
              return Stack(
                fit: StackFit.expand,
                children: [
                  LiveChannelLogo(channel: channel, radius: 12, inset: 10),
                  if (badge != null) Positioned(left: 6, top: 6, child: badge),
                  if (onFavorite != null)
                    Positioned(
                      right: _overlayInset,
                      top: _overlayInset,
                      child: _overlay(
                        icon: favorite
                            ? Icons.star_rounded
                            : Icons.star_outline_rounded,
                        color: favorite ? Colors.amber : Colors.white,
                        tooltip: favorite ? tr('取消收藏') : tr('收藏频道'),
                        onPressed: onFavorite!,
                        size: side,
                      ),
                    ),
                  if (onGuide != null)
                    Positioned(
                      right: _overlayInset,
                      bottom: _overlayInset,
                      child: _overlay(
                        icon: Icons.schedule_rounded,
                        color: Colors.white,
                        tooltip: tr('节目单'),
                        onPressed: onGuide!,
                        size: side,
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        Text(
          channel.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
        ),
        if (_now.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            _now,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
          ),
          if (window?.now case final now?) ...[
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: now.progressAt(DateTime.now()),
                minHeight: 3,
                backgroundColor: colors.outlineVariant.withValues(alpha: .4),
              ),
            ),
          ],
        ],
      ],
    );
  }

  Widget _overlay({
    required IconData icon,
    required Color color,
    required String tooltip,
    required VoidCallback onPressed,
    required double size,
  }) => Material(
    color: Colors.black.withValues(alpha: .38),
    shape: const CircleBorder(),
    clipBehavior: Clip.antiAlias,
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon),
      color: color,
      iconSize: size * .56,
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.standard,
      constraints: BoxConstraints.tightFor(width: size, height: size),
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    ),
  );

  Widget _badge(String text) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: .55),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Text(
        text,
        style: const TextStyle(color: Colors.white, fontSize: 11),
      ),
    ),
  );
}
