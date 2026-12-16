import '../../core/models.dart';

/// 直播换台用的邻接表：进播放页时把当前分区顺序带进去，左右键据此切台。
///
/// 不持有 [PlayerSession]，只描述「这个频道的前一个 / 后一个是谁」。
class LiveNeighbors {
  LiveNeighbors(this.channels, {required this.currentId});

  final List<LiveChannel> channels;
  final String currentId;

  int get index => channels.indexWhere((channel) => channel.id == currentId);

  LiveChannel? get previous {
    final at = index;
    return at > 0 ? channels[at - 1] : null;
  }

  LiveChannel? get next {
    final at = index;
    return at >= 0 && at + 1 < channels.length ? channels[at + 1] : null;
  }

  bool get hasPrevious => previous != null;
  bool get hasNext => next != null;

  /// step > 0 下一个，step < 0 上一个；越界返回 null。
  LiveChannel? step(int direction) => direction > 0 ? next : previous;

  LiveNeighbors withCurrent(String id) =>
      LiveNeighbors(channels, currentId: id);
}
