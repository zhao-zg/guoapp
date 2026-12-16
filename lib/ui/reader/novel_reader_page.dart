import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../../features/bridge/core_bridge.dart';
import '../../core/models.dart';
import '../../features/reader/reader_progress.dart';
import '../../core/reading_models.dart';
import '../../features/reader/reading_offline_novel.dart';
import '../shared/reader_verify.dart';

class NovelReaderPage extends StatefulWidget {
  const NovelReaderPage({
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
  State<NovelReaderPage> createState() => _NovelReaderPageState();
}

class _NovelReaderPageState extends State<NovelReaderPage> {
  int _chapter = 0;
  int _paragraph = 0;
  NovelChapter _content = const NovelChapter();
  bool _loading = true;
  bool _cached = false;
  bool _busy = false;
  String? _error;
  double _fontSize = 17;
  static const _lineHeight = 1.8;
  final _scroll = ScrollController();
  final _prefetching = <int>{};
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
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    final saved = await readReaderProgress(widget.drama.id);
    if (!mounted) return;
    if (saved != null &&
        saved.chapter >= 0 &&
        saved.chapter < widget.episodes.length) {
      _chapter = saved.chapter;
      _paragraph = saved.offset;
    }
    await _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _content = const NovelChapter();
    });
    final cached = await readOfflineNovel(
      widget.drama.source,
      widget.drama.id,
      _episode.id,
    );
    NovelChapter content;
    try {
      content = await widget.repository.novelText(widget.drama, _episode);
    } catch (failure) {
      if (!mounted) return;
      if (cached != null && cached.paragraphs.isNotEmpty) {
        setState(() {
          _content = NovelChapter(
            title: cached.title,
            paragraphs: cached.paragraphs,
            nextId: cached.nextId,
            prevId: cached.prevId,
          );
          _cached = true;
          _loading = false;
        });
        _restoreScroll();
        return;
      }
      setState(() {
        _error = '$failure';
        _loading = false;
      });
      _autoVerify('$failure');
      return;
    }
    if (!mounted) return;
    _verifyPrompted = false;
    setState(() {
      _content = content;
      _cached = cached != null && cached.paragraphs.isNotEmpty;
      _loading = false;
    });
    _save();
    _restoreScroll();
    unawaited(_prefetchNext());
  }

  Future<void> _prefetchNext() async {
    final next = _chapter + 1;
    if (next >= widget.episodes.length) return;
    if (_prefetching.contains(next)) return;
    final episode = widget.episodes[next];
    if (await readOfflineNovel(
          widget.drama.source,
          widget.drama.id,
          episode.id,
        ) !=
        null) {
      return;
    }
    _prefetching.add(next);
    try {
      final content = await widget.repository.novelText(widget.drama, episode);
      if (content.paragraphs.isEmpty) return;
      await saveOfflineNovel(
        OfflineNovel(
          source: widget.drama.source,
          dramaId: widget.drama.id,
          chapterId: episode.id,
          title: content.title,
          paragraphs: content.paragraphs,
          nextId: content.nextId,
          prevId: content.prevId,
        ),
      );
    } catch (_) {
      return;
    } finally {
      _prefetching.remove(next);
    }
  }

  Future<void> _cacheChapter() async {
    if (_busy || _content.paragraphs.isEmpty) return;
    setState(() => _busy = true);
    try {
      await saveOfflineNovel(
        OfflineNovel(
          source: widget.drama.source,
          dramaId: widget.drama.id,
          chapterId: _episode.id,
          title: _content.title,
          paragraphs: _content.paragraphs,
          nextId: _content.nextId,
          prevId: _content.prevId,
        ),
      );
      if (!mounted) return;
      setState(() => _cached = true);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('已缓存本章，可离线阅读'))));
    } catch (failure) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$failure')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeChapter() async {
    await removeOfflineNovel(
      '${widget.drama.source}:${widget.drama.id}:${_episode.id}',
    );
    if (!mounted) return;
    setState(() => _cached = false);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(tr('已移除本章缓存'))));
  }

  void _restoreScroll() {
    final total = _content.paragraphs.length;
    if (total <= 1 || _paragraph <= 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final ratio = _paragraph.clamp(0, total - 1) / (total - 1);
      _scroll.jumpTo(
        (_scroll.position.maxScrollExtent * ratio).clamp(
          0,
          _scroll.position.maxScrollExtent,
        ),
      );
    });
  }

  void _save() {
    final total = _content.paragraphs.length;
    final extent = _scroll.hasClients ? _scroll.position.maxScrollExtent : 0.0;
    final offset = total > 1 && extent > 0
        ? (_scroll.position.pixels / extent * total).clamp(0, total - 1).toInt()
        : _paragraph;
    unawaited(
      writeReaderProgress(
        widget.drama.id,
        ReaderProgress(chapter: _chapter, offset: offset),
      ),
    );
  }

  void _openChapter(int index) {
    if (index < 0 || index >= widget.episodes.length || index == _chapter) {
      return;
    }
    setState(() {
      _chapter = index;
      _paragraph = 0;
    });
    unawaited(_load());
  }

  void _swipeChapter(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity.abs() < 250) return;
    _openChapter(velocity < 0 ? _chapter + 1 : _chapter - 1);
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
    if (_content.paragraphs.isEmpty) {
      return Center(child: Text(tr('本章没有正文')));
    }
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragEnd: _swipeChapter,
      child: NotificationListener<ScrollEndNotification>(
        onNotification: (_) {
          _save();
          return false;
        },
        child: SelectionArea(
          child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
            itemCount: _content.paragraphs.length,
            itemBuilder: (context, index) => Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Text(
                _content.paragraphs[index],
                style: TextStyle(fontSize: _fontSize, height: _lineHeight),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${widget.drama.title} · ${_episode.title}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: tr('缩小字号'),
            onPressed: _fontSize <= 13
                ? null
                : () => setState(() => _fontSize -= 2),
            icon: const Icon(Icons.text_decrease_rounded),
          ),
          IconButton(
            tooltip: tr('放大字号'),
            onPressed: _fontSize >= 29
                ? null
                : () => setState(() => _fontSize += 2),
            icon: const Icon(Icons.text_increase_rounded),
          ),
          IconButton(
            tooltip: _cached ? tr('移除本章缓存') : tr('缓存本章'),
            onPressed: _loading || _busy
                ? null
                : (_cached ? _removeChapter : _cacheChapter),
            icon: _busy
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
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Row(
            children: [
              TextButton(
                onPressed: _chapter > 0
                    ? () => _openChapter(_chapter - 1)
                    : null,
                child: Text(tr('上一章')),
              ),
              Expanded(
                child: Text(
                  '${_chapter + 1}/${widget.episodes.length}',
                  textAlign: TextAlign.center,
                ),
              ),
              TextButton(
                onPressed: _chapter < widget.episodes.length - 1
                    ? () => _openChapter(_chapter + 1)
                    : null,
                child: Text(tr('下一章')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
