import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../../features/bridge/core_bridge.dart';
import '../../features/sources/module_category.dart';
import '../../features/sources/source_account.dart';
import '../../core/models.dart';
import '../../features/sources/web_verify.dart';
import '../app_scope.dart';
import '../widgets/category_filter.dart';
import '../widgets/form_text_field.dart';
import 'source_register.dart';
import 'web_verify_page.dart';

class SourceAccessPage extends StatefulWidget {
  const SourceAccessPage({super.key});

  @override
  State<SourceAccessPage> createState() => _SourceAccessPageState();
}

class _SourceAccessPageState extends State<SourceAccessPage> {
  final _editors = <String, Map<String, TextEditingController>>{};
  final _toggles = <String, Map<String, bool>>{};
  final _saving = <String>{};
  String _error = '';
  ModuleCategory? _categoryFilter;

  AppRepository get _repository => AppScope.of(context).repository;

  List<SourceSite> get _sites => [
    for (final site in SourceSite.allValues)
      if (site.needsLogin ||
          site.settingSchema.isNotEmpty ||
          site.settings.isNotEmpty)
        site,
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

  SourceSetting _fallbackSetting(String key, Object? value) => SourceSetting(
    id: key,
    label: key,
    type: value is bool
        ? 'toggle'
        : value is num
        ? 'number'
        : 'text',
    defaultValue: value,
  );

  List<SourceSetting> _settings(SourceSite site) {
    final schema = site.settingSchema;
    if (schema.isEmpty) {
      return [
        for (final entry in site.settings.entries)
          _fallbackSetting(entry.key, entry.value),
      ];
    }
    final declared = <String>{};
    final settings = <SourceSetting>[];
    for (final setting in schema) {
      if (!site.settings.containsKey(setting.id)) continue;
      declared.add(setting.id);
      settings.add(setting);
    }
    for (final entry in site.settings.entries) {
      if (declared.contains(entry.key)) continue;
      settings.add(_fallbackSetting(entry.key, entry.value));
    }
    return settings;
  }

  TextEditingController _controller(SourceSite site, SourceSetting setting) =>
      (_editors[site.id] ??= {})[setting.id] ??= TextEditingController(
        text: '${site.settings[setting.id] ?? setting.defaultValue ?? ''}',
      );

  bool _storedToggle(SourceSite site, SourceSetting setting) {
    final value = site.settings[setting.id];
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) return value.trim().toLowerCase() == 'true';
    return setting.defaultValue == true;
  }

  bool _toggleValue(SourceSite site, SourceSetting setting) =>
      (_toggles[site.id] ?? const <String, bool>{})[setting.id] ??
      _storedToggle(site, setting);

  void _setToggle(SourceSite site, SourceSetting setting, bool value) {
    setState(() => (_toggles[site.id] ??= {})[setting.id] = value);
  }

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
        builder: (_) =>
            WebVerifyPage(source: site.id, host: host, url: site.loginUrl),
      ),
    );
    if (done == true && mounted) setState(() => _error = '');
  }

  Future<void> _save(SourceSite site) async {
    final values = <String, Object?>{};
    for (final setting in _settings(site)) {
      values[setting.id] = setting.toggle
          ? _toggleValue(site, setting)
          : _parse(site.settings[setting.id], _controller(site, setting).text);
    }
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
    final groups = groupModulesByCategory(sites, moduleCategoryOfSite);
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
    return Scaffold(
      appBar: AppBar(title: Text(tr('站源登录与参数'))),
      body: Column(
        children: [
          if (sections)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: CategoryFilterBar<ModuleCategory>(
                selected: selected,
                options: [
                  CategoryFilterItem(null, tr('全部'), sites.length),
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
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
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
                if (sites.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(tr('没有需要登录或配置的站源。')),
                  )
                else
                  for (final (category, group) in visible) ...[
                    if (sections)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
                        child: CategorySectionHeader(
                          title: moduleCategoryLabel(category),
                          count: group.length,
                        ),
                      ),
                    for (final site in group)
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
                              if (_settings(site).isNotEmpty)
                                tr('{0} 项参数', [_settings(site).length]),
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
                                  if (validAccountRegisterUrl(site.registerUrl))
                                    ListTile(
                                      contentPadding: EdgeInsets.zero,
                                      title: Text(tr('没有账号？在浏览器中注册')),
                                      subtitle: Text(site.registerUrl),
                                      trailing: const Icon(
                                        Icons.open_in_new_rounded,
                                      ),
                                      onTap: () => openSourceRegisterUrl(
                                        context,
                                        site.registerUrl,
                                      ),
                                    ),
                                  for (final setting in _settings(site))
                                    Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: setting.toggle
                                          ? SwitchListTile(
                                              contentPadding: EdgeInsets.zero,
                                              title: Text(setting.title),
                                              subtitle:
                                                  setting.description.isEmpty
                                                  ? null
                                                  : Text(setting.description),
                                              value: _toggleValue(
                                                site,
                                                setting,
                                              ),
                                              onChanged: (value) => _setToggle(
                                                site,
                                                setting,
                                                value,
                                              ),
                                            )
                                          : FormTextField(
                                              controller: _controller(
                                                site,
                                                setting,
                                              ),
                                              obscure: setting.secret,
                                              url: setting.type == 'url',
                                              multiline: setting.multiline,
                                              decoration: InputDecoration(
                                                labelText: setting.title,
                                                hintText:
                                                    setting.placeholder.isEmpty
                                                    ? '${setting.defaultValue ?? ''}'
                                                    : setting.placeholder,
                                                helperText:
                                                    setting.description.isEmpty
                                                    ? null
                                                    : setting.description,
                                                helperMaxLines: 2,
                                              ),
                                            ),
                                    ),
                                  if (_settings(site).isNotEmpty)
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
              ],
            ),
          ),
        ],
      ),
    );
  }
}
