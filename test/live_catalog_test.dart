import 'dart:async';

import 'package:duanju_app/core_bridge.dart';
import 'package:duanju_app/models.dart';
import 'package:duanju_app/ui/live/live_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/source_fixture.dart';

LiveChannel _channel(String source, String id, {String name = ''}) =>
    LiveChannel(
      id: id,
      dramaId: '$source:$id',
      source: source,
      name: name.isEmpty ? '频道 $id' : name,
    );

class _LiveRepository extends FakeRepository {
  _LiveRepository();

  Map<String, List<LiveCategory>> liveCategoryData = const {
    'zhibo': [
      LiveCategory(id: 'ys', name: '央视频道'),
      LiveCategory(id: 'ws', name: '卫视频道'),
    ],
    'zhibo2': [LiveCategory(id: 'gj', name: '国际频道')],
  };

  Map<String, Map<String, List<LiveChannel>>> liveChannelData = {
    'zhibo': {
      'ys': [
        _channel('zhibo', 'a', name: 'CCTV-1'),
        _channel('zhibo', 'b', name: 'CCTV-2'),
      ],
      'ws': [_channel('zhibo', 'c', name: '湖南卫视')],
    },
    'zhibo2': {
      'gj': [_channel('zhibo2', 'x', name: '凤凰卫视')],
    },
  };

  bool failCategories = false;
  bool failChannels = false;
  bool failPrograms = false;
  final categoryRequests = <String>[];
  final channelRequests = <({String source, String category})>[];
  final nowRequests = <({String source, List<String> ids})>[];
  final programRequests = <({String source, List<String> ids})>[];
  final _gates = <String, Completer<void>>{};

  void gate(String category) => _gates[category] = Completer<void>();

  void openGate(String category) {
    final gate = _gates.remove(category);
    if (gate != null && !gate.isCompleted) gate.complete();
  }

  @override
  Future<List<LiveCategory>> liveCategories(String source) async {
    categoryRequests.add(source);
    await pumpEventQueue();
    if (failCategories) throw AppFailure('分类失败');
    return liveCategoryData[source] ?? const [];
  }

  @override
  Future<List<LiveChannel>> liveChannels(
    String source, {
    String category = '',
  }) async {
    channelRequests.add((source: source, category: category));
    final gate = _gates[category];
    if (gate != null) await gate.future;
    await pumpEventQueue();
    if (failChannels) throw AppFailure('频道失败');
    return liveChannelData[source]?[category] ?? const [];
  }

  @override
  Future<Map<String, LiveWindow>> liveNow(
    String source,
    List<String> ids,
  ) async {
    nowRequests.add((source: source, ids: List.of(ids)));
    await pumpEventQueue();
    final now = DateTime.now();
    return {
      for (final id in ids)
        id: LiveWindow(
          now: LiveProgram(
            start: now.subtract(const Duration(minutes: 10)),
            end: now.add(const Duration(minutes: 20)),
            title: '正在播 $id',
          ),
        ),
    };
  }

  @override
  Future<Map<String, List<LiveProgram>>> livePrograms(
    String source,
    List<String> ids, {
    required DateTime from,
    required DateTime to,
  }) async {
    programRequests.add((source: source, ids: List.of(ids)));
    await pumpEventQueue();
    if (failPrograms) throw AppFailure('节目单失败');
    return {
      for (final id in ids)
        id: [
          for (var hour = 0; hour < 4; hour++)
            LiveProgram(
              start: from.add(Duration(hours: hour)),
              end: from.add(Duration(hours: hour + 1)),
              title: '节目 $id-$hour',
            ),
        ],
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installSourceFixture();
    SourceSite.install([
      ...SourceSite.allValues,
      const SourceSite('zhibo', '直播频道', '', live: true),
      const SourceSite('zhibo2', '备用直播', '', live: true),
    ]);
  });

  tearDown(installSourceFixture);

  Future<LiveCatalog> open(
    _LiveRepository repository, {
    Map<String, Object> initial = const {'source': 'zhibo'},
    String? initialSource,
  }) async {
    final store = await openStore(initial);
    final catalog = LiveCatalog(
      store: store,
      repository: repository,
      initialSource: initialSource,
    );
    addTearDown(catalog.dispose);
    await catalog.start();
    return catalog;
  }

  group('LiveCatalog 站源与分区', () {
    test('默认站源取当前站源，首个分区即首选，频道与节目单就绪', () async {
      final repository = _LiveRepository();
      final catalog = await open(repository);

      expect(catalog.sources.map((site) => site.id), contains('zhibo'));
      expect(catalog.source, 'zhibo');
      expect(catalog.categories.map((item) => item.id), ['ys', 'ws']);
      expect(catalog.section?.id, 'ys');
      expect(catalog.channels.map((item) => item.id), ['a', 'b']);
      expect(catalog.windowOf('a')?.now?.title, '正在播 a');
      expect(repository.channelRequests.single.category, 'ys');
      expect(repository.nowRequests.single.ids, ['a', 'b']);
    });

    test('入口带进来的站源优先于当前站源', () async {
      final repository = _LiveRepository();
      final catalog = await open(
        repository,
        initial: const {'source': 'hongguo'},
        initialSource: 'zhibo',
      );

      expect(catalog.source, 'zhibo');
      expect(catalog.channels, isNotEmpty);
    });

    test('切分区只保留最后选中的分区', () async {
      final repository = _LiveRepository();
      final catalog = await open(repository);
      repository.gate('ws');

      final slow = catalog.selectSection(
        const LiveSection(
          kind: LiveSectionKind.category,
          id: 'ws',
          name: '卫视频道',
        ),
      );
      final fast = catalog.selectSection(
        const LiveSection(
          kind: LiveSectionKind.category,
          id: 'ys',
          name: '央视频道',
        ),
      );
      repository.openGate('ws');
      await Future.wait([slow, fast]);
      await pumpEventQueue();

      expect(catalog.section?.id, 'ys');
      expect(catalog.channels.map((item) => item.id), ['a', 'b']);
      expect(catalog.loading, isFalse);
    });

    test('切换站源重新拉分区与频道', () async {
      final repository = _LiveRepository();
      final catalog = await open(repository);

      await catalog.selectSource('zhibo2');
      await pumpEventQueue();

      expect(catalog.source, 'zhibo2');
      expect(catalog.categories.map((item) => item.id), ['gj']);
      expect(catalog.channels.map((item) => item.source), ['zhibo2']);
      expect(catalog.windowOf('x')?.now?.title, '正在播 x');
    });
  });

  group('LiveCatalog 我的频道', () {
    test('收藏与最近观看排在分区最前，可混站源取节目单', () async {
      final repository = _LiveRepository();
      final store = await openStore(const {'source': 'zhibo'});
      await store.toggleLiveFavorite(
        const LiveMark(source: 'zhibo', id: 'a', name: 'CCTV-1'),
      );
      await store.recordLiveRecent(
        const LiveMark(source: 'zhibo2', id: 'x', name: '凤凰卫视'),
      );
      final catalog = LiveCatalog(store: store, repository: repository);
      addTearDown(catalog.dispose);
      await catalog.start();

      expect(catalog.sections.take(2).map((item) => item.kind), [
        LiveSectionKind.favorites,
        LiveSectionKind.recent,
      ]);

      await catalog.selectSection(catalog.sections.first);
      await pumpEventQueue();
      expect(catalog.channels.single.id, 'a');

      await catalog.selectSection(catalog.sections[1]);
      await pumpEventQueue();
      expect(catalog.channels.single.id, 'x');
      expect(catalog.section?.kind, LiveSectionKind.recent);
      expect(
        repository.nowRequests.map((request) => request.source),
        contains('zhibo2'),
        reason: '最近观看可能来自别的站源，节目单要按各自的站源取',
      );
    });

    test('电视端优先进入我的频道，手机端从第一个分区开始', () async {
      final repository = _LiveRepository();
      final store = await openStore(const {'source': 'zhibo'});
      await store.toggleLiveFavorite(
        const LiveMark(source: 'zhibo', id: 'a', name: 'CCTV-1'),
      );

      final phone = LiveCatalog(store: store, repository: repository);
      addTearDown(phone.dispose);
      await phone.start();
      expect(phone.section?.kind, LiveSectionKind.category);
      expect(phone.section?.id, 'ys');

      final television = LiveCatalog(
        store: store,
        repository: repository,
        preferPinned: true,
      );
      addTearDown(television.dispose);
      await television.start();
      expect(television.section?.kind, LiveSectionKind.favorites);
      expect(television.channels.single.id, 'a');
    });

    test('我的频道清空后自动落回第一个分区', () async {
      final repository = _LiveRepository();
      final store = await openStore(const {'source': 'zhibo'});
      const mark = LiveMark(source: 'zhibo', id: 'a', name: 'CCTV-1');
      await store.toggleLiveFavorite(mark);
      final catalog = LiveCatalog(store: store, repository: repository);
      addTearDown(catalog.dispose);
      await catalog.start();
      await catalog.selectSection(catalog.sections.first);
      await pumpEventQueue();
      expect(catalog.section?.kind, LiveSectionKind.favorites);

      await store.toggleLiveFavorite(mark);
      await catalog.refresh();
      await pumpEventQueue();

      expect(catalog.section?.kind, LiveSectionKind.category);
      expect(catalog.channels, isNotEmpty);
    });

    test('分区加载失败可重试恢复', () async {
      final repository = _LiveRepository()..failChannels = true;
      final catalog = await open(repository);

      expect(catalog.failed, isTrue);
      expect(catalog.loading, isFalse);
      expect(catalog.channels, isEmpty);

      repository.failChannels = false;
      await catalog.refresh();
      await pumpEventQueue();

      expect(catalog.failed, isFalse);
      expect(catalog.channels, isNotEmpty);
    });
  });

  group('LiveCatalog 节目单', () {
    test('同一频道只请求一次，结果可复用', () async {
      final repository = _LiveRepository();
      final catalog = await open(repository);
      final channel = catalog.channels.first;

      expect(catalog.programs(channel), isEmpty);
      expect(catalog.programsLoading(channel), isTrue);
      expect(catalog.programs(channel), isEmpty);
      await pumpEventQueue();

      expect(catalog.programsLoading(channel), isFalse);
      expect(catalog.programs(channel), hasLength(4));
      expect(catalog.programs(channel), hasLength(4));
      expect(repository.programRequests, hasLength(1));
      expect(repository.programRequests.single.ids, ['a']);
    });

    test('节目单请求失败时降级为空，不阻塞频道列表', () async {
      final repository = _LiveRepository()..failPrograms = true;
      final catalog = await open(repository);
      final channel = catalog.channels.first;

      expect(catalog.programs(channel), isEmpty);
      await pumpEventQueue();

      expect(catalog.programsLoading(channel), isFalse);
      expect(catalog.programs(channel), isEmpty);
      expect(catalog.channels, isNotEmpty);
    });
  });
}
