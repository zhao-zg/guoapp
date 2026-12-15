import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('BridgeAction 与共享夹具一致', () {
    final fixture =
        jsonDecode(File('test/fixtures/bridge/actions.json').readAsStringSync())
            as Map<String, dynamic>;
    final actions = (fixture['actions'] as Map<String, dynamic>).keys.toSet();
    final source = File(
      'lib/core/contracts/bridge_actions.dart',
    ).readAsStringSync();
    final declared = RegExp(
      r"static const String \w+ = '([A-Za-z0-9]+)';",
    ).allMatches(source).map((match) => match.group(1)!).toList();
    expect(declared.toSet().length, declared.length);
    expect(declared.toSet(), actions);
    for (final match in RegExp(
      r'BridgeAction\.([A-Za-z0-9]+)',
    ).allMatches(source)) {
      expect(actions, contains(match.group(1)));
    }
  });
}
