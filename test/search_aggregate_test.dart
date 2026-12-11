import 'package:duanju_app/models.dart';
import 'package:duanju_app/search_aggregate.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class _AggregateRepository extends FakeRepository {
  _AggregateRepository(this.pages);

  final Map<String, List<Drama>> pages;

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    String lane = '',
    bool force = false,
  }) async => CatalogPage(pages[source] ?? const []);
}

void main() {
  test('标题归一化吃掉空格与标点', () {
    expect(aggregateTitleKey('庆余年 第二季'), aggregateTitleKey('庆余年第二季'));
    expect(aggregateTitleKey('庆余年·第二季'), '庆余年第二季');
    expect(aggregateTitleKey('庆余年・第二季'), '庆余年第二季');
    expect(aggregateTitleKey(' 庆余年 第二季 '), '庆余年第二季');
    expect(aggregateTitleKey('庆余年（第二季）'), '庆余年第二季');
  });

  test('全角字符折回半角后参与比较', () {
    expect(aggregateTitleKey('【4K】流浪地球２'), '4k流浪地球2');
    expect(aggregateTitleKey('４Ｋ'), '4k');
  });

  test('不同剧不会被误合并', () {
    expect(aggregateTitleKey('庆余年第二季'), isNot(aggregateTitleKey('庆余年之风起沧州')));
    expect(aggregateTitleKey('庆余年第一季'), isNot(aggregateTitleKey('庆余年第二季')));
  });

  test('空标题归一化后为空串', () {
    expect(aggregateTitleKey('   '), '');
    expect(aggregateTitleKey('(),.'), '');
  });

  test('联想词按名次轮流合并，同名只留先到的', () {
    expect(
      mergeSuggestions([
        ['a', 'b', 'c'],
        ['x', 'y'],
      ]),
      ['a', 'x', 'b', 'y', 'c'],
    );
    expect(
      mergeSuggestions([
        ['庆余年 第二季'],
        ['庆余年第二季', '庆余年'],
      ]),
      ['庆余年 第二季', '庆余年'],
    );
  });

  test('联想词合并跳过空串并封顶', () {
    expect(
      mergeSuggestions([
        ['', 'a'],
        ['b', '  '],
      ]),
      ['b', 'a'],
    );
    expect(
      mergeSuggestions([
        for (var i = 0; i < 20; i++) ['词$i'],
      ], limit: 5).length,
      5,
    );
    expect(mergeSuggestions([const [], const []]), isEmpty);
  });

  test('聚合结果记下每部剧的全部来源，筛选后顺序跟着选中源', () async {
    final repository = _AggregateRepository({
      'a': [drama('a1', source: 'a', title: 'The Show')],
      'b': [drama('b1', source: 'b', title: 'the  show')],
      'c': [drama('c1', source: 'c', title: 'THE SHOW')],
    });
    final search = AggregateSearch(
      repository: repository,
      sources: const [
        SourceSite('a', '甲', ''),
        SourceSite('b', '乙', ''),
        SourceSite('c', '丙', ''),
      ],
    );
    addTearDown(search.dispose);
    await search.search('show');
    expect(search.items.length, 1);
    final merged = search.items.single;
    expect(merged.source, 'a');
    expect(
      [for (final site in search.originsOf(merged)) site.id],
      ['a', 'b', 'c'],
    );
    expect(
      [for (final item in search.alternativesOf(merged)) item.drama.id],
      ['a:a1', 'b:b1', 'c:c1'],
    );

    search.setFilter('c');
    final filtered = search.items.single;
    expect(filtered.source, 'c');
    expect(
      [for (final site in search.originsOf(filtered)) site.id],
      ['c', 'a', 'b'],
    );
    expect(search.alternativesOf(filtered).first.drama.id, 'c:c1');
  });
}
