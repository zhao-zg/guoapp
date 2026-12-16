import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../../core/models.dart';
import '../widgets/television_panel.dart';

/// 播放页里的快速换台面板：当前分区全量频道 + 正在播节目。
Future<LiveChannel?> showLiveChannelPanel(
  BuildContext context, {
  required List<LiveChannel> channels,
  required Map<String, LiveWindow> windows,
  required String currentId,
}) {
  final index = channels.indexWhere((channel) => channel.id == currentId);
  return showTelevisionPanel<LiveChannel>(
    context: context,
    title: tr('频道列表'),
    subtitle: tr('{0} 个台', [channels.length]),
    hint: tr('上下选择 · 确认换台 · 返回关闭'),
    items: [
      for (final channel in channels)
        TelevisionPanelItem(
          value: channel,
          title: channel.name,
          subtitle: _subtitle(windows[channel.id]),
          selected: channel.id == currentId,
        ),
    ],
    initialIndex: index < 0 ? 0 : index,
  );
}

String? _subtitle(LiveWindow? window) {
  final now = window?.now;
  if (now == null) return null;
  final start = _clock(now.start);
  final end = _clock(now.end);
  return tr('{0} {1}-{2}', [now.title, start, end]);
}

String _clock(DateTime time) =>
    '${time.hour.toString().padLeft(2, '0')}:'
    '${time.minute.toString().padLeft(2, '0')}';
