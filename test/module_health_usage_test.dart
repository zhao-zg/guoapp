import 'dart:convert';

import 'package:buliao_app/features/bridge/core_bridge.dart';
import 'package:buliao_app/features/sources/module_probe.dart';
import 'package:buliao_app/features/storage/local_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/source_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(installSourceFixture);

  test('红果真实目录成功立即修正旧的失败状态，缓存命中不会伪造新检测', () async {
    final store = await openStore();
    final old = DateTime(2026, 1, 1);
    await store.setModuleHealth(
      'hongguo',
      ModuleHealth(state: ModuleProbeState.failed, checkedAt: old),
    );
    var live = false;
    final repository = NativeRepository(
      nativeRequest: (body) async {
        expect(jsonDecode(body)['action'], 'catalog');
        return {
          'ok': true,
          'data': {
            'items': [drama('fixture').toJson()],
            'fresh': true,
            if (live) 'verifiedItems': 1,
          },
        };
      },
    )..access = store;

    await repository.catalog('hongguo');
    await store.flush();
    expect(store.moduleHealth['hongguo']!.state, ModuleProbeState.failed);
    live = true;
    await repository.catalog('hongguo', force: true);
    await store.flush();
    final health = store.moduleHealth['hongguo']!;
    expect(health.state, ModuleProbeState.ok);
    expect(health.items, 1);
    expect(health.checkedAt.isAfter(old), isTrue);
  });

  test('推荐成功也能证明站源可用，不记录无痕浏览证据', () async {
    final store = await openStore();
    final repository = NativeRepository(
      nativeRequest: (body) async {
        expect(jsonDecode(body)['action'], 'recommendations');
        return {
          'ok': true,
          'data': {
            'items': [drama('fixture').toJson()],
            'verifiedItems': 1,
          },
        };
      },
    )..access = store;
    await store.setIncognitoBrowse('all');
    await repository.recommendations('hongguo', 'all', force: true);
    await store.flush();
    expect(store.moduleHealth['hongguo'], isNull);
    await store.setIncognitoBrowse('off');
    await repository.recommendations('hongguo', 'all', force: true);
    await store.flush();
    expect(store.moduleHealth['hongguo']!.state, ModuleProbeState.ok);
  });

  test('较早开始的失败检测不能覆盖后来成功的目录访问', () async {
    final store = await openStore();
    final earlier = DateTime(2026, 12, 31, 7);
    final later = earlier.add(const Duration(seconds: 3));
    await store.setModuleHealth(
      'hongguo',
      ModuleHealth(state: ModuleProbeState.ok, checkedAt: later, items: 20),
    );
    await store.setModuleHealthBatch({
      'hongguo': ModuleHealth(
        state: ModuleProbeState.failed,
        checkedAt: earlier,
        error: '检测超时',
      ),
    });
    expect(store.moduleHealth['hongguo']!.state, ModuleProbeState.ok);
    expect(store.moduleHealth['hongguo']!.items, 20);
  });
}
