part of 'core_bridge.dart';

mixin _ReadingRepository on _NativeRepositoryBase {
  @override
  Future<DramaDetail> detail(Drama drama) async => DramaDetail.fromJson(
    await _call({'action': BridgeAction.detail, 'drama': drama.toJson()}),
  );

  @override
  Future<List<ComicPage>> comicPages(Drama drama, Episode episode) async {
    final result = await _call({
      'action': BridgeAction.comicPages,
      'source': drama.source,
      'drama': drama.toJson(),
      'chapter': episode.raw,
      'index': episode.number,
    });
    return [
      for (final row in result['pages'] as List? ?? const [])
        if (row is Map) ComicPage.fromJson(Map<String, dynamic>.from(row)),
    ].where((page) => page.url.isNotEmpty || page.hasText).toList();
  }

  @override
  Future<String?> comicImage(
    String source,
    String url, {
    String referer = '',
  }) async {
    if (url.isEmpty) return null;
    final result = await _call({
      'action': BridgeAction.comicImage,
      'source': source,
      'url': url,
      'referer': referer,
    });
    final file = result['path'] as String? ?? '';
    return file.isEmpty ? null : file;
  }

  @override
  Future<NovelChapter> novelText(Drama drama, Episode episode) async =>
      NovelChapter.fromJson(
        await _call({
          'action': BridgeAction.novelText,
          'source': drama.source,
          'drama': drama.toJson(),
          'chapter': episode.raw,
          'index': episode.number,
        }),
      );

  @override
  Future<List<LibraryKind>> libraryKinds(String source) async {
    final result = await _call({
      'action': BridgeAction.libraryKinds,
      'source': source,
    });
    return [
      for (final row in result['kinds'] as List? ?? const [])
        if (row is Map) LibraryKind.fromJson(Map<String, dynamic>.from(row)),
    ].where((kind) => kind.id.isNotEmpty).toList();
  }

  @override
  Future<LibraryPage> libraryItems(
    String source,
    String kind, {
    int page = 1,
  }) async {
    final result = await _call({
      'action': BridgeAction.libraryItems,
      'source': source,
      'kind': kind,
      'page': page,
    });
    return LibraryPage(
      kind: kind,
      page: page,
      hasMore: result['hasMore'] == true,
      items: [
        for (final row in result['items'] as List? ?? const [])
          if (row is Map) Drama.fromJson(Map<String, dynamic>.from(row)),
      ],
    );
  }

  @override
  Future<bool> libraryWrite(
    String source,
    String kind,
    Drama drama, {
    required bool add,
  }) async {
    final result = await _call({
      'action': BridgeAction.libraryWrite,
      'source': source,
      'kind': kind,
      'drama': drama.toJson(),
      'add': add,
    });
    if (result['ok'] == true) return true;
    throw Exception(result['message'] as String? ?? tr('该站源不支持写入收藏'));
  }

  @override
  Future<Map<String, Object?>> moduleSettings(String source) async {
    final result = await _call({
      'action': BridgeAction.moduleSettings,
      'source': source,
    });
    return Map<String, Object?>.from(result['settings'] as Map? ?? const {});
  }

  @override
  Future<Map<String, Object?>> saveModuleSettings(
    String source,
    Map<String, Object?> values,
  ) async {
    final result = await _call({
      'action': BridgeAction.saveModuleSettings,
      'source': source,
      'values': values,
    });
    return Map<String, Object?>.from(result['settings'] as Map? ?? const {});
  }
}
