import 'package:flutter/material.dart';

import '../../core/app_language.dart';

class ContentRatingBadge extends StatelessWidget {
  const ContentRatingBadge({
    super.key,
    required this.adult,
    this.compact = false,
  });
  final bool adult;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 4 : 6,
        vertical: compact ? 1 : 2,
      ),
      decoration: BoxDecoration(
        color: adult ? colors.errorContainer : colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        adult ? tr('限制级') : tr('非限制级'),
        style: theme.textTheme.labelSmall?.copyWith(
          color: adult ? colors.onErrorContainer : colors.onSurfaceVariant,
          fontWeight: FontWeight.w600,
          fontSize: compact ? 10 : null,
        ),
      ),
    );
  }
}
