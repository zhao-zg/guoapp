import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../../features/live/live_neighbors.dart';
import '../../features/storage/local_store.dart';
import '../../core/models.dart';
import '../app_scope.dart';
import '../../features/player/playback_handle.dart';
import '../../features/player/playback_session.dart';
import '../player/playback_page.dart';

/// 点频道直接起播：先拿 detail（章节里才有真正的播放地址），再开播放页。
///
/// 不做合成 detail —— `resolve` 用的是模块返回的章节，凭空拼一个只对某些模块碰巧成立。
Future<void> openLiveChannel(
  BuildContext context, {
  required LocalStore store,
  required LiveChannel channel,
  required List<LiveChannel> order,
}) async {
  final scope = AppScope.of(context);
  final repository = scope.repository;
  final navigator = Navigator.of(context, rootNavigator: true);
  final DramaDetail detail;
  try {
    detail = await repository.detail(channel.drama);
  } catch (_) {
    if (context.mounted) _complain(context);
    return;
  }
  if (!detail.live || detail.episodes.isEmpty) {
    if (context.mounted) _complain(context);
    return;
  }
  final handle = PlaybackHandle(
    repository: repository,
    store: store,
    detail: detail,
    index: 0,
    preopen: false,
    television: scope.television,
    neighbors: LiveNeighbors(order, currentId: channel.id),
  );
  handle.session.start(0);
  await navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => PlaybackPage(store: store, handle: handle),
    ),
  );
}

void _complain(BuildContext context) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(tr('该频道暂时无法播放')),
        duration: const Duration(seconds: 2),
      ),
    );
}
