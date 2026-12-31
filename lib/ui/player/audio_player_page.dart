import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import '../../core/app_language.dart';
import '../../features/player/desktop_player_bindings.dart';
import '../../features/storage/local_store.dart';
import '../../core/models.dart';
import '../../features/player/playback_preferences.dart';
import '../../features/player/playback_session.dart';
import '../../features/player/playback_seek_preview.dart';
import '../app_scope.dart';
import '../downloads/download_actions.dart';
import '../downloads/download_picker_page.dart';
import '../shell/app_shell.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../widgets/choice_panel.dart';
import '../widgets/contained_slider.dart';
import '../widgets/cover_backdrop.dart';
import '../widgets/cover_image.dart';
import '../widgets/follow_button.dart';
import '../widgets/motion/motion_widgets.dart';
import 'cast_page.dart';
import 'episode_grid.dart';
import 'mini_player.dart';
import '../../features/player/playback_handle.dart';
import 'playback_sheets.dart';
import 'player_feedback.dart';
import 'player_home_button.dart';
import 'player_surface.dart';
import 'episode_sheets.dart';
import 'player_input.dart';
import 'skip_settings.dart';

part 'audio_widgets.dart';

const _seekStep = Duration(seconds: 10);

class AudioPlayerPage extends StatefulWidget {
  const AudioPlayerPage({
    super.key,
    required this.store,
    required this.handle,
    this.onMiniWindow,
  });
  final LocalStore store;
  final PlaybackHandle handle;
  final VoidCallback? onMiniWindow;

  @override
  State<AudioPlayerPage> createState() => _AudioPlayerPageState();
}

class _AudioPlayerPageState extends State<AudioPlayerPage>
    with WidgetsBindingObserver {
  late final _inputs = PlayerInputController(
    session: () => _session,
    scope: PlayerInputScope.audio,
    seekStep: _seekStep.inSeconds,
  );
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  Player? _bound;
  late final _seek = PlaybackSeekPreview(() => _session);
  bool _showPlaylist = true;

  PlaybackSession get _session => widget.handle.session;

  bool get _canDownload =>
      AppScope.of(context).repository.supportsDownloads &&
      widget.store.canDownload;

  bool get _touch => AppScope.formFactorOf(context) != FormFactor.window;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _session.addListener(_changed);
    _session.skipNotice.addListener(_onSkipNotice);
    _bind();
    WidgetsBinding.instance.addPostFrameCallback((_) => _onSkipNotice());
  }

  @override
  void didUpdateWidget(AudioPlayerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.handle.session, _session)) {
      oldWidget.handle.session.removeListener(_changed);
      oldWidget.handle.session.skipNotice.removeListener(_onSkipNotice);
      _session.addListener(_changed);
      _session.skipNotice.addListener(_onSkipNotice);
      _bind();
      WidgetsBinding.instance.addPostFrameCallback((_) => _onSkipNotice());
    }
  }

  void _onSkipNotice() {
    if (!mounted) return;
    final message = _session.takePendingSkipNotice();
    if (message == null) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _seek.dispose();
    _session.removeListener(_changed);
    _session.skipNotice.removeListener(_onSkipNotice);
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _session.setForeground(playerVisible(state));

  void _bind() {
    _seek.syncSource();
    final player = _session.player;
    if (identical(player, _bound)) return;
    _bound = player;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    final stream = player.stream;
    for (final changes in [
      stream.duration,
      stream.buffering,
      stream.playing,
      stream.volume,
    ]) {
      _subscriptions.add(changes.listen((_) => _refresh()));
    }
  }

  void _changed() {
    _bind();
    _refresh();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _saveFailed() {
    showPlaybackSaveFailed(context);
  }

  Future<void> _change(Future<void> Function() change) =>
      changePlaybackPreference(context, change);

  Future<void> _openSettings({BuildContext? anchor}) {
    if (anchor != null) {
      final theme = playerTheme(context);
      return showAnchoredPanel<void>(
        context: anchor,
        width: 340,
        theme: theme,
        builder: (context) => ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 460),
          child: PlaybackSettings(
            session: _session,
            onFailure: _saveFailed,
            onMiniWindow: widget.onMiniWindow == null
                ? null
                : () {
                    Navigator.pop(context);
                    widget.onMiniWindow!();
                  },
          ),
        ),
      );
    }
    return showPlayerSheet(
      context,
      (_) => PlaybackSettings(
        session: _session,
        onFailure: _saveFailed,
        onMiniWindow: widget.onMiniWindow,
      ),
    );
  }

  Future<void> _openEpisodes() => showPlayerSheet(
    context,
    (_) => EpisodeSheet(
      session: _session,
      onSeasons: () => unawaited(_openSeasons()),
      canDownload: _canDownload,
      onDownload: (indexes) => unawaited(
        downloadEpisodes(context, widget.store, _session.detail, [
          for (final index in indexes) _session.detail.episodes[index],
        ]),
      ),
    ),
  );

  Future<void> _openSeasons({bool reopenEpisodes = true}) async {
    DramaSeason? picked;
    await showPlayerSheet(
      context,
      fitContent: true,
      (_) =>
          SeasonSheet(session: _session, onSeason: (season) => picked = season),
    );
    if (!mounted) return;
    if (picked case final season?) {
      await _switchSeason(season);
    } else if (reopenEpisodes) {
      await _openEpisodes();
    }
  }

  Future<void> _openSeasonsMenu(BuildContext anchor) async {
    final seasons = _session.detail.seasons;
    final current = _session.detail.drama.id;
    final picked = await showAnchoredPanel<DramaSeason>(
      context: anchor,
      width: 280,
      theme: playerTheme(context),
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(
            children: [
              Expanded(
                child: Text(
                  tr('切换分季'),
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final season in seasons)
                  ChoiceChip(
                    label: Text(season.label),
                    selected: season.drama.id == current,
                    showCheckmark: false,
                    shape: const StadiumBorder(),
                    onSelected: (_) => Navigator.pop(context, season),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (!mounted || picked == null) return;
    await _switchSeason(picked);
  }

  Future<void> _switchSeason(DramaSeason season) async {
    if (_session.switchingSeason ||
        season.drama.id == _session.detail.drama.id) {
      return;
    }
    if (!await _session.playSeason(season) && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('{0}切换失败，请稍后重试', [season.label]))),
      );
    }
  }

  Future<void> _openSpeed({BuildContext? anchor}) => _choices(
    anchor: anchor,
    title: tr('倍速'),
    choices: [
      for (final speed in playbackSpeedOptions(_session.speed))
        (
          label: '${speed}x',
          selected: speed == _session.speed,
          apply: () => _change(() => _session.setSpeed(speed)),
        ),
    ],
  );

  Future<void> _openSleep({BuildContext? anchor}) => _choices(
    anchor: anchor,
    title: sleepTimerLabel(_session),
    choices: [
      for (final choice in sleepChoices)
        (
          label: choice.label,
          selected: choice.selected(_session),
          apply: () => choice.apply(_session),
        ),
    ],
  );

  Future<void> _choices({
    BuildContext? anchor,
    required String title,
    required List<({String label, bool selected, VoidCallback apply})> choices,
  }) {
    Widget body(BuildContext context, {bool compact = false}) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetHeader(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: compact
                    ? const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)
                    : sheetTitle,
              ),
            ),
            if (!compact)
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close_rounded),
                tooltip: tr('关闭'),
              ),
          ],
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(16, 4, 16, compact ? 16 : 24),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final choice in choices)
                ChoiceChip(
                  label: Text(choice.label),
                  selected: choice.selected,
                  showCheckmark: false,
                  shape: const StadiumBorder(),
                  onSelected: (_) {
                    Navigator.pop(context);
                    choice.apply();
                  },
                ),
            ],
          ),
        ),
      ],
    );
    if (anchor != null) {
      return showAnchoredPanel<void>(
        context: anchor,
        width: 300,
        theme: playerTheme(context),
        builder: (context) => body(context, compact: true),
      );
    }
    return showPlayerSheet(
      context,
      fitContent: true,
      (context) => body(context),
    );
  }

  void _openDownloads() => openPage<void>(
    context,
    (_) => DownloadPickerPage(store: widget.store, detail: _session.detail),
  );

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: AppTheme.systemBars(Brightness.dark),
    child: Theme(
      data: playerTheme(context),
      child: Scaffold(
        backgroundColor: Colors.black,
        body: DesktopPlayerShortcuts(
          controller: _inputs,
          child: PlayerPointerRegion(
            controller: _inputs,
            wheel: false,
            child: Stack(
              fit: StackFit.expand,
              children: [
                CoverBackdrop(
                  drama: _session.detail.drama,
                  sigma: 48,
                  opacity: 1,
                  overlay: const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x59000000), Color(0xB3000000)],
                  ),
                ),
                LayoutBuilder(
                  builder: (context, box) {
                    if (box.maxWidth >= 820) {
                      return SafeArea(child: _desktopWide(box));
                    }
                    if (box.maxWidth > box.maxHeight && box.maxWidth >= 600) {
                      return SafeArea(child: _compactWide(box));
                    }
                    return _narrow();
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _panel({
    required bool wide,
    bool hasSidebar = false,
    bool sidebarOpen = false,
  }) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _info(),
      const SizedBox(height: 18),
      PlaybackProgressBuilder(
        player: _session.player,
        preview: _seek,
        builder: (context) => _progress(),
      ),
      const SizedBox(height: 14),
      _transport(wide: wide, hasSidebar: hasSidebar, sidebarOpen: sidebarOpen),
      if (wide && !_touch) ...[const SizedBox(height: 14), _volumeBar()],
      const SizedBox(height: 16),
      _actions(wide: wide),
    ],
  );

  Widget _info() {
    final drama = _session.detail.drama;
    return Row(
      children: [
        Expanded(
          child: FadeSwitcher(
            alignment: Alignment.centerLeft,
            duration: Motion.short,
            child: Column(
              key: ValueKey(drama.id),
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                Text(
                  _session.episode.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    height: 1.3,
                  ),
                ),
                Text(
                  drama.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: .7),
                    fontSize: 15,
                  ),
                ),
              ],
            ),
          ),
        ),
        FollowIcon(
          store: widget.store,
          drama: drama,
          color: Colors.white,
          activeColor: Theme.of(context).colorScheme.primaryFixedDim,
          size: 28,
        ),
      ],
    );
  }

  String get _status {
    if (_session.loading) return _session.loadingMessage;
    if (_session.sleepAtEpisodeEnd || _session.sleepAt != null) {
      return sleepTimerLabel(_session);
    }
    return '';
  }

  Widget _progress() {
    final session = _session;
    final state = session.player.state;
    final duration = state.duration;
    final seekable = session.ready && duration > Duration.zero;
    final max = duration.inMilliseconds > 0
        ? duration.inMilliseconds.toDouble()
        : 1.0;
    final position = (_seek.value ?? state.position.inMilliseconds.toDouble())
        .clamp(0.0, max);
    final dragging = _seek.dragging;
    final skip = skipTrackFractions(session.skipRange, duration);
    final colors = Theme.of(context).colorScheme;
    final faint = Colors.white.withValues(alpha: .6);
    final caption = TextStyle(
      color: faint,
      fontSize: 12,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        SizedBox(
          height: 24,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: dragging ? 4 : 2,
              padding: EdgeInsets.zero,
              activeTrackColor: Colors.white.withValues(alpha: .9),
              thumbColor: Colors.white,
              inactiveTrackColor: Colors.white.withValues(alpha: .2),
              secondaryActiveTrackColor: Colors.white.withValues(alpha: .35),
              thumbShape: RoundSliderThumbShape(
                enabledThumbRadius: dragging ? 8 : 5,
              ),
              overlayShape: SliderComponentShape.noOverlay,
              trackShape: SkipProgressTrackShape(
                introFraction: skip.intro,
                outroFraction: skip.outro,
                markerColor: colors.primaryFixedDim.withValues(alpha: .72),
              ),
            ),
            child: ContainedSlider(
              slider: Slider(
                value: position,
                max: max,
                secondaryTrackValue: state.buffer.inMilliseconds
                    .toDouble()
                    .clamp(0.0, max),
                semanticFormatterCallback: (value) =>
                    formatClock(Duration(milliseconds: value.round())),
                onChangeStart: seekable ? _seek.begin : null,
                onChanged: seekable ? _seek.update : null,
                onChangeEnd: _seek.finish,
              ),
            ),
          ),
        ),
        Row(
          children: [
            Text(
              formatClock(Duration(milliseconds: position.round())),
              style: caption,
            ),
            Expanded(
              child: AnimatedSwitcher(
                duration: Motion.of(context, Motion.short),
                switchInCurve: Motion.enter,
                switchOutCurve: Motion.exit,
                child: Text(
                  _status,
                  key: ValueKey(_status),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: caption,
                ),
              ),
            ),
            Text(formatClock(duration), style: caption),
          ],
        ),
      ],
    );
  }

  Widget _volumeBar() {
    final volume = _session.player.state.volume.clamp(0.0, 100.0);
    final icon = volume == 0
        ? Icons.volume_off_rounded
        : volume < 50
        ? Icons.volume_down_rounded
        : Icons.volume_up_rounded;
    return Row(
      spacing: 8,
      children: [
        IconButton(
          onPressed: _session.toggleMute,
          icon: Icon(icon, size: 20),
          color: Colors.white.withValues(alpha: .78),
          tooltip: volume == 0 ? tr('取消静音') : tr('静音'),
          visualDensity: VisualDensity.compact,
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 2,
              padding: EdgeInsets.zero,
              activeTrackColor: Colors.white.withValues(alpha: .85),
              thumbColor: Colors.white,
              inactiveTrackColor: Colors.white.withValues(alpha: .2),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
              overlayShape: SliderComponentShape.noOverlay,
              trackShape: const RoundedRectSliderTrackShape(),
            ),
            child: ContainedSlider(
              slider: Slider(
                value: volume,
                max: 100,
                semanticFormatterCallback: (value) =>
                    tr('音量 {0}%', [value.round()]),
                onChanged: _session.setVolume,
              ),
            ),
          ),
        ),
        SizedBox(
          width: 34,
          child: Text(
            '${volume.round()}%',
            textAlign: TextAlign.right,
            style: TextStyle(
              color: Colors.white.withValues(alpha: .6),
              fontSize: 12,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }

  Widget _transport({
    required bool wide,
    required bool hasSidebar,
    required bool sidebarOpen,
  }) {
    final session = _session;
    final busy = session.loading || session.ready && session.stalled;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Builder(
          builder: (anchor) => SizedBox.square(
            dimension: 48,
            child: TextButton(
              onPressed: session.ready
                  ? () => unawaited(_openSpeed(anchor: wide ? anchor : null))
                  : null,
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                disabledForegroundColor: Colors.white38,
                padding: EdgeInsets.zero,
                shape: const CircleBorder(),
                textStyle: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: Text('${session.speed}x'),
            ),
          ),
        ),
        IconButton(
          onPressed: session.hasPrevious
              ? () => unawaited(session.previous())
              : null,
          icon: const Icon(Icons.skip_previous_rounded, size: 40),
          color: Colors.white,
          disabledColor: Colors.white38,
          tooltip: tr('上一集'),
        ),
        SizedBox.square(
          dimension: 72,
          child: busy
              ? const Padding(
                  padding: EdgeInsets.all(18),
                  child: CircularProgressIndicator(
                    strokeWidth: 3,
                    color: Colors.white,
                  ),
                )
              : IconButton(
                  onPressed: session.togglePlayback,
                  icon: Icon(
                    session.paused
                        ? Icons.play_arrow_rounded
                        : Icons.pause_rounded,
                    size: 60,
                  ),
                  color: Colors.white,
                  tooltip: session.paused ? tr('播放') : tr('暂停'),
                ),
        ),
        IconButton(
          onPressed: session.hasNext ? () => unawaited(session.next()) : null,
          icon: const Icon(Icons.skip_next_rounded, size: 40),
          color: Colors.white,
          disabledColor: Colors.white38,
          tooltip: tr('下一集'),
        ),
        IconButton(
          onPressed: hasSidebar
              ? () => setState(() => _showPlaylist = !_showPlaylist)
              : () => unawaited(_openEpisodes()),
          icon: const Icon(Icons.queue_music_rounded, size: 28),
          color: sidebarOpen
              ? Theme.of(context).colorScheme.primary
              : Colors.white,
          tooltip: hasSidebar
              ? (sidebarOpen ? tr('收起选集') : tr('展开选集'))
              : tr('选集'),
        ),
      ],
    );
  }

  Widget _actions({required bool wide}) {
    final session = _session;
    final sleeping = session.sleepAtEpisodeEnd || session.sleepAt != null;
    final idle = Colors.white.withValues(alpha: .75);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceAround,
      children: [
        Builder(
          builder: (anchor) => IconButton(
            onPressed: () =>
                unawaited(_openSleep(anchor: wide ? anchor : null)),
            icon: Icon(
              sleeping ? Icons.bedtime_rounded : Icons.bedtime_outlined,
            ),
            color: sleeping ? Theme.of(context).colorScheme.primary : idle,
            tooltip: sleepTimerLabel(session),
          ),
        ),
        if (_canDownload)
          IconButton(
            onPressed: _openDownloads,
            icon: const Icon(Icons.download_rounded),
            color: idle,
            tooltip: tr('下载选集'),
          ),
        if (castSupported)
          IconButton(
            onPressed: () => unawaited(startCast(context, session)),
            icon: const Icon(Icons.cast_rounded),
            color: idle,
            tooltip: tr('投屏'),
          ),
        Builder(
          builder: (anchor) => IconButton(
            onPressed: () =>
                unawaited(_openSettings(anchor: wide ? anchor : null)),
            icon: const Icon(Icons.more_horiz_rounded),
            color: idle,
            tooltip: tr('播放设置'),
          ),
        ),
      ],
    );
  }
}
