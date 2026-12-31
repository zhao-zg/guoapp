import 'dart:async';

import 'package:buliao_app/core/app_language.dart';
import 'package:buliao_app/features/bridge/core_bridge.dart';
import 'package:buliao_app/features/sources/module_health_runner.dart';
import 'package:buliao_app/features/sources/module_probe.dart';
import 'package:buliao_app/features/storage/local_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class _ProbeRepository extends FakeRepository {
  final calls = <String>[];
  final deepCalls = <String>[];
  final responses = <String, Future<ModuleProbeResult> Function()>{};

  @override
  Future<ModuleProbeResult> probeModule(String source, {bool deep = false}) {
    calls.add(source);
    if (deep) deepCalls.add(source);
    final handler = responses[source];
    if (handler == null) {
      return Future.value(
        ModuleProbeResult(source: source, state: ModuleProbeState.ok, items: 3),
      );
    }
    return handler();
  }
}

void main() {
  setUp(() => applyLanguage('zh'));
  tearDown(() => applyLanguage('zh'));

  test('自动检测只测缺失或过期的记录，强制检测全部重测', () async {
    final store = await openStore();
    final repository = _ProbeRepository();
    final now = DateTime(2026, 12, 23, 12);
    await store.setModuleHealth(
      'fresh',
      ModuleHealth(
        state: ModuleProbeState.ok,
        checkedAt: now.subtract(const Duration(hours: 1)),
        items: 1,
      ),
    );
    final runner = ModuleHealthRunner(
      repository: repository,
      store: store,
      now: () => now,
    );
    addTearDown(runner.dispose);

    final probed = await runner.run(['fresh', 'missing', 'missing']);
    expect(probed, 1);
    expect(repository.calls, ['missing']);
    expect(repository.deepCalls, isEmpty);
    expect(store.moduleHealth['missing']!.state, ModuleProbeState.ok);
    expect(store.moduleHealth['missing']!.items, 3);

    repository.calls.clear();
    final forced = await runner.run(['fresh', 'missing'], force: true);
    expect(forced, 2);
    expect(repository.calls.toSet(), {'fresh', 'missing'});
    expect(repository.deepCalls.toSet(), {'fresh', 'missing'});
  });

  test('自动检测有数量上限，探测失败会记录原因', () async {
    final store = await openStore();
    final repository = _ProbeRepository();
    repository.responses['boom'] = () async => throw AppFailure('站点维护中');
    final runner = ModuleHealthRunner(
      repository: repository,
      store: store,
      now: () => DateTime(2026, 12, 23),
    );
    addTearDown(runner.dispose);

    final probed = await runner.run(['a', 'boom', 'c', 'd'], limit: 2);
    expect(probed, 2);
    expect(repository.calls, ['a', 'boom']);
    final health = store.moduleHealth['boom']!;
    expect(health.state, ModuleProbeState.failed);
    expect(health.error, '站点维护中');
    expect(store.moduleHealth['c'], isNull);
  });

  test('未确认可用的模块五分钟后补测，恢复后更新为可用', () async {
    final store = await openStore();
    final repository = _ProbeRepository();
    var now = DateTime(2026, 12, 23, 12);
    for (final state in [ModuleProbeState.failed, ModuleProbeState.empty]) {
      await store.setModuleHealth(
        state.name,
        ModuleHealth(state: state, checkedAt: now),
      );
    }
    final runner = ModuleHealthRunner(
      repository: repository,
      store: store,
      now: () => now,
    );
    addTearDown(runner.dispose);
    const sources = ['failed', 'empty'];

    expect(await runner.run(sources), 0);
    now = now.add(const Duration(minutes: 5));
    expect(await runner.run(sources), 2);
    for (final source in sources) {
      expect(store.moduleHealth[source]!.state, ModuleProbeState.ok);
    }
  });

  test('检测记录在本地用户重新打开后仍保留', () async {
    final store = await openStore();
    await store.setModuleHealth(
      'demo',
      ModuleHealth(
        state: ModuleProbeState.ok,
        checkedAt: DateTime(2026, 12, 23),
        items: 4,
      ),
    );
    final restarted = await restartStore(store);
    final health = restarted.moduleHealth['demo'];
    expect(health, isNotNull);
    expect(health!.state, ModuleProbeState.ok);
    expect(health.items, 4);
  });

  test('并发检测时完成一个立即补下一个，不用等最慢的', () async {
    final store = await openStore();
    final repository = _ProbeRepository();
    // slow 挂起不放行：验证其它探测完成后会继续推进而不是空等。
    final gate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    repository.responses['slow'] = () async {
      await gate.future;
      return ModuleProbeResult(
        source: 'slow',
        state: ModuleProbeState.ok,
        items: 1,
      );
    };
    final runner = ModuleHealthRunner(
      repository: repository,
      store: store,
      now: () => DateTime(2026, 12, 23, 12),
      concurrency: 2,
      flushInterval: Duration.zero,
    );
    addTearDown(runner.dispose);

    final future = runner.run(['slow', 'a', 'b', 'c']);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    // slow 占住一个并发位，另一个应完成 a/b/c。
    expect(store.moduleHealth['a'], isNotNull);
    expect(store.moduleHealth['c'], isNotNull);
    expect(store.moduleHealth['slow'], isNull);
    gate.complete();
    expect(await future, 4);
    expect(store.moduleHealth['slow'], isNotNull);
  });

  test('关闭换源面板后仍保存已经开始的同一用户探测结果', () async {
    final store = await openStore();
    final repository = _ProbeRepository();
    final gate = Completer<ModuleProbeResult>();
    repository.responses['hongguo'] = () => gate.future;
    final runner = ModuleHealthRunner(
      repository: repository,
      store: store,
      concurrency: 1,
    );
    final pending = runner.run(['hongguo', 'later']);
    runner.dispose();
    gate.complete(
      const ModuleProbeResult(
        source: 'hongguo',
        state: ModuleProbeState.ok,
        items: 20,
      ),
    );
    await pending;
    expect(repository.calls, ['hongguo']);
    expect(store.moduleHealth['hongguo']!.state, ModuleProbeState.ok);
    expect(store.moduleHealth['later'], isNull);
  });

  test('前台成功发生在检测途中，旧检测失败不会回写待复检', () async {
    final store = await openStore();
    final repository = _ProbeRepository();
    final gate = Completer<ModuleProbeResult>();
    repository.responses['hongguo'] = () => gate.future;
    var now = DateTime(2026, 12, 31, 7);
    final runner = ModuleHealthRunner(
      repository: repository,
      store: store,
      now: () => now,
    );
    addTearDown(runner.dispose);
    final pending = runner.run(['hongguo']);
    now = now.add(const Duration(seconds: 5));
    await store.setModuleHealth(
      'hongguo',
      ModuleHealth(state: ModuleProbeState.ok, checkedAt: now, items: 20),
    );
    now = now.add(const Duration(seconds: 5));
    gate.complete(
      const ModuleProbeResult(
        source: 'hongguo',
        state: ModuleProbeState.failed,
        error: '检测超时',
      ),
    );
    await pending;
    expect(store.moduleHealth['hongguo']!.state, ModuleProbeState.ok);
    expect(store.moduleHealth['hongguo']!.items, 20);
  });
}
