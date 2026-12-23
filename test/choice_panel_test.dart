import 'package:buliao_app/core/app_language.dart';
import 'package:buliao_app/ui/app_scope.dart';
import 'package:buliao_app/ui/widgets/choice_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  setUp(() => applyLanguage('zh'));
  tearDown(() => applyLanguage('zh'));

  testWidgets('选择面板给不可用模块标出不可用', (tester) async {
    await tester.pumpWidget(
      AppScope(
        repository: FakeRepository(),
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showChoicePanel<String>(
                  context: context,
                  title: '全部站源',
                  options: const [
                    ChoiceOption('ok', '可用源'),
                    ChoiceOption('bad', '坏源', unavailable: true),
                  ],
                  selected: null,
                  grid: ChoiceGrid.sources,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('可用源'), findsOneWidget);
    expect(find.text('坏源'), findsOneWidget);
    expect(find.text('不可用'), findsOneWidget);
  });
}
