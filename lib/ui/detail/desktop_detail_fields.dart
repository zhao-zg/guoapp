part of 'desktop_detail.dart';

class DetailField extends StatelessWidget {
  const DetailField({
    super.key,
    required this.value,
    required this.child,
    this.top = 0,
    this.wave,
  });

  final Object value;
  final Widget? child;
  final double top;
  final int? wave;

  @override
  Widget build(BuildContext context) {
    final field = AnimatedSize(
      duration: Motion.of(context, Motion.medium),
      curve: Motion.standard,
      alignment: AlignmentDirectional.topStart,
      child: FadeSwitcher(
        duration: Motion.short,
        alignment: AlignmentDirectional.topStart,
        child: child == null
            ? const SizedBox.shrink()
            : Padding(
                key: ValueKey(value),
                padding: EdgeInsets.only(top: top),
                child: child,
              ),
      ),
    );
    return wave == null ? field : StaggerWave(wave: wave!, child: field);
  }
}

abstract final class DetailMetadata {
  static List<String> tags(Drama drama) => {
    for (final value in drama.tags)
      if (normalizedSearchText(value).isNotEmpty) value.trim(),
  }.take(12).toList();

  static Object summaryKey(Drama drama) =>
      (drama.source, drama.category, drama.score, drama.vipStatus);

  static Widget summary(BuildContext context, Drama drama) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final parts = [
      SourceSite.byId(drama.source).name,
      if (drama.category.isNotEmpty) drama.category,
      if (drama.source == 'huangdou')
        drama.vipStatus == null
            ? tr('VIP 状态待补齐')
            : drama.vip
            ? tr('VIP 内容')
            : tr('免费内容'),
    ];
    final sepColor = colors.onSurface.withValues(alpha: dark ? .28 : .26);
    final baseStyle = AppTheme.cjkTextStyle.copyWith(
      fontSize: 12.5,
      height: 1.4,
      leadingDistribution: TextLeadingDistribution.even,
      color: dark
          ? colors.onSurface.withValues(alpha: .78)
          : colors.onSurfaceVariant,
      fontFeatures: _tabularFigures,
    );

    InlineSpan separator() => WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7),
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: sepColor,
            shape: const CircleBorder(),
          ),
          child: const SizedBox.square(dimension: 2.5),
        ),
      ),
    );

    final spans = <InlineSpan>[];
    var needsSep = false;

    if (drama.vip) {
      spans.add(
        const WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(padding: EdgeInsets.only(right: 8), child: VipBadge()),
        ),
      );
    }

    if (drama.score.isNotEmpty) {
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.only(right: 3),
            child: Icon(
              Icons.star_rounded,
              size: 14.5,
              color: dark ? const Color(0xFFE2C07D) : const Color(0xFFD08700),
            ),
          ),
        ),
      );
      spans.add(
        TextSpan(
          text: drama.score,
          style: baseStyle.copyWith(
            fontWeight: FontWeight.w600,
            color: dark ? const Color(0xFFE2C07D) : const Color(0xFFB87400),
          ),
        ),
      );
      needsSep = true;
    }

    for (final part in parts) {
      if (needsSep) spans.add(separator());
      spans.add(TextSpan(text: part));
      needsSep = true;
    }

    return Text.rich(
      TextSpan(style: baseStyle, children: spans),
      strutStyle: StrutStyle(
        fontFamily: baseStyle.fontFamily,
        fontFamilyFallback: baseStyle.fontFamilyFallback,
        fontSize: 12.5,
        height: 1.4,
        leadingDistribution: TextLeadingDistribution.even,
        forceStrutHeight: true,
      ),
    );
  }

  static Widget? stats(BuildContext context, Drama drama) {
    final stats = [
      if (drama.onlineDate.isNotEmpty) tr('{0} 上线', [drama.onlineDate]),
      if (drama.views.isNotEmpty && drama.views != '0')
        tr('播放 {0}', [drama.views]),
    ];
    if (stats.isEmpty) return null;
    final colors = Theme.of(context).colorScheme;
    return Text(
      stats.join(' · '),
      style: TextStyle(
        fontSize: 12,
        color: colors.onSurfaceVariant,
        fontFeatures: _tabularFigures,
      ),
    );
  }
}
