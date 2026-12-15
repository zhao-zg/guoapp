part of '../../core_bridge.dart';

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
  Future<ModuleStore> moduleIndex() async {
    _adminPermission();
    final result = await _call({'action': BridgeAction.moduleIndex});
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
  Future<ModulePreparation> prepareModule({
    String file = '',
    String url = '',
    String indexed = '',
    bool bundled = false,
  }) async {
    _adminPermission();
    final result = await _call({
      'action': BridgeAction.prepareModule,
      'file': file,
      'url': url,
      'source': indexed,
      'bundled': bundled,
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
  Future<String> installModule(String token) async {
    _adminPermission();
    final result = await _call({
      'action': BridgeAction.installModule,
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
  Future<bool> updateBundledModules() async {
    final result = await _call({'action': BridgeAction.updateBundledModules});
    if (result['updated'] == true) {
      _installSources(result['sources']);
      return true;
    }
    return false;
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

  @override
  Future<List<SourceVerification>> webVerifyStatus() async {
    final result = await _call({'action': BridgeAction.webVerifyStatus});
    return [
      for (final row in result['items'] as List? ?? const [])
        SourceVerification.fromJson(Map<String, dynamic>.from(row as Map)),
    ];
  }

  @override
  Future<void> webVerifyRegister({
    required String source,
    required String host,
    required String cookie,
    String userAgent = '',
  }) async {
    _adminPermission();
    await _call({
      'action': BridgeAction.webVerifyRegister,
      'source': source,
      'host': host,
      'cookie': cookie,
      'userAgent': userAgent,
    });
  }

  @override
  Future<void> webVerifyClear(String source) async {
    _adminPermission();
    await _call({'action': BridgeAction.webVerifyClear, 'source': source});
  }
}
