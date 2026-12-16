import 'package:buliao_app/core/app_language.dart';
import 'package:buliao_app/core/models.dart';
import 'package:buliao_app/features/sources/module_category.dart';
import 'package:buliao_app/features/sources/source_modules.dart';
import 'package:flutter_test/flutter_test.dart';

ModuleCategory classify({String category = '', String kind = ''}) =>
    moduleCategoryOf(category: category, kind: kind);

void main() {
  setUp(() => applyLanguage('zh'));
  tearDown(() => applyLanguage('zh'));

  test('显式分类优先于内容类型并忽略大小写与空白', () {
    expect(classify(category: 'video', kind: 'comic'), ModuleCategory.video);
    expect(classify(category: 'Comic ', kind: 'video'), ModuleCategory.comic);
    expect(
      classify(category: 'gallery', kind: 'mixed'),
      ModuleCategory.gallery,
    );
    expect(classify(category: 'other', kind: 'comic'), ModuleCategory.other);
  });

  test('分类字段无效或缺失时按内容类型回退', () {
    expect(classify(category: 'unknown', kind: 'comic'), ModuleCategory.comic);
    expect(classify(kind: 'comic'), ModuleCategory.comic);
    expect(classify(kind: 'Novel '), ModuleCategory.novel);
    expect(classify(kind: 'novel'), ModuleCategory.novel);
  });

  test('未知或空分类与未知内容类型归入其他', () {
    expect(classify(), ModuleCategory.other);
    expect(classify(category: 'unknown'), ModuleCategory.other);
    expect(classify(kind: 'video'), ModuleCategory.other);
    expect(classify(kind: 'mixed'), ModuleCategory.other);
    expect(classify(kind: 'unknown'), ModuleCategory.other);
  });

  test('名称与描述不参与分类', () {
    const one = SourceModule(
      id: 'one',
      name: 'One',
      description: '免费在线看漫画和小说',
      version: '1.0.0',
    );
    expect(moduleCategoryOfModule(one), ModuleCategory.other);
    const oneEntry = ModuleIndexEntry(
      id: 'one',
      name: 'One',
      description: '免费在线看漫画和小说',
      version: '1.0.0',
    );
    expect(moduleCategoryOfEntry(oneEntry), ModuleCategory.other);
    const pornPics = ModuleIndexEntry(
      id: 'pornpics',
      name: 'PornPics',
      description: '写真图集',
      category: 'gallery',
      version: '1.0.0',
    );
    expect(moduleCategoryOfEntry(pornPics), ModuleCategory.gallery);
    const liveSite = SourceSite('liveish', '直播频道', '直播 · 录播');
    expect(moduleCategoryOfSite(liveSite), ModuleCategory.other);
    const liveModule = SourceModule(
      id: 'liveish',
      name: '直播频道',
      description: '直播 · 录播',
      version: '1.0.0',
    );
    expect(moduleCategoryOfModule(liveModule), ModuleCategory.other);
  });

  test('条目与模块包装读取显式分类和内容类型', () {
    const entry = ModuleIndexEntry(
      id: 'entry',
      name: 'Entry',
      version: '1.0.0',
      category: 'comic',
      kind: 'novel',
    );
    expect(moduleCategoryOfEntry(entry), ModuleCategory.comic);
    const module = SourceModule(
      id: 'module',
      name: 'Module',
      category: 'gallery',
      kind: 'comic',
    );
    expect(moduleCategoryOfModule(module), ModuleCategory.gallery);
    expect(
      moduleCategoryOfModule(
        const SourceModule(id: 'module', name: 'Module', kind: 'comic'),
      ),
      ModuleCategory.comic,
    );
  });

  test('站源列表读取显式分类与推导的内容类型', () {
    expect(
      moduleCategoryOfSite(
        const SourceSite('custom', '爱丽丝', '动画资源', category: 'anime'),
      ),
      ModuleCategory.anime,
    );
    expect(
      moduleCategoryOfSite(
        const SourceSite('comic', '某站', '描述', kind: 'comic'),
      ),
      ModuleCategory.comic,
    );
    expect(
      moduleCategoryOfSite(
        const SourceSite('novel', '某站', '描述', kind: 'novel'),
      ),
      ModuleCategory.novel,
    );
    expect(
      moduleCategoryOfSite(
        const SourceSite('mixed', '某站', '描述', comic: true, novel: true),
      ),
      ModuleCategory.other,
    );
    expect(
      moduleCategoryOfSite(
        const SourceSite('mixed-kind', '某站', '描述', kind: 'mixed'),
      ),
      ModuleCategory.other,
    );
    expect(
      moduleCategoryOfSite(const SourceSite('4kvm', '4K', '免费在线影视资源')),
      ModuleCategory.other,
    );
  });

  test('按枚举顺序分组且空分类不出现', () {
    final entries = [
      const ModuleIndexEntry(id: 'plain', name: '无名站', version: '1.0.0'),
      const ModuleIndexEntry(
        id: 'hongguo',
        name: '红果短剧',
        version: '1.0.0',
        category: 'drama',
      ),
      const ModuleIndexEntry(
        id: '4kvm',
        name: '4K影视',
        version: '1.0.0',
        category: 'video',
      ),
      const ModuleIndexEntry(
        id: 'gallery',
        name: '写真图集',
        version: '1.0.0',
        category: 'gallery',
      ),
      const ModuleIndexEntry(
        id: 'comic',
        name: '某漫画站',
        version: '1.0.0',
        kind: 'comic',
      ),
    ];
    final groups = groupModulesByCategory(entries, moduleCategoryOfEntry);
    expect(
      [for (final (category, _) in groups) category],
      [
        ModuleCategory.drama,
        ModuleCategory.video,
        ModuleCategory.comic,
        ModuleCategory.gallery,
        ModuleCategory.other,
      ],
    );
    expect(
      [
        for (final (_, group) in groups) [for (final entry in group) entry.id],
      ],
      [
        ['hongguo'],
        ['4kvm'],
        ['comic'],
        ['gallery'],
        ['plain'],
      ],
    );
    expect(
      groupModulesByCategory(const <ModuleIndexEntry>[], moduleCategoryOfEntry),
      isEmpty,
    );
  });

  test('已安装模块按显式分类与内容类型计数', () {
    const modules = [
      SourceModule(id: 'a', name: '短剧一', category: 'drama'),
      SourceModule(id: 'b', name: '短剧二', kind: 'novel'),
      SourceModule(id: 'c', name: '4K影视', category: 'video'),
      SourceModule(id: 'd', name: '某站', category: 'gallery'),
    ];
    final counts = countModulesByCategory(modules, moduleCategoryOfModule);
    expect(counts[ModuleCategory.drama], 1);
    expect(counts[ModuleCategory.novel], 1);
    expect(counts[ModuleCategory.video], 1);
    expect(counts[ModuleCategory.gallery], 1);
    expect(counts.containsKey(ModuleCategory.comic), isFalse);
  });

  test('模块与索引条目解析显式分类和内容类型', () {
    final entry = ModuleIndexEntry.fromJson({
      'id': 'entry',
      'name': 'Entry',
      'version': '1.0.0',
      'category': 'gallery',
      'kind': 'mixed',
    });
    expect(entry.category, 'gallery');
    expect(entry.kind, 'mixed');
    final fallbackEntry = ModuleIndexEntry.fromJson({
      'id': 'entry',
      'name': 'Entry',
      'version': '1.0.0',
    });
    expect(fallbackEntry.category, '');
    expect(fallbackEntry.kind, '');
    final module = SourceModule.fromJson({
      'id': 'module',
      'name': 'Module',
      'category': 'video',
      'kind': 'comic',
    });
    expect(module.category, 'video');
    expect(module.kind, 'comic');
    final fallbackModule = SourceModule.fromJson({
      'id': 'module',
      'name': 'Module',
    });
    expect(fallbackModule.category, '');
    expect(fallbackModule.kind, '');
  });
}
