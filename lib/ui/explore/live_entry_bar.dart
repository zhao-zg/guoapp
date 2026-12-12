import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../app_scope.dart';
import '../live/live_page.dart';
import '../shell/app_shell.dart' show openPage;

/// 发现页顶部的直播入口条。只有装了支持直播的站源时才出现。
class LiveEntryBar extends StatefulWidget {
  const LiveEntryBar({super.key, required this.store, this.autofocus = false});
  final LocalStore store;
  final bool autofocus;

  @override
  State<LiveEntryBar> createState() => _LiveEntryBarState();
}

class _LiveEntryBarState extends State<LiveEntryBar> {
  bool _opened = false;
  int _count = 0;
  String _now = '';

  @override
  void initState() {
    super.initState();
    if (!_opened) {
      _opened = true;
      unawaited(_load());
    }
  }

  List<SourceSite> get _sources => SourceSite.values
      .where((site) => site.live && widget.store.allowsSource(site.id))
      .toList(growable: false);

  Future<void> _load() async {
    final sources = _sources;
    if (sources.isEmpty || !mounted) return;
    final source = sources.any((site) => site.id == widget.store.source)
        ? widget.store.source
        : sources.first.id;
    final repository = AppScope.of(context).repository;
    try {
      final categories = await repository.liveCategories(source);
      final channels = await repository.liveChannels(
        source,
        category: categories.isEmpty ? '' : categories.first.id,
      );
      if (!mounted) return;
      setState(() => _count = channels.length);
      final ids = [
        for (final channel in channels.take(4))
          if (channel.epg) channel.id,
      ];
      if (ids.isEmpty) return;
      final windows = await repository.liveNow(source, ids);
      if (!mounted) return;
      final title = windows.values
          .map((window) => window.now?.title ?? '')
          .firstWhere((value) => value.isNotEmpty, orElse: () => '');
      setState(() => _now = title);
    } catch (_) {
      // 入口条拿不到数据就只显示标题，不打扰用户。
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_sources.isEmpty || _count == 0) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Material(
        color: colors.primaryContainer.withValues(alpha: .5),
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          autofocus: widget.autofocus,
          onTap: () => openPage<void>(
            context,
            (_) => LivePage(store: widget.store),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Icon(Icons.live_tv_rounded, color: colors.primary, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('直播频道'),
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                      Text(
                        _now.isEmpty
                            ? tr('{0} 个台', [_count])
                            : tr('{0} 个台 · 正在播：{1}', [_count, _now]),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: colors.onSurfaceVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
