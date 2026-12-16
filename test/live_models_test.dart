import 'package:buliao_app/features/live/live_neighbors.dart';
import 'package:buliao_app/core/models.dart';
import 'package:flutter_test/flutter_test.dart';

LiveChannel _channel(String id, {String source = 'zhibo'}) =>
    LiveChannel(id: id, dramaId: '$source:$id', source: source, name: '频道 $id');

void main() {
  group('LiveChannel', () {
    test('缺 dramaId 时按 source:id 兜底', () {
      final channel = LiveChannel.fromJson(const {
        'id': 'live_1',
        'name': 'CCTV-1',
      }, source: 'zhibo');
      expect(channel.dramaId, 'zhibo:live_1');
      expect(channel.drama.id, 'zhibo:live_1');
      expect(channel.drama.source, 'zhibo');
      expect(channel.epg, isTrue);
    });

    test('保留模块给的 dramaId 并解析 epg/lines', () {
      final channel = LiveChannel.fromJson(const {
        'id': 'live_2',
        'dramaId': 'zhibo:live_2',
        'name': 'CCTV-2',
        'lines': 3,
        'epg': false,
        'number': '2',
      }, source: 'zhibo');
      expect(channel.dramaId, 'zhibo:live_2');
      expect(channel.lines, 3);
      expect(channel.epg, isFalse);
      expect(channel.numericNumber, 2);
    });

    test('lines 缺省或非法时按 1 处理', () {
      expect(
        LiveChannel.fromJson(const {'id': 'a', 'name': 'a'}, source: 's').lines,
        1,
      );
      expect(
        LiveChannel.fromJson(const {
          'id': 'a',
          'name': 'a',
          'lines': 0,
        }, source: 's').lines,
        1,
      );
    });
  });

  group('LiveProgram', () {
    final start = DateTime(2026, 12, 12, 19);
    final end = start.add(const Duration(minutes: 30));
    final program = LiveProgram(start: start, end: end, title: '新闻联播');

    test('contains 半开区间', () {
      expect(program.contains(start), isTrue);
      expect(program.contains(end), isFalse);
      expect(
        program.contains(start.subtract(const Duration(seconds: 1))),
        isFalse,
      );
      expect(program.contains(end.add(const Duration(seconds: 1))), isFalse);
    });

    test('progressAt 夹在 0~1', () {
      expect(program.progressAt(start), 0);
      expect(
        program.progressAt(start.add(const Duration(minutes: 15))),
        closeTo(.5, 1e-9),
      );
      expect(program.progressAt(end), 1);
      expect(program.progressAt(end.add(const Duration(hours: 1))), 1);
    });

    test('fromJson 丢弃时间倒挂与空标题', () {
      expect(
        LiveProgram.fromJson(const {'start': 3000, 'end': 2000, 'title': 'x'}),
        isNull,
      );
      expect(
        LiveProgram.fromJson(const {'start': 1000, 'end': 2000, 'title': '  '}),
        isNull,
      );
      expect(
        LiveProgram.fromJson(const {'start': 0, 'end': 2000, 'title': 'x'}),
        isNull,
      );
      final ok = LiveProgram.fromJson(const {
        'start': 1000,
        'end': 2000,
        'title': ' 新闻 ',
        'description': ' 简介 ',
      });
      expect(ok, isNotNull);
      expect(ok!.title, '新闻');
      expect(ok.description, '简介');
      expect(ok.start.millisecondsSinceEpoch, 1000);
    });
  });

  group('LiveWindow', () {
    test('空数据为空窗口', () {
      expect(LiveWindow.fromJson(null).empty, isTrue);
      expect(LiveWindow.fromJson(const {}).empty, isTrue);
      final window = LiveWindow.fromJson(const {
        'now': {'start': 1, 'end': 2, 'title': 'a'},
        'next': {'start': 2, 'end': 3, 'title': 'b'},
      });
      expect(window.empty, isFalse);
      expect(window.now?.title, 'a');
      expect(window.next?.title, 'b');
    });
  });

  group('LiveNeighbors', () {
    final channels = [_channel('a'), _channel('b'), _channel('c')];

    test('按当前频道取上下邻', () {
      final middle = LiveNeighbors(channels, currentId: 'b');
      expect(middle.previous?.id, 'a');
      expect(middle.next?.id, 'c');
      expect(middle.hasNext, isTrue);
      expect(middle.hasPrevious, isTrue);
    });

    test('边界返回 null', () {
      final first = LiveNeighbors(channels, currentId: 'a');
      expect(first.previous, isNull);
      expect(first.step(-1), isNull);
      final last = LiveNeighbors(channels, currentId: 'c');
      expect(last.next, isNull);
      expect(last.step(1), isNull);
    });

    test('withCurrent 保留顺序、换当前', () {
      final moved = LiveNeighbors(channels, currentId: 'a').withCurrent('b');
      expect(moved.currentId, 'b');
      expect(moved.previous?.id, 'a');
      expect(moved.next?.id, 'c');
      expect(moved.channels, same(channels));
    });

    test('当前频道不在列表时 index 为 -1、邻为空', () {
      final missing = LiveNeighbors(channels, currentId: 'zz');
      expect(missing.index, -1);
      expect(missing.next, isNull);
      expect(missing.previous, isNull);
    });
  });
}
