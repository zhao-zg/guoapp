import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_language.dart';
import '../../features/catalog/drama_details.dart';
import '../../storage/local_profiles.dart';
import '../../features/storage/local_store.dart';
import '../../core/models.dart';
import '../../features/sources/module_probe.dart';
import '../../features/sources/source_switch.dart';
import '../../features/sources/source_account.dart';
import '../app_scope.dart';
import '../downloads/download_picker_page.dart';
import '../player/docked_playback_bar.dart';
import '../../features/player/playback_handle.dart';
import '../../features/player/playback_session.dart';
import '../player/playback_page.dart';
import '../reader/comic_reader_page.dart';
import '../reader/novel_reader_page.dart';
import '../shell/app_shell.dart';
import '../search/search_page.dart';
import '../widgets/cover_backdrop.dart';
import '../widgets/cover_image.dart';
import '../widgets/focus_ring.dart';
import '../widgets/follow_button.dart';
import '../theme/motion.dart';
import '../theme/app_theme.dart';
import '../widgets/motion/motion_widgets.dart';
import '../widgets/motion/poster_flight.dart';
import '../widgets/pull_refresh.dart';
import '../widgets/source_picker.dart';
import '../widgets/status_view.dart';
import '../widgets/translated_text.dart';
import '../widgets/choice_panel.dart';
import 'desktop_detail.dart';
import '../settings/source_account_view.dart';
import 'season_strip.dart';
import 'television_detail.dart';

part 'detail_page_metrics.dart';
part 'detail_page_actions.dart';
part 'detail_page_pages.dart';
part 'detail_page_pad.dart';
part 'detail_page_header.dart';
part 'detail_page_episodes.dart';
part 'detail_page_widgets.dart';
part 'detail_page_dialogs.dart';
part 'detail_page_scopes.dart';

Future<void> openDramaDetail(
  BuildContext context,
  LocalStore store,
  Drama drama, {
  bool autoplay = false,
}) {
  final form = AppScope.formFactorOf(context);
  final rawOrigin = PosterFlight.take(drama.id);
  final origin = form == FormFactor.television ? null : rawOrigin;
  final initialRect = origin == null
      ? null
      : measureGlobalRect(origin.coverKey);
  final hasOrigin = origin != null && initialRect != null;
  final openDuration = Motion.of(
    context,
    Duration(milliseconds: hasOrigin ? 340 : 260),
  );
  final closeDuration = Motion.of(
    context,
    Duration(milliseconds: hasOrigin ? 260 : 200),
  );
  final rootNavigator = switch (form) {
    FormFactor.phone || FormFactor.television => true,
    FormFactor.pad || FormFactor.window => false,
  };
  return Navigator.of(context, rootNavigator: rootNavigator).push<void>(
    DetailPageRoute<void>(
      drama: drama,
      origin: hasOrigin ? origin : null,
      initialSourceGlobalRect: initialRect,
      openDuration: openDuration,
      closeDuration: closeDuration,
      builder: (context) =>
          DetailPage(store: store, drama: drama, autoplay: autoplay),
    ),
  );
}

class DetailPage extends StatefulWidget {
  const DetailPage({
    super.key,
    required this.store,
    required this.drama,
    this.autoplay = false,
    this.alternatives = const [],
  });
  final LocalStore store;
  final Drama drama;
  final bool autoplay;

  /// 已知的其它站源条目（聚合搜索带过来的），为空时换源面板自己去搜。
  final List<SourceAlternative> alternatives;

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  DramaDetails? _details;
  PlaybackHandle? _handle;
  bool _watching = false;
  bool _expanded = false;
  var _currentEpisode = GlobalKey();
  String _keyedDrama = '';
  final _groupKeys = <GlobalKey>[];
  final _groupScroll = ScrollController();
  PageController? _groupPager;
  String? _groupPagerDrama;
  int? _groupTarget;
  bool _groupDragging = false;
  final _televisionDetail = GlobalKey<TelevisionDetailState>();
  final _alternatives = <SourceAlternative>[];
  final _played = <Object>{};
  bool _entered = false;
  bool _preopenScheduled = false;
  Object? _exceedsKey;
  bool _exceedsCached = false;
  PlaybackHandle? _watched;
  late final bool _direct =
      !AppScope.of(context).television &&
      widget.store.playbackPreferences.directPlay;
  late bool _autoplayPending = widget.autoplay || _direct;
  late bool _curtain = widget.autoplay || _direct;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_details == null) {
      final scope = AppScope.of(context);
      _details = DramaDetails(scope.repository, widget.store, widget.drama)
        ..addListener(_detailsChanged);
      if (_details!.allowed && !scope.television) {
        PlaybackHandle.warmUp(widget.store.playbackPreferences);
      }
    }
    _details!.setGroupSize(
      AppScope.formFactorOf(context) == FormFactor.pad
          ? wideEpisodeGroupSize
          : phoneEpisodeGroupSize,
    );
    if (_alternatives.isEmpty) _alternatives.addAll(widget.alternatives);
  }

  @override
  void dispose() {
    _handle?.dispose();
    _details?.dispose();
    _groupPager?.dispose();
    _groupScroll.dispose();
    super.dispose();
  }

  void _setState(VoidCallback fn) => setState(fn);

  bool get _canDownload =>
      AppScope.of(context).repository.supportsDownloads &&
      widget.store.canDownload &&
      !(_details?.live ?? false) &&
      !(_details?.drama.isReading ?? false);

  bool get _ready => !_details!.loading && _details!.episodes.isNotEmpty;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _details!,
    builder: (context, _) {
      final details = _details!;
      _renewKeys(details.drama.id);
      final form = AppScope.formFactorOf(context);
      if (!details.allowed) {
        if (form == FormFactor.window) {
          return const DesktopDetailAccessDenied();
        }
        return Scaffold(
          appBar: AppBar(),
          body: StatusView(
            title: tr('当前用户无权访问'),
            message: tr('请返回剧库后重新选择。'),
            icon: Icons.lock_outline_rounded,
          ),
        );
      }
      if (_curtain) {
        return form == FormFactor.window
            ? DesktopDetailTransition(drama: widget.drama)
            : _transition(widget.drama);
      }
      if (form == FormFactor.television) return _televisionPage(details);
      if (form == FormFactor.window) return _desktopPage(details);
      if (form == FormFactor.phone) return _phonePage(details);
      return _padPage(details);
    },
  );

  PreferredSizeWidget _appBar(DramaDetails details, double height) {
    final colors = Theme.of(context).colorScheme;
    return AppBar(
      toolbarHeight: height,
      backgroundColor: WidgetStateColor.resolveWith(
        (states) => states.contains(WidgetState.scrolledUnder)
            ? colors.surfaceContainer
            : Colors.transparent,
      ),
      actions: [
        if (sourceAccountAvailable(widget.drama.source)) ...[
          SourceAccountButton(
            source: widget.drama.source,
            admin: true,
            onChanged: () => unawaited(_refresh()),
          ),
          const SizedBox(width: 4),
        ],
        IconButton(
          tooltip: tr('更新剧集信息'),
          onPressed: details.loading ? null : _refresh,
          icon: const Icon(Icons.refresh_rounded),
        ),
        const SizedBox(width: 4),
      ],
    );
  }

  Widget _withBackdrop(Drama drama, double height, Widget child) {
    final theme = Theme.of(context);
    final surface = theme.colorScheme.surface;
    return Stack(
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: height,
          child: CoverBackdrop(
            drama: drama,
            sigma: 36,
            opacity: theme.brightness == Brightness.dark ? 0.55 : 0.45,
            overlay: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: const [0, 0.92],
              colors: [surface.withValues(alpha: 0), surface],
            ),
          ),
        ),
        child,
      ],
    );
  }

  Widget _enter(int index, Widget child) => EnterOnce(
    id: 'section-$index',
    played: _played,
    index: index,
    child: child,
  );

  Widget _desktopPage(DramaDetails details) => DesktopDetailView(
    details: details,
    store: widget.store,
    ready: _ready,
    canDownload: _canDownload,
    onRefresh: () => unawaited(_refresh()),
    onPlay: (index, {resume = false}) =>
        unawaited(_play(index, resume: resume)),
    onDownload: _download,
    onSwitchSource: widget.store.sources.length > 1
        ? () => unawaited(_switchSource())
        : null,
    onSearchTag: (tag) => _searchTag(details.drama, tag),
    onSelectSeason: (season) => unawaited(_selectSeason(season)),
    onManageOtherFollows: () => _manageOtherFollows(details.drama),
  );

  void _searchTag(Drama drama, String tag) => unawaited(
    openPage<void>(
      context,
      (_) => SearchPage(
        store: widget.store,
        source: SourceSite.byId(drama.source),
        query: tag,
        tag: tag,
        seed: drama,
      ),
    ),
  );
}
