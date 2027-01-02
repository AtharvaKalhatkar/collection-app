import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show ValueNotifier, debugPrint, kIsWeb;
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/erp_billing_models.dart';
import 'desktop_offline_store.dart';
import 'sales_invoice_pdf_service.dart';
import 'storage_service.dart';

const String desktopVaultFileName = 'purva_erp_vault.json';
const String desktopVaultBackupFileName = 'purva_erp_vault.json.bak';
const String desktopCustomBackupDirPrefsKey = 'desktop_custom_backup_dir_v1';
const String desktopLatestBackupFileName = 'PurvaERP_LatestBackup.json';

/// Atomic desktop disk vault, Year/Month/Invoice-wise bill archiver, and
/// Tally-style automatic daily/snapshot backup engine.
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

  Timer? _debounceTimer;
  Timer? _archiveDebounceTimer;
  Future<void>? _restoreFuture;
  Future<void>? _activeWriteFuture;
  bool _writeAgainRequested = false;
  Future<void>? _activeArchiveFuture;
  bool _archiveAgainRequested = false;

  String? _customBackupDirPath;
  DateTime? _lastSnapshotAt;
  final Map<String, String> _archivedJsonByKey = <String, String>{};
  int _archivedBillsCount = 0;

  static const List<String> _monthFolderNames = <String>[
    '01-January',
    '02-February',
    '03-March',
    '04-April',
    '05-May',
    '06-June',
    '07-July',
    '08-August',
    '09-September',
    '10-October',
    '11-November',
    '12-December',
  ];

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

  Directory? _resolveDefaultBackupRootDirectory() {
    final overridePath = testVaultDirectoryPathOverride;
    if (overridePath != null && overridePath.trim().isNotEmpty) {
      return Directory(overridePath);
    }
    if (!isSupported) return null;
    if (Platform.isWindows) {
      final userProfile = Platform.environment['USERPROFILE'];
      if (userProfile != null && userProfile.trim().isNotEmpty) {
        return Directory(
          '${userProfile.trim()}${Platform.pathSeparator}Documents'
          '${Platform.pathSeparator}Purva Enterprises ERP',
        );
      }
      final vaultDir = _resolveVaultDirectory();
      return vaultDir?.parent;
    }
    final home = Platform.environment['HOME'];
    if (home != null && home.trim().isNotEmpty) {
      return Directory(
        '${home.trim()}${Platform.pathSeparator}Documents'
        '${Platform.pathSeparator}Purva Enterprises ERP',
      );
    }
    return _resolveVaultDirectory();
  }

  Directory? _resolveBackupRootDirectory() {
    if (!isSupported) return null;
    final custom = _customBackupDirPath?.trim();
    if (custom != null && custom.isNotEmpty) {
      return Directory(custom);
    }
    return _resolveDefaultBackupRootDirectory();
  }

  List<File> _legacyWindowsPrefsCandidates() {
    final overridePath = testLegacyPrefsFilePathOverride;
    if (overridePath != null && overridePath.trim().isNotEmpty) {
      return [File(overridePath)];
    }
    if (!isSupported || !Platform.isWindows) return const [];
    final appData = Platform.environment['APPDATA'];
    if (appData == null || appData.trim().isEmpty) return const [];
    final base = appData.trim();
    return [
      File(
        '$base${Platform.pathSeparator}Purva Enterprises'
        '${Platform.pathSeparator}PurvaEnterprises'
        '${Platform.pathSeparator}shared_preferences.json',
      ),
      File(
        '$base${Platform.pathSeparator}com.distributor'
        '${Platform.pathSeparator}Purva & Manas ERP'
        '${Platform.pathSeparator}shared_preferences.json',
      ),
      File(
        '$base${Platform.pathSeparator}com.distributor'
        '${Platform.pathSeparator}daily_collection_app'
        '${Platform.pathSeparator}shared_preferences.json',
      ),
      File(
        '$base${Platform.pathSeparator}com.example'
        '${Platform.pathSeparator}daily_collection_app'
        '${Platform.pathSeparator}shared_preferences.json',
      ),
    ];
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
  String? get customBackupDirectoryPath => _customBackupDirPath;

  @override
  String? get backupRootDirectoryPath => _resolveBackupRootDirectory()?.path;

  @override
  String? get billsArchiveDirectoryPath {
    final root = _resolveBackupRootDirectory();
    if (root == null) return null;
    return '${root.path}${Platform.pathSeparator}Bills';
  }

  @override
  String? get tallyBackupsDirectoryPath {
    final root = _resolveBackupRootDirectory();
    if (root == null) return null;
    return '${root.path}${Platform.pathSeparator}Backups';
  }

  @override
  String? get latestAutoBackupFilePath {
    final backupsDir = tallyBackupsDirectoryPath;
    if (backupsDir == null) return null;
    return '$backupsDir${Platform.pathSeparator}$desktopLatestBackupFileName';
  }

  @override
  DateTime? get lastSavedAt => lastSavedNotifier.value;

  @override
  DateTime? get lastAutoBackupAt => lastAutoBackupNotifier.value;

  @override
  int get archivedBillsCount => _archivedBillsCount;

  @override
  void resetForTesting() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _archiveDebounceTimer?.cancel();
    _archiveDebounceTimer = null;
    _restoreFuture = null;
    _activeWriteFuture = null;
    _writeAgainRequested = false;
    _activeArchiveFuture = null;
    _archiveAgainRequested = false;
    _customBackupDirPath = null;
    _lastSnapshotAt = null;
    _archivedJsonByKey.clear();
    _archivedBillsCount = 0;
    lastSavedNotifier.value = null;
    lastAutoBackupNotifier.value = null;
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

  void _syncCustomBackupDirFromPrefs(SharedPreferences prefs) {
    final raw = prefs.getString(desktopCustomBackupDirPrefsKey)?.trim();
    _customBackupDirPath = (raw != null && raw.isNotEmpty) ? raw : null;
  }

  Future<void> _backfillMissingKeyFromVault(
    File file,
    SharedPreferences prefs,
    String key,
  ) async {
    try {
      if (prefs.containsKey(key) || !await file.exists()) return;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final entries = decoded['entries'];
      if (entries is Map && entries[key] is Map) {
        final payload = entries[key] as Map;
        if (payload['t'] == 's' && payload['v'] is String) {
          await prefs.setString(key, payload['v'] as String);
        }
      }
    } catch (_) {}
  }

  Future<void> _performRestoreIfNeeded() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _syncCustomBackupDirFromPrefs(prefs);
      if (_prefsHasExistingData(prefs)) {
        final vaultFile = vaultFilePath != null ? File(vaultFilePath!) : null;
        // Backfill erp_settings_v1 if an EXE/build update created partial prefs
        // before flushing the offline vault so GSTIN/series never vanish.
        if (!prefs.containsKey('erp_settings_v1')) {
          if (vaultFile != null) {
            await _backfillMissingKeyFromVault(
              vaultFile,
              prefs,
              'erp_settings_v1',
            );
          }
          if (!prefs.containsKey('erp_settings_v1')) {
            for (final legacy in _legacyWindowsPrefsCandidates()) {
              if (!await legacy.exists()) continue;
              try {
                final decoded = jsonDecode(await legacy.readAsString());
                if (decoded is Map &&
                    decoded['flutter.erp_settings_v1'] is String) {
                  await prefs.setString(
                    'erp_settings_v1',
                    decoded['flutter.erp_settings_v1'] as String,
                  );
                  break;
                }
              } catch (_) {}
            }
          }
        }
        if (vaultFile != null && !vaultFile.existsSync()) {
          await flushNow();
        } else {
          // Ensure Bills folder and Tally-style Backups stay populated for existing data.
          unawaited(archiveBillsNow());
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
          _syncCustomBackupDirFromPrefs(prefs);
          await flushNow();
          unawaited(archiveBillsNow());
          return;
        }
        if (await _tryRestoreVaultFile(backup, prefs)) {
          _syncCustomBackupDirFromPrefs(prefs);
          await flushNow();
          unawaited(archiveBillsNow());
          return;
        }
      }

      for (final legacy in _legacyWindowsPrefsCandidates()) {
        if (await legacy.exists()) {
          if (await _tryRestoreLegacySharedPrefsFile(legacy, prefs)) {
            _syncCustomBackupDirFromPrefs(prefs);
            await flushNow();
            unawaited(archiveBillsNow());
            break;
          }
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
    _scheduleBillArchive();
  }

  void _scheduleBillArchive() {
    if (!isSupported) return;
    _archiveDebounceTimer?.cancel();
    _archiveDebounceTimer = Timer(const Duration(milliseconds: 700), () {
      archiveBillsNow();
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
        await _writeVaultOnce(forceSnapshot: false);
        if (!_writeAgainRequested) break;
      }
    } finally {
      _activeWriteFuture = null;
      if (!completer.isCompleted) completer.complete();
    }
  }

  @override
  Future<void> setCustomBackupDirectoryPath(String? path) async {
    final cleaned = path?.trim();
    final next = (cleaned != null && cleaned.isNotEmpty) ? cleaned : null;
    _customBackupDirPath = next;
    _archivedJsonByKey.clear();
    _lastSnapshotAt = null;
    final prefs = await SharedPreferences.getInstance();
    if (next == null) {
      await prefs.remove(desktopCustomBackupDirPrefsKey);
    } else {
      await prefs.setString(desktopCustomBackupDirPrefsKey, next);
    }
    if (isSupported) {
      await createManualTallyBackupNow(forceSnapshot: true);
    }
  }

  @override
  Future<String?> createManualTallyBackupNow({bool forceSnapshot = true}) async {
    if (!isSupported) return null;
    _debounceTimer?.cancel();
    await _writeVaultOnce(forceSnapshot: forceSnapshot);
    await archiveBillsNow();
    return tallyBackupsDirectoryPath;
  }

  @override
  Future<void> archiveBillsNow({
    List<dynamic>? salesBills,
    List<dynamic>? purchaseBills,
  }) async {
    if (!isSupported) return;
    _archiveDebounceTimer?.cancel();
    if (_activeArchiveFuture != null) {
      _archiveAgainRequested = true;
      await _activeArchiveFuture;
      return;
    }
    final completer = Completer<void>();
    _activeArchiveFuture = completer.future;
    try {
      while (true) {
        _archiveAgainRequested = false;
        await _archiveBillsOnce(
          salesBillsOverride: salesBills?.whereType<SalesBillModel>().toList(),
          purchaseBillsOverride: purchaseBills
              ?.whereType<PurchaseBillModel>()
              .toList(),
        );
        if (!_archiveAgainRequested) break;
      }
    } finally {
      _activeArchiveFuture = null;
      if (!completer.isCompleted) completer.complete();
    }
  }

  Future<void> _writeAtomicBytes(File target, List<int> bytes) async {
    if (!await target.parent.exists()) {
      await target.parent.create(recursive: true);
    }
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(target.path);
  }

  Future<void> _writeAtomicString(File target, String content) async {
    if (!await target.parent.exists()) {
      await target.parent.create(recursive: true);
    }
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsString(content, flush: true);
    await tmp.rename(target.path);
  }

  Future<void> _pruneOldFiles(Directory dir, int keepCount) async {
    try {
      if (!await dir.exists()) return;
      final files = <File>[];
      await for (final entity in dir.list()) {
        if (entity is File && entity.path.toLowerCase().endsWith('.json')) {
          files.add(entity);
        }
      }
      if (files.length <= keepCount) return;
      files.sort((a, b) => b.path.compareTo(a.path));
      for (int i = keepCount; i < files.length; i++) {
        try {
          await files[i].delete();
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<void> _writeVaultOnce({required bool forceSnapshot}) async {
    final dir = _resolveVaultDirectory();
    if (dir == null) return;
    try {
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final prefs = await SharedPreferences.getInstance();
      _syncCustomBackupDirFromPrefs(prefs);
      final payload = StorageService.encodeTypedVaultFromPrefs(prefs);
      final primary = File(
        '${dir.path}${Platform.pathSeparator}$desktopVaultFileName',
      );
      final backup = File(
        '${dir.path}${Platform.pathSeparator}$desktopVaultBackupFileName',
      );
      await _writeAtomicString(primary, payload);
      try {
        await primary.copy(backup.path);
      } catch (_) {}
      final now = DateTime.now();
      lastSavedNotifier.value = now;

      await _writeTallyStyleBackups(payload, now, forceSnapshot: forceSnapshot);
    } catch (e) {
      debugPrint('DesktopOfflineStore flush notice: $e');
    }
  }

  Future<void> _writeTallyStyleBackups(
    String payload,
    DateTime now, {
    required bool forceSnapshot,
  }) async {
    final root = _resolveBackupRootDirectory();
    if (root == null) return;
    try {
      final sep = Platform.pathSeparator;
      final backupsDir = Directory('${root.path}${sep}Backups');
      final latestFile = File('${backupsDir.path}$sep$desktopLatestBackupFileName');
      await _writeAtomicString(latestFile, payload);

      final dateStr = DateFormat('yyyy-MM-dd').format(now);
      final dailyDir = Directory('${backupsDir.path}${sep}Daily');
      final dailyFile = File('${dailyDir.path}${sep}PurvaERP_$dateStr.json');
      await _writeAtomicString(dailyFile, payload);
      await _pruneOldFiles(dailyDir, 90);

      final needSnapshot =
          forceSnapshot ||
          _lastSnapshotAt == null ||
          now.difference(_lastSnapshotAt!).inMinutes >= 30;
      if (needSnapshot) {
        final stamp = DateFormat('yyyyMMdd_HHmmss').format(now);
        final snapDir = Directory('${backupsDir.path}${sep}Snapshots');
        final snapFile = File('${snapDir.path}${sep}PurvaERP_$stamp.json');
        await _writeAtomicString(snapFile, payload);
        _lastSnapshotAt = now;
        await _pruneOldFiles(snapDir, 30);
      }

      lastAutoBackupNotifier.value = now;
    } catch (e) {
      debugPrint('DesktopOfflineStore Tally backup notice: $e');
    }
  }

  static String _sanitizeFileComponent(String raw, {String fallback = 'Bill'}) {
    final cleaned = raw
        .trim()
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]+'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r'^[.\s]+|[.\s]+$'), '');
    if (cleaned.isEmpty) return fallback;
    return cleaned.length > 80 ? cleaned.substring(0, 80).trim() : cleaned;
  }

  static String _firmTag(String firm) {
    final lower = firm.toLowerCase();
    if (lower.contains('purva')) return 'Purva';
    if (lower.contains('manas')) return 'Manas';
    return _sanitizeFileComponent(firm, fallback: 'Firm');
  }

  static String _monthFolder(DateTime date) {
    final m = date.month.clamp(1, 12);
    return _monthFolderNames[m - 1];
  }

  Future<void> _archiveBillsOnce({
    List<SalesBillModel>? salesBillsOverride,
    List<PurchaseBillModel>? purchaseBillsOverride,
  }) async {
    final root = _resolveBackupRootDirectory();
    if (root == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final salesBills = salesBillsOverride ?? _readSalesBillsFromPrefs(prefs);
      final purchaseBills =
          purchaseBillsOverride ?? _readPurchaseBillsFromPrefs(prefs);

      int archivedCount = 0;
      archivedCount += await _archiveBillGroup<SalesBillModel>(
        rootPath: root.path,
        categoryFolder: 'Bills',
        cachePrefix: 'sb',
        bills: salesBills,
        idOf: (b) => b.id,
        billNumberOf: (b) => b.billNumber,
        firmOf: (b) => b.firm,
        dateOf: (b) => b.billDate,
        toJsonOf: (b) => b.toJson(),
        generatePdfBytes: SalesInvoicePdfService.generateSalesInvoicePdfBytes,
      );
      archivedCount += await _archiveBillGroup<PurchaseBillModel>(
        rootPath: root.path,
        categoryFolder: 'Purchases',
        cachePrefix: 'pb',
        bills: purchaseBills,
        idOf: (b) => b.id,
        billNumberOf: (b) => b.billNumber,
        firmOf: (b) => b.firm,
        dateOf: (b) => b.purchaseDate,
        toJsonOf: (b) => b.toJson(),
        generatePdfBytes:
            SalesInvoicePdfService.generatePurchaseVoucherPdfBytes,
      );
      _archivedBillsCount = archivedCount;
    } catch (e) {
      debugPrint('DesktopOfflineStore bill archive notice: $e');
    }
  }

  Future<int> _archiveBillGroup<T>({
    required String rootPath,
    required String categoryFolder,
    required String cachePrefix,
    required List<T> bills,
    required String Function(T) idOf,
    required String Function(T) billNumberOf,
    required String Function(T) firmOf,
    required DateTime Function(T) dateOf,
    required Map<String, dynamic> Function(T) toJsonOf,
    required Future<List<int>> Function(T) generatePdfBytes,
  }) async {
    final sep = Platform.pathSeparator;
    final slugCounts = <String, int>{};
    for (final bill in bills) {
      final date = dateOf(bill);
      final id = idOf(bill);
      final key =
          '${date.year}/${_monthFolder(date)}/${_sanitizeFileComponent(billNumberOf(bill), fallback: id)} - ${_firmTag(firmOf(bill))}';
      slugCounts[key] = (slugCounts[key] ?? 0) + 1;
    }

    int count = 0;
    for (final bill in bills) {
      final id = idOf(bill);
      final date = dateOf(bill);
      final year = '${date.year}';
      final monthDir = _monthFolder(date);
      final invPart = _sanitizeFileComponent(billNumberOf(bill), fallback: id);
      final firmPart = _firmTag(firmOf(bill));
      final baseSlug = '$year/$monthDir/$invPart - $firmPart';
      final hasCollision = (slugCounts[baseSlug] ?? 0) > 1;
      final idTail = id.length > 6 ? id.substring(id.length - 6) : id;
      final fileStem = hasCollision
          ? '$invPart - $firmPart (${_sanitizeFileComponent(idTail)})'
          : '$invPart - $firmPart';

      final dirPath = '$rootPath$sep$categoryFolder$sep$year$sep$monthDir';
      final jsonFile = File('$dirPath$sep$fileStem.json');
      final pdfFile = File('$dirPath$sep$fileStem.pdf');

      final encodedJson = const JsonEncoder.withIndent(
        '  ',
      ).convert(toJsonOf(bill));
      final cacheKey = '$cachePrefix:$id:$dirPath$sep$fileStem';
      final changed = await _needsArchiveWrite(
        cacheKey: cacheKey,
        encodedJson: encodedJson,
        jsonFile: jsonFile,
        pdfFile: pdfFile,
      );
      if (changed) {
        await _writeAtomicString(jsonFile, encodedJson);
        try {
          final pdfBytes = await generatePdfBytes(bill);
          if (pdfBytes.isNotEmpty) {
            await _writeAtomicBytes(pdfFile, pdfBytes);
          }
        } catch (e) {
          debugPrint(
            '$categoryFolder PDF archive notice (${billNumberOf(bill)}): $e',
          );
        }
      }
      _archivedJsonByKey[cacheKey] = encodedJson;
      count++;
    }
    return count;
  }

  Future<bool> _needsArchiveWrite({
    required String cacheKey,
    required String encodedJson,
    required File jsonFile,
    required File pdfFile,
  }) async {
    final cached = _archivedJsonByKey[cacheKey];
    if (cached == encodedJson && jsonFile.existsSync() && pdfFile.existsSync()) {
      return false;
    }
    if (!jsonFile.existsSync() || !pdfFile.existsSync()) {
      return true;
    }
    try {
      final existing = await jsonFile.readAsString();
      return existing != encodedJson;
    } catch (_) {
      return true;
    }
  }

  List<SalesBillModel> _readSalesBillsFromPrefs(SharedPreferences prefs) {
    final raw = prefs.getStringList('app_sales_bills_v1') ?? const [];
    final out = <SalesBillModel>[];
    for (final item in raw) {
      try {
        out.add(
          SalesBillModel.fromJson(
            Map<String, dynamic>.from(jsonDecode(item) as Map),
          ),
        );
      } catch (_) {}
    }
    return out;
  }

  List<PurchaseBillModel> _readPurchaseBillsFromPrefs(SharedPreferences prefs) {
    final raw = prefs.getStringList('app_purchase_bills_v1') ?? const [];
    final out = <PurchaseBillModel>[];
    for (final item in raw) {
      try {
        out.add(
          PurchaseBillModel.fromJson(
            Map<String, dynamic>.from(jsonDecode(item) as Map),
          ),
        );
      } catch (_) {}
    }
    return out;
  }
}
