part of 'detail_page.dart';

extension _DetailPageActions on _DetailPageState {
  Future<void> _refresh() async {
    final details = _details!;
    await details.load();
    if (!mounted || details.error == null || details.episodes.isEmpty) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(details.error!)));
  }

  double _startAt(int index, {required bool resume}) {
    final details = _details!;
    if (details.episodes[index].live) return 0.0;
    final watch = details.watch;
    return resume &&
            watch?.episode == details.episodes[index].number &&
            !watch!.finished
        ? watch.position
        : 0.0;
  }

  DramaDetail get _detail {
    final details = _details!;
    return DramaDetail(
      details.drama,
      details.episodes,
      warning: details.warning,
      seasons: details.seasons,
    );
  }

  PlaybackHandle _open(
    int index, {
    required double position,
    bool autoplay = true,
  }) => PlaybackHandle(
    repository: AppScope.of(context).repository,
    store: widget.store,
    detail: _detail,
    index: index,
    position: position,
    autoplay: autoplay,
    preopen: widget.store.playbackPreferences.preopens(
      television: AppScope.of(context).television,
    ),
    television: AppScope.of(context).television,
  );

  void _openReader(int index) {
    final details = _details!;
    final episodes = details.episodes;
    if (episodes.isEmpty) return;
    final repository = AppScope.of(context).repository;
    final route = MaterialPageRoute<void>(
      builder: (_) => details.drama.isComic
          ? ComicReaderPage(
              repository: repository,
              drama: details.drama,
              episodes: episodes,
              startIndex: index,
            )
          : NovelReaderPage(
              repository: repository,
              drama: details.drama,
              episodes: episodes,
              startIndex: index,
            ),
    );
    Navigator.of(context).push(route);
  }

  void _detailsChanged() {
    final seasons = _details!.seasons;
    _handle?.session.syncSeasons(seasons);
    _watched?.session.syncSeasons(seasons);
    _preopen();
    unawaited(_autoplay());
  }

  Future<void> _autoplay() async {
    final details = _details!;
    if (details.drama.isReading) return;
    if (!_autoplayPending || !mounted || details.loading) return;
    _autoplayPending = false;
    if (_ready && details.allowed) {
      if (_direct) await _awaitVideoSize();
      if (!mounted) return;
      final watched = await _play(details.resumeIndex, resume: true);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (_direct && watched) {
        Navigator.pop(context);
        return;
      }
    }
    if (_curtain) {
      _setState(() => _curtain = false);
    } else if (AppScope.of(context).television &&
        details.currentIndex == null) {
      _televisionDetail.currentState?.focusPlay();
    }
  }

  Future<void> _awaitVideoSize() async {
    final session = _handle?.session;
    if (session == null) return;
    final known = Completer<void>();
    void check() {
      if ((session.aspectKnown || session.audio || session.error != null) &&
          !known.isCompleted) {
        known.complete();
      }
    }

    session.addListener(check);
    check();
    try {
      await known.future.timeout(const Duration(seconds: 3), onTimeout: () {});
    } finally {
      session.removeListener(check);
    }
  }

  void _liftCurtainAfter(Animation<double> entering) {
    void lift(AnimationStatus status) {
      if (status != AnimationStatus.completed) return;
      entering.removeStatusListener(lift);
      if (!mounted || !_curtain) return;
      _entered = true;
      _setState(() => _curtain = false);
    }

    entering.addStatusListener(lift);
    lift(entering.status);
  }

  void _preopen() {
    final details = _details!;
    if (_handle != null ||
        _watching ||
        !mounted ||
        !_ready ||
        details.drama.isReading ||
        !details.allowed ||
        (AppScope.of(context).backgroundPlayback?.matchesDrama(
              details.drama.id,
              episodeCount: details.episodes.length,
            ) ??
            false)) {
      return;
    }
    final routeAnimation = ModalRoute.of(context)?.animation;
    if (!_autoplayPending &&
        routeAnimation != null &&
        !routeAnimation.isCompleted) {
      if (_preopenScheduled) return;
      _preopenScheduled = true;
      void onStatus(AnimationStatus status) {
        if (status != AnimationStatus.completed) return;
        routeAnimation.removeStatusListener(onStatus);
        _preopenScheduled = false;
        if (mounted) _preopen();
      }

      routeAnimation.addStatusListener(onStatus);
      return;
    }
    final index = details.resumeIndex;
    _handle = _open(
      index,
      position: _startAt(index, resume: true),
      autoplay: false,
    );
  }

  Future<bool> _play(int index, {bool resume = false}) async {
    final details = _details!;
    if (details.drama.isReading) {
      _openReader(index);
      return true;
    }
    final episode = details.episodes[index];
    if (episode.vip &&
        SourceSite.byId(details.drama.source).vipPrompt &&
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: Text(tr('这是一集 VIP 内容')),
                content: Text(tr('站源可能只提供试看或限制播放。')),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: Text(tr('取消')),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(tr('尝试播放')),
                  ),
                ],
              ),
            ) !=
            true) {
      return false;
    }
    if (!mounted || !details.allowed) return false;
    final position = _startAt(index, resume: resume);
    final background = AppScope.of(context).backgroundPlayback;
    final docked = background?.takeMatching(
      details.drama.id,
      episodeCount: details.episodes.length,
      index: index,
      episodeNumber: episode.number,
    );
    final PlaybackHandle handle;
    if (docked != null) {
      _handle?.dispose();
      _handle = null;
      handle = docked;
      handle.session.syncSeasons(details.seasons);
      if (index != handle.session.index || !resume) {
        handle.session.start(index, position: position);
      } else if (handle.session.paused) {
        handle.session.setPlaying(true);
      }
    } else {
      background?.stop();
      handle = _handle ?? _open(index, position: position);
      _handle = null;
      handle.session.syncSeasons(details.seasons);
      handle.session.start(index, position: position);
    }
    _watching = true;
    _watched = handle;
    final PageRoute<void> route = AppScope.of(context).television
        ? instantRoute<void>(
            (_) => PlaybackPage(store: widget.store, handle: handle),
          )
        : MaterialPageRoute<void>(
            builder: (_) => PlaybackPage(store: widget.store, handle: handle),
          );
    final closed = Navigator.of(context, rootNavigator: true).push(route);
    if (_curtain && !_direct) _liftCurtainAfter(route.animation!);
    await closed;
    _watching = false;
    _watched = null;
    if (!mounted || _curtain || ModalRoute.of(context)?.isCurrent != true) {
      return true;
    }
    final session = handle.session;
    final played = session.detail.drama.id;
    final playedEpisode =
        session.index >= 0 && session.index < session.detail.episodes.length
        ? session.detail.episodes[session.index].number
        : null;
    if (played != details.drama.id) {
      final season = details.seasons
          .where((season) => season.drama.id == played)
          .firstOrNull;
      if (season != null) {
        await details.selectSeason(season);
      } else {
        // 播放页里手动换过站源：详情页跟着换成新源的同一部剧。
        await _adopt(handle.session.detail.drama);
      }
      if (!mounted) return true;
    }
    // 换源后 _details 已经换成新源的条目，聚焦要用新的那份。
    if (AppScope.of(context).television) {
      _focusWatched(_details!, playedEpisode);
    }
    return true;
  }

  /// 播放时换过站源，把详情页也换成新源的同名条目。
  Future<void> _adopt(Drama drama) async {
    final previous = _details;
    if (previous == null || previous.drama.id == drama.id) return;
    _rememberAlternative(previous.drama);
    _handle?.dispose();
    _handle = null;
    previous.removeListener(_detailsChanged);
    previous.dispose();
    final details = _details = DramaDetails(
      AppScope.of(context).repository,
      widget.store,
      drama,
    )..addListener(_detailsChanged);
    _currentEpisode = GlobalKey();
    _setState(() {});
    await details.load();
  }

  void _rememberAlternative(Drama drama) {
    if (drama.source.isEmpty) return;
    if (_alternatives.any((item) => item.drama.id == drama.id)) return;
    _alternatives.add(
      SourceAlternative(SourceSite.byId(drama.source), drama, 0),
    );
  }

  /// 详情页换源：优先用聚合搜索已经知道的候选，否则现场问一遍其它站源。
  Future<void> _switchSource() async {
    final details = _details;
    if (details == null) return;
    final drama = details.drama;
    final repository = AppScope.of(context).repository;
    bool unavailable(String source) =>
        moduleHealthUnavailable(widget.store.moduleHealth[source]);
    final picked = await showSourcePickerSheet(
      context,
      drama: drama,
      unavailable: unavailable,
      load: (onUpdate) async {
        final known = [
          for (final item in _alternatives)
            if (item.drama.id != drama.id) item,
        ];
        if (known.isNotEmpty) return known;
        return SourceSwitcher(
          repository: repository,
          sites: widget.store.sources,
          unavailable: unavailable,
          onUpdate: onUpdate,
        ).find(drama);
      },
    );
    if (picked == null || !mounted) return;
    await _adopt(picked);
  }

  void _focusWatched(DramaDetails details, int? episode) {
    final index = episode == null
        ? details.currentIndex
        : details.episodes.indexWhere((item) => item.number == episode);
    if (index == null || index < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _televisionDetail.currentState?.focusEpisode(index);
    });
  }

  void _download() => openPage<void>(
    context,
    (_) => DownloadPickerPage(store: widget.store, detail: _detail),
  );

  void _manageOtherFollows(Drama drama) => showDialog<void>(
    context: context,
    builder: (_) => _OtherFollowsDialog(store: widget.store, drama: drama),
  );

  void _locate(int index) {
    final group = index ~/ _details!.groupSize;
    _details!.selectGroup(group);
    final pager = _groupPager;
    if (pager != null && pager.hasClients) {
      _groupTarget = null;
      pager.jumpToPage(group);
    }
    _revealGroupChip(group);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _currentEpisode.currentContext;
      if (target == null || !target.mounted) return;
      final box = target.findRenderObject();
      final position = Scrollable.maybeOf(
        target,
        axis: Axis.vertical,
      )?.position;
      if (box == null || position == null) return;
      unawaited(
        position.ensureVisible(
          box,
          alignment: 0.3,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        ),
      );
    });
  }
}
