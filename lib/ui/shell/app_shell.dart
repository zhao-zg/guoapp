import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import '../../core/app_language.dart';
import '../../storage/dock_preferences.dart';
import '../settings/settings_page.dart';
import '../../features/downloads/download_converter.dart';
import '../../features/downloads/merge_queue.dart';
import '../../features/downloads/download_overview.dart';
import '../../features/follow/follow_updater.dart';
import '../../features/storage/local_store.dart';
import '../../core/models.dart';
import '../../core/ranking_models.dart';
import '../app_scope.dart';
import '../downloads/downloads_page.dart';
import '../modules/modules_page.dart';
import '../search/search_page.dart';
import '../explore/categories_page.dart';
import '../explore/explore_page.dart';
import '../explore/ranking_page.dart';
import '../explore/source_actions.dart';
import '../explore/source_switch_page.dart';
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
  mine('我的', Icons.person_outline_rounded, Icons.person_rounded),
  categories('分类', Icons.grid_view_outlined, Icons.grid_view_outlined);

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
    ).push(SecondaryPageRoute<T>(builder: builder));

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
  const ShellBars({
    super.key,
    required this.hidden,
    required this.onChoiceSheet,
    required super.child,
  });

  final ValueChanged<ModalBottomSheetRoute<dynamic>> onChoiceSheet;

  final ValueListenable<double> hidden;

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
    with WidgetsBindingObserver, TickerProviderStateMixin {
  final _navigators = [
    for (final _ in AppTab.values) GlobalKey<NavigatorState>(),
  ];
  late final _tabNavigators = [
    for (final tab in AppTab.values)
      Navigator(
        key: _navigators[tab.index],
        routeTraversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
        routeDirectionalTraversalEdgeBehavior:
            TraversalEdgeBehavior.parentScope,
        onGenerateInitialRoutes: (_, _) => [
          MaterialPageRoute<void>(
            builder: (_) => PrimaryScrollController(
              controller: _tabScrolls[tab.index],
              child: TabEntrance(
                epoch: _tabEntrance[tab.index],
                child: _root(tab),
              ),
            ),
          ),
        ],
      ),
  ];
  final _tabFocus = [for (final _ in AppTab.values) FocusNode()];
  final _tabScrolls = [for (final _ in AppTab.values) ScrollController()];
  final _tabEntrance = [for (final _ in AppTab.values) ValueNotifier<int>(0)];
  final _railEntrances = <MaterialPageRoute<void>, ValueNotifier<int>>{};
  final _followEntry = FocusNode();
  final _mineEntry = FocusNode();
  final _searchEntry = FocusNode();
  final _header = FocusNode();
  final _televisionTabs = GlobalKey();
  final _pagesKey = GlobalKey();
  final _explore = GlobalKey<ExplorePageState>();
  final _bars = ValueNotifier<double>(0);
  Animation<double>? _choiceSheet;
  late final AnimationController _barSnap;
  double _barSnapFrom = 0;
  double _barSnapTo = 0;
  late var _tab = widget.store.canBrowse ? AppTab.explore : AppTab.follow;
  late final _visitedTabs = <AppTab>{_tab};
  AppTab _categoriesOrigin = AppTab.explore;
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

  List<RankingBoard> _allRankingBoards = const [];
  Object? _rankingSignature;
  int _rankingRequest = 0;

  bool get canPopCurrentTab =>
      _tab == AppTab.categories || (_navigator?.canPop() ?? false);

  Future<bool> popCurrentTab() async {
    final navigator = _navigator;
    if (navigator != null && navigator.canPop()) return navigator.maybePop();
    return _returnFromCategories();
  }

  bool _returnFromCategories() {
    if (_tab != AppTab.categories) return false;
    final tabs = _tabs;
    _select(tabs.contains(_categoriesOrigin) ? _categoriesOrigin : tabs.first);
    return true;
  }

  @override
  void initState() {
    super.initState();
    _barSnap = AnimationController(vsync: this, duration: Motion.short)
      ..addListener(() {
        _bars.value = lerpDouble(
          _barSnapFrom,
          _barSnapTo,
          Curves.easeOutCubic.transform(_barSnap.value),
        )!;
      });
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
    _syncRankingBoards();
  }

  void _syncRankingBoards() {
    final signature = (
      widget.store.canBrowse,
      widget.store.profile.id,
      SourceSite.values,
    );
    if (signature == _rankingSignature) return;
    _rankingSignature = signature;
    final request = ++_rankingRequest;
    if (!widget.store.canBrowse) {
      _allRankingBoards = const [];
      return;
    }
    final repository = AppScope.of(context).repository;
    unawaited(
      repository.rankingBoards().then((boards) {
        if (!mounted || request != _rankingRequest) return;
        if (_sameRankingBoards(_allRankingBoards, boards)) return;
        setState(() => _allRankingBoards = boards);
      }, onError: (_) {}),
    );
  }

  bool _sameRankingBoards(List<RankingBoard> a, List<RankingBoard> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].source != b[i].source ||
          a[i].name != b[i].name) {
        return false;
      }
    }
    return true;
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
    for (final entrance in _tabEntrance) {
      entrance.dispose();
    }
    for (final entrance in _railEntrances.values) {
      entrance.dispose();
    }
    _railEntrances.clear();
    _followEntry.dispose();
    _mineEntry.dispose();
    _searchEntry.dispose();
    _header.dispose();
    _barSnap.dispose();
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
        AppTab.categories =>
          widget.store.canBrowse &&
              AppScope.formFactorOf(context) == FormFactor.window,
        AppTab.history => widget.store.historyTab,
        AppTab.mine => AppScope.formFactorOf(context) != FormFactor.window,
        AppTab.follow => true,
      })
        tab,
  ];

  void _select(AppTab tab) {
    final switching = tab != _tab;
    if (tab == AppTab.categories && _tab != tab) _categoriesOrigin = _tab;
    _barSnap.stop();
    _bars.value = 0;
    _visitedTabs.add(tab);
    setState(() => _tab = tab);
    if (switching &&
        !(_navigators[tab.index].currentState?.canPop() ?? false)) {
      _tabEntrance[tab.index].value++;
    }
    if (AppScope.of(context).television) _restoreTabFocus();
    if (tab != AppTab.follow) return;
    if (AppScope.formFactorOf(context) == FormFactor.window) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _tab == AppTab.follow && !canPopCurrentTab) {
          _followUpdater?.trigger();
        }
      });
    } else {
      _followUpdater?.trigger();
    }
  }

  bool _scrolled(ScrollNotification notification) {
    final metrics = notification.metrics;
    if (metrics.axis != Axis.vertical) {
      if (notification is ScrollStartNotification && metrics is PageMetrics) {
        _barSnap.stop();
        _bars.value = 0;
      }
      return false;
    }
    if (notification is ScrollUpdateNotification) {
      if (_barSnap.isAnimating) _barSnap.stop();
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
      _snapBars(hide ? 1 : 0);
    }
    return false;
  }

  void _followSheet(ModalBottomSheetRoute<dynamic> route) {
    final animation = route.animation!;
    setState(() => _choiceSheet = animation);
    route.completed.whenComplete(() {
      if (mounted && _choiceSheet == animation) {
        setState(() => _choiceSheet = null);
      }
    });
  }

  void _snapBars(double target) {
    if (_bars.value == target) return;
    _barSnap.stop();
    _barSnapFrom = _bars.value;
    _barSnapTo = target;
    final duration = Motion.of(context, Motion.short);
    if (duration == Duration.zero) {
      _bars.value = target;
      return;
    }
    _barSnap
      ..duration = duration
      ..forward(from: 0);
  }

  void _tap(AppTab tab) {
    if (tab != _tab) return _select(tab);
    final navigator = _navigator;
    if (navigator != null && navigator.canPop()) {
      navigator.popUntil((route) => route.isFirst);
      _tabEntrance[tab.index].value++;
      return;
    }
    if (tab == AppTab.explore) return _explore.currentState?.reselect();
    for (final position in _tabScrolls[tab.index].positions) {
      if (position.pixels <= position.minScrollExtent) continue;
      unawaited(
        position.moveTo(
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
    if (!mounted || _returnFromCategories()) return;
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
    setState(() {
      _exitWindow = Timer(window, () {
        if (mounted) setState(() => _exitWindow = null);
      });
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(noticeBar(tr('再按一次返回退出应用'), duration: window));
  }

  Widget _root(AppTab tab) => switch (tab) {
    AppTab.explore => ExplorePage(key: _explore, store: widget.store),
    AppTab.categories => CategoriesPage(store: widget.store),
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

  @override
  Widget build(BuildContext context) {
    _syncRankingBoards();
    final television = AppScope.of(context).television;
    final form = AppScope.formFactorOf(context);
    final tabs = _tabs;
    final home = tabs.first;
    if (!tabs.contains(_tab)) _tab = home;
    _visitedTabs.add(_tab);
    final covered = canPopCurrentTab;
    final stack = NotificationListener<NavigationNotification>(
      onNotification: (_) {
        if (canPopCurrentTab != covered) setState(() {});
        return false;
      },
      child: IndexedStack(
        key: _pagesKey,
        sizing: StackFit.expand,
        index: _tab.index,
        children: [
          for (final tab in AppTab.values)
            if (!widget.store.canBrowse &&
                    (tab == AppTab.explore || tab == AppTab.categories) ||
                !_visitedTabs.contains(tab))
              const SizedBox.shrink()
            else
              TickerMode(
                enabled: tab == _tab,
                child: _FreezeOffstage(
                  frozen: tab != _tab,
                  child: _tabNavigators[tab.index],
                ),
              ),
        ],
      ),
    );
    final foreground = ModalRoute.isCurrentOf(context) ?? true;
    final pages = ShellForeground(foreground: foreground, child: stack);
    return PopScope(
      canPop:
          _exitWindow != null &&
          _tab == home &&
          !covered &&
          (!television || _headerFocused),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: switch (form) {
        FormFactor.phone => () {
          final dockPrefs = widget.store.dockPreferences;
          return ShellBars(
            hidden: _bars,
            onChoiceSheet: _followSheet,
            child: Scaffold(
              extendBody: true,
              body: NotificationListener<ScrollNotification>(
                onNotification: foreground && !covered ? _scrolled : null,
                child: pages,
              ),
              bottomNavigationBar: _PhoneBottomBar(
                choiceSheet: _choiceSheet,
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
                  destinations: _dockDestinations(tabs),
                ),
              ),
            ),
          );
        }(),
        FormFactor.pad || FormFactor.window => _wide(pages, tabs),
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
                          AppTab.explore ||
                          AppTab.history ||
                          AppTab.categories => null,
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

  List<NavigationDestination> _dockDestinations(List<AppTab> tabs) => [
    for (final tab in tabs)
      NavigationDestination(
        key: ValueKey('nav-${tab.name}'),
        icon: _badged(tab, Icon(tab.icon)),
        selectedIcon: tab.icon == tab.selectedIcon
            ? null
            : _badged(tab, Icon(tab.selectedIcon)),
        label: tab.label,
      ),
  ];

  Widget _badged(AppTab tab, Widget icon) => tab == AppTab.mine
      ? _DownloadBadge(downloads: _downloads!, child: icon)
      : icon;

  final _railRoutes = <AppTab, List<MaterialPageRoute<void>>>{};

  Future<void> _openRailPage(String name, WidgetBuilder builder) async {
    final navigator = _navigator;
    if (navigator == null) return;
    final routes = _railRoutes.putIfAbsent(_tab, () => []);
    final existing = routes
        .where((route) => route.settings.name == name && route.isActive)
        .firstOrNull;
    if (existing != null) {
      final wasCurrent = existing.isCurrent;
      navigator.popUntil((route) => route == existing);
      if (!wasCurrent) _railEntrances[existing]?.value++;
      return;
    }
    final entrance = ValueNotifier<int>(0);
    final route = MaterialPageRoute<void>(
      settings: RouteSettings(name: name),
      builder: (context) =>
          TabEntrance(epoch: entrance, child: builder(context)),
    );
    _railEntrances[route] = entrance;
    setState(() => routes.add(route));
    await navigator.push(route);
    _railEntrances.remove(route)?.dispose();
    if (mounted) setState(() => routes.remove(route));
  }

  void _showSourceHome() {
    if (!mounted || !widget.store.canBrowse) return;
    if (_railRoutes[_tab]?.lastOrNull?.settings.name != 'sources') return;
    _navigator?.popUntil((route) => route.isFirst);
    if (_tab != AppTab.explore) {
      _navigators[AppTab.explore.index].currentState?.popUntil(
        (route) => route.isFirst,
      );
      _select(AppTab.explore);
    } else {
      _tabEntrance[AppTab.explore.index].value++;
    }
  }

  List<_RailDestination> _destinations(bool window) {
    final store = widget.store;
    final source = store.source;
    final hasLiveSource = store.sources.any(
      (site) => site.live && store.allowsSource(site.id),
    );
    final active = window ? _railRoutes[_tab]?.lastOrNull?.settings.name : null;
    final currentBoards = source.isEmpty
        ? const <RankingBoard>[]
        : [
            for (final board in _allRankingBoards)
              if (board.source == source) board,
          ];
    _RailDestination tab(AppTab tab) => _RailDestination(
      tab.name,
      tab.label,
      tab.icon,
      () {
        if (window &&
            tab != _tab &&
            (tab == AppTab.categories ||
                (_railRoutes[tab]?.isNotEmpty ?? false))) {
          _navigators[tab.index].currentState?.popUntil(
            (route) => route.isFirst,
          );
        }
        _tap(tab);
      },
      selected: active == null && _tab == tab,
      startsGroup: window && tab == AppTab.follow,
      selectedIcon: tab.selectedIcon,
      badge: !window && tab == AppTab.mine ? _downloads : null,
    );
    if (!window) return _tabs.map(tab).toList();
    _RailDestination page(
      String name,
      String label,
      IconData icon,
      WidgetBuilder builder, {
      DownloadOverview? badge,
      bool pinToBottom = false,
    }) => _RailDestination(
      name,
      label,
      icon,
      () => _openRailPage(name, builder),
      selected: active == name,
      pinToBottom: pinToBottom,
      badge: badge,
    );
    return [
      if (store.canBrowse) ...[
        tab(AppTab.explore),
        if (source.isNotEmpty) ...[
          page(
            'search',
            tr('搜索'),
            Icons.search_rounded,
            (_) => SearchPage(store: store),
          ),
        ],
        if (hasLiveSource)
          page(
            'live',
            tr('电视直播'),
            Icons.live_tv_rounded,
            (_) => LivePage(store: store),
          ),
        tab(AppTab.categories),
        if (currentBoards.isNotEmpty)
          page(
            'ranking',
            tr('排行榜'),
            Icons.leaderboard_outlined,
            (_) => RankingsPage(store: store, initialBoards: currentBoards),
          ),
      ],
      tab(AppTab.follow),
      if (store.historyTab) tab(AppTab.history),
      if (store.canDownload)
        page(
          'downloads',
          tr('下载'),
          Icons.download_outlined,
          (_) => DownloadsPage(
            store: store,
            downloads: _downloads!,
            converter: _converter!,
            merges: _merges!,
          ),
          badge: _downloads,
        ),
      if (store.canBrowse)
        page(
          'sources',
          source.isEmpty ? tr('切换站源') : SourceSite.byId(source).name,
          Icons.swap_horiz_rounded,
          (_) => SourceSwitchPage(store: store, onSelected: _showSourceHome),
          pinToBottom: true,
        ),
      if (store.profile.admin)
        page(
          'modules',
          tr('模块'),
          Icons.extension_outlined,
          (_) => ModulesPage(store: store),
          pinToBottom: true,
        ),
      page(
        'users',
        store.profile.name,
        Icons.switch_account_outlined,
        (context) => usersPage(context, store),
      ),
    ];
  }

  Widget _wide(Widget pages, List<AppTab> tabs) {
    final window = AppScope.formFactorOf(context) == FormFactor.window;
    final useRail =
        window ||
        (AppScope.roomyOf(context) &&
            MediaQuery.orientationOf(context) == Orientation.landscape);
    final showDock = !useRail && MediaQuery.viewInsetsOf(context).bottom == 0;
    final destinations =
        window || AppScope.formFactorOf(context) == FormFactor.pad
        ? _destinations(window)
        : null;
    final bodyContent = Column(
      children: [
        Expanded(child: pages),
        DockedPlaybackBar(store: widget.store, bottomInset: !showDock),
      ],
    );
    final inset = MediaQuery.paddingOf(context).left;
    final metrics = window ? _RailMetrics.desktop : _RailMetrics.tablet;
    final target = window
        ? (AppScope.desktopSideBarOf(context) ? 1.0 : 0.0)
        : (useRail ? 1.0 : 0.0);
    return Scaffold(
      bottomNavigationBar: !window
          ? TweenAnimationBuilder<double>(
              tween: Tween<double>(end: showDock ? 1 : 0),
              duration: Motion.of(context, Motion.medium),
              curve: Curves.easeOutCubic,
              builder: (context, progress, child) => progress == 0
                  ? const SizedBox.shrink()
                  : ClipRect(
                      child: Align(
                        alignment: Alignment.topCenter,
                        heightFactor: progress,
                        child: ExcludeFocus(
                          excluding: !showDock && progress > 0,
                          child: IgnorePointer(
                            ignoring: !showDock && progress > 0,
                            child: ExcludeSemantics(
                              excluding: !showDock && progress > 0,
                              child: child,
                            ),
                          ),
                        ),
                      ),
                    ),
              child: NavigationDock(
                preferences: const DockPreferences(
                  style: DockStyle.classic,
                  classicMaterial: DockMaterial.solid,
                  autoHide: false,
                ),
                bottomInset: MediaQuery.paddingOf(context).bottom,
                selectedIndex: tabs.indexOf(_tab),
                onSelected: (index) => _tap(tabs[index]),
                destinations: _dockDestinations(tabs),
              ),
            )
          : null,
      body: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: target),
        duration: Motion.of(context, Motion.medium),
        curve: Curves.easeOutCubic,
        child: RepaintBoundary(
          key: const ValueKey('wide-layout'),
          child: Builder(
            builder: (body) => MediaQuery.removePadding(
              context: body,
              removeLeft: useRail,
              child: bodyContent,
            ),
          ),
        ),
        builder: (context, progress, content) {
          final edge = window
              ? inset +
                    lerpDouble(
                      metrics.compactWidth,
                      metrics.expandedWidth,
                      progress,
                    )!
              : lerpDouble(0, inset + metrics.compactWidth, progress)!;
          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(left: edge, child: content!),
              if (destinations != null && (window || progress > 0))
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: edge,
                  child: ExcludeFocus(
                    excluding: !useRail,
                    child: IgnorePointer(
                      ignoring: !useRail,
                      child: ExcludeSemantics(
                        excluding: !useRail,
                        child: _SideBar(
                          destinations: destinations,
                          metrics: metrics,
                          progress: window ? progress : 0,
                          onSettings: window
                              ? () => openSettings(context, widget.store)
                              : null,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
