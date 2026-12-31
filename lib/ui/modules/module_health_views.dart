import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../../features/sources/module_probe.dart';

/// 模块静态依赖标记：需登录、需配置。在在线仓库与首次启动选择列表里提前提示。
class ModuleRequirementBadges extends StatelessWidget {
  const ModuleRequirementBadges({
    super.key,
    required this.requirements,
    this.compact = true,
  });
  final List<String> requirements;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final requirement in requirements)
          Container(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 5 : 7,
              vertical: compact ? 1 : 2,
            ),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              moduleRequirementLabel(requirement),
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
                fontSize: compact ? 10 : null,
              ),
            ),
          ),
      ],
    );
  }
}

/// 已安装模块的可用性状态行：检测中、尚未检测、可用、无内容、失败与检测时间。
class ModuleHealthStatus extends StatelessWidget {
  const ModuleHealthStatus({
    super.key,
    required this.health,
    required this.probing,
    this.now,
  });
  final ModuleHealth? health;
  final bool probing;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final value = health;
    final String text;
    final Color color;
    if (probing && value == null) {
      text = tr('正在检测可用性…');
      color = colors.onSurfaceVariant;
    } else if (value == null) {
      text = tr('尚未检测可用性');
      color = colors.onSurfaceVariant;
    } else {
      text = moduleHealthSummary(value, now: now ?? DateTime.now());
      color = value.state == ModuleProbeState.failed
          ? colors.error
          : colors.onSurfaceVariant;
    }
    return Text(
      text,
      style: theme.textTheme.bodySmall?.copyWith(color: color, height: 1.35),
    );
  }
}

/// 只在用户主动检测时显示一个静态计数，后台补测不打扰浏览。
class ModuleHealthProgress extends StatelessWidget {
  const ModuleHealthProgress({
    super.key,
    required this.done,
    required this.total,
  });

  final int done;
  final int total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Text(
          tr('检查中 {0}/{1}', [done, total]),
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
