import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../app_scope.dart';
import '../live/live_page.dart';
import '../shell/app_shell.dart' show openPage;
import '../widgets/focus_ring.dart';

/// 发现页顶部的直播入口条。只有装了支持直播的站源时才出现。
class LiveEntryBar extends StatefulWidget {
  const LiveEntryBar({
    super.key,
    required this.store,
    required this.source,
    this.autofocus = false,
  });
  final LocalStore store;

  /// 当前选中的站源；入口条只在这个站源本身支持直播时才会被创建。
  final SourceSite source;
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

  Future<void> _load() async {
    if (!mounted) return;
    final source = widget.source.id;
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
    if (_count == 0) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final television = AppScope.of(context).television;
    final bar = Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Material(
        color: colors.primaryContainer.withValues(alpha: .5),
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          autofocus: widget.autofocus,
          focusColor: Colors.transparent,
          onTap: () => openPage<void>(
            context,
            (_) =>
                LivePage(store: widget.store, initialSource: widget.source.id),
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
                        tr('电视直播'),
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
                Icon(
                  Icons.chevron_right_rounded,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return television ? FocusRing(radius: 12, child: bar) : bar;
  }
}
