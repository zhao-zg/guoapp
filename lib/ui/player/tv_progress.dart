part of 'television_player_page.dart';

extension _TelevisionProgress on _TelevisionPlayerPageState {
  Widget _liveOsd(LiveChannel channel) {
    final now = _liveWindow?.now;
    final nowAt = DateTime.now();
    final neighbors = widget.handle.neighbors;
    final index = neighbors == null
        ? -1
        : neighbors.channels.indexWhere((item) => item.id == channel.id);
    return Positioned(
      left: televisionInset,
      right: televisionInset,
      bottom: 64,
      child: IgnorePointer(
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
            decoration: BoxDecoration(
              color: const Color(0xD9101015),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0x22FFFFFF)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 104,
                  height: 58,
                  child: LiveChannelLogo(
                    channel: channel,
                    radius: 10,
                    inset: 7,
                    decodeWidth: 220,
                  ),
                ),
                const SizedBox(width: 16),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          channel.name,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        if (index >= 0 && neighbors != null)
                          Padding(
                            padding: const EdgeInsets.only(left: 10),
                            child: Text(
                              '${index + 1}/${neighbors.channels.length}',
                              style: const TextStyle(
                                color: Color(0xFF9A9AAA),
                                fontSize: 13,
                              ),
                            ),
                          ),
                        if (_currentFavorite)
                          const Padding(
                            padding: EdgeInsets.only(left: 8),
                            child: Icon(
                              Icons.star_rounded,
                              size: 16,
                              color: Color(0xFFF5C451),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    if (_liveWindow == null)
                      const SizedBox.shrink()
                    else if (now == null)
                      const Text(
                        '暂无节目单',
                        style: TextStyle(
                          color: Color(0xFF9A9AAA),
                          fontSize: 14,
                        ),
                      )
                    else ...[
                      SizedBox(
                        width: 340,
                        child: Text(
                          '${tr('正在播')} ${now.title}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFFE6E6EC),
                            fontSize: 15,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: 340,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            value: now.progressAt(nowAt),
                            minHeight: 3,
                            backgroundColor: const Color(0x26FFFFFF),
                            valueColor: const AlwaysStoppedAnimation(
                              Color(0xFF8C7BFF),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        '${_clock(now.start)}-${_clock(now.end)}',
                        style: const TextStyle(
                          color: Color(0xFF85859A),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _noticeBubble() => IgnorePointer(
    child: Align(
      alignment: const Alignment(0, -.45),
      child: Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: .68),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _notice,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _bubble() {
    final forward = _seekOffset >= 0;
    return Align(
      alignment: const Alignment(0, -.07),
      child: Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: .55),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            Icon(
              forward ? Icons.fast_forward_rounded : Icons.fast_rewind_rounded,
              size: 24,
              color: Colors.white,
            ),
            Text(
              tr('{0} {1} 秒', [
                forward ? tr('快进') : tr('快退'),
                _seekOffset.abs(),
              ]),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _progress({required double bottom, required bool focusable}) =>
      Positioned(
        left: televisionInset,
        right: televisionInset,
        bottom: bottom,
        height: 28,
        child: PlaybackProgressBuilder(
          player: _session.player,
          active: !focusable || _visible,
          builder: (context) => ListenableBuilder(
            listenable: _bar,
            builder: (context, _) => _progressRow(
              focused: focusable && _bar.hasPrimaryFocus,
              focusable: focusable,
            ),
          ),
        ),
      );

  Widget _progressRow({required bool focused, required bool focusable}) {
    final colors = Theme.of(context).colorScheme;
    final state = _session.player.state;
    if (_session.live) {
      return const Row(mainAxisSize: MainAxisSize.min, children: [LiveBadge()]);
    }
    final duration = state.duration;
    final total = duration.inMilliseconds;
    final position = _seekTarget ?? state.position;
    double fraction(Duration value) =>
        total > 0 ? (value.inMilliseconds / total).clamp(0.0, 1.0) : 0.0;
    final played = fraction(position);
    final thickness = focused
        ? 8.0
        : _seekShown
        ? 6.0
        : 4.0;
    final knob = focused
        ? 20.0
        : _seekShown
        ? 14.0
        : 0.0;
    const clock = TextStyle(
      color: Colors.white,
      fontSize: 16,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    final track = LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final x = width * played;
        final skip = skipTrackFractions(_session.skipRange, duration);
        final marker = colors.primaryFixedDim.withValues(alpha: .72);
        final bar = Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.centerLeft,
          children: [
            Container(
              height: thickness,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: .22),
                borderRadius: BorderRadius.circular(thickness / 2),
              ),
            ),
            Container(
              width: width * fraction(state.buffer),
              height: thickness,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: .38),
                borderRadius: BorderRadius.circular(thickness / 2),
              ),
            ),
            Container(
              width: x,
              height: thickness,
              decoration: BoxDecoration(
                color: colors.primary,
                borderRadius: BorderRadius.circular(thickness / 2),
              ),
            ),
            if (skip.intro > 0)
              Positioned(
                left: 0,
                width: width * skip.intro,
                child: Container(
                  height: thickness,
                  decoration: BoxDecoration(
                    color: marker,
                    borderRadius: BorderRadius.circular(thickness / 2),
                  ),
                ),
              ),
            if (skip.outro > 0)
              Positioned(
                right: 0,
                width: width * skip.outro,
                child: Container(
                  height: thickness,
                  decoration: BoxDecoration(
                    color: marker,
                    borderRadius: BorderRadius.circular(thickness / 2),
                  ),
                ),
              ),
            if (knob > 0)
              Positioned(
                left: x - knob / 2,
                child: Container(
                  width: knob,
                  height: knob,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                    boxShadow: focused
                        ? [
                            BoxShadow(
                              color: colors.primary.withValues(alpha: .45),
                              spreadRadius: 5,
                            ),
                          ]
                        : null,
                  ),
                ),
              ),
            if (focused)
              Positioned(
                left: x,
                bottom: 24,
                child: FractionalTranslation(
                  translation: const Offset(-.5, 0),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x59000000),
                          blurRadius: 14,
                          offset: Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Text(
                      formatClock(position),
                      style: const TextStyle(
                        color: Color(0xFF111111),
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
        if (!focusable) return bar;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) => _commitPointerSeek(
            _seekFraction(details.localPosition.dx, width),
          ),
          onHorizontalDragStart: (details) =>
              _previewSeekAt(details.localPosition.dx, width),
          onHorizontalDragUpdate: (details) =>
              _previewSeekAt(details.localPosition.dx, width),
          onHorizontalDragEnd: (_) => _commitPointerSeek(),
          onHorizontalDragCancel: () => _setState(() {
            _seekTarget = null;
            _seekShown = false;
          }),
          child: bar,
        );
      },
    );
    return Row(
      spacing: 16,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48),
          child: Text(
            formatClock(position),
            style: clock.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
        Expanded(
          child: focusable
              ? Semantics(
                  label: tr('播放进度'),
                  value: formatClock(position),
                  child: Focus(focusNode: _bar, child: track),
                )
              : track,
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48),
          child: Text(
            formatClock(duration),
            textAlign: TextAlign.right,
            style: clock.copyWith(color: Colors.white.withValues(alpha: .72)),
          ),
        ),
      ],
    );
  }

  Widget _control(
    FocusNode node,
    String label,
    VoidCallback onPressed, {
    required ShapeBorder shape,
    required Widget Function(bool focused, bool enabled) builder,
  }) {
    final enabled = _enabled(node);
    return Semantics(
      label: label,
      button: true,
      enabled: enabled,
      excludeSemantics: true,
      child: ListenableBuilder(
        listenable: node,
        builder: (context, _) {
          final focused = enabled && node.hasPrimaryFocus;
          return AnimatedScale(
            scale: focused ? 1.08 : 1,
            duration: Motion.of(context, const Duration(milliseconds: 120)),
            curve: Motion.enter,
            child: InkWell(
              focusNode: node,
              canRequestFocus: enabled,
              onTap: enabled
                  ? () {
                      onPressed();
                      if (_menu == null && _visible) _scheduleHide();
                    }
                  : null,
              customBorder: shape,
              focusColor: Colors.transparent,
              hoverColor: Colors.transparent,
              highlightColor: Colors.transparent,
              splashColor: Colors.transparent,
              child: builder(focused, enabled),
            ),
          );
        },
      ),
    );
  }

  Decoration _look(bool focused, bool enabled, ShapeBorder shape, double rest) {
    final colors = Theme.of(context).colorScheme;
    return ShapeDecoration(
      shape: shape,
      color: focused
          ? colors.primary
          : Colors.white.withValues(alpha: enabled ? rest : .06),
      shadows: focused
          ? const [
              BoxShadow(
                color: Color(0x73000000),
                blurRadius: 20,
                offset: Offset(0, 6),
              ),
            ]
          : null,
    );
  }

  Color _ink(bool focused, bool enabled, [Color? color]) {
    if (focused) return Theme.of(context).colorScheme.onPrimary;
    if (!enabled) return Colors.white.withValues(alpha: .3);
    return color ?? Colors.white;
  }

  Widget _round(
    FocusNode node,
    IconData icon,
    String label,
    VoidCallback onPressed, {
    bool strong = false,
  }) {
    const shape = CircleBorder();
    return _control(
      node,
      label,
      onPressed,
      shape: shape,
      builder: (focused, enabled) => AnimatedContainer(
        duration: Motion.of(context, const Duration(milliseconds: 120)),
        width: 52,
        height: 52,
        decoration: _look(focused, enabled, shape, strong ? .22 : .14),
        child: ToggleIconSwitcher(
          child: Icon(
            icon,
            key: ValueKey(icon),
            size: strong ? 24 : 22,
            color: _ink(focused, enabled),
          ),
        ),
      ),
    );
  }

  Widget _pill(
    FocusNode node,
    String text,
    String label,
    VoidCallback onPressed, {
    Color? color,
  }) {
    const shape = StadiumBorder();
    return _control(
      node,
      label,
      onPressed,
      shape: shape,
      builder: (focused, enabled) => AnimatedContainer(
        duration: Motion.of(context, const Duration(milliseconds: 120)),
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        alignment: Alignment.center,
        decoration: _look(focused, enabled, shape, .14),
        child: Text(
          text,
          style: TextStyle(
            color: _ink(focused, enabled, color),
            fontSize: 17,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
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
}
