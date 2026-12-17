import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../system/app_build.dart';
import '../../core/app_language.dart';
import '../catalog/catalog_sort.dart';
import '../follow/follow_state.dart';
import '../../core/models.dart';

part 'webdav_sync_state.dart';
part 'webdav_sync_merge.dart';
part 'webdav_sync_helpers.dart';

const webDavMaxSyncBytes = 8 * 1024 * 1024;
const webDavMaxHistory = 300;
const webDavMaxFavorites = 20000;
const webDavMaxLiveFavorites = 500;
const webDavMaxRecentSearches = 100;
const webDavMaxSearchRunes = 80;
const _maxTombstones = 2000;
const _tombstoneMaxAgeMs = 90 * 24 * 60 * 60 * 1000;
const _syncSchema = 1;
const _syncApp = 'zhenguojian';

String recentSearchKey(String query) {
  final normalized = normalizedSearchText(query);
  return normalized.isNotEmpty ? normalized : query.trim();
}

class WebDavConfig {
  const WebDavConfig({
    this.url = '',
    this.directory = appSlug,
    this.username = '',
    this.password = '',
    this.autoSync = true,
  });

  final String url;
  final String directory;
  final String username;
  final String password;
  final bool autoSync;

  bool get configured => url.trim().isNotEmpty;

  WebDavConfig copyWith({
    String? url,
    String? directory,
    String? username,
    String? password,
    bool? autoSync,
  }) => WebDavConfig(
    url: url ?? this.url,
    directory: directory ?? this.directory,
    username: username ?? this.username,
    password: password ?? this.password,
    autoSync: autoSync ?? this.autoSync,
  );

  Uri baseUri() {
    final raw = url.trim();
    final parsed = Uri.tryParse(raw);
    if (raw.isEmpty ||
        raw.length > 2048 ||
        parsed == null ||
        (parsed.scheme != 'http' && parsed.scheme != 'https') ||
        parsed.host.isEmpty) {
      throw FormatException(tr('请填写以 http:// 或 https:// 开头的 WebDAV 地址'));
    }
    var cleanPath = parsed.path;
    if (cleanPath.isEmpty) {
      cleanPath = '/';
    } else if (!cleanPath.endsWith('/')) {
      cleanPath = '$cleanPath/';
    }
    return Uri(
      scheme: parsed.scheme,
      host: parsed.host,
      port: parsed.hasPort ? parsed.port : null,
      path: cleanPath,
    );
  }

  List<String> directorySegments() {
    final trimmed = directory.trim().replaceAll(r'\', '/');
    if (trimmed.isEmpty) return const [];
    final segments = <String>[];
    for (final part in trimmed.split('/')) {
      final clean = part.trim();
      if (clean.isEmpty) continue;
      if (clean == '.' ||
          clean == '..' ||
          clean.length > 128 ||
          clean.codeUnits.any((c) => c < 0x20 || c == 0x7f)) {
        throw FormatException(tr('远程目录格式无效'));
      }
      segments.add(clean);
    }
    if (segments.length > 16) throw FormatException(tr('远程目录层级过深'));
    return segments;
  }

  List<Uri> directoryUris() {
    final base = baseUri();
    final baseSegments = base.pathSegments.where((s) => s.isNotEmpty).toList();
    final sub = directorySegments();
    final uris = <Uri>[];
    for (var i = 0; i < sub.length; i++) {
      uris.add(
        base.replace(
          pathSegments: [...baseSegments, ...sub.sublist(0, i + 1), ''],
        ),
      );
    }
    return uris;
  }

  Uri targetDirectoryUri() {
    final dirs = directoryUris();
    return dirs.isEmpty ? baseUri() : dirs.last;
  }

  Uri fileUri(String fileName) {
    final dir = targetDirectoryUri();
    final segments = dir.pathSegments.where((s) => s.isNotEmpty).toList();
    return dir.replace(pathSegments: [...segments, fileName]);
  }

  String get displayLocation {
    if (!configured) return tr('未配置');
    try {
      final uri = targetDirectoryUri();
      final text = uri.toString();
      return text.endsWith('/') && uri.path.length > 1
          ? text.substring(0, text.length - 1)
          : text;
    } catch (_) {
      return url.trim();
    }
  }

  void validate() {
    baseUri();
    directorySegments();
    if (username.length > 256 || password.length > 512) {
      throw FormatException(tr('账号或密码过长'));
    }
  }

  Map<String, dynamic> toJson() => {
    'url': url.trim(),
    'directory': directory.trim(),
    'username': username,
    'password': password,
    'autoSync': autoSync,
  };

  factory WebDavConfig.fromJson(Map<String, dynamic> json) => WebDavConfig(
    url: json['url'] is String ? json['url'] as String : '',
    directory: json['directory'] is String
        ? json['directory'] as String
        : appSlug,
    username: json['username'] is String ? json['username'] as String : '',
    password: json['password'] is String ? json['password'] as String : '',
    autoSync: json['autoSync'] is bool ? json['autoSync'] as bool : true,
  );

  @override
  bool operator ==(Object other) =>
      other is WebDavConfig &&
      url == other.url &&
      directory == other.directory &&
      username == other.username &&
      password == other.password &&
      autoSync == other.autoSync;

  @override
  int get hashCode => Object.hash(url, directory, username, password, autoSync);
}
