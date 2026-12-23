import 'dart:async';

import 'package:buliao_app/core/models.dart';
import 'package:buliao_app/features/sources/source_switch.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class _SwitchRepository extends FakeRepository {
  _SwitchRepository(this.pages, {this.broken = ''});

  /// 站源 -> 搜索结果。
  final Map<String, List<Drama>> pages;

  /// 直接抛错的站源，验证换源候选不受单个源拖累。
  final String broken;

  /// 实际发出搜索请求的站源，验证已不可用的站源被跳过。
  final calls = <String>[];

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    String lane = '',
    bool force = false,
  }) async {
    calls.add(source);
    if (source == broken) throw StateError('站点挂了');
    return CatalogPage(pages[source] ?? const []);
  }
}

class _PendingRepository extends FakeRepository {
  _PendingRepository(this.responses);

  final Map<String, Future<CatalogPage>> responses;

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    String lane = '',
    bool force = false,
  }) => responses[source] ?? Future.value(CatalogPage(const []));
}

void main() {
  const jinying = SourceSite('jinying', '金鹰', '');
  const mdzy = SourceSite('mdzy', '魔都', '');
  const uku = SourceSite('uku', 'U酷', '', available: false);

  test('标题贴合度：完全一致、近似、衍生剧', () {
    expect(titleMatchRank('庆余年第二季', '庆余年第二季'), 0);
    expect(titleMatchRank('庆余年第二季2024', '庆余年第二季'), 1);
    expect(titleMatchRank('流浪地球2', '流浪地球'), 1);
    expect(titleMatchRank('庆余年2019', '庆余年'), 2);
    expect(titleMatchRank('庆余年之少年江湖', '庆余年'), -1);
    expect(titleMatchRank('', '庆余年'), -1);
    expect(titleMatchRank('琅琊榜', '庆余年'), -1);
  });

  test('换源候选排除当前站源，每个站源列出全部匹配条目', () async {
    final current = drama('now', source: 'hongguo', title: '庆余年');
    final finder = SourceSwitcher(
      repository: _SwitchRepository({
        'jinying': [
          drama('near', source: 'jinying', title: '庆余年之少年江湖'),
          drama('exact', source: 'jinying', title: '庆余年'),
          drama('loose', source: 'jinying', title: '庆余年2019'),
        ],
        'mdzy': [drama('other', source: 'mdzy', title: '庆余年 第二季')],
        'hongguo': [drama('self', source: 'hongguo', title: '庆余年')],
        'uku': [drama('off', source: 'uku', title: '庆余年')],
      }),
      sites: const [jinying, mdzy, uku, SourceSite('hongguo', '红果', '')],
    );
    final found = await finder.find(current);
    expect(
      [for (final item in found) item.site.id],
      ['jinying', 'jinying', 'mdzy'],
    );
    expect(found.first.drama.title, '庆余年');
    expect(found.first.rank, 0);
    expect(found.last.drama.title, '庆余年 第二季');
    expect(
      [for (final item in await finder.find(current, limit: 1)) item.drama.id],
      ['jinying:exact'],
    );
  });

  test('单个站源报错不影响其它站源的候选', () async {
    final current = drama('now', source: 'hongguo', title: '庆余年');
    final finder = SourceSwitcher(
      repository: _SwitchRepository({
        'mdzy': [drama('hit', source: 'mdzy', title: '庆余年')],
      }, broken: 'jinying'),
      sites: const [jinying, mdzy, SourceSite('hongguo', '红果', '')],
    );
    final found = await finder.find(current);
    expect([for (final item in found) item.site.id], ['mdzy']);
  });

  test('找不到就返回空，不硬凑候选', () async {
    final current = drama('now', source: 'hongguo', title: '庆余年');
    final finder = SourceSwitcher(
      repository: _SwitchRepository({
        'jinying': [drama('x', source: 'jinying', title: '琅琊榜')],
      }),
      sites: const [jinying, SourceSite('hongguo', '红果', '')],
    );
    expect(await finder.find(current), isEmpty);
  });

  test('已知不可用的站源换源查找时直接跳过，不白等超时', () async {
    final current = drama('now', source: 'hongguo', title: '庆余年');
    final repository = _SwitchRepository({
      'jinying': [drama('hit', source: 'jinying', title: '庆余年')],
      'mdzy': [drama('other', source: 'mdzy', title: '庆余年')],
    });
    final finder = SourceSwitcher(
      repository: repository,
      sites: const [jinying, mdzy, SourceSite('hongguo', '红果', '')],
      unavailable: (source) => source == 'jinying',
    );
    final found = await finder.find(current);
    expect([for (final item in found) item.site.id], ['mdzy']);
    expect(repository.calls, ['mdzy']);
  });

  test('先返回的站源候选立即回传，不用等最慢的站源', () async {
    final current = drama('now', source: 'hongguo', title: '庆余年');
    final slow = Completer<CatalogPage>();
    final updates = <List<String>>[];
    final finder = SourceSwitcher(
      repository: _PendingRepository({
        'mdzy': Future.value(
          CatalogPage([drama('hit', source: 'mdzy', title: '庆余年')]),
        ),
        'jinying': slow.future,
      }),
      sites: const [jinying, mdzy, SourceSite('hongguo', '红果', '')],
      onUpdate: (items) =>
          updates.add([for (final item in items) item.drama.id]),
    );
    final future = finder.find(current);
    await Future<void>.delayed(Duration.zero);
    expect(updates, [
      ['mdzy:hit'],
    ]);
    slow.complete(CatalogPage([]));
    final found = await future;
    expect([for (final item in found) item.drama.id], ['mdzy:hit']);
  });
}
