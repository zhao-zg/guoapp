part of 'modules_page.dart';

extension _ModulesPageActions on _ModulesPageState {
  bool get _canProbe =>
      _store.profile.admin &&
      !_store.locked &&
      !_healthRunning &&
      (_modules?.any(_probeReady) ?? false);

  Widget? _probeButton() {
    if (_tabs.index != 0 || !_store.profile.admin || _store.locked) return null;
    final runner = _health;
    final label = runner != null && runner.running
        ? tr('检查中 {0}/{1}', [runner.done, runner.total])
        : tr('检测站源可用性');
    final onPressed = _canProbe ? _probeAll : null;
    if (AppScope.formFactorOf(context) == FormFactor.window) {
      return Tooltip(
        message: label,
        child: DesktopToolbarButton(
          onPressed: onPressed,
          horizontalPadding: 0,
          child: const Icon(Icons.network_check_rounded, size: 20),
        ),
      );
    }
    return BarButton(
      icon: Icons.network_check_rounded,
      tooltip: label,
      onPressed: onPressed,
    );
  }

  static bool _probeReady(SourceModule module) =>
      module.error.isEmpty && SourceSite.isAvailable(module.id);

  List<String> _probeSources([List<SourceModule>? modules]) => [
    for (final module in modules ?? _modules ?? const <SourceModule>[])
      if (_probeReady(module)) module.id,
  ];

  /// 打开模块页或装完模块后自动补测缺失/过期的记录，一次全部跑完，不阻塞界面。
  void _autoProbeHealth(List<SourceModule> modules) {
    if (!mounted) return;
    final sources = _probeSources(modules);
    if (sources.isEmpty) return;
    unawaited(_ensureHealth().run(sources));
  }

  Future<void> _probeAll() async {
    final sources = _probeSources();
    if (sources.isEmpty) return;
    final probed = await _ensureHealth().run(sources, force: true);
    if (!mounted || probed == 0) return;
    _show(tr('已重新检测 {0} 个站源的可用性', [probed]));
  }

  Future<void> _installPrepared(ModulePreparation prepared) =>
      switch (prepared) {
        PreparedModule(:final module) => _install(module),
        PreparedModulePack pack => _installPack(pack),
      };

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
}
