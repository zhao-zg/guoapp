import 'dart:io';

import '../storage/local_store.dart';
import 'playback_timeline.dart';

class PlaybackTrace {
  PlaybackTrace(this.store)
    : _startedAt = DateTime.now(),
      _writeBase = store.writeOperations,
      _writeMsBase = store.writeDurationMs,
      _flushBase = store.flushOperations;

  final LocalStore store;
  final DateTime _startedAt;
  final int _writeBase;
  final int _writeMsBase;
  final int _flushBase;
  final Stopwatch _clock = Stopwatch()..start();

  int _resolveStart = 0;
  int _resolveMs = 0;
  int _openStart = 0;
  int _openMs = 0;
  int _ttffMs = 0;
  bool _awaitingFrame = false;
  int _seekStart = 0;
  int _seekTargetMs = 0;
  bool _awaitingSeek = false;
  int _seekCount = 0;
  int _seekTotalMs = 0;
  int _seekMaxMs = 0;
  int _switchStart = 0;
  int _switchMs = 0;
  int? _stallStart;
  int _stallCount = 0;
  int _stallTotalMs = 0;
  int _preloadHits = 0;
  int _positionTicks = 0;

  int get elapsedMs => _clock.elapsedMilliseconds;

  void beginResolve() {
    _resolveStart = _clock.elapsedMilliseconds;
  }

  void endResolve() {
    _resolveMs = _clock.elapsedMilliseconds - _resolveStart;
  }

  void beginOpen() {
    _openStart = _clock.elapsedMilliseconds;
    _openMs = 0;
    _ttffMs = 0;
    _awaitingFrame = true;
  }

  void endOpen() {
    _openMs = _clock.elapsedMilliseconds - _openStart;
  }

  void beginSeek(Duration target) {
    _seekStart = _clock.elapsedMilliseconds;
    _seekTargetMs = target.inMilliseconds;
    _awaitingSeek = true;
  }

  void position(Duration value) {
    _positionTicks++;
    final millis = value.inMilliseconds;
    if (_awaitingFrame && millis > 0) {
      _awaitingFrame = false;
      _ttffMs = _clock.elapsedMilliseconds - _openStart;
    }
    if (_awaitingSeek) {
      final elapsed = _clock.elapsedMilliseconds - _seekStart;
      if ((millis - _seekTargetMs).abs() <= 2000 || elapsed >= 5000) {
        _awaitingSeek = false;
        _seekCount++;
        _seekTotalMs += elapsed;
        if (elapsed > _seekMaxMs) _seekMaxMs = elapsed;
      }
    }
  }

  void beginSwitch() {
    _switchStart = _clock.elapsedMilliseconds;
    _resolveMs = 0;
    _openMs = 0;
    _ttffMs = 0;
    _awaitingFrame = false;
    _seekCount = 0;
    _seekTotalMs = 0;
    _seekMaxMs = 0;
    _awaitingSeek = false;
    _stallCount = 0;
    _stallTotalMs = 0;
    _stallStart = null;
    _preloadHits = 0;
    _positionTicks = 0;
  }

  void endSwitch() {
    _switchMs = _clock.elapsedMilliseconds - _switchStart;
  }

  void stallStart() {
    _stallStart = _clock.elapsedMilliseconds;
  }

  void stallEnd() {
    final start = _stallStart;
    if (start == null) return;
    _stallCount++;
    _stallTotalMs += _clock.elapsedMilliseconds - start;
    _stallStart = null;
  }

  void preloadHit() {
    _preloadHits++;
  }

  String summary(String reason) {
    final duration = DateTime.now().difference(_startedAt).inMilliseconds;
    final seekAverage = _seekCount == 0 ? 0 : _seekTotalMs ~/ _seekCount;
    final rss = (ProcessInfo.currentRss / (1024 * 1024)).round();
    return 'perf reason=$reason session_ms=$duration '
        'resolve_ms=$_resolveMs open_ms=$_openMs ttff_ms=$_ttffMs '
        'seek_n=$_seekCount seek_avg_ms=$seekAverage seek_max_ms=$_seekMaxMs '
        'switch_ms=$_switchMs stall_n=$_stallCount stall_ms=$_stallTotalMs '
        'preload_hit=$_preloadHits ticks=$_positionTicks '
        'progress_consumers=${PlaybackTimeline.progressConsumerCount} '
        'store_writes=${store.writeOperations - _writeBase} '
        'store_write_ms=${store.writeDurationMs - _writeMsBase} '
        'store_flush=${store.flushOperations - _flushBase} rss_mb=$rss';
  }
}
