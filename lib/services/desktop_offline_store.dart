import 'package:flutter/foundation.dart' show ValueNotifier;

import 'desktop_offline_store_stub.dart'
    if (dart.library.io) 'desktop_offline_store_io.dart'
    as impl;

export 'desktop_offline_store_stub.dart'
    if (dart.library.io) 'desktop_offline_store_io.dart'
    show DesktopOfflineStore;

DesktopOfflineStoreBase get desktopOfflineStore => impl.DesktopOfflineStore.instance;

abstract class DesktopOfflineStoreBase {
  bool get isSupported;
  String? get vaultDirectoryPath;
  String? get vaultFilePath;
  DateTime? get lastSavedAt;
  ValueNotifier<DateTime?> get lastSavedNotifier;

  String? testVaultDirectoryPathOverride;
  String? testLegacyPrefsFilePathOverride;
  void resetForTesting();

  Future<void> ensureRestoredToPrefs();
  void scheduleMirror();
  Future<void> flushNow();
}
