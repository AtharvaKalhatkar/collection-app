import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show ValueNotifier, debugPrint, kIsWeb;
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:shared_preferences/shared_preferences.dart';

import 'desktop_offline_store.dart';
import 'storage_service.dart';

const String desktopVaultFileName = 'purva_erp_vault.json';
const String desktopVaultBackupFileName = 'purva_erp_vault.json.bak';

/// Atomic desktop disk vault + legacy Windows path migrator.
///
/// Mirrors every [SharedPreferences] key cleanly into a crash-safe JSON vault
/// (`purva_erp_vault.json` + `.bak`) on Windows/Linux/macOS desktop storage so
/// bills, stock, ledgers, settings, and offline sync queues survive restarts,
/// reinstalls, and power cuts even without internet.
class DesktopOfflineStore extends DesktopOfflineStoreBase {
  DesktopOfflineStore._();
  static final DesktopOfflineStore instance = DesktopOfflineStore._();

  @override
  final ValueNotifier<DateTime?> lastSavedNotifier = ValueNotifier<DateTime?>(
    null,
  );

  Timer? _debounceTimer;
  Future<void>? _restoreFuture;
  Future<void>? _activeWriteFuture;
  bool _writeAgainRequested = false;

  static bool get _isFlutterTestEnvironment {
    if (const bool.fromEnvironment('FLUTTER_TEST')) return true;
    try {
      return WidgetsBinding.instance.runtimeType.toString().contains(
        'TestWidgetsFlutterBinding',
      );
    } catch (_) {
      return false;
    }
  }

  @override
  bool get isSupported {
    if (testVaultDirectoryPathOverride != null) return true;
    if (kIsWeb || _isFlutterTestEnvironment) return false;
    return Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  }

  Directory? _resolveVaultDirectory() {
    final overridePath = testVaultDirectoryPathOverride;
    if (overridePath != null && overridePath.trim().isNotEmpty) {
      return Directory(overridePath);
    }
    if (!isSupported) return null;
    if (Platform.isWindows) {
      final base =
          Platform.environment['APPDATA'] ??
          Platform.environment['LOCALAPPDATA'] ??
          Platform.environment['USERPROFILE'];
      if (base != null && base.trim().isNotEmpty) {
        return Directory(
          '${base.trim()}${Platform.pathSeparator}Purva Enterprises'
          '${Platform.pathSeparator}Purva Enterprises ERP'
          '${Platform.pathSeparator}offline_vault',
        );
      }
    } else if (Platform.isMacOS) {
      final home = Platform.environment['HOME'];
      if (home != null && home.trim().isNotEmpty) {
        return Directory(
          '${home.trim()}/Library/Application Support/Purva Enterprises ERP/offline_vault',
        );
      }
    } else {
      final home = Platform.environment['HOME'];
      if (home != null && home.trim().isNotEmpty) {
        return Directory(
          '${home.trim()}/.local/share/PurvaEnterprisesERP/offline_vault',
        );
      }
    }
    return Directory(
      '${Directory.current.path}${Platform.pathSeparator}offline_vault',
    );
  }

  File? _legacyWindowsPrefsFile() {
    final overridePath = testLegacyPrefsFilePathOverride;
    if (overridePath != null && overridePath.trim().isNotEmpty) {
      return File(overridePath);
    }
    if (!isSupported || !Platform.isWindows) return null;
    final appData = Platform.environment['APPDATA'];
    if (appData == null || appData.trim().isEmpty) return null;
    return File(
      '${appData.trim()}${Platform.pathSeparator}com.distributor'
      '${Platform.pathSeparator}Purva & Manas ERP'
      '${Platform.pathSeparator}shared_preferences.json',
    );
  }

  @override
  String? get vaultDirectoryPath => _resolveVaultDirectory()?.path;

  @override
  String? get vaultFilePath {
    final dir = _resolveVaultDirectory();
    if (dir == null) return null;
    return '${dir.path}${Platform.pathSeparator}$desktopVaultFileName';
  }

  @override
  DateTime? get lastSavedAt => lastSavedNotifier.value;

  @override
  void resetForTesting() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _restoreFuture = null;
    _activeWriteFuture = null;
    _writeAgainRequested = false;
    lastSavedNotifier.value = null;
  }

  @override
  Future<void> ensureRestoredToPrefs() {
    if (!isSupported) return Future.value();
    return _restoreFuture ??= _performRestoreIfNeeded();
  }

  static bool _prefsHasExistingData(SharedPreferences prefs) {
    return (prefs.getBool('app_sample_data_initialized_v1') ?? false) ||
        prefs.containsKey('app_routes_v1') ||
        prefs.containsKey('app_sales_bills_v1') ||
        prefs.containsKey('app_purchase_bills_v1') ||
        prefs.containsKey('app_collections_v1') ||
        prefs.containsKey('app_pending_bills_v1') ||
        prefs.containsKey('app_custom_products_v1');
  }

  Future<void> _performRestoreIfNeeded() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_prefsHasExistingData(prefs)) {
        // Ensure a vault snapshot exists for existing local data.
        final vaultFile = vaultFilePath != null ? File(vaultFilePath!) : null;
        if (vaultFile != null && !vaultFile.existsSync()) {
          await flushNow();
        }
        return;
      }

      final dir = _resolveVaultDirectory();
      if (dir != null) {
        final primary = File(
          '${dir.path}${Platform.pathSeparator}$desktopVaultFileName',
        );
        final backup = File(
          '${dir.path}${Platform.pathSeparator}$desktopVaultBackupFileName',
        );
        if (await _tryRestoreVaultFile(primary, prefs)) {
          await flushNow();
          return;
        }
        if (await _tryRestoreVaultFile(backup, prefs)) {
          await flushNow();
          return;
        }
      }

      final legacy = _legacyWindowsPrefsFile();
      if (legacy != null && await legacy.exists()) {
        if (await _tryRestoreLegacySharedPrefsFile(legacy, prefs)) {
          await flushNow();
        }
      }
    } catch (e) {
      debugPrint('DesktopOfflineStore restore notice: $e');
    }
  }

  Future<bool> _tryRestoreVaultFile(File file, SharedPreferences prefs) async {
    try {
      if (!await file.exists()) return false;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return false;
      final count = await StorageService.restoreTypedEntriesFromJsonString(
        raw,
        prefs,
      );
      return count > 0;
    } catch (e) {
      debugPrint('DesktopOfflineStore vault read notice (${file.path}): $e');
      return false;
    }
  }

  Future<bool> _tryRestoreLegacySharedPrefsFile(
    File file,
    SharedPreferences prefs,
  ) async {
    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return false;
      final count = await StorageService.restoreLegacySharedPrefsMapJson(
        raw,
        prefs,
      );
      return count > 0;
    } catch (e) {
      debugPrint('DesktopOfflineStore legacy migration notice: $e');
      return false;
    }
  }

  @override
  void scheduleMirror() {
    if (!isSupported) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 300), () {
      flushNow();
    });
  }

  @override
  Future<void> flushNow() async {
    if (!isSupported) return;
    _debounceTimer?.cancel();
    if (_activeWriteFuture != null) {
      _writeAgainRequested = true;
      await _activeWriteFuture;
      return;
    }

    final completer = Completer<void>();
    _activeWriteFuture = completer.future;
    try {
      while (true) {
        _writeAgainRequested = false;
        await _writeVaultOnce();
        if (!_writeAgainRequested) break;
      }
    } finally {
      _activeWriteFuture = null;
      if (!completer.isCompleted) completer.complete();
    }
  }

  Future<void> _writeVaultOnce() async {
    final dir = _resolveVaultDirectory();
    if (dir == null) return;
    try {
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final prefs = await SharedPreferences.getInstance();
      final payload = StorageService.encodeTypedVaultFromPrefs(prefs);
      final primary = File(
        '${dir.path}${Platform.pathSeparator}$desktopVaultFileName',
      );
      final temp = File(
        '${dir.path}${Platform.pathSeparator}$desktopVaultFileName.tmp',
      );
      final backup = File(
        '${dir.path}${Platform.pathSeparator}$desktopVaultBackupFileName',
      );
      await temp.writeAsString(payload, flush: true);
      if (await primary.exists()) {
        try {
          await primary.copy(backup.path);
        } catch (_) {}
      }
      await temp.rename(primary.path);
      lastSavedNotifier.value = DateTime.now();
    } catch (e) {
      debugPrint('DesktopOfflineStore flush notice: $e');
    }
  }
}
