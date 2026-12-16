import 'package:buliao_app/features/catalog/drama_quality.dart';
import 'package:buliao_app/core/models.dart';
import 'package:flutter_test/flutter_test.dart';

Drama _drama({
  String title = '剧名',
  String remark = '',
  String badge = '',
  String quality = '',
  List<String> tags = const [],
}) => Drama(
  id: 's:1',
  source: 's',
  title: title,
  remark: remark,
  badge: badge,
  quality: quality,
  tags: tags,
);

void main() {
  test('剧名里的 4K 与 2160P 识别为 4K', () {
    expect(qualityLabelOf(_drama(title: '流浪地球4K修复版')), '4K');
    expect(qualityLabelOf(_drama(title: '流浪地球 2160P')), '4K');
    expect(qualityLabelOf(_drama(title: '【４Ｋ】流浪地球')), '4K');
  });

  test('备注和标签里的画质也能识别', () {
    expect(qualityLabelOf(_drama(remark: 'HD国语')), '高清');
    expect(qualityLabelOf(_drama(tags: ['蓝光'])), '蓝光');
    expect(qualityLabelOf(_drama(remark: '1080P 高码率')), '1080P');
    expect(qualityLabelOf(_drama(title: '某剧', remark: '720P')), '720P');
  });

  test('集数与正片这类备注不会被当成画质', () {
    expect(qualityLabelOf(_drama(remark: '更新至67集')), '');
    expect(qualityLabelOf(_drama(remark: '第36集完结')), '');
    expect(qualityLabelOf(_drama(remark: '正片')), '');
    expect(qualityLabelOf(_drama(title: 'HDR演示片')), '');
  });

  test('模块显式给出的画质优先，并归一成标准写法', () {
    expect(qualityLabelOf(_drama(title: '流浪地球 1080P', quality: '4k')), '4K');
    expect(qualityLabelOf(_drama(quality: '杜比视界')), '杜比视界');
  });

  test('badge 已经是同一个画质词时不重复显示', () {
    expect(qualityLabelOf(_drama(title: '某剧4K', badge: '4K')), '');
    expect(qualityLabelOf(_drama(title: '某剧4K', badge: '热播')), '4K');
  });
}
