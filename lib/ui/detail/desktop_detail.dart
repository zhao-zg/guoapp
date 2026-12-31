import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../core/app_language.dart';
import '../../features/catalog/catalog_sort.dart';
import '../../features/catalog/drama_details.dart';
import '../../storage/local_profiles.dart';
import '../../features/storage/local_store.dart';
import '../../core/models.dart';
import '../app_scope.dart';
import '../settings/settings_rows.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../widgets/cover_image.dart';
import '../widgets/desktop_page_header.dart';
import '../widgets/group_card.dart';
import '../widgets/motion/motion_widgets.dart';
import '../widgets/motion/poster_flight.dart';
import '../widgets/status_view.dart';
import '../widgets/translated_text.dart';

part 'desktop_detail_fields.dart';
part 'desktop_detail_episode_header.dart';
part 'desktop_detail_actions.dart';
part 'desktop_detail_season_menu.dart';
part 'desktop_detail_timeline.dart';
part 'desktop_detail_timeline_markers.dart';
part 'desktop_detail_episode_cell.dart';
part 'desktop_detail_follows.dart';
part 'desktop_detail_hero.dart';
part 'desktop_detail_episodes.dart';

const _tabularFigures = [FontFeature.tabularFigures()];
const _namedWindowSize = 20;
const _timelineThreshold = 200;
const _episodeGridGap = 8.0;

int _episodeColumns(double width, {required bool named}) {
  final target = named ? 260.0 : 76.0;
  final minColumns = named ? 1 : 4;
  return math.max(
    minColumns,
    ((width + _episodeGridGap) / (target + _episodeGridGap)).floor(),
  );
}

bool _tintedLightSurface(ColorScheme colors) =>
    colors.brightness != Brightness.dark && colors.surface != Colors.white;

Color _controlSurface(ColorScheme colors, {bool hovered = false}) {
  if (colors.brightness == Brightness.dark) {
    return colors.onSurface.withValues(alpha: hovered ? .13 : .075);
  }
  if (_tintedLightSurface(colors)) {
    return hovered
        ? Color.alphaBlend(
            colors.onSurface.withValues(alpha: .045),
            Colors.white,
          )
        : Colors.white;
  }
  return colors.onSurface.withValues(alpha: hovered ? .09 : .05);
}

Color _menuSurface(ColorScheme colors) {
  if (colors.brightness != Brightness.dark) return colors.surfaceContainerHigh;
  if (colors.surface == Colors.black) return const Color(0xFF16161A);
  return const Color(0xFF1E1F23);
}

Color _hairlineColor(ColorScheme colors) =>
    (colors.brightness == Brightness.dark ? Colors.white : Colors.black)
        .withValues(alpha: colors.brightness == Brightness.dark ? .09 : .08);

Color _strongHairlineColor(ColorScheme colors) =>
    (colors.brightness == Brightness.dark ? Colors.white : Colors.black)
        .withValues(alpha: colors.brightness == Brightness.dark ? .16 : .15);

Color _accentForeground(ColorScheme colors) =>
    colors.brightness == Brightness.dark
    ? Color.lerp(colors.primary, Colors.white, .22)!
    : colors.primary;

double _measureTextWidth(BuildContext context, String text, TextStyle style) {
  final resolved = DefaultTextStyle.of(context).style.merge(style);
  final painter = TextPainter(
    text: TextSpan(text: text, style: resolved),
    maxLines: 1,
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

String _playLabel(DramaDetails details) =>
    details.watch != null && details.episodes.isNotEmpty
    ? tr('继续播放 · 第 {0} 集', [details.episodes[details.resumeIndex].number])
    : tr('立即播放');

String _episodeSummary(Drama drama, int count) =>
    const {'finished', 'completed'}.contains(drama.releaseStatus)
    ? tr('全 {0} 集', [count])
    : tr('更新至 {0} 集', [count]);

Future<bool?> showDesktopVipConfirmDialog(BuildContext context) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  return showDesktopDialog<bool>(
    context,
    builder: (context) => AlertDialog(
      constraints: const BoxConstraints.tightFor(width: 384),
      shape: smoothShape(18, side: BorderSide(color: colors.outlineVariant)),
      scrollable: true,
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
      titleTextStyle: theme.textTheme.titleMedium?.copyWith(fontSize: 17),
      title: Text(tr('这是一集 VIP 内容')),
      contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      contentTextStyle: theme.textTheme.bodyMedium?.copyWith(
        color: colors.onSurfaceVariant,
      ),
      content: Text(tr('站源可能只提供试看或限制播放。')),
      actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      actionsOverflowButtonSpacing: 8,
      actions: [
        DesktopDialogButton(
          label: tr('取消'),
          onPressed: () => Navigator.pop(context, false),
        ),
        DesktopDialogButton(
          label: tr('尝试播放'),
          tone: DesktopDialogButtonTone.primary,
          onPressed: () => Navigator.pop(context, true),
        ),
      ],
    ),
  );
}

class DesktopDetailAccessDenied extends StatelessWidget {
  const DesktopDetailAccessDenied({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          DesktopTokens.pageInset,
          DesktopTokens.headerTop,
          DesktopTokens.pageInset,
          0,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _DesktopNavBar(),
            Expanded(
              child: StatusView(
                title: tr('当前用户无权访问'),
                message: tr('请返回剧库后重新选择。'),
                icon: Icons.lock_outline_rounded,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class DesktopDetailTransition extends StatelessWidget {
  const DesktopDetailTransition({super.key, required this.drama});

  final Drama drama;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            DesktopTokens.pageInset,
            DesktopTokens.headerTop,
            DesktopTokens.pageInset,
            0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _DesktopNavBar(),
              Expanded(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PosterFlightTarget(
                        dramaId: drama.id,
                        radius: AppRadius.item,
                        bordered: true,
                        child: DecoratedBox(
                          position: DecorationPosition.foreground,
                          decoration: ShapeDecoration(
                            shape: smoothShape(
                              AppRadius.item,
                              side: BorderSide(color: _hairlineColor(colors)),
                            ),
                          ),
                          child: SizedBox(
                            width: 140,
                            height: 210,
                            child: DramaCover(
                              drama: drama,
                              radius: AppRadius.item,
                              details: false,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: Text(
                          drama.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                      const SizedBox(height: 18),
                      const SizedBox.square(
                        dimension: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.2),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

ButtonStyle _actionButtonStyle({
  required Color background,
  required Color foreground,
  Color? disabledBackground,
  double radius = DesktopTokens.controlRadius,
  Size minimumSize = const Size(0, 36),
  Size? fixedSize,
  EdgeInsetsGeometry padding = const EdgeInsets.symmetric(horizontal: 14),
}) => FilledButton.styleFrom(
  minimumSize: minimumSize,
  fixedSize: fixedSize,
  padding: padding,
  shape: smoothShape(radius),
  backgroundColor: background,
  foregroundColor: foreground,
  disabledBackgroundColor: disabledBackground,
  elevation: 0,
  splashFactory: NoSplash.splashFactory,
  visualDensity: VisualDensity.standard,
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
).copyWith(overlayColor: AppTheme.overlay(foreground));

class DesktopDetailView extends StatefulWidget {
  const DesktopDetailView({
    super.key,
    required this.details,
    required this.store,
    required this.ready,
    required this.canDownload,
    required this.onRefresh,
    required this.onPlay,
    required this.onDownload,
    required this.onSearchTag,
    required this.onSelectSeason,
    required this.onManageOtherFollows,
    this.onSwitchSource,
  });

  final DramaDetails details;
  final LocalStore store;
  final bool ready;
  final bool canDownload;
  final VoidCallback onRefresh;
  final void Function(int index, {bool resume}) onPlay;
  final VoidCallback onDownload;
  final ValueChanged<String> onSearchTag;
  final ValueChanged<DramaSeason> onSelectSeason;
  final VoidCallback onManageOtherFollows;
  final VoidCallback? onSwitchSource;

  @override
  State<DesktopDetailView> createState() => _DesktopDetailViewState();
}

class _DesktopDetailViewState extends State<DesktopDetailView> {
  final _scroll = ScrollController();
  final _timelineKey = GlobalKey<_EpisodeTimelineState>();
  var _currentCellKey = GlobalKey();

  String _syncedDrama = '';
  int _syncedCount = 0;
  int? _syncedCurrent;
  int _windowStart = 0;
  bool _firstEpisodeReveal = true;
  bool _episodesLoadedAsync = false;
  int? _flashIndex;
  int _flashNonce = 0;
  Timer? _flashTimer;
  bool _expanded = false;
  Object? _exceedsKey;
  bool _exceedsCached = false;

  void _setState(VoidCallback update) => setState(update);

  @override
  void dispose() {
    _flashTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  int _windowSizeFor(List<Episode> episodes) =>
      episodesNamed(episodes) ? _namedWindowSize : wideEpisodeGroupSize;

  bool _usesPagination(List<Episode> episodes) =>
      episodes.length > _windowSizeFor(episodes);

  bool _usesTimeline(List<Episode> episodes) =>
      episodes.length >= _timelineThreshold;

  int _snapWindowStart(int index, int total, int windowSize) {
    if (total <= windowSize) return 0;
    final clamped = index.clamp(0, total - 1);
    return (clamped ~/ windowSize) * windowSize;
  }

  void _syncState(DramaDetails details) {
    final episodes = details.episodes;
    final total = episodes.length;
    final windowSize = _windowSizeFor(episodes);
    final current = details.currentIndex;

    if (details.drama.id != _syncedDrama) {
      _firstEpisodeReveal = _syncedDrama.isEmpty;
      _syncedDrama = details.drama.id;
      _currentCellKey = GlobalKey();
      _syncedCount = total;
      _syncedCurrent = current;
      _episodesLoadedAsync = total == 0;
      _expanded = false;
      _exceedsKey = null;
      _flashIndex = null;
      _windowStart = total == 0
          ? 0
          : _snapWindowStart(details.resumeIndex, total, windowSize);
      return;
    }

    if (total != _syncedCount) {
      final wasEmpty = _syncedCount == 0;
      _syncedCount = total;
      _syncedCurrent = current;
      if (total == 0) {
        _firstEpisodeReveal = false;
        _currentCellKey = GlobalKey();
        _windowStart = 0;
      } else if (wasEmpty) {
        _windowStart = _snapWindowStart(details.resumeIndex, total, windowSize);
      } else {
        _windowStart = _snapWindowStart(_windowStart, total, windowSize);
      }
      return;
    }

    if (current != _syncedCurrent) {
      _syncedCurrent = current;
      if (current != null && _usesPagination(episodes)) {
        final end = math.min(total, _windowStart + windowSize);
        if (current < _windowStart || current >= end) {
          _windowStart = _snapWindowStart(current, total, windowSize);
        }
      }
    }
  }

  void _flashCell(int index) {
    setState(() {
      _flashIndex = index;
      _flashNonce++;
    });
    _flashTimer?.cancel();
    _flashTimer = Timer(const Duration(milliseconds: 780), () {
      if (mounted) setState(() => _flashIndex = null);
    });
  }

  void _locateCurrent(int current) {
    if (_usesPagination(widget.details.episodes)) {
      _jumpToWindow(current, flashIndex: current);
      return;
    }
    _flashCell(current);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _currentCellKey.currentContext;
      if (target == null || !target.mounted) return;
      unawaited(
        Scrollable.ensureVisible(
          target,
          alignment: 0.35,
          duration: Motion.of(target, Motion.short),
          curve: Motion.standard,
        ),
      );
    });
  }

  void _jumpToWindow(int startIndex, {int? flashIndex}) {
    final episodes = widget.details.episodes;
    final total = episodes.length;
    if (total == 0) return;
    final windowSize = _windowSizeFor(episodes);
    final snapped = _snapWindowStart(startIndex, total, windowSize);
    setState(() {
      _windowStart = snapped;
      if (flashIndex != null) {
        _flashIndex = flashIndex;
        _flashNonce++;
      }
    });
    _timelineKey.currentState?.syncSnap(snapped);
    if (flashIndex != null) {
      _flashTimer?.cancel();
      _flashTimer = Timer(const Duration(milliseconds: 780), () {
        if (mounted) setState(() => _flashIndex = null);
      });
    }
  }

  bool _exceeds(String text, TextStyle style, int maxLines, double width) {
    final scaler = MediaQuery.textScalerOf(context);
    final key = (text, style, maxLines, width, scaler);
    if (key == _exceedsKey) return _exceedsCached;
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: maxLines,
      textDirection: Directionality.of(context),
      textScaler: scaler,
    )..layout(maxWidth: width);
    final exceeds = painter.didExceedMaxLines;
    painter.dispose();
    _exceedsKey = key;
    return _exceedsCached = exceeds;
  }

  @override
  Widget build(BuildContext context) {
    final details = widget.details;
    _syncState(details);
    final colors = Theme.of(context).colorScheme;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: StaggerScope(
          maxWave: 6,
          offsetY: 14,
          followEntrance: false,
          child: SingleChildScrollView(
            controller: _scroll,
            dragStartBehavior: AppScope.dragStartOf(context),
            padding: const EdgeInsets.fromLTRB(
              DesktopTokens.pageInset,
              DesktopTokens.headerTop,
              DesktopTokens.pageInset,
              44,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _DesktopNavBar(
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.onSwitchSource case final switchSource?)
                        Tooltip(
                          message: tr('换源'),
                          child: DesktopToolbarButton(
                            color: colors.onSurfaceVariant,
                            onPressed: switchSource,
                            horizontalPadding: 0,
                            child: const Icon(
                              Icons.swap_horiz_rounded,
                              size: 18,
                            ),
                          ),
                        ),
                      Tooltip(
                        message: tr('更新剧集信息'),
                        child: DesktopToolbarButton(
                          color: colors.onSurface.withValues(
                            alpha: colors.brightness == Brightness.dark
                                ? .82
                                : .78,
                          ),
                          onPressed: details.loading ? null : widget.onRefresh,
                          horizontalPadding: 0,
                          child: SpinningIcon(
                            spinning:
                                details.loading && details.episodes.isNotEmpty,
                            icon: Icons.refresh_rounded,
                            size: 18,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _buildHero(context),
                DetailField(
                  wave: 4,
                  top: 16,
                  value: details.warning,
                  child: details.warning.isEmpty
                      ? null
                      : _buildWarning(context, details.warning),
                ),
                StaggerWave(
                  wave: 4,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 24, bottom: 20),
                    child: Divider(
                      height: 1,
                      thickness: 1,
                      color: _hairlineColor(colors),
                    ),
                  ),
                ),
                AnimatedSize(
                  duration: Motion.of(context, Motion.medium),
                  curve: Motion.standard,
                  alignment: Alignment.topCenter,
                  child: _buildEpisodeSection(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
