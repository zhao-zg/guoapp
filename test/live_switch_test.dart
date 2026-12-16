import 'package:buliao_app/features/bridge/core_bridge.dart';
import 'package:buliao_app/features/player/desktop_player_bindings.dart';
import 'package:buliao_app/features/live/live_neighbors.dart';
import 'package:buliao_app/features/storage/local_store.dart';
import 'package:buliao_app/core/models.dart';
import 'package:buliao_app/features/player/playback_session.dart';
import 'package:buliao_app/ui/player/live_switch.dart';
import 'package:buliao_app/ui/player/player_input.dart';
import 'package:buliao_app/features/player/playback_handle.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_player.dart';
import 'support/fakes.dart';
import 'support/source_fixture.dart';

Drama _channel(String id) =>
    Drama(id: 'zhibo:$id', source: 'zhibo', sourceId: id, title: '频道 $id');

DramaDetail _liveDetail(Drama drama) => DramaDetail(drama, [
  Episode({
    'currentEpisode': 1,
    'mediaType': 'live',
    'videoUrl': 'https://live.test/${drama.sourceId}.m3u8',
  }, 1),
]);

DramaDetail _vodDetail(Drama drama) => DramaDetail(drama, [
  Episode({'currentEpisode': 1}, 1),
]);

/// detail() 按剧本返回：成功返回直播章节，失败抛异常，普通条目返回点播章节。
class _LiveRepository extends FakeRepository {
  _LiveRepository({this.failFor = const {}, this.vodFor = const {}});

  final Set<String> failFor;
  final Set<String> vodFor;
  final resolvedIds = <String>[];

  @override
  Future<DramaDetail> detail(Drama drama) async {
    resolvedIds.add(drama.id);
    await pumpEventQueue();
    if (failFor.contains(drama.id)) throw AppFailure('频道已下线');
    if (vodFor.contains(drama.id)) return _vodDetail(drama);
    return _liveDetail(drama);
  }

  @override
  Future<PlaybackPlan> resolve(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) async => PlaybackPlan(
    url: 'https://media.test/${drama.sourceId}.m3u8',
    session: 'session-${drama.sourceId}',
    routeIndex: 0,
    routeCount: 1,
  );
}

PlaybackSession _session(
  _LiveRepository repository,
  LocalStore store,
  FakePlayer player,
  Drama drama,
) {
  final session = PlaybackSession(
    repository: repository,
    store: store,
    detail: _liveDetail(drama),
    player: player,
    index: 0,
  );
  addTearDown(() async {
    session.dispose();
    await pumpEventQueue();
  });
  return session;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PlaybackSession.switchLive', () {
    test('成功：换 detail、重开播放器、返回 true', () async {
      final store = await openStore();
      final player = FakePlayer();
      final repository = _LiveRepository();
      final a = _channel('a');
      final b = _channel('b');
      final session = _session(repository, store, player, a);
      await pumpEventQueue();

      final changed = await session.switchLive(b);
      await pumpEventQueue();

      expect(changed, isTrue);
      expect(session.detail.drama.id, b.id);
      expect(session.detail.live, isTrue);
      expect(
        player.opened.map((item) => item.uri),
        contains('https://media.test/b.m3u8'),
      );
    });

    test('失败：返回 false、detail 保持旧台、画面停住', () async {
      final store = await openStore();
      final player = FakePlayer();
      final a = _channel('a');
      final repository = _LiveRepository(failFor: {'zhibo:b'});
      final session = _session(repository, store, player, a);
      await pumpEventQueue();
      expect(session.paused, isFalse, reason: '起播后应是播放中，后面才谈得上停住');

      final changed = await session.switchLive(_channel('b'));
      await pumpEventQueue();

      expect(changed, isFalse);
      expect(session.detail.drama.id, a.id, reason: '失败不能把 detail 换成新台');
      expect(session.paused, isTrue, reason: '旧台应停下，等用户再按');
    });

    test('目标不是直播：返回 false 且不换 detail', () async {
      final store = await openStore();
      final player = FakePlayer();
      final a = _channel('a');
      final repository = _LiveRepository(vodFor: {'zhibo:b'});
      final session = _session(repository, store, player, a);
      await pumpEventQueue();

      final changed = await session.switchLive(_channel('b'));
      await pumpEventQueue();

      expect(changed, isFalse);
      expect(session.detail.drama.id, a.id);
    });

    test('同一个频道直接拒绝，不重复解析', () async {
      final store = await openStore();
      final player = FakePlayer();
      final a = _channel('a');
      final repository = _LiveRepository();
      final session = _session(repository, store, player, a);
      await pumpEventQueue();
      repository.resolvedIds.clear();

      final changed = await session.switchLive(a);
      expect(changed, isFalse);
      expect(repository.resolvedIds, isEmpty);
    });

    test('300ms 内的连按只生效一次', () async {
      final store = await openStore();
      final player = FakePlayer();
      final a = _channel('a');
      final repository = _LiveRepository();
      final session = _session(repository, store, player, a);
      await pumpEventQueue();
      repository.resolvedIds.clear();

      final first = session.switchLive(_channel('b'));
      final second = session.switchLive(_channel('c'));
      final results = await Future.wait([first, second]);
      await pumpEventQueue();

      // 第一次同步占位成功，第二次在防抖/重入保护里直接返回 false。
      expect(results[0], isTrue);
      expect(results[1], isFalse);
      expect(repository.resolvedIds, hasLength(1));
    });
  });

  group('switchLiveChannel', () {
    PlaybackHandle handleFor(
      PlaybackSession session,
      List<LiveChannel> channels,
      String current,
    ) =>
        PlaybackHandle.forSession(session)
          ..neighbors = LiveNeighbors(channels, currentId: current);

    LiveChannel channel(String id) => LiveChannel(
      id: id,
      dramaId: 'zhibo:$id',
      source: 'zhibo',
      name: '频道 $id',
    );

    test('边界给提示且不换台', () async {
      final store = await openStore();
      final player = FakePlayer();
      final a = _channel('a');
      final repository = _LiveRepository();
      final session = _session(repository, store, player, a);
      await pumpEventQueue();
      final channels = [channel('a'), channel('b')];
      final handle = handleFor(session, channels, 'a');
      final hints = <String>[];

      await switchLiveChannel(handle, -1, onHint: hints.add);
      expect(hints.single, contains('第一个'));
      expect(session.detail.drama.id, a.id);

      await switchLiveChannel(handle, 1, onHint: hints.add);
      expect(session.detail.drama.id, 'zhibo:b');
      expect(handle.neighbors?.currentId, 'b', reason: '换台后邻接表要跟着走');
    });

    test('换台失败给提示并保留当前邻接', () async {
      final store = await openStore();
      final player = FakePlayer();
      final a = _channel('a');
      final repository = _LiveRepository(failFor: {'zhibo:b'});
      final session = _session(repository, store, player, a);
      await pumpEventQueue();
      final handle = handleFor(session, [channel('a'), channel('b')], 'a');
      final hints = <String>[];

      await switchLiveChannel(handle, 1, onHint: hints.add);
      expect(hints.single, contains('换台失败'));
      expect(handle.neighbors?.currentId, 'a');
    });
  });
  group('switchToChannel', () {
    setUp(() {
      installSourceFixture();
      SourceSite.install([
        ...SourceSite.allValues,
        const SourceSite('zhibo', '直播频道', '', live: true),
      ]);
    });

    tearDown(installSourceFixture);

    PlaybackHandle handleFor(
      PlaybackSession session,
      List<LiveChannel> channels,
      String current,
    ) =>
        PlaybackHandle.forSession(session)
          ..neighbors = LiveNeighbors(channels, currentId: current);

    LiveChannel channel(String id) => LiveChannel(
      id: id,
      dramaId: 'zhibo:$id',
      source: 'zhibo',
      name: '频道 $id',
    );

    test('换到指定频道、更新邻接并写入最近观看', () async {
      final store = await openStore();
      final player = FakePlayer();
      final repository = _LiveRepository();
      final session = _session(repository, store, player, _channel('a'));
      await pumpEventQueue();
      final channels = [channel('a'), channel('b'), channel('c')];
      final handle = handleFor(session, channels, 'a');

      final target = await switchToChannel(handle, channels[2]);
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(target?.id, 'c');
      expect(session.detail.drama.id, 'zhibo:c');
      expect(handle.neighbors?.currentId, 'c');
      expect(store.liveRecent.first.id, 'c');
    });

    test('选中当前频道不重复解析，直接返回', () async {
      final store = await openStore();
      final player = FakePlayer();
      final repository = _LiveRepository();
      final session = _session(repository, store, player, _channel('a'));
      await pumpEventQueue();
      final channels = [channel('a'), channel('b')];
      final handle = handleFor(session, channels, 'a');
      repository.resolvedIds.clear();

      final target = await switchToChannel(handle, channels.first);

      expect(target?.id, 'a');
      expect(repository.resolvedIds, isEmpty);
    });

    test('失败返回 null 且保留当前频道', () async {
      final store = await openStore();
      final player = FakePlayer();
      final repository = _LiveRepository(failFor: {'zhibo:b'});
      final session = _session(repository, store, player, _channel('a'));
      await pumpEventQueue();
      final channels = [channel('a'), channel('b')];
      final handle = handleFor(session, channels, 'a');

      final target = await switchToChannel(handle, channels[1]);

      expect(target, isNull);
      expect(handle.neighbors?.currentId, 'a');
      expect(session.detail.drama.id, 'zhibo:a');
    });
  });

  group('PlayerInputController 直播按键分流', () {
    test('左右键与上一集/下一集在直播下转成换台，不再 seek', () async {
      final store = await openStore();
      final player = FakePlayer();
      final a = _channel('a');
      final repository = _LiveRepository();
      final session = _session(repository, store, player, a);
      await pumpEventQueue();
      final steps = <int>[];
      final controller = PlayerInputController(
        session: () => session,
        scope: PlayerInputScope.video,
        onSwitchChannel: steps.add,
      );

      controller.invoke(PlayerInputAction.seekForward);
      controller.invoke(PlayerInputAction.seekBackward);
      controller.invoke(PlayerInputAction.nextEpisode);
      controller.invoke(PlayerInputAction.previousEpisode);
      await pumpEventQueue();

      expect(steps, [1, -1, 1, -1]);
    });

    test('点播不接管：seek 调用照旧走 playback', () async {
      final store = await openStore();
      final player = FakePlayer();
      final show = drama('vod', title: '点播剧');
      final repository = _LiveRepository(vodFor: {show.id});
      final session = PlaybackSession(
        repository: repository,
        store: store,
        detail: _vodDetail(show),
        player: player,
        index: 0,
      );
      addTearDown(() async {
        session.dispose();
        await pumpEventQueue();
      });
      await pumpEventQueue();
      final steps = <int>[];
      final controller = PlayerInputController(
        session: () => session,
        scope: PlayerInputScope.video,
        onSwitchChannel: steps.add,
      );

      controller.invoke(PlayerInputAction.seekForward);
      await pumpEventQueue();

      expect(steps, isEmpty, reason: '点播时左右键仍是快进快退');
    });
  });
}
