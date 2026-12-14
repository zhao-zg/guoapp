import 'package:flutter/material.dart';

import 'app_language.dart';
import 'core_bridge.dart';
import 'ui/app_scope.dart';
import 'ui/settings/web_verify_page.dart';

final RegExp _hostPattern = RegExp(r'([a-z0-9-]+\.)+[a-z]{2,}');

Future<String> readerVerifyHost(
  AppRepository repository,
  String source,
  String message,
) async {
  try {
    final items = await repository.webVerifyStatus();
    for (final item in items) {
      if (item.source == source && item.host.isNotEmpty) return item.host;
    }
  } catch (_) {}
  final match = _hostPattern.firstMatch(message.toLowerCase());
  return match?.group(0) ?? '';
}

Future<bool> promptReaderVerify(
  BuildContext context,
  String source,
  String message,
) async {
  final repository = AppScope.of(context).repository;
  final host = await readerVerifyHost(repository, source, message);
  if (!context.mounted) return false;
  if (host.isEmpty) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(tr('没有识别到需要验证的域名'))));
    return false;
  }
  final verified = await Navigator.of(context).push<bool>(
    MaterialPageRoute<bool>(
      builder: (_) => WebVerifyPage(source: source, host: host),
    ),
  );
  return verified == true;
}
