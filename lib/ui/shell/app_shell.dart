import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../core/page_animation.dart';
import '../theme/app_theme.dart';
import 'page_transition.dart';
import '../../core/app_language.dart';
import '../../storage/dock_preferences.dart';
import '../settings/settings_page.dart';
import '../../features/downloads/download_converter.dart';
import '../../features/downloads/merge_queue.dart';
import '../../features/downloads/download_overview.dart';
import '../../features/follow/follow_updater.dart';
import '../../features/storage/local_store.dart';
import '../../core/models.dart';
import '../app_scope.dart';
import '../explore/explore_page.dart';
import '../explore/source_actions.dart';
import '../follow/follow_page.dart';
import '../history/history_page.dart';
import '../mine/mine_page.dart';
import '../player/docked_playback_bar.dart';
import '../update_prompt.dart';
import '../modules/first_run_modules.dart';
import '../modules/module_install.dart';
import '../live/live_page.dart';
import '../widgets/bar_button.dart';
import '../widgets/page_header.dart';
import 'navigation_dock.dart';
import '../theme/motion.dart';
import '../widgets/focus_ring.dart';
import '../widgets/motion/motion_widgets.dart';
import '../widgets/notice_bar.dart';
import '../widgets/source_bar.dart';

part 'app_shell_actions.dart';
part 'app_shell_layout.dart';
part 'app_shell_navigation.dart';
part 'app_shell_rail.dart';

enum AppTab {
  explore('发现', Icons.explore_outlined, Icons.explore),
  follow('追剧', Icons.bookmark_border_rounded, Icons.bookmark_rounded),
  history('历史', Icons.history_rounded, Icons.history_rounded),
  mine('我的', Icons.person_outline_rounded, Icons.person_rounded);

  const AppTab(this._label, this.icon, this.selectedIcon);
  final String _label;
  String get label => tr(_label);
  final IconData icon;
  final IconData selectedIcon;
}

Future<T?> openPage<T>(BuildContext context, WidgetBuilder builder) =>
    Navigator.of(
      context,
      rootNavigator: switch (AppScope.formFactorOf(context)) {
        FormFactor.phone || FormFactor.television => true,
        FormFactor.pad || FormFactor.window => false,
      },
    ).push(MaterialPageRoute<T>(builder: builder));

class ShellForeground extends InheritedWidget {
  const ShellForeground({
    super.key,
    required this.foreground,
    required super.child,
  });
  final bool foreground;

  static bool of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<ShellForeground>()
          ?.foreground ??
      true;

  @override
  bool updateShouldNotify(ShellForeground oldWidget) =>
      foreground != oldWidget.foreground;
}

class ShellBars extends InheritedWidget {
  const ShellBars({super.key, required this.hidden, required super.child});

  final Animation<double> hidden;

  @override
  bool updateShouldNotify(ShellBars oldWidget) => hidden != oldWidget.hidden;
}

class SlideOnScroll extends StatelessWidget {
  const SlideOnScroll({super.key, required this.distance, required this.child});

  final double distance;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final hidden = context
        .dependOnInheritedWidgetOfExactType<ShellBars>()
        ?.hidden;
    if (hidden == null) return child;
    return AnimatedBuilder(
      animation: hidden,
      child: child,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, distance * hidden.value),
        child: child,
      ),
    );
  }
}

class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.store});
  final LocalStore store;

  @override
  State<AppShell> createState() => AppShellState();
}

class AppShellState extends State<AppShell>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  void _setState(VoidCallback fn) => setState(fn);
  final _navigators = [
    for (final _ in AppTab.values) GlobalKey<NavigatorState>(),
  ];
  final _tabFocus = [for (final _ in AppTab.values) FocusNode()];
  final _tabScrolls = [for (final _ in AppTab.values) ScrollController()];
  final _followEntry = FocusNode();
  final _mineEntry = FocusNode();
  final _searchEntry = FocusNode();
  final _header = FocusNode();
  final _televisionTabs = GlobalKey();
  final _pagesKey = GlobalKey();
  final _explore = GlobalKey<ExplorePageState>();
  late final _bars = AnimationController(vsync: this);
  late var _tab = widget.store.canBrowse ? AppTab.explore : AppTab.follow;
  late final _visitedTabs = <AppTab>{_tab};
  var _headerFocused = false;
  FocusNode? _lastFocus;
  Timer? _exitWindow;
  Timer? _startupTimer;
  DownloadOverview? _downloads;
  DownloadConverter? _converter;
  MergeQueue? _merges;
  FollowUpdater? _followUpdater;
  String _lastSource = '';

  NavigatorState? get _navigator => _navigators[_tab.index].currentState;

  bool get canPopCurrentTab => _navigator?.canPop() ?? false;

  Future<bool> popCurrentTab() async {
    final navigator = _navigator;
    if (navigator == null || !navigator.canPop()) return false;
    return navigator.maybePop();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addListener(_followFocus);
    _lastSource = widget.store.source;
    widget.store.addListener(_sourceChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        await offerRestoredModules(context, widget.store);
      } catch (_) {}
      if (!mounted) return;
      startBackgroundStartupTasks(context, widget.store);
      try {
        await offerFirstRunModules(context, widget.store);
      } catch (_) {}
      if (!mounted) return;
      _startupTimer = Timer(const Duration(seconds: 2), () {
        if (!mounted) return;
        unawaited(runStartupChecks(context, widget.store));
      });
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_downloads == null) {
      final overview = DownloadOverview(
        AppScope.of(context).repository,
        widget.store,
      );
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
        overview.setForeground(false);
      }
      _downloads = overview;
    }
    _converter ??= DownloadConverter(
      AppScope.of(context).repository,
      _downloads!,
    );
    _merges ??= MergeQueue(AppScope.of(context).repository)
      ..onFinished = _mergeFinished;
    _followUpdater ??= FollowUpdater(
      AppScope.of(context).repository,
      widget.store,
    )..start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _downloads?.setForeground(true);
        _followUpdater?.trigger(delay: const Duration(seconds: 3));
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        _downloads?.setForeground(false);
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_sourceChanged);
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_followFocus);
    for (final node in _tabFocus) {
      node.dispose();
    }
    for (final scroll in _tabScrolls) {
      scroll.dispose();
    }
    _followEntry.dispose();
    _mineEntry.dispose();
    _searchEntry.dispose();
    _header.dispose();
    _bars.dispose();
    _exitWindow?.cancel();
    _startupTimer?.cancel();
    _converter?.dispose();
    _merges?.dispose();
    _downloads?.dispose();
    _followUpdater?.dispose();
    super.dispose();
  }

  List<AppTab> get _tabs => [
    for (final tab in AppTab.values)
      if (switch (tab) {
        AppTab.explore => widget.store.canBrowse,
        AppTab.history => widget.store.historyTab,
        AppTab.follow || AppTab.mine => true,
      })
        tab,
  ];

  /// 站源变了（换源、停用当前模块后自动回退）就回到发现页：
  /// 站源的内容只在发现页展示，留在追剧/我的里会让人以为没生效。

  @override
  Widget build(BuildContext context) {
    final television = AppScope.of(context).television;
    final tabs = _tabs;
    final home = tabs.first;
    if (!tabs.contains(_tab)) _tab = home;
    _visitedTabs.add(_tab);
    final stack = NotificationListener<NavigationNotification>(
      onNotification: (_) {
        setState(() {});
        return false;
      },
      child: AnimatedPageStack(
        key: _pagesKey,
        fullWidthSlide: AppScope.formFactorOf(context) == FormFactor.window,
        animation: television
            ? PageAnimation.none
            : PageAnimationScope.of(context),
        fadeLeadingEdge: switch (AppScope.formFactorOf(context)) {
          FormFactor.window || FormFactor.pad => true,
          _ => false,
        },
        index: _tab.index,
        children: [
          for (final tab in AppTab.values)
            if ((tab == AppTab.explore && !widget.store.canBrowse) ||
                !_visitedTabs.contains(tab))
              const SizedBox.shrink()
            else
              _FreezeOffstage(
                frozen: tab != _tab,
                child: Navigator(
                  key: _navigators[tab.index],
                  routeTraversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
                  routeDirectionalTraversalEdgeBehavior:
                      TraversalEdgeBehavior.parentScope,
                  onGenerateInitialRoutes: (_, _) => [
                    MaterialPageRoute<void>(
                      builder: (_) => PrimaryScrollController(
                        controller: _tabScrolls[tab.index],
                        child: _root(tab),
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
    final foreground = ModalRoute.isCurrentOf(context) ?? true;
    final pages = ShellForeground(foreground: foreground, child: stack);
    final covered = _navigator?.canPop() ?? false;
    return PopScope(
      canPop:
          _exitWindow != null &&
          _tab == home &&
          !covered &&
          (!television || _headerFocused),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: switch (AppScope.formFactorOf(context)) {
        FormFactor.phone => () {
          final dockPrefs = widget.store.dockPreferences;
          return ShellBars(
            hidden: _bars,
            child: Scaffold(
              extendBody: true,
              body: NotificationListener<ScrollNotification>(
                onNotification: foreground && !covered ? _scrolled : null,
                child: pages,
              ),
              bottomNavigationBar: _PhoneBottomBar(
                foreground: foreground,
                covered: covered,
                store: widget.store,
                preferences: dockPrefs,
                dockBuilder: (bottomInset) => NavigationDock(
                  translation: dockPrefs.autoHide ? _bars : null,
                  preferences: dockPrefs,
                  bottomInset: bottomInset,
                  selectedIndex: tabs.indexOf(_tab),
                  onSelected: (index) => _tap(tabs[index]),
                  destinations: [
                    for (final tab in tabs)
                      NavigationDestination(
                        key: ValueKey('nav-${tab.name}'),
                        icon: _badged(tab, Icon(tab.icon)),
                        selectedIcon: _badged(tab, Icon(tab.selectedIcon)),
                        label: tab.label,
                      ),
                  ],
                ),
              ),
            ),
          );
        }(),
        FormFactor.window when !widget.store.desktopSidebar => _desktop(pages),
        FormFactor.pad || FormFactor.window => _wide(pages),
        FormFactor.television => Scaffold(
          body: SafeArea(
            child: Column(
              children: [
                if (!covered)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      televisionInset,
                      27,
                      televisionInset,
                      8,
                    ),
                    child: Focus(
                      focusNode: _header,
                      canRequestFocus: false,
                      skipTraversal: true,
                      onFocusChange: (focused) =>
                          setState(() => _headerFocused = focused),
                      onKeyEvent: (_, event) {
                        final entry = switch (_tab) {
                          AppTab.follow => _followEntry,
                          AppTab.mine => _mineEntry,
                          AppTab.explore || AppTab.history => null,
                        };
                        if (event is KeyUpEvent ||
                            event.logicalKey != LogicalKeyboardKey.arrowDown ||
                            entry?.context == null) {
                          return KeyEventResult.ignored;
                        }
                        revealFocus(entry!);
                        return KeyEventResult.handled;
                      },
                      child: _televisionHeader(),
                    ),
                  ),
                Expanded(child: pages),
              ],
            ),
          ),
        ),
      },
    );
  }
}
