part of '../../core_bridge.dart';

mixin _CastRepository on _NativeRepositoryBase {
  @override
  Future<List<CastDevice>> castDevices() async {
    final result = await _call({
      'action': BridgeAction.cast,
      'command': 'discover',
    });
    return [
      for (final row in (result['items'] as List? ?? []).whereType<Map>())
        (id: row['id'] as String? ?? '', name: row['name'] as String? ?? ''),
    ];
  }

  @override
  Future<void> castPlay(
    CastDevice device,
    Drama drama,
    Episode episode, {
    int quality = 0,
    double position = 0,
  }) async {
    await _call({
      'action': BridgeAction.cast,
      'command': 'play',
      'device': device.id,
      'drama': drama.toJson(),
      'chapter': episode.raw,
      'index': episode.number,
      'quality': quality,
      'startMs': (position * 1000).round(),
    });
  }

  @override
  Future<CastStatus> castStatus() async {
    final result = await _call({
      'action': BridgeAction.cast,
      'command': 'status',
    });
    return (
      state: result['state'] as String? ?? 'stopped',
      position: intValue(result['positionMs']) / 1000,
      duration: intValue(result['durationMs']) / 1000,
    );
  }

  @override
  Future<void> castControl(String command, {double position = 0}) async {
    await _call({
      'action': BridgeAction.cast,
      'command': command,
      'startMs': (position * 1000).round(),
    });
  }
}
