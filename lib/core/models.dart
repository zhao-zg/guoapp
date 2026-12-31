import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals, mapEquals;

import 'app_language.dart';
import 'reading_models.dart';

part 'models_catalog.dart';
part 'models_playback.dart';
part 'models_live.dart';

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
    this.registerUrl = '',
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
    registerUrl: json['registerUrl'] as String? ?? '',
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
  final String registerUrl;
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
  const CatalogCategory(
    this.id,
    this.name, {
    this.local = false,
    this.children = const [],
  });
  static const all = CatalogCategory('', '全部');
  final String id;
  final String name;
  final bool local;
  final List<CatalogCategory> children;

  CatalogCategory? child(String id) =>
      children.where((item) => item.id == id).firstOrNull;

  String get label => switch ((id, name)) {
    ('', '全部') => tr('全部'),
    ('app:recommend', '推荐') => tr('推荐'),
    ('local:未分类', '未分类') => tr('未分类'),
    ('short_play', '短剧') => tr('短剧'),
    ('listen', '听书') => tr('听书'),
    ('novel', '小说') => tr('小说'),
    _ => name,
  };

  factory CatalogCategory.fromJson(Map<String, dynamic> json) =>
      CatalogCategory(
        json['id'] as String? ?? '',
        json['name'] as String? ?? '全部',
        children: [
          for (final child in json['children'] as List? ?? const [])
            if (child case {'id': final String id, 'name': final String name})
              CatalogCategory(id, name),
        ],
      );
}

int intValue(Object? value) =>
    value is num ? value.toInt() : int.tryParse('$value') ?? 0;

Map<String, dynamic> _jsonMap(Object? value) => value is Map<String, dynamic>
    ? value
    : Map<String, dynamic>.from(value as Map);
