import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_language.dart';
import 'television_style.dart';

class TelevisionPanelItem<T> {
  const TelevisionPanelItem({
    required this.value,
    required this.title,
    this.subtitle,
    this.selected = false,
  });
  final T value;
  final String title;
  final String? subtitle;
  final bool selected;
}

/// 电视端的右侧选择面板：竖向列表、上下移动、确认返回选中项。
///
/// 换站源、换台都用它，避免遥控器去点 Material 的下拉框。
Future<T?> showTelevisionPanel<T>({
  required BuildContext context,
  required String title,
  String? subtitle,
  String? hint,
  required List<TelevisionPanelItem<T>> items,
  int initialIndex = 0,
}) {
  final seed = Theme.of(context).colorScheme.primary;
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (context, _, _) => Theme(
      data: Theme.of(context).copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
        ),
      ),
      child: Align(
        alignment: Alignment.centerRight,
        child: Material(
          color: tvBackground,
          elevation: 12,
          child: SizedBox(
            width: 440,
            height: double.infinity,
            child: _TelevisionPanel<T>(
              title: title,
              subtitle: subtitle,
              hint: hint,
              items: items,
              initialIndex: initialIndex,
            ),
          ),
        ),
      ),
    ),
    transitionBuilder: (_, animation, _, child) => SlideTransition(
      position: Tween(
        begin: const Offset(1, 0),
        end: Offset.zero,
      ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
      child: child,
    ),
  );
}

class _TelevisionPanel<T> extends StatefulWidget {
  const _TelevisionPanel({
    required this.title,
    required this.subtitle,
    required this.hint,
    required this.items,
    required this.initialIndex,
  });
  final String title;
  final String? subtitle;
  final String? hint;
  final List<TelevisionPanelItem<T>> items;
  final int initialIndex;

  @override
  State<_TelevisionPanel<T>> createState() => _TelevisionPanelState<T>();
}

class _TelevisionPanelState<T> extends State<_TelevisionPanel<T>> {
  static const _extent = 62.0;
  final _focus = FocusNode(debugLabel: 'tv-panel');
  final _scroll = ScrollController();
  late int _index = widget.initialIndex.clamp(
    0,
    widget.items.isEmpty ? 0 : widget.items.length - 1,
  );
  Timer? _repeat;
  LogicalKeyboardKey? _held;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _reveal(animate: false),
    );
  }

  @override
  void dispose() {
    _stopRepeat();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _stopRepeat() {
    _repeat?.cancel();
    _repeat = null;
    _held = null;
  }

  void _reveal({bool animate = true}) {
    if (!mounted || !_scroll.hasClients) return;
    final position = _scroll.position;
    final target = (_index * _extent - position.viewportDimension * .4).clamp(
      0.0,
      position.maxScrollExtent,
    );
    if (!animate) {
      _scroll.jumpTo(target);
      return;
    }
    unawaited(
      _scroll.animateTo(
        target,
        duration: tvFocusDuration,
        curve: Curves.easeOut,
      ),
    );
  }

  void _move(int delta) {
    final next = (_index + delta).clamp(0, widget.items.length - 1);
    if (next == _index) return;
    setState(() => _index = next);
    _reveal();
  }

  void _activate() {
    if (widget.items.isEmpty) return;
    Navigator.of(context).pop(widget.items[_index].value);
  }

  void _tap(int index) {
    setState(() => _index = index);
    _activate();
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
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.gameButtonA ||
        key == LogicalKeyboardKey.space) {
      _stopRepeat();
      _activate();
      return KeyEventResult.handled;
    }
    final delta = key == LogicalKeyboardKey.arrowDown
        ? 1
        : key == LogicalKeyboardKey.arrowUp
        ? -1
        : 0;
    if (delta == 0) return KeyEventResult.ignored;
    _stopRepeat();
    _move(delta);
    _held = key;
    _repeat = Timer(const Duration(milliseconds: 380), () => _accelerate(key));
    return KeyEventResult.handled;
  }

  void _accelerate(LogicalKeyboardKey key) {
    if (!mounted || !_focus.hasPrimaryFocus) {
      _stopRepeat();
      return;
    }
    final delta = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
    _move(delta);
    _repeat = Timer(const Duration(milliseconds: 90), () => _accelerate(key));
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: ColoredBox(
        color: tvBackground,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(28, 36, 28, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tvText(26, 34, tvTextPrimary, FontWeight.w800),
                        ),
                        if (widget.subtitle case final subtitle?)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: tvText(13, 18, tvTextMuted),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Text(
                    tr('{0} 项', [widget.items.length]),
                    style: tvText(13, 18, tvTextMuted),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0x1FFFFFFF)),
            Expanded(
              child: widget.items.isEmpty
                  ? Center(
                      child: Text(
                        tr('这里还没有内容'),
                        style: tvText(15, 22, tvTextMuted),
                      ),
                    )
                  : AnimatedBuilder(
                      animation: _focus,
                      builder: (context, _) => ListView.builder(
                        controller: _scroll,
                        itemExtent: _extent,
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                        itemCount: widget.items.length,
                        itemBuilder: (context, index) =>
                            _tile(widget.items[index], index),
                      ),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(28, 10, 28, 28),
              child: Text(
                widget.hint ?? tr('上下选择 · 确认打开 · 返回关闭'),
                style: tvText(12, 18, tvTextFaint),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile(TelevisionPanelItem<T> item, int index) {
    final focused = index == _index && _focus.hasPrimaryFocus;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TelevisionSurface(
        focused: focused,
        scale: 1.02,
        color: item.selected
            ? Colors.white.withValues(alpha: .10)
            : Colors.white.withValues(alpha: .04),
        radius: 12,
        height: 54,
        padding: 14,
        onTap: () => _tap(index),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tvText(
                      17,
                      22,
                      focused ? tvFocusInk : tvTextPrimary,
                      item.selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  if (item.subtitle case final subtitle?
                      when subtitle.isNotEmpty)
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tvText(
                        12,
                        16,
                        focused ? const Color(0xFF55555F) : tvTextMuted,
                      ),
                    ),
                ],
              ),
            ),
            if (item.selected)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Icon(
                  Icons.check_rounded,
                  size: 18,
                  color: focused ? tvFocusInk : tvAccent,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
