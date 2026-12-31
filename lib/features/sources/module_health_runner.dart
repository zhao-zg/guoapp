import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../core/app_language.dart';
import '../bridge/core_bridge.dart';
import '../storage/local_store.dart';
import 'module_probe.dart';

/// 后台检测已安装模块能否返回内容：每个探测完成一个就立即补上下一个（不按批等待最慢的），
/// 检测放在原生侧执行，被关闭的站源也能检测；失败只作为提示，不影响选择和启用。
class ModuleHealthRunner extends ChangeNotifier {
  ModuleHealthRunner({
    required this.repository,
    required this.store,
    DateTime Function()? now,
    this.maxAge = moduleHealthMaxAge,
    this.concurrency = 8,
    this.probeTimeout = const Duration(seconds: 50),
    this.deepProbeTimeout = const Duration(seconds: 95),
    this.flushInterval = const Duration(milliseconds: 300),
  }) : _now = now ?? DateTime.now;

  final AppRepository repository;
  final LocalStore store;
  final Duration maxAge;
  final int concurrency;
  final Duration probeTimeout;
  final Duration deepProbeTimeout;

  /// 探测结果写入本地设置的最小间隔，避免每完成一个就写一次设置文件。
  final Duration flushInterval;
  final DateTime Function() _now;

  int _generation = 0;
  int _total = 0;
  int _done = 0;
  bool _running = false;
  bool _manual = false;
  bool _disposed = false;
  final Set<String> _active = <String>{};

  bool get running => _running;
  bool get manualRunning => _running && _manual;
  int get total => _total;
  int get done => _done;
  bool isProbing(String source) => _active.contains(source);

  List<String> _candidates(
    Iterable<String> sources, {
    required bool force,
    required int limit,
  }) {
    final now = _now();
    final health = store.moduleHealth;
    final list = <String>[
      for (final source in sources.toSet())
        if (source.isNotEmpty &&
            (force || moduleHealthIsStale(health[source], now, maxAge: maxAge)))
          source,
    ];
    final selected = store.source;
    if (list.remove(selected)) list.insert(0, selected);
    if (!force && limit > 0 && list.length > limit) {
      return list.sublist(0, limit);
    }
    return list;
  }

  /// 检测给定站源；force 为 false 时只重测缺失或过期的记录，limit 限制自动检测的数量。
  /// 返回本轮处理的站源数；已有检测在进行时直接返回 0。
  Future<int> run(
    Iterable<String> sources, {
    bool force = false,
    int limit = 0,
  }) async {
    if (_running || _disposed || store.locked || !store.profile.admin) return 0;
    final pending = _candidates(sources, force: force, limit: limit);
    if (pending.isEmpty) return 0;
    final generation = ++_generation;
    final epoch = store.profileEpoch;
    _running = true;
    _manual = force;
    _total = pending.length;
    _done = 0;
    _notify();
    var next = 0;
    var processed = 0;
    final buffered = <String, ModuleHealth>{};
    Timer? flushTimer;
    bool stale() =>
        generation != _generation ||
        _disposed ||
        store.profileEpoch != epoch ||
        store.locked ||
        !store.profile.admin;

    Future<void> flush() async {
      flushTimer?.cancel();
      flushTimer = null;
      if (buffered.isEmpty) return;
      final batch = Map<String, ModuleHealth>.from(buffered);
      buffered.clear();
      try {
        await store.setModuleHealthBatch(batch, expectedEpoch: epoch);
      } catch (_) {}
    }

    void scheduleFlush() {
      if (flushTimer != null) return;
      flushTimer = Timer(flushInterval, () {
        flushTimer = null;
        unawaited(flush());
      });
    }

    Future<void> worker() async {
      while (!stale() && next < pending.length) {
        final source = pending[next++];
        _active.add(source);
        _notify();
        final health = await _probe(source, deep: force);
        processed++;
        if (stale()) {
          // Closing a picker stops scheduling new work, but a completed
          // result from the same unlocked admin profile is still useful.
          buffered[source] = health;
          await flush();
          break;
        }
        _active.remove(source);
        buffered[source] = health;
        _done += 1;
        if (buffered.length >= math.max(1, concurrency ~/ 2)) {
          await flush();
        } else {
          scheduleFlush();
        }
        _notify();
      }
    }

    final workers = math.min(math.max(1, concurrency), pending.length);
    await Future.wait([for (var index = 0; index < workers; index++) worker()]);
    await flush();
    if (!_disposed && generation == _generation) {
      _running = false;
      _active.clear();
      _notify();
    }
    return processed;
  }

  void cancel() {
    if (!_running && _active.isEmpty) return;
    _generation++;
    _running = false;
    _active.clear();
    _notify();
  }

  Future<ModuleHealth> _probe(String source, {required bool deep}) async {
    // The start time orders overlapping probes against newer real usage.
    final startedAt = _now();
    try {
      final result = await repository
          .probeModule(source, deep: deep)
          .timeout(deep ? deepProbeTimeout : probeTimeout);
      return ModuleHealth(
        state: result.state,
        checkedAt: startedAt,
        items: result.items,
        error: shortModuleProbeError(result.error),
      );
    } on TimeoutException {
      return ModuleHealth(
        state: ModuleProbeState.failed,
        checkedAt: startedAt,
        error: tr('检测超时'),
      );
    } catch (error) {
      final message = error is AppFailure ? error.message : '$error';
      return ModuleHealth(
        state: ModuleProbeState.failed,
        checkedAt: startedAt,
        error: shortModuleProbeError(message),
      );
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _active.clear();
    _running = false;
    super.dispose();
  }
}
