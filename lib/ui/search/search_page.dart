import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_language.dart';
import '../../features/settings/content_translation.dart';
import '../../features/bridge/core_bridge.dart';
import '../../features/catalog/drama_feed.dart';
import '../../features/storage/local_store.dart';
import '../../core/models.dart';
import '../../features/sources/module_probe.dart';
import '../../features/sources/search_aggregate.dart';
import '../../features/sources/search_local.dart';
import '../../features/sources/source_catalog.dart';
import '../../features/sources/source_switch.dart';
import '../app_scope.dart';
import '../shell/app_shell.dart' show openPage, ShellTabForeground;
import '../detail/detail_page.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../widgets/desktop_page_header.dart';
import '../widgets/category_tabs.dart';
import '../widgets/choice_panel.dart';
import '../widgets/drama_grid.dart';
import '../widgets/follow_button.dart';
import '../widgets/focus_ring.dart';
import '../widgets/motion/motion_widgets.dart';
import '../widgets/search_field.dart';
import '../widgets/source_picker.dart';
import '../widgets/status_view.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({
    super.key,
    required this.store,
    this.source,
    this.query = '',
    this.tag = '',
    this.seed,
  });

  /// 为空表示「全部站源」：一次搜索所有已启用站源并合并结果。
  final SourceSite? source;

  final LocalStore store;
  final String query;
  final String tag;
  final Drama? seed;

  bool get aggregate => source == null;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> with WidgetsBindingObserver {
  late SourceSite? _source = widget.source;
  bool get _aggregateScope => _source == null;
  late String _tag = widget.tag.trim();
  late final _controller = TextEditingController(
    text: _tag.isEmpty ? widget.query : _tag,
  );
  final _focus = FocusNode();
  late final _translationListenable = Listenable.merge([
    contentTranslation.active,
    contentTranslation.revision,
  ]);
  List<CatalogCategory> get _categories =>
      (_source?.searchCategories ?? const []).isEmpty
      ? const []
      : [CatalogCategory.all, ..._source!.searchCategories];
  late AppRepository _repository;
  SourceCatalog? _catalog;
  DramaFeed? _results;
  AggregateSearch? _aggregate;
  String _submitted = '';
  String _category = CatalogCategory.all.id;
  List<String> _suggestions = const [];
  List<String> _remote = const [];
  final _local = LocalLibrary();
  bool _localLoadStarted = false;
  bool _aggregateRemembering = false;
  bool _stopped = false;
  bool _suspended = false;
  bool _appActive = true;
  bool _tabActive = true;
  bool _routeCurrent = true;
  int _resumeToken = 0;
  Timer? _debounce;
  int _suggestion = 0;
  final _shownSuggestions = <Object>{};
  bool _ready = false;

  static const _suggestionTimeout = Duration(seconds: 6);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tabActive = ShellTabForeground.of(context);
    _routeCurrent = ModalRoute.isCurrentOf(context) ?? true;
    if (!_ready) {
      _ready = true;
      _repository = AppScope.of(context).repository;
      final site = _source;
      _catalog = site == null ? null : SourceCatalog(_repository, site);
      _local.addAll(widget.store.recentSearches);
      for (final drama in widget.store.favorites) {
        if (_inScope(drama)) _local.add(drama.title);
      }
      for (final entry in widget.store.history) {
        if (_inScope(entry.drama)) _local.add(entry.drama.title);
      }
      final initial = _tag.isEmpty ? widget.query : _tag;
      if (initial.trim().isNotEmpty) _submit(initial);
    }
    _syncVisibility();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = switch (state) {
      AppLifecycleState.resumed || AppLifecycleState.inactive => true,
      _ => false,
    };
    if (active == _appActive) return;
    _appActive = active;
    _syncVisibility();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopSearch();
    _results?.dispose();
    _aggregate?.dispose();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _syncVisibility() {
    if (!_ready) return;
    if (_tabActive && _routeCurrent && _appActive) {
      _resumeSearch();
    } else {
      _suspendSearch();
    }
  }

  void _stopSearch() => _haltSearch(permanent: true);

  void _suspendSearch() => _haltSearch(permanent: false);

  void _haltSearch({required bool permanent}) {
    if (_stopped || (!permanent && _suspended)) return;
    if (permanent) {
      _stopped = true;
    } else {
      _suspended = true;
    }
    _resumeToken++;
    _debounce?.cancel();
    _suggestion++;
    unawaited(_repository.cancelSuggestions());
    _aggregate?.stop();
    final site = _source;
    final results = _results;
    if (site != null && results != null && results.pause()) {
      unawaited(
        _repository.cancelCatalogSearch(site.id).catchError((Object _) {}),
      );
    }
  }

  void _resumeSearch() {
    if (!_suspended || _stopped) return;
    _suspended = false;
    final token = ++_resumeToken;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || token != _resumeToken || _stopped || _suspended) return;
      if (!(_tabActive && _routeCurrent && _appActive)) return;
      final search = _aggregate;
      if (search != null) unawaited(search.resume());
      final results = _results;
      if (results != null) unawaited(results.resume());
    });
  }

  void _forget(String query) {
    unawaited(HapticFeedback.selectionClick());
    unawaited(widget.store.forgetSearch(query).catchError((Object _) {}));
  }

  void _loadResults(String query, String category) {
    _results?.dispose();
    final catalog = _catalog!;
    final tag = _tag;
    late final DramaFeed results;
    results = DramaFeed(
      load: (page, _) => tag.isEmpty
          ? catalog.search(query, page: page, category: category)
          : catalog.searchTag(
              tag,
              seed: widget.seed,
              page: page,
              isCurrent: () =>
                  mounted &&
                  _results == results &&
                  !_stopped &&
                  !_suspended &&
                  widget.store.allowsSource(catalog.source.id),
            ),
    );
    _results = results;
    results.addListener(() {
      if (_stopped || _suspended) return;
      _rememberDramas(results.items);
      setState(() {});
    });
    unawaited(results.reload());
  }

  void _submit(String text) {
    final query = text.trim();
    if (query.isEmpty) return;
    _controller.text = query;
    _focus.unfocus();
    _debounce?.cancel();
    _suggestion++;
    unawaited(_repository.cancelSuggestions());
    _remote = const [];
    if (_tag != query) _tag = '';
    final privateSearch =
        _aggregateScope &&
        widget.store.sources.any((site) => widget.store.isIncognito(site.id));
    if (_tag.isEmpty && !privateSearch) {
      _local.add(query);
      unawaited(
        widget.store
            .rememberSearch(query, source: _source?.id ?? '')
            .catchError((Object _) {}),
      );
    }
    _results?.dispose();
    _results = null;
    if (_aggregateScope) {
      _runAggregate(query);
    } else {
      _loadResults(query, _category);
    }
    setState(() {
      _submitted = query;
      _suggestions = const [];
    });
  }

  void _runAggregate(String query) {
    final search = _aggregate ??= AggregateSearch(
      repository: _repository,
      sources: [
        for (final site in widget.store.sources)
          if (site.available && widget.store.allowsSource(site.id)) site,
      ],
    );
    if (!_aggregateRemembering) {
      _aggregateRemembering = true;
      search.addListener(() => _rememberDramas(search.items));
    }
    unawaited(search.search(query));
  }

  void _rememberDramas(Iterable<Drama> dramas) {
    for (final drama in dramas) {
      if (_inScope(drama)) _local.add(drama.title);
    }
  }

  void _selectCategory(String id) {
    if (id == _category) return;
    _category = id;
    if (_submitted.isNotEmpty) {
      _loadResults(_submitted, id);
    }
    setState(() {});
  }

  String _categoryName(CatalogCategory tab) =>
      tab.id == CatalogCategory.all.id ? tr(tab.name) : tab.name;

  String _categoryLabel(CatalogCategory tab) {
    final name = _categoryName(tab);
    final english = contentTranslation.active.value
        ? contentTranslation.lookup(name)
        : null;
    return english == null ? name : '$name · $english';
  }

  Future<void> _pickCategory(BuildContext anchor) async {
    final value = await showChoicePanel<String>(
      context: anchor,
      title: tr('全部分类'),
      options: [
        for (final tab in _categories)
          ChoiceOption(
            tab.id,
            _categoryName(tab),
            translate: contentTranslation.active.value
                ? _categoryName(tab)
                : null,
          ),
      ],
      selected: _category,
      grid: ChoiceGrid.categories,
    );
    if (value != null) _selectCategory(value);
  }

  Widget? _categoryTabs(BuildContext context) {
    if (_categories.isEmpty) return null;
    final form = AppScope.formFactorOf(context);
    final inset = switch (form) {
      FormFactor.phone => 0.0,
      FormFactor.pad || FormFactor.window => 24.0,
      FormFactor.television => televisionInset,
    };
    return ListenableBuilder(
      listenable: _translationListenable,
      builder: (context, _) => Padding(
        padding: EdgeInsets.symmetric(horizontal: inset),
        child: CategoryTabs<String>(
          options: [
            for (final tab in _categories)
              ChoiceOption(tab.id, _categoryLabel(tab)),
          ],
          selected: _category,
          onSelected: _selectCategory,
          onShowAll: _pickCategory,
        ),
      ),
    );
  }

  void _changed(String text) {
    _debounce?.cancel();
    unawaited(_repository.cancelSuggestions());
    final query = text.trim();
    final generation = ++_suggestion;
    _remote = const [];
    if (query.isEmpty) {
      setState(() => _suggestions = const []);
      return;
    }
    setState(() => _suggestions = _compose(query));
    _ensureLocalCatalog();
    if (_suggestSites().isEmpty) return;
    _debounce = Timer(const Duration(milliseconds: 250), () async {
      try {
        final items = await _suggestAll(query);
        if (mounted && generation == _suggestion) {
          _remote = items;
          setState(() => _suggestions = _compose(query));
        }
      } catch (_) {}
    });
  }

  List<String> _compose(String query) =>
      composeSuggestions(query, remote: _remote, local: _local.match(query));

  /// 电视字母键盘的候选：本机联想加上站点联想，规则与输入框下拉一致。
  Future<List<String>> _matches(String query) async {
    _ensureLocalCatalog();
    final local = _local.match(query);
    if (_suggestSites().isEmpty) {
      return composeSuggestions(query, local: local);
    }
    return composeSuggestions(
      query,
      remote: await _suggestAll(query),
      local: local,
    );
  }

  bool _inScope(Drama drama) => _source == null || drama.source == _source!.id;

  void _ensureLocalCatalog() {
    if (_localLoadStarted) return;
    _localLoadStarted = true;
    unawaited(_loadLocalCatalog());
  }

  /// 没有联想能力的站源用本机缓存的目录兜底；缓存为空时只是一次空读取。
  Future<void> _loadLocalCatalog() async {
    final sites = _aggregateScope
        ? [
            for (final site in widget.store.sources)
              if (site.available && !site.searchSuggestions) site,
          ]
        : [if (_source!.available && !_source!.searchSuggestions) _source!];
    var added = false;
    for (final site in sites) {
      if (!mounted || _stopped || _suspended) return;
      try {
        final page = await _repository.cached(site.id);
        if (!mounted || _stopped || _suspended) return;
        for (final drama in page.items) {
          if (_inScope(drama)) {
            _local.add(drama.title);
            added = true;
          }
        }
      } catch (_) {}
    }
    try {
      final jobs = await _repository.downloads();
      if (!mounted || _stopped || _suspended) return;
      for (final job in jobs) {
        if (_inScope(job.drama)) {
          _local.add(job.drama.title);
          added = true;
        }
      }
    } catch (_) {}
    if (!added) return;
    final query = _controller.text.trim();
    if (mounted && query.isNotEmpty && query != _submitted) {
      setState(() => _suggestions = _compose(query));
    }
  }

  /// 参与联想词的站源：单源页面只有它自己，「全部站源」页面是所有支持
  /// 联想词的已启用站源。
  List<SourceSite> _suggestSites() {
    final site = _source;
    if (site != null) return site.searchSuggestions ? [site] : const [];
    return [
      for (final item in widget.store.sources)
        if (item.available && item.searchSuggestions) item,
    ];
  }

  /// 多源联想词：并发问一遍，按名次轮流合并。单源时直接透传。
  Future<List<String>> _suggestAll(String query) async {
    final sites = _suggestSites();
    if (sites.isEmpty) return const [];
    if (sites.length == 1) {
      return _repository
          .suggestions(sites.first.id, query)
          .timeout(_suggestionTimeout, onTimeout: () => const <String>[])
          .catchError((Object _) => const <String>[]);
    }
    final lists = await Future.wait([
      for (final site in sites)
        _repository
            .suggestions(site.id, query)
            .timeout(_suggestionTimeout, onTimeout: () => const <String>[])
            .catchError((Object _) => const <String>[]),
    ]);
    return mergeSuggestions(lists);
  }

  void _open(Drama drama, {List<SourceAlternative> alternatives = const []}) =>
      openPage<void>(
        context,
        (_) => DetailPage(
          store: widget.store,
          drama: drama,
          alternatives: alternatives,
        ),
      );

  /// 这部片被多个站源收录时，先让用户挑一个源，再打开详情。
  Future<void> _pickSource(Drama drama) async {
    final search = _aggregate;
    if (search == null) return;
    final alternatives = search.alternativesOf(drama);
    if (alternatives.length < 2) {
      _open(drama, alternatives: alternatives);
      return;
    }
    final picked = await showSourcePickerSheet(
      context,
      drama: drama,
      unavailable: (source) =>
          moduleHealthUnavailable(widget.store.moduleHealth[source]),
      load: (_) async => alternatives,
    );
    if (picked == null || !mounted) return;
    _open(picked, alternatives: alternatives);
  }

  void _switchScope() => _setScope(!_aggregateScope);

  void _setScope(bool all) {
    if (all == _aggregateScope) return;
    final site = all ? null : _activeSource();
    if (!all && site == null) return;
    final query = _submitted.isNotEmpty ? _submitted : _controller.text.trim();
    _suspendSearch();
    _results?.dispose();
    _aggregate?.dispose();
    setState(() {
      _source = site;
      _catalog = site == null ? null : SourceCatalog(_repository, site);
      _results = null;
      _aggregate = null;
      _aggregateRemembering = false;
      _tag = '';
      _category = CatalogCategory.all.id;
      _suspended = false;
      _submitted = '';
      _suggestions = const [];
    });
    if (query.isNotEmpty) _submit(query);
    _syncVisibility();
  }

  void _clearTag() {
    _tag = '';
    _submit(_controller.text);
  }

  Widget? _filters(BuildContext context) => _tag.isEmpty
      ? _categoryTabs(context)
      : Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: _inset(context)),
            child: InputChip(label: Text(_tag), onDeleted: _clearTag),
          ),
        );

  SourceSite? _activeSource() {
    final id = widget.store.source;
    final sites = widget.store.sources;
    if (sites.isEmpty) return null;
    for (final site in sites) {
      if (site.id == id) return site;
    }
    return sites.first;
  }

  Widget _guardExit(Widget child) => PopScope(
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) _stopSearch();
    },
    child: child,
  );

  Widget _desktop(BuildContext context) {
    final root = ModalRoute.settingsOf(context)?.name == 'search';
    final filters = _filters(context);
    final scopeTarget = _source?.name ?? tr('全部站源');
    final searchTemplate = tr('在 {0} 中搜索');
    return _guardExit(
      Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  DesktopTokens.pageInset,
                  DesktopTokens.headerTop,
                  DesktopTokens.pageInset,
                  DesktopTokens.gap,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: DesktopTokens.headerHeight,
                  ),
                  child: Row(
                    spacing: 12,
                    children: [
                      if (!root) const BackButton(),
                      Expanded(
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                              maxWidth: DesktopTokens.searchMaxWidth,
                            ),
                            child: DesktopSearchField(
                              controller: _controller,
                              focusNode: _focus,
                              autofocus:
                                  widget.tag.isEmpty && widget.query.isEmpty,
                              hint: tr('在 {0} 中搜索', [scopeTarget]),
                              hintWidget: SlotText(
                                template: searchTemplate,
                                value: scopeTarget,
                                order: _aggregateScope ? 1 : 0,
                              ),
                              onChanged: _changed,
                              onSubmitted: _submit,
                            ),
                          ),
                        ),
                      ),
                      if (_tag.isEmpty)
                        DesktopSegmentedControl(
                          inset: 0,
                          top: 0,
                          keyPrefix: 'search-scope',
                          options: {'current': tr('当前站源'), 'all': tr('全部站源')},
                          selected: _aggregateScope ? 'all' : 'current',
                          onSelected: (id) => _setScope(id == 'all'),
                        ),
                    ],
                  ),
                ),
              ),
              ?filters,
              Expanded(child: FadeSwitcher(child: _body(context))),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (AppScope.formFactorOf(context) == FormFactor.window) {
      return _desktop(context);
    }
    final site = _source;
    final field = SearchField(
      hint: site == null ? tr('搜索全部站源') : tr('在 {0} 中搜索', [site.name]),
      controller: _controller,
      focusNode: _focus,
      autofocus: widget.query.isEmpty && _tag.isEmpty,
      onChanged: _changed,
      onSubmitted: _submit,
      letterKeyboard: widget.store.televisionKeyboard,
      matches: _matches,
    );
    final scope = IconButton(
      icon: Icon(
        _aggregateScope
            ? Icons.filter_alt_outlined
            : Icons.travel_explore_rounded,
      ),
      tooltip: tr(_aggregateScope ? '只看当前站源' : '搜索全部站源'),
      onPressed: _switchScope,
    );
    final tabs = _filters(context);
    if (AppScope.of(context).television) {
      return _guardExit(
        Scaffold(
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  televisionInset,
                  27,
                  televisionInset,
                  0,
                ),
                child: Row(
                  children: [
                    Expanded(child: field),
                    const SizedBox(width: 8),
                    scope,
                  ],
                ),
              ),
              if (tabs != null) ...[const SizedBox(height: 8), tabs],
              Expanded(child: FadeSwitcher(child: _body(context))),
            ],
          ),
        ),
      );
    }
    return _guardExit(
      Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          title: Padding(
            padding: const EdgeInsets.only(right: 8),
            child: field,
          ),
          actions: [scope, const SizedBox(width: 8)],
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: tabs == null
              ? FadeSwitcher(child: _body(context))
              : Column(
                  children: [
                    tabs,
                    Expanded(child: FadeSwitcher(child: _body(context))),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final television = AppScope.of(context).television;
    if (_suggestions.isNotEmpty && _controller.text.trim() != _submitted) {
      return ListView(
        dragStartBehavior: AppScope.dragStartOf(context),
        key: const ValueKey('suggest'),
        padding: television
            ? const EdgeInsets.fromLTRB(televisionInset, 8, televisionInset, 27)
            : const EdgeInsets.symmetric(vertical: 8),
        children: [
          for (final (index, item) in _suggestions.indexed)
            EnterOnce(
              key: ValueKey(index),
              id: item,
              played: _shownSuggestions,
              index: index,
              child: TileFocus(
                builder: (focusNode) => ListTile(
                  focusNode: focusNode,
                  leading: const Icon(Icons.search_rounded),
                  title: Text(item),
                  onTap: () => _submit(item),
                ),
              ),
            ),
        ],
      );
    }
    if (_aggregateScope) return _aggregateBody(context);
    final results = _results;
    if (results == null) {
      return KeyedSubtree(
        key: const ValueKey('recent'),
        child: _recent(context),
      );
    }
    if (results.items.isEmpty) {
      if (results.loading) {
        return StatusView.loading(key: ValueKey('loading'), title: tr('正在搜索'));
      }
      if (results.error.isNotEmpty) {
        return StatusView(
          key: const ValueKey('error'),
          title: tr('搜索失败'),
          message: results.error,
          icon: Icons.cloud_off_rounded,
          action: tr('重试'),
          onAction: () => results.reload(),
        );
      }
      final aggregate = _canAggregate;
      return StatusView(
        key: const ValueKey('empty'),
        title: tr('没有找到「{0}」', [_submitted]),
        message: tr('换个关键词试试'),
        icon: Icons.search_off_rounded,
        action: aggregate ? tr('搜索全部站源') : null,
        onAction: aggregate ? _switchScope : null,
      );
    }
    final inset = _inset(context);
    return ListenableBuilder(
      key: ValueKey(('results', _submitted, _category)),
      listenable: widget.store,
      builder: (context, _) => AutoLoadMore(
        feed: results,
        child: CustomScrollView(
          dragStartBehavior: AppScope.dragStartOf(context),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                inset,
                television ? 16 : 8,
                inset,
                0,
              ),
              sliver: DramaSliverGrid(
                items: results.items,
                watchedOf: (drama) => widget.store.watched(drama.id) != null,
                autofocus: television,
                showScore: true,
                showQuality: true,
                onOpen: _open,
                onMore: (drama) => quickFollow(context, widget.store, drama),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                inset,
                8,
                inset,
                television ? 27 : 16,
              ),
              sliver: SliverToBoxAdapter(child: FeedFooter(feed: results)),
            ),
          ],
        ),
      ),
    );
  }

  bool get _canAggregate => widget.store.sources.length > 1;

  double _inset(BuildContext context) => AppScope.of(context).television
      ? televisionInset
      : AppScope.formFactorOf(context) == FormFactor.phone
      ? 16.0
      : 24.0;

  Widget _aggregateBody(BuildContext context) {
    final search = _aggregate;
    if (search == null || !search.active) {
      return KeyedSubtree(
        key: const ValueKey('recent'),
        child: _recent(context),
      );
    }
    return ListenableBuilder(
      listenable: search,
      builder: (context, _) {
        final chips = _sourceChips(context, search);
        return Column(
          children: [
            ?chips,
            Expanded(child: _aggregateResults(context, search)),
          ],
        );
      },
    );
  }

  /// 源筛选 chip：告诉用户每个站源各命中多少条，也允许只看某一路。
  Widget? _sourceChips(BuildContext context, AggregateSearch search) {
    final hits = search.hitSources;
    if (hits.length < 2) return null;
    final inset = _inset(context);
    Widget chip(String id, String label, int count) => FocusRing(
      radius: 8,
      child: ChoiceChip(
        key: ValueKey('aggregate-source-${id.isEmpty ? 'all' : id}'),
        label: Text('$label $count'),
        showCheckmark: false,
        selected: search.filter == id,
        onSelected: (_) => search.setFilter(id),
      ),
    );
    // 高度交给 chip 自己决定：写死高度会切掉 chip 的点击区域。
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.fromLTRB(inset, 4, inset, 4),
      child: Row(
        spacing: 8,
        children: [
          chip('', tr('全部'), search.totalCount),
          for (final hit in hits)
            chip(hit.source.id, hit.source.name, hit.count),
        ],
      ),
    );
  }

  Widget _aggregateResults(BuildContext context, AggregateSearch search) {
    final television = AppScope.of(context).television;
    final items = search.items;
    if (items.isEmpty) {
      if (search.loading) {
        return StatusView.loading(
          key: const ValueKey('loading'),
          title: tr('正在搜索 {0} 个站源', [search.pendingCount]),
        );
      }
      final failed = search.failedCount;
      if (failed > 0 && failed >= search.results.length) {
        return StatusView(
          key: const ValueKey('error'),
          title: tr('搜索失败'),
          message: search.results
              .where((result) => result.failed)
              .map((result) => '${result.source.name}：${result.error}')
              .join('\n'),
          icon: Icons.cloud_off_rounded,
          action: tr('重试'),
          onAction: () => unawaited(search.retry()),
        );
      }
      return StatusView(
        key: const ValueKey('empty'),
        title: tr('没有找到「{0}」', [_submitted]),
        message: tr('已搜索 {0} 个站源', [search.doneCount]),
        icon: Icons.search_off_rounded,
      );
    }
    final inset = _inset(context);
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, television ? 16 : 8, inset, 0),
          sliver: DramaSliverGrid(
            items: items,
            watchedOf: (drama) => widget.store.watched(drama.id) != null,
            subtitleOf: _originLabel,
            // 电视端没有指针，副标题点不了，换源走详情页的按钮。
            subtitleTapOf: television
                ? null
                : (drama) => search.alternativesOf(drama).length > 1
                      ? () => unawaited(_pickSource(drama))
                      : null,
            autofocus: television,
            showScore: true,
            showQuality: true,
            onOpen: (drama) =>
                _open(drama, alternatives: search.alternativesOf(drama)),
            onMore: (drama) => quickFollow(context, widget.store, drama),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 8, inset, television ? 27 : 16),
          sliver: SliverToBoxAdapter(child: _aggregateFooter(context, search)),
        ),
      ],
    );
  }

  /// 合并后的卡片要标出来源：哪一路给的，以及还有几路也有这部片。
  String? _originLabel(Drama drama) {
    final search = _aggregate;
    if (search == null) return null;
    final origins = search.originsOf(drama);
    if (origins.isEmpty) return null;
    final label = origins.length > 1
        ? tr('{0} 等 {1} 源', [origins.first.name, origins.length])
        : origins.first.name;
    final badge = drama.badge;
    return badge.isEmpty ? label : '$label · $badge';
  }

  Widget _aggregateFooter(BuildContext context, AggregateSearch search) {
    final style = Theme.of(context).textTheme.bodySmall;
    if (search.loading) {
      final label = search.rescuing
          ? tr('正在补搜慢站源 {0}/{1}', [search.rescuingDone, search.rescuingTotal])
          : tr('已搜 {0}/{1} 个站源', [search.doneCount, search.sourceCount]);
      return Row(
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 8),
          Text(label, style: style),
        ],
      );
    }
    if (search.failedCount > 0) {
      return Text(
        tr('已搜索 {0} 个站源，{1} 个未返回结果', [search.doneCount, search.failedCount]),
        style: style,
      );
    }
    return Text(tr('已搜索 {0} 个站源', [search.doneCount]), style: style);
  }

  Widget _recent(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final recent = widget.store.recentSearches;
      return FadeSwitcher(child: _recentContent(context, recent));
    },
  );

  Widget _recentContent(BuildContext context, List<String> recent) {
    if (recent.isEmpty) {
      return StatusView(
        key: const ValueKey('empty'),
        title: _aggregateScope
            ? tr('搜索全部站源')
            : tr('在 {0} 中搜索', [_source!.name]),
        message: tr('输入剧名或关键词'),
        icon: Icons.search_rounded,
      );
    }
    final theme = Theme.of(context);
    return ListView(
      dragStartBehavior: AppScope.dragStartOf(context),
      key: const ValueKey('recent'),
      padding: AppScope.of(context).television
          ? const EdgeInsets.fromLTRB(televisionInset, 8, televisionInset, 27)
          : const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                tr('最近搜索'),
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            FocusRing(
              radius: 999,
              child: TextButton(
                onPressed: () => widget.store.clearRecentSearches().catchError(
                  (Object _) {},
                ),
                child: Text(tr('清空')),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        AnimatedSize(
          duration: Motion.of(context, Motion.medium),
          curve: Motion.enter,
          alignment: Alignment.topLeft,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final query in recent)
                FocusRing(
                  radius: 8,
                  child: GestureDetector(
                    onLongPress: () => _forget(query),
                    onSecondaryTap: () => _forget(query),
                    child: ActionChip(
                      avatar: const Icon(Icons.history_rounded, size: 16),
                      label: Text(query),
                      onPressed: () => _submit(query),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
