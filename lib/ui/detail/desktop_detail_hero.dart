part of 'desktop_detail.dart';

extension _DesktopDetailHero on _DesktopDetailViewState {
  Widget _buildHero(BuildContext context) {
    final details = widget.details;
    final drama = details.drama;
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;

    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth < 580;
          final gap = narrow ? 16.0 : 24.0;
          final posterWidth = narrow ? 116.0 : 156.0;
          final posterHeight = posterWidth * 1.5;

          final flightScope = PosterFlightScope.maybeOf(context);
          final posterFlies =
              flightScope != null &&
              flightScope.hasOrigin &&
              flightScope.dramaId == drama.id;

          Widget poster = PosterFlightTarget(
            dramaId: drama.id,
            radius: AppRadius.item,
            bordered: true,
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: ShapeDecoration(
                shape: smoothShape(
                  AppRadius.item,
                  side: BorderSide(
                    color: (dark ? Colors.white : Colors.black).withValues(
                      alpha: dark ? .10 : .08,
                    ),
                  ),
                ),
              ),
              child: SizedBox(
                width: posterWidth,
                height: posterHeight,
                child: DramaCover(
                  drama: drama,
                  radius: AppRadius.item,
                  details: false,
                ),
              ),
            ),
          );
          if (!posterFlies) {
            poster = StaggerWave(wave: 0, child: poster);
          }

          final tags = DetailMetadata.tags(drama);
          final bodyWidth = math.min(
            820.0,
            math.max(0.0, constraints.maxWidth - posterWidth - gap),
          );

          final body = ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DetailField(
                  wave: 0,
                  value: (drama.title, details.seasons.isNotEmpty),
                  child: _buildTitleBlock(context, drama),
                ),
                DetailField(
                  wave: 1,
                  top: 10,
                  value: DetailMetadata.summaryKey(drama),
                  child: DetailMetadata.summary(context, drama),
                ),
                DetailField(
                  wave: 1,
                  top: 10,
                  value: (drama.onlineDate, drama.views),
                  child: DetailMetadata.stats(context, drama),
                ),
                StaggerWave(
                  wave: 2,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 12, bottom: 2),
                    child: _buildActionsRow(context, availableWidth: bodyWidth),
                  ),
                ),
                DetailField(
                  wave: 3,
                  top: 10,
                  value: tags.join('\u0000'),
                  child: tags.isEmpty ? null : _buildTags(tags),
                ),
                DetailField(
                  wave: 4,
                  top: 10,
                  value: drama.description,
                  child: drama.description.isEmpty
                      ? null
                      : _buildDescription(context, drama),
                ),
              ],
            ),
          );

          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: gap,
            children: [
              poster,
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.topStart,
                  child: body,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildTitleBlock(BuildContext context, Drama drama) {
    final details = widget.details;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final title = Transform.translate(
      offset: const Offset(0, -2),
      child: Semantics(
        header: true,
        child: Text(
          drama.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
            height: 1.25,
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (details.seasons.isNotEmpty)
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              Flexible(child: title),
              _SeasonDropdownButton(
                seasons: details.seasons,
                currentId: details.drama.id,
                store: widget.store,
                onSelected: widget.onSelectSeason,
              ),
            ],
          )
        else
          title,
        TranslatedText(
          drama.title,
          builder: (translation) => Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              translation,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildActionsRow(
    BuildContext context, {
    required double availableWidth,
  }) {
    final details = widget.details;
    final drama = details.drama;
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final secondaryBg = _controlSurface(colors);
    final secondaryFg = dark
        ? colors.onSurface.withValues(alpha: .88)
        : colors.onSurface;

    final playLabel = _playLabel(details);
    final playW =
        12 +
        17 +
        5 +
        _measureTextWidth(
          context,
          playLabel,
          const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            fontFeatures: _tabularFigures,
          ),
        ) +
        15 +
        2;
    final followW =
        11 +
        16 +
        5 +
        math.max(
          _measureTextWidth(
            context,
            tr('已追剧'),
            const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          _measureTextWidth(
            context,
            tr('追剧'),
            const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
          ),
        ) +
        11 +
        2;
    final hasOther = widget.store.canManageOtherFollows;
    final otherW = hasOther ? 36.0 : 0.0;
    final gapCount = 1 + (widget.canDownload ? 1 : 0) + (hasOther ? 1 : 0);

    var downloadMode = 0;
    var actionGap = 8.0;
    if (widget.canDownload) {
      final fullDownloadW =
          11 +
          16 +
          5 +
          _measureTextWidth(
            context,
            tr('下载选集'),
            const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
          ) +
          11 +
          2;
      final shortDownloadW =
          11 +
          16 +
          5 +
          _measureTextWidth(
            context,
            tr('下载'),
            const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
          ) +
          11 +
          2;
      if (playW + followW + fullDownloadW + otherW + gapCount * 8 <=
          availableWidth) {
        downloadMode = 0;
      } else if (playW + followW + shortDownloadW + otherW + gapCount * 8 <=
          availableWidth) {
        downloadMode = 1;
      } else if (playW + followW + shortDownloadW + otherW + gapCount * 6 <=
          availableWidth) {
        downloadMode = 1;
        actionGap = 6;
      } else {
        downloadMode = 2;
        actionGap = 6;
      }
    }

    Widget? downloadButton;
    if (widget.canDownload) {
      final button = FilledButton(
        onPressed: widget.ready ? widget.onDownload : null,
        style: _actionButtonStyle(
          background: secondaryBg,
          foreground: secondaryFg,
          disabledBackground: secondaryBg.withValues(alpha: .4),
          fixedSize: downloadMode == 2 ? const Size.square(36) : null,
          minimumSize: downloadMode == 2
              ? const Size.square(36)
              : const Size(0, 36),
          padding: downloadMode == 2
              ? EdgeInsets.zero
              : const EdgeInsets.symmetric(horizontal: 11),
        ),
        child: downloadMode == 2
            ? const Icon(Icons.download_rounded, size: 16)
            : Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 5,
                children: [
                  const Icon(Icons.download_rounded, size: 16),
                  Text(
                    downloadMode == 0 ? tr('下载选集') : tr('下载'),
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
      );
      downloadButton = downloadMode == 0
          ? button
          : Tooltip(message: tr('下载选集'), child: button);
    }

    return Wrap(
      spacing: actionGap,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilledButton(
          key: const ValueKey('detail-play'),
          onPressed: widget.ready
              ? () => widget.onPlay(details.resumeIndex, resume: true)
              : null,
          style: _actionButtonStyle(
            background: colors.primary,
            foreground: colors.onPrimary,
            padding: const EdgeInsets.fromLTRB(12, 0, 15, 0),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 5,
            children: [
              const Icon(Icons.play_arrow_rounded, size: 17),
              Text(
                playLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: widget.ready ? colors.onPrimary : null,
                  fontFeatures: _tabularFigures,
                ),
              ),
            ],
          ),
        ),
        _DesktopFollowButton(store: widget.store, drama: drama),
        ?downloadButton,
        if (hasOther)
          Tooltip(
            message: tr('为其他用户追剧'),
            child: FilledButton(
              onPressed: widget.onManageOtherFollows,
              style: _actionButtonStyle(
                background: secondaryBg,
                foreground: secondaryFg,
                fixedSize: const Size.square(36),
                minimumSize: const Size.square(36),
                padding: EdgeInsets.zero,
              ),
              child: const Icon(Icons.group_add_outlined, size: 16),
            ),
          ),
      ],
    );
  }

  Widget _buildTags(List<String> tags) {
    final canSearch = widget.details.allowed && widget.store.canBrowse;
    return Wrap(
      spacing: 5,
      runSpacing: 5,
      children: [
        for (final tag in tags)
          _DesktopTagChip(
            tag: tag,
            onTap: canSearch ? () => widget.onSearchTag(tag) : null,
          ),
      ],
    );
  }

  Widget _buildDescription(BuildContext context, Drama drama) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final style = AppTheme.cjkTextStyle.copyWith(
      fontSize: 12.5,
      height: 1.65,
      color: dark
          ? colors.onSurface.withValues(alpha: .76)
          : colors.onSurfaceVariant,
    );
    final translationStyle = style.copyWith(fontStyle: FontStyle.italic);

    return LayoutBuilder(
      builder: (context, constraints) {
        Widget buildContent(String? translation) {
          final overflows =
              _exceeds(drama.description, style, 4, constraints.maxWidth) ||
              (translation != null &&
                  _exceeds(
                    translation,
                    translationStyle,
                    4,
                    constraints.maxWidth,
                  ));
          final textBlock = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                drama.description,
                maxLines: _expanded ? null : 4,
                overflow: _expanded ? null : TextOverflow.ellipsis,
                style: style,
              ),
              if (translation != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    translation,
                    maxLines: _expanded ? null : 4,
                    overflow: _expanded ? null : TextOverflow.ellipsis,
                    style: translationStyle,
                  ),
                ),
            ],
          );
          final expandDuration = Motion.of(context, Motion.medium);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (expandDuration > Duration.zero)
                AnimatedSize(
                  duration: expandDuration,
                  curve: Curves.easeOutCubic,
                  alignment: AlignmentDirectional.topStart,
                  child: textBlock,
                )
              else
                textBlock,
              if (overflows)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: _TinyInlineButton(
                    label: _expanded ? tr('收起简介') : tr('展开简介'),
                    icon: _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    color: _accentForeground(colors),
                    onTap: () => _setState(() => _expanded = !_expanded),
                  ),
                ),
            ],
          );
        }

        return TranslatedText(
          drama.description,
          builder: buildContent,
          placeholder: buildContent(null),
        );
      },
    );
  }

  Widget _buildWarning(BuildContext context, String text) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: colors.error.withValues(alpha: dark ? .14 : .08),
        shape: smoothShape(AppRadius.control),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(
                Icons.error_outline_rounded,
                size: 17,
                color: colors.error,
              ),
            ),
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.5,
                  color: colors.error,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
