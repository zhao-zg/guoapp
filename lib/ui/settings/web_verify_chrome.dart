import 'package:flutter/material.dart';

import '../../core/app_language.dart';

class WebVerifyFooter extends StatelessWidget {
  const WebVerifyFooter({
    super.key,
    required this.error,
    required this.blocked,
    required this.busy,
    required this.controllerReady,
    required this.onReload,
    required this.onFinish,
  });

  final String error;
  final bool blocked;
  final bool busy;
  final bool controllerReady;
  final VoidCallback onReload;
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            if (!blocked)
              Text(
                tr('这类站源需要过一次人机验证。验证通过后点下面的按钮，cookie 只保存在本机并只用于该站源。'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if (error.isNotEmpty)
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (blocked)
              OutlinedButton(
                onPressed: busy ? null : onReload,
                child: Text(tr('刷新页面')),
              ),
            if (!blocked)
              FilledButton(
                onPressed: busy || !controllerReady ? null : onFinish,
                child: Text(busy ? tr('正在保存…') : tr('我已完成验证')),
              ),
          ],
        ),
      ),
    );
  }
}

class WebVerifyUnsupported extends StatelessWidget {
  const WebVerifyUnsupported({super.key});

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        tr('当前平台不支持应用内验证，请在手机或桌面端（Android / iOS / macOS）完成。'),
        textAlign: TextAlign.center,
      ),
    ),
  );
}
