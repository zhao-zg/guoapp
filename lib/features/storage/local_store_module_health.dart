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

  Future<void> setModuleHealth(String source, ModuleHealth health) {
    return _queue(() async {
      final next = {...moduleHealth, if (source.isNotEmpty) source: health};
      final encoded = <String, Object?>{
        for (final entry in next.entries) entry.key: entry.value.toJson(),
      };
      await _saveSettings({..._settings, 'moduleHealth': encoded});
    });
  }
}
