import 'package:flutter/material.dart';

import '../../core/app_language.dart';

void showPlaybackSaveFailed(BuildContext context) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(tr('播放偏好未能保存，请重试'))));
}

Future<void> changePlaybackPreference(
  BuildContext context,
  Future<void> Function() change,
) async {
  try {
    await change();
  } catch (_) {
    if (!context.mounted) return;
    showPlaybackSaveFailed(context);
  }
}
