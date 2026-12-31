part of 'desktop_detail.dart';

extension _DesktopDetailEpisodes on _DesktopDetailViewState {
  Widget _buildEpisodeSection(BuildContext context) {
    final details = widget.details;
    final episodes = details.episodes;
    final named = episodesNamed(episodes);
    final windowSize = _windowSizeFor(episodes);
    final showPager = _usesPagination(episodes);
    final showRail = _usesTimeline(episodes);
    final int start = showPager
        ? _windowStart.clamp(0, math.max(0, episodes.length - 1)).toInt()
        : 0;
    final int end = showPager
        ? math.min(episodes.length, start + windowSize)
        : episodes.length;

    return KeyedSubtree(
      key: const ValueKey('desktop-episodes'),
      child: LayoutBuilder(
        builder: (context, constraints) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              StaggerWave(
                wave: 5,
                child: EpisodeSelectionHeader(
                  details: details,
                  start: start,
                  windowSize: windowSize,
                  onStep: _jumpToWindow,
                  onLocate: _locateCurrent,
                ),
              ),
              if (showRail) ...[
                const SizedBox(height: 18),
                StaggerWave(
                  wave: 5,
                  child: _EpisodeTimeline(
                    key: _timelineKey,
                    dramaId: details.drama.id,
                    episodes: episodes,
                    currentIndex: details.currentIndex,
                    windowSize: windowSize,
                    windowStart: start,
                    onWindowChanged: (nextStart) {
                      if (nextStart != _windowStart) {
                        _setState(() => _windowStart = nextStart);
                      }
                    },
                  ),
                ),
                const SizedBox(height: 14),
              ] else
                const SizedBox(height: 14),
              FadeSwitcher(
                alignment: Alignment.topCenter,
                fadeEnter: episodes.isEmpty || !_firstEpisodeReveal,
                child: episodes.isNotEmpty
                    ? StaggerScope(
                        key: ValueKey('episodes-${details.drama.id}'),
                        animateInitial: _firstEpisodeReveal,
                        maxWave: 5,
                        offsetY: 10,
                        followEntrance: false,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _buildEpisodeGrid(
                              context,
                              episodes: episodes,
                              start: start,
                              end: end,
                              named: named,
                              availableWidth: constraints.maxWidth,
                              waveOffset: _episodesLoadedAsync ? 0 : 2,
                            ),
                            StaggerWave(
                              wave: 5,
                              child: _buildLegendFooter(context),
                            ),
                          ],
                        ),
                      )
                    : details.loading
                    ? StaggerWave(
                        key: const ValueKey('loading-grid'),
                        wave: 5,
                        child: _EpisodeLoadingGrid(
                          columns: _episodeColumns(
                            constraints.maxWidth,
                            named: false,
                          ),
                        ),
                      )
                    : StaggerWave(
                        key: const ValueKey('error-grid'),
                        wave: 5,
                        child: _buildEpisodeError(context),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildEpisodeGrid(
    BuildContext context, {
    required List<Episode> episodes,
    required int start,
    required int end,
    required bool named,
    required double availableWidth,
    int waveOffset = 0,
  }) {
    final current = widget.details.currentIndex;
    final columns = _episodeColumns(availableWidth, named: named);
    final cellHeight = math.max(
      44.0,
      MediaQuery.textScalerOf(context).scale(13.5) + 24,
    );
    final count = end - start;

    return RepaintBoundary(
      child: Column(
        spacing: _episodeGridGap,
        children: [
          for (
            var row = 0, rowIndex = 0;
            row < count;
            row += columns, rowIndex++
          )
            StaggerWave(
              wave: waveOffset + rowIndex,
              child: SizedBox(
                height: cellHeight,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: _episodeGridGap,
                  children: [
                    for (var offset = row; offset < row + columns; offset++)
                      Expanded(
                        child: offset < count
                            ? _wrapCurrentKey(
                                isCurrent: start + offset == current,
                                child: _DesktopEpisodeCell(
                                  key: ValueKey(
                                    'ep-${start + offset}-${episodes[start + offset].number}',
                                  ),
                                  episode: episodes[start + offset],
                                  named: named,
                                  current: start + offset == current,
                                  watched:
                                      current != null &&
                                      start + offset < current,
                                  flashNonce: _flashIndex == start + offset
                                      ? _flashNonce
                                      : 0,
                                  onPressed: () =>
                                      widget.onPlay(start + offset),
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _wrapCurrentKey({required bool isCurrent, required Widget child}) =>
      isCurrent ? KeyedSubtree(key: _currentCellKey, child: child) : child;

  Widget _buildEpisodeError(BuildContext context) {
    final details = widget.details;
    final unavailable = details.errorCode == 'source_unavailable';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: StatusView(
        key: const ValueKey('error'),
        title: unavailable
            ? tr('剧集已下架或不存在')
            : details.error != null
            ? tr('剧集信息暂时不可用')
            : tr('暂时没有可播放的集数'),
        message: unavailable
            ? tr('该剧集可能已被下架或删除。')
            : details.error ?? tr('可以更新剧集信息后重试。'),
        icon: Icons.error_outline_rounded,
        action: unavailable ? null : tr('重试'),
        onAction: unavailable ? null : details.load,
      ),
    );
  }

  Widget _buildLegendFooter(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final tintedLight = _tintedLightSurface(colors);
    final labelStyle = TextStyle(
      fontSize: 11.5,
      color: colors.onSurfaceVariant,
    );
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.only(top: 13),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: _hairlineColor(colors))),
      ),
      child: Row(
        spacing: 18,
        children: [
          _LegendItem(
            color: colors.onSurface.withValues(alpha: dark ? .11 : .14),
            label: tr('已看'),
            style: labelStyle,
          ),
          _LegendItem(
            color: tintedLight
                ? Colors.white
                : colors.onSurface.withValues(alpha: dark ? .34 : .30),
            borderColor: tintedLight ? _strongHairlineColor(colors) : null,
            label: tr('未看'),
            style: labelStyle,
          ),
          _LegendItem(
            color: colors.primary,
            circle: true,
            label: tr('当前'),
            style: labelStyle,
          ),
        ],
      ),
    );
  }
}
