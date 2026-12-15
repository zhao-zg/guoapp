part of '../../core_bridge.dart';

mixin _SourceAccountRepository on _NativeRepositoryBase {
  @override
  Future<bool> sourceDevices(String source, {bool register = false}) async =>
      (await _call({
        'action': BridgeAction.sourceDevices,
        'source': source,
        if (register) 'command': 'register',
      }))['ready'] ==
      true;

  void _sourceAccountPermission() {
    if (access != null && (access!.locked || !access!.profile.admin)) {
      throw AppFailure(tr('仅管理员可登录或退出站源账号'));
    }
  }

  @override
  Future<SourceAccount> sourceAccount(String source) async =>
      SourceAccount.fromJson(
        await _call({'action': BridgeAction.sourceAccount, 'source': source}),
      );

  @override
  Future<SliderCaptcha> sourceAccountCaptcha(String source) async {
    _sourceAccountPermission();
    return SliderCaptcha.fromJson(
      await _call({
        'action': BridgeAction.sourceAccount,
        'source': source,
        'command': 'captcha',
      }),
    );
  }

  @override
  Future<SourceAccount> sourceAccountLogin(
    String source,
    Map<String, Object?> payload,
  ) async {
    _sourceAccountPermission();
    return SourceAccount.fromJson(
      await _call({
        'action': BridgeAction.sourceAccount,
        'source': source,
        'command': 'login',
        'account': payload,
      }),
    );
  }

  @override
  Future<SourceAccount> sourceAccountLogout(String source) async {
    _sourceAccountPermission();
    return SourceAccount.fromJson(
      await _call({
        'action': BridgeAction.sourceAccount,
        'source': source,
        'command': 'logout',
      }),
    );
  }

  @override
  Future<String> installId() async =>
      (await _call({'action': BridgeAction.installId}))['id'] as String? ?? '';

  final _guestLogins = <String, Future<SourceAccount>>{};

  @override
  Future<SourceAccount> ensureGuestSourceAccount(String source) async {
    _sourceAccountPermission();
    final pending = _guestLogins[source];
    if (pending != null) return pending;
    late final Future<SourceAccount> future;
    future = _ensureGuestSourceAccount(source).whenComplete(() {
      if (identical(_guestLogins[source], future)) {
        _guestLogins.remove(source);
      }
    });
    _guestLogins[source] = future;
    return future;
  }

  Future<SourceAccount> _ensureGuestSourceAccount(String source) async {
    final current = await sourceAccount(source);
    if (current.loggedIn || !current.guest) return current;
    final id = (await installId()).trim();
    if (!_hex32Pattern.hasMatch(id)) {
      throw AppFailure(tr('设备号无效'));
    }
    final sliderCaptcha = current.usesSliderCaptcha;
    try {
      final registered = await _guestAccount(
        source,
        'register',
        id,
        sliderCaptcha: sliderCaptcha,
      );
      if (registered.loggedIn) return registered;
    } catch (failure) {
      if (!_guestAccountExists(failure)) rethrow;
    }
    return _guestAccount(source, 'login', id, sliderCaptcha: sliderCaptcha);
  }

  Future<SourceAccount> _guestAccount(
    String source,
    String command,
    String id, {
    required bool sliderCaptcha,
  }) async {
    if (!sliderCaptcha) {
      return SourceAccount.fromJson(
        await _call({
          'action': BridgeAction.sourceAccount,
          'source': source,
          'command': command,
          'account': {'identifier': id, 'password': id},
        }),
      );
    }
    final scene = command == 'register' ? 'register' : 'login';
    for (var attempt = 0; attempt < 3; attempt++) {
      final captcha = await _guestCaptcha(source, scene);
      final track = await solveSliderCaptcha(captcha);
      try {
        return SourceAccount.fromJson(
          await _call({
            'action': BridgeAction.sourceAccount,
            'source': source,
            'command': command,
            'account': {
              'identifier': id,
              'password': id,
              'captchaId': captcha.id,
              'track': track.toJson(),
            },
          }),
        );
      } catch (failure) {
        if (attempt == 2 || !_guestCaptchaFailure(failure)) rethrow;
      }
    }
    throw AppFailure(tr('安全验证失败'));
  }

  Future<SliderCaptcha> _guestCaptcha(String source, String scene) async =>
      SliderCaptcha.fromJson(
        await _call({
          'action': BridgeAction.sourceAccount,
          'source': source,
          'command': 'captcha',
          'account': {'scene': scene},
        }),
      );

  bool _guestCaptchaFailure(Object failure) {
    final message = '$failure';
    return message.contains('安全验证') || message.contains('验证码');
  }

  bool _guestAccountExists(Object failure) {
    final message = '$failure';
    return message.contains('已存在') ||
        message.contains('已注册') ||
        message.contains('重复') ||
        message.contains('占用');
  }
}
