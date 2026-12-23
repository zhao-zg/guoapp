import '../../core/app_language.dart';
import '../../core/models.dart';

const moduleRequirementLogin = 'login';
const moduleRequirementSettings = 'settings';
const _moduleRequirementNames = [
  moduleRequirementLogin,
  moduleRequirementSettings,
];

/// 过滤索引里未知或非字符串的依赖值，并按固定顺序去重。
List<String> normalizeModuleRequirements(Iterable<Object?> raw) {
  final items = <String>{};
  for (final value in raw) {
    if (value is! String) continue;
    final name = value.trim().toLowerCase();
    if (_moduleRequirementNames.contains(name)) items.add(name);
  }
  return [
    for (final name in _moduleRequirementNames)
      if (items.contains(name)) name,
  ];
}

String moduleRequirementLabel(String requirement) => switch (requirement) {
  moduleRequirementLogin => tr('需登录'),
  moduleRequirementSettings => tr('需配置'),
  _ => requirement,
};

/// 已安装模块的静态依赖：声明了登录地址或设置项，还没联网探测就能判断。
List<String> moduleSiteRequirements(SourceSite site) => [
  if (site.loginUrl.isNotEmpty) moduleRequirementLogin,
  if (site.settings.isNotEmpty || site.settingSchema.isNotEmpty)
    moduleRequirementSettings,
];

enum ModuleProbeState { ok, empty, failed }

ModuleProbeState moduleProbeStateOf(String value) =>
    switch (value.trim().toLowerCase()) {
      'ok' => ModuleProbeState.ok,
      'empty' => ModuleProbeState.empty,
      _ => ModuleProbeState.failed,
    };

String moduleProbeStateName(ModuleProbeState state) => switch (state) {
  ModuleProbeState.ok => 'ok',
  ModuleProbeState.empty => 'empty',
  ModuleProbeState.failed => 'failed',
};

class ModuleProbeResult {
  const ModuleProbeResult({
    required this.source,
    required this.state,
    this.items = 0,
    this.error = '',
    this.elapsedMs = 0,
  });
  factory ModuleProbeResult.fromJson(Map<String, dynamic> json) =>
      ModuleProbeResult(
        source: json['source'] as String? ?? '',
        state: moduleProbeStateOf(json['state'] as String? ?? ''),
        items: (json['items'] as num?)?.toInt() ?? 0,
        error: json['error'] as String? ?? '',
        elapsedMs: (json['elapsedMs'] as num?)?.toInt() ?? 0,
      );
  final String source;
  final ModuleProbeState state;
  final int items;
  final String error;
  final int elapsedMs;
}

/// 一个站源最近一次可用性检测的结果，存在本地设置里。
class ModuleHealth {
  const ModuleHealth({
    required this.state,
    required this.checkedAt,
    this.items = 0,
    this.error = '',
  });
  factory ModuleHealth.fromJson(Map<String, dynamic> json) => ModuleHealth(
    state: moduleProbeStateOf(json['state'] as String? ?? ''),
    checkedAt:
        DateTime.tryParse(json['checkedAt'] as String? ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0),
    items: (json['items'] as num?)?.toInt() ?? 0,
    error: json['error'] as String? ?? '',
  );
  final ModuleProbeState state;
  final DateTime checkedAt;
  final int items;
  final String error;

  Map<String, Object?> toJson() => {
    'state': moduleProbeStateName(state),
    'checkedAt': checkedAt.toIso8601String(),
    if (items > 0) 'items': items,
    if (error.isNotEmpty) 'error': error,
  };
}

const moduleHealthMaxAge = Duration(hours: 12);

/// 已检测但没能确认可用：选择列表和卡片上统一标成「不可用」。
bool moduleHealthUnavailable(ModuleHealth? health) =>
    health != null && health.state != ModuleProbeState.ok;

bool moduleHealthIsStale(
  ModuleHealth? health,
  DateTime now, {
  Duration maxAge = moduleHealthMaxAge,
}) {
  if (health == null) return true;
  return now.difference(health.checkedAt) > maxAge;
}

String moduleHealthAge(DateTime checkedAt, DateTime now) {
  final diff = now.difference(checkedAt);
  if (diff.isNegative || diff.inMinutes < 1) return tr('刚刚');
  if (diff.inMinutes < 60) return tr('{0} 分钟前', [diff.inMinutes]);
  if (diff.inHours < 24) return tr('{0} 小时前', [diff.inHours]);
  return tr('{0} 天前', [diff.inDays]);
}

String moduleHealthSummary(ModuleHealth health, {required DateTime now}) {
  final age = moduleHealthAge(health.checkedAt, now);
  return switch (health.state) {
    ModuleProbeState.ok =>
      health.items > 0
          ? tr('可用（{0} 项）· {1}', [health.items, age])
          : tr('可用 · {0}', [age]),
    ModuleProbeState.empty => tr('未返回内容 · {0}', [age]),
    ModuleProbeState.failed => tr('检测失败：{0} · {1}', [
      health.error.isEmpty ? tr('未知原因') : health.error,
      age,
    ]),
  };
}

/// 探测错误只保留一行短文本，避免把整段堆栈存进设置或撑爆卡片。
String shortModuleProbeError(String error) {
  final text = error.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (text.length <= 160) return text;
  return '${text.substring(0, 160)}…';
}
