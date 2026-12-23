import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../../features/player/playback_session.dart';
import '../../features/storage/local_store.dart';
import '../../features/sources/module_probe.dart';
import '../../features/sources/source_switch.dart';
import '../widgets/source_picker.dart';
import 'playback_sheets.dart';

/// 播放失败时的「换源」面板：列出其它站源里搜到的同一部剧，选中即换。
Future<void> showSourceSwitchSheet(
  BuildContext context, {
  required PlaybackSession session,
}) => showPlayerSheet(
  context,
  (_) => _SourceSwitchSheet(session: session),
  fitContent: true,
);

class _SourceSwitchSheet extends StatelessWidget {
  const _SourceSwitchSheet({required this.session});
  final PlaybackSession session;

  Future<void> _pick(SourceAlternative alternative) async {
    final detail = await session.repository.detail(alternative.drama);
    await session.switchSource(detail);
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SheetHeader(
        children: [
          Expanded(child: Text(tr('换源播放'), style: sheetTitle)),
          IconButton(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close_rounded),
            tooltip: tr('关闭'),
          ),
        ],
      ),
      SourceAlternativesView(
        load: (onUpdate) => SourceSwitcher(
          repository: session.repository,
          sites: session.store.sources,
          unavailable: (source) =>
              moduleHealthUnavailable(session.store.moduleHealth[source]),
          onUpdate: onUpdate,
        ).find(session.detail.drama),
        unavailable: (source) =>
            moduleHealthUnavailable(session.store.moduleHealth[source]),
        currentSourceId: session.detail.drama.source,
        referenceTitle: session.detail.drama.title,
        onPick: (alternative) async {
          await _pick(alternative);
          if (context.mounted) Navigator.of(context).pop();
        },
      ),
    ],
  );
}
