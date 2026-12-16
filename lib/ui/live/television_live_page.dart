import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_language.dart';
import '../../features/storage/local_store.dart';
import '../../core/models.dart';
import '../player/live_guide.dart';
import '../widgets/television_panel.dart';
import '../widgets/television_style.dart';
import 'live_catalog.dart';
import 'live_channel_logo.dart';
import 'live_playback.dart';

enum _Zone { rail, list, actions }

enum _RailAction { source, refresh }

class _RailEntry {
  const _RailEntry.section(this.section) : action = null;
  const _RailEntry.action(this.action) : section = null;
  final LiveSection? section;
  final _RailAction? action;
}

/// 电视端直播页：左侧分区栏、中间频道列表、右侧节目单。
///
/// 方向键在三个区域间移动，确认键起播；不再需要遥控器去点下拉框和长按。
class TelevisionLivePage extends StatefulWidget {
  const TelevisionLivePage({
    super.key,
    required this.catalog,
    required this.store,
  });
  final LiveCatalog catalog;
  final LocalStore store;

  @override
  State<TelevisionLivePage> createState() => _TelevisionLivePageState();
}

class _TelevisionLivePageState extends State<TelevisionLivePage> {
  static const _inset = 48.0;
  static const _rowHeight = 78.0;
  static const _rowGap = 6.0;
  static const _rowExtent = _rowHeight + _rowGap;
  static const _railHeight = 44.0;
  static const _railGap = 4.0;
  static const _railExtent = _railHeight + _railGap;
  static final _confirms = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.gameButtonA,
  };
  static final _arrows = {
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
  };

  final _focus = FocusNode(debugLabel: 'tv-live');
  final _railScroll = ScrollController();
  final _listScroll = ScrollController();
  _Zone _zone = _Zone.list;
  int _railIndex = 0;
  int _channel = 0;
  int _action = 0;
  LiveSection? _renderedSection;
  String _programKey = '';
  Timer? _repeat;
  Timer? _programTimer;
  Timer? _ticker;
  LogicalKeyboardKey? _held;

  LiveCatalog get _catalog => widget.catalog;
  LocalStore get _store => widget.store;

  List<LiveChannel> get _channels => _catalog.channels;

  LiveChannel? get _currentChannel {
    final channels = _channels;
    if (channels.isEmpty) return null;
    return channels[_channel.clamp(0, channels.length - 1)];
  }

  @override
  void initState() {
    super.initState();
    _catalog.addListener(_catalogChanged);
    _ticker = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focus.requestFocus();
      _focusChannelChanged(_currentChannel);
    });
  }

  @override
  void dispose() {
    _catalog.removeListener(_catalogChanged);
    _ticker?.cancel();
    _stopRepeat();
    _programTimer?.cancel();
    _focus.dispose();
    _railScroll.dispose();
    _listScroll.dispose();
    super.dispose();
  }

  LiveChannel? get _focusedChannel => _currentChannel;

  void _catalogChanged() {
    if (!mounted) return;
    setState(() {});
    _revealList(animate: false);
    _focusChannelChanged(_currentChannel);
  }

  void _focusChannelChanged(LiveChannel? channel) {
    final key = channel == null ? '' : '${channel.source}:${channel.id}';
    if (key == _programKey) return;
    _programKey = key;
    _programTimer?.cancel();
    if (channel == null) return;
    _programTimer = Timer(const Duration(milliseconds: 240), () {
      if (!mounted) return;
      _catalog.programs(channel);
    });
  }

  void _stopRepeat() {
    _repeat?.cancel();
    _repeat = null;
    _held = null;
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final key = event.logicalKey;
    if (event is KeyUpEvent) {
      if (key == _held) _stopRepeat();
      return KeyEventResult.ignored;
    }
    if (event is KeyRepeatEvent) {
      return key == _held ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    _stopRepeat();
    if (_confirms.contains(key)) {
      unawaited(_activate());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.contextMenu) {
      unawaited(_openGuide());
      return KeyEventResult.handled;
    }
    if (!_arrows.contains(key)) return KeyEventResult.ignored;
    _step(key);
    _held = key;
    _repeat = Timer(const Duration(milliseconds: 380), () => _accelerate(key));
    return KeyEventResult.handled;
  }

  void _accelerate(LogicalKeyboardKey key) {
    if (!mounted || !_focus.hasPrimaryFocus) {
      _stopRepeat();
      return;
    }
    _step(key);
    _repeat = Timer(const Duration(milliseconds: 80), () => _accelerate(key));
  }

  void _step(LogicalKeyboardKey key) {
    final up = key == LogicalKeyboardKey.arrowUp;
    final down = key == LogicalKeyboardKey.arrowDown;
    final left = key == LogicalKeyboardKey.arrowLeft;
    final right = key == LogicalKeyboardKey.arrowRight;
    switch (_zone) {
      case _Zone.rail:
        final count = _railEntries().length;
        if (up || down) {
          if (count == 0) return;
          final next = (_railIndex + (down ? 1 : -1)).clamp(0, count - 1);
          if (next == _railIndex) return;
          setState(() => _railIndex = next);
          _revealRail();
        } else if (right) {
          unawaited(_activateRail());
        }
      case _Zone.list:
        final count = _channels.length;
        if (up) {
          if (_channel <= 0 || count == 0) {
            _enterRail();
          } else {
            setState(() => _channel--);
            _revealList();
            _focusChannelChanged(_currentChannel);
          }
        } else if (down) {
          if (_channel + 1 < count) {
            setState(() => _channel++);
            _revealList();
            _focusChannelChanged(_currentChannel);
          }
        } else if (left) {
          _enterRail();
        } else if (right && count > 0) {
          setState(() {
            _zone = _Zone.actions;
            _action = 0;
          });
        }
      case _Zone.actions:
        if (left) {
          if (_action == 0) {
            setState(() => _zone = _Zone.list);
          } else {
            setState(() => _action--);
          }
        } else if (right) {
          if (_action < 1) setState(() => _action++);
        } else if (up || down) {
          setState(() => _zone = _Zone.list);
        }
    }
  }

  Future<void> _activate() async {
    switch (_zone) {
      case _Zone.rail:
        await _activateRail();
      case _Zone.list:
        await _playFocused();
      case _Zone.actions:
        await _activateAction();
    }
  }

  Future<void> _activateRail() async {
    final entries = _railEntries();
    if (entries.isEmpty) return;
    final entry = entries[_railIndex.clamp(0, entries.length - 1)];
    switch (entry.action) {
      case _RailAction.source:
        await _pickSource();
      case _RailAction.refresh:
        await _catalog.refresh();
        if (!mounted) return;
        _focus.requestFocus();
      case null:
        final section = entry.section!;
        setState(() {
          _zone = _Zone.list;
          _channel = 0;
        });
        _focus.requestFocus();
        if (section != _catalog.section) {
          await _catalog.selectSection(section);
          if (!mounted) return;
          _focus.requestFocus();
        }
    }
  }

  Future<void> _playFocused() async {
    final channel = _focusedChannel;
    if (channel == null) return;
    unawaited(
      _store
          .recordLiveRecent(
            LiveMark(
              source: channel.source,
              id: channel.id,
              name: channel.name,
              logo: channel.logo,
            ),
          )
          .catchError((Object _) {}),
    );
    await openLiveChannel(
      context,
      store: _store,
      channel: channel,
      order: _channels,
    );
    if (!mounted) return;
    _focus.requestFocus();
    unawaited(_catalog.refreshWindows());
  }

  Future<void> _activateAction() async {
    final channel = _focusedChannel;
    if (channel == null) return;
    if (_action == 0) {
      await _toggleFavorite(channel);
    } else {
      await _openGuide();
    }
  }

  Future<void> _toggleFavorite(LiveChannel channel) async {
    try {
      await _store.toggleLiveFavorite(
        LiveMark(
          source: channel.source,
          id: channel.id,
          name: channel.name,
          logo: channel.logo,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      final message = error is StateError
          ? error.message.toString()
          : tr('收藏失败，请重试');
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(message),
            duration: const Duration(seconds: 2),
          ),
        );
      return;
    }
    if (!mounted) return;
    if (_catalog.section?.kind == LiveSectionKind.favorites) {
      await _catalog.refresh();
      if (!mounted) return;
      _focus.requestFocus();
    }
  }

  Future<void> _openGuide() async {
    final channel = _focusedChannel;
    if (channel == null) return;
    await showLiveGuide(
      context,
      repository: _catalog.repository,
      source: channel.source,
      channelId: channel.id,
      title: channel.name,
    );
    if (!mounted) return;
    _focus.requestFocus();
  }

  Future<void> _pickSource() async {
    final sources = _catalog.sources;
    if (sources.length < 2) return;
    final current = sources.indexWhere((site) => site.id == _catalog.source);
    final chosen = await showTelevisionPanel<String>(
      context: context,
      title: tr('切换站源'),
      subtitle: _catalog.sourceName,
      items: [
        for (final site in sources)
          TelevisionPanelItem(
            value: site.id,
            title: site.name,
            subtitle: site.description.isEmpty ? null : site.description,
            selected: site.id == _catalog.source,
          ),
      ],
      initialIndex: current < 0 ? 0 : current,
    );
    if (chosen == null || !mounted) return;
    _focus.requestFocus();
    setState(() {
      _zone = _Zone.list;
      _channel = 0;
      _railIndex = 0;
    });
    await _catalog.selectSource(chosen);
  }

  void _enterRail() {
    final entries = _railEntries();
    final selected = _catalog.section;
    final index = selected == null
        ? 0
        : entries.indexWhere((entry) => entry.section == selected);
    setState(() {
      _zone = _Zone.rail;
      _railIndex = index < 0 ? 0 : index;
    });
    _revealRail();
  }

  void _tapRail(int index, {required bool activate}) {
    setState(() {
      _zone = _Zone.rail;
      _railIndex = index;
    });
    _focus.requestFocus();
    _revealRail();
    if (activate) unawaited(_activateRail());
  }

  void _tapChannel(int index) {
    setState(() {
      _zone = _Zone.list;
      _channel = index;
    });
    _focus.requestFocus();
    _revealList();
    _focusChannelChanged(_currentChannel);
    unawaited(_playFocused());
  }

  void _tapAction(int action) {
    setState(() {
      _zone = _Zone.actions;
      _action = action;
    });
    _focus.requestFocus();
    unawaited(_activateAction());
  }

  void _revealRail() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_railScroll.hasClients) return;
      final position = _railScroll.position;
      final target =
          (_railIndex * _railExtent - position.viewportDimension * .4).clamp(
            0.0,
            position.maxScrollExtent,
          );
      unawaited(
        _railScroll.animateTo(
          target,
          duration: tvFocusDuration,
          curve: Curves.easeOut,
        ),
      );
    });
  }

  void _revealList({bool animate = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_listScroll.hasClients) return;
      final position = _listScroll.position;
      final target = (_channel * _rowExtent - position.viewportDimension * .4)
          .clamp(0.0, position.maxScrollExtent);
      if (!animate) {
        _listScroll.jumpTo(target);
        return;
      }
      unawaited(
        _listScroll.animateTo(
          target,
          duration: tvFocusDuration,
          curve: Curves.easeOut,
        ),
      );
    });
  }

  List<_RailEntry> _railEntries() {
    final entries = [
      for (final section in _catalog.sections) _RailEntry.section(section),
    ];
    if (_catalog.sources.length > 1) {
      entries.add(const _RailEntry.action(_RailAction.source));
    }
    entries.add(const _RailEntry.action(_RailAction.refresh));
    return entries;
  }

  @override
  Widget build(BuildContext context) {
    final catalog = _catalog;
    if (catalog.section != _renderedSection) {
      _renderedSection = catalog.section;
      _channel = 0;
      _programKey = '';
    }
    final entries = _railEntries();
    _railIndex = entries.isEmpty ? 0 : _railIndex.clamp(0, entries.length - 1);
    if (_channels.isNotEmpty) {
      _channel = _channel.clamp(0, _channels.length - 1);
    } else {
      _channel = 0;
    }
    return Scaffold(
      backgroundColor: tvBackground,
      body: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: SafeArea(
          child: AnimatedBuilder(
            animation: Listenable.merge([catalog, _store]),
            builder: (context, _) => _layout(entries),
          ),
        ),
      ),
    );
  }

  Widget _layout(List<_RailEntry> entries) {
    if (_catalog.sources.isEmpty) {
      return _notice(tr('没有支持直播的站源'), tr('返回回到发现页'));
    }
    final size = MediaQuery.sizeOf(context);
    final railWidth = (size.width * .15).clamp(196.0, 248.0);
    final guideWidth = (size.width * .26).clamp(300.0, 520.0);
    return Column(
      children: [
        _header(),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: railWidth, child: _rail(entries)),
              const SizedBox(width: 24),
              Expanded(child: _channelList()),
              const SizedBox(width: 24),
              SizedBox(width: guideWidth, child: _guidePane()),
            ],
          ),
        ),
      ],
    );
  }

  Widget _header() => Padding(
    padding: const EdgeInsets.fromLTRB(_inset, 26, _inset, 10),
    child: Row(
      children: [
        const Icon(Icons.live_tv_rounded, color: tvAccent, size: 26),
        const SizedBox(width: 10),
        Text(tr('电视直播'), style: tvText(28, 34, tvTextPrimary, FontWeight.w800)),
        const SizedBox(width: 16),
        Text(_catalog.sourceName, style: tvText(15, 20, tvTextMuted)),
        const Spacer(),
        if (_catalog.section case final section?)
          Text(
            '${section.name} · ${_channels.length} ${tr('个台')}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tvText(14, 20, tvTextMuted),
          ),
      ],
    ),
  );

  Widget _rail(List<_RailEntry> entries) {
    final firstAction = entries.indexWhere((entry) => entry.action != null);
    return AnimatedBuilder(
      animation: _focus,
      builder: (context, _) => ListView.builder(
        controller: _railScroll,
        padding: const EdgeInsets.only(top: 4, bottom: 16),
        itemCount: entries.length,
        itemBuilder: (context, index) => Padding(
          padding: EdgeInsets.only(
            bottom: _railGap,
            top: index == firstAction && firstAction > 0 ? 14 : 0,
          ),
          child: _railTile(entries[index], index),
        ),
      ),
    );
  }

  Widget _railTile(_RailEntry entry, int index) {
    final focused = _zone == _Zone.rail && _railIndex == index;
    final selected = entry.section != null && entry.section == _catalog.section;
    final (icon, label, count) = switch (entry) {
      _RailEntry(section: final section?) => (
        switch (section.kind) {
          LiveSectionKind.favorites => Icons.star_rounded,
          LiveSectionKind.recent => Icons.history_rounded,
          LiveSectionKind.category => Icons.live_tv_rounded,
        },
        section.name,
        switch (section.kind) {
          LiveSectionKind.favorites => _store.liveFavorites.length,
          LiveSectionKind.recent => _store.liveRecent.length,
          LiveSectionKind.category => null,
        },
      ),
      _RailEntry(action: _RailAction.source) => (
        Icons.swap_horiz_rounded,
        tr('切换站源'),
        _catalog.sources.length,
      ),
      _RailEntry(action: _RailAction.refresh) => (
        Icons.refresh_rounded,
        tr('刷新频道'),
        null,
      ),
      _ => (Icons.live_tv_rounded, '', null),
    };
    return TelevisionSurface(
      focused: focused,
      scale: 1.02,
      color: selected
          ? Colors.white.withValues(alpha: .10)
          : Colors.white.withValues(alpha: .03),
      radius: 12,
      height: _railHeight,
      padding: 14,
      onTap: () => _tapRail(index, activate: true),
      child: Row(
        children: [
          Icon(
            icon,
            size: 18,
            color: focused
                ? tvFocusInk
                : selected
                ? tvAccent
                : tvTextMuted,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tvText(
                16,
                20,
                focused
                    ? tvFocusInk
                    : selected
                    ? tvTextPrimary
                    : tvTextSecondary,
                selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
          if (count != null && count > 0)
            Text(
              '$count',
              style: tvText(
                12,
                16,
                focused ? const Color(0xFF55555F) : tvTextFaint,
              ),
            ),
        ],
      ),
    );
  }

  Widget _channelList() {
    if (_catalog.failed) {
      return _notice(tr('电视直播加载失败'), tr('在左侧选择「刷新频道」重试'));
    }
    if (_catalog.loading && _channels.isEmpty) {
      return const Center(child: CircularProgressIndicator(color: tvAccent));
    }
    if (_channels.isEmpty) {
      return _notice(
        tr('这个分区还没有频道'),
        _catalog.section?.kind == LiveSectionKind.favorites
            ? tr('在频道列表上按右键即可收藏')
            : '',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
          child: Row(
            children: [
              Text(
                '${_channels.length} ${tr('个台')}',
                style: tvText(14, 20, tvTextMuted),
              ),
              const Spacer(),
              Text(
                tr('确认观看 · 左键分区 · 右键操作'),
                style: tvText(13, 18, tvTextFaint),
              ),
            ],
          ),
        ),
        Expanded(
          child: AnimatedBuilder(
            animation: _focus,
            builder: (context, _) => ListView.builder(
              controller: _listScroll,
              padding: EdgeInsets.zero,
              itemExtent: _rowExtent,
              itemCount: _channels.length,
              itemBuilder: (context, index) => _channelTile(index),
            ),
          ),
        ),
      ],
    );
  }

  Widget _notice(String title, String hint) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title, style: tvText(20, 28, tvTextPrimary, FontWeight.w700)),
        if (hint.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(hint, style: tvText(14, 20, tvTextMuted)),
        ],
      ],
    ),
  );

  Widget _channelTile(int index) {
    final channel = _channels[index];
    final focused = _zone == _Zone.list && _channel == index;
    final acting = _zone == _Zone.actions && _channel == index;
    final highlighted = focused || acting;
    final window = _catalog.windowOf(channel.id);
    final now = window?.now;
    final nowAt = DateTime.now();
    final favorite = _store.isLiveFavorite(channel.source, channel.id);
    return Padding(
      padding: const EdgeInsets.only(bottom: _rowGap),
      child: GestureDetector(
        onTap: () => _tapChannel(index),
        child: AnimatedContainer(
          duration: tvFocusDuration,
          height: _rowHeight,
          padding: const EdgeInsets.fromLTRB(14, 0, 12, 0),
          decoration: BoxDecoration(
            color: highlighted
                ? Colors.white
                : Colors.white.withValues(alpha: .055),
            borderRadius: BorderRadius.circular(12),
            boxShadow: highlighted ? tvFocusShadow : null,
          ),
          child: Row(
            children: [
              SizedBox(
                width: 34,
                child: Text(
                  '${index + 1}',
                  textAlign: TextAlign.center,
                  style: tvText(
                    15,
                    20,
                    highlighted ? const Color(0xFF7B7B88) : tvTextFaint,
                    FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 72,
                height: 40,
                child: LiveChannelLogo(
                  channel: channel,
                  radius: 8,
                  inset: 5,
                  decodeWidth: 160,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            channel.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tvText(
                              18,
                              24,
                              highlighted ? tvFocusInk : tvTextPrimary,
                              FontWeight.w700,
                            ),
                          ),
                        ),
                        if (channel.lines > 1) ...[
                          const SizedBox(width: 8),
                          Text(
                            tr('{0} 线路', [channel.lines]),
                            style: tvText(
                              11,
                              16,
                              highlighted
                                  ? const Color(0xFF7B7B88)
                                  : tvTextFaint,
                            ),
                          ),
                        ],
                        if (favorite) ...[
                          const SizedBox(width: 6),
                          Icon(
                            Icons.star_rounded,
                            size: 14,
                            color: highlighted
                                ? const Color(0xFFB8860B)
                                : tvScoreColor,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            now?.title ?? tr('暂无节目单'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tvText(
                              13,
                              18,
                              highlighted
                                  ? const Color(0xFF55555F)
                                  : tvTextSecondary,
                            ),
                          ),
                        ),
                        if (now != null) ...[
                          const SizedBox(width: 8),
                          Text(
                            '${_clock(now.start)}-${_clock(now.end)}',
                            style: tvText(
                              11,
                              16,
                              highlighted
                                  ? const Color(0xFF7B7B88)
                                  : tvTextFaint,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: now?.progressAt(nowAt) ?? 0,
                        minHeight: 3,
                        backgroundColor: highlighted
                            ? const Color(0x1F000000)
                            : const Color(0x26FFFFFF),
                        valueColor: AlwaysStoppedAnimation(
                          highlighted
                              ? tvAccent
                              : tvAccent.withValues(alpha: .7),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (highlighted) ...[
                const SizedBox(width: 12),
                _actionPill(
                  icon: favorite
                      ? Icons.star_rounded
                      : Icons.star_outline_rounded,
                  focused: acting && _action == 0,
                  onTap: () => _tapAction(0),
                ),
                const SizedBox(width: 8),
                _actionPill(
                  icon: Icons.schedule_rounded,
                  focused: acting && _action == 1,
                  onTap: () => _tapAction(1),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _actionPill({
    required IconData icon,
    required bool focused,
    required VoidCallback onTap,
  }) => GestureDetector(
    onTap: onTap,
    child: AnimatedContainer(
      duration: tvFocusDuration,
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: focused ? tvAccent : const Color(0x14000000),
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: 20, color: focused ? Colors.white : tvFocusInk),
    ),
  );

  Widget _guidePane() {
    final channel = _focusedChannel;
    if (channel == null) return const SizedBox.shrink();
    final window = _catalog.windowOf(channel.id);
    final programs = _catalog.cachedPrograms(channel);
    final nowAt = DateTime.now();
    final current =
        window?.now ??
        programs.where((program) => program.contains(nowAt)).firstOrNull;
    final upcoming = [
      for (final program in programs)
        if (program.start.isAfter(current?.end ?? nowAt)) program,
    ].take(6).toList(growable: false);
    return Container(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .045),
        borderRadius: BorderRadius.circular(16),
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox(
                width: 88,
                height: 50,
                child: LiveChannelLogo(
                  channel: channel,
                  radius: 8,
                  inset: 6,
                  decodeWidth: 180,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      channel.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tvText(20, 26, tvTextPrimary, FontWeight.w800),
                    ),
                    Text(
                      _catalog.sourceName,
                      style: tvText(12, 16, tvTextFaint),
                    ),
                  ],
                ),
              ),
              Icon(
                _store.isLiveFavorite(channel.source, channel.id)
                    ? Icons.star_rounded
                    : Icons.star_outline_rounded,
                size: 20,
                color: _store.isLiveFavorite(channel.source, channel.id)
                    ? tvScoreColor
                    : tvTextFaint,
              ),
            ],
          ),
          const SizedBox(height: 20),
          Text(tr('正在播'), style: tvText(12, 16, tvAccent, FontWeight.w700)),
          const SizedBox(height: 6),
          if (current == null)
            Text(
              _catalog.programsLoading(channel) ? tr('节目单加载中…') : tr('节目单暂缺'),
              style: tvText(15, 22, tvTextMuted),
            )
          else ...[
            Text(
              current.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: tvText(19, 26, tvTextPrimary, FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              '${_clock(current.start)}-${_clock(current.end)}',
              style: tvText(12, 16, tvTextMuted),
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: current.progressAt(nowAt),
                minHeight: 4,
                backgroundColor: const Color(0x26FFFFFF),
                valueColor: const AlwaysStoppedAnimation(tvAccent),
              ),
            ),
            if (current.description.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                current.description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: tvText(12, 17, tvTextMuted),
              ),
            ],
          ],
          const SizedBox(height: 18),
          const Divider(height: 1, color: Color(0x1FFFFFFF)),
          const SizedBox(height: 14),
          Text(tr('接下来'), style: tvText(12, 16, tvTextMuted, FontWeight.w700)),
          const SizedBox(height: 8),
          if (upcoming.isEmpty)
            Text(
              _catalog.programsLoading(channel) ? tr('节目单加载中…') : tr('暂无更多节目'),
              style: tvText(13, 18, tvTextFaint),
            )
          else
            Expanded(
              child: ListView.builder(
                physics: const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.zero,
                itemCount: upcoming.length,
                itemBuilder: (context, index) {
                  final program = upcoming[index];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 46,
                          child: Text(
                            _clock(program.start),
                            style: tvText(12, 17, tvTextFaint),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            program.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tvText(13, 18, tvTextSecondary),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  static String _clock(DateTime time) =>
      '${time.hour.toString().padLeft(2, '0')}:'
      '${time.minute.toString().padLeft(2, '0')}';
}
