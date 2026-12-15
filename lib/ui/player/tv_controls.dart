part of 'television_player_page.dart';

extension _TelevisionControls on _TelevisionPlayerPageState {
  Widget _controls(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final playing = _session.player.state.playing;
    final menu = _menu;
    final preferences = _session.preferences;
    return Stack(
      fit: StackFit.expand,
      children: [
        const _Shade(top: true),
        const _Shade(top: false),
        Positioned(
          left: televisionInset,
          right: televisionInset,
          top: 27,
          child: Row(
            spacing: 24,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      // 直播的标题就是台名，再拼章节名会出现「CCTV-1 直播 · 3 条线路」。
                      _session.live
                          ? _session.detail.drama.title
                          : '${_session.detail.drama.title} ${_session.episode.label}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        height: 1.3,
                        shadows: [
                          Shadow(color: Color(0x66000000), blurRadius: 3),
                        ],
                      ),
                    ),
                    if (_session.live && _liveWindow?.now != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          '${tr('正在播')} ${_liveWindow!.now!.title}  '
                          '${_clock(_liveWindow!.now!.start)}-'
                          '${_clock(_liveWindow!.now!.end)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFFC9C9D3),
                            fontSize: 15,
                            height: 1.4,
                            shadows: [
                              Shadow(color: Color(0x66000000), blurRadius: 3),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (_visible &&
                  (preferences.showNetworkSpeed || preferences.showClock)) ...[
                Row(
                  spacing: 16,
                  children: [
                    if (preferences.showNetworkSpeed)
                      NetworkSpeedText(session: _session, style: _statusStyle),
                    if (preferences.showClock)
                      const ClockText(style: _statusStyle),
                  ],
                ),
              ],
            ],
          ),
        ),
        _progress(bottom: 103, focusable: !_session.live),
        Positioned(
          left: televisionInset,
          right: televisionInset,
          bottom: 27,
          height: 60,
          child: Row(
            spacing: 12,
            children: _session.live
                ? _liveControls(colors)
                : _videoControls(colors, playing),
          ),
        ),
        if (menu != null)
          Positioned(
            left: 0,
            top: 0,
            child: CompositedTransformFollower(
              link: _links[menu]!,
              showWhenUnlinked: false,
              targetAnchor: Alignment.topRight,
              followerAnchor: Alignment.bottomRight,
              offset: const Offset(0, -20),
              child: _MenuEnter(key: ValueKey(menu), child: _menuBody(menu)),
            ),
          ),
      ],
    );
  }

  static const _statusStyle = TextStyle(
    color: Colors.white,
    fontSize: 24,
    fontWeight: FontWeight.w600,
    height: 1.3,
    fontFeatures: [FontFeature.tabularFigures()],
    shadows: [Shadow(color: Color(0x99000000), blurRadius: 3)],
  );

  List<Widget> _liveControls(ColorScheme colors) => [
    _round(
      _previous,
      Icons.skip_previous_rounded,
      tr('上一频道'),
      () => _episode(-1),
    ),
    _round(
      _play,
      _session.player.state.playing
          ? Icons.pause_rounded
          : Icons.play_arrow_rounded,
      _session.player.state.playing ? tr('暂停') : tr('播放'),
      _session.togglePlayback,
      strong: true,
    ),
    _round(_next, Icons.skip_next_rounded, tr('下一频道'), () => _episode(1)),
    const Spacer(),
    _pill(_channels, tr('换台'), tr('频道列表'), () => unawaited(_openChannelList())),
    _pill(_guide, tr('节目单'), tr('节目单'), () => unawaited(_openGuide())),
    _pill(
      _favorite,
      _currentFavorite ? tr('已收藏') : tr('收藏'),
      _currentFavorite ? tr('取消收藏') : tr('收藏频道'),
      () => unawaited(_toggleLiveFavorite()),
      color: _currentFavorite ? colors.primary : null,
    ),
    if (!_session.audio)
      CompositedTransformTarget(
        link: _links[_Menu.fit]!,
        child: _pill(
          _fit,
          tr('比例 {0}', [_session.videoFit.label]),
          tr('画面比例'),
          () => _openMenu(_Menu.fit),
        ),
      ),
  ];

  List<Widget> _videoControls(ColorScheme colors, bool playing) => [
    _round(
      _previous,
      Icons.skip_previous_rounded,
      tr('上一集'),
      () => _episode(-1),
    ),
    _round(
      _play,
      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
      playing ? tr('暂停') : tr('播放'),
      _session.togglePlayback,
      strong: true,
    ),
    _round(_next, Icons.skip_next_rounded, tr('下一集'), () => _episode(1)),
    const Spacer(),
    if (_session.danmakuSupported)
      _pill(
        _danmaku,
        _session.danmakuEnabled ? tr('弹幕 开') : tr('弹幕 关'),
        _session.danmakuEnabled ? tr('关闭弹幕') : tr('打开弹幕'),
        () => unawaited(_change(_session.toggleDanmaku)),
        color: _session.danmakuEnabled ? colors.primary : null,
      ),
    CompositedTransformTarget(
      link: _links[_Menu.skip]!,
      child: _pill(
        _skip,
        _session.skipRange.enabled ? tr('跳过 开') : tr('片头尾'),
        tr('跳过片头片尾'),
        () => _openMenu(_Menu.skip),
        color: _session.skipRange.enabled ? colors.primary : null,
      ),
    ),
    CompositedTransformTarget(
      link: _links[_Menu.speed]!,
      child: _pill(
        _speed,
        '${_session.speed}x',
        tr('倍速'),
        () => _openMenu(_Menu.speed),
      ),
    ),
    CompositedTransformTarget(
      link: _links[_Menu.quality]!,
      child: _pill(
        _quality,
        _session.qualityLabel,
        tr('清晰度'),
        () => _openMenu(_Menu.quality),
      ),
    ),
    if (_session.hasMultipleAudio)
      CompositedTransformTarget(
        link: _links[_Menu.audio]!,
        child: _pill(
          _audio,
          _audioTrackLabel(),
          tr('音轨'),
          () => _openMenu(_Menu.audio),
          color: _session.selectedAudioIndex > 0 ? colors.primary : null,
        ),
      ),
    if (_session.hasSubtitleTracks)
      CompositedTransformTarget(
        link: _links[_Menu.subtitle]!,
        child: _pill(
          _subtitle,
          _subtitleTrackLabel(),
          tr('字幕'),
          () => _openMenu(_Menu.subtitle),
          color: _session.selectedSubtitleIndex >= 0 ? colors.primary : null,
        ),
      ),
    if (!_session.audio)
      CompositedTransformTarget(
        link: _links[_Menu.fit]!,
        child: _pill(
          _fit,
          tr('比例 {0}', [_session.videoFit.label]),
          tr('画面比例'),
          () => _openMenu(_Menu.fit),
        ),
      ),
  ];
}

String _clock(DateTime time) =>
    '${time.hour.toString().padLeft(2, '0')}:'
    '${time.minute.toString().padLeft(2, '0')}';
