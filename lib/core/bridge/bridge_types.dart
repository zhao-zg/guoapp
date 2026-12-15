part of '../../core_bridge.dart';

Map<String, dynamic> _stringMap(Object? value) => value is Map<String, dynamic>
    ? value
    : Map<String, dynamic>.from(value as Map);

class AppFailure implements Exception {
  AppFailure(this.message, {this.code = '', this.retryAt});

  factory AppFailure.fromNative(Map<String, dynamic> response) {
    final retryAt = response['retryAt'];
    return AppFailure(
      response['error'] as String? ?? tr('读取失败，请重试'),
      code: response['code'] as String? ?? '',
      retryAt: retryAt is String ? DateTime.tryParse(retryAt) : null,
    );
  }

  final DateTime? retryAt;
  final String message;
  final String code;
  @override
  String toString() => message;
}

class CoverAsset {
  const CoverAsset.file(this.path) : bytes = null;
  const CoverAsset.memory(this.bytes) : path = null;
  final String? path;
  final Uint8List? bytes;
}
