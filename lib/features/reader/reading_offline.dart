import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/reading_models.dart';

const _offlineKey = 'reading.offline.v1';

class OfflineChapter {
  const OfflineChapter({
    required this.source,
    required this.dramaId,
    required this.chapterId,
    required this.title,
    required this.pages,
  });

  final String source;
  final String dramaId;
  final String chapterId;
  final String title;
  final List<ComicPage> pages;

  String get key => '$source:$dramaId:$chapterId';

  Map<String, Object?> toJson() => {
    'source': source,
    'dramaId': dramaId,
    'chapterId': chapterId,
    'title': title,
    'pages': [
      for (final page in pages)
        if (page.hasText)
          {'text': page.text}
        else
          {'url': page.url, 'referer': page.referer},
    ],
  };

  static OfflineChapter? fromJson(Map<String, Object?> json) {
    final source = json['source'] as String? ?? '';
    final dramaId = json['dramaId'] as String? ?? '';
    final chapterId = json['chapterId'] as String? ?? '';
    if (source.isEmpty || dramaId.isEmpty || chapterId.isEmpty) return null;
    return OfflineChapter(
      source: source,
      dramaId: dramaId,
      chapterId: chapterId,
      title: json['title'] as String? ?? '',
      pages:
          [
                for (final row in json['pages'] as List? ?? const [])
                  if (row is Map)
                    ComicPage(
                      url: row['url'] as String? ?? '',
                      referer: row['referer'] as String? ?? '',
                      text: row['text'] as String? ?? '',
                    ),
              ]
              .where((page) => page.url.isNotEmpty || page.hasText)
              .toList(growable: false),
    );
  }
}

Future<Map<String, OfflineChapter>> _readAll() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_offlineKey);
  if (raw == null || raw.isEmpty) return {};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return {};
    final result = <String, OfflineChapter>{};
    for (final entry in decoded.entries) {
      if (entry.value is! Map) continue;
      final chapter = OfflineChapter.fromJson(
        Map<String, Object?>.from(entry.value as Map),
      );
      if (chapter != null) result['${entry.key}'] = chapter;
    }
    return result;
  } catch (_) {
    return {};
  }
}

Future<void> _writeAll(Map<String, OfflineChapter> chapters) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(
    _offlineKey,
    jsonEncode({
      for (final entry in chapters.entries) entry.key: entry.value.toJson(),
    }),
  );
}

Future<List<OfflineChapter>> allOfflineChapters() async =>
    (await _readAll()).values.toList(growable: false);

Future<List<OfflineChapter>> offlineChaptersOf(
  String source,
  String dramaId,
) async {
  final chapters = await _readAll();
  return [
    for (final chapter in chapters.values)
      if (chapter.source == source && chapter.dramaId == dramaId) chapter,
  ];
}

Future<OfflineChapter?> readOfflineChapter(
  String source,
  String dramaId,
  String chapterId,
) async => (await _readAll())['$source:$dramaId:$chapterId'];

Future<void> saveOfflineChapter(OfflineChapter chapter) async {
  final chapters = await _readAll();
  chapters[chapter.key] = chapter;
  await _writeAll(chapters);
}

Future<void> removeOfflineChapter(String key) async {
  final chapters = await _readAll();
  if (chapters.remove(key) == null) return;
  await _writeAll(chapters);
}

Future<int> clearAllOfflineChapters() async {
  final chapters = await _readAll();
  final preferences = await SharedPreferences.getInstance();
  await preferences.remove(_offlineKey);
  return chapters.length;
}
