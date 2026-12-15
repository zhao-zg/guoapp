part of '../../core_bridge.dart';

abstract final class _NativeWorkers {
  static const _maxIdle = 8;
  static final _idle = <SendPort>[];
  static final _pending = <int, (Completer<Map<String, dynamic>>, SendPort)>{};
  static ReceivePort? _inbox;
  static var _nextId = 0;

  static SendPort _ensureInbox() {
    final existing = _inbox;
    if (existing != null) return existing.sendPort;
    final port = _inbox = ReceivePort();
    port.listen((message) {
      final (id, result, error, stack) =
          message as (int, Map<String, dynamic>?, Object?, StackTrace?);
      final entry = _pending.remove(id);
      if (entry == null) return;
      final (completer, worker) = entry;
      if (_idle.length < _maxIdle) {
        _idle.add(worker);
      } else {
        worker.send(null);
      }
      if (error != null) {
        completer.completeError(error, stack);
      } else {
        completer.complete(result!);
      }
    });
    return port.sendPort;
  }

  static Future<Map<String, dynamic>> request(String body) async {
    final inbox = _ensureInbox();
    final worker = _idle.isNotEmpty ? _idle.removeLast() : await _spawn();
    final id = ++_nextId;
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = (completer, worker);
    worker.send((id, body, inbox));
    return completer.future;
  }

  static Future<SendPort> _spawn() async {
    final ready = ReceivePort();
    await Isolate.spawn(_serve, ready.sendPort);
    return await ready.first as SendPort;
  }

  static void _serve(SendPort ready) {
    final requests = ReceivePort();
    ready.send(requests.sendPort);
    requests.listen((message) {
      if (message == null) return requests.close();
      final (id, body, reply) = message as (int, String, SendPort);
      try {
        reply.send((
          id,
          jsonDecode(_nativeRequest(body)) as Map<String, dynamic>,
          null,
          null,
        ));
      } catch (error, stack) {
        try {
          reply.send((id, null, error, stack));
        } catch (_) {
          reply.send((id, null, RemoteError('$error', '$stack'), stack));
        }
      }
    });
  }
}
