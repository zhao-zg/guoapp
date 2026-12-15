import 'dart:io';

import 'package:flutter/services.dart';

class NativePlaybackResult {
  const NativePlaybackResult({
    required this.position,
    required this.duration,
    required this.completed,
    required this.episodeOffset,
  });

  final Duration position;
  final Duration duration;
  final bool completed;
  final int episodeOffset;
}

class NativePlayback {
  const NativePlayback._();

  static const _channel = MethodChannel('duanju/device');

  static bool get supported => Platform.isAndroid;

  static Future<NativePlaybackResult?> open({
    required String url,
    required String title,
    required Duration position,
    required int bufferLevel,
    Map<String, String> headers = const {},
    bool tunnel = false,
    String dolbyVisionPolicy = 'auto',
    String audioPassthrough = 'auto',
    String nextUrl = '',
    String nextTitle = '',
    Map<String, String> nextHeaders = const {},
  }) async {
    if (!supported || url.isEmpty) return null;
    final result = await _channel
        .invokeMapMethod<String, Object?>('openNativePlayback', {
          'url': url,
          'title': title,
          'positionMs': position.inMilliseconds,
          'bufferLevel': bufferLevel,
          'headers': headers,
          'tunnel': tunnel,
          'dolbyVisionPolicy': dolbyVisionPolicy,
          'audioPassthrough': audioPassthrough,
          'nextUrl': nextUrl,
          'nextTitle': nextTitle,
          'nextHeaders': nextHeaders,
        });
    if (result == null) return null;
    return NativePlaybackResult(
      position: Duration(
        milliseconds: (result['positionMs'] as num?)?.toInt() ?? 0,
      ),
      duration: Duration(
        milliseconds: (result['durationMs'] as num?)?.toInt() ?? 0,
      ),
      completed: result['completed'] == true,
      episodeOffset: (result['episodeOffset'] as num?)?.toInt() ?? 0,
    );
  }
}
