import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../subscription.dart';
import '../app_scope.dart';
import '../widgets/form_text_field.dart';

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
        if (status.url.isNotEmpty && _controller.text.trim().isEmpty) {
          _controller.text = status.url;
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = _describe(error));
    }
  }

  Future<void> _run(Future<SubscriptionStatus> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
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
                  tr('填 FongMi / TVBox 的订阅地址，导入纯接口站源；jar 与 JS 规则站源会列出但跳过。'),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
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
                if (_error.isNotEmpty)
                  Text(
                    _error,
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
              ],
            ),
          ),
        ),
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

  Future<void> _import() =>
      _run(() => _repository.subscriptionImport(_controller.text.trim()));

  Future<void> _refresh() => _run(_repository.subscriptionRefresh);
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
