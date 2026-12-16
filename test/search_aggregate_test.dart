import 'package:buliao_app/core/models.dart';
import 'package:buliao_app/features/sources/search_aggregate.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class _AggregateRepository extends FakeRepository {
  _AggregateRepository(this.pages, {this.failing = const {}});

  final Map<String, List<Drama>> pages;
  final Set<String> failing;

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    String lane = '',
    bool force = false,
  }) async {
    if (failing.contains(source)) throw StateError('$source 不可用');
    return CatalogPage(pages[source] ?? const []);
  }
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

  test('第二轮先搜上次成功的站源，失败过的排到后面', () async {
    final repository = _AggregateRepository(
      {
        'p1': [drama('x1', source: 'p1', title: 'Shape')],
        'p2': [drama('x2', source: 'p2', title: 'Shape')],
        'p3': [drama('x3', source: 'p3', title: 'Shape')],
      },
      failing: {'p1'},
    );
    final search = AggregateSearch(
      repository: repository,
      sources: const [
        SourceSite('p1', '甲', ''),
        SourceSite('p2', '乙', ''),
        SourceSite('p3', '丙', ''),
      ],
    );
    addTearDown(search.dispose);

    await search.search('shape');
    expect(search.results.map((result) => result.source.id), [
      'p1',
      'p2',
      'p3',
    ]);

    await search.search('shape');
    final order = [for (final result in search.results) result.source.id];
    expect(order.last, 'p1');
    expect(order.first, isNot('p1'));
  });

  test('上百个站源时在途请求不超过窗口', () async {
    final repository = _WindowRepository();
    final search = AggregateSearch(
      repository: repository,
      sources: [
        for (var index = 0; index < 60; index += 1)
          SourceSite('w$index', '源$index', ''),
      ],
      maxInFlight: 4,
      perSourceTimeout: const Duration(seconds: 2),
    );
    addTearDown(search.dispose);

    await search.search('同名剧');

    expect(repository.peak, lessThanOrEqualTo(4));
    expect(repository.requests, 60);
    expect(search.doneCount, 60);
    expect(search.items.length, 1);
    expect(search.items.single.title, '同名剧');
  });

  test('主扫超时的慢站源会用更长时限补搜', () async {
    final repository = _RescueRepository();
    final search = AggregateSearch(
      repository: repository,
      sources: const [
        SourceSite('fast', '快源', ''),
        SourceSite('slow', '慢源', ''),
      ],
      perSourceTimeout: const Duration(milliseconds: 50),
      rescueTimeout: const Duration(seconds: 2),
      rescueConcurrency: 1,
    );
    addTearDown(search.dispose);

    await search.search('慢剧');

    expect(repository.calls['slow'], 2);
    expect(repository.canceled, contains('slow'));
    expect(search.failedCount, 0);
    expect(search.rescuingTotal, 1);
    expect(
      search.results.firstWhere((result) => result.source.id == 'slow').items,
      isNotEmpty,
    );
    expect(search.items.map((item) => item.title), contains('慢剧'));
  });
}

class _RescueRepository extends FakeRepository {
  final Map<String, int> calls = {};
  final Set<String> canceled = {};

  @override
  Future<void> cancelCatalogSearch(String source) async {
    canceled.add(source);
  }

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    String lane = '',
    bool force = false,
  }) async {
    final count = (calls[source] ?? 0) + 1;
    calls[source] = count;
    if (source == 'slow' && count == 1) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    return CatalogPage([drama('$source:1', source: source, title: '慢剧')]);
  }
}

class _WindowRepository extends FakeRepository {
  int active = 0;
  int peak = 0;
  int requests = 0;

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    String lane = '',
    bool force = false,
  }) async {
    requests += 1;
    active += 1;
    if (active > peak) peak = active;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    active -= 1;
    return CatalogPage([drama('$source:1', source: source, title: '同名剧')]);
  }
}
