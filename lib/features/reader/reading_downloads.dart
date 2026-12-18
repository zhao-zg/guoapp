import 'dart:async';

import 'package:flutter/foundation.dart';

import '../bridge/core_bridge.dart';
import '../../core/reading_models.dart';
import 'reading_offline.dart';

class ReadingDownloadTask {
  const ReadingDownloadTask({
    required this.repository,
    required this.source,
    required this.dramaId,
    required this.chapterId,
    required this.title,
    required this.pages,
  });

  final AppRepository repository;
  final String source;
  final String dramaId;
  final String chapterId;
  final String title;
  final List<ComicPage> pages;
}

class ReadingDownloads extends ChangeNotifier {
  ReadingDownloads._();

  static final instance = ReadingDownloads._();

  final _pending = <({ReadingDownloadTask task, Completer<void> done})>[];
  ReadingDownloadTask? _active;
  int _done = 0;
  bool _running = false;

  ReadingDownloadTask? get active => _active;
  int get queued => _pending.length;
  int get donePages => _done;
  bool get busy => _running;

  Future<void> enqueue(ReadingDownloadTask task) {
    final completer = Completer<void>();
    _pending.add((task: task, done: completer));
    notifyListeners();
    unawaited(_pump());
    return completer.future;
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    notifyListeners();
    while (_pending.isNotEmpty) {
      final entry = _pending.removeAt(0);
      final task = entry.task;
      _active = task;
      _done = 0;
      notifyListeners();
      try {
        await _download(task);
        if (task.pages.isNotEmpty) {
          await saveOfflineChapter(
            OfflineChapter(
              source: task.source,
              dramaId: task.dramaId,
              chapterId: task.chapterId,
              title: task.title,
              pages: task.pages,
            ),
          );
        }
        entry.done.complete();
      } catch (error, stack) {
        entry.done.completeError(error, stack);
      }
      _active = null;
      notifyListeners();
    }
    _running = false;
    notifyListeners();
  }

  Future<void> _download(ReadingDownloadTask task) async {
    for (var attempt = 1; ; attempt++) {
      try {
        for (final page in task.pages) {
          if (page.url.isNotEmpty) {
            await task.repository.comicImage(
              task.source,
              page.url,
              referer: page.referer,
            );
          }
          _done++;
          notifyListeners();
        }
        return;
      } catch (error) {
        if (attempt >= 3) rethrow;
        await Future<void>.delayed(Duration(seconds: attempt));
      }
    }
  }
}
