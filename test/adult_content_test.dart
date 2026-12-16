import 'package:buliao_app/core/models.dart';
import 'package:buliao_app/features/storage/local_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/source_fixture.dart';

void main() {
  setUp(() {
    SourceSite.install(const [
      SourceSite('hongguo', '红果', '', seasons: true),
      SourceSite('adult1', '限制一', '', adult: true, seasons: true),
    ]);
  });

  tearDown(() {
    SourceSite.setShowAdult(false);
    installSourceFixture();
  });

  test('限制级默认关闭时隐藏模块与站源', () async {
    final store = await openStore();
    expect(store.adultContent, isFalse);
    expect([for (final site in store.sources) site.id], ['hongguo']);
    expect(SourceSite.isAvailable('adult1'), isTrue);
    expect(store.allowsSource('adult1'), isFalse);
    expect(SourceSite.isKnown('adult1'), isTrue);
    expect(SourceSite.isHidden('adult1'), isTrue);
    expect(SourceSite.isHidden('hongguo'), isFalse);
    await expectLater(store.setSource('adult1'), throwsA(isA<StateError>()));
  });

  test('开启后显示限制级，关闭后回退站源并隐藏记录', () async {
    final store = await openStore();
    await store.setAdultContent(true);
    expect(store.allowsSource('adult1'), isTrue);
    await store.setSource('adult1');
    expect(store.source, 'adult1');
    final adult = drama('a1', source: 'adult1');
    final normal = drama('n1');
    await store.toggleFavorite(adult);
    await store.toggleFavorite(normal);
    expect(store.favorites, hasLength(2));

    await store.setAdultContent(false);
    expect(store.source, 'hongguo');
    expect([for (final item in store.favorites) item.id], [normal.id]);
    expect(store.missingSourceRecords().follows, isEmpty);

    final restarted = await restartStore(store);
    expect(restarted.adultContent, isFalse);
    expect([for (final item in restarted.favorites) item.id], [normal.id]);

    await restarted.setAdultContent(true);
    expect([
      for (final item in restarted.favorites) item.id,
    ], contains(adult.id));
    expect(restarted.source, 'adult1');
  });
}
