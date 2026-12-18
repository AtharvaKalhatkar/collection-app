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
  String? get backupRootDirectoryPath;
  String? get customBackupDirectoryPath;
  String? get billsArchiveDirectoryPath;
  String? get tallyBackupsDirectoryPath;
  String? get latestAutoBackupFilePath;
  DateTime? get lastSavedAt;
  DateTime? get lastAutoBackupAt;
  int get archivedBillsCount;
  ValueNotifier<DateTime?> get lastSavedNotifier;
  ValueNotifier<DateTime?> get lastAutoBackupNotifier;

  String? testVaultDirectoryPathOverride;
  String? testLegacyPrefsFilePathOverride;
  void resetForTesting();

  Future<void> ensureRestoredToPrefs();
  void scheduleMirror();
  Future<void> flushNow();
  Future<void> setCustomBackupDirectoryPath(String? path);
  Future<String?> createManualTallyBackupNow({bool forceSnapshot = true});
  Future<void> archiveBillsNow({
    List<dynamic>? salesBills,
    List<dynamic>? purchaseBills,
  });
}
