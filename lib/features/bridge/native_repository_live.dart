part of 'core_bridge.dart';

mixin _LiveRepository on _NativeRepositoryBase {
  @override
  Future<List<LiveCategory>> liveCategories(String source) async {
    _authorize(source, browse: true);
    final result = await _read('liveCategories-$source', {
      'action': BridgeAction.liveCategories,
      'source': source,
    });
    return [
      for (final row in result['items'] as List? ?? const [])
        LiveCategory.fromJson(Map<String, dynamic>.from(row as Map)),
    ];
  }

  @override
  Future<List<LiveChannel>> liveChannels(
    String source, {
    String category = '',
  }) async {
    _authorize(source, browse: true);
    final result = await _read('liveChannels-$source-$category', {
      'action': BridgeAction.liveChannels,
      'source': source,
      'category': category,
    });
    final items = [
      for (final row in result['items'] as List? ?? const [])
        LiveChannel.fromJson(
          Map<String, dynamic>.from(row as Map),
          source: source,
        ),
    ];
    this._recordVerifiedModuleHealth(source, items.length);
    return items;
  }

  @override
  Future<Map<String, LiveWindow>> liveNow(
    String source,
    List<String> channelIds,
  ) async {
    if (channelIds.isEmpty) return const {};
    _authorize(source, browse: true);
    final result = await _call({
      'action': BridgeAction.liveNow,
      'source': source,
      'channelIds': channelIds,
    });
    final windows = result['windows'];
    if (windows is! Map) return const {};
    return {
      for (final entry in windows.entries)
        if (entry.key is String)
          entry.key as String: LiveWindow.fromJson(entry.value),
    };
  }

  @override
  Future<Map<String, List<LiveProgram>>> livePrograms(
    String source,
    List<String> channelIds, {
    required DateTime from,
    required DateTime to,
  }) async {
    if (channelIds.isEmpty) return const {};
    _authorize(source, browse: true);
    final result = await _call({
      'action': BridgeAction.livePrograms,
      'source': source,
      'channelIds': channelIds,
      'from': from.millisecondsSinceEpoch,
      'to': to.millisecondsSinceEpoch,
    });
    final programs = result['programs'];
    if (programs is! Map) return const {};
    return {
      for (final entry in programs.entries)
        if (entry.key is String && entry.value is List)
          entry.key as String: [
            for (final row in entry.value as List) ?LiveProgram.fromJson(row),
          ],
    };
  }
}
