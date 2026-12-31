part of 'app_shell.dart';

extension _AppShellLayout on AppShellState {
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
}
