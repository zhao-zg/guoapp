import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../../features/storage/local_store.dart';
import '../shell/app_shell.dart' show openPage;
import '../widgets/bar_button.dart';
import 'library_page.dart';

/// 顶栏的「书架」快捷入口：只推入书架页，不改当前站源。
class LibraryEntryButton extends StatelessWidget {
  const LibraryEntryButton({super.key, required this.store});
  final LocalStore store;

  @override
  Widget build(BuildContext context) {
    if (!store.sources.any((site) => site.libraryKinds.isNotEmpty)) {
      return const SizedBox.shrink();
    }
    return BarButton(
      icon: Icons.collections_bookmark_outlined,
      tooltip: tr('书架'),
      onPressed: () =>
          openPage<void>(context, (_) => LibraryShelfPage(store: store)),
    );
  }
}
