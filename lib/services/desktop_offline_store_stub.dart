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
  void resetForTesting() {}

  @override
  bool get isSupported => false;

  @override
  String? get vaultDirectoryPath => null;

  @override
  String? get vaultFilePath => null;

  @override
  DateTime? get lastSavedAt => null;

  @override
  Future<void> ensureRestoredToPrefs() async {}

  @override
  void scheduleMirror() {}

  @override
  Future<void> flushNow() async {}
}
