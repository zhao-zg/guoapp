part of 'core_bridge.dart';

mixin _CatalogRepository on _NativeRepositoryBase {
  @override
  Future<void> cancelCatalog() => _cancelReadsMatching(
    (scope) =>
        scope.startsWith('catalog-') || scope.startsWith('catalogSearch-'),
  );
  @override
  Future<void> cancelCatalogSearches() => _cancelReads('catalogSearch-');
  @override
  Future<void> cancelCatalogSearch(String source) =>
      _cancelReadsMatching((scope) => scope == 'catalogSearch-$source');
  @override
  Future<void> cancelSuggestions() => _cancelReads('suggestions');
  @override
  Future<void> cancelRecommendations() => _cancelReads('recommendations-');

  @override
  Future<CatalogPage> recommendations(
    String source,
    String genre, {
    bool more = false,
    bool force = false,
  }) async {
    _authorize(source, browse: true);
    final result = await _read('recommendations-$source-$genre', {
      'action': BridgeAction.recommendations,
      'source': source,
      'category': genre,
      'command': more ? 'more' : '',
      'force': force,
    });
    this._recordVerifiedModuleHealth(source, result['verifiedItems']);
    _ingestCoverPaths(result['coverPaths']);
    return CatalogPage.fromJson(result);
  }

  @override
  Future<Drama?> supplementMetadata(Drama drama) async {
    if (!SourceSite.byId(drama.source).metadata) return null;
    final result = await _read('metadata', {
      'action': BridgeAction.metadata,
      'drama': drama.toJson(),
    });
    return Drama.fromJson(Map<String, dynamic>.from(result['drama'] as Map));
  }

  @override
  Future<Drama> followCheck(Drama drama, {bool force = false}) async {
    _authorize(drama.source);
    final result = await _call({
      'action': BridgeAction.followCheck,
      'drama': drama.toJson(),
      if (force) 'force': true,
    });
    return Drama.fromJson(Map<String, dynamic>.from(result['drama'] as Map));
  }

  @override
  Future<List<DramaSeason>> followSeasons(
    Drama drama, {
    bool force = false,
  }) async {
    _authorize(drama.source);
    final result = await _call({
      'action': BridgeAction.followSeasons,
      'drama': drama.toJson(),
      if (force) 'force': true,
    });
    return [
      for (final row in result['items'] as List? ?? const [])
        DramaSeason.fromJson(Map<String, dynamic>.from(row as Map)),
    ];
  }

  @override
  bool get supportsSourceManagement => true;

  @override
  Future<List<RankingBoard>> rankingBoards() async {
    if (access != null && !access!.locked && !access!.canBrowse) {
      return const [];
    }
    final result = await _call({'action': BridgeAction.rankingBoards});
    return [
          for (final row in result['items'] as List? ?? [])
            RankingBoard.fromJson(Map<String, dynamic>.from(row as Map)),
        ]
        .where(
          (board) =>
              SourceSite.isAvailable(board.source) &&
              (access?.allowsSource(board.source) ?? true),
        )
        .toList();
  }

  @override
  Future<RankingPage> rankings(
    RankingBoard board, {
    int page = 1,
    bool force = false,
  }) async {
    _authorize(board.source, browse: true);
    final result = await _call({
      'action': BridgeAction.rankings,
      'board': board.id,
      'page': page,
      'force': force,
    });
    _ingestCoverPaths(result['coverPaths']);
    return RankingPage.fromJson(result);
  }

  @override
  Future<List<String>> suggestions(String source, String query) async {
    _authorize(source, browse: true);
    // 每个站源一个 scope：聚合搜索会同时向多个源要联想词，共用一个 scope 时
    // `_activeReads` 只会记住最后一次调用，取消就会漏掉其它还在跑的请求。
    final result = await _read('suggestions-$source', {
      'action': BridgeAction.suggestions,
      'source': source,
      'query': query,
    });
    return (result['items'] as List? ?? []).whereType<String>().toList();
  }

  @override
  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  }) async {
    final result = await _read('categories-$source', {
      'action': BridgeAction.categories,
      'source': source,
      'force': force,
    });
    return [
      for (final row in result['items'] as List? ?? const [])
        CatalogCategory.fromJson(_stringMap(row)),
    ];
  }

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    String lane = '',
    bool force = false,
  }) async {
    final result = await _read(
      switch ((query.isEmpty, lane.isEmpty)) {
        (false, _) => 'catalogSearch-$source',
        (true, true) => 'catalog-$source',
        (true, false) => 'catalog-$source-$lane',
      },
      {
        'action': BridgeAction.catalog,
        'source': source,
        'page': page,
        'query': query,
        'category': category,
        'force': force,
      },
    );
    this._recordVerifiedModuleHealth(source, result['verifiedItems']);
    _ingestCoverPaths(result['coverPaths']);
    return CatalogPage.fromJson(result);
  }

  @override
  Future<CatalogPage> cached(String source, {String category = ''}) =>
      _cached(source, category: category);

  @override
  Future<CatalogPage> cachedForTagSearch(String source) {
    _authorize(source, browse: true);
    return _cached(source, allCategories: true);
  }

  Future<CatalogPage> _cached(
    String source, {
    String category = '',
    bool allCategories = false,
  }) async {
    final result = await _call({
      'action': BridgeAction.cached,
      'source': source,
      if (allCategories) 'allCategories': true,
      'category': category,
    });
    _ingestCoverPaths(result['coverPaths']);
    return CatalogPage.fromJson(result);
  }
}
