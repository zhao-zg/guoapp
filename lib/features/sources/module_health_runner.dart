import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../core/app_language.dart';
import '../bridge/core_bridge.dart';
import '../storage/local_store.dart';
import 'module_probe.dart';

/// 后台检测已安装模块能否返回内容：按批并发探测、结果写入本地设置、过期后自动重测。
/// 检测放在原生侧执行，被关闭的站源也能检测；失败只作为提示，不影响选择和启用。
class ModuleHealthRunner extends ChangeNotifier {
  ModuleHealthRunner({
    required this.repository,
    required this.store,
    DateTime Function()? now,
    this.maxAge = moduleHealthMaxAge,
    this.concurrency = 6,
    this.probeTimeout = const Duration(seconds: 10),
  }) : _now = now ?? DateTime.now;

  final AppRepository repository;
  final LocalStore store;
  final Duration maxAge;
  final int concurrency;
  final Duration probeTimeout;
  final DateTime Function() _now;

  int _generation = 0;
  int _total = 0;
  int _done = 0;
  bool _running = false;
  bool _disposed = false;
  final Set<String> _active = <String>{};

  bool get running => _running;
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
    if (_running || _disposed) return 0;
    final pending = _candidates(sources, force: force, limit: limit);
    if (pending.isEmpty) return 0;
    final generation = ++_generation;
    _running = true;
    _total = pending.length;
    _done = 0;
    _notify();
    final step = math.max(1, concurrency);
    for (var start = 0; start < pending.length; start += step) {
      if (generation != _generation || _disposed) break;
      final batch = pending.sublist(
        start,
        math.min(start + step, pending.length),
      );
      _active.addAll(batch);
      _notify();
      final results = await Future.wait([for (final s in batch) _probe(s)]);
      _active.removeAll(batch);
      if (generation != _generation || _disposed) break;
      try {
        await store.setModuleHealthBatch({
          for (var index = 0; index < batch.length; index++)
            batch[index]: results[index],
        });
      } catch (_) {}
      _done += batch.length;
      _notify();
    }
    if (generation == _generation) {
      _running = false;
      _notify();
    }
    return pending.length;
  }

  void cancel() {
    if (!_running && _active.isEmpty) return;
    _generation++;
    _running = false;
    _active.clear();
    _notify();
  }

  Future<ModuleHealth> _probe(String source) async {
    try {
      final result = await repository.probeModule(source).timeout(probeTimeout);
      return ModuleHealth(
        state: result.state,
        checkedAt: _now(),
        items: result.items,
        error: shortModuleProbeError(result.error),
      );
    } on TimeoutException {
      return ModuleHealth(
        state: ModuleProbeState.failed,
        checkedAt: _now(),
        error: tr('检测超时'),
      );
    } catch (error) {
      final message = error is AppFailure ? error.message : '$error';
      return ModuleHealth(
        state: ModuleProbeState.failed,
        checkedAt: _now(),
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
