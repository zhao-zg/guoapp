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
  static final _pending = <String, Future<bool>>{};

  static void bind(GlobalKey<NavigatorState>? navigatorKey) {
    _navigatorKey = navigatorKey;
  }

  static Future<bool> verify(
    AppRepository repository,
    String source,
    String message,
  ) {
    if (source.isEmpty || !needsSourceVerify(message)) {
      return Future.value(false);
    }
    final pending = _pending[source];
    if (pending != null) return pending;
    final future = _show(repository, source, message);
    _pending[source] = future;
    unawaited(
      future.whenComplete(() {
        if (identical(_pending[source], future)) _pending.remove(source);
      }),
    );
    return future;
  }

  static Future<bool> _show(
    AppRepository repository,
    String source,
    String message,
  ) async {
    try {
      final context = _navigatorKey?.currentState?.overlay?.context;
      if (context == null) return false;
      final host = await readerVerifyHost(repository, source, message);
      if (!context.mounted) return false;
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
      if (go != true || !context.mounted) return false;
      final verified = await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(
          builder: (_) => WebVerifyPage(source: source, host: host),
        ),
      );
      return verified == true && context.mounted;
    } catch (_) {
      return false;
    }
  }
}
