import 'dart:convert';

import 'app_language.dart';
import 'reading_models.dart';

const hongguoSourceId = 'hongguo';

final _sourceIdPattern = RegExp(r'^[a-z0-9_-]{1,64}$');

bool validSourceId(String id) => _sourceIdPattern.hasMatch(id);

const _contentKinds = {'video', 'comic', 'novel', 'mixed'};
const _readingKinds = {'comic', 'novel', 'mixed'};

String _normalizeContentKind(String value) {
  final normalized = value.trim().toLowerCase();
  return _contentKinds.contains(normalized) ? normalized : '';
}

class SourceSetting {
  const SourceSetting({
    required this.id,
    this.label = '',
    this.type = 'text',
    this.defaultValue,
    this.placeholder = '',
    this.description = '',
  });
  factory SourceSetting.fromJson(Map<String, dynamic> json) => SourceSetting(
    id: '${json['id'] ?? ''}'.trim(),
    label: '${json['label'] ?? ''}'.trim(),
    type: '${json['type'] ?? ''}'.trim().toLowerCase(),
    defaultValue: json['default'],
    placeholder: '${json['placeholder'] ?? ''}'.trim(),
    description: '${json['description'] ?? ''}'.trim(),
  );
  final String id;
  final String label;
  final String type;
  final Object? defaultValue;
  final String placeholder;
  final String description;

  String get title => label.isEmpty ? id : label;
  bool get toggle => type == 'toggle' || type == 'bool' || type == 'switch';
  bool get secret => type == 'password';
  bool get number => type == 'number';
  bool get multiline => type == 'multiline';
}

class SourceSite {
  const SourceSite(
    this.id,
    this.name,
    this.description, {
    this.category = '',
    this.group = '',
    this.groupLabel = '',
    this.entryLabel = '',
    this.available = true,
    this.kind = '',
    this.pagedSearch = false,
    this.searchCategories = const [],
    this.searchSuggestions = false,
    this.recommends = false,
    this.danmaku = false,
    this.devices = false,
    this.account = false,
    this.metadata = false,
    this.seasons = false,
    this.live = false,
    this.comic = false,
    this.novel = false,
    this.libraryKinds = const [],
    this.loginUrl = '',
    this.loginSaveMode = '',
    this.browserFetch = false,
    this.settings = const {},
    this.settingSchema = const [],
    this.loginFields = const [],
    this.adult = false,
    this.bundled = false,
    this.vipPrompt = true,
  });
  factory SourceSite.fromJson(Map<String, dynamic> json) => SourceSite(
    json['id'] as String? ?? '',
    json['name'] as String? ?? '',
    json['description'] as String? ?? '',
    category: json['category'] as String? ?? '',
    group: json['group'] as String? ?? '',
    groupLabel: json['groupName'] as String? ?? '',
    entryLabel: json['entryName'] as String? ?? '',
    available: json['available'] == true,
    kind: json['kind'] as String? ?? '',
    pagedSearch: json['search'] == true,
    searchCategories: List.unmodifiable(
      [
        for (final raw in json['searchCategories'] as List? ?? const [])
          if (raw is Map) CatalogCategory.fromJson(_jsonMap(raw)),
      ].where((item) => item.id.isNotEmpty && item.name.isNotEmpty),
    ),
    searchSuggestions: json['suggestions'] == true,
    recommends: json['recommendations'] == true,
    danmaku: json['danmaku'] == true,
    devices: json['devices'] == true,
    account: json['account'] == true,
    metadata: json['metadata'] == true,
    seasons: json['seasons'] == true,
    live: json['live'] == true,
    comic: json['comic'] == true,
    novel: json['novel'] == true,
    libraryKinds: List.unmodifiable(
      [
        for (final raw in json['libraryKinds'] as List? ?? const [])
          if (raw is Map) LibraryKind.fromJson(_jsonMap(raw)),
      ].where((kind) => kind.id.isNotEmpty),
    ),
    loginUrl: json['loginUrl'] as String? ?? '',
    loginSaveMode: json['loginSaveMode'] as String? ?? '',
    browserFetch: json['browserFetch'] == true,
    settings: Map.unmodifiable(<String, Object?>{
      for (final entry in (json['settings'] as Map? ?? const {}).entries)
        '${entry.key}': entry.value,
    }),
    settingSchema: List.unmodifiable(
      [
        for (final raw in json['settingSchema'] as List? ?? const [])
          if (raw is Map) SourceSetting.fromJson(_jsonMap(raw)),
      ].where((setting) => setting.id.isNotEmpty),
    ),
    loginFields: List.unmodifiable([
      for (final raw in json['loginFields'] as List? ?? const [])
        if (raw is Map) Map<String, dynamic>.unmodifiable(_jsonMap(raw)),
    ]),
    adult: json['adult'] == true,
    bundled: json['bundled'] == true,
    vipPrompt: json['vipPrompt'] != false,
  );
  final String id;
  final String name;
  final String description;
  final String category;
  final String group;
  final String groupLabel;
  final String entryLabel;
  final bool available;
  final String kind;
  final bool pagedSearch;
  final List<CatalogCategory> searchCategories;
  final bool searchSuggestions;
  final bool recommends;
  final bool danmaku;
  final bool devices;
  final bool account;
  final bool metadata;
  final bool seasons;
  final bool live;
  final bool comic;
  final bool novel;
  final List<LibraryKind> libraryKinds;
  bool get isReading =>
      comic || novel || _readingKinds.contains(kind.trim().toLowerCase());
  final String loginUrl;
  final String loginSaveMode;
  final bool browserFetch;
  final Map<String, Object?> settings;
  final List<SourceSetting> settingSchema;
  final List<Map<String, dynamic>> loginFields;
  bool get needsLogin => loginUrl.isNotEmpty;
  final bool adult;
  final bool bundled;
  final bool vipPrompt;
  bool get onlineSearch => pagedSearch;
  String get defaultKind {
    final explicit = _normalizeContentKind(kind);
    if (explicit.isNotEmpty) return explicit;
    if (comic && novel) return 'mixed';
    if (novel) return 'novel';
    if (comic) return 'comic';
    return 'video';
  }

  String get groupId => group.isEmpty ? id : group;
  String get groupName => groupLabel.isEmpty ? name : groupLabel;
  String get entryName => entryLabel.isEmpty ? name : entryLabel;

  static List<SourceSite> _installed = const [];
  static List<String> _order = const [];
  static List<SourceSite> _all = const [];
  static List<SourceSite> _visible = const [];
  static List<SourceSite> _available = const [];
  static Map<String, SourceSite> _byId = const {};
  static Set<String> _availableIds = const {};
  static bool _showAdult = false;

  static void install(Iterable<SourceSite> sites) {
    _installed = List.unmodifiable(sites.where((site) => site.id.isNotEmpty));
    _arrange();
  }

  static void arrange(Iterable<String> order) {
    _order = List.unmodifiable(order);
    _arrange();
  }

  static void setShowAdult(bool value) {
    if (_showAdult == value) return;
    _showAdult = value;
    _arrange();
  }

  static void _arrange() {
    final orderIndex = <String, int>{
      for (var i = 0; i < _order.length; i++) _order[i]: i,
    };
    final installedIndex = <SourceSite, int>{
      for (var i = 0; i < _installed.length; i++) _installed[i]: i,
    };
    int rank(SourceSite site) =>
        orderIndex[site.id] ?? _order.length + (installedIndex[site] ?? 0);

    _all = List.unmodifiable(
      [..._installed]..sort((a, b) => rank(a).compareTo(rank(b))),
    );
    _visible = List.unmodifiable(
      _all.where((site) => _showAdult || !site.adult),
    );
    _available = List.unmodifiable(_visible.where((site) => site.available));
    _byId = {for (final site in _all) site.id: site};
    _availableIds = {
      for (final site in _all)
        if (site.available) site.id,
    };
  }

  static List<SourceSite> get allValues => _visible;
  static List<SourceSite> get values => _available;
  static bool isAvailable(String id) => _availableIds.contains(id);
  static bool isKnown(String id) => _byId.containsKey(id);
  static bool isAdult(String id) => _byId[id]?.adult ?? false;
  static bool isHidden(String id) => !_showAdult && isAdult(id);
  static SourceSite byId(String id) =>
      _byId[id] ?? SourceSite(id, id, '', available: false);
}

class SourceGroup {
  const SourceGroup(this.id, this.name, this.sources);
  final String id;
  final String name;
  final List<SourceSite> sources;

  static List<SourceGroup> fromSources(Iterable<SourceSite> sources) {
    final groups = <String, List<SourceSite>>{};
    for (final source in sources) {
      (groups[source.groupId] ??= []).add(source);
    }
    return [
      for (final group in groups.entries)
        SourceGroup(group.key, group.value.first.groupName, group.value),
    ];
  }
}

class CatalogCategory {
  const CatalogCategory(this.id, this.name, {this.local = false});
  static const all = CatalogCategory('', '全部');
  final String id;
  final String name;
  final bool local;
  factory CatalogCategory.fromJson(Map<String, dynamic> json) =>
      CatalogCategory(
        json['id'] as String? ?? '',
        json['name'] as String? ?? '全部',
      );
}

int intValue(Object? value) =>
    value is num ? value.toInt() : int.tryParse('$value') ?? 0;

Map<String, dynamic> _jsonMap(Object? value) => value is Map<String, dynamic>
    ? value
    : Map<String, dynamic>.from(value as Map);

class Drama {
  const Drama({
    required this.id,
    required this.source,
    required this.title,
    this.sourceId = '',
    this.kind = '',
    this.description = '',
    this.cover = '',
    this.episodes = 0,
    this.category = '',
    bool? vip,
    this.heat = '',
    this.views = '',
    this.onlineDate = '',
    this.score = '',
    this.tags = const [],
    this.releaseStatus = '',
    this.badge = '',
    this.remark = '',
    this.quality = '',
  }) : vipStatus = vip;
  final String id;
  final String source;
  final String sourceId;
  final String kind;
  final String title;
  final String description;
  final String cover;
  final int episodes;
  final String category;
  final bool? vipStatus;
  bool get vip => vipStatus == true;
  final String heat;
  final String views;
  final String onlineDate;
  final String score;
  final List<String> tags;
  final String releaseStatus;
  final String badge;
  final String remark;
  final String quality;
  String get releaseLabel => switch (releaseStatus) {
    'finished' || 'completed' => tr('已完结'),
    'ongoing' => tr('连载中'),
    _ => tr('状态未知'),
  };
  String get effectiveKind {
    final explicit = _normalizeContentKind(kind);
    if (explicit.isNotEmpty) return explicit;
    if (!SourceSite.isKnown(source)) return 'video';
    return SourceSite.byId(source).defaultKind;
  }

  bool get isComic => effectiveKind == 'comic';
  bool get isNovel => effectiveKind == 'novel';
  bool get isReading => _readingKinds.contains(effectiveKind);
  String get kindLabel => switch (effectiveKind) {
    'comic' => tr('漫画'),
    'novel' => tr('小说'),
    'mixed' => '${tr('漫画')}/${tr('小说')}',
    _ => tr('视频'),
  };

  factory Drama.fromJson(Map<String, dynamic> json) => Drama(
    id: json['id'] as String? ?? '',
    source: json['source'] as String? ?? 'hongguo',
    sourceId: json['sourceId'] as String? ?? '',
    kind: json['kind'] as String? ?? '',
    title: json['title'] as String? ?? '短剧',
    description: json['description'] as String? ?? '',
    cover: json['cover'] as String? ?? '',
    episodes: intValue(json['episodes']),
    category: json['category'] as String? ?? '',
    vip: json['vip'] == true
        ? true
        : json['vip'] == false &&
              (json['source'] != 'huangdou' ||
                  intValue(json['metadataSchema']) >= 1)
        ? false
        : null,
    heat: json['heat']?.toString() ?? '',
    views: json['views']?.toString() ?? '',
    onlineDate: json['onlineDate'] as String? ?? '',
    score: json['score'] as String? ?? '',
    tags: (json['tags'] as List? ?? const []).whereType<String>().toList(),
    releaseStatus: json['releaseStatus'] as String? ?? '',
    badge: json['badge'] as String? ?? '',
    remark: json['remark'] as String? ?? '',
    quality: json['quality'] as String? ?? '',
  );
  Map<String, dynamic> toJson() => {
    'metadataSchema': 1,
    'id': id,
    'source': source,
    'sourceId': sourceId,
    'kind': kind,
    'title': title,
    'description': description,
    'cover': cover,
    'episodes': episodes,
    'category': category,
    'vip': vipStatus,
    'heat': heat,
    'views': views,
    'onlineDate': onlineDate,
    'score': score,
    'tags': tags,
    'releaseStatus': releaseStatus,
    'badge': badge,
    'remark': remark,
    'quality': quality,
  };

  Drama merge(Drama fresh) {
    if (id != fresh.id) return fresh;
    const genericCategories = {
      '短剧',
      '真人剧',
      '漫剧',
      'AI剧',
      'AI 剧',
      'AI短剧',
      'AI 短剧',
      'AI漫剧',
      'AI 漫剧',
    };
    return Drama(
      id: id,
      source: fresh.source.isEmpty ? source : fresh.source,
      sourceId: fresh.sourceId.isEmpty ? sourceId : fresh.sourceId,
      kind: fresh.kind.isEmpty ? kind : fresh.kind,
      title: fresh.title.isEmpty || fresh.title == '短剧' ? title : fresh.title,
      description: fresh.description.isEmpty ? description : fresh.description,
      cover: fresh.cover.isEmpty || _sameImage(cover, fresh.cover)
          ? cover
          : fresh.cover,
      episodes: fresh.episodes > 0 ? fresh.episodes : episodes,
      category:
          fresh.category.isEmpty ||
              genericCategories.contains(fresh.category) &&
                  category.isNotEmpty &&
                  !genericCategories.contains(category)
          ? category
          : fresh.category,
      vip: fresh.vipStatus ?? vipStatus,
      heat: fresh.heat.isEmpty ? heat : fresh.heat,
      views: fresh.views.isEmpty ? views : fresh.views,
      onlineDate: fresh.onlineDate.isEmpty ? onlineDate : fresh.onlineDate,
      score: fresh.score.isEmpty ? score : fresh.score,
      tags: fresh.tags.isEmpty ? tags : fresh.tags,
      releaseStatus:
          fresh.releaseStatus.isEmpty || fresh.releaseStatus == 'unknown'
          ? releaseStatus
          : fresh.releaseStatus,
      badge: fresh.badge.isEmpty ? badge : fresh.badge,
      remark: fresh.remark.isEmpty ? remark : fresh.remark,
      quality: fresh.quality.isEmpty ? quality : fresh.quality,
    );
  }
}

class LibraryPage {
  const LibraryPage({
    this.kind = '',
    this.page = 1,
    this.hasMore = false,
    this.items = const [],
  });
  final String kind;
  final int page;
  final bool hasMore;
  final List<Drama> items;
}

bool _sameImage(String a, String b) {
  if (a.isEmpty) return false;
  final left = Uri.tryParse(a);
  final right = Uri.tryParse(b);
  return left != null &&
      right != null &&
      left.hasAuthority &&
      left.host == right.host &&
      left.path == right.path;
}

class Episode {
  Episode(this.raw, int fallback)
    : id = raw['id'] as String? ?? '',
      title = raw['title'] as String? ?? tr('第{0}集', [fallback]),
      number = intValue(raw['currentEpisode']) > 0
          ? intValue(raw['currentEpisode'])
          : fallback,
      vip = raw['vip'] == true,
      vertical = raw['vertical'] as bool?,
      audio = raw['mediaType'] == 'audio',
      live = raw['mediaType'] == 'live';
  final Map<String, dynamic> raw;
  final String id;
  final String title;
  final int number;
  final bool vip;
  final bool? vertical;
  final bool audio;
  final bool live;

  static final _numbered = RegExp(
    r'^(第|ep\.?|e)?\s*\d+\s*[集章话話回期节節]?$',
    caseSensitive: false,
  );

  bool get named {
    final text = title.trim();
    return text.isNotEmpty && !_numbered.hasMatch(text);
  }

  String get label => named ? title.trim() : tr('第 {0} 集', [number]);
}

final _episodesNamedCache = Expando<bool>();

bool episodesNamed(List<Episode> episodes) {
  if (episodes.isEmpty) return false;
  if (_episodesNamedCache[episodes] case final cached?) return cached;
  final threshold = episodes.length ~/ 2;
  var named = 0;
  var remaining = episodes.length;
  for (final episode in episodes) {
    if (episode.named && ++named > threshold) {
      return _episodesNamedCache[episodes] = true;
    }
    remaining--;
    if (named + remaining <= threshold) {
      return _episodesNamedCache[episodes] = false;
    }
  }
  return _episodesNamedCache[episodes] = named * 2 > episodes.length;
}

class DramaDetail {
  DramaDetail(
    this.drama,
    this.episodes, {
    this.warning = '',
    this.seasons = const [],
  });
  final Drama drama;
  final List<Episode> episodes;
  final String warning;
  final List<DramaSeason> seasons;

  bool get live => episodes.isNotEmpty && episodes.first.live;

  DramaSeason? get nextSeason {
    final index = seasons.indexWhere((season) => season.drama.id == drama.id);
    return index < 0 || index + 1 >= seasons.length ? null : seasons[index + 1];
  }

  factory DramaDetail.fromJson(Map<String, dynamic> json) {
    final rows = json['chapters'] as List? ?? const [];
    return DramaDetail(Drama.fromJson(_jsonMap(json['drama'])), [
      for (var i = 0; i < rows.length; i++) Episode(_jsonMap(rows[i]), i + 1),
    ], warning: json['warning'] as String? ?? '');
  }
}

class DramaSeason {
  const DramaSeason({required this.number, required this.drama});
  final int number;
  final Drama drama;

  String get label => tr('第{0}季', [number]);

  bool get upcoming {
    final date = DateTime.tryParse(drama.onlineDate);
    if (date == null) return drama.episodes == 0;
    final now = DateTime.now();
    return date.isAfter(DateTime(now.year, now.month, now.day));
  }

  String? get onlineLabel {
    final date = DateTime.tryParse(drama.onlineDate);
    if (date == null) return null;
    String two(int value) => value.toString().padLeft(2, '0');
    final day = '${two(date.month)}-${two(date.day)}';
    return upcoming ? tr('{0} 待上线', [day]) : tr('{0} 上线', [day]);
  }

  factory DramaSeason.fromJson(Map<String, dynamic> json) => DramaSeason(
    number: json['number'] as int? ?? 0,
    drama: Drama.fromJson(_jsonMap(json['drama'])),
  );
}

class CatalogPage {
  CatalogPage(
    this.items, {
    this.hasMore = false,
    this.warning = '',
    this.page = 1,
    this.fresh = false,
  });
  final List<Drama> items;
  final bool hasMore;
  final String warning;
  final int page;
  final bool fresh;
  factory CatalogPage.fromJson(Map<String, dynamic> json) => CatalogPage(
    [
      for (final row in json['items'] as List? ?? const [])
        Drama.fromJson(_jsonMap(row)),
    ],
    hasMore: json['hasMore'] == true,
    warning: json['warning'] as String? ?? '',
    page: intValue(json['page']) > 0 ? intValue(json['page']) : 1,
    fresh: json['fresh'] == true,
  );
}

class PlaybackPlan {
  const PlaybackPlan({
    required this.url,
    this.decryptedUrl = '',
    this.headers = const {},
    this.decryptionKey = '',
    this.quality = 0,
    this.qualities = const [],
    this.session = '',
    this.danmakuId = '',
    this.danmakuLocal = false,
    this.prefetchedBytes = 0,
    this.expiresAt = 0,
    this.routeIndex = 0,
    this.routeCount = 1,
    this.local = false,
  });
  final String url;
  final String decryptedUrl;
  final Map<String, String> headers;
  final String decryptionKey;
  final int quality;
  final List<int> qualities;
  final String session;
  final String danmakuId;
  final bool danmakuLocal;
  final int prefetchedBytes;
  final int expiresAt;
  final int routeIndex;
  final int routeCount;
  final bool local;
  bool get hasDanmaku => session.isNotEmpty && danmakuId.isNotEmpty;
  bool get hasAlternative => session.isNotEmpty && routeIndex + 1 < routeCount;
  String get decryptedOrRawUrl => decryptedUrl.isNotEmpty ? decryptedUrl : url;
  factory PlaybackPlan.fromJson(Map<String, dynamic> json) => PlaybackPlan(
    url: json['url'] as String? ?? '',
    decryptedUrl: json['decryptedUrl'] as String? ?? '',
    local: json['local'] == true,
    headers: (json['headers'] as Map? ?? {}).map(
      (key, value) => MapEntry(key.toString(), value.toString()),
    ),
    decryptionKey: json['decryptionKey'] as String? ?? '',
    quality: intValue(json['quality']),
    qualities: (json['qualities'] as List? ?? []).map(intValue).toSet().toList()
      ..sort((a, b) => b.compareTo(a)),
    session: json['session'] as String? ?? '',
    danmakuId: json['danmakuId'] as String? ?? '',
    danmakuLocal: json['danmakuLocal'] == true,
    prefetchedBytes: intValue(json['prefetchedBytes']),
    expiresAt: intValue(json['expiresAt']),
    routeIndex: intValue(json['routeIndex']),
    routeCount: intValue(json['routeCount']) > 0
        ? intValue(json['routeCount'])
        : 1,
  );
}

class WatchEntry {
  WatchEntry({
    required this.drama,
    required this.episode,
    required this.position,
    required this.duration,
    required this.updatedAt,
  });
  final Drama drama;
  final int episode;
  final double position;
  final double duration;
  final DateTime updatedAt;
  bool get finished => duration > 1 && position >= duration - 1;
  Map<String, dynamic> toJson() => {
    'drama': drama.toJson(),
    'episode': episode,
    'position': position,
    'duration': duration,
    'updatedAt': updatedAt.toIso8601String(),
  };
  factory WatchEntry.fromJson(Map<String, dynamic> json) => WatchEntry(
    drama: Drama.fromJson(Map<String, dynamic>.from(json['drama'] as Map)),
    episode: intValue(json['episode']),
    position: (json['position'] as num?)?.toDouble() ?? 0,
    duration: (json['duration'] as num?)?.toDouble() ?? 0,
    updatedAt:
        DateTime.tryParse(json['updatedAt'].toString()) ?? DateTime(2000),
  );
}

class DownloadJob {
  const DownloadJob({
    required this.id,
    required this.drama,
    required this.episode,
    required this.state,
    this.bytes = 0,
    this.total = 0,
    this.progress = 0,
    this.quality = 0,
    this.actualQuality = 0,
    this.error = '',
    this.created = 0,
    this.revision = 0,
    this.archived = false,
    this.durationMs = 0,
    this.danmakuCached = false,
    this.danmakuCount = 0,
  });
  final int created;
  final int revision;
  final bool archived;
  final int durationMs;
  final bool danmakuCached;
  final int danmakuCount;
  final String id;
  final Drama drama;
  final Episode episode;
  final String state;
  final int bytes;
  final int total;
  final double progress;
  final int quality;
  final int actualQuality;
  final String error;
  bool get completed => state == 'completed';
  bool get active => state == 'queued' || state == 'downloading';
  bool get resumable => state == 'paused' || state == 'failed';
  bool get converting => state == 'converting';
  String get stateLabel => switch (state) {
    'queued' => tr('等待下载'),
    'downloading' => tr('正在下载'),
    'converting' => tr('正在处理'),
    'paused' => tr('已暂停'),
    'failed' => tr('下载失败'),
    'completed' => tr('已下载'),
    'removing' => tr('正在取消'),
    _ => tr('等待更新'),
  };
  factory DownloadJob.fromJson(Map<String, dynamic> value) => DownloadJob(
    id: value['id'] as String? ?? '',
    drama: Drama.fromJson(Map<String, dynamic>.from(value['drama'] as Map)),
    episode: Episode(
      Map<String, dynamic>.from(value['chapter'] as Map),
      intValue(value['index']),
    ),
    state: value['state'] as String? ?? 'failed',
    bytes: intValue(value['bytes']),
    total: intValue(value['total']),
    progress: ((value['progress'] as num?)?.toDouble() ?? 0).clamp(0, 1),
    quality: intValue(value['quality']),
    actualQuality: intValue(value['actualQuality']),
    error: value['error'] as String? ?? '',
    created: intValue(value['created']),
    revision: intValue(value['revision']),
    archived: value['archived'] == true,
    durationMs: intValue(value['durationMs']),
    danmakuCached: value['danmakuCached'] == true,
    danmakuCount: intValue(value['danmakuCount']),
  );
}

typedef DownloadConversion = ({String input, String key, String output});
typedef CastDevice = ({String id, String name});
typedef CastStatus = ({String state, double position, double duration});

class LiveCategory {
  const LiveCategory({required this.id, required this.name});
  final String id;
  final String name;

  factory LiveCategory.fromJson(Map<String, dynamic> json) => LiveCategory(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? '',
  );
}

class LiveChannel {
  const LiveChannel({
    required this.id,
    required this.dramaId,
    required this.source,
    required this.name,
    this.logo = '',
    this.group = '',
    this.number = '',
    this.lines = 1,
    this.epg = true,
  });
  final String id;
  final String dramaId;
  final String source;
  final String name;
  final String logo;
  final String group;
  final String number;
  final int lines;
  final bool epg;

  int get numericNumber => int.tryParse(number) ?? 0;

  /// 起播用的合成条目：id 已经是带站源前缀的完整 provider drama id。
  Drama get drama => Drama(
    id: dramaId,
    source: source,
    sourceId: id,
    title: name,
    cover: logo,
    category: group,
  );

  factory LiveChannel.fromJson(
    Map<String, dynamic> json, {
    required String source,
  }) {
    final id = json['id'] as String? ?? '';
    final dramaId = json['dramaId'] as String? ?? '';
    return LiveChannel(
      id: id,
      dramaId: dramaId.isNotEmpty ? dramaId : '$source:$id',
      source: source,
      name: json['name'] as String? ?? '',
      logo: json['logo'] as String? ?? '',
      group: json['group'] as String? ?? '',
      number: json['number'] as String? ?? '',
      lines: intValue(json['lines']) > 0 ? intValue(json['lines']) : 1,
      epg: json['epg'] != false,
    );
  }
}

class LiveProgram {
  const LiveProgram({
    required this.start,
    required this.end,
    required this.title,
    this.description = '',
  });
  final DateTime start;
  final DateTime end;
  final String title;
  final String description;

  Duration get duration => end.difference(start);

  bool contains(DateTime now) => !now.isBefore(start) && now.isBefore(end);

  /// 当前进度 0~1；不在区间内返回 0。
  double progressAt(DateTime now) {
    final total = duration.inMilliseconds;
    if (total <= 0) return 0;
    final passed = now.difference(start).inMilliseconds;
    return (passed / total).clamp(0.0, 1.0);
  }

  static LiveProgram? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final start = intValue(raw['start']);
    final end = intValue(raw['end']);
    final title = (raw['title'] as String? ?? '').trim();
    if (start <= 0 || end <= start || title.isEmpty) return null;
    return LiveProgram(
      start: DateTime.fromMillisecondsSinceEpoch(start),
      end: DateTime.fromMillisecondsSinceEpoch(end),
      title: title,
      description: (raw['description'] as String? ?? '').trim(),
    );
  }
}

class LiveWindow {
  const LiveWindow({this.now, this.next});
  final LiveProgram? now;
  final LiveProgram? next;
  bool get empty => now == null && next == null;

  factory LiveWindow.fromJson(Object? raw) {
    if (raw is! Map) return const LiveWindow();
    return LiveWindow(
      now: LiveProgram.fromJson(raw['now']),
      next: LiveProgram.fromJson(raw['next']),
    );
  }
}

/// 收藏 / 最近观看里的一条频道记录。
///
/// 只存 id 与展示信息：频道下线后还能灰显，不必再拉一次列表。
class LiveMark {
  const LiveMark({
    required this.source,
    required this.id,
    required this.name,
    this.logo = '',
    this.at = 0,
  });
  final String source;
  final String id;
  final String name;
  final String logo;
  final int at;

  String get key => '$source:$id';

  LiveMark copyWith({int? at}) => LiveMark(
    source: source,
    id: id,
    name: name,
    logo: logo,
    at: at ?? this.at,
  );

  LiveChannel toChannel() => LiveChannel(
    id: id,
    dramaId: '$source:$id',
    source: source,
    name: name,
    logo: logo,
  );

  Map<String, dynamic> toJson() => {
    'source': source,
    'id': id,
    'name': name,
    if (logo.isNotEmpty) 'logo': logo,
    if (at > 0) 'at': at,
  };

  static LiveMark? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final source = (raw['source'] as String? ?? '').trim();
    final id = (raw['id'] as String? ?? '').trim();
    final name = (raw['name'] as String? ?? '').trim();
    if (source.isEmpty || id.isEmpty || name.isEmpty) return null;
    return LiveMark(
      source: source,
      id: id,
      name: name,
      logo: (raw['logo'] as String? ?? '').trim(),
      at: intValue(raw['at']),
    );
  }
}

List<Map<String, dynamic>> readJsonList(String? value) {
  try {
    return (jsonDecode(value ?? '[]') as List)
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  } catch (_) {
    return [];
  }
}
