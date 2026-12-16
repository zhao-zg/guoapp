part of 'android_exo_player.dart';

extension _AndroidExoPlayerCore on AndroidExoPlayer {
  Future<int?> _requireId() async {
    if (_disposed) return null;
    if (!_ready) {
      try {
        await completer.future;
      } catch (_) {
        return null;
      }
    }
    return _disposed ? null : _id;
  }
}
