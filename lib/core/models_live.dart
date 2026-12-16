part of 'models.dart';

class LiveCategory {
  const LiveCategory({required this.id, required this.name});
  final String id;
  final String name;

  factory LiveCategory.fromJson(Map<String, dynamic> json) => LiveCategory(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? '',
  );
}

class LiveChannel {
  const LiveChannel({
    required this.id,
    required this.dramaId,
    required this.source,
    required this.name,
    this.logo = '',
    this.group = '',
    this.number = '',
    this.lines = 1,
    this.epg = true,
  });
  final String id;
  final String dramaId;
  final String source;
  final String name;
  final String logo;
  final String group;
  final String number;
  final int lines;
  final bool epg;

  int get numericNumber => int.tryParse(number) ?? 0;

  /// 起播用的合成条目：id 已经是带站源前缀的完整 provider drama id。
  Drama get drama => Drama(
    id: dramaId,
    source: source,
    sourceId: id,
    title: name,
    cover: logo,
    category: group,
  );

  factory LiveChannel.fromJson(
    Map<String, dynamic> json, {
    required String source,
  }) {
    final id = json['id'] as String? ?? '';
    final dramaId = json['dramaId'] as String? ?? '';
    return LiveChannel(
      id: id,
      dramaId: dramaId.isNotEmpty ? dramaId : '$source:$id',
      source: source,
      name: json['name'] as String? ?? '',
      logo: json['logo'] as String? ?? '',
      group: json['group'] as String? ?? '',
      number: json['number'] as String? ?? '',
      lines: intValue(json['lines']) > 0 ? intValue(json['lines']) : 1,
      epg: json['epg'] != false,
    );
  }
}

class LiveProgram {
  const LiveProgram({
    required this.start,
    required this.end,
    required this.title,
    this.description = '',
  });
  final DateTime start;
  final DateTime end;
  final String title;
  final String description;

  Duration get duration => end.difference(start);

  bool contains(DateTime now) => !now.isBefore(start) && now.isBefore(end);

  /// 当前进度 0~1；不在区间内返回 0。
  double progressAt(DateTime now) {
    final total = duration.inMilliseconds;
    if (total <= 0) return 0;
    final passed = now.difference(start).inMilliseconds;
    return (passed / total).clamp(0.0, 1.0);
  }

  static LiveProgram? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final start = intValue(raw['start']);
    final end = intValue(raw['end']);
    final title = (raw['title'] as String? ?? '').trim();
    if (start <= 0 || end <= start || title.isEmpty) return null;
    return LiveProgram(
      start: DateTime.fromMillisecondsSinceEpoch(start),
      end: DateTime.fromMillisecondsSinceEpoch(end),
      title: title,
      description: (raw['description'] as String? ?? '').trim(),
    );
  }
}

class LiveWindow {
  const LiveWindow({this.now, this.next});
  final LiveProgram? now;
  final LiveProgram? next;
  bool get empty => now == null && next == null;

  factory LiveWindow.fromJson(Object? raw) {
    if (raw is! Map) return const LiveWindow();
    return LiveWindow(
      now: LiveProgram.fromJson(raw['now']),
      next: LiveProgram.fromJson(raw['next']),
    );
  }
}

/// 收藏 / 最近观看里的一条频道记录。
///
/// 只存 id 与展示信息：频道下线后还能灰显，不必再拉一次列表。
class LiveMark {
  const LiveMark({
    required this.source,
    required this.id,
    required this.name,
    this.logo = '',
    this.at = 0,
  });
  final String source;
  final String id;
  final String name;
  final String logo;
  final int at;

  String get key => '$source:$id';

  LiveMark copyWith({int? at}) => LiveMark(
    source: source,
    id: id,
    name: name,
    logo: logo,
    at: at ?? this.at,
  );

  LiveChannel toChannel() => LiveChannel(
    id: id,
    dramaId: '$source:$id',
    source: source,
    name: name,
    logo: logo,
  );

  Map<String, dynamic> toJson() => {
    'source': source,
    'id': id,
    'name': name,
    if (logo.isNotEmpty) 'logo': logo,
    if (at > 0) 'at': at,
  };

  static LiveMark? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final source = (raw['source'] as String? ?? '').trim();
    final id = (raw['id'] as String? ?? '').trim();
    final name = (raw['name'] as String? ?? '').trim();
    if (source.isEmpty || id.isEmpty || name.isEmpty) return null;
    return LiveMark(
      source: source,
      id: id,
      name: name,
      logo: (raw['logo'] as String? ?? '').trim(),
      at: intValue(raw['at']),
    );
  }
}

List<Map<String, dynamic>> readJsonList(String? value) {
  try {
    return (jsonDecode(value ?? '[]') as List)
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  } catch (_) {
    return [];
  }
}
