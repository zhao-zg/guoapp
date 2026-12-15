import 'package:buliao_app/app_language.dart';
import 'package:buliao_app/models.dart';
import 'package:buliao_app/module_category.dart';
import 'package:buliao_app/source_modules.dart';
import 'package:flutter_test/flutter_test.dart';

ModuleCategory classify(
  String id, {
  String name = '',
  String description = '',
  String category = '',
  bool adult = false,
}) => moduleCategoryOf(
  id: id,
  name: name,
  description: description,
  category: category,
  adult: adult,
);

void main() {
  setUp(() => applyLanguage('zh'));
  tearDown(() => applyLanguage('zh'));

  test('索引里的分类字段优先于关键词', () {
    expect(
      classify('foo', name: '某漫画站', category: 'video'),
      ModuleCategory.video,
    );
    expect(
      classify('bar', name: '某漫画站', category: 'Comic '),
      ModuleCategory.comic,
    );
    expect(
      classify('baz', name: '某漫画站', category: 'unknown'),
      ModuleCategory.comic,
    );
  });

  test('关键词把站源分到对应分类', () {
    expect(
      classify('hongguo', name: '红果短剧', adult: true),
      ModuleCategory.drama,
    );
    expect(classify('4kvm', name: '4K影视'), ModuleCategory.video);
    expect(classify('misaka', description: '免费在线看漫画'), ModuleCategory.comic);
    expect(classify('x', name: '写真图集'), ModuleCategory.gallery);
    expect(classify('y', name: '轻小说书屋'), ModuleCategory.novel);
    expect(classify('z', name: '直播频道'), ModuleCategory.live);
    expect(classify('w', name: 'ASMR 音声'), ModuleCategory.audio);
    expect(classify('v', name: '番剧聚合'), ModuleCategory.anime);
  });

  test('描述里的能力提示不参与分类', () {
    expect(
      classify('hint', name: '4K影视', description: '（需 app +149 起的漫畫閱讀器）'),
      ModuleCategory.video,
    );
  });

  test('媒体服务器与纠正表压过关键词', () {
    expect(classify('emby', name: '影视库'), ModuleCategory.service);
    expect(classify('jellyfin', name: '媒体中心'), ModuleCategory.service);
    expect(
      classify('ehentai', name: 'E-Hentai', adult: true),
      ModuleCategory.comic,
    );
    expect(
      classify('hanime1', name: 'Hanime1', adult: true),
      ModuleCategory.anime,
    );
    expect(
      classify('gimy', name: 'Gimy 剧迷', adult: true),
      ModuleCategory.video,
    );
  });

  test('兜底按内容分级', () {
    expect(classify('plain', name: '无名站'), ModuleCategory.other);
    expect(classify('unknown', name: '无名站', adult: true), ModuleCategory.video);
  });

  test('按枚举顺序分组且空分类不出现', () {
    final entries = [
      ModuleIndexEntry(id: 'plain', name: '无名站', version: '1.0.0'),
      ModuleIndexEntry(id: 'hongguo', name: '红果短剧', version: '1.0.0'),
      ModuleIndexEntry(id: '4kvm', name: '4K影视', version: '1.0.0'),
      ModuleIndexEntry(id: 'gallery', name: '写真图集', version: '1.0.0'),
    ];
    final groups = groupModulesByCategory(entries, moduleCategoryOfEntry);
    expect(
      [for (final (category, _) in groups) category],
      [
        ModuleCategory.drama,
        ModuleCategory.video,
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
        ['gallery'],
        ['plain'],
      ],
    );
    expect(
      groupModulesByCategory(const <ModuleIndexEntry>[], moduleCategoryOfEntry),
      isEmpty,
    );
  });

  test('已安装模块同样按分类计数', () {
    final modules = [
      const SourceModule(id: 'a', name: '短剧一'),
      const SourceModule(id: 'b', name: '短剧二'),
      const SourceModule(id: 'c', name: '4K影视'),
    ];
    final counts = countModulesByCategory(modules, moduleCategoryOfModule);
    expect(counts[ModuleCategory.drama], 2);
    expect(counts[ModuleCategory.video], 1);
    expect(counts.containsKey(ModuleCategory.comic), isFalse);
  });

  test('站源列表按描述与内置站源纠正表分类', () {
    expect(
      moduleCategoryOfSite(
        const SourceSite('hongguo', '红果', '短剧 · 漫剧 · AI 剧 · 听书'),
      ),
      ModuleCategory.drama,
    );
    expect(
      moduleCategoryOfSite(const SourceSite('4kvm', '4K', '免费在线影视资源')),
      ModuleCategory.video,
    );
    expect(
      moduleCategoryOfSite(
        const SourceSite('custom', '爱丽丝', '动画资源', category: 'anime'),
      ),
      ModuleCategory.anime,
    );
  });
}
