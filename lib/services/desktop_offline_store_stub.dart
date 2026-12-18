import 'package:flutter/foundation.dart' show ValueNotifier;

import 'desktop_offline_store.dart';

class DesktopOfflineStore extends DesktopOfflineStoreBase {
  DesktopOfflineStore._();
  static final DesktopOfflineStore instance = DesktopOfflineStore._();

  @override
  final ValueNotifier<DateTime?> lastSavedNotifier = ValueNotifier<DateTime?>(
    null,
  );

  @override
  final ValueNotifier<DateTime?> lastAutoBackupNotifier =
      ValueNotifier<DateTime?>(null);

  @override
  void resetForTesting() {}

  @override
  bool get isSupported => false;

  @override
  String? get vaultDirectoryPath => null;

  @override
  String? get vaultFilePath => null;

  @override
  String? get backupRootDirectoryPath => null;

  @override
  String? get customBackupDirectoryPath => null;

  @override
  String? get billsArchiveDirectoryPath => null;

  @override
  String? get tallyBackupsDirectoryPath => null;

  @override
  String? get latestAutoBackupFilePath => null;

  @override
  DateTime? get lastSavedAt => null;

  @override
  DateTime? get lastAutoBackupAt => null;

  @override
  int get archivedBillsCount => 0;

  @override
  Future<void> ensureRestoredToPrefs() async {}

  @override
  void scheduleMirror() {}

  @override
  Future<void> flushNow() async {}

  @override
  Future<void> setCustomBackupDirectoryPath(String? path) async {}

  @override
  Future<String?> createManualTallyBackupNow({
    bool forceSnapshot = true,
  }) async => null;

  @override
  Future<void> archiveBillsNow({
    List<dynamic>? salesBills,
    List<dynamic>? purchaseBills,
  }) async {}
}
