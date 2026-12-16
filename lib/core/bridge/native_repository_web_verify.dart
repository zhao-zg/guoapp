part of '../../core_bridge.dart';

mixin _WebVerifyRepository on _NativeRepositoryBase {
  @override
  Future<List<SourceVerification>> webVerifyStatus() async {
    final result = await _call({'action': BridgeAction.webVerifyStatus});
    return [
      for (final row in result['items'] as List? ?? const [])
        SourceVerification.fromJson(Map<String, dynamic>.from(row as Map)),
    ];
  }

  @override
  Future<String> webVerifyUserAgent(String source) async {
    final result = await _call({
      'action': BridgeAction.webVerifyUserAgent,
      'source': source,
    });
    return result['userAgent'] as String? ?? '';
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
