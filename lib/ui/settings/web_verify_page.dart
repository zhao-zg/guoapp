import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/app_language.dart';
import '../../features/bridge/core_bridge.dart';
import '../../core/models.dart';
import '../../features/sources/web_verify.dart';
import '../app_scope.dart';
import 'web_verify_chrome.dart';

class WebVerifyPage extends StatefulWidget {
  const WebVerifyPage({
    super.key,
    required this.source,
    required this.host,
    this.url = '',
  });

  final String source;
  final String host;
  final String url;

  @override
  State<WebVerifyPage> createState() => _WebVerifyPageState();
}

class _WebVerifyPageState extends State<WebVerifyPage> {
  WebViewController? _controller;
  bool _loading = true;
  bool _busy = false;
  bool _blocked = false;
  String _error = '';
  bool _started = false;

  AppRepository get _repository => AppScope.of(context).repository;

  Uri get _origin => Uri.parse('https://${widget.host}/');

  Uri get _startUri {
    final raw = widget.url.trim();
    if (raw.isEmpty) return _origin;
    final uri = Uri.tryParse(raw);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return _origin;
    return uri;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started || !webVerifySupported) return;
    _started = true;
    _open();
  }

  Future<void> _open() async {
    var agent = '';
    try {
      agent = await _repository.webVerifyUserAgent(widget.source);
    } catch (_) {}
    if (!mounted) return;
    final controller = WebViewController();
    if (agent.isNotEmpty) {
      await controller.setUserAgent(agent);
    }
    if (!mounted) return;
    controller
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) {
              setState(() {
                _loading = true;
                _error = '';
              });
            }
          },
          onPageFinished: (_) {
            if (!mounted) return;
            setState(() => _loading = false);
            _detectBlock();
          },
          onWebResourceError: (error) {
            if (!mounted || error.isForMainFrame != true) return;
            setState(() {
              _loading = false;
              _error = error.description;
            });
          },
        ),
      )
      ..loadRequest(_startUri);
    setState(() => _controller = controller);
  }

  Future<void> _detectBlock() async {
    final controller = _controller;
    if (controller == null) return;
    var text = '';
    try {
      text =
          '${await controller.runJavaScriptReturningResult('((document.title||"")+" "+((document.body&&document.body.innerText)||"").slice(0,600))')}';
    } catch (_) {
      return;
    }
    final blocked = RegExp(
      r'why have i been blocked|sorry, you have been blocked|error 1020|you are unable to access|access denied',
      caseSensitive: false,
    ).hasMatch(text);
    if (!mounted || blocked == _blocked) return;
    setState(() {
      _blocked = blocked;
      _error = blocked
          ? tr('站点直接拒绝了当前网络（Cloudflare 1020），这不是人机验证，请更换网络或代理后刷新重试。')
          : '';
    });
  }

  Future<void> _reload() async {
    setState(() {
      _error = '';
      _blocked = false;
      _loading = true;
    });
    await _controller?.reload();
  }

  Future<void> _finish() async {
    final controller = _controller;
    if (controller == null || _busy || _blocked) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final cookies = await WebViewCookieManager().getCookies(domain: _origin);
      final cookie = webVerifyCookieHeader([
        for (final item in cookies) (name: item.name, value: item.value),
      ]);
      if (cookie.isEmpty) {
        throw AppFailure(tr('没有取到验证后的 Cookie，请在上面的页面里完成验证再试'));
      }
      final userAgent = await controller.getUserAgent() ?? '';
      await _repository.webVerifyRegister(
        source: widget.source,
        host: widget.host,
        cookie: cookie,
        userAgent: userAgent,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error is AppFailure ? error.message : '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = SourceSite.byId(widget.source).name;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _blocked ? tr('{0} · 无法访问', [name]) : tr('{0} · 人机验证', [name]),
        ),
        actions: [
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: !webVerifySupported
                ? const WebVerifyUnsupported()
                : _controller == null
                ? const Center(child: CircularProgressIndicator())
                : WebViewWidget(controller: _controller!),
          ),
          WebVerifyFooter(
            error: _error,
            blocked: _blocked,
            busy: _busy,
            controllerReady: _controller != null,
            onReload: _reload,
            onFinish: _finish,
          ),
        ],
      ),
    );
  }
}
