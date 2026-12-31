import 'package:buliao_app/core/app_language.dart';
import 'package:buliao_app/ui/app_scope.dart';
import 'package:buliao_app/ui/widgets/choice_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

Widget _host(Widget Function(BuildContext) builder) => AppScope(
  repository: FakeRepository(),
  formFactor: FormFactor.phone,
  child: MaterialApp(
    home: Scaffold(body: Builder(builder: builder)),
  ),
);

void main() {
  setUp(() => applyLanguage('zh'));
  tearDown(() => applyLanguage('zh'));

  testWidgets('选择面板给待复检模块标出待复检', (tester) async {
    await tester.pumpWidget(
      _host(
        (context) => TextButton(
          onPressed: () => showChoicePanel<String>(
            context: context,
            title: '全部站源',
            options: const [
              ChoiceOption('ok', '可用源'),
              ChoiceOption('bad', '待复检源', needsRecheck: true),
            ],
            selected: null,
            grid: ChoiceGrid.sources,
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('可用源'), findsOneWidget);
    expect(find.text('待复检源'), findsOneWidget);
    expect(find.text('待复检'), findsOneWidget);
  });

  testWidgets('选择面板在后台检测结果更新后刷新待复检标记', (tester) async {
    final revision = ValueNotifier<int>(0);
    addTearDown(revision.dispose);
    await tester.pumpWidget(
      _host(
        (context) => TextButton(
          onPressed: () => showChoicePanel<String>(
            context: context,
            title: '全部站源',
            optionsBuilder: () => [
              const ChoiceOption('ok', '可用源'),
              ChoiceOption('bad', '待复检源', needsRecheck: revision.value > 0),
            ],
            rebuild: revision,
            selected: null,
            grid: ChoiceGrid.sources,
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('待复检'), findsNothing);
    revision.value = 1;
    await tester.pumpAndSettle();
    expect(find.text('待复检'), findsOneWidget);
  });
}
