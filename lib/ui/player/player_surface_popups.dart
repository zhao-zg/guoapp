part of 'player_surface.dart';

extension _PlayerSurfacePopups on PlayerSurfaceState {
  Widget _popupTarget(_Popup popup, Widget child) {
    final enabled = popup != _Popup.quality || !_session.local;
    return CompositedTransformTarget(
      link: _links[popup]!,
      child: MouseRegion(
        onEnter: enabled && _session.ready && !widget.touch
            ? (_) => _open(popup, hover: true)
            : null,
        onExit: (_) => _closeLater(popup),
        child: child,
      ),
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
  }) {
    final button = IconButton(
      onPressed: onPressed,
      icon: animated
          ? ToggleIconSwitcher(child: Icon(icon, key: ValueKey(icon)))
          : Icon(icon),
      iconSize: iconSize,
      color: color ?? Colors.white,
      disabledColor: Colors.white.withValues(alpha: .36),
      style: IconButton.styleFrom(
        fixedSize: Size.square(size),
        overlayColor: Colors.transparent,
      ),
    );
    return Semantics(
      label: label,
      button: true,
      excludeSemantics: true,
      child: widget.touch
          ? button
          : _HoverScale(enabled: onPressed != null, child: button),
    );
  }

  Widget _text(
    String text,
    String label,
    VoidCallback? onPressed, {
    bool bold = false,
  }) {
    final button = TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        fixedSize: const Size.fromHeight(40),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        foregroundColor: Colors.white,
        disabledForegroundColor: Colors.white.withValues(alpha: .6),
        overlayColor: Colors.transparent,
        textStyle: _textButtonStyle(bold),
      ),
      child: Text(text),
    );
    return Semantics(
      label: label,
      button: true,
      child: widget.touch
          ? button
          : _HoverScale(enabled: onPressed != null, child: button),
    );
  }

  String _audioTrackLabel() {
    final tracks = _session.audioTracks;
    if (tracks.isEmpty) return tr('自动');
    final selected = _session.selectedAudioIndex;
    if (selected < 0 || selected >= tracks.length) return tr('自动');
    return tracks[selected]['label'] as String? ?? tr('音轨 {0}', [selected + 1]);
  }

  String _subtitleTrackLabel() {
    final tracks = _session.subtitleTracks;
    if (tracks.isEmpty) return tr('关闭');
    final selected = _session.selectedSubtitleIndex;
    if (selected < 0) return tr('关闭');
    return tracks[selected]['label'] as String? ?? tr('字幕 {0}', [selected + 1]);
  }

  Widget _popupBody(BuildContext context, _Popup popup) {
    final body = switch (popup) {
      _Popup.volume => _volume(context),
      _Popup.opacity => WindowOpacitySlider(
        onDragging: (dragging) {
          _draggingOpacity = dragging;
          if (dragging) {
            _closeTimer?.cancel();
          } else if (!_overOpacity) {
            _closeLater(_Popup.opacity);
          }
        },
      ),
      _Popup.speed => _options<double>(
        values: playbackSpeedOptions(_session.speed).reversed.toList(),
        selected: _session.speed,
        label: (value) => '${value}x',
        onSelected: (value) => _change(() => _session.setSpeed(value)),
      ),
      _Popup.quality => _options<int>(
        values: [..._session.qualities, 0],
        selected: _session.quality,
        label: (value) => value == 0 ? tr('自动') : '${value}P',
        onSelected: (value) => _change(() => _session.setQuality(value)),
      ),
      _Popup.fit => _options<VideoFit>(
        values: VideoFit.values,
        selected: _session.videoFit,
        label: (value) => value.label,
        onSelected: (value) => _change(() => _session.setVideoFit(value)),
      ),
      _Popup.skip => () {
        final dark = playerTheme(context);
        final maxHeight = (MediaQuery.sizeOf(context).height - 120).clamp(
          180.0,
          440.0,
        );
        return Theme(
          data: dark,
          child: DefaultTextStyle.merge(
            style: TextStyle(color: dark.colorScheme.onSurface),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 316, maxHeight: maxHeight),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    Row(
                      spacing: 6,
                      children: [
                        const Icon(
                          Icons.double_arrow_rounded,
                          size: 16,
                          color: Colors.white,
                        ),
                        Expanded(
                          child: Text(
                            tr('跳过片头片尾'),
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        if (_session.skipRange.enabled)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: dark.colorScheme.primary.withValues(
                                alpha: .2,
                              ),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              tr('已开启'),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: dark.colorScheme.primary,
                              ),
                            ),
                          ),
                      ],
                    ),
                    SkipSettingsPanel(
                      session: _session,
                      onFailure: _saveFailed,
                      overlay: true,
                      onFeedback: widget.onSay,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }(),
      _Popup.sleep => _options<SleepChoice>(
        values: sleepChoices,
        selected: sleepChoices.firstWhere(
          (choice) => choice.selected(_session),
        ),
        label: (value) => value.label,
        onSelected: (value) => _change(() async => value.apply(_session)),
      ),
      _Popup.audio => _trackOptions<int>(
        tracks: _session.audioTracks,
        selected: _session.selectedAudioIndex,
        firstOptionLabel: tr('自动'),
        label: (track) =>
            (track['label'] as String?) ??
            tr('音轨 {0}', [(track['index'] as int? ?? 0) + 1]),
        onSelected: (index) => _change(() => _session.setAudioTrack(index)),
      ),
      _Popup.subtitle => _trackOptions<int>(
        tracks: _session.subtitleTracks,
        selected: _session.selectedSubtitleIndex,
        label: (track) =>
            (track['label'] as String?) ??
            tr('字幕 {0}', [(track['index'] as int? ?? 0) + 1]),
        onSelected: (index) => _change(() => _session.setSubtitleTrack(index)),
      ),
    };
    return Material(
      color: const Color(0xE0141414),
      borderRadius: BorderRadius.circular(12),
      child: Padding(padding: const EdgeInsets.all(6), child: body),
    );
  }

  Widget _options<T>({
    required List<T> values,
    required T selected,
    required String Function(T) label,
    required void Function(T) onSelected,
  }) {
    final colors = Theme.of(context).colorScheme;
    return IntrinsicWidth(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final value in values)
            InkWell(
              borderRadius: BorderRadius.circular(8),
              hoverColor: Colors.white.withValues(alpha: .14),
              onTap: () => onSelected(value),
              child: Container(
                height: 36,
                constraints: const BoxConstraints(minWidth: 72),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                child: Text(
                  label(value),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: value == selected
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: value == selected ? colors.primary : Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _trackOptions<T>({
    required List<Map<String, Object?>> tracks,
    required int selected,
    required String Function(Map<String, Object?>) label,
    required void Function(T) onSelected,
    String firstOptionLabel = '',
  }) {
    final colors = Theme.of(context).colorScheme;
    return IntrinsicWidth(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(8),
            hoverColor: Colors.white.withValues(alpha: .14),
            onTap: () => onSelected(-1 as T),
            child: Container(
              height: 36,
              constraints: const BoxConstraints(minWidth: 72),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              alignment: Alignment.center,
              child: Text(
                firstOptionLabel.isEmpty ? tr('关闭') : firstOptionLabel,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: selected == -1
                      ? FontWeight.w700
                      : FontWeight.w500,
                  color: selected == -1 ? colors.primary : Colors.white,
                ),
              ),
            ),
          ),
          for (final track in tracks)
            InkWell(
              borderRadius: BorderRadius.circular(8),
              hoverColor: Colors.white.withValues(alpha: .14),
              onTap: () => onSelected(track['index'] as T),
              child: Container(
                height: 36,
                constraints: const BoxConstraints(minWidth: 72),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                child: Text(
                  label(track),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: selected == (track['index'] as int)
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: selected == (track['index'] as int)
                        ? colors.primary
                        : Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _volume(BuildContext context) {
    final volume = _session.player.state.volume.clamp(0.0, 100.0);
    return SizedBox(
      width: 44,
      height: 156,
      child: Column(
        children: [
          Text(
            '${volume.round()}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          Expanded(
            child: RotatedBox(
              quarterTurns: -1,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 4,
                  activeTrackColor: Colors.white,
                  thumbColor: Colors.white,
                  inactiveTrackColor: Colors.white.withValues(alpha: .25),
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 7,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 12,
                  ),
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
          ),
        ],
      ),
    );
  }

  Widget _hint() => ValueListenableBuilder(
    valueListenable: widget.hint,
    builder: (context, hint, _) {
      final boosting = _session.boosting;
      final text = boosting ? tr('倍速播放中') : hint;
      return FadePresence(
        child: text.isEmpty
            ? null
            : IgnorePointer(
                child: Align(
                  alignment: const Alignment(0, -.5),
                  child: AnimatedContainer(
                    duration: Motion.of(context, Motion.medium),
                    curve: Motion.standard,
                    padding: boosting
                        ? const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          )
                        : const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(
                        alpha: boosting ? .6 : .72,
                      ),
                      borderRadius: BorderRadius.circular(boosting ? 10 : 12),
                    ),
                    child: Text(
                      text,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: boosting ? 13 : 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
      );
    },
  );

  Widget _saveWarning(String warning) => Positioned(
    top: 12,
    left: 12,
    right: 12,
    child: Align(
      alignment: Alignment.topCenter,
      child: Material(
        color: const Color(0xE6322424),
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  warning,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
              ),
              TextButton(
                onPressed: _session.saveProgress,
                child: Text(tr('重试保存')),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
