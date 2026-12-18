import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../../features/bridge/core_bridge.dart';
import '../../core/models.dart';
import '../../features/reader/reader_progress.dart';
import '../../core/reading_models.dart';
import '../../features/reader/reading_downloads.dart';
import '../../features/reader/reading_offline.dart';
import '../shared/reader_verify.dart';

class ComicReaderPage extends StatefulWidget {
  const ComicReaderPage({
    super.key,
    required this.repository,
    required this.drama,
    required this.episodes,
    required this.startIndex,
  });
  final AppRepository repository;
  final Drama drama;
  final List<Episode> episodes;
  final int startIndex;

  @override
  State<ComicReaderPage> createState() => _ComicReaderPageState();
}

class _ComicReaderPageState extends State<ComicReaderPage> {
  int _chapter = 0;
  int _page = 0;
  List<Episode> _episodes = const [];
  bool _refreshingEpisodes = false;
  int _loadGeneration = 0;
  List<ComicPage> _pages = const [];
  bool _loading = true;
  bool _webtoon = true;
  bool _cached = false;
  bool _downloading = false;
  String? _error;
  final _controller = PageController();
  final _scrollController = ScrollController();
  final _webtoonKey = GlobalKey();
  final _images = <String, Future<String?>>{};
  final _ratios = <String, double>{};
  var _pageKeys = <GlobalKey>[];
  int _offset = 0;
  bool _trackPending = false;
  bool _settlePending = false;
  bool _jumping = false;
  int? _pendingOffset;
  int? _anchorPage;
  double? _anchorTop;

  Episode get _episode => _episodes[_chapter];

  @override
  void initState() {
    super.initState();
    _episodes = List.of(widget.episodes);
    _chapter = widget.startIndex.clamp(0, _episodes.length - 1);
    unawaited(_restore());
  }

  @override
  void dispose() {
    _save();
    _scrollController.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    final saved = await readReaderProgress(widget.drama.id);
    if (!mounted) return;
    if (_episodes.length <= 1 || widget.drama.episodes > _episodes.length) {
      await _refreshEpisodes();
      if (!mounted) return;
    }
    if (saved != null &&
        saved.chapter >= 0 &&
        saved.chapter < _episodes.length) {
      _chapter = saved.chapter;
      _page = saved.page;
      _offset = saved.offset < 0 ? 0 : saved.offset;
    }
    _pendingOffset = _offset;
    await _load();
  }

  Future<void> _refreshEpisodes() async {
    if (_refreshingEpisodes) return;
    _refreshingEpisodes = true;
    try {
      final detail = await widget.repository.detail(widget.drama);
      if (!mounted || detail.episodes.length <= _episodes.length) return;
      final current = _episode;
      var index = detail.episodes.indexWhere(
        (episode) => episode.id.isNotEmpty && episode.id == current.id,
      );
      if (index < 0) {
        index = detail.episodes.indexWhere(
          (episode) =>
              episode.title == current.title &&
              episode.number == current.number,
        );
      }
      setState(() {
        _episodes = detail.episodes;
        _chapter = index >= 0
            ? index
            : _chapter.clamp(0, detail.episodes.length - 1);
      });
    } catch (_) {
      return;
    } finally {
      _refreshingEpisodes = false;
    }
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    setState(() {
      _loading = true;
      _error = null;
      _pages = const [];
      _images.clear();
      _ratios.clear();
      _pageKeys = const [];
      _anchorPage = null;
      _anchorTop = null;
    });
    final cached = await readOfflineChapter(
      widget.drama.source,
      widget.drama.id,
      _episode.id,
    );
    if (!mounted || generation != _loadGeneration) return;
    List<ComicPage> pages;
    try {
      pages = await widget.repository.comicPages(widget.drama, _episode);
    } catch (failure) {
      if (!mounted || generation != _loadGeneration) return;
      if (cached != null && cached.pages.isNotEmpty) {
        setState(() {
          _pages = cached.pages;
          _pageKeys = List<GlobalKey>.generate(
            cached.pages.length,
            (_) => GlobalKey(),
          );
          _cached = true;
          _page = _page.clamp(0, cached.pages.length - 1);
          _loading = false;
        });
        _afterPagesLoaded();
        return;
      }
      setState(() {
        _error = '$failure';
        _loading = false;
      });
      return;
    }
    if (!mounted || generation != _loadGeneration) return;
    setState(() {
      _pages = pages;
      _pageKeys = List<GlobalKey>.generate(pages.length, (_) => GlobalKey());
      _cached = cached != null && cached.pages.isNotEmpty;
      _page = pages.isEmpty ? 0 : _page.clamp(0, pages.length - 1);
      _loading = false;
    });
    _afterPagesLoaded();
  }

  Future<void> _downloadChapter() async {
    if (_downloading || _pages.isEmpty) return;
    final episode = _episode;
    final pages = _pages;
    setState(() => _downloading = true);
    try {
      await ReadingDownloads.instance.enqueue(
        ReadingDownloadTask(
          repository: widget.repository,
          source: widget.drama.source,
          dramaId: widget.drama.id,
          chapterId: episode.id,
          title: episode.title,
          pages: pages,
        ),
      );
      if (!mounted) return;
      setState(() => _cached = true);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('已缓存本话，可离线阅读'))));
    } catch (failure) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$failure')));
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  Future<void> _removeChapter() async {
    await removeOfflineChapter(
      '${widget.drama.source}:${widget.drama.id}:${_episode.id}',
    );
    if (!mounted) return;
    setState(() => _cached = false);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(tr('已移除本话缓存'))));
  }

  void _save() {
    if (_loading || _pendingOffset != null) return;
    unawaited(
      writeReaderProgress(
        widget.drama.id,
        ReaderProgress(
          chapter: _chapter,
          page: _page,
          offset: _webtoon ? _offset : 0,
        ),
      ),
    );
  }

  void _selectPage(int page) {
    if (page == _page) return;
    setState(() => _page = page);
    if (!_webtoon) _offset = 0;
    _save();
  }

  void _toggleMode() {
    final offset = _webtoon && _scrollController.hasClients
        ? _scrollController.offset.round()
        : _page * 600;
    final page = _page;
    setState(() {
      _webtoon = !_webtoon;
      if (_webtoon) {
        _pendingOffset = offset > 0 ? offset : page * 600;
      } else {
        _pendingOffset = null;
        _offset = offset;
      }
      _anchorPage = null;
      _anchorTop = null;
    });
    _afterPagesLoaded();
  }

  Future<void> _openChapter(int index) async {
    if (index >= _episodes.length &&
        (_episodes.length <= 1 || widget.drama.episodes > _episodes.length)) {
      await _refreshEpisodes();
      if (!mounted) return;
    }
    if (index < 0 || index >= _episodes.length || index == _chapter) {
      if (index < 0 || index >= _episodes.length) {
        final message = index < 0 ? tr('已经是第一集') : tr('已经是最后一集');
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
      return;
    }
    setState(() {
      _chapter = index;
      _page = 0;
      _offset = 0;
      _pendingOffset = 0;
      _anchorPage = null;
      _anchorTop = null;
    });
    unawaited(_load());
  }

  void _afterPagesLoaded() {
    if (_settlePending) return;
    _settlePending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _settlePending = false;
      _restoreViewport();
    });
  }

  void _restoreViewport() {
    if (!mounted || _pages.isEmpty) return;
    if (_webtoon) {
      if (!_scrollController.hasClients) return;
      final pending = _pendingOffset;
      if (pending == null) {
        _scheduleTrack();
        return;
      }
      final wanted = pending > 0 ? pending : _page * 600;
      final max = _scrollController.position.maxScrollExtent.round();
      final target = wanted.clamp(0, max);
      _jumping = true;
      _scrollController.jumpTo(target.toDouble());
      _jumping = false;
      _offset = target.round();
      if (max >= wanted) {
        _pendingOffset = null;
        _save();
        _afterPagesLoaded();
      }
    } else {
      _pendingOffset = null;
      if (_controller.hasClients) {
        _controller.jumpToPage(_page);
      }
      _save();
    }
  }

  void _scheduleTrack() {
    if (_trackPending || _pendingOffset != null) return;
    _trackPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _trackPending = false;
      if (!mounted) return;
      _trackWebtoonPage();
    });
  }

  ({int index, double top})? _webtoonAnchor() {
    final viewport =
        _webtoonKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewport == null || !viewport.hasSize) return null;
    final viewportTop = viewport.localToGlobal(Offset.zero).dy;
    for (var i = 0; i < _pages.length && i < _pageKeys.length; i++) {
      final box = _pageKeys[i].currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      if (top + box.size.height > viewportTop + 0.5) {
        return (index: i, top: top - viewportTop);
      }
    }
    return null;
  }

  void _scheduleAnchorCompensation() {
    if (!_webtoon || _pendingOffset != null || _anchorPage != null) return;
    final anchor = _webtoonAnchor();
    if (anchor == null) return;
    _anchorPage = anchor.index;
    _anchorTop = anchor.top;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final index = _anchorPage;
      final top = _anchorTop;
      _anchorPage = null;
      _anchorTop = null;
      if (!mounted ||
          !_webtoon ||
          index == null ||
          top == null ||
          index >= _pageKeys.length ||
          !_scrollController.hasClients) {
        return;
      }
      final box =
          _pageKeys[index].currentContext?.findRenderObject() as RenderBox?;
      final viewport =
          _webtoonKey.currentContext?.findRenderObject() as RenderBox?;
      if (box == null ||
          !box.hasSize ||
          viewport == null ||
          !viewport.hasSize) {
        return;
      }
      final newTop =
          box.localToGlobal(Offset.zero).dy -
          viewport.localToGlobal(Offset.zero).dy;
      final delta = newTop - top;
      if (delta.abs() < 0.5) return;
      final position = _scrollController.position;
      final target = (_scrollController.offset + delta).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      _jumping = true;
      _scrollController.jumpTo(target.toDouble());
      _jumping = false;
      _offset = target.round();
      _scheduleTrack();
    });
  }

  void _trackWebtoonPage() {
    if (!_webtoon || _pages.isEmpty || _pendingOffset != null) return;
    final anchor = _webtoonAnchor();
    if (anchor == null) return;
    if (_scrollController.hasClients) {
      _offset = _scrollController.offset.round();
    }
    if (anchor.index == _page) return;
    setState(() => _page = anchor.index);
    _save();
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (!_webtoon) return false;
    if (notification is ScrollUpdateNotification) {
      if (!_jumping && _pendingOffset != null) _pendingOffset = null;
      if (_scrollController.hasClients) {
        _offset = _scrollController.offset.round();
      }
      _scheduleTrack();
    } else if (notification is ScrollEndNotification) {
      if (!_jumping && _pendingOffset != null) _pendingOffset = null;
      if (_scrollController.hasClients) {
        _offset = _scrollController.offset.round();
      }
      _scheduleTrack();
      _save();
    }
    return false;
  }

  Future<String?> _image(ComicPage page) {
    final cached = _images[page.url];
    if (cached != null) return cached;
    final future = _fetchImage(page);
    _images[page.url] = future;
    return future;
  }

  Future<String?> _fetchImage(ComicPage page) async {
    final file = await widget.repository.comicImage(
      widget.drama.source,
      page.url,
      referer: page.referer,
    );
    if (file != null && file.isNotEmpty) {
      final ratio = await _measureImage(file);
      if (ratio != null) {
        _ratios[page.url] = ratio;
        if (_webtoon && mounted) {
          if (_pendingOffset != null) {
            _afterPagesLoaded();
          } else {
            _scheduleAnchorCompensation();
          }
        }
      }
    }
    return file;
  }

  Future<double?> _measureImage(String path) async {
    try {
      final bytes = await File(path).readAsBytes();
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final ratio = descriptor.height == 0
          ? null
          : descriptor.width / descriptor.height;
      descriptor.dispose();
      buffer.dispose();
      return ratio != null && ratio.isFinite && ratio > 0 ? ratio : null;
    } catch (_) {
      return null;
    }
  }

  Widget _imageView(ComicPage page, {required BoxFit fit}) =>
      FutureBuilder<String?>(
        future: _image(page),
        builder: (context, snapshot) {
          final file = snapshot.data;
          final ratio = _ratios[page.url] ?? 0.62;
          Widget child;
          if (file != null && file.isNotEmpty) {
            child = Image.file(
              File(file),
              fit: fit,
              width: double.infinity,
              errorBuilder: (_, _, _) => _placeholder(tr('图片加载失败')),
            );
          } else if (snapshot.hasError) {
            child = _imageError(page, '${snapshot.error}');
          } else if (snapshot.connectionState == ConnectionState.done) {
            child = _placeholder(tr('图片加载失败'));
          } else {
            child = Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Center(
                child: SizedBox.square(
                  dimension: 28,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            );
          }
          return AspectRatio(aspectRatio: ratio, child: child);
        },
      );

  Widget _imageError(ComicPage page, String message) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          message.trim().isEmpty ? tr('图片加载失败') : message.trim(),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            TextButton(
              onPressed: () => setState(() => _images.remove(page.url)),
              child: Text(tr('重试')),
            ),
            if (message.contains('人机验证'))
              TextButton(
                onPressed: () async {
                  final verified = await promptReaderVerify(
                    context,
                    widget.drama.source,
                    message,
                  );
                  if (!verified || !mounted) return;
                  await _refreshEpisodes();
                  if (!mounted) return;
                  setState(() => _images.clear());
                },
                child: Text(tr('去验证')),
              ),
          ],
        ),
      ],
    );
  }

  Widget _placeholder(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 48),
    child: Center(
      child: Text(
        text,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
    ),
  );

  Widget _webtoonItem(int index) {
    final page = _pages[index];
    if (page.hasText) {
      return Container(
        key: _pageKeys[index],
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(20, 28, 20, 28),
        child: SelectableText(
          page.text,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 18,
            height: 1.8,
          ),
        ),
      );
    }
    return Container(
      key: _pageKeys[index],
      child: _imageView(page, fit: BoxFit.fitWidth),
    );
  }

  Widget _webtoonBody() => SizedBox.expand(
    key: _webtoonKey,
    child: NotificationListener<ScrollNotification>(
      onNotification: _onScrollNotification,
      child: ListView.builder(
        controller: _scrollController,
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: _pages.length,
        itemBuilder: (context, index) => _webtoonItem(index),
      ),
    ),
  );

  Widget _pagedBody() => PageView.builder(
    controller: _controller,
    itemCount: _pages.length,
    onPageChanged: _selectPage,
    itemBuilder: (context, index) {
      final page = _pages[index];
      if (page.hasText) {
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 28),
          child: SelectableText(
            page.text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              height: 1.8,
            ),
          ),
        );
      }
      return InteractiveViewer(
        minScale: 1,
        maxScale: 4,
        child: Center(child: _imageView(page, fit: BoxFit.contain)),
      );
    },
  );

  Widget _body() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final error = _error;
    if (error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(error, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              children: [
                FilledButton(
                  onPressed: () async {
                    await _refreshEpisodes();
                    if (!mounted) return;
                    unawaited(_load());
                  },
                  child: Text(tr('重试')),
                ),
                if (error.contains('人机验证'))
                  FilledButton.tonal(
                    onPressed: () async {
                      final verified = await promptReaderVerify(
                        context,
                        widget.drama.source,
                        error,
                      );
                      if (!verified || !mounted) return;
                      await _refreshEpisodes();
                      if (!mounted) return;
                      unawaited(_load());
                    },
                    child: Text(tr('去验证')),
                  ),
              ],
            ),
          ],
        ),
      );
    }
    if (_pages.isEmpty) {
      return Center(child: Text(tr('本章没有可阅读的内容')));
    }
    return _webtoon ? _webtoonBody() : _pagedBody();
  }

  @override
  Widget build(BuildContext context) {
    final chapterProgress = _episodes.isEmpty
        ? ''
        : '${_chapter + 1}/${_episodes.length}';
    final progress = _pages.isEmpty
        ? chapterProgress
        : '$chapterProgress · ${_page + 1}/${_pages.length}';
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          '${widget.drama.title} · ${_episode.title}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: _webtoon ? tr('分页阅读') : tr('条漫阅读'),
            onPressed: _loading ? null : _toggleMode,
            icon: Icon(
              _webtoon
                  ? Icons.view_carousel_outlined
                  : Icons.view_stream_outlined,
            ),
          ),
          IconButton(
            tooltip: _cached ? tr('移除本话缓存') : tr('缓存本话'),
            onPressed: _loading || _downloading
                ? null
                : (_cached ? _removeChapter : _downloadChapter),
            icon: _downloading
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    _cached
                        ? Icons.download_done_rounded
                        : Icons.download_outlined,
                  ),
          ),
        ],
      ),
      body: _body(),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          color: Colors.black,
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Row(
            children: [
              TextButton(
                onPressed: () => unawaited(_openChapter(_chapter - 1)),
                child: Text(
                  tr('上一话'),
                  style: const TextStyle(color: Colors.white),
                ),
              ),
              Expanded(
                child: Text(
                  progress,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70),
                ),
              ),
              TextButton(
                onPressed: () => unawaited(_openChapter(_chapter + 1)),
                child: Text(
                  tr('下一话'),
                  style: const TextStyle(color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
