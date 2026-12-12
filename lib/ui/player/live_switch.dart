import 'dart:async';

import '../../app_language.dart';
import 'playback_handle.dart';

/// 直播换台：从 [PlaybackHandle.neighbors] 取相邻频道，交给会话重开。
///
/// 越界或失败只给提示，不动当前画面。
Future<void> switchLiveChannel(
  PlaybackHandle handle,
  int step, {
  void Function(String message)? onHint,
}) async {
  final neighbors = handle.neighbors;
  if (neighbors == null) return;
  final target = neighbors.step(step);
  if (target == null) {
    onHint?.call(step > 0 ? tr('已经是最后一个频道') : tr('已经是第一个频道'));
    return;
  }
  final changed = await handle.session.switchLive(target.drama);
  if (!changed) {
    onHint?.call(tr('换台失败，请重试'));
    return;
  }
  handle.neighbors = neighbors.withCurrent(target.id);
}
