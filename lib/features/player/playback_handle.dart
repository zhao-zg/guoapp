import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as path;

import 'android_exo_player.dart';
import '../bridge/core_bridge.dart';
import 'ios_mpv_queue_player.dart';
import '../storage/local_store.dart';
import '../live/live_neighbors.dart';
import '../../core/models.dart';
import 'playback_preferences.dart';
import 'playback_session.dart';

bool _mediaKitInitialized = false;

String? _bundledLinuxLibmpv() {
  final libDir = path.join(path.dirname(Platform.resolvedExecutable), 'lib');
  for (final name in const ['libmpv.so', 'libmpv.so.2', 'libmpv.so.1']) {
    final candidate = path.join(libDir, name);
    if (File(candidate).existsSync()) return candidate;
  }
  return null;
}

void ensureMediaKitInitialized() {
  if (_mediaKitInitialized) return;
  _mediaKitInitialized = true;
  MediaKit.ensureInitialized(
    libmpv: Platform.isLinux ? _bundledLinuxLibmpv() : null,
  );
}

int _playbackBufferSize(int level) => (32 * 1024 * 1024 * level)
    .clamp(32 * 1024 * 1024, 192 * 1024 * 1024)
    .toInt();

Player _mpvPlayer({required int bufferLevel, bool audioPassthrough = false}) {
  ensureMediaKitInitialized();
  final configuration = PlayerConfiguration(
    bufferSize: _playbackBufferSize(bufferLevel),
    logLevel: Platform.isIOS && !kReleaseMode
        ? MPVLogLevel.v
        : MPVLogLevel.error,
  );
  final player = Player(
    configuration: configuration,
    platformPlayer: Platform.isIOS
        ? IOSMpvQueuePlayer(configuration: configuration)
        : null,
  );
  if (audioPassthrough && Platform.isAndroid) {
    final platform = player.platform;
    if (platform is NativePlayer) {
      unawaited(
        platform.setProperty('audio-spdif', 'ac3,eac3,dts,dts-hd,truehd'),
      );
    }
  }
  return player;
}

Player _exoPlayer({
  required bool software,
  required bool lowMemory,
  required int bufferLevel,
  required bool surfaceView,
  required int maxTextureHeight,
  required bool tunnel,
  required String dolbyVisionPolicy,
  required String audioPassthrough,
}) {
  final configuration = PlayerConfiguration(
    bufferSize: _playbackBufferSize(bufferLevel),
  );
  return Player(
    configuration: configuration,
    platformPlayer: AndroidExoPlayer(
      configuration: configuration,
      software: software,
      lowMemory: lowMemory,
      bufferLevel: bufferLevel,
      surfaceView: surfaceView,
      maxTextureHeight: maxTextureHeight,
      tunnel: tunnel,
      dolbyVisionPolicy: dolbyVisionPolicy,
      audioPassthrough: audioPassthrough,
    ),
  );
}

class PlaybackHandle {
  static bool _usesExoPlayer(PlaybackPreferences preferences) =>
      Platform.isAndroid &&
      preferences.androidEngine == AndroidPlayerEngine.exoplayer &&
      preferences.audioPassthrough != AudioOutputPolicy.passthrough;

  static void warmUp(PlaybackPreferences preferences) {
    if (_usesExoPlayer(preferences)) unawaited(AndroidExoPlayer.warmUp());
  }

  PlaybackHandle({
    required AppRepository repository,
    required LocalStore store,
    required DramaDetail detail,
    required int index,
    double position = 0,
    bool autoplay = true,
    bool preopen = true,
    bool television = false,
    this.neighbors,
  }) {
    final preferences = store.playbackPreferences;
    final decoder = preferences.televisionDecoder;
    final bufferLevel = preferences.bufferLevel;
    final passthrough =
        preferences.audioPassthrough == AudioOutputPolicy.passthrough;
    final Player main;
    final Player? standby;
    final useExoPlayer = _usesExoPlayer(preferences);
    if (useExoPlayer) {
      final tunnel = television && preferences.televisionTunnel;
      main = _exoPlayer(
        software: decoder == TelevisionDecoder.software,
        lowMemory: false,
        bufferLevel: bufferLevel,
        surfaceView: television,
        maxTextureHeight: preferences.maxTextureHeight,
        tunnel: tunnel,
        dolbyVisionPolicy: preferences.dolbyVisionPolicy.wire,
        audioPassthrough: preferences.audioPassthrough.wire,
      );
      standby = null;
    } else {
      main = _mpv(decoder, bufferLevel, passthrough: passthrough);
      standby = preopen && preferences.preload && !Platform.isIOS
          ? _mpv(decoder, bufferLevel, passthrough: passthrough)
          : null;
    }
    session = PlaybackSession(
      repository: repository,
      store: store,
      detail: detail,
      player: main,
      standby: standby,
      hasVideoTexture: (player) => _videos[player]?.id.value != null,
      nativeFallback: useExoPlayer
          ? () => _mpv(decoder, bufferLevel, passthrough: passthrough)
          : null,
      index: index,
      position: position,
      autoplay: autoplay,
    );
  }

  PlaybackHandle.forSession(this.session);

  late final PlaybackSession session;

  /// 直播换台用；点播会话为 null。
  LiveNeighbors? neighbors;
  final _videos = <Player, VideoController>{};

  VideoController? video(Player player) => _videos[player];

  Player _mpv(
    TelevisionDecoder decoder,
    int bufferLevel, {
    bool passthrough = false,
  }) {
    final player = _mpvPlayer(
      bufferLevel: bufferLevel,
      audioPassthrough: passthrough,
    );
    final configuration =
        Platform.isAndroid && decoder == TelevisionDecoder.hardwareDirect
        ? const VideoControllerConfiguration(
            vo: 'mediacodec_embed',
            hwdec: 'mediacodec',
          )
        : VideoControllerConfiguration(
            enableHardwareAcceleration:
                !Platform.isIOS ||
                decoder == TelevisionDecoder.optimized ||
                decoder == TelevisionDecoder.hardwareDirect,
          );
    _videos[player] = VideoController(player, configuration: configuration);
    return player;
  }

  void dispose() => session.dispose();
}
