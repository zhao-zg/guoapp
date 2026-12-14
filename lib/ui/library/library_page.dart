import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../../reader_progress.dart';
import '../../reading_models.dart';
import '../../reading_offline.dart';
import '../../reading_offline_novel.dart';
import '../app_scope.dart';
import '../detail/detail_page.dart';
import '../widgets/status_view.dart';

class _ReadingBadge extends StatelessWidget {
  const _ReadingBadge({required this.source, required this.dramaId});
  final String source;
  final String dramaId;

  Future<({ReaderProgress? progress, int cached})> _load() async {
    final progress = await readReaderProgress(dramaId);
    final cached = (await offlineChaptersOf(source, dramaId)).length;
    return (progress: progress, cached: cached);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _load(),
    builder: (context, snapshot) {
      final data = snapshot.data;
      if (data == null) return const SizedBox.shrink();
      final progress = data.progress;
      final cached = data.cached;
      if ((progress == null || progress.chapter <= 0) && cached == 0) {
        return const SizedBox.shrink();
      }
      final label = [
        if (progress != null && progress.chapter > 0)
          tr('读到第 {0} 话', [progress.chapter + 1]),
        if (cached > 0) tr('缓存 {0} 话', [cached]),
      ].join(' · ');
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      );
    },
  );
}

class LibraryShelfPage extends StatefulWidget {
  const LibraryShelfPage({super.key, required this.store});
  final LocalStore store;

  @override
  State<LibraryShelfPage> createState() => _LibraryShelfPageState();
}

class _LibraryShelfPageState extends State<LibraryShelfPage> {
  String _source = '';
  String _kind = '';
  int _page = 1;
  bool _loading = false;
  bool _hasMore = false;
  String? _error;
  List<Drama> _items = const [];

  List<SourceSite> get _sources => [
    for (final site in SourceSite.allValues)
      if (site.libraryKinds.isNotEmpty) site,
  ];

  List<LibraryKind> get _kinds =>
      _sources
          .where((site) => site.id == _source)
          .expand((site) => site.libraryKinds)
          .toList();

  @override
  void initState() {
    super.initState();
    final sources = _sources;
    if (sources.isEmpty) return;
    _source = sources.first.id;
    _kind = sources.first.libraryKinds.first.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_load());
    });
  }

  Future<void> _load() async {
    if (_source.isEmpty || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await AppScope.of(context).repository.libraryItems(
        _source,
        _kind,
        page: _page,
      );
      if (!mounted) return;
      setState(() {
        _items = [..._items, ...page.items];
        _hasMore = page.hasMore;
        _loading = false;
      });
    } catch (failure) {
      if (!mounted) return;
      setState(() {
        _error = '$failure';
        _loading = false;
      });
    }
  }

  void _select(String source, String kind) {
    if (_loading) return;
    setState(() {
      _source = source;
      _kind = kind;
      _page = 1;
      _items = const [];
      _hasMore = false;
    });
    unawaited(_load());
  }

  void _nextPage() {
    if (!_hasMore || _loading) return;
    _page += 1;
    unawaited(_load());
  }

  Widget _filters() {
    final theme = Theme.of(context);
    final sources = _sources;
    if (sources.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(tr('当前没有支持书架的站源')),
      );
    }
    final kinds = _kinds;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            children: [
              for (final site in sources)
                ChoiceChip(
                  label: Text(site.entryName),
                  selected: site.id == _source,
                  onSelected: (_) => _select(
                    site.id,
                    site.libraryKinds.first.id,
                  ),
                ),
            ],
          ),
          if (kinds.length > 1)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final kind in kinds)
                    FilterChip(
                      label: Text(kind.name),
                      selected: kind.id == _kind,
                      onSelected: (_) => _select(_source, kind.id),
                    ),
                ],
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 4),
              child: Text(
                kinds.isEmpty ? '' : kinds.first.name,
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }

  Widget _body() {
    if (_sources.isEmpty) {
      return const Center(child: Text('当前没有支持书架的站源'));
    }
    final error = _error;
    if (error != null) {
      return StatusView(
        title: tr('书架加载失败'),
        message: error,
        icon: Icons.error_outline_rounded,
        action: tr('重试'),
        onAction: () => unawaited(_load()),
      );
    }
    if (_loading && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_items.isEmpty) {
      return StatusView(
        title: tr('书架是空的'),
        message: tr('在站源网页收藏作品后，这里会同步显示。'),
        icon: Icons.collections_bookmark_outlined,
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
      itemCount: _items.length + (_hasMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= _items.length) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Center(
              child: _loading
                  ? const SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : TextButton(
                      onPressed: _nextPage,
                      child: Text(tr('加载更多')),
                    ),
            ),
          );
        }
        final drama = _items[index];
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: Text(
            drama.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            [
              drama.kindLabel,
              if (drama.category.isNotEmpty) drama.category,
              if (drama.episodes > 0) tr('{0} 话', [drama.episodes]),
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (drama.isReading)
                _ReadingBadge(source: drama.source, dramaId: drama.id),
              const Icon(Icons.chevron_right_rounded),
            ],
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => DetailPage(store: widget.store, drama: drama),
            ),
          ),
        );
      },
    );
  }

  Future<void> _manageCache() async {
    final chapters = await allOfflineChapters();
    final novels = await allOfflineNovels();
    if (!mounted) return;
    final action = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('本地缓存')),
        content: Text(
          tr('漫画 {0} 话 · 小说 {1} 章', [chapters.length, novels.length]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'clear'),
            child: Text(tr('清空缓存')),
          ),
        ],
      ),
    );
    if (action != 'clear') return;
    await clearAllOfflineChapters();
    await clearAllOfflineNovels();
    if (!mounted) return;
    unawaited(_load());
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(tr('已清空本地缓存'))));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(tr('书架')),
      actions: [
        IconButton(
          tooltip: tr('本地缓存'),
          onPressed: _manageCache,
          icon: const Icon(Icons.cleaning_services_outlined),
        ),
      ],
    ),
    body: SafeArea(
      bottom: false,
      child: Column(
        children: [
          _filters(),
          const Divider(height: 1),
          Expanded(child: _body()),
        ],
      ),
    ),
  );
}
