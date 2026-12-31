import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'desktop_offline_store.dart';
import '../models/route_model.dart';
import '../models/shop_model.dart';
import '../models/collection_model.dart';
import '../models/pending_bill_model.dart';
import '../models/order_model.dart';
import '../models/erp_billing_models.dart';
import '../models/erp_settings_model.dart';
import '../models/cash_handover_model.dart';
import '../models/vehicle_collection_model.dart';
import '../models/debit_credit_note.dart';
import '../models/purchase_order_model.dart';
import '../models/location_timeline_entry.dart';
import '../models/outlet_advance_deduction.dart';

class StorageService {
  static const businessJournalKey = 'business_transaction_journal_v1';
  static bool businessTransactionActive = false;
  Map<String, Object?>? _inMemoryTxSnapshot;

  Future<void> _restoreFromValueMap(
    SharedPreferences prefs,
    Map<String, dynamic> values, {
    Map<String, Object?>? unchangedBaseline,
  }) async {
    bool same(Object? a, Object? b) =>
        a == b || (a is List && b is List && listEquals(a, b));
    for (final entry in values.entries) {
      final value = entry.value;
      final current = prefs.get(entry.key);
      // Changed keys must be written even if SharedPreferences' memory cache
      // already has that value: an earlier platform write may have failed.
      if (unchangedBaseline != null &&
          unchangedBaseline.containsKey(entry.key) &&
          same(unchangedBaseline[entry.key], value) &&
          same(current, value)) {
        continue;
      }
      final bool ok;
      if (value == null) {
        ok = await prefs.remove(entry.key);
      } else if (value is String) {
        ok = await prefs.setString(entry.key, value);
      } else if (value is List) {
        ok = await prefs.setStringList(
          entry.key,
          value.map((e) => e.toString()).toList(),
        );
      } else if (value is bool) {
        ok = await prefs.setBool(entry.key, value);
      } else if (value is int) {
        ok = await prefs.setInt(entry.key, value);
      } else if (value is double) {
        ok = await prefs.setDouble(entry.key, value);
      } else {
        throw StateError('Invalid transaction journal entry: ${entry.key}');
      }
      if (!ok) {
        throw StateError('Could not restore saved transaction: ${entry.key}');
      }
    }
  }

  Future<void> beginBusinessTransaction(Set<String> keys) async {
    final prefs = await SharedPreferences.getInstance();
    final values = {for (final key in keys) key: prefs.get(key)};
    _inMemoryTxSnapshot = values;
    if (!kIsWeb) {
      try {
        final ok = await prefs.setString(
          businessJournalKey,
          jsonEncode(values),
        );
        if (!ok) {
          // Quota tight: remove stale journal & rely on in-memory snapshot.
          await prefs.remove(businessJournalKey);
        }
      } catch (e) {
        debugPrint('Business journal localStorage fallback notice: $e');
        try {
          await prefs.remove(businessJournalKey);
        } catch (_) {}
      }
    }
    businessTransactionActive = true;
  }

  /// One durable post-image is the commit point. Startup replays it if any
  /// subsequent individual preference write is interrupted.
  Future<void> commitBusinessTransaction(Map<String, Object?> values) async {
    final prefs = await SharedPreferences.getInstance();
    if (kIsWeb) {
      // On Web PWA (5MB localStorage limit), writing a duplicate full-DB journal
      // key throws QuotaExceededError on every action. Write only changed keys directly
      // using the in-memory baseline captured in beginBusinessTransaction.
      await _restoreFromValueMap(
        prefs,
        values,
        unchangedBaseline: _inMemoryTxSnapshot,
      );
      _inMemoryTxSnapshot = null;
      businessTransactionActive = false;
      _afterLocalWrite();
      return;
    }
    var journalWritten = false;
    try {
      journalWritten = await prefs.setString(
        businessJournalKey,
        jsonEncode(values),
      );
    } catch (e) {
      debugPrint('Business commit journal localStorage notice: $e');
      try {
        await prefs.remove(businessJournalKey);
      } catch (_) {}
    }
    if (!journalWritten) {
      await _restoreFromValueMap(
        prefs,
        values,
        unchangedBaseline: _inMemoryTxSnapshot,
      );
      try {
        await prefs.remove(businessJournalKey);
      } catch (_) {}
      _inMemoryTxSnapshot = null;
      businessTransactionActive = false;
      _afterLocalWrite();
      await flushDesktopVaultNow();
      return;
    }
    await recoverBusinessTransaction(committing: true);
    _inMemoryTxSnapshot = null;
    await flushDesktopVaultNow();
  }

  Future<void> recoverBusinessTransaction({bool committing = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(businessJournalKey);
    if (raw == null) {
      if (_inMemoryTxSnapshot != null) {
        await _restoreFromValueMap(prefs, _inMemoryTxSnapshot!);
        _inMemoryTxSnapshot = null;
        businessTransactionActive = false;
        _afterLocalWrite();
      }
      return;
    }
    final values = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    await _restoreFromValueMap(
      prefs,
      values,
      unchangedBaseline: committing ? _inMemoryTxSnapshot : null,
    );
    if (!await prefs.remove(businessJournalKey)) {
      throw StateError('Could not finish saving transaction.');
    }
    _inMemoryTxSnapshot = null;
    businessTransactionActive = false;
    _afterLocalWrite();
  }

  static const String _keyRoutes = 'app_routes_v1';
  static const String _keyShops = 'app_shops_v1';
  static const String _keyCollections = 'app_collections_v1';
  static const String _keyPendingBills = 'app_pending_bills_v1';
  static const String _keySalesOrders = 'app_sales_orders_v1';
  static const String _keyCustomProducts = 'app_custom_products_v1';
  static const String _keyPurchaseBills = 'app_purchase_bills_v1';
  static const String _keySalesBills = 'app_sales_bills_v1';
  static const String _keyCreditNotes = 'app_credit_notes_v1';
  static const String _keyDebitNotes = 'app_debit_notes_v1';
  static const String _keyPurchaseOrders = 'app_purchase_orders_v1';
  static const String _keyPoThresholds = 'app_po_thresholds_v1';
  static const String _keyDeliveryDispatches = 'app_delivery_dispatches_v1';
  static const String _keyBusinesses = 'app_businesses_v1';
  static const String _keySalesman = 'app_salesman_name_v1';
  static const String _keySalesmanPhone = 'app_salesman_phone_v1';
  static const String _keySalesmanRole = 'app_salesman_role_v1';
  static const String _keyInitialized = 'app_sample_data_initialized_v1';
  static const String _keyDeletedBillIds = 'deleted_bill_ids_v1';
  static const String _keyDeletedCollectionIds = 'deleted_collection_ids_v1';
  static const String _keyDeletedShopIds = 'deleted_shop_ids_v1';
  static const String _keyDeletedRouteIds = 'deleted_route_ids_v1';
  static const String _keyDeletedCreditNoteIds = 'deleted_credit_note_ids_v1';
  static const String _keyDeletedDebitNoteIds = 'deleted_debit_note_ids_v1';
  static const String _keyDirtyCreditNotes = 'dirty_credit_note_ids_v1';
  static const String _keyDirtyDebitNotes = 'dirty_debit_note_ids_v1';
  static const String _keyCashHandovers = 'app_cash_handovers_v1';
  static const String _keyVehicleCollections = 'app_vehicle_collections_v1';
  static const String _keyVehicles = 'app_managed_vehicles_v1';
  static const String _keyEmployees = 'app_managed_employees_v1';
  static const String _keyPurchaseParties = 'app_purchase_parties_v1';
  static const String _keyTallyLedgers = 'app_tally_ledgers_v1';
  static const String _keyLocationTimeline = 'app_location_timeline_v1';
  static const String _keyEnglishNameAliases = 'app_english_name_aliases_v1';
  static const String _keyOutletTaxDetails = 'app_outlet_tax_details_v1';
  static const String _keyCompanySchemes = 'app_company_schemes_v1';
  static const String _keyLegacyOrderStock = 'app_legacy_order_stock_v1';
  static const String _keyProductSchemes = 'app_product_schemes_v1';
  static const String _keyForceSaleRules = 'app_force_sale_rules_v1';
  static const String _keyComboRules = 'app_combo_rules_v1';
  static const String _keyOutletAdvanceDeductions =
      'app_outlet_advance_deductions_v1';
  static const String _keyErpSettings = 'erp_settings_v1';
  static const String _keyTxResetEpoch = 'tx_reset_epoch_v1';
  static const String offlineVaultFormat = 'purva_erp_offline_vault_v1';

  bool get isDesktopVaultActive => desktopOfflineStore.isSupported;
  String? get desktopVaultFilePath => desktopOfflineStore.vaultFilePath;
  String? get desktopBackupRootDirectoryPath =>
      desktopOfflineStore.backupRootDirectoryPath;
  String? get desktopCustomBackupDirectoryPath =>
      desktopOfflineStore.customBackupDirectoryPath;
  String? get desktopBillsArchiveDirectoryPath =>
      desktopOfflineStore.billsArchiveDirectoryPath;
  String? get desktopTallyBackupsDirectoryPath =>
      desktopOfflineStore.tallyBackupsDirectoryPath;
  DateTime? get lastDesktopVaultSavedAt => desktopOfflineStore.lastSavedAt;
  DateTime? get lastDesktopAutoBackupAt => desktopOfflineStore.lastAutoBackupAt;
  int get desktopArchivedBillsCount => desktopOfflineStore.archivedBillsCount;

  Future<void> ensureDesktopVaultRestored() =>
      desktopOfflineStore.ensureRestoredToPrefs();

  Future<void> flushDesktopVaultNow() async {
    if (businessTransactionActive) return;
    await desktopOfflineStore.flushNow();
    await desktopOfflineStore.archiveBillsNow();
  }

  Future<void> setDesktopCustomBackupDirectoryPath(String? path) =>
      desktopOfflineStore.setCustomBackupDirectoryPath(path);

  Future<String?> createManualDesktopTallyBackupNow() =>
      desktopOfflineStore.createManualTallyBackupNow(forceSnapshot: true);

  void _afterLocalWrite() {
    if (businessTransactionActive) return;
    desktopOfflineStore.scheduleMirror();
  }

  /// Encodes all persisted [SharedPreferences] keys using typed wrappers so
  /// strings, string lists, bools, ints, and doubles round-trip losslessly.
  static String encodeTypedVaultFromPrefs(SharedPreferences prefs) {
    final entries = <String, dynamic>{};
    final keys = prefs.getKeys().toList()..sort();
    for (final key in keys) {
      if (key == 'latest_backup_snapshot_v1' ||
          key == businessJournalKey ||
          key == 'current_logged_in_user_id_v1' ||
          key == 'backup_restore_paused_v1')
        continue;
      final val = prefs.get(key);
      if (val is String) {
        entries[key] = {'t': 's', 'v': val};
      } else if (val is List) {
        entries[key] = {'t': 'l', 'v': val.map((e) => e.toString()).toList()};
      } else if (val is bool) {
        entries[key] = {'t': 'b', 'v': val};
      } else if (val is int) {
        entries[key] = {'t': 'i', 'v': val};
      } else if (val is double) {
        entries[key] = {'t': 'd', 'v': val};
      }
    }
    return jsonEncode({
      'format': offlineVaultFormat,
      'updatedAt': DateTime.now().toIso8601String(),
      'entryCount': entries.length,
      'entries': entries,
    });
  }

  /// Restores a [offlineVaultFormat] JSON payload into [prefs].
  static void validateTypedVault(dynamic decoded) {
    if (decoded is! Map ||
        decoded['format'] != offlineVaultFormat ||
        decoded['entries'] is! Map ||
        (decoded['entries'] as Map).isEmpty) {
      throw const FormatException('Choose a valid Purva ERP data backup.');
    }
    final entries = decoded['entries'] as Map;
    if (decoded['entryCount'] != entries.length) {
      throw const FormatException('Backup record count does not match.');
    }
    for (final e in entries.entries) {
      final p = e.value;
      if (e.key is! String || (e.key as String).isEmpty || p is! Map) {
        throw const FormatException('Invalid backup entry.');
      }
      final v = p['v'];
      final valid = switch (p['t']) {
        's' => v is String,
        'l' => v is List && v.every((x) => x is String),
        'b' => v is bool,
        'i' => v is int,
        'd' => v is num && v.isFinite,
        _ => false,
      };
      if (!valid) throw FormatException('Invalid saved value: ${e.key}');
    }
    // Validate core business records before any local data is removed.
    final validators = <String, Function(Map<String, dynamic>)>{
      _keyRoutes: RouteModel.fromJson,
      _keyShops: ShopModel.fromJson,
      _keyCollections: CollectionModel.fromJson,
      _keyPendingBills: PendingBillModel.fromJson,
      _keySalesBills: SalesBillModel.fromJson,
      _keyPurchaseBills: PurchaseBillModel.fromJson,
      _keySalesOrders: SalesOrderModel.fromJson,
      _keyCustomProducts: CatalogProduct.fromJson,
      _keyDeliveryDispatches: DeliveryDispatchModel.fromJson,
      _keyCashHandovers: CashHandoverModel.fromJson,
      _keyVehicleCollections: VehicleCollectionModel.fromJson,
      _keyPurchaseParties: PurchasePartyModel.fromJson,
      _keyTallyLedgers: TallyLedgerModel.fromJson,
      _keyCreditNotes: DebitCreditNoteModel.fromJson,
      _keyDebitNotes: DebitCreditNoteModel.fromJson,
      _keyPurchaseOrders: PurchaseOrderModel.fromJson,
      _keyOutletAdvanceDeductions: OutletAdvanceDeduction.fromJson,
    };
    for (final validator in validators.entries) {
      final entry = entries[validator.key];
      if (entry == null) continue;
      if (entry['t'] != 'l')
        throw FormatException('Invalid record list: ${validator.key}');
      for (final record in entry['v'] as List) {
        validator.value(
          Map<String, dynamic>.from(jsonDecode(record as String) as Map),
        );
      }
    }
  }

  static Future<int> restoreTypedEntriesFromJsonString(
    String rawJson,
    SharedPreferences prefs,
  ) async {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map) {
      throw const FormatException(
        'Backup file does not contain a JSON object.',
      );
    }
    final rawEntries = decoded['entries'];
    if (rawEntries is! Map) {
      throw const FormatException('Backup file is missing "entries" data.');
    }
    var restored = 0;
    for (final item in rawEntries.entries) {
      final key = item.key.toString().trim();
      final payload = item.value;
      if (key.isEmpty || payload is! Map) continue;
      final type = payload['t']?.toString();
      final val = payload['v'];
      bool ok = false;
      switch (type) {
        case 's':
          if (val is String) ok = await prefs.setString(key, val);
          break;
        case 'l':
          if (val is List) {
            ok = await prefs.setStringList(
              key,
              val.map((e) => e.toString()).toList(),
            );
          }
          break;
        case 'b':
          if (val is bool) ok = await prefs.setBool(key, val);
          break;
        case 'i':
          if (val is num) ok = await prefs.setInt(key, val.toInt());
          break;
        case 'd':
          if (val is num) ok = await prefs.setDouble(key, val.toDouble());
          break;
      }
      if (!ok)
        throw StateError(
          'Could not restore $key. Original data will be retained.',
        );
      restored++;
    }
    return restored;
  }

  /// Migrates an existing `shared_preferences.json` JSON map (including keys
  /// prefixed with `flutter.`) into [prefs].
  static Future<int> restoreLegacySharedPrefsMapJson(
    String rawJson,
    SharedPreferences prefs,
  ) async {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map) return 0;
    var restored = 0;
    for (final entry in decoded.entries) {
      final rawKey = entry.key.toString();
      final key = rawKey.startsWith('flutter.')
          ? rawKey.substring('flutter.'.length)
          : rawKey;
      final val = entry.value;
      if (key.trim().isEmpty) continue;
      var ok = false;
      if (val is String) {
        ok = await prefs.setString(key, val);
      } else if (val is bool) {
        ok = await prefs.setBool(key, val);
      } else if (val is int) {
        ok = await prefs.setInt(key, val);
      } else if (val is double) {
        ok = await prefs.setDouble(key, val);
      } else if (val is List) {
        ok = await prefs.setStringList(
          key,
          val.map((e) => e.toString()).toList(),
        );
      }
      if (ok) restored++;
    }
    return restored;
  }

  Future<Uint8List> exportOfflineVaultJsonBytes() async {
    final prefs = await SharedPreferences.getInstance();
    await flushDesktopVaultNow();
    final jsonStr = encodeTypedVaultFromPrefs(prefs);
    return Uint8List.fromList(utf8.encode(jsonStr));
  }

  Future<
    ({
      int restoredKeys,
      int salesBills,
      int purchaseBills,
      int orders,
      int collections,
      int pendingBills,
      int products,
    })
  >
  restoreOfflineVaultJsonBytes(Uint8List bytes) async {
    final raw = utf8.decode(bytes);
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Selected file is not a valid JSON backup.');
    }
    final prefs = await SharedPreferences.getInstance();
    var restored = 0;
    if (decoded['entries'] is Map) {
      validateTypedVault(decoded);
      final before = {for (final key in prefs.getKeys()) key: prefs.get(key)};
      try {
        if (!await prefs.clear())
          throw StateError('Could not prepare local restore.');
        restored = await restoreTypedEntriesFromJsonString(raw, prefs);
        // A backup must not switch the identity of the logged-in administrator.
        await prefs.remove('current_logged_in_user_id_v1');
        final session = before['current_logged_in_user_id_v1'];
        if (session is String)
          await prefs.setString('current_logged_in_user_id_v1', session);
        await prefs.remove(businessJournalKey);
        await prefs.setBool(_keyInitialized, true);
        await prefs.setBool('backup_restore_paused_v1', true);
      } catch (_) {
        await prefs.clear();
        await _restoreFromValueMap(prefs, before);
        rethrow;
      }
    } else if (decoded['routes'] is List ||
        decoded['shops'] is List ||
        decoded['collections'] is List ||
        decoded['pendingBills'] is List) {
      throw const FormatException(
        'This is an old partial snapshot. It cannot replace the full ERP database. Choose a full data backup (.json or .zip).',
      );
    } else {
      throw const FormatException(
        'Unrecognized backup format. Please pick a Purva ERP Offline Backup (.json) file.',
      );
    }

    await flushDesktopVaultNow();
    return (
      restoredKeys: restored,
      salesBills: (prefs.getStringList(_keySalesBills) ?? const []).length,
      purchaseBills:
          (prefs.getStringList(_keyPurchaseBills) ?? const []).length,
      orders: (prefs.getStringList(_keySalesOrders) ?? const []).length,
      collections: (prefs.getStringList(_keyCollections) ?? const []).length,
      pendingBills: (prefs.getStringList(_keyPendingBills) ?? const []).length,
      products: (prefs.getStringList(_keyCustomProducts) ?? const []).length,
    );
  }

  Future<ErpSettings> loadErpSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_keyErpSettings);
      if (raw == null || raw.trim().isEmpty) return ErpSettings.defaults;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return ErpSettings.defaults;
      return ErpSettings.fromJson(Map<String, dynamic>.from(decoded));
    } catch (e) {
      debugPrint('LocalStorage ERP settings load notice: $e');
      return ErpSettings.defaults;
    }
  }

  Future<void> saveErpSettings(ErpSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = await prefs.setString(_keyErpSettings, jsonEncode(settings.toJson()));
    if (!saved) {
      throw StateError('Invoice settings could not be stored on this device.');
    }
    _afterLocalWrite();
  }

  Future<Map<String, String>> loadEnglishNameAliases() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyEnglishNameAliases);
    if (raw == null || raw.trim().isEmpty) return {};
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('English name aliases must be a JSON map.');
    }
    return {
      for (final entry in decoded.entries)
        if (entry.key is String && entry.value is String)
          entry.key as String: entry.value as String,
    };
  }

  Future<void> saveEnglishNameAliases(Map<String, String> aliases) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = await prefs.setString(
      _keyEnglishNameAliases,
      jsonEncode(aliases),
    );
    if (!saved) {
      throw StateError('Failed to save English name aliases locally.');
    }
    _afterLocalWrite();
  }

  Future<Map<String, Map<String, dynamic>>> loadOutletTaxDetails() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_keyOutletTaxDetails);
      if (raw == null || raw.trim().isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final result = <String, Map<String, dynamic>>{};
      for (final entry in decoded.entries) {
        if (entry.key is String && entry.value is Map) {
          result[entry.key as String] = Map<String, dynamic>.from(
            entry.value as Map,
          );
        }
      }
      return result;
    } catch (e) {
      debugPrint('LocalStorage outlet tax details load notice: $e');
      return {};
    }
  }

  Future<void> saveOutletTaxDetails(
    Map<String, Map<String, dynamic>> details,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyOutletTaxDetails, jsonEncode(details));
      _afterLocalWrite();
    } catch (e) {
      debugPrint('LocalStorage outlet tax details save notice: $e');
    }
  }

  Future<bool> isFirstLaunch() async {
    final prefs = await SharedPreferences.getInstance();
    return !(prefs.getBool(_keyInitialized) ?? false);
  }

  Future<void> markInitialized() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyInitialized, true);
    _afterLocalWrite();
  }

  // --- Businesses ---
  Future<List<String>> loadBusinesses() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_keyBusinesses);
    if (list != null && list.isNotEmpty) {
      return list;
    }
    return ['Purva Enterprises', 'Manas Sales'];
  }

  Future<void> saveBusinesses(List<String> businesses) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_keyBusinesses, businesses);
    _afterLocalWrite();
  }

  // --- Salesman ---
  Future<String> loadSalesmanName() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keySalesman) ?? 'Akash';
  }

  Future<void> saveSalesmanName(String name) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keySalesman, name);
    _afterLocalWrite();
  }

  Future<String> loadSalesmanPhone() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keySalesmanPhone) ?? '+91 98765 43210';
  }

  Future<void> saveSalesmanPhone(String phone) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keySalesmanPhone, phone);
    _afterLocalWrite();
  }

  Future<String> loadSalesmanRole() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keySalesmanRole) ??
        'Field Collection & Sales Officer';
  }

  Future<void> saveSalesmanRole(String role) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keySalesmanRole, role);
    _afterLocalWrite();
  }

  // --- Routes ---
  Future<List<RouteModel>> loadRoutes() async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_keyRoutes) ?? [];
    return rawList
        .map((s) => RouteModel.fromJson(jsonDecode(s) as Map<String, dynamic>))
        .toList();
  }

  Future<void> saveRoutes(List<RouteModel> routes) async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = routes.map((r) => jsonEncode(r.toJson())).toList();
    await prefs.setStringList(_keyRoutes, rawList);
    _afterLocalWrite();
  }

  // --- Shops ---
  Future<List<ShopModel>> loadShops() async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_keyShops) ?? [];
    return rawList
        .map((s) => ShopModel.fromJson(jsonDecode(s) as Map<String, dynamic>))
        .toList();
  }

  Future<void> saveShops(List<ShopModel> shops) async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = shops.map((s) => jsonEncode(s.toJson())).toList();
    await prefs.setStringList(_keyShops, rawList);
    _afterLocalWrite();
  }

  // --- Collections ---
  Future<List<CollectionModel>> loadCollections() async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_keyCollections) ?? [];
    return rawList
        .map(
          (s) =>
              CollectionModel.fromJson(jsonDecode(s) as Map<String, dynamic>),
        )
        .toList();
  }

  Future<void> saveCollections(List<CollectionModel> collections) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final rawList = collections.map((c) => jsonEncode(c.toJson())).toList();
      await prefs.setStringList(_keyCollections, rawList);
      _afterLocalWrite();
    } catch (e) {
      try {
        await prefs.remove(_keyCollections);
        // Keep photos for recent 15 records, only trim older ones if storage limit hit
        final trimmed = <CollectionModel>[];
        for (int i = 0; i < collections.length; i++) {
          if (i < 15) {
            trimmed.add(collections[i]);
          } else {
            trimmed.add(collections[i].copyWith(photoBase64: null));
          }
        }
        final rawList = trimmed.map((c) => jsonEncode(c.toJson())).toList();
        await prefs.setStringList(_keyCollections, rawList);
        _afterLocalWrite();
      } catch (inner) {
        // Safe failover: in-memory state is preserved even if localStorage is completely locked
        // ignore: avoid_print
        debugPrint('LocalStorage write fallback note: $inner');
      }
    }
  }

  // --- Pending Bills ---
  Future<List<PendingBillModel>> loadPendingBills() async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_keyPendingBills) ?? [];
    return rawList
        .map(
          (s) =>
              PendingBillModel.fromJson(jsonDecode(s) as Map<String, dynamic>),
        )
        .toList();
  }

  Future<void> savePendingBills(List<PendingBillModel> bills) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final rawList = bills.map((b) => jsonEncode(b.toJson())).toList();
      await prefs.setStringList(_keyPendingBills, rawList);
      _afterLocalWrite();
    } catch (e) {
      try {
        // Fallback 1: Keep photos for recent 5 bills, strip older photos to stay within localStorage quota
        final trimmed = <PendingBillModel>[];
        for (int i = 0; i < bills.length; i++) {
          if (i < 5) {
            trimmed.add(bills[i]);
          } else {
            trimmed.add(bills[i].copyWith(clearPhoto: true));
          }
        }
        final rawList = trimmed.map((b) => jsonEncode(b.toJson())).toList();
        await prefs.setStringList(_keyPendingBills, rawList);
        _afterLocalWrite();
      } catch (inner) {
        try {
          // Fallback 2: Strip ALL photos so bill records, bill numbers, amounts are NEVER lost
          final noPhotos = bills
              .map((b) => b.copyWith(clearPhoto: true))
              .map((b) => jsonEncode(b.toJson()))
              .toList();
          await prefs.setStringList(_keyPendingBills, noPhotos);
          _afterLocalWrite();
        } catch (inner2) {
          // ignore: avoid_print
          debugPrint('LocalStorage pending bills save notice: $inner2');
        }
      }
    }
  }

  // --- Deleted Bill IDs Tracking ---
  Future<Set<String>> loadDeletedBillIds() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_keyDeletedBillIds) ?? [];
    return list.toSet();
  }

  Future<void> saveDeletedBillIds(Set<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_keyDeletedBillIds, ids.toList());
    _afterLocalWrite();
  }

  // --- Deleted Collection IDs Tracking ---
  Future<Set<String>> loadDeletedCollectionIds() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_keyDeletedCollectionIds) ?? [];
    return list.toSet();
  }

  Future<void> saveDeletedCollectionIds(Set<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_keyDeletedCollectionIds, ids.toList());
    _afterLocalWrite();
  }

  // --- Deleted Shop IDs Tracking ---
  Future<Set<String>> loadDeletedShopIds() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_keyDeletedShopIds) ?? [];
    return list.toSet();
  }

  Future<void> saveDeletedShopIds(Set<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_keyDeletedShopIds, ids.toList());
    _afterLocalWrite();
  }

  // --- Deleted Route IDs Tracking ---
  Future<Set<String>> loadDeletedRouteIds() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_keyDeletedRouteIds) ?? [];
    return list.toSet();
  }

  Future<void> saveDeletedRouteIds(Set<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_keyDeletedRouteIds, ids.toList());
    _afterLocalWrite();
  }

  // --- Sales Orders ---
  Future<List<SalesOrderModel>> loadSalesOrders() async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_keySalesOrders) ?? [];
    return rawList
        .map(
          (s) =>
              SalesOrderModel.fromJson(jsonDecode(s) as Map<String, dynamic>),
        )
        .toList();
  }

  Future<void> saveSalesOrders(List<SalesOrderModel> orders) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final rawList = orders.map((o) => jsonEncode(o.toJson())).toList();
      await prefs.setStringList(_keySalesOrders, rawList);
      _afterLocalWrite();
    } catch (e) {
      // ignore: avoid_print
      debugPrint('LocalStorage sales orders save notice: $e');
    }
  }

  Future<List<T>> _loadJsonEntityList<T>(
    String key,
    T Function(Map<String, dynamic>) fromJson,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawList = prefs.getStringList(key) ?? const [];
      return rawList
          .map((s) => fromJson(jsonDecode(s) as Map<String, dynamic>))
          .toList();
    } catch (e) {
      debugPrint('LocalStorage $key load notice: $e');
      return <T>[];
    }
  }

  Future<void> _saveJsonEntityList<T>(
    String key,
    List<T> items,
    Map<String, dynamic> Function(T) toJson,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        key,
        items.map((item) => jsonEncode(toJson(item))).toList(),
      );
      _afterLocalWrite();
    } catch (e) {
      debugPrint('LocalStorage $key save notice: $e');
    }
  }

  Future<List<PurchaseBillModel>> loadPurchaseBills() =>
      _loadJsonEntityList(_keyPurchaseBills, PurchaseBillModel.fromJson);

  Future<void> savePurchaseBills(List<PurchaseBillModel> bills) =>
      _saveJsonEntityList(_keyPurchaseBills, bills, (b) => b.toJson());

  Future<List<SalesBillModel>> loadSalesBills() =>
      _loadJsonEntityList(_keySalesBills, SalesBillModel.fromJson);

  Future<void> saveSalesBills(List<SalesBillModel> bills) =>
      _saveJsonEntityList(_keySalesBills, bills, (b) => b.toJson());

  // --- Credit / Debit Notes ---
  Future<List<DebitCreditNoteModel>> loadCreditNotes() =>
      _loadJsonEntityList(_keyCreditNotes, DebitCreditNoteModel.fromJson);

  Future<void> saveCreditNotes(List<DebitCreditNoteModel> notes) =>
      _saveJsonEntityList(_keyCreditNotes, notes, (b) => b.toJson());

  Future<List<DebitCreditNoteModel>> loadDebitNotes() =>
      _loadJsonEntityList(_keyDebitNotes, DebitCreditNoteModel.fromJson);

  Future<void> saveDebitNotes(List<DebitCreditNoteModel> notes) =>
      _saveJsonEntityList(_keyDebitNotes, notes, (b) => b.toJson());

  // --- Purchase Orders & Auto-PO minimum stock thresholds ---
  Future<List<PurchaseOrderModel>> loadPurchaseOrders() =>
      _loadJsonEntityList(_keyPurchaseOrders, PurchaseOrderModel.fromJson);

  Future<void> savePurchaseOrders(List<PurchaseOrderModel> orders) =>
      _saveJsonEntityList(_keyPurchaseOrders, orders, (o) => o.toJson());

  Future<Map<String, int>> loadPoThresholds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_keyPoThresholds);
      if (raw == null || raw.trim().isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final e in decoded.entries)
          if (e.key is String && e.value is num)
            e.key as String: (e.value as num).toInt(),
      };
    } catch (e) {
      debugPrint('LocalStorage PO thresholds load notice: $e');
      return {};
    }
  }

  Future<void> savePoThresholds(Map<String, int> thresholds) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyPoThresholds, jsonEncode(thresholds));
      _afterLocalWrite();
    } catch (e) {
      debugPrint('LocalStorage PO thresholds save notice: $e');
    }
  }

  Future<Set<String>> loadDeletedCreditNoteIds() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_keyDeletedCreditNoteIds) ?? [];
    return list.toSet();
  }

  Future<void> saveDeletedCreditNoteIds(Set<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_keyDeletedCreditNoteIds, ids.toList());
    _afterLocalWrite();
  }

  Future<Set<String>> loadDeletedDebitNoteIds() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_keyDeletedDebitNoteIds) ?? [];
    return list.toSet();
  }

  Future<void> saveDeletedDebitNoteIds(Set<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_keyDeletedDebitNoteIds, ids.toList());
    _afterLocalWrite();
  }

  Future<Set<String>> loadDirtyCreditNoteIds() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_keyDirtyCreditNotes) ?? [];
    return list.toSet();
  }

  Future<void> saveDirtyCreditNoteIds(Set<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_keyDirtyCreditNotes, ids.toList());
    _afterLocalWrite();
  }

  Future<Set<String>> loadDirtyDebitNoteIds() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_keyDirtyDebitNotes) ?? [];
    return list.toSet();
  }

  Future<void> saveDirtyDebitNoteIds(Set<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_keyDirtyDebitNotes, ids.toList());
    _afterLocalWrite();
  }

  Future<List<DeliveryDispatchModel>> loadDeliveryDispatches() =>
      _loadJsonEntityList(
        _keyDeliveryDispatches,
        DeliveryDispatchModel.fromJson,
      );

  Future<void> saveDeliveryDispatches(List<DeliveryDispatchModel> list) =>
      _saveJsonEntityList(_keyDeliveryDispatches, list, (d) => d.toJson());

  // --- Custom Products Master ---
  Future<List<CatalogProduct>> loadCustomProducts() async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_keyCustomProducts) ?? [];
    return rawList
        .map(
          (s) => CatalogProduct.fromJson(jsonDecode(s) as Map<String, dynamic>),
        )
        .toList();
  }

  Future<void> saveCustomProducts(List<CatalogProduct> products) async {
    final prefs = await SharedPreferences.getInstance();
    // Never duplicate inline base64 in localStorage when a cloud photoUrl already exists
    final urlCompact = products
        .map(
          (p) =>
              (p.photoUrl != null &&
                  p.photoUrl!.trim().isNotEmpty &&
                  p.photoBase64 != null)
              ? p.copyWith(clearPhotoBase64: true)
              : p,
        )
        .toList();
    try {
      final rawList = urlCompact.map((p) => jsonEncode(p.toJson())).toList();
      await prefs.setStringList(_keyCustomProducts, rawList);
      _afterLocalWrite();
    } catch (_) {
      try {
        // Quota fallback 1: Keep inline base64 for the latest 25 unsynced photos only, keep all metadata & photoUrls
        final trimmed = <CatalogProduct>[];
        int keptInline = 0;
        for (int i = urlCompact.length - 1; i >= 0; i--) {
          final p = urlCompact[i];
          if (p.photoBase64 != null && keptInline < 25) {
            keptInline++;
            trimmed.add(p);
          } else {
            trimmed.add(
              p.photoBase64 != null ? p.copyWith(clearPhotoBase64: true) : p,
            );
          }
        }
        final ordered = trimmed.reversed.toList();
        await prefs.setStringList(
          _keyCustomProducts,
          ordered.map((p) => jsonEncode(p.toJson())).toList(),
        );
        _afterLocalWrite();
      } catch (_) {
        try {
          // Quota fallback 2: Strip all inline base64 so 700+ SKU names, stock, schemes, margins, and URLs are NEVER dropped
          final lightweight = urlCompact
              .map(
                (p) => p.photoBase64 != null
                    ? p.copyWith(clearPhotoBase64: true)
                    : p,
              )
              .map((p) => jsonEncode(p.toJson()))
              .toList();
          await prefs.setStringList(_keyCustomProducts, lightweight);
          _afterLocalWrite();
        } catch (inner2) {
          debugPrint('LocalStorage custom products save notice: $inner2');
        }
      }
    }
  }

  // --- Cash Handovers ---
  Future<List<CashHandoverModel>> loadCashHandovers() async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_keyCashHandovers) ?? [];
    return rawList
        .map(
          (s) =>
              CashHandoverModel.fromJson(jsonDecode(s) as Map<String, dynamic>),
        )
        .toList();
  }

  Future<void> saveCashHandovers(List<CashHandoverModel> handovers) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final rawList = handovers.map((h) => jsonEncode(h.toJson())).toList();
      await prefs.setStringList(_keyCashHandovers, rawList);
      _afterLocalWrite();
    } catch (e) {
      // ignore: avoid_print
      debugPrint('LocalStorage cash handovers save notice: $e');
    }
  }

  // --- Vehicle Collections ---
  Future<List<VehicleCollectionModel>> loadVehicleCollections() async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_keyVehicleCollections) ?? [];
    return rawList
        .map(
          (s) => VehicleCollectionModel.fromJson(
            jsonDecode(s) as Map<String, dynamic>,
          ),
        )
        .toList();
  }

  Future<void> saveVehicleCollections(List<VehicleCollectionModel> list) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final rawList = list.map((v) => jsonEncode(v.toJson())).toList();
      await prefs.setStringList(_keyVehicleCollections, rawList);
      _afterLocalWrite();
    } catch (e) {
      // ignore: avoid_print
      debugPrint('LocalStorage vehicle collections save notice: $e');
    }
  }

  // --- Managed Vehicles ---
  Future<List<String>> loadVehicles() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_keyVehicles);
    if (list != null && list.isNotEmpty) {
      return list;
    }
    return ['MH 14 HG 2426', 'MH 14 GD 6212', 'MH 14 KA 2059'];
  }

  Future<void> saveVehicles(List<String> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_keyVehicles, list);
    _afterLocalWrite();
  }

  // --- Managed Employees ---
  Future<List<String>> loadEmployees() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_keyEmployees);
    if (list != null && list.isNotEmpty) {
      return list;
    }
    return ['Akash', 'Sahil', 'Office / Owner'];
  }

  Future<void> saveEmployees(List<String> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_keyEmployees, list);
    _afterLocalWrite();
  }

  // --- Purchase Suppliers / Creditors Master ---
  Future<List<PurchasePartyModel>> loadPurchaseParties() async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_keyPurchaseParties) ?? [];
    return rawList
        .map((s) {
          try {
            return PurchasePartyModel.fromJson(
              jsonDecode(s) as Map<String, dynamic>,
            );
          } catch (_) {
            return null;
          }
        })
        .whereType<PurchasePartyModel>()
        .toList();
  }

  Future<void> savePurchaseParties(List<PurchasePartyModel> list) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      await prefs.setStringList(
        _keyPurchaseParties,
        list.map((p) => jsonEncode(p.toJson())).toList(),
      );
      _afterLocalWrite();
    } catch (e) {
      debugPrint('LocalStorage purchase parties save notice: $e');
    }
  }

  // --- Full Tally Prime Accounting Ledgers Master ---
  Future<List<TallyLedgerModel>> loadTallyLedgers() async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_keyTallyLedgers) ?? [];
    return rawList
        .map((s) {
          try {
            return TallyLedgerModel.fromJson(
              jsonDecode(s) as Map<String, dynamic>,
            );
          } catch (_) {
            return null;
          }
        })
        .whereType<TallyLedgerModel>()
        .toList();
  }

  Future<void> saveTallyLedgers(List<TallyLedgerModel> list) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      await prefs.setStringList(
        _keyTallyLedgers,
        list.map((l) => jsonEncode(l.toJson())).toList(),
      );
      _afterLocalWrite();
    } catch (e) {
      debugPrint('LocalStorage tally ledgers save notice: $e');
    }
  }

  // --- Location Timeline (Today-only: automatically clears at midnight 12:00 AM) ---
  static bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  Future<List<LocationTimelineEntry>> loadLocationTimeline() async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_keyLocationTimeline) ?? [];
    final now = DateTime.now();
    final all = rawList
        .map((s) {
          try {
            return LocationTimelineEntry.fromJson(
              jsonDecode(s) as Map<String, dynamic>,
            );
          } catch (_) {
            return null;
          }
        })
        .whereType<LocationTimelineEntry>()
        .toList();
    final todayOnly = all.where((e) => _isSameDay(e.timestamp, now)).toList();
    if (todayOnly.length != all.length) {
      await saveLocationTimeline(todayOnly);
    }
    return todayOnly;
  }

  Future<void> saveLocationTimeline(
    List<LocationTimelineEntry> timeline,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final now = DateTime.now();
      final todayOnly = timeline
          .where((e) => _isSameDay(e.timestamp, now))
          .toList();
      // Keep most recent 500 today entries locally
      final boundedList = todayOnly.length > 500
          ? todayOnly.sublist(0, 500)
          : todayOnly;
      final rawList = boundedList.map((e) => jsonEncode(e.toJson())).toList();
      await prefs.setStringList(_keyLocationTimeline, rawList);
      _afterLocalWrite();
    } catch (e) {
      // ignore: avoid_print
      debugPrint('LocalStorage location timeline save notice: $e');
    }
  }

  /// Returns `true` if a new entry was inserted, or `false` if deduplicated or not from today.
  Future<bool> addLocationTimelineEntry(
    LocationTimelineEntry entry, {
    int minDuplicateSeconds = 60,
    double minMovedDegrees = 0.0001,
  }) async {
    if (!_isSameDay(entry.timestamp, DateTime.now())) {
      return false;
    }
    final existing = await loadLocationTimeline();
    // Prevent redundant stationary entries within threshold
    if (existing.isNotEmpty) {
      final last = existing.firstWhere(
        (e) => e.userId == entry.userId,
        orElse: () => entry,
      );
      if (last != entry &&
          last.eventType == entry.eventType &&
          entry.timestamp.difference(last.timestamp).inSeconds.abs() <
              minDuplicateSeconds &&
          (last.latitude - entry.latitude).abs() < minMovedDegrees &&
          (last.longitude - entry.longitude).abs() < minMovedDegrees) {
        return false;
      }
    }
    existing.insert(0, entry);
    await saveLocationTimeline(existing);
    return true;
  }

  // --- Persistent Sync Outbox Queues & Route Orders ---
  static const String _keyRouteOutletOrders = 'route_outlet_orders_v1';
  static const String keyPendingTimelineIds = 'pending_timeline_sync_ids_v1';

  Future<Set<String>> loadIdSet(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return (prefs.getStringList(key) ?? []).toSet();
    } catch (e) {
      debugPrint('LocalStorage loadIdSet($key) notice: $e');
      return <String>{};
    }
  }

  Future<void> saveIdSet(String key, Set<String> ids) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(key, ids.toList());
      _afterLocalWrite();
    } catch (e) {
      debugPrint('LocalStorage saveIdSet($key) notice: $e');
    }
  }

  Future<bool> loadBoolFlag(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(key) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> saveBoolFlag(String key, bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, value);
      _afterLocalWrite();
    } catch (e) {
      debugPrint('LocalStorage saveBoolFlag($key) notice: $e');
    }
  }

  Future<Map<String, List<String>>> loadRouteOutletOrders() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(_keyRouteOutletOrders);
      if (jsonStr == null) return {};
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      return decoded.map(
        (k, v) => MapEntry(k, (v as List).map((e) => e.toString()).toList()),
      );
    } catch (e) {
      debugPrint('LocalStorage route orders load notice: $e');
      return {};
    }
  }

  Future<void> saveRouteOutletOrders(Map<String, List<String>> orders) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyRouteOutletOrders, jsonEncode(orders));
      _afterLocalWrite();
    } catch (e) {
      debugPrint('LocalStorage route orders save notice: $e');
    }
  }

  Future<DateTime?> loadTxResetEpoch() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_keyTxResetEpoch);
      if (raw == null || raw.trim().isEmpty) return null;
      return DateTime.tryParse(raw.trim())?.toUtc();
    } catch (e) {
      debugPrint('LocalStorage tx reset epoch load notice: $e');
      return null;
    }
  }

  Future<void> saveTxResetEpoch(DateTime? epoch) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (epoch == null) {
        await prefs.remove(_keyTxResetEpoch);
      } else {
        await prefs.setString(
          _keyTxResetEpoch,
          epoch.toUtc().toIso8601String(),
        );
      }
      _afterLocalWrite();
    } catch (e) {
      debugPrint('LocalStorage tx reset epoch save notice: $e');
    }
  }

  Future<Map<String, double>> loadCompanySchemes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(_keyCompanySchemes);
      if (jsonStr == null || jsonStr.isEmpty) return {};
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      return {
        for (final entry in decoded.entries)
          if ((entry.value as num?)?.toDouble() != null &&
              (entry.value as num).toDouble() > 0)
            entry.key: (entry.value as num).toDouble(),
      };
    } catch (e) {
      debugPrint('LocalStorage company schemes load notice: $e');
      return {};
    }
  }

  Future<void> saveCompanySchemes(Map<String, double> schemes) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyCompanySchemes, jsonEncode(schemes));
      _afterLocalWrite();
    } catch (e) {
      debugPrint('LocalStorage company schemes save notice: $e');
    }
  }

  Future<Map<String, double>> loadLegacyOrderStock() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(_keyLegacyOrderStock);
      if (jsonStr == null || jsonStr.isEmpty) return {};
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      return {
        for (final entry in decoded.entries)
          if ((entry.value as num?)?.toDouble() != null &&
              (entry.value as num).toDouble() > 0.0001)
            entry.key: (entry.value as num).toDouble(),
      };
    } catch (e) {
      debugPrint('LocalStorage legacy order stock load notice: $e');
      return {};
    }
  }

  Future<void> saveLegacyOrderStock(Map<String, double> stocks) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final clean = {
        for (final entry in stocks.entries)
          if (entry.value > 0.0001) entry.key: entry.value,
      };
      await prefs.setString(_keyLegacyOrderStock, jsonEncode(clean));
      _afterLocalWrite();
    } catch (e) {
      debugPrint('LocalStorage legacy order stock save notice: $e');
    }
  }

  Future<List<ProductSchemeRule>> loadProductSchemes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawList = prefs.getStringList(_keyProductSchemes) ?? const [];
      return rawList
          .map(
            (s) => ProductSchemeRule.fromJson(
              jsonDecode(s) as Map<String, dynamic>,
            ),
          )
          .where((r) => r.productId.trim().isNotEmpty && r.percent > 0)
          .toList();
    } catch (e) {
      debugPrint('LocalStorage product schemes load notice: $e');
      return [];
    }
  }

  Future<void> saveProductSchemes(List<ProductSchemeRule> rules) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _keyProductSchemes,
        rules.map((r) => jsonEncode(r.toJson())).toList(),
      );
      _afterLocalWrite();
    } catch (e) {
      debugPrint('LocalStorage product schemes save notice: $e');
    }
  }

  Future<List<ForceSaleRule>> loadForceSaleRules() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawList = prefs.getStringList(_keyForceSaleRules) ?? const [];
      return rawList
          .map(
            (s) => ForceSaleRule.fromJson(
              jsonDecode(s) as Map<String, dynamic>,
            ),
          )
          .where((r) => r.productId.trim().isNotEmpty)
          .toList();
    } catch (e) {
      debugPrint('LocalStorage force sale rules load notice: $e');
      return [];
    }
  }

  Future<void> saveForceSaleRules(List<ForceSaleRule> rules) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _keyForceSaleRules,
        rules.map((r) => jsonEncode(r.toJson())).toList(),
      );
      _afterLocalWrite();
    } catch (e) {
      debugPrint('LocalStorage force sale rules save notice: $e');
    }
  }

  Future<List<ParentChildComboRule>> loadComboRules() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawList = prefs.getStringList(_keyComboRules) ?? const [];
      return rawList
          .map(
            (s) => ParentChildComboRule.fromJson(
              jsonDecode(s) as Map<String, dynamic>,
            ),
          )
          .where(
            (r) =>
                r.id.trim().isNotEmpty && r.parentProductId.trim().isNotEmpty,
          )
          .toList();
    } catch (e) {
      debugPrint('LocalStorage combo rules load notice: $e');
      return [];
    }
  }

  Future<void> saveComboRules(List<ParentChildComboRule> rules) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _keyComboRules,
        rules.map((r) => jsonEncode(r.toJson())).toList(),
      );
      _afterLocalWrite();
    } catch (e) {
      debugPrint('LocalStorage combo rules save notice: $e');
    }
  }

  Future<List<OutletAdvanceDeduction>> loadOutletAdvanceDeductions() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawList =
          prefs.getStringList(_keyOutletAdvanceDeductions) ?? const [];
      return rawList
          .map(
            (s) => OutletAdvanceDeduction.fromJson(
              jsonDecode(s) as Map<String, dynamic>,
            ),
          )
          .where((d) => d.id.trim().isNotEmpty && d.shopId.trim().isNotEmpty)
          .toList();
    } catch (e) {
      debugPrint('LocalStorage outlet advance deductions load notice: $e');
      return [];
    }
  }

  Future<void> saveOutletAdvanceDeductions(
    List<OutletAdvanceDeduction> list,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _keyOutletAdvanceDeductions,
        list.map((d) => jsonEncode(d.toJson())).toList(),
      );
      _afterLocalWrite();
    } catch (e) {
      debugPrint('LocalStorage outlet advance deductions save notice: $e');
    }
  }

  Future<void> clearAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    _afterLocalWrite();
  }
}
