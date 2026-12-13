import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../app_scope.dart';
import '../../models.dart';
import '../widgets/television_style.dart';

/// 直播节目单：今天 / 明天两档，当前节目高亮。
///
/// 只做展示——直播没有时移，点节目不回看。电视端用右侧深色面板，
/// 上下键滚动、左右键切天，遥控器不用去点分段按钮。
Future<void> showLiveGuide(
  BuildContext context, {
  required AppRepository repository,
  required String source,
  required String channelId,
  required String title,
}) async {
  final form = AppScope.formFactorOf(context);
  if (form == FormFactor.television) {
    final seed = Theme.of(context).colorScheme.primary;
    await showGeneralDialog<void>(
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
              width: 560,
              height: double.infinity,
              child: _LiveGuideBody(
                source: source,
                channelId: channelId,
                repository: repository,
                title: title,
                television: true,
              ),
            ),
          ),
        ),
      ),
      transitionBuilder: (_, animation, _, child) => SlideTransition(
        position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(
          CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
        ),
        child: child,
      ),
    );
    return;
  }
  final wide =
      form != FormFactor.phone || MediaQuery.sizeOf(context).width >= 720;
  if (wide) {
    await showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        child: SizedBox(
          width: 520,
          height: 560,
          child: _LiveGuideBody(
            source: source,
            channelId: channelId,
            repository: repository,
            title: title,
          ),
        ),
      ),
    );
    return;
  }
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: .7,
      minChildSize: .4,
      maxChildSize: .95,
      builder: (context, controller) => _LiveGuideBody(
        source: source,
        channelId: channelId,
        repository: repository,
        title: title,
        scrollController: controller,
      ),
    ),
  );
}

class _LiveGuideBody extends StatefulWidget {
  const _LiveGuideBody({
    required this.source,
    required this.channelId,
    required this.repository,
    required this.title,
    this.scrollController,
    this.television = false,
  });
  final String source;
  final String channelId;
  final AppRepository repository;
  final String title;
  final ScrollController? scrollController;
  final bool television;

  @override
  State<_LiveGuideBody> createState() => _LiveGuideBodyState();
}

class _GuideDay {
  const _GuideDay(this.day, this.label, this.programs);
  final DateTime day;
  final String label;
  final List<LiveProgram> programs;
}

class _LiveGuideBodyState extends State<_LiveGuideBody> {
  late final DateTime _today;
  late final ScrollController _scroll;
  late Future<void> _ready;
  final _focus = FocusNode(debugLabel: 'live-guide');
  List<_GuideDay> _guideDays = const [];
  int _day = 0;
  bool _revealed = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _today = DateTime(now.year, now.month, now.day);
    _scroll = widget.scrollController ?? ScrollController();
    _ready = _load();
  }

  @override
  void dispose() {
    if (widget.scrollController == null) _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    const fallback = Duration(days: 2);
    List<LiveProgram> items;
    try {
      final result = await widget.repository.livePrograms(
        widget.source,
        [widget.channelId],
        from: _today.subtract(fallback),
        to: _today.add(fallback + const Duration(days: 1)),
      );
      items = result[widget.channelId] ?? const [];
    } catch (_) {
      items = const [];
    }
    final byDay = <DateTime, List<LiveProgram>>{};
    for (final program in items) {
      final day = DateTime(
        program.start.year,
        program.start.month,
        program.start.day,
      );
      byDay.putIfAbsent(day, () => []).add(program);
    }
    final days = <_GuideDay>[
      for (final (offset, label) in [(0, tr('今天')), (1, tr('明天'))])
        _GuideDay(
          _today.add(Duration(days: offset)),
          label,
          byDay[_today.add(Duration(days: offset))] ?? const [],
        ),
    ];
    final extra =
        byDay.keys
            .where(
              (day) =>
                  day.isBefore(_today) ||
                  day.isAfter(_today.add(const Duration(days: 1))),
            )
            .toList()
          ..sort();
    for (final day in extra) {
      days.add(
        _GuideDay(day, tr('{0}月{1}日', [day.month, day.day]), byDay[day]!),
      );
    }
    final now = DateTime.now();
    var day = days.indexWhere(
      (item) => item.programs.any((program) => program.contains(now)),
    );
    if (day < 0) day = days.indexWhere((item) => item.programs.isNotEmpty);
    if (day < 0) day = 0;
    if (!mounted) return;
    setState(() {
      _guideDays = days;
      _day = day;
    });
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp) {
      unawaited(_scrollBy(-150));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      unawaited(_scrollBy(150));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _switchDay(_day - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _switchDay(_day + 1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _scrollBy(double delta) async {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final target = (_scroll.offset + delta).clamp(
      0.0,
      position.maxScrollExtent,
    );
    await _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
    );
  }

  void _switchDay(int day) {
    final last = _guideDays.length <= 1 ? 1 : _guideDays.length - 1;
    final next = day.clamp(0, last);
    if (next == _day) return;
    setState(() => _day = next);
    _revealed = false;
    if (!_scroll.hasClients) return;
    _scroll.jumpTo(0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(0);
    });
  }

  void _revealCurrent(List<LiveProgram> items, DateTime now) {
    if (_revealed || !widget.television) return;
    _revealed = true;
    final index = items.indexWhere((program) => program.contains(now));
    if (index <= 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      final target = (index * 72.0 - position.viewportDimension * .35).clamp(
        0.0,
        position.maxScrollExtent,
      );
      _scroll.jumpTo(target);
    });
  }

  static String _clock(DateTime time) =>
      '${time.hour.toString().padLeft(2, '0')}:'
      '${time.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final television = widget.television;
    final colors = Theme.of(context).colorScheme;
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(television, colors),
        _days(television),
        Expanded(
          child: FutureBuilder<void>(
            future: _ready,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              final items = _day < _guideDays.length
                  ? _guideDays[_day].programs
                  : const <LiveProgram>[];
              if (items.isEmpty) {
                return Center(
                  child: Text(
                    tr('节目单暂缺'),
                    style: TextStyle(
                      color: television ? tvTextMuted : colors.onSurfaceVariant,
                    ),
                  ),
                );
              }
              final now = DateTime.now();
              _revealCurrent(items, now);
              return ListView.builder(
                controller: _scroll,
                padding: EdgeInsets.fromLTRB(
                  television ? 20 : 16,
                  0,
                  television ? 20 : 16,
                  television ? 28 : 24,
                ),
                itemCount: items.length,
                itemBuilder: (context, index) =>
                    _row(items[index], now, colors, television),
              );
            },
          ),
        ),
        if (television)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: Text(
              tr('上下滚动 · 左右切换今天 / 明天 · 返回关闭'),
              style: tvText(12, 18, tvTextFaint),
            ),
          ),
      ],
    );
    if (!television) return body;
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: body,
    );
  }

  Widget _header(bool television, ColorScheme colors) => Padding(
    padding: EdgeInsets.fromLTRB(television ? 20 : 20, 8, 12, 0),
    child: Row(
      children: [
        Expanded(
          child: Text(
            widget.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: television
                ? tvText(22, 30, tvTextPrimary, FontWeight.w800)
                : const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
        ),
        if (!television && MediaQuery.sizeOf(context).width >= 720)
          IconButton(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.close_rounded),
          ),
      ],
    ),
  );

  Widget _days(bool television) {
    final labels = _guideDays.isEmpty
        ? [tr('今天'), tr('明天')]
        : [for (final day in _guideDays) day.label];
    if (!television) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: SegmentedButton<int>(
          segments: [
            for (final (index, label) in labels.indexed)
              ButtonSegment(value: index, label: Text(label)),
          ],
          selected: {_day.clamp(0, labels.length - 1)},
          showSelectedIcon: false,
          onSelectionChanged: (value) => _switchDay(value.first),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
      child: Row(
        children: [
          for (final (index, label) in labels.indexed)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Container(
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: index == _day
                      ? tvAccent.withValues(alpha: .22)
                      : Colors.white.withValues(alpha: .05),
                  borderRadius: BorderRadius.circular(17),
                  border: Border.all(
                    color: index == _day
                        ? tvAccent
                        : Colors.white.withValues(alpha: .12),
                  ),
                ),
                child: Text(
                  label,
                  style: tvText(
                    index == _day ? 15 : 14,
                    18,
                    index == _day ? tvTextPrimary : tvTextMuted,
                    index == _day ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          const Spacer(),
          Text(tr('左右键切换'), style: tvText(12, 16, tvTextFaint)),
        ],
      ),
    );
  }

  Widget _row(
    LiveProgram program,
    DateTime now,
    ColorScheme colors,
    bool television,
  ) {
    final live = program.contains(now);
    final background = television
        ? (live
              ? tvAccent.withValues(alpha: .16)
              : Colors.white.withValues(alpha: .04))
        : (live
              ? colors.primaryContainer.withValues(alpha: .55)
              : colors.surfaceContainerHighest.withValues(alpha: .35));
    final primary = television
        ? (live ? tvTextPrimary : tvTextSecondary)
        : null;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 52,
            child: Text(
              _clock(program.start),
              style: TextStyle(
                fontFeatures: const [FontFeature.tabularFigures()],
                fontWeight: live ? FontWeight.w700 : FontWeight.w500,
                color: television
                    ? (live ? tvAccent : tvTextFaint)
                    : (live ? colors.primary : colors.onSurfaceVariant),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  program.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: live ? FontWeight.w700 : FontWeight.w500,
                    color: primary,
                  ),
                ),
                if (live) ...[
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: program.progressAt(now),
                      minHeight: 3,
                      backgroundColor: television
                          ? Colors.white.withValues(alpha: .12)
                          : colors.primary.withValues(alpha: .2),
                      valueColor: television
                          ? const AlwaysStoppedAnimation(tvAccent)
                          : null,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (live)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(
                tr('正在播'),
                style: TextStyle(
                  color: television ? tvAccent : colors.primary,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
