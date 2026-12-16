part of '../../playback_session.dart';

extension _SessionVideoOutputMethods on PlaybackSession {
  Future<void> _logVideoOutput(VideoParams parameters) async {
    final platform = player.platform;
    if (_videoOutputReading ||
        !player.state.playing ||
        player.state.buffering ||
        player.state.position < const Duration(seconds: 2)) {
      return;
    }
    final session = _plan?.session ?? '';
    if (session.isEmpty || session == _videoOutputSession) return;
    _videoOutputReading = true;
    try {
      if (platform is SeamlessQueuePlayer && platform is! NativePlayer) {
        final queue = platform as SeamlessQueuePlayer;
        final info = await queue.videoDiagnostics().catchError(
          (Object _) => null,
        );
        if (_closed ||
            _plan?.session != session ||
            player.platform != platform) {
          return;
        }
        if (info != null) {
          _videoOutputSession = session;
          final plan = _plan;
          await _recordVideoDiagnostic(
            'backend=${info['backend']} software=${info['software']} '
            'low_memory=${info['lowMemory']} session=$session '
            'decrypt=${plan?.decryptedUrl.isNotEmpty ?? false} '
            'local=${plan?.local ?? false} '
            'video=${info['videoCodec']} audio=${info['audioCodec']} '
            'fps=${info['fps']} size=${info['width']}x${info['height']} '
            'rendered=${info['renderedFrames']} '
            'dropped=${info['droppedFrames']} '
            'colorTransfer=${info['colorTransfer']} colorSpace=${info['colorSpace']} '
            'isHdr=${info['isHdr']} dolbyVisionType=${info['dolbyVisionType']} '
            'dolbyVisionPolicy=${info['dolbyVisionPolicy']} '
            'dolbyVisionApplied=${info['dolbyVisionApplied']} '
            'audioPassthroughPolicy=${info['audioPassthroughPolicy']} '
            'audioMode=${info['audioMode']} tunnel=${info['tunnelActive']}',
          );
        }
        return;
      }
      if (platform is! NativePlayer) return;
      if (_videoOutputAttemptSession != session) {
        _videoOutputAttemptSession = session;
        _videoOutputAttempts = 0;
      }
      final decoder = store.playbackPreferences.televisionDecoder.name;
      final values = <String, String>{};
      for (final name in [
        'hwdec',
        'hwdec-current',
        'current-vo',
        'video-codec',
        'container-fps',
      ]) {
        try {
          final value = await platform.getProperty(name);
          values[name] = value.isEmpty ? 'unavailable' : value;
        } catch (error) {
          values[name] = tr('读取失败({0})', [error.runtimeType]);
        }
        if (_closed ||
            _plan?.session != session ||
            player.platform != platform) {
          return;
        }
      }
      _videoOutputAttempts++;
      final current = values['hwdec-current'] ?? 'unavailable';
      final pending =
          current.isEmpty ||
          current == 'unavailable' ||
          current.startsWith('读取失败');
      if (pending && _videoOutputAttempts < 5) return;
      _videoOutputSession = session;
      await _recordVideoDiagnostic(
        'decoder=$decoder session=$session hwdec=$current '
        'hwdec_option=${values['hwdec']} '
        'vo=${values['current-vo']} codec=${values['video-codec']} '
        'fps=${values['container-fps']} format=${parameters.pixelformat} '
        'hw_format=${parameters.hwPixelformat} size=${parameters.w}x${parameters.h}',
      );
    } finally {
      _videoOutputReading = false;
    }
  }
}
