import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_language.dart';
import '../../features/sources/source_account.dart';

Future<void> openSourceRegisterUrl(BuildContext context, String url) async {
  if (!validAccountRegisterUrl(url)) return;
  final target = url.trim();
  final opened = await launchUrl(
    Uri.parse(target),
    mode: LaunchMode.externalApplication,
  ).catchError((_) => false);
  if (opened) return;
  await Clipboard.setData(ClipboardData(text: target));
  if (!context.mounted) return;
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(tr('无法打开浏览器，链接已复制'))));
}
