import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_language.dart';
import '../../features/storage/local_store.dart';
import '../../core/models.dart';
import '../app_scope.dart';
import '../player/live_guide.dart';
import 'live_catalog.dart';
import 'live_channel_logo.dart';
import 'live_channel_tile.dart';
import 'live_playback.dart';
import 'television_live_page.dart';

/// 独立直播页：分区 + 频道网格（手机 / 平板 / 桌面）或电视专用布局。
///
/// 从一级页面顶栏的「电视直播」按钮进入，不占导航 tab，也不切换当前站源。
class LivePage extends StatefulWidget {
  const LivePage({super.key, required this.store});
  final LocalStore store;

  @override
  State<LivePage> createState() => _LivePageState();
}

class _LivePageState extends State<LivePage> {
  LiveCatalog? _catalog;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_catalog != null) return;
    final catalog = LiveCatalog(
      store: widget.store,
      repository: AppScope.of(context).repository,
      preferPinned: AppScope.of(context).television,
    );
    _catalog = catalog;
    unawaited(catalog.start());
  }

  @override
  void dispose() {
    _catalog?.dispose();
    super.dispose();
  }

  Future<void> _play(LiveChannel channel, List<LiveChannel> order) async {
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
      order: order,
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
    }
  }

  Future<void> _guide(LiveChannel channel) async {
    await showLiveGuide(
      context,
      repository: AppScope.of(context).repository,
      source: channel.source,
      channelId: channel.id,
      title: channel.name,
    );
  }

  Future<void> _selectSource(LiveCatalog catalog, String source) async {
    await catalog.selectSource(source);
  }

  @override
  Widget build(BuildContext context) {
    final catalog = _catalog;
    if (catalog == null) return const SizedBox.shrink();
    final form = AppScope.formFactorOf(context);
    if (form == FormFactor.television) {
      return TelevisionLivePage(catalog: catalog, store: widget.store);
    }
    return AnimatedBuilder(
      animation: Listenable.merge([catalog, widget.store]),
      builder: (context, _) => _build(context, form, catalog),
    );
  }

  Widget _build(BuildContext context, FormFactor form, LiveCatalog catalog) {
    final inset = switch (form) {
      FormFactor.phone => 16.0,
      FormFactor.pad || FormFactor.window => 24.0,
      FormFactor.television => televisionInset,
    };
    if (catalog.sources.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: Text(tr('电视直播'))),
        body: Center(child: Text(tr('没有支持直播的站源'))),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('电视直播')),
        actions: [
          if (catalog.sources.length > 1)
            PopupMenuButton<String>(
              tooltip: tr('切换站源'),
              icon: const Icon(Icons.live_tv_rounded),
              onSelected: (value) => unawaited(_selectSource(catalog, value)),
              itemBuilder: (_) => [
                for (final site in catalog.sources)
                  PopupMenuItem(value: site.id, child: Text(site.name)),
              ],
            ),
          IconButton(
            tooltip: tr('刷新'),
            onPressed: catalog.loading
                ? null
                : () => unawaited(catalog.refresh()),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (catalog.categories.length > 1)
              SizedBox(
                height: 44,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.symmetric(horizontal: inset),
                  itemCount: catalog.categories.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final category = catalog.categories[index];
                    final selected =
                        catalog.section?.kind == LiveSectionKind.category &&
                        catalog.section?.id == category.id;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: ChoiceChip(
                        label: Text(category.name),
                        selected: selected,
                        showCheckmark: false,
                        onSelected: (_) => unawaited(
                          catalog.selectSection(
                            LiveSection(
                              kind: LiveSectionKind.category,
                              id: category.id,
                              name: category.name,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            Expanded(child: _body(form, inset, catalog)),
          ],
        ),
      ),
    );
  }

  Widget _body(FormFactor form, double inset, LiveCatalog catalog) {
    if (catalog.failed) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(tr('电视直播加载失败')),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => unawaited(catalog.refresh()),
              child: Text(tr('重试')),
            ),
          ],
        ),
      );
    }
    if (catalog.loading && catalog.channels.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (catalog.channels.isEmpty) {
      return Center(child: Text(tr('这个分区还没有频道')));
    }
    final marks = _markRows(catalog);
    final columns = switch (form) {
      FormFactor.phone => 3,
      FormFactor.pad => 4,
      _ => 6,
    };
    // 台标是 4:3，下面还有台名、正在播和进度条；用固定高度，
    // 免得不同屏宽下 grid 的比例把底部文字挤出去。
    final gridWidth =
        MediaQuery.sizeOf(context).width - inset * 2 - 12.0 * (columns - 1);
    final itemWidth = gridWidth / columns;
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
              mainAxisExtent: itemWidth * .75 + 64,
            ),
            itemCount: catalog.channels.length,
            itemBuilder: (context, index) =>
                _tile(catalog.channels[index], catalog, autofocus: index == 0),
          ),
        ),
      ],
    );
  }

  Widget _tile(
    LiveChannel channel,
    LiveCatalog catalog, {
    bool autofocus = false,
  }) => LiveChannelTile(
    channel: channel,
    window: catalog.windowOf(channel.id),
    autofocus: autofocus,
    favorite: widget.store.isLiveFavorite(channel.source, channel.id),
    onPlay: () => unawaited(_play(channel, catalog.channels)),
    onGuide: () => unawaited(_guide(channel)),
    onFavorite: () => unawaited(_toggleFavorite(channel)),
  );

  /// 我的频道 + 最近观看两行；都没有时返回空。
  List<Widget> _markRows(LiveCatalog catalog) {
    final favorites = widget.store.liveFavorites;
    final recent = widget.store.liveRecent;
    final rows = <Widget>[];
    if (favorites.isNotEmpty) {
      rows.add(_markRow(tr('我的频道'), favorites, catalog));
    }
    if (recent.isNotEmpty) {
      rows.add(_markRow(tr('最近观看'), recent, catalog));
    }
    return rows;
  }

  Widget _markRow(
    String title,
    List<LiveMark> marks,
    LiveCatalog catalog,
  ) => SliverToBoxAdapter(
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
              final channel = marks[index].toChannel();
              return SizedBox(width: 132, child: _markTile(channel, catalog));
            },
          ),
        ),
      ],
    ),
  );

  Widget _markTile(LiveChannel channel, LiveCatalog catalog) => InkWell(
    borderRadius: BorderRadius.circular(10),
    onTap: () => unawaited(_play(channel, catalog.channels)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: LiveChannelLogo(
            channel: channel,
            radius: 10,
            inset: 8,
            decodeWidth: 260,
          ),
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
