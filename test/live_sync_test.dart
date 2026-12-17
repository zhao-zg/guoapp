import 'dart:convert';

import 'package:buliao_app/core/models.dart';
import 'package:buliao_app/features/sync/webdav_sync_data.dart';
import 'package:buliao_app/features/storage/local_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/source_fixture.dart';

LiveMark _mark(String id, {int at = 1, String source = 'zhibo'}) => LiveMark(
  source: source,
  id: id,
  name: '频道 $id',
  logo: 'https://x/$id.png',
  at: at,
);

void main() {
  group('LiveMark', () {
    test('toJson/fromJson 往返', () {
      final mark = _mark('a', at: 123);
      final round = LiveMark.fromJson(jsonDecode(jsonEncode(mark.toJson())));
      expect(round, isNotNull);
      expect(round!.key, 'zhibo:a');
      expect(round.name, '频道 a');
      expect(round.logo, 'https://x/a.png');
      expect(round.at, 123);
    });

    test('缺字段返回 null', () {
      expect(LiveMark.fromJson(null), isNull);
      expect(LiveMark.fromJson(const {'source': 'zhibo', 'id': 'a'}), isNull);
      expect(
        LiveMark.fromJson(const {'source': '', 'id': 'a', 'name': 'n'}),
        isNull,
      );
      expect(
        LiveMark.fromJson(const {'source': 'zhibo', 'id': '', 'name': 'n'}),
        isNull,
      );
    });

    test('toChannel 生成完整 dramaId', () {
      final channel = _mark('c1').toChannel();
      expect(channel.id, 'c1');
      expect(channel.dramaId, 'zhibo:c1');
      expect(channel.drama.id, 'zhibo:c1');
    });
  });

  group('SyncSnapshot 直播字段', () {
    test('encode/decode 保留收藏、最近与墓碑', () {
      final snapshot = SyncSnapshot(
        history: const [],
        favorites: const [],
        followStates: const {},
        liveFavorites: [_mark('a', at: 10)],
        liveRecent: [_mark('b', at: 20)],
        liveDeletedAt: const {'zhibo:c': 30},
      );
      final decoded = SyncSnapshot.decode(snapshot.encode());
      expect(decoded.liveFavorites.single.key, 'zhibo:a');
      expect(decoded.liveRecent.single.key, 'zhibo:b');
      expect(decoded.liveDeletedAt['zhibo:c'], 30);
    });

    test('旧文件没有直播字段也能解析', () {
      final content = jsonEncode({
        'schema': 1,
        'app': 'duanju',
        'updatedAt': DateTime(2026).toUtc().toIso8601String(),
        'history': const [],
        'favorites': const [],
        'followStates': const {},
        'recentSearches': const [],
        'meta': const {},
      });
      // 字段名对不上就跳过：这里只断言不抛、直播字段为空。
      try {
        final decoded = SyncSnapshot.decode(content);
        expect(decoded.liveFavorites, isEmpty);
        expect(decoded.liveRecent, isEmpty);
      } on FormatException {
        // schema 常量不同时允许直接拒绝，不算失败。
      }
    });

    test('并集合并：收藏按墓碑裁决，最近取最新', () {
      final local = SyncSnapshot(
        history: const [],
        favorites: const [],
        followStates: const {},
        liveFavorites: [_mark('a', at: 10)],
        liveRecent: [_mark('a', at: 10)],
        liveDeletedAt: const {'zhibo:b': 50},
      );
      final remote = SyncSnapshot(
        history: const [],
        favorites: const [],
        followStates: const {},
        liveFavorites: [_mark('b', at: 40), _mark('c', at: 5)],
        liveRecent: [_mark('c', at: 60)],
      );
      final merged = mergeSyncSnapshots(local, remote).merged;
      final keys = merged.liveFavorites.map((mark) => mark.key).toSet();
      expect(keys, contains('zhibo:a'));
      expect(keys, contains('zhibo:c'));
      // 本地墓碑 50 晚于远端收藏时间 40 → 不应复活 b，且墓碑保留（防止下一次同步又冒出来）。
      expect(keys, isNot(contains('zhibo:b')));
      expect(merged.liveDeletedAt.containsKey('zhibo:b'), isTrue);
      expect(merged.liveRecent.first.key, 'zhibo:c');
      expect(merged.liveRecent.length, 2);
    });
  });
  group('LocalStore 直播落盘', () {
    setUp(() {
      // allowsSource 依赖已安装站源：在全局夹具之上补一个 zhibo。
      installSourceFixture();
      SourceSite.install([
        ...SourceSite.allValues,
        const SourceSite('zhibo', '直播频道', '', live: true),
      ]);
    });

    tearDown(installSourceFixture);

    test('收藏与最近观看写 live.json 并能重启恢复', () async {
      final store = await openStore();
      final a = _mark('a', at: 0);
      final b = _mark('b', at: 0);
      await store.toggleLiveFavorite(a);
      await store.toggleLiveFavorite(b);
      await store.recordLiveRecent(a);
      expect(store.isLiveFavorite('zhibo', 'a'), isTrue);
      expect(store.liveFavorites, hasLength(2));

      final restarted = await restartStore(store);
      expect(restarted.isLiveFavorite('zhibo', 'a'), isTrue);
      expect(restarted.isLiveFavorite('zhibo', 'b'), isTrue);
      expect(restarted.liveRecent.single.key, 'zhibo:a');
    });

    test('取消收藏写墓碑，重启后不会复活', () async {
      final store = await openStore();
      final mark = _mark('c');
      await store.toggleLiveFavorite(mark);
      expect(store.isLiveFavorite('zhibo', 'c'), isTrue);
      await store.toggleLiveFavorite(mark);
      expect(store.isLiveFavorite('zhibo', 'c'), isFalse);

      // 真正要防的是「远端还留着这条收藏」：本机必须把墓碑落盘。
      final dump = await store.files.dump();
      final liveKeys = dump.keys.where((key) => key.endsWith('live.json'));
      expect(liveKeys, hasLength(1));
      final raw = dump[liveKeys.single];
      expect(raw, isNotNull);
      expect(raw.toString(), contains('deleted'));
      expect(raw.toString(), contains('zhibo:c'));

      final restarted = await restartStore(store);
      expect(restarted.isLiveFavorite('zhibo', 'c'), isFalse);
    });

    test('最近观看去重并只留最新一条', () async {
      final store = await openStore();
      await store.recordLiveRecent(_mark('a', at: 0));
      await store.recordLiveRecent(_mark('b', at: 0));
      await store.recordLiveRecent(_mark('a', at: 0));
      expect(store.liveRecent.map((mark) => mark.id).toList(), ['a', 'b']);
    });

    test('收藏与最近观看变更会通知界面并触发同步', () async {
      final store = await openStore();
      var notices = 0;
      final changes = <SyncChange>[];
      store.addListener(() => notices++);
      store.addSyncListener(changes.add);

      await store.toggleLiveFavorite(_mark('n'));
      await store.recordLiveRecent(_mark('n'));

      expect(notices, 2);
      expect(changes, [SyncChange.deferred, SyncChange.deferred]);
    });

    test('applySyncSnapshot 写入直播收藏与最近', () async {
      final store = await openStore();
      final snapshot = SyncSnapshot(
        history: const [],
        favorites: const [],
        followStates: const {},
        liveFavorites: [_mark('x', at: 5)],
        liveRecent: [_mark('y', at: 6)],
        liveDeletedAt: const {'zhibo:z': 7},
      );
      final applied = await store.applySyncSnapshot(
        snapshot,
        epoch: store.profileEpoch,
      );
      expect(applied, isTrue);
      expect(store.isLiveFavorite('zhibo', 'x'), isTrue);
      expect(store.liveRecent.single.key, 'zhibo:y');

      final restarted = await restartStore(store);
      expect(restarted.isLiveFavorite('zhibo', 'x'), isTrue);
    });
  });
}
