import 'package:buliao_app/core/models.dart';
import 'package:buliao_app/features/sources/source_kinds.dart';
import 'package:flutter_test/flutter_test.dart';

SourceSite _site(String id, {bool adult = false, bool bundled = false}) =>
    SourceSite(id, id, '', adult: adult, bundled: bundled);

void main() {
  test('限制级优先于来源分类', () {
    expect(sourceKindOf(_site('plain')), SourceKind.online);
    expect(sourceKindOf(_site('builtin', bundled: true)), SourceKind.builtin);
    expect(
      sourceKindOf(_site('adultOnline', adult: true)),
      SourceKind.restricted,
    );
    expect(
      sourceKindOf(_site('adultBuiltin', adult: true, bundled: true)),
      SourceKind.restricted,
    );
  });

  test('按内置、在线仓库、限制级分组且保持顺序', () {
    final groups = groupSourcesByKind([
      _site('online'),
      _site('adult', adult: true),
      _site('builtin', bundled: true),
      _site('adultOnline', adult: true),
    ]);
    expect(
      [for (final (kind, _) in groups) kind],
      [SourceKind.builtin, SourceKind.online, SourceKind.restricted],
    );
    expect(
      [
        for (final (_, sites) in groups) [for (final site in sites) site.id],
      ],
      [
        ['builtin'],
        ['online'],
        ['adult', 'adultOnline'],
      ],
    );
  });

  test('没有站源的分类不出现', () {
    final groups = groupSourcesByKind([_site('only')]);
    expect(groups.length, 1);
    expect(groups.single.$1, SourceKind.online);
    expect(groupSourcesByKind(const []), isEmpty);
  });

  test('站源清单解析内置标记', () {
    expect(
      SourceSite.fromJson({
        'id': 'example',
        'name': '示例',
        'bundled': true,
      }).bundled,
      isTrue,
    );
    expect(
      SourceSite.fromJson({'id': 'example', 'name': '示例'}).bundled,
      isFalse,
    );
  });

  test('混合站源条目类型按条目保留并可回退', () {
    final site = SourceSite.fromJson({
      'id': 'mixed',
      'name': '混合站源',
      'kind': 'mixed',
      'comic': true,
      'novel': true,
    });
    SourceSite.install([site]);
    addTearDown(() => SourceSite.install(const []));
    expect(site.defaultKind, 'mixed');
    expect(site.kind, 'mixed');
    expect(site.isReading, isTrue);
    expect(
      Drama(
        id: 'mixed:c1',
        source: 'mixed',
        title: '漫画',
        kind: 'comic',
      ).effectiveKind,
      'comic',
    );
    expect(
      Drama(
        id: 'mixed:n1',
        source: 'mixed',
        title: '小说',
        kind: 'novel',
      ).isNovel,
      isTrue,
    );
    final fallback = Drama(id: 'mixed:v1', source: 'mixed', title: '未标注');
    expect(fallback.effectiveKind, 'mixed');
    expect(fallback.isReading, isTrue);
  });

  test('站源内容类型缺失或无效时按标记回退', () {
    expect(
      SourceSite.fromJson({
        'id': 'mixed-flags',
        'name': '混合',
        'comic': true,
        'novel': true,
      }).defaultKind,
      'mixed',
    );
    expect(
      SourceSite.fromJson({
        'id': 'comic',
        'name': '漫画',
        'comic': true,
      }).defaultKind,
      'comic',
    );
    expect(
      SourceSite.fromJson({
        'id': 'novel',
        'name': '小说',
        'novel': true,
      }).defaultKind,
      'novel',
    );
    expect(
      SourceSite.fromJson({
        'id': 'invalid-kind',
        'name': '无效类型',
        'kind': 'audio',
        'novel': true,
      }).defaultKind,
      'novel',
    );
    expect(
      SourceSite.fromJson({
        'id': 'explicit',
        'name': '显式类型',
        'kind': ' Comic ',
      }).defaultKind,
      'comic',
    );
    expect(
      SourceSite.fromJson({'id': 'plain', 'name': '普通站源'}).defaultKind,
      'video',
    );
  });

  test('条目类型优先于站源类型且非法值按缺失处理', () {
    final site = SourceSite.fromJson({
      'id': 'mixed',
      'name': '混合站源',
      'comic': true,
      'novel': true,
    });
    SourceSite.install([site]);
    addTearDown(() => SourceSite.install(const []));
    expect(
      Drama(
        id: 'mixed:c2',
        source: 'mixed',
        title: '漫画',
        kind: 'comic',
      ).isReading,
      isTrue,
    );
    expect(
      Drama(
        id: 'mixed:n2',
        source: 'mixed',
        title: '小说',
        kind: 'novel',
      ).effectiveKind,
      'novel',
    );
    expect(
      Drama(
        id: 'mixed:x',
        source: 'mixed',
        title: '未知',
        kind: 'audio',
      ).effectiveKind,
      'mixed',
    );
    expect(
      Drama(id: 'missing:v', source: 'missing', title: '视频').effectiveKind,
      'video',
    );
    expect(
      Drama.fromJson({
        'id': 'mixed:from-json',
        'source': 'mixed',
        'title': '显式',
        'kind': 'comic',
      }).effectiveKind,
      'comic',
    );
    expect(site.defaultKind, 'mixed');
  });
}
