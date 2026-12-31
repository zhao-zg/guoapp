part of 'core_bridge.dart';

mixin _ModulesRepository on _NativeRepositoryBase {
  @override
  Future<List<SourceModule>> modules() async {
    _adminPermission();
    final result = await _call({'action': BridgeAction.modules});
    return [
      for (final row in result['items'] as List? ?? const [])
        SourceModule.fromJson(Map<String, dynamic>.from(row as Map)),
    ];
  }

  @override
  Future<ModuleStore> moduleIndex({String indexUrl = ''}) async {
    _adminPermission();
    final result = await _call({
      'action': BridgeAction.moduleIndex,
      if (indexUrl.isNotEmpty) 'indexUrl': indexUrl,
    });
    return ModuleStore(
      [
        for (final row in result['items'] as List? ?? const [])
          ModuleIndexEntry.fromJson(Map<String, dynamic>.from(row as Map)),
      ],
      warning: result['warning'] as String? ?? '',
      repository: result['repository'] == null
          ? null
          : ModuleRepository.fromJson(
              Map<String, dynamic>.from(result['repository'] as Map),
            ),
    );
  }

  @override
  Future<ModuleProbeResult> probeModule(
    String source, {
    bool deep = false,
  }) async {
    final result = await _call({
      'action': BridgeAction.moduleProbe,
      'source': source,
      if (deep) 'deep': true,
    });
    return ModuleProbeResult.fromJson({
      ...result,
      if ((result['source'] as String? ?? '').isEmpty) 'source': source,
    });
  }

  @override
  Future<ModulePreparation> prepareModule({
    String file = '',
    String url = '',
    String indexed = '',
    String indexUrl = '',
    String revision = '',
    bool bundled = false,
    String category = '',
  }) async {
    _adminPermission();
    final result = await _call({
      'action': BridgeAction.prepareModule,
      'file': file,
      'url': url,
      'source': indexed,
      if (indexUrl.isNotEmpty) 'indexUrl': indexUrl,
      if (revision.isNotEmpty) 'revision': revision,
      'bundled': bundled,
      if (category.isNotEmpty) 'category': category,
    });
    if (result['pack'] == true) {
      return PreparedModulePack(result['token'] as String? ?? '', [
        for (final row in result['modules'] as List? ?? const [])
          ModulePackEntry.fromJson(Map<String, dynamic>.from(row as Map)),
      ]);
    }
    return PreparedModule(SourceModule.fromJson(result));
  }

  @override
  Future<String> installModule(
    String token, {
    bool allowSourceChange = false,
  }) async {
    _adminPermission();
    final result = await _call({
      'action': BridgeAction.installModule,
      if (allowSourceChange) 'allowSourceChange': true,
      'token': token,
    });
    _installSources(result['sources']);
    return result['source'] as String;
  }

  @override
  Future<ModulePackResult> installModulePack(String token) async {
    _adminPermission();
    final result = await _call({
      'action': BridgeAction.installModulePack,
      'token': token,
    });
    _installSources(result['sources']);
    return ModulePackResult.fromJson(result);
  }

  @override
  Future<void> uninstallModule(String id) async {
    _adminPermission();
    final result = await _call({
      'action': BridgeAction.uninstallModule,
      'source': id,
    });
    _installSources(result['sources']);
  }

  @override
  Future<List<BundledUpdate>> updateBundledModules() async {
    final result = await _call({'action': BridgeAction.updateBundledModules});
    if (result['updated'] == true) _installSources(result['sources']);
    if (result['items'] case final List items) {
      return [
        for (final row in items)
          BundledUpdate(
            row['id'] as String,
            row['status'] as String,
            row['version'] as String? ?? '',
          ),
      ];
    }
    return [
      BundledUpdate(
        result['id'] as String? ?? '',
        result['updated'] == true ? 'updated' : 'unknown',
        result['version'] as String? ?? '',
      ),
    ];
  }

  @override
  Future<ModuleRepository> moduleRepository() async {
    _adminPermission();
    final result = await _call({'action': BridgeAction.moduleRepository});
    return ModuleRepository.fromJson(result);
  }

  @override
  Future<ModuleRepository> switchModuleRepository(String url) async {
    _adminPermission();
    final result = await _call({
      'action': BridgeAction.switchModuleRepository,
      'url': url,
    });
    return ModuleRepository.fromJson(result);
  }

  @override
  Future<ModuleRepository> forgetModuleRepository(String url) async {
    _adminPermission();
    final result = await _call({
      'action': BridgeAction.forgetModuleRepository,
      'url': url,
    });
    return ModuleRepository.fromJson(result);
  }
}
