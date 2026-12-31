part of 'local_store.dart';

extension LocalStoreModuleHealth on LocalStore {
  /// 模块可用性检测的结果，按站源 id 保存；只在本机设置里，不进备份与同步。
  Map<String, ModuleHealth> get moduleHealth {
    final raw = _settings['moduleHealth'];
    if (raw is! Map) return const {};
    final result = <String, ModuleHealth>{};
    for (final entry in raw.entries) {
      final id = entry.key;
      final value = entry.value;
      if (id is String && id.isNotEmpty && value is Map) {
        result[id] = ModuleHealth.fromJson(Map<String, dynamic>.from(value));
      }
    }
    return result;
  }

  Future<void> setModuleHealth(String source, ModuleHealth health) =>
      setModuleHealthBatch({if (source.isNotEmpty) source: health});

  /// 一次写入一批检测结果，少写几次设置文件。
  Future<void> setModuleHealthBatch(
    Map<String, ModuleHealth> results, {
    int? expectedEpoch,
    bool observed = false,
  }) {
    return _queue(() async {
      if (expectedEpoch != null &&
          (profileEpoch != expectedEpoch || locked || !profile.admin)) {
        return;
      }
      final next = Map<String, ModuleHealth>.of(moduleHealth);
      var changed = false;
      for (final entry in results.entries) {
        if (entry.key.isEmpty || (observed && isIncognito(entry.key))) continue;
        final previous = next[entry.key];
        if (previous != null &&
            (previous.checkedAt.isAfter(entry.value.checkedAt) ||
                (previous.checkedAt == entry.value.checkedAt &&
                    previous.state == ModuleProbeState.ok &&
                    entry.value.state != ModuleProbeState.ok))) {
          continue;
        }
        next[entry.key] = entry.value;
        changed = true;
      }
      if (!changed) return;
      final encoded = <String, Object?>{
        for (final entry in next.entries) entry.key: entry.value.toJson(),
      };
      await _saveSettings({..._settings, 'moduleHealth': encoded});
    });
  }
}
