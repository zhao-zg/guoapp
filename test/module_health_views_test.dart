import 'dart:async';

import 'package:buliao_app/core/app_language.dart';
import 'package:buliao_app/features/sources/module_probe.dart';
import 'package:buliao_app/features/sources/source_modules.dart';
import 'package:buliao_app/ui/app_scope.dart';
import 'package:buliao_app/ui/modules/module_health_views.dart';
import 'package:buliao_app/ui/modules/modules_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/source_fixture.dart';

class _HealthPageRepository extends FakeRepository {
  final requests = <({bool deep, Completer<ModuleProbeResult> result})>[];

  @override
  Future<List<SourceModule>> modules() async => const [
    SourceModule(id: 'hongguo', name: '红果', installed: true),
  ];

  @override
  Future<ModuleStore> moduleIndex({String indexUrl = ''}) async =>
      const ModuleStore([]);

  @override
  Future<ModuleProbeResult> probeModule(String source, {bool deep = false}) {
    final result = Completer<ModuleProbeResult>();
    requests.add((deep: deep, result: result));
    return result.future;
  }
}

void main() {
  setUp(() {
    applyLanguage('zh');
    installSourceFixture();
  });
  tearDown(() => applyLanguage('zh'));

  testWidgets('后台补测没有跑马灯，手动检测仅展示静态进度', (tester) async {
    final store = await openStore();
    final repo = _HealthPageRepository();
    await tester.pumpWidget(
      AppScope(
        repository: repo,
        formFactor: FormFactor.phone,
        child: MaterialApp(home: ModulesPage(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    expect(repo.requests, hasLength(1));
    expect(repo.requests.single.deep, isFalse);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byType(ModuleHealthProgress), findsNothing);

    repo.requests.single.result.complete(
      const ModuleProbeResult(
        source: 'hongguo',
        state: ModuleProbeState.ok,
        items: 12,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('可用（12 项）'), findsOneWidget);
    await tester.tap(find.byTooltip('检测站源可用性'));
    await tester.pumpAndSettle();
    expect(repo.requests, hasLength(2));
    expect(repo.requests.last.deep, isTrue);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byType(ModuleHealthProgress), findsOneWidget);
    expect(find.text('检查中 0/1'), findsOneWidget);
    expect(find.textContaining('可用（12 项）'), findsOneWidget);
    repo.requests.last.result.complete(
      const ModuleProbeResult(
        source: 'hongguo',
        state: ModuleProbeState.ok,
        items: 20,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ModuleHealthProgress), findsNothing);
    expect(find.textContaining('可用（20 项）'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
