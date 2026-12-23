import 'dart:convert';

import 'package:buliao_app/core/app_language.dart';
import 'package:buliao_app/core/models.dart';
import 'package:buliao_app/features/sources/module_probe.dart';
import 'package:buliao_app/features/sources/source_modules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => applyLanguage('zh'));
  tearDown(() => applyLanguage('zh'));

  test('模块索引解析并归一化依赖标记', () {
    final entry = ModuleIndexEntry.fromJson({
      'id': 'demo',
      'name': 'Demo',
      'version': '1.0.0',
      'requirements': ['settings', 'bogus', 'login', 'login', 3],
    });
    expect(entry.requirements, ['login', 'settings']);
    final none = ModuleIndexEntry.fromJson({
      'id': 'x',
      'name': 'X',
      'requirements': 'login',
    });
    expect(none.requirements, isEmpty);
  });

  test('可用性检测结果与本地记录可序列化', () {
    final health = ModuleHealth(
      state: ModuleProbeState.ok,
      checkedAt: DateTime(2026, 12, 23, 10, 30),
      items: 12,
    );
    final decoded = ModuleHealth.fromJson(
      jsonDecode(jsonEncode(health.toJson())) as Map<String, dynamic>,
    );
    expect(decoded.state, ModuleProbeState.ok);
    expect(decoded.checkedAt, health.checkedAt);
    expect(decoded.items, 12);
    expect(decoded.error, '');

    final failed = ModuleProbeResult.fromJson({
      'source': 's',
      'state': 'failed',
      'error': '超时',
      'elapsedMs': 1200,
    });
    expect(failed.source, 's');
    expect(failed.state, ModuleProbeState.failed);
    expect(failed.error, '超时');
    expect(failed.elapsedMs, 1200);
  });

  test('过期判断与状态文案', () {
    final now = DateTime(2026, 12, 23, 12);
    expect(moduleHealthIsStale(null, now), isTrue);
    final fresh = ModuleHealth(
      state: ModuleProbeState.ok,
      checkedAt: now.subtract(const Duration(hours: 2)),
      items: 5,
    );
    expect(moduleHealthIsStale(fresh, now), isFalse);
    expect(
      moduleHealthIsStale(fresh, now, maxAge: const Duration(hours: 1)),
      isTrue,
    );
    expect(moduleHealthSummary(fresh, now: now), '可用（5 项）· 2 小时前');
    expect(
      moduleHealthSummary(
        ModuleHealth(
          state: ModuleProbeState.empty,
          checkedAt: now.subtract(const Duration(minutes: 5)),
        ),
        now: now,
      ),
      '未返回内容 · 5 分钟前',
    );
    expect(
      moduleHealthSummary(
        ModuleHealth(
          state: ModuleProbeState.failed,
          checkedAt: now,
          error: 'HTTP 403',
        ),
        now: now,
      ),
      '检测失败：HTTP 403 · 刚刚',
    );
    expect(moduleHealthUnavailable(null), isFalse);
    expect(moduleHealthUnavailable(fresh), isFalse);
    for (final state in [ModuleProbeState.empty, ModuleProbeState.failed]) {
      expect(
        moduleHealthUnavailable(ModuleHealth(state: state, checkedAt: now)),
        isTrue,
      );
    }
  });

  test('站源静态依赖与错误压缩', () {
    const login = SourceSite(
      'demo',
      'Demo',
      '',
      loginUrl: 'https://x.example/login',
    );
    expect(moduleSiteRequirements(login), ['login']);
    const settings = SourceSite('demo', 'Demo', '', settings: {'baseUrl': 'x'});
    expect(moduleSiteRequirements(settings), ['settings']);
    const plain = SourceSite('demo', 'Demo', '');
    expect(moduleSiteRequirements(plain), isEmpty);
    expect(moduleRequirementLabel('login'), '需登录');
    expect(moduleRequirementLabel('settings'), '需配置');
    expect(
      shortModuleProbeError('a\n\n b${'x' * 200}').length,
      lessThanOrEqualTo(161),
    );
  });
}
