part of '../../core_bridge.dart';

final _coverDecoder = CoverDecoder();
final _coverPaths = <String, String>{};
final _memoryCovers = <String, Uint8List>{};
final _coverInflight = <String, Future<CoverAsset>>{};

mixin _CoverRepository on _NativeRepositoryBase {
  @override
  void _ingestCoverPaths(Object? raw) {
    if (raw is! Map || raw.isEmpty) return;
    for (final entry in raw.entries) {
      final key = entry.key;
      final file = entry.value;
      if (key is String && file is String && file.isNotEmpty) {
        _rememberCover(key, file);
      }
    }
  }

  bool _isCoverIncognito(Drama drama) =>
      access != null && !access!.locked && access!.isIncognito(drama.source);

  @override
  bool coverCached(Drama drama) {
    final key = '${drama.id}\u0000${drama.cover}';
    return _isCoverIncognito(drama)
        ? _memoryCovers.containsKey(key)
        : _coverPaths.containsKey(key);
  }

  @override
  String? knownCover(Drama drama) => _isCoverIncognito(drama)
      ? null
      : _coverPaths['${drama.id}\u0000${drama.cover}'];

  @override
  CoverAsset? cachedCover(Drama drama) {
    final key = '${drama.id}\u0000${drama.cover}';
    if (_isCoverIncognito(drama)) {
      return switch (_memoryCovers[key]) {
        final bytes? => CoverAsset.memory(bytes),
        null => null,
      };
    }
    return switch (_coverPaths[key]) {
      final file? => CoverAsset.file(file),
      null => null,
    };
  }

  @override
  void forgetCover(Drama drama) {
    final key = '${drama.id}\u0000${drama.cover}';
    if (_isCoverIncognito(drama)) {
      _memoryCovers.remove(key);
    } else {
      _coverPaths.remove(key);
    }
  }

  @override
  Future<CoverAsset> cover(Drama drama, {bool force = false}) {
    final key = '${drama.id}\u0000${drama.cover}';
    if (force) return _loadCover(drama, key, force: true);
    final pending = _coverInflight[key];
    if (pending != null) return pending;
    final future = _loadCover(drama, key);
    _coverInflight[key] = future;
    future.whenComplete(() => _coverInflight.remove(key)).ignore();
    return future;
  }

  Future<CoverAsset> _loadCover(
    Drama drama,
    String key, {
    bool force = false,
  }) async {
    final incognito = _isCoverIncognito(drama);
    if (incognito) {
      final known = force ? null : _memoryCovers[key];
      if (known != null) {
        _authorize(drama.source);
        return CoverAsset.memory(known);
      }
    } else {
      final known = force ? null : _coverPaths[key];
      if (known != null) {
        _authorize(drama.source);
        return CoverAsset.file(known);
      }
    }
    final epoch = access?.profileEpoch;
    final result = await _call({
      'action': BridgeAction.cover,
      'drama': drama.toJson(),
      'force': force,
    });
    if (result['bytes'] case final String encoded when encoded.isNotEmpty) {
      return CoverAsset.memory(
        _rememberMemoryCover(key, base64Decode(encoded)),
      );
    }
    if (result['memory'] == true && result['heic'] == true) {
      final bytes = await _coverDecoder.convertToBytes(
        () => _call({
          'action': BridgeAction.prepareCover,
          'drama': drama.toJson(),
        }),
      );
      _authorize(drama.source);
      if (epoch != access?.profileEpoch) throw AppFailure(tr('用户已切换，请重新操作'));
      return CoverAsset.memory(_rememberMemoryCover(key, bytes));
    }
    final file = result['path'] as String? ?? '';
    if (file.isEmpty) throw AppFailure(tr('海报暂不可用'));
    if (result['heic'] != true) {
      return CoverAsset.file(_rememberCover(key, file));
    }
    final converted = await _coverDecoder.convert(
      file,
      () =>
          _call({'action': BridgeAction.prepareCover, 'drama': drama.toJson()}),
      force: force,
    );
    _authorize(drama.source);
    if (epoch != access?.profileEpoch) throw AppFailure(tr('用户已切换，请重新操作'));
    return CoverAsset.file(_rememberCover(key, converted));
  }

  String _rememberCover(String key, String path) {
    _coverPaths.remove(key);
    _coverPaths[key] = path;
    if (_coverPaths.length > 2000) _coverPaths.remove(_coverPaths.keys.first);
    return path;
  }

  Uint8List _rememberMemoryCover(String key, Uint8List bytes) {
    _memoryCovers.remove(key);
    _memoryCovers[key] = bytes;
    if (_memoryCovers.length > 200) {
      _memoryCovers.remove(_memoryCovers.keys.first);
    }
    return bytes;
  }
}
