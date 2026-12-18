import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../../features/bridge/core_bridge.dart';
import '../../core/models.dart';
import '../../features/sources/module_category.dart';
import '../../features/sources/web_verify.dart';
import '../app_scope.dart';
import '../widgets/choice_panel.dart';
import '../widgets/form_text_field.dart';
import '../widgets/focus_ring.dart';
import 'web_verify_page.dart';

class SourceVerifyPage extends StatefulWidget {
  const SourceVerifyPage({super.key});

  @override
  State<SourceVerifyPage> createState() => _SourceVerifyPageState();
}

class _SourceVerifyPageState extends State<SourceVerifyPage> {
  final _host = TextEditingController();
  List<SourceVerification> _items = const [];
  String _source = '';
  String _error = '';
  bool _loading = true;
  bool _loaded = false;

  AppRepository get _repository => AppScope.of(context).repository;

  List<SourceSite> get _sources => SourceSite.values;

  Future<void> _pickSource() async {
    final groups = groupModulesByCategory(_sources, moduleCategoryOfSite);
    final picked = await showChoicePanel<String>(
      context: context,
      title: tr('站源'),
      options: [
        for (final (category, group) in groups)
          for (final site in group)
            ChoiceOption(
              site.id,
              site.name,
              group: moduleCategoryLabel(category),
              adult: site.adult,
            ),
      ],
      selected: _source.isEmpty ? null : _source,
      grid: ChoiceGrid.sources,
    );
    if (picked != null && mounted) setState(() => _source = picked);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    _source = _sources.isEmpty ? '' : _sources.first.id;
    _load();
  }

  @override
  void dispose() {
    _host.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final items = await _repository.webVerifyStatus();
      if (!mounted) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error is AppFailure ? error.message : '$error';
      });
    }
  }

  Future<void> _verify(String source, String host) async {
    if (source.isEmpty || host.isEmpty) {
      setState(() => _error = tr('先选站源并填域名'));
      return;
    }
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => WebVerifyPage(source: source, host: host),
      ),
    );
    if (done == true) await _load();
  }

  Future<void> _clear(String source) async {
    try {
      await _repository.webVerifyClear(source);
      await _load();
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error is AppFailure ? error.message : '$error');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('站源人机验证'))),
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (!webVerifySupported)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      tr('当前平台不支持应用内验证，请在 Android / iOS / macOS 上完成。'),
                    ),
                  ),
                ),
              if (_error.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    _error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 12,
                    children: [
                      Text(
                        tr('站源返回 Cloudflare 验证页时会自动记在这里；也可以手动选站源、填域名再验证。'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      FocusRing(
                        radius: 8,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: _pickSource,
                          child: InputDecorator(
                            decoration: InputDecoration(labelText: tr('站源')),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _source.isEmpty
                                        ? tr('选择站源')
                                        : SourceSite.byId(_source).name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const Icon(Icons.arrow_drop_down),
                              ],
                            ),
                          ),
                        ),
                      ),
                      FormTextField(
                        controller: _host,
                        decoration: InputDecoration(
                          labelText: tr('验证域名'),
                          hintText: 'www.example.com',
                        ),
                      ),
                      FilledButton(
                        onPressed: webVerifySupported
                            ? () => _verify(_source, _host.text.trim())
                            : null,
                        child: Text(tr('开始验证')),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (_items.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    tr('还没有记录。站源需要验证时，打开一次该站源就会出现在这里。'),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                )
              else
                for (final item in _items)
                  Card(
                    child: ListTile(
                      leading: Icon(
                        item.verified
                            ? Icons.verified_user
                            : Icons.gpp_maybe_outlined,
                      ),
                      title: Text(SourceSite.byId(item.source).name),
                      subtitle: Text(
                        [
                          item.host,
                          if (item.verified) tr('已验证') else tr('需要验证'),
                        ].join(' · '),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            onPressed: webVerifySupported
                                ? () => _verify(item.source, item.host)
                                : null,
                            child: Text(tr('验证')),
                          ),
                          IconButton(
                            tooltip: tr('清除'),
                            onPressed: () => _clear(item.source),
                            icon: const Icon(Icons.delete_outline),
                          ),
                        ],
                      ),
                    ),
                  ),
            ],
          ),
  );
}
