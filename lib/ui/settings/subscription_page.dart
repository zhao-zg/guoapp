import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../subscription.dart';
import '../app_scope.dart';
import '../widgets/form_text_field.dart';

const _officialSubscriptionUrl =
    'https://cdn.jsdelivr.net/gh/zhao-zg/index@main/subscriptions/cms.json';
const _officialSubscriptionRawUrl =
    'https://raw.githubusercontent.com/zhao-zg/index/main/subscriptions/cms.json';

class SubscriptionPage extends StatefulWidget {
  const SubscriptionPage({super.key});

  @override
  State<SubscriptionPage> createState() => _SubscriptionPageState();
}

class _SubscriptionPageState extends State<SubscriptionPage> {
  final _controller = TextEditingController();
  SubscriptionStatus _status = const SubscriptionStatus();
  String _error = '';
  bool _busy = false;
  String _busyLabel = '';
  bool _loaded = false;

  AppRepository get _repository => AppScope.of(context).repository;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    _load();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String _describe(Object error) =>
      error is AppFailure ? error.message : '$error';

  Future<void> _load() async {
    try {
      final status = await _repository.subscriptionStatus();
      if (!mounted) return;
      setState(() {
        _status = status;
        if (_controller.text.trim().isEmpty) {
          final recent = status.url.isNotEmpty
              ? status.url
              : (status.history.isNotEmpty ? status.history.first.url : '');
          if (recent.isNotEmpty) _controller.text = recent;
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = _describe(error));
    }
  }

  Future<void> _run(
    Future<SubscriptionStatus> Function() action, {
    String label = '正在处理…',
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyLabel = label;
      _error = '';
    });
    try {
      final status = await action();
      if (!mounted) return;
      setState(() => _status = status);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = _describe(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clear() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyLabel = '正在清除订阅…';
      _error = '';
    });
    try {
      await _repository.subscriptionClear();
      if (!mounted) return;
      setState(() => _status = const SubscriptionStatus());
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = _describe(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('订阅站源'))),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                Text(
                  tr(
                    '填 FongMi / TVBox 的订阅地址，导入纯接口站源；jar 与 JS 规则站源会列出但跳过。导入时会检测接口可用性，不可用的站源会跳过。',
                  ),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                _OfficialEntry(busy: _busy, onTap: _importOfficial),
                FormTextField(
                  controller: _controller,
                  url: true,
                  enabled: !_busy,
                  decoration: InputDecoration(
                    labelText: tr('订阅地址'),
                    hintText: 'https://…/config.json',
                  ),
                  onSubmitted: (_) => _import(),
                ),
                Row(
                  spacing: 12,
                  children: [
                    FilledButton(
                      onPressed: _busy ? null : _import,
                      child: Text(tr('导入')),
                    ),
                    TextButton(
                      onPressed: _busy || !_status.active ? null : _refresh,
                      child: Text(tr('刷新')),
                    ),
                    TextButton(
                      onPressed: _busy || !_status.active ? null : _clear,
                      child: Text(tr('清除订阅')),
                    ),
                  ],
                ),
                if (_busy)
                  Row(
                    spacing: 8,
                    children: [
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      Expanded(
                        child: Text(
                          tr(_busyLabel),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                if (_error.isNotEmpty)
                  Text(
                    _error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (_status.history.isNotEmpty) ...[
          const SizedBox(height: 12),
          _Section(
            title: tr('历史订阅'),
            children: [
              for (final entry in _status.history)
                ListTile(
                  dense: true,
                  enabled: !_busy,
                  onTap: _busy || entry.current
                      ? null
                      : () => _switch(entry.url),
                  leading: Icon(
                    entry.current
                        ? Icons.check_circle_outline
                        : Icons.history_rounded,
                  ),
                  title: Text(
                    entry.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        tr('可用 {0} 个 · 跳过 {1} 个 · 更新于 {2}', [
                          entry.supportedCount,
                          entry.skippedCount,
                          entry.updatedAt.isEmpty ? tr('未知') : entry.updatedAt,
                        ]),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                  isThreeLine: true,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (entry.current)
                        Text(
                          tr('当前'),
                          style: Theme.of(context).textTheme.bodyMedium,
                        )
                      else
                        TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: Size.zero,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: _busy ? null : () => _switch(entry.url),
                          child: Text(tr('切换')),
                        ),
                      IconButton(
                        tooltip: tr('删除'),
                        onPressed: _busy ? null : () => _forget(entry.url),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
        if (_status.active) ...[
          const SizedBox(height: 12),
          _Summary(status: _status),
        ],
        if (_status.supported.isNotEmpty) ...[
          const SizedBox(height: 12),
          _Section(
            title: tr('已导入 {0} 个站源', [_status.supported.length]),
            children: [
              for (final site in _status.supported)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.check_circle_outline),
                  title: Text(site.label),
                  subtitle: Text('${site.kindLabel} · ${site.api}'),
                ),
            ],
          ),
        ],
        if (_status.skipped.isNotEmpty) ...[
          const SizedBox(height: 12),
          _Section(
            title: tr('跳过 {0} 个站源', [_status.skipped.length]),
            children: [
              for (final site in _status.skipped)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.block_outlined),
                  title: Text(site.label),
                  subtitle: Text('${site.kindLabel} · ${site.reason}'),
                ),
            ],
          ),
        ],
      ],
    ),
  );

  Future<void> _import() => _run(
    () => _repository.subscriptionImport(_controller.text.trim()),
    label: '正在导入并检测站源，请稍候…',
  );

  Future<void> _importOfficial() {
    _controller.text = _officialSubscriptionUrl;
    return _run(() async {
      try {
        return await _repository.subscriptionImport(_officialSubscriptionUrl);
      } on AppFailure {
        return _repository.subscriptionImport(_officialSubscriptionRawUrl);
      }
    }, label: '正在导入并检测站源，请稍候…');
  }

  Future<void> _refresh() =>
      _run(_repository.subscriptionRefresh, label: '正在导入并检测站源，请稍候…');

  Future<void> _switch(String url) => _run(() async {
    final status = await _repository.subscriptionSwitch(url);
    _controller.text = status.url;
    return status;
  }, label: '正在切换订阅…');

  Future<void> _forget(String url) => _run(() async {
    final status = await _repository.subscriptionForget(url);
    if (!status.active) _controller.clear();
    return status;
  }, label: '正在删除订阅…');
}

class _OfficialEntry extends StatelessWidget {
  const _OfficialEntry({required this.busy, required this.onTap});

  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(12);
    return Material(
      color: scheme.primaryContainer.withValues(alpha: 0.45),
      borderRadius: radius,
      child: InkWell(
        onTap: busy ? null : onTap,
        borderRadius: radius,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            spacing: 10,
            children: [
              Icon(Icons.verified_outlined, color: scheme.primary, size: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      tr('官方采集订阅'),
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    Text(
                      tr('项目维护的接口订阅，导入时自动检测可用性'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              Text(tr('导入'), style: TextStyle(color: scheme.primary)),
            ],
          ),
        ),
      ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.status});

  final SubscriptionStatus status;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Text(tr('当前订阅'), style: Theme.of(context).textTheme.titleMedium),
          Text(status.url, style: Theme.of(context).textTheme.bodySmall),
          Text(
            tr('可用 {0} 个 · 跳过 {1} 个 · 更新于 {2}', [
              status.supportedCount,
              status.skippedCount,
              status.updatedAt.isEmpty ? tr('未知') : status.updatedAt,
            ]),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ],
      ),
    ),
  );
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(title, style: Theme.of(context).textTheme.titleMedium),
        ),
        ...children,
        const SizedBox(height: 8),
      ],
    ),
  );
}
