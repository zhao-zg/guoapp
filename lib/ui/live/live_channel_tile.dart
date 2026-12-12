import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../models.dart';
import '../widgets/cover_image.dart';

/// 直播频道卡片：2:3 台标 + 台名 + 正在播 + 节目进度。
///
/// [row] 为电视端行式布局（台标在左、信息在右）。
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
    this.row = false,
  });

  final LiveChannel channel;
  final LiveWindow? window;
  final VoidCallback onPlay;
  final VoidCallback? onGuide;
  final VoidCallback? onFavorite;
  final bool favorite;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool row;

  String get _now => window?.now?.title ?? '';
  String get _next => window?.next?.title ?? '';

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
        child: row ? _buildRow(context) : _buildCard(context),
      ),
    );
  }

  Widget _buildRow(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          SizedBox(
            width: 84,
            height: 48,
            child: DramaCover(drama: channel.drama, radius: 8, details: false),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  channel.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (_now.isNotEmpty)
                  Text(
                    _now,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          if (_next.isNotEmpty)
            Text(
              tr('接下来 {0}', [_next]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: colors.outline),
            ),
        ],
      ),
    );
  }

  Widget _buildCard(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AspectRatio(
          aspectRatio: 2 / 3,
          child: Stack(
            fit: StackFit.expand,
            children: [
              DramaCover(drama: channel.drama, radius: 12, details: false),
              if (channel.lines > 1)
                Positioned(
                  left: 6,
                  top: 6,
                  child: _badge(colors, tr('{0} 线路', [channel.lines])),
                ),
              if (onFavorite != null)
                Positioned(
                  right: 0,
                  top: 0,
                  child: IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: favorite ? tr('取消收藏') : tr('收藏频道'),
                    icon: Icon(
                      favorite ? Icons.star_rounded : Icons.star_outline_rounded,
                      size: 20,
                    ),
                    color: favorite ? Colors.amber : Colors.white,
                    onPressed: onFavorite,
                  ),
                ),
              if (onGuide != null)
                Positioned(
                  right: 2,
                  bottom: 2,
                  child: IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: tr('节目单'),
                    icon: const Icon(Icons.schedule_rounded, size: 18),
                    color: Colors.white,
                    onPressed: onGuide,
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

  Widget _badge(ColorScheme colors, String text) => DecoratedBox(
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
