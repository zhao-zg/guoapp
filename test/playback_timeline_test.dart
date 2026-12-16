import 'package:buliao_app/features/player/playback_timeline.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_player.dart';

class _Recorder with PlaybackTimelineAdapter {
  final positions = <Duration>[];
  final playing = <bool>[];
  final buffering = <bool>[];
  final errors = <String>[];
  final volumes = <double>[];

  @override
  void onPlaybackPosition(Duration position) => positions.add(position);

  @override
  void onPlaybackPlaying(bool value) => playing.add(value);

  @override
  void onPlaybackBuffering(bool value) => buffering.add(value);

  @override
  void onPlaybackError(String error) => errors.add(error);

  @override
  void onPlaybackVolume(double value) => volumes.add(value);
}

void main() {
  test('timeline shares state and releases owners explicitly', () {
    final player = FakePlayer();
    final timeline = PlaybackTimeline.of(player);
    expect(identical(PlaybackTimeline.of(player), timeline), isTrue);
    timeline
      ..retain()
      ..retain();
    final recorder = _Recorder();
    timeline.addHandler(recorder);
    player.progress(const Duration(seconds: 1));
    expect(recorder.positions, [const Duration(seconds: 1)]);
    player.fail('broken');
    expect(recorder.errors, ['broken']);
    timeline.release();
    player.progress(const Duration(seconds: 2));
    expect(recorder.positions.length, 2);
    timeline.release();
    player.progress(const Duration(seconds: 3));
    expect(recorder.positions.length, 2);
    expect(identical(PlaybackTimeline.of(player), timeline), isFalse);
  });

  test('timeline throttles progress ticks and emits latest position', () async {
    final player = FakePlayer();
    final timeline = PlaybackTimeline.of(player)..retain();
    var ticks = 0;
    timeline.progress.addListener(() => ticks++);
    player.progress(const Duration(milliseconds: 100));
    expect(ticks, 1);
    player.progress(const Duration(milliseconds: 150));
    player.progress(const Duration(milliseconds: 200));
    expect(ticks, 1);
    await Future<void>.delayed(const Duration(milliseconds: 280));
    expect(ticks, 2);
    timeline.release();
  });

  test('waitForPosition resolves on matching position or timeout', () async {
    final player = FakePlayer();
    final timeline = PlaybackTimeline.of(player)..retain();
    final reached = timeline.waitForPosition(
      (position) => position >= const Duration(seconds: 5),
    );
    player.progress(const Duration(seconds: 2));
    player.progress(const Duration(seconds: 5));
    expect(await reached, isTrue);
    final missed = await timeline.waitForPosition(
      (position) => position >= const Duration(seconds: 9),
      timeout: const Duration(milliseconds: 20),
    );
    expect(missed, isFalse);
    timeline.release();
  });
}
