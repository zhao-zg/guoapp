import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../../features/bridge/core_bridge.dart';
import '../../features/sources/source_modules.dart';
import '../app_scope.dart';
import '../settings/settings_rows.dart';
import '../widgets/focus_ring.dart';
import '../widgets/form_text_field.dart';
import '../widgets/group_card.dart';
import '../widgets/notice_bar.dart';

class ModuleRepositoryPage extends StatefulWidget {
  const ModuleRepositoryPage({super.key, this.repository, this.onChanged});
  final ModuleRepository? repository;
  final VoidCallback? onChanged;

  @override
  State<ModuleRepositoryPage> createState() => _ModuleRepositoryPageState();
}

class _ModuleRepositoryPageState extends State<ModuleRepositoryPage> {
  late ModuleRepository? _repository = widget.repository;
  String? _error;
  bool _busy = false;

  AppRepository get _bridge => AppScope.of(context).repository;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    try {
      final repository = await _bridge.moduleRepository();
      if (mounted) {
        setState(() {
          _repository = repository;
          _error = null;
        });
      }
    } catch (failure) {
      if (mounted) setState(() => _error = '$failure');
    }
  }

  void _show(String message, {NoticeKind kind = NoticeKind.info}) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(noticeBar(message, kind: kind));
    }
  }

  Future<void> _run(Future<void> Function() work) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await work();
    } catch (failure) {
      _show('$failure', kind: NoticeKind.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _switchTo(String url) => _run(() async {
    final repository = await _bridge.switchModuleRepository(url);
    if (!mounted) return;
    setState(() {
      _repository = repository;
      _error = null;
    });
    _show(tr('已切换到 {0}', [repository.label]), kind: NoticeKind.success);
    widget.onChanged?.call();
  });

  Future<void> _forget(String url) => _run(() async {
    final repository = await _bridge.forgetModuleRepository(url);
    if (!mounted) return;
    setState(() {
      _repository = repository;
      _error = null;
    });
    _show(tr('已移除仓库记录'), kind: NoticeKind.success);
    widget.onChanged?.call();
  });

  Future<void> _add() async {
    final url = await showDialog<String>(
      context: context,
      builder: (_) => const _RepositoryAddressDialog(),
    );
    if (url == null || url.isEmpty) return;
    await _switchTo(url);
  }

  static String _time(String raw) {
    final parsed = DateTime.tryParse(raw)?.toLocal();
    if (parsed == null) return raw;
    String two(int value) => value.toString().padLeft(2, '0');
    return '${parsed.year}-${two(parsed.month)}-${two(parsed.day)} '
        '${two(parsed.hour)}:${two(parsed.minute)}';
  }

  String _summary(ModuleRepository repository) => [
    if (repository.official) tr('官方仓库') else repository.url,
    if (repository.count > 0) tr('在线仓库里有 {0} 个模块', [repository.count]),
    if (repository.updatedAt.isNotEmpty)
      tr('更新于 {0}', [_time(repository.updatedAt)]),
  ].join('\n');

  Widget _current(ModuleRepository repository) => SettingsCard(
    children: [
      SettingsTile(
        icon: Icons.cloud_outlined,
        title: tr('当前仓库'),
        subtitle: _summary(repository),
      ),
    ],
  );

  Widget _history(ModuleRepository repository) {
    final records = repository.history;
    if (records.isEmpty) {
      return _Note(tr('还没有其他仓库，先添加一个索引地址'));
    }
    return SettingsCard(
      children: [
        for (final record in records)
          _HistoryTile(
            record: record,
            current: record.url == repository.url,
            busy: _busy,
            onSwitch: () => _switchTo(record.url),
            onForget: () => _forget(record.url),
          ),
      ],
    );
  }

  Widget _body() {
    final repository = _repository;
    return Column(
      children: [
        if (_busy) const LinearProgressIndicator(),
        Expanded(
          child: ListView(
            padding: AppScope.of(context).television
                ? const EdgeInsets.fromLTRB(24, 8, televisionInset, 27)
                : const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              if (_error case final error?)
                _Note(error)
              else if (repository == null)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else ...[
                _Note(tr('在线仓库说明')),
                const SizedBox(height: 12),
                _current(repository),
                const SizedBox(height: 12),
                SectionHeader(
                  title: tr('切换仓库'),
                  action: tr('添加'),
                  onAction: _busy ? null : _add,
                ),
                _history(repository),
              ],
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('在线仓库'))),
    body: _body(),
  );
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({
    required this.record,
    required this.current,
    required this.busy,
    required this.onSwitch,
    required this.onForget,
  });
  final ModuleRepositoryRecord record;
  final bool current;
  final bool busy;
  final VoidCallback onSwitch;
  final VoidCallback onForget;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label = record.url.isEmpty ? tr('官方仓库') : record.url;
    final meta = [
      if (record.count > 0) tr('在线仓库里有 {0} 个模块', [record.count]),
      if (record.updatedAt.isNotEmpty)
        tr('更新于 {0}', [_ModuleRepositoryPageState._time(record.updatedAt)]),
    ].join(' · ');
    return SettingsTile(
      title: label,
      subtitle: meta.isEmpty ? null : meta,
      enabled: !busy,
      onTap: current || busy ? null : onSwitch,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (current)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Icon(Icons.check_circle_rounded, color: colors.primary),
            )
          else ...[
            FocusRing(
              radius: 20,
              child: TextButton(
                onPressed: busy ? null : onSwitch,
                child: Text(tr('切换')),
              ),
            ),
            FocusRing(
              radius: 20,
              child: IconButton(
                tooltip: tr('删除'),
                onPressed: busy ? null : onForget,
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RepositoryAddressDialog extends StatefulWidget {
  const _RepositoryAddressDialog();

  @override
  State<_RepositoryAddressDialog> createState() =>
      _RepositoryAddressDialogState();
}

class _RepositoryAddressDialogState extends State<_RepositoryAddressDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.pop(context, _controller.text.trim());

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('添加在线仓库')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        FormTextField(
          controller: _controller,
          autofocus: true,
          url: true,
          decoration: const InputDecoration(
            hintText:
                'https://raw.githubusercontent.com/<owner>/<repo>/<branch>/index.json',
          ),
          onSubmitted: (_) => _submit(),
        ),
        Text(
          tr('仓库地址说明'),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ),
    actions: [
      FocusRing(
        radius: 20,
        child: TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
      ),
      FocusRing(
        radius: 20,
        child: FilledButton(onPressed: _submit, child: Text(tr('切换仓库'))),
      ),
    ],
  );
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        height: 1.6,
      ),
    ),
  );
}
