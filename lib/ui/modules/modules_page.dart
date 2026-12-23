import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../../core/app_language.dart';
import '../../features/bridge/core_bridge.dart';
import '../../features/sync/lan_module_server.dart';
import '../../features/storage/local_store.dart';
import '../../features/sources/module_category.dart';
import '../../features/sources/module_health_runner.dart';
import '../../features/sources/module_probe.dart';
import '../../core/models.dart';
import '../../features/sources/source_account.dart';
import '../../features/sources/source_modules.dart';
import '../app_scope.dart';
import '../settings/settings_rows.dart';
import '../settings/source_access_page.dart';
import '../settings/source_verify_page.dart';
import 'lan_transfer_dialog.dart';
import 'module_health_views.dart';
import 'module_install.dart';
import 'module_repository_page.dart';
import '../settings/source_account_view.dart';
import '../widgets/bar_button.dart';
import '../widgets/category_filter.dart';
import '../widgets/content_rating_badge.dart';
import '../widgets/focus_ring.dart';
import '../widgets/form_text_field.dart';
import '../widgets/group_card.dart';
import '../widgets/notice_bar.dart';

part 'modules_page_actions.dart';
part 'modules_page_widgets.dart';
part 'modules_page_details.dart';

class ModulesPage extends StatefulWidget {
  const ModulesPage({super.key, required this.store});
  final LocalStore store;

  @override
  State<ModulesPage> createState() => _ModulesPageState();
}

ModuleIndexEntry? _updateFor(SourceModule module, ModuleIndexEntry? entry) =>
    entry != null &&
        module.error.isEmpty &&
        isNewerModuleVersion(entry.version, module.version)
    ? entry
    : null;

Map<String, String> _missingSources(
  LocalStore store,
  AppRepository repository,
) {
  final records = store.missingSourceRecords();
  final downloads = repository.missingSourceDownloads();
  final sources = {
    ...records.follows.keys,
    ...records.history.keys,
    ...downloads.keys,
  }.toList()..sort();
  String describe(String source) => [
    if (records.follows[source] case final count?) tr('追剧 {0} 部', [count]),
    if (records.history[source] case final count?) tr('观看记录 {0} 条', [count]),
    if (downloads[source] case final count?) tr('下载 {0} 集', [count]),
  ].join(tr('，'));
  return {for (final source in sources) source: describe(source)};
}

List<SourceModule> _arranged(List<SourceModule> modules, List<String> order) {
  final byId = {for (final module in modules) module.id: module};
  return [for (final id in order) ?byId.remove(id), ...byId.values];
}

List<String> get _tabLabels => [tr('已安装'), tr('在线仓库'), tr('内置'), tr('手动')];

class _ModulesPageState extends State<ModulesPage>
    with SingleTickerProviderStateMixin {
  void _setState(VoidCallback fn) => setState(fn);
  late final _tabs = TabController(length: _tabLabels.length, vsync: this)
    ..addListener(_tabChanged);
  List<SourceModule>? _modules;
  List<String>? _moving;
  String? _error;
  ModuleStore? _index;
  String? _indexError;
  bool _busy = false;
  var _revision = 0;
  final _groupsScope = FocusScopeNode(
    debugLabel: 'modules-groups',
    traversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
  );
  final _detailScope = FocusScopeNode(
    debugLabel: 'modules-detail',
    traversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
  );
  final _groupFocus = [for (final _ in _tabLabels) FocusNode()];
  var _detailFocused = false;
  ModuleCategory? _categoryFilter;
  ModuleHealthRunner? _health;

  LocalStore get _store => widget.store;

  AppRepository get _repository => AppScope.of(context).repository;

  bool get _canInstall => _store.profile.admin && !_store.locked && !_busy;

  bool get _healthRunning => _health?.running ?? false;

  ModuleHealthRunner _ensureHealth() {
    final existing = _health;
    if (existing != null) return existing;
    final runner = ModuleHealthRunner(repository: _repository, store: _store)
      ..addListener(_healthChanged);
    return _health = runner;
  }

  void _healthChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ensureHealth();
      _refresh();
      _loadIndex();
    });
  }

  @override
  void dispose() {
    _health?.removeListener(_healthChanged);
    _health?.dispose();
    _tabs.dispose();
    _groupsScope.dispose();
    _detailScope.dispose();
    for (final node in _groupFocus) {
      node.dispose();
    }
    super.dispose();
  }

  Widget _installedTab() {
    final modules = switch (_modules) {
      final loaded? => _arranged([
        for (final module in loaded)
          if (_store.adultContent || !module.adult) module,
      ], _moving ?? [for (final site in SourceSite.allValues) site.id]),
      null => null,
    };
    final enabled = _canInstall;
    final latest = <String, ModuleIndexEntry>{};
    for (final entry in _index?.entries ?? const <ModuleIndexEntry>[]) {
      final current = latest[entry.id];
      if (current == null ||
          isNewerModuleVersion(entry.version, current.version)) {
        latest[entry.id] = entry;
      }
    }
    Widget card(SourceModule module) => _InstalledCard(
      key: ValueKey(module.id),
      module: module,
      update: _updateFor(module, latest[module.id]),
      enabled: _store.sourceEnabled(module.id),
      health: _store.moduleHealth[module.id],
      probing: _health?.isProbing(module.id) ?? false,
      requirements: moduleSiteRequirements(SourceSite.byId(module.id)),
      onToggle: _toggleFor(module),
      admin: _store.profile.admin,
      revision: _revision,
      onDetails: AppScope.of(context).television
          ? () => _menu(module, _updateFor(module, latest[module.id]))
          : () => _details(module),
      onUpdate: enabled ? () => _installIndexed(latest[module.id]!) : null,
      onUninstall: enabled ? () => _uninstall(module) : null,
    );
    final counts = countModulesByCategory(
      modules ?? const <SourceModule>[],
      moduleCategoryOfModule,
    );
    final selected = _selectedCategory(counts);
    final visible = selected == null || modules == null
        ? modules
        : [
            for (final module in modules)
              if (moduleCategoryOfModule(module) == selected) module,
          ];
    final draggable =
        _store.profile.admin &&
        !_store.locked &&
        !AppScope.of(context).television;
    final header = [
      if (_error case final error?) _Note(error),
      if (selected != null && draggable && (visible?.length ?? 0) > 1)
        _Note(tr('分类筛选下不支持拖动排序')),
    ];
    final body =
        draggable && selected == null && visible != null && visible.length > 1
        ? _reorderable(visible, header, card)
        : _list([
            ...header,
            if (visible == null && _error == null)
              const _Loading()
            else if (visible != null && visible.isEmpty)
              _Note(
                selected == null
                    ? tr('还没有安装模块。站源以模块的形式提供，可以从在线仓库、内置或手动安装。')
                    : tr('该分类下没有模块'),
              )
            else if (visible != null)
              for (final module in visible) card(module),
          ]);
    return Column(
      children: [
        _categoryBar(counts),
        Expanded(child: body),
      ],
    );
  }

  Widget _catalogTab({required bool bundled}) {
    final enabled = _canInstall;
    final installed = {for (final module in _modules ?? const []) module.id};
    final missing = _missingSources(_store, _repository);
    final warning = bundled ? '' : _index?.warning ?? '';
    final listed = [
      for (final entry in _index?.entries ?? const <ModuleIndexEntry>[])
        if (entry.bundled == bundled && (_store.adultContent || !entry.adult))
          entry,
    ];
    final entries =
        [
          for (final entry in listed)
            if (!installed.contains(entry.id)) entry,
        ]..sort(
          (a, b) => (missing.containsKey(a.id) ? 0 : 1).compareTo(
            missing.containsKey(b.id) ? 0 : 1,
          ),
        );
    final counts = countModulesByCategory(entries, moduleCategoryOfEntry);
    final selected = _selectedCategory(counts);
    final visible = selected == null
        ? entries
        : [
            for (final entry in entries)
              if (moduleCategoryOfEntry(entry) == selected) entry,
          ];
    final groups = groupModulesByCategory(visible, moduleCategoryOfEntry);
    final repository = bundled ? null : _index?.repository;
    return Column(
      children: [
        _categoryBar(counts),
        Expanded(
          child: _list([
            if (warning.isNotEmpty) _Note(warning),
            if (repository != null)
              SettingsCard(
                children: [
                  SettingsTile(
                    icon: Icons.cloud_outlined,
                    title: tr('在线仓库'),
                    subtitle: repository.official ? tr('官方仓库') : repository.url,
                    value: repository.count > 0 ? '${repository.count}' : null,
                    onTap: _openRepository,
                  ),
                ],
              ),
            if (!bundled && entries.isNotEmpty)
              SettingsCard(
                children: [
                  SettingsTile(
                    icon: Icons.download_rounded,
                    title: tr('安装全部站源'),
                    subtitle: tr('在线仓库里还有 {0} 个未安装', [entries.length]),
                    enabled: enabled,
                    onTap: enabled ? () => _installAll(entries) : null,
                  ),
                ],
              ),
            if (_indexError ?? _error case final error?)
              _Note(error)
            else if (_index == null || _modules == null)
              const _Loading()
            else if (listed.isEmpty && warning.isEmpty)
              _Note(bundled ? tr('这个安装包没有内置模块。') : tr('仓库里还没有模块。'))
            else if (entries.isEmpty && listed.isNotEmpty)
              _Note(bundled ? tr('内置模块都已安装。') : tr('仓库里的模块都已安装。'))
            else if (visible.isEmpty)
              _Note(tr('该分类下没有模块'))
            else
              for (final (category, group) in groups) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                  child: CategorySectionHeader(
                    title: moduleCategoryLabel(category),
                    count: group.length,
                    trailing: enabled
                        ? FocusRing(
                            radius: 20,
                            child: TextButton.icon(
                              onPressed: () => _installAll(group),
                              icon: const Icon(
                                Icons.download_rounded,
                                size: 18,
                              ),
                              label: Text(tr('安装这一组')),
                            ),
                          )
                        : null,
                  ),
                ),
                for (final entry in group)
                  _IndexCard(
                    entry: entry,
                    records: missing[entry.id],
                    requirements: entry.requirements,
                    health: _store.moduleHealth[entry.id],
                    onInstall: enabled ? () => _installIndexed(entry) : null,
                  ),
              ],
          ]),
        ),
      ],
    );
  }

  Widget _manualTab() {
    final enabled = _canInstall;
    return _list([
      GroupCard(
        children: [
          SettingsTile(
            title: tr('选择本地文件'),
            enabled: enabled,
            onTap: enabled ? _installFile : null,
          ),
        ],
      ),
      GroupCard(
        children: [
          SettingsTile(
            title: tr('输入下载地址'),
            enabled: enabled,
            onTap: enabled ? _installAddress : null,
          ),
        ],
      ),
      GroupCard(
        children: [
          SettingsTile(
            title: tr('局域网传输安装'),
            subtitle: tr('同一局域网下扫码发送地址或上传 .zip 安装包'),
            enabled: enabled,
            onTap: enabled ? _installLan : null,
          ),
        ],
      ),
    ]);
  }

  Future<void> _openSourceAccess() => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const SourceAccessPage()));

  Widget _accessButton() => BarButton(
    icon: Icons.key_outlined,
    tooltip: tr('站源登录与参数'),
    onPressed: _openSourceAccess,
  );

  Widget _probeButton() => BarButton(
    icon: Icons.network_check_rounded,
    tooltip: tr('检测站源可用性'),
    onPressed: _canProbe ? _probeAll : null,
  );

  Widget _verifyButton() => BarButton(
    icon: Icons.verified_user_outlined,
    tooltip: tr('站源人机验证'),
    onPressed: _openSourceVerify,
  );

  Future<void> _openSourceVerify() => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const SourceVerifyPage()));

  Future<void> _openRepository() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ModuleRepositoryPage(
        repository: _index?.repository,
        onChanged: _loadIndex,
      ),
    ),
  );

  Widget? _refreshButton() => _tabs.index == 1
      ? BarButton(
          icon: Icons.refresh_rounded,
          tooltip: tr('刷新'),
          onPressed: _index == null && _indexError == null ? null : _loadIndex,
        )
      : null;

  Widget _tabBar() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: TabBar(
      controller: _tabs,
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      labelStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
      unselectedLabelStyle: const TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w500,
      ),
      tabs: [for (final label in _tabLabels) Tab(text: label)],
    ),
  );

  Widget _body() => Column(
    children: [
      if (_busy || _healthRunning) const LinearProgressIndicator(),
      Expanded(
        child: TabBarView(
          controller: _tabs,
          children: [
            _installedTab(),
            _catalogTab(bundled: false),
            _catalogTab(bundled: true),
            _manualTab(),
          ],
        ),
      ),
    ],
  );

  Widget _content() => switch (_tabs.index) {
    0 => _installedTab(),
    1 => _catalogTab(bundled: false),
    2 => _catalogTab(bundled: true),
    _ => _manualTab(),
  };

  void _select(int index) => _tabs.index = index;

  FocusNode? _detailTarget({required bool resume}) {
    final last = _detailScope.focusedChild;
    if (resume && last != null && last.canRequestFocus) return last;
    final first = FocusTraversalGroup.of(
      context,
    ).findFirstFocus(_detailScope, ignoreCurrentFocus: true);
    return first == _detailScope ? null : first;
  }

  KeyEventResult _onGroupsKey(KeyEvent event) {
    if (event is KeyUpEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    final target = _detailTarget(resume: true);
    if (target == null) return KeyEventResult.ignored;
    revealFocus(target);
    return KeyEventResult.handled;
  }

  KeyEventResult _onDetailKey(KeyEvent event) {
    if (event is KeyUpEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowLeft) {
      return KeyEventResult.ignored;
    }
    final focus = FocusManager.instance.primaryFocus;
    if (focus != null && focus.focusInDirection(TraversalDirection.left)) {
      return KeyEventResult.handled;
    }
    revealFocus(_groupFocus[_tabs.index]);
    return KeyEventResult.handled;
  }

  Widget _groupList() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(televisionInset, 27, 12, 0),
        child: SizedBox(
          height: 48,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(
                tr('模块'),
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ),
      ),
      Expanded(
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(televisionInset, 4, 16, 27),
            children: [
              for (final (index, label) in _tabLabels.indexed)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: SettingsGroupItem(
                    label: label,
                    selected: index == _tabs.index,
                    focusNode: _groupFocus[index],
                    autofocus: index == _tabs.index,
                    onTap: () => _select(index),
                    onFocus: () => _select(index),
                  ),
                ),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _detail() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 27, televisionInset, 0),
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    _tabLabels[_tabs.index],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              _verifyButton(),
              _accessButton(),
              _probeButton(),
              ?_refreshButton(),
            ],
          ),
        ),
      ),
      if (_busy || _healthRunning) const LinearProgressIndicator(),
      Expanded(
        child: KeyedSubtree(key: ValueKey(_tabs.index), child: _content()),
      ),
    ],
  );

  Widget _television() => PopScope(
    canPop: !_detailFocused,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) revealFocus(_groupFocus[_tabs.index]);
    },
    child: Scaffold(
      body: SafeArea(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 280,
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (_, event) => _onGroupsKey(event),
                child: FocusScope(node: _groupsScope, child: _groupList()),
              ),
            ),
            Expanded(
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onFocusChange: (focused) =>
                    setState(() => _detailFocused = focused),
                onKeyEvent: (_, event) => _onDetailKey(event),
                child: FocusScope(node: _detailScope, child: _detail()),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _store,
    builder: (context, _) => AppScope.of(context).television
        ? _television()
        : Scaffold(
            appBar: AppBar(
              title: Text(tr('模块')),
              actions: [
                _verifyButton(),
                _accessButton(),
                _probeButton(),
                ?_refreshButton(),
                const SizedBox(width: 8),
              ],
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(48),
                child: _tabBar(),
              ),
            ),
            body: _body(),
          ),
  );
}
