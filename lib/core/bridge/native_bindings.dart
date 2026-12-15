part of '../../core_bridge.dart';

typedef _NativeRequest = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _DartRequest = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _NativeFree = Void Function(Pointer<Utf8>);
typedef _DartFree = void Function(Pointer<Utf8>);
typedef _NativeSymbols = ({
  DynamicLibrary library,
  _DartRequest request,
  _DartFree free,
});

final _hex32Pattern = RegExp(r'^[0-9a-f]{32}$');

_NativeSymbols? _nativeSymbols;

DynamicLibrary _openNativeLibrary() {
  if (Platform.isAndroid) {
    return DynamicLibrary.open('libduanju_core.so');
  }
  if (Platform.isLinux) {
    final bundled = path.join(
      path.dirname(Platform.resolvedExecutable),
      'lib',
      'libduanju_core.so',
    );
    return DynamicLibrary.open(
      File(bundled).existsSync() ? bundled : 'libduanju_core.so',
    );
  }
  if (Platform.isWindows) {
    return DynamicLibrary.open(
      path.join(path.dirname(Platform.resolvedExecutable), 'duanju_core.dll'),
    );
  }
  if (Platform.isIOS || Platform.isMacOS) {
    return DynamicLibrary.process();
  }
  throw UnsupportedError(tr('当前支持 Android、iOS、Windows、macOS 和 Linux'));
}

_NativeSymbols _resolveNativeSymbols() {
  final cached = _nativeSymbols;
  if (cached != null) return cached;
  final library = _openNativeLibrary();
  final request = library.lookupFunction<_NativeRequest, _DartRequest>(
    'DuanjuRequest',
  );
  final free = library.lookupFunction<_NativeFree, _DartFree>(
    'DuanjuFree',
    isLeaf: true,
  );
  return _nativeSymbols = (library: library, request: request, free: free);
}

String _nativeRequest(String body) {
  final symbols = _resolveNativeSymbols();
  final input = body.toNativeUtf8();
  Pointer<Utf8> output = nullptr;
  try {
    output = symbols.request(input);
    if (output == nullptr) {
      throw StateError(tr('本地核心没有返回结果'));
    }
    return output.toDartString();
  } finally {
    malloc.free(input);
    if (output != nullptr) {
      symbols.free(output);
    }
  }
}
