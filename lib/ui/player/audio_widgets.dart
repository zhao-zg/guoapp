part of 'audio_player_page.dart';

extension _AudioWidgets on _AudioPlayerPageState {
  Widget _narrow() {
    final padding = MediaQuery.paddingOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              _artwork(fade: true),
              Positioned(
                left: padding.left,
                right: padding.right,
                top: padding.top,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [_header(wide: false), ?_saveWarning()],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            24 + padding.left,
            8,
            24 + padding.right,
            12 + padding.bottom,
          ),
          child: _panel(wide: false),
        ),
      ],
    );
  }

  Widget _compactWide(BoxConstraints box) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _header(wide: true),
      ?_saveWarning(),
      Expanded(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(32, 8, 32, 24),
          child: Row(
            spacing: 40,
            children: [
              Expanded(
                child: _artwork(
                  fade: false,
                  maxHeight: math.min(340, box.maxHeight * .62),
                ),
              ),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: SingleChildScrollView(child: _panel(wide: true)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _desktopWide(BoxConstraints box) {
    final panelWidth = (box.maxWidth * .33).clamp(320.0, 420.0);
    final stage = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: LayoutBuilder(
          builder: (context, stageBox) {
            final artHeight = math.min(
              320.0,
              math.max(150.0, stageBox.maxHeight - 290),
            );
            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _artwork(fade: false, maxHeight: artHeight),
                  const SizedBox(height: 24),
                  _panel(
                    wide: true,
                    hasSidebar: true,
                    sidebarOpen: _showPlaylist,
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(wide: true),
        ?_saveWarning(),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 24, 24),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: stage),
                if (_showPlaylist) ...[
                  const SizedBox(width: 16),
                  SizedBox(width: panelWidth, child: _playlistCard()),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _playlistCard() {
    final session = _session;
    final episodes = session.detail.episodes;
    final seasons = session.detail.seasons;
    final currentSeason = seasons
        .where((season) => season.drama.id == session.detail.drama.id)
        .firstOrNull;
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: ColoredBox(
        color: Colors.black.withValues(alpha: .36),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withValues(alpha: .1)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 12, 4),
                child: Row(
                  spacing: 8,
                  children: [
                    Text(
                      tr('选集'),
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        '${session.index + 1} / ${episodes.length}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: .62),
                          fontSize: 13,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    if (seasons.isNotEmpty)
                      Builder(
                        builder: (anchor) => TextButton.icon(
                          onPressed: () => unawaited(_openSeasonsMenu(anchor)),
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white.withValues(alpha: .9),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            minimumSize: const Size(0, 34),
                          ),
                          icon: const Icon(Icons.layers_rounded, size: 16),
                          label: Text(currentSeason?.label ?? tr('分季')),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: EpisodeGrid(
                    episodes: episodes,
                    current: session.index,
                    selecting: false,
                    selected: const {},
                    touch: _touch,
                    inset: 12,
                    onSelectionChanged: () {},
                    onPick: (index) {
                      if (index != session.index) {
                        unawaited(session.play(index));
                      }
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header({required bool wide}) {
    final home = PlayerHomeButton.available(context);
    final drama = _session.detail.drama;
    final source = SourceSite.byId(drama.source).name;
    if (wide) {
      return SizedBox(
        height: 56,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            spacing: 8,
            children: [
              IconButton(
                onPressed: () => unawaited(Navigator.maybePop(context)),
                icon: const Icon(Icons.arrow_back_rounded),
                color: Colors.white,
                tooltip: tr('返回'),
              ),
              if (home) const PlayerHomeButton(),
              Expanded(
                child: Row(
                  spacing: 8,
                  children: [
                    Flexible(
                      child: Text(
                        drama.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (source.isNotEmpty)
                      Text(
                        '· $source',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: .65),
                          fontSize: 13,
                        ),
                      ),
                  ],
                ),
              ),
              if (widget.onMiniWindow case final mini?)
                IconButton(
                  onPressed: mini,
                  icon: const Icon(Icons.picture_in_picture_alt_rounded),
                  color: Colors.white.withValues(alpha: .85),
                  tooltip: tr('小窗播放'),
                ),
            ],
          ),
        ),
      );
    }
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          const SizedBox(width: 4),
          IconButton(
            onPressed: () => unawaited(Navigator.maybePop(context)),
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32),
            color: Colors.white,
            tooltip: tr('返回'),
          ),
          if (home) const PlayerHomeButton(),
          Expanded(
            child: Text(
              source,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: .85),
                fontSize: 16,
              ),
            ),
          ),
          SizedBox(width: home ? 100 : 52),
        ],
      ),
    );
  }

  Widget? _saveWarning() {
    final warning = _session.saveWarning;
    if (warning == null) return null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Material(
        color: const Color(0xE6322424),
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
          child: Row(
            children: [
              Expanded(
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
    );
  }

  Widget _artwork({required bool fade, double? maxHeight}) {
    return PlayerPointerRegion(
      controller: _inputs,
      child: _artworkBody(fade: fade, maxHeight: maxHeight),
    );
  }

  Widget _artworkBody({required bool fade, double? maxHeight}) {
    if (_session.error case final error?) {
      return PlaybackFailure(session: _session, error: error);
    }
    final drama = _session.detail.drama;
    if (fade) {
      return ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (bounds) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.transparent,
            Colors.white,
            Colors.white,
            Colors.transparent,
          ],
          stops: [0, .22, .72, 1],
        ).createShader(bounds),
        child: DramaCover(drama: drama, radius: 0, details: false),
      );
    }
    final cover = AspectRatio(
      aspectRatio: DramaCover.posterAspect,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          boxShadow: const [
            BoxShadow(
              color: Color(0x73000000),
              blurRadius: 32,
              offset: Offset(0, 12),
            ),
          ],
        ),
        child: DramaCover(drama: drama, radius: 18, details: false),
      ),
    );
    return Center(
      child: maxHeight != null
          ? ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: maxHeight,
                maxWidth: maxHeight * DramaCover.posterAspect,
              ),
              child: cover,
            )
          : cover,
    );
  }
}
