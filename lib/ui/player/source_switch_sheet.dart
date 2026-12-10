import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../playback_session.dart';
import '../../source_switch.dart';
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

class _SourceSwitchSheet extends StatefulWidget {
  const _SourceSwitchSheet({required this.session});
  final PlaybackSession session;

  @override
  State<_SourceSwitchSheet> createState() => _SourceSwitchSheetState();
}

class _SourceSwitchSheetState extends State<_SourceSwitchSheet> {
  late final Future<List<SourceAlternative>> _future;
  SourceAlternative? _busy;
  String _error = '';

  @override
  void initState() {
    super.initState();
    final session = widget.session;
    _future = SourceSwitcher(
      repository: session.repository,
      sites: session.store.sources,
    ).find(session.detail.drama);
  }

  Future<void> _pick(SourceAlternative alternative) async {
    if (_busy != null) return;
    setState(() => _busy = alternative);
    final session = widget.session;
    try {
      final detail = await session.repository.detail(alternative.drama);
      if (!mounted) return;
      Navigator.pop(context);
      await session.switchSource(detail);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = null;
          _error = '$error';
        });
      }
    }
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
      ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 360),
        child: FutureBuilder<List<SourceAlternative>>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return _hint(Icons.hourglass_empty_rounded, null);
            }
            final items = snapshot.data ?? const [];
            if (items.isEmpty) {
              return _hint(
                Icons.search_off_rounded,
                tr('其他站源没有找到这部剧'),
              );
            }
            return ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              children: [
                for (final alternative in items) _row(context, alternative),
              ],
            );
          },
        ),
      ),
      if (_error.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Text(
            tr('换源失败：{0}', [_error]),
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).colorScheme.error,
            ),
          ),
        ),
    ],
  );

  Widget _hint(IconData icon, String? message) {
    return SizedBox(
      height: 132,
      child: Center(
        child: message == null
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 12),
                  Text(tr('正在查找其他站源')),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 28),
                  const SizedBox(height: 8),
                  Text(message),
                ],
              ),
      ),
    );
  }

  Widget _row(BuildContext context, SourceAlternative alternative) {
    final colors = Theme.of(context).colorScheme;
    final drama = alternative.drama;
    final subtitle = [
      if (alternative.rank > 0) drama.title,
      if (drama.episodes > 0) tr('共 {0} 集', [drama.episodes]),
      if (alternative.rank > 1) tr('标题可能不同'),
    ].join(' · ');
    return ListTile(
      enabled: _busy == null,
      leading: const Icon(Icons.swap_horiz_rounded),
      title: Text(alternative.site.name),
      subtitle: subtitle.isEmpty
          ? null
          : Text(
              subtitle,
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
            ),
      trailing: identical(_busy, alternative)
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : null,
      onTap: () => unawaited(_pick(alternative)),
    );
  }
}
