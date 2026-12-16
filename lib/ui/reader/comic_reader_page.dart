import 'dart:async';
import 'dart:io';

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
  List<ComicPage> _pages = const [];
  bool _loading = true;
  bool _webtoon = true;
  bool _cached = false;
  bool _downloading = false;
  String? _error;
  final _controller = PageController();
  final _images = <String, Future<String?>>{};
  bool _verifyPrompted = false;

  Episode get _episode => widget.episodes[_chapter];

  @override
  void initState() {
    super.initState();
    _chapter = widget.startIndex.clamp(0, widget.episodes.length - 1);
    unawaited(_restore());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    final saved = await readReaderProgress(widget.drama.id);
    if (!mounted) return;
    if (saved != null &&
        saved.chapter >= 0 &&
        saved.chapter < widget.episodes.length) {
      _chapter = saved.chapter;
      _page = saved.page;
    }
    await _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _pages = const [];
      _images.clear();
    });
    final cached = await readOfflineChapter(
      widget.drama.source,
      widget.drama.id,
      _episode.id,
    );
    List<ComicPage> pages;
    try {
      pages = await widget.repository.comicPages(widget.drama, _episode);
    } catch (failure) {
      if (!mounted) return;
      if (cached != null && cached.pages.isNotEmpty) {
        setState(() {
          _pages = cached.pages;
          _cached = true;
          _page = _page.clamp(0, cached.pages.length - 1);
          _loading = false;
        });
        _save();
        return;
      }
      setState(() {
        _error = '$failure';
        _loading = false;
      });
      _autoVerify('$failure');
      return;
    }
    _verifyPrompted = false;
    if (!mounted) return;
    setState(() {
      _pages = pages;
      _cached = cached != null && cached.pages.isNotEmpty;
      _page = pages.isEmpty ? 0 : _page.clamp(0, pages.length - 1);
      _loading = false;
    });
    _save();
    if (_controller.hasClients && _page > 0) {
      _controller.jumpToPage(_page);
    }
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

  void _save() => unawaited(
    writeReaderProgress(
      widget.drama.id,
      ReaderProgress(chapter: _chapter, page: _page),
    ),
  );

  void _selectPage(int page) {
    if (page == _page) return;
    setState(() => _page = page);
    _save();
  }

  void _toggleMode() {
    setState(() => _webtoon = !_webtoon);
    if (_webtoon) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _controller.hasClients && _page > 0) {
        _controller.jumpToPage(_page);
      }
    });
  }

  void _openChapter(int index) {
    if (index < 0 || index >= widget.episodes.length || index == _chapter) {
      return;
    }
    setState(() {
      _chapter = index;
      _page = 0;
    });
    unawaited(_load());
  }

  Future<String?> _image(ComicPage page) => _images.putIfAbsent(
    page.url,
    () => widget.repository.comicImage(
      widget.drama.source,
      page.url,
      referer: page.referer,
    ),
  );

  Widget _imageView(ComicPage page, {required BoxFit fit}) =>
      FutureBuilder<String?>(
        future: _image(page),
        builder: (context, snapshot) {
          final file = snapshot.data;
          if (file != null && file.isNotEmpty) {
            return Image.file(
              File(file),
              fit: fit,
              width: double.infinity,
              errorBuilder: (_, _, _) => _placeholder(tr('图片加载失败')),
            );
          }
          if (snapshot.hasError) {
            return _imageError(page, '${snapshot.error}');
          }
          return Padding(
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
        },
      );

  Widget _imageError(ComicPage page, String message) {
    _autoVerify(message);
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
                  setState(() => _images.clear());
                },
                child: Text(tr('去验证')),
              ),
          ],
        ),
      ],
    );
  }

  void _autoVerify(String message) {
    if (_verifyPrompted || !message.contains('人机验证')) return;
    _verifyPrompted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final verified = await promptReaderVerify(
        context,
        widget.drama.source,
        message,
      );
      if (!verified || !mounted) return;
      unawaited(_load());
    });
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

  Widget _webtoonBody() => ListView.builder(
    padding: const EdgeInsets.only(bottom: 24),
    itemCount: _pages.length,
    itemBuilder: (context, index) => GestureDetector(
      onTap: () => _selectPage(index),
      child: _imageView(_pages[index], fit: BoxFit.fitWidth),
    ),
  );

  Widget _pagedBody() => PageView.builder(
    controller: _controller,
    itemCount: _pages.length,
    onPageChanged: _selectPage,
    itemBuilder: (context, index) => InteractiveViewer(
      minScale: 1,
      maxScale: 4,
      child: Center(child: _imageView(_pages[index], fit: BoxFit.contain)),
    ),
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
                  onPressed: () => unawaited(_load()),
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
      return Center(child: Text(tr('本章没有可阅读的图片')));
    }
    return _webtoon ? _webtoonBody() : _pagedBody();
  }

  @override
  Widget build(BuildContext context) {
    final progress = _pages.isEmpty ? '' : '${_page + 1}/${_pages.length}';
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
                onPressed: _chapter > 0
                    ? () => _openChapter(_chapter - 1)
                    : null,
                child: Text(tr('上一话'), style: TextStyle(color: Colors.white)),
              ),
              Expanded(
                child: Text(
                  progress,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70),
                ),
              ),
              TextButton(
                onPressed: _chapter < widget.episodes.length - 1
                    ? () => _openChapter(_chapter + 1)
                    : null,
                child: Text(tr('下一话'), style: TextStyle(color: Colors.white)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
