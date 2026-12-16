import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../../features/bridge/core_bridge.dart';
import 'reader_verify.dart';
import '../settings/web_verify_page.dart';

final RegExp _verifyHints = RegExp(
  r'人机验证|浏览器验证|访问验证|Cloudflare|Just a moment|Error 1020|验证后重试',
  caseSensitive: false,
);

final RegExp _blockHints = RegExp(
  r'拒绝访问|拒绝当前网络|拒绝(?:了)?当前请求|1020|Why have I been blocked|Sorry, you have been blocked|you have been blocked',
  caseSensitive: false,
);

bool needsSourceVerify(String message) =>
    !_blockHints.hasMatch(message) && _verifyHints.hasMatch(message);

class SourceVerifyGate {
  static GlobalKey<NavigatorState>? _navigatorKey;
  static String _pending = '';
  static DateTime? _pendingAt;

  static void bind(GlobalKey<NavigatorState>? navigatorKey) {
    _navigatorKey = navigatorKey;
  }

  static void report(AppRepository repository, String source, String message) {
    if (source.isEmpty || !needsSourceVerify(message)) return;
    final key = '$source\u0000$message';
    final at = _pendingAt;
    if (key == _pending &&
        at != null &&
        DateTime.now().difference(at) < const Duration(seconds: 20)) {
      return;
    }
    _pending = key;
    _pendingAt = DateTime.now();
    unawaited(_show(repository, source, message));
  }

  static Future<void> _show(
    AppRepository repository,
    String source,
    String message,
  ) async {
    final context = _navigatorKey?.currentState?.overlay?.context;
    if (context == null) return;
    final host = await readerVerifyHost(repository, source, message);
    if (!context.mounted) return;
    final go = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('需要人机验证')),
        content: Text(
          host.isEmpty
              ? tr('该站源要求完成人机验证后才能继续读取内容。')
              : tr('{0} 要求完成人机验证后才能继续读取内容。', [host]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: Text(tr('稍后')),
          ),
          FilledButton(
            onPressed: host.isEmpty
                ? null
                : () => Navigator.of(dialog).pop(true),
            child: Text(tr('去验证')),
          ),
        ],
      ),
    );
    if (go != true || !context.mounted) return;
    final verified = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => WebVerifyPage(source: source, host: host),
      ),
    );
    if (verified != true || !context.mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(tr('验证完成，请重试'))));
  }
}
