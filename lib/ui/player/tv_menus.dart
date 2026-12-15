part of 'television_player_page.dart';

extension _TelevisionMenus on _TelevisionPlayerPageState {
  Widget _menuBody(_Menu menu) {
    if (menu == _Menu.skip) return _skipMenuBody();
    final colors = Theme.of(context).colorScheme;
    final values = _values(menu);
    final selected = _selected(menu);
    String label(Object value) => switch (menu) {
      _Menu.speed => '${value}x',
      _Menu.quality => value == 0 ? tr('自动') : '${value}P',
      _Menu.fit => (value as VideoFit).label,
      _Menu.audio => switch (value as int) {
        -1 => tr('自动'),
        final index when index >= 0 && index < _session.audioTracks.length =>
          _session.audioTracks[index]['label'] as String? ??
              tr('音轨 {0}', [index + 1]),
        final index => tr('音轨 {0}', [index + 1]),
      },
      _Menu.subtitle => switch (value as int) {
        -1 => tr('关闭'),
        final index when index >= 0 && index < _session.subtitleTracks.length =>
          _session.subtitleTracks[index]['label'] as String? ??
              tr('字幕 {0}', [index + 1]),
        final index => tr('字幕 {0}', [index + 1]),
      },
      _Menu.skip => '',
    };
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: const Color(0xF018181A),
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Color(0x80000000),
            blurRadius: 32,
            offset: Offset(0, 12),
          ),
        ],
      ),
      child: IntrinsicWidth(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 2,
          children: [
            for (final (index, value) in values.indexed)
              ListenableBuilder(
                listenable: _options[index],
                builder: (context, _) {
                  final focused = _options[index].hasPrimaryFocus;
                  final current = value == selected;
                  final color = focused
                      ? colors.onPrimary
                      : current
                      ? colors.primary
                      : Colors.white.withValues(alpha: .88);
                  return Semantics(
                    label: label(value),
                    selected: current,
                    button: true,
                    excludeSemantics: true,
                    child: InkWell(
                      focusNode: _options[index],
                      onTap: () => _pick(menu, value),
                      borderRadius: BorderRadius.circular(10),
                      focusColor: Colors.transparent,
                      hoverColor: Colors.transparent,
                      highlightColor: Colors.transparent,
                      splashColor: Colors.transparent,
                      child: Container(
                        height: 44,
                        padding: const EdgeInsets.fromLTRB(12, 0, 18, 0),
                        decoration: BoxDecoration(
                          color: focused ? colors.primary : null,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          spacing: 8,
                          children: [
                            SizedBox(
                              width: 18,
                              child: current
                                  ? Icon(
                                      Icons.check_rounded,
                                      size: 18,
                                      color: color,
                                    )
                                  : null,
                            ),
                            Text(
                              label(value),
                              style: TextStyle(
                                color: color,
                                fontSize: 17,
                                fontWeight: current || focused
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _skipMenuBody() {
    final colors = Theme.of(context).colorScheme;
    final items = _values(_Menu.skip).cast<_SkipItem>();
    return PlaybackProgressBuilder(
      player: _session.player,
      listenBuffer: false,
      minInterval: const Duration(milliseconds: 500),
      builder: (context) {
        final range = _session.skipRange;
        final state = _session.player.state;
        final duration = state.duration;
        final currentIntro = _session.captureIntroSeconds();
        final currentOutro = _session.captureOutroSeconds();
        final trigger = outroTriggerSeconds(
          introSeconds: range.introSeconds,
          outroSeconds: range.outroSeconds,
          durationSeconds: duration.inSeconds,
        );
        return Container(
          width: 396,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xF018181A),
            borderRadius: BorderRadius.circular(16),
            boxShadow: const [
              BoxShadow(
                color: Color(0x80000000),
                blurRadius: 32,
                offset: Offset(0, 12),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 6,
                  children: [
                    Row(
                      children: [
                        Text(
                          tr('跳过片头片尾'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          tr('仅对当前剧集生效'),
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: .56),
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                    SkipTimelineBar(
                      range: range,
                      position: state.position,
                      duration: duration,
                    ),
                  ],
                ),
              ),
              for (final (index, item) in items.indexed)
                ListenableBuilder(
                  listenable: _options[index],
                  builder: (context, _) {
                    final focused = _options[index].hasPrimaryFocus;
                    final ink = focused
                        ? colors.onPrimary
                        : Colors.white.withValues(alpha: .92);
                    final subInk = focused
                        ? colors.onPrimary.withValues(alpha: .82)
                        : Colors.white.withValues(alpha: .56);
                    if (item == _SkipItem.clear) {
                      return Semantics(
                        label: tr('重置全部'),
                        button: true,
                        excludeSemantics: true,
                        child: InkWell(
                          focusNode: _options[index],
                          onTap: () => _pick(_Menu.skip, item),
                          borderRadius: BorderRadius.circular(10),
                          focusColor: Colors.transparent,
                          hoverColor: Colors.transparent,
                          highlightColor: Colors.transparent,
                          splashColor: Colors.transparent,
                          child: Container(
                            height: 44,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              color: focused
                                  ? colors.primary
                                  : Colors.white.withValues(alpha: .06),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              spacing: 6,
                              children: [
                                Icon(
                                  Icons.restart_alt_rounded,
                                  size: 18,
                                  color: ink,
                                ),
                                Text(
                                  tr('重置全部'),
                                  style: TextStyle(
                                    color: ink,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }
                    final isIntro = item == _SkipItem.intro;
                    final seconds = isIntro
                        ? range.introSeconds
                        : range.outroSeconds;
                    final active = seconds > 0;
                    final title = isIntro ? tr('跳过片头') : tr('跳过片尾');
                    final subtitle = isIntro
                        ? tr('确认设为 {0} · 左右微调', [formatSkipClock(currentIntro)])
                        : currentOutro == null
                        ? tr('左右微调')
                        : trigger != null
                        ? tr('确认设为 {0} · 播至 {1}', [
                            formatSkipClock(currentOutro),
                            formatSkipClock(trigger),
                          ])
                        : tr('确认设为 {0} · 左右微调', [
                            formatSkipClock(currentOutro),
                          ]);
                    final accent = isIntro ? colors.primary : colors.tertiary;
                    final valueColor = focused
                        ? colors.onPrimary
                        : active
                        ? accent
                        : Colors.white.withValues(alpha: .56);
                    return Semantics(
                      label:
                          '$title ${active ? formatSkipClock(seconds) : tr('关闭')}',
                      button: true,
                      excludeSemantics: true,
                      child: InkWell(
                        focusNode: _options[index],
                        onTap: () => _pick(_Menu.skip, item),
                        borderRadius: BorderRadius.circular(10),
                        focusColor: Colors.transparent,
                        hoverColor: Colors.transparent,
                        highlightColor: Colors.transparent,
                        splashColor: Colors.transparent,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: focused
                                ? colors.primary
                                : Colors.white.withValues(alpha: .06),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            spacing: 10,
                            children: [
                              Icon(
                                isIntro
                                    ? Icons.first_page_rounded
                                    : Icons.last_page_rounded,
                                size: 22,
                                color: focused
                                    ? colors.onPrimary
                                    : active
                                    ? accent
                                    : Colors.white.withValues(alpha: .6),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  spacing: 2,
                                  children: [
                                    Text(
                                      title,
                                      style: TextStyle(
                                        color: ink,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: subInk,
                                        fontSize: 12,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                spacing: 2,
                                children: [
                                  Icon(
                                    Icons.chevron_left_rounded,
                                    size: 18,
                                    color: seconds > 0
                                        ? valueColor
                                        : valueColor.withValues(alpha: .28),
                                  ),
                                  Text(
                                    active
                                        ? formatSkipClock(seconds)
                                        : tr('关闭'),
                                    style: TextStyle(
                                      color: valueColor,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    size: 18,
                                    color: seconds < dramaSkipMaxSeconds
                                        ? valueColor
                                        : valueColor.withValues(alpha: .28),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _saveWarning(String warning) => Positioned(
    top: 27,
    left: televisionInset,
    right: televisionInset,
    child: Align(
      alignment: Alignment.topCenter,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xE6322424),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          warning,
          style: const TextStyle(color: Colors.white, fontSize: 16),
        ),
      ),
    ),
  );
}
