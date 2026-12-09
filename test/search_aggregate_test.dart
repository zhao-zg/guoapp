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
}
