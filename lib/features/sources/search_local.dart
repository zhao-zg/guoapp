import 'search_aggregate.dart';

/// 本机联想词，分成「以输入开头」和「只是包含输入」两组。
///
/// 合并时开头匹配排在站点联想之前，包含匹配排在站点联想之后。
class LocalSuggestions {
  const LocalSuggestions({this.prefix = const [], this.contains = const []});

  final List<String> prefix;
  final List<String> contains;

  bool get isEmpty => prefix.isEmpty && contains.isEmpty;

  static const empty = LocalSuggestions();
}

/// 本机可见的剧名索引：最近搜索、追剧、历史、已缓存目录。
///
/// 归一化只在加入时做一次，输入时只比较已算好的 key，避免每次按键都重算。
class LocalLibrary {
  static const _maxEntries = 20000;

  final _raw = <String>{};
  final _keys = <String>{};
  final _entries = <({String key, String title})>[];

  void add(String title) {
    final display = title.trim();
    if (display.isEmpty || !_raw.add(display)) return;
    if (_entries.length >= _maxEntries) return;
    final key = aggregateTitleKey(display);
    if (key.isEmpty || !_keys.add(key)) return;
    _entries.add((key: key, title: display));
  }

  void addAll(Iterable<String> titles) {
    for (final title in titles) {
      add(title);
    }
  }

  LocalSuggestions match(String query, {int limit = 10}) {
    final key = aggregateTitleKey(query);
    if (key.isEmpty) return LocalSuggestions.empty;
    final prefix = <String>[];
    final contains = <String>[];
    for (final entry in _entries) {
      if (entry.key == key) continue;
      if (entry.key.startsWith(key)) {
        prefix.add(entry.title);
      } else if (entry.key.contains(key)) {
        contains.add(entry.title);
      }
    }
    return LocalSuggestions(
      prefix: prefix.take(limit).toList(),
      contains: contains.take(limit).toList(),
    );
  }
}

/// 合并站点联想与本机联想：本机开头匹配最前，其次是站点给的，最后是本机包含匹配。
List<String> composeSuggestions(
  String query, {
  List<String> remote = const [],
  LocalSuggestions local = LocalSuggestions.empty,
  int limit = 10,
}) {
  final key = aggregateTitleKey(query);
  if (key.isEmpty) return const [];
  final merged = <String>[];
  final seen = <String>{};
  void add(Iterable<String> items) {
    for (final item in items) {
      if (merged.length >= limit) return;
      final text = item.trim();
      if (text.isEmpty) continue;
      final normalized = aggregateTitleKey(text);
      if (normalized.isEmpty || normalized == key) continue;
      if (!seen.add(normalized)) continue;
      merged.add(text);
    }
  }

  add(local.prefix);
  add(remote);
  add(local.contains);
  return merged;
}
