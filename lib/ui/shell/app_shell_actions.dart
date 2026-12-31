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
}
