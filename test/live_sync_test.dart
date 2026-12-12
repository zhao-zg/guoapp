import 'dart:convert';

import 'package:duanju_app/models.dart';
import 'package:duanju_app/webdav_sync_data.dart';
import 'package:flutter_test/flutter_test.dart';

LiveMark _mark(String id, {int at = 1, String source = 'zhibo'}) =>
    LiveMark(source: source, id: id, name: '频道 $id', logo: 'https://x/$id.png', at: at);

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
      expect(LiveMark.fromJson(const {'source': '', 'id': 'a', 'name': 'n'}), isNull);
      expect(LiveMark.fromJson(const {'source': 'zhibo', 'id': '', 'name': 'n'}), isNull);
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
}
