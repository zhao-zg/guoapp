import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../models.dart';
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AspectRatio(
          aspectRatio: 4 / 3,
          child: Stack(
            fit: StackFit.expand,
            children: [
              LiveChannelLogo(channel: channel, radius: 12, inset: 10),
              if (channel.lines > 1)
                Positioned(
                  left: 6,
                  top: 6,
                  child: _badge(tr('{0} 线路', [channel.lines])),
                ),
              if (onFavorite != null)
                Positioned(
                  right: 4,
                  top: 4,
                  child: _overlay(
                    icon: favorite
                        ? Icons.star_rounded
                        : Icons.star_outline_rounded,
                    color: favorite ? Colors.amber : Colors.white,
                    tooltip: favorite ? tr('取消收藏') : tr('收藏频道'),
                    onPressed: onFavorite!,
                  ),
                ),
              if (onGuide != null)
                Positioned(
                  right: 4,
                  bottom: 4,
                  child: _overlay(
                    icon: Icons.schedule_rounded,
                    color: Colors.white,
                    tooltip: tr('节目单'),
                    onPressed: onGuide!,
                  ),
                ),
            ],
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
  }) => Material(
    color: Colors.black.withValues(alpha: .38),
    shape: const CircleBorder(),
    clipBehavior: Clip.antiAlias,
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon),
      color: color,
      iconSize: 18,
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 32, height: 32),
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
