part of 'core_bridge.dart';

Map<String, dynamic> _stringMap(Object? value) => value is Map<String, dynamic>
    ? value
    : Map<String, dynamic>.from(value as Map);

class AppFailure implements Exception {
  AppFailure(this.rawMessage, {this.code = '', this.retryAt}) : _native = false;

  AppFailure.fromNative(Map<String, dynamic> response)
    : _native = true,
      rawMessage = response['error'] as String? ?? tr('读取失败，请重试'),
      code = response['code'] as String? ?? '',
      retryAt = switch (response['retryAt']) {
        String value => DateTime.tryParse(value),
        _ => null,
      };

  final DateTime? retryAt;
  final String rawMessage;
  final bool _native;
  final String code;
  String get message =>
      _native ? localizeNativeMessage(rawMessage) : rawMessage;
  @override
  String toString() => message;
}

String rawFailureMessage(Object failure) =>
    failure is AppFailure ? failure.rawMessage : failure.toString();

class CoverAsset {
  const CoverAsset.file(this.path) : bytes = null;
  const CoverAsset.memory(this.bytes) : path = null;
  final String? path;
  final Uint8List? bytes;
}
