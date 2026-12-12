import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../app_scope.dart';
import '../../models.dart';
import '../../playback_session.dart';
import 'playback_handle.dart';
import 'player_surface.dart' show formatClock;

/// 直播节目单：今天 / 明天两档，当前节目高亮。
///
/// 只做展示——直播没有时移，点节目不回看。
Future<void> showLiveGuide(
  BuildContext context, {
  required PlaybackSession session,
  required PlaybackHandle handle,
}) async {
  final channelId = handle.neighbors?.currentId;
  final source = session.detail.drama.source;
  if (channelId == null) return;
  final wide =
      AppScope.formFactorOf(context) != FormFactor.phone ||
      MediaQuery.sizeOf(context).width >= 720;
  if (wide) {
    await showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        child: SizedBox(
          width: 520,
          height: 560,
          child: _LiveGuideBody(
            source: source,
            channelId: channelId,
            repository: session.repository,
            title: session.detail.drama.title,
          ),
        ),
      ),
    );
    return;
  }
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: .7,
      minChildSize: .4,
      maxChildSize: .95,
      builder: (context, controller) => _LiveGuideBody(
        source: source,
        channelId: channelId,
        repository: session.repository,
        title: session.detail.drama.title,
        scrollController: controller,
      ),
    ),
  );
}

class _LiveGuideBody extends StatefulWidget {
  const _LiveGuideBody({
    required this.source,
    required this.channelId,
    required this.repository,
    required this.title,
    this.scrollController,
  });
  final String source;
  final String channelId;
  final AppRepository repository;
  final String title;
  final ScrollController? scrollController;

  @override
  State<_LiveGuideBody> createState() => _LiveGuideBodyState();
}

class _LiveGuideBodyState extends State<_LiveGuideBody> {
  late final DateTime _today;
  late Future<List<LiveProgram>> _programs;
  int _day = 0;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _today = DateTime(now.year, now.month, now.day);
    _programs = _load();
  }

  Future<List<LiveProgram>> _load() async {
    final from = _today;
    final to = _today.add(const Duration(days: 2));
    try {
      final result = await widget.repository.livePrograms(
        widget.source,
        [widget.channelId],
        from: from,
        to: to,
      );
      return result[widget.channelId] ?? const [];
    } catch (_) {
      return const [];
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 12, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (MediaQuery.sizeOf(context).width >= 720)
                IconButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.close_rounded),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: SegmentedButton<int>(
            segments: [
              ButtonSegment(value: 0, label: Text(tr('今天'))),
              ButtonSegment(value: 1, label: Text(tr('明天'))),
            ],
            selected: {_day},
            showSelectedIcon: false,
            onSelectionChanged: (value) => setState(() => _day = value.first),
          ),
        ),
        Expanded(
          child: FutureBuilder<List<LiveProgram>>(
            future: _programs,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              final items = (snapshot.data ?? const <LiveProgram>[])
                  .where((program) {
                    final start = program.start;
                    return !start.isBefore(_today.add(Duration(days: _day))) &&
                        start.isBefore(_today.add(Duration(days: _day + 1)));
                  })
                  .toList(growable: false);
              if (items.isEmpty) {
                return Center(
                  child: Text(
                    tr('节目单暂缺'),
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                );
              }
              final now = DateTime.now();
              return ListView.builder(
                controller: widget.scrollController,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                itemCount: items.length,
                itemBuilder: (context, index) =>
                    _row(context, items[index], now, colors),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _row(
    BuildContext context,
    LiveProgram program,
    DateTime now,
    ColorScheme colors,
  ) {
    final live = program.contains(now);
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: live
            ? colors.primaryContainer.withValues(alpha: .55)
            : colors.surfaceContainerHighest.withValues(alpha: .35),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 52,
            child: Text(
              formatClock(
                Duration(
                  hours: program.start.hour,
                  minutes: program.start.minute,
                ),
              ),
              style: TextStyle(
                fontFeatures: const [FontFeature.tabularFigures()],
                fontWeight: live ? FontWeight.w700 : FontWeight.w500,
                color: live ? colors.primary : colors.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  program.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: live ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
                if (live) ...[
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: program.progressAt(now),
                      minHeight: 3,
                      backgroundColor: colors.primary.withValues(alpha: .2),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (live)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(
                tr('正在播'),
                style: TextStyle(
                  color: colors.primary,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
