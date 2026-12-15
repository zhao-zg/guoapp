import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class ReaderProgress {
  const ReaderProgress({this.chapter = 0, this.page = 0, this.offset = 0});
  factory ReaderProgress.fromJson(Object? json) {
    final map = json is Map ? Map<String, dynamic>.from(json) : const {};
    return ReaderProgress(
      chapter: _intValue(map['chapter']),
      page: _intValue(map['page']),
      offset: _intValue(map['offset']),
    );
  }
  final int chapter;
  final int page;
  final int offset;

  Map<String, dynamic> toJson() => {
    'chapter': chapter,
    'page': page,
    'offset': offset,
  };
}

int _intValue(Object? value) => switch (value) {
  int number => number,
  num number => number.toInt(),
  String text => int.tryParse(text) ?? 0,
  _ => 0,
};

const _progressKey = 'reader.progress.v1';
const _progressLimit = 500;

Future<ReaderProgress?> readReaderProgress(String dramaId) async {
  if (dramaId.isEmpty) return null;
  final preferences = await SharedPreferences.getInstance();
  final raw = preferences.getString(_progressKey);
  if (raw == null || raw.isEmpty) return null;
  final decoded = jsonDecode(raw);
  if (decoded is! Map) return null;
  final entry = decoded[dramaId];
  return entry == null ? null : ReaderProgress.fromJson(entry);
}

Future<void> writeReaderProgress(
  String dramaId,
  ReaderProgress progress,
) async {
  if (dramaId.isEmpty) return;
  final preferences = await SharedPreferences.getInstance();
  final store = Map<String, dynamic>.from(() {
    final raw = preferences.getString(_progressKey);
    if (raw == null || raw.isEmpty) return <String, dynamic>{};
    final decoded = jsonDecode(raw);
    return decoded is Map
        ? Map<String, dynamic>.from(decoded)
        : <String, dynamic>{};
  }());
  store.remove(dramaId);
  store[dramaId] = progress.toJson();
  while (store.length > _progressLimit) {
    store.remove(store.keys.first);
  }
  await preferences.setString(_progressKey, jsonEncode(store));
}
