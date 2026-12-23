import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../../core/models.dart';
import '../../features/sources/source_switch.dart';
import '../modules/module_health_views.dart';
import 'content_rating_badge.dart';
import 'focus_ring.dart';

/// 换源候选加载器；拿到一批候选就调用 onUpdate，界面可以先展示先到的结果。
typedef SourceAlternativesLoad =
    Future<List<SourceAlternative>> Function(
      void Function(List<SourceAlternative> items) onUpdate,
    );

/// 换源列表：逐条列出其它站源里的候选，点哪一条就换到哪一条。
///
/// 自己承担加载中、无候选和失败三种状态，播放失败面板与详情页共用同一份
/// 呈现，避免两处对同一份候选给出不一样的解释。
class SourceAlternativesView extends StatefulWidget {
  const SourceAlternativesView({
    super.key,
    required this.load,
    required this.onPick,
    required this.currentSourceId,
    this.referenceTitle = '',
    this.unavailable,
    this.padding = const EdgeInsets.fromLTRB(8, 0, 8, 8),
  });

  final SourceAlternativesLoad load;

  /// 已知不可用（模块健康检测未通过）的站源，在列表里标出「不可用」。
  final bool Function(String source)? unavailable;

  /// 选中一条候选。抛错时列表停在原地并把错误显示出来。
  final Future<void> Function(SourceAlternative alternative) onPick;

  /// 当前这条剧所在站源：列表里会把它标成已选中，点不动。
  final String currentSourceId;

  /// 当前剧名，用来判断候选标题是否与它不同。
  final String referenceTitle;

  final EdgeInsets padding;

  @override
  State<SourceAlternativesView> createState() => _SourceAlternativesViewState();
}

class _SourceAlternativesViewState extends State<SourceAlternativesView> {
  List<SourceAlternative>? _items;
  String _error = '';
  SourceAlternative? _busy;

  @override
  void initState() {
    super.initState();
    unawaited(
      widget
          .load(_updated)
          .then<void>(
            _loaded,
            onError: (Object error) {
              if (mounted) setState(() => _error = '$error');
            },
          ),
    );
  }

  /// 有站源先返回候选就先把它们展示出来，不用等最慢的站源。
  void _updated(List<SourceAlternative> items) {
    if (!mounted) return;
    setState(() => _items = items);
  }

  void _loaded(List<SourceAlternative> items) {
    if (!mounted) return;
    setState(() => _items = items);
  }

  Future<void> _pick(SourceAlternative alternative) async {
    if (_busy != null) return;
    setState(() {
      _busy = alternative;
      _error = '';
    });
    try {
      await widget.onPick(alternative);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = null;
          _error = '$error';
        });
      }
      return;
    }
    if (mounted) setState(() => _busy = null);
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final colors = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 368),
          child: items == null
              ? _hint(_error.isEmpty ? null : tr('换源失败：{0}', [_error]))
              : items.isEmpty
              ? _hint(tr('其他站源没有找到这部剧'))
              : ListView(
                  shrinkWrap: true,
                  padding: widget.padding,
                  children: [
                    for (final alternative in items) _row(alternative),
                  ],
                ),
        ),
        if (items != null && _error.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(
              tr('换源失败：{0}', [_error]),
              style: TextStyle(fontSize: 12, color: colors.error),
            ),
          ),
      ],
    );
  }

  Widget _hint(String? message) => SizedBox(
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
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.search_off_rounded, size: 28),
                  const SizedBox(height: 8),
                  Text(message, textAlign: TextAlign.center),
                ],
              ),
            ),
    ),
  );

  Widget _row(SourceAlternative alternative) {
    final colors = Theme.of(context).colorScheme;
    final drama = alternative.drama;
    final current = alternative.site.id == widget.currentSourceId;
    final subtitle = [
      if (drama.title != widget.referenceTitle) drama.title,
      if (drama.episodes > 0) tr('共 {0} 集', [drama.episodes]),
      if (alternative.rank > 1) tr('标题可能不同'),
    ].join(' · ');
    return TileFocus(
      builder: (focusNode) => ListTile(
        key: ValueKey('source-alternative-${drama.id}'),
        focusNode: focusNode,
        enabled: _busy == null,
        leading: const Icon(Icons.swap_horiz_rounded),
        title: Row(
          spacing: 6,
          children: [
            Flexible(child: Text(alternative.site.name)),
            if (widget.unavailable?.call(alternative.site.id) ?? false)
              const ModuleUnavailableBadge(),
            ContentRatingBadge(adult: alternative.site.adult, compact: true),
          ],
        ),
        subtitle: subtitle.isEmpty
            ? null
            : Text(
                subtitle,
                style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
              ),
        trailing: current
            ? Icon(Icons.check_rounded, size: 18, color: colors.primary)
            : identical(_busy, alternative)
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : null,
        onTap: current ? null : () => unawaited(_pick(alternative)),
      ),
    );
  }
}

/// 应用内的站源选择面板：选中后返回那条剧，由调用方决定打开详情还是换源播放。
Future<Drama?> showSourcePickerSheet(
  BuildContext context, {
  required Drama drama,
  required SourceAlternativesLoad load,
  bool Function(String source)? unavailable,
  String title = '',
}) {
  final theme = Theme.of(context);
  final caption = theme.textTheme.bodySmall?.copyWith(
    color: theme.colorScheme.onSurfaceVariant,
  );
  return showModalBottomSheet<Drama>(
    context: context,
    isScrollControlled: true,
    backgroundColor: theme.colorScheme.surfaceContainerLow,
    builder: (context) => SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title.isEmpty ? tr('选择站源') : title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        tr('当前：{0}', [SourceSite.byId(drama.source).name]),
                        style: caption,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                  tooltip: tr('关闭'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          SourceAlternativesView(
            load: load,
            unavailable: unavailable,
            currentSourceId: drama.source,
            referenceTitle: drama.title,
            onPick: (alternative) async =>
                Navigator.of(context).pop(alternative.drama),
          ),
        ],
      ),
    ),
  );
}
