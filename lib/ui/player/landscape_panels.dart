part of 'landscape_player_page.dart';

extension _LandscapePanels on _LandscapePlayerPageState {
  Widget _panelBody(BuildContext context, _Panel panel) {
    final colors = Theme.of(context).colorScheme;
    final right = MediaQuery.viewPaddingOf(context).right;
    final session = _session;
    final episodes = panel == _Panel.episodes;
    return Material(
      color: colors.surfaceContainerLow.withValues(alpha: .94),
      child: Padding(
        padding: EdgeInsets.only(right: right, top: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(
              children: [
                Text(switch (panel) {
                  _Panel.episodes => tr('选集'),
                  _Panel.danmaku => tr('弹幕设置'),
                  _Panel.skip => tr('跳过片头片尾'),
                  _ => tr('播放设置'),
                }, style: sheetTitle),
                Expanded(
                  child: Text(
                    !episodes
                        ? ''
                        : session.live
                        ? tr('电视直播')
                        : tr('共 {0} 集', [session.detail.episodes.length]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: _closePanel,
                  icon: const Icon(Icons.close_rounded),
                  tooltip: tr('关闭'),
                ),
              ],
            ),
            Expanded(
              child: episodes
                  ? EpisodeGrid(
                      episodes: session.detail.episodes,
                      current: session.index,
                      selecting: false,
                      selected: const {},
                      touch: true,
                      onSelectionChanged: () {},
                      onPick: (index) {
                        _closePanel();
                        if (index != session.index) {
                          unawaited(session.play(index));
                        }
                      },
                    )
                  : panel == _Panel.danmaku
                  ? DanmakuSettingsList(
                      session: session,
                      onFailure: _saveFailed,
                    )
                  : panel == _Panel.skip
                  ? SkipSettingsList(
                      session: session,
                      onFailure: _saveFailed,
                      onFeedback: _say,
                    )
                  : PlaybackSettingsList(
                      session: session,
                      onFailure: _saveFailed,
                      onCast: () {
                        _closePanel();
                        unawaited(startCast(context, session));
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _popup(BuildContext context, _Panel panel) {
    final session = _session;
    return Material(
      color: const Color(0xE0141414),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: switch (panel) {
          _Panel.speed => _options<double>(
            values: playbackSpeedOptions(session.speed).reversed.toList(),
            selected: session.speed,
            label: (value) => '${value}x',
            onSelected: (value) => _change(() => session.setSpeed(value)),
          ),
          _Panel.fit => _options<VideoFit>(
            values: VideoFit.values,
            selected: session.videoFit,
            label: (value) => value.label,
            onSelected: (value) => _change(() => session.setVideoFit(value)),
          ),
          _ => _options<int>(
            values: [...session.qualities, 0],
            selected: session.quality,
            label: (value) => value == 0 ? tr('自动') : '${value}P',
            onSelected: (value) => _change(() => session.setQuality(value)),
          ),
        },
      ),
    );
  }

  Widget _options<T>({
    required List<T> values,
    required T selected,
    required String Function(T) label,
    required void Function(T) onSelected,
  }) {
    final colors = Theme.of(context).colorScheme;
    return IntrinsicWidth(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final value in values)
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () {
                _closePanel();
                onSelected(value);
              },
              child: Container(
                height: 36,
                constraints: const BoxConstraints(minWidth: 72),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                child: Text(
                  label(value),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: value == selected
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: value == selected ? colors.primary : Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _details(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Column(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: colors.outlineVariant)),
            ),
            child: SizedBox(
              height: 48,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (index, label) in [tr('简介'), tr('选集')].indexed)
                        Expanded(child: _tabButton(context, index, label)),
                    ],
                  ),
                  IgnorePointer(
                    child: AnimatedBuilder(
                      animation: _tabs.animation!,
                      builder: (context, child) => Align(
                        alignment: Alignment(_tabs.animation!.value * 2 - 1, 1),
                        child: child,
                      ),
                      child: FractionallySizedBox(
                        widthFactor: .5,
                        child: Center(
                          heightFactor: 1,
                          child: Container(
                            width: 32,
                            height: 3,
                            decoration: BoxDecoration(
                              color: colors.primary,
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(3),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              physics: _selecting ? const NeverScrollableScrollPhysics() : null,
              children: [_intro(context), _episodes(context)],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabButton(BuildContext context, int index, String label) {
    final colors = Theme.of(context).colorScheme;
    final selected = _tabs.index == index;
    return Semantics(
      selected: selected,
      child: InkWell(
        onTap: () {
          if (_selecting) _select(false);
          _tabs.animateTo(
            index,
            duration: Motion.of(context, Motion.long),
            curve: Motion.standard,
          );
        },
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 15,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? colors.primary : colors.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }

  Widget _intro(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final session = _session;
    final drama = session.detail.drama;
    final meta = [
      SourceSite.byId(drama.source).name,
      if (session.live)
        tr('直播')
      else
        tr('共 {0} 集', [session.detail.episodes.length]),
      if (drama.releaseLabel != tr('状态未知')) drama.releaseLabel,
      if (drama.category.isNotEmpty) drama.category,
    ];
    final description = drama.description.trim();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  drama.title,
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
            Transform.translate(
              offset: const Offset(8, 0),
              child: FollowIcon(
                store: widget.store,
                drama: drama,
                color: colors.onSurfaceVariant,
                activeColor: colors.primary,
                extent: 44,
              ),
            ),
          ],
        ),
        Text(
          meta.join(' · '),
          style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: 10),
        Text(
          description.isEmpty ? tr('暂无简介') : description,
          style: TextStyle(
            fontSize: 14,
            height: 1.6,
            color: description.isEmpty
                ? colors.onSurfaceVariant
                : colors.onSurface,
          ),
        ),
        if (session.detail.seasons.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: SeasonStrip(
              seasons: session.detail.seasons,
              current: drama.id,
              store: widget.store,
              metaSize: 13,
              tagSize: 12,
              sectionSize: 15,
              collapsed: false,
              currentStatus: tr('正在播放'),
              onSelected: (season) => unawaited(_playSeason(season)),
            ),
          ),
      ],
    );
  }

  Future<void> _playSeason(DramaSeason season) async {
    if (_session.switchingSeason) return;
    if (!await _session.playSeason(season) && mounted) {
      _say(tr('{0}切换失败，请稍后重试', [season.label]));
    }
  }

  Widget _episodes(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final session = _session;
    final episodes = session.detail.episodes;
    final drama = session.detail.drama;
    final all = _selected.length == episodes.length;
    final status = drama.releaseLabel == tr('状态未知')
        ? ''
        : '${drama.releaseLabel} · ';
    final header = SizedBox(
      height: 48,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 4, 0),
        child: Row(
          children: [
            Expanded(
              child: Text(
                _selecting
                    ? tr('已选 {0} 集', [_selected.length])
                    : tr('{0}共 {1} 集', [status, episodes.length]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
              ),
            ),
            if (_canDownload && !_selecting)
              IconButton(
                onPressed: () => _select(true),
                icon: const Icon(Icons.download_rounded),
                tooltip: tr('下载选集'),
              ),
          ],
        ),
      ),
    );
    return Column(
      children: [
        Expanded(
          child: EpisodeGrid(
            header: header,
            episodes: episodes,
            current: session.index,
            selecting: _selecting,
            selected: _selected,
            touch: true,
            onSelectionChanged: () => _setState(() {}),
            onPick: (index) {
              if (index != session.index) unawaited(session.play(index));
            },
          ),
        ),
        if (_selecting)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: () => _select(false),
                  child: Text(tr('取消')),
                ),
                TextButton(
                  onPressed: () => _setState(() {
                    all
                        ? _selected.clear()
                        : _selected.addAll(
                            List.generate(episodes.length, (i) => i),
                          );
                  }),
                  child: Text(all ? tr('取消全选') : tr('全选')),
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: _selected.isEmpty ? null : _download,
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: Text(tr('下载')),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
