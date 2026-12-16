import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';

import '../../features/player/playback_timeline.dart';

mixin PlaybackTimelineBinding<T extends StatefulWidget> on State<T> {
  PlaybackTimeline? _timeline;

  void bindPlaybackTimeline(Player player) {
    if (identical(_timeline?.player, player)) return;
    releasePlaybackTimeline();
    _timeline = PlaybackTimeline.of(player)
      ..retain()
      ..addHandler(this as PlaybackTimelineHandler);
  }

  void releasePlaybackTimeline() {
    final timeline = _timeline;
    _timeline = null;
    if (timeline == null) return;
    timeline.removeHandler(this as PlaybackTimelineHandler);
    timeline.release();
  }
}
