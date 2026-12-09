import 'package:duanju_app/source_modules.dart';
import 'package:flutter_test/flutter_test.dart';

ModuleIndexEntry entry(
  String id,
  String name, {
  bool adult = false,
  bool bundled = false,
  String version = '1.0.0',
}) => ModuleIndexEntry(
  id: id,
  name: name,
  version: version,
  adult: adult,
  bundled: bundled,
);

void main() {
  test('first-run download list only offers non-restricted sources', () {
    final candidates = firstRunModuleCandidates([
      entry('hongguo', '红果'),
      entry('restricted', '限制站', adult: true),
      entry('bundled', '内置站', bundled: true),
      entry('installed', '已装站'),
      entry('', '缺少标识'),
    ], {'installed'});

    expect([for (final item in candidates) item.id], ['hongguo']);
  });

  test('hongguo is checked by default', () {
    expect(
      defaultFirstRunSelection([
        entry('4kvm', '4K影视'),
        entry('hongguo', '红果短剧'),
      ]),
      {'hongguo'},
    );
    expect(defaultFirstRunSelection([entry('4kvm', '4K影视')]), isEmpty);
  });

  test('hongguo is recognized by name when the id differs', () {
    expect(isHongguoModule(entry('hg', '红果')), isTrue);
    expect(isHongguoModule(entry('hongguo', 'Other')), isTrue);
    expect(isHongguoModule(entry('4kvm', '4K影视')), isFalse);
  });
}
