import 'package:buliao_app/features/sources/source_modules.dart';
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
  test('first-run list keeps built-in sources and downloadable ones', () {
    final candidates = firstRunModuleCandidates(
      [
        entry('4kvm', '4K影视'),
        entry('bundled', '内置站', bundled: true),
        entry('restricted', '限制站', adult: true),
        entry('installed', '已装站'),
        entry('', '缺少标识'),
      ],
      {'installed', 'bundled'},
    );

    expect([for (final item in candidates) item.id], ['bundled', '4kvm']);
    expect(candidates.first.bundled, isTrue);
  });

  test('built-in sources are locked and checked by default', () {
    final builtin = entry('hongguo', '红果短剧', bundled: true);

    expect(isLockedFirstRunEntry(builtin), isTrue);
    expect(isLockedFirstRunEntry(entry('4kvm', '4K影视')), isFalse);
    // 红果已内置：默认勾选走内置逻辑，在线同名站源不额外默认勾选。
    expect(
      defaultFirstRunSelection([
        builtin,
        entry('4kvm', '4K影视'),
        entry('onlineHongguo', '红果'),
      ]),
      {'hongguo'},
    );
    expect(defaultFirstRunSelection([entry('4kvm', '4K影视')]), isEmpty);
  });
}
