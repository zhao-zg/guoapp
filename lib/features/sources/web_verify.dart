import 'dart:io';

import 'package:flutter/foundation.dart';

class SourceVerification {
  const SourceVerification({
    required this.source,
    required this.host,
    required this.verified,
    this.verifiedAt = '',
    this.challengedAt = '',
  });

  factory SourceVerification.fromJson(Map<String, dynamic> json) =>
      SourceVerification(
        source: json['source'] as String? ?? '',
        host: json['host'] as String? ?? '',
        verified: json['verified'] == true,
        verifiedAt: json['verifiedAt'] as String? ?? '',
        challengedAt: json['challengedAt'] as String? ?? '',
      );

  final String source;
  final String host;
  final bool verified;
  final String verifiedAt;
  final String challengedAt;
}

bool get webVerifySupported =>
    !kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS);

String webVerifyCookieHeader(Iterable<({String name, String value})> pairs) {
  final parts = <String>[];
  for (final pair in pairs) {
    if (pair.name.trim().isEmpty) continue;
    parts.add('${pair.name}=${pair.value}');
  }
  return parts.join('; ');
}
