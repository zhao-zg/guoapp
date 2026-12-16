import 'package:buliao_app/core/models.dart';
import 'package:flutter_test/flutter_test.dart';

Drama _drama(String cover) =>
    Drama(id: 'hongguo:book-1', source: 'hongguo', title: '书', cover: cover);

void main() {
  test('re-signed cover keeps the known address', () {
    const known = 'https://p3.example.com/static/a~620.heic?sig=1&exp=1';
    const resigned = 'https://p3.example.com/static/a~620.heic?sig=2&exp=2';
    expect(_drama(known).merge(_drama(resigned)).cover, known);
  });

  test('different cover replaces the old one', () {
    const old = 'https://p3.example.com/static/a.jpg';
    const fresh = 'https://p3.example.com/static/b.jpg';
    expect(_drama(old).merge(_drama(fresh)).cover, fresh);
    expect(_drama('').merge(_drama(fresh)).cover, fresh);
    expect(_drama(old).merge(_drama('')).cover, old);
  });

  test('备注与画质缺省时保留旧值，有新值时采用新值', () {
    final old = Drama(
      id: 's:1',
      source: 's',
      title: '剧',
      remark: '更新至3集',
      quality: '4K',
    );
    final blank = Drama(id: 's:1', source: 's', title: '剧');
    final fresh = Drama(
      id: 's:1',
      source: 's',
      title: '剧',
      remark: '全12集',
      quality: '1080P',
    );
    expect(old.merge(blank).remark, '更新至3集');
    expect(old.merge(blank).quality, '4K');
    expect(old.merge(fresh).remark, '全12集');
    expect(old.merge(fresh).quality, '1080P');
  });
}
