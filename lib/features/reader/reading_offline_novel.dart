import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

const _offlineNovelKey = 'reading.offline.novel.v1';
const _offlineNovelLimit = 400;

class OfflineNovel {
  const OfflineNovel({
    required this.source,
    required this.dramaId,
    required this.chapterId,
    required this.title,
    required this.paragraphs,
    this.nextId = '',
    this.prevId = '',
  });

  final String source;
  final String dramaId;
  final String chapterId;
  final String title;
  final List<String> paragraphs;
  final String nextId;
  final String prevId;

  String get key => '$source:$dramaId:$chapterId';

  Map<String, Object?> toJson() => {
    'source': source,
    'dramaId': dramaId,
    'chapterId': chapterId,
    'title': title,
    'paragraphs': paragraphs,
    'nextId': nextId,
    'prevId': prevId,
  };

  static OfflineNovel? fromJson(Map<String, Object?> json) {
    final source = json['source'] as String? ?? '';
    final dramaId = json['dramaId'] as String? ?? '';
    final chapterId = json['chapterId'] as String? ?? '';
    if (source.isEmpty || dramaId.isEmpty || chapterId.isEmpty) return null;
    return OfflineNovel(
      source: source,
      dramaId: dramaId,
      chapterId: chapterId,
      title: json['title'] as String? ?? '',
      paragraphs: [
        for (final row in json['paragraphs'] as List? ?? const [])
          if (row is String && row.trim().isNotEmpty) row,
      ],
      nextId: json['nextId'] as String? ?? '',
      prevId: json['prevId'] as String? ?? '',
    );
  }
}

Future<Map<String, OfflineNovel>> _readAllNovels() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_offlineNovelKey);
  if (raw == null || raw.isEmpty) return {};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return {};
    final result = <String, OfflineNovel>{};
    for (final entry in decoded.entries) {
      if (entry.value is! Map) continue;
      final chapter = OfflineNovel.fromJson(
        Map<String, Object?>.from(entry.value as Map),
      );
      if (chapter != null) result['${entry.key}'] = chapter;
    }
    return result;
  } catch (_) {
    return {};
  }
}

Future<void> _writeAllNovels(Map<String, OfflineNovel> chapters) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(
    _offlineNovelKey,
    jsonEncode({
      for (final entry in chapters.entries) entry.key: entry.value.toJson(),
    }),
  );
}

Future<List<OfflineNovel>> allOfflineNovels() async {
  final chapters = await _readAllNovels();
  return chapters.values.toList(growable: false);
}

Future<List<OfflineNovel>> offlineNovelsOf(
  String source,
  String dramaId,
) async {
  final chapters = await _readAllNovels();
  return [
    for (final chapter in chapters.values)
      if (chapter.source == source && chapter.dramaId == dramaId) chapter,
  ];
}

Future<OfflineNovel?> readOfflineNovel(
  String source,
  String dramaId,
  String chapterId,
) async => (await _readAllNovels())['$source:$dramaId:$chapterId'];

Future<void> saveOfflineNovel(OfflineNovel chapter) async {
  final chapters = await _readAllNovels();
  chapters[chapter.key] = chapter;
  while (chapters.length > _offlineNovelLimit) {
    chapters.remove(chapters.keys.first);
  }
  await _writeAllNovels(chapters);
}

Future<void> removeOfflineNovel(String key) async {
  final chapters = await _readAllNovels();
  if (chapters.remove(key) == null) return;
  await _writeAllNovels(chapters);
}

Future<int> clearAllOfflineNovels() async {
  final prefs = await SharedPreferences.getInstance();
  final chapters = await _readAllNovels();
  await prefs.remove(_offlineNovelKey);
  return chapters.length;
}
