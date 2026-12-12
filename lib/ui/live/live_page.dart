import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../app_scope.dart';
import '../widgets/cover_image.dart';
import 'live_channel_tile.dart';
import 'live_playback.dart';

/// 独立直播页：分区 + 频道网格（手机 / 平板 / 桌面）或行列表（电视）。
///
/// 从发现页的入口条进入，不占导航 tab。
class LivePage extends StatefulWidget {
  const LivePage({super.key, required this.store, this.initialSource});
  final LocalStore store;

  /// 入口带过来的站源 id；为空时按「当前站源（若支持直播）→ 第一个直播源」挑。
  final String? initialSource;

  @override
  State<LivePage> createState() => _LivePageState();
}

class _LivePageState extends State<LivePage> {
  List<SourceSite> _sources = const [];
  String _source = '';
  List<LiveCategory> _categories = const [];
  String _category = '';
  List<LiveChannel> _channels = const [];
  Map<String, LiveWindow> _windows = const {};
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _sources = SourceSite.values
        .where((site) => site.live && widget.store.allowsSource(site.id))
        .toList(growable: false);
    final preferred = widget.initialSource;
    if (preferred != null && _sources.any((site) => site.id == preferred)) {
      _source = preferred;
    } else {
      _source = _sources.any((site) => site.id == widget.store.source)
          ? widget.store.source
          : (_sources.isEmpty ? '' : _sources.first.id);
    }
    unawaited(_load());
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    final repository = AppScope.of(context).repository;
    try {
      final categories = await repository.liveCategories(_source);
      if (!mounted) return;
      final category = categories.any((item) => item.id == _category)
          ? _category
          : (categories.isEmpty ? '' : categories.first.id);
      final channels = await repository.liveChannels(
        _source,
        category: category,
      );
      if (!mounted) return;
      setState(() {
        _categories = categories;
        _category = category;
        _channels = channels;
        _windows = const {};
        _loading = false;
      });
      unawaited(_loadWindows(channels));
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  Future<void> _loadWindows(List<LiveChannel> channels) async {
    final ids = [
      for (final channel in channels)
        if (channel.epg) channel.id,
    ];
    if (ids.isEmpty) return;
    final repository = AppScope.of(context).repository;
    try {
      final windows = await repository.liveNow(_source, ids);
      if (!mounted) return;
      setState(() => _windows = windows);
    } catch (_) {
      // 没有节目单不影响看台。
    }
  }

  Future<void> _select(String source) async {
    if (source == _source) return;
    setState(() {
      _source = source;
      _category = '';
      _channels = const [];
      _windows = const {};
    });
    await _load();
  }

  Future<void> _selectCategory(String category) async {
    if (category == _category) return;
    setState(() {
      _category = category;
      _loading = true;
      _channels = const [];
      _windows = const {};
    });
    final repository = AppScope.of(context).repository;
    try {
      final channels = await repository.liveChannels(
        _source,
        category: category,
      );
      if (!mounted || _category != category) return;
      setState(() {
        _channels = channels;
        _loading = false;
      });
      unawaited(_loadWindows(channels));
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  Future<void> _play(LiveChannel channel) async {
    unawaited(
      widget.store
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
      store: widget.store,
      channel: channel,
      order: _channels,
    );
  }

  LiveMark _markOf(LiveChannel channel) => LiveMark(
    source: channel.source,
    id: channel.id,
    name: channel.name,
    logo: channel.logo,
  );

  Future<void> _toggleFavorite(LiveChannel channel) async {
    try {
      await widget.store.toggleLiveFavorite(_markOf(channel));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('')));
    }
  }

  Future<void> _guide(LiveChannel channel) async {
    final windows = _windows[channel.id];
    final now = DateTime.now();
    await showDialog<void>(
      context: context,
      builder: (_) => _QuickGuide(channel: channel, window: windows, now: now),
    );
  }

  @override
  Widget build(BuildContext context) {
    final form = AppScope.formFactorOf(context);
    final television = form == FormFactor.television;
    final inset = switch (form) {
      FormFactor.phone => 16.0,
      FormFactor.pad || FormFactor.window => 24.0,
      FormFactor.television => televisionInset,
    };
    if (_sources.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: Text(tr('直播'))),
        body: Center(child: Text(tr('没有支持直播的站源'))),
      );
    }
    return Scaffold(
      appBar: television
          ? null
          : AppBar(
              title: Text(tr('直播')),
              actions: [
                if (_sources.length > 1)
                  PopupMenuButton<String>(
                    tooltip: tr('切换站源'),
                    icon: const Icon(Icons.live_tv_rounded),
                    onSelected: (value) => unawaited(_select(value)),
                    itemBuilder: (_) => [
                      for (final site in _sources)
                        PopupMenuItem(value: site.id, child: Text(site.name)),
                    ],
                  ),
                IconButton(
                  tooltip: tr('刷新'),
                  onPressed: _loading ? null : () => unawaited(_load()),
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
      body: SafeArea(
        top: television,
        child: Column(
          children: [
            if (television)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  televisionInset,
                  12,
                  televisionInset,
                  4,
                ),
                child: Row(
                  children: [
                    Text(
                      tr('直播'),
                      style: const TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Spacer(),
                    if (_sources.length > 1)
                      DropdownButton<String>(
                        value: _source,
                        onChanged: (value) {
                          if (value != null) unawaited(_select(value));
                        },
                        items: [
                          for (final site in _sources)
                            DropdownMenuItem(
                              value: site.id,
                              child: Text(site.name),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            if (_categories.length > 1)
              SizedBox(
                height: 44,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.symmetric(horizontal: inset),
                  itemCount: _categories.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final category = _categories[index];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: ChoiceChip(
                        label: Text(category.name),
                        selected: category.id == _category,
                        showCheckmark: false,
                        onSelected: (_) =>
                            unawaited(_selectCategory(category.id)),
                      ),
                    );
                  },
                ),
              ),
            Expanded(child: _body(form, inset, television)),
          ],
        ),
      ),
    );
  }

  Widget _body(FormFactor form, double inset, bool television) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_failed) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(tr('直播频道加载失败')),
            const SizedBox(height: 12),
            FilledButton(onPressed: _load, child: Text(tr('重试'))),
          ],
        ),
      );
    }
    if (_channels.isEmpty) {
      return Center(child: Text(tr('这个分区还没有频道')));
    }
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final marks = _markRows();
        if (television) return _tvList(inset, marks);
        final columns = switch (form) {
          FormFactor.phone => 3,
          FormFactor.pad => 4,
          _ => 6,
        };
        return CustomScrollView(
          slivers: [
            ...marks,
            SliverPadding(
              padding: EdgeInsets.fromLTRB(inset, 8, inset, 24),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 16,
                  childAspectRatio: .62,
                ),
                itemCount: _channels.length,
                itemBuilder: (context, index) =>
                    _tile(_channels[index], autofocus: index == 0),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _tvList(double inset, List<Widget> marks) {
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) => CustomScrollView(
        slivers: [
          ...marks,
          SliverPadding(
            padding: EdgeInsets.fromLTRB(inset, 8, inset, 24),
            sliver: SliverList.builder(
              itemCount: _channels.length,
              itemBuilder: (context, index) =>
                  _tile(_channels[index], row: true, autofocus: index == 0),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tile(
    LiveChannel channel, {
    bool row = false,
    bool autofocus = false,
  }) => LiveChannelTile(
    row: row,
    channel: channel,
    window: _windows[channel.id],
    autofocus: autofocus,
    favorite: widget.store.isLiveFavorite(channel.source, channel.id),
    onPlay: () => unawaited(_play(channel)),
    onGuide: () => unawaited(_guide(channel)),
    onFavorite: () => unawaited(_toggleFavorite(channel)),
  );

  /// 我的频道 + 最近观看两行；都没有时返回空。
  List<Widget> _markRows() {
    final favorites = widget.store.liveFavorites;
    final recent = widget.store.liveRecent;
    final rows = <Widget>[];
    if (favorites.isNotEmpty) {
      rows.add(_markRow(tr('我的频道'), favorites));
    }
    if (recent.isNotEmpty) {
      rows.add(_markRow(tr('最近观看'), recent));
    }
    return rows;
  }

  Widget _markRow(String title, List<LiveMark> marks) => SliverToBoxAdapter(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: Text(
            title,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
        ),
        SizedBox(
          height: 92,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: marks.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final mark = marks[index];
              final channel = mark.toChannel();
              return SizedBox(
                width: 132,
                child: _markTile(channel),
              );
            },
          ),
        ),
      ],
    ),
  );

  Widget _markTile(LiveChannel channel) => InkWell(
    borderRadius: BorderRadius.circular(10),
    onTap: () => unawaited(_play(channel)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: DramaCover(drama: channel.drama, radius: 10, details: false),
        ),
        const SizedBox(height: 4),
        Text(
          channel.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12),
        ),
      ],
    ),
  );
}

/// 列表上的轻量节目单：当前 + 接下来。完整节目单在播放页里（点「节目单」）。
class _QuickGuide extends StatelessWidget {
  const _QuickGuide({
    required this.channel,
    required this.window,
    required this.now,
  });
  final LiveChannel channel;
  final LiveWindow? window;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final current = window?.now;
    final next = window?.next;
    return AlertDialog(
      title: Text(channel.name),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (current != null) ...[
            Text(
              tr('正在播'),
              style: TextStyle(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w700,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 4),
            Text(current.title),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: current.progressAt(now),
                minHeight: 3,
              ),
            ),
          ],
          if (next != null) ...[
            const SizedBox(height: 14),
            Text(tr('接下来'), style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 4),
            Text(next.title),
          ],
          if (current == null && next == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(tr('节目单暂缺')),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).maybePop(),
          child: Text(tr('关闭')),
        ),
      ],
    );
  }
}
