import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../models.dart';
import '../../web_verify.dart';
import '../app_scope.dart';

class WebVerifyPage extends StatefulWidget {
  const WebVerifyPage({super.key, required this.source, required this.host});

  final String source;
  final String host;

  @override
  State<WebVerifyPage> createState() => _WebVerifyPageState();
}

class _WebVerifyPageState extends State<WebVerifyPage> {
  WebViewController? _controller;
  bool _loading = true;
  bool _busy = false;
  bool _blocked = false;
  String _error = '';

  AppRepository get _repository => AppScope.of(context).repository;

  Uri get _origin => Uri.parse('https://${widget.host}/');

  @override
  void initState() {
    super.initState();
    if (!webVerifySupported) return;
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() => _loading = true);
          },
          onPageFinished: (_) {
            if (!mounted) return;
            setState(() => _loading = false);
            _detectBlock();
          },
          onWebResourceError: (error) {
            if (!mounted) return;
            setState(() {
              _loading = false;
              _error = error.description;
            });
          },
        ),
      )
      ..loadRequest(_origin);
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
    if (controller == null || _busy) return;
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
        title: Text(tr('{0} · 人机验证', [name])),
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
            child: _controller == null
                ? _unsupported(context)
                : WebViewWidget(controller: _controller!),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  Text(
                    tr('这类站源需要过一次人机验证。验证通过后点下面的按钮，cookie 只保存在本机并只用于该站源。'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (_error.isNotEmpty)
                    Text(
                      _error,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  if (_blocked)
                    OutlinedButton(
                      onPressed: _busy ? null : _reload,
                      child: Text(tr('刷新页面')),
                    ),
                  FilledButton(
                    onPressed: _busy || _controller == null ? null : _finish,
                    child: Text(_busy ? tr('正在保存…') : tr('我已完成验证')),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _unsupported(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        tr('当前平台不支持应用内验证，请在手机或桌面端（Android / iOS / macOS）完成。'),
        textAlign: TextAlign.center,
      ),
    ),
  );
}
