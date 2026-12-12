import 'package:duanju_app/models.dart';
import 'package:duanju_app/source_kinds.dart';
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
}
