import 'package:duanju_app/search_aggregate.dart';
import 'package:flutter_test/flutter_test.dart';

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
    expect(
      aggregateTitleKey('庆余年第二季'),
      isNot(aggregateTitleKey('庆余年之风起沧州')),
    );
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
}
