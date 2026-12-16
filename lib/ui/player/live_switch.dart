import 'dart:async';

import '../../core/app_language.dart';
import '../../core/models.dart';
import '../../features/player/playback_handle.dart';
import '../../features/player/playback_session.dart';
import '../../features/storage/local_store.dart';

/// 直播换台：从 [PlaybackHandle.neighbors] 取相邻频道，交给会话重开。
///
/// 越界或失败只给提示，不动当前画面。成功返回新频道，供界面显示换台提示。
Future<LiveChannel?> switchLiveChannel(
  PlaybackHandle handle,
  int step, {
  void Function(String message)? onHint,
}) async {
  final neighbors = handle.neighbors;
  if (neighbors == null) return null;
  final target = neighbors.step(step);
  if (target == null) {
    onHint?.call(step > 0 ? tr('已经是最后一个频道') : tr('已经是第一个频道'));
    return null;
  }
  final changed = await switchToChannel(handle, target);
  if (changed == null) onHint?.call(tr('换台失败，请重试'));
  return changed;
}

/// 直接换到指定频道（频道列表面板用）。失败返回 null。
Future<LiveChannel?> switchToChannel(
  PlaybackHandle handle,
  LiveChannel target,
) async {
  final neighbors = handle.neighbors;
  if (neighbors == null) return null;
  if (handle.session.detail.drama.id == target.drama.id) {
    handle.neighbors = neighbors.withCurrent(target.id);
    return target;
  }
  final changed = await handle.session.switchLive(target.drama);
  if (!changed) return null;
  handle.neighbors = neighbors.withCurrent(target.id);
  unawaited(
    handle.session.store
        .recordLiveRecent(
          LiveMark(
            source: target.source,
            id: target.id,
            name: target.name,
            logo: target.logo,
          ),
        )
        .catchError((Object _) {}),
  );
  return target;
}
