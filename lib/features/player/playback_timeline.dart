import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import 'android_exo_player.dart';

abstract interface class PlaybackTimelineHandler {
  void onPlaybackPosition(Duration position);

  void onPlaybackPlaying(bool playing);

  void onPlaybackBuffering(bool buffering);

  void onPlaybackBuffer(Duration buffer);

  void onPlaybackDuration(Duration duration);

  void onPlaybackRate(double rate);

  void onPlaybackTracks(Tracks tracks);

  void onPlaybackVideoParams(VideoParams parameters);

  void onPlaybackCompleted(bool completed);

  void onPlaybackError(String error);

  void onPlaybackVolume(double volume);
}

mixin PlaybackTimelineAdapter implements PlaybackTimelineHandler {
  @override
  void onPlaybackPosition(Duration position) {}

  @override
  void onPlaybackPlaying(bool playing) {}

  @override
  void onPlaybackBuffering(bool buffering) {}

  @override
  void onPlaybackBuffer(Duration buffer) {}

  @override
  void onPlaybackDuration(Duration duration) {}

  @override
  void onPlaybackRate(double rate) {}

  @override
  void onPlaybackTracks(Tracks tracks) {}

  @override
  void onPlaybackVideoParams(VideoParams parameters) {}

  @override
  void onPlaybackCompleted(bool completed) {}

  @override
  void onPlaybackError(String error) {}

  @override
  void onPlaybackVolume(double volume) {}
}

class PlaybackTickNotifier extends ValueNotifier<int> {
  PlaybackTickNotifier() : super(0);

  bool get active => hasListeners;
}

class PlaybackTimeline {
  PlaybackTimeline._(this.player) {
    final stream = player.stream;
    _subscriptions.addAll([
      stream.position.listen(_position),
      stream.buffer.listen(_buffer),
      stream.playing.listen((value) {
        for (final handler in List<PlaybackTimelineHandler>.of(_handlers)) {
          handler.onPlaybackPlaying(value);
        }
        _markState();
      }),
      stream.buffering.listen((value) {
        for (final handler in List<PlaybackTimelineHandler>.of(_handlers)) {
          handler.onPlaybackBuffering(value);
        }
        _markState();
      }),
      stream.duration.listen((value) {
        for (final handler in List<PlaybackTimelineHandler>.of(_handlers)) {
          handler.onPlaybackDuration(value);
        }
        _markState();
      }),
      stream.rate.listen((value) {
        for (final handler in List<PlaybackTimelineHandler>.of(_handlers)) {
          handler.onPlaybackRate(value);
        }
        _markState();
      }),
      stream.tracks.listen((value) {
        for (final handler in List<PlaybackTimelineHandler>.of(_handlers)) {
          handler.onPlaybackTracks(value);
        }
        _markState();
      }),
      stream.videoParams.listen((value) {
        for (final handler in List<PlaybackTimelineHandler>.of(_handlers)) {
          handler.onPlaybackVideoParams(value);
        }
        _markState();
      }),
      stream.completed.listen((value) {
        for (final handler in List<PlaybackTimelineHandler>.of(_handlers)) {
          handler.onPlaybackCompleted(value);
        }
        _markState();
      }),
      stream.error.listen((value) {
        for (final handler in List<PlaybackTimelineHandler>.of(_handlers)) {
          handler.onPlaybackError(value);
        }
        _markState();
      }),
      stream.volume.listen((value) {
        for (final handler in List<PlaybackTimelineHandler>.of(_handlers)) {
          handler.onPlaybackVolume(value);
        }
        _markState();
      }),
    ]);
    final platform = player.platform;
    if (platform is AndroidExoPlayer) {
      _exo = platform;
      platform.addProgressConsumer();
      _progressConsumers++;
    }
  }

  static const progressInterval = Duration(milliseconds: 250);
  static final Map<Player, PlaybackTimeline> _instances = Map.identity();
  static int _progressConsumers = 0;

  static int get progressConsumerCount => _progressConsumers;

  static PlaybackTimeline of(Player player) =>
      _instances.putIfAbsent(player, () => PlaybackTimeline._(player));

  final Player player;
  final PlaybackTickNotifier progress = PlaybackTickNotifier();
  final PlaybackTickNotifier bufferTick = PlaybackTickNotifier();
  final PlaybackTickNotifier state = PlaybackTickNotifier();
  final Set<PlaybackTimelineHandler> _handlers = {};
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  AndroidExoPlayer? _exo;
  int _owners = 0;
  Timer? _progressTimer;
  Timer? _bufferTimer;
  DateTime? _lastProgress;
  DateTime? _lastBuffer;
  bool _disposed = false;

  void retain() {
    _owners++;
  }

  void release() {
    if (_owners > 0) _owners--;
    if (_owners == 0) _dispose();
  }

  void addHandler(PlaybackTimelineHandler handler) {
    if (!_disposed) _handlers.add(handler);
  }

  void removeHandler(PlaybackTimelineHandler handler) {
    _handlers.remove(handler);
  }

  Future<bool> waitForPosition(
    bool Function(Duration position) reached, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (reached(player.state.position)) return true;
    final waiter = _PositionWaiter(reached);
    addHandler(waiter);
    try {
      return await waiter.future.timeout(timeout, onTimeout: () => false);
    } finally {
      removeHandler(waiter);
    }
  }

  void _position(Duration value) {
    for (final handler in List<PlaybackTimelineHandler>.of(_handlers)) {
      handler.onPlaybackPosition(value);
    }
    if (_disposed || !progress.active) return;
    final now = DateTime.now();
    final last = _lastProgress;
    if (last == null || now.difference(last) >= progressInterval) {
      _lastProgress = now;
      _progressTimer?.cancel();
      _progressTimer = null;
      progress.value++;
      return;
    }
    _progressTimer ??= Timer(progressInterval - now.difference(last), () {
      _progressTimer = null;
      if (_disposed) return;
      _lastProgress = DateTime.now();
      progress.value++;
    });
  }

  void _buffer(Duration value) {
    for (final handler in List<PlaybackTimelineHandler>.of(_handlers)) {
      handler.onPlaybackBuffer(value);
    }
    if (_disposed || !bufferTick.active) return;
    final now = DateTime.now();
    final last = _lastBuffer;
    if (last == null || now.difference(last) >= progressInterval) {
      _lastBuffer = now;
      _bufferTimer?.cancel();
      _bufferTimer = null;
      bufferTick.value++;
      return;
    }
    _bufferTimer ??= Timer(progressInterval - now.difference(last), () {
      _bufferTimer = null;
      if (_disposed) return;
      _lastBuffer = DateTime.now();
      bufferTick.value++;
    });
  }

  void _markState() {
    if (!_disposed) state.value++;
  }

  void _dispose() {
    if (_disposed) return;
    _disposed = true;
    _progressTimer?.cancel();
    _bufferTimer?.cancel();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    _handlers.clear();
    if (_exo != null) {
      _exo!.removeProgressConsumer();
      _progressConsumers--;
      _exo = null;
    }
    if (identical(_instances[player], this)) _instances.remove(player);
    progress.dispose();
    bufferTick.dispose();
    state.dispose();
  }
}

class _PositionWaiter with PlaybackTimelineAdapter {
  _PositionWaiter(this._reached);

  final bool Function(Duration position) _reached;
  final _completer = Completer<bool>();

  Future<bool> get future => _completer.future;

  @override
  void onPlaybackPosition(Duration position) {
    if (!_completer.isCompleted && _reached(position)) {
      _completer.complete(true);
    }
  }
}
