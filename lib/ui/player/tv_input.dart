part of 'television_player_page.dart';

extension _TelevisionInput on _TelevisionPlayerPageState {
  List<FocusNode> get _row => _session.live
      ? [
          _previous,
          _play,
          _next,
          _channels,
          _guide,
          _favorite,
          if (!_session.audio) _fit,
        ]
      : [
          _previous,
          _play,
          _next,
          if (_session.danmakuSupported) _danmaku,
          _skip,
          _speed,
          _quality,
          if (_session.hasMultipleAudio) _audio,
          if (_session.hasSubtitleTracks) _subtitle,
          if (!_session.audio) _fit,
        ];

  bool _enabled(FocusNode node) {
    if (_session.live) {
      final neighbors = widget.handle.neighbors;
      if (node == _previous) return neighbors?.hasPrevious ?? false;
      if (node == _next) return neighbors?.hasNext ?? false;
      if (node == _channels || node == _guide || node == _favorite) {
        return neighbors != null;
      }
      if (node == _play) return true;
      if (node == _fit) return !_session.audio;
      return false;
    }
    return node == _previous && _session.hasPrevious ||
        node == _next && _session.hasNext ||
        node == _speed && _session.ready ||
        node == _quality && _session.ready && !_session.local ||
        node == _audio && _session.ready && _session.hasMultipleAudio ||
        node == _subtitle && _session.ready && _session.hasSubtitleTracks ||
        node == _play ||
        node == _fit ||
        node == _skip ||
        node == _danmaku;
  }

  void _moveInRow(FocusNode from, int direction) {
    final row = _row;
    for (
      var index = row.indexOf(from) + direction;
      index >= 0 && index < row.length;
      index += direction
    ) {
      if (_enabled(row[index])) return row[index].requestFocus();
    }
  }

  List<Object> _values(_Menu menu) => switch (menu) {
    _Menu.speed => playbackSpeedOptions(_session.speed).reversed.toList(),
    _Menu.quality => [..._session.qualities, 0],
    _Menu.fit => VideoFit.values,
    _Menu.audio => [-1, ..._session.audioTracks.map((t) => t['index'] as int)],
    _Menu.subtitle => [
      -1,
      ..._session.subtitleTracks.map((t) => t['index'] as int),
    ],
    _Menu.skip => [
      _SkipItem.intro,
      _SkipItem.outro,
      if (_session.skipRange.enabled) _SkipItem.clear,
    ],
  };

  Object? _selected(_Menu menu) => switch (menu) {
    _Menu.speed => _session.speed,
    _Menu.quality => _session.quality,
    _Menu.fit => _session.videoFit,
    _Menu.audio => _session.selectedAudioIndex,
    _Menu.subtitle => _session.selectedSubtitleIndex,
    _Menu.skip => null,
  };

  FocusNode _button(_Menu menu) => switch (menu) {
    _Menu.speed => _speed,
    _Menu.quality => _quality,
    _Menu.fit => _fit,
    _Menu.audio => _audio,
    _Menu.subtitle => _subtitle,
    _Menu.skip => _skip,
  };

  void _openMenu(_Menu menu) {
    final values = _values(menu);
    final needed = menu == _Menu.skip ? _SkipItem.values.length : values.length;
    while (_options.length < needed) {
      _options.add(FocusNode());
    }
    _hideTimer?.cancel();
    _setState(() => _menu = menu);
    final selected = _selected(menu);
    final index = selected == null ? 0 : values.indexOf(selected);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _menu == menu) {
        _options[index < 0 ? 0 : index].requestFocus();
      }
    });
  }

  void _closeMenu({bool refocus = true}) {
    final menu = _menu;
    if (menu == null) return;
    _setState(() => _menu = null);
    if (refocus) _button(menu).requestFocus();
    _scheduleHide();
  }

  void _pick(_Menu menu, Object value) {
    if (menu == _Menu.skip) {
      unawaited(_applySkipItem(value as _SkipItem));
      return;
    }
    _closeMenu();
    unawaited(
      _change(
        () => switch (menu) {
          _Menu.speed => _session.setSpeed(value as double),
          _Menu.quality => _session.setQuality(value as int),
          _Menu.fit => _session.setVideoFit(value as VideoFit),
          _Menu.audio => _session.setAudioTrack(value as int),
          _Menu.subtitle => _session.setSubtitleTrack(value as int),
          _Menu.skip => Future<void>.value(),
        },
      ),
    );
  }

  Future<void> _stepSkip({required bool intro, required int delta}) async {
    final range = _session.skipRange;
    final current = intro ? range.introSeconds : range.outroSeconds;
    final next = (current + delta).clamp(0, dramaSkipMaxSeconds);
    if (next == current) return;
    await _change(() async {
      if (intro) {
        await _session.setIntroSeconds(next);
        _sayNotice(
          next > 0 ? tr('已设片头 {0}', [formatSkipClock(next)]) : tr('已关闭跳过片头'),
        );
      } else {
        await _session.setOutroSeconds(next);
        _sayNotice(
          next > 0 ? tr('已设片尾 {0}', [formatSkipClock(next)]) : tr('已关闭跳过片尾'),
        );
      }
    });
  }

  Future<void> _applySkipItem(_SkipItem item) async {
    switch (item) {
      case _SkipItem.intro:
        final seconds = _session.captureIntroSeconds();
        await _change(() async {
          await _session.setIntroSeconds(seconds);
          _sayNotice(
            seconds > 0
                ? tr('已设片头 {0}', [formatSkipClock(seconds)])
                : tr('已关闭跳过片头'),
          );
        });
      case _SkipItem.outro:
        final seconds = _session.captureOutroSeconds();
        if (seconds == null) {
          _sayNotice(tr('暂未获取到视频时长'));
          return;
        }
        await _change(() async {
          await _session.setOutroSeconds(seconds);
          _sayNotice(
            seconds > 0
                ? tr('已设片尾 {0}', [formatSkipClock(seconds)])
                : tr('已关闭跳过片尾'),
          );
        });
      case _SkipItem.clear:
        _closeMenu();
        await _change(() async {
          await _session.clearSkipRange();
          _sayNotice(tr('已关闭跳过片头片尾'));
        });
    }
  }

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent || _session.error != null) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final down = event is KeyDownEvent;
    switch (key) {
      case LogicalKeyboardKey.mediaPlayPause || LogicalKeyboardKey.space:
        if (down) _session.togglePlayback();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.mediaPlay || LogicalKeyboardKey.mediaPause:
        if (down &&
            _session.player.state.playing !=
                (key == LogicalKeyboardKey.mediaPlay)) {
          _session.togglePlayback();
        }
        return KeyEventResult.handled;
      case LogicalKeyboardKey.mediaTrackNext:
        if (down) _episode(1);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.mediaTrackPrevious:
        if (down) _episode(-1);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.mediaFastForward:
        if (down && _session.live) {
          _switchChannel(1);
        } else {
          _step(10);
        }
        return KeyEventResult.handled;
      case LogicalKeyboardKey.mediaRewind:
        if (down && _session.live) {
          _switchChannel(-1);
        } else {
          _step(-10);
        }
        return KeyEventResult.handled;
      case LogicalKeyboardKey.contextMenu:
        if (down && _session.live) unawaited(_openChannelList());
        return KeyEventResult.handled;
    }
    if (_menu case final menu?) return _menuKey(menu, key);
    final horizontal = key == LogicalKeyboardKey.arrowLeft
        ? -1
        : key == LogicalKeyboardKey.arrowRight
        ? 1
        : 0;
    // 直播没有时移，左右是死键；控件收起时直接换台，控件展开时留给焦点移动。
    if (_session.live && horizontal != 0 && !_visible && down) {
      _switchChannel(horizontal);
      return KeyEventResult.handled;
    }
    if (!_visible) {
      if (horizontal != 0) {
        _step(horizontal * 10);
        return KeyEventResult.handled;
      }
      if (_arrows.contains(key) || _confirms.contains(key)) {
        if (down) _reveal();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    _scheduleHide();
    final node = FocusManager.instance.primaryFocus;
    if (node == _bar) {
      if (horizontal != 0) {
        _step(horizontal * 10);
      } else if (key == LogicalKeyboardKey.arrowDown) {
        _play.requestFocus();
      } else if (_confirms.contains(key)) {
        if (down) _session.togglePlayback();
      } else if (key != LogicalKeyboardKey.arrowUp) {
        return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }
    if (!_arrows.contains(key)) return KeyEventResult.ignored;
    if (node != null && _row.contains(node)) {
      if (horizontal != 0) {
        _moveInRow(node, horizontal);
      } else if (key == LogicalKeyboardKey.arrowUp) {
        if (_session.live) {
          unawaited(_openChannelList());
        } else {
          _bar.requestFocus();
        }
      }
    } else {
      _play.requestFocus();
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _menuKey(_Menu menu, LogicalKeyboardKey key) {
    if (!_arrows.contains(key)) return KeyEventResult.ignored;
    final values = _values(menu);
    final count = values.length;
    final index = _options.indexWhere((node) => node.hasPrimaryFocus);
    if (menu == _Menu.skip &&
        (key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight)) {
      if (index >= 0 && index < count) {
        final item = values[index] as _SkipItem;
        if (item == _SkipItem.intro || item == _SkipItem.outro) {
          unawaited(
            _stepSkip(
              intro: item == _SkipItem.intro,
              delta: key == LogicalKeyboardKey.arrowLeft ? -5 : 5,
            ),
          );
        }
      }
      return KeyEventResult.handled;
    }
    final step = key == LogicalKeyboardKey.arrowUp
        ? -1
        : key == LogicalKeyboardKey.arrowDown
        ? 1
        : 0;
    final target = index < 0 ? 0 : (index + step).clamp(0, count - 1);
    _options[target].requestFocus();
    return KeyEventResult.handled;
  }
}
