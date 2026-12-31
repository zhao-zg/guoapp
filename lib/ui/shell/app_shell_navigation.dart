part of 'app_shell.dart';

class _PhoneBottomBar extends StatelessWidget {
  const _PhoneBottomBar({
    required this.choiceSheet,
    required this.foreground,
    required this.covered,
    required this.store,
    required this.preferences,
    required this.dockBuilder,
  });

  final Animation<double>? choiceSheet;
  final bool foreground;
  final bool covered;
  final LocalStore store;
  final DockPreferences preferences;
  final Widget Function(double bottomInset) dockBuilder;

  @override
  Widget build(BuildContext context) {
    final classic = preferences.style == DockStyle.classic;
    final hidden = preferences.autoHide
        ? context.dependOnInheritedWidgetOfExactType<ShellBars>()!.hidden
        : const AlwaysStoppedAnimation<double>(0.0);
    final extent = NavigationDock.extentOf(context, style: preferences.style);
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final reserveDock = !covered && !keyboardOpen;
    final sheet = choiceSheet;
    final visible = reserveDock && (foreground || sheet != null);
    final playback = DockedPlaybackBar(store: store);
    final bottomInset = keyboardOpen
        ? MediaQuery.paddingOf(context).bottom
        : MediaQuery.viewPaddingOf(context).bottom;
    final dock = dockBuilder(classic ? bottomInset : 0.0);
    final content = AnimatedBuilder(
      animation: sheet == null ? hidden : Listenable.merge([hidden, sheet]),
      child: dock,
      builder: (context, child) {
        final dockHidden = visible
            ? lerpDouble(hidden.value, 1, sheet?.value ?? 0)!
            : 1.0;
        final active = foreground && sheet == null && dockHidden < 1;
        final shift = reserveDock ? extent * dockHidden : 0.0;
        return Transform.translate(
          offset: Offset(0, shift),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              playback,
              Align(
                alignment: Alignment.topCenter,
                heightFactor: reserveDock ? 1 : 0,
                child: Transform.translate(
                  offset: Offset(0, bottomInset * dockHidden),
                  child: TickerMode(
                    enabled: dockHidden < 1,
                    child: ExcludeFocus(
                      excluding: !active,
                      child: IgnorePointer(ignoring: !active, child: child),
                    ),
                  ),
                ),
              ),
              if (classic && !reserveDock && bottomInset > 0)
                SizedBox(height: bottomInset),
            ],
          ),
        );
      },
    );
    return ClipRect(
      child: classic
          ? content
          : SafeArea(
              top: false,
              left: false,
              right: false,
              maintainBottomViewPadding: !keyboardOpen,
              child: content,
            ),
    );
  }
}

class ShellTabForeground extends InheritedWidget {
  const ShellTabForeground({
    super.key,
    required this.foreground,
    required super.child,
  });

  final bool foreground;

  static bool of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<ShellTabForeground>()
          ?.foreground ??
      true;

  @override
  bool updateShouldNotify(ShellTabForeground oldWidget) =>
      foreground != oldWidget.foreground;
}

class _FreezeOffstage extends StatefulWidget {
  const _FreezeOffstage({required this.frozen, required this.child});
  final bool frozen;
  final Widget child;

  @override
  State<_FreezeOffstage> createState() => _FreezeOffstageState();
}

class _FreezeOffstageState extends State<_FreezeOffstage> {
  MediaQueryData? _mediaQuery;

  @override
  Widget build(BuildContext context) {
    final live = !widget.frozen || _mediaQuery == null;
    if (live) {
      _mediaQuery = MediaQuery.of(context);
    }
    return ShellTabForeground(
      foreground: !widget.frozen,
      child: MediaQuery(
        data: _mediaQuery!,
        child: _FreezeLayoutOffstage(
          frozen: widget.frozen,
          child: widget.child,
        ),
      ),
    );
  }
}

class _FreezeLayoutOffstage extends SingleChildRenderObjectWidget {
  const _FreezeLayoutOffstage({required this.frozen, required super.child});
  final bool frozen;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFreezeLayoutOffstage(frozen);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderFreezeLayoutOffstage renderObject,
  ) {
    renderObject.frozen = frozen;
  }
}

class _RenderFreezeLayoutOffstage extends RenderProxyBox {
  _RenderFreezeLayoutOffstage(this._frozen);
  bool _frozen;
  bool _hasLaidOutChild = false;

  set frozen(bool value) {
    if (_frozen == value) return;
    _frozen = value;
    if (!_frozen) markNeedsLayout();
  }

  @override
  void adoptChild(RenderObject child) {
    _hasLaidOutChild = false;
    super.adoptChild(child);
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    final bounded = constraints.hasBoundedWidth && constraints.hasBoundedHeight;
    if (_frozen && _hasLaidOutChild && bounded) {
      size = constraints.biggest;
      return;
    }
    if (bounded) {
      size = constraints.biggest;
      child.layout(BoxConstraints.tight(size), parentUsesSize: false);
    } else {
      child.layout(constraints, parentUsesSize: true);
      size = child.size;
    }
    _hasLaidOutChild = true;
  }
}

// Adapted from LimbusCalc's lib/shell/navigation.dart (GPL-3.0).
