import 'app_language.dart';

class SubscriptionSite {
  const SubscriptionSite({
    required this.key,
    required this.name,
    required this.type,
    required this.api,
    required this.kind,
    required this.supported,
    required this.reason,
  });

  factory SubscriptionSite.fromJson(Map<String, dynamic> json) =>
      SubscriptionSite(
        key: json['key'] as String? ?? '',
        name: json['name'] as String? ?? '',
        type: (json['type'] as num?)?.toInt() ?? 0,
        api: json['api'] as String? ?? '',
        kind: json['kind'] as String? ?? '',
        supported: json['supported'] == true,
        reason: json['reason'] as String? ?? '',
      );

  final String key;
  final String name;
  final int type;
  final String api;
  final String kind;
  final bool supported;
  final String reason;

  String get label {
    if (name.trim().isNotEmpty) return name.trim();
    if (key.trim().isNotEmpty) return key.trim();
    return api;
  }

  String get kindLabel => switch (kind) {
    'cms' => tr('接口站源'),
    'java' => tr('jar 站源'),
    'js' => tr('JS 规则站源'),
    'python' => tr('Python 站源'),
    _ => tr('未知站源'),
  };
}

class SubscriptionHistoryEntry {
  const SubscriptionHistoryEntry({
    this.url = '',
    this.updatedAt = '',
    this.supportedCount = 0,
    this.skippedCount = 0,
    this.current = false,
  });

  factory SubscriptionHistoryEntry.fromJson(Map<String, dynamic> json) =>
      SubscriptionHistoryEntry(
        url: json['url'] as String? ?? '',
        updatedAt: json['updatedAt'] as String? ?? '',
        supportedCount: (json['supportedCount'] as num?)?.toInt() ?? 0,
        skippedCount: (json['skippedCount'] as num?)?.toInt() ?? 0,
        current: json['current'] == true,
      );

  final String url;
  final String updatedAt;
  final int supportedCount;
  final int skippedCount;
  final bool current;

  String get label {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return url;
    final path = uri.path.endsWith('/')
        ? uri.path.substring(0, uri.path.length - 1)
        : uri.path;
    return path.isEmpty ? uri.host : '${uri.host}$path';
  }
}

class SubscriptionStatus {
  const SubscriptionStatus({
    this.url = '',
    this.updatedAt = '',
    this.sites = const [],
    this.history = const [],
    this.supportedCount = 0,
    this.skippedCount = 0,
  });

  factory SubscriptionStatus.fromJson(Map<String, dynamic> json) =>
      SubscriptionStatus(
        url: json['url'] as String? ?? '',
        updatedAt: json['updatedAt'] as String? ?? '',
        supportedCount: (json['supportedCount'] as num?)?.toInt() ?? 0,
        skippedCount: (json['skippedCount'] as num?)?.toInt() ?? 0,
        sites: [
          for (final row in json['sites'] as List? ?? const [])
            if (row is Map)
              SubscriptionSite.fromJson(row.cast<String, dynamic>()),
        ],
        history: [
          for (final row in json['history'] as List? ?? const [])
            if (row is Map)
              SubscriptionHistoryEntry.fromJson(row.cast<String, dynamic>()),
        ],
      );

  final String url;
  final String updatedAt;
  final List<SubscriptionSite> sites;
  final List<SubscriptionHistoryEntry> history;
  final int supportedCount;
  final int skippedCount;

  bool get active => url.trim().isNotEmpty;

  List<SubscriptionSite> get supported => [
    for (final site in sites)
      if (site.supported) site,
  ];

  List<SubscriptionSite> get skipped => [
    for (final site in sites)
      if (!site.supported) site,
  ];
}
