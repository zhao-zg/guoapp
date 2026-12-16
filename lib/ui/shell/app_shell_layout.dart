part of 'app_shell.dart';

extension _AppShellLayout on AppShellState {
  Widget _badged(AppTab tab, Widget icon) => tab == AppTab.mine
      ? _DownloadBadge(downloads: _downloads!, child: icon)
      : icon;

  Widget _televisionHeader() {
    final visibleTabs = _tabs;
    final tabs = Row(
      key: _televisionTabs,
      spacing: 6,
      children: [
        for (final tab in visibleTabs)
          _TelevisionTab(
            tab: tab,
            selected: tab == _tab,
            autofocus: tab == visibleTabs.first,
            focusNode: _tabFocus[tab.index],
            onTap: () => _select(tab),
          ),
      ],
    );
    final store = widget.store;
    if (!store.canBrowse || store.source.isEmpty) {
      return SizedBox(height: 48, child: tabs);
    }
    final source = SourceSite.byId(store.source);
    final live = SourceSite.values.any(
      (site) => site.live && store.allowsSource(site.id),
    );
    return SourceBar(
      source: source.name,
      televisionLeading: tabs,
      televisionSearch: _TelevisionSearch(
        focusNode: _searchEntry,
        onTap: () => openSearch(context, store),
      ),
      onSwitchSource: (anchor) => pickSource(anchor, store),
      onOpenSearch: () => openSearch(context, store),
      onSearchSubmitted: (query) => openSearch(context, store, query: query),
      actions: [
        if (live)
          BarButton(
            icon: Icons.live_tv_rounded,
            tooltip: tr('电视直播'),
            onPressed: () =>
                openPage<void>(context, (_) => LivePage(store: store)),
          ),
      ],
    );
  }

  Widget _desktop(Widget pages) {
    final line = Theme.of(context).colorScheme.onSurface;
    final edge = line.withValues(alpha: 0);
    final middle = line.withValues(alpha: .16);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Material(
              key: const ValueKey('desktop-navigation'),
              type: MaterialType.transparency,
              child: LayoutBuilder(
                builder: (context, box) {
                  final roomy = box.maxWidth >= 840;
                  final tabs = _tabs;
                  return Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: roomy ? 32 : 12,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        const Spacer(),
                        for (final tab in tabs)
                          SizedBox(
                            width: roomy
                                ? (box.maxWidth * .09).clamp(112.0, 156.0)
                                : ((box.maxWidth - 112) / tabs.length).clamp(
                                    44.0,
                                    96.0,
                                  ),
                            child: _DesktopTab(
                              tab: tab,
                              selected: tab == _tab,
                              icon: _badged(
                                tab,
                                Icon(
                                  tab == _tab ? tab.selectedIcon : tab.icon,
                                  size: 21,
                                ),
                              ),
                              onTap: () => _tap(tab),
                              showIcon: box.maxWidth >= 540,
                            ),
                          ),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: IconButton(
                              key: const ValueKey('desktop-settings'),
                              tooltip: tr('设置'),
                              icon: const Icon(Icons.settings_outlined),
                              onPressed: () =>
                                  openSettings(context, widget.store),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            FractionallySizedBox(
              widthFactor: .56,
              child: Container(
                height: 1,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [edge, middle, middle, edge],
                    stops: const [0, .18, .82, 1],
                  ),
                ),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: RepaintBoundary(
                  key: const ValueKey('wide-layout'),
                  child: pages,
                ),
              ),
            ),
            DockedPlaybackBar(store: widget.store, bottomInset: true),
          ],
        ),
      ),
    );
  }

  Widget _wide(Widget pages) {
    final roomy = AppScope.roomyOf(context);
    final expanded = roomy && widget.store.sideBarExpanded;
    final bodyContent = Column(
      children: [
        Expanded(child: pages),
        DockedPlaybackBar(store: widget.store, bottomInset: true),
      ],
    );
    final inset = MediaQuery.paddingOf(context).left;
    final animate =
        roomy && PageAnimationScope.of(context) != PageAnimation.none;
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) {
          final targetWidth = math.max(
            0.0,
            constraints.maxWidth -
                inset -
                _RailMetrics.compactWidth -
                (expanded ? _RailMetrics.labelWidth : 0),
          );
          return TweenAnimationBuilder<double>(
            tween: Tween(end: expanded ? 1 : 0),
            duration: animate ? Motion.of(context, Motion.long) : Duration.zero,
            curve: PageMotion.nonlinearCurve,
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              minWidth: targetWidth,
              maxWidth: targetWidth,
              child: RepaintBoundary(
                key: const ValueKey('wide-layout'),
                child: Builder(
                  builder: (body) => MediaQuery.removePadding(
                    context: body,
                    removeLeft: true,
                    child: bodyContent,
                  ),
                ),
              ),
            ),
            builder: (context, progress, content) {
              final edge =
                  inset +
                  _RailMetrics.compactWidth +
                  _RailMetrics.labelWidth * progress;
              return Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    left: edge,
                    child: _SlidingContent(
                      key: const ValueKey('wide-content'),
                      expanded: expanded,
                      progress: progress,
                      child: content!,
                    ),
                  ),
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: edge,
                    child: _SideBar(
                      tabs: _tabs,
                      selected: _tab,
                      expanded: expanded,
                      progress: progress,
                      badged: _badged,
                      onSelect: _tap,
                      onToggle: roomy
                          ? () => widget.store.setSideBarExpanded(!expanded)
                          : null,
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}
