part of 'modules_page.dart';

extension _ModulesPageActions on _ModulesPageState {
  void _tabChanged() {
    if (!_tabs.indexIsChanging) _setState(() {});
  }

  bool get _canProbe =>
      _store.profile.admin &&
      !_store.locked &&
      !_healthRunning &&
      (_modules?.any(_probeReady) ?? false);

  static bool _probeReady(SourceModule module) =>
      module.error.isEmpty && SourceSite.isAvailable(module.id);

  List<String> _probeSources([List<SourceModule>? modules]) => [
    for (final module in modules ?? _modules ?? const <SourceModule>[])
      if (_probeReady(module)) module.id,
  ];

  /// 打开模块页或装完模块后自动补测缺失/过期的记录，数量有上限，不阻塞界面。
  void _autoProbeHealth(List<SourceModule> modules) {
    if (!mounted) return;
    final sources = _probeSources(modules);
    if (sources.isEmpty) return;
    unawaited(_ensureHealth().run(sources, limit: 24));
  }

  Future<void> _probeAll() async {
    final sources = _probeSources();
    if (sources.isEmpty) return;
    final probed = await _ensureHealth().run(sources, force: true);
    if (!mounted || probed == 0) return;
    _show(tr('已重新检测 {0} 个站源的可用性', [probed]));
  }

  Future<void> _refresh() async {
    try {
      final modules = await _repository.modules();
      if (mounted) {
        _setState(() {
          _modules = modules;
          _error = null;
          _revision++;
        });
        _autoProbeHealth(modules);
      }
    } catch (failure) {
      if (mounted) _setState(() => _error = '$failure');
    }
  }

  Future<void> _loadIndex() async {
    _setState(() {
      _index = null;
      _indexError = null;
    });
    try {
      final index = await _repository.moduleIndex();
      if (mounted) _setState(() => _index = index);
    } catch (failure) {
      if (mounted) _setState(() => _indexError = '$failure');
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
    _setState(() => _busy = true);
    try {
      await work();
    } catch (failure) {
      _show('$failure', kind: NoticeKind.error);
    } finally {
      if (mounted) _setState(() => _busy = false);
      await _refresh();
    }
  }

  Future<void> _installIndexed(ModuleIndexEntry entry) => _run(
    () async => _installPrepared(
      await _repository.prepareModule(
        indexed: entry.id,
        bundled: entry.bundled,
        category: entry.category,
      ),
    ),
  );

  Future<void> _installPrepared(ModulePreparation prepared) =>
      switch (prepared) {
        PreparedModule(:final module) => _install(module),
        PreparedModulePack pack => _installPack(pack),
      };

  Future<void> _install(SourceModule module) async {
    if (!mounted) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (_) => _ModuleDialog(module: module, install: true),
    );
    if (accepted != true) return;
    final warning = await _applyInstall(module);
    _show(
      warning ?? tr('{0} 已安装', [module.name]),
      kind: warning == null ? NoticeKind.success : NoticeKind.info,
    );
  }

  Future<String?> _applyInstall(SourceModule module) =>
      applyModuleInstall(_repository, _store, module);

  Future<void> _installPack(PreparedModulePack pack) async {
    final entries = [
      for (final module in pack.modules)
        if (module.error.isEmpty && module.id.isNotEmpty)
          ModuleIndexEntry(
            id: module.id,
            name: module.name,
            version: module.version,
            adult: module.adult,
          ),
    ];
    final broken = pack.modules.length - entries.length;
    if (entries.isEmpty) throw AppFailure(tr('安装包里没有可用的站源'));
    if (!mounted) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (_) => BatchInstallDialog(
        entries: entries,
        title: tr('安装 {0} 个站源？', [entries.length]),
        message: [
          tr('这是个包含 {0} 个站源的安装包，会一次全部安装并启用。', [entries.length]),
          if (broken > 0) tr('另有 {0} 个站源无法识别，会跳过。', [broken]),
        ].join(''),
      ),
    );
    if (accepted != true) return;
    final result = await applyModulePackInstall(_repository, _store, pack);
    _show(
      result.failures.isEmpty
          ? result.message
          : tr('{0}；可在「已安装」里查看失败原因', [result.message]),
      kind: result.failures.isEmpty ? NoticeKind.success : NoticeKind.info,
    );
  }

  Future<void> _installAll(List<ModuleIndexEntry> entries) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (_) => BatchInstallDialog(
        entries: entries,
        title: tr('安装 {0} 个站源？', [entries.length]),
        message: tr('这些站源会逐个安装并启用。'),
      ),
    );
    if (accepted != true) return;
    final epoch = _store.profileEpoch;
    await _run(
      () async => _show(
        (await installIndexedModules(
          _repository,
          _store,
          entries,
          canContinue: () =>
              _store.profile.admin &&
              !_store.locked &&
              _store.profileEpoch == epoch,
        )).message,
      ),
    );
  }

  Future<void> _installFile() => _run(() async {
    final PlatformFile? file;
    try {
      file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['zip'],
      );
    } on PlatformException catch (error) {
      if (error.code == 'explorer_not_found') {
        throw AppFailure(tr('当前设备没有系统文件管理器，请使用「局域网传输安装」或「输入下载地址」'));
      }
      rethrow;
    }
    if (file == null) return;
    var location = file.path;
    if (location == null) {
      final size = await file.length();
      if (size == null || size > 32 * 1024 * 1024) {
        throw AppFailure(tr('安装包过大或无法读取'));
      }
      location = path.join(
        (await getApplicationCacheDirectory()).path,
        'module-picked.zip',
      );
      await File(location).writeAsBytes(await file.readAsBytes());
    }
    await _installPrepared(await _repository.prepareModule(file: location));
  });

  Future<void> _installAddress() async {
    final address = await showDialog<String>(
      context: context,
      builder: (_) => const _AddressDialog(),
    );
    if (address == null || address.isEmpty) return;
    await _run(
      () async =>
          _installPrepared(await _repository.prepareModule(url: address)),
    );
  }

  Future<void> _installLan() async {
    final payload = await showLanTransferDialog(context);
    if (payload == null || !mounted) return;
    await _run(() async {
      switch (payload) {
        case LanModuleUrl(:final url):
          await _installPrepared(await _repository.prepareModule(url: url));
        case LanModuleFile(:final path):
          try {
            await _installPrepared(await _repository.prepareModule(file: path));
          } finally {
            try {
              await File(path).delete();
            } catch (_) {}
          }
      }
    });
  }

  Future<void> _uninstall(SourceModule module) async {
    if (await _confirmUninstall(module)) await _remove(module);
  }

  Future<bool> _confirmUninstall(SourceModule module) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('卸载 {0}？', [module.name])),
        content: Text(tr('该站源的追剧、观看记录和已下载视频会保留，但在重新安装前不再显示，正在下载的集会暂停。')),
        actions: [
          FocusRing(
            radius: 20,
            child: TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('取消')),
            ),
          ),
          FocusRing(
            radius: 20,
            child: FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('卸载')),
            ),
          ),
        ],
      ),
    );
    return accepted == true;
  }

  Future<void> _remove(SourceModule module) => _run(() async {
    if (_repository.supportsDownloads && SourceSite.isAvailable(module.id)) {
      await _repository.controlDownloads('pauseSource', id: module.id);
    }
    await _repository.uninstallModule(module.id);
    _show(tr('{0} 已卸载', [module.name]), kind: NoticeKind.success);
  });

  Future<void> _toggle(SourceModule module, bool value) {
    final repository = _repository;
    return saveSetting(context, () async {
      await _store.setSourceEnabled(module.id, value);
      if (!value && repository.supportsDownloads) {
        await repository.controlDownloads('pauseSource', id: module.id);
      }
    });
  }

  ValueChanged<bool>? _toggleFor(SourceModule module) =>
      _store.profile.admin &&
          module.error.isEmpty &&
          SourceSite.isAvailable(module.id)
      ? (value) => _toggle(module, value)
      : null;

  Future<void> _details(SourceModule module) => showDialog<void>(
    context: context,
    builder: (_) => _ModuleDialog(module: module, install: false),
  );

  Future<void> _menu(SourceModule module, ModuleIndexEntry? update) =>
      showDialog<void>(
        context: context,
        builder: (menu) => ListenableBuilder(
          listenable: _store,
          builder: (menu, _) {
            final enabled = _canInstall;
            return _ModuleMenu(
              module: module,
              update: update,
              enabled: _store.sourceEnabled(module.id),
              onToggle: _toggleFor(module),
              admin: _store.profile.admin,
              onUpdate: update != null && enabled
                  ? () {
                      Navigator.pop(menu);
                      _installIndexed(update);
                    }
                  : null,
              onUninstall: enabled
                  ? () async {
                      if (!await _confirmUninstall(module) || !menu.mounted) {
                        return;
                      }
                      Navigator.pop(menu);
                      await _remove(module);
                    }
                  : null,
            );
          },
        ),
      );

  Widget _list(List<Widget> children) => ListView.separated(
    padding: AppScope.of(context).television
        ? const EdgeInsets.fromLTRB(24, 8, televisionInset, 27)
        : const EdgeInsets.fromLTRB(16, 8, 16, 24),
    itemCount: children.length,
    itemBuilder: (_, index) => children[index],
    separatorBuilder: (_, _) => const SizedBox(height: 12),
  );

  ModuleCategory? _selectedCategory(Map<ModuleCategory, int> counts) =>
      counts.containsKey(_categoryFilter) ? _categoryFilter : null;

  Widget _categoryBar(Map<ModuleCategory, int> counts) {
    if (counts.length < 2) return const SizedBox.shrink();
    return Padding(
      padding: AppScope.of(context).television
          ? const EdgeInsets.fromLTRB(24, 4, televisionInset, 8)
          : const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: CategoryFilterBar<ModuleCategory>(
        selected: _selectedCategory(counts),
        options: [
          CategoryFilterItem(
            null,
            tr('全部'),
            counts.values.fold<int>(0, (sum, count) => sum + count),
          ),
          for (final category in ModuleCategory.values)
            if (counts[category] case final count?)
              CategoryFilterItem(
                category,
                moduleCategoryLabel(category),
                count,
              ),
        ],
        onSelected: (category) => _setState(() => _categoryFilter = category),
      ),
    );
  }

  Future<void> _reorder(List<SourceModule> modules, int from, int to) async {
    final ids = [for (final module in modules) module.id];
    ids.insert(to, ids.removeAt(from));
    _setState(() => _moving = ids);
    await saveSetting(context, () => _store.setSourceOrder(ids));
    if (mounted) _setState(() => _moving = null);
  }

  Widget _reorderable(
    List<SourceModule> modules,
    List<Widget> header,
    Widget Function(SourceModule) card,
  ) => ReorderableListView(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
    buildDefaultDragHandles: false,
    header: header.isEmpty
        ? null
        : Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(spacing: 12, children: header),
          ),
    onReorderItem: (from, to) => _reorder(modules, from, to),
    proxyDecorator: (child, _, animation) => ScaleTransition(
      scale: Tween(begin: 1.0, end: 1.03).animate(animation),
      child: Material(type: MaterialType.transparency, child: child),
    ),
    children: [
      for (final (index, module) in modules.indexed)
        ReorderableDelayedDragStartListener(
          key: ValueKey(module.id),
          index: index,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: card(module),
          ),
        ),
    ],
  );
}
