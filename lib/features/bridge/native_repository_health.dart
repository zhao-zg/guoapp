part of 'core_bridge.dart';

extension _NativeRepositoryHealth on _NativeRepositoryBase {
  void _recordVerifiedModuleHealth(String source, Object? verifiedItems) {
    final items = verifiedItems is num ? verifiedItems.toInt() : 0;
    final store = access;
    if (items <= 0 ||
        source.isEmpty ||
        store == null ||
        store.locked ||
        !store.profile.admin ||
        store.isIncognito(source)) {
      return;
    }
    final health = ModuleHealth(
      state: ModuleProbeState.ok,
      checkedAt: DateTime.now(),
      items: items,
    );
    unawaited(
      store
          .setModuleHealthBatch(
            {source: health},
            expectedEpoch: store.profileEpoch,
            observed: true,
          )
          .catchError((Object _) {}),
    );
  }
}
