import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../../features/storage/local_store.dart';
import '../shell/app_shell.dart' show openPage;
import '../widgets/bar_button.dart';
import 'live_page.dart';

/// 顶栏的「电视直播」快捷入口：只推入直播页，不改当前站源；
/// 返回即回到原来的页面和站源。
class LiveEntryButton extends StatelessWidget {
  const LiveEntryButton({super.key, required this.store});
  final LocalStore store;

  @override
  Widget build(BuildContext context) {
    if (!store.sources.any((site) => site.live)) {
      return const SizedBox.shrink();
    }
    return BarButton(
      icon: Icons.live_tv_rounded,
      tooltip: tr('电视直播'),
      onPressed: () => openPage<void>(context, (_) => LivePage(store: store)),
    );
  }
}
