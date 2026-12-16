part of 'app_shell.dart';

extension _AppShellActions on AppShellState {
  void _sourceChanged() {
    final source = widget.store.source;
    if (source == _lastSource) return;
    _lastSource = source;
    if (source.isEmpty || !widget.store.canBrowse || _tab == AppTab.explore) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _tab == AppTab.explore) return;
      if (widget.store.source != source) return;
      _select(AppTab.explore);
    });
  }

  void _select(AppTab tab) {
    _settleBars(0);
    _visitedTabs.add(tab);
    _setState(() => _tab = tab);
    if (tab == AppTab.follow) _followUpdater?.trigger();
    if (AppScope.of(context).television) _restoreTabFocus();
  }

  void _restoreTabFocus() {
    final tab = _tab;
    void restore() {
      if (!mounted || _tab != tab) return;
      final focused = FocusManager.instance.primaryFocus;
      if (focused != null && focused is! FocusScopeNode) return;
      final node = _tabFocus[tab.index];
      if (node.context?.mounted ?? false) node.requestFocus();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => restore());
    Timer(const Duration(milliseconds: 150), restore);
  }

  bool _scrolled(ScrollNotification notification) {
    final metrics = notification.metrics;
    if (metrics.axis != Axis.vertical) {
      if (notification is ScrollStartNotification && metrics is PageMetrics) {
        _settleBars(0);
      }
      return false;
    }
    if (notification is ScrollStartNotification) {
      _bars.stop();
    } else if (notification is ScrollUpdateNotification) {
      final delta = notification.scrollDelta ?? 0;
      final before = metrics.extentBefore;
      final next = (_bars.value + delta / PageHeader.phoneHeight).clamp(
        0.0,
        (before / PageHeader.phoneHeight).clamp(0.0, 1.0),
      );
      if (next != _bars.value) _bars.value = next;
    } else if (notification is ScrollEndNotification) {
      final hide =
          _bars.value >= .5 && metrics.extentBefore >= PageHeader.phoneHeight;
      _settleBars(hide ? 1 : 0);
    }
    return false;
  }

  void _settleBars(double target) {
    if (_bars.value == target) {
      _bars.stop();
      return;
    }
    _bars.animateTo(
      target,
      duration: PageAnimationScope.of(context) == PageAnimation.none
          ? Duration.zero
          : Motion.of(context, Motion.short),
      curve: Curves.easeOutCubic,
    );
  }

  void _tap(AppTab tab) {
    if (tab != _tab) return _select(tab);
    final navigator = _navigator;
    if (navigator != null && navigator.canPop()) {
      return navigator.popUntil((route) => route.isFirst);
    }
    if (tab == AppTab.explore) return _explore.currentState?.reselect();
    for (final position in _tabScrolls[tab.index].positions) {
      if (position.pixels <= position.minScrollExtent) continue;
      unawaited(
        position.animateTo(
          position.minScrollExtent,
          duration: Motion.of(context, Motion.long),
          curve: Motion.enter,
        ),
      );
    }
  }

  void _mergeFinished(MergeTask task) {
    if (task.state == MergeState.cancelled) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          task.state == MergeState.done
              ? '「${task.fileName}」${task.message}'
              : tr('「{0}」合并失败：{1}', [task.fileName, task.message]),
        ),
      ),
    );
  }

  void _followFocus() {
    final previous = _lastFocus;
    final focused = _lastFocus = FocusManager.instance.primaryFocus;
    final index = _tabFocus.indexWhere((node) => node == focused);
    if (index < 0) return;
    if (previous?.ancestors.contains(_header) ?? false) {
      _select(AppTab.values[index]);
    } else if (index != _tab.index) {
      _tabFocus[_tab.index].requestFocus();
    }
  }

  Future<void> _back() async {
    final navigator = _navigator;
    if (navigator != null && await navigator.maybePop()) return;
    if (!mounted) return;
    final television = AppScope.of(context).television;
    final home = _tabs.first;
    if (_tab == home && (!television || _headerFocused)) {
      _armExit();
      return;
    }
    if (_tab == AppTab.explore) _explore.currentState?.refresh();
    _select(home);
    if (television) _tabFocus[home.index].requestFocus();
  }

  void _armExit() {
    const window = Duration(seconds: 2);
    _setState(() {
      _exitWindow = Timer(window, () {
        if (mounted) _setState(() => _exitWindow = null);
      });
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(noticeBar(tr('再按一次返回退出应用'), duration: window));
  }

  Widget _root(AppTab tab) => switch (tab) {
    AppTab.explore => ExplorePage(key: _explore, store: widget.store),
    AppTab.follow => FollowPage(
      store: widget.store,
      updater: _followUpdater,
      entryFocus: _followEntry,
      onExitUp: _tabFocus[AppTab.follow.index].requestFocus,
    ),
    AppTab.history => HistoryPage(store: widget.store, root: true),
    AppTab.mine => MinePage(
      store: widget.store,
      downloads: _downloads!,
      converter: _converter!,
      merges: _merges!,
      entryFocus: _mineEntry,
      onExitUp: _tabFocus[AppTab.mine.index].requestFocus,
    ),
  };
}
