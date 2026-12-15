part of 'player_surface.dart';

extension _PlayerSurfaceControls on _PlayerSurfaceState {
  Widget _pausedMark(bool shown) => Positioned(
    right: 20,
    bottom: 92,
    child: IgnorePointer(
      child: AnimatedOpacity(
        opacity: shown ? 1 : 0,
        duration: Motion.of(context, Motion.short),
        curve: shown ? Motion.enter : Motion.exit,
        child: AnimatedScale(
          scale: shown ? 1 : .8,
          duration: Motion.of(context, Motion.short),
          curve: shown ? Motion.enter : Motion.exit,
          child: Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: .4),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.play_arrow_rounded,
              size: 42,
              color: Colors.white.withValues(alpha: .9),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _streakBadge() {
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

  Widget _controls(BuildContext context, bool visible) {
    final colors = Theme.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        const IgnorePointer(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: double.infinity,
              height: 200,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x00000000), Color(0xC7000000)],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (_lockable)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 20),
              child: PlayerLockButton(locked: false, onPressed: _lock),
            ),
          ),
        if (!_session.live)
          Positioned(
            left: 6,
            right: 6,
            bottom: 52,
            height: 28,
            child: RepaintBoundary(
              child: PlaybackProgressBuilder(
                player: _session.player,
                active: visible,
                builder: (context) => _slider(context, colors),
              ),
            ),
          ),
        Positioned(
          left: 12,
          right: 12,
          bottom: 10,
          height: 48,
          child: LayoutBuilder(
            builder: (context, constraints) =>
                _toolbar(context, constraints.maxWidth, visible),
          ),
        ),
        if (widget.fullscreen &&
            (_session.preferences.showClock ||
                _session.preferences.showNetworkSpeed))
          Positioned(
            top: 12,
            right: 20,
            child: IgnorePointer(
              child: Row(
                spacing: 12,
                children: [
                  if (_session.preferences.showNetworkSpeed)
                    NetworkSpeedText(
                      session: _session,
                      active: visible,
                      style: _statusStyle,
                    ),
                  if (_session.preferences.showClock)
                    ClockText(style: _statusStyle, active: visible),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _slider(BuildContext context, ColorScheme colors) {
    final state = _session.player.state;
    final duration = state.duration;
    final max = duration.inMilliseconds > 0
        ? duration.inMilliseconds.toDouble()
        : 1.0;
    final position = (_seekValue ?? state.position.inMilliseconds.toDouble())
        .clamp(0.0, max);
    final skip = skipTrackFractions(_session.skipRange, duration);
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 4,
        activeTrackColor: colors.primary,
        thumbColor: colors.primary,
        inactiveTrackColor: Colors.white.withValues(alpha: .25),
        secondaryActiveTrackColor: Colors.white.withValues(alpha: .4),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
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
          onChangeStart: _session.ready && duration > Duration.zero
              ? (_) {
                  _hideTimer?.cancel();
                  _seekTimer?.cancel();
                  _seekTarget = null;
                }
              : null,
          onChanged: _session.ready && duration > Duration.zero
              ? (value) => _setState(() => _seekValue = value)
              : null,
          onChangeEnd: (value) {
            if (_session.ready && duration > Duration.zero) {
              _seekTarget = value;
              _seekTimer?.cancel();
              _seekTimer = Timer(const Duration(seconds: 2), () {
                if (mounted) _setState(_endSeek);
              });
              unawaited(_session.seekTo(Duration(milliseconds: value.round())));
            } else {
              _setState(_endSeek);
            }
            widget.onSurface();
            _scheduleHide();
          },
        ),
      ),
    );
  }

  static const _statusStyle = TextStyle(
    color: Colors.white,
    fontSize: 13,
    fontWeight: FontWeight.w600,
    fontFeatures: [FontFeature.tabularFigures()],
    shadows: [Shadow(color: Color(0x99000000), blurRadius: 3)],
  );

  static const _iconSlot = 48.0;

  double _textWidth(String text, TextStyle style, {bool bold = false}) {
    final scaler = MediaQuery.textScalerOf(context);
    final key = (text, bold, scaler);
    final cached = _textWidthCache[key];
    if (cached != null) return cached;
    if (_textWidthCache.length > 64) _textWidthCache.clear();
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final width = painter.width.ceilToDouble();
    painter.dispose();
    return _textWidthCache[key] = width;
  }

  double _textSlot(String text, {bool bold = false}) {
    final width = _textWidth(text, _textButtonStyle(bold), bold: bold) + 28;
    return width < 64 ? 64 : width;
  }

  Widget _toolbar(BuildContext context, double width, bool visible) {
    final colors = Theme.of(context).colorScheme;
    final state = _session.player.state;
    final playing = state.playing;
    final ready = _session.ready;
    final sleeping = _session.sleepAt != null || _session.sleepAtEpisodeEnd;
    final clockSample = _session.live
        ? tr('直播')
        : state.duration.inSeconds >= 3600
        ? '0:00:00 / ${formatClock(state.duration)}'
        : '00:00 / ${formatClock(state.duration)}';
    final clockStyle = TextStyle(
      fontSize: 13,
      color: Colors.white.withValues(alpha: .86),
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final speed = '${_session.speed}x';
    var room = width - _iconSlot * 4 - 8 - _textWidth(clockSample, clockStyle);
    bool fits(double slot) {
      if (room < slot) {
        room = 0;
        return false;
      }
      room -= slot;
      return true;
    }

    final showSpeed = fits(_textSlot(speed, bold: true));
    final showQuality = fits(_textSlot(_session.qualityLabel));
    final showWide =
        !widget.touch &&
        !widget.fullscreen &&
        widget.onWide != null &&
        fits(_iconSlot);
    final showDanmaku = _session.danmakuSupported && fits(_iconSlot + 4);
    final showVolume = !widget.touch && fits(_iconSlot);
    final showDanmakuSettings = showDanmaku && fits(_iconSlot);
    final showFit = !_session.audio && fits(_iconSlot);
    final showSkip = fits(_iconSlot);
    final showMiniWindow = widget.onMiniWindow != null && fits(_iconSlot);
    final showSleep = fits(_iconSlot);
    final showBackground =
        MediaControls.backgroundToggleSupported && fits(_iconSlot);
    final showCast = castSupported && fits(_iconSlot);
    return Row(
      children: [
        _icon(
          Icons.skip_previous_rounded,
          tr('上一集'),
          _session.hasPrevious ? () => unawaited(_session.previous()) : null,
        ),
        _icon(
          playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          playing ? tr('暂停') : tr('播放'),
          ready ? _session.togglePlayback : null,
          size: 48,
          iconSize: 30,
          animated: true,
        ),
        _icon(
          Icons.skip_next_rounded,
          tr('下一集'),
          _session.hasNext ? () => unawaited(_session.next()) : null,
        ),
        const SizedBox(width: 8),
        PlaybackProgressBuilder(
          player: _session.player,
          active: visible,
          listenBuffer: false,
          builder: (context) {
            if (_session.live) {
              return Text(
                tr('直播'),
                maxLines: 1,
                style: clockStyle.merge(
                  TextStyle(color: colors.primary, fontWeight: FontWeight.w700),
                ),
              );
            }
            final current = _session.player.state;
            final position = _seekValue != null
                ? Duration(milliseconds: _seekValue!.round())
                : current.position;
            return Text(
              '${formatClock(position)} / ${formatClock(current.duration)}',
              maxLines: 1,
              style: clockStyle,
            );
          },
        ),
        if (showDanmaku) ...[
          const SizedBox(width: 4),
          _icon(
            _session.danmakuEnabled
                ? Icons.subtitles_rounded
                : Icons.subtitles_off_rounded,
            _session.danmakuEnabled ? tr('关闭弹幕') : tr('打开弹幕'),
            () => _change(_session.toggleDanmaku),
            color: _session.danmakuEnabled ? colors.primary : null,
            animated: true,
          ),
          if (showDanmakuSettings)
            _icon(
              Icons.tune_rounded,
              tr('弹幕设置'),
              () => unawaited(_openDanmakuSettings()),
            ),
        ],
        if (_session.hasMultipleAudio) ...[
          const SizedBox(width: 4),
          _popupTarget(
            _Popup.audio,
            _icon(
              Icons.audio_file_rounded,
              tr('音轨 · {0}', [_audioTrackLabel()]),
              ready ? () => _open(_Popup.audio) : null,
              color: _session.selectedAudioIndex > 0 ? colors.primary : null,
            ),
          ),
        ],
        if (_session.hasSubtitleTracks) ...[
          const SizedBox(width: 4),
          _popupTarget(
            _Popup.subtitle,
            _icon(
              Icons.translate_rounded,
              tr('字幕 · {0}', [_subtitleTrackLabel()]),
              ready ? () => _open(_Popup.subtitle) : null,
              color: _session.selectedSubtitleIndex >= 0
                  ? colors.primary
                  : null,
            ),
          ),
        ],
        const Spacer(),
        if (showQuality)
          _popupTarget(
            _Popup.quality,
            _text(
              _session.qualityLabel,
              tr('清晰度'),
              ready && !_session.local ? () => _open(_Popup.quality) : null,
            ),
          ),
        if (showSpeed)
          _popupTarget(
            _Popup.speed,
            _text(
              speed,
              tr('倍速'),
              ready ? () => _open(_Popup.speed) : null,
              bold: true,
            ),
          ),
        if (showFit)
          _popupTarget(
            _Popup.fit,
            _icon(
              Icons.aspect_ratio_rounded,
              tr('画面比例 · {0}', [_session.videoFit.label]),
              () => _open(_Popup.fit),
              color: _session.videoFit == VideoFit.auto ? null : colors.primary,
            ),
          ),
        if (showSkip)
          _popupTarget(
            _Popup.skip,
            _icon(
              Icons.double_arrow_rounded,
              tr('跳过片头片尾 · {0}', [skipRangeSummary(_session.skipRange)]),
              () => _open(_Popup.skip),
              color: _session.skipRange.enabled ? colors.primary : null,
            ),
          ),
        if (showSleep)
          _popupTarget(
            _Popup.sleep,
            _icon(
              sleeping ? Icons.bedtime_rounded : Icons.bedtime_outlined,
              sleepTimerLabel(_session),
              () => _open(_Popup.sleep),
              color: sleeping ? colors.primary : null,
              animated: true,
            ),
          ),
        if (showBackground)
          _icon(
            _session.backgroundPlayback
                ? Icons.headphones_rounded
                : Icons.headphones_outlined,
            _session.backgroundPlayback ? tr('关闭后台播放') : tr('开启后台播放'),
            () => unawaited(
              _change(() async {
                final next = !_session.backgroundPlayback;
                await _session.setBackgroundPlayback(next);
                widget.onSay(next ? tr('已开启后台播放') : tr('已关闭后台播放'));
              }),
            ),
            color: _session.backgroundPlayback ? colors.primary : null,
            animated: true,
          ),
        if (showVolume)
          _popupTarget(
            _Popup.volume,
            _icon(
              state.volume == 0
                  ? Icons.volume_off_rounded
                  : Icons.volume_up_rounded,
              state.volume == 0 ? tr('取消静音') : tr('静音'),
              () => _session.toggleMute(),
              animated: true,
            ),
          ),
        if (showMiniWindow)
          _icon(
            Icons.picture_in_picture_alt_rounded,
            tr('画中画'),
            widget.onMiniWindow,
          ),
        if (showCast)
          _icon(Icons.cast_rounded, tr('投屏'), () {
            _close();
            unawaited(startCast(context, _session));
          }),
        if (showWide)
          _icon(
            Icons.width_wide_rounded,
            widget.wide ? tr('退出宽屏') : tr('宽屏'),
            widget.onWide,
            color: widget.wide ? colors.primary : null,
          ),
        _icon(
          widget.fullscreen
              ? Icons.fullscreen_exit_rounded
              : Icons.fullscreen_rounded,
          widget.fullscreen ? tr('退出全屏') : tr('全屏'),
          widget.onFullscreen,
          animated: true,
        ),
      ],
    );
  }
}

TextStyle _textButtonStyle(bool bold) => TextStyle(
  fontSize: 14,
  fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
);
