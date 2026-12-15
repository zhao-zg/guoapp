part of 'landscape_player_page.dart';

extension _LandscapeControls on _LandscapePlayerPageState {
  Widget _miniControls(BuildContext context, bool visible) {
    final session = _session;
    final padding = MediaQuery.paddingOf(context);
    final left = padding.left + 4;
    final right = padding.right + 4;
    return Stack(
      fit: StackFit.expand,
      children: [
        const IgnorePointer(
          child: Align(
            alignment: Alignment.topCenter,
            child: _Shade(height: 64, top: true),
          ),
        ),
        const IgnorePointer(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: _Shade(height: 96, top: false),
          ),
        ),
        Positioned(
          left: left,
          right: right,
          top: 0,
          height: 48,
          child: Row(
            children: [
              _icon(
                Icons.arrow_back_rounded,
                tr('返回'),
                () => unawaited(Navigator.maybePop(context)),
              ),
              if (PlayerHomeButton.available(context))
                const PlayerHomeButton(size: 44),
              const Spacer(),
              if (widget.onMiniWindow case final onMiniWindow?)
                _icon(
                  Icons.picture_in_picture_alt_rounded,
                  tr('小窗'),
                  onMiniWindow,
                ),
              _icon(Icons.settings_rounded, tr('播放设置'), _openSettings),
            ],
          ),
        ),
        Positioned(
          left: left,
          right: right,
          bottom: 4,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Transform.translate(
                offset: const Offset(0, 7),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: SizedBox(
                    height: 20,
                    child: _progress(context, thumb: 6, active: visible),
                  ),
                ),
              ),
              SizedBox(
                height: 44,
                child: Row(
                  children: [
                    _playButton(size: 40, iconSize: 26),
                    const SizedBox(width: 4),
                    _clock(13, active: visible),
                    const Spacer(),
                    if (session.danmakuSupported) ...[
                      _danmakuButton(context),
                      _icon(
                        Icons.tune_rounded,
                        tr('弹幕设置'),
                        () => unawaited(_openDanmakuSettings()),
                        size: 40,
                      ),
                    ],
                    _icon(
                      Icons.fullscreen_rounded,
                      tr('全屏'),
                      widget.onFullscreen ?? () => _rotate(false),
                      size: 40,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _fullControls(BuildContext context, bool visible) {
    final session = _session;
    final preferences = session.store.playbackPreferences;
    final padding = MediaQuery.viewPaddingOf(context);
    final left = math.max(padding.left, 20.0);
    final right = math.max(padding.right, 20.0);
    final top = math.max(padding.top, 8.0);
    final bottom = math.max(padding.bottom, 8.0);
    const shadow = [Shadow(color: Color(0x66000000), blurRadius: 2)];
    final ready = session.ready;
    return Stack(
      fit: StackFit.expand,
      children: [
        const IgnorePointer(
          child: Align(
            alignment: Alignment.topCenter,
            child: _Shade(height: 110, top: true),
          ),
        ),
        const IgnorePointer(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: _Shade(height: 150, top: false),
          ),
        ),
        if (!desktopPlatform)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: EdgeInsets.only(left: left),
              child: PlayerLockButton(locked: false, onPressed: _lock),
            ),
          ),
        Positioned(
          left: left,
          right: right,
          top: top,
          height: 56,
          child: Row(
            children: [
              _icon(Icons.arrow_back_rounded, tr('退出全屏'), () => _rotate(true)),
              if (PlayerHomeButton.available(context))
                const PlayerHomeButton(size: 44),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      session.detail.drama.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        shadows: shadow,
                      ),
                    ),
                    Text(
                      session.episode.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: .78),
                        fontSize: 12,
                        shadows: shadow,
                      ),
                    ),
                  ],
                ),
              ),
              FollowIcon(
                store: widget.store,
                drama: session.detail.drama,
                color: Colors.white,
                activeColor: Theme.of(context).colorScheme.primaryFixedDim,
                size: 22,
                extent: 44,
              ),
              const SizedBox(width: 8),
              if (preferences.showNetworkSpeed) ...[
                NetworkSpeedText(
                  session: session,
                  active: visible,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: .78),
                    fontSize: 12,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 12),
              ],
              _FullSystemStatus(
                active: visible,
                showClock: preferences.showClock,
              ),
              const SizedBox(width: 4),
              if (session.danmakuSupported) ...[
                _danmakuButton(context),
                _icon(
                  Icons.tune_rounded,
                  tr('弹幕设置'),
                  () => _openPanel(_Panel.danmaku),
                  size: 40,
                ),
              ],
              if (widget.onMiniWindow case final onMiniWindow?)
                _icon(
                  Icons.picture_in_picture_alt_rounded,
                  tr('小窗'),
                  onMiniWindow,
                ),
              _icon(
                Icons.settings_rounded,
                tr('播放设置'),
                () => _openPanel(_Panel.settings),
              ),
            ],
          ),
        ),
        Positioned(
          left: left + 8,
          right: right + 8,
          bottom: bottom + 52,
          height: 28,
          child: _progress(context, thumb: 8, active: visible),
        ),
        Positioned(
          left: left,
          right: right,
          bottom: bottom,
          height: 48,
          child: Row(
            children: [
              _playButton(size: 44, iconSize: 30),
              const SizedBox(width: 4),
              _clock(13, active: visible),
              const SizedBox(width: 8),
              _icon(
                Icons.skip_previous_rounded,
                tr('上一集'),
                session.hasPrevious
                    ? () => unawaited(session.previous())
                    : null,
                iconSize: 28,
              ),
              _icon(
                Icons.skip_next_rounded,
                tr('下一集'),
                session.hasNext ? () => unawaited(session.next()) : null,
                iconSize: 28,
              ),
              const Spacer(),
              if (!session.live)
                _icon(
                  Icons.playlist_play_rounded,
                  tr('选集'),
                  () => _openPanel(_Panel.episodes),
                  iconSize: 28,
                ),
              CompositedTransformTarget(
                link: _links[_Panel.quality]!,
                child: _textButton(
                  session.qualityLabel,
                  tr('清晰度'),
                  ready && !session.local
                      ? () => _openPanel(_Panel.quality)
                      : null,
                ),
              ),
              CompositedTransformTarget(
                link: _links[_Panel.speed]!,
                child: _textButton(
                  '${session.speed}x',
                  tr('倍速'),
                  ready ? () => _openPanel(_Panel.speed) : null,
                  bold: true,
                ),
              ),
              CompositedTransformTarget(
                link: _links[_Panel.fit]!,
                child: _icon(
                  Icons.aspect_ratio_rounded,
                  tr('画面比例 · {0}', [session.videoFit.label]),
                  () => _openPanel(_Panel.fit),
                  color: session.videoFit == VideoFit.auto
                      ? null
                      : Theme.of(context).colorScheme.primary,
                ),
              ),
              _icon(
                Icons.double_arrow_rounded,
                tr('跳过片头片尾 · {0}', [skipRangeSummary(session.skipRange)]),
                () => _openPanel(_Panel.skip),
                color: session.skipRange.enabled
                    ? Theme.of(context).colorScheme.primary
                    : null,
              ),
              _icon(
                Icons.fullscreen_exit_rounded,
                tr('退出全屏'),
                () => _rotate(true),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _playButton({required double size, required double iconSize}) {
    final playing = !_session.paused;
    return _icon(
      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
      playing ? tr('暂停') : tr('播放'),
      _session.ready ? _session.togglePlayback : null,
      size: size,
      iconSize: iconSize,
      animated: true,
    );
  }

  Widget _clock(double fontSize, {required bool active}) =>
      PlaybackProgressBuilder(
        player: _session.player,
        active: active,
        listenBuffer: false,
        builder: (context) {
          if (_session.live) {
            return const LiveBadge(fontSize: 12);
          }
          final state = _session.player.state;
          final position = _seekValue != null
              ? Duration(milliseconds: _seekValue!.round())
              : state.position;
          return Text(
            '${formatClock(position)} / ${formatClock(state.duration)}',
            maxLines: 1,
            style: TextStyle(
              fontSize: fontSize,
              color: Colors.white.withValues(alpha: .86),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          );
        },
      );

  Widget _danmakuButton(BuildContext context) {
    final enabled = _session.danmakuEnabled;
    return _icon(
      enabled ? Icons.subtitles_rounded : Icons.subtitles_off_rounded,
      enabled ? tr('关闭弹幕') : tr('打开弹幕'),
      () => _change(_session.toggleDanmaku),
      color: enabled ? Theme.of(context).colorScheme.primary : null,
      size: 40,
      animated: true,
    );
  }

  Widget _icon(
    IconData icon,
    String label,
    VoidCallback? onPressed, {
    double size = 44,
    double iconSize = 24,
    Color? color,
    bool animated = false,
  }) => IconButton(
    onPressed: onPressed,
    icon: animated
        ? ToggleIconSwitcher(child: Icon(icon, key: ValueKey(icon)))
        : Icon(icon),
    iconSize: iconSize,
    tooltip: label,
    color: color ?? Colors.white,
    disabledColor: Colors.white.withValues(alpha: .36),
    style: IconButton.styleFrom(
      fixedSize: Size.square(size),
      padding: EdgeInsets.zero,
    ),
  );

  Widget _textButton(
    String text,
    String label,
    VoidCallback? onPressed, {
    bool bold = false,
  }) => Semantics(
    label: label,
    button: true,
    child: TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        fixedSize: const Size.fromHeight(40),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        foregroundColor: Colors.white,
        disabledForegroundColor: Colors.white.withValues(alpha: .6),
        textStyle: TextStyle(
          fontSize: 14,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
      child: Text(text),
    ),
  );

  Widget _progress(
    BuildContext context, {
    required double thumb,
    required bool active,
  }) => RepaintBoundary(
    child: PlaybackProgressBuilder(
      player: _session.player,
      active: active,
      builder: (context) => _progressBar(context, thumb: thumb),
    ),
  );

  Widget _progressBar(BuildContext context, {required double thumb}) {
    final session = _session;
    // 直播的「直播」角标由 _clock 出，这里留空，否则左下角会并排两个。
    if (session.live) return const SizedBox.shrink();
    final state = session.player.state;
    final duration = state.duration;
    final seekable = session.ready && duration > Duration.zero;
    final max = duration.inMilliseconds > 0
        ? duration.inMilliseconds.toDouble()
        : 1.0;
    final position = (_seekValue ?? state.position.inMilliseconds.toDouble())
        .clamp(0.0, max);
    final colors = Theme.of(context).colorScheme;
    final skip = skipTrackFractions(session.skipRange, duration);
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 3,
        padding: EdgeInsets.zero,
        activeTrackColor: colors.primary,
        thumbColor: colors.primary,
        inactiveTrackColor: Colors.white.withValues(alpha: .25),
        secondaryActiveTrackColor: Colors.white.withValues(alpha: .4),
        thumbShape: RoundSliderThumbShape(enabledThumbRadius: thumb),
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
          secondaryTrackValue: state.buffer.inMilliseconds.toDouble().clamp(
            0.0,
            max,
          ),
          semanticFormatterCallback: (value) =>
              formatClock(Duration(milliseconds: value.round())),
          onChangeStart: seekable
              ? (value) {
                  _seekTimer?.cancel();
                  _seekTarget = null;
                  _hideTimer?.cancel();
                  _setState(() {
                    _dragging = true;
                    _seekValue = value;
                  });
                }
              : null,
          onChanged: seekable
              ? (value) => _setState(() => _seekValue = value)
              : null,
          onChangeEnd: (value) {
            _dragging = false;
            if (seekable) {
              _seekTarget = value;
              _seekTimer?.cancel();
              _seekTimer = Timer(const Duration(seconds: 2), () {
                if (mounted) _setState(_endSeek);
              });
              unawaited(session.seekTo(Duration(milliseconds: value.round())));
              _setState(() {});
            } else {
              _setState(_endSeek);
            }
            _scheduleHide();
          },
        ),
      ),
    );
  }

  Widget _thinProgress(BuildContext context) => PlaybackProgressBuilder(
    player: _session.player,
    listenBuffer: false,
    minInterval: const Duration(seconds: 1),
    builder: (context) {
      final state = _session.player.state;
      final duration = state.duration.inMilliseconds;
      return LinearProgressIndicator(
        value: duration > 0 ? state.position.inMilliseconds / duration : 0,
        minHeight: 2,
        color: Theme.of(context).colorScheme.primary,
        backgroundColor: Colors.white.withValues(alpha: .2),
      );
    },
  );

  Widget _streakBadge(bool full) {
    final forward = _streak > 0;
    return IgnorePointer(
      child: Align(
        alignment: Alignment(forward ? .75 : -.75, 0),
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: .5),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              Icon(
                forward
                    ? Icons.fast_forward_rounded
                    : Icons.fast_rewind_rounded,
                size: 20,
                color: Colors.white,
              ),
              Text(
                tr('{0} {1} 秒', [
                  forward ? tr('快进') : tr('快退'),
                  _streak.abs() * 10,
                ]),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _boostBadge() => Container(
    height: 32,
    padding: const EdgeInsets.symmetric(horizontal: 14),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: .5),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        const Icon(Icons.fast_forward_rounded, size: 16, color: Colors.white),
        Text(
          tr('{0}播放中', [_session.store.playbackPreferences.boostLabel]),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );

  Widget _saveWarning(String warning) => Material(
    color: const Color(0xE6322424),
    borderRadius: BorderRadius.circular(10),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              warning,
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
          ),
          TextButton(onPressed: _session.saveProgress, child: Text(tr('重试保存'))),
        ],
      ),
    ),
  );
}
