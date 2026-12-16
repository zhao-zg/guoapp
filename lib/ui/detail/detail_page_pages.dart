part of 'detail_page.dart';

extension _DetailPagePages on _DetailPageState {
  Widget _phonePage(DramaDetails details) {
    const m = _phone;
    final padding = MediaQuery.paddingOf(context);
    final top = padding.top + kToolbarHeight;
    final left = padding.left;
    final right = padding.right;
    final drama = details.drama;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: _appBar(details, kToolbarHeight),
      body: PullRefresh(
        edgeOffset: top,
        onRefresh: _refresh,
        child: CustomScrollView(
          dragStartBehavior: AppScope.dragStartOf(context),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: _withBackdrop(
                drama,
                top + 250,
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    20 + left,
                    top + 4,
                    20 + right,
                    0,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        spacing: 16,
                        children: [
                          _cover(drama, m),
                          Expanded(
                            child: _enter(0, _followingHeadline(details, m, 0)),
                          ),
                        ],
                      ),
                      if (_stats(drama, m) case final stats?)
                        Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: _enter(1, stats),
                        ),
                      if (_tags(drama, m) case final tags?)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: _enter(2, tags),
                        ),
                      if (drama.description.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: _enter(3, _description(drama, m)),
                        ),
                      if (details.warning.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: _warning(details.warning, m),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (details.seasons.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16 + left, 14, 16 + right, 4),
                  child: _seasonRow(details, m),
                ),
              ),
            if (details.episodes.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _episodeStatus(details),
              )
            else if (!details.live) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(20 + left, 8, 8 + right, 0),
                  child: _episodeHeader(details, m),
                ),
              ),
              if (details.groupCount > 1)
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: m.chip + 2,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: EdgeInsets.fromLTRB(20 + left, 2, 20 + right, 0),
                      itemCount: details.groupCount,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, group) =>
                          _groupChip(details, m, group),
                    ),
                  ),
                ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(left, 12, right, 24),
                sliver: SliverToBoxAdapter(
                  child: _swipeGroups(details, m, gutter: 20),
                ),
              ),
            ],
          ],
        ),
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DockedPlaybackBar(store: widget.store),
          Material(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                child: Row(
                  spacing: 12,
                  children: [
                    if (_canDownload)
                      FocusRing(
                        radius: m.button / 2,
                        child: IconButton.filledTonal(
                          tooltip: tr('下载选集'),
                          onPressed: _ready ? _download : null,
                          style: IconButton.styleFrom(
                            minimumSize: Size.square(m.button),
                          ),
                          icon: const Icon(Icons.download_rounded),
                        ),
                      ),
                    Expanded(child: _playButton(details, m)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _followActions(Drama drama, _Metrics m) => [
    FollowPill(
      store: widget.store,
      drama: drama,
      height: m.follow,
      radius: m == _pad ? null : 12,
    ),
    if (_canSwitch(drama)) _switchButton(m),
    if (widget.store.canManageOtherFollows)
      FocusRing(
        radius: m.follow / 2,
        child: IconButton.filledTonal(
          tooltip: tr('为其他用户追剧'),
          onPressed: () => _manageOtherFollows(drama),
          style: IconButton.styleFrom(
            minimumSize: Size.square(m.follow),
            fixedSize: Size.square(m.follow),
          ),
          icon: Icon(Icons.group_add_outlined, size: m.follow * 0.48),
        ),
      ),
  ];

  Widget _desktopPage(DramaDetails details) {
    const m = _desktop;
    final drama = details.drama;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final synopsis = drama.description.isEmpty
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              Text(tr('简介'), style: theme.textTheme.titleMedium),
              _description(drama, m),
            ],
          );
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: _appBar(details, 56),
      body: LayoutBuilder(
        builder: (context, box) {
          final gutter = (box.maxWidth * .032).clamp(24.0, 64.0);
          final cover = (box.maxWidth * .15).clamp(150.0, 236.0);
          final separate = box.maxWidth >= 1180 && synopsis != null;
          final info = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 12,
            children: [
              _headline(details, m, spacing: 6),
              ?_stats(drama, m),
              ?_tags(drama, m),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: FilledButtonTheme(
                  data: FilledButtonThemeData(
                    style: FilledButton.styleFrom(
                      backgroundColor: colors.surfaceContainerHighest,
                      foregroundColor: colors.onSurface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(width: 206, child: _playButton(details, m)),
                      ..._followActions(drama, m),
                      if (_canDownload) _downloadButton(m),
                    ],
                  ),
                ),
              ),
            ],
          );
          return _withBackdrop(
            drama,
            cover * 1.5 + 180,
            SafeArea(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 40),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 24,
                  children: [
                    Row(
                      spacing: gutter * .75,
                      children: [
                        _cover(drama, m, width: cover),
                        Expanded(child: _enter(0, info)),
                        if (separate)
                          SizedBox(
                            width: box.maxWidth * .28,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: colors.surfaceContainer.withValues(
                                  alpha: .72,
                                ),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(22),
                                child: synopsis,
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (!separate && synopsis != null) synopsis,
                    if (details.warning.isNotEmpty)
                      _warning(details.warning, m),
                    DecoratedBox(
                      key: const ValueKey('desktop-episodes'),
                      decoration: BoxDecoration(
                        color: colors.surfaceContainer,
                        border: Border.all(color: colors.outlineVariant),
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 14,
                          children: [
                            if (details.seasons.isNotEmpty)
                              _seasonRow(details, m),
                            if (details.episodes.isNotEmpty) ...[
                              _episodeHeader(details, m),
                              if (details.groupCount > 1)
                                _wideGroupBar(details, m),
                              _grid(details, m),
                            ] else if (details.loading)
                              _loadingEpisodes(details.drama.episodes)
                            else
                              _episodeError(details, false),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
