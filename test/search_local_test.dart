import 'package:buliao_app/features/sources/search_local.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('本机联想按开头优先，其次包含，同名只留先到的', () {
    final library = LocalLibrary()..addAll(['庆余年 第二季', '庆余年', '赘婿', '赘婿与庆余年']);

    final match = library.match('庆余年');
    expect(match.prefix, ['庆余年 第二季']);
    expect(match.contains, ['赘婿与庆余年']);
  });

  test('本机联想跳过空标题、完全相同的输入和重复项', () {
    final library = LocalLibrary()..addAll(['  ', '霸总', '霸总', '霸总的替身新娘']);

    final match = library.match('霸总');
    expect(match.prefix, ['霸总的替身新娘']);
    expect(match.contains, isEmpty);
    expect(LocalLibrary().match('任意'), isNotNull);
    expect(LocalLibrary().match('任意').isEmpty, isTrue);
    expect(LocalLibrary().match('  ').isEmpty, isTrue);
  });

  test('全角与标点在联想匹配时归一', () {
    final library = LocalLibrary()..add('【４Ｋ】流浪地球 ２');
    expect(library.match('4k').prefix, ['【４Ｋ】流浪地球 ２']);
  });

  test('合并时本机开头匹配在前，站点联想居中，本机包含匹配在后', () {
    final merged = composeSuggestions(
      '庆余年',
      remote: ['庆余年 第二季', '庆余年之风起沧州'],
      local: const LocalSuggestions(
        prefix: ['庆余年之帝王业'],
        contains: ['赘婿 庆余年联动'],
      ),
    );
    expect(merged, ['庆余年之帝王业', '庆余年 第二季', '庆余年之风起沧州', '赘婿 庆余年联动']);
  });

  test('合并时按归一化去重、跳过与输入相同的词并封顶', () {
    final merged = composeSuggestions(
      '庆余年',
      remote: ['庆余年', '庆余年 第二季', '庆余年第二季'],
      local: const LocalSuggestions(prefix: ['庆余年·第二季', '庆余年之风起沧州']),
      limit: 3,
    );
    expect(merged, ['庆余年·第二季', '庆余年之风起沧州']);
  });

  test('空输入不产生联想词', () {
    expect(composeSuggestions(' '), isEmpty);
    expect(composeSuggestions('', remote: ['a']), isEmpty);
  });
}
