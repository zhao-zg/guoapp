part of 'detail_page.dart';

extension _DetailPageHeader on _DetailPageState {
  Widget _cover(Drama drama, _Metrics m, {double? width}) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(m.coverRadius),
      boxShadow: const [
        BoxShadow(
          color: Color(0x4D000000),
          blurRadius: 26,
          offset: Offset(0, 10),
        ),
      ],
    ),
    child: SizedBox.fromSize(
      size: width == null ? m.cover : Size(width, width * 1.5),
      child: DramaCover(
        drama: drama,
        radius: m.coverRadius,
        details: m != _phone || drama.vip || drama.badge.isNotEmpty,
      ),
    ),
  );

  Widget _headline(
    DramaDetails details,
    _Metrics m, {
    double spacing = 8,
    List<Widget> trailing = const [],
  }) {
    final drama = details.drama;
    TextStyle sub(double size) => TextStyle(
      fontSize: size,
      height: 1.5,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    final hasStatus =
        drama.releaseStatus.isNotEmpty && drama.releaseStatus != 'unknown';
    final meta = [
      SourceSite.byId(drama.source).name,
      if (details.live)
        tr('直播')
      else if (drama.episodes > 0)
        tr('共 {0} 集', [drama.episodes]),
      if (m == _desktop && drama.category.isNotEmpty) drama.category,
      if (m != _phone && hasStatus) drama.releaseLabel,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: spacing,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              drama.title,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: m.title,
                fontWeight: FontWeight.w800,
                height: 1.3,
              ),
            ),
            TranslatedText(
              drama.title,
              builder: (translation) => Padding(
                padding: EdgeInsets.only(top: spacing),
                child: Text(
                  translation,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: sub(m.meta),
                ),
              ),
            ),
          ],
        ),
        if (m != _pad) ...[
          if (m == _phone) Text(meta.join(' · '), style: sub(m.meta)),
          if (m == _desktop ||
              hasStatus ||
              drama.score.isNotEmpty ||
              drama.category.isNotEmpty)
            Wrap(
              spacing: m == _phone ? 10 : 14,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (drama.score.isNotEmpty)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: [
                      const Icon(
                        Icons.star_rounded,
                        size: 20,
                        color: Color(0xFFF5AF2B),
                      ),
                      Text(
                        drama.score,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                if (m == _desktop)
                  Text(meta.join(' · '), style: sub(m.meta))
                else ...[
                  if (drama.category.isNotEmpty)
                    Text(drama.category, style: sub(m.meta)),
                  if (hasStatus) Text(drama.releaseLabel, style: sub(m.meta)),
                ],
              ],
            ),
        ] else ...[
          Text(meta.join(' · '), style: sub(m.meta)),
          if (drama.score.isNotEmpty)
            Text(tr('评分 {0}', [drama.score]), style: sub(m.meta)),
          if (drama.category.isNotEmpty)
            Text(drama.category, style: sub(m.meta)),
        ],
        if (drama.source == 'huangdou')
          Text(
            drama.vipStatus == null
                ? tr('VIP 状态待补齐')
                : drama.vip
                ? tr('VIP 内容')
                : tr('免费内容'),
            style: sub(m.tag),
          ),
        ...trailing,
      ],
    );
  }

  Widget _followingHeadline(DramaDetails details, _Metrics m, double top) =>
      ConstrainedBox(
        constraints: BoxConstraints(minHeight: m.cover.height - top),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _headline(details, m, spacing: m == _phone ? 6 : 8),
            Padding(
              padding: EdgeInsets.only(top: m == _phone ? 8 : 12),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [..._followActions(details.drama, m)],
              ),
            ),
          ],
        ),
      );

  bool _canSwitch(Drama drama) =>
      drama.source.isNotEmpty &&
      widget.store.sources.any(
        (site) => site.available && site.id != drama.source,
      );

  Widget _switchButton(_Metrics m) => FocusRing(
    radius: m.follow / 2,
    child: OutlinedButton.icon(
      onPressed: () => unawaited(_switchSource()),
      icon: Icon(Icons.swap_horiz_rounded, size: m.follow * 0.45),
      label: Text(tr('换源')),
      style: OutlinedButton.styleFrom(
        minimumSize: Size(0, m.follow),
        padding: EdgeInsets.fromLTRB(m.follow / 4, 0, m.follow * 0.35, 0),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(m.follow / 2),
        ),
        textStyle: TextStyle(
          fontSize: m.follow >= 44 ? 15 : 14,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );

  Widget? _stats(Drama drama, _Metrics m) {
    final stats = [
      if (drama.onlineDate.isNotEmpty) tr('{0} 上线', [drama.onlineDate]),
      if (drama.views.isNotEmpty && drama.views != '0')
        tr('播放 {0}', [drama.views]),
    ];
    if (stats.isEmpty) return null;
    return Text(
      stats.join(' · '),
      style: TextStyle(
        fontSize: m.note,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }

  Widget? _tags(Drama drama, _Metrics m) {
    if (drama.tags.isEmpty) return null;
    final colors = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final tag in drama.tags.take(12))
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              child: TranslatedText(
                tag,
                builder: (translation) => Text(
                  '$tag · $translation',
                  style: TextStyle(fontSize: m.tag),
                ),
                placeholder: Text(tag, style: TextStyle(fontSize: m.tag)),
              ),
            ),
          ),
      ],
    );
  }

  Widget _description(Drama drama, _Metrics m) {
    final colors = Theme.of(context).colorScheme;
    final style = TextStyle(
      fontSize: m.body,
      height: m.bodyHeight,
      color: colors.onSurfaceVariant,
    );
    final translationStyle = style.copyWith(fontStyle: FontStyle.italic);
    return LayoutBuilder(
      builder: (context, constraints) {
        Widget build(String? translation) {
          final overflows =
              _exceeds(drama.description, style, 3, constraints.maxWidth) ||
              (translation != null &&
                  _exceeds(
                    translation,
                    translationStyle,
                    3,
                    constraints.maxWidth,
                  ));
          final label = Text(_expanded ? tr('收起简介') : tr('展开简介'));
          void toggle() => _setState(() => _expanded = !_expanded);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedSize(
                duration: Motion.of(context, Motion.long),
                curve: Motion.standard,
                alignment: Alignment.topCenter,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      drama.description,
                      maxLines: _expanded ? null : 3,
                      overflow: _expanded ? null : TextOverflow.ellipsis,
                      style: style,
                    ),
                    if (translation != null)
                      Text(
                        translation,
                        maxLines: _expanded ? null : 3,
                        overflow: _expanded ? null : TextOverflow.ellipsis,
                        style: translationStyle,
                      ),
                  ],
                ),
              ),
              if (overflows)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: toggle,
                    child: FadeSwitcher(
                      duration: Motion.short,
                      child: KeyedSubtree(
                        key: ValueKey(_expanded),
                        child: label,
                      ),
                    ),
                  ),
                ),
            ],
          );
        }

        return TranslatedText(
          drama.description,
          builder: build,
          placeholder: build(null),
        );
      },
    );
  }

  bool _exceeds(String text, TextStyle style, int maxLines, double width) {
    final scaler = MediaQuery.textScalerOf(context);
    final key = (text, style, maxLines, width, scaler);
    if (key == _exceedsKey) return _exceedsCached;
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: maxLines,
      textDirection: Directionality.of(context),
      textScaler: scaler,
    )..layout(maxWidth: width);
    final exceeds = painter.didExceedMaxLines;
    painter.dispose();
    _exceedsKey = key;
    return _exceedsCached = exceeds;
  }

  Widget _warning(String text, _Metrics m) {
    final color = Theme.of(context).colorScheme.error;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            Icons.error_outline_rounded,
            size: m.note + 3,
            color: color,
          ),
        ),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: m.note, height: 1.5, color: color),
          ),
        ),
      ],
    );
  }
}
