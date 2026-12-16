import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../../features/bridge/core_bridge.dart';
import '../../core/models.dart';
import '../app_scope.dart';
import '../settings/web_verify_page.dart';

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
  if (match != null) return match.group(0)!;
  for (final site in SourceSite.allValues) {
    if (site.id != source) continue;
    final login = Uri.tryParse(site.loginUrl);
    if (login != null && login.host.isNotEmpty) return login.host;
  }
  return '';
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
  final go = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(tr('需要人机验证')),
      content: Text(tr('{0} 要求完成人机验证后才能继续读取内容。', [host])),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(false),
          child: Text(tr('稍后')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialog).pop(true),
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
  return verified == true;
}
