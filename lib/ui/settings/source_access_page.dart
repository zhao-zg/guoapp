import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../models.dart';
import '../../web_verify.dart';
import '../app_scope.dart';
import '../widgets/form_text_field.dart';
import 'web_verify_page.dart';

class SourceAccessPage extends StatefulWidget {
  const SourceAccessPage({super.key});

  @override
  State<SourceAccessPage> createState() => _SourceAccessPageState();
}

class _SourceAccessPageState extends State<SourceAccessPage> {
  final _editors = <String, Map<String, TextEditingController>>{};
  final _saving = <String>{};
  String _error = '';

  AppRepository get _repository => AppScope.of(context).repository;

  List<SourceSite> get _sites => [
    for (final site in SourceSite.allValues)
      if (site.needsLogin || site.settings.isNotEmpty) site,
  ];

  @override
  void dispose() {
    for (final editors in _editors.values) {
      for (final controller in editors.values) {
        controller.dispose();
      }
    }
    super.dispose();
  }

  TextEditingController _controller(SourceSite site, String key) =>
      (_editors[site.id] ??= {})[key] ??= TextEditingController(
        text: '${site.settings[key] ?? ''}',
      );

  Object? _parse(Object? original, String raw) {
    if (original is num) return num.tryParse(raw) ?? original;
    if (original is bool) return raw.trim().toLowerCase() == 'true';
    return raw;
  }

  Future<void> _openLogin(SourceSite site) async {
    final host = Uri.tryParse(site.loginUrl)?.host ?? '';
    if (host.isEmpty) {
      setState(() => _error = tr('登录地址无效'));
      return;
    }
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => WebVerifyPage(source: site.id, host: host),
      ),
    );
    if (done == true && mounted) setState(() => _error = '');
  }

  Future<void> _save(SourceSite site) async {
    final editors = _editors[site.id] ?? const {};
    final values = <String, Object?>{
      for (final entry in editors.entries)
        entry.key: _parse(site.settings[entry.key], entry.value.text),
    };
    setState(() {
      _saving.add(site.id);
      _error = '';
    });
    try {
      await _repository.saveModuleSettings(site.id, values);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('已保存，重新打开站源生效'))));
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error is AppFailure ? error.message : '$error');
    } finally {
      if (mounted) setState(() => _saving.remove(site.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final sites = _sites;
    return Scaffold(
      appBar: AppBar(title: Text(tr('站源登录与参数'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          if (_error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                _error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (sites.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(tr('没有需要登录或配置的站源。')),
            )
          else
            for (final site in sites)
              Card(
                child: ExpansionTile(
                  leading: Icon(
                    site.needsLogin
                        ? Icons.key_outlined
                        : Icons.tune_rounded,
                  ),
                  title: Text(site.name),
                  subtitle: Text(
                    [
                      if (site.needsLogin) tr('需要登录'),
                      if (site.loginSaveMode == 'auto') tr('自动保存登录'),
                      if (site.browserFetch) tr('需要浏览器取数'),
                      if (site.settings.isNotEmpty)
                        tr('{0} 项参数', [site.settings.length]),
                    ].join(' · '),
                  ),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (site.needsLogin)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(tr('在应用内登录该站源')),
                              subtitle: Text(
                                webVerifySupported
                                    ? site.loginUrl
                                    : tr('当前平台不支持应用内登录'),
                              ),
                              trailing: FilledButton(
                                onPressed: webVerifySupported
                                    ? () => _openLogin(site)
                                    : null,
                                child: Text(tr('登录')),
                              ),
                            ),
                          for (final key in site.settings.keys)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: FormTextField(
                                controller: _controller(site, key),
                                decoration: InputDecoration(
                                  labelText: key,
                                  hintText: '${site.settings[key] ?? ''}',
                                ),
                              ),
                            ),
                          if (site.settings.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: FilledButton(
                                onPressed: _saving.contains(site.id)
                                    ? null
                                    : () => _save(site),
                                child: Text(
                                  _saving.contains(site.id)
                                      ? tr('保存中…')
                                      : tr('保存参数'),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}
