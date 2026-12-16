import '../../core/app_language.dart';
import '../../core/models.dart';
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

ModuleCategory moduleCategoryOf({String category = '', String kind = ''}) {
  final explicit = moduleCategoryById(category);
  if (explicit != null) return explicit;
  return switch (kind.trim().toLowerCase()) {
    'comic' => ModuleCategory.comic,
    'novel' => ModuleCategory.novel,
    _ => ModuleCategory.other,
  };
}

ModuleCategory moduleCategoryOfEntry(ModuleIndexEntry entry) =>
    moduleCategoryOf(category: entry.category, kind: entry.kind);

ModuleCategory moduleCategoryOfModule(SourceModule module) =>
    moduleCategoryOf(category: module.category, kind: module.kind);

ModuleCategory moduleCategoryOfSite(SourceSite site) =>
    moduleCategoryOf(category: site.category, kind: site.defaultKind);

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
