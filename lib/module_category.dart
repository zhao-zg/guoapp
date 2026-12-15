import 'app_language.dart';
import 'models.dart';
import 'source_modules.dart';

enum ModuleCategory {
  drama,
  video,
  anime,
  comic,
  gallery,
  novel,
  live,
  audio,
  service,
  other,
}

String moduleCategoryLabel(ModuleCategory category) => switch (category) {
  ModuleCategory.drama => tr('短剧'),
  ModuleCategory.video => tr('影视'),
  ModuleCategory.anime => tr('动漫'),
  ModuleCategory.comic => tr('漫画'),
  ModuleCategory.gallery => tr('图集'),
  ModuleCategory.novel => tr('小说'),
  ModuleCategory.live => tr('直播'),
  ModuleCategory.audio => tr('音声'),
  ModuleCategory.service => tr('媒体服务器'),
  ModuleCategory.other => tr('其他'),
};

String moduleCategoryKey(ModuleCategory category) => category.name;

ModuleCategory? moduleCategoryById(String value) =>
    _categoryKeys[value.trim().toLowerCase()];

const _categoryKeys = <String, ModuleCategory>{
  'drama': ModuleCategory.drama,
  'video': ModuleCategory.video,
  'anime': ModuleCategory.anime,
  'comic': ModuleCategory.comic,
  'gallery': ModuleCategory.gallery,
  'novel': ModuleCategory.novel,
  'live': ModuleCategory.live,
  'audio': ModuleCategory.audio,
  'service': ModuleCategory.service,
  'other': ModuleCategory.other,
};

const _overrides = <String, ModuleCategory>{
  'hongguo': ModuleCategory.drama,
  'ehentai': ModuleCategory.comic,
  'hanime1': ModuleCategory.anime,
  '17rip': ModuleCategory.video,
  'gimy': ModuleCategory.video,
  'idj-6789ysw': ModuleCategory.video,
  'kkys': ModuleCategory.video,
  'xykk': ModuleCategory.video,
  'taiquan': ModuleCategory.video,
};

final _service = RegExp(r'emby|jellyfin|plex|webdav', caseSensitive: false);

final _capabilityHint = RegExp(r'[（(][^）)]*?(?:app|閱讀器|阅读器)[^）)]*?[）)]');

final _rules = <(ModuleCategory, RegExp)>[
  (
    ModuleCategory.drama,
    RegExp(r'短剧|短劇|漫剧|漫劇|ai短剧|ai短劇|换脸|換臉|魔改', caseSensitive: false),
  ),
  (
    ModuleCategory.novel,
    RegExp(r'小说|小說|书屋|書屋|文库|文庫|書吧|书吧|文学|文學', caseSensitive: false),
  ),
  (
    ModuleCategory.comic,
    RegExp(r'漫画|漫畫|同人|manga|comic|manhwa|韓漫|日漫|国漫|國漫', caseSensitive: false),
  ),
  (
    ModuleCategory.gallery,
    RegExp(r'图集|圖集|写真|寫真|cosplay|gallery|画廊|畫廊|画集|畫集', caseSensitive: false),
  ),
  (
    ModuleCategory.audio,
    RegExp(r'asmr|音声|音聲|广播剧|廣播劇|播客|podcast', caseSensitive: false),
  ),
  (
    ModuleCategory.live,
    RegExp(r'直播|录播|錄播|主播|live|bj|cam', caseSensitive: false),
  ),
  (
    ModuleCategory.video,
    RegExp(
      r'影视|影視|电影|電影|电视剧|電視劇|影院|综艺|綜藝|视频|視頻|影片|资源|資源|采集|片库|片庫',
      caseSensitive: false,
    ),
  ),
  (
    ModuleCategory.anime,
    RegExp(r'动漫|動漫|番剧|番劇|里番|裏番|anime|番', caseSensitive: false),
  ),
];

ModuleCategory moduleCategoryOf({
  required String id,
  String name = '',
  String description = '',
  String category = '',
  bool adult = false,
}) {
  final explicit = moduleCategoryById(category);
  if (explicit != null) return explicit;
  final key = id.trim();
  if (_overrides[key] case final override?) return override;
  final text =
      '${name.replaceAll(RegExp(r'\s+'), ' ')} '
      '${description.replaceAll(_capabilityHint, ' ')}';
  if (_service.hasMatch('$key $text')) {
    return ModuleCategory.service;
  }
  for (final (category, pattern) in _rules) {
    if (pattern.hasMatch(text)) return category;
  }
  return adult ? ModuleCategory.video : ModuleCategory.other;
}

ModuleCategory moduleCategoryOfEntry(ModuleIndexEntry entry) =>
    moduleCategoryOf(
      id: entry.id,
      name: entry.name,
      description: entry.description,
      category: entry.category,
      adult: entry.adult,
    );

ModuleCategory moduleCategoryOfModule(SourceModule module) => moduleCategoryOf(
  id: module.id,
  name: module.name,
  description: module.description,
  category: module.category,
  adult: module.adult,
);

ModuleCategory moduleCategoryOfSite(SourceSite site) => moduleCategoryOf(
  id: site.id,
  name: site.name,
  description: site.description,
  category: site.category,
  adult: site.adult,
);

List<(ModuleCategory, List<T>)> groupModulesByCategory<T>(
  Iterable<T> items,
  ModuleCategory Function(T item) categoryOf,
) {
  final groups = <ModuleCategory, List<T>>{};
  for (final item in items) {
    (groups[categoryOf(item)] ??= []).add(item);
  }
  return [
    for (final category in ModuleCategory.values)
      if (groups[category] case final group?) (category, group),
  ];
}

Map<ModuleCategory, int> countModulesByCategory<T>(
  Iterable<T> items,
  ModuleCategory Function(T item) categoryOf,
) {
  final counts = <ModuleCategory, int>{};
  for (final item in items) {
    final category = categoryOf(item);
    counts[category] = (counts[category] ?? 0) + 1;
  }
  return counts;
}
