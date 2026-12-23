import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../../features/bridge/core_bridge.dart';
import '../../core/diary_service.dart';
import '../../features/storage/local_store.dart';
import '../../features/sources/module_category.dart';
import '../../features/sources/module_probe.dart';
import '../../features/sources/source_modules.dart';
import '../app_scope.dart';
import '../widgets/category_filter.dart';
import '../widgets/content_rating_badge.dart';
import '../widgets/focus_ring.dart';
import 'module_health_views.dart';
import 'module_install.dart';

var _offered = false;

Future<void> offerFirstRunModules(
  BuildContext context,
  LocalStore store,
) async {
  if (_offered || !store.freshInstall) return;
  if (store.locked || !store.profile.admin) {
    DiaryService.add(
      '[模块] 首次启动提示暂不可用：locked=${store.locked} admin=${store.profile.admin}',
    );
    return;
  }
  final repository = AppScope.of(context).repository;
  final Set<String> installed;
  final List<ModuleIndexEntry> candidates;
  try {
    installed = {for (final module in await repository.modules()) module.id};
    candidates = firstRunModuleCandidates(
      (await repository.moduleIndex()).entries,
      installed,
    );
  } catch (failure) {
    DiaryService.add('[模块] 首次启动提示读取仓库失败：$failure');
    return;
  }
  _offered = true;
  if (candidates.isEmpty || !context.mounted) {
    DiaryService.add('[模块] 首次启动提示跳过：候选 ${candidates.length} 个');
    return;
  }
  DiaryService.add('[模块] 首次启动提示：候选 ${candidates.length} 个');
  final epoch = store.profileEpoch;
  final message = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _FirstRunModulesDialog(
      repository: repository,
      store: store,
      entries: candidates,
      installed: installed,
      initial: defaultFirstRunSelection(candidates),
    ),
  );
  if (message == null || message.isEmpty || !context.mounted) return;
  if (store.profileEpoch != epoch) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

class _FirstRunModulesDialog extends StatefulWidget {
  const _FirstRunModulesDialog({
    required this.repository,
    required this.store,
    required this.entries,
    required this.installed,
    required this.initial,
  });
  final AppRepository repository;
  final LocalStore store;
  final List<ModuleIndexEntry> entries;
  final Set<String> installed;
  final Set<String> initial;

  @override
  State<_FirstRunModulesDialog> createState() => _FirstRunModulesDialogState();
}

class _FirstRunModulesDialogState extends State<_FirstRunModulesDialog> {
  late final _selected = {...widget.initial};
  var _installing = false;
  var _done = 0;
  var _total = 0;
  var _current = '';
  String? _error;
  ModuleCategory? _categoryFilter;

  /// 可以取消勾选的站源；内置站源固定勾选。
  List<ModuleIndexEntry> _selectableIn(Iterable<ModuleIndexEntry> entries) => [
    for (final entry in entries)
      if (!isLockedFirstRunEntry(entry)) entry,
  ];

  /// 确认时要安装的站源：内置的已经装好，跳过。
  List<ModuleIndexEntry> get _pending => [
    for (final entry in widget.entries)
      if (_selected.contains(entry.id) && !widget.installed.contains(entry.id))
        entry,
  ];

  void _toggle(ModuleIndexEntry entry) => setState(() {
    if (isLockedFirstRunEntry(entry)) return;
    if (!_selected.remove(entry.id)) _selected.add(entry.id);
  });

  void _toggleAll(List<ModuleIndexEntry> selectable, bool allSelected) =>
      setState(() {
        if (allSelected) {
          for (final entry in selectable) {
            _selected.remove(entry.id);
          }
        } else {
          _selected.addAll([for (final entry in selectable) entry.id]);
        }
      });

  Widget _picker(ThemeData theme, ColorScheme colors, double listHeight) {
    final error = _error;
    final groups = groupModulesByCategory(
      widget.entries,
      moduleCategoryOfEntry,
    );
    final sections = groups.length > 1;
    final counts = {
      for (final (category, group) in groups) category: group.length,
    };
    final selected = counts.containsKey(_categoryFilter)
        ? _categoryFilter
        : null;
    final visible = selected == null
        ? groups
        : [
            for (final (category, group) in groups)
              if (category == selected) (category, group),
          ];
    final selectable = _selectableIn([
      for (final (_, group) in visible) ...group,
    ]);
    final allSelected =
        selectable.isNotEmpty &&
        selectable.every((entry) => _selected.contains(entry.id));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr(
            '首次打开可以从在线仓库下载站源，这里只列出非限制级站源；标为「已内置」的站源随安装包提供，不能取消。之后可在 我的 › 模块 里继续安装。',
          ),
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
            height: 1.5,
          ),
        ),
        if (error != null) ...[
          const SizedBox(height: 8),
          Text(error, style: TextStyle(color: colors.error)),
        ],
        if (sections)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: CategoryFilterBar<ModuleCategory>(
              backgroundColor: colors.surfaceContainer,
              selected: selected,
              options: [
                CategoryFilterItem(null, tr('全部'), widget.entries.length),
                for (final (category, group) in groups)
                  CategoryFilterItem(
                    category,
                    moduleCategoryLabel(category),
                    group.length,
                  ),
              ],
              onSelected: (category) =>
                  setState(() => _categoryFilter = category),
            ),
          ),
        if (selectable.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: FocusRing(
              radius: 20,
              child: TextButton.icon(
                onPressed: () => _toggleAll(selectable, allSelected),
                icon: Icon(
                  allSelected
                      ? Icons.check_box_outline_blank_rounded
                      : Icons.select_all_rounded,
                ),
                label: Text(allSelected ? tr('取消全选') : tr('全选')),
              ),
            ),
          ),
        Flexible(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: listHeight),
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (category, group) in visible) ...[
                    if (sections)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
                        child: CategorySectionHeader(
                          title: moduleCategoryLabel(category),
                          count: group.length,
                        ),
                      ),
                    for (final entry in group) _row(entry, theme, colors),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _install() async {
    final chosen = _pending;
    if (chosen.isEmpty) {
      Navigator.pop(context);
      return;
    }
    final epoch = widget.store.profileEpoch;
    setState(() {
      _installing = true;
      _error = null;
      _done = 0;
      _total = chosen.length;
      _current = chosen.first.name;
    });
    try {
      final result = await installIndexedModules(
        widget.repository,
        widget.store,
        chosen,
        canContinue: () =>
            widget.store.profile.admin &&
            !widget.store.locked &&
            widget.store.profileEpoch == epoch,
        onProgress: (entry, done, total) {
          if (!mounted) return;
          setState(() {
            _done = done;
            _total = total;
            _current = entry.name;
          });
        },
      );
      if (mounted) Navigator.pop(context, result.message);
    } catch (failure) {
      if (!mounted) return;
      setState(() {
        _installing = false;
        _error = '$failure';
      });
    }
  }

  Widget _row(ModuleIndexEntry entry, ThemeData theme, ColorScheme colors) {
    final locked = isLockedFirstRunEntry(entry);
    final checked = locked || _selected.contains(entry.id);
    return FocusRing(
      radius: 12,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        focusColor: Colors.transparent,
        onTap: locked ? null : () => _toggle(entry),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 12, 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeFocus(
                child: Checkbox(
                  value: checked,
                  // 内置站源固定勾选：保持勾选颜色，点击不能取消。
                  onChanged: locked ? (_) {} : (_) => _toggle(entry),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            entry.version.isEmpty
                                ? entry.name
                                : '${entry.name} · ${entry.version}',
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        if (locked) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: colors.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              tr('已内置'),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(width: 6),
                        if (moduleHealthUnavailable(
                          widget.store.moduleHealth[entry.id],
                        )) ...[
                          const ModuleUnavailableBadge(),
                          const SizedBox(width: 6),
                        ],
                        ContentRatingBadge(adult: entry.adult, compact: true),
                      ],
                    ),
                    if (entry.requirements.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: ModuleRequirementBadges(
                          requirements: entry.requirements,
                        ),
                      ),
                    if (entry.description.isNotEmpty)
                      Text(
                        entry.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.4,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _progress(ThemeData theme, ColorScheme colors) {
    final total = _total == 0 ? widget.entries.length : _total;
    final current = _done + 1;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LinearProgressIndicator(value: total == 0 ? null : _done / total),
        const SizedBox(height: 16),
        Text(
          tr('正在下载 {0}（{1}/{2}）', [
            _current,
            current > total ? total : current,
            total,
          ]),
        ),
        const SizedBox(height: 8),
        Text(
          tr('下载完成后会自动启用，之后可在 我的 › 模块 里调整。'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
            height: 1.5,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final pending = _pending;
    final television = AppScope.of(context).television;
    final media = MediaQuery.sizeOf(context);
    final width = television
        ? (media.width - televisionInset * 2).clamp(360.0, 760.0).toDouble()
        : 520.0;
    final listHeight = (media.height * (television ? 0.44 : 0.5))
        .clamp(160.0, 380.0)
        .toDouble();
    return PopScope(
      canPop: !_installing,
      child: AlertDialog(
        insetPadding: EdgeInsets.symmetric(
          horizontal: television ? televisionInset : 40,
          vertical: 24,
        ),
        title: Text(tr('选择要下载的站源')),
        content: SizedBox(
          width: width,
          child: _installing
              ? _progress(theme, colors)
              : _picker(theme, colors, listHeight),
        ),
        actions: _installing
            ? null
            : [
                if (pending.isNotEmpty)
                  FocusRing(
                    radius: 20,
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(tr('跳过')),
                    ),
                  ),
                FocusRing(
                  radius: 20,
                  child: FilledButton(
                    autofocus: true,
                    onPressed: _install,
                    child: Text(
                      pending.isEmpty
                          ? tr('完成')
                          : tr('下载并安装 {0} 个站源', [pending.length]),
                    ),
                  ),
                ),
              ],
      ),
    );
  }
}
