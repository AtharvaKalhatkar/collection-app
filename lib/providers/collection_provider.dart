import '../services/purchase_price_guard.dart';
import '../services/vehicle_team_report_service.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:intl/intl.dart';
import '../data/purva_catalog_data.dart';
import '../models/route_model.dart';
import '../models/shop_model.dart';
import '../models/collection_model.dart';
import '../models/pending_bill_model.dart';
import '../models/bill_summary.dart';
import '../models/order_model.dart';
import '../models/erp_billing_models.dart';
import '../models/erp_settings_model.dart';
import '../models/cash_handover_model.dart';
import '../models/vehicle_collection_model.dart';
import '../models/debit_credit_note.dart';
import '../models/purchase_order_model.dart';
import '../models/user_model.dart';
import '../models/location_timeline_entry.dart';
import '../models/attendance_record.dart';
import '../models/outlet_advance_deduction.dart';
import '../services/order_catalog_service.dart';
import '../services/purchase_supplier_resolver.dart';
import '../services/storage_service.dart';
import '../services/inventory_sync_service.dart';
import '../services/supabase_service.dart';
import '../services/tally_integration_service.dart';
import '../services/backup_service.dart';
import '../services/portable_backup_service.dart';
import '../services/auth_service.dart';
import '../services/location_tracking_service.dart';
import '../services/sales_invoice_pdf_service.dart';
import '../services/load_sheet_pdf_service.dart';
import '../services/sms_gateway_service.dart';
import '../utils/gowardhan_ghee_helper.dart';
import '../services/whatsapp_cloud_service.dart';
import '../services/whatsapp_free_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/file_download/file_download.dart';
import '../utils/firm_details.dart';
import '../utils/image_compress_helper.dart';
import '../utils/payment_bank_options.dart';
import '../utils/marathi_search_helper.dart';

class StaffCollectionSummary {
  final String staffName;
  final double totalAmount;
  final double cashAmount;
  final double upiAmount;
  final double chequeAmount;
  final int collectionsCount;
  final List<CollectionModel> collections;

  const StaffCollectionSummary({
    required this.staffName,
    required this.totalAmount,
    required this.cashAmount,
    required this.upiAmount,
    required this.chequeAmount,
    required this.collectionsCount,
    required this.collections,
  });
}

enum SalesCancellationResult {
  cancelled,
  alreadyCancelled,
  paymentReceived,
  notFound,
}

class _SyncYieldToLocalWrite implements Exception {}

class CollectionProvider extends ChangeNotifier {
  static final Object _businessZone = Object();
  static final Object _syncZone = Object();
  Future<void> _businessWriteTail = Future.value();
  bool _businessTransactionActive = false;
  int _stateRevision = 0;
  int get stateRevision => _stateRevision;
  final List<Future<void> Function()> _afterBusinessCommit = [];
  final Set<String> _deferredPhotoDeletes = {};
  int _pendingBusinessWrites = 0;
  Completer<void>? _syncReadInterrupted;
  Timer? _saveSyncTimer;
  Timer? _catalogRetryTimer;
  int _catalogRetryAttempt = 0;
  bool _resumeFullSync = false;
  bool _disposed = false;

  void _syncCheckpoint() {
    if (_pendingBusinessWrites > 0 || _disposed) {
      throw _SyncYieldToLocalWrite();
    }
  }

  // Only read-only requests may be abandoned. Their late results never reach
  // merge logic. Writes finish before yielding so uploads stay ordered.
  Future<T> _syncRead<T>(Future<T> Function() read) async {
    _syncCheckpoint();
    final interrupted = _syncReadInterrupted;
    final result = await Future.any<T>([
      read(),
      if (interrupted != null)
        interrupted.future.then<T>((_) => throw _SyncYieldToLocalWrite()),
    ]);
    _syncCheckpoint();
    return result;
  }

  Future<T> _syncWrite<T>(Future<T> Function() write) async {
    _syncCheckpoint();
    final result = await write();
    _syncCheckpoint();
    return result;
  }

  void _scheduleSaveSync() {
    if (_disposed || _supabase.isTestMode) return;
    _saveSyncTimer?.cancel();
    _saveSyncTimer = Timer(const Duration(seconds: 1), () async {
      if (_disposed) return;
      if (_pendingBusinessWrites > 0 || _businessTransactionActive) {
        _scheduleSaveSync();
        return;
      }
      final full = _resumeFullSync;
      _resumeFullSync = false;
      await syncAllWithCloud(
        notify: false,
        syncShopsAndRoutes: full,
        scopes: full ? null : const <String>{},
      );
    });
  }

  void _scheduleCatalogRetry() {
    if (_dirtyProductIds.isEmpty && _locallyDeletedProductIds.isEmpty) {
      _catalogRetryTimer?.cancel();
      _catalogRetryTimer = null;
      _catalogRetryAttempt = 0;
      return;
    }
    if (_disposed ||
        _supabase.isTestMode ||
        (_catalogRetryTimer?.isActive ?? false)) {
      return;
    }
    // Retry transient failures promptly, then back off while offline instead
    // of depending only on the four-minute periodic sync or repeated clicks.
    const delays = [5, 15, 30, 60, 120];
    final delay = delays[_catalogRetryAttempt.clamp(0, delays.length - 1)];
    _catalogRetryAttempt++;
    _catalogRetryTimer = Timer(Duration(seconds: delay), () async {
      _catalogRetryTimer = null;
      if (_disposed) return;
      await syncAllWithCloud(
        notify: false,
        syncShopsAndRoutes: false,
        scopes: const <String>{},
      );
      _scheduleCatalogRetry();
    });
  }

  static bool _listElementsIdentical<E>(List<E> a, List<E> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }

  Map<String, Object?> _businessState({
    bool keysOnly = false,
    SharedPreferences? reuseUnchangedFromPrefs,
    List<RouteModel>? prevRoutes,
    List<ShopModel>? prevShops,
    List<CollectionModel>? prevCollections,
    List<PendingBillModel>? prevPendingBills,
    List<SalesOrderModel>? prevSalesOrders,
    List<SalesBillModel>? prevSalesBills,
    List<PurchaseBillModel>? prevPurchaseBills,
    List<DeliveryDispatchModel>? prevDispatches,
    List<DebitCreditNoteModel>? prevCreditNotes,
    List<DebitCreditNoteModel>? prevDebitNotes,
    List<OutletAdvanceDeduction>? prevAdvances,
    List<CatalogProduct>? prevCustomProducts,
    ErpSettings? prevErpSettings,
  }) {
    List<String> rows(
      String key,
      List<dynamic> values,
      List<dynamic>? prevValues,
    ) {
      if (keysOnly) return const [];
      if (reuseUnchangedFromPrefs != null &&
          prevValues != null &&
          _listElementsIdentical(prevValues, values)) {
        final existing = reuseUnchangedFromPrefs.get(key);
        if (existing is List) {
          return existing.map((e) => e.toString()).toList();
        }
      }
      return values.map((v) {
        if (v is CatalogProduct &&
            v.photoUrl != null &&
            v.photoUrl!.trim().isNotEmpty &&
            v.photoBase64 != null) {
          return jsonEncode(v.copyWith(clearPhotoBase64: true).toJson());
        }
        return jsonEncode(v.toJson());
      }).toList();
    }

    Object? erpSettingsValue() {
      if (keysOnly) return null;
      if (reuseUnchangedFromPrefs != null &&
          prevErpSettings != null &&
          identical(prevErpSettings, _erpSettings)) {
        final existing = reuseUnchangedFromPrefs.get('erp_settings_v1');
        if (existing is String) return existing;
      }
      return jsonEncode(_erpSettings.toJson());
    }

    return {
      'app_routes_v1': rows('app_routes_v1', _routes, prevRoutes),
      'app_shops_v1': rows('app_shops_v1', _shops, prevShops),
      'app_collections_v1':
          rows('app_collections_v1', _collections, prevCollections),
      'app_pending_bills_v1':
          rows('app_pending_bills_v1', _pendingBills, prevPendingBills),
      'app_sales_orders_v1':
          rows('app_sales_orders_v1', _salesOrders, prevSalesOrders),
      'app_sales_bills_v1':
          rows('app_sales_bills_v1', _salesBills, prevSalesBills),
      'app_purchase_parties_v1': rows('app_purchase_parties_v1', _purchaseParties, null),
      'app_tally_ledgers_v1': rows('app_tally_ledgers_v1', _tallyLedgers, null),
      _keyDirtyPurchasePartiesFlag: _dirtyPurchasePartiesFlag,
      _keyDirtyTallyLedgersFlag: _dirtyTallyLedgersFlag,
      'app_purchase_bills_v1':
          rows('app_purchase_bills_v1', _purchaseBills, prevPurchaseBills),
      'app_delivery_dispatches_v1': rows(
        'app_delivery_dispatches_v1',
        _deliveryDispatches,
        prevDispatches,
      ),
      'app_credit_notes_v1':
          rows('app_credit_notes_v1', _creditNotes, prevCreditNotes),
      'app_debit_notes_v1':
          rows('app_debit_notes_v1', _debitNotes, prevDebitNotes),
      'app_outlet_advance_deductions_v1': rows(
        'app_outlet_advance_deductions_v1',
        _outletAdvanceDeductions,
        prevAdvances,
      ),
      'app_custom_products_v1': rows(
        'app_custom_products_v1',
        _customProducts,
        prevCustomProducts,
      ),
      'app_legacy_order_stock_v1':
          keysOnly ? null : jsonEncode(_legacyOrderStock),
      _keyDirtyLegacyOrderStockFlag: _dirtyLegacyOrderStockFlag,
      'erp_settings_v1': erpSettingsValue(),
      _keyDirtyRoutes: _dirtyRouteIds.toList(),
      _keyDirtyShops: _dirtyShopIds.toList(),
      _keyDirtyCollections: _dirtyCollectionIds.toList(),
      _keyDirtyBills: _dirtyBillIds.toList(),
      _keyDirtyOrders: _dirtyOrderIds.toList(),
      _keyDirtySalesBills: _dirtySalesBillIds.toList(),
      _keyDirtyForceSaleFlag: _dirtyForceSaleFlag,
      _keyDirtyErpSettingsFlag: _dirtyErpSettingsFlag,
      _keyDirtyComboRulesFlag: _dirtyComboRulesFlag,
      _keyDirtyAdvanceDeductionsFlag: _dirtyAdvanceDeductionsFlag,
      _keyDirtyPurchaseBills: _dirtyPurchaseBillIds.toList(),
      _keyDirtyDispatches: _dirtyDispatchIds.toList(),
      _keyDirtyCreditNotes: _dirtyCreditNoteIds.toList(),
      _keyDirtyDebitNotes: _dirtyDebitNoteIds.toList(),
      _keyDirtyProducts: _dirtyProductIds.toList(),
      'deleted_collection_ids_v1': _locallyDeletedCollectionIds.toList(),
      'deleted_bill_ids_v1': _locallyDeletedBillIds.toList(),
      _keyCloudDeletedBills: _cloudDeletedBillIds.toList(),
      _keyDeletedOrders: _locallyDeletedOrderIds.toList(),
      _keyCloudDeletedOrders: _cloudDeletedOrderIds.toList(),
      _keyDeletedSalesBills: _locallyDeletedSalesBillIds.toList(),
      _keyCloudDeletedSalesBills: _cloudDeletedSalesBillIds.toList(),
      _keyDeletedPurchaseBills: _locallyDeletedPurchaseBillIds.toList(),
      _keyCloudDeletedPurchaseBills: _cloudDeletedPurchaseBillIds.toList(),
      _keyDeletedDispatches: _locallyDeletedDispatchIds.toList(),
      _keyDeletedCreditNotes: _locallyDeletedCreditNoteIds.toList(),
      _keyDeletedDebitNotes: _locallyDeletedDebitNoteIds.toList(),
      _keyDeletedProducts: _locallyDeletedProductIds.toList(),
    };
  }

  Future<T> _businessWrite<T>(Future<T> Function() action) {
    if (Zone.current[_businessZone] == this ||
        Zone.current[_syncZone] == this) {
      return action();
    }
    if (_backupOperation) return Future.error(StateError('Backup or restore is in progress. Please wait.'));
    if (_restorePaused) return Future.error(StateError('Review restored data and resume sync in Backup & Restore before editing.'));
    _pendingBusinessWrites++;
    final interrupted = _syncReadInterrupted;
    if (interrupted != null && !interrupted.isCompleted) interrupted.complete();
    final result = _businessWriteTail
        .then((_) async {
          await _activeSyncFuture;
          final prevRoutes = List<RouteModel>.of(_routes);
          final prevShops = List<ShopModel>.of(_shops);
          final prevCollections = List<CollectionModel>.of(_collections);
          final prevPendingBills = List<PendingBillModel>.of(_pendingBills);
          final prevSalesOrders = List<SalesOrderModel>.of(_salesOrders);
          final prevSalesBills = List<SalesBillModel>.of(_salesBills);
          final prevPurchaseBills = List<PurchaseBillModel>.of(_purchaseBills);
          final prevDispatches = List<DeliveryDispatchModel>.of(
            _deliveryDispatches,
          );
          final prevCreditNotes = List<DebitCreditNoteModel>.of(_creditNotes);
          final prevDebitNotes = List<DebitCreditNoteModel>.of(_debitNotes);
          final prevAdvances = List<OutletAdvanceDeduction>.of(
            _outletAdvanceDeductions,
          );
          final prevCustomProducts = List<CatalogProduct>.of(_customProducts);
          final prevErpSettings = _erpSettings;
          final beforeCustomMap = {
            for (final p in prevCustomProducts) p.id: p,
          };
          final keys = {
            ..._businessState(keysOnly: true).keys,
            InventorySyncService.journalKey,
            InventorySyncService.deviceKey,
            InventorySyncService.removedVariantsKey,
          };
          await _storage.beginBusinessTransaction(keys);
          _businessTransactionActive = true;
          SupabaseService.localTransactionActive = true;
          var committed = false;
          try {
            final value = await runZoned(
              action,
              zoneValues: {_businessZone: this},
            );
            var customProductsMutated = !_listElementsIdentical(
              prevCustomProducts,
              _customProducts,
            );
            if (_dirtyProductIds.isNotEmpty) {
              for (var i = 0; i < _customProducts.length; i++) {
                final product = _customProducts[i];
                if (!_dirtyProductIds.contains(product.id)) continue;
                final prevProd =
                    beforeCustomMap[product.id] ??
                    OrderCatalogService.findBuiltInProductById(product.id);
                if (identical(prevProd, product)) continue;
                final recorded = await InventorySyncService.record(
                  prevProd,
                  product,
                );
                if (!identical(recorded, product)) {
                  _customProducts[i] = recorded;
                  customProductsMutated = true;
                  OrderCatalogService.addCustomProduct(recorded);
                }
              }
            }
            if (customProductsMutated &&
                prevCustomProducts.length != _customProducts.length) {
              OrderCatalogService.setCustomProducts(_customProducts);
            }
            _applyCreditAdjustments();
            final prefs = await SharedPreferences.getInstance();
            await _storage.commitBusinessTransaction({
              ..._businessState(
                reuseUnchangedFromPrefs: prefs,
                prevRoutes: prevRoutes,
                prevShops: prevShops,
                prevCollections: prevCollections,
                prevPendingBills: prevPendingBills,
                prevSalesOrders: prevSalesOrders,
                prevSalesBills: prevSalesBills,
                prevPurchaseBills: prevPurchaseBills,
                prevDispatches: prevDispatches,
                prevCreditNotes: prevCreditNotes,
                prevDebitNotes: prevDebitNotes,
                prevAdvances: prevAdvances,
                prevCustomProducts: prevCustomProducts,
                prevErpSettings: prevErpSettings,
              ),
              InventorySyncService.journalKey: prefs.get(
                InventorySyncService.journalKey,
              ),
              InventorySyncService.deviceKey: prefs.get(
                InventorySyncService.deviceKey,
              ),
              InventorySyncService.removedVariantsKey: prefs.get(
                InventorySyncService.removedVariantsKey,
              ),
            });
            committed = true;
            return value;
          } catch (_) {
            await _storage.recoverBusinessTransaction();
            await _reloadAllLocalStateFromStorage();
            rethrow;
          } finally {
            _businessTransactionActive = false;
            SupabaseService.localTransactionActive = false;
            notifyListeners();
            final callbacks = List<Future<void> Function()>.of(
              _afterBusinessCommit,
            );
            _afterBusinessCommit.clear();
            if (committed) {
              final photos = _deferredPhotoDeletes.toList();
              if (photos.isNotEmpty) {
                unawaited(
                  _deleteUnreferencedCloudPhotos(
                    photos,
                    deferDuringTransaction: false,
                  ),
                );
              }
              unawaited(_runAfterBusinessCommit(callbacks));
            }
            _deferredPhotoDeletes.clear();
            _scheduleSaveSync();
          }
        })
        .whenComplete(() => _pendingBusinessWrites--);
    _businessWriteTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  Future<void> _runAfterBusinessCommit(
    List<Future<void> Function()> callbacks,
  ) async {
    // Receipt delivery is outside the local commit and must not hold the save
    // button or the next stock edit while waiting for a remote service.
    for (final callback in callbacks) {
      try {
        await _businessWriteTail;
        if (_disposed) return;
        await callback();
      } catch (error) {
        debugPrint('Post-save cleanup failed: $error');
      }
    }
  }

  final StorageService _storage;
  final SupabaseService _supabase;
  final BackupService _backupService = BackupService();

  static const String _keyDirtyRoutes = 'dirty_route_ids_v1';
  static const String _keyDirtyShops = 'dirty_shop_ids_v1';
  static const String _keyDirtyBills = 'dirty_bill_ids_v1';
  static const String _keyDirtyCollections = 'dirty_collection_ids_v1';
  static const String _keyDirtyOrders = 'dirty_order_ids_v1';
  static const String _keyDirtyProducts = 'dirty_product_ids_v1';
  static const String _keyDirtyHandovers = 'dirty_handover_ids_v1';
  static const String _keyDirtyVehicleCollections = 'dirty_vc_ids_v1';
  static const String _keyDirtyRouteOrders = 'dirty_route_order_ids_v1';
  static const String _keyDirtyVehiclesFlag = 'dirty_vehicles_flag_v1';
  static const String _keyDirtyEmployeesFlag = 'dirty_employees_flag_v1';
  static const String _keyDirtyPurchasePartiesFlag =
      'dirty_purchase_parties_flag_v1';
  static const String _keyDirtyTallyLedgersFlag = 'dirty_tally_ledgers_flag_v1';
  static const String _keyDirtyEnglishNameAliasesFlag =
      'dirty_english_name_aliases_flag_v1';
  static const String _englishNameAliasesConfigId = 'cfg_english_name_aliases';
  static const String _keyDirtyOutletTaxDetailsFlag =
      'dirty_outlet_tax_details_flag_v1';
  static const String _keyHiddenProducts = 'hidden_product_ids_v1';
  static const String _keyDirtyHiddenProductsFlag =
      'dirty_hidden_products_flag_v1';
  static const String _keyDirtyCompanySchemesFlag =
      'dirty_company_schemes_flag_v1';
  static const String _keyDirtyLegacyOrderStockFlag =
      'dirty_legacy_order_stock_flag_v1';
  static const String _keyDirtyProductSchemesFlag =
      'dirty_product_schemes_flag_v1';
  static const String _keyDirtyForceSaleFlag = 'dirty_force_sale_rules_flag_v1';
  static const String _keyDirtyErpSettingsFlag = 'dirty_erp_settings_flag_v1';
  static const String _keyDirtyComboRulesFlag = 'dirty_combo_rules_flag_v1';
  static const String _keyDirtyAdvanceDeductionsFlag =
      'dirty_advance_deductions_flag_v1';
  static const String _keyExtraCompanies = 'extra_catalog_companies_v1';
  static const String _keyExtraCategories = 'extra_catalog_categories_v1';
  static const String _keyExtraSubcategories = 'extra_catalog_subcategories_v1';
  static const String _keyHiddenCompanies = 'hidden_catalog_companies_v1';
  static const String _keyDirtyPurchaseBills = 'dirty_purchase_bill_ids_v1';
  static const String _keyDirtySalesBills = 'dirty_sales_bill_ids_v1';
  static const String _keyDirtyDispatches = 'dirty_dispatch_ids_v1';
  static const String _keyDirtyCreditNotes = 'dirty_credit_note_ids_v1';
  static const String _keyDirtyDebitNotes = 'dirty_debit_note_ids_v1';

  static const String _keyDeletedOrders = 'deleted_order_ids_v1';
  static const String _keyCloudDeletedOrders = 'cloud_deleted_order_ids_v1';
  static const String _keyCloudDeletedBills = 'cloud_deleted_bill_ids_v1';
  static const String _keyDirtyTxResetFlag = 'dirty_tx_reset_flag_v1';
  static const String _keyDeletedProducts = 'deleted_product_ids_v1';
  static const String _keyDeletedHandovers = 'deleted_handover_ids_v1';
  static const String _keyDeletedVehicleCollections = 'deleted_vc_ids_v1';
  static const String _keyDeletedPurchaseBills = 'deleted_purchase_bill_ids_v1';
  static const String _keyCloudDeletedPurchaseBills =
      'cloud_deleted_purchase_bill_ids_v1';
  static const String _keyDeletedSalesBills = 'deleted_sales_bill_ids_v1';
  static const String _keyCloudDeletedSalesBills =
      'cloud_deleted_sales_bill_ids_v1';
  static const String _keyDeletedDispatches = 'deleted_dispatch_ids_v1';
  static const String _keyDeletedCreditNotes = 'deleted_credit_note_ids_v1';
  static const String _keyDeletedDebitNotes = 'deleted_debit_note_ids_v1';
  static const String _keyPreferEnglishOutlets = 'prefer_english_outlets_v1';
  static const String _keyPurvaRealCatalogResetV1 =
      'purva_real_catalog_reset_v1';
  static const String _keyCatalogCleanPurvaManasV2 =
      'catalog_clean_purva_manas_v2';
  static const String _keyCatalogPurvaRateSyncV5 = 'catalog_purva_rate_sync_v5';
  static const String _keyManasStkSumResetV1 = 'manas_stksum_reset_dec26_v1';

  /// Flag name the Purva StkSum rate sync used before the v5 rename; devices
  /// that already ran it under this key must not have edited rates reverted.
  static const String _keyCatalogPurvaStkSumLegacyV3 =
      'catalog_purva_stksum_v3';
  static const String _keyCatalogPurvaHsnFixV4 = 'catalog_purva_hsn_fix_v4';
  static const String _keyCatalogPurvaTaxBackfillV1 =
      'catalog_purva_tax_backfill_v1';

  bool _preferEnglishOutlets = false;

  Set<String> _dirtyRouteIds = {};
  Set<String> _dirtyShopIds = {};
  Set<String> _dirtyBillIds = {};
  Set<String> _dirtyCollectionIds = {};
  Set<String> _dirtyOrderIds = {};
  Set<String> _dirtyProductIds = {};
  final Map<String, int> _productMutationRev = {};
  Set<String> _dirtyHandoverIds = {};
  Set<String> _dirtyVehicleCollectionIds = {};
  Set<String> _dirtyRouteOrderIds = {};
  bool _dirtyVehiclesFlag = false;
  bool _dirtyEmployeesFlag = false;
  bool _dirtyPurchasePartiesFlag = false;
  bool _dirtyTallyLedgersFlag = false;
  bool _dirtyEnglishNameAliasesFlag = false;
  Map<String, String> _englishNameAliases = {};
  bool _dirtyOutletTaxDetailsFlag = false;
  Map<String, Map<String, dynamic>> _outletTaxDetails = {};
  bool _dirtyHiddenProductsFlag = false;
  Set<String> _hiddenProductIds = {};
  bool _dirtyCompanySchemesFlag = false;
  Map<String, double> _companySchemePercents = {};
  bool _dirtyLegacyOrderStockFlag = false;
  Map<String, double> _legacyOrderStock = {};
  bool _dirtyProductSchemesFlag = false;
  List<ProductSchemeRule> _productSchemeRules = [];
  bool _dirtyForceSaleFlag = false;
  List<ForceSaleRule> _forceSaleRules = [];
  bool _dirtyErpSettingsFlag = false;
  bool _dirtyComboRulesFlag = false;
  List<ParentChildComboRule> _comboRules = [];
  bool _dirtyAdvanceDeductionsFlag = false;
  List<OutletAdvanceDeduction> _outletAdvanceDeductions = [];
  Set<String> _extraCompanies = {};
  Set<String> _extraCategories = {};
  Set<String> _extraSubcategories = {};
  Set<String> _hiddenCompanies = {};
  Set<String> _dirtyPurchaseBillIds = {};
  Set<String> _dirtySalesBillIds = {};
  Set<String> _dirtyDispatchIds = {};
  Set<String> _dirtyCreditNoteIds = {};
  Set<String> _dirtyDebitNoteIds = {};
  final Set<String> _cancellingSalesBillIds = {};
  final Set<String> _deletingSalesBillIds = {};

  Set<String> _locallyDeletedOrderIds = {};
  Set<String> _cloudDeletedOrderIds = {};
  final Set<String> _sessionDeletedOrderIds = {};
  Set<String> _cloudDeletedBillIds = {};
  final Set<String> _sessionDeletedBillIds = {};
  DateTime? _lastTxResetEpoch;
  bool _dirtyTxResetFlag = false;
  Set<String> _locallyDeletedProductIds = {};
  final Set<String> _sessionDeletedProductIds = {};
  Set<String> _locallyDeletedHandoverIds = {};
  Set<String> _locallyDeletedVehicleCollectionIds = {};
  Set<String> _locallyDeletedPurchaseBillIds = {};
  Set<String> _cloudDeletedPurchaseBillIds = {};
  final Set<String> _sessionDeletedPurchaseBillIds = {};
  Set<String> _locallyDeletedSalesBillIds = {};
  Set<String> _cloudDeletedSalesBillIds = {};
  final Set<String> _sessionDeletedSalesBillIds = {};
  Set<String> _locallyDeletedDispatchIds = {};
  Set<String> _locallyDeletedCreditNoteIds = {};
  Set<String> _locallyDeletedDebitNoteIds = {};

  Map<String, List<String>> _routeOutletOrders = {};
  Future<void>? _activeSyncFuture;
  bool _pendingResyncRequested = false;
  bool _pendingResyncNotify = false;
  bool? _pendingResyncShopsAndRoutes;
  bool _pendingResyncAllScopes = false;
  final Set<String> _pendingResyncScopes = {};
  Future<void> Function(List<UserModel>)? onUsersSynced;

  static const String syncScopeRoutes = 'routes';
  static const String syncScopeCollections = 'collections';
  static const String syncScopePendingBills = 'pending_bills';
  static const String syncScopeOrders = 'orders';
  static const String syncScopeProducts = 'products';
  static const String syncScopeCashHandovers = 'cash_handovers';
  static const String syncScopeVehicleCollections = 'vehicle_collections';
  static const String syncScopePurchaseBills = 'purchase_bills';
  static const String syncScopeSalesBills = 'sales_bills';
  static const String syncScopeDispatches = 'dispatches';
  static const String syncScopeConfigs = 'configs';

  static const Set<String> operationalSyncScopes = {
    syncScopeCollections,
    syncScopePendingBills,
    syncScopeOrders,
    syncScopeProducts,
    syncScopePurchaseBills,
    syncScopeSalesBills,
    syncScopeDispatches,
    syncScopeCashHandovers,
    syncScopeVehicleCollections,
  };

  /// Tables refreshed by the repeated screen-open pass. The product catalogue
  /// is left out on purpose: it is pulled once at login and on realtime
  /// product signals, so navigating between screens never re-downloads it.
  static const Set<String> staleOperationalScopes = {
    syncScopeCollections,
    syncScopePendingBills,
    syncScopeOrders,
    syncScopePurchaseBills,
    syncScopeSalesBills,
    syncScopeDispatches,
    syncScopeCashHandovers,
    syncScopeVehicleCollections,
  };

  Future<void> _loadSyncOutboxes() async {
    _dirtyRouteIds = await _storage.loadIdSet(_keyDirtyRoutes);
    _dirtyShopIds = await _storage.loadIdSet(_keyDirtyShops);
    _dirtyBillIds = await _storage.loadIdSet(_keyDirtyBills);
    _dirtyCollectionIds = await _storage.loadIdSet(_keyDirtyCollections);
    _dirtyOrderIds = await _storage.loadIdSet(_keyDirtyOrders);
    _dirtyProductIds = await _storage.loadIdSet(_keyDirtyProducts);
    _dirtyHandoverIds = await _storage.loadIdSet(_keyDirtyHandovers);
    _dirtyVehicleCollectionIds = await _storage.loadIdSet(
      _keyDirtyVehicleCollections,
    );
    _dirtyRouteOrderIds = await _storage.loadIdSet(_keyDirtyRouteOrders);
    _dirtyVehiclesFlag = await _storage.loadBoolFlag(_keyDirtyVehiclesFlag);
    _dirtyEmployeesFlag = await _storage.loadBoolFlag(_keyDirtyEmployeesFlag);
    _dirtyPurchasePartiesFlag = await _storage.loadBoolFlag(
      _keyDirtyPurchasePartiesFlag,
    );
    _dirtyTallyLedgersFlag = await _storage.loadBoolFlag(
      _keyDirtyTallyLedgersFlag,
    );
    _dirtyEnglishNameAliasesFlag = await _storage.loadBoolFlag(
      _keyDirtyEnglishNameAliasesFlag,
    );
    _englishNameAliases = await _storage.loadEnglishNameAliases();
    MarathiSearchHelper.setExplicitDisplayNames(_englishNameAliases);
    _dirtyOutletTaxDetailsFlag = await _storage.loadBoolFlag(
      _keyDirtyOutletTaxDetailsFlag,
    );
    _outletTaxDetails = await _storage.loadOutletTaxDetails();
    _dirtyHiddenProductsFlag = await _storage.loadBoolFlag(
      _keyDirtyHiddenProductsFlag,
    );
    _hiddenProductIds = await _storage.loadIdSet(_keyHiddenProducts);
    _dirtyCompanySchemesFlag = await _storage.loadBoolFlag(
      _keyDirtyCompanySchemesFlag,
    );
    _companySchemePercents = await _storage.loadCompanySchemes();
    OrderCatalogService.setCompanySchemePercents(_companySchemePercents);
    _dirtyLegacyOrderStockFlag = await _storage.loadBoolFlag(
      _keyDirtyLegacyOrderStockFlag,
    );
    _legacyOrderStock = await _storage.loadLegacyOrderStock();
    OrderCatalogService.setLegacyOrderStockMap(_legacyOrderStock);
    _dirtyProductSchemesFlag = await _storage.loadBoolFlag(
      _keyDirtyProductSchemesFlag,
    );
    _productSchemeRules = await _storage.loadProductSchemes();
    OrderCatalogService.setProductSchemeRules(_productSchemeRules);
    _dirtyForceSaleFlag = await _storage.loadBoolFlag(_keyDirtyForceSaleFlag);
    _dirtyErpSettingsFlag = await _storage.loadBoolFlag(_keyDirtyErpSettingsFlag);
    _forceSaleRules = await _storage.loadForceSaleRules();
    OrderCatalogService.setForceSaleRules(_forceSaleRules);
    _dirtyComboRulesFlag = await _storage.loadBoolFlag(_keyDirtyComboRulesFlag);
    _comboRules = await _storage.loadComboRules();
    OrderCatalogService.setComboRules(_comboRules);
    _dirtyAdvanceDeductionsFlag = await _storage.loadBoolFlag(
      _keyDirtyAdvanceDeductionsFlag,
    );
    _outletAdvanceDeductions = await _storage.loadOutletAdvanceDeductions();
    _dirtyPurchaseBillIds = await _storage.loadIdSet(_keyDirtyPurchaseBills);
    _dirtySalesBillIds = await _storage.loadIdSet(_keyDirtySalesBills);
    _dirtyDispatchIds = await _storage.loadIdSet(_keyDirtyDispatches);

    _locallyDeletedOrderIds = await _storage.loadIdSet(_keyDeletedOrders);
    _cloudDeletedOrderIds = await _storage.loadIdSet(_keyCloudDeletedOrders);
    _cloudDeletedBillIds = await _storage.loadIdSet(_keyCloudDeletedBills);
    _lastTxResetEpoch = await _storage.loadTxResetEpoch();
    _dirtyTxResetFlag = await _storage.loadBoolFlag(_keyDirtyTxResetFlag);
    _locallyDeletedProductIds = await _storage.loadIdSet(_keyDeletedProducts);
    _locallyDeletedHandoverIds = await _storage.loadIdSet(_keyDeletedHandovers);
    _locallyDeletedVehicleCollectionIds = await _storage.loadIdSet(
      _keyDeletedVehicleCollections,
    );
    _locallyDeletedPurchaseBillIds = await _storage.loadIdSet(
      _keyDeletedPurchaseBills,
    );
    _cloudDeletedPurchaseBillIds = await _storage.loadIdSet(
      _keyCloudDeletedPurchaseBills,
    );
    _locallyDeletedSalesBillIds = await _storage.loadIdSet(
      _keyDeletedSalesBills,
    );
    _cloudDeletedSalesBillIds = await _storage.loadIdSet(
      _keyCloudDeletedSalesBills,
    );
    _locallyDeletedDispatchIds = await _storage.loadIdSet(
      _keyDeletedDispatches,
    );
    _locallyDeletedCreditNoteIds = await _storage.loadIdSet(
      _keyDeletedCreditNotes,
    );
    _locallyDeletedDebitNoteIds = await _storage.loadIdSet(
      _keyDeletedDebitNotes,
    );
    _routeOutletOrders = await _storage.loadRouteOutletOrders();
    _preferEnglishOutlets = await _storage.loadBoolFlag(
      _keyPreferEnglishOutlets,
    );
    _extraCompanies = await _storage.loadIdSet(_keyExtraCompanies);
    _extraCategories = await _storage.loadIdSet(_keyExtraCategories);
    _extraSubcategories = await _storage.loadIdSet(_keyExtraSubcategories);
    _hiddenCompanies = await _storage.loadIdSet(_keyHiddenCompanies);
    OrderCatalogService.setTaxonomyOverrides(
      extraCompanies: _extraCompanies,
      extraCategories: _extraCategories,
      extraSubcategories: _extraSubcategories,
      hiddenCompanies: _hiddenCompanies,
    );
  }

  /// Merges an authoritative cloud list [cloudItems] with [localItems] using
  /// persistent [dirtyIds] and [deletedIds], detecting real content changes.
  List<T>? _mergeCloudEntity<T>({
    required List<T> localItems,
    required List<T> cloudItems,
    required Set<String> dirtyIds,
    required Set<String> deletedIds,
    required String Function(T) idOf,
    required bool Function(T local, T cloud) differs,
    bool pruneMissingSynced = true,
  }) {
    final cloudMap = <String, T>{};
    for (final c in cloudItems) {
      final id = idOf(c);
      if (!deletedIds.contains(id)) {
        cloudMap[id] = c;
      }
    }

    final localMap = <String, T>{for (final l in localItems) idOf(l): l};
    final result = <T>[];
    final seen = <String>{};
    bool changed = false;

    for (final c in cloudMap.values) {
      final id = idOf(c);
      seen.add(id);
      final local = localMap[id];
      if (dirtyIds.contains(id) && local != null) {
        result.add(local);
      } else {
        result.add(c);
        if (local == null || differs(local, c)) {
          changed = true;
        }
      }
    }

    for (final l in localItems) {
      final id = idOf(l);
      if (seen.contains(id)) continue;
      if (dirtyIds.contains(id) || !pruneMissingSynced) {
        result.add(l);
      } else if (!deletedIds.contains(id)) {
        // Deleted on another device
        changed = true;
      }
    }

    if (result.length != localItems.length) {
      changed = true;
    }
    return changed ? result : null;
  }

  void _applyStoredRouteOrdersToShops() {
    if (_routeOutletOrders.isEmpty || _shops.isEmpty) return;
    final rankByRoute = <String, Map<String, int>>{};
    for (final entry in _routeOutletOrders.entries) {
      rankByRoute[entry.key] = {
        for (int i = 0; i < entry.value.length; i++) entry.value[i]: i,
      };
    }
    _shops.sort((a, b) {
      final rA = rankByRoute[a.routeId]?[a.id];
      final rB = rankByRoute[b.routeId]?[b.id];
      if (rA != null && rB != null) return rA.compareTo(rB);
      if (rA != null) return -1;
      if (rB != null) return 1;
      return 0;
    });
  }

  final Uuid _uuid = const Uuid();
  DateTime? _lastBackupTime;

  StreamSubscription<List<PendingBillModel>>? _pendingBillsSubscription;
  StreamSubscription<List<CollectionModel>>? _collectionsSubscription;
  StreamSubscription<List<ShopModel>>? _shopsSubscription;
  StreamSubscription<List<RouteModel>>? _routesSubscription;
  RealtimeChannel? _realtimeChannel;
  bool _realtimeConnected = false;
  DateTime? _lastOperationalPullAt;
  Timer? _realtimeDebounceTimer;
  bool _pendingRealtimeShopRouteSync = false;
  final Set<String> _pendingRealtimeScopes = {};
  Timer? _autoSyncTimer;
  Timer? _dispatchExpiryTimer;
  DateTime? _lastSyncCompletedAt;
  DateTime? _lastUsersSyncAt;
  bool _isSyncing = false;
  bool get isSyncing => _isSyncing;

  bool get hasPendingCloudWrites =>
      _dirtyRouteIds.isNotEmpty ||
      _dirtyShopIds.isNotEmpty ||
      _dirtyBillIds.isNotEmpty ||
      _dirtyCollectionIds.isNotEmpty ||
      _dirtyOrderIds.isNotEmpty ||
      _dirtyProductIds.isNotEmpty ||
      _dirtyHandoverIds.isNotEmpty ||
      _dirtyVehicleCollectionIds.isNotEmpty ||
      _dirtyRouteOrderIds.isNotEmpty ||
      _dirtyPurchaseBillIds.isNotEmpty ||
      _dirtySalesBillIds.isNotEmpty ||
      _dirtyDispatchIds.isNotEmpty ||
      _dirtyCreditNoteIds.isNotEmpty ||
      _dirtyDebitNoteIds.isNotEmpty ||
      _dirtyVehiclesFlag ||
      _dirtyEmployeesFlag ||
      _dirtyPurchasePartiesFlag ||
      _dirtyTallyLedgersFlag ||
      _dirtyEnglishNameAliasesFlag ||
      _dirtyOutletTaxDetailsFlag ||
      _dirtyHiddenProductsFlag ||
      _dirtyCompanySchemesFlag ||
      _dirtyLegacyOrderStockFlag ||
      _dirtyForceSaleFlag ||
      _dirtyErpSettingsFlag ||
      _dirtyComboRulesFlag ||
      _dirtyTxResetFlag ||
      _locallyDeletedRouteIds.isNotEmpty ||
      _locallyDeletedShopIds.isNotEmpty ||
      _locallyDeletedBillIds.isNotEmpty ||
      _locallyDeletedCollectionIds.isNotEmpty ||
      _locallyDeletedOrderIds.isNotEmpty ||
      _locallyDeletedProductIds.isNotEmpty ||
      _locallyDeletedHandoverIds.isNotEmpty ||
      _locallyDeletedVehicleCollectionIds.isNotEmpty ||
      _locallyDeletedPurchaseBillIds.isNotEmpty ||
      _locallyDeletedSalesBillIds.isNotEmpty ||
      _locallyDeletedDispatchIds.isNotEmpty ||
      _locallyDeletedCreditNoteIds.isNotEmpty ||
      _locallyDeletedDebitNoteIds.isNotEmpty;

  int get pendingCloudWriteCount =>
      _dirtyRouteIds.length +
      _dirtyShopIds.length +
      _dirtyBillIds.length +
      _dirtyCollectionIds.length +
      _dirtyOrderIds.length +
      _dirtyProductIds.length +
      _dirtyHandoverIds.length +
      _dirtyVehicleCollectionIds.length +
      _dirtyRouteOrderIds.length +
      _dirtyPurchaseBillIds.length +
      _dirtySalesBillIds.length +
      _dirtyDispatchIds.length +
      _dirtyCreditNoteIds.length +
      _dirtyDebitNoteIds.length +
      (_dirtyVehiclesFlag ? 1 : 0) +
      (_dirtyEmployeesFlag ? 1 : 0) +
      (_dirtyPurchasePartiesFlag ? 1 : 0) +
      (_dirtyTallyLedgersFlag ? 1 : 0) +
      (_dirtyEnglishNameAliasesFlag ? 1 : 0) +
      (_dirtyOutletTaxDetailsFlag ? 1 : 0) +
      (_dirtyHiddenProductsFlag ? 1 : 0) +
      (_dirtyCompanySchemesFlag ? 1 : 0) +
      (_dirtyLegacyOrderStockFlag ? 1 : 0) +
      (_dirtyForceSaleFlag ? 1 : 0) +
      (_dirtyErpSettingsFlag ? 1 : 0) +
      (_dirtyComboRulesFlag ? 1 : 0) +
      (_dirtyTxResetFlag ? 1 : 0) +
      _locallyDeletedRouteIds.length +
      _locallyDeletedShopIds.length +
      _locallyDeletedBillIds.length +
      _locallyDeletedCollectionIds.length +
      _locallyDeletedOrderIds.length +
      _locallyDeletedProductIds.length +
      _locallyDeletedHandoverIds.length +
      _locallyDeletedVehicleCollectionIds.length +
      _locallyDeletedPurchaseBillIds.length +
      _locallyDeletedSalesBillIds.length +
      _locallyDeletedDispatchIds.length +
      _locallyDeletedCreditNoteIds.length +
      _locallyDeletedDebitNoteIds.length;

  bool get isDesktopVaultActive => _storage.isDesktopVaultActive;
  String? get desktopVaultFilePath => _storage.desktopVaultFilePath;
  String? get desktopBackupRootDirectoryPath =>
      _storage.desktopBackupRootDirectoryPath;
  String? get desktopCustomBackupDirectoryPath =>
      _storage.desktopCustomBackupDirectoryPath;
  String? get desktopBillsArchiveDirectoryPath =>
      _storage.desktopBillsArchiveDirectoryPath;
  String? get desktopTallyBackupsDirectoryPath =>
      _storage.desktopTallyBackupsDirectoryPath;
  DateTime? get lastDesktopVaultSavedAt => _storage.lastDesktopVaultSavedAt;
  DateTime? get lastDesktopAutoBackupAt => _storage.lastDesktopAutoBackupAt;
  int get desktopArchivedBillsCount => _storage.desktopArchivedBillsCount;

  Future<void> flushDesktopOfflineVaultNow() => _storage.flushDesktopVaultNow();

  Future<void> setDesktopCustomBackupDirectoryPath(String? path) async {
    await _storage.setDesktopCustomBackupDirectoryPath(path);
    notifyListeners();
  }

  Future<String?> createManualDesktopTallyBackupNow() async {
    final path = await _storage.createManualDesktopTallyBackupNow();
    notifyListeners();
    return path;
  }

  bool _backupOperation = false;
  bool _restorePaused = false;
  bool get restorePaused => _restorePaused;
  String? backupError;

  Future<T> _exclusiveBackup<T>(Future<T> Function() action) async {
    if (_backupOperation) throw StateError('A backup operation is already running.');
    _backupOperation = true;
    try {
      await _businessWriteTail;
      await _activeSyncFuture;
      return await action();
    } finally { _backupOperation = false; }
  }

  Future<Uint8List> buildOfflineDatabaseBackupBytes() => _exclusiveBackup(() async {
    await _storage.flushDesktopVaultNow();
    return _storage.exportOfflineVaultJsonBytes();
  });

  Future<void> exportCompleteBackup({void Function(String)? progress}) async {
    final user = _currentUser;
    if (user == null || !user.isSuperAdmin) throw StateError('Super Admin login required.');
    final vault = await buildOfflineDatabaseBackupBytes();
    final service = PortableBackupService(user);
    // Never label a partial media download as a complete backup.
    final bytes = await service.exportArchive(vault, progress: progress);
    await downloadFile(bytes: bytes, fileName: 'Purva_Manas_Backup_${DateFormat('yyyyMMdd_HHmmss').format(DateTime.now())}.zip', mimeType: 'application/zip');
  }

  Future<void> resumeAfterBackupRestore() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('backup_restore_paused_v1', false);
    _restorePaused = false;
    notifyListeners();
    await syncAllWithCloud(syncShopsAndRoutes: true);
  }

  Future<void> exportOfflineDatabaseBackup() async {
    final bytes = await buildOfflineDatabaseBackupBytes();
    final stamp = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
    await downloadFile(
      bytes: bytes,
      fileName: 'PurvaERP_OfflineBackup_$stamp.json',
      mimeType: 'application/json',
    );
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
  restoreOfflineDatabaseBackup(Uint8List bytes) async {
    if (_currentUser?.isSuperAdmin != true) throw StateError('Super Admin login required.');
    return _exclusiveBackup(() async {
      final summary = await _storage.restoreOfflineVaultJsonBytes(bytes);
      _restorePaused = true;
      await _reloadAllLocalStateFromStorage();
      _invalidateCaches();
      notifyListeners();
      return summary;
    });
  }

  Future<void> _reloadAllLocalStateFromStorage() async {
    _restorePaused = (await SharedPreferences.getInstance()).getBool('backup_restore_paused_v1') ?? false;
    _routes = await _storage.loadRoutes();
    _shops = await _storage.loadShops();
    _collections = await _storage.loadCollections();
    _pendingBills = await _storage.loadPendingBills();
    _cashHandovers = await _storage.loadCashHandovers();
    _vehicleCollections = await _storage.loadVehicleCollections();
    _vehicles = await _storage.loadVehicles();
    _employees = await _storage.loadEmployees();
    _purchaseParties = await _storage.loadPurchaseParties();
    _tallyLedgers = await _storage.loadTallyLedgers();
    _businesses = await _storage.loadBusinesses();
    _salesmanName = await _storage.loadSalesmanName();
    _salesmanPhone = await _storage.loadSalesmanPhone();
    _salesmanRole = await _storage.loadSalesmanRole();
    await _loadErpSettings();
    _salesOrders = await _storage.loadSalesOrders();
    _purchaseBills = await _storage.loadPurchaseBills();
    _salesBills = await _storage.loadSalesBills()
      ..sort(SalesBillModel.compareBySerialDesc);
    _deliveryDispatches = await _storage.loadDeliveryDispatches();
    _creditNotes = await _storage.loadCreditNotes();
    _debitNotes = await _storage.loadDebitNotes();
    _outletAdvanceDeductions = await _storage.loadOutletAdvanceDeductions();
    _purchaseOrders = await _storage.loadPurchaseOrders();
    _poThresholds = await _storage.loadPoThresholds();
    _customProducts = await _storage.loadCustomProducts();
    _locallyDeletedBillIds = await _storage.loadDeletedBillIds();
    _locallyDeletedCollectionIds = await _storage.loadDeletedCollectionIds();
    _locallyDeletedShopIds = await _storage.loadDeletedShopIds();
    _locallyDeletedRouteIds = await _storage.loadDeletedRouteIds();
    _dirtyCreditNoteIds = await _storage.loadDirtyCreditNoteIds();
    _dirtyDebitNoteIds = await _storage.loadDirtyDebitNoteIds();
    await _loadSyncOutboxes();
    _dirtyLegacyOrderStockFlag = await _storage.loadBoolFlag(
      _keyDirtyLegacyOrderStockFlag,
    );
    _legacyOrderStock = await _storage.loadLegacyOrderStock();
    OrderCatalogService.setCustomProducts(_customProducts);
    OrderCatalogService.setHiddenProductIds(_hiddenProductIds);
    OrderCatalogService.setLegacyOrderStockMap(_legacyOrderStock);
    _applyStoredRouteOrdersToShops();
    _syncOpenOrderStockReservations();
  }

  List<RouteModel> _routes = [];
  List<ShopModel> _shops = [];
  List<CollectionModel> _collections = [];
  List<PendingBillModel> _pendingBills = [];
  List<CashHandoverModel> _cashHandovers = [];
  List<VehicleCollectionModel> _vehicleCollections = [];
  List<String> _vehicles = [];
  List<String> _employees = [];
  List<PurchasePartyModel> _purchaseParties = [];
  List<TallyLedgerModel> _tallyLedgers = [];
  ErpSettings _erpSettings = ErpSettings.defaults;

  /// Company configuration edited in ERP > Settings: bill letterhead, invoice
  /// numbering series and what the printed bill carries.
  ErpSettings get erpSettings => _erpSettings;
  Set<String> _locallyDeletedBillIds = {};
  Set<String> _locallyDeletedCollectionIds = {};
  Set<String> _locallyDeletedShopIds = {};
  Set<String> _locallyDeletedRouteIds = {};
  List<SalesOrderModel> _salesOrders = [];
  List<CatalogProduct> _customProducts = [];
  List<PurchaseBillModel> _purchaseBills = [];
  List<SalesBillModel> _salesBills = [];
  List<DeliveryDispatchModel> _deliveryDispatches = [];
  List<DebitCreditNoteModel> _creditNotes = [];
  List<DebitCreditNoteModel> _debitNotes = [];
  List<PurchaseOrderModel> _purchaseOrders = [];
  Map<String, int> _poThresholds = {};
  List<String> _businesses = ['Purva Enterprises', 'Manas Sales'];
  String _salesmanName = 'Akash';
  String _salesmanPhone = '+91 98765 43210';
  String _salesmanRole = 'Field Collection & Sales Officer';
  UserModel? _currentUser;
  String? _lastCloudSyncedUserId;
  String?
  _selectedStaffFilter; // null or 'All' means all staff. Super Admin can select a specific staff member.
  bool _isLoading = true;

  UserModel? get currentUser => _currentUser;
  String? get selectedStaffFilter => _selectedStaffFilter;
  bool get preferEnglishOutlets => _preferEnglishOutlets;

  Future<void> setPreferEnglishOutlets(bool value) async {
    if (_preferEnglishOutlets == value) return;
    _preferEnglishOutlets = value;
    notifyListeners();
    await _storage.saveBoolFlag(_keyPreferEnglishOutlets, value);
  }

  Future<void> togglePreferEnglishOutlets() =>
      setPreferEnglishOutlets(!_preferEnglishOutlets);

  String formatOutletDisplay(String text) => _preferEnglishOutlets
      ? MarathiSearchHelper.toEnglishDisplay(text)
      : MarathiSearchHelper.toMarathiDisplay(text);

  /// Follows the corner EN / Marathi toggle so Ledger, Billing, Day Book,
  /// Dispatch & Receipts render clean proper English when EN is selected and
  /// clean Marathi when switched back to Marathi.
  String formatBillingDisplay(String text) =>
      (_preferEnglishOutlets
              ? MarathiSearchHelper.toEnglishDisplay(text)
              : MarathiSearchHelper.toMarathiDisplay(text))
          .trim();

  String englishNameOverrideFor(String sourceName) =>
      _englishNameAliases[MarathiSearchHelper.normalizeDisplayNameKey(
        sourceName,
      )] ??
      '';

  /// Live hot-selling counters computed from non-cancelled sales orders & bills
  /// so order booking surfaces high-demand groups first across every company.
  ({Map<String, int> orderCounts, Map<String, int> unitsSold})
  get liveProductOrderHeat {
    final orderCounts = <String, int>{};
    final unitsSold = <String, int>{};
    for (final o in _salesOrders) {
      if (o.status.trim().toLowerCase() == 'cancelled') continue;
      final seen = <String>{};
      for (final it in o.items) {
        final pid = it.productId.trim();
        if (pid.isEmpty) continue;
        if (seen.add(pid)) {
          orderCounts[pid] = (orderCounts[pid] ?? 0) + 1;
        }
        unitsSold[pid] = (unitsSold[pid] ?? 0) + it.totalUnits;
      }
    }
    for (final b in _salesBills) {
      if (b.status.trim().toLowerCase() == 'cancelled') continue;
      final seen = <String>{};
      for (final it in b.items) {
        final pid = it.productId.trim();
        if (pid.isEmpty) continue;
        if (seen.add(pid)) {
          orderCounts[pid] = (orderCounts[pid] ?? 0) + 1;
        }
        unitsSold[pid] = (unitsSold[pid] ?? 0) + it.totalUnits;
      }
    }
    return (orderCounts: orderCounts, unitsSold: unitsSold);
  }

  List<OrderProductGroup> groupProductsForOrderBooking(
    List<CatalogProduct> products,
  ) {
    final heat = liveProductOrderHeat;
    return OrderCatalogService.groupProductsForOrderBooking(
      products,
      orderCountsByProductId: heat.orderCounts,
      unitsSoldByProductId: heat.unitsSold,
    );
  }

  Future<void> saveEnglishNameOverride({
    required String sourceName,
    required String englishName,
  }) async {
    final key = MarathiSearchHelper.normalizeDisplayNameKey(sourceName);
    final value = englishName.trim();
    if (key.isEmpty || value.isEmpty) {
      throw ArgumentError('Both source and English names are required.');
    }
    if (_englishNameAliases[key] == value) return;

    _englishNameAliases[key] = value;
    MarathiSearchHelper.setExplicitDisplayNames(_englishNameAliases);
    await _storage.saveEnglishNameAliases(_englishNameAliases);
    _dirtyEnglishNameAliasesFlag = true;
    await _storage.saveBoolFlag(_keyDirtyEnglishNameAliasesFlag, true);
    notifyListeners();
    await _syncEnglishNameAliases();
  }

  Future<void> _syncEnglishNameAliases() async {
    if (!_dirtyEnglishNameAliasesFlag) return;
    final saved = await _supabase.saveStringListConfig(
      _englishNameAliasesConfigId,
      'English Route and Outlet Names',
      [jsonEncode(_englishNameAliases)],
    );
    if (!saved) return;
    _dirtyEnglishNameAliasesFlag = false;
    await _storage.saveBoolFlag(_keyDirtyEnglishNameAliasesFlag, false);
  }

  ShopModel _hydrateShopTaxDetails(
    ShopModel shop, {
    bool forceFromMap = false,
  }) {
    final entry = _outletTaxDetails[shop.id];
    if (entry != null) {
      final isReg = entry['reg'] == true;
      final gst = isReg
          ? (entry['gstin'] as String? ?? '').trim().toUpperCase()
          : '';
      var pan = isReg
          ? (entry['pan'] as String? ?? '').trim().toUpperCase()
          : '';
      if (isReg && pan.isEmpty && gst.length >= 12) {
        pan = gst.substring(2, 12);
      }
      final rawPhoto = (entry['photo'] as String? ?? '').trim();
      final resolvedPhoto = rawPhoto.isNotEmpty
          ? rawPhoto
          : (forceFromMap ? null : shop.storePhoto);
      return shop.copyWith(
        isGstRegistered: isReg,
        gstin: gst,
        panNo: pan,
        storePhoto: resolvedPhoto,
        clearStorePhoto: resolvedPhoto == null,
      );
    }
    if (forceFromMap) {
      return shop.copyWith(
        isGstRegistered: false,
        gstin: '',
        panNo: '',
        clearStorePhoto: true,
      );
    }
    if (shop.isGstRegistered ||
        shop.gstin.isNotEmpty ||
        shop.panNo.isNotEmpty ||
        shop.hasStorePhoto) {
      return shop;
    }
    final local = _shops.where((s) => s.id == shop.id).firstOrNull;
    if (local != null &&
        (local.isGstRegistered ||
            local.gstin.isNotEmpty ||
            local.panNo.isNotEmpty ||
            local.hasStorePhoto)) {
      return shop.copyWith(
        isGstRegistered: local.isGstRegistered,
        gstin: local.gstin,
        panNo: local.panNo,
        storePhoto: local.storePhoto,
      );
    }
    return shop;
  }

  String? _compactStorePhotoForLocal(String? rawPhoto) {
    final trimmed = rawPhoto?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('http://') ||
        trimmed.startsWith('https://') ||
        trimmed.startsWith('asset:')) {
      return trimmed;
    }
    final bytes = ImageCompressHelper.safeBase64Decode(trimmed);
    if (bytes == null || bytes.isEmpty) return trimmed;
    final compressed = ImageCompressHelper.compressToJpegBytes(
      bytes,
      maxDimension: 1200,
      quality: 76,
      skipIfBelowBytes: 85000,
    );
    return base64Encode(compressed);
  }

  bool _hasPendingShopPhoto(ShopModel shop) {
    final raw = shop.storePhoto?.trim() ?? '';
    return raw.isNotEmpty &&
        !raw.startsWith('http://') &&
        !raw.startsWith('https://') &&
        !raw.startsWith('asset:');
  }

  Future<ShopModel> _offloadShopPhotoIfNeeded(ShopModel shop) async {
    final raw = shop.storePhoto?.trim() ?? '';
    if (raw.isEmpty ||
        raw.startsWith('http://') ||
        raw.startsWith('https://') ||
        raw.startsWith('asset:')) {
      return shop;
    }
    final bytes = ImageCompressHelper.safeBase64Decode(raw);
    if (bytes == null || bytes.isEmpty) return shop;
    final uploadedUrl = await _supabase.uploadShopPhoto(
      shopId: shop.id,
      imageBytes: bytes,
    );
    if (uploadedUrl == null || uploadedUrl.trim().isEmpty) return shop;
    final idx = _shops.indexWhere((s) => s.id == shop.id);
    // A replacement or deletion made during upload takes precedence.
    if (idx == -1 || _shops[idx].storePhoto != shop.storePhoto) {
      return idx == -1 ? shop : _shops[idx];
    }
    final updated = _shops[idx].copyWith(storePhoto: uploadedUrl.trim());
    if (idx != -1) {
      _shops[idx] = updated;
      await _storage.saveShops(_shops);
    }
    await _recordShopTaxDetails(updated);
    notifyListeners();
    return updated;
  }

  Future<void> _recordShopTaxDetails(ShopModel shop) async {
    final cleanGstin = shop.isGstRegistered
        ? shop.gstin.trim().toUpperCase()
        : '';
    var cleanPan = shop.isGstRegistered ? shop.panNo.trim().toUpperCase() : '';
    if (shop.isGstRegistered && cleanPan.isEmpty && cleanGstin.length >= 12) {
      cleanPan = cleanGstin.substring(2, 12);
    }
    final cleanPhoto = shop.storePhoto?.trim() ?? '';
    if (!shop.isGstRegistered &&
        cleanGstin.isEmpty &&
        cleanPan.isEmpty &&
        cleanPhoto.isEmpty) {
      _outletTaxDetails.remove(shop.id);
    } else {
      _outletTaxDetails[shop.id] = {
        'reg': shop.isGstRegistered,
        'gstin': cleanGstin,
        'pan': cleanPan,
        if (cleanPhoto.isNotEmpty) 'photo': cleanPhoto,
      };
    }
    await _storage.saveOutletTaxDetails(_outletTaxDetails);
    _dirtyOutletTaxDetailsFlag = true;
    await _storage.saveBoolFlag(_keyDirtyOutletTaxDetailsFlag, true);
  }

  Future<void> _syncOutletTaxDetails() async {
    if (!_dirtyOutletTaxDetailsFlag) return;
    final saved = await _supabase.saveOutletTaxDetails(_outletTaxDetails);
    if (!saved) return;
    _dirtyOutletTaxDetailsFlag = false;
    await _storage.saveBoolFlag(_keyDirtyOutletTaxDetailsFlag, false);
  }

  Future<void> _syncLinkedLedgersForShop(ShopModel shop) async {
    bool changed = false;
    final cleanGstin = shop.isGstRegistered
        ? shop.gstin.trim().toUpperCase()
        : '';
    final parsed = TallyGstUtils.parseGstin(cleanGstin);
    final cleanPan = shop.isGstRegistered
        ? (shop.panNo.trim().isNotEmpty
              ? shop.panNo.trim().toUpperCase()
              : (parsed.pan ?? ''))
        : '';
    final regType = shop.isGstRegistered
        ? 'Regular'
        : 'Unregistered/Consumer';
    for (int i = 0; i < _tallyLedgers.length; i++) {
      final l = _tallyLedgers[i];
      if (l.linkedShopId == shop.id) {
        final nextState = (parsed.state != null && parsed.state!.isNotEmpty)
            ? parsed.state!
            : l.state;
        _tallyLedgers[i] = l.copyWith(
          name: shop.name,
          routeId: shop.routeId,
          routeName: shop.routeName,
          mobileNumber: shop.mobileNumber,
          address: shop.address,
          gstRegistrationType: regType,
          gstin: cleanGstin,
          panNo: cleanPan,
          state: nextState,
        );
        changed = true;
      }
    }
    if (changed) {
      _dirtyTallyLedgersFlag = true;
      await _storage.saveTallyLedgers(_tallyLedgers);
      await _storage.saveBoolFlag(_keyDirtyTallyLedgersFlag, true);
      if (await _supabase.saveTallyLedgers(_tallyLedgers)) {
        _dirtyTallyLedgersFlag = false;
        await _storage.saveBoolFlag(_keyDirtyTallyLedgersFlag, false);
      }
    }
  }

  void setCurrentUser(UserModel? user) {
    _currentUser = user;
    _filteredCollectionsCache = null;
    if (user == null) {
      _lastCloudSyncedUserId = null;
    } else {
      _salesmanName = user.name;
      _salesmanPhone = user.phone;
      _salesmanRole = user.roleDisplayName;
      if (_shouldFilterByAssignedRoutes &&
          _filterRouteId != null &&
          !user.effectiveAssignedRouteIds.contains(_filterRouteId)) {
        _filterRouteId = null;
      }
      if (_lastCloudSyncedUserId != user.id && !_supabase.isTestMode) {
        _lastCloudSyncedUserId = user.id;
        Future.microtask(() async {
          if (_activeSyncFuture != null) {
            await _activeSyncFuture;
            return;
          }
          if (_lastSyncCompletedAt != null &&
              DateTime.now().difference(_lastSyncCompletedAt!) <
                  const Duration(seconds: 20)) {
            return;
          }
          if (!_supabase.isInitialized) {
            await _supabase.init();
          }
          if (_supabase.isInitialized) {
            await syncAllWithCloud(notify: true, syncShopsAndRoutes: true);
          }
        });
      }
    }
    notifyListeners();
  }

  void setSelectedStaffFilter(String? staffName) {
    if (staffName == null || staffName.trim().isEmpty || staffName == 'All') {
      _selectedStaffFilter = null;
    } else {
      _selectedStaffFilter = staffName.trim();
    }
    notifyListeners();
  }

  // Filters for Dashboard & Collection List
  DateTime _selectedDate = DateTime.now();
  String? _filterBusiness; // null means 'All'
  String? _filterRouteId; // null means 'All'
  String _searchQuery = '';

  bool get _shouldFilterByAssignedRoutes {
    if (_currentUser == null) return false;
    if (_currentUser!.bypassRouteScoping) return false;
    return true;
  }

  bool get _requiresAssignedRouteScope =>
      _shouldFilterByAssignedRoutes &&
      (_currentUser!.isCollection ||
          _currentUser!.effectiveAssignedRouteIds.isNotEmpty);

  bool _canViewRoute(String routeId) =>
      !_shouldFilterByAssignedRoutes ||
      _currentUser!.effectiveAssignedRouteIds.contains(routeId);

  List<RouteModel> get routes {
    final list = List<RouteModel>.from(_routes);
    if (_shouldFilterByAssignedRoutes) {
      final assigned = _currentUser!.effectiveAssignedRouteIds;
      list.retainWhere((r) => assigned.contains(r.id));
    }
    list.sort((a, b) => a.priority.compareTo(b.priority));
    return list;
  }

  List<RouteModel> get allRoutes {
    final list = List<RouteModel>.from(_routes);
    list.sort((a, b) => a.priority.compareTo(b.priority));
    return list;
  }

  String getRouteName(String routeId) {
    return _routes
        .firstWhere(
          (r) => r.id == routeId,
          orElse: () => RouteModel(id: routeId, name: 'Unknown Route'),
        )
        .name;
  }

  List<ShopModel> get shops {
    if (_shouldFilterByAssignedRoutes) {
      if (_currentUser!.isLocation) {
        if (_currentUser!.assignedShopIds.isNotEmpty) {
          final allowed = _currentUser!.assignedShopIds.toSet();
          return _shops.where((s) => allowed.contains(s.id)).toList();
        }
        return _currentUser!.effectiveAssignedRouteIds.isNotEmpty
            ? _shops.where((s) => _canViewRoute(s.routeId)).toList()
            : const [];
      }
      return _shops.where((s) => _canViewRoute(s.routeId)).toList();
    }
    return _shops;
  }

  List<ShopModel> get allShops => _shops;

  List<CollectionModel> get collections => _requiresAssignedRouteScope
      ? _collections.where((c) => _canViewRoute(c.routeId)).toList()
      : _collections;

  Iterable<CollectionModel> get _billCollections =>
      _collections.expand((receipt) => receipt.billEntries);

  bool isBillAwaitingDelivery(PendingBillModel b) {
    if (b.status.trim().toLowerCase() == 'cancelled') return false;
    if (b.isPaid || b.collectedAmount > 0.001) return false;
    if (b.isAwaitingDelivery) return true;
    final isErpSalesPending =
        b.id.startsWith('pb_sb_') ||
        _salesBills.any((sb) => sb.pendingBillId == b.id);
    if (!isErpSalesPending) return false;
    final disp = getDispatchForBill(b.id);
    if (disp != null &&
        (disp.status == 'delivered_pending' ||
            disp.status == 'delivered_paid')) {
      return false;
    }
    return true;
  }

  /// Returns true ONLY for bills belonging to the ERP Sales -> Delivery Dispatch
  /// lifecycle (ERP Sales Bills / awaiting delivery / dispatched). Collection-only
  /// Pending Bills added manually or imported from Tally Outstanding return false so
  /// they stay exclusively inside Pending Bills / Collection.
  bool isBillForDeliveryDispatch(PendingBillModel b) {
    if (b.isAwaitingDelivery) return true;
    if (b.id.startsWith('pb_sb_')) return true;
    if (_salesBills.any((sb) => sb.pendingBillId == b.id)) return true;
    if (getDispatchForBill(b.id) != null) return true;
    return false;
  }

  List<PendingBillModel> get pendingBills {
    final eligible = _pendingBills.where(
      (b) =>
          b.status.trim().toLowerCase() != 'cancelled' &&
          !isBillAwaitingDelivery(b),
    );
    if (_shouldFilterByAssignedRoutes) {
      return eligible.where((b) => _canViewRoute(b.routeId)).toList();
    }
    return eligible.toList();
  }

  List<PendingBillModel> get allPendingBills {
    final eligible = _pendingBills.where(
      (b) => b.status.trim().toLowerCase() != 'cancelled',
    );
    return _requiresAssignedRouteScope
        ? eligible.where((b) => _canViewRoute(b.routeId)).toList()
        : eligible.toList();
  }

  List<CashHandoverModel> get cashHandovers => _cashHandovers;
  List<VehicleCollectionModel> get vehicleCollections => _vehicleCollections;
  List<String> get vehicles => List.unmodifiable(_vehicles);
  List<String> get employees => List.unmodifiable(_employees);
  List<PurchasePartyModel> get purchaseParties =>
      List.unmodifiable(_purchaseParties);
  List<TallyLedgerModel> get tallyLedgers => List.unmodifiable(_tallyLedgers);

  TallyLedgerModel? tallyLedgerForShop(String shopId) {
    for (final l in _tallyLedgers) {
      if (l.linkedShopId == shopId) return l;
    }
    return null;
  }

  TallyLedgerModel? tallyLedgerForPurchaseParty(String partyId) {
    for (final l in _tallyLedgers) {
      if (l.linkedPurchasePartyId == partyId) return l;
    }
    return null;
  }

  /// Normalizes firm labels (`Purva Enterprises` / `Manas Sales`) across legacy & synced records.
  static String normalizeFirmName(String raw) {
    final lower = raw.trim().toLowerCase();
    if (lower == 'manas' || lower.contains('manas')) {
      return OrderCatalogService.manas;
    }
    if (lower == 'purva' || lower.contains('purva')) {
      return OrderCatalogService.purva;
    }
    return '';
  }

  List<PurchasePartyModel> _collectKnownPurchaseParties({String? firmFilter}) {
    final targetFirm = firmFilter == null ? '' : normalizeFirmName(firmFilter);
    final byKey = <String, PurchasePartyModel>{};
    final linkedLedgerByPartyId = <String, TallyLedgerModel>{};
    for (final l in _tallyLedgers) {
      final pid = l.linkedPurchasePartyId?.trim() ?? '';
      if (pid.isNotEmpty) {
        linkedLedgerByPartyId[pid] = l;
      }
    }

    for (final p in _purchaseParties) {
      final k = p.name.trim().toLowerCase();
      if (k.isEmpty) continue;
      final linkedLedger = linkedLedgerByPartyId[p.id];
      final rawFirm = p.firm.trim().isNotEmpty
          ? p.firm
          : (linkedLedger?.firm ?? OrderCatalogService.purva);
      final resolvedFirm = normalizeFirmName(rawFirm).isNotEmpty
          ? normalizeFirmName(rawFirm)
          : OrderCatalogService.purva;
      if (targetFirm.isNotEmpty && resolvedFirm != targetFirm) continue;
      final entryKey = targetFirm.isNotEmpty ? k : '$resolvedFirm|$k';
      byKey[entryKey] =
          p.firm == resolvedFirm ? p : p.copyWith(firm: resolvedFirm);
    }

    for (final pb in _purchaseBills) {
      final resolvedFirm = normalizeFirmName(pb.firm).isNotEmpty
          ? normalizeFirmName(pb.firm)
          : pb.firm.trim();
      if (targetFirm.isNotEmpty && resolvedFirm != targetFirm) continue;
      final rawName = pb.supplierName.trim();
      final k = rawName.toLowerCase();
      if (k.isEmpty) continue;
      final entryKey = targetFirm.isNotEmpty ? k : '$resolvedFirm|$k';
      if (!byKey.containsKey(entryKey)) {
        byKey[entryKey] = PurchasePartyModel(
          id: 'hist_${resolvedFirm.toLowerCase()}_$k',
          name: rawName,
          firm: resolvedFirm,
          gstin: pb.supplierGst,
          mobileNumber: pb.supplierPhone,
          createdAt: pb.purchaseDate,
        );
      }
    }

    for (final l in _tallyLedgers) {
      if (l.groupName != TallyLedgerGroups.sundryCreditors) continue;
      final resolvedFirm = normalizeFirmName(l.firm).isNotEmpty
          ? normalizeFirmName(l.firm)
          : l.firm.trim();
      if (targetFirm.isNotEmpty && resolvedFirm != targetFirm) continue;
      final rawName = l.name.trim();
      final k = rawName.toLowerCase();
      if (k.isEmpty) continue;
      final entryKey = targetFirm.isNotEmpty ? k : '$resolvedFirm|$k';
      if (byKey.containsKey(entryKey)) continue;
      byKey[entryKey] = PurchasePartyModel(
        id: (l.linkedPurchasePartyId?.trim().isNotEmpty == true)
            ? l.linkedPurchasePartyId!.trim()
            : l.id,
        name: rawName,
        firm: resolvedFirm,
        gstin: l.gstin,
        mobileNumber: l.mobileNumber,
        address: l.address,
        createdAt: l.createdAt,
      );
    }

    final list = byKey.values.toList()
      ..sort((a, b) {
        final nameCmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        if (nameCmp != 0) return nameCmp;
        return a.firm.toLowerCase().compareTo(b.firm.toLowerCase());
      });
    return list;
  }

  /// Merges saved Purchase Parties (Creditors) with distinct suppliers from historical
  /// purchase vouchers across both firms.
  List<PurchasePartyModel> get allKnownPurchaseParties =>
      _collectKnownPurchaseParties();

  /// Returns only Purchase Parties / Creditors belonging to [firm] (`Purva Enterprises` or `Manas Sales`).
  List<PurchasePartyModel> allKnownPurchasePartiesForFirm(String firm) =>
      _collectKnownPurchaseParties(firmFilter: firm);

  /// Unifies active outlets (`_shops`) with any `Sundry Debtors` ledgers in
  /// `_tallyLedgers` whose linked outlet is missing or unlinked, so Sales Billing
  /// never hides a ledger that exists in ERP > Ledger.
  List<ShopModel> get allBillingCustomers {
    final result = List<ShopModel>.from(_shops);
    final knownShopIds = <String>{for (final s in _shops) s.id};
    final knownNames = <String>{
      for (final s in _shops) s.name.trim().toLowerCase(),
    };
    final knownNameRoutes = <String>{
      for (final s in _shops) '${s.name.trim().toLowerCase()}|${s.routeId}',
    };

    final extras = <ShopModel>[];
    for (final l in _tallyLedgers) {
      if (l.groupName != TallyLedgerGroups.sundryDebtors) continue;
      final cleanName = l.name.trim();
      if (cleanName.isEmpty) continue;
      final linkedId = l.linkedShopId?.trim() ?? '';
      if (linkedId.isNotEmpty && knownShopIds.contains(linkedId)) continue;

      String resolvedRouteId = l.routeId?.trim() ?? '';
      String resolvedRouteName = l.routeName?.trim() ?? '';
      final routeById = _routes.where((r) => r.id == resolvedRouteId).toList();
      if (routeById.isNotEmpty) {
        resolvedRouteName = routeById.first.name;
      } else {
        final routeByName = _routes
            .where(
              (r) =>
                  r.name.trim().toLowerCase() ==
                  resolvedRouteName.toLowerCase(),
            )
            .toList();
        if (routeByName.isNotEmpty) {
          resolvedRouteId = routeByName.first.id;
          resolvedRouteName = routeByName.first.name;
        } else if (_routes.isNotEmpty) {
          resolvedRouteId = _routes.first.id;
          resolvedRouteName = _routes.first.name;
        } else {
          resolvedRouteId = 'default_route';
          if (resolvedRouteName.isEmpty) resolvedRouteName = 'Default';
        }
      }

      final nameKey = cleanName.toLowerCase();
      if (knownNameRoutes.contains('$nameKey|$resolvedRouteId') ||
          knownNames.contains(nameKey)) {
        continue;
      }

      final synthId = linkedId.isNotEmpty ? linkedId : l.id;
      knownShopIds.add(synthId);
      knownNames.add(nameKey);
      knownNameRoutes.add('$nameKey|$resolvedRouteId');
      extras.add(
        ShopModel(
          id: synthId,
          name: cleanName,
          routeId: resolvedRouteId,
          routeName: resolvedRouteName,
          mobileNumber: l.mobileNumber,
          address: l.address,
          createdAt: l.createdAt,
        ),
      );
    }
    extras.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    result.addAll(extras);
    return result;
  }

  TallyLedgerModel? findLedgerForShop(ShopModel shop, {String? firm}) {
    final normName = shop.name.trim().toLowerCase();
    TallyLedgerModel? fallback;
    for (final l in _tallyLedgers) {
      final matchesLink = l.linkedShopId == shop.id || l.id == shop.id;
      final matchesName =
          normName.isNotEmpty && l.name.trim().toLowerCase() == normName;
      if (!matchesLink && !matchesName) continue;
      if (firm != null &&
          l.firm.trim().toLowerCase() == firm.trim().toLowerCase()) {
        return l;
      }
      fallback ??= l;
    }
    return fallback;
  }

  String ledgerAliasForShop(ShopModel shop, {String? firm}) =>
      findLedgerForShop(shop, firm: firm)?.alias.trim() ?? '';

  /// Resolves the exact Tally party ledger name for a sales bill / party:
  /// 1) Explicit English/Tally name override for `shopName`,
  /// 2) Linked non-Devanagari `TallyLedgerModel` name (`name` or `mailingName`),
  /// 3) Phonetic English fallback (via MarathiSearchHelper).
  String resolveTallyPartyName(
    String shopName, {
    String? shopId,
    String? firm,
  }) {
    final override = englishNameOverrideFor(shopName).trim();
    if (override.isNotEmpty && !MarathiSearchHelper.hasDevanagari(override)) {
      return override;
    }
    final dummyShop = ShopModel(
      id: shopId ?? '',
      name: shopName,
      routeId: '',
      routeName: '',
      mobileNumber: '',
      address: '',
    );
    final ledger = findLedgerForShop(dummyShop, firm: firm);
    if (ledger != null) {
      final mName = ledger.mailingName.trim();
      if (mName.isNotEmpty && !MarathiSearchHelper.hasDevanagari(mName)) {
        return mName;
      }
      final lName = ledger.name.trim();
      if (lName.isNotEmpty && !MarathiSearchHelper.hasDevanagari(lName)) {
        return lName;
      }
    }
    final proper = MarathiSearchHelper.toProperEnglishName(shopName.trim());
    if (!MarathiSearchHelper.hasDevanagari(proper)) return proper;
    return MarathiSearchHelper.toEnglishDisplay(shopName.trim());
  }

  Map<String, String> buildSalesTallyPartyNameOverrides(
    List<SalesBillModel> bills,
  ) {
    return {
      for (final b in bills)
        b.id: '${resolveTallyPartyName(b.shopName, shopId: b.shopId, firm: b.firm)}'
            '${b.billingType == BillingType.withoutGst ? ' [Without GST]' : ''}',
    };
  }

  /// Ensures a billing customer (such as a `Sundry Debtors` ledger whose linked
  /// outlet was missing) is saved in `_shops` and linked back to `_tallyLedgers`.
  Future<ShopModel> ensureBillingCustomerShop(ShopModel selected) async {
    final existingIdx = _shops.indexWhere((s) => s.id == selected.id);
    if (existingIdx != -1) return _shops[existingIdx];

    String resolvedRouteId = selected.routeId;
    String resolvedRouteName = selected.routeName;
    if (_routes.isEmpty) {
      final defaultRoute = await addRoute(
        name: resolvedRouteName.trim().isNotEmpty
            ? resolvedRouteName.trim()
            : 'Default',
      );
      resolvedRouteId = defaultRoute.id;
      resolvedRouteName = defaultRoute.name;
    } else if (!_routes.any((r) => r.id == resolvedRouteId)) {
      resolvedRouteId = _routes.first.id;
      resolvedRouteName = _routes.first.name;
    } else {
      resolvedRouteName = _routes
          .firstWhere((r) => r.id == resolvedRouteId)
          .name;
    }

    final shopId = selected.id.startsWith('tled_') ? _uuid.v4() : selected.id;
    final ensured = ShopModel(
      id: shopId,
      name: selected.name.trim(),
      routeId: resolvedRouteId,
      routeName: resolvedRouteName,
      mobileNumber: selected.mobileNumber.trim().isEmpty
          ? '0000000000'
          : selected.mobileNumber.trim(),
      address: selected.address.trim(),
      createdAt: selected.createdAt,
    );

    _locallyDeletedShopIds.remove(ensured.id);
    _shops.add(ensured);
    _dirtyShopIds.add(ensured.id);
    await _storage.saveDeletedShopIds(_locallyDeletedShopIds);
    await _storage.saveIdSet(_keyDirtyShops, _dirtyShopIds);
    await _storage.saveShops(_shops);

    bool ledgerUpdated = false;
    for (int i = 0; i < _tallyLedgers.length; i++) {
      final l = _tallyLedgers[i];
      if (l.id == selected.id ||
          l.linkedShopId == selected.id ||
          (l.groupName == TallyLedgerGroups.sundryDebtors &&
              l.name.trim().toLowerCase() == ensured.name.toLowerCase())) {
        if (l.linkedShopId != ensured.id) {
          _tallyLedgers[i] = l.copyWith(
            linkedShopId: ensured.id,
            routeId: ensured.routeId,
            routeName: ensured.routeName,
          );
          ledgerUpdated = true;
        }
      }
    }
    if (ledgerUpdated) {
      _dirtyTallyLedgersFlag = true;
      await _storage.saveTallyLedgers(_tallyLedgers);
      await _storage.saveBoolFlag(_keyDirtyTallyLedgersFlag, true);
    }

    notifyListeners();
    if (await _supabase.saveShop(ensured)) {
      _dirtyShopIds.remove(ensured.id);
      await _storage.saveIdSet(_keyDirtyShops, _dirtyShopIds);
    }
    if (ledgerUpdated && await _supabase.saveTallyLedgers(_tallyLedgers)) {
      _dirtyTallyLedgersFlag = false;
      await _storage.saveBoolFlag(_keyDirtyTallyLedgersFlag, false);
    }
    return ensured;
  }

  List<SalesOrderModel> get salesOrders => _salesOrders;
  List<CatalogProduct> get customProducts => _customProducts;
  List<PurchaseBillModel> get purchaseBills =>
      List.unmodifiable(_purchaseBills);
  List<SalesBillModel> get salesBills => List.unmodifiable(_salesBills);
  List<DeliveryDispatchModel> get deliveryDispatches =>
      List.unmodifiable(_deliveryDispatches);
  List<DeliveryDispatchModel> get deliveryIssueDispatches => List.unmodifiable(
    _deliveryDispatches.where((d) => d.deliveryIssue != null),
  );
  int get pendingDeliveryIssueCount =>
      _deliveryDispatches.where((d) => d.hasPendingIssue).length;

  /// Balance due shown to driver at the outlet: if a pending item-cancel /
  /// qty-change issue exists on this dispatch, reflects the revised invoice
  /// total minus anything already settled so the driver tells the owner the
  /// exact payable amount right away.
  double effectiveDriverBalanceDue(PendingBillModel bill) {
    final issue = getDispatchForBill(bill.id)?.deliveryIssue;
    if (issue != null && issue.isPending) {
      final adjusted =
          issue.revisedGrandTotal -
          bill.creditAdjustment -
          bill.advanceAdjustment -
          bill.collectedAmount -
          bill.discountAdjustment;
      return adjusted > 0 ? adjusted : 0.0;
    }
    return bill.balanceDue;
  }
  List<DebitCreditNoteModel> get creditNotes => List.unmodifiable(_creditNotes);
  List<DebitCreditNoteModel> get debitNotes => List.unmodifiable(_debitNotes);
  List<PurchaseOrderModel> get purchaseOrders =>
      List.unmodifiable(_purchaseOrders);
  Map<String, int> get poThresholds => Map.unmodifiable(_poThresholds);

  String poThresholdKey(String firm, String productId, String? variantLabel) {
    final v = (variantLabel ?? '').trim().toLowerCase();
    return '$firm|$productId|$v';
  }

  Future<void> setPoThreshold(String key, int cases) async {
    final value = cases < 0 ? 0 : cases;
    if (value == 0) {
      if (!_poThresholds.containsKey(key)) return;
      _poThresholds.remove(key);
    } else {
      if (_poThresholds[key] == value) return;
      _poThresholds[key] = value;
    }
    notifyListeners();
    await _storage.savePoThresholds(_poThresholds);
  }

  String nextPurchaseOrderNumber(String firm) {
    final prefix = firm == 'Manas Sales' ? 'MS' : 'PE';
    final today = DateFormat('yyMMdd').format(DateTime.now());
    final existing = _purchaseOrders
        .where((o) => o.poNumber.startsWith('PO-$prefix-$today-'))
        .length;
    return 'PO-$prefix-$today-${(existing + 1).toString().padLeft(3, '0')}';
  }

  Future<PurchaseOrderModel> savePurchaseOrder({
    required String firm,
    required DateTime poDate,
    DateTime? expectedDate,
    required List<PurchaseOrderItem> items,
    String? notes,
  }) async {
    final order = PurchaseOrderModel(
      id: const Uuid().v4(),
      poNumber: nextPurchaseOrderNumber(firm),
      firm: firm,
      poDate: poDate,
      expectedDate: expectedDate,
      items: items,
      notes: notes,
      createdBy: _currentUser?.name ?? 'Office Staff',
    );
    _purchaseOrders.insert(0, order);
    await _storage.savePurchaseOrders(_purchaseOrders);
    notifyListeners();
    return order;
  }

  Future<void> cancelPurchaseOrder(String orderId) async {
    final idx = _purchaseOrders.indexWhere((o) => o.id == orderId);
    if (idx == -1 || _purchaseOrders[idx].isCancelled) return;
    _purchaseOrders[idx] = _purchaseOrders[idx].copyWith(status: 'cancelled');
    await _storage.savePurchaseOrders(_purchaseOrders);
    await _storage.flushDesktopVaultNow();
    notifyListeners();
  }

  Future<bool> deletePurchaseOrder(String orderId) async {
    final before = _purchaseOrders.length;
    _purchaseOrders.removeWhere((o) => o.id == orderId);
    if (_purchaseOrders.length == before) return false;
    await _storage.savePurchaseOrders(_purchaseOrders);
    await _storage.flushDesktopVaultNow();
    notifyListeners();
    return true;
  }

  Future<void> _reverseStockForDebitCreditNote(
    DebitCreditNoteModel note,
  ) async {
    if (!note.stockPosted) return;
    for (final it in note.items) {
      if (it.isSchemeFree) continue;
      final current = OrderCatalogService.getLiveStock(
        it.productId,
        variantLabel: it.variantLabel,
        includeOrderReservations: false,
      );
      final delta = note.isCredit
          ? -it.totalUnits.toDouble()
          : it.restoreUnits.toDouble();
      final newStock = (current + delta).clamp(0.0, double.infinity);
      await adjustProductVariantStock(
        productId: it.productId,
        variantLabel: it.variantLabel,
        newStockUnits: newStock,
      );
    }
  }

  /// Cancels a Credit/Debit Note and reverses its stock posting.
  /// Credit note cancellation removes the previously added stock;
  /// Debit note cancellation brings the previously removed stock back.
  Future<DebitCreditNoteModel?> cancelDebitCreditNote(
    String noteId,
  ) => _businessWrite(() async {
    var creditIdx = _creditNotes.indexWhere((n) => n.id == noteId);
    var isCredit = true;
    if (creditIdx == -1) {
      creditIdx = _debitNotes.indexWhere((n) => n.id == noteId);
      isCredit = false;
    }
    if (creditIdx == -1) return null;
    final note = isCredit ? _creditNotes[creditIdx] : _debitNotes[creditIdx];
    if (note.isCancelled) return note;

    await _reverseStockForDebitCreditNote(note);

    final cancelled = note.copyWith(
      cancelledAt: DateTime.now(),
      stockPosted: false,
    );
    if (isCredit) {
      _creditNotes[creditIdx] = cancelled;
      _dirtyCreditNoteIds.add(cancelled.id);
      await _storage.saveCreditNotes(_creditNotes);
      await _storage.saveIdSet(_keyDirtyCreditNotes, _dirtyCreditNoteIds);
    } else {
      _debitNotes[creditIdx] = cancelled;
      _dirtyDebitNoteIds.add(cancelled.id);
      await _storage.saveDebitNotes(_debitNotes);
      await _storage.saveIdSet(_keyDirtyDebitNotes, _dirtyDebitNoteIds);
    }
    await _storage.flushDesktopVaultNow();
    notifyListeners();

    try {
      if (await _supabase.saveDebitCreditNotesBulk([cancelled])) {
        if (isCredit) {
          _dirtyCreditNoteIds.remove(cancelled.id);
          await _storage.saveIdSet(_keyDirtyCreditNotes, _dirtyCreditNoteIds);
        } else {
          _dirtyDebitNoteIds.remove(cancelled.id);
          await _storage.saveIdSet(_keyDirtyDebitNotes, _dirtyDebitNoteIds);
        }
      }
    } catch (e) {
      debugPrint('Note cancel cloud upsert notice: $e');
    }
    return cancelled;
  });

  /// Permanently deletes a Credit or Debit Note (reversing uncancelled stock
  /// posting) locally and in Supabase.
  Future<bool> deleteDebitCreditNote(String noteId) => _businessWrite(() async {
    var idx = _creditNotes.indexWhere((n) => n.id == noteId);
    var isCredit = true;
    if (idx == -1) {
      idx = _debitNotes.indexWhere((n) => n.id == noteId);
      isCredit = false;
    }
    if (idx == -1) return false;
    final note = isCredit ? _creditNotes[idx] : _debitNotes[idx];

    if (!note.isCancelled) {
      await _reverseStockForDebitCreditNote(note);
    }

    if (isCredit) {
      _creditNotes.removeAt(idx);
      _dirtyCreditNoteIds.remove(noteId);
      _locallyDeletedCreditNoteIds.add(noteId);
      await _storage.saveCreditNotes(_creditNotes);
      await _storage.saveIdSet(_keyDirtyCreditNotes, _dirtyCreditNoteIds);
      await _storage.saveIdSet(
        _keyDeletedCreditNotes,
        _locallyDeletedCreditNoteIds,
      );
    } else {
      _debitNotes.removeAt(idx);
      _dirtyDebitNoteIds.remove(noteId);
      _locallyDeletedDebitNoteIds.add(noteId);
      await _storage.saveDebitNotes(_debitNotes);
      await _storage.saveIdSet(_keyDirtyDebitNotes, _dirtyDebitNoteIds);
      await _storage.saveIdSet(
        _keyDeletedDebitNotes,
        _locallyDeletedDebitNoteIds,
      );
    }
    await _storage.flushDesktopVaultNow();
    notifyListeners();

    try {
      if (await _supabase.deleteDebitCreditNotesBulk([
        noteId,
      ], isCredit: isCredit)) {
        if (isCredit) {
          _locallyDeletedCreditNoteIds.remove(noteId);
          await _storage.saveIdSet(
            _keyDeletedCreditNotes,
            _locallyDeletedCreditNoteIds,
          );
        } else {
          _locallyDeletedDebitNoteIds.remove(noteId);
          await _storage.saveIdSet(
            _keyDeletedDebitNotes,
            _locallyDeletedDebitNoteIds,
          );
        }
      }
    } catch (e) {
      debugPrint('Note delete cloud sync notice: $e');
    }
    return true;
  });

  List<String> get businesses => _businesses;
  String get salesmanName => _salesmanName;
  String get salesmanPhone => _salesmanPhone;
  String get salesmanRole => _salesmanRole;
  bool get isLoading => _isLoading;
  DateTime get selectedDate => _selectedDate;
  String? get filterBusiness => _filterBusiness;
  String? get filterRouteId => _filterRouteId;
  String get searchQuery => _searchQuery;
  bool get isCloudConnected => _supabase.isCloudOnline;
  bool get isSupabaseConnected => _supabase.isInitialized;
  bool get isFirebaseConnected => isCloudConnected;
  String? get cloudError => _supabase.lastError;
  String? get firebaseError => cloudError;
  DateTime? get lastBackupTime => _lastBackupTime;

  Future<bool> triggerManualBackup() async {
    if (_currentUser?.isSuperAdmin != true || _restorePaused) return false;
    try {
      final vault = await buildOfflineDatabaseBackupBytes();
      await _backupService.createBackup(vault: vault, user: _currentUser!);
      _lastBackupTime = await _backupService.getLastBackupTime();
      backupError = null;
      notifyListeners();
      return true;
    } catch (e) {
      backupError = 'Automatic backup could not complete. Check connection and retry.';
      notifyListeners();
      return false;
    }
  }

  Future<void>? _initFuture;

  CollectionProvider({
    StorageService? storage,
    SupabaseService? supabase,
    bool autoInitialize = true,
  }) : _storage = storage ?? StorageService(),
       _supabase = supabase ?? SupabaseService() {
    if (autoInitialize) {
      initialize();
    }
  }

  Future<void> _syncPurvaStkSumRates() async {
    final purvaBaseById = <String, CatalogProduct>{
      for (final product in purvaBuiltInCatalog) product.id: product,
    };
    // These StkSum rates are blank or internally inconsistent; leave them for review.
    const leaveRateUnchanged = {
      'purva_fena_detergents_wash_fena_detergent_powder|₹535 • 5 kg',
      'purva_imami_cooling_talc_deo_navratna_cool_talc|₹50 • mint freash',
      'purva_wipro_hand_wash_chandrika_hand_wash|₹109 • 675 ml',
    };

    bool mutated = false;
    _customProducts = _customProducts.map((product) {
      if (product.firm != OrderCatalogService.purva) return product;
      final base = purvaBaseById[product.id];
      if (base == null) return product;

      final baseVariantsByLabel = {
        for (final variant in base.variants)
          variant.label.trim().toLowerCase(): variant,
      };
      final nextVariants = product.variants.map((variant) {
        final key = '${product.id}|${variant.label.trim().toLowerCase()}';
        final source = baseVariantsByLabel[variant.label.trim().toLowerCase()];
        if (source == null ||
            leaveRateUnchanged.contains(key) ||
            (variant.rate - source.rate).abs() <= 0.001) {
          return variant;
        }
        mutated = true;
        return variant.copyWith(rate: source.rate);
      }).toList();

      final productRateKey =
          '${product.id}|${product.packing.trim().toLowerCase()}';
      final productRateSource = product.packing.trim().isEmpty
          ? null
          : baseVariantsByLabel[product.packing.trim().toLowerCase()];
      final nextRate =
          productRateSource != null &&
              !leaveRateUnchanged.contains(productRateKey)
          ? productRateSource.rate
          : product.rate;
      final nextProduct = product.copyWith(
        rate: nextRate,
        variants: nextVariants,
      );
      if (_productsDiffer(product, nextProduct)) {
        mutated = true;
        _dirtyProductIds.add(product.id);
      }
      return nextProduct;
    }).toList();

    if (mutated) {
      await _storage.saveCustomProducts(_customProducts);
      await _storage.saveIdSet(_keyDirtyProducts, _dirtyProductIds);
    }
  }

  CatalogProduct _withoutBatchTrackingForSupportedFirms(
    CatalogProduct product,
  ) {
    final firm = product.firm.trim().toLowerCase();
    if (firm != OrderCatalogService.purva.toLowerCase() &&
        firm != OrderCatalogService.manas.toLowerCase()) {
      return product;
    }
    return product.withoutBatchTracking();
  }

  Set<String> _removeLegacyProductBatches() {
    final changedIds = <String>{};
    _customProducts = _customProducts.map((product) {
      final normalized = _withoutBatchTrackingForSupportedFirms(product);
      if (!identical(normalized, product)) {
        changedIds.add(normalized.id);
        _dirtyProductIds.add(normalized.id);
      }
      return normalized;
    }).toList();
    return changedIds;
  }

  /// One-time patch for 5 Purva HSN corrections from HSN & GST rate Purva.xlsx
  /// so cached devices receive exact HSN codes without altering rates or GST.
  Future<void> _applyPurvaHsnSyncV4() async {
    const hsnCorrections = <String, ({String oldHsn, String nextHsn})>{
      'purva_wipro_body_wash_lotion_talc_santoor_body_lotion|₹10 • perf w&uv20 ml (cl500)':
          (oldHsn: '330499', nextHsn: '33049930'),
      'purva_wipro_body_wash_lotion_talc_santoor_perfumed_talc|₹10 • 25 g new':
          (oldHsn: '330491', nextHsn: '33049120'),
      'purva_wipro_hand_wash_santoor_hand_wash|₹99 • classic 200 ml+200 ml new':
          (oldHsn: '34012000', nextHsn: '34013090'),
      'purva_wipro_hand_wash_santoor_hand_wash|₹99 • mild 200 ml+200 ml new': (
        oldHsn: '34013090',
        nextHsn: '34011190',
      ),
      'purva_wipro_hand_wash_santoor_hand_wash|₹99 • mild 650 ml': (
        oldHsn: '33049990',
        nextHsn: '34013090',
      ),
    };
    bool mutated = false;
    final nextCustom = <CatalogProduct>[];
    for (final p in _customProducts) {
      if (p.firm != OrderCatalogService.purva || !p.variants.isNotEmpty) {
        nextCustom.add(p);
        continue;
      }
      bool prodChanged = false;
      final nextVars = <ProductPackVariant>[];
      for (final v in p.variants) {
        final key = '${p.id}|${v.label.trim().toLowerCase()}';
        final patch = hsnCorrections[key];
        if (patch != null && (v.hsnCode.isEmpty || v.hsnCode == patch.oldHsn)) {
          nextVars.add(v.copyWith(hsnCode: patch.nextHsn));
          prodChanged = true;
        } else {
          nextVars.add(v);
        }
      }
      if (prodChanged) {
        mutated = true;
        final updated = p.copyWith(
          hsnCode: nextVars.first.hsnCode,
          variants: nextVars,
        );
        _dirtyProductIds.add(updated.id);
        nextCustom.add(updated);
      } else {
        nextCustom.add(p);
      }
    }
    if (mutated) {
      _customProducts = nextCustom;
      await _storage.saveCustomProducts(_customProducts);
      await _storage.saveIdSet(_keyDirtyProducts, _dirtyProductIds);
    }
  }

  /// Backfills missing GST% / HSN on Purva custom products from the official
  /// `HSN & GST rate Purva.xlsx` master so old overrides stop showing GST 0%.
  Future<bool> _applyPurvaTaxBackfill() async {
    var mutated = false;
    final nextCustom = <CatalogProduct>[];
    for (final product in _customProducts) {
      final updated = OrderCatalogService.applyPurvaTaxDefaults(product);
      if (_productsDiffer(updated, product)) {
        mutated = true;
        _dirtyProductIds.add(updated.id);
        nextCustom.add(updated);
      } else {
        nextCustom.add(product);
      }
    }
    if (mutated) {
      _customProducts = nextCustom;
      await _storage.saveCustomProducts(_customProducts);
      await _storage.saveIdSet(_keyDirtyProducts, _dirtyProductIds);
    }
    return mutated;
  }

  Future<void> initialize() => _initFuture ??= _performInitialize();

  Future<void> _performInitialize() async {
    _isLoading = true;
    notifyListeners();

    // Restore crash-safe desktop vault or migrate legacy Windows AppData store
    // before reading any SharedPreferences keys on first launch.
    await _storage.ensureDesktopVaultRestored();

    await _storage.recoverBusinessTransaction();
    _restorePaused = (await SharedPreferences.getInstance()).getBool('backup_restore_paused_v1') ?? false;

    // 1. Initialize local cache first for instant UI availability
    final isFirst = await _storage.isFirstLaunch();
    if (isFirst) {
      _routes = [];
      _shops = [];
      _collections = [];
      _pendingBills = [];
      _businesses = ['Purva Enterprises', 'Manas Sales'];
      _salesmanName = 'Akash';
      _vehicles = ['MH 14 HG 2426', 'MH 14 GD 6212', 'MH 14 KA 2059'];
      _employees = ['Akash', 'Sahil', 'Office / Owner'];

      await _storage.saveBusinesses(_businesses);
      await _storage.saveSalesmanName(_salesmanName);
      await _storage.saveVehicles(_vehicles);
      await _storage.saveEmployees(_employees);
      await _loadErpSettings();
      _poThresholds = await _storage.loadPoThresholds();
      await _storage.markInitialized();
    } else {
      _routes = await _storage.loadRoutes();
      _shops = (await _storage.loadShops())
          .map(_hydrateShopTaxDetails)
          .toList();
      _collections = await _storage.loadCollections();
      _pendingBills = await _storage.loadPendingBills();
      _cashHandovers = await _storage.loadCashHandovers();
      _vehicleCollections = await _storage.loadVehicleCollections();
      _vehicles = await _storage.loadVehicles();
      _employees = await _storage.loadEmployees();
      _purchaseParties = await _storage.loadPurchaseParties();
      _tallyLedgers = await _storage.loadTallyLedgers();
      _productSchemeRules = await _storage.loadProductSchemes();
      OrderCatalogService.setProductSchemeRules(_productSchemeRules);
      _forceSaleRules = await _storage.loadForceSaleRules();
      OrderCatalogService.setForceSaleRules(_forceSaleRules);
      _comboRules = await _storage.loadComboRules();
      OrderCatalogService.setComboRules(_comboRules);
      _locallyDeletedBillIds = await _storage.loadDeletedBillIds();
      _locallyDeletedCollectionIds = await _storage.loadDeletedCollectionIds();
      _locallyDeletedShopIds = await _storage.loadDeletedShopIds();
      _locallyDeletedRouteIds = await _storage.loadDeletedRouteIds();

      if (_locallyDeletedCollectionIds.isNotEmpty) {
        _collections.removeWhere(
          (c) => _locallyDeletedCollectionIds.contains(c.id),
        );
      }
      if (_locallyDeletedBillIds.isNotEmpty ||
          _cloudDeletedBillIds.isNotEmpty) {
        final tombstonedBills = {
          ..._locallyDeletedBillIds,
          ..._cloudDeletedBillIds,
        };
        _pendingBills.removeWhere((b) => tombstonedBills.contains(b.id));
        _dirtyBillIds.removeAll(tombstonedBills);
      }
      if (_locallyDeletedShopIds.isNotEmpty) {
        _shops.removeWhere((s) => _locallyDeletedShopIds.contains(s.id));
      }
      if (_locallyDeletedRouteIds.isNotEmpty) {
        _routes.removeWhere((r) => _locallyDeletedRouteIds.contains(r.id));
      }

      // Auto-purge only exact legacy sample dummy IDs (col-1..col-6, pb-1..pb-4, shop-*)
      const legacyDummyCollectionIds = {
        'col-1',
        'col-2',
        'col-3',
        'col-4',
        'col-5',
        'col-6',
      };
      const legacyDummyBillIds = {'pb-1', 'pb-2', 'pb-3', 'pb-4'};
      final hadDummyCol = _collections.any(
        (c) => legacyDummyCollectionIds.contains(c.id),
      );
      final hadDummyPb = _pendingBills.any(
        (b) => legacyDummyBillIds.contains(b.id),
      );
      final hadDummyShop = _shops.any(_isDummyShop);
      if (hadDummyCol || hadDummyPb || hadDummyShop) {
        _collections.removeWhere(
          (c) => legacyDummyCollectionIds.contains(c.id),
        );
        _pendingBills.removeWhere((b) => legacyDummyBillIds.contains(b.id));
        _shops.removeWhere(_isDummyShop);
        await _storage.saveCollections(_collections);
        await _storage.savePendingBills(_pendingBills);
        await _storage.saveShops(_shops);
      }

      // Auto-sanitize any legacy bloated test photos (>600KB base64) so they don't freeze localStorage
      bool hadBloatedPhotos = false;
      for (int i = 0; i < _pendingBills.length; i++) {
        final b = _pendingBills[i];
        if (b.photoBase64 != null && b.photoBase64!.length > 600000) {
          _pendingBills[i] = b.copyWith(photoBase64: null, clearPhoto: true);
          hadBloatedPhotos = true;
        }
      }
      if (hadBloatedPhotos) {
        await _storage.savePendingBills(_pendingBills);
      }

      final deduped = _deduplicateShops(_shops);
      if (deduped.length != _shops.length) {
        _shops = deduped;
        await _storage.saveShops(_shops);
      }
      _businesses = await _storage.loadBusinesses();
      _salesmanName = await _storage.loadSalesmanName();
      _salesmanPhone = await _storage.loadSalesmanPhone();
      _salesmanRole = await _storage.loadSalesmanRole();
      await _loadErpSettings();
      _salesOrders = await _storage.loadSalesOrders();
      _purchaseBills = await _storage.loadPurchaseBills();
      _salesBills = await _storage.loadSalesBills()
        ..sort(SalesBillModel.compareBySerialDesc);
      _deliveryDispatches = await _storage.loadDeliveryDispatches();
      _creditNotes = await _storage.loadCreditNotes();
      _debitNotes = await _storage.loadDebitNotes();
      _purchaseOrders = await _storage.loadPurchaseOrders();
      _poThresholds = await _storage.loadPoThresholds();
      _dirtyCreditNoteIds = await _storage.loadDirtyCreditNoteIds();
      _dirtyDebitNoteIds = await _storage.loadDirtyDebitNoteIds();

      // One-time cleanup of legacy dummy mock records only (never wipe real production data).
      final prefs = await SharedPreferences.getInstance();
      final legacyCleaned = prefs.getBool('legacy_dummy_cleaned_v6') ?? false;
      if (!legacyCleaned) {
        _collections.removeWhere(
          (c) => _isDummyShopIdName(c.shopId, c.shopName),
        );
        _pendingBills.removeWhere(
          (b) => _isDummyShopIdName(b.shopId, b.shopName),
        );
        await _storage.saveCollections(_collections);
        await _storage.savePendingBills(_pendingBills);
        await prefs.setBool('legacy_dummy_cleaned_v6', true);
      }
    }

    // Load persistent dirty outbox queues & custom route orders for ALL setups
    await _loadSyncOutboxes();
    if (_locallyDeletedOrderIds.isNotEmpty ||
        _cloudDeletedOrderIds.isNotEmpty) {
      final tombstoned = {..._locallyDeletedOrderIds, ..._cloudDeletedOrderIds};
      _salesOrders.removeWhere((o) => tombstoned.contains(o.id));
      _dirtyOrderIds.removeAll(tombstoned);
    }
    if (_locallyDeletedBillIds.isNotEmpty || _cloudDeletedBillIds.isNotEmpty) {
      final tombstonedBills = {
        ..._locallyDeletedBillIds,
        ..._cloudDeletedBillIds,
      };
      _pendingBills.removeWhere((b) => tombstonedBills.contains(b.id));
      _dirtyBillIds.removeAll(tombstonedBills);
    }
    if (_locallyDeletedPurchaseBillIds.isNotEmpty ||
        _cloudDeletedPurchaseBillIds.isNotEmpty) {
      final tombstonedPurchaseBills = {
        ..._locallyDeletedPurchaseBillIds,
        ..._cloudDeletedPurchaseBillIds,
      };
      _purchaseBills.removeWhere(
        (b) => tombstonedPurchaseBills.contains(b.id),
      );
      _dirtyPurchaseBillIds.removeAll(tombstonedPurchaseBills);
    }
    if (_locallyDeletedSalesBillIds.isNotEmpty ||
        _cloudDeletedSalesBillIds.isNotEmpty) {
      final tombstonedSalesBills = {
        ..._locallyDeletedSalesBillIds,
        ..._cloudDeletedSalesBillIds,
      };
      _salesBills.removeWhere(
        (b) => tombstonedSalesBills.contains(b.id),
      );
      _dirtySalesBillIds.removeAll(tombstonedSalesBills);
    }
    if (_locallyDeletedDispatchIds.isNotEmpty) {
      _deliveryDispatches.removeWhere(
        (d) => _locallyDeletedDispatchIds.contains(d.pendingBillId),
      );
      _dirtyDispatchIds.removeAll(_locallyDeletedDispatchIds);
    }

    // Load custom products & hidden catalog IDs for both fresh and existing setups
    _customProducts = await _storage.loadCustomProducts();
    if (_locallyDeletedProductIds.isNotEmpty) {
      _customProducts.removeWhere(
        (p) => _locallyDeletedProductIds.contains(p.id),
      );
      _dirtyProductIds.removeAll(_locallyDeletedProductIds);
    }

    // One-time cleanup: clear legacy Purva Enterprises dummy test items & dummy
    // categories/subcategories (HC/PC/FC/NSB/NSP/General) before real catalog loads.
    final purvaResetDone = await _storage.loadBoolFlag(
      _keyPurvaRealCatalogResetV1,
    );
    if (!purvaResetDone) {
      const legacyDummyNames = {
        'fena p',
        'fena soap',
        'no 50ml',
        'santoor soap',
      };
      final removedIds = <String>{};
      _customProducts.removeWhere((p) {
        final isLegacyPurva =
            p.firm == OrderCatalogService.purva &&
            (p.id.startsWith('cust-179') ||
                legacyDummyNames.contains(p.name.trim().toLowerCase()));
        if (isLegacyPurva) removedIds.add(p.id);
        return isLegacyPurva;
      });
      if (removedIds.isNotEmpty) {
        _locallyDeletedProductIds.addAll(removedIds);
        _dirtyProductIds.removeAll(removedIds);
        await _storage.saveCustomProducts(_customProducts);
        await _storage.saveIdSet(
          _keyDeletedProducts,
          _locallyDeletedProductIds,
        );
        await _storage.saveIdSet(_keyDirtyProducts, _dirtyProductIds);
      }

      const legacyDummyCats = {'hc', 'pc', 'fc'};
      const legacyDummySubs = {'nsb', 'nsp', 'general'};
      bool taxChanged = false;
      final prevCatCount = _extraCategories.length;
      _extraCategories.removeWhere(
        (c) => legacyDummyCats.contains(c.trim().toLowerCase()),
      );
      if (_extraCategories.length != prevCatCount) taxChanged = true;

      final prevSubCount = _extraSubcategories.length;
      _extraSubcategories.removeWhere(
        (s) => legacyDummySubs.contains(s.trim().toLowerCase()),
      );
      if (_extraSubcategories.length != prevSubCount) taxChanged = true;

      const realPurvaCos = {'wipro', 'fena', 'funfood', 'imami', 'himalaya'};
      final prevHiddenCount = _hiddenCompanies.length;
      _hiddenCompanies.removeWhere(
        (c) => realPurvaCos.contains(c.trim().toLowerCase()),
      );
      if (_hiddenCompanies.length != prevHiddenCount) taxChanged = true;

      if (taxChanged) {
        await _saveTaxonomySets();
      }
      await _storage.saveBoolFlag(_keyPurvaRealCatalogResetV1, true);
    }

    // One-time Manas reset: the firm now stocks only the Dec-26 StkSum list,
    // so every stored Manas override (old built-ins, edited rates, stock
    // overrides) is dropped and the new built-in catalog is what the office sees.
    final manasResetDone = await _storage.loadBoolFlag(_keyManasStkSumResetV1);
    if (!manasResetDone) {
      final removedManasIds = <String>{};
      _customProducts.removeWhere((p) {
        final isManas = p.firm == OrderCatalogService.manas;
        if (isManas) removedManasIds.add(p.id);
        return isManas;
      });
      if (removedManasIds.isNotEmpty) {
        _locallyDeletedProductIds.addAll(removedManasIds);
        _dirtyProductIds.removeAll(removedManasIds);
        await _storage.saveCustomProducts(_customProducts);
        await _storage.saveIdSet(
          _keyDeletedProducts,
          _locallyDeletedProductIds,
        );
        await _storage.saveIdSet(_keyDirtyProducts, _dirtyProductIds);
      }
      await _storage.saveBoolFlag(_keyManasStkSumResetV1, true);
    }

    // One-time V2 catalog & firm-isolation cleanup:
    // Removes Purva Himalaya / Dabur leakage, normalizes Imami->Emami & Funfood->Funfoods,
    // cleans Manas Britannia/Emami, clears legacy unscoped company overrides, and
    // enriches preserved edited Purva SKUs with HSN/GST while preserving stock/schemes.
    final v2CleanDone = await _storage.loadBoolFlag(
      _keyCatalogCleanPurvaManasV2,
    );
    if (!v2CleanDone) {
      final removedIds = <String>{};
      final builtInById = {
        for (final b in OrderCatalogService.catalog) b.id: b,
      };
      bool productsMutated = false;

      final cleanedCustom = <CatalogProduct>[];
      for (final p in _customProducts) {
        final compLow = p.company.trim().toLowerCase();
        final isPurva = p.firm == OrderCatalogService.purva;
        final isManas = p.firm == OrderCatalogService.manas;
        final isObsoleteId =
            p.id.startsWith('purva_himalaya_') || p.id.startsWith('dabur_');
        final wrongPurvaComp =
            isPurva &&
            const {
              'himalaya',
              'dabur',
              'dabar',
              'cadbury',
              'gowardhan',
              'racket',
              'rackitt',
              'reckitt',
              'britannia',
              'maha tea',
            }.contains(compLow);
        final wrongManasComp =
            isManas &&
            const {
              'emami',
              'imami',
              'funfood',
              'funfoods',
              'wipro',
              'fena',
              'himalaya',
              'britannia',
            }.contains(compLow);

        if (isObsoleteId || wrongPurvaComp || wrongManasComp) {
          removedIds.add(p.id);
          productsMutated = true;
          continue;
        }

        String normComp = p.company;
        if (compLow == 'imami') normComp = 'Emami';
        if (compLow == 'funfood') normComp = 'Funfoods';
        if (compLow == 'dabar') normComp = 'Dabur';
        if (compLow == 'racket' || compLow == 'rackitt') normComp = 'Reckitt';

        final base = builtInById[p.id];
        CatalogProduct next = p;
        if (normComp != p.company) {
          next = next.copyWith(company: normComp);
          productsMutated = true;
        }
        if (base != null && (next.hsnCode.isEmpty || next.gstPercent == 0.0)) {
          final updatedVariants = next.variants.map((v) {
            final mv = base.variants
                .where(
                  (bv) =>
                      bv.label.trim().toLowerCase() ==
                      v.label.trim().toLowerCase(),
                )
                .firstOrNull;
            if (mv == null) return v;
            if (v.hsnCode.isEmpty && v.gstPercent == 0.0) {
              return v.copyWith(gstPercent: mv.gstPercent, hsnCode: mv.hsnCode);
            }
            return v;
          }).toList();
          next = next.copyWith(
            gstPercent: next.gstPercent > 0 ? next.gstPercent : base.gstPercent,
            hsnCode: next.hsnCode.isNotEmpty ? next.hsnCode : base.hsnCode,
            variants: updatedVariants,
          );
          productsMutated = true;
        }
        cleanedCustom.add(next);
      }

      if (productsMutated || removedIds.isNotEmpty) {
        _customProducts = cleanedCustom;
        _locallyDeletedProductIds.addAll(removedIds);
        _dirtyProductIds.removeAll(removedIds);
        await _storage.saveCustomProducts(_customProducts);
        await _storage.saveIdSet(
          _keyDeletedProducts,
          _locallyDeletedProductIds,
        );
        await _storage.saveIdSet(_keyDirtyProducts, _dirtyProductIds);
      }

      final prevHiddenProdCount = _hiddenProductIds.length;
      _hiddenProductIds.removeWhere(
        (id) => id.startsWith('purva_himalaya_') || id.startsWith('dabur_'),
      );
      if (_hiddenProductIds.length != prevHiddenProdCount) {
        _dirtyHiddenProductsFlag = true;
        await _storage.saveIdSet(_keyHiddenProducts, _hiddenProductIds);
        await _storage.saveBoolFlag(_keyDirtyHiddenProductsFlag, true);
      }

      const legacyBrandTokens = {
        'wipro',
        'fena',
        'emami',
        'imami',
        'funfood',
        'funfoods',
        'himalaya',
        'dabur',
        'dabar',
        'cadbury',
        'gowardhan',
        'reckitt',
        'racket',
        'rackitt',
        'britannia',
        'maha tea',
      };
      bool taxV2Changed = false;
      final prevExCo = _extraCompanies.length;
      _extraCompanies.removeWhere(
        (c) =>
            !c.contains('::') &&
            legacyBrandTokens.contains(c.trim().toLowerCase()),
      );
      if (_extraCompanies.length != prevExCo) taxV2Changed = true;

      final prevExCat = _extraCategories.length;
      _extraCategories.removeWhere((c) {
        final name = c.contains('::') ? c.split('::').last : c;
        return const {'hc', 'pc', 'fc'}.contains(name.trim().toLowerCase());
      });
      if (_extraCategories.length != prevExCat) taxV2Changed = true;

      final prevExSub = _extraSubcategories.length;
      _extraSubcategories.removeWhere((s) {
        final name = s.contains('::') ? s.split('::').last : s;
        return const {
          'nsb',
          'nsp',
          'general',
        }.contains(name.trim().toLowerCase());
      });
      if (_extraSubcategories.length != prevExSub) taxV2Changed = true;

      final prevHidCo = _hiddenCompanies.length;
      _hiddenCompanies.removeWhere((c) {
        final name = c.contains('::') ? c.split('::').last : c;
        return legacyBrandTokens.contains(name.trim().toLowerCase());
      });
      if (_hiddenCompanies.length != prevHidCo) taxV2Changed = true;

      if (taxV2Changed) {
        await _saveTaxonomySets();
      }
      await _storage.saveBoolFlag(_keyCatalogCleanPurvaManasV2, true);
    }

    final stkSumLegacyDone = await _storage.loadBoolFlag(
      _keyCatalogPurvaStkSumLegacyV3,
    );
    if (!stkSumLegacyDone &&
        !await _storage.loadBoolFlag(_keyCatalogPurvaRateSyncV5)) {
      await _syncPurvaStkSumRates();
      await _storage.saveBoolFlag(_keyCatalogPurvaRateSyncV5, true);
    }
    if (!await _storage.loadBoolFlag(_keyCatalogPurvaHsnFixV4)) {
      await _applyPurvaHsnSyncV4();
      await _storage.saveBoolFlag(_keyCatalogPurvaHsnFixV4, true);
    }

    final batchlessProductIds = _removeLegacyProductBatches();
    if (batchlessProductIds.isNotEmpty) {
      await _storage.saveCustomProducts(_customProducts);
      await _storage.saveIdSet(_keyDirtyProducts, _dirtyProductIds);
    }

    if (!await _storage.loadBoolFlag(_keyCatalogPurvaTaxBackfillV1)) {
      await _applyPurvaTaxBackfill();
      await _storage.saveBoolFlag(_keyCatalogPurvaTaxBackfillV1, true);
    }

    OrderCatalogService.setCustomProducts(_customProducts);
    OrderCatalogService.setHiddenProductIds(_hiddenProductIds);
    OrderCatalogService.setCompanySchemePercents(_companySchemePercents);
    OrderCatalogService.setComboRules(_comboRules);
    _syncOpenOrderStockReservations();

    _routes.sort((a, b) => a.priority.compareTo(b.priority));
    bool routesResave = false;
    for (int i = 0; i < _routes.length; i++) {
      if (_routes[i].priority != i + 1) {
        _routes[i] = _routes[i].copyWith(priority: i + 1);
        routesResave = true;
      }
    }
    if (routesResave) {
      await _storage.saveRoutes(_routes);
    }

    // Fast check: if local storage has no routes/shops/ERP settings yet (e.g. fresh
    // launch or desktop update), pre-fetch from Supabase before unlocking UI.
    var prefetchedRoutesAndShops = false;
    try {
      await _supabase.init().timeout(
        const Duration(seconds: 4),
        onTimeout: () {},
      );
      await LocationTrackingService().flushPendingTimelineToCloud().timeout(
        const Duration(seconds: 3),
        onTimeout: () {},
      );
      if (_supabase.isInitialized && !_dirtyErpSettingsFlag) {
        final esRes = await _supabase.fetchErpSettingsWithStatus().timeout(
          const Duration(seconds: 4),
          onTimeout: () => const CloudFetchResult(success: false, items: []),
        );
        if (esRes.success && esRes.items.isNotEmpty) {
          var merged = esRes.items.first.mergePreservingNonEmpty(_erpSettings);
          for (final firmName in const ['Purva Enterprises', 'Manas Sales']) {
            final localLock = _erpSettings.minWorkingDateForFirm(firmName);
            if (localLock != null) {
              merged = merged.withMinWorkingDate(firmName, localLock);
            }
          }
          if (jsonEncode(merged.toJson()) != jsonEncode(_erpSettings.toJson())) {
            _erpSettings = merged;
            _applyErpLetterheads();
            await _storage.saveErpSettings(_erpSettings);
          }
        }
      }
      if (_supabase.isInitialized && (_routes.isEmpty || _shops.isEmpty)) {
        final routesRes = await _supabase.fetchRoutesWithStatus().timeout(
          const Duration(seconds: 6),
          onTimeout: () => const CloudFetchResult(success: false, items: []),
        );
        if (routesRes.success && routesRes.items.isNotEmpty) {
          _routes =
              routesRes.items
                  .where((r) => !_locallyDeletedRouteIds.contains(r.id))
                  .toList()
                ..sort((a, b) => a.priority.compareTo(b.priority));
          await _storage.saveRoutes(_routes);
        }
        final shopsRes = await _supabase.fetchShopsWithStatus().timeout(
          const Duration(seconds: 6),
          onTimeout: () => const CloudFetchResult(success: false, items: []),
        );
        if (shopsRes.success && shopsRes.items.isNotEmpty) {
          final clean = shopsRes.items
              .where(
                (s) =>
                    !_isDummyShop(s) && !_locallyDeletedShopIds.contains(s.id),
              )
              .toList();
          _shops = _deduplicateShops(clean)
              .map(_hydrateShopTaxDetails)
              .toList();
          _applyStoredRouteOrdersToShops();
          await _storage.saveShops(_shops);
        }
        prefetchedRoutesAndShops =
            routesRes.success &&
            shopsRes.success &&
            _routes.isNotEmpty &&
            _shops.isNotEmpty;
      }
    } catch (e) {
      debugPrint('Supabase initial fetch notice: $e');
    }

    await _reconcilePendingBillsFromCollections(pushToCloud: false);
    await _normalizeMixedFirmOrders(pushDirtyToCloud: false);
    await expireDueDispatchesIfNeeded(notify: false);

    // Instant UI load from local cache / prefetch
    _isLoading = false;
    notifyListeners();

    // 2. Initialize Supabase in background, perform 2-way sync (skipping already
    // prefetched routes/shops), and start real-time sync timer
    syncAllWithCloud(
      notify: false,
      syncShopsAndRoutes: !prefetchedRoutesAndShops,
      scopes: prefetchedRoutesAndShops
          ? const {
              syncScopeCollections,
              syncScopePendingBills,
              syncScopeOrders,
              syncScopeProducts,
              syncScopeCashHandovers,
              syncScopeVehicleCollections,
              syncScopePurchaseBills,
              syncScopeSalesBills,
              syncScopeDispatches,
              syncScopeConfigs,
            }
          : null,
    );
    _startAutoSyncTimer();
    _scheduleNext9PmDispatchExpiry();
  }

  bool _isDummyShopIdName(String shopId, String shopName) {
    // Only purge legacy sample seed IDs; real outlets with genuine IDs must
    // never be auto-deleted by name (e.g. ATA Kirana, Om Traders, etc.).
    return shopId.startsWith('shop-') || shopId.startsWith('sample-');
  }

  bool _isDummyShop(ShopModel s) => _isDummyShopIdName(s.id, s.name);

  bool _billsDiffer(PendingBillModel a, PendingBillModel b) {
    if (a.billingType != b.billingType || a.businessName != b.businessName ||
        a.shopId != b.shopId ||
        a.shopName != b.shopName ||
        a.routeId != b.routeId ||
        a.routeName != b.routeName ||
        a.billNumber != b.billNumber ||
        a.invoiceDate != b.invoiceDate ||
        a.deliveryDate != b.deliveryDate ||
        a.totalAmount != b.totalAmount ||
        a.collectedAmount != b.collectedAmount ||
        a.status != b.status ||
        a.photosBase64.length != b.photosBase64.length) {
      return true;
    }
    for (int i = 0; i < a.photosBase64.length; i++) {
      if (a.photosBase64[i] != b.photosBase64[i]) return true;
    }
    return false;
  }

  bool _collectionsDiffer(CollectionModel a, CollectionModel b) =>
      a.billingType != b.billingType ||
      a.businessName != b.businessName ||
      a.shopId != b.shopId ||
      a.shopName != b.shopName ||
      a.routeId != b.routeId ||
      a.routeName != b.routeName ||
      a.billNumber != b.billNumber ||
      a.billAmount != b.billAmount ||
      a.collectedAmount != b.collectedAmount ||
      a.discountAmount != b.discountAmount ||
      a.advanceCredited != b.advanceCredited ||
      a.isAccountingReceipt != b.isAccountingReceipt ||
      a.isConsolidatedCash != b.isConsolidatedCash ||
      jsonEncode(a.interFirmJournals.map((j) => j.toJson()).toList()) !=
          jsonEncode(b.interFirmJournals.map((j) => j.toJson()).toList()) ||
      a.balanceRemaining != b.balanceRemaining ||
      a.receiptStatus != b.receiptStatus ||
      a.chequeClearedAt != b.chequeClearedAt ||
      a.receivedAmount != b.receivedAmount ||
      jsonEncode(a.billAllocations.map((a) => a.toJson()).toList()) !=
          jsonEncode(b.billAllocations.map((a) => a.toJson()).toList()) ||
      a.paymentMode != b.paymentMode ||
      a.chequeNumber != b.chequeNumber ||
      a.referenceNumber != b.referenceNumber ||
      a.bankName != b.bankName ||
      a.remarks != b.remarks ||
      a.salesmanName != b.salesmanName ||
      a.billDate != b.billDate ||
      a.collectedAt != b.collectedAt ||
      a.photoUrl != b.photoUrl;

  bool _shopsDiffer(ShopModel a, ShopModel b) =>
      a.name != b.name ||
      a.routeId != b.routeId ||
      a.routeName != b.routeName ||
      a.mobileNumber != b.mobileNumber ||
      a.address != b.address ||
      a.ownerName != b.ownerName ||
      a.locationUrl != b.locationUrl ||
      a.latitude != b.latitude ||
      a.longitude != b.longitude ||
      a.isGstRegistered != b.isGstRegistered ||
      a.gstin != b.gstin ||
      a.panNo != b.panNo ||
      a.storePhoto != b.storePhoto;

  bool _routesDiffer(RouteModel a, RouteModel b) =>
      a.name != b.name ||
      a.priority != b.priority ||
      a.description != b.description;

  bool _ordersDiffer(SalesOrderModel a, SalesOrderModel b) =>
      a.status != b.status ||
      a.notes != b.notes ||
      a.totalAmount != b.totalAmount ||
      a.totalQuantity != b.totalQuantity ||
      a.items.length != b.items.length ||
      a.updatedAt != b.updatedAt ||
      a.shopName != b.shopName ||
      a.routeName != b.routeName;

  bool _productsDiffer(CatalogProduct a, CatalogProduct b) =>
      jsonEncode(a.toJson()) != jsonEncode(b.toJson());

  bool _handoversDiffer(CashHandoverModel a, CashHandoverModel b) =>
      jsonEncode(a.toJson()) != jsonEncode(b.toJson());

  bool _vehicleCollectionsDiffer(
    VehicleCollectionModel a,
    VehicleCollectionModel b,
  ) => jsonEncode(a.toJson()) != jsonEncode(b.toJson());

  bool _purchaseBillsDiffer(PurchaseBillModel a, PurchaseBillModel b) =>
      jsonEncode(a.toJson()) != jsonEncode(b.toJson());

  bool _salesBillsDiffer(SalesBillModel a, SalesBillModel b) =>
      jsonEncode(a.toJson()) != jsonEncode(b.toJson());

  bool _dispatchesDiffer(DeliveryDispatchModel a, DeliveryDispatchModel b) =>
      jsonEncode(a.toJson()) != jsonEncode(b.toJson());

  bool _notesDiffer(DebitCreditNoteModel a, DebitCreditNoteModel b) =>
      jsonEncode(a.toJson()) != jsonEncode(b.toJson());

  void _cascadeShopUpdates() {
    bool colChanged = false;
    bool billChanged = false;
    final shopMap = {for (final s in _shops) s.id: s};
    for (int i = 0; i < _collections.length; i++) {
      final s = shopMap[_collections[i].shopId];
      if (s != null &&
          (_collections[i].shopName != s.name ||
              _collections[i].routeName != s.routeName)) {
        _collections[i] = _collections[i].copyWith(
          shopName: s.name,
          routeName: s.routeName,
        );
        colChanged = true;
      }
    }
    for (int i = 0; i < _pendingBills.length; i++) {
      final s = shopMap[_pendingBills[i].shopId];
      if (s != null &&
          (_pendingBills[i].shopName != s.name ||
              _pendingBills[i].routeName != s.routeName)) {
        _pendingBills[i] = _pendingBills[i].copyWith(
          shopName: s.name,
          routeName: s.routeName,
        );
        billChanged = true;
      }
    }
    if (colChanged) _storage.saveCollections(_collections);
    if (billChanged) _storage.savePendingBills(_pendingBills);
  }

  List<ShopModel> _deduplicateShops(List<ShopModel> list) {
    final seenIds = <String>{};
    final seenKeys = <String>{};
    final result = <ShopModel>[];
    final multiSpace = RegExp(r'\s+');
    final nonDigit = RegExp(r'[^0-9]');
    for (final s in list) {
      final normName = s.name.trim().toLowerCase().replaceAll(multiSpace, ' ');
      final normAddr = s.address.trim().toLowerCase().replaceAll(
        multiSpace,
        ' ',
      );
      final digits = s.mobileNumber.replaceAll(nonDigit, '');
      final normPhone = digits.length > 10
          ? digits.substring(digits.length - 10)
          : digits;
      final key = '${normName}_${s.routeId}_${normAddr}_$normPhone';
      if (seenIds.add(s.id) && seenKeys.add(key)) {
        result.add(s);
      }
    }
    return result;
  }

  // --- Performance Caches ---
  List<CollectionModel>? _filteredCollectionsCache;
  DateTime? _cachedForDate;
  String? _cachedStaffOverride;
  String? _cachedFilterBusiness;
  String? _cachedFilterRouteId;
  String? _cachedSelectedStaffFilter;
  String? _cachedSearchQuery;
  Map<String, double>? _shopBalanceCache;
  List<BillSummary>? _allBillSummariesCache;
  Map<String, BillSummary>? _billSummaryMapCache;

  void _invalidateCaches() {
    _filteredCollectionsCache = null;
    _shopBalanceCache = null;
    _allBillSummariesCache = null;
    _billSummaryMapCache = null;
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    _invalidateCaches();
    if (_businessTransactionActive || _backupOperation || _restorePaused) return;
    _stateRevision++;
    _applyCreditAdjustments();
    super.notifyListeners();
  }

  void _applyCreditAdjustments() {
    // Index once per notification; the old nested scan was bills × invoices ×
    // credit notes, including every intermediate notification during a save.
    final pendingBySalesId = {
      for (final sale in _salesBills) sale.id: sale.pendingBillId,
    };
    final byId = <(String, String, String, BillingType), List<DebitCreditNoteModel>>{};
    final byNumber = <(String, String, String, BillingType), List<DebitCreditNoteModel>>{};
    for (final note in _creditNotes) {
      final firm = note.firm.trim().toLowerCase();
      final reference = note.referencePendingBillId ?? '';
      if (reference.isNotEmpty) {
        // A reference may be a pending-bill id or its linked sales-bill id.
        final ids = {reference, ?pendingBySalesId[reference]};
        for (final id in ids) {
          byId.putIfAbsent((firm, note.partyId, id, note.billingType), () => []).add(note);
        }
      } else {
        final number = note.referenceBillNumber?.trim().toLowerCase();
        if (number != null) {
          byNumber
              .putIfAbsent((firm, note.partyId, number, note.billingType), () => [])
              .add(note);
        }
      }
    }
    final discountByBillKey = <String, double>{};
    for (final c in _billCollections) {
      if (c.isBounced || c.discountAmount <= 0.0001) continue;
      final key = _billKey(c.shopId, c.businessName, c.billNumber, billingType: c.billingType);
      discountByBillKey[key] =
          (discountByBillKey[key] ?? 0.0) + c.discountAmount;
    }
    final advanceByPendingId = <String, double>{};
    for (final adv in _outletAdvanceDeductions) {
      if (adv.isCancelled || adv.amount <= 0.0001) continue;
      if (adv.pendingBillId.trim().isNotEmpty) {
        advanceByPendingId[adv.pendingBillId] =
            (advanceByPendingId[adv.pendingBillId] ?? 0.0) + adv.amount;
      }
    }
    for (var i = 0; i < _pendingBills.length; i++) {
      final bill = _pendingBills[i];
      final firm = bill.businessName.trim().toLowerCase();
      final relatedNotes = <DebitCreditNoteModel>[
        ...?byId[(firm, bill.shopId, bill.id, bill.billingType)],
        ...?byNumber[(firm, bill.shopId, bill.billNumber.trim().toLowerCase(), bill.billingType)],
      ];
      final credit = relatedNotes
          .where((n) => !n.isCancelled)
          .fold<double>(0, (sum, n) => sum + n.grandTotal);
      final disc =
          discountByBillKey[_billKey(
            bill.shopId,
            bill.businessName,
            bill.billNumber,
            billingType: bill.billingType,
          )] ??
          0.0;
      final adv = advanceByPendingId[bill.id] ?? 0.0;
      if ((credit - bill.creditAdjustment).abs() < 0.001 &&
          (disc - bill.discountAdjustment).abs() < 0.001 &&
          (adv - bill.advanceAdjustment).abs() < 0.001) {
        continue;
      }
      final adjusted = bill.copyWith(
        creditAdjustment: credit,
        discountAdjustment: disc,
        advanceAdjustment: adv,
      );
      final status = bill.status.toLowerCase() == 'cancelled'
          ? bill.status
          : adjusted.balanceDue <= 0.50
          ? (bill.isAwaitingDelivery && adjusted.collectedAmount <= 0.001
                ? 'awaiting_delivery'
                : 'paid')
          : adjusted.collectedAmount > 0
          ? 'partial'
          : bill.isAwaitingDelivery
          ? 'awaiting_delivery'
          : 'pending';
      _pendingBills[i] = adjusted.copyWith(status: status);
    }
  }

  void _startAutoSyncTimer() {
    _autoSyncTimer?.cancel();
    if (_supabase.isTestMode) return;
    // Live signals still refresh changed tables immediately. Reconcile all
    // operational tables less often, and keep the faster disconnected fallback.
    _autoSyncTimer = Timer.periodic(const Duration(minutes: 4), (_) {
      final shouldPull = operationalRefreshDue(
        now: DateTime.now(),
        lastPull: _lastOperationalPullAt,
        realtimeConnected: _realtimeConnected,
      );
      if (!shouldPull && !hasPendingCloudWrites) {
        LocationTrackingService().flushPendingTimelineToCloud();
        return;
      }
      syncAllWithCloud(
        notify: false,
        syncShopsAndRoutes: false,
        scopes: shouldPull ? operationalSyncScopes : const {},
      );
    });
  }

  @visibleForTesting
  static bool operationalRefreshDue({
    required DateTime now,
    required DateTime? lastPull,
    required bool realtimeConnected,
  }) =>
      lastPull == null ||
      now.difference(lastPull) >= Duration(minutes: realtimeConnected ? 15 : 4);

  /// Syncs live operational tables (orders, bills, collections, dispatches)
  /// when opening field/billing screens, skipping completely if synced recently
  /// so navigating between shops does not burn duplicate Supabase egress.
  Future<bool> syncLightweightOperationalIfStale({
    Duration minAge = const Duration(seconds: 60),
    bool notify = false,
  }) async {
    if (_activeSyncFuture != null && !hasPendingCloudWrites) {
      await _activeSyncFuture;
      return true;
    }
    if (!hasPendingCloudWrites &&
        _lastSyncCompletedAt != null &&
        DateTime.now().difference(_lastSyncCompletedAt!) < minAge) {
      return true;
    }
    return syncAllWithCloud(
      notify: notify,
      syncShopsAndRoutes: false,
      scopes: staleOperationalScopes,
    );
  }

  static Set<String> _scopesForRealtimeSignal(String signal) {
    switch (signal) {
      case 'routes':
      case 'shops':
        return const {syncScopeRoutes};
      case 'collections':
        return const {syncScopeCollections, syncScopePendingBills};
      case 'pending_bills':
        return const {syncScopePendingBills};
      case 'app_users:orders':
        return const {syncScopeOrders};
      case 'app_users:sales_bills':
        return const {
          syncScopeSalesBills,
          syncScopePendingBills,
          syncScopeDispatches,
        };
      case 'app_users:purchase_bills':
        return const {syncScopePurchaseBills};
      case 'app_users:dispatches':
        return const {syncScopeDispatches, syncScopePendingBills};
      case 'app_users:products':
        return const {syncScopeProducts};
      case 'app_users:cash_handovers':
        return const {syncScopeCashHandovers};
      case 'app_users:vehicle_collections':
        return const {syncScopeVehicleCollections};
      case 'app_users:configs':
        return const {syncScopeConfigs};
      case 'app_users:staff':
        return const {};
      default:
        return operationalSyncScopes;
    }
  }

  void _setupRealtimeListeners() {
    if (!_supabase.isInitialized) return;

    if (_realtimeChannel != null) return;
    final lightweight = _supabase.subscribeToLightweightChanges(
      onConnectionChanged: (connected) {
        final reconnect = connected && !_realtimeConnected;
        _realtimeConnected = connected;
        // Reconcile missed changes after a disconnect. The first connection is
        // already inside startup sync, so it does not schedule a duplicate pull.
        if (reconnect &&
            _lastOperationalPullAt != null &&
            !_isSyncing &&
            !_disposed) {
          unawaited(syncAllWithCloud(notify: false, syncShopsAndRoutes: true));
        }
      },
      onTableChanged: (signal) {
        final mappedScopes = _scopesForRealtimeSignal(signal);
        if (mappedScopes.isEmpty) {
          // Staff GPS/profile pings do not require re-downloading ERP tables.
          return;
        }
        if (mappedScopes.contains(syncScopeRoutes)) {
          _pendingRealtimeShopRouteSync = true;
        }
        _pendingRealtimeScopes.addAll(mappedScopes);
        _realtimeDebounceTimer?.cancel();
        _realtimeDebounceTimer = Timer(const Duration(milliseconds: 1500), () {
          final syncSr = _pendingRealtimeShopRouteSync;
          _pendingRealtimeShopRouteSync = false;
          final scopesToSync = Set<String>.from(_pendingRealtimeScopes);
          _pendingRealtimeScopes.clear();
          syncAllWithCloud(
            notify: true,
            syncShopsAndRoutes: syncSr,
            scopes: scopesToSync.isEmpty ? operationalSyncScopes : scopesToSync,
          );
        });
      },
    );
    if (lightweight != null) {
      _realtimeChannel = lightweight;
      _pendingBillsSubscription?.cancel();
      _pendingBillsSubscription = null;
      _collectionsSubscription?.cancel();
      _collectionsSubscription = null;
      _shopsSubscription?.cancel();
      _shopsSubscription = null;
      _routesSubscription?.cancel();
      _routesSubscription = null;
      return;
    }

    if (_pendingBillsSubscription == null) {
      final billStream = _supabase.streamPendingBills();
      if (billStream != null) {
        _pendingBillsSubscription = billStream.listen(
          (cloudBills) async {
            if (_businessTransactionActive || _backupOperation || _restorePaused) return;
            final merged = _mergeCloudEntity<PendingBillModel>(
              localItems: _pendingBills,
              cloudItems: cloudBills,
              dirtyIds: _dirtyBillIds,
              deletedIds: {
                ..._locallyDeletedBillIds,
                ..._cloudDeletedBillIds,
                ..._sessionDeletedBillIds,
              },
              idOf: (b) => b.id,
              differs: _billsDiffer,
              pruneMissingSynced: true,
            );
            if (merged != null) {
              merged.sort((a, b) => b.createdAt.compareTo(a.createdAt));
              _pendingBills = merged;
              await _reconcilePendingBillsFromCollections(pushToCloud: false);
              _invalidateCaches();
              notifyListeners();
              await _storage.savePendingBills(_pendingBills);
            }
          },
          onError: (e) {
            debugPrint('Realtime pending_bills error: $e');
          },
        );
      }
    }

    if (_collectionsSubscription == null) {
      final collStream = _supabase.streamCollections();
      if (collStream != null) {
        _collectionsSubscription = collStream.listen(
          (cloudColls) async {
            if (_businessTransactionActive || _backupOperation || _restorePaused) return;
            final previousCollIds = {for (final c in _collections) c.id};
            final merged = _mergeCloudEntity<CollectionModel>(
              localItems: _collections,
              cloudItems: cloudColls,
              dirtyIds: _dirtyCollectionIds,
              deletedIds: _locallyDeletedCollectionIds,
              idOf: (c) => c.id,
              differs: _collectionsDiffer,
              pruneMissingSynced: true,
            );
            if (merged != null) {
              merged.sort((a, b) => b.collectedAt.compareTo(a.collectedAt));
              _collections = merged;
              await _reconcilePendingBillsFromCollections(pushToCloud: false);
              _invalidateCaches();
              notifyListeners();
              await _storage.saveCollections(_collections);
              final incoming = merged
                  .where((c) => !previousCollIds.contains(c.id))
                  .toList();
              unawaited(_dispatchAutoSmsForSyncedCollections(incoming));
            }
          },
          onError: (e) {
            debugPrint('Realtime collections error: $e');
          },
        );
      }
    }

    if (_shopsSubscription == null) {
      final shopStream = _supabase.streamShops();
      if (shopStream != null) {
        _shopsSubscription = shopStream.listen(
          (cloudShops) async {
            if (_businessTransactionActive || _backupOperation || _restorePaused) return;
            final cleanCloudShops = <ShopModel>[];
            for (final s in cloudShops) {
              if (_isDummyShop(s)) {
                _supabase.deleteShop(s.id);
              } else if (!_locallyDeletedShopIds.contains(s.id)) {
                cleanCloudShops.add(_hydrateShopTaxDetails(s));
              }
            }
            final merged = _mergeCloudEntity<ShopModel>(
              localItems: _shops,
              cloudItems: _deduplicateShops(cleanCloudShops),
              dirtyIds: _dirtyShopIds,
              deletedIds: _locallyDeletedShopIds,
              idOf: (s) => s.id,
              differs: _shopsDiffer,
              pruneMissingSynced: cleanCloudShops.isNotEmpty,
            );
            if (merged != null) {
              _shops = _deduplicateShops(merged);
              _applyStoredRouteOrdersToShops();
              _cascadeShopUpdates();
              _invalidateCaches();
              notifyListeners();
              await _storage.saveShops(_shops);
            }
          },
          onError: (e) {
            debugPrint('Realtime shops error: $e');
          },
        );
      }
    }

    if (_routesSubscription == null) {
      final routeStream = _supabase.streamRoutes();
      if (routeStream != null) {
        _routesSubscription = routeStream.listen(
          (cloudRoutes) async {
            if (_businessTransactionActive || _backupOperation || _restorePaused) return;
            final merged = _mergeCloudEntity<RouteModel>(
              localItems: _routes,
              cloudItems: cloudRoutes,
              dirtyIds: _dirtyRouteIds,
              deletedIds: _locallyDeletedRouteIds,
              idOf: (r) => r.id,
              differs: _routesDiffer,
              pruneMissingSynced: cloudRoutes.isNotEmpty,
            );
            if (merged != null) {
              merged.sort((a, b) => a.priority.compareTo(b.priority));
              _routes = merged;
              _invalidateCaches();
              notifyListeners();
              await _storage.saveRoutes(_routes);
            }
          },
          onError: (e) {
            debugPrint('Realtime routes error: $e');
          },
        );
      }
    }
  }

  Future<bool> syncAllWithCloud({
    bool notify = true,
    bool? syncShopsAndRoutes,
    Set<String>? scopes,
  }) async {
    if (_backupOperation || _restorePaused) return false;
    if (_businessTransactionActive || _pendingBusinessWrites > 0 || _disposed) {
      _resumeFullSync = _resumeFullSync || scopes == null || scopes.isNotEmpty;
      _scheduleSaveSync();
      return false;
    }
    if (_activeSyncFuture != null) {
      _pendingResyncRequested = true;
      _pendingResyncNotify = _pendingResyncNotify || notify;
      if (syncShopsAndRoutes == true) {
        _pendingResyncShopsAndRoutes = true;
      }
      if (scopes == null) {
        _pendingResyncAllScopes = true;
      } else {
        _pendingResyncScopes.addAll(scopes);
      }
      await _activeSyncFuture;
      return true;
    }

    final completer = Completer<void>();
    _activeSyncFuture = completer.future;
    _syncReadInterrupted = Completer<void>();
    bool nextNotify = notify;
    bool? nextShopsAndRoutes = syncShopsAndRoutes;
    Set<String>? nextScopes = scopes == null ? null : Set<String>.from(scopes);
    bool lastOk = true;

    try {
      while (true) {
        lastOk = await runZoned(
          () => _runSyncAllWithCloud(
            notify: nextNotify,
            syncShopsAndRoutes: nextShopsAndRoutes,
            scopes: nextScopes,
          ),
          zoneValues: {_syncZone: this},
        );
        if (_pendingBusinessWrites > 0 || _disposed) {
          _resumeFullSync = true;
          break;
        }
        if (!_pendingResyncRequested) break;
        nextNotify = _pendingResyncNotify;
        nextShopsAndRoutes = _pendingResyncShopsAndRoutes;
        nextScopes = _pendingResyncAllScopes || _pendingResyncScopes.isEmpty
            ? null
            : Set<String>.from(_pendingResyncScopes);
        _pendingResyncRequested = false;
        _pendingResyncNotify = false;
        _pendingResyncShopsAndRoutes = null;
        _pendingResyncAllScopes = false;
        _pendingResyncScopes.clear();
      }
    } finally {
      _activeSyncFuture = null;
      _syncReadInterrupted = null;
      _pendingResyncRequested = false;
      _pendingResyncNotify = false;
      _pendingResyncShopsAndRoutes = null;
      _pendingResyncAllScopes = false;
      _pendingResyncScopes.clear();
      if (!completer.isCompleted) completer.complete();
      _scheduleCatalogRetry();
    }
    return lastOk;
  }

  Future<bool> _runSyncAllWithCloud({
    bool notify = true,
    bool? syncShopsAndRoutes,
    Set<String>? scopes,
  }) async {
    if (_isSyncing) return true;
    _isSyncing = true;
    if (notify) notifyListeners();

    bool wantScope(String scope) => scopes == null || scopes.contains(scope);
    final shouldSyncShops =
        wantScope(syncScopeRoutes) &&
        (syncShopsAndRoutes ?? (notify || _shops.isEmpty || _routes.isEmpty));

    try {
      if (!_supabase.isInitialized) {
        await _syncWrite(() => _supabase.init());
      }
      if (!_supabase.isInitialized) {
        _isSyncing = false;
        if (notify) notifyListeners();
        return false;
      }

      bool hasDataChanged = false;

      _syncCheckpoint();

      // 0. Flush any pending full transaction reset, or apply a newer cloud
      // reset epoch BEFORE pushing stale local outboxes back up to Supabase.
      if (_dirtyTxResetFlag) {
        if (await _syncWrite(
          () => _supabase.clearAllTransactions(resetEpoch: _lastTxResetEpoch),
        )) {
          _dirtyTxResetFlag = false;
          await _storage.saveBoolFlag(_keyDirtyTxResetFlag, false);
        }
      } else {
        final resetRes = await _syncRead(
          () => _supabase.fetchTransactionResetEpochWithStatus(),
        );
        if (resetRes.success && resetRes.items.isNotEmpty) {
          final cloudEpoch = resetRes.items.first?.toUtc();
          if (cloudEpoch != null &&
              (_lastTxResetEpoch == null ||
                  cloudEpoch.isAfter(_lastTxResetEpoch!))) {
            if (await _applyTransactionResetEpoch(cloudEpoch)) {
              hasDataChanged = true;
            }
          }
        }
      }

      _syncCheckpoint();

      // 0b. Flush any pending offline GPS/action timeline events first
      await LocationTrackingService().flushPendingTimelineToCloud();

      _syncCheckpoint();

      // 1. Synchronize Routes & Route Outlet Ordering (Flush deletes -> Push dirty -> Pull)
      if (_locallyDeletedRouteIds.isNotEmpty) {
        final ids = _locallyDeletedRouteIds.toList();
        if (await _syncWrite(() => _supabase.deleteRoutesBulk(ids))) {
          _locallyDeletedRouteIds.removeAll(ids);
          await _storage.saveDeletedRouteIds(_locallyDeletedRouteIds);
        }
      }
      if (_dirtyRouteIds.isNotEmpty) {
        final pushedIds = _dirtyRouteIds.toList();
        final dirty = _routes.where((r) => pushedIds.contains(r.id)).toList();
        if (dirty.isEmpty ||
            await _syncWrite(() => _supabase.saveRoutesBulk(dirty))) {
          _dirtyRouteIds.removeAll(pushedIds);
          await _storage.saveIdSet(_keyDirtyRoutes, _dirtyRouteIds);
        }
      }
      if (wantScope(syncScopeRoutes) && (shouldSyncShops || _routes.isEmpty)) {
        final routesRes = await _syncRead(
          () => _supabase.fetchRoutesWithStatus(),
        );
        if (routesRes.success &&
            (routesRes.items.isNotEmpty || _dirtyRouteIds.isEmpty)) {
          final merged = _mergeCloudEntity<RouteModel>(
            localItems: _routes,
            cloudItems: routesRes.items,
            dirtyIds: _dirtyRouteIds,
            deletedIds: _locallyDeletedRouteIds,
            idOf: (r) => r.id,
            differs: _routesDiffer,
            pruneMissingSynced: routesRes.items.isNotEmpty,
          );
          if (merged != null) {
            merged.sort((a, b) => a.priority.compareTo(b.priority));
            _routes = merged;
            await _storage.saveRoutes(_routes);
            hasDataChanged = true;
          }
        }
      }
      if (_dirtyRouteOrderIds.isNotEmpty) {
        final remainingOrders = <String>{};
        for (final rId in _dirtyRouteOrderIds) {
          final orderedIds =
              _routeOutletOrders[rId] ??
              _shops.where((s) => s.routeId == rId).map((s) => s.id).toList();
          final ok = await _syncWrite(
            () => _supabase.saveRouteOutletOrder(rId, orderedIds),
          );
          if (!ok) remainingOrders.add(rId);
        }
        _dirtyRouteOrderIds = remainingOrders;
        await _storage.saveIdSet(_keyDirtyRouteOrders, _dirtyRouteOrderIds);
      }
      if (shouldSyncShops) {
        final orderRes = await _syncRead(
          () => _supabase.fetchAllRouteOutletOrdersWithStatus(),
        );
        if (orderRes.success && orderRes.items.isNotEmpty) {
          bool ordersChanged = false;
          for (final entry in orderRes.items) {
            if (_dirtyRouteOrderIds.contains(entry.key)) continue;
            final existing = _routeOutletOrders[entry.key];
            if (existing == null ||
                existing.join(',') != entry.value.join(',')) {
              _routeOutletOrders[entry.key] = entry.value;
              ordersChanged = true;
            }
          }
          if (ordersChanged) {
            await _storage.saveRouteOutletOrders(_routeOutletOrders);
            _applyStoredRouteOrdersToShops();
            hasDataChanged = true;
          }
        }
      }

      _syncCheckpoint();

      // 2. Synchronize Shops (Flush deletes -> Push dirty -> Pull)
      if (_locallyDeletedShopIds.isNotEmpty) {
        final ids = _locallyDeletedShopIds.toList();
        if (await _syncWrite(() => _supabase.deleteShopsBulk(ids))) {
          _locallyDeletedShopIds.removeAll(ids);
          await _storage.saveDeletedShopIds(_locallyDeletedShopIds);
        }
      }
      if (_dirtyShopIds.isNotEmpty) {
        final pushedIds = _dirtyShopIds.toList();
        final dirty = _shops.where((s) => pushedIds.contains(s.id)).toList();
        for (int i = 0; i < dirty.length; i++) {
          dirty[i] = await _offloadShopPhotoIfNeeded(dirty[i]);
        }
        if (dirty.isEmpty ||
            await _syncWrite(() => _supabase.saveShopsBulk(dirty))) {
          // Keep failed photo uploads queued even if the outlet row saved.
          final pendingPhotoIds = dirty
              .where(_hasPendingShopPhoto)
              .map((s) => s.id)
              .toSet();
          _dirtyShopIds.removeAll(
            pushedIds.where((id) => !pendingPhotoIds.contains(id)),
          );
          await _storage.saveIdSet(_keyDirtyShops, _dirtyShopIds);
        }
      }
      if (wantScope(syncScopeRoutes) && (shouldSyncShops || _shops.isEmpty)) {
        final shopsRes = await _syncRead(
          () => _supabase.fetchShopsWithStatus(),
        );
        if (shopsRes.success) {
          final cleanCloudShops = <ShopModel>[];
          final dummyShopIds = <String>[];
          for (final s in shopsRes.items) {
            if (_isDummyShop(s)) {
              dummyShopIds.add(s.id);
            } else if (!_locallyDeletedShopIds.contains(s.id)) {
              cleanCloudShops.add(_hydrateShopTaxDetails(s));
            }
          }
          if (dummyShopIds.isNotEmpty) {
            await _syncWrite(() => _supabase.deleteShopsBulk(dummyShopIds));
          }
          final merged = _mergeCloudEntity<ShopModel>(
            localItems: _shops,
            cloudItems: _deduplicateShops(cleanCloudShops),
            dirtyIds: _dirtyShopIds,
            deletedIds: _locallyDeletedShopIds,
            idOf: (s) => s.id,
            differs: _shopsDiffer,
            pruneMissingSynced: cleanCloudShops.isNotEmpty,
          );
          if (merged != null) {
            _shops = _deduplicateShops(merged);
            _applyStoredRouteOrdersToShops();
            _cascadeShopUpdates();
            await _storage.saveShops(_shops);
            hasDataChanged = true;
          }
        }
      }

      _syncCheckpoint();

      // 3. Synchronize Custom Products early so catalog taxability, GST, and
      // rate edits are available immediately after app refresh before heavy
      // collection/ledger syncs finish or yield.
      var pulledChangedRateKeys = <String>{};
      final effectiveDeletedProductIds = {
        ..._locallyDeletedProductIds,
        ..._sessionDeletedProductIds,
      };
      if (_locallyDeletedProductIds.isNotEmpty) {
        final ids = _locallyDeletedProductIds.toList();
        if (await _syncWrite(() => _supabase.deleteCustomProductsBulk(ids))) {
          _locallyDeletedProductIds.removeAll(ids);
          await _storage.saveIdSet(
            _keyDeletedProducts,
            _locallyDeletedProductIds,
          );
        }
      }
      if (_dirtyProductIds.isNotEmpty) {
        final pushedIds = _dirtyProductIds.toList();
        final dirty = _customProducts
            .where(
              (p) =>
                  pushedIds.contains(p.id) &&
                  !_sessionDeletedProductIds.contains(p.id),
            )
            .toList();
        if (dirty.isNotEmpty) {
          final pushedRevs = <String, int>{
            for (final p in dirty) p.id: _productMutationRev[p.id] ?? 0,
          };
          final prepared = <CatalogProduct>[];
          bool offloadedAny = false;
          for (final p in dirty) {
            final res = await _offloadProductPhotoToCloud(p);
            if (_productsDiffer(res, p)) {
              final idx = _customProducts.indexWhere((x) => x.id == p.id);
              if (idx != -1 &&
                  (_productMutationRev[p.id] ?? 0) == pushedRevs[p.id] &&
                  !_sessionDeletedProductIds.contains(p.id)) {
                _customProducts[idx] = res;
                OrderCatalogService.addCustomProduct(res);
                offloadedAny = true;
              }
            }
            if (!_sessionDeletedProductIds.contains(p.id)) {
              prepared.add(res);
            }
          }
          if (offloadedAny) {
            await _storage.saveCustomProducts(_customProducts);
            hasDataChanged = true;
          }
          if (prepared.isNotEmpty &&
              await _syncWrite(
                () => _supabase.saveCustomProductsBulk(prepared),
              )) {
            for (final entry in pushedRevs.entries) {
              if ((_productMutationRev[entry.key] ?? 0) == entry.value) {
                _dirtyProductIds.remove(entry.key);
                _acceptStockAcknowledgement(entry.key);
              }
            }
            await _storage.saveIdSet(_keyDirtyProducts, _dirtyProductIds);
            await _storage.saveCustomProducts(_customProducts);
            // Quiet/background retries must also refresh the pending-sync UI
            // and any acknowledged stock values once the cloud confirms them.
            hasDataChanged = true;
          }
        } else {
          _dirtyProductIds.removeAll(pushedIds);
          await _storage.saveIdSet(_keyDirtyProducts, _dirtyProductIds);
          hasDataChanged = true;
        }
      }
      // Only download full custom product catalog on initial/manual sync or
      // explicit product Realtime signal — never on idle background polls.
      final shouldPullProducts =
          wantScope(syncScopeProducts) &&
          (scopes != null ||
              (syncShopsAndRoutes ?? (notify || _customProducts.isEmpty)));
      if (shouldPullProducts) {
        final productsRes = await _syncRead(
          () => _supabase.fetchCustomProductsWithStatus(),
        );
        if (productsRes.success) {
          final allDeletedProducts = {
            ...effectiveDeletedProductIds,
            ..._locallyDeletedProductIds,
            ..._sessionDeletedProductIds,
          };
          final prePullRateSnapshot = _snapshotProductRates();
          final merged = _mergeCloudEntity<CatalogProduct>(
            localItems: _customProducts,
            cloudItems: productsRes.items,
            dirtyIds: _dirtyProductIds,
            deletedIds: allDeletedProducts,
            idOf: (p) => p.id,
            differs: _productsDiffer,
            pruneMissingSynced: true,
          );
          if (merged != null) {
            _customProducts = merged
                .where((p) => !allDeletedProducts.contains(p.id))
                .toList();
            final batchlessProductIds = _removeLegacyProductBatches();
            await _applyPurvaTaxBackfill();
            OrderCatalogService.setCustomProducts(_customProducts);
            pulledChangedRateKeys = _diffChangedRateKeys(
              prePullRateSnapshot,
              OrderCatalogService.allProducts,
            );
            _syncOpenOrderStockReservations();
            await _storage.saveCustomProducts(_customProducts);
            if (batchlessProductIds.isNotEmpty) {
              await _flushDirtyCustomProducts(batchlessProductIds);
            }
            if (pulledChangedRateKeys.isNotEmpty &&
                await _syncBookedOrderRatesForCatalogUpdates(
                  changedRateKeys: pulledChangedRateKeys,
                  notify: false,
                ) > 0) {
              hasDataChanged = true;
            }
            hasDataChanged = true;
          }
        }
      }

      if (_dirtyHiddenProductsFlag) {
        if (await _syncWrite(
          () => _supabase.saveHiddenProductIds(_hiddenProductIds.toList()),
        )) {
          _dirtyHiddenProductsFlag = false;
          await _storage.saveBoolFlag(_keyDirtyHiddenProductsFlag, false);
        }
      } else if (shouldPullProducts) {
        final hiddenRes = await _syncRead(
          () => _supabase.fetchHiddenProductIdsWithStatus(),
        );
        if (hiddenRes.success) {
          final sessionBuiltInDeletes = _sessionDeletedProductIds
              .where(OrderCatalogService.isBuiltInProduct)
              .toSet();
          final cloudHidden = {...hiddenRes.items, ...sessionBuiltInDeletes};
          if (sessionBuiltInDeletes.any(
            (id) => !hiddenRes.items.contains(id),
          )) {
            _dirtyHiddenProductsFlag = true;
            await _storage.saveBoolFlag(_keyDirtyHiddenProductsFlag, true);
          }
          if (cloudHidden.length != _hiddenProductIds.length ||
              !_hiddenProductIds.containsAll(cloudHidden)) {
            _hiddenProductIds = cloudHidden;
            OrderCatalogService.setHiddenProductIds(_hiddenProductIds);
            await _storage.saveIdSet(_keyHiddenProducts, _hiddenProductIds);
            hasDataChanged = true;
          }
        }
      }

      _syncCheckpoint();

      // 4. Synchronize Collections (Flush deletes -> Push dirty -> Pull)
      if (_locallyDeletedCollectionIds.isNotEmpty) {
        final ids = _locallyDeletedCollectionIds.toList();
        if (await _syncWrite(() => _supabase.deleteCollectionsBulk(ids))) {
          _locallyDeletedCollectionIds.removeAll(ids);
          await _storage.saveDeletedCollectionIds(_locallyDeletedCollectionIds);
        }
      }
      if (_dirtyCollectionIds.isNotEmpty) {
        final pushedIds = _dirtyCollectionIds.toList();
        final dirty = _collections
            .where((c) => pushedIds.contains(c.id))
            .toList();
        for (int i = 0; i < dirty.length; i++) {
          dirty[i] = await _offloadCollectionPhotoIfNeeded(dirty[i]);
        }
        if (dirty.isEmpty ||
            await _syncWrite(() => _supabase.saveCollectionsBulk(dirty))) {
          _dirtyCollectionIds.removeAll(pushedIds);
          await _storage.saveIdSet(_keyDirtyCollections, _dirtyCollectionIds);
        }
      }
      final pullCollections = wantScope(syncScopeCollections);
      if (pullCollections) {
        final cachedCollections = {for (final c in _collections) c.id: c};
        final collsRes = await _syncRead(
          () => _supabase.fetchCollectionsIncremental(
            cachedById: cachedCollections,
          ),
        );
        if (collsRes.success) {
          final previousCollIds = {for (final c in _collections) c.id};
          final merged = _mergeCloudEntity<CollectionModel>(
            localItems: _collections,
            cloudItems: collsRes.items,
            dirtyIds: _dirtyCollectionIds,
            deletedIds: _locallyDeletedCollectionIds,
            idOf: (c) => c.id,
            differs: _collectionsDiffer,
            pruneMissingSynced: true,
          );
          if (merged != null) {
            merged.sort((a, b) => b.collectedAt.compareTo(a.collectedAt));
            _collections = merged;
            await _storage.saveCollections(_collections);
            hasDataChanged = true;
            final incoming = merged
                .where((c) => !previousCollIds.contains(c.id))
                .toList();
            unawaited(_dispatchAutoSmsForSyncedCollections(incoming));
          }
        }
      }

      _syncCheckpoint();

      // 4. Synchronize Pending Bills (Sync tombstones -> Flush deletes -> Push dirty -> Pull)
      final pullPendingBills = wantScope(syncScopePendingBills);
      final billTombstoneRes = pullPendingBills
          ? await _syncRead(
              () => _supabase.fetchDeletedPendingBillTombstonesWithStatus(),
            )
          : const CloudFetchResult<String>(success: false, items: []);
      bool billTombstonesDirty = false;
      if (billTombstoneRes.success) {
        final mergedBillTombstones = {
          ..._cloudDeletedBillIds,
          ...billTombstoneRes.items,
          ..._locallyDeletedBillIds,
          ..._sessionDeletedBillIds,
        };
        if (mergedBillTombstones.length != _cloudDeletedBillIds.length ||
            !_cloudDeletedBillIds.containsAll(mergedBillTombstones)) {
          _cloudDeletedBillIds = mergedBillTombstones;
          await _storage.saveIdSet(_keyCloudDeletedBills, _cloudDeletedBillIds);
        }
        if (billTombstoneRes.items.length != _cloudDeletedBillIds.length ||
            !billTombstoneRes.items.toSet().containsAll(_cloudDeletedBillIds)) {
          billTombstonesDirty = true;
        }
      } else {
        _cloudDeletedBillIds = {
          ..._cloudDeletedBillIds,
          ..._locallyDeletedBillIds,
          ..._sessionDeletedBillIds,
        };
      }

      final allBillTombstones = {
        ..._locallyDeletedBillIds,
        ..._cloudDeletedBillIds,
        ..._sessionDeletedBillIds,
      };
      if (allBillTombstones.isNotEmpty) {
        final removedLocalBill = _pendingBills.any(
          (b) => allBillTombstones.contains(b.id),
        );
        _pendingBills.removeWhere((b) => allBillTombstones.contains(b.id));
        if (_dirtyBillIds.any(allBillTombstones.contains)) {
          _dirtyBillIds.removeAll(allBillTombstones);
          await _storage.saveIdSet(_keyDirtyBills, _dirtyBillIds);
        }
        if (removedLocalBill) {
          await _storage.savePendingBills(_pendingBills);
          hasDataChanged = true;
        }
      }

      if (_locallyDeletedBillIds.isNotEmpty) {
        final ids = _locallyDeletedBillIds.toList();
        if (await _syncWrite(() => _supabase.deletePendingBillsBulk(ids))) {
          _locallyDeletedBillIds.removeAll(ids);
          await _storage.saveDeletedBillIds(_locallyDeletedBillIds);
          billTombstonesDirty = true;
        }
      }
      if (billTombstonesDirty && _cloudDeletedBillIds.isNotEmpty) {
        await _syncWrite(
          () => _supabase.saveDeletedPendingBillTombstones(
            _cloudDeletedBillIds.toList(),
          ),
        );
      }
      if (_dirtyBillIds.isNotEmpty) {
        final pushedIds = _dirtyBillIds.toList();
        final dirty = _pendingBills
            .where((b) => pushedIds.contains(b.id))
            .toList();
        if (dirty.isEmpty ||
            await _syncWrite(() => _supabase.savePendingBillsBulk(dirty))) {
          _dirtyBillIds.removeAll(pushedIds);
          await _storage.saveIdSet(_keyDirtyBills, _dirtyBillIds);
        }
      }
      CloudFetchResult<PendingBillModel>? billsRes;
      if (pullPendingBills) {
        final cachedBills = {for (final b in _pendingBills) b.id: b};
        final res = await _syncRead(
          () => _supabase.fetchPendingBillsIncremental(cachedById: cachedBills),
        );
        billsRes = res;
        if (res.success) {
          final effectiveBillTombstones = {
            ..._locallyDeletedBillIds,
            ..._cloudDeletedBillIds,
            ..._sessionDeletedBillIds,
          };
          final zombieBillCloudIds = res.items
              .where((b) => effectiveBillTombstones.contains(b.id))
              .map((b) => b.id)
              .toList();
          if (zombieBillCloudIds.isNotEmpty) {
            await _syncWrite(
              () => _supabase.deletePendingBillsBulk(zombieBillCloudIds),
            );
          }
          final merged = _mergeCloudEntity<PendingBillModel>(
            localItems: _pendingBills,
            cloudItems: res.items,
            dirtyIds: _dirtyBillIds,
            deletedIds: effectiveBillTombstones,
            idOf: (b) => b.id,
            differs: _billsDiffer,
            pruneMissingSynced: true,
          );
          if (merged != null) {
            merged.sort((a, b) => b.createdAt.compareTo(a.createdAt));
            _pendingBills = merged;
            await _storage.savePendingBills(_pendingBills);
            hasDataChanged = true;
          }
        }
      }

      if ((pullCollections || wantScope(syncScopePendingBills)) &&
          await _reconcilePendingBillsFromCollections(pushToCloud: true)) {
        hasDataChanged = true;
      }

      _syncCheckpoint();

      // 5. Synchronize Sales Orders (Sync tombstones -> Flush deletes -> Push dirty -> Pull & Update)
      final pullOrders = wantScope(syncScopeOrders);
      final CloudFetchResult<String> tombstoneRes = pullOrders
          ? await _syncRead(
              () => _supabase.fetchDeletedOrderTombstonesWithStatus(),
            )
          : const CloudFetchResult(success: false, items: []);
      bool tombstonesDirty = false;
      if (tombstoneRes.success) {
        final mergedTombstones = {
          ..._cloudDeletedOrderIds,
          ...tombstoneRes.items,
          ..._locallyDeletedOrderIds,
          ..._sessionDeletedOrderIds,
        };
        if (mergedTombstones.length != _cloudDeletedOrderIds.length ||
            !_cloudDeletedOrderIds.containsAll(mergedTombstones)) {
          _cloudDeletedOrderIds = mergedTombstones;
          await _storage.saveIdSet(
            _keyCloudDeletedOrders,
            _cloudDeletedOrderIds,
          );
        }
        if (tombstoneRes.items.length != _cloudDeletedOrderIds.length ||
            !tombstoneRes.items.toSet().containsAll(_cloudDeletedOrderIds)) {
          tombstonesDirty = true;
        }
      } else {
        _cloudDeletedOrderIds = {
          ..._cloudDeletedOrderIds,
          ..._locallyDeletedOrderIds,
          ..._sessionDeletedOrderIds,
        };
      }

      final allOrderTombstones = {
        ..._locallyDeletedOrderIds,
        ..._cloudDeletedOrderIds,
        ..._sessionDeletedOrderIds,
      };
      if (allOrderTombstones.isNotEmpty) {
        final removedLocal = _salesOrders.any(
          (o) => allOrderTombstones.contains(o.id),
        );
        _salesOrders.removeWhere((o) => allOrderTombstones.contains(o.id));
        if (_dirtyOrderIds.any(allOrderTombstones.contains)) {
          _dirtyOrderIds.removeAll(allOrderTombstones);
          await _storage.saveIdSet(_keyDirtyOrders, _dirtyOrderIds);
        }
        if (removedLocal) {
          await _storage.saveSalesOrders(_salesOrders);
          hasDataChanged = true;
        }
      }

      if (_locallyDeletedOrderIds.isNotEmpty) {
        final ids = _locallyDeletedOrderIds.toList();
        if (await _syncWrite(() => _supabase.deleteSalesOrdersBulk(ids))) {
          _locallyDeletedOrderIds.removeAll(ids);
          await _storage.saveIdSet(_keyDeletedOrders, _locallyDeletedOrderIds);
          tombstonesDirty = true;
        }
      }
      if (tombstonesDirty && _cloudDeletedOrderIds.isNotEmpty) {
        await _syncWrite(
          () => _supabase.saveDeletedOrderTombstones(
            _cloudDeletedOrderIds.toList(),
          ),
        );
      }
      if (_dirtyOrderIds.isNotEmpty) {
        final pushedIds = _dirtyOrderIds.toList();
        final dirty = _salesOrders
            .where((o) => pushedIds.contains(o.id))
            .toList();
        if (dirty.isEmpty ||
            await _syncWrite(() => _supabase.saveSalesOrdersBulk(dirty))) {
          _dirtyOrderIds.removeAll(pushedIds);
          await _storage.saveIdSet(_keyDirtyOrders, _dirtyOrderIds);
        }
      }
      if (pullOrders) {
        final ordersRes = await _syncRead(
          () => _supabase.fetchSalesOrdersWithStatus(),
        );
        if (ordersRes.success) {
          final effectiveTombstones = {
            ..._locallyDeletedOrderIds,
            ..._cloudDeletedOrderIds,
            ..._sessionDeletedOrderIds,
          };
          final zombieCloudIds = ordersRes.items
              .where((o) => effectiveTombstones.contains(o.id))
              .map((o) => o.id)
              .toList();
          if (zombieCloudIds.isNotEmpty) {
            await _syncWrite(
              () => _supabase.deleteSalesOrdersBulk(zombieCloudIds),
            );
          }
          final merged = _mergeCloudEntity<SalesOrderModel>(
            localItems: _salesOrders,
            cloudItems: ordersRes.items,
            dirtyIds: _dirtyOrderIds,
            deletedIds: effectiveTombstones,
            idOf: (o) => o.id,
            differs: _ordersDiffer,
            pruneMissingSynced: true,
          );
          if (merged != null) {
            merged.sort((a, b) => b.orderDate.compareTo(a.orderDate));
            _salesOrders = merged;
            _syncOpenOrderStockReservations();
            await _storage.saveSalesOrders(_salesOrders);
            hasDataChanged = true;
          }
          if (await _normalizeMixedFirmOrders(pushDirtyToCloud: true)) {
            hasDataChanged = true;
          }
          if (pulledChangedRateKeys.isNotEmpty &&
              await _syncBookedOrderRatesForCatalogUpdates(
                changedRateKeys: pulledChangedRateKeys,
                notify: false,
              ) > 0) {
            hasDataChanged = true;
          }
        }
      }

      _syncCheckpoint();

      final shouldPullDesignSchemes =
          shouldPullProducts ||
          wantScope(syncScopeConfigs) ||
          wantScope(syncScopeOrders) ||
          wantScope(syncScopeSalesBills);

      if (_dirtyCompanySchemesFlag) {
        if (await _syncWrite(
          () => _supabase.saveCompanySchemes(_companySchemePercents),
        )) {
          _dirtyCompanySchemesFlag = false;
          await _storage.saveBoolFlag(_keyDirtyCompanySchemesFlag, false);
        }
      } else if (shouldPullDesignSchemes) {
        final csRes = await _syncRead(
          () => _supabase.fetchCompanySchemesWithStatus(),
        );
        if (csRes.success) {
          final remoteSchemes = csRes.items.isNotEmpty
              ? csRes.items.first
              : <String, double>{};
          if (!mapEquals(remoteSchemes, _companySchemePercents)) {
            _companySchemePercents = remoteSchemes;
            OrderCatalogService.setCompanySchemePercents(
              _companySchemePercents,
            );
            await _storage.saveCompanySchemes(_companySchemePercents);
            hasDataChanged = true;
          }
        }
      }

      if (_dirtyLegacyOrderStockFlag) {
        if (await _syncWrite(
          () => _supabase.saveLegacyOrderStock(_legacyOrderStock),
        )) {
          _dirtyLegacyOrderStockFlag = false;
          await _storage.saveBoolFlag(_keyDirtyLegacyOrderStockFlag, false);
        }
      } else if (shouldPullDesignSchemes) {
        final lsRes = await _syncRead(
          () => _supabase.fetchLegacyOrderStockWithStatus(),
        );
        if (lsRes.success) {
          final remoteLegacy = lsRes.items.isNotEmpty
              ? lsRes.items.first
              : <String, double>{};
          if (!mapEquals(remoteLegacy, _legacyOrderStock)) {
            _legacyOrderStock = remoteLegacy;
            OrderCatalogService.setLegacyOrderStockMap(_legacyOrderStock);
            await _storage.saveLegacyOrderStock(_legacyOrderStock);
            hasDataChanged = true;
          }
        }
      }

      if (_dirtyComboRulesFlag) {
        if (await _syncWrite(() => _supabase.saveComboRules(_comboRules))) {
          _dirtyComboRulesFlag = false;
          await _storage.saveBoolFlag(_keyDirtyComboRulesFlag, false);
        }
      } else if (shouldPullDesignSchemes) {
        final crRes = await _syncRead(
          () => _supabase.fetchComboRulesWithStatus(),
        );
        if (crRes.success) {
          final nextList = List<ParentChildComboRule>.from(crRes.items);
          if (jsonEncode(nextList.map((e) => e.toJson()).toList()) !=
              jsonEncode(_comboRules.map((e) => e.toJson()).toList())) {
            _comboRules = nextList;
            OrderCatalogService.setComboRules(_comboRules);
            await _storage.saveComboRules(_comboRules);
            hasDataChanged = true;
          }
        }
      }

      if (_dirtyProductSchemesFlag) {
        if (await _syncWrite(
          () => _supabase.saveProductSchemes(_productSchemeRules),
        )) {
          _dirtyProductSchemesFlag = false;
          await _storage.saveBoolFlag(_keyDirtyProductSchemesFlag, false);
        }
      } else if (shouldPullDesignSchemes) {
        final psRes = await _syncRead(
          () => _supabase.fetchProductSchemesWithStatus(),
        );
        if (psRes.success) {
          final nextList = List<ProductSchemeRule>.from(psRes.items);
          if (jsonEncode(nextList.map((e) => e.toJson()).toList()) !=
              jsonEncode(_productSchemeRules.map((e) => e.toJson()).toList())) {
            _productSchemeRules = nextList;
            OrderCatalogService.setProductSchemeRules(_productSchemeRules);
            await _storage.saveProductSchemes(_productSchemeRules);
            hasDataChanged = true;
          }
        }
      }

      if (_dirtyForceSaleFlag) {
        if (await _syncWrite(
          () => _supabase.saveForceSaleRules(_forceSaleRules),
        )) {
          _dirtyForceSaleFlag = false;
          await _storage.saveBoolFlag(_keyDirtyForceSaleFlag, false);
        }
      } else if (shouldPullDesignSchemes) {
        final fsRes = await _syncRead(
          () => _supabase.fetchForceSaleRulesWithStatus(),
        );
        if (fsRes.success) {
          final nextList = List<ForceSaleRule>.from(fsRes.items);
          if (jsonEncode(nextList.map((e) => e.toJson()).toList()) !=
              jsonEncode(_forceSaleRules.map((e) => e.toJson()).toList())) {
            _forceSaleRules = nextList;
            OrderCatalogService.setForceSaleRules(_forceSaleRules);
            await _storage.saveForceSaleRules(_forceSaleRules);
            hasDataChanged = true;
          }
        }
      }

      if (_dirtyErpSettingsFlag) {
        // Before pushing local changes (e.g., series counter or date lock from
        // an updated desktop install), backfill any blank letterhead/GSTIN from
        // cloud so a fresh client never overwrites Purva/Manas GSTIN remotely.
        final cloudRes = await _syncRead(
          () => _supabase.fetchErpSettingsWithStatus(),
        );
        if (cloudRes.success && cloudRes.items.isNotEmpty) {
          final mergedBeforePush = _erpSettings.mergePreservingNonEmpty(
            cloudRes.items.first,
          );
          if (jsonEncode(mergedBeforePush.toJson()) !=
              jsonEncode(_erpSettings.toJson())) {
            _erpSettings = mergedBeforePush;
            _applyErpLetterheads();
            await _storage.saveErpSettings(_erpSettings);
          }
        }
        if (await _syncWrite(() => _supabase.saveErpSettings(_erpSettings))) {
          _dirtyErpSettingsFlag = false;
          await _storage.saveBoolFlag(_keyDirtyErpSettingsFlag, false);
        }
      } else if (shouldPullDesignSchemes) {
        final esRes = await _syncRead(
          () => _supabase.fetchErpSettingsWithStatus(),
        );
        if (esRes.success && esRes.items.isNotEmpty) {
          var merged = esRes.items.first.mergePreservingNonEmpty(_erpSettings);
          // Never regress a firm's forward date lock across devices.
          for (final firmName in const ['Purva Enterprises', 'Manas Sales']) {
            final localLock = _erpSettings.minWorkingDateForFirm(firmName);
            if (localLock != null) {
              merged = merged.withMinWorkingDate(firmName, localLock);
            }
          }
          if (jsonEncode(merged.toJson()) != jsonEncode(_erpSettings.toJson())) {
            _erpSettings = merged;
            _applyErpLetterheads();
            await _storage.saveErpSettings(_erpSettings);
            hasDataChanged = true;
          }
        }
      }

      _syncCheckpoint();

      // 7. Synchronize Cash Handovers
      if (_locallyDeletedHandoverIds.isNotEmpty) {
        final ids = _locallyDeletedHandoverIds.toList();
        if (await _syncWrite(() => _supabase.deleteCashHandoversBulk(ids))) {
          _locallyDeletedHandoverIds.removeAll(ids);
          await _storage.saveIdSet(
            _keyDeletedHandovers,
            _locallyDeletedHandoverIds,
          );
        }
      }
      if (_dirtyHandoverIds.isNotEmpty) {
        final pushedIds = _dirtyHandoverIds.toList();
        final dirty = _cashHandovers
            .where((h) => pushedIds.contains(h.id))
            .toList();
        if (dirty.isEmpty ||
            await _syncWrite(() => _supabase.saveCashHandoversBulk(dirty))) {
          _dirtyHandoverIds.removeAll(pushedIds);
          await _storage.saveIdSet(_keyDirtyHandovers, _dirtyHandoverIds);
        }
      }
      if (wantScope(syncScopeCashHandovers)) {
        final handoversRes = await _syncRead(
          () => _supabase.fetchCashHandoversWithStatus(),
        );
        if (handoversRes.success) {
          final merged = _mergeCloudEntity<CashHandoverModel>(
            localItems: _cashHandovers,
            cloudItems: handoversRes.items,
            dirtyIds: _dirtyHandoverIds,
            deletedIds: _locallyDeletedHandoverIds,
            idOf: (h) => h.id,
            differs: _handoversDiffer,
            pruneMissingSynced: true,
          );
          if (merged != null) {
            merged.sort((a, b) => b.date.compareTo(a.date));
            _cashHandovers = merged;
            await _storage.saveCashHandovers(_cashHandovers);
            hasDataChanged = true;
          }
        }
      }

      _syncCheckpoint();

      // 8. Synchronize Vehicle Collections
      if (_locallyDeletedVehicleCollectionIds.isNotEmpty) {
        final ids = _locallyDeletedVehicleCollectionIds.toList();
        if (await _syncWrite(
          () => _supabase.deleteVehicleCollectionsBulk(ids),
        )) {
          _locallyDeletedVehicleCollectionIds.removeAll(ids);
          await _storage.saveIdSet(
            _keyDeletedVehicleCollections,
            _locallyDeletedVehicleCollectionIds,
          );
        }
      }
      if (_dirtyVehicleCollectionIds.isNotEmpty) {
        final pushedIds = _dirtyVehicleCollectionIds.toList();
        final dirty = _vehicleCollections
            .where((v) => pushedIds.contains(v.id))
            .toList();
        if (dirty.isEmpty ||
            await _syncWrite(
              () => _supabase.saveVehicleCollectionsBulk(dirty),
            )) {
          _dirtyVehicleCollectionIds.removeAll(pushedIds);
          await _storage.saveIdSet(
            _keyDirtyVehicleCollections,
            _dirtyVehicleCollectionIds,
          );
        }
      }
      if (wantScope(syncScopeVehicleCollections)) {
        final vcRes = await _syncRead(
          () => _supabase.fetchVehicleCollectionsWithStatus(),
        );
        if (vcRes.success) {
          final merged = _mergeCloudEntity<VehicleCollectionModel>(
            localItems: _vehicleCollections,
            cloudItems: vcRes.items,
            dirtyIds: _dirtyVehicleCollectionIds,
            deletedIds: _locallyDeletedVehicleCollectionIds,
            idOf: (v) => v.id,
            differs: _vehicleCollectionsDiffer,
            pruneMissingSynced: true,
          );
          if (merged != null) {
            merged.sort((a, b) => b.date.compareTo(a.date));
            _vehicleCollections = merged;
            await _storage.saveVehicleCollections(_vehicleCollections);
            hasDataChanged = true;
          }
        }
      }

      // 8b. Synchronize ERP Purchase Bills, Sales Bills & Delivery Dispatches
      final pullPurchaseBills = wantScope(syncScopePurchaseBills);
      final pTombstoneRes = pullPurchaseBills
          ? await _syncRead(
              () => _supabase.fetchDeletedPurchaseBillTombstonesWithStatus(),
            )
          : const CloudFetchResult<String>(success: false, items: []);
      bool pTombstonesDirty = false;
      if (pTombstoneRes.success) {
        final mergedPTombstones = {
          ..._cloudDeletedPurchaseBillIds,
          ...pTombstoneRes.items,
          ..._locallyDeletedPurchaseBillIds,
          ..._sessionDeletedPurchaseBillIds,
        };
        if (mergedPTombstones.length != _cloudDeletedPurchaseBillIds.length ||
            !_cloudDeletedPurchaseBillIds.containsAll(mergedPTombstones)) {
          _cloudDeletedPurchaseBillIds = mergedPTombstones;
          await _storage.saveIdSet(
            _keyCloudDeletedPurchaseBills,
            _cloudDeletedPurchaseBillIds,
          );
        }
        if (pTombstoneRes.items.length != _cloudDeletedPurchaseBillIds.length ||
            !pTombstoneRes.items.toSet().containsAll(
              _cloudDeletedPurchaseBillIds,
            )) {
          pTombstonesDirty = true;
        }
      } else {
        _cloudDeletedPurchaseBillIds = {
          ..._cloudDeletedPurchaseBillIds,
          ..._locallyDeletedPurchaseBillIds,
          ..._sessionDeletedPurchaseBillIds,
        };
      }
      final allPurchaseTombstones = {
        ..._locallyDeletedPurchaseBillIds,
        ..._cloudDeletedPurchaseBillIds,
        ..._sessionDeletedPurchaseBillIds,
      };
      if (allPurchaseTombstones.isNotEmpty) {
        final removedLocalPb = _purchaseBills.any(
          (b) => allPurchaseTombstones.contains(b.id),
        );
        _purchaseBills.removeWhere(
          (b) => allPurchaseTombstones.contains(b.id),
        );
        if (_dirtyPurchaseBillIds.any(allPurchaseTombstones.contains)) {
          _dirtyPurchaseBillIds.removeAll(allPurchaseTombstones);
          await _storage.saveIdSet(
            _keyDirtyPurchaseBills,
            _dirtyPurchaseBillIds,
          );
        }
        if (removedLocalPb) {
          await _storage.savePurchaseBills(_purchaseBills);
          hasDataChanged = true;
        }
      }
      if (_locallyDeletedPurchaseBillIds.isNotEmpty) {
        final ids = _locallyDeletedPurchaseBillIds.toList();
        if (await _syncWrite(() => _supabase.deletePurchaseBillsBulk(ids))) {
          _locallyDeletedPurchaseBillIds.removeAll(ids);
          await _storage.saveIdSet(
            _keyDeletedPurchaseBills,
            _locallyDeletedPurchaseBillIds,
          );
          pTombstonesDirty = true;
        }
      }
      if (pTombstonesDirty && _cloudDeletedPurchaseBillIds.isNotEmpty) {
        await _syncWrite(
          () => _supabase.saveDeletedPurchaseBillTombstones(
            _cloudDeletedPurchaseBillIds.toList(),
          ),
        );
      }
      if (_dirtyPurchaseBillIds.isNotEmpty) {
        final pushedIds = _dirtyPurchaseBillIds.toList();
        final dirty = _purchaseBills
            .where((b) => pushedIds.contains(b.id))
            .toList();
        if (dirty.isEmpty ||
            await _syncWrite(() => _supabase.savePurchaseBillsBulk(dirty))) {
          _dirtyPurchaseBillIds.removeAll(pushedIds);
          await _storage.saveIdSet(
            _keyDirtyPurchaseBills,
            _dirtyPurchaseBillIds,
          );
        }
      }
      if (pullPurchaseBills) {
        final pBillsRes = await _syncRead(
          () => _supabase.fetchPurchaseBillsWithStatus(),
        );
        if (pBillsRes.success) {
          final effectivePurchaseTombstones = {
            ..._locallyDeletedPurchaseBillIds,
            ..._cloudDeletedPurchaseBillIds,
            ..._sessionDeletedPurchaseBillIds,
          };
          final zombiePurchaseCloudIds = pBillsRes.items
              .where((b) => effectivePurchaseTombstones.contains(b.id))
              .map((b) => b.id)
              .toList();
          if (zombiePurchaseCloudIds.isNotEmpty) {
            await _syncWrite(
              () => _supabase.deletePurchaseBillsBulk(zombiePurchaseCloudIds),
            );
          }
          final merged = _mergeCloudEntity<PurchaseBillModel>(
            localItems: _purchaseBills,
            cloudItems: pBillsRes.items,
            dirtyIds: _dirtyPurchaseBillIds,
            deletedIds: effectivePurchaseTombstones,
            idOf: (b) => b.id,
            differs: _purchaseBillsDiffer,
            pruneMissingSynced: true,
          );
          if (merged != null) {
            merged.sort((a, b) => b.purchaseDate.compareTo(a.purchaseDate));
            _purchaseBills = merged;
            await _storage.savePurchaseBills(_purchaseBills);
            hasDataChanged = true;
          }
        }
      }

      final pullSalesBills = wantScope(syncScopeSalesBills);
      final sTombstoneRes = pullSalesBills
          ? await _syncRead(
              () => _supabase.fetchDeletedSalesBillTombstonesWithStatus(),
            )
          : const CloudFetchResult<String>(success: false, items: []);
      bool sTombstonesDirty = false;
      if (sTombstoneRes.success) {
        final mergedSTombstones = {
          ..._cloudDeletedSalesBillIds,
          ...sTombstoneRes.items,
          ..._locallyDeletedSalesBillIds,
          ..._sessionDeletedSalesBillIds,
        };
        if (mergedSTombstones.length != _cloudDeletedSalesBillIds.length ||
            !_cloudDeletedSalesBillIds.containsAll(mergedSTombstones)) {
          _cloudDeletedSalesBillIds = mergedSTombstones;
          await _storage.saveIdSet(
            _keyCloudDeletedSalesBills,
            _cloudDeletedSalesBillIds,
          );
        }
        if (sTombstoneRes.items.length != _cloudDeletedSalesBillIds.length ||
            !sTombstoneRes.items.toSet().containsAll(
              _cloudDeletedSalesBillIds,
            )) {
          sTombstonesDirty = true;
        }
      } else {
        _cloudDeletedSalesBillIds = {
          ..._cloudDeletedSalesBillIds,
          ..._locallyDeletedSalesBillIds,
          ..._sessionDeletedSalesBillIds,
        };
      }
      final allSalesTombstones = {
        ..._locallyDeletedSalesBillIds,
        ..._cloudDeletedSalesBillIds,
        ..._sessionDeletedSalesBillIds,
      };
      if (allSalesTombstones.isNotEmpty) {
        final removedLocalSb = _salesBills.any(
          (b) => allSalesTombstones.contains(b.id),
        );
        _salesBills.removeWhere(
          (b) => allSalesTombstones.contains(b.id),
        );
        if (_dirtySalesBillIds.any(allSalesTombstones.contains)) {
          _dirtySalesBillIds.removeAll(allSalesTombstones);
          await _storage.saveIdSet(_keyDirtySalesBills, _dirtySalesBillIds);
        }
        if (removedLocalSb) {
          await _storage.saveSalesBills(_salesBills);
          hasDataChanged = true;
        }
      }
      if (_locallyDeletedSalesBillIds.isNotEmpty) {
        final ids = _locallyDeletedSalesBillIds.toList();
        if (await _syncWrite(() => _supabase.deleteSalesBillsBulk(ids))) {
          _locallyDeletedSalesBillIds.removeAll(ids);
          await _storage.saveIdSet(
            _keyDeletedSalesBills,
            _locallyDeletedSalesBillIds,
          );
          sTombstonesDirty = true;
        }
      }
      if (sTombstonesDirty && _cloudDeletedSalesBillIds.isNotEmpty) {
        await _syncWrite(
          () => _supabase.saveDeletedSalesBillTombstones(
            _cloudDeletedSalesBillIds.toList(),
          ),
        );
      }
      if (_dirtySalesBillIds.isNotEmpty) {
        final pushedIds = _dirtySalesBillIds.toList();
        final dirty = _salesBills
            .where((b) => pushedIds.contains(b.id))
            .toList();
        if (dirty.isEmpty ||
            await _syncWrite(() => _supabase.saveSalesBillsBulk(dirty))) {
          _dirtySalesBillIds.removeAll(pushedIds);
          await _storage.saveIdSet(_keyDirtySalesBills, _dirtySalesBillIds);
        }
      }
      CloudFetchResult<SalesBillModel>? sBillsRes;
      if (pullSalesBills) {
        final res = await _syncRead(
          () => _supabase.fetchSalesBillsWithStatus(),
        );
        sBillsRes = res;
        if (res.success) {
          final effectiveSalesTombstones = {
            ..._locallyDeletedSalesBillIds,
            ..._cloudDeletedSalesBillIds,
            ..._sessionDeletedSalesBillIds,
          };
          final zombieSalesCloudIds = res.items
              .where((b) => effectiveSalesTombstones.contains(b.id))
              .map((b) => b.id)
              .toList();
          if (zombieSalesCloudIds.isNotEmpty) {
            await _syncWrite(
              () => _supabase.deleteSalesBillsBulk(zombieSalesCloudIds),
            );
          }
          final merged = _mergeCloudEntity<SalesBillModel>(
            localItems: _salesBills,
            cloudItems: res.items,
            dirtyIds: _dirtySalesBillIds,
            deletedIds: effectiveSalesTombstones,
            idOf: (b) => b.id,
            differs: _salesBillsDiffer,
            pruneMissingSynced: true,
          );
          if (merged != null) {
            merged.sort(SalesBillModel.compareBySerialDesc);
            _salesBills = merged;
            await _storage.saveSalesBills(_salesBills);
            hasDataChanged = true;
          }
        }
      }

      if (_locallyDeletedDispatchIds.isNotEmpty) {
        final ids = _locallyDeletedDispatchIds.toList();
        if (await _syncWrite(
          () => _supabase.deleteDeliveryDispatchesBulk(ids),
        )) {
          _locallyDeletedDispatchIds.removeAll(ids);
          await _storage.saveIdSet(
            _keyDeletedDispatches,
            _locallyDeletedDispatchIds,
          );
        }
      }
      if (_dirtyDispatchIds.isNotEmpty) {
        final pushedIds = _dirtyDispatchIds.toList();
        final dirty = _deliveryDispatches
            .where((d) => pushedIds.contains(d.pendingBillId))
            .toList();
        if (dirty.isEmpty ||
            await _syncWrite(
              () => _supabase.saveDeliveryDispatchesBulk(dirty),
            )) {
          _dirtyDispatchIds.removeAll(pushedIds);
          await _storage.saveIdSet(_keyDirtyDispatches, _dirtyDispatchIds);
        }
      }
      if (wantScope(syncScopeDispatches)) {
        final dispRes = await _syncRead(
          () => _supabase.fetchDeliveryDispatchesWithStatus(),
        );
        if (dispRes.success) {
          final merged = _mergeCloudEntity<DeliveryDispatchModel>(
            localItems: _deliveryDispatches,
            cloudItems: dispRes.items,
            dirtyIds: _dirtyDispatchIds,
            deletedIds: _locallyDeletedDispatchIds,
            idOf: (d) => d.pendingBillId,
            differs: _dispatchesDiffer,
            pruneMissingSynced: true,
          );
          if (merged != null) {
            merged.sort((a, b) => b.assignedAt.compareTo(a.assignedAt));
            _deliveryDispatches = merged;
            await _storage.saveDeliveryDispatches(_deliveryDispatches);
            hasDataChanged = true;
          }
        }
        if (await expireDueDispatchesIfNeeded(notify: false) > 0) {
          hasDataChanged = true;
        }
      }

      if (_dirtyAdvanceDeductionsFlag) {
        if (await _syncWrite(
          () => _supabase.saveOutletAdvanceDeductions(
            _outletAdvanceDeductions,
          ),
        )) {
          _dirtyAdvanceDeductionsFlag = false;
          await _storage.saveBoolFlag(_keyDirtyAdvanceDeductionsFlag, false);
        }
      } else if (wantScope(syncScopeCollections) ||
          wantScope(syncScopePendingBills) ||
          wantScope(syncScopeSalesBills) ||
          wantScope(syncScopeConfigs)) {
        final advRes = await _syncRead(
          () => _supabase.fetchOutletAdvanceDeductionsWithStatus(),
        );
        if (advRes.success) {
          final merged = _mergeCloudEntity<OutletAdvanceDeduction>(
            localItems: _outletAdvanceDeductions,
            cloudItems: advRes.items,
            dirtyIds: const {},
            deletedIds: const {},
            idOf: (d) => d.id,
            differs: (a, b) => jsonEncode(a.toJson()) != jsonEncode(b.toJson()),
            pruneMissingSynced: true,
          );
          if (merged != null) {
            _outletAdvanceDeductions = merged;
            await _storage.saveOutletAdvanceDeductions(
              _outletAdvanceDeductions,
            );
            hasDataChanged = true;
          }
        }
      }

      if (sBillsRes != null &&
          sBillsRes.success &&
          billsRes != null &&
          billsRes.success &&
          _dirtySalesBillIds.isEmpty &&
          _dirtyBillIds.isEmpty) {
        if (await _pruneOrphanedSalesPendingBills()) {
          hasDataChanged = true;
        }
      }
      if (hasDataChanged) {
        await _reconcileOutletAdvanceDeductions(pushToCloud: false);
      }

      // 8c. Synchronize Debit & Credit Notes (Push offline dirty -> Pull cloud)
      if (_locallyDeletedCreditNoteIds.isNotEmpty) {
        final ids = _locallyDeletedCreditNoteIds.toList();
        if (await _syncWrite(
          () => _supabase.deleteDebitCreditNotesBulk(ids, isCredit: true),
        )) {
          _locallyDeletedCreditNoteIds.removeAll(ids);
          await _storage.saveIdSet(
            _keyDeletedCreditNotes,
            _locallyDeletedCreditNoteIds,
          );
        }
      }
      if (_locallyDeletedDebitNoteIds.isNotEmpty) {
        final ids = _locallyDeletedDebitNoteIds.toList();
        if (await _syncWrite(
          () => _supabase.deleteDebitCreditNotesBulk(ids, isCredit: false),
        )) {
          _locallyDeletedDebitNoteIds.removeAll(ids);
          await _storage.saveIdSet(
            _keyDeletedDebitNotes,
            _locallyDeletedDebitNoteIds,
          );
        }
      }
      if (_dirtyCreditNoteIds.isNotEmpty) {
        final pushedIds = _dirtyCreditNoteIds.toList();
        final dirty = _creditNotes
            .where((n) => pushedIds.contains(n.id))
            .toList();
        if (dirty.isEmpty ||
            await _syncWrite(() => _supabase.saveDebitCreditNotesBulk(dirty))) {
          _dirtyCreditNoteIds.removeAll(pushedIds);
          await _storage.saveIdSet(_keyDirtyCreditNotes, _dirtyCreditNoteIds);
        }
      }
      if (_dirtyDebitNoteIds.isNotEmpty) {
        final pushedIds = _dirtyDebitNoteIds.toList();
        final dirty = _debitNotes
            .where((n) => pushedIds.contains(n.id))
            .toList();
        if (dirty.isEmpty ||
            await _syncWrite(() => _supabase.saveDebitCreditNotesBulk(dirty))) {
          _dirtyDebitNoteIds.removeAll(pushedIds);
          await _storage.saveIdSet(_keyDirtyDebitNotes, _dirtyDebitNoteIds);
        }
      }
      if (wantScope(syncScopeSalesBills)) {
        final cNotesRes = await _syncRead(
          () => _supabase.fetchCreditNotesWithStatus(),
        );
        if (cNotesRes.success) {
          final merged = _mergeCloudEntity<DebitCreditNoteModel>(
            localItems: _creditNotes,
            cloudItems: cNotesRes.items,
            dirtyIds: _dirtyCreditNoteIds,
            deletedIds: _locallyDeletedCreditNoteIds,
            idOf: (n) => n.id,
            differs: _notesDiffer,
            pruneMissingSynced: true,
          );
          if (merged != null) {
            merged.sort((a, b) => b.noteDate.compareTo(a.noteDate));
            _creditNotes = merged;
            await _storage.saveCreditNotes(_creditNotes);
            hasDataChanged = true;
          }
        }
        final dNotesRes = await _syncRead(
          () => _supabase.fetchDebitNotesWithStatus(),
        );
        if (dNotesRes.success) {
          final merged = _mergeCloudEntity<DebitCreditNoteModel>(
            localItems: _debitNotes,
            cloudItems: dNotesRes.items,
            dirtyIds: _dirtyDebitNoteIds,
            deletedIds: _locallyDeletedDebitNoteIds,
            idOf: (n) => n.id,
            differs: _notesDiffer,
            pruneMissingSynced: true,
          );
          if (merged != null) {
            merged.sort((a, b) => b.noteDate.compareTo(a.noteDate));
            _debitNotes = merged;
            await _storage.saveDebitNotes(_debitNotes);
            hasDataChanged = true;
          }
        }
      }

      _syncCheckpoint();

      // 9. Synchronize Managed Vehicles, Employees, Purchase Parties & Tally Ledgers
      final shouldPullConfigs =
          wantScope(syncScopeConfigs) &&
          (scopes != null || (syncShopsAndRoutes ?? notify));
      if (_dirtyVehiclesFlag) {
        if (await _syncWrite(() => _supabase.saveManagedVehicles(_vehicles))) {
          _dirtyVehiclesFlag = false;
          await _storage.saveBoolFlag(_keyDirtyVehiclesFlag, false);
        }
      } else if (shouldPullConfigs) {
        final vRes = await _syncRead(
          () => _supabase.fetchManagedVehiclesWithStatus(),
        );
        if (vRes.success &&
            vRes.items.isNotEmpty &&
            vRes.items.join('|') != _vehicles.join('|')) {
          _vehicles = vRes.items;
          await _storage.saveVehicles(_vehicles);
          hasDataChanged = true;
        }
      }

      if (_dirtyEmployeesFlag) {
        if (await _syncWrite(
          () => _supabase.saveManagedEmployees(_employees),
        )) {
          _dirtyEmployeesFlag = false;
          await _storage.saveBoolFlag(_keyDirtyEmployeesFlag, false);
        }
      } else if (shouldPullConfigs) {
        final eRes = await _syncRead(
          () => _supabase.fetchManagedEmployeesWithStatus(),
        );
        if (eRes.success &&
            eRes.items.isNotEmpty &&
            eRes.items.join('|') != _employees.join('|')) {
          _employees = eRes.items;
          await _storage.saveEmployees(_employees);
          hasDataChanged = true;
        }
      }

      if (_dirtyPurchasePartiesFlag) {
        if (await _syncWrite(
          () => _supabase.savePurchaseParties(_purchaseParties),
        )) {
          _dirtyPurchasePartiesFlag = false;
          await _storage.saveBoolFlag(_keyDirtyPurchasePartiesFlag, false);
        }
      } else if (shouldPullConfigs) {
        final ppRes = await _syncRead(
          () => _supabase.fetchPurchasePartiesWithStatus(),
        );
        if (ppRes.success) {
          final nextList = List<PurchasePartyModel>.from(ppRes.items)
            ..sort(
              (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
            );
          if (jsonEncode(nextList.map((e) => e.toJson()).toList()) !=
              jsonEncode(_purchaseParties.map((e) => e.toJson()).toList())) {
            _purchaseParties = nextList;
            await _storage.savePurchaseParties(_purchaseParties);
            hasDataChanged = true;
          }
        }
      }

      if (_dirtyTallyLedgersFlag) {
        if (await _syncWrite(() => _supabase.saveTallyLedgers(_tallyLedgers))) {
          _dirtyTallyLedgersFlag = false;
          await _storage.saveBoolFlag(_keyDirtyTallyLedgersFlag, false);
        }
      } else if (shouldPullConfigs) {
        final tlRes = await _syncRead(
          () => _supabase.fetchTallyLedgersWithStatus(),
        );
        if (tlRes.success) {
          final nextList = List<TallyLedgerModel>.from(tlRes.items)
            ..sort(
              (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
            );
          if (jsonEncode(nextList.map((e) => e.toJson()).toList()) !=
              jsonEncode(_tallyLedgers.map((e) => e.toJson()).toList())) {
            _tallyLedgers = nextList;
            await _storage.saveTallyLedgers(_tallyLedgers);
            hasDataChanged = true;
          }
        }
      }

      if (_dirtyEnglishNameAliasesFlag) {
        await _syncEnglishNameAliases();
      } else if (shouldPullConfigs) {
        await WhatsAppCloudService.instance.loadConfig(syncCloud: true);
        await WhatsAppFreeService.instance.loadConfig(syncCloud: true);
        final aliasesRes = await _syncRead(
          () => _supabase.fetchStringListConfigWithStatus(
            _englishNameAliasesConfigId,
          ),
        );
        if (aliasesRes.success && aliasesRes.items.isNotEmpty) {
          try {
            final decoded = jsonDecode(aliasesRes.items.first);
            if (decoded is! Map) {
              throw const FormatException(
                'English name aliases must be a JSON map.',
              );
            }
            final aliases = <String, String>{
              for (final entry in decoded.entries)
                if (entry.key is String && entry.value is String)
                  MarathiSearchHelper.normalizeDisplayNameKey(
                    entry.key as String,
                  ): (entry.value as String)
                      .trim(),
            }..removeWhere((_, value) => value.isEmpty);
            if (!mapEquals(aliases, _englishNameAliases)) {
              _englishNameAliases = aliases;
              MarathiSearchHelper.setExplicitDisplayNames(aliases);
              await _storage.saveEnglishNameAliases(aliases);
              hasDataChanged = true;
            }
          } catch (e) {
            debugPrint('Invalid English name aliases config: $e');
          }
        }
      }

      if (_dirtyOutletTaxDetailsFlag) {
        await _syncOutletTaxDetails();
      } else if (shouldPullConfigs) {
        final taxRes = await _syncRead(
          () => _supabase.fetchOutletTaxDetailsWithStatus(),
        );
        if (taxRes.success && taxRes.items.isNotEmpty) {
          final nextTax = taxRes.items.first;
          if (jsonEncode(nextTax) != jsonEncode(_outletTaxDetails)) {
            _outletTaxDetails = nextTax;
            await _storage.saveOutletTaxDetails(_outletTaxDetails);
            _shops = _shops
                .map((s) => _hydrateShopTaxDetails(s, forceFromMap: true))
                .toList();
            await _storage.saveShops(_shops);
            hasDataChanged = true;
          }
        }
      }

      _syncCheckpoint();

      // 10. Ensure Realtime subscriptions are active
      _setupRealtimeListeners();

      _syncCheckpoint();

      if (scopes == null || wantScope(syncScopeConfigs)) {
        unawaited(runZoned(_runSyncMaintenance, zoneValues: {_syncZone: null}));
      }

      if (hasDataChanged) {
        _invalidateCaches();
      }

      _lastSyncCompletedAt = DateTime.now();
      if ((scopes == null || scopes.containsAll(operationalSyncScopes)) &&
          _supabase.isCloudOnline) {
        _lastOperationalPullAt = _lastSyncCompletedAt;
      }
      _isSyncing = false;
      await _storage.flushDesktopVaultNow();
      if (hasDataChanged || notify) {
        notifyListeners();
      }
      return true;
    } on _SyncYieldToLocalWrite {
      _resumeFullSync = true;
      _isSyncing = false;
      // The interrupted read cannot update local data. Dirty ids remain queued.
      notifyListeners();
      _scheduleSaveSync();
      return false;
    } catch (e) {
      debugPrint('syncAllWithCloud notice: $e');
      _isSyncing = false;
      if (notify) notifyListeners();
      return false;
    }
  }

  bool _maintenanceRunning = false;

  Future<void> _runSyncMaintenance() async {
    if (_maintenanceRunning || _disposed || _supabase.isTestMode) return;
    _maintenanceRunning = true;
    try {
      // 11. Synchronize Users (throttled every 15 min on full/config syncs), Attendance & Auto-Backup
      List<UserModel> latestUsers = const [];
      final nowUsers = DateTime.now();
      final shouldSyncUsers =
          (_lastUsersSyncAt == null ||
          nowUsers.difference(_lastUsersSyncAt!).inMinutes >= 15);
      if (shouldSyncUsers) {
        try {
          latestUsers = await AuthService().loadUsers();
          if (!_disposed && onUsersSynced != null) {
            await onUsersSynced!(latestUsers);
          }
          await AttendanceService.flushPending();
          await AttendanceService.loadEmployees();
          _lastUsersSyncAt = DateTime.now();
        } catch (e) {
          debugPrint('Auto background sync users/attendance notice: $e');
        }
      }

      if (_currentUser?.isSuperAdmin == true && !_restorePaused) {
        final lastBackup = await _backupService.getLastBackupTime();
        if (lastBackup == null || DateTime.now().difference(lastBackup) >= BackupService.autoBackupInterval) {
          await triggerManualBackup();
        }
      }
    } finally {
      _maintenanceRunning = false;
    }
  }

  Future<bool> syncAllToCloud() => syncAllWithCloud();

  Future<bool> connectCloud([dynamic config]) async {
    if (!_supabase.isInitialized) {
      await _supabase.init();
    }
    notifyListeners();
    return true;
  }

  Future<bool> connectFirebase([dynamic config]) => connectCloud(config);

  Future<void> disconnectCloud() async {
    notifyListeners();
  }

  Future<void> disconnectFirebase() => disconnectCloud();

  void setSelectedDate(DateTime date) {
    _selectedDate = date;
    notifyListeners();
  }

  void setFilterBusiness(String? business) {
    _filterBusiness = business;
    notifyListeners();
  }

  void setFilterRouteId(String? routeId) {
    _filterRouteId = routeId;
    notifyListeners();
  }

  void setSearchQuery(String query) {
    _searchQuery = query;
    notifyListeners();
  }

  /// Driver receipts are owned by the collector, not the current route or ERP
  /// dashboard filters. Explicitly dispatched stops may be outside usual routes.
  List<CollectionModel> getDriverCollections({DateTime? forDate, String query = ''}) {
    final driver = _currentUser;
    if (driver == null || !driver.isDriver) return [];
    final day = (forDate ?? DateTime.now()).toLocal();
    final search = query.trim().toLowerCase();
    return _collections.where((c) {
      final date = c.collectedAt.toLocal();
      if (date.year != day.year || date.month != day.month || date.day != day.day) return false;
      final own = c.collectorId.isNotEmpty
          ? c.collectorId == driver.id
          : _isExactCollector(c.salesmanName, driver);
      if (!own) return false;
      return search.isEmpty || MarathiSearchHelper.matches(c.shopName, search) ||
          c.billNumber.toLowerCase().contains(search) ||
          MarathiSearchHelper.matches(c.routeName, search);
    }).toList()..sort((a, b) => b.collectedAt.compareTo(a.collectedAt));
  }

  bool _isExactCollector(String recorded, UserModel user) {
    final value = UserModel.cleanPlainName(recorded).trim().toLowerCase();
    return value.isNotEmpty &&
        (value == user.plainName.trim().toLowerCase() ||
         value == user.phone.trim().toLowerCase());
  }

  // --- Filtered Collections for selected date and active filters ---
  List<CollectionModel> getFilteredCollections({
    DateTime? forDate,
    String? staffOverride,
  }) {
    final date = forDate ?? _selectedDate;

    // Return cached filtered collections if parameters match to avoid O(N) re-filtering in tight build loops
    if (_filteredCollectionsCache != null &&
        _cachedForDate == date &&
        _cachedStaffOverride == staffOverride &&
        _cachedFilterBusiness == _filterBusiness &&
        _cachedFilterRouteId == _filterRouteId &&
        _cachedSelectedStaffFilter == _selectedStaffFilter &&
        _cachedSearchQuery == _searchQuery) {
      return _filteredCollectionsCache!;
    }

    final filtered = _collections.forBusiness(_filterBusiness).where((c) {
      // Date filter (matches day, month, year)
      final sameDay =
          c.collectedAt.year == date.year &&
          c.collectedAt.month == date.month &&
          c.collectedAt.day == date.day;
      if (!sameDay) return false;

      // Staff filter & user isolation scoping
      if (staffOverride != null &&
          staffOverride.isNotEmpty &&
          staffOverride != 'All') {
        if (!_matchesStaff(c.salesmanName, staffOverride)) return false;
      } else if (_currentUser != null &&
          (_currentUser!.isSalesman ||
              _currentUser!.isCollection ||
              _currentUser!.isDriver)) {
        // Field staff (Salesman, Collection, Driver) only sees their own collections
        final isOwn =
            _matchesStaff(c.salesmanName, _currentUser!.name) ||
            _matchesStaff(c.salesmanName, _currentUser!.phone);
        if (!isOwn) return false;
      } else if (_selectedStaffFilter != null &&
          _selectedStaffFilter != 'All') {
        // Super Admin or Office selected a specific staff filter
        if (!_matchesStaff(c.salesmanName, _selectedStaffFilter!)) return false;
      }

      // Business filter
      if (_filterBusiness != null &&
          _filterBusiness!.isNotEmpty &&
          _filterBusiness != 'All') {
        if (c.businessName != _filterBusiness) return false;
      }

      // Route filter
      if (_filterRouteId != null &&
          _filterRouteId!.isNotEmpty &&
          _filterRouteId != 'All') {
        if (c.routeId != _filterRouteId) return false;
      }

      if (_requiresAssignedRouteScope && !_canViewRoute(c.routeId)) {
        return false;
      }

      // Search query
      if (_searchQuery.trim().isNotEmpty) {
        final query = _searchQuery.toLowerCase().trim();
        final matchShop = MarathiSearchHelper.matches(c.shopName, query);
        final matchBill = c.billNumber.toLowerCase().contains(query);
        final matchRoute = MarathiSearchHelper.matches(c.routeName, query);
        if (!matchShop && !matchBill && !matchRoute) return false;
      }

      return true;
    }).toList()..sort((a, b) => b.collectedAt.compareTo(a.collectedAt));

    _filteredCollectionsCache = filtered;
    _cachedForDate = date;
    _cachedStaffOverride = staffOverride;
    _cachedFilterBusiness = _filterBusiness;
    _cachedFilterRouteId = _filterRouteId;
    _cachedSelectedStaffFilter = _selectedStaffFilter;
    _cachedSearchQuery = _searchQuery;

    return filtered;
  }

  bool _matchesStaff(String recordedSalesman, String targetStaff) {
    final r = recordedSalesman.trim().toLowerCase();
    final t = targetStaff.trim().toLowerCase();
    if (r == t) return true;
    final cleanR = UserModel.cleanPlainName(
      recordedSalesman,
    ).trim().toLowerCase();
    final cleanT = UserModel.cleanPlainName(targetStaff).trim().toLowerCase();
    if (cleanR.isNotEmpty && cleanR == cleanT) return true;
    if (r.contains(t) || t.contains(r)) return true;
    if ((t.contains('user1') || t.contains('driver')) &&
        (r.contains('user1') || r.contains('driver'))) {
      return true;
    }
    return false;
  }

  /// Returns collection breakdown for a specific staff member on a specific date
  StaffCollectionSummary getStaffSummary(
    String staffName, {
    DateTime? forDate,
  }) {
    final date = forDate ?? _selectedDate;
    final staffCollections = _collections.where((c) {
      final sameDay =
          c.collectedAt.year == date.year &&
          c.collectedAt.month == date.month &&
          c.collectedAt.day == date.day;
      if (!sameDay) return false;
      if (_requiresAssignedRouteScope && !_canViewRoute(c.routeId)) {
        return false;
      }
      return _matchesStaff(c.salesmanName, staffName);
    }).toList();

    double cashTotal = 0;
    double upiTotal = 0;
    double chequeTotal = 0;
    double otherTotal = 0;
    for (final c in staffCollections) {
      switch (c.paymentMode) {
        case PaymentMode.cash:
          cashTotal += c.collectedAmount;
          break;
        case PaymentMode.upi:
          upiTotal += c.collectedAmount;
          break;
        case PaymentMode.cheque:
          chequeTotal += c.collectedAmount;
          break;
        case PaymentMode.netBanking:
          otherTotal += c.collectedAmount;
          break;
      }
    }

    final total = cashTotal + upiTotal + chequeTotal + otherTotal;
    return StaffCollectionSummary(
      staffName: staffName,
      totalAmount: total,
      cashAmount: cashTotal,
      upiAmount: upiTotal,
      chequeAmount: chequeTotal,
      collectionsCount: staffCollections.length,
      collections: staffCollections,
    );
  }

  // --- Bill Aggregation & Status Tracking (Pending vs Paid) ---
  /// Bill identity is shop + firm + bill number. Two firms trading with the
  /// same shop can issue the same bill number; they are different bills.
  static String _billKey(
    String shopId,
    String businessName,
    String billNumber,
    {BillingType billingType = BillingType.withGst}
  ) =>
      '${shopId}_${businessName.trim().toLowerCase()}_'
      '${billNumber.trim().toLowerCase()}_${billingType.name}';

  /// Finds the summary a pending bill belongs to: the exact firm-aware key
  /// first, then a single firm-agnostic match (rows saved before the firm was
  /// part of the key). Returns null when two firms share the number, so they
  /// are never merged into one bill.
  static String? _matchingSummaryKey(
    Map<String, BillSummary> summaryMap,
    String shopId,
    String businessName,
    String billNumber,
    {BillingType billingType = BillingType.withGst}
  ) {
    final exact = _billKey(shopId, businessName, billNumber, billingType: billingType);
    if (summaryMap.containsKey(exact)) return exact;

    final number = billNumber.trim().toLowerCase();
    final firm = businessName.trim().toLowerCase();
    String? onlyMatch;
    var matches = 0;
    for (final entry in summaryMap.entries) {
      final summary = entry.value;
      if (summary.shopId != shopId) continue;
      if (summary.billingType != billingType) continue;
      if (summary.billNumber.trim().toLowerCase() != number) continue;
      final summaryFirm = summary.businessName.trim().toLowerCase();
      if (firm.isNotEmpty && summaryFirm.isNotEmpty && summaryFirm != firm) {
        continue;
      }
      onlyMatch = entry.key;
      matches++;
    }
    return matches == 1 ? onlyMatch : null;
  }

  List<BillSummary> getAllBillSummaries({
    String? forShopId,
    String? forBusiness,
    BillingType? billingType,
  }) {
    if (_allBillSummariesCache == null) {
      final Map<String, List<CollectionModel>> grouped = {};
      final shopRouteMap = <String, String>{};
      for (final s in _shops) {
        shopRouteMap[s.id] = s.routeId;
      }
      final routeNameMap = <String, String>{};
      for (final r in _routes) {
        routeNameMap[r.id] = r.name;
      }

      for (final c in _billCollections) {
        final key = _billKey(c.shopId, c.businessName, c.billNumber, billingType: c.billingType);
        grouped.putIfAbsent(key, () => []).add(c);
      }

      final List<BillSummary> list = [];
      final Map<String, BillSummary> summaryMap = {};

      grouped.forEach((key, collList) {
        collList.sort((a, b) => b.collectedAt.compareTo(a.collectedAt));
        final first = collList.first;

        // Bill total is taken from max recorded billAmount for this invoice
        double maxBill = 0.0;
        double totalCollected = 0.0;
        double totalDiscount = 0.0;
        for (final c in collList) {
          if (c.billAmount > maxBill) maxBill = c.billAmount;
          totalCollected += c.billAppliedCashAmount;
          totalDiscount += c.discountAmount;
        }

        final effectiveRouteId = (first.routeId.isNotEmpty)
            ? first.routeId
            : (shopRouteMap[first.shopId] ?? '');

        final rName = first.routeName.isNotEmpty
            ? first.routeName
            : (routeNameMap[effectiveRouteId] ?? 'Unknown Route');

        final summary = BillSummary(
          billingType: first.billingType,
          billNumber: first.billNumber,
          shopId: first.shopId,
          shopName: first.shopName,
          routeId: effectiveRouteId,
          routeName: rName,
          businessName: first.businessName,
          billTotal: maxBill,
          totalCollected: totalCollected,
          discountAmount: totalDiscount,
          collections: collList,
          lastPaymentDate: first.collectedAt,
        );
        list.add(summary);
        summaryMap[key] = summary;
      });

      // Merge pending bills: the ERP invoice is the authority for what a bill
      // is worth, so a mistyped collection amount can never raise or lower it.
      // Also include standalone pending bills that have no collections yet
      // (excluding undelivered Sales Bills still waiting in Delivery Dispatch).
      for (final pb in _pendingBills) {
        if (pb.status.trim().toLowerCase() == 'cancelled') continue;
        if (isBillAwaitingDelivery(pb)) continue;
        final disp = getDispatchForBill(pb.id);
        final DateTime effectiveDeliveryDate =
            disp?.completedAt ?? pb.deliveryDate;
        final key = _billKey(pb.shopId, pb.businessName, pb.billNumber, billingType: pb.billingType);
        final matchedKey = _matchingSummaryKey(
          summaryMap,
          pb.shopId,
          pb.businessName,
          pb.billNumber,
          billingType: pb.billingType,
        );
        if (matchedKey != null) {
          final existing = summaryMap[matchedKey]!;
          final merged = BillSummary(
            billingType: pb.billingType,
            billNumber: existing.billNumber,
            shopId: existing.shopId,
            shopName: existing.shopName,
            routeId: existing.routeId,
            routeName: existing.routeName,
            businessName: existing.businessName.trim().isEmpty
                ? pb.businessName
                : existing.businessName,
            billTotal: pb.totalAmount > 0
                ? pb.netInvoiceReceivable
                : existing.billTotal,
            totalCollected: existing.totalCollected > pb.collectedAmount
                ? existing.totalCollected
                : pb.collectedAmount,
            discountAmount: pb.discountAdjustment > existing.discountAmount
                ? pb.discountAdjustment
                : existing.discountAmount,
            advanceAmount: pb.advanceAdjustment,
            collections: existing.collections,
            lastPaymentDate: existing.lastPaymentDate.isAfter(pb.invoiceDate)
                ? existing.lastPaymentDate
                : pb.invoiceDate,
            deliveryDate: effectiveDeliveryDate,
          );
          final existingIndex = list.indexOf(existing);
          if (existingIndex != -1) list[existingIndex] = merged;
          summaryMap.remove(matchedKey);
          summaryMap[key] = merged;
          continue;
        }
        final effectiveRouteId = (pb.routeId.isNotEmpty)
            ? pb.routeId
            : (shopRouteMap[pb.shopId] ?? '');

        final rName = pb.routeName.isNotEmpty
            ? pb.routeName
            : (routeNameMap[effectiveRouteId] ?? 'Unknown Route');

        final summary = BillSummary(
          billingType: pb.billingType,
          billNumber: pb.billNumber,
          shopId: pb.shopId,
          shopName: pb.shopName,
          routeId: effectiveRouteId,
          routeName: rName,
          businessName: pb.businessName,
          billTotal: pb.netInvoiceReceivable,
          totalCollected: pb.collectedAmount,
          discountAmount: pb.discountAdjustment,
          advanceAmount: pb.advanceAdjustment,
          collections: const [],
          lastPaymentDate: pb.invoiceDate,
          deliveryDate: effectiveDeliveryDate,
        );
        list.add(summary);
        summaryMap[key] = summary;
      }

      list.sort((a, b) => b.lastPaymentDate.compareTo(a.lastPaymentDate));
      _allBillSummariesCache = list;
      _billSummaryMapCache = summaryMap;
    }

    final visibleSummaries = _allBillSummariesCache!.where((b) {
      if (billingType != null && b.billingType != billingType) return false;
      if (_requiresAssignedRouteScope &&
          (!_canViewRoute(b.routeId ?? '') ||
              (b.collections.isNotEmpty &&
                  !b.collections.any((c) => _canViewRoute(c.routeId))))) {
        return false;
      }
      if (forShopId != null && b.shopId != forShopId) {
        return false;
      }
      if (forBusiness != null &&
          forBusiness != 'All' &&
          b.businessName != forBusiness) {
        return false;
      }
      return true;
    });

    return visibleSummaries
        .map(
          (summary) => _requiresAssignedRouteScope
              ? _summaryForAssignedRoutes(summary)
              : summary,
        )
        .toList();
  }

  BillSummary _summaryForAssignedRoutes(BillSummary summary) {
    if (summary.collections.isEmpty) return summary;
    final visibleCollections = summary.collections
        .where((collection) => _canViewRoute(collection.routeId))
        .toList();
    // The face value of an invoice does not change with who is allowed to see
    // it, and it must never be re-derived from a typed collection amount.
    final billTotal = summary.billTotal;
    final totalCollected = visibleCollections.fold<double>(
      0,
      (sum, collection) => sum + collection.billAppliedCashAmount,
    );
    final lastPaymentDate = visibleCollections
        .map((collection) => collection.collectedAt)
        .reduce((latest, date) => date.isAfter(latest) ? date : latest);

    return BillSummary(
      billingType: summary.billingType,
      billNumber: summary.billNumber,
      shopId: summary.shopId,
      shopName: summary.shopName,
      routeId: summary.routeId,
      routeName: summary.routeName,
      businessName: summary.businessName,
      billTotal: billTotal,
      totalCollected: totalCollected,
      discountAmount: summary.discountAmount,
      advanceAmount: summary.advanceAmount,
      collections: visibleCollections,
      lastPaymentDate: lastPaymentDate,
    );
  }

  List<BillSummary> getPendingBills({String? forShopId, String? forBusiness}) {
    return getAllBillSummaries(
      forShopId: forShopId,
      forBusiness: forBusiness,
    ).where((b) => b.isPending).toList();
  }

  List<BillSummary> getPaidBills({String? forShopId, String? forBusiness}) {
    return getAllBillSummaries(
      forShopId: forShopId,
      forBusiness: forBusiness,
    ).where((b) => b.isPaid).toList();
  }

  BillSummary? getBillSummary(
    String shopId,
    String billNumber, {
    String? businessName,
    BillingType? billingType,
  }) {
    if (_billSummaryMapCache == null) {
      getAllBillSummaries();
    }
    final cleanBill = billNumber.trim().toLowerCase();
    final firm = (businessName ?? '').trim().toLowerCase();
    final key = _billKey(
      shopId,
      businessName ?? '',
      billNumber,
      billingType: billingType ?? BillingType.withGst,
    );
    var cached = _billSummaryMapCache![key];
    if (cached == null && billingType == null) {
      final altKey = _billKey(
        shopId,
        businessName ?? '',
        billNumber,
        billingType: BillingType.withoutGst,
      );
      cached = _billSummaryMapCache![altKey];
    }
    if (cached == null && shopId.isNotEmpty) {
      final matchedKey = _matchingSummaryKey(
        _billSummaryMapCache!,
        shopId,
        businessName ?? '',
        billNumber,
        billingType: billingType ?? BillingType.withGst,
      );
      if (matchedKey != null) {
        cached = _billSummaryMapCache![matchedKey];
      } else if (billingType == null) {
        final altMatchedKey = _matchingSummaryKey(
          _billSummaryMapCache!,
          shopId,
          businessName ?? '',
          billNumber,
          billingType: BillingType.withoutGst,
        );
        if (altMatchedKey != null) cached = _billSummaryMapCache![altMatchedKey];
      }
    }
    if (cached == null && shopId.isNotEmpty && firm.isEmpty) {
      // Same number issued by two firms: prefer the bill that has money
      // recorded against it rather than returning nothing.
      for (final summary in _billSummaryMapCache!.values) {
        if (summary.shopId != shopId) continue;
        if (summary.billNumber.trim().toLowerCase() != cleanBill) continue;
        if (summary.collections.isNotEmpty) {
          cached = summary;
          break;
        }
        cached ??= summary;
      }
    }
    if (cached != null) {
      if (!_requiresAssignedRouteScope) return cached;
      for (final summary in getAllBillSummaries(forShopId: shopId)) {
        if (summary.billNumber.trim().toLowerCase() != cleanBill) continue;
        final summaryFirm = summary.businessName.trim().toLowerCase();
        if (firm.isNotEmpty && summaryFirm.isNotEmpty && summaryFirm != firm) {
          continue;
        }
        return summary;
      }
      return null;
    }

    if (shopId.isEmpty) {
      for (final summary in getAllBillSummaries()) {
        if (summary.billNumber.trim().toLowerCase() == cleanBill) {
          return summary;
        }
      }
    }
    return null;
  }

  // --- Calculation Helpers for Accurate Multi-Installment Accounting ---
  /// Calculates the sum of unique invoice bill amounts from a collection list,
  /// avoiding duplication when an invoice has multiple partial payments.
  double calculateTotalBilled(Iterable<CollectionModel> records) {
    final Map<String, double> uniqueBillTotals = {};
    for (final c in records.expand((r) => r.billEntries)) {
      final key = _billKey(c.shopId, c.businessName, c.billNumber, billingType: c.billingType);
      if (!uniqueBillTotals.containsKey(key) ||
          c.billAmount > uniqueBillTotals[key]!) {
        uniqueBillTotals[key] = c.billAmount;
      }
    }
    return uniqueBillTotals.values.fold(0.0, (sum, amt) => sum + amt);
  }

  /// Calculates the current remaining balance due across unique bills in a collection list.
  /// If an invoice is fully settled, its balance due is 0.
  double calculateTotalBalanceDue(Iterable<CollectionModel> records) {
    final Map<String, double> uniqueBillBalances = {};
    for (final c in records.expand((r) => r.billEntries)) {
      final key = _billKey(c.shopId, c.businessName, c.billNumber, billingType: c.billingType);
      if (!uniqueBillBalances.containsKey(key)) {
        final bSum = getBillSummary(
          c.shopId,
          c.billNumber,
          businessName: c.businessName,
          billingType: c.billingType,
        );
        uniqueBillBalances[key] = bSum != null
            ? bSum.balanceDue
            : (c.balanceRemaining ?? 0.0);
      }
    }
    return uniqueBillBalances.values.fold(0.0, (sum, bal) => sum + bal);
  }

  /// Returns the count of unique bills/invoices in a collection list.
  int countUniqueBills(Iterable<CollectionModel> records) {
    final Set<String> uniqueKeys = {};
    for (final c in records.expand((r) => r.billEntries)) {
      uniqueKeys.add(_billKey(c.shopId, c.businessName, c.billNumber, billingType: c.billingType));
    }
    return uniqueKeys.length;
  }

  // --- Breakdown Calculations for Selected Date & Filters ---
  double get totalCollection {
    return getFilteredCollections().fold(
      0.0,
      (sum, c) => sum + c.collectedAmount,
    );
  }

  double get totalBillAmount {
    return calculateTotalBilled(getFilteredCollections());
  }

  double get totalBalanceDue {
    return calculateTotalBalanceDue(getFilteredCollections());
  }

  double get totalCash {
    return getFilteredCollections()
        .where((c) => c.paymentMode == PaymentMode.cash)
        .fold(0.0, (sum, c) => sum + c.collectedAmount);
  }

  double get totalUpi {
    return getFilteredCollections()
        .where((c) => c.paymentMode == PaymentMode.upi)
        .fold(0.0, (sum, c) => sum + c.collectedAmount);
  }

  double get totalCheque {
    return getFilteredCollections()
        .where((c) => c.paymentMode == PaymentMode.cheque)
        .fold(0.0, (sum, c) => sum + c.collectedAmount);
  }

  double get totalNetBanking {
    return getFilteredCollections()
        .where((c) => c.paymentMode == PaymentMode.netBanking)
        .fold(0.0, (sum, c) => sum + c.collectedAmount);
  }

  int get totalBillsCount {
    return countUniqueBills(getFilteredCollections());
  }

  int get partialBillsCount {
    final filtered = getFilteredCollections();
    final uniquePartialBills = <String>{};
    for (final c in filtered.expand((r) => r.billEntries)) {
      final bill = getBillSummary(
        c.shopId,
        c.billNumber,
        businessName: c.businessName,
      );
      // A bill nobody has paid against yet is not "partial" — it is simply
      // unpaid (often still awaiting delivery). Count only part-paid bills.
      final isPending = bill != null
          ? (bill.collections.isNotEmpty && !bill.isPaid)
          : ((c.balanceRemaining ?? 0.0) > 0.50);
      if (isPending) {
        uniquePartialBills.add(
          _billKey(c.shopId, c.businessName, c.billNumber, billingType: c.billingType),
        );
      }
    }
    return uniquePartialBills.length;
  }

  int get uniqueShopsCount {
    final list = getFilteredCollections();
    final ids = list.map((c) => c.shopId).toSet();
    return ids.length;
  }

  // --- Per-Business Performance & Collection Metrics ---
  double getTotalCollectionForBusiness(String business, {DateTime? forDate}) {
    return getFilteredCollections(
      forDate: forDate,
    ).forBusiness(business).fold(0.0, (s, c) => s + c.collectedAmount);
  }

  int getBillsCountForBusiness(String business, {DateTime? forDate}) {
    final matching = getFilteredCollections(
      forDate: forDate,
    ).forBusiness(business);
    final uniqueBills = <String>{};
    for (final c in matching.expand((r) => r.billEntries)) {
      uniqueBills.add(_billKey(c.shopId, c.businessName, c.billNumber, billingType: c.billingType));
    }
    return uniqueBills.length;
  }

  double getPendingBalanceForBusiness(String business) {
    return _pendingBills
        .where(
          (b) =>
              b.status.trim().toLowerCase() != 'cancelled' &&
              !isBillAwaitingDelivery(b) &&
              (business == 'All' || b.businessName == business) &&
              !b.isPaid &&
              (!_requiresAssignedRouteScope || _canViewRoute(b.routeId)),
        )
        .fold(0.0, (s, b) => s + b.balanceDue);
  }

  double getCashForBusiness(
    String business, {
    DateTime? forDate,
    String? forSalesman,
    String? excludeHandoverId,
  }) {
    final staff = forSalesman?.trim() ?? '';
    if (staff.isEmpty) {
      return getFilteredCollections(forDate: forDate)
          .forBusiness(business)
          .where((c) => c.paymentMode == PaymentMode.cash)
          .fold(0.0, (s, c) => s + c.collectedAmount);
    }
    return getCashCounterSummary(
      forDate: forDate ?? _selectedDate,
      business: business,
      forStaffName: staff,
      excludeHandoverId: excludeHandoverId,
    ).netCashInHand;
  }

  List<CollectionModel> getStaffCollectionsForReport({
    required DateTime forDate,
    required String business,
    String? forStaffName,
    PaymentMode? mode,
  }) {
    final cleanStaff = forStaffName?.trim() ?? '';
    final isAllStaff = cleanStaff.isEmpty || cleanStaff.toLowerCase() == 'all';
    final isAllBusiness = business.trim().isEmpty || business.trim() == 'All';

    final list = <CollectionModel>[];
    for (final c in _collections.forBusiness(business)) {
      if (c.isBounced) continue;
      if (mode != null && c.paymentMode != mode) continue;
      if (c.collectedAt.year != forDate.year ||
          c.collectedAt.month != forDate.month ||
          c.collectedAt.day != forDate.day) {
        continue;
      }
      if (isAllStaff &&
          _requiresAssignedRouteScope &&
          !_canViewRoute(c.routeId)) {
        continue;
      }
      if (!isAllBusiness && c.businessName != business) continue;
      if (!isAllStaff && !_matchesStaff(c.salesmanName, cleanStaff)) {
        continue;
      }
      list.add(c);
    }
    list.sort((a, b) => b.collectedAt.compareTo(a.collectedAt));
    return list;
  }

  ({
    int count500,
    int count200,
    int count100,
    int count50,
    int count20,
    int count10,
    double coinsAmount,
    int receiptCountWithNotes,
    double totalFromNotes,
    double totalReturned,
  })
  getCollectedCashDenominationsSummary({
    required DateTime forDate,
    required String business,
    String? forStaffName,
  }) {
    final cashReceipts = getStaffCollectionsForReport(
      forDate: forDate,
      business: business,
      forStaffName: forStaffName,
      mode: PaymentMode.cash,
    );
    int c500 = 0, c200 = 0, c100 = 0, c50 = 0, c20 = 0, c10 = 0;
    double coins = 0.0;
    double receivedSum = 0.0;
    double returnedSum = 0.0;
    int withNotes = 0;
    void applyNotes(Map<int, int>? denoms, int sign) {
      if (denoms == null || denoms.isEmpty) return;
      for (final entry in denoms.entries) {
        final d = entry.key;
        final cnt = entry.value;
        if (cnt <= 0 || d <= 0) continue;
        final delta = cnt * sign;
        if (sign > 0) {
          receivedSum += d * cnt;
        } else {
          returnedSum += d * cnt;
        }
        switch (d) {
          case 500:
            c500 += delta;
          case 200:
            c200 += delta;
          case 100:
            c100 += delta;
          case 50:
            c50 += delta;
          case 20:
            c20 += delta;
          case 10:
            c10 += delta;
          default:
            coins += d * delta;
        }
      }
    }

    for (final c in cashReceipts) {
      final hasIn = c.cashDenominations?.isNotEmpty == true;
      final hasOut = c.cashReturnedDenominations?.isNotEmpty == true;
      if (!hasIn && !hasOut) continue;
      withNotes++;
      applyNotes(c.cashDenominations, 1);
      applyNotes(c.cashReturnedDenominations, -1);
    }
    return (
      count500: c500 < 0 ? 0 : c500,
      count200: c200 < 0 ? 0 : c200,
      count100: c100 < 0 ? 0 : c100,
      count50: c50 < 0 ? 0 : c50,
      count20: c20 < 0 ? 0 : c20,
      count10: c10 < 0 ? 0 : c10,
      coinsAmount: coins < 0 ? 0.0 : coins,
      receiptCountWithNotes: withNotes,
      totalFromNotes: receivedSum - returnedSum,
      totalReturned: returnedSum,
    );
  }

  /// Aggregates physical denomination notes + coins across all submitted staff
  /// handovers (plus unsubmitted receipt notes for staff who haven't submitted
  /// a handover or vehicle report with note counts yet) for a single date.
  ({
    int count500,
    int count200,
    int count100,
    int count50,
    int count20,
    int count10,
    double coinsAmount,
    int handoverCount,
    int receiptStaffCount,
    double totalFromNotes,
  })
  getCombinedStaffHandoverNotesSummary({
    required DateTime forDate,
    required String business,
  }) {
    final isAllBusiness = business.trim().isEmpty || business.trim() == 'All';
    final dateStr = DateFormat('yyyy-MM-dd').format(forDate);
    final handoversOnDate = _cashHandovers.where((h) {
      if (DateFormat('yyyy-MM-dd').format(h.date) != dateStr) return false;
      if (!isAllBusiness && h.businessName != business) return false;
      return true;
    }).toList();

    final hasNamedHandover = handoversOnDate.any(
      (h) =>
          UserModel.cleanPlainName(h.salesmanName).trim().toLowerCase() !=
          'all staff',
    );
    final includedHandovers = handoversOnDate.where((h) {
      final clean = UserModel.cleanPlainName(h.salesmanName).trim().toLowerCase();
      if (hasNamedHandover && clean == 'all staff') return false;
      return true;
    }).toList();

    int c500 = 0, c200 = 0, c100 = 0, c50 = 0, c20 = 0, c10 = 0;
    double coins = 0.0;
    int handoverCount = 0;
    final staffWithHandoverNotes = <String>{};

    for (final h in includedHandovers) {
      final hasNotes =
          h.count500 > 0 ||
          h.count200 > 0 ||
          h.count100 > 0 ||
          h.count50 > 0 ||
          h.count20 > 0 ||
          h.count10 > 0 ||
          h.coinsAmount > 0;
      if (!hasNotes) continue;
      handoverCount++;
      c500 += h.count500;
      c200 += h.count200;
      c100 += h.count100;
      c50 += h.count50;
      c20 += h.count20;
      c10 += h.count10;
      coins += h.coinsAmount;
      final normStaff = UserModel.cleanPlainName(
        h.salesmanName,
      ).trim().toLowerCase();
      if (normStaff.isNotEmpty) staffWithHandoverNotes.add(normStaff);
    }

    int receiptStaffCount = 0;
    final seenReceiptStaff = <String>{};
    for (final c in getStaffCollectionsForReport(
      forDate: forDate,
      business: business,
      mode: PaymentMode.cash,
    )) {
      final normStaff = UserModel.cleanPlainName(
        c.salesmanName,
      ).trim().toLowerCase();
      if (normStaff.isEmpty || staffWithHandoverNotes.contains(normStaff)) {
        continue;
      }
      if (!seenReceiptStaff.add(normStaff)) continue;
      final rSummary = getCollectedCashDenominationsSummary(
        forDate: forDate,
        business: business,
        forStaffName: c.salesmanName,
      );
      if (rSummary.receiptCountWithNotes == 0) continue;
      receiptStaffCount++;
      c500 += rSummary.count500;
      c200 += rSummary.count200;
      c100 += rSummary.count100;
      c50 += rSummary.count50;
      c20 += rSummary.count20;
      c10 += rSummary.count10;
      coins += rSummary.coinsAmount;
    }

    final totalFromNotes =
        c500 * 500.0 +
        c200 * 200.0 +
        c100 * 100.0 +
        c50 * 50.0 +
        c20 * 20.0 +
        c10 * 10.0 +
        coins;
    return (
      count500: c500,
      count200: c200,
      count100: c100,
      count50: c50,
      count20: c20,
      count10: c10,
      coinsAmount: coins,
      handoverCount: handoverCount,
      receiptStaffCount: receiptStaffCount,
      totalFromNotes: totalFromNotes,
    );
  }

  ({
    double totalCollected,
    double cashCollected,
    double upiCollected,
    double chequeCollected,
    double neftCollected,
    int totalReceipts,
    int cashReceipts,
  })
  getStaffCollectionModeBreakdown({
    required DateTime forDate,
    required String business,
    String? forStaffName,
  }) {
    final cleanStaff = forStaffName?.trim() ?? '';
    final isAllStaff = cleanStaff.isEmpty || cleanStaff.toLowerCase() == 'all';
    final isAllBusiness = business.trim().isEmpty || business.trim() == 'All';

    double cash = 0.0;
    double upi = 0.0;
    double cheque = 0.0;
    double neft = 0.0;
    int totalReceipts = 0;
    int cashReceipts = 0;

    for (final c in _collections.forBusiness(business)) {
      if (c.isBounced) continue;
      if (c.collectedAt.year != forDate.year ||
          c.collectedAt.month != forDate.month ||
          c.collectedAt.day != forDate.day) {
        continue;
      }
      if (isAllStaff &&
          _requiresAssignedRouteScope &&
          !_canViewRoute(c.routeId)) {
        continue;
      }
      if (!isAllBusiness && c.businessName != business) continue;
      if (!isAllStaff && !_matchesStaff(c.salesmanName, cleanStaff)) {
        continue;
      }
      totalReceipts++;
      switch (c.paymentMode) {
        case PaymentMode.cash:
          cash += c.collectedAmount;
          cashReceipts++;
        case PaymentMode.upi:
          upi += c.collectedAmount;
        case PaymentMode.cheque:
          cheque += c.collectedAmount;
        case PaymentMode.netBanking:
          neft += c.collectedAmount;
      }
    }

    return (
      totalCollected: cash + upi + cheque + neft,
      cashCollected: cash,
      upiCollected: upi,
      chequeCollected: cheque,
      neftCollected: neft,
      totalReceipts: totalReceipts,
      cashReceipts: cashReceipts,
    );
  }

  ({
    double collectedCash,
    double handedOverCash,
    double netCashInHand,
    int receiptCount,
  })
  getCashCounterSummary({
    required DateTime forDate,
    required String business,
    String? forStaffName,
    String? excludeHandoverId,
  }) {
    final cleanStaff = forStaffName?.trim() ?? '';
    final isAllStaff = cleanStaff.isEmpty || cleanStaff.toLowerCase() == 'all';
    final isAllBusiness = business.trim().isEmpty || business.trim() == 'All';

    double collectedCash = 0.0;
    int receiptCount = 0;
    for (final c in _collections.forBusiness(business)) {
      if (c.isBounced) continue;
      if (c.paymentMode != PaymentMode.cash) continue;
      if (c.collectedAt.year != forDate.year ||
          c.collectedAt.month != forDate.month ||
          c.collectedAt.day != forDate.day) {
        continue;
      }
      // When a specific staff member is selected (e.g. Driver viewing own cash
      // or Super Admin inspecting a driver), count all receipts recorded by
      // that staff even on dispatched routes outside static route assignment.
      if (isAllStaff &&
          _requiresAssignedRouteScope &&
          !_canViewRoute(c.routeId)) {
        continue;
      }
      if (!isAllBusiness && c.businessName != business) continue;
      if (!isAllStaff && !_matchesStaff(c.salesmanName, cleanStaff)) {
        continue;
      }
      collectedCash += c.collectedAmount;
      receiptCount++;
    }

    double handedOverCash = 0.0;
    final hasNamedOnDate = _cashHandovers.any(
      (h) =>
          h.date.year == forDate.year &&
          h.date.month == forDate.month &&
          h.date.day == forDate.day &&
          (isAllBusiness || h.businessName == business) &&
          UserModel.cleanPlainName(h.salesmanName).trim().toLowerCase() !=
              'all staff',
    );
    for (final h in _cashHandovers) {
      if (excludeHandoverId != null && h.id == excludeHandoverId) continue;
      if (h.date.year != forDate.year ||
          h.date.month != forDate.month ||
          h.date.day != forDate.day) {
        continue;
      }
      if (!isAllBusiness && h.businessName != business) {
        continue;
      }
      if (!isAllStaff) {
        if (!_matchesStaff(h.salesmanName, cleanStaff)) continue;
      } else if (hasNamedOnDate &&
          UserModel.cleanPlainName(h.salesmanName).trim().toLowerCase() ==
              'all staff') {
        continue;
      }
      handedOverCash += h.totalCounted;
    }

    final netCashInHand = (collectedCash - handedOverCash).clamp(
      0.0,
      double.infinity,
    );
    return (
      collectedCash: collectedCash,
      handedOverCash: handedOverCash,
      netCashInHand: netCashInHand.toDouble(),
      receiptCount: receiptCount,
    );
  }

  List<
    ({
      String staffName,
      String roleLabel,
      double cashCollected,
      double cashHandedOver,
      double cashPending,
      int receiptCount,
    })
  >
  getCashCounterStaffBreakdown({
    required DateTime forDate,
    required String business,
    required List<UserModel> staffUsers,
  }) {
    final candidates = <({String name, String roleLabel, int roleRank})>[];

    void addCandidate(String rawName, String roleLabel, int roleRank) {
      final clean = UserModel.cleanPlainName(rawName).trim();
      if (clean.isEmpty) return;
      if (clean.toLowerCase() == 'all staff') return;
      final already = candidates.any(
        (existing) => _matchesStaff(existing.name, clean),
      );
      if (!already) {
        candidates.add((name: clean, roleLabel: roleLabel, roleRank: roleRank));
      }
    }

    // Show Collection & Driver logins first, followed by Sales & Collection.
    for (final u in staffUsers) {
      if (!u.isActive) continue;
      if (u.isCollection) {
        addCandidate(u.plainName, 'Collection', 0);
      } else if (u.isDriver) {
        addCandidate(u.plainName, 'Driver', 1);
      } else if (u.isSalesman) {
        addCandidate(u.plainName, 'Sales & Coll', 2);
      }
    }

    // Include any collector found in selected-day receipts (any mode) or reports.
    final isAllBusiness = business.trim().isEmpty || business.trim() == 'All';
    for (final c in _collections.forBusiness(business)) {
      if (c.collectedAt.year != forDate.year ||
          c.collectedAt.month != forDate.month ||
          c.collectedAt.day != forDate.day) {
        continue;
      }
      if (!isAllBusiness && c.businessName != business) continue;
      addCandidate(c.salesmanName, 'Staff', 3);
    }
    for (final h in _cashHandovers) {
      if (h.date.year != forDate.year ||
          h.date.month != forDate.month ||
          h.date.day != forDate.day) {
        continue;
      }
      if (!isAllBusiness &&
          h.businessName != business &&
          h.businessName != 'All') {
        continue;
      }
      addCandidate(h.salesmanName, 'Report', 3);
    }

    final result = [
      for (final cand in candidates)
        (() {
          final s = getCashCounterSummary(
            forDate: forDate,
            business: business,
            forStaffName: cand.name,
          );
          final modeBreakdown = getStaffCollectionModeBreakdown(
            forDate: forDate,
            business: business,
            forStaffName: cand.name,
          );
          final submitted = getLatestReportForStaff(
            forDate,
            staffName: cand.name,
            business: business,
          );
          return (
            staffName: cand.name,
            roleLabel: cand.roleLabel,
            cashCollected: s.collectedCash,
            cashHandedOver: s.handedOverCash,
            cashPending: s.netCashInHand,
            receiptCount: modeBreakdown.totalReceipts,
            totalCollected: modeBreakdown.totalCollected,
            hasSubmitted: submitted != null,
            roleRank: cand.roleRank,
          );
        })(),
    ];

    result.sort((a, b) {
      final subA = a.hasSubmitted ? 0 : 1;
      final subB = b.hasSubmitted ? 0 : 1;
      if (subA != subB) return subA.compareTo(subB);
      final hasActivityA = a.totalCollected > 0.01 ? 0 : 1;
      final hasActivityB = b.totalCollected > 0.01 ? 0 : 1;
      if (hasActivityA != hasActivityB)
        return hasActivityA.compareTo(hasActivityB);
      if (a.roleRank != b.roleRank) return a.roleRank.compareTo(b.roleRank);
      return a.staffName.toLowerCase().compareTo(b.staffName.toLowerCase());
    });

    return [
      for (final r in result)
        (
          staffName: r.staffName,
          roleLabel: r.roleLabel,
          cashCollected: r.cashCollected,
          cashHandedOver: r.cashHandedOver,
          cashPending: r.cashPending,
          receiptCount: r.receiptCount,
        ),
    ];
  }

  double getDigitalForBusiness(String business, {DateTime? forDate}) {
    return getFilteredCollections(forDate: forDate)
        .forBusiness(business)
        .where((c) => c.paymentMode != PaymentMode.cash)
        .fold(0.0, (s, c) => s + c.collectedAmount);
  }

  Future<void> _markDirty(
    Set<String> set,
    String key,
    Iterable<String> ids,
  ) async {
    set.addAll(ids);
    await _storage.saveIdSet(key, set);
  }

  Future<void> _clearDirty(
    Set<String> set,
    String key,
    Iterable<String> ids,
  ) async {
    set.removeAll(ids);
    await _storage.saveIdSet(key, set);
  }

  // --- Route Operations ---
  Future<RouteModel> addRoute({
    required String name,
    String? description,
    int? priority,
  }) async {
    final newPriority =
        priority ??
        (_routes.isEmpty
            ? 1
            : (_routes.map((r) => r.priority).reduce((a, b) => a > b ? a : b) +
                  1));
    final newRoute = RouteModel(
      id: _uuid.v4(),
      name: name.trim(),
      description: description?.trim(),
      priority: newPriority,
      createdAt: DateTime.now(),
    );
    _routes.add(newRoute);
    _routes.sort((a, b) => a.priority.compareTo(b.priority));
    _locallyDeletedRouteIds.remove(newRoute.id);
    await _storage.saveRoutes(_routes);
    await _storage.saveDeletedRouteIds(_locallyDeletedRouteIds);
    await _markDirty(_dirtyRouteIds, _keyDirtyRoutes, [newRoute.id]);
    notifyListeners();

    if (await _supabase.saveRoute(newRoute)) {
      await _clearDirty(_dirtyRouteIds, _keyDirtyRoutes, [newRoute.id]);
    }
    return newRoute;
  }

  Future<RouteModel> updateRoute(RouteModel updatedRoute) async {
    final idx = _routes.indexWhere((r) => r.id == updatedRoute.id);
    if (idx != -1) {
      _routes[idx] = updatedRoute;
      final affectedShopIds = <String>[];
      for (int i = 0; i < _shops.length; i++) {
        if (_shops[i].routeId == updatedRoute.id) {
          _shops[i] = _shops[i].copyWith(routeName: updatedRoute.name);
          affectedShopIds.add(_shops[i].id);
        }
      }
      final affectedColIds = <String>[];
      for (int i = 0; i < _collections.length; i++) {
        if (_collections[i].routeId == updatedRoute.id &&
            _collections[i].routeName != updatedRoute.name) {
          _collections[i] = _collections[i].copyWith(
            routeName: updatedRoute.name,
          );
          affectedColIds.add(_collections[i].id);
        }
      }
      final affectedBillIds = <String>[];
      for (int i = 0; i < _pendingBills.length; i++) {
        if (_pendingBills[i].routeId == updatedRoute.id &&
            _pendingBills[i].routeName != updatedRoute.name) {
          _pendingBills[i] = _pendingBills[i].copyWith(
            routeName: updatedRoute.name,
          );
          affectedBillIds.add(_pendingBills[i].id);
        }
      }

      _routes.sort((a, b) => a.priority.compareTo(b.priority));
      await _storage.saveRoutes(_routes);
      await _markDirty(_dirtyRouteIds, _keyDirtyRoutes, [updatedRoute.id]);
      if (affectedShopIds.isNotEmpty) {
        await _storage.saveShops(_shops);
        await _markDirty(_dirtyShopIds, _keyDirtyShops, affectedShopIds);
      }
      if (affectedColIds.isNotEmpty) {
        await _storage.saveCollections(_collections);
        await _markDirty(
          _dirtyCollectionIds,
          _keyDirtyCollections,
          affectedColIds,
        );
      }
      if (affectedBillIds.isNotEmpty) {
        await _storage.savePendingBills(_pendingBills);
        await _markDirty(_dirtyBillIds, _keyDirtyBills, affectedBillIds);
      }
      notifyListeners();

      if (await _supabase.saveRoute(updatedRoute)) {
        await _clearDirty(_dirtyRouteIds, _keyDirtyRoutes, [updatedRoute.id]);
      }
      if (affectedShopIds.isNotEmpty) {
        final affectedShops = _shops
            .where((s) => affectedShopIds.contains(s.id))
            .toList();
        if (await _supabase.saveShopsBulk(affectedShops)) {
          await _clearDirty(_dirtyShopIds, _keyDirtyShops, affectedShopIds);
        }
      }
      if (affectedColIds.isNotEmpty) {
        final affectedCols = _collections
            .where((c) => affectedColIds.contains(c.id))
            .toList();
        if (await _supabase.saveCollectionsBulk(affectedCols)) {
          await _clearDirty(
            _dirtyCollectionIds,
            _keyDirtyCollections,
            affectedColIds,
          );
        }
      }
      if (affectedBillIds.isNotEmpty) {
        final affectedBills = _pendingBills
            .where((b) => affectedBillIds.contains(b.id))
            .toList();
        if (await _supabase.savePendingBillsBulk(affectedBills)) {
          await _clearDirty(_dirtyBillIds, _keyDirtyBills, affectedBillIds);
        }
      }
    }
    return updatedRoute;
  }

  Future<void> _persistAndSyncRouteOrder() async {
    final ids = _routes.map((r) => r.id).toList();
    await _storage.saveRoutes(_routes);
    await _markDirty(_dirtyRouteIds, _keyDirtyRoutes, ids);
    notifyListeners();

    if (await _supabase.saveRoutesBulk(_routes)) {
      await _clearDirty(_dirtyRouteIds, _keyDirtyRoutes, ids);
    }
  }

  Future<void> updateRoutePriority(String routeId, int newPriority) async {
    final idx = _routes.indexWhere((r) => r.id == routeId);
    if (idx != -1) {
      _routes[idx] = _routes[idx].copyWith(priority: newPriority);
      _routes.sort((a, b) => a.priority.compareTo(b.priority));
      for (int i = 0; i < _routes.length; i++) {
        _routes[i] = _routes[i].copyWith(priority: i + 1);
      }
      await _persistAndSyncRouteOrder();
    }
  }

  Future<void> setRouteOrder(List<String> orderedRouteIds) async {
    for (int i = 0; i < orderedRouteIds.length; i++) {
      final id = orderedRouteIds[i];
      final idx = _routes.indexWhere((r) => r.id == id);
      if (idx != -1) {
        _routes[idx] = _routes[idx].copyWith(priority: i + 1);
      }
    }
    _routes.sort((a, b) => a.priority.compareTo(b.priority));
    await _persistAndSyncRouteOrder();
  }

  Future<void> moveRouteUp(String routeId) async {
    final currentRoutes = routes;
    final idx = currentRoutes.indexWhere((r) => r.id == routeId);
    if (idx > 0) {
      final temp = currentRoutes[idx];
      currentRoutes[idx] = currentRoutes[idx - 1];
      currentRoutes[idx - 1] = temp;
      await setRouteOrder(currentRoutes.map((r) => r.id).toList());
    }
  }

  Future<void> moveRouteDown(String routeId) async {
    final currentRoutes = routes;
    final idx = currentRoutes.indexWhere((r) => r.id == routeId);
    if (idx != -1 && idx < currentRoutes.length - 1) {
      final temp = currentRoutes[idx];
      currentRoutes[idx] = currentRoutes[idx + 1];
      currentRoutes[idx + 1] = temp;
      await setRouteOrder(currentRoutes.map((r) => r.id).toList());
    }
  }

  Future<void> reorderRoutes(int oldIndex, int newIndex) async {
    if (oldIndex < newIndex) {
      newIndex -= 1;
    }
    final item = _routes.removeAt(oldIndex);
    _routes.insert(newIndex, item);
    for (int i = 0; i < _routes.length; i++) {
      _routes[i] = _routes[i].copyWith(priority: i + 1);
    }
    await _persistAndSyncRouteOrder();
  }

  Future<void> deleteRoute(String routeId) async {
    _routes.removeWhere((r) => r.id == routeId);
    _dirtyRouteIds.remove(routeId);
    _dirtyRouteOrderIds.remove(routeId);
    _routeOutletOrders.remove(routeId);
    _locallyDeletedRouteIds.add(routeId);
    await _storage.saveIdSet(_keyDirtyRoutes, _dirtyRouteIds);
    await _storage.saveIdSet(_keyDirtyRouteOrders, _dirtyRouteOrderIds);
    await _storage.saveRouteOutletOrders(_routeOutletOrders);
    await _storage.saveDeletedRouteIds(_locallyDeletedRouteIds);
    await _storage.saveRoutes(_routes);
    notifyListeners();

    if (await _supabase.deleteRoute(routeId)) {
      _locallyDeletedRouteIds.remove(routeId);
      await _storage.saveDeletedRouteIds(_locallyDeletedRouteIds);
    }
  }

  // --- Shop Operations ---
  Future<ShopModel> addShop({
    required String name,
    required String routeId,
    required String routeName,
    required String mobileNumber,
    required String address,
    String? ownerName,
    String? locationUrl,
    double? latitude,
    double? longitude,
    bool isGstRegistered = false,
    String gstin = '',
    String panNo = '',
    String? storePhoto,
  }) async {
    final cleanGstin = isGstRegistered ? gstin.trim().toUpperCase() : '';
    var cleanPan = isGstRegistered ? panNo.trim().toUpperCase() : '';
    if (isGstRegistered && cleanPan.isEmpty && cleanGstin.length >= 12) {
      cleanPan = cleanGstin.substring(2, 12);
    }
    var newShop = ShopModel(
      id: _uuid.v4(),
      name: name.trim(),
      routeId: routeId,
      routeName: routeName,
      mobileNumber: mobileNumber.trim(),
      address: address.trim(),
      ownerName: ownerName?.trim(),
      locationUrl: locationUrl?.trim(),
      latitude: latitude,
      longitude: longitude,
      isGstRegistered: isGstRegistered,
      gstin: cleanGstin,
      panNo: cleanPan,
      storePhoto: _compactStorePhotoForLocal(storePhoto),
      createdAt: DateTime.now(),
    );
    _shops.insert(0, newShop);
    _locallyDeletedShopIds.remove(newShop.id);
    await _recordShopTaxDetails(newShop);
    await _storage.saveShops(_shops);
    await _storage.saveDeletedShopIds(_locallyDeletedShopIds);
    await _markDirty(_dirtyShopIds, _keyDirtyShops, [newShop.id]);
    notifyListeners();

    newShop = await _offloadShopPhotoIfNeeded(newShop);
    if (await _supabase.saveShop(newShop) && !_hasPendingShopPhoto(newShop)) {
      await _clearDirty(_dirtyShopIds, _keyDirtyShops, [newShop.id]);
    }
    await _syncOutletTaxDetails();
    return newShop;
  }

  Future<int> addShopsBulk(List<ShopModel> newShops) async {
    if (newShops.isEmpty) return 0;
    final toAdd = <ShopModel>[];
    for (final s in newShops) {
      final exists = _shops.any(
        (existing) =>
            existing.name.trim().toLowerCase() == s.name.trim().toLowerCase() &&
            existing.routeId == s.routeId,
      );
      if (!exists) {
        toAdd.add(s);
      }
    }
    if (toAdd.isEmpty) return 0;

    final addedIds = toAdd.map((s) => s.id).toSet();
    _shops.addAll(toAdd);
    _locallyDeletedShopIds.removeAll(addedIds);
    await _storage.saveDeletedShopIds(_locallyDeletedShopIds);
    await _storage.saveShops(_shops);
    await _markDirty(_dirtyShopIds, _keyDirtyShops, addedIds);
    notifyListeners();

    if (await _supabase.saveShopsBulk(toAdd)) {
      await _clearDirty(_dirtyShopIds, _keyDirtyShops, addedIds);
    }
    return toAdd.length;
  }

  Future<ShopModel?> updateShopDetails(
    String shopId, {
    required String name,
    required String routeId,
    required String routeName,
    String mobileNumber = '',
    String address = '',
    String? ownerName,
    bool? isGstRegistered,
    String? gstin,
    String? panNo,
  }) async {
    final idx = _shops.indexWhere((s) => s.id == shopId);
    if (idx == -1) return null;
    final current = _shops[idx];
    final nextReg = isGstRegistered ?? current.isGstRegistered;
    final nextGstin = nextReg
        ? (gstin ?? current.gstin).trim().toUpperCase()
        : '';
    var nextPan = nextReg
        ? (panNo ?? current.panNo).trim().toUpperCase()
        : '';
    if (nextReg && nextPan.isEmpty && nextGstin.length >= 12) {
      nextPan = nextGstin.substring(2, 12);
    }
    final updated = current.copyWith(
      name: name.trim(),
      routeId: routeId,
      routeName: routeName,
      mobileNumber: mobileNumber.trim(),
      address: address.trim(),
      ownerName: ownerName?.trim(),
      isGstRegistered: nextReg,
      gstin: nextGstin,
      panNo: nextPan,
    );
    _shops[idx] = updated;
    await _recordShopTaxDetails(updated);
    await _storage.saveShops(_shops);
    await _markDirty(_dirtyShopIds, _keyDirtyShops, [shopId]);
    notifyListeners();
    if (await _supabase.saveShop(updated)) {
      await _clearDirty(_dirtyShopIds, _keyDirtyShops, [shopId]);
    }
    await _syncOutletTaxDetails();
    await _syncLinkedLedgersForShop(updated);
    return updated;
  }

  Future<ShopModel?> updateShopLocation(
    String shopId, {
    String? locationUrl,
    double? latitude,
    double? longitude,
  }) async {
    final idx = _shops.indexWhere((s) => s.id == shopId);
    if (idx != -1) {
      final updated = _shops[idx].copyWith(
        locationUrl: locationUrl?.trim(),
        latitude: latitude,
        longitude: longitude,
      );
      _shops[idx] = updated;
      await _storage.saveShops(_shops);
      await _markDirty(_dirtyShopIds, _keyDirtyShops, [shopId]);
      notifyListeners();

      if (await _supabase.saveShop(updated)) {
        await _clearDirty(_dirtyShopIds, _keyDirtyShops, [shopId]);
      }
      return updated;
    }
    return null;
  }

  Future<ShopModel?> deleteShopLocation(String shopId) async {
    final idx = _shops.indexWhere((s) => s.id == shopId);
    if (idx != -1) {
      final updated = _shops[idx].copyWith(clearLocation: true);
      _shops[idx] = updated;
      await _storage.saveShops(_shops);
      await _markDirty(_dirtyShopIds, _keyDirtyShops, [shopId]);
      notifyListeners();

      if (await _supabase.saveShop(updated)) {
        await _clearDirty(_dirtyShopIds, _keyDirtyShops, [shopId]);
      }
      return updated;
    }
    return null;
  }

  Future<ShopModel> updateShop(ShopModel updatedShop) async {
    final idx = _shops.indexWhere((s) => s.id == updatedShop.id);
    if (idx != -1) {
      final previousPhoto = _shops[idx].storePhoto;
      final cleanGstin = updatedShop.isGstRegistered
          ? updatedShop.gstin.trim().toUpperCase()
          : '';
      var cleanPan = updatedShop.isGstRegistered
          ? updatedShop.panNo.trim().toUpperCase()
          : '';
      if (updatedShop.isGstRegistered &&
          cleanPan.isEmpty &&
          cleanGstin.length >= 12) {
        cleanPan = cleanGstin.substring(2, 12);
      }
      final compactedPhoto = _compactStorePhotoForLocal(updatedShop.storePhoto);
      var normalizedShop = updatedShop.copyWith(
        gstin: cleanGstin,
        panNo: cleanPan,
        storePhoto: compactedPhoto,
        clearStorePhoto: compactedPhoto == null,
      );
      _shops[idx] = normalizedShop;
      final affectedColIds = <String>[];
      for (int i = 0; i < _collections.length; i++) {
        if (_collections[i].shopId == normalizedShop.id) {
          _collections[i] = _collections[i].copyWith(
            shopName: normalizedShop.name,
            routeId: normalizedShop.routeId,
            routeName: normalizedShop.routeName,
          );
          affectedColIds.add(_collections[i].id);
        }
      }
      final affectedBillIds = <String>[];
      for (int i = 0; i < _pendingBills.length; i++) {
        if (_pendingBills[i].shopId == normalizedShop.id) {
          _pendingBills[i] = _pendingBills[i].copyWith(
            shopName: normalizedShop.name,
            routeId: normalizedShop.routeId,
            routeName: normalizedShop.routeName,
          );
          affectedBillIds.add(_pendingBills[i].id);
        }
      }
      await _recordShopTaxDetails(normalizedShop);
      await _storage.saveShops(_shops);
      await _markDirty(_dirtyShopIds, _keyDirtyShops, [normalizedShop.id]);
      if (affectedColIds.isNotEmpty) {
        await _storage.saveCollections(_collections);
        await _markDirty(
          _dirtyCollectionIds,
          _keyDirtyCollections,
          affectedColIds,
        );
      }
      if (affectedBillIds.isNotEmpty) {
        await _storage.savePendingBills(_pendingBills);
        await _markDirty(_dirtyBillIds, _keyDirtyBills, affectedBillIds);
      }
      notifyListeners();

      normalizedShop = await _offloadShopPhotoIfNeeded(normalizedShop);
      if (previousPhoto != null &&
          previousPhoto.trim().isNotEmpty &&
          previousPhoto != normalizedShop.storePhoto) {
        unawaited(_supabase.deleteCloudPhotosByUrls([previousPhoto]));
      }
      if (await _supabase.saveShop(normalizedShop) &&
          !_hasPendingShopPhoto(normalizedShop)) {
        await _clearDirty(_dirtyShopIds, _keyDirtyShops, [normalizedShop.id]);
      }
      await _syncOutletTaxDetails();
      await _syncLinkedLedgersForShop(normalizedShop);
      if (affectedColIds.isNotEmpty) {
        final cols = _collections
            .where((c) => affectedColIds.contains(c.id))
            .toList();
        if (await _supabase.saveCollectionsBulk(cols)) {
          await _clearDirty(
            _dirtyCollectionIds,
            _keyDirtyCollections,
            affectedColIds,
          );
        }
      }
      if (affectedBillIds.isNotEmpty) {
        final bills = _pendingBills
            .where((b) => affectedBillIds.contains(b.id))
            .toList();
        if (await _supabase.savePendingBillsBulk(bills)) {
          await _clearDirty(_dirtyBillIds, _keyDirtyBills, affectedBillIds);
        }
      }
      return normalizedShop;
    }
    return updatedShop;
  }

  Future<void> deleteShop(String shopId) async {
    final deletedShopPhoto = _shops
        .where((s) => s.id == shopId)
        .firstOrNull
        ?.storePhoto;
    _shops.removeWhere((s) => s.id == shopId);
    _dirtyShopIds.remove(shopId);
    _locallyDeletedShopIds.add(shopId);
    final removedTax = _outletTaxDetails.remove(shopId) != null;
    if (removedTax) {
      await _storage.saveOutletTaxDetails(_outletTaxDetails);
      _dirtyOutletTaxDetailsFlag = true;
      await _storage.saveBoolFlag(_keyDirtyOutletTaxDetailsFlag, true);
    }
    final removedLedgers = _tallyLedgers.any((l) => l.linkedShopId == shopId);
    if (removedLedgers) {
      _tallyLedgers.removeWhere((l) => l.linkedShopId == shopId);
      _dirtyTallyLedgersFlag = true;
      await _storage.saveTallyLedgers(_tallyLedgers);
      await _storage.saveBoolFlag(_keyDirtyTallyLedgersFlag, true);
    }
    final affectedRoutes = <String>[];
    for (final entry in _routeOutletOrders.entries) {
      if (entry.value.remove(shopId)) {
        affectedRoutes.add(entry.key);
      }
    }
    await _storage.saveIdSet(_keyDirtyShops, _dirtyShopIds);
    await _storage.saveDeletedShopIds(_locallyDeletedShopIds);
    if (affectedRoutes.isNotEmpty) {
      await _storage.saveRouteOutletOrders(_routeOutletOrders);
      await _markDirty(
        _dirtyRouteOrderIds,
        _keyDirtyRouteOrders,
        affectedRoutes,
      );
    }
    await _storage.saveShops(_shops);
    notifyListeners();

    if (await _supabase.deleteShop(shopId)) {
      _locallyDeletedShopIds.remove(shopId);
      await _storage.saveDeletedShopIds(_locallyDeletedShopIds);
    }
    if (deletedShopPhoto != null && deletedShopPhoto.trim().isNotEmpty) {
      unawaited(_supabase.deleteCloudPhotosByUrls([deletedShopPhoto]));
    }
    if (removedTax) {
      await _syncOutletTaxDetails();
    }
    if (removedLedgers && await _supabase.saveTallyLedgers(_tallyLedgers)) {
      _dirtyTallyLedgersFlag = false;
      await _storage.saveBoolFlag(_keyDirtyTallyLedgersFlag, false);
    }
    for (final rId in affectedRoutes) {
      if (await _supabase.saveRouteOutletOrder(
        rId,
        _routeOutletOrders[rId] ?? const [],
      )) {
        await _clearDirty(_dirtyRouteOrderIds, _keyDirtyRouteOrders, [rId]);
      }
    }
  }

  List<ShopModel> getShopsForRoute(String routeId) {
    return _shops.where((s) => s.routeId == routeId).toList();
  }

  Future<void> reorderShopsForRoute(
    String routeId,
    List<String> orderedShopIds,
  ) async {
    _routeOutletOrders[routeId] = List<String>.from(orderedShopIds);
    final routeShops = _shops.where((s) => s.routeId == routeId).toList();
    routeShops.sort((a, b) {
      final idxA = orderedShopIds.indexOf(a.id);
      final idxB = orderedShopIds.indexOf(b.id);
      if (idxA == -1 && idxB == -1) return 0;
      if (idxA == -1) return 1;
      if (idxB == -1) return -1;
      return idxA.compareTo(idxB);
    });

    final otherShops = _shops.where((s) => s.routeId != routeId).toList();
    _shops = [...otherShops, ...routeShops];
    await _storage.saveRouteOutletOrders(_routeOutletOrders);
    await _markDirty(_dirtyRouteOrderIds, _keyDirtyRouteOrders, [routeId]);
    await _storage.saveShops(_shops);
    notifyListeners();

    if (await _supabase.saveRouteOutletOrder(routeId, orderedShopIds)) {
      await _clearDirty(_dirtyRouteOrderIds, _keyDirtyRouteOrders, [routeId]);
    }
  }

  ShopModel? getShopById(String id) {
    try {
      return _shops.firstWhere((s) => s.id == id);
    } catch (_) {
      return null;
    }
  }

  bool _isPhotoUrlReferenced(String url) {
    final target = url.trim();
    if (target.isEmpty) return false;
    for (final pb in _pendingBills) {
      if (pb.allPhotos.any((p) => p.trim() == target)) return true;
    }
    for (final c in _collections) {
      if ((c.photoUrl?.trim() ?? '') == target) return true;
      if (c.allPhotoSources.any((p) => p.trim() == target)) return true;
    }
    return false;
  }

  /// Deletes cloud photo URLs (R2 / Supabase Storage) only if no remaining
  /// pending bill or collection still references them.
  Future<void> _deleteUnreferencedCloudPhotos(
    Iterable<String?> candidateUrls, {
    bool deferDuringTransaction = true,
  }) async {
    if (_businessTransactionActive && deferDuringTransaction) {
      _deferredPhotoDeletes.addAll(candidateUrls.whereType<String>());
      return;
    }
    final toDelete = <String>[];
    for (final raw in candidateUrls) {
      final url = raw?.trim() ?? '';
      if (url.isEmpty ||
          (!url.startsWith('http://') && !url.startsWith('https://'))) {
        continue;
      }
      if (!_isPhotoUrlReferenced(url)) {
        toDelete.add(url);
      }
    }
    if (toDelete.isEmpty) return;
    try {
      await _supabase.deleteCloudPhotosByUrls(toDelete);
    } catch (error) {
      debugPrint('Cloud photo cleanup failed: $error');
    }
  }

  Future<CollectionModel> _offloadCollectionPhotoIfNeeded(
    CollectionModel collection,
  ) async {
    final isSettled =
        (collection.balanceRemaining ?? 0.0) <= 0.50 &&
        collection.paymentMode != PaymentMode.cheque;
    if (isSettled) return collection;
    if (collection.photoUrl != null && collection.photoUrl!.trim().isNotEmpty) {
      return collection;
    }
    if (collection.allPhotos.isEmpty) return collection;
    final bytes = ImageCompressHelper.safeBase64Decode(
      collection.allPhotos.first,
    );
    if (bytes == null) return collection;

    final uploadedUrl = await _supabase.uploadReceiptPhoto(
      collectionId: collection.id,
      imageBytes: bytes,
    );
    if (uploadedUrl == null || uploadedUrl.trim().isEmpty) return collection;

    final updated = collection.copyWith(photoUrl: uploadedUrl);
    final idx = _collections.indexWhere((c) => c.id == updated.id);
    if (idx != -1) {
      _collections[idx] = updated;
      try {
        await _storage.saveCollections(_collections);
      } catch (e) {
        debugPrint('Storage save notice: $e');
      }
    }
    return updated;
  }

  Future<void> _dispatchAutoSmsForSyncedCollections(
    List<CollectionModel> incoming,
  ) async {
    if (incoming.isEmpty) return;
    try {
      await SmsGatewayService.instance.handleRemoteSyncedCollections(
        newCollections: incoming,
        phoneForShop: (shopId) => getShopById(shopId)?.mobileNumber,
        formatShopName: formatOutletDisplay,
      );
      await WhatsAppFreeService.instance.handleRemoteSyncedCollections(
        newCollections: incoming,
        phoneForShop: (shopId) => getShopById(shopId)?.mobileNumber,
        formatShopName: formatOutletDisplay,
      );
    } catch (e) {
      debugPrint('Remote Auto-receipt relay notice: $e');
    }
  }

  Future<void> _dispatchAutoWhatsAppReceipt({
    required String shopId,
    required String shopName,
    required String firmName,
    required String billNo,
    double billTotal = 0.0,
    required double amountCollected,
    required double balanceRemaining,
    required PaymentMode paymentMode,
    String? modeBreakdownText,
    required String salesmanName,
    required DateTime collectionDate,
    required String dedupeKey,
    List<String> extraDedupeIds = const [],
  }) async {
    if (_businessTransactionActive) {
      _afterBusinessCommit.add(
        () => _dispatchAutoWhatsAppReceipt(
          shopId: shopId,
          shopName: shopName,
          firmName: firmName,
          billNo: billNo,
          billTotal: billTotal,
          amountCollected: amountCollected,
          balanceRemaining: balanceRemaining,
          paymentMode: paymentMode,
          modeBreakdownText: modeBreakdownText,
          salesmanName: salesmanName,
          collectionDate: collectionDate,
          dedupeKey: dedupeKey,
          extraDedupeIds: extraDedupeIds,
        ),
      );
      return;
    }
    try {
      final shop = getShopById(shopId);
      final rawMobile = shop?.mobileNumber.trim() ?? '';
      if (rawMobile.isEmpty) return;
      final formattedShop = formatOutletDisplay(shopName);

      final cfg = await WhatsAppCloudService.instance.loadConfig(
        syncCloud: false,
      );
      if (cfg.enabled && cfg.isConfigured) {
        await WhatsAppCloudService.instance.sendPaymentReceipt(
          customerMobile: rawMobile,
          customerName: formattedShop,
          firmName: firmName,
          billNo: billNo,
          amountCollected: amountCollected,
          balanceRemaining: balanceRemaining,
          paymentMode: paymentMode,
          modeBreakdownText: modeBreakdownText,
          salesmanName: salesmanName,
          collectionDate: collectionDate,
          dedupeKey: dedupeKey,
          configOverride: cfg,
        );
      }

      final freeCfg = await WhatsAppFreeService.instance.loadConfig(
        syncCloud: false,
      );
      if (freeCfg.enabled && freeCfg.isConfigured) {
        await WhatsAppFreeService.instance.sendPaymentReceipt(
          customerMobile: rawMobile,
          customerName: formattedShop,
          firmName: firmName,
          billNo: billNo,
          billTotal: billTotal > 0
              ? billTotal
              : amountCollected + balanceRemaining,
          amountCollected: amountCollected,
          balanceRemaining: balanceRemaining,
          paymentMode: paymentMode,
          modeBreakdownText: modeBreakdownText,
          salesmanName: salesmanName,
          collectionDate: collectionDate,
          dedupeKey: dedupeKey,
          extraDedupeIds: extraDedupeIds,
          configOverride: freeCfg,
        );
      }

      final smsCfg = await SmsGatewayService.instance.loadConfig();
      if (smsCfg.enabled) {
        await SmsGatewayService.instance.sendReceiptSms(
          customerMobile: rawMobile,
          customerName: formattedShop,
          firmName: firmName,
          billNo: billNo,
          amountCollected: amountCollected,
          balanceRemaining: balanceRemaining,
          modeLabel: modeBreakdownText ?? paymentMode.label,
          billTotal: billTotal > 0 ? billTotal : null,
          collectionDate: collectionDate,
          salesmanName: salesmanName,
          dedupeKey: dedupeKey,
          extraDedupeIds: extraDedupeIds,
        );
      }
    } catch (e) {
      debugPrint('Auto receipt messaging notice: $e');
    }
  }

  // --- Collection Operations ---
  Future<void> addCollection(
    CollectionModel collection, {
    bool syncPendingBill = true,
    bool sendAutoWhatsApp = true,
  }) => _businessWrite(() async {
    if (_locallyDeletedCollectionIds.contains(collection.id)) {
      _locallyDeletedCollectionIds.remove(collection.id);
      await _storage.saveDeletedCollectionIds(_locallyDeletedCollectionIds);
    }

    final isSettled = (collection.balanceRemaining ?? 0.0) <= 0.50;
    final purgeIncomingPhoto =
        isSettled &&
        collection.paymentMode != PaymentMode.cheque &&
        collection.hasPhoto;
    final settledIncomingPhotos = purgeIncomingPhoto
        ? <String?>[...collection.allPhotoSources, collection.photoUrl]
        : const <String?>[];
    var finalCollection = purgeIncomingPhoto
        ? collection.copyWith(clearPhoto: true)
        : collection;
    if (!finalCollection.hasBillAllocations) {
      final linked = _pendingBills.where((b) => b.shopId == finalCollection.shopId &&
        b.businessName == finalCollection.businessName && b.billNumber == finalCollection.billNumber).firstOrNull;
      if (linked != null) finalCollection = finalCollection.copyWith(billingType: linked.billingType);
    }

    // Keep receipt ownership even when this run has no vehicle assigned.
    if (finalCollection.collectorId.isEmpty && _currentUser?.isDriver == true &&
        _isExactCollector(finalCollection.salesmanName, _currentUser!)) {
      finalCollection = finalCollection.copyWith(collectorId: _currentUser!.id);
    }

    if (finalCollection.vehicleNo.isEmpty && _currentUser?.isDriver == true) {
      final user = _currentUser!;
      final assignments = vehicleAssignments(finalCollection.collectedAt, driverId: user.id);
      final linked = assignments.where((d) => d.shopId == finalCollection.shopId &&
        (d.billNumber == finalCollection.billNumber || finalCollection.billAllocations.any((a) => a.pendingBillId == d.pendingBillId))).toList();
      final candidates = linked.isNotEmpty ? linked : assignments;
      final vehicles = {for (final d in candidates) VehicleTeamReportService.vehicleKey(d.vehicleNo): d.vehicleNo};
      if (vehicles.length > 1) throw StateError('More than one vehicle is assigned today. Ask office to correct the vehicle assignment before collecting.');
      if (vehicles.length == 1) finalCollection = finalCollection.copyWith(vehicleNo: vehicles.values.single, collectorId: user.id);
    }

    _collections.removeWhere((c) => c.id == finalCollection.id);
    _collections.insert(0, finalCollection);
    _dirtyCollectionIds.add(finalCollection.id);
    try {
      await _storage.saveCollections(_collections);
      await _storage.saveIdSet(_keyDirtyCollections, _dirtyCollectionIds);
    } catch (e) {
      debugPrint('Storage save notice: $e');
    }
    notifyListeners();

    finalCollection = await _offloadCollectionPhotoIfNeeded(finalCollection);

    if (await _supabase.saveCollection(finalCollection)) {
      await _clearDirty(_dirtyCollectionIds, _keyDirtyCollections, [
        finalCollection.id,
      ]);
    }

    // Record chronological visit & collection checkpoint cleanly with offline queue fallback
    try {
      final shop = getShopById(finalCollection.shopId);
      final lat = shop?.latitude ?? (_currentUser?.latitude ?? 18.5204);
      final lng = shop?.longitude ?? (_currentUser?.longitude ?? 73.8567);
      final landmark = shop != null
          ? '${shop.name} (${shop.routeName})'
          : finalCollection.shopName;

      final tlEntry = LocationTimelineEntry(
        id: 'tl_${_currentUser?.id ?? "staff"}_${DateTime.now().millisecondsSinceEpoch}',
        userId: _currentUser?.id ?? 'staff',
        staffName: finalCollection.salesmanName.isNotEmpty
            ? finalCollection.salesmanName
            : (_currentUser?.name ?? 'Akash'),
        staffRole: _currentUser?.role.name ?? 'salesman',
        timestamp: finalCollection.collectedAt,
        latitude: lat,
        longitude: lng,
        landmark: landmark,
        eventType: 'collection',
        details:
            'Collected ₹${finalCollection.collectedAmount.toStringAsFixed(0)} (${finalCollection.paymentMode.displayName}) for Bill #${finalCollection.billNumber}',
        amount: finalCollection.collectedAmount,
        shopName: finalCollection.shopName,
        routeName: finalCollection.routeName,
        billNumber: finalCollection.billNumber,
      );
      final inserted = await _storage.addLocationTimelineEntry(
        tlEntry,
        minDuplicateSeconds: 5,
        minMovedDegrees: 0.00001,
      );
      if (inserted) {
        final pendingTl = await _storage.loadIdSet(
          StorageService.keyPendingTimelineIds,
        );
        pendingTl.add(tlEntry.id);
        await _storage.saveIdSet(
          StorageService.keyPendingTimelineIds,
          pendingTl,
        );
        if (await _supabase.saveLocationTimelineEntry(tlEntry)) {
          pendingTl.remove(tlEntry.id);
          await _storage.saveIdSet(
            StorageService.keyPendingTimelineIds,
            pendingTl,
          );
        }
      }
    } catch (e) {
      debugPrint('Timeline collection log notice: $e');
    }

    // Keep matching pending bills in sync for both partial and settled receipts,
    // and purge bill photos once settled to keep storage clean.
    if (syncPendingBill) {
      await _reconcilePendingBillsFromCollections(
        billNumber: finalCollection.hasBillAllocations
            ? null
            : finalCollection.billNumber,
        shopId: finalCollection.shopId,
        businessName: finalCollection.businessName,
        pushToCloud: true,
      );
    }
    if (isSettled) {
      await _purgePhotoForSettledBill(
        finalCollection.billNumber,
        finalCollection.shopId,
        finalCollection.businessName,
      );
      if (settledIncomingPhotos.isNotEmpty) {
        await _deleteUnreferencedCloudPhotos(settledIncomingPhotos);
      }
    }
    if (sendAutoWhatsApp) {
      unawaited(
        _dispatchAutoWhatsAppReceipt(
          shopId: finalCollection.shopId,
          shopName: finalCollection.shopName,
          firmName: finalCollection.businessName,
          billNo: finalCollection.billNumber,
          billTotal: finalCollection.billAmount,
          amountCollected: finalCollection.collectedAmount,
          balanceRemaining: finalCollection.balanceRemaining ?? 0.0,
          paymentMode: finalCollection.paymentMode,
          salesmanName: finalCollection.salesmanName,
          collectionDate: finalCollection.collectedAt,
          dedupeKey: finalCollection.id,
        ),
      );
    }
  });

  /// Reconciles matching (or all) Pending Bills against recorded collections,
  /// healing stale 'partial' flags when due <= ₹0.50 (rounded-off paise).
  Future<bool> _reconcilePendingBillsFromCollections({
    String? billNumber,
    String? shopId,
    String? businessName,
    bool pushToCloud = true,
  }) async {
    _applyCreditAdjustments();
    if (_pendingBills.isEmpty) return false;

    final targetBill = billNumber?.trim().toLowerCase();
    final targetShop = shopId?.trim().toLowerCase();
    final sumByBillAndShop = <String, double>{};
    final sumByBill = <String, double>{};

    for (final c in _billCollections) {
      if (businessName != null &&
          c.businessName.trim().toLowerCase() !=
              businessName.trim().toLowerCase())
        continue;
      final cleanBill = c.billNumber.trim().toLowerCase();
      if (cleanBill.isEmpty) continue;
      if (targetBill != null &&
          targetBill.isNotEmpty &&
          cleanBill != targetBill) {
        continue;
      }
      final cleanShop = c.shopId.trim().toLowerCase();
      final applied = c.billAppliedCashAmount;
      if (cleanShop.isEmpty) {
        final key = _billKey('', c.businessName, cleanBill);
        sumByBill[key] = (sumByBill[key] ?? 0.0) + applied;
      } else {
        final key = _billKey(cleanShop, c.businessName, cleanBill);
        sumByBillAndShop[key] = (sumByBillAndShop[key] ?? 0.0) + applied;
      }
    }

    final updatedBills = <PendingBillModel>[];
    final settledDispatchBillIds = <String>[];
    final settledPhotoUrlsToDelete = <String>[];

    for (int i = 0; i < _pendingBills.length; i++) {
      final pb = _pendingBills[i];
      if (pb.status.trim().toLowerCase() == 'cancelled') continue;
      if (businessName != null &&
          pb.businessName.trim().toLowerCase() !=
              businessName.trim().toLowerCase())
        continue;
      final cleanBill = pb.billNumber.trim().toLowerCase();
      final cleanShop = pb.shopId.trim().toLowerCase();
      if (cleanBill.isEmpty) continue;
      if (targetBill != null &&
          targetBill.isNotEmpty &&
          cleanBill != targetBill) {
        continue;
      }
      if (targetShop != null &&
          targetShop.isNotEmpty &&
          cleanShop.isNotEmpty &&
          cleanShop != targetShop) {
        continue;
      }

      final collSum = cleanShop.isNotEmpty
          ? (sumByBillAndShop[_billKey(
                  cleanShop,
                  pb.businessName,
                  cleanBill,
                )] ??
                0.0)
          : (sumByBill[_billKey('', pb.businessName, cleanBill)] ?? 0.0);
      final nextCollected = collSum > pb.collectedAmount
          ? (pb.receivableAmount > 0
                ? collSum.clamp(0.0, pb.receivableAmount).toDouble()
                : collSum)
          : pb.collectedAmount;
      final effectiveDue = pb.receivableAmount > nextCollected
          ? (pb.receivableAmount - nextCollected)
          : 0.0;
      final shouldBePaid =
          pb.status == 'paid' ||
          (pb.totalAmount > 0 && effectiveDue <= 0.50) ||
          (pb.totalAmount <= 0.001 && nextCollected > 0.001);

      final String nextStatus;
      if (shouldBePaid) {
        nextStatus = 'paid';
      } else if (pb.isAwaitingDelivery && nextCollected <= 0.001) {
        nextStatus = 'awaiting_delivery';
      } else if (nextCollected > 0.001) {
        nextStatus = 'partial';
      } else {
        nextStatus = 'pending';
      }

      if ((nextCollected - pb.collectedAmount).abs() > 0.001 ||
          nextStatus != pb.status ||
          (shouldBePaid && pb.hasPhoto)) {
        if (shouldBePaid && pb.hasPhoto) {
          settledPhotoUrlsToDelete.addAll(pb.allPhotos);
        }
        final updated = pb.copyWith(
          collectedAmount: nextCollected,
          status: nextStatus,
          clearPhoto: shouldBePaid,
        );
        _pendingBills[i] = updated;
        updatedBills.add(updated);
      }

      if (shouldBePaid) {
        final disp = getDispatchForBill(pb.id);
        if (disp != null && disp.status != 'delivered_paid') {
          settledDispatchBillIds.add(pb.id);
        }
      }
    }

    if (updatedBills.isEmpty && settledDispatchBillIds.isEmpty) {
      return false;
    }

    if (updatedBills.isNotEmpty) {
      final ids = updatedBills.map((b) => b.id).toList();
      await _storage.savePendingBills(_pendingBills);
      await _markDirty(_dirtyBillIds, _keyDirtyBills, ids);
      _invalidateCaches();
      notifyListeners();

      if (pushToCloud && await _supabase.savePendingBillsBulk(updatedBills)) {
        await _clearDirty(_dirtyBillIds, _keyDirtyBills, ids);
      }
    }

    for (final billId in settledDispatchBillIds) {
      await _updateDispatchStatus(billId, 'delivered_paid');
    }
    if (settledPhotoUrlsToDelete.isNotEmpty) {
      await _deleteUnreferencedCloudPhotos(settledPhotoUrlsToDelete);
    }
    return true;
  }

  /// Removes orphaned `pb_sb_*` Pending Bills (and their dispatches) whose source
  /// Sales Bill no longer exists in `_salesBills` and have zero collected payments.
  Future<bool> _pruneOrphanedSalesPendingBills() async {
    final activePendingIds = {
      for (final sb in _salesBills)
        if (sb.pendingBillId.trim().isNotEmpty) sb.pendingBillId.trim(),
    };
    final collectionBillKeys = {
      for (final c in _billCollections)
        '${c.shopId.trim().toLowerCase()}\u0000${c.billNumber.trim().toLowerCase()}',
    };

    final orphanIds = <String>[];
    for (final pb in _pendingBills) {
      if (!pb.id.startsWith('pb_sb_')) continue;
      if (activePendingIds.contains(pb.id.trim())) continue;
      if (pb.collectedAmount > 0.001) continue;
      final key =
          '${pb.shopId.trim().toLowerCase()}\u0000${pb.billNumber.trim().toLowerCase()}';
      if (collectionBillKeys.contains(key)) continue;
      orphanIds.add(pb.id);
    }
    if (orphanIds.isEmpty) return false;

    for (final pbId in orphanIds) {
      if (getDispatchForBill(pbId) != null) {
        await unassignDispatch(pbId, updatePendingStatus: false);
      }
      await deletePendingBill(pbId);
    }
    return true;
  }

  /// Removes photos from any existing collections for a settled bill to reclaim storage
  Future<void> _purgePhotoForSettledBill(
    String billNumber,
    String? shopId,
    String businessName,
  ) async {
    final cleanBill = billNumber.trim().toLowerCase();
    final cleanShopId = shopId?.trim().toLowerCase();
    final updatedColls = <CollectionModel>[];
    final urlsToDelete = <String?>[];

    for (int i = 0; i < _collections.length; i++) {
      final c = _collections[i];
      if (c.businessName.trim().toLowerCase() ==
              businessName.trim().toLowerCase() &&
          c.billNumber.trim().toLowerCase() == cleanBill) {
        if (cleanShopId == null ||
            cleanShopId.isEmpty ||
            c.shopId.trim().toLowerCase() == cleanShopId) {
          if (c.hasPhoto && c.paymentMode != PaymentMode.cheque) {
            urlsToDelete.addAll(c.allPhotoSources);
            urlsToDelete.add(c.photoUrl);
            final updated = c.copyWith(clearPhoto: true);
            _collections[i] = updated;
            updatedColls.add(updated);
          }
        }
      }
    }

    if (updatedColls.isNotEmpty) {
      final ids = updatedColls.map((c) => c.id).toList();
      await _storage.saveCollections(_collections);
      await _markDirty(_dirtyCollectionIds, _keyDirtyCollections, ids);
      notifyListeners();

      if (await _supabase.saveCollectionsBulk(updatedColls)) {
        await _clearDirty(_dirtyCollectionIds, _keyDirtyCollections, ids);
      }
    }
    if (urlsToDelete.isNotEmpty) {
      await _deleteUnreferencedCloudPhotos(urlsToDelete);
    }
  }

  Future<void> deleteCollection(String id) => _businessWrite(() async {
    final idx = _collections.indexWhere((c) => c.id == id);
    if (idx == -1) return;
    final coll = _collections[idx];
    if (coll.hasBillAllocations && !coll.isBounced) {
      await _reverseBillAllocations(coll);
    }

    // 1. Mark as locally deleted so background sync/realtime won't resurrect it
    _dirtyCollectionIds.remove(id);
    _locallyDeletedCollectionIds.add(id);
    _collections.removeAt(idx);

    // 2. Recalculate remaining collected sum for this invoice and update matching pending bill
    final cleanBill = coll.billNumber.trim().toLowerCase();
    final cleanShop = coll.shopId.trim().toLowerCase();
    final remainingSum = _billCollections
        .where(
          (c) =>
              c.businessName.trim().toLowerCase() ==
                  coll.businessName.trim().toLowerCase() &&
              c.billNumber.trim().toLowerCase() == cleanBill &&
              (cleanShop.isEmpty
                  ? c.shopId.trim().isEmpty
                  : c.shopId.trim().toLowerCase() == cleanShop),
        )
        .fold(0.0, (s, c) => s + c.billAppliedCashAmount);

    final updatedBills = <PendingBillModel>[];
    for (int i = 0; i < _pendingBills.length; i++) {
      final pb = _pendingBills[i];
      if (pb.status.trim().toLowerCase() != 'cancelled' &&
          pb.businessName.trim().toLowerCase() ==
              coll.businessName.trim().toLowerCase() &&
          pb.billNumber.trim().toLowerCase() == cleanBill &&
          (cleanShop.isEmpty
              ? pb.shopId.trim().isEmpty
              : pb.shopId.trim().toLowerCase() == cleanShop)) {
        final newCollected = pb.receivableAmount > 0
            ? remainingSum.clamp(0.0, pb.receivableAmount).toDouble()
            : remainingSum;
        final isPaid = pb.totalAmount > 0
            ? (pb.receivableAmount - newCollected) <= 0.50
            : newCollected > 0.001;
        final newStatus = isPaid
            ? 'paid'
            : (newCollected > 0 ? 'partial' : 'pending');
        final updatedPb = pb.copyWith(
          collectedAmount: newCollected,
          status: newStatus,
        );
        _pendingBills[i] = updatedPb;
        updatedBills.add(updatedPb);
      }
    }

    notifyListeners();

    // 3. Persist collections, pending bills, dirty & deleted IDs
    try {
      await _storage.saveCollections(_collections);
      await _storage.saveIdSet(_keyDirtyCollections, _dirtyCollectionIds);
      await _storage.saveDeletedCollectionIds(_locallyDeletedCollectionIds);
      if (updatedBills.isNotEmpty) {
        await _storage.savePendingBills(_pendingBills);
        await _markDirty(
          _dirtyBillIds,
          _keyDirtyBills,
          updatedBills.map((b) => b.id),
        );
      }
    } catch (e) {
      debugPrint('Storage deleteCollection error: $e');
    }

    // 4. Push updated bills & delete from Supabase, clearing tombstones only on success
    if (updatedBills.isNotEmpty) {
      if (await _supabase.savePendingBillsBulk(updatedBills)) {
        await _clearDirty(
          _dirtyBillIds,
          _keyDirtyBills,
          updatedBills.map((b) => b.id),
        );
      }
    }
    if (await _supabase.deleteCollection(id)) {
      _locallyDeletedCollectionIds.remove(id);
      await _storage.saveDeletedCollectionIds(_locallyDeletedCollectionIds);
    }
    await _deleteUnreferencedCloudPhotos([
      ...coll.allPhotoSources,
      coll.photoUrl,
    ]);
    await _reconcileOutletAdvanceDeductions();
  });

  static String _normDeleteKey(String value) => value.trim().toLowerCase();

  bool _allocationMatchesTarget(
    BillPaymentAllocation alloc, {
    required String receiptShopId,
    required String receiptBusinessName,
    required Set<String> pendingIds,
    String? shopId,
    String? businessName,
    String? billNumber,
    BillingType? billingType,
  }) {
    final allocPbId = alloc.pendingBillId.trim();
    if (allocPbId.isNotEmpty && pendingIds.contains(allocPbId)) {
      return true;
    }
    if (billNumber == null || billNumber.trim().isEmpty) return false;
    final targetBill = _normDeleteKey(billNumber);
    if (_normDeleteKey(alloc.billNumber) != targetBill) return false;
    final targetFirm = businessName == null ? '' : _normDeleteKey(businessName);
    final allocFirm = _normDeleteKey(alloc.businessName ?? receiptBusinessName);
    if (targetFirm.isNotEmpty && allocFirm != targetFirm) return false;
    if (billingType != null && alloc.billingType != billingType) return false;
    final targetShop = shopId == null ? '' : _normDeleteKey(shopId);
    final cleanReceiptShop = _normDeleteKey(receiptShopId);
    if (targetShop.isNotEmpty &&
        cleanReceiptShop.isNotEmpty &&
        cleanReceiptShop != targetShop) {
      return false;
    }
    return true;
  }

  bool _hasSharedReceiptForTarget({
    Set<String> pendingIds = const {},
    String? shopId,
    String? businessName,
    String? billNumber,
    BillingType? billingType,
  }) {
    for (final c in _collections) {
      if (!c.hasBillAllocations) continue;
      final kept = <BillPaymentAllocation>[];
      var matched = false;
      for (final alloc in c.billAllocations) {
        if (_allocationMatchesTarget(
          alloc,
          receiptShopId: c.shopId,
          receiptBusinessName: c.businessName,
          pendingIds: pendingIds,
          shopId: shopId,
          businessName: businessName,
          billNumber: billNumber,
          billingType: billingType,
        )) {
          matched = true;
        } else {
          kept.add(alloc);
        }
      }
      if (matched && (kept.isNotEmpty || c.advanceCredited > 0.005)) {
        return true;
      }
    }
    return false;
  }

  /// True when deleting [pendingBillId] would affect a receipt shared with
  /// other invoices or carry-forward advance balance.
  bool hasSharedReceiptForPendingBill(String pendingBillId) {
    final pb = getPendingBillById(pendingBillId);
    return _hasSharedReceiptForTarget(
      pendingIds: {pendingBillId.trim()},
      shopId: pb?.shopId,
      businessName: pb?.businessName,
      billNumber: pb?.billNumber,
      billingType: pb?.billingType,
    );
  }

  /// True when deleting [bill] would affect a receipt shared with other bills
  /// or carry-forward advance balance.
  bool hasSharedReceiptForBillSummary(BillSummary bill) {
    final normShop = _normDeleteKey(bill.shopId);
    final normFirm = _normDeleteKey(bill.businessName);
    final normBillNo = _normDeleteKey(bill.billNumber);
    final matchingPendingIds = <String>{
      for (final pb in _pendingBills)
        if (_normDeleteKey(pb.shopId) == normShop &&
            _normDeleteKey(pb.businessName) == normFirm &&
            _normDeleteKey(pb.billNumber) == normBillNo &&
            pb.billingType == bill.billingType)
          pb.id,
    };
    return _hasSharedReceiptForTarget(
      pendingIds: matchingPendingIds,
      shopId: bill.shopId,
      businessName: bill.businessName,
      billNumber: bill.billNumber,
      billingType: bill.billingType,
    );
  }

  /// True when deleting [sb] would affect a receipt shared with other bills
  /// or carry-forward advance balance.
  bool hasSharedReceiptForSalesBill(SalesBillModel sb) {
    return _hasSharedReceiptForTarget(
      pendingIds: _matchingPendingIdsForSalesBill(sb),
      shopId: sb.shopId,
      businessName: sb.firm,
      billNumber: sb.billNumber,
      billingType: sb.billingType,
    );
  }

  ({
    List<CollectionModel> collectionsToDelete,
    List<CollectionModel> collectionsToUpdate,
  })
  _planReceiptChangesForDeletedBill({
    Set<String> pendingIds = const {},
    String? shopId,
    String? businessName,
    String? billNumber,
    BillingType? billingType,
    bool detachSharedReceipts = false,
  }) {
    final normShop = shopId == null ? '' : _normDeleteKey(shopId);
    final normFirm = businessName == null ? '' : _normDeleteKey(businessName);
    final normBillNo = billNumber == null ? '' : _normDeleteKey(billNumber);

    final toDelete = <CollectionModel>[];
    final toUpdate = <CollectionModel>[];

    for (final c in _collections) {
      if (c.hasBillAllocations) {
        final removed = <BillPaymentAllocation>[];
        final kept = <BillPaymentAllocation>[];
        for (final alloc in c.billAllocations) {
          if (_allocationMatchesTarget(
            alloc,
            receiptShopId: c.shopId,
            receiptBusinessName: c.businessName,
            pendingIds: pendingIds,
            shopId: shopId,
            businessName: businessName,
            billNumber: billNumber,
            billingType: billingType,
          )) {
            removed.add(alloc);
          } else {
            kept.add(alloc);
          }
        }
        if (removed.isEmpty) continue;

        final isShared = kept.isNotEmpty || c.advanceCredited > 0.005;
        if (!isShared) {
          toDelete.add(c);
          continue;
        }
        if (!detachSharedReceipts) {
          throw StateError(
            'Delete the shared payment receipt before deleting this bill.',
          );
        }

        if (kept.isEmpty) {
          toUpdate.add(
            c.copyWith(
              billNumber: '',
              billAmount: 0.0,
              collectedAmount: c.advanceCredited,
              discountAmount: 0.0,
              balanceRemaining: 0.0,
              billAllocations: const [],
              interFirmJournals: const [],
              clearCashDenominations: true,
              clearCashReturnedDenominations: true,
            ),
          );
        } else {
          final keptCash = kept.fold<double>(0.0, (s, a) => s + a.amount);
          final keptBillAmt = {
            for (final a in kept) a.pendingBillId: a.billAmount,
          }.values.fold<double>(0.0, (s, v) => s + v);
          final keptDisc = kept.fold<double>(
            0.0,
            (s, a) => s + a.discountAmount,
          );
          final keptBalance = {
            for (final a in kept) a.pendingBillId: a.balanceRemaining,
          }.values.fold<double>(0.0, (s, v) => s + v);
          final keptJournalIds = kept
              .map((a) => a.journalId)
              .whereType<String>()
              .toSet();
          final keptJournals = c.interFirmJournals
              .where((j) => keptJournalIds.contains(j.id))
              .toList();
          final nextBusinessName = c.isAccountingReceipt
              ? c.businessName
              : (kept
                        .map((a) => (a.businessName ?? c.businessName).trim())
                        .where((s) => s.isNotEmpty)
                        .toSet()
                        .join(' / ')
                        .trim()
                        .isEmpty
                    ? c.businessName
                    : kept
                          .map((a) => (a.businessName ?? c.businessName).trim())
                          .where((s) => s.isNotEmpty)
                          .toSet()
                          .join(' / '));
          final nextTotal =
              ((keptCash + c.advanceCredited) * 100).round() / 100.0;
          toUpdate.add(
            c.copyWith(
              businessName: nextBusinessName,
              billNumber: kept.map((a) => a.billNumber).toSet().join(', '),
              billAmount: keptBillAmt,
              collectedAmount: nextTotal,
              discountAmount: keptDisc,
              balanceRemaining: keptBalance,
              billAllocations: kept,
              interFirmJournals: keptJournals,
              clearCashDenominations: true,
              clearCashReturnedDenominations: true,
            ),
          );
        }
        continue;
      }

      if (normBillNo.isNotEmpty &&
          _normDeleteKey(c.billNumber) == normBillNo &&
          (normFirm.isEmpty || _normDeleteKey(c.businessName) == normFirm) &&
          (billingType == null || c.billingType == billingType) &&
          (normShop.isEmpty ||
              _normDeleteKey(c.shopId).isEmpty ||
              _normDeleteKey(c.shopId) == normShop)) {
        toDelete.add(c);
      }
    }

    return (collectionsToDelete: toDelete, collectionsToUpdate: toUpdate);
  }

  Future<void> _applyAndSyncReceiptMutations({
    required Iterable<String> deleteCollIds,
    required List<CollectionModel> updatedColls,
    required List<String?> candidateDeletedPhotoUrls,
  }) async {
    final updatedById = {for (final c in updatedColls) c.id: c};
    final finalDeleteIds = deleteCollIds
        .where((id) => !updatedById.containsKey(id))
        .toSet();

    for (final id in finalDeleteIds) {
      _dirtyCollectionIds.remove(id);
      _locallyDeletedCollectionIds.add(id);
      _collections.removeWhere((c) => c.id == id);
    }

    for (final updated in updatedColls) {
      final idx = _collections.indexWhere((c) => c.id == updated.id);
      if (idx != -1) {
        _collections[idx] = updated;
        _dirtyCollectionIds.add(updated.id);
      }
    }

    if (finalDeleteIds.isNotEmpty || updatedColls.isNotEmpty) {
      try {
        await _storage.saveCollections(_collections);
        await _storage.saveIdSet(_keyDirtyCollections, _dirtyCollectionIds);
        if (finalDeleteIds.isNotEmpty) {
          await _storage.saveDeletedCollectionIds(
            _locallyDeletedCollectionIds,
          );
        }
      } catch (e) {
        debugPrint('Storage receipt mutation error: $e');
      }
    }

    if (finalDeleteIds.isNotEmpty &&
        await _supabase.deleteCollectionsBulk(finalDeleteIds.toList())) {
      _locallyDeletedCollectionIds.removeAll(finalDeleteIds);
      await _storage.saveDeletedCollectionIds(_locallyDeletedCollectionIds);
    }
    if (updatedColls.isNotEmpty &&
        await _supabase.saveCollectionsBulk(updatedColls)) {
      await _clearDirty(
        _dirtyCollectionIds,
        _keyDirtyCollections,
        updatedColls.map((c) => c.id),
      );
    }
    await _deleteUnreferencedCloudPhotos(candidateDeletedPhotoUrls);
  }

  Future<void> deleteBillSummary(
    BillSummary bill, {
    bool detachSharedReceipts = false,
    bool deleteLinkedSalesBill = true,
  }) => _businessWrite(() async {
    _requireInvoiceDeleteAccess();
    final normBillNum = _normDeleteKey(bill.billNumber);
    final normFirm = _normDeleteKey(bill.businessName);
    final normShop = _normDeleteKey(bill.shopId);

    final matchingPendingBills = _pendingBills
        .where(
          (pb) =>
              _normDeleteKey(pb.billNumber) == normBillNum &&
              _normDeleteKey(pb.businessName) == normFirm &&
              pb.billingType == bill.billingType &&
              (normShop.isEmpty ||
                  _normDeleteKey(pb.shopId).isEmpty ||
                  _normDeleteKey(pb.shopId) == normShop),
        )
        .toList();

    final pendingBillIdsToDelete = <String>{
      for (final pb in matchingPendingBills) pb.id,
    };

    final plan = _planReceiptChangesForDeletedBill(
      pendingIds: pendingBillIdsToDelete,
      shopId: bill.shopId,
      businessName: bill.businessName,
      billNumber: bill.billNumber,
      billingType: bill.billingType,
      detachSharedReceipts: detachSharedReceipts,
    );

    final collIdsToDelete = <String>{
      for (final c in plan.collectionsToDelete) c.id,
      for (final c in bill.collections) c.id,
    };
    final updatedById = {
      for (final c in plan.collectionsToUpdate) c.id: c,
    };
    collIdsToDelete.removeWhere(updatedById.containsKey);

    final candidateDeletedUrls = <String?>[
      for (final c in plan.collectionsToDelete) ...c.allPhotoSources,
      for (final c in plan.collectionsToDelete) c.photoUrl,
      for (final pb in matchingPendingBills) ...pb.allPhotos,
    ];

    for (final id in pendingBillIdsToDelete) {
      _dirtyBillIds.remove(id);
      _locallyDeletedBillIds.add(id);
      _cloudDeletedBillIds.add(id);
      _sessionDeletedBillIds.add(id);
      _pendingBills.removeWhere((b) => b.id == id);
      if (_deliveryDispatches.any((d) => d.pendingBillId == id)) {
        _deliveryDispatches.removeWhere((d) => d.pendingBillId == id);
        _dirtyDispatchIds.remove(id);
        _locallyDeletedDispatchIds.add(id);
      }
    }

    for (final id in collIdsToDelete) {
      _dirtyCollectionIds.remove(id);
      _locallyDeletedCollectionIds.add(id);
      _collections.removeWhere((c) => c.id == id);
    }
    for (final updated in plan.collectionsToUpdate) {
      final idx = _collections.indexWhere((c) => c.id == updated.id);
      if (idx != -1) {
        _collections[idx] = updated;
        _dirtyCollectionIds.add(updated.id);
      }
    }

    _invalidateCaches();
    notifyListeners();

    try {
      await _storage.saveCollections(_collections);
      await _storage.saveIdSet(_keyDirtyCollections, _dirtyCollectionIds);
      await _storage.saveDeletedCollectionIds(_locallyDeletedCollectionIds);
      await _storage.savePendingBills(_pendingBills);
      await _storage.saveIdSet(_keyDirtyBills, _dirtyBillIds);
      await _storage.saveDeletedBillIds(_locallyDeletedBillIds);
      await _storage.saveIdSet(_keyCloudDeletedBills, _cloudDeletedBillIds);
      if (pendingBillIdsToDelete.isNotEmpty) {
        await _storage.saveDeliveryDispatches(_deliveryDispatches);
        await _storage.saveIdSet(_keyDirtyDispatches, _dirtyDispatchIds);
        await _storage.saveIdSet(
          _keyDeletedDispatches,
          _locallyDeletedDispatchIds,
        );
      }
      await _storage.flushDesktopVaultNow();
    } catch (e) {
      debugPrint('Storage deleteBillSummary error: $e');
    }

    if (collIdsToDelete.isNotEmpty &&
        await _supabase.deleteCollectionsBulk(collIdsToDelete.toList())) {
      _locallyDeletedCollectionIds.removeAll(collIdsToDelete);
      await _storage.saveDeletedCollectionIds(_locallyDeletedCollectionIds);
    }
    if (plan.collectionsToUpdate.isNotEmpty &&
        await _supabase.saveCollectionsBulk(plan.collectionsToUpdate)) {
      await _clearDirty(
        _dirtyCollectionIds,
        _keyDirtyCollections,
        plan.collectionsToUpdate.map((c) => c.id),
      );
    }
    if (pendingBillIdsToDelete.isNotEmpty) {
      final dispDeleteIds = _locallyDeletedDispatchIds
          .where((id) => pendingBillIdsToDelete.contains(id))
          .toList();
      if (dispDeleteIds.isNotEmpty &&
          await _supabase.deleteDeliveryDispatchesBulk(dispDeleteIds)) {
        _locallyDeletedDispatchIds.removeAll(dispDeleteIds);
        await _storage.saveIdSet(
          _keyDeletedDispatches,
          _locallyDeletedDispatchIds,
        );
      }
      if (await _supabase.deletePendingBillsBulk(
        pendingBillIdsToDelete.toList(),
      )) {
        _locallyDeletedBillIds.removeAll(pendingBillIdsToDelete);
        await _storage.saveDeletedBillIds(_locallyDeletedBillIds);
        await _supabase.saveDeletedPendingBillTombstones(
          _cloudDeletedBillIds.toList(),
        );
      }
    }

    if (deleteLinkedSalesBill) {
      final linkedSalesIds = _salesBills
          .where(
            (sb) =>
                pendingBillIdsToDelete.contains(sb.pendingBillId.trim()) ||
                (matchingPendingBills.any((pb) => pb.id.startsWith('pb_sb_')) &&
                    _normDeleteKey(sb.billNumber) == normBillNum &&
                    _normDeleteKey(sb.firm) == normFirm &&
                    sb.billingType == bill.billingType &&
                    (normShop.isEmpty ||
                        _normDeleteKey(sb.shopId) == normShop)),
          )
          .map((sb) => sb.id)
          .toList();
      for (final sbId in linkedSalesIds) {
        await _deleteSalesBillCore(
          sbId,
          reverseStock: true,
          detachSharedReceipts: detachSharedReceipts,
          cascadePendingBills: false,
          skipAdvanceReconcile: true,
        );
      }
    }

    await _deleteUnreferencedCloudPhotos(candidateDeletedUrls);
    await _reconcileOutletAdvanceDeductions();
  });

  List<CollectionModel> getCollectionsForShop(String shopId) {
    return _collections.where((c) => c.shopId == shopId).toList()
      ..sort((a, b) => b.collectedAt.compareTo(a.collectedAt));
  }

  double getTotalBalanceForShop(String shopId) {
    if (_shopBalanceCache == null) {
      final map = <String, double>{};
      for (final b in _pendingBills) {
        if (b.status.trim().toLowerCase() != 'cancelled' &&
            !isBillAwaitingDelivery(b) &&
            !b.isPaid &&
            b.balanceDue > 0) {
          map[b.shopId] = (map[b.shopId] ?? 0.0) + b.balanceDue;
        }
      }
      _shopBalanceCache = map;
    }
    return _shopBalanceCache![shopId] ?? 0.0;
  }

  List<CollectionModel> getCollectionsForBill(
    String billNumber, {
    String? businessName,
    String? shopId,
    String? shopName,
  }) {
    final cleanBill = billNumber.trim().toLowerCase();
    final cleanShopId = shopId?.trim().toLowerCase();
    final cleanShopName = shopName?.trim().toLowerCase();

    final matches = _billCollections.where((c) {
      if (businessName != null &&
          c.businessName.trim().toLowerCase() !=
              businessName.trim().toLowerCase())
        return false;
      if (c.billNumber.trim().toLowerCase() != cleanBill) return false;
      if (cleanShopId != null && cleanShopId.isNotEmpty) {
        return c.shopId.trim().toLowerCase() == cleanShopId;
      }
      if (cleanShopName != null && cleanShopName.isNotEmpty) {
        return c.shopName.trim().toLowerCase() == cleanShopName;
      }
      return true;
    }).toList()..sort((a, b) => b.collectedAt.compareTo(a.collectedAt));

    return matches;
  }

  List<String> getPhotosForBill(
    String billNumber, {
    String? businessName,
    String? shopId,
    String? shopName,
  }) {
    final cleanBill = billNumber.trim().toLowerCase();
    final cleanShopId = shopId?.trim().toLowerCase();
    final cleanShopName = shopName?.trim().toLowerCase();

    final seen = <String>{};
    final merged = <String>[];
    void addUnique(Iterable<String> sources) {
      for (final raw in sources) {
        final clean = raw.trim();
        if (clean.isNotEmpty && seen.add(clean)) {
          merged.add(clean);
        }
      }
    }

    bool matchesShop(String recordShopId, String recordShopName) {
      if (cleanShopId != null &&
          cleanShopId.isNotEmpty &&
          recordShopId.trim().toLowerCase() == cleanShopId) {
        return true;
      }
      if (cleanShopName != null &&
          cleanShopName.isNotEmpty &&
          recordShopName.trim().toLowerCase() == cleanShopName) {
        return true;
      }
      return false;
    }

    // 1. Merge unique photos from direct (billNumber + shop) matches across pending bills & collections
    if ((cleanShopId != null && cleanShopId.isNotEmpty) ||
        (cleanShopName != null && cleanShopName.isNotEmpty)) {
      for (final b in _pendingBills) {
        if (businessName != null &&
            b.businessName.trim().toLowerCase() !=
                businessName.trim().toLowerCase())
          continue;
        if (b.billNumber.trim().toLowerCase() == cleanBill &&
            b.hasPhoto &&
            matchesShop(b.shopId, b.shopName)) {
          addUnique(b.allPhotos);
        }
      }
      for (final c in _billCollections) {
        if (businessName != null &&
            c.businessName.trim().toLowerCase() !=
                businessName.trim().toLowerCase())
          continue;
        if (c.billNumber.trim().toLowerCase() == cleanBill &&
            c.hasPhoto &&
            matchesShop(c.shopId, c.shopName)) {
          addUnique(c.allPhotoSources);
        }
      }
      if (merged.isNotEmpty) return merged;
    }

    // 2. Fallback: direct billNumber match across pending bills & collections
    for (final b in _pendingBills) {
      if (businessName != null &&
          b.businessName.trim().toLowerCase() !=
              businessName.trim().toLowerCase())
        continue;
      if (b.billNumber.trim().toLowerCase() == cleanBill && b.hasPhoto) {
        addUnique(b.allPhotos);
      }
    }
    for (final c in _billCollections) {
      if (businessName != null &&
          c.businessName.trim().toLowerCase() !=
              businessName.trim().toLowerCase())
        continue;
      if (c.billNumber.trim().toLowerCase() == cleanBill && c.hasPhoto) {
        addUnique(c.allPhotoSources);
      }
    }
    if (merged.isNotEmpty) return merged;

    // 3. Digit-based fuzzy match
    final digits = cleanBill.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isNotEmpty && digits.length >= 3) {
      for (final b in _pendingBills) {
        if (businessName != null &&
            b.businessName.trim().toLowerCase() !=
                businessName.trim().toLowerCase())
          continue;
        final bDigits = b.billNumber.replaceAll(RegExp(r'[^0-9]'), '');
        if (bDigits == digits && b.hasPhoto) {
          addUnique(b.allPhotos);
        }
      }
      for (final c in _billCollections) {
        if (businessName != null &&
            c.businessName.trim().toLowerCase() !=
                businessName.trim().toLowerCase())
          continue;
        final cDigits = c.billNumber.replaceAll(RegExp(r'[^0-9]'), '');
        if (cDigits == digits && c.hasPhoto) {
          addUnique(c.allPhotoSources);
        }
      }
    }

    return merged;
  }

  String? getPhotoForBill(
    String billNumber, {
    String? businessName,
    String? shopId,
    String? shopName,
  }) {
    final photos = getPhotosForBill(
      billNumber,
      businessName: businessName,
      shopId: shopId,
      shopName: shopName,
    );
    return photos.isNotEmpty ? photos.first : null;
  }

  // --- Pending Bill Operations ---
  Future<void> _clearPendingBillTombstones(Iterable<String> ids) async {
    final targetIds = ids.toSet();
    if (targetIds.isEmpty) return;
    final changedLocal = _locallyDeletedBillIds.any(targetIds.contains);
    final changedCloud = _cloudDeletedBillIds.any(targetIds.contains);
    _locallyDeletedBillIds.removeAll(targetIds);
    _cloudDeletedBillIds.removeAll(targetIds);
    _sessionDeletedBillIds.removeAll(targetIds);
    if (changedLocal) {
      await _storage.saveDeletedBillIds(_locallyDeletedBillIds);
    }
    if (changedCloud) {
      await _storage.saveIdSet(_keyCloudDeletedBills, _cloudDeletedBillIds);
    }
  }

  Future<PendingBillModel> addPendingBill(PendingBillModel bill) async {
    await _clearPendingBillTombstones([bill.id]);

    _pendingBills.removeWhere((b) => b.id == bill.id);
    _pendingBills.insert(0, bill);
    _dirtyBillIds.add(bill.id);
    notifyListeners();

    try {
      await _storage.savePendingBills(_pendingBills);
      await _storage.saveIdSet(_keyDirtyBills, _dirtyBillIds);
    } catch (e) {
      debugPrint('Storage savePendingBills error: $e');
    }

    final prepared = await _supabase.offloadPendingBillPhotos(bill);
    if (prepared.allPhotos.join('|') != bill.allPhotos.join('|')) {
      final idx = _pendingBills.indexWhere((b) => b.id == bill.id);
      if (idx != -1) {
        _pendingBills[idx] = prepared;
        notifyListeners();
        try {
          await _storage.savePendingBills(_pendingBills);
        } catch (_) {}
      }
    }
    final ok = await _supabase.savePendingBill(prepared);
    if (ok) {
      _dirtyBillIds.remove(bill.id);
      await _storage.saveIdSet(_keyDirtyBills, _dirtyBillIds);
    }

    // Apply any available outlet advance credit onto newly added unpaid bills
    final appliedAdv = await _autoApplyOutletAdvanceToPendingBill(prepared);
    if (appliedAdv > 0.001) {
      final latestIdx = _pendingBills.indexWhere((b) => b.id == bill.id);
      if (latestIdx != -1) return _pendingBills[latestIdx];
    }

    return prepared;
  }

  Future<int> addPendingBillsBulk(List<PendingBillModel> newBills) async {
    if (newBills.isEmpty) return 0;

    // Filter duplicates by billNumber + shopName + businessName
    final toAdd = <PendingBillModel>[];
    for (final bill in newBills) {
      final exists = _pendingBills.any(
        (b) =>
            b.billNumber.trim().toLowerCase() ==
                bill.billNumber.trim().toLowerCase() &&
            b.shopName.trim().toLowerCase() ==
                bill.shopName.trim().toLowerCase() &&
            b.businessName.trim().toLowerCase() ==
                bill.businessName.trim().toLowerCase(),
      );
      if (!exists) {
        toAdd.add(bill);
      }
    }

    if (toAdd.isEmpty) return 0;

    final addedIds = toAdd.map((b) => b.id).toSet();
    _pendingBills.insertAll(0, toAdd);
    _locallyDeletedBillIds.removeAll(addedIds);
    _cloudDeletedBillIds.removeAll(addedIds);
    _sessionDeletedBillIds.removeAll(addedIds);
    _dirtyBillIds.addAll(addedIds);
    notifyListeners();

    try {
      await _storage.savePendingBills(_pendingBills);
      await _storage.saveDeletedBillIds(_locallyDeletedBillIds);
      await _storage.saveIdSet(_keyCloudDeletedBills, _cloudDeletedBillIds);
      await _storage.saveIdSet(_keyDirtyBills, _dirtyBillIds);
    } catch (e) {
      debugPrint('Storage savePendingBills bulk error: $e');
    }

    final ok = await _supabase.savePendingBillsBulk(toAdd);
    if (ok) {
      _dirtyBillIds.removeAll(addedIds);
      await _storage.saveIdSet(_keyDirtyBills, _dirtyBillIds);
    }

    for (final pb in toAdd) {
      await _autoApplyOutletAdvanceToPendingBill(pb);
    }

    return toAdd.length;
  }

  Future<void> updatePendingBill(PendingBillModel updatedBill) async {
    final idx = _pendingBills.indexWhere((b) => b.id == updatedBill.id);
    if (idx != -1) {
      final old = _pendingBills[idx];
      if (updatedBill.totalAmount != old.totalAmount || updatedBill.billNumber != old.billNumber ||
          updatedBill.shopId != old.shopId || updatedBill.businessName != old.businessName ||
          updatedBill.status == 'cancelled') _checkDeliveryLock(updatedBill.id);
      final previousPhotos = List<String>.from(_pendingBills[idx].allPhotos);
      _pendingBills[idx] = updatedBill;
      _dirtyBillIds.add(updatedBill.id);
      notifyListeners();
      try {
        await _storage.savePendingBills(_pendingBills);
        await _storage.saveIdSet(_keyDirtyBills, _dirtyBillIds);
      } catch (e) {
        debugPrint('Storage updatePendingBill error: $e');
      }
      final prepared = await _supabase.offloadPendingBillPhotos(updatedBill);
      final preparedIdx = _pendingBills.indexWhere(
        (b) => b.id == updatedBill.id,
      );
      if (preparedIdx != -1 &&
          prepared.allPhotos.join('|') != updatedBill.allPhotos.join('|')) {
        _pendingBills[preparedIdx] = prepared;
        notifyListeners();
        try {
          await _storage.savePendingBills(_pendingBills);
        } catch (_) {}
      }
      final ok = await _supabase.savePendingBill(prepared);
      if (ok) {
        _dirtyBillIds.remove(updatedBill.id);
        await _storage.saveIdSet(_keyDirtyBills, _dirtyBillIds);
      }
      final keptSet = prepared.allPhotos.map((e) => e.trim()).toSet();
      final removedPhotos = previousPhotos
          .where((oldUrl) => !keptSet.contains(oldUrl.trim()))
          .toList();
      if (removedPhotos.isNotEmpty) {
        await _deleteUnreferencedCloudPhotos(removedPhotos);
      }
    }
  }

  Future<void> deletePendingBill(
    String id, {
    bool detachSharedReceipts = false,
    bool deleteLinkedSalesBill = true,
  }) => _businessWrite(
    () => _deletePendingBillCore(
      id,
      detachSharedReceipts: detachSharedReceipts,
      deleteLinkedSalesBill: deleteLinkedSalesBill,
      skipAdvanceReconcile: false,
    ),
  );

  Future<void> _deletePendingBillCore(
    String id, {
    required bool detachSharedReceipts,
    required bool deleteLinkedSalesBill,
    required bool skipAdvanceReconcile,
  }) async {
    _requireInvoiceDeleteAccess();
    final idx = _pendingBills.indexWhere((b) => b.id == id);
    if (idx == -1) return;
    final pb = _pendingBills[idx];
    final plan = _planReceiptChangesForDeletedBill(
      pendingIds: {id.trim()},
      shopId: pb.shopId,
      businessName: pb.businessName,
      billNumber: pb.billNumber,
      billingType: pb.billingType,
      detachSharedReceipts: detachSharedReceipts,
    );
    final deletedCollIds = plan.collectionsToDelete.map((c) => c.id).toList();
    final updatedColls = plan.collectionsToUpdate;

    // 1. Mark pending bill as deleted FIRST (before unassignDispatch or any
    // async Supabase call) so realtime/re-sync cannot resurrect it.
    _dirtyBillIds.remove(id);
    _locallyDeletedBillIds.add(id);
    _cloudDeletedBillIds.add(id);
    _sessionDeletedBillIds.add(id);
    _pendingBills.removeAt(idx);

    if (getDispatchForBill(id) != null) {
      await unassignDispatch(id, updatePendingStatus: false);
    }

    final deletedPhotoUrls = <String?>[
      ...pb.allPhotos,
      for (final c in plan.collectionsToDelete) ...c.allPhotoSources,
      for (final c in plan.collectionsToDelete) c.photoUrl,
    ];

    for (final cid in deletedCollIds) {
      _dirtyCollectionIds.remove(cid);
      _locallyDeletedCollectionIds.add(cid);
      _collections.removeWhere((col) => col.id == cid);
    }
    for (final updated in updatedColls) {
      final cIdx = _collections.indexWhere((col) => col.id == updated.id);
      if (cIdx != -1) {
        _collections[cIdx] = updated;
        _dirtyCollectionIds.add(updated.id);
      }
    }

    _invalidateCaches();
    notifyListeners();

    // 2. Save pending bills, collections, dirty & deleted ID sets locally + vault
    try {
      await _storage.savePendingBills(_pendingBills);
      await _storage.saveIdSet(_keyDirtyBills, _dirtyBillIds);
      await _storage.saveDeletedBillIds(_locallyDeletedBillIds);
      await _storage.saveIdSet(_keyCloudDeletedBills, _cloudDeletedBillIds);
      if (deletedCollIds.isNotEmpty || updatedColls.isNotEmpty) {
        await _storage.saveCollections(_collections);
        await _storage.saveIdSet(_keyDirtyCollections, _dirtyCollectionIds);
        if (deletedCollIds.isNotEmpty) {
          await _storage.saveDeletedCollectionIds(
            _locallyDeletedCollectionIds,
          );
        }
      }
      await _storage.flushDesktopVaultNow();
    } catch (e) {
      debugPrint('Storage deletePendingBill error: $e');
    }

    // 3. Delete/update receipts & pending bill in Supabase + publish tombstone
    if (deletedCollIds.isNotEmpty) {
      if (await _supabase.deleteCollectionsBulk(deletedCollIds)) {
        _locallyDeletedCollectionIds.removeAll(deletedCollIds);
        await _storage.saveDeletedCollectionIds(_locallyDeletedCollectionIds);
      }
    }
    if (updatedColls.isNotEmpty &&
        await _supabase.saveCollectionsBulk(updatedColls)) {
      await _clearDirty(
        _dirtyCollectionIds,
        _keyDirtyCollections,
        updatedColls.map((c) => c.id),
      );
    }
    if (await _supabase.deletePendingBill(id)) {
      _locallyDeletedBillIds.remove(id);
      await _storage.saveDeletedBillIds(_locallyDeletedBillIds);
      await _supabase.saveDeletedPendingBillTombstones(
        _cloudDeletedBillIds.toList(),
      );
    }

    if (deleteLinkedSalesBill) {
      final normBill = _normDeleteKey(pb.billNumber);
      final normFirm = _normDeleteKey(pb.businessName);
      final normShop = _normDeleteKey(pb.shopId);
      final linkedSalesIds = _salesBills
          .where(
            (sb) =>
                sb.pendingBillId.trim() == id.trim() ||
                (id.startsWith('pb_sb_') &&
                    _normDeleteKey(sb.billNumber) == normBill &&
                    _normDeleteKey(sb.firm) == normFirm &&
                    sb.billingType == pb.billingType &&
                    (normShop.isEmpty ||
                        _normDeleteKey(sb.shopId) == normShop)),
          )
          .map((sb) => sb.id)
          .toList();
      for (final sbId in linkedSalesIds) {
        await _deleteSalesBillCore(
          sbId,
          reverseStock: true,
          detachSharedReceipts: detachSharedReceipts,
          cascadePendingBills: false,
          skipAdvanceReconcile: true,
        );
      }
    }

    await _deleteUnreferencedCloudPhotos(deletedPhotoUrls);
    if (!skipAdvanceReconcile) {
      await _reconcileOutletAdvanceDeductions();
    }
  }

  // --- Outlet Advance Balance & Auto-Deduction Helpers ---
  static bool _matchesFirmName(String a, String? b) {
    final normB = b?.trim().toLowerCase() ?? '';
    if (normB.isEmpty || normB == 'all') return true;
    return a.trim().toLowerCase() == normB;
  }

  /// Total advance credited from overpayments by [shopId] (and optional [firm]).
  double getOutletAdvanceCredited(String shopId, {String? firm, BillingType? billingType}) {
    final targetShop = shopId.trim().toLowerCase();
    if (targetShop.isEmpty) return 0.0;
    var sum = 0.0;
    for (final c in _collections) {
      if (c.isBounced || c.advanceCredited <= 0.0001) continue;
      if (billingType != null && c.billingType != billingType) continue;
      if (c.shopId.trim().toLowerCase() != targetShop) continue;
      if (!_matchesFirmName(c.businessName, firm)) continue;
      sum += c.advanceCredited;
    }
    return (sum * 100).round() / 100.0;
  }

  /// Total pre-existing advance already deducted against bills of [shopId].
  double getOutletAdvanceDeducted(String shopId, {String? firm, BillingType? billingType}) {
    final targetShop = shopId.trim().toLowerCase();
    if (targetShop.isEmpty) return 0.0;
    var sum = 0.0;
    for (final d in _outletAdvanceDeductions) {
      if (d.isCancelled || d.amount <= 0.0001) continue;
      if (billingType != null && d.billingType != billingType) continue;
      if (d.shopId.trim().toLowerCase() != targetShop) continue;
      if (!_matchesFirmName(d.firm, firm)) continue;
      sum += d.amount;
    }
    return (sum * 100).round() / 100.0;
  }

  /// Remaining unconsumed advance balance available to auto-deduct from the
  /// next bill for [shopId] in [firm].
  double getAvailableAdvanceForShop(String shopId, {String? firm, BillingType? billingType}) {
    final avail =
        getOutletAdvanceCredited(shopId, firm: firm, billingType: billingType) -
        getOutletAdvanceDeducted(shopId, firm: firm, billingType: billingType);
    return avail > 0.005 ? (avail * 100).round() / 100.0 : 0.0;
  }

  /// Previous unpaid pending bills for the same shop & firm prior to [bill],
  /// shown as a compact reminder on printed / previewed Tax Invoices.
  List<({String billNumber, double balanceDue})>
  getPreviousDueBillsForSalesBill(SalesBillModel bill) {
    final cleanShopId = bill.shopId.trim().toLowerCase();
    final cleanShopName = bill.shopName.trim().toLowerCase();
    final cleanFirm = bill.firm.trim().toLowerCase();
    final cleanSelfNumber = bill.billNumber.trim().toLowerCase();
    final billDay = DateTime(
      bill.billDate.year,
      bill.billDate.month,
      bill.billDate.day,
    );

    final matches = <PendingBillModel>[];
    for (final pb in _pendingBills) {
      if (pb.status.trim().toLowerCase() == 'cancelled') continue;
      if (pb.id == bill.pendingBillId) continue;
      if (pb.billNumber.trim().toLowerCase() == cleanSelfNumber) continue;
      if (pb.businessName.trim().toLowerCase() != cleanFirm) continue;
      if (pb.billingType != bill.billingType) continue;
      final shopMatches = cleanShopId.isNotEmpty
          ? pb.shopId.trim().toLowerCase() == cleanShopId
          : pb.shopName.trim().toLowerCase() == cleanShopName;
      if (!shopMatches) continue;
      if (pb.isPaid || pb.balanceDue <= 0.50) continue;

      final pbDay = DateTime(
        pb.invoiceDate.year,
        pb.invoiceDate.month,
        pb.invoiceDate.day,
      );
      if (pbDay.isAfter(billDay)) continue;
      // Include bills already in collection (!isBillAwaitingDelivery) OR bills
      // from an earlier calendar date so newly batched same-day bills don't
      // prematurely show each other as "previous due".
      final isPriorBill =
          !isBillAwaitingDelivery(pb) || pbDay.isBefore(billDay);
      if (!isPriorBill) continue;
      matches.add(pb);
    }

    matches.sort((a, b) => a.invoiceDate.compareTo(b.invoiceDate));
    return [
      for (final pb in matches)
        (
          billNumber: pb.billNumber,
          balanceDue: (pb.balanceDue * 100).round() / 100.0,
        ),
    ];
  }

  Future<double> _autoApplyOutletAdvanceToPendingBill(
    PendingBillModel bill,
  ) async {
    final current = getPendingBillById(bill.id) ?? bill;
    if (current.status.trim().toLowerCase() == 'cancelled' ||
        current.isPaid ||
        current.balanceDue <= 0.005 ||
        current.shopId.trim().isEmpty) {
      return 0.0;
    }
    if (_outletAdvanceDeductions.any(
      (d) => !d.isCancelled && d.pendingBillId == current.id,
    )) {
      return 0.0;
    }
    final available = getAvailableAdvanceForShop(
      current.shopId,
      firm: current.businessName,
      billingType: current.billingType,
    );
    if (available <= 0.005) return 0.0;

    final rawApplied = available < current.balanceDue
        ? available
        : current.balanceDue;
    final applied = (rawApplied * 100).round() / 100.0;
    if (applied <= 0.005) return 0.0;

    final deduction = OutletAdvanceDeduction(
      billingType: current.billingType,
      id: 'adv_${_uuid.v4()}',
      firm: current.businessName,
      shopId: current.shopId,
      shopName: current.shopName,
      pendingBillId: current.id,
      billNumber: current.billNumber,
      amount: applied,
      createdAt: DateTime.now(),
    );
    _outletAdvanceDeductions.add(deduction);
    _dirtyAdvanceDeductionsFlag = true;
    await _storage.saveOutletAdvanceDeductions(_outletAdvanceDeductions);
    await _storage.saveBoolFlag(_keyDirtyAdvanceDeductionsFlag, true);
    notifyListeners();

    if (await _supabase.saveOutletAdvanceDeductions(_outletAdvanceDeductions)) {
      _dirtyAdvanceDeductionsFlag = false;
      await _storage.saveBoolFlag(_keyDirtyAdvanceDeductionsFlag, false);
    }
    return applied;
  }

  Future<void> _reconcileOutletAdvanceDeductions({
    bool pushToCloud = true,
  }) async {
    if (_outletAdvanceDeductions.isEmpty) return;
    bool changed = false;
    final billsById = {for (final pb in _pendingBills) pb.id: pb};

    // 1. Remove/cancel deductions on deleted or cancelled bills and clamp if bill shrank.
    for (int i = 0; i < _outletAdvanceDeductions.length; i++) {
      final d = _outletAdvanceDeductions[i];
      if (d.isCancelled) continue;
      final pb = billsById[d.pendingBillId];
      if (pb == null || pb.status.trim().toLowerCase() == 'cancelled' || pb.billingType != d.billingType) {
        _outletAdvanceDeductions[i] = d.copyWith(isCancelled: true);
        changed = true;
        continue;
      }
      final maxForBill =
          (pb.totalAmount - pb.creditAdjustment - pb.discountAdjustment - pb.collectedAmount)
              .clamp(0.0, double.infinity);
      if (d.amount > maxForBill + 0.005) {
        final nextAmt = (maxForBill * 100).round() / 100.0;
        _outletAdvanceDeductions[i] = nextAmt <= 0.005
            ? d.copyWith(isCancelled: true, amount: 0.0)
            : d.copyWith(amount: nextAmt);
        changed = true;
      }
    }

    // 2. Ensure deducted <= credited per (shopId, firm); trim newest first if advance receipt was deleted/bounced.
    final groups = <String, List<int>>{};
    for (int i = 0; i < _outletAdvanceDeductions.length; i++) {
      final d = _outletAdvanceDeductions[i];
      if (d.isCancelled || d.amount <= 0.005) continue;
      final key =
          '${d.shopId.trim().toLowerCase()}\u0000${d.firm.trim().toLowerCase()}\u0000${d.billingType.name}';
      groups.putIfAbsent(key, () => []).add(i);
    }
    for (final indices in groups.values) {
      final sample = _outletAdvanceDeductions[indices.first];
      final creditedPaise =
          (getOutletAdvanceCredited(sample.shopId, firm: sample.firm, billingType: sample.billingType) * 100)
              .round();
      var totalDeductedPaise = indices.fold<int>(
        0,
        (s, idx) => s + (_outletAdvanceDeductions[idx].amount * 100).round(),
      );
      if (totalDeductedPaise <= creditedPaise) continue;

      indices.sort(
        (a, b) => _outletAdvanceDeductions[b].createdAt.compareTo(
          _outletAdvanceDeductions[a].createdAt,
        ),
      );
      var excessPaise = totalDeductedPaise - creditedPaise;
      for (final idx in indices) {
        if (excessPaise <= 0) break;
        final cur = _outletAdvanceDeductions[idx];
        final curPaise = (cur.amount * 100).round();
        if (curPaise <= excessPaise) {
          _outletAdvanceDeductions[idx] = cur.copyWith(
            isCancelled: true,
            amount: 0.0,
          );
          excessPaise -= curPaise;
        } else {
          final remPaise = curPaise - excessPaise;
          _outletAdvanceDeductions[idx] = cur.copyWith(
            amount: remPaise / 100.0,
          );
          excessPaise = 0;
        }
        changed = true;
      }
    }

    if (!changed) return;
    _dirtyAdvanceDeductionsFlag = true;
    await _storage.saveOutletAdvanceDeductions(_outletAdvanceDeductions);
    await _storage.saveBoolFlag(_keyDirtyAdvanceDeductionsFlag, true);
    notifyListeners();
    if (pushToCloud &&
        await _supabase.saveOutletAdvanceDeductions(
          _outletAdvanceDeductions,
        )) {
      _dirtyAdvanceDeductionsFlag = false;
      await _storage.saveBoolFlag(_keyDirtyAdvanceDeductionsFlag, false);
    }
  }

  Future<void> syncPendingBillsFromCloud() async {
    await syncAllWithCloud(notify: true);
  }

  @override
  void dispose() {
    _disposed = true;
    _saveSyncTimer?.cancel();
    _catalogRetryTimer?.cancel();
    final interrupted = _syncReadInterrupted;
    if (interrupted != null && !interrupted.isCompleted) interrupted.complete();
    _autoSyncTimer?.cancel();
    _dispatchExpiryTimer?.cancel();
    _dispatchExpiryTimer = null;
    _realtimeDebounceTimer?.cancel();
    _realtimeChannel?.unsubscribe();
    _realtimeChannel = null;
    _realtimeConnected = false;
    _pendingBillsSubscription?.cancel();
    _collectionsSubscription?.cancel();
    _shopsSubscription?.cancel();
    _routesSubscription?.cancel();
    super.dispose();
  }

  List<PendingBillModel> getPendingBillsForRoute(
    String routeId, {
    String? businessName,
  }) {
    return _pendingBills.where((b) {
      if (b.status.trim().toLowerCase() == 'cancelled') return false;
      if (isBillAwaitingDelivery(b)) return false;
      if (b.routeId != routeId) return false;
      if (businessName != null &&
          businessName.isNotEmpty &&
          businessName != 'All') {
        if (b.businessName != businessName) return false;
      }
      return !b.isPaid;
    }).toList()..sort((a, b) => b.invoiceDate.compareTo(a.invoiceDate));
  }

  PendingBillModel? getPendingBillById(String id) {
    try {
      return _pendingBills.firstWhere((b) => b.id == id);
    } catch (_) {
      return null;
    }
  }

  void _requireJournalAccess() {
    if (_currentUser != null && !_currentUser!.canAccessBillingErp) {
      throw StateError('Only office staff can post accounting vouchers.');
    }
  }

  static int _journalPaise(double value, {bool allowZero = false}) {
    if (!value.isFinite || value < 0 || (!allowZero && value == 0) ||
        (value * 100 - (value * 100).round()).abs() > 0.0001) {
      throw ArgumentError('Enter a valid amount with at most two decimals.');
    }
    return (value * 100).round();
  }

  /// F6: the bank belongs to this firm. Unallocated money stays On Account.
  Future<CollectionModel> recordAccountingReceipt({
    required String receiptId, required String firm, required String shopId,
    required double amount, required PaymentMode mode, required String bankLedger,
    required DateTime date, required Map<String, double> allocations,
    BillingType billingType = BillingType.withGst,
    String reference = '', String narration = '',
    String? chequeNumber, DateTime? chequeDate,
  }) => _businessWrite(() async {
    _requireJournalAccess();
    final existing = _collections.where((c) => c.id == receiptId).firstOrNull;
    if (existing != null) return existing;
    if (![OrderCatalogService.purva, OrderCatalogService.manas].contains(firm) ||
        receiptId.trim().isEmpty || bankLedger.trim().isEmpty) {
      throw ArgumentError('Select the receiving firm and Cash / Bank ledger.');
    }
    if ((mode == PaymentMode.cash && bankLedger != 'Cash') ||
        (mode != PaymentMode.cash && !paymentBanksForFirm(firm, mode).contains(bankLedger))) {
      throw ArgumentError('Select a receiving account belonging to $firm.');
    }
    final shop = getShopById(shopId);
    if (shop == null) throw StateError('Select an existing outlet.');
    final total = _journalPaise(amount);
    var applied = 0;
    for (final entry in allocations.entries) {
      final bill = getPendingBillById(entry.key);
      if (bill == null || bill.businessName != firm || bill.shopId != shopId ||
          bill.billingType != billingType) {
        throw StateError('Receipt bills must belong to the selected firm, outlet and billing type.');
      }
      applied += _journalPaise(entry.value);
    }
    if (applied > total) throw StateError('Bill allocation exceeds the receipt.');
    if (mode == PaymentMode.cheque &&
        ((chequeNumber?.trim().isEmpty ?? true) || chequeDate == null)) {
      throw ArgumentError('Enter the cheque number and cheque date.');
    }
    CollectionModel receipt;
    if (allocations.isNotEmpty) {
      receipt = await recordPaymentForBills(allocations: allocations,
        amount: amount, paymentMode: mode, collectionDate: date,
        receiptId: receiptId, advanceCredited: (total - applied) / 100,
        bankName: bankLedger, referenceNumber: reference, remarks: narration,
        chequeNumber: chequeNumber, chequeDate: chequeDate);
      receipt = receipt.copyWith(isAccountingReceipt: true, isConsolidatedCash: false, bankName: bankLedger);
      _collections[_collections.indexWhere((c) => c.id == receiptId)] = receipt;
    } else {
      receipt = CollectionModel(id: receiptId, businessName: firm,
        shopId: shop.id, shopName: shop.name, routeId: shop.routeId,
        routeName: shop.routeName, billNumber: '', billAmount: 0,
        collectedAmount: amount, advanceCredited: amount, billingType: billingType,
        paymentMode: mode, bankName: bankLedger, referenceNumber: reference,
        remarks: [narration, if (chequeDate != null) 'Cheque Date: ${DateFormat('dd MMM yyyy').format(chequeDate)}'].where((s) => s.isNotEmpty).join(' | '),
        chequeNumber: chequeNumber,
        receiptStatus: mode == PaymentMode.cheque ? 'awaiting_clearance' : 'received',
        salesmanName: _salesmanName, collectedAt: date, billDate: date,
        balanceRemaining: 0, isAccountingReceipt: true);
      await addCollection(receipt, syncPendingBill: false, sendAutoWhatsApp: false);
    }
    await _storage.saveCollections(_collections);
    await _markDirty(_dirtyCollectionIds, _keyDirtyCollections, [receiptId]);
    return receipt;
  });

  double availableForInterFirmJournal(CollectionModel receipt) {
    if (receipt.isBounced || receipt.isAwaitingClearance ||
        ![OrderCatalogService.purva, OrderCatalogService.manas].contains(receipt.businessName)) return 0;
    return receipt.advanceCredited.clamp(0.0, getAvailableAdvanceForShop(
      receipt.shopId, firm: receipt.businessName, billingType: receipt.billingType));
  }

  /// F7: debit the source outlet / credit the other firm; mirror that entry
  /// in the other firm's books against exact bills. The original receipt,
  /// both journal sides, and bill balances share one durable local commit.
  Future<CollectionModel> postInterFirmJournal({
    required String receiptId, required String journalId,
    required String targetFirm, required DateTime date,
    required Map<String, double> allocations, required String narration,
  }) => _businessWrite(() async {
    _requireJournalAccess();
    final index = _collections.indexWhere((c) => c.id == receiptId);
    if (index < 0) throw StateError('Receipt no longer exists.');
    final source = _collections[index];
    if (source.interFirmJournals.any((j) => j.id == journalId)) return source;
    if (_collections.any((c) => c.interFirmJournals.any((j) => j.id == journalId))) {
      throw StateError('Journal reference is already used.');
    }
    if (journalId.trim().isEmpty || allocations.isEmpty || narration.trim().isEmpty) {
      throw ArgumentError('Select bills and enter a narration.');
    }
    if (![OrderCatalogService.purva, OrderCatalogService.manas].contains(targetFirm) ||
        targetFirm == source.businessName) throw ArgumentError('Select the other firm.');
    if (source.isBounced || source.isAwaitingClearance) {
      throw StateError('The receipt must be received or its cheque cleared first.');
    }
    int day(DateTime d) => d.year * 10000 + d.month * 100 + d.day;
    if (day(date) < day(source.collectedAt)) throw ArgumentError('JV date cannot precede the receipt date.');
    var total = 0;
    final rows = <BillPaymentAllocation>[];
    for (final e in allocations.entries) {
      final bill = getPendingBillById(e.key);
      if (bill == null || bill.shopId != source.shopId || bill.businessName != targetFirm ||
          bill.status == 'cancelled' || bill.isPaid) {
        throw StateError('Select pending bills of the same outlet in the other firm.');
      }
      final amount = _journalPaise(e.value);
      if (amount > (bill.balanceDue * 100).round()) throw StateError('Allocation exceeds due for ${bill.billNumber}.');
      if (day(date) < day(bill.invoiceDate)) throw ArgumentError('JV date cannot precede the selected bill date.');
      total += amount;
      rows.add(BillPaymentAllocation(journalId: journalId, pendingBillId: bill.id,
        businessName: bill.businessName, billingType: bill.billingType,
        billNumber: bill.billNumber, billAmount: bill.totalAmount,
        amount: amount / 100, balanceRemaining: ((bill.balanceDue * 100).round() - amount) / 100,
        billDate: bill.invoiceDate));
    }
    if (total > (availableForInterFirmJournal(source) * 100).round()) {
      throw StateError('JV exceeds the unused On Account balance of this receipt.');
    }
    final original = <BillPaymentAllocation>[...source.billAllocations];
    if (original.isEmpty && source.billNumber.isNotEmpty) {
      final bill = _pendingBills.where((b) => b.billNumber == source.billNumber &&
        b.shopId == source.shopId && b.businessName == source.businessName &&
        b.billingType == source.billingType).firstOrNull;
      if (bill == null) throw StateError('Original receipt bill is missing.');
      original.add(BillPaymentAllocation(pendingBillId: bill.id,
        billNumber: bill.billNumber, businessName: bill.businessName,
        billingType: bill.billingType, billAmount: bill.totalAmount,
        amount: source.billAppliedCashAmount, discountAmount: source.discountAmount,
        balanceRemaining: bill.balanceDue, billDate: bill.invoiceDate));
    }
    final number = 'JV-${DateFormat('yyyyMMdd').format(date)}-${journalId.replaceAll('-', '')}';
    final journal = InterFirmJournal(id: journalId, number: number,
      targetFirm: targetFirm, date: date, amount: total / 100,
      narration: narration.trim(), createdBy: _currentUser?.plainName ?? _salesmanName);
    final all = [...original, ...rows];
    final updated = source.copyWith(isAccountingReceipt: true, isConsolidatedCash: false,
      advanceCredited: ((source.advanceCredited * 100).round() - total) / 100,
      billAllocations: all, interFirmJournals: [...source.interFirmJournals, journal],
      billNumber: all.map((a) => a.billNumber).toSet().join(', '),
      billAmount: {for (final a in all) a.pendingBillId: a.billAmount}.values.fold<double>(0, (s, a) => s + a),
      balanceRemaining: {for (final a in all) a.pendingBillId: a.balanceRemaining}.values.fold<double>(0, (s, a) => s + a));
    _collections[index] = updated;
    for (final row in rows) {
      final bill = getPendingBillById(row.pendingBillId)!;
      await updatePendingBill(bill.copyWith(collectedAmount: bill.collectedAmount + row.amount,
        status: row.balanceRemaining <= 0.50 ? 'paid' : 'partial'));
      if (row.balanceRemaining <= 0.50 && getDispatchForBill(bill.id) != null) {
        await _updateDispatchStatus(bill.id, 'delivered_paid');
      }
    }
    await _storage.saveCollections(_collections);
    await _markDirty(_dirtyCollectionIds, _keyDirtyCollections, [receiptId]);
    return updated;
  });

  /// One receipt, one set of payment details, exact allocations to live bills.
  /// Validation runs inside the same local transaction as all balance changes.
  Future<CollectionModel> recordPaymentForBills({
    required Map<String, double> allocations,
    required double amount,
    required PaymentMode paymentMode,
    required DateTime collectionDate,
    required String receiptId,
    String? receivingFirm,
    double advanceCredited = 0.0,
    Map<String, double> billDiscounts = const {},
    String? chequeNumber,
    String? bankName,
    String? referenceNumber,
    DateTime? chequeDate,
    String? chequePhotoBase64,
    String? remarks,
    Map<int, int>? cashDenominations,
    Map<int, int>? cashReturnedDenominations,
  }) => _businessWrite(() async {
    // A retry of the same Save operation cannot duplicate the payment.
    for (final receipt in _collections) {
      if (receipt.id == receiptId) return receipt;
    }
    int paise(double value) {
      if (!value.isFinite ||
          value <= 0 ||
          (value * 100 - (value * 100).round()).abs() > 0.0001) {
        throw ArgumentError(
          'Enter a positive amount with at most two decimals.',
        );
      }
      return (value * 100).round();
    }

    int nonNegativePaise(double value) {
      if (!value.isFinite ||
          value < 0 ||
          (value * 100 - (value * 100).round()).abs() > 0.0001) {
        throw ArgumentError(
          'Enter a non-negative amount with at most two decimals.',
        );
      }
      return (value * 100).round();
    }

    if (receiptId.trim().isEmpty || allocations.isEmpty) {
      throw ArgumentError('Select at least one bill.');
    }
    final automated = receivingFirm != null;
    final consolidatedCash = paymentMode == PaymentMode.cash && !automated;
    if (automated && (![OrderCatalogService.purva, OrderCatalogService.manas].contains(receivingFirm) ||
        (paymentMode != PaymentMode.cash && !paymentBanksForFirm(receivingFirm, paymentMode).contains(bankName)))) {
      throw ArgumentError('Select the firm and account that actually received the payment.');
    }
    final autoJournalId = 'auto-$receiptId';
    final totalPaise = paise(amount);
    final advancePaise = nonNegativePaise(advanceCredited);
    final bills = <PendingBillModel>[];
    final breakdown = <BillPaymentAllocation>[];
    var allocatedPaise = 0;
    var totalDiscountPaise = 0;
    for (final entry in allocations.entries) {
      final bill = getPendingBillById(entry.key);
      if (bill == null ||
          bill.status == 'cancelled' ||
          bill.isPaid ||
          (_requiresAssignedRouteScope && !_canViewRoute(bill.routeId) &&
              !(_currentUser?.isDriver == true &&
                getDispatchForBill(bill.id)?.includesDriver(_currentUser!.id) == true &&
                getDispatchForBill(bill.id)?.isActiveForDriver == true))) {
        throw StateError(
          'A selected bill is no longer available. Refresh the bills.',
        );
      }
      if (bills.isNotEmpty && bill.shopId != bills.first.shopId) {
        throw ArgumentError('Select bills from the same outlet.');
      }
      if ((automated || consolidatedCash) && ![OrderCatalogService.purva, OrderCatalogService.manas].contains(bill.businessName)) {
        throw ArgumentError('Automatic accounting supports Purva and Manas bills.');
      }
      if ((automated || consolidatedCash) && DateTime(collectionDate.year, collectionDate.month, collectionDate.day)
          .isBefore(DateTime(bill.invoiceDate.year, bill.invoiceDate.month, bill.invoiceDate.day))) {
        throw ArgumentError('Payment date cannot precede the bill date.');
      }
      final value = paise(entry.value);
      final discPaise = nonNegativePaise(billDiscounts[entry.key] ?? 0.0);
      final due = (bill.balanceDue * 100).round();
      if (value + discPaise > due) {
        throw StateError(
          'Bill ${bill.billNumber} now has only ₹${bill.balanceDue.toStringAsFixed(2)} due.',
        );
      }
      allocatedPaise += value;
      totalDiscountPaise += discPaise;
      bills.add(bill);
      breakdown.add(
        BillPaymentAllocation(
          journalId: automated && bill.businessName != receivingFirm ? autoJournalId : null,
          billingType: bill.billingType,
          pendingBillId: bill.id,
          businessName: bill.businessName,
          billNumber: bill.billNumber,
          billAmount: bill.totalAmount,
          amount: value / 100,
          discountAmount: discPaise / 100,
          balanceRemaining: (due - value - discPaise) / 100,
          billDate: bill.invoiceDate,
        ),
      );
    }
    for (final extraKey in billDiscounts.keys) {
      if (!allocations.containsKey(extraKey)) {
        nonNegativePaise(billDiscounts[extraKey] ?? 0.0);
      }
    }
    if (allocatedPaise + advancePaise != totalPaise) {
      throw ArgumentError('Bill allocations must equal the payment total.');
    }
    if (paymentMode == PaymentMode.cheque &&
        ((chequeNumber?.trim().isEmpty ?? true) ||
            (bankName?.trim().isEmpty ?? true) ||
            chequeDate == null)) {
      throw ArgumentError('Enter the cheque number, bank and cheque date.');
    }
    if (paymentMode == PaymentMode.cash &&
        ((cashDenominations != null && cashDenominations.isNotEmpty) ||
            (cashReturnedDenominations != null &&
                cashReturnedDenominations.isNotEmpty))) {
      final receivedPaise =
          (cashDenominations ?? const {}).entries
              .fold<int>(0, (s, e) => s + e.key * e.value) *
          100;
      final returnedPaise =
          (cashReturnedDenominations ?? const {}).entries
              .fold<int>(0, (s, e) => s + e.key * e.value) *
          100;
      if (returnedPaise > receivedPaise) {
        throw ArgumentError('Return given cannot exceed cash received.');
      }
      if (receivedPaise - returnedPaise != totalPaise) {
        throw ArgumentError('The cash count must equal the payment total.');
      }
    }
    final first = bills.first;
    if (advancePaise > 0 && (bills.map((b) => b.billingType).toSet().length > 1 ||
        (!automated && bills.map((b) => b.businessName).toSet().length > 1))) {
      throw ArgumentError('Record advance against bills of one firm and billing type.');
    }
    final note = [
      if (remarks?.trim().isNotEmpty ?? false) remarks!.trim(),
      if (paymentMode == PaymentMode.cheque && chequeDate != null)
        'Cheque Date: ${DateFormat('dd MMM yyyy').format(chequeDate)}',
    ].join(' | ');
    final otherRows = breakdown.where((a) => a.journalId != null).toList();
    final journals = <InterFirmJournal>[
      if (otherRows.isNotEmpty)
        InterFirmJournal(id: autoJournalId, number: 'AUTO-$receiptId',
          targetFirm: otherRows.first.businessName!, date: collectionDate,
          amount: otherRows.fold<double>(0, (s, a) => s + a.amount),
          narration: 'Automatic allocation: payment received in $receivingFirm for ${first.shopName}',
          createdBy: _currentUser?.plainName ?? _salesmanName),
    ];
    final receipt = CollectionModel(
      isAccountingReceipt: automated,
      isConsolidatedCash: consolidatedCash,
      interFirmJournals: journals,
      billingType: first.billingType,
      id: receiptId,
      businessName: receivingFirm ?? bills.map((b) => b.businessName).toSet().join(' / '),
      shopId: first.shopId,
      shopName: first.shopName,
      routeId: first.routeId,
      routeName: first.routeName,
      billNumber: breakdown.map((a) => a.billNumber).join(', '),
      billAmount: bills.fold<double>(0, (s, b) => s + b.totalAmount),
      collectedAmount: amount,
      discountAmount: totalDiscountPaise / 100,
      advanceCredited: advancePaise / 100,
      balanceRemaining: breakdown.fold<double>(
        0,
        (s, a) => s + a.balanceRemaining,
      ),
      billAllocations: breakdown,
      paymentMode: paymentMode,
      receiptStatus: paymentMode == PaymentMode.cheque
          ? 'awaiting_clearance'
          : 'received',
      chequeNumber: paymentMode == PaymentMode.cheque
          ? chequeNumber?.trim()
          : null,
      bankName: paymentMode == PaymentMode.cash ? null : bankName?.trim(),
      referenceNumber: referenceNumber?.trim(),
      remarks: note.isEmpty ? null : note,
      cashDenominations: paymentMode == PaymentMode.cash
          ? cashDenominations
          : null,
      cashReturnedDenominations: paymentMode == PaymentMode.cash
          ? cashReturnedDenominations
          : null,
      photosBase64:
          paymentMode == PaymentMode.cheque && chequePhotoBase64 != null
          ? [chequePhotoBase64]
          : const [],
      salesmanName: _salesmanName,
      collectedAt: collectionDate,
      billDate: first.invoiceDate,
    );
    await addCollection(
      receipt,
      syncPendingBill: false,
      sendAutoWhatsApp: false,
    );
    for (var i = 0; i < bills.length; i++) {
      final bill = bills[i];
      final allocation = breakdown[i];
      final paid = allocation.balanceRemaining <= 0.50;
      await updatePendingBill(
        bill.copyWith(
          collectedAmount: bill.collectedAmount + allocation.amount,
          discountAdjustment:
              bill.discountAdjustment + allocation.discountAmount,
          status: paid ? 'paid' : 'partial',
          // Retain invoice proof while a cheque is awaiting clearance.
          clearPhoto: paid && paymentMode != PaymentMode.cheque,
        ),
      );
      if (paid && getDispatchForBill(bill.id) != null) {
        await _updateDispatchStatus(bill.id, 'delivered_paid');
      }
    }
    return receipt;
  });

  /// Records a split multi-mode payment (e.g. Cash + UPI + Bank + Cheque)
  /// across one or more bills in a single atomic transaction.
  Future<List<CollectionModel>> recordMultiModePaymentForBills({
    required Map<String, double> allocations,
    required List<
      ({
        PaymentMode mode,
        double amount,
        String? bankName,
        String? referenceNumber,
        String? chequeNumber,
        DateTime? chequeDate,
        String? chequePhotoBase64,
        Map<int, int>? cashDenominations,
        Map<int, int>? cashReturnedDenominations,
      })
    >
    legs,
    required DateTime collectionDate,
    required String baseReceiptId,
    String? receivingFirm,
    double advanceCredited = 0.0,
    Map<String, double> billDiscounts = const {},
    String? remarks,
  }) => _businessWrite(() async {
    final activeLegs = legs.where((l) => l.amount > 0.005).toList();
    if (activeLegs.isEmpty) {
      throw ArgumentError('Enter at least one positive payment amount.');
    }
    if (activeLegs.length == 1) {
      final only = activeLegs.first;
      final single = await recordPaymentForBills(
        allocations: allocations,
        amount: only.amount,
        paymentMode: only.mode,
        collectionDate: collectionDate,
        receiptId: baseReceiptId,
        receivingFirm: receivingFirm,
        advanceCredited: advanceCredited,
        billDiscounts: billDiscounts,
        chequeNumber: only.chequeNumber,
        bankName: only.bankName,
        referenceNumber: only.referenceNumber,
        chequeDate: only.chequeDate,
        chequePhotoBase64: only.chequePhotoBase64,
        remarks: remarks,
        cashDenominations: only.cashDenominations,
        cashReturnedDenominations: only.cashReturnedDenominations,
      );
      return [single];
    }

    int nonNegativePaise(double v) {
      if (!v.isFinite ||
          v < 0 ||
          (v * 100 - (v * 100).round()).abs() > 0.0001) {
        throw ArgumentError('Enter valid amounts with at most two decimals.');
      }
      return (v * 100).round();
    }

    final remainingBillPaise = <String, int>{
      for (final e in allocations.entries)
        if (nonNegativePaise(e.value) > 0) e.key: nonNegativePaise(e.value),
    };
    final remainingDiscPaise = <String, int>{
      for (final e in billDiscounts.entries)
        if (nonNegativePaise(e.value) > 0) e.key: nonNegativePaise(e.value),
    };
    var remainingAdvancePaise = nonNegativePaise(advanceCredited);
    final totalBillPaise = remainingBillPaise.values.fold<int>(
      0,
      (s, v) => s + v,
    );
    final totalLegsPaise = activeLegs.fold<int>(
      0,
      (s, l) => s + nonNegativePaise(l.amount),
    );
    if (totalBillPaise <= 0 ||
        totalBillPaise + remainingAdvancePaise != totalLegsPaise) {
      throw ArgumentError(
        'Combined payment modes must equal the bill allocations plus advance.',
      );
    }

    // Reserve at least 1 paisa of bills for trailing legs when advance > 0
    // exceeds the last leg's share so every leg holds a valid bill allocation.
    final legBillBudgets = List<int>.filled(activeLegs.length, 0);
    if (remainingAdvancePaise == 0) {
      for (var i = 0; i < activeLegs.length; i++) {
        legBillBudgets[i] = nonNegativePaise(activeLegs[i].amount);
      }
    } else {
      var assignedBills = 0;
      for (var i = 0; i < activeLegs.length - 1; i++) {
        final legTotal = nonNegativePaise(activeLegs[i].amount);
        final proportional = (legTotal * totalBillPaise) ~/ totalLegsPaise;
        final clamped = proportional.clamp(
          1,
          totalBillPaise - assignedBills - (activeLegs.length - 1 - i),
        );
        legBillBudgets[i] = clamped;
        assignedBills += clamped;
      }
      legBillBudgets[activeLegs.length - 1] = totalBillPaise - assignedBills;
    }

    final billKeys = remainingBillPaise.keys.toList();
    var billIdx = 0;
    final receipts = <CollectionModel>[];

    for (var i = 0; i < activeLegs.length; i++) {
      final leg = activeLegs[i];
      final legTotalPaise = nonNegativePaise(leg.amount);
      var billBudget = legBillBudgets[i];
      final legAdvancePaise = legTotalPaise - billBudget;
      if (legAdvancePaise < 0) {
        throw ArgumentError('Invalid split payment allocation.');
      }
      final legAlloc = <String, double>{};
      final legDisc = <String, double>{};

      while (billBudget > 0 && billIdx < billKeys.length) {
        final billId = billKeys[billIdx];
        final rem = remainingBillPaise[billId] ?? 0;
        if (rem <= 0) {
          billIdx++;
          continue;
        }
        final take = rem <= billBudget ? rem : billBudget;
        legAlloc[billId] = take / 100;
        remainingBillPaise[billId] = rem - take;
        billBudget -= take;
        final disc = remainingDiscPaise.remove(billId) ?? 0;
        if (disc > 0) legDisc[billId] = disc / 100;
        if (remainingBillPaise[billId] == 0) billIdx++;
      }

      final r = await recordPaymentForBills(
        allocations: legAlloc,
        amount: legTotalPaise / 100,
        paymentMode: leg.mode,
        collectionDate: collectionDate,
        receiptId: '${baseReceiptId}_${leg.mode.name}',
        receivingFirm: receivingFirm,
        advanceCredited: legAdvancePaise / 100,
        billDiscounts: legDisc,
        chequeNumber: leg.chequeNumber,
        bankName: leg.bankName,
        referenceNumber: leg.referenceNumber,
        chequeDate: leg.chequeDate,
        chequePhotoBase64: leg.chequePhotoBase64,
        remarks: remarks,
        cashDenominations: leg.cashDenominations,
        cashReturnedDenominations: leg.cashReturnedDenominations,
      );
      receipts.add(r);
    }
    return receipts;
  });

  Future<void> _reverseBillAllocations(CollectionModel receipt) async {
    for (final allocation in receipt.billAllocations) {
      final bill = getPendingBillById(allocation.pendingBillId);
      if (bill == null) continue;
      final remainingCollected = (bill.collectedAmount - allocation.amount)
          .clamp(0.0, double.infinity);
      await updatePendingBill(
        bill.copyWith(
          collectedAmount: remainingCollected,
          status: bill.receivableAmount - remainingCollected <= 0.50
              ? 'paid'
              : remainingCollected > 0
              ? 'partial'
              : 'pending',
        ),
      );
      if (getDispatchForBill(bill.id)?.status == 'delivered_paid' &&
          bill.receivableAmount - remainingCollected > 0.50) {
        await _updateDispatchStatus(bill.id, 'delivered_pending');
      }
    }
  }

  /// Correct the original receipt in place, including its automatic paired JV.
  /// Manual journals retain their own posting dates; allocations and money do
  /// not change. The business transaction persists the receipt and sync outbox.
  Future<void> updateReceiptPaymentDate(
    String receiptId,
    DateTime date,
  ) => _businessWrite(() async {
    if (!(_currentUser?.canEditRecordedPayments ?? false)) {
      throw StateError('Only Super Admin or Akash can edit recorded payments.');
    }
    final index = _collections.indexWhere((c) => c.id == receiptId);
    if (index < 0) throw StateError('Receipt no longer exists.');
    final receipt = _collections[index];
    DateTime day(DateTime value) => DateTime(value.year, value.month, value.day);
    final selectedDay = day(date);
    final automaticId = 'auto-${receipt.id}';
    final invoiceDates = receipt.hasBillAllocations
        ? receipt.billAllocations
              .where((a) => a.journalId == null || a.journalId == automaticId)
              .map((a) => a.billDate)
        : receipt.billNumber.trim().isNotEmpty
        ? [receipt.billDate]
        : <DateTime>[];
    if (invoiceDates.any((d) => selectedDay.isBefore(day(d)))) {
      throw StateError('Payment date cannot precede the bill date.');
    }
    if (receipt.interFirmJournals.any(
      (j) => j.id != automaticId && selectedDay.isAfter(day(j.date)),
    )) {
      throw StateError('Payment date cannot be after a linked journal date.');
    }
    if (receipt.chequeClearedAt != null &&
        selectedDay.isAfter(day(receipt.chequeClearedAt!))) {
      throw StateError('Payment date cannot be after cheque clearance.');
    }
    final old = receipt.collectedAt;
    final corrected = DateTime(date.year, date.month, date.day, old.hour,
        old.minute, old.second, old.millisecond, old.microsecond);
    final updated = receipt.copyWith(
      collectedAt: corrected,
      interFirmJournals: receipt.interFirmJournals.map((j) =>
        j.id != automaticId ? j : InterFirmJournal(
          id: j.id, number: j.number, targetFirm: j.targetFirm,
          date: corrected, amount: j.amount, narration: j.narration,
          createdBy: j.createdBy,
        ),
      ).toList(),
    );
    _collections[index] = updated;
    await _storage.saveCollections(_collections);
    await _markDirty(_dirtyCollectionIds, _keyDirtyCollections, [receipt.id]);
  });

  Future<void> updateAllocatedChequeStatus(
    String receiptId, {
    required bool bounced,
  }) => _businessWrite(() async {
    if (_currentUser != null && !_currentUser!.canAccessBillingErp) {
      throw StateError(
        'Only office staff can confirm cheque clearance or a bounce.',
      );
    }
    final index = _collections.indexWhere((c) => c.id == receiptId);
    if (index < 0) throw StateError('Receipt no longer exists.');
    final receipt = _collections[index];
    if (receipt.paymentMode != PaymentMode.cheque ||
        (!receipt.hasBillAllocations && !receipt.isAccountingReceipt) ||
        !receipt.isAwaitingClearance) {
      throw StateError('Only a cheque awaiting clearance can be updated.');
    }
    if (bounced) await _reverseBillAllocations(receipt);
    final updated = receipt.copyWith(
      receiptStatus: bounced ? 'bounced' : 'cleared',
      chequeClearedAt: bounced ? null : DateTime.now(),
    );
    _collections[index] = updated;
    await _storage.saveCollections(_collections);
    await _markDirty(_dirtyCollectionIds, _keyDirtyCollections, [updated.id]);
    if (await _supabase.saveCollection(updated)) {
      await _clearDirty(_dirtyCollectionIds, _keyDirtyCollections, [
        updated.id,
      ]);
    }
    if (bounced) {
      await _reconcileOutletAdvanceDeductions();
    }
    notifyListeners();
  });

  Future<void> recordCollectionForPendingBill({
    required PendingBillModel pendingBill,
    required double collectedAmount,
    required PaymentMode paymentMode,
    required DateTime collectionDate,
    double discountAmount = 0.0,
    double advanceCredited = 0.0,
    String? chequeNumber,
    String? chequePhotoBase64,
    String? bankName,
    String? referenceNumber,
    String? remarks,
    Map<int, int>? cashDenominations,
    Map<int, int>? cashReturnedDenominations,
  }) => _businessWrite(() async {
    pendingBill = getPendingBillById(pendingBill.id) ?? pendingBill;
    if (pendingBill.status.trim().toLowerCase() == 'cancelled') {
      throw StateError('Cannot collect against a cancelled bill.');
    }
    // Never book more cash onto a single bill than it still owes; any explicit
    // overpayment is kept as advanceCredited for future bills, while actual physical
    // cash/UPI received stays in CollectionModel.collectedAmount for cash counter accuracy.
    final remainingDue = pendingBill.balanceDue;
    if (remainingDue <= 0.001) return;

    final safeAdvance = advanceCredited > 0.001
        ? advanceCredited.clamp(0.0, collectedAmount).toDouble()
        : 0.0;
    final cashForBill = (collectedAmount - safeAdvance) > remainingDue
        ? remainingDue
        : (collectedAmount - safeAdvance).clamp(0.0, double.infinity).toDouble();
    final actualAdvance = advanceCredited > 0.001
        ? ((collectedAmount - cashForBill) * 100).round() / 100.0
        : 0.0;
    final physicalReceived = advanceCredited > 0.001
        ? collectedAmount
        : cashForBill;
    if (physicalReceived <= 0.001 && discountAmount <= 0.001) return;

    final maxDiscount = (remainingDue - cashForBill).clamp(0.0, double.infinity);
    final actualDiscount = discountAmount > 0.001
        ? (discountAmount > maxDiscount
              ? (maxDiscount * 100).round() / 100.0
              : (discountAmount * 100).round() / 100.0)
        : 0.0;

    final remainingAfter = (remainingDue - cashForBill - actualDiscount).clamp(
      0.0,
      double.infinity,
    );
    final newCollectedTotal = pendingBill.collectedAmount + cashForBill;
    final isFullyPaid =
        (pendingBill.receivableAmount - actualDiscount - newCollectedTotal) <=
        0.50;
    final newStatus = isFullyPaid ? 'paid' : 'partial';

    final newCollection = CollectionModel(
      billingType: pendingBill.billingType,
      id: _uuid.v4(),
      businessName: pendingBill.businessName,
      shopId: pendingBill.shopId,
      shopName: pendingBill.shopName,
      routeId: pendingBill.routeId,
      routeName: pendingBill.routeName,
      billNumber: pendingBill.billNumber,
      billAmount: pendingBill.totalAmount,
      collectedAmount: physicalReceived,
      discountAmount: actualDiscount,
      advanceCredited: actualAdvance,
      balanceRemaining: remainingAfter > 0 ? remainingAfter : 0.0,
      paymentMode: paymentMode,
      chequeNumber: chequeNumber,
      bankName: bankName,
      referenceNumber: referenceNumber,
      remarks: (remarks != null && remarks.trim().isNotEmpty)
          ? remarks.trim()
          : null,
      cashDenominations: paymentMode == PaymentMode.cash
          ? cashDenominations
          : null,
      cashReturnedDenominations: paymentMode == PaymentMode.cash
          ? cashReturnedDenominations
          : null,
      salesmanName: _salesmanName,
      collectedAt: collectionDate,
      billDate: pendingBill.invoiceDate,
      photoBase64: isFullyPaid
          ? null
          : (pendingBill.allPhotos.isNotEmpty
                ? pendingBill.allPhotos.first
                : null),
      photosBase64:
          paymentMode == PaymentMode.cheque &&
              chequePhotoBase64 != null &&
              chequePhotoBase64.trim().isNotEmpty
          ? [chequePhotoBase64]
          : (isFullyPaid ? const [] : pendingBill.allPhotos),
    );
    await addCollection(
      newCollection,
      syncPendingBill: false,
      sendAutoWhatsApp: false,
    );

    final updatedBill = pendingBill.copyWith(
      collectedAmount: newCollectedTotal,
      discountAdjustment: pendingBill.discountAdjustment + actualDiscount,
      status: newStatus,
      clearPhoto:
          isFullyPaid, // Auto-delete photo when collection is done! Bill details remain permanently.
    );
    await updatePendingBill(updatedBill);

    if (isFullyPaid) {
      await _purgePhotoForSettledBill(
        pendingBill.billNumber,
        pendingBill.shopId,
        pendingBill.businessName,
      );
      final disp = getDispatchForBill(pendingBill.id);
      if (disp != null && disp.status != 'delivered_paid') {
        await _updateDispatchStatus(pendingBill.id, 'delivered_paid');
      }
    }

    unawaited(
      _dispatchAutoWhatsAppReceipt(
        shopId: pendingBill.shopId,
        shopName: pendingBill.shopName,
        firmName: pendingBill.businessName,
        billNo: pendingBill.billNumber,
        billTotal: pendingBill.totalAmount,
        amountCollected: physicalReceived,
        balanceRemaining: isFullyPaid
            ? 0.0
            : (remainingAfter > 0 ? remainingAfter : 0.0),
        paymentMode: paymentMode,
        salesmanName: _salesmanName,
        collectionDate: collectionDate,
        dedupeKey: newCollection.id,
      ),
    );
  });

  /// Records mixed/split receipts (e.g. ₹3,000 Cash + ₹5,000 UPI + ₹2,000 remaining
  /// Pending) against a single [pendingBill] atomically across all ledger counters.
  Future<void> recordSplitCollectionForPendingBill({
    required PendingBillModel pendingBill,
    required List<
      ({
        PaymentMode mode,
        double amount,
        String? bankName,
        String? chequeNumber,
        String? referenceNumber,
      })
    >
    splits,
    required DateTime collectionDate,
    double discountAmount = 0.0,
    double advanceCredited = 0.0,
    DateTime? chequeDate,
    String? chequePhotoBase64,
    String? remarks,
    Map<int, int>? cashDenominations,
    Map<int, int>? cashReturnedDenominations,
    bool markDeliveredDispatch = false,
    String? collectorName,
  }) => _businessWrite(() async {
    if (markDeliveredDispatch) _checkDriverDeliveryAccess(pendingBill.id);
    pendingBill = getPendingBillById(pendingBill.id) ?? pendingBill;
    if (pendingBill.status.trim().toLowerCase() == 'cancelled') {
      throw StateError('Cannot collect against a cancelled bill.');
    }
    final validSplits = splits.where((s) => s.amount > 0.001).toList();
    if (validSplits.isEmpty && pendingBill.totalAmount <= 0.001) {
      await updatePendingBill(
        pendingBill.copyWith(
          status: 'paid',
          deliveryDate: pendingBill.isAwaitingDelivery
              ? collectionDate
              : pendingBill.deliveryDate,
        ),
      );
      if (markDeliveredDispatch || getDispatchForBill(pendingBill.id) != null) {
        await _updateDispatchStatus(pendingBill.id, 'delivered_paid');
      }
      return;
    }
    if (validSplits.isEmpty && discountAmount <= 0.001) return;

    final collector = (collectorName != null && collectorName.trim().isNotEmpty)
        ? collectorName.trim()
        : _salesmanName;
    final totalPhysicalNow = validSplits.fold<double>(
      0.0,
      (s, e) => s + e.amount,
    );
    final remainingDueBefore = pendingBill.balanceDue;
    final safeAdvanceInput = advanceCredited > 0.001
        ? advanceCredited.clamp(0.0, totalPhysicalNow).toDouble()
        : 0.0;
    final maxCashForBill = (totalPhysicalNow - safeAdvanceInput) > remainingDueBefore
        ? remainingDueBefore
        : (totalPhysicalNow - safeAdvanceInput).clamp(0.0, double.infinity).toDouble();
    final actualAdvance = advanceCredited > 0.001
        ? ((totalPhysicalNow - maxCashForBill) * 100).round() / 100.0
        : 0.0;
    final maxDiscount = (remainingDueBefore - maxCashForBill).clamp(
      0.0,
      double.infinity,
    );
    final actualDiscount = discountAmount > 0.001
        ? ((discountAmount > maxDiscount ? maxDiscount : discountAmount) * 100)
                  .round() /
              100.0
        : 0.0;

    final newCollectedTotal = (pendingBill.collectedAmount + maxCashForBill)
        .clamp(0.0, pendingBill.receivableAmount)
        .toDouble();
    final isFullyPaid = pendingBill.totalAmount > 0
        ? (pendingBill.receivableAmount - actualDiscount - newCollectedTotal) <=
              0.50
        : (newCollectedTotal + actualDiscount) > 0.001;
    final newStatus = isFullyPaid ? 'paid' : 'partial';

    double runningCashApplied = 0.0;
    var pendingAdvanceToTag = actualAdvance;
    var pendingDiscountToTag = actualDiscount;
    final splitLegIds = <String>[];
    final actualSplitSummary = <String>[];
    final baseRemark = (remarks != null && remarks.trim().isNotEmpty)
        ? remarks.trim()
        : null;
    final chqDateNote = chequeDate != null
        ? 'Cheque Date: ${DateFormat('dd MMM yyyy').format(chequeDate)}'
        : null;

    for (var idx = 0; idx < validSplits.length; idx++) {
      final leg = validSplits[idx];
      final remainingCashAllowed = (maxCashForBill - runningCashApplied).clamp(
        0.0,
        double.infinity,
      );
      final legCashApplied = leg.amount > remainingCashAllowed
          ? remainingCashAllowed
          : leg.amount;
      double legPhysical = leg.amount;
      double legAdvance = 0.0;
      if (advanceCredited > 0.001) {
        final legExcess = (legPhysical - legCashApplied).clamp(
          0.0,
          pendingAdvanceToTag,
        );
        legAdvance = (legExcess * 100).round() / 100.0;
        pendingAdvanceToTag = ((pendingAdvanceToTag - legAdvance) * 100).round() / 100.0;
        legPhysical = legCashApplied + legAdvance;
      } else {
        legPhysical = legCashApplied;
      }
      if (idx == validSplits.length - 1 &&
          advanceCredited > 0.001 &&
          pendingAdvanceToTag > 0.001) {
        legAdvance = ((legAdvance + pendingAdvanceToTag) * 100).round() / 100.0;
        legPhysical = legCashApplied + legAdvance;
        pendingAdvanceToTag = 0.0;
      }
      if (legPhysical <= 0.001 && pendingDiscountToTag <= 0.001) continue;

      final legDiscount = idx == 0 ? pendingDiscountToTag : 0.0;
      if (idx == 0) pendingDiscountToTag = 0.0;

      actualSplitSummary.add(
        '${leg.mode.label} ${CurrencyFormatter.format(legPhysical)}',
      );
      runningCashApplied += legCashApplied;
      final remainingAfterLeg =
          (remainingDueBefore - runningCashApplied - actualDiscount).clamp(
            0.0,
            double.infinity,
          );
      final legBalance = isFullyPaid ? 0.0 : remainingAfterLeg;
      final legRemark = leg.mode == PaymentMode.cheque && chqDateNote != null
          ? (baseRemark != null ? '$baseRemark | $chqDateNote' : chqDateNote)
          : baseRemark;
      final entry = CollectionModel(
        billingType: pendingBill.billingType,
        id: _uuid.v4(),
        businessName: pendingBill.businessName,
        shopId: pendingBill.shopId,
        shopName: pendingBill.shopName,
        routeId: pendingBill.routeId,
        routeName: pendingBill.routeName,
        billNumber: pendingBill.billNumber,
        billAmount: pendingBill.totalAmount,
        collectedAmount: legPhysical,
        discountAmount: legDiscount,
        advanceCredited: legAdvance,
        balanceRemaining: legBalance,
        paymentMode: leg.mode,
        chequeNumber: leg.chequeNumber,
        bankName: leg.bankName,
        referenceNumber: leg.referenceNumber,
        remarks: legRemark,
        cashDenominations: leg.mode == PaymentMode.cash
            ? cashDenominations
            : null,
        cashReturnedDenominations: leg.mode == PaymentMode.cash
            ? cashReturnedDenominations
            : null,
        salesmanName: collector,
        collectedAt: collectionDate,
        billDate: pendingBill.invoiceDate,
        // Keep a cheque scan attached to the cheque receipt even when the bill
        // is fully settled. Invoice proof photos may still be purged on
        // settlement, but the cheque image is an accounting document.
        photoBase64:
            leg.mode == PaymentMode.cheque &&
                chequePhotoBase64 != null &&
                chequePhotoBase64.trim().isNotEmpty
            ? chequePhotoBase64
            : (isFullyPaid
                  ? null
                  : (pendingBill.allPhotos.isNotEmpty
                        ? pendingBill.allPhotos.first
                        : null)),
        photosBase64:
            leg.mode == PaymentMode.cheque &&
                chequePhotoBase64 != null &&
                chequePhotoBase64.trim().isNotEmpty
            ? [chequePhotoBase64]
            : (isFullyPaid ? const [] : pendingBill.allPhotos),
      );
      await addCollection(
        entry,
        syncPendingBill: false,
        sendAutoWhatsApp: false,
      );
      splitLegIds.add(entry.id);
    }

    final updatedBill = pendingBill.copyWith(
      collectedAmount: newCollectedTotal,
      discountAdjustment: pendingBill.discountAdjustment + actualDiscount,
      deliveryDate: pendingBill.isAwaitingDelivery
          ? collectionDate
          : pendingBill.deliveryDate,
      status: newStatus,
      clearPhoto: isFullyPaid,
    );
    await updatePendingBill(updatedBill);

    if (isFullyPaid) {
      await _purgePhotoForSettledBill(
        pendingBill.billNumber,
        pendingBill.shopId,
        pendingBill.businessName,
      );
    }

    final disp = getDispatchForBill(pendingBill.id);
    if (disp != null) {
      if (isFullyPaid) {
        await _updateDispatchStatus(pendingBill.id, 'delivered_paid');
      } else if (markDeliveredDispatch) {
        await _updateDispatchStatus(pendingBill.id, 'delivered_pending');
      }
    }

    final splitSummary = actualSplitSummary.join(' + ');
    final actualPhysicalCollected = runningCashApplied + actualAdvance;
    final finalRemaining =
        (remainingDueBefore - runningCashApplied - actualDiscount).clamp(
          0.0,
          double.infinity,
        );
    unawaited(
      _dispatchAutoWhatsAppReceipt(
        shopId: pendingBill.shopId,
        shopName: pendingBill.shopName,
        firmName: pendingBill.businessName,
        billNo: pendingBill.billNumber,
        billTotal: pendingBill.totalAmount,
        amountCollected: actualPhysicalCollected,
        balanceRemaining: isFullyPaid ? 0.0 : finalRemaining,
        paymentMode: validSplits.first.mode,
        modeBreakdownText: validSplits.length > 1 ? splitSummary : null,
        salesmanName: collector,
        collectionDate: collectionDate,
        dedupeKey:
            'split_${pendingBill.id}_${collectionDate.millisecondsSinceEpoch}_${actualPhysicalCollected.toStringAsFixed(0)}',
        extraDedupeIds: splitLegIds,
      ),
    );
  });

  /// Replaces recorded direct payment(s) for a single invoice ([bill]),
  /// updating linked collections, PendingBill balance/discount/status,
  /// delivery dispatch status, and outlet advance reconciliations atomically.
  /// Strictly restricted to Super Admin and Akash logins.
  Future<void> editInvoicePayment({
    required BillSummary bill,
    required List<
      ({
        PaymentMode mode,
        double amount,
        String? bankName,
        String? chequeNumber,
        String? referenceNumber,
      })
    >
    splits,
    required DateTime collectionDate,
    double discountAmount = 0.0,
    double advanceCredited = 0.0,
    DateTime? chequeDate,
    String? chequePhotoBase64,
    String? remarks,
    Map<int, int>? cashDenominations,
    Map<int, int>? cashReturnedDenominations,
    String? collectorName,
  }) => _businessWrite(() async {
    if (_currentUser != null && !_currentUser!.canEditRecordedPayments) {
      throw StateError(
        'Only Super Admin or Akash can edit recorded payments.',
      );
    }

    final targetBillNum = bill.billNumber.trim().toLowerCase();
    final targetFirm = bill.businessName.trim().toLowerCase();
    final targetShopId = bill.shopId.trim().toLowerCase();
    bool matchesTargetBill(
      String shopId,
      String businessName,
      String billNumber,
      BillingType billingType,
    ) {
      if (businessName.trim().toLowerCase() != targetFirm) return false;
      if (billNumber.trim().toLowerCase() != targetBillNum) return false;
      if (billingType != bill.billingType) return false;
      if (targetShopId.isEmpty) return shopId.trim().isEmpty;
      return shopId.trim().toLowerCase() == targetShopId;
    }

    final hasAllocatedReceipt = _collections.any(
      (c) =>
          c.hasBillAllocations &&
          (targetShopId.isEmpty ||
              c.shopId.trim().toLowerCase() == targetShopId) &&
          c.billAllocations.any(
            (a) =>
                (a.businessName ?? c.businessName).trim().toLowerCase() ==
                    targetFirm &&
                a.billNumber.trim().toLowerCase() == targetBillNum &&
                a.billingType == bill.billingType,
          ),
    );
    if (hasAllocatedReceipt) {
      throw StateError(
        'This invoice was settled in a combined multi-bill receipt. Edit or delete that combined receipt first.',
      );
    }

    final matchingCollections =
        _collections
            .where(
              (c) =>
                  !c.hasBillAllocations &&
                  matchesTargetBill(
                    c.shopId,
                    c.businessName,
                    c.billNumber,
                    c.billingType,
                  ),
            )
            .toList()
          ..sort((a, b) => b.collectedAt.compareTo(a.collectedAt));

    final matchingBillIndices = <int>[];
    for (int i = 0; i < _pendingBills.length; i++) {
      final pb = _pendingBills[i];
      if (pb.status.trim().toLowerCase() == 'cancelled') continue;
      if (matchesTargetBill(
        pb.shopId,
        pb.businessName,
        pb.billNumber,
        pb.billingType,
      )) {
        matchingBillIndices.add(i);
      }
    }

    final primaryPb = matchingBillIndices.isNotEmpty
        ? _pendingBills[matchingBillIndices.first]
        : null;
    final double remainingDueBefore = primaryPb != null
        ? (primaryPb.totalAmount -
                  primaryPb.creditAdjustment -
                  primaryPb.advanceAdjustment)
              .clamp(0.0, double.infinity)
              .toDouble()
        : bill.billTotal;

    final validSplits = splits.where((s) => s.amount > 0.001).toList();
    final totalPhysicalNow = validSplits.fold<double>(
      0.0,
      (s, e) => s + e.amount,
    );
    final safeAdvanceInput = advanceCredited > 0.001
        ? advanceCredited.clamp(0.0, totalPhysicalNow).toDouble()
        : 0.0;
    final maxCashForBill = (totalPhysicalNow - safeAdvanceInput) > remainingDueBefore
        ? remainingDueBefore
        : (totalPhysicalNow - safeAdvanceInput)
              .clamp(0.0, double.infinity)
              .toDouble();
    final actualAdvance = advanceCredited > 0.001
        ? ((totalPhysicalNow - maxCashForBill) * 100).round() / 100.0
        : 0.0;
    final maxDiscount = (remainingDueBefore - maxCashForBill).clamp(
      0.0,
      double.infinity,
    );
    final actualDiscount = discountAmount > 0.001
        ? ((discountAmount > maxDiscount ? maxDiscount : discountAmount) * 100)
                  .round() /
              100.0
        : 0.0;

    final isFullyPaid = remainingDueBefore > 0.001
        ? (remainingDueBefore - maxCashForBill - actualDiscount) <= 0.50
        : (maxCashForBill + actualDiscount) > 0.001;
    final String nextStatus;
    if (isFullyPaid) {
      nextStatus = 'paid';
    } else if (primaryPb != null &&
        primaryPb.isAwaitingDelivery &&
        maxCashForBill <= 0.001) {
      nextStatus = 'awaiting_delivery';
    } else if (maxCashForBill > 0.001) {
      nextStatus = 'partial';
    } else {
      nextStatus = 'pending';
    }

    final shop = getShopById(bill.shopId);
    final effectiveRouteId = (primaryPb != null && primaryPb.routeId.isNotEmpty)
        ? primaryPb.routeId
        : (matchingCollections.isNotEmpty &&
                  matchingCollections.first.routeId.isNotEmpty
              ? matchingCollections.first.routeId
              : (bill.routeId ?? shop?.routeId ?? ''));
    final effectiveRouteName =
        (primaryPb != null && primaryPb.routeName.isNotEmpty)
        ? primaryPb.routeName
        : (matchingCollections.isNotEmpty &&
                  matchingCollections.first.routeName.isNotEmpty
              ? matchingCollections.first.routeName
              : bill.routeName);
    final effectiveCollector =
        (collectorName != null && collectorName.trim().isNotEmpty)
        ? collectorName.trim()
        : (matchingCollections.isNotEmpty &&
                  matchingCollections.first.salesmanName.trim().isNotEmpty
              ? matchingCollections.first.salesmanName
              : _salesmanName);
    final effectiveBillDate =
        primaryPb?.invoiceDate ??
        (matchingCollections.isNotEmpty
            ? matchingCollections.first.billDate
            : bill.billDate);
    final double billFaceTotal = primaryPb?.totalAmount ?? bill.billTotal;
    final List<String> billProofPhotos = isFullyPaid
        ? const <String>[]
        : (primaryPb != null && primaryPb.allPhotos.isNotEmpty
              ? primaryPb.allPhotos
              : (matchingCollections.isNotEmpty
                    ? matchingCollections.first.allPhotos
                    : const <String>[]));

    final replacedCollectionIds = <String>[
      for (final c in matchingCollections) c.id,
    ];
    final replacedPhotoUrls = <String?>[
      for (final c in matchingCollections) ...c.allPhotoSources,
      for (final c in matchingCollections) c.photoUrl,
    ];

    for (final id in replacedCollectionIds) {
      _dirtyCollectionIds.remove(id);
      _locallyDeletedCollectionIds.add(id);
      _collections.removeWhere((c) => c.id == id);
    }

    final createdCollections = <CollectionModel>[];
    final baseRemark = (remarks != null && remarks.trim().isNotEmpty)
        ? remarks.trim()
        : null;
    final chqDateNote = chequeDate != null
        ? 'Cheque Date: ${DateFormat('dd MMM yyyy').format(chequeDate)}'
        : null;

    if (validSplits.isNotEmpty) {
      double runningCashApplied = 0.0;
      var pendingAdvanceToTag = actualAdvance;
      var pendingDiscountToTag = actualDiscount;

      for (var idx = 0; idx < validSplits.length; idx++) {
        final leg = validSplits[idx];
        final remainingCashAllowed = (maxCashForBill - runningCashApplied)
            .clamp(0.0, double.infinity);
        final legCashApplied = leg.amount > remainingCashAllowed
            ? remainingCashAllowed
            : leg.amount;
        double legPhysical = leg.amount;
        double legAdvance = 0.0;
        if (actualAdvance > 0.001) {
          final legExcess = (legPhysical - legCashApplied).clamp(
            0.0,
            pendingAdvanceToTag,
          );
          legAdvance = (legExcess * 100).round() / 100.0;
          pendingAdvanceToTag =
              ((pendingAdvanceToTag - legAdvance) * 100).round() / 100.0;
          legPhysical = legCashApplied + legAdvance;
        } else {
          legPhysical = legCashApplied;
        }
        if (idx == validSplits.length - 1 &&
            actualAdvance > 0.001 &&
            pendingAdvanceToTag > 0.001) {
          legAdvance =
              ((legAdvance + pendingAdvanceToTag) * 100).round() / 100.0;
          legPhysical = legCashApplied + legAdvance;
          pendingAdvanceToTag = 0.0;
        }
        if (legPhysical <= 0.001 && pendingDiscountToTag <= 0.001) continue;

        final legDiscount = idx == 0 ? pendingDiscountToTag : 0.0;
        if (idx == 0) pendingDiscountToTag = 0.0;

        runningCashApplied += legCashApplied;
        final remainingAfterLeg =
            (remainingDueBefore - runningCashApplied - actualDiscount).clamp(
              0.0,
              double.infinity,
            );
        final legBalance = isFullyPaid ? 0.0 : remainingAfterLeg;
        final legRemark = leg.mode == PaymentMode.cheque && chqDateNote != null
            ? (baseRemark != null ? '$baseRemark | $chqDateNote' : chqDateNote)
            : baseRemark;
        final hasChqPhoto =
            leg.mode == PaymentMode.cheque &&
            chequePhotoBase64 != null &&
            chequePhotoBase64.trim().isNotEmpty;

        final entry = CollectionModel(
          billingType: bill.billingType,
          id: _uuid.v4(),
          businessName: bill.businessName,
          shopId: bill.shopId,
          shopName: bill.shopName,
          routeId: effectiveRouteId,
          routeName: effectiveRouteName,
          billNumber: bill.billNumber,
          billAmount: billFaceTotal,
          collectedAmount: legPhysical,
          discountAmount: legDiscount,
          advanceCredited: legAdvance,
          balanceRemaining: legBalance,
          paymentMode: leg.mode,
          chequeNumber: leg.chequeNumber,
          bankName: leg.bankName,
          referenceNumber: leg.referenceNumber,
          remarks: legRemark,
          cashDenominations: leg.mode == PaymentMode.cash
              ? cashDenominations
              : null,
          cashReturnedDenominations: leg.mode == PaymentMode.cash
              ? cashReturnedDenominations
              : null,
          salesmanName: effectiveCollector,
          collectedAt: collectionDate,
          billDate: effectiveBillDate,
          photoBase64: hasChqPhoto
              ? chequePhotoBase64
              : (billProofPhotos.isNotEmpty ? billProofPhotos.first : null),
          photosBase64: hasChqPhoto
              ? [chequePhotoBase64]
              : billProofPhotos,
        );
        createdCollections.add(entry);
      }
    } else if (actualDiscount > 0.001) {
      // Full-discount settlement with 0 cash/online collected
      final entry = CollectionModel(
        billingType: bill.billingType,
        id: _uuid.v4(),
        businessName: bill.businessName,
        shopId: bill.shopId,
        shopName: bill.shopName,
        routeId: effectiveRouteId,
        routeName: effectiveRouteName,
        billNumber: bill.billNumber,
        billAmount: billFaceTotal,
        collectedAmount: 0.0,
        discountAmount: actualDiscount,
        advanceCredited: 0.0,
        balanceRemaining: isFullyPaid
            ? 0.0
            : (remainingDueBefore - actualDiscount)
                  .clamp(0.0, double.infinity),
        paymentMode: PaymentMode.cash,
        remarks: baseRemark,
        salesmanName: effectiveCollector,
        collectedAt: collectionDate,
        billDate: effectiveBillDate,
        photoBase64: billProofPhotos.isNotEmpty ? billProofPhotos.first : null,
        photosBase64: billProofPhotos,
      );
      createdCollections.add(entry);
    }

    for (final entry in createdCollections.reversed) {
      _collections.insert(0, entry);
      _dirtyCollectionIds.add(entry.id);
    }

    final updatedBills = <PendingBillModel>[];
    for (int k = 0; k < matchingBillIndices.length; k++) {
      final pbIndex = matchingBillIndices[k];
      final pb = _pendingBills[pbIndex];
      final double pbCollected = k == 0 ? maxCashForBill : 0.0;
      final double pbDiscount = k == 0 ? actualDiscount : 0.0;
      final updatedPb = pb.copyWith(
        collectedAmount: pbCollected,
        discountAdjustment: pbDiscount,
        status: k == 0 ? nextStatus : pb.status,
        clearPhoto: k == 0 && isFullyPaid,
      );
      _pendingBills[pbIndex] = updatedPb;
      updatedBills.add(updatedPb);
    }

    _applyCreditAdjustments();
    _invalidateCaches();
    notifyListeners();

    for (final pb in updatedBills) {
      final disp = getDispatchForBill(pb.id);
      if (disp != null) {
        if (isFullyPaid && disp.status != 'delivered_paid') {
          await _updateDispatchStatus(pb.id, 'delivered_paid');
        } else if (!isFullyPaid && disp.status == 'delivered_paid') {
          await _updateDispatchStatus(pb.id, 'delivered_pending');
        }
      }
    }

    for (int i = 0; i < createdCollections.length; i++) {
      final offloaded = await _offloadCollectionPhotoIfNeeded(
        createdCollections[i],
      );
      if (offloaded.id == createdCollections[i].id) {
        createdCollections[i] = offloaded;
        final cIdx = _collections.indexWhere((c) => c.id == offloaded.id);
        if (cIdx != -1) {
          _collections[cIdx] = offloaded;
        }
      }
    }

    await _storage.saveCollections(_collections);
    await _storage.saveDeletedCollectionIds(_locallyDeletedCollectionIds);
    await _storage.saveIdSet(_keyDirtyCollections, _dirtyCollectionIds);
    if (updatedBills.isNotEmpty) {
      await _storage.savePendingBills(_pendingBills);
      await _markDirty(
        _dirtyBillIds,
        _keyDirtyBills,
        updatedBills.map((b) => b.id),
      );
    }
    await _storage.flushDesktopVaultNow();

    if (replacedCollectionIds.isNotEmpty &&
        await _supabase.deleteCollectionsBulk(replacedCollectionIds)) {
      _locallyDeletedCollectionIds.removeAll(replacedCollectionIds);
      await _storage.saveDeletedCollectionIds(_locallyDeletedCollectionIds);
    }
    if (createdCollections.isNotEmpty &&
        await _supabase.saveCollectionsBulk(createdCollections)) {
      await _clearDirty(
        _dirtyCollectionIds,
        _keyDirtyCollections,
        createdCollections.map((c) => c.id),
      );
    }
    if (updatedBills.isNotEmpty &&
        await _supabase.savePendingBillsBulk(updatedBills)) {
      await _clearDirty(
        _dirtyBillIds,
        _keyDirtyBills,
        updatedBills.map((b) => b.id),
      );
    }

    final retainedPhotoSet = <String>{
      for (final c in createdCollections) ...c.allPhotoSources,
      for (final c in createdCollections) ?c.photoUrl,
    };
    final urlsToCleanup = replacedPhotoUrls
        .where((u) => u != null && !retainedPhotoSet.contains(u))
        .toList();
    if (urlsToCleanup.isNotEmpty) {
      await _deleteUnreferencedCloudPhotos(urlsToCleanup);
    }
    await _reconcileOutletAdvanceDeductions();
  });

  List<CollectionModel> getCollectionsForMode(
    PaymentMode mode, {
    DateTime? forDate,
    String? business,
  }) {
    return getFilteredCollections(forDate: forDate).forBusiness(business).where(
      (c) {
        if (business != null && business.isNotEmpty && business != 'All') {
          if (c.businessName != business) return false;
        }
        return c.paymentMode == mode;
      },
    ).toList()..sort((a, b) => b.collectedAt.compareTo(a.collectedAt));
  }

  // --- Professional Report Formatter ---
  String generateWhatsAppReportText({DateTime? forDate}) {
    final date = forDate ?? _selectedDate;
    final dateStr = DateFormat('dd MMM yyyy').format(date);
    final list = getFilteredCollections(forDate: date);

    final cash = list
        .where((c) => c.paymentMode == PaymentMode.cash)
        .fold(0.0, (s, c) => s + c.collectedAmount);
    final upi = list
        .where((c) => c.paymentMode == PaymentMode.upi)
        .fold(0.0, (s, c) => s + c.collectedAmount);
    final cheque = list
        .where((c) => c.paymentMode == PaymentMode.cheque)
        .fold(0.0, (s, c) => s + c.collectedAmount);
    final netBanking = list
        .where((c) => c.paymentMode == PaymentMode.netBanking)
        .fold(0.0, (s, c) => s + c.collectedAmount);

    final totalBilled = calculateTotalBilled(list);
    final totalCollected = list.fold(0.0, (s, c) => s + c.collectedAmount);
    final totalBalance = calculateTotalBalanceDue(list);

    final cashBills = list
        .where((c) => c.paymentMode == PaymentMode.cash)
        .length;
    final upiBills = list.where((c) => c.paymentMode == PaymentMode.upi).length;
    final chequeBills = list
        .where((c) => c.paymentMode == PaymentMode.cheque)
        .length;
    final netBills = list
        .where((c) => c.paymentMode == PaymentMode.netBanking)
        .length;

    final uniqueBillCount = countUniqueBills(list);
    final uniquePartialCount = list
        .where((c) {
          final bSum = getBillSummary(c.shopId, c.billNumber);
          return bSum != null
              ? bSum.isPending
              : ((c.balanceRemaining ?? 0.0) > 0.50);
        })
        .map((c) => '${c.shopId}_${c.billNumber.trim().toLowerCase()}')
        .toSet()
        .length;

    final firmHeader = (_filterBusiness != null && _filterBusiness != 'All')
        ? 'Business: $_filterBusiness\n'
        : 'Business: Purva Enterprises & Manas Sales\n';

    final routeHeader = (_filterRouteId != null && _filterRouteId != 'All')
        ? 'Route: ${_routes.firstWhere(
            (r) => r.id == _filterRouteId,
            orElse: () => RouteModel(id: '', name: 'Selected'),
          ).name}\n'
        : '';

    return '''
*DAILY COLLECTION REPORT*
Date: $dateStr
Salesman: $_salesmanName
$firmHeader$routeHeader--------------------------------------------------
*FINANCIAL SUMMARY*
Total Invoiced:    ${CurrencyFormatter.format(totalBilled)} ($uniqueBillCount ${uniqueBillCount == 1 ? 'bill' : 'bills'})
Total Collected:   ${CurrencyFormatter.format(totalCollected)}
Pending Balance:   ${CurrencyFormatter.format(totalBalance)}
Receipts Count:    ${list.length} ($uniquePartialCount pending/partial)
--------------------------------------------------
*PAYMENT BREAKDOWN*
Cash:              ${CurrencyFormatter.format(cash)} ($cashBills receipts)
UPI / QR:          ${CurrencyFormatter.format(upi)} ($upiBills receipts)
Cheque:            ${CurrencyFormatter.format(cheque)} ($chequeBills receipts)
Net Banking:       ${CurrencyFormatter.format(netBanking)} ($netBills receipts)
--------------------------------------------------
*NET COLLECTED:*   ${CurrencyFormatter.format(totalCollected)}
--------------------------------------------------
_Generated via Daily Collection Pro_
'''
        .trim();
  }

  // --- Cash Handover & Denominations Operations ---
  Future<void> saveCashHandover(CashHandoverModel handover) async {
    final actor = _currentUser;
    final previousReport = _cashHandovers.where((h) => h.id == handover.id).firstOrNull;
    final reportedDispatches = actor?.isDriver == true ? _deliveryDispatches.where((d) =>
        d.includesDriver(actor!.id) &&
        VehicleTeamReportService.sameDay(d.dispatchDate, handover.date) &&
        (handover.vehicleNo.isEmpty || VehicleTeamReportService.vehicleKey(d.vehicleNo) == VehicleTeamReportService.vehicleKey(handover.vehicleNo)) &&
        (handover.businessName == 'All' || handover.businessName == d.businessName)).toList() : <DeliveryDispatchModel>[];
    if (reportedDispatches.isNotEmpty) {
      final ownReceipts = _collections.where((c) =>
          VehicleTeamReportService.sameDay(c.collectedAt, handover.date) &&
          (c.collectorId == actor!.id || (c.collectorId.isEmpty && _matchesStaff(c.salesmanName, actor.plainName))) &&
          (handover.vehicleNo.isEmpty || VehicleTeamReportService.vehicleKey(c.vehicleNo) == VehicleTeamReportService.vehicleKey(handover.vehicleNo)) &&
          (handover.businessName == 'All' || handover.businessName == c.businessName));
      handover = CashHandoverModel.fromJson({...handover.toJson(),
        'deliveryBills': {
          for (final d in reportedDispatches) '${d.pendingBillId}:${d.assignedAt.toIso8601String()}': {...d.toJson(),
          'amount': getPendingBillById(d.pendingBillId)?.totalAmount ?? 0,
          'deliveryResult': d.isDelivered ? 'Delivered' : d.isCancelled ? 'Cancelled' : 'Pending delivery',
          },
          for (final b in previousReport?.deliveryBills ?? <Map<String, dynamic>>[]) '${b['pendingBillId']}:${b['assignedAt']}': b,
        }.values.toList(),
        'deliveryReceipts': ownReceipts.map((c) => {
          'id': c.id, 'billNumber': c.billNumber, 'shopName': c.shopName,
          'businessName': c.businessName, 'paymentMode': c.paymentMode.name,
          'amount': c.collectedAmount,
        }).toList(),
      });
    }

    if (handover.deliveryBills.isEmpty && previousReport?.deliveryBills.isNotEmpty == true) {
      handover = CashHandoverModel.fromJson({...handover.toJson(),
        'deliveryBills': previousReport!.deliveryBills,
        'deliveryReceipts': previousReport.deliveryReceipts,
      });
    }

    // One handover per collector, firm and day. Saving again for the same day
    // updates that handover instead of stacking a second, conflicting record.
    final staff = UserModel.cleanPlainName(
      handover.salesmanName,
    ).trim().toLowerCase();
    if (handover.vehicleNo.isEmpty && _cashHandovers.any((h) =>
        h.vehicleNo.isNotEmpty &&
        (h.id == handover.id || (VehicleTeamReportService.sameDay(h.date, handover.date) &&
          _matchesStaff(h.salesmanName, handover.salesmanName))))) {
      throw StateError('This person has a vehicle report for this date. Open Vehicle reports to review it; do not submit the same cash again here.');
    }
    final superseded = _cashHandovers
        .where(
          (h) =>
              h.id != handover.id &&
              h.businessName == handover.businessName &&
              VehicleTeamReportService.vehicleKey(h.vehicleNo) == VehicleTeamReportService.vehicleKey(handover.vehicleNo) &&
              (handover.collectorId.isNotEmpty
                  ? h.collectorId == handover.collectorId
                  : UserModel.cleanPlainName(h.salesmanName).trim().toLowerCase() == staff) &&
              h.date.year == handover.date.year &&
              h.date.month == handover.date.month &&
              h.date.day == handover.date.day,
        )
        .map((h) => h.id)
        .toList();
    if (superseded.isNotEmpty) {
      _cashHandovers.removeWhere((h) => superseded.contains(h.id));
      _locallyDeletedHandoverIds.addAll(superseded);
      _dirtyHandoverIds.removeAll(superseded);
    }
    _cashHandovers.removeWhere((h) => h.id == handover.id);
    _cashHandovers.insert(0, handover);
    _locallyDeletedHandoverIds.remove(handover.id);
    _dirtyHandoverIds.add(handover.id);
    await _storage.saveCashHandovers(_cashHandovers);
    await _storage.saveIdSet(_keyDeletedHandovers, _locallyDeletedHandoverIds);
    await _storage.saveIdSet(_keyDirtyHandovers, _dirtyHandoverIds);
    await _storage.flushDesktopVaultNow();
    notifyListeners();

    for (final d in reportedDispatches) {
      await _persistAndSyncDispatch(d.copyWith(
        reportSubmittedAt: d.reportSubmittedAt ?? handover.createdAt,
        status: d.status == 'assigned' ? 'pending_redelivery' : d.status,
      ));
    }

    final ok = await _supabase.saveCashHandover(handover);
    if (ok) {
      _dirtyHandoverIds.remove(handover.id);
      await _storage.saveIdSet(_keyDirtyHandovers, _dirtyHandoverIds);
      await _storage.flushDesktopVaultNow();
    }
  }

  Future<void> deleteCashHandover(String id) async {
    _cashHandovers.removeWhere((h) => h.id == id);
    _dirtyHandoverIds.remove(id);
    _locallyDeletedHandoverIds.add(id);
    await _storage.saveCashHandovers(_cashHandovers);
    await _storage.saveIdSet(_keyDirtyHandovers, _dirtyHandoverIds);
    await _storage.saveIdSet(_keyDeletedHandovers, _locallyDeletedHandoverIds);
    await _storage.flushDesktopVaultNow();
    notifyListeners();

    final ok = await _supabase.deleteCashHandover(id);
    if (ok) {
      _locallyDeletedHandoverIds.remove(id);
      await _storage.saveIdSet(
        _keyDeletedHandovers,
        _locallyDeletedHandoverIds,
      );
      await _storage.flushDesktopVaultNow();
    }
  }

  CashHandoverModel? getLatestHandoverForDate(
    DateTime date, {
    String? business,
    String? forSalesman,
  }) {
    final dateStr = DateFormat('yyyy-MM-dd').format(date);
    final staff = forSalesman?.trim() ?? '';
    final isAllStaff = staff.isEmpty || staff.toLowerCase() == 'all';
    final normalizedStaff = UserModel.cleanPlainName(
      staff,
    ).trim().toLowerCase();
    try {
      return _cashHandovers.firstWhere((h) {
        final hDateStr = DateFormat('yyyy-MM-dd').format(h.date);
        if (hDateStr != dateStr) return false;
        if (business != null && business.isNotEmpty && business != 'All') {
          if (h.businessName != business) return false;
        } else if (business == 'All' && h.businessName != 'All') {
          return false;
        }
        if (isAllStaff) {
          return UserModel.cleanPlainName(
                h.salesmanName,
              ).trim().toLowerCase() ==
              'all staff';
        }
        return _matchesStaff(h.salesmanName, staff) ||
            UserModel.cleanPlainName(h.salesmanName).trim().toLowerCase() ==
                normalizedStaff;
      });
    } catch (_) {
      return null;
    }
  }

  /// Resolves a staff member's submitted daily report for [date] (preferring
  /// exact [business] match, then falling back to `'All'` or any firm report
  /// submitted by that staff on [date] so Super Admin always sees it).
  CashHandoverModel? getLatestReportForStaff(
    DateTime date, {
    required String staffName,
    String? business,
  }) {
    final exact = getLatestHandoverForDate(
      date,
      business: business,
      forSalesman: staffName,
    );
    if (exact != null) return exact;
    final cleanStaff = staffName.trim();
    if (cleanStaff.isEmpty || cleanStaff.toLowerCase() == 'all') return null;
    final allFirm = getLatestHandoverForDate(
      date,
      business: 'All',
      forSalesman: cleanStaff,
    );
    if (allFirm != null) return allFirm;
    final dateStr = DateFormat('yyyy-MM-dd').format(date);
    final normalizedStaff = UserModel.cleanPlainName(
      cleanStaff,
    ).trim().toLowerCase();
    for (final h in _cashHandovers) {
      if (DateFormat('yyyy-MM-dd').format(h.date) != dateStr) continue;
      if (_matchesStaff(h.salesmanName, cleanStaff) ||
          UserModel.cleanPlainName(h.salesmanName).trim().toLowerCase() ==
              normalizedStaff) {
        return h;
      }
    }
    return null;
  }

  String generateCashHandoverWhatsAppText(CashHandoverModel h) {
    final dateStr = DateFormat('dd MMM yyyy, hh:mm a').format(h.createdAt);
    final statusStr = h.isMatched
        ? '✅ PERFECT MATCH (₹0 difference)'
        : (h.hasShortage
              ? '⚠️ SHORTAGE: -${CurrencyFormatter.format(h.variance.abs())}'
              : 'ℹ️ SURPLUS: +${CurrencyFormatter.format(h.variance)}');

    final lines = <String>[];
    if (h.count500 > 0)
      lines.add('₹500 × ${h.count500} = ₹${h.count500 * 500}');
    if (h.count200 > 0)
      lines.add('₹200 × ${h.count200} = ₹${h.count200 * 200}');
    if (h.count100 > 0)
      lines.add('₹100 × ${h.count100} = ₹${h.count100 * 100}');
    if (h.count50 > 0) lines.add('₹50 × ${h.count50} = ₹${h.count50 * 50}');
    if (h.count20 > 0) lines.add('₹20 × ${h.count20} = ₹${h.count20 * 20}');
    if (h.count10 > 0) lines.add('₹10 × ${h.count10} = ₹${h.count10 * 10}');
    if (h.coinsAmount > 0)
      lines.add('Coins = ${CurrencyFormatter.format(h.coinsAmount)}');

    final denomSection = lines.isNotEmpty
        ? lines.join('\n')
        : 'No physical notes entered';

    return '''
*CASH HANDOVER REPORT*
Date: $dateStr
Firm: ${h.businessName}
Salesman: ${h.salesmanName}
${h.vehicleNo.isEmpty ? '' : 'Vehicle: ${h.vehicleNo}\n'}Handed Over To: ${h.receivedByName}
--------------------------------------------------
*PHYSICAL CASH DENOMINATIONS:*
$denomSection
--------------------------------------------------
*CASH RECONCILIATION:*
Total Counted Cash:  ${CurrencyFormatter.format(h.totalCounted)}
System Cash Target:  ${CurrencyFormatter.format(h.totalExpected)}
Verification:        $statusStr
${h.remarks != null && h.remarks!.trim().isNotEmpty ? 'Note: ${h.remarks!.trim()}\n' : ''}--------------------------------------------------
_Daily Collection Pro Cash Verification_
'''
        .trim();
  }

  /// Keep report dates aligned with the run, including submissions after midnight.
  /// Never move today's receipts into yesterday's cash report.
  DateTime driverReportDate(UserModel driver, {DateTime? now}) {
    final current = now ?? DateTime.now();
    final today = DateTime(current.year, current.month, current.day);
    final hasTodaysWork = _deliveryDispatches.any((d) =>
        d.includesDriver(driver.id) && VehicleTeamReportService.sameDay(d.dispatchDate, today)) ||
        _collections.any((c) => VehicleTeamReportService.sameDay(c.collectedAt, today) &&
          (c.collectorId == driver.id || (c.collectorId.isEmpty && _matchesStaff(c.salesmanName, driver.plainName))));
    if (hasTodaysWork) return today;
    final unfinished = _deliveryDispatches.where((d) => d.includesDriver(driver.id) &&
        !isDispatchReported(d) && !DateTime(d.dispatchDate.year, d.dispatchDate.month, d.dispatchDate.day).isAfter(today)).toList()
      ..sort((a, b) => b.dispatchDate.compareTo(a.dispatchDate));
    if (unfinished.isEmpty) return today;
    final date = unfinished.first.dispatchDate;
    return DateTime(date.year, date.month, date.day);
  }

  // Vehicle reports preserve each collector's receipt ownership and aggregate once.
  List<DeliveryDispatchModel> vehicleAssignments(DateTime date, {String? driverId}) =>
      _deliveryDispatches.where((d) => !d.isCancelled && d.vehicleNo.trim().isNotEmpty &&
        VehicleTeamReportService.sameDay(d.dispatchDate, date) &&
        (driverId == null || d.includesDriver(driverId))).toList();

  Set<String> vehicleNumbersForDate(DateTime date, {String? collectorId}) => {
    for (final c in _collections) if (c.vehicleNo.isNotEmpty && VehicleTeamReportService.sameDay(c.collectedAt, date) && (collectorId == null || c.collectorId == collectorId)) c.vehicleNo,
  };

  List<CollectionModel> vehicleReceipts(DateTime date, String vehicle, {String? collectorId}) =>
      _collections.where((c) => VehicleTeamReportService.sameDay(c.collectedAt, date) &&
        VehicleTeamReportService.vehicleKey(c.vehicleNo) == VehicleTeamReportService.vehicleKey(vehicle) &&
        (collectorId == null || c.collectorId == collectorId)).toList();

  List<CashHandoverModel> vehicleReports(DateTime date, String vehicle) =>
      _cashHandovers.where((h) => h.vehicleNo.isNotEmpty &&
        VehicleTeamReportService.sameDay(h.date, date) &&
        VehicleTeamReportService.vehicleKey(h.vehicleNo) == VehicleTeamReportService.vehicleKey(vehicle)).toList();

  Map<String, String> vehicleCrew(DateTime date, String vehicle) {
    final key = VehicleTeamReportService.vehicleKey(vehicle);
    return {
      for (final d in vehicleAssignments(date).where((d) => VehicleTeamReportService.vehicleKey(d.vehicleNo) == key)) ...{
        d.driverId: d.driverName,
        if (d.secondDriverId.isNotEmpty) d.secondDriverId: d.secondDriverName,
      },
      for (final c in vehicleReceipts(date, vehicle)) if (c.collectorId.isNotEmpty) c.collectorId: c.salesmanName,
      for (final h in vehicleReports(date, vehicle)) if (h.collectorId.isNotEmpty) h.collectorId: h.salesmanName,
    };
  }

  VehicleCollectionModel? vehicleSettlement(DateTime date, String vehicle) => _vehicleCollections.where((v) =>
      v.isTeamSettlement && VehicleTeamReportService.sameDay(v.date, date) &&
      VehicleTeamReportService.vehicleKey(v.vehicleNo) == VehicleTeamReportService.vehicleKey(vehicle)).firstOrNull;

  Future<void> submitVehicleReport({
    required DateTime date,
    required String vehicle,
    required double countedCash,
    int count500 = 0,
    int count200 = 0,
    int count100 = 0,
    int count50 = 0,
    int count20 = 0,
    int count10 = 0,
    double coinsAmount = 0.0,
    String? remarks,
  }) => _businessWrite(() async {
    final user = _currentUser;
    if (user == null || !user.isDriver) throw StateError('Sign in with the assigned driver login.');
    if (!countedCash.isFinite || countedCash < 0) throw StateError('Enter a valid cash amount, zero or more.');
    final crew = vehicleCrew(date, vehicle);
    if (!crew.containsKey(user.id)) throw StateError('This vehicle is not assigned to you for this date.');
    final settled = vehicleSettlement(date, vehicle);
    if (settled != null && VehicleTeamReportService.sameSnapshot(settled.receiptCashPaise, VehicleTeamReportService.cashSnapshot(vehicleReceipts(date, vehicle)))) throw StateError('Office has already checked this vehicle report. Ask office to review it.');
    final receipts = vehicleReceipts(date, vehicle, collectorId: user.id);
    final cash = VehicleTeamReportService.cashSnapshot(receipts);
    // Do not count money already handed in through the older personal report.
    if (_cashHandovers.any((h) => h.vehicleNo.isEmpty &&
      VehicleTeamReportService.sameDay(h.date, date) && _matchesStaff(h.salesmanName, user.plainName))) {
      throw StateError('You already submitted a personal report for this date. Ask office to review that report before submitting by vehicle.');
    }
    final expected = VehicleTeamReportService.totalPaise(cash) / 100;
    final key = VehicleTeamReportService.vehicleKey(vehicle);
    final id = 'team_${DateFormat('yyyyMMdd').format(date)}_${Uri.encodeComponent(key)}_${Uri.encodeComponent(user.id)}';
    await saveCashHandover(CashHandoverModel(
      id: id,
      date: date,
      businessName: 'All',
      salesmanName: user.plainName,
      collectorId: user.id,
      vehicleNo: vehicle.trim(),
      receiptCashPaise: cash,
      count500: count500,
      count200: count200,
      count100: count100,
      count50: count50,
      count20: count20,
      count10: count10,
      coinsAmount: coinsAmount,
      totalExpected: expected,
      totalCounted: (countedCash * 100).round() / 100,
      variance: ((countedCash * 100).round() - VehicleTeamReportService.totalPaise(cash)) / 100,
      remarks: remarks,
    ));
  });

  Future<void> confirmVehicleCash({required DateTime date, required String vehicle,
    required double actualCash, required Set<String> responsibleIds,
    required Map<String, int> reviewedCashSnapshot}) => _businessWrite(() async {
    final user = _currentUser;
    if (user == null || !(user.isSuperAdmin || user.isOffice)) throw StateError('Office or Super Admin login required.');
    if (!actualCash.isFinite || actualCash < 0) throw StateError('Enter the actual cash received, zero or more.');
    final crew = vehicleCrew(date, vehicle);
    if (crew.isEmpty) throw StateError('No vehicle team found for this date.');
    if (responsibleIds.any((id) => !crew.containsKey(id))) throw StateError('Select people from this vehicle team only.');
    final snapshot = VehicleTeamReportService.cashSnapshot(vehicleReceipts(date, vehicle));
    if (!VehicleTeamReportService.sameSnapshot(snapshot, reviewedCashSnapshot)) throw StateError('Collections changed. Review the refreshed total and confirm again.');
    final reports = vehicleReports(date, vehicle);
    for (final id in crew.keys) {
      final report = reports.where((h) => h.collectorId == id).firstOrNull;
      final ownSnapshot = VehicleTeamReportService.cashSnapshot(vehicleReceipts(date, vehicle, collectorId: id));
      if (report == null) throw StateError('${crew[id]} has not submitted the vehicle report yet.');
      if (!VehicleTeamReportService.sameSnapshot(ownSnapshot, report.receiptCashPaise)) {
        throw StateError('${crew[id]} has new or changed collections. Ask them to submit the updated report first.');
      }
    }
    final expectedPaise = VehicleTeamReportService.totalPaise(snapshot);
    final actualPaise = (actualCash * 100).round();
    final shares = VehicleTeamReportService.splitShortage(expectedPaise - actualPaise, responsibleIds);
    final key = VehicleTeamReportService.vehicleKey(vehicle);
    await saveVehicleCollection(VehicleCollectionModel(
      id: 'team_${DateFormat('yyyyMMdd').format(date)}_${Uri.encodeComponent(key)}',
      date: date, vehicleNo: vehicle.trim(), employeeName: crew.values.join(' + '),
      receivedByName: user.plainName, confirmedById: user.id, isTeamSettlement: true,
      actualCash: actualPaise / 100, crewNames: crew, shortageSharesPaise: shares, receiptCashPaise: snapshot,
      bills: [VehicleBillEntry(billNumber: 'Vehicle system cash', amount: expectedPaise / 100)],
    ));
  });

  List<VehicleCollectionModel> shortagesForPerson(String userId, DateTime start, DateTime end) =>
      _vehicleCollections.where((v) => v.isTeamSettlement && (v.shortageSharesPaise[userId] ?? 0) > 0 &&
        !DateTime(v.date.year, v.date.month, v.date.day).isBefore(DateTime(start.year, start.month, start.day)) &&
        !DateTime(v.date.year, v.date.month, v.date.day).isAfter(DateTime(end.year, end.month, end.day))).toList()
        ..sort((a,b) => b.date.compareTo(a.date));

  // --- Vehicle Collection Operations ---
  Future<void> saveVehicleCollection(VehicleCollectionModel entry) async {
    _vehicleCollections.removeWhere((v) => v.id == entry.id);
    _vehicleCollections.insert(0, entry);
    _locallyDeletedVehicleCollectionIds.remove(entry.id);
    _dirtyVehicleCollectionIds.add(entry.id);
    await _storage.saveVehicleCollections(_vehicleCollections);
    await _storage.saveIdSet(
      _keyDeletedVehicleCollections,
      _locallyDeletedVehicleCollectionIds,
    );
    await _storage.saveIdSet(
      _keyDirtyVehicleCollections,
      _dirtyVehicleCollectionIds,
    );
    notifyListeners();

    final ok = await _supabase.saveVehicleCollection(entry);
    if (ok) {
      _dirtyVehicleCollectionIds.remove(entry.id);
      await _storage.saveIdSet(
        _keyDirtyVehicleCollections,
        _dirtyVehicleCollectionIds,
      );
    }
  }

  Future<void> deleteVehicleCollection(String id) async {
    _vehicleCollections.removeWhere((v) => v.id == id);
    _dirtyVehicleCollectionIds.remove(id);
    _locallyDeletedVehicleCollectionIds.add(id);
    await _storage.saveVehicleCollections(_vehicleCollections);
    await _storage.saveIdSet(
      _keyDirtyVehicleCollections,
      _dirtyVehicleCollectionIds,
    );
    await _storage.saveIdSet(
      _keyDeletedVehicleCollections,
      _locallyDeletedVehicleCollectionIds,
    );
    notifyListeners();

    final ok = await _supabase.deleteVehicleCollection(id);
    if (ok) {
      _locallyDeletedVehicleCollectionIds.remove(id);
      await _storage.saveIdSet(
        _keyDeletedVehicleCollections,
        _locallyDeletedVehicleCollectionIds,
      );
    }
  }

  VehicleCollectionModel? getLatestVehicleCollectionForDate(
    DateTime date, {
    String? vehicleNo,
  }) {
    final dateStr = DateFormat('yyyy-MM-dd').format(date);
    try {
      return _vehicleCollections.firstWhere((v) {
        if (v.isTeamSettlement) return false;
        final vDateStr = DateFormat('yyyy-MM-dd').format(v.date);
        final sameDate = vDateStr == dateStr;
        if (!sameDate) return false;
        if (vehicleNo != null && vehicleNo.isNotEmpty && vehicleNo != 'All') {
          return v.vehicleNo == vehicleNo;
        }
        return true;
      });
    } catch (_) {
      return null;
    }
  }

  String generateVehicleCollectionWhatsAppText(VehicleCollectionModel v) {
    return v.generateWhatsAppText();
  }

  // --- Vehicle & Employee Management Operations ---
  Future<void> addVehicle(String vehicleNo) async {
    final v = vehicleNo.trim().toUpperCase();
    if (v.isEmpty || _vehicles.any((x) => x.toUpperCase() == v)) return;
    _vehicles.add(v);
    _dirtyVehiclesFlag = true;
    await _storage.saveVehicles(_vehicles);
    await _storage.saveBoolFlag(_keyDirtyVehiclesFlag, true);
    notifyListeners();

    if (await _supabase.saveManagedVehicles(_vehicles)) {
      _dirtyVehiclesFlag = false;
      await _storage.saveBoolFlag(_keyDirtyVehiclesFlag, false);
    }
  }

  Future<void> deleteVehicle(String vehicleNo) async {
    _vehicles.removeWhere(
      (v) => v.toUpperCase() == vehicleNo.trim().toUpperCase(),
    );
    _dirtyVehiclesFlag = true;
    await _storage.saveVehicles(_vehicles);
    await _storage.saveBoolFlag(_keyDirtyVehiclesFlag, true);
    notifyListeners();

    if (await _supabase.saveManagedVehicles(_vehicles)) {
      _dirtyVehiclesFlag = false;
      await _storage.saveBoolFlag(_keyDirtyVehiclesFlag, false);
    }
  }

  Future<void> addEmployee(String employeeName) async {
    final name = employeeName.trim();
    if (name.isEmpty ||
        _employees.any((x) => x.toLowerCase() == name.toLowerCase()))
      return;
    _employees.add(name);
    _dirtyEmployeesFlag = true;
    await _storage.saveEmployees(_employees);
    await _storage.saveBoolFlag(_keyDirtyEmployeesFlag, true);
    notifyListeners();

    if (await _supabase.saveManagedEmployees(_employees)) {
      _dirtyEmployeesFlag = false;
      await _storage.saveBoolFlag(_keyDirtyEmployeesFlag, false);
    }
  }

  Future<void> deleteEmployee(String employeeName) async {
    _employees.removeWhere(
      (e) => e.trim().toLowerCase() == employeeName.trim().toLowerCase(),
    );
    _dirtyEmployeesFlag = true;
    await _storage.saveEmployees(_employees);
    await _storage.saveBoolFlag(_keyDirtyEmployeesFlag, true);
    notifyListeners();

    if (await _supabase.saveManagedEmployees(_employees)) {
      _dirtyEmployeesFlag = false;
      await _storage.saveBoolFlag(_keyDirtyEmployeesFlag, false);
    }
  }

  /// Adds or updates a Purchase Supplier / Creditor party and syncs across devices.
  Future<PurchasePartyModel> addPurchaseParty({
    String? existingId,
    required String name,
    String firm = 'Purva Enterprises',
    String gstin = '',
    String mobileNumber = '',
    String address = '',
  }) async {
    final cleanName = name.trim();
    final norm = cleanName.toLowerCase();
    final normalizedFirm = normalizeFirmName(firm).isNotEmpty
        ? normalizeFirmName(firm)
        : OrderCatalogService.purva;
    var existingIdx = existingId != null
        ? _purchaseParties.indexWhere((p) => p.id == existingId)
        : -1;
    if (existingIdx == -1) {
      existingIdx = _purchaseParties.indexWhere(
        (p) =>
            p.name.trim().toLowerCase() == norm &&
            normalizeFirmName(p.firm) == normalizedFirm,
      );
    }
    final party = PurchasePartyModel(
      id: existingIdx != -1
          ? _purchaseParties[existingIdx].id
          : 'pp_${_uuid.v4()}',
      name: cleanName,
      firm: normalizedFirm,
      gstin: gstin.trim().toUpperCase(),
      mobileNumber: mobileNumber.trim(),
      address: address.trim(),
      createdAt: existingIdx != -1
          ? _purchaseParties[existingIdx].createdAt
          : DateTime.now(),
    );
    if (existingIdx != -1) {
      _purchaseParties[existingIdx] = party;
    } else {
      _purchaseParties.insert(0, party);
    }
    _purchaseParties.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    _dirtyPurchasePartiesFlag = true;
    await _storage.savePurchaseParties(_purchaseParties);
    await _storage.saveBoolFlag(_keyDirtyPurchasePartiesFlag, true);
    notifyListeners();

    if (await _supabase.savePurchaseParties(_purchaseParties)) {
      _dirtyPurchasePartiesFlag = false;
      await _storage.saveBoolFlag(_keyDirtyPurchasePartiesFlag, false);
    }
    return party;
  }

  Future<void> deletePurchaseParty(String partyId) async {
    final removed = _purchaseParties.any((p) => p.id == partyId);
    if (!removed) return;
    _purchaseParties.removeWhere((p) => p.id == partyId);
    _dirtyPurchasePartiesFlag = true;
    await _storage.savePurchaseParties(_purchaseParties);
    await _storage.saveBoolFlag(_keyDirtyPurchasePartiesFlag, true);
    notifyListeners();

    if (await _supabase.savePurchaseParties(_purchaseParties)) {
      _dirtyPurchasePartiesFlag = false;
      await _storage.saveBoolFlag(_keyDirtyPurchasePartiesFlag, false);
    }
  }

  /// Adds or updates a full Tally Accounting Ledger master (all 34 Tally groups) and syncs across devices.
  Future<TallyLedgerModel> addTallyLedger(TallyLedgerModel draft) async {
    final cleanName = draft.name.trim();
    final norm = cleanName.toLowerCase();
    final existingIdx = _tallyLedgers.indexWhere(
      (l) =>
          l.id == draft.id ||
          (l.name.trim().toLowerCase() == norm &&
              l.firm.trim().toLowerCase() == draft.firm.trim().toLowerCase()),
    );
    final saved = draft.copyWith(
      id: existingIdx != -1
          ? _tallyLedgers[existingIdx].id
          : (draft.id.isNotEmpty ? draft.id : 'tled_${_uuid.v4()}'),
      name: cleanName,
      gstin: draft.gstin.trim().toUpperCase(),
      panNo: draft.panNo.trim().toUpperCase(),
      createdAt: existingIdx != -1
          ? _tallyLedgers[existingIdx].createdAt
          : draft.createdAt,
    );
    if (existingIdx != -1) {
      _tallyLedgers[existingIdx] = saved;
    } else {
      _tallyLedgers.insert(0, saved);
    }
    _tallyLedgers.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    _dirtyTallyLedgersFlag = true;
    await _storage.saveTallyLedgers(_tallyLedgers);
    await _storage.saveBoolFlag(_keyDirtyTallyLedgersFlag, true);
    notifyListeners();

    if (await _supabase.saveTallyLedgers(_tallyLedgers)) {
      _dirtyTallyLedgersFlag = false;
      await _storage.saveBoolFlag(_keyDirtyTallyLedgersFlag, false);
    }
    return saved;
  }

  Future<void> deleteTallyLedger(String ledgerId) async {
    final existed = _tallyLedgers.any((l) => l.id == ledgerId);
    if (!existed) return;
    _tallyLedgers.removeWhere((l) => l.id == ledgerId);
    _dirtyTallyLedgersFlag = true;
    await _storage.saveTallyLedgers(_tallyLedgers);
    await _storage.saveBoolFlag(_keyDirtyTallyLedgersFlag, true);
    notifyListeners();

    if (await _supabase.saveTallyLedgers(_tallyLedgers)) {
      _dirtyTallyLedgersFlag = false;
      await _storage.saveBoolFlag(_keyDirtyTallyLedgersFlag, false);
    }
  }

  // --- Sales Order Operations ---
  List<SalesOrderModel> getAccessibleSalesOrders(UserModel? user) {
    if (user == null || user.isSuperAdmin || user.isOffice) {
      return _salesOrders;
    }
    final assigned = user.effectiveAssignedRouteIds.toSet();
    final plain = user.plainName.toLowerCase().trim();
    final full = user.name.toLowerCase().trim();
    return _salesOrders.where((o) {
      final orderStaff = o.salesmanName.toLowerCase().trim();
      final isOwn = orderStaff == plain || orderStaff == full;
      return isOwn || assigned.contains(o.routeId);
    }).toList();
  }

  void _syncOpenOrderStockReservations() {
    OrderCatalogService.setReservedOrderStock(_salesOrders);
  }

  bool _canSplitOrderByFirm(SalesOrderModel order) {
    if (order.isNoOrder) return false;
    final st = order.status.trim().toLowerCase();
    if (st == 'billed' ||
        st == 'delivered' ||
        st == 'cancelled' ||
        st == 'canceled') {
      return false;
    }
    final hasLiveBill = _salesBills.any(
      (b) =>
          b.orderId == order.id &&
          b.status.trim().toLowerCase() != 'cancelled' &&
          b.status.trim().toLowerCase() != 'canceled',
    );
    return !hasLiveBill;
  }

  /// Splits any unbilled mixed-firm order (or corrects a mis-tagged single-firm
  /// order) into clean firm-pure Purva Enterprises and Manas Sales orders so ERP
  /// and Orders Master keep both firms strictly separated.
  Future<bool> _normalizeMixedFirmOrders({
    bool pushDirtyToCloud = false,
  }) async {
    final effectiveTombstones = {
      ..._locallyDeletedOrderIds,
      ..._cloudDeletedOrderIds,
      ..._sessionDeletedOrderIds,
    };
    final existingIds = {for (final o in _salesOrders) o.id};
    final List<SalesOrderModel> nextOrders = [];
    final Set<String> seenIds = {};
    final List<SalesOrderModel> changedToPush = [];
    bool changed = false;

    for (final ord in _salesOrders) {
      if (!_canSplitOrderByFirm(ord)) {
        if (seenIds.add(ord.id)) nextOrders.add(ord);
        continue;
      }
      final slices = SalesOrderModel.splitByFirm(
        ord,
        resolveCatalogFirm: (it) =>
            OrderCatalogService.findProductById(it.productId)?.firm,
        keepOriginalPrimaryId: true,
      );
      if (slices.length == 1 && slices.single.firm == ord.firm) {
        if (seenIds.add(ord.id)) nextOrders.add(ord);
        continue;
      }

      changed = true;
      final now = DateTime.now();
      for (final rawSlice in slices) {
        if (rawSlice.id != ord.id &&
            effectiveTombstones.contains(rawSlice.id)) {
          continue;
        }
        // If another device already created & synced this deterministic secondary
        // slice, keep the existing cloud/local copy rather than overwriting it.
        if (rawSlice.id != ord.id && existingIds.contains(rawSlice.id)) {
          continue;
        }
        final slice = rawSlice.copyWith(updatedAt: now);
        if (seenIds.add(slice.id)) {
          nextOrders.add(slice);
          _dirtyOrderIds.add(slice.id);
          changedToPush.add(slice);
        }
      }
    }

    if (!changed) return false;
    nextOrders.sort((a, b) => b.orderDate.compareTo(a.orderDate));
    _salesOrders = nextOrders;
    _syncOpenOrderStockReservations();
    await _storage.saveSalesOrders(_salesOrders);
    await _storage.saveIdSet(_keyDirtyOrders, _dirtyOrderIds);

    if (pushDirtyToCloud && changedToPush.isNotEmpty) {
      if (await _supabase.saveSalesOrdersBulk(changedToPush)) {
        for (final s in changedToPush) {
          _dirtyOrderIds.remove(s.id);
        }
        await _storage.saveIdSet(_keyDirtyOrders, _dirtyOrderIds);
      }
    }
    return true;
  }

  /// Saves an outlet booking session, automatically separating Purva Enterprises
  /// and Manas Sales products into firm-pure ERP orders while preserving edits.
  Future<List<SalesOrderModel>> saveBookingOrdersByFirm(
    SalesOrderModel rawOrder, {
    Map<String, SalesOrderModel>? existingOrdersByFirm,
  }) async {
    final isSingleExistingEdit =
        existingOrdersByFirm != null && existingOrdersByFirm.length == 1;
    final slices = rawOrder.isNoOrder
        ? <SalesOrderModel>[rawOrder]
        : SalesOrderModel.splitByFirm(
            rawOrder,
            resolveCatalogFirm: (it) =>
                OrderCatalogService.findProductById(it.productId)?.firm,
            keepOriginalPrimaryId: isSingleExistingEdit,
          );

    final List<SalesOrderModel> savedOrders = [];
    final Set<String> activeFirms = {};
    for (final slice in slices) {
      activeFirms.add(slice.firm);
      final prevForFirm = existingOrdersByFirm?[slice.firm];
      final resolved = prevForFirm != null
          ? slice.copyWith(
              id: prevForFirm.id,
              orderNumber: prevForFirm.orderNumber,
              salesmanName: prevForFirm.salesmanName,
              salesmanPhone: prevForFirm.salesmanPhone,
              orderDate: prevForFirm.orderDate,
              status: slice.isNoOrder
                  ? 'No Order'
                  : (prevForFirm.isNoOrder ? 'Booked' : prevForFirm.status),
              clearNoOrderReason: !slice.isNoOrder && prevForFirm.isNoOrder,
              updatedAt: DateTime.now(),
            )
          : slice;
      await _saveSingleSalesOrder(resolved);
      savedOrders.add(resolved);
    }

    if (existingOrdersByFirm != null) {
      for (final entry in existingOrdersByFirm.entries) {
        if (!activeFirms.contains(entry.key)) {
          await deleteSalesOrder(entry.value.id);
        }
      }
    }
    return savedOrders;
  }

  Future<void> addSalesOrder(SalesOrderModel order) async {
    if (_canSplitOrderByFirm(order)) {
      final slices = SalesOrderModel.splitByFirm(
        order,
        resolveCatalogFirm: (it) =>
            OrderCatalogService.findProductById(it.productId)?.firm,
        keepOriginalPrimaryId: true,
      );
      if (slices.length > 1 || slices.single.firm != order.firm) {
        for (final slice in slices) {
          await _saveSingleSalesOrder(slice);
        }
        return;
      }
    }
    await _saveSingleSalesOrder(order);
  }

  Future<void> _saveSingleSalesOrder(SalesOrderModel order) async {
    final isEdit = _salesOrders.any((o) => o.id == order.id);
    final savedOrder = isEdit
        ? order.copyWith(updatedAt: DateTime.now())
        : order;
    _salesOrders.removeWhere((o) => o.id == savedOrder.id);
    _salesOrders.insert(0, savedOrder);
    _syncOpenOrderStockReservations();
    _locallyDeletedOrderIds.remove(savedOrder.id);
    _cloudDeletedOrderIds.remove(savedOrder.id);
    _sessionDeletedOrderIds.remove(savedOrder.id);
    _dirtyOrderIds.add(savedOrder.id);
    await _storage.saveSalesOrders(_salesOrders);
    await _storage.saveIdSet(_keyDeletedOrders, _locallyDeletedOrderIds);
    await _storage.saveIdSet(_keyCloudDeletedOrders, _cloudDeletedOrderIds);
    await _storage.saveIdSet(_keyDirtyOrders, _dirtyOrderIds);
    await _storage.flushDesktopVaultNow();
    notifyListeners();

    if (await _supabase.saveSalesOrder(savedOrder)) {
      _dirtyOrderIds.remove(savedOrder.id);
      await _storage.saveIdSet(_keyDirtyOrders, _dirtyOrderIds);
    }

    // Record order booking / no-order visit onto staff chronological timeline
    if (!isEdit || savedOrder.isNoOrder) {
      try {
        final shop = getShopById(savedOrder.shopId);
        final lat =
            savedOrder.visitLatitude ??
            shop?.latitude ??
            _currentUser?.latitude;
        final lng =
            savedOrder.visitLongitude ??
            shop?.longitude ??
            _currentUser?.longitude;
        if (lat != null && lng != null && lat != 0.0 && lng != 0.0) {
          final locTag = savedOrder.visitedOnLocation == true
              ? 'On Location${savedOrder.formattedVisitDistance.isNotEmpty ? " (${savedOrder.formattedVisitDistance})" : ""}'
              : (savedOrder.visitedOnLocation == false
                    ? 'Remote (${savedOrder.formattedVisitDistance} away)'
                    : '');
          final baseDetails = savedOrder.isNoOrder
              ? 'No Order: ${savedOrder.noOrderReason ?? "Not specified"}'
              : 'Order #${savedOrder.orderNumber} (${savedOrder.items.length} items, ${savedOrder.totalCases} CS ${savedOrder.totalLooseUnits} UT)';
          final detailsText = locTag.isNotEmpty
              ? '$baseDetails • $locTag'
              : baseDetails;
          final tlEntry = LocationTimelineEntry(
            id: 'tl_${_currentUser?.id ?? "staff"}_ord_${savedOrder.id}_${DateTime.now().millisecondsSinceEpoch}',
            userId: _currentUser?.id ?? 'staff',
            staffName: savedOrder.salesmanName.isNotEmpty
                ? savedOrder.salesmanName
                : (_currentUser?.name ?? 'Sales'),
            staffRole: _currentUser?.role.name ?? 'order',
            timestamp: savedOrder.orderDate,
            latitude: lat,
            longitude: lng,
            landmark: shop?.name ?? savedOrder.shopName,
            eventType: savedOrder.isNoOrder ? 'noOrder' : 'orderBooked',
            details: detailsText,
            amount: savedOrder.totalAmount > 0 ? savedOrder.totalAmount : null,
            shopName: savedOrder.shopName,
            routeName: savedOrder.routeName,
            billNumber: savedOrder.orderNumber,
          );
          final inserted = await _storage.addLocationTimelineEntry(
            tlEntry,
            minDuplicateSeconds: 5,
            minMovedDegrees: 0.00001,
          );
          if (inserted) {
            final pendingTl = await _storage.loadIdSet(
              StorageService.keyPendingTimelineIds,
            );
            pendingTl.add(tlEntry.id);
            await _storage.saveIdSet(
              StorageService.keyPendingTimelineIds,
              pendingTl,
            );
            if (await _supabase.saveLocationTimelineEntry(tlEntry)) {
              pendingTl.remove(tlEntry.id);
              await _storage.saveIdSet(
                StorageService.keyPendingTimelineIds,
                pendingTl,
              );
            }
          }
        }
      } catch (e) {
        debugPrint('Timeline order log notice: $e');
      }
    }
  }

  Future<void> updateSalesOrderStatus(String orderId, String status) async {
    if (status.trim().toLowerCase() == 'cancelled') {
      await cancelSalesOrder(orderId);
      return;
    }
    final idx = _salesOrders.indexWhere((o) => o.id == orderId);
    if (idx == -1) return;
    if (_salesOrders[idx].status.trim().toLowerCase() == 'cancelled') return;
    final updated = _salesOrders[idx].copyWith(
      status: status,
      updatedAt: DateTime.now(),
    );
    await addSalesOrder(updated);
  }

  Future<SalesCancellationResult> cancelSalesOrder(
    String orderId, {
    String? note,
  }) async {
    final idx = _salesOrders.indexWhere((o) => o.id == orderId);
    if (idx == -1) return SalesCancellationResult.notFound;
    final order = _salesOrders[idx];
    if (order.status.trim().toLowerCase() == 'cancelled') {
      return SalesCancellationResult.alreadyCancelled;
    }

    final linkedBill = _salesBills.where((bill) {
      return bill.orderId == order.id &&
          bill.status.trim().toLowerCase() != 'cancelled';
    }).firstOrNull;
    if (linkedBill != null) {
      return cancelSalesBill(linkedBill.id, note: note);
    }

    final trimmedNote = note?.trim() ?? '';
    final existingNote = order.notes?.trim() ?? '';
    final updatedNote = trimmedNote.isEmpty
        ? order.notes
        : (existingNote.isEmpty
              ? trimmedNote
              : (existingNote.contains(trimmedNote)
                    ? existingNote
                    : '$existingNote • $trimmedNote'));
    final cancelledOrder = order.copyWith(
      status: 'Cancelled',
      notes: updatedNote,
      updatedAt: DateTime.now(),
    );
    _salesOrders[idx] = cancelledOrder;
    _syncOpenOrderStockReservations();
    _dirtyOrderIds.add(cancelledOrder.id);
    await _storage.saveSalesOrders(_salesOrders);
    await _storage.saveIdSet(_keyDirtyOrders, _dirtyOrderIds);
    await _storage.flushDesktopVaultNow();
    notifyListeners();
    if (await _supabase.saveSalesOrder(cancelledOrder)) {
      _dirtyOrderIds.remove(cancelledOrder.id);
      await _storage.saveIdSet(_keyDirtyOrders, _dirtyOrderIds);
      await _storage.flushDesktopVaultNow();
    }
    return SalesCancellationResult.cancelled;
  }

  Future<bool> deleteSalesOrder(String orderId) async {
    _salesOrders.removeWhere((o) => o.id == orderId);
    _syncOpenOrderStockReservations();
    _dirtyOrderIds.remove(orderId);
    _locallyDeletedOrderIds.add(orderId);
    _cloudDeletedOrderIds.add(orderId);
    _sessionDeletedOrderIds.add(orderId);
    await _storage.saveSalesOrders(_salesOrders);
    await _storage.saveIdSet(_keyDirtyOrders, _dirtyOrderIds);
    await _storage.saveIdSet(_keyDeletedOrders, _locallyDeletedOrderIds);
    await _storage.saveIdSet(_keyCloudDeletedOrders, _cloudDeletedOrderIds);
    await _storage.flushDesktopVaultNow();
    notifyListeners();

    final deletedInCloud = await _supabase.deleteSalesOrder(orderId);
    if (deletedInCloud) {
      _locallyDeletedOrderIds.remove(orderId);
      await _storage.saveIdSet(_keyDeletedOrders, _locallyDeletedOrderIds);
      await _supabase.saveDeletedOrderTombstones(
        _cloudDeletedOrderIds.toList(),
      );
    }
    return deletedInCloud;
  }

  Future<int> deleteSalesOrdersBulk(List<String> orderIds) async {
    final ids = orderIds.where((id) => id.trim().isNotEmpty).toSet();
    if (ids.isEmpty) return 0;
    final before = _salesOrders.length;
    _salesOrders.removeWhere((o) => ids.contains(o.id));
    final removedCount = before - _salesOrders.length;
    if (removedCount <= 0) return 0;
    _syncOpenOrderStockReservations();
    _dirtyOrderIds.removeAll(ids);
    _locallyDeletedOrderIds.addAll(ids);
    _cloudDeletedOrderIds.addAll(ids);
    _sessionDeletedOrderIds.addAll(ids);
    await _storage.saveSalesOrders(_salesOrders);
    await _storage.saveIdSet(_keyDirtyOrders, _dirtyOrderIds);
    await _storage.saveIdSet(_keyDeletedOrders, _locallyDeletedOrderIds);
    await _storage.saveIdSet(_keyCloudDeletedOrders, _cloudDeletedOrderIds);
    await _storage.flushDesktopVaultNow();
    notifyListeners();

    if (await _supabase.deleteSalesOrdersBulk(ids.toList())) {
      _locallyDeletedOrderIds.removeAll(ids);
      await _storage.saveIdSet(_keyDeletedOrders, _locallyDeletedOrderIds);
      await _supabase.saveDeletedOrderTombstones(
        _cloudDeletedOrderIds.toList(),
      );
    }
    return removedCount;
  }

  // --- Customer History for Order Screen ---
  List<SalesOrderModel> getPreviousOrdersForShop(
    String shopId, {
    int limit = 3,
    bool includeCancelled = false,
  }) {
    final matches = _salesOrders.where((o) {
      if (o.shopId != shopId) return false;
      if (!includeCancelled) {
        final s = o.status.trim().toLowerCase();
        if (s == 'cancelled' || s == 'canceled') return false;
      }
      return true;
    }).toList();
    matches.sort((a, b) => b.orderDate.compareTo(a.orderDate));
    return matches.take(limit).toList();
  }

  List<PendingBillModel> getPreviousBillsForShop(
    String shopId, {
    int limit = 3,
  }) {
    final matches = _pendingBills.where((b) => b.shopId == shopId).toList();
    matches.sort((a, b) => b.billDate.compareTo(a.billDate));
    return matches.take(limit).toList();
  }

  // --- Custom Product Master Management ---
  Future<CatalogProduct> _offloadProductPhotoToCloud(
    CatalogProduct product,
  ) async {
    if (product.photoUrl != null && product.photoUrl!.trim().isNotEmpty) {
      return product.photoBase64 != null
          ? product.copyWith(clearPhotoBase64: true)
          : product;
    }
    final rawB64 = product.photoBase64;
    if (rawB64 == null || rawB64.trim().isEmpty) {
      return product;
    }
    final rawBytes = ImageCompressHelper.safeBase64Decode(rawB64);
    if (rawBytes == null || rawBytes.isEmpty) {
      return product.copyWith(clearPhotoBase64: true);
    }

    final uploadedUrl = await _supabase.uploadProductPhoto(
      productId: product.id,
      imageBytes: rawBytes,
    );
    if (uploadedUrl != null && uploadedUrl.trim().isNotEmpty) {
      return product.copyWith(photoUrl: uploadedUrl, clearPhotoBase64: true);
    }

    // Fallback when offline or cloud bucket isn't ready yet: shrink oversized photos to crisp thumbnail
    final compactB64 = ImageCompressHelper.compressProductPhotoBase64(rawBytes);
    if (compactB64.length < rawB64.length) {
      return product.copyWith(photoBase64: compactB64);
    }
    return product;
  }

  /// Checks whether Supabase Storage `product-images` bucket is writable.
  Future<bool> checkProductPhotoBucketReady({bool forceRefresh = false}) =>
      _supabase.checkProductImagesBucketReady(forceRefresh: forceRefresh);

  /// Moves inline base64 product photos into Supabase Storage (`product-images`) and
  /// compacts any remaining inline photos so 700+ products never bloat the DB or browser.
  Future<({int migrated, int compacted, int failed, bool bucketReady})>
  migrateProductPhotosToCloud({
    void Function(int done, int total)? onProgress,
  }) async {
    final targets = _customProducts
        .where((p) => p.photoBase64 != null && p.photoBase64!.trim().isNotEmpty)
        .toList();
    if (targets.isEmpty) {
      final ready = await _supabase.checkProductImagesBucketReady(
        forceRefresh: true,
      );
      return (migrated: 0, compacted: 0, failed: 0, bucketReady: ready);
    }

    int migrated = 0;
    int compacted = 0;
    int failed = 0;
    bool bucketReady = false;
    final updatedBatch = <CatalogProduct>[];

    for (int i = 0; i < targets.length; i++) {
      final orig = targets[i];
      try {
        final next = await _offloadProductPhotoToCloud(orig);
        final becameUrl =
            next.photoUrl != null &&
            next.photoUrl!.trim().isNotEmpty &&
            (next.photoBase64 == null || next.photoBase64!.isEmpty);
        if (becameUrl) {
          bucketReady = true;
          migrated++;
        } else if (next.photoBase64 != orig.photoBase64) {
          compacted++;
        } else {
          failed++;
        }

        if (_productsDiffer(next, orig)) {
          final idx = _customProducts.indexWhere((x) => x.id == orig.id);
          if (idx != -1) {
            _customProducts[idx] = next;
          }
          OrderCatalogService.addCustomProduct(next);
          _dirtyProductIds.add(next.id);
          updatedBatch.add(next);
        }
      } catch (_) {
        failed++;
      }
      onProgress?.call(i + 1, targets.length);
    }

    if (updatedBatch.isNotEmpty) {
      await _storage.saveCustomProducts(_customProducts);
      await _storage.saveIdSet(_keyDirtyProducts, _dirtyProductIds);
      notifyListeners();
      if (await _supabase.saveCustomProductsBulk(updatedBatch)) {
        _dirtyProductIds.removeAll(updatedBatch.map((p) => p.id));
        await _storage.saveIdSet(_keyDirtyProducts, _dirtyProductIds);
      }
    }

    if (!bucketReady) {
      bucketReady = await _supabase.checkProductImagesBucketReady(
        forceRefresh: true,
      );
    }
    return (
      migrated: migrated,
      compacted: compacted,
      failed: failed,
      bucketReady: bucketReady,
    );
  }

  static String _rateSnapshotKey(String productId, [String? variantLabel]) {
    final normId = productId.trim().toLowerCase();
    final normVar = (variantLabel ?? '').trim().toLowerCase();
    return normVar.isEmpty ? normId : '$normId::$normVar';
  }

  Map<String, double> _snapshotProductRates([
    Iterable<CatalogProduct>? products,
  ]) {
    final map = <String, double>{};
    for (final p in products ?? OrderCatalogService.allProducts) {
      map[_rateSnapshotKey(p.id)] = p.rate;
      for (final v in p.variants) {
        map[_rateSnapshotKey(p.id, v.label)] = v.rate;
      }
    }
    return map;
  }

  Set<String> _diffChangedRateKeys(
    Map<String, double> before,
    Iterable<CatalogProduct> afterProducts,
  ) {
    final changed = <String>{};
    for (final p in afterProducts) {
      changed.addAll(_collectChangedRateKeys(before, p));
    }
    return changed;
  }

  Set<String> _collectChangedRateKeys(
    Map<String, double> before,
    CatalogProduct updated, {
    List<CatalogProduct> replacedProducts = const [],
  }) {
    final changed = <String>{};
    final baseKey = _rateSnapshotKey(updated.id);
    double? oldBase = before[baseKey];
    if (oldBase == null) {
      for (final rep in replacedProducts) {
        oldBase = before[_rateSnapshotKey(rep.id)];
        if (oldBase != null) break;
      }
    }
    if (oldBase != null && (oldBase - updated.rate).abs() > 0.0001) {
      changed.add(baseKey);
      for (final rep in replacedProducts) {
        changed.add(_rateSnapshotKey(rep.id));
      }
    }

    for (final v in updated.variants) {
      final vKey = _rateSnapshotKey(updated.id, v.label);
      double? oldVar = before[vKey];
      if (oldVar == null) {
        for (final rep in replacedProducts) {
          oldVar = before[_rateSnapshotKey(rep.id, v.label)];
          if (oldVar != null) break;
        }
      }
      final cmpRate = oldVar ?? oldBase;
      if (cmpRate != null && (cmpRate - v.rate).abs() > 0.0001) {
        changed.add(vKey);
        for (final rep in replacedProducts) {
          changed.add(_rateSnapshotKey(rep.id, v.label));
        }
      }
    }
    return changed;
  }

  OrderItem? _repriceOrderItemFromCatalog(
    OrderItem item,
    String firm, {
    Set<String>? onlyChangedRateKeys,
  }) {
    if (item.isFreeGift || item.customRateLock) return null;
    final target = OrderCatalogService.resolveOrderItemTarget(
      item,
      firm: firm,
    );
    if (!target.hasCatalogTarget) return null;
    final effPid = target.product?.id ?? item.productId;
    final effVarLabel = target.variant?.label ?? item.variantLabel;
    if (onlyChangedRateKeys != null &&
        !onlyChangedRateKeys.contains(_rateSnapshotKey(effPid, effVarLabel)) &&
        !onlyChangedRateKeys.contains(_rateSnapshotKey(effPid)) &&
        !onlyChangedRateKeys.contains(
          _rateSnapshotKey(item.productId, item.variantLabel),
        ) &&
        !onlyChangedRateKeys.contains(_rateSnapshotKey(item.productId))) {
      return null;
    }

    final pricing = OrderCatalogService.getLivePricing(
      effPid,
      variantLabel: effVarLabel,
    );
    final newCatalogRate = pricing.rate > 0
        ? pricing.rate
        : pricing.purchaseRate;
    if (newCatalogRate <= 0) return null;

    var nextRate = newCatalogRate;
    var nextDiscountPercent = item.discountPercent;
    if (item.gheeMarginPerKg > 0) {
      final rev = GowardhanGheeHelper.reverseFromMarginPerKg(
        mrp: pricing.mrp > 0 ? pricing.mrp : (target.product?.mrp ?? 0.0),
        catalogRate: newCatalogRate,
        gstPercent: pricing.gstPercent,
        unitsPerKg: item.gheeUnitsPerKg,
        marginPerKg: item.gheeMarginPerKg,
      );
      nextRate = rev.rate;
      nextDiscountPercent = rev.discountPercent;
    } else if (item.schemePerCase > 0) {
      final upc = item.unitsPerCase > 1
          ? item.unitsPerCase
          : (pricing.unitsPerCase > 1 ? pricing.unitsPerCase : 1);
      nextDiscountPercent = OrderItem.discountPercentForCaseScheme(
        schemePerCase: item.schemePerCase,
        rate: nextRate,
        gstPercent: pricing.gstPercent > 0
            ? pricing.gstPercent
            : item.gstPercent,
        unitsPerCase: upc,
      );
    }

    if ((nextRate - item.rate).abs() <= 0.0001 &&
        (nextDiscountPercent - item.discountPercent).abs() <= 0.0001) {
      return null;
    }

    return item.copyWith(
      rate: nextRate,
      discountPercent: nextDiscountPercent,
    );
  }

  /// Safely re-prices only open `'Booked'` orders when catalog rates change,
  /// preserving billed/cancelled/delivered records, free gifts, and manual
  /// Load Sheet overrides (`customRateLock`).
  Future<int> _syncBookedOrderRatesForCatalogUpdates({
    Set<String>? changedRateKeys,
    Set<String>? orderIds,
    bool notify = true,
  }) async {
    if (changedRateKeys != null && changedRateKeys.isEmpty) return 0;

    final liveBillOrderIds = <String>{
      for (final b in _salesBills)
        if (b.orderId != null &&
            b.orderId!.trim().isNotEmpty &&
            b.status.trim().toLowerCase() != 'cancelled' &&
            b.status.trim().toLowerCase() != 'canceled')
          b.orderId!,
    };

    final now = DateTime.now();
    final changedOrders = <SalesOrderModel>[];

    for (int i = 0; i < _salesOrders.length; i++) {
      final ord = _salesOrders[i];
      if (orderIds != null && !orderIds.contains(ord.id)) continue;
      final statusLow = ord.status.trim().toLowerCase();
      if (ord.isNoOrder ||
          statusLow != 'booked' ||
          liveBillOrderIds.contains(ord.id)) {
        continue;
      }

      var ordChanged = false;
      final nextItems = <OrderItem>[];
      for (final it in ord.items) {
        final repriced = _repriceOrderItemFromCatalog(
          it,
          ord.firm,
          onlyChangedRateKeys: changedRateKeys,
        );
        if (repriced != null) {
          nextItems.add(repriced);
          ordChanged = true;
        } else {
          nextItems.add(it);
        }
      }
      if (!ordChanged) continue;

      final nextAmt = double.parse(
        nextItems.fold<double>(0.0, (s, item) => s + item.subtotal).toStringAsFixed(2),
      );
      final updated = ord.copyWith(
        items: nextItems,
        totalAmount: nextAmt,
        updatedAt: now,
      );
      _salesOrders[i] = updated;
      _dirtyOrderIds.add(updated.id);
      changedOrders.add(updated);
    }

    if (changedOrders.isEmpty) return 0;

    _syncOpenOrderStockReservations();
    await _storage.saveSalesOrders(_salesOrders);
    await _storage.saveIdSet(_keyDirtyOrders, _dirtyOrderIds);
    if (notify) {
      notifyListeners();
    }

    Future<void> pushChangedOrders() async {
      if (!_supabase.isInitialized || changedOrders.isEmpty) return;
      if (await _supabase.saveSalesOrdersBulk(changedOrders)) {
        for (final ord in changedOrders) {
          _dirtyOrderIds.remove(ord.id);
        }
        await _storage.saveIdSet(_keyDirtyOrders, _dirtyOrderIds);
      }
    }

    if (_businessTransactionActive) {
      _afterBusinessCommit.add(pushChangedOrders);
    } else {
      await pushChangedOrders();
    }
    return changedOrders.length;
  }

  /// Syncs open `'Booked'` orders to current catalog sale rates (triggered by
  /// user action in ERP `Order -> Bill`). Returns the number of updated orders.
  Future<int> syncBookedOrderRatesWithCatalog({
    Iterable<String>? orderIds,
  }) => _businessWrite<int>(() async {
    final targetIds = orderIds?.toSet();
    return _syncBookedOrderRatesForCatalogUpdates(
      orderIds: targetIds,
      notify: true,
    );
  });

  Future<bool> addCustomProduct(
    CatalogProduct incomingProduct,
  ) async {
    await _businessWrite<void>(() async {
      final product = OrderCatalogService.applyPurvaTaxDefaults(
        _withoutBatchTrackingForSupportedFirms(incomingProduct),
      );
      final preRateSnapshot = _snapshotProductRates();
      final key = OrderCatalogService.skuKey(product);
      final replacedDuplicates = _customProducts
          .where(
            (p) => p.id != product.id && OrderCatalogService.skuKey(p) == key,
          )
          .toList();
      final duplicateIds = replacedDuplicates.map((p) => p.id).toList();

      _customProducts.removeWhere(
        (p) => p.id == product.id || OrderCatalogService.skuKey(p) == key,
      );
      _customProducts.add(product);
      OrderCatalogService.addCustomProduct(product);
      _productMutationRev[product.id] =
          (_productMutationRev[product.id] ?? 0) + 1;

      _locallyDeletedProductIds.remove(product.id);
      _sessionDeletedProductIds.remove(product.id);
      final wasHidden = _hiddenProductIds.remove(product.id);
      if (wasHidden) {
        OrderCatalogService.setHiddenProductIds(_hiddenProductIds);
        _dirtyHiddenProductsFlag = true;
        await _storage.saveIdSet(_keyHiddenProducts, _hiddenProductIds);
        await _storage.saveBoolFlag(_keyDirtyHiddenProductsFlag, true);
      }
      _dirtyProductIds.add(product.id);
      for (final dupId in duplicateIds) {
        _dirtyProductIds.remove(dupId);
        _locallyDeletedProductIds.add(dupId);
      }

      final changedRateKeys = _collectChangedRateKeys(
        preRateSnapshot,
        product,
        replacedProducts: replacedDuplicates,
      );
      if (changedRateKeys.isNotEmpty) {
        await _syncBookedOrderRatesForCatalogUpdates(
          changedRateKeys: changedRateKeys,
          notify: false,
        );
      }

      await _storage.saveCustomProducts(_customProducts);
      await _storage.saveIdSet(_keyDeletedProducts, _locallyDeletedProductIds);
      await _storage.saveIdSet(_keyDirtyProducts, _dirtyProductIds);
      await _storage.flushDesktopVaultNow();
      _syncOpenOrderStockReservations();
      notifyListeners();
    });

    // The commit above records inventory movements and persists the outbox.
    // Upload that committed version through the serialized sync engine. Calling
    // saveCustomProduct inside _businessWrite is deliberately blocked by the
    // service and used to report every online edit as a failed cloud save.
    // Nested writes leave uploading to the outer transaction's scheduled sync.
    if (_businessTransactionActive || Zone.current[_syncZone] == this) {
      return false;
    }
    await syncAllWithCloud(
      notify: false,
      syncShopsAndRoutes: false,
      scopes: const <String>{},
    );
    return !_dirtyProductIds.contains(incomingProduct.id) &&
        !_locallyDeletedProductIds.contains(incomingProduct.id);
  }

  /// Explicit purchase-screen master edit. AI/import/savePurchaseBill never
  /// calls this operation. A replacement pack receives its own stock identity.
  Future<CatalogProduct> savePurchaseProductDetails({
    required String productId,
    String? variantLabel,
    required String name,
    required double mrp,
    required double saleRate,
    required int unitsPerCase,
    required String packing,
    bool newVersion = false,
    bool hideOldFromBilling = false,
  }) => _businessWrite<CatalogProduct>(() async {
    if (_currentUser?.isSuperAdmin != true && _currentUser?.isOffice != true) {
      throw StateError('Only office or Super Admin can change product details.');
    }
    final source = OrderCatalogService.findProductById(productId);
    if (source == null) throw StateError('Product not found. Reload the purchase.');
    final variant = source.variants.where((v) => v.label == variantLabel).firstOrNull;
    if (source.hasVariants && variant == null) throw StateError('Choose the product pack first.');
    final resolved = source.resolveVariant(variant);
    if (name.trim().isEmpty || !mrp.isFinite || mrp < 0 || !saleRate.isFinite || saleRate < 0 || unitsPerCase < 1) {
      throw StateError('Enter a name, valid prices and pieces per case greater than zero.');
    }
    final stock = OrderCatalogService.getLiveStock(productId, variantLabel: variantLabel);
    if (!newVersion && stock > 0 &&
        ((resolved.mrp - mrp).abs() > 0.0001 || resolved.unitsPerCase != unitsPerCase)) {
      throw StateError('Old stock is still available. Use New MRP / pack to keep it separate.');
    }
    CatalogProduct updated;
    if (newVersion) {
      updated = source.copyWith(
        id: 'cust-${const Uuid().v4()}', name: name.trim(), customNameLock: true,
        mrp: mrp, rate: saleRate, unitsPerCase: unitsPerCase, packing: packing.trim(),
        purchaseRate: 0, stock: 0, availability: 'Out of Stock',
        variants: const [], batches: const [], maintainInBatches: false,
        inventoryMutation: const {}, hiddenFromBilling: false,
        defaultUnit: resolved.defaultUnit, gstPercent: resolved.gstPercent,
        hsnCode: resolved.hsnCode, code: '', pcsPerPatti: 0,
        pattiPerOuter: 0, pcsPerOuter: 0, pcsPerJar: 0,
        orderGroup: (source.orderGroup?.trim().isNotEmpty ?? false)
            ? source.orderGroup
            : (source.hasVariants ? source.name : null),
      );
    } else if (source.hasMultiVariants && variant != null) {
      // Updating one pack of a multi-variant parent must NEVER lock customNameLock
      // on sibling variants or collapse them to one name.
      updated = source.copyWith(
        id: 'cust-${const Uuid().v4()}', name: name.trim(), customNameLock: true,
        mrp: mrp, rate: saleRate, unitsPerCase: unitsPerCase, packing: packing.trim(),
        purchaseRate: variant.purchaseRate, stock: variant.stock,
        availability: variant.stock > 0 ? 'In Stock' : 'Out of Stock',
        variants: const [], batches: const [], maintainInBatches: false,
        inventoryMutation: const {}, hiddenFromBilling: false,
        defaultUnit: resolved.defaultUnit, gstPercent: resolved.gstPercent,
        hsnCode: resolved.hsnCode,
        pcsPerPatti: variant.pcsPerPatti, pattiPerOuter: variant.pattiPerOuter,
        pcsPerOuter: variant.pcsPerOuter, pcsPerJar: variant.pcsPerJar,
        orderGroup: (source.orderGroup?.trim().isNotEmpty ?? false)
            ? source.orderGroup
            : source.name,
      );
    } else {
      final variants = source.variants.map((v) => v.label == variantLabel
          ? v.copyWith(mrp: mrp, rate: saleRate, unitsPerCase: unitsPerCase) : v).toList();
      final primary = variants.isEmpty ? null : variants.first;
      updated = source.copyWith(
        name: name.trim(), customNameLock: true, packing: packing.trim(),
        mrp: primary?.mrp ?? mrp, rate: primary?.rate ?? saleRate,
        unitsPerCase: primary?.unitsPerCase ?? unitsPerCase, variants: variants,
      );
    }
    // addCustomProduct normally merges SKU twins. This manual workflow must
    // never merge/delete another product or its remaining stock.
    final key = OrderCatalogService.skuKey(updated);
    if (OrderCatalogService.allProducts.any((p) => p.id != updated.id && OrderCatalogService.skuKey(p) == key)) {
      throw StateError('That product name and packing already exist. Select it, or give the new pack a distinct name (for example Rs.55).');
    }
    if (!newVersion && source.hasMultiVariants && variant != null) {
      await detachVariantAsStandalone(
        parent: source,
        oldVariant: variant,
        standaloneProduct: updated,
      );
    } else {
      await addCustomProduct(updated);
      if (newVersion && hideOldFromBilling && !source.hasMultiVariants) {
        await addCustomProduct(source.copyWith(hiddenFromBilling: true));
      }
    }
    return updated;
  });

  Future<void> setProductBillingVisibility(String productId, {required bool hidden}) =>
      _businessWrite<void>(() async {
        if (_currentUser?.isSuperAdmin != true && _currentUser?.isOffice != true) {
          throw StateError('Only office or Super Admin can change billing visibility.');
        }
        final product = OrderCatalogService.findProductById(productId);
        if (product == null) throw StateError('Product not found.');
        await addCustomProduct(product.copyWith(hiddenFromBilling: hidden));
      });

  Map<String, double> get companySchemePercents =>
      Map.unmodifiable(_companySchemePercents);

  double getCompanySchemePercent(String firm, String company) =>
      OrderCatalogService.getCompanySchemePercent(firm, company);

  Future<void> setCompanySchemePercent({
    required String firm,
    required String company,
    required double percent,
  }) async {
    final key = OrderCatalogService.companySchemeKey(firm, company);
    final clean = percent.clamp(0.0, 100.0).toDouble();
    final next = Map<String, double>.from(_companySchemePercents);
    if (clean <= 0.0001) {
      next.remove(key);
    } else {
      next[key] = clean;
    }
    _companySchemePercents = next;
    _dirtyCompanySchemesFlag = true;
    OrderCatalogService.setCompanySchemePercents(_companySchemePercents);
    await _storage.saveCompanySchemes(_companySchemePercents);
    await _storage.saveBoolFlag(_keyDirtyCompanySchemesFlag, true);
    await _storage.flushDesktopVaultNow();
    notifyListeners();

    try {
      if (await _supabase.saveCompanySchemes(_companySchemePercents)) {
        _dirtyCompanySchemesFlag = false;
        await _storage.saveBoolFlag(_keyDirtyCompanySchemesFlag, false);
      }
    } catch (_) {}
  }

  List<ParentChildComboRule> get comboRules => List.unmodifiable(_comboRules);

  Future<void> saveComboRule(ParentChildComboRule rule) async {
    final next = List<ParentChildComboRule>.from(_comboRules);
    final idx = next.indexWhere((r) => r.id == rule.id);
    if (idx != -1) {
      next[idx] = rule;
    } else {
      next.insert(0, rule);
    }
    _comboRules = next;
    _dirtyComboRulesFlag = true;
    OrderCatalogService.setComboRules(_comboRules);
    await _storage.saveComboRules(_comboRules);
    await _storage.saveBoolFlag(_keyDirtyComboRulesFlag, true);
    await _storage.flushDesktopVaultNow();
    notifyListeners();

    try {
      if (await _supabase.saveComboRules(_comboRules)) {
        _dirtyComboRulesFlag = false;
        await _storage.saveBoolFlag(_keyDirtyComboRulesFlag, false);
      }
    } catch (_) {}
  }

  Future<void> deleteComboRule(String ruleId) async {
    final next = _comboRules.where((r) => r.id != ruleId).toList();
    if (next.length == _comboRules.length) return;
    _comboRules = next;
    _dirtyComboRulesFlag = true;
    OrderCatalogService.setComboRules(_comboRules);
    await _storage.saveComboRules(_comboRules);
    await _storage.saveBoolFlag(_keyDirtyComboRulesFlag, true);
    await _storage.flushDesktopVaultNow();
    notifyListeners();

    try {
      if (await _supabase.saveComboRules(_comboRules)) {
        _dirtyComboRulesFlag = false;
        await _storage.saveBoolFlag(_keyDirtyComboRulesFlag, false);
      }
    } catch (_) {}
  }

  List<ProductSchemeRule> get productSchemeRules =>
      List.unmodifiable(_productSchemeRules);

  Future<void> saveProductSchemeRule(ProductSchemeRule rule) async {
    final next = List<ProductSchemeRule>.from(_productSchemeRules)
      ..removeWhere((r) => r.id.toLowerCase() == rule.id.toLowerCase());
    if (rule.percent > 0.0001) {
      next.add(rule);
    }
    await _commitProductSchemeRules(next);
  }

  /// Atomically replaces all product scheme rules belonging to ([firm], [company])
  /// while keeping rules of other companies/firms untouched.
  Future<void> saveCompanyProductSchemeRules({
    required String firm,
    required String company,
    required List<ProductSchemeRule> rulesForCompany,
  }) async {
    final fLower = firm.trim().toLowerCase();
    final cLower = company.trim().toLowerCase();
    final next = _productSchemeRules
        .where(
          (r) =>
              !(r.firm.trim().toLowerCase() == fLower &&
                  r.company.trim().toLowerCase() == cLower),
        )
        .toList();
    for (final rule in rulesForCompany) {
      if (rule.percent > 0.0001) {
        next.removeWhere((r) => r.id.toLowerCase() == rule.id.toLowerCase());
        next.add(rule);
      }
    }
    await _commitProductSchemeRules(next);
  }

  Future<void> deleteProductSchemeRule(String ruleId) async {
    final clean = ruleId.trim().toLowerCase();
    final next = _productSchemeRules
        .where((r) => r.id.toLowerCase() != clean)
        .toList();
    if (next.length == _productSchemeRules.length) return;
    await _commitProductSchemeRules(next);
  }

  Future<void> _commitProductSchemeRules(List<ProductSchemeRule> next) async {
    _productSchemeRules = next;
    _dirtyProductSchemesFlag = true;
    OrderCatalogService.setProductSchemeRules(_productSchemeRules);
    await _storage.saveProductSchemes(_productSchemeRules);
    await _storage.saveBoolFlag(_keyDirtyProductSchemesFlag, true);
    await _storage.flushDesktopVaultNow();
    notifyListeners();

    try {
      if (await _supabase.saveProductSchemes(_productSchemeRules)) {
        _dirtyProductSchemesFlag = false;
        await _storage.saveBoolFlag(_keyDirtyProductSchemesFlag, false);
      }
    } catch (_) {}
  }

  List<ForceSaleRule> get forceSaleRules => List.unmodifiable(_forceSaleRules);

  Future<void> saveForceSaleRule(ForceSaleRule rule) =>
      saveForceSaleRulesForProducts([rule]);

  /// Upserts Force Sale rules (with inclusive start/end dates) for one or more
  /// products, updating local storage and pushing to Supabase.
  Future<void> saveForceSaleRulesForProducts(
    List<ForceSaleRule> rulesToSave,
  ) async {
    if (rulesToSave.isEmpty) return;
    final next = List<ForceSaleRule>.from(_forceSaleRules);
    for (final rule in rulesToSave) {
      if (rule.productId.trim().isEmpty) continue;
      next.removeWhere((r) => r.id.toLowerCase() == rule.id.toLowerCase());
      next.add(rule);
    }
    await _commitForceSaleRules(next);
  }

  Future<void> removeForceSaleRule(String ruleId) =>
      removeForceSaleRules([ruleId]);

  Future<void> removeForceSaleRules(Iterable<String> ruleIds) async {
    final targets = ruleIds
        .map((id) => id.trim().toLowerCase())
        .where((id) => id.isNotEmpty)
        .toSet();
    if (targets.isEmpty) return;
    final next = _forceSaleRules
        .where((r) => !targets.contains(r.id.toLowerCase()))
        .toList();
    if (next.length == _forceSaleRules.length) return;
    await _commitForceSaleRules(next);
  }

  Future<void> _commitForceSaleRules(List<ForceSaleRule> next) async {
    _forceSaleRules = next;
    _dirtyForceSaleFlag = true;
    OrderCatalogService.setForceSaleRules(_forceSaleRules);
    await _storage.saveForceSaleRules(_forceSaleRules);
    await _storage.saveBoolFlag(_keyDirtyForceSaleFlag, true);
    await _storage.flushDesktopVaultNow();
    notifyListeners();

    try {
      if (await _supabase.saveForceSaleRules(_forceSaleRules)) {
        _dirtyForceSaleFlag = false;
        await _storage.saveBoolFlag(_keyDirtyForceSaleFlag, false);
      }
    } catch (_) {}
  }

  Future<void> deleteCustomProduct(String productId) async {
    final cleanId = productId.trim();
    if (cleanId.isEmpty) return;
    _productMutationRev[cleanId] = (_productMutationRev[cleanId] ?? 0) + 1;
    _customProducts.removeWhere((p) => p.id == cleanId);
    OrderCatalogService.deleteCustomProduct(cleanId);
    _dirtyProductIds.remove(cleanId);
    _locallyDeletedProductIds.add(cleanId);
    _sessionDeletedProductIds.add(cleanId);
    final isBuiltIn = OrderCatalogService.isBuiltInProduct(cleanId);
    if (isBuiltIn) {
      _hiddenProductIds.add(cleanId);
      _dirtyHiddenProductsFlag = true;
    }
    notifyListeners();

    await InventorySyncService.clearRemovedVariants(cleanId);
    if (isBuiltIn) {
      await _storage.saveIdSet(_keyHiddenProducts, _hiddenProductIds);
      await _storage.saveBoolFlag(_keyDirtyHiddenProductsFlag, true);
    }
    await _storage.saveCustomProducts(_customProducts);
    await _storage.saveIdSet(_keyDirtyProducts, _dirtyProductIds);
    await _storage.saveIdSet(_keyDeletedProducts, _locallyDeletedProductIds);
    await _storage.flushDesktopVaultNow();

    Future<void> pushDeleteToCloud() async {
      if (_dirtyHiddenProductsFlag) {
        try {
          if (await _supabase.saveHiddenProductIds(
            _hiddenProductIds.toList(),
          )) {
            _dirtyHiddenProductsFlag = false;
            await _storage.saveBoolFlag(_keyDirtyHiddenProductsFlag, false);
          }
        } catch (_) {}
      }
      try {
        if (await _supabase.deleteCustomProduct(cleanId)) {
          _locallyDeletedProductIds.remove(cleanId);
          await _storage.saveIdSet(
            _keyDeletedProducts,
            _locallyDeletedProductIds,
          );
        }
      } catch (_) {}
    }

    if (_supabase.isTestMode) {
      await pushDeleteToCloud();
    } else {
      unawaited(pushDeleteToCloud());
    }
  }

  /// Deletes either an entire single-pack [product] or only the specified
  /// [variant] when [product] has multiple pack variants.
  Future<void> deleteProductOrVariant({
    required CatalogProduct product,
    ProductPackVariant? variant,
  }) async {
    final latest = OrderCatalogService.findProductById(product.id) ?? product;
    if (variant == null || latest.variants.length <= 1) {
      await deleteCustomProduct(latest.id);
      return;
    }
    final targetLabel = variant.label.trim().toLowerCase();
    final remaining = latest.variants
        .where((v) => v.label.trim().toLowerCase() != targetLabel)
        .toList();
    if (remaining.length == latest.variants.length) {
      return;
    }
    if (remaining.isEmpty) {
      await deleteCustomProduct(latest.id);
      return;
    }
    final primaryVar = remaining.first;
    final sumStock = remaining.fold<double>(0.0, (s, v) => s + v.stock);
    final multiLeft = remaining.length > 1;
    final updated = latest.copyWith(
      variants: remaining,
      stock: sumStock,
      packing: primaryVar.label,
      rate: primaryVar.rate > 0 ? primaryVar.rate : latest.rate,
      purchaseRate: primaryVar.purchaseRate > 0
          ? primaryVar.purchaseRate
          : latest.purchaseRate,
      mrp: primaryVar.mrp > 0 ? primaryVar.mrp : latest.mrp,
      gstPercent: primaryVar.gstPercent > 0
          ? primaryVar.gstPercent
          : latest.gstPercent,
      hsnCode: primaryVar.hsnCode.isNotEmpty
          ? primaryVar.hsnCode
          : latest.hsnCode,
      unitsPerCase: primaryVar.unitsPerCase > 0
          ? primaryVar.unitsPerCase
          : latest.unitsPerCase,
      pcsPerPatti: multiLeft ? 0 : primaryVar.pcsPerPatti,
      pattiPerOuter: multiLeft ? 0 : primaryVar.pattiPerOuter,
      pcsPerOuter: multiLeft ? 0 : primaryVar.pcsPerOuter,
      pcsPerJar: multiLeft ? 0 : primaryVar.pcsPerJar,
      scheme: multiLeft
          ? ''
          : (primaryVar.scheme.isNotEmpty ? primaryVar.scheme : latest.scheme),
      availability: sumStock > 0 ? 'In Stock' : 'Out of Stock',
    );
    await InventorySyncService.markVariantsRemoved(latest.id, [variant.label]);
    await addCustomProduct(updated);
  }

  /// Splits [oldVariant] out of [parent] into an independent [standaloneProduct].
  Future<void> detachVariantAsStandalone({
    required CatalogProduct parent,
    required ProductPackVariant oldVariant,
    required CatalogProduct standaloneProduct,
  }) => _businessWrite(() async {
    final latestParent =
        OrderCatalogService.findProductById(parent.id) ?? parent;
    final targetLabel = oldVariant.label.trim().toLowerCase();
    final remaining = latestParent.variants
        .where((v) => v.label.trim().toLowerCase() != targetLabel)
        .toList();
    if (remaining.length == latestParent.variants.length) {
      await _bulkUpdateCatalogProducts([standaloneProduct]);
      return;
    }
    if (remaining.isEmpty) {
      await _bulkUpdateCatalogProducts([standaloneProduct]);
      await deleteCustomProduct(latestParent.id);
      return;
    }
    final primaryVar = remaining.first;
    final sumStock = remaining.fold<double>(0.0, (s, v) => s + v.stock);
    final multiLeft = remaining.length > 1;
    // Keep a Purva product in its original group name when splitting leaves 1 variant.
    final preservedGroup =
        (!multiLeft &&
            (latestParent.orderGroup ?? '').trim().isEmpty &&
            latestParent.firm.trim().toLowerCase() ==
                OrderCatalogService.purva.toLowerCase())
        ? latestParent.name.trim()
        : latestParent.orderGroup;
    final updatedParent = latestParent.copyWith(
      variants: remaining,
      stock: sumStock,
      packing: primaryVar.label,
      rate: primaryVar.rate,
      purchaseRate: primaryVar.purchaseRate,
      mrp: primaryVar.mrp,
      gstPercent: primaryVar.gstPercent > 0
          ? primaryVar.gstPercent
          : latestParent.gstPercent,
      hsnCode: primaryVar.hsnCode.isNotEmpty
          ? primaryVar.hsnCode
          : latestParent.hsnCode,
      unitsPerCase: primaryVar.unitsPerCase > 0
          ? primaryVar.unitsPerCase
          : latestParent.unitsPerCase,
      pcsPerPatti: multiLeft ? 0 : primaryVar.pcsPerPatti,
      pattiPerOuter: multiLeft ? 0 : primaryVar.pattiPerOuter,
      pcsPerOuter: multiLeft ? 0 : primaryVar.pcsPerOuter,
      pcsPerJar: multiLeft ? 0 : primaryVar.pcsPerJar,
      scheme: multiLeft
          ? ''
          : (primaryVar.scheme.isNotEmpty
                ? primaryVar.scheme
                : latestParent.scheme),
      availability: sumStock > 0 ? 'In Stock' : 'Out of Stock',
      orderGroup: preservedGroup,
    );
    await InventorySyncService.markVariantsRemoved(latestParent.id, [
      oldVariant.label,
    ]);
    await _bulkUpdateCatalogProducts([standaloneProduct, updatedParent]);
  });

  Future<void> _saveTaxonomySets() async {
    OrderCatalogService.setTaxonomyOverrides(
      extraCompanies: _extraCompanies,
      extraCategories: _extraCategories,
      extraSubcategories: _extraSubcategories,
      hiddenCompanies: _hiddenCompanies,
    );
    await _storage.saveIdSet(_keyExtraCompanies, _extraCompanies);
    await _storage.saveIdSet(_keyExtraCategories, _extraCategories);
    await _storage.saveIdSet(_keyExtraSubcategories, _extraSubcategories);
    await _storage.saveIdSet(_keyHiddenCompanies, _hiddenCompanies);
  }

  Future<void> _bulkUpdateCatalogProducts(List<CatalogProduct> updated) async {
    if (updated.isEmpty) return;
    final pushedRevs = <String, int>{};
    for (final item in updated) {
      _customProducts.removeWhere((p) => p.id == item.id);
      _customProducts.add(item);
      OrderCatalogService.addCustomProduct(item);
      _locallyDeletedProductIds.remove(item.id);
      _sessionDeletedProductIds.remove(item.id);
      _dirtyProductIds.add(item.id);
      final rev = (_productMutationRev[item.id] ?? 0) + 1;
      _productMutationRev[item.id] = rev;
      pushedRevs[item.id] = rev;
    }
    // Optimistically refresh UI on frame 0 before local storage / network IO.
    notifyListeners();
    await _storage.saveCustomProducts(_customProducts);
    await _storage.saveIdSet(_keyDirtyProducts, _dirtyProductIds);

    Future<void> pushToCloud() async {
      final stillValid = updated
          .where(
            (item) =>
                !_sessionDeletedProductIds.contains(item.id) &&
                !_locallyDeletedProductIds.contains(item.id) &&
                (_productMutationRev[item.id] ?? 0) == pushedRevs[item.id],
          )
          .toList();
      if (stillValid.isEmpty) return;
      if (await _supabase.saveCustomProductsBulk(stillValid)) {
        for (final item in stillValid) {
          if ((_productMutationRev[item.id] ?? 0) == pushedRevs[item.id]) {
            _dirtyProductIds.remove(item.id);
            _acceptStockAcknowledgement(item.id);
          }
        }
        await _storage.saveIdSet(_keyDirtyProducts, _dirtyProductIds);
        notifyListeners();
      }
    }

    if (_supabase.isTestMode) {
      await pushToCloud();
    } else {
      unawaited(pushToCloud());
    }
  }

  /// Assigns [products] to [targetGroupName] (or ungroups/resets when null or
  /// [OrderCatalogService.ungroupedOrderGroupMarker]) and syncs locally + cloud.
  Future<void> assignProductsToOrderGroup({
    required List<CatalogProduct> products,
    String? targetGroupName,
    bool resetToAutoGroup = false,
    int? targetSortOrder,
  }) async {
    if (products.isEmpty) return;
    final cleanTarget = targetGroupName?.trim();
    final updated = <CatalogProduct>[];
    for (final p in products) {
      final CatalogProduct next;
      if (resetToAutoGroup) {
        next = p.copyWith(clearOrderGroup: true, clearSortOrder: true);
      } else if (cleanTarget == null || cleanTarget.isEmpty) {
        // Explicit ungrouped marker prevents auto-grouped flat SKUs (both
        // Manas and Purva) from snapping back into their auto-detected family.
        next = p.copyWith(
          orderGroup: OrderCatalogService.ungroupedOrderGroupMarker,
          clearSortOrder: true,
        );
      } else {
        next = p.copyWith(
          orderGroup: cleanTarget,
          sortOrder: targetSortOrder ?? p.sortOrder,
        );
      }
      updated.add(next);
    }
    await _bulkUpdateCatalogProducts(updated);
  }

  /// Persists explicit 1-based ranking (`sortOrder`) for items inside an
  /// Order Screen product group and syncs locally + cloud.
  Future<void> reorderOrderGroupProducts({
    required List<CatalogProduct> orderedProducts,
  }) => _businessWrite(() async {
    if (orderedProducts.isEmpty) return;
    final latest = <CatalogProduct>[];
    final seen = <String>{};
    for (final product in orderedProducts) {
      final current = OrderCatalogService.findProductById(product.id);
      if (current == null || !seen.add(product.id)) {
        throw StateError('The product list changed. Refresh and try ranking again.');
      }
      latest.add(current);
    }
    final updated = <CatalogProduct>[
      for (int i = 0; i < latest.length; i++)
        latest[i].copyWith(sortOrder: i + 1),
    ];
    await _bulkUpdateCatalogProducts(updated);
  });

  /// Persists explicit 1-based ranking (`sortOrder`) for variants inside a
  /// multi-variant [CatalogProduct] and syncs locally + cloud.
  Future<void> reorderMultiVariantProductVariants({
    required CatalogProduct product,
    required List<ProductPackVariant> orderedVariants,
  }) => _businessWrite(() async {
    if (orderedVariants.isEmpty) return;
    final current = OrderCatalogService.findProductById(product.id);
    if (current == null) throw StateError('This product no longer exists.');
    final byLabel = {for (final v in current.variants) v.label: v};
    final labels = orderedVariants.map((v) => v.label).toList();
    if (labels.toSet().length != labels.length ||
        labels.length != byLabel.length ||
        labels.any((label) => !byLabel.containsKey(label))) {
      throw StateError('The variants changed. Refresh and try ranking again.');
    }
    final ranked = <ProductPackVariant>[
      for (int i = 0; i < labels.length; i++)
        byLabel[labels[i]]!.copyWith(sortOrder: i + 1),
    ];
    await _bulkUpdateCatalogProducts([current.copyWith(variants: ranked)]);
  });

  Future<void> addCatalogCompany(String name, {String? firm}) async {
    final t = name.trim();
    if (t.isEmpty) return;
    _hiddenCompanies.removeWhere((c) {
      final cname = c.contains('::') ? c.split('::').last.trim() : c.trim();
      if (cname.toLowerCase() != t.toLowerCase()) return false;
      if (firm == null || firm.trim().isEmpty || firm == 'All') return true;
      return !c.contains('::') ||
          c.split('::').first.trim().toLowerCase() == firm.trim().toLowerCase();
    });
    final scoped = OrderCatalogService.encodeScopedNode(t, firm: firm);
    if (scoped.isNotEmpty) {
      _extraCompanies.add(scoped);
    }
    await _saveTaxonomySets();
    notifyListeners();
  }

  Future<void> renameCatalogCompany(
    String oldName,
    String newName, {
    String? firm,
  }) async {
    final oldNorm = oldName.trim().toLowerCase();
    final next = newName.trim();
    if (oldNorm.isEmpty || next.isEmpty) return;
    _extraCompanies.removeWhere((c) {
      final cname = c.contains('::') ? c.split('::').last.trim() : c.trim();
      if (cname.toLowerCase() != oldNorm) return false;
      if (firm == null || firm.trim().isEmpty || firm == 'All') return true;
      return !c.contains('::') ||
          c.split('::').first.trim().toLowerCase() == firm.trim().toLowerCase();
    });
    _extraCompanies.add(OrderCatalogService.encodeScopedNode(next, firm: firm));
    if (OrderCatalogService.companiesByFirm.values
        .expand((e) => e)
        .followedBy(OrderCatalogService.defaultCompanies)
        .any((c) => c.toLowerCase() == oldNorm)) {
      _hiddenCompanies.add(
        OrderCatalogService.encodeScopedNode(oldName.trim(), firm: firm),
      );
    }
    await _saveTaxonomySets();

    final toUpdate = OrderCatalogService.allProducts
        .where(
          (p) =>
              p.company.trim().toLowerCase() == oldNorm &&
              (firm == null ||
                  firm.trim().isEmpty ||
                  firm == 'All' ||
                  p.firm.toLowerCase() == firm.trim().toLowerCase()),
        )
        .map((p) => p.copyWith(company: next))
        .toList();
    await _bulkUpdateCatalogProducts(toUpdate);
    notifyListeners();
  }

  Future<void> deleteCatalogCompany(String name, {String? firm}) async {
    final norm = name.trim().toLowerCase();
    if (norm.isEmpty) return;
    _extraCompanies.removeWhere((c) {
      final cname = c.contains('::') ? c.split('::').last.trim() : c.trim();
      if (cname.toLowerCase() != norm) return false;
      if (firm == null || firm.trim().isEmpty || firm == 'All') return true;
      return !c.contains('::') ||
          c.split('::').first.trim().toLowerCase() == firm.trim().toLowerCase();
    });
    _hiddenCompanies.add(
      OrderCatalogService.encodeScopedNode(name.trim(), firm: firm),
    );
    await _saveTaxonomySets();

    final ids = OrderCatalogService.allProducts
        .where(
          (p) =>
              p.company.trim().toLowerCase() == norm &&
              (firm == null ||
                  firm.trim().isEmpty ||
                  firm == 'All' ||
                  p.firm.toLowerCase() == firm.trim().toLowerCase()),
        )
        .map((p) => p.id)
        .toList();
    for (final id in ids) {
      await deleteCustomProduct(id);
    }
    notifyListeners();
  }

  Future<void> addCatalogCategory(
    String name, {
    String? firm,
    String? company,
  }) async {
    final scoped = OrderCatalogService.encodeScopedNode(
      name,
      firm: firm,
      company: company,
    );
    if (scoped.isEmpty) return;
    _extraCategories.add(scoped);
    await _saveTaxonomySets();
    notifyListeners();
  }

  Future<void> renameCatalogCategory(
    String company,
    String oldCat,
    String newCat, {
    String? firm,
  }) async {
    final compNorm = company.trim().toLowerCase();
    final oldNorm = oldCat.trim().toLowerCase();
    final next = newCat.trim();
    if (oldNorm.isEmpty || next.isEmpty) return;
    _extraCategories.removeWhere((c) {
      final cname = c.contains('::') ? c.split('::').last.trim() : c.trim();
      return cname.toLowerCase() == oldNorm;
    });
    _extraCategories.add(
      OrderCatalogService.encodeScopedNode(next, firm: firm, company: company),
    );
    await _saveTaxonomySets();

    final toUpdate = OrderCatalogService.allProducts
        .where(
          (p) =>
              (firm == null ||
                  firm.trim().isEmpty ||
                  firm == 'All' ||
                  p.firm.toLowerCase() == firm.trim().toLowerCase()) &&
              (compNorm.isEmpty ||
                  p.company.trim().toLowerCase() == compNorm) &&
              p.category.trim().toLowerCase() == oldNorm,
        )
        .map((p) => p.copyWith(category: next))
        .toList();
    await _bulkUpdateCatalogProducts(toUpdate);
    notifyListeners();
  }

  Future<void> deleteCatalogCategory(
    String company,
    String category, {
    String? firm,
  }) async {
    final compNorm = company.trim().toLowerCase();
    final catNorm = category.trim().toLowerCase();
    if (catNorm.isEmpty) return;
    _extraCategories.removeWhere((c) {
      final cname = c.contains('::') ? c.split('::').last.trim() : c.trim();
      return cname.toLowerCase() == catNorm;
    });
    await _saveTaxonomySets();

    final ids = OrderCatalogService.allProducts
        .where(
          (p) =>
              (firm == null ||
                  firm.trim().isEmpty ||
                  firm == 'All' ||
                  p.firm.toLowerCase() == firm.trim().toLowerCase()) &&
              (compNorm.isEmpty ||
                  p.company.trim().toLowerCase() == compNorm) &&
              p.category.trim().toLowerCase() == catNorm,
        )
        .map((p) => p.id)
        .toList();
    for (final id in ids) {
      await deleteCustomProduct(id);
    }
    notifyListeners();
  }

  Future<void> addCatalogSubcategory(
    String name, {
    String? firm,
    String? company,
  }) async {
    final scoped = OrderCatalogService.encodeScopedNode(
      name,
      firm: firm,
      company: company,
    );
    if (scoped.isEmpty) return;
    _extraSubcategories.add(scoped);
    await _saveTaxonomySets();
    notifyListeners();
  }

  Future<void> renameCatalogSubcategory(
    String company,
    String category,
    String oldSub,
    String newSub, {
    String? firm,
  }) async {
    final compNorm = company.trim().toLowerCase();
    final catNorm = category.trim().toLowerCase();
    final oldNorm = oldSub.trim().toLowerCase();
    final next = newSub.trim();
    if (oldNorm.isEmpty || next.isEmpty) return;
    _extraSubcategories.removeWhere((s) {
      final sname = s.contains('::') ? s.split('::').last.trim() : s.trim();
      return sname.toLowerCase() == oldNorm;
    });
    _extraSubcategories.add(
      OrderCatalogService.encodeScopedNode(next, firm: firm, company: company),
    );
    await _saveTaxonomySets();

    final toUpdate = OrderCatalogService.allProducts
        .where(
          (p) =>
              (firm == null ||
                  firm.trim().isEmpty ||
                  firm == 'All' ||
                  p.firm.toLowerCase() == firm.trim().toLowerCase()) &&
              (compNorm.isEmpty ||
                  p.company.trim().toLowerCase() == compNorm) &&
              (catNorm.isEmpty || p.category.trim().toLowerCase() == catNorm) &&
              p.subcategory.trim().toLowerCase() == oldNorm,
        )
        .map((p) => p.copyWith(subcategory: next))
        .toList();
    await _bulkUpdateCatalogProducts(toUpdate);
    notifyListeners();
  }

  Future<void> deleteCatalogSubcategory(
    String company,
    String category,
    String subcategory, {
    String? firm,
  }) async {
    final compNorm = company.trim().toLowerCase();
    final catNorm = category.trim().toLowerCase();
    final subNorm = subcategory.trim().toLowerCase();
    if (subNorm.isEmpty) return;
    _extraSubcategories.removeWhere((s) {
      final sname = s.contains('::') ? s.split('::').last.trim() : s.trim();
      return sname.toLowerCase() == subNorm;
    });
    await _saveTaxonomySets();

    final ids = OrderCatalogService.allProducts
        .where(
          (p) =>
              (firm == null ||
                  firm.trim().isEmpty ||
                  firm == 'All' ||
                  p.firm.toLowerCase() == firm.trim().toLowerCase()) &&
              (compNorm.isEmpty ||
                  p.company.trim().toLowerCase() == compNorm) &&
              (catNorm.isEmpty || p.category.trim().toLowerCase() == catNorm) &&
              p.subcategory.trim().toLowerCase() == subNorm,
        )
        .map((p) => p.id)
        .toList();
    for (final id in ids) {
      await deleteCustomProduct(id);
    }
    notifyListeners();
  }

  String _normProductToken(String input) =>
      input.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  Future<({int updatedCount, int addedCount})> importTallyStock(
    List<TallyStockItemRow> rows, {
    required String defaultFirm,
    bool createUnmatched = true,
  }) => _businessWrite(() async {
    final touched = <CatalogProduct>[];
    int updatedCount = 0;
    int addedCount = 0;
    final stamp = DateTime.now().millisecondsSinceEpoch;

    for (int i = 0; i < rows.length; i++) {
      final row = rows[i];
      final normName = _normProductToken(row.name);
      if (normName.isEmpty) continue;

      final targetFirm = row.firm.trim().isNotEmpty
          ? row.firm.trim()
          : defaultFirm;
      final normTargetFirm = _normProductToken(targetFirm);

      CatalogProduct? matchedProd;
      String? matchedVariantLabel;
      int customIdx = _customProducts.indexWhere(
        (p) =>
            _normProductToken(p.name) == normName &&
            _normProductToken(p.firm) == normTargetFirm,
      );
      if (customIdx == -1) {
        customIdx = _customProducts.indexWhere(
          (p) => _normProductToken(p.name) == normName,
        );
      }
      if (customIdx != -1) {
        matchedProd = _customProducts[customIdx];
      } else {
        for (final p in _customProducts) {
          for (final v in p.variants) {
            if (_normProductToken('${p.name} ${v.label}') == normName) {
              matchedProd = p;
              matchedVariantLabel = v.label;
              break;
            }
          }
          if (matchedProd != null) break;
        }
      }

      if (matchedProd == null) {
        int builtInIdx = OrderCatalogService.catalog.indexWhere(
          (p) =>
              _normProductToken(p.name) == normName &&
              _normProductToken(p.firm) == normTargetFirm,
        );
        if (builtInIdx == -1) {
          builtInIdx = OrderCatalogService.catalog.indexWhere(
            (p) => _normProductToken(p.name) == normName,
          );
        }
        if (builtInIdx != -1) {
          matchedProd = OrderCatalogService.catalog[builtInIdx];
        } else {
          for (final p in OrderCatalogService.catalog) {
            for (final v in p.variants) {
              if (_normProductToken('${p.name} ${v.label}') == normName) {
                matchedProd = p;
                matchedVariantLabel = v.label;
                break;
              }
            }
            if (matchedProd != null) break;
          }
        }
      }

      if (matchedProd != null) {
        final effectiveVariant =
            matchedVariantLabel ??
            (matchedProd.hasVariants ? matchedProd.variants.first.label : null);
        CatalogProduct updated =
            OrderCatalogService.applyStockAndRates(
              productId: matchedProd.id,
              variantLabel: effectiveVariant,
              absoluteStockUnits: row.closingQty,
            ) ??
            matchedProd.copyWith(
              stock: row.closingQty,
              availability: row.closingQty > 0 ? 'In Stock' : 'Out of Stock',
            );
        if (row.scheme.trim().isNotEmpty) {
          updated = updated.copyWith(scheme: row.scheme.trim());
        }
        final cIdx = _customProducts.indexWhere((p) => p.id == updated.id);
        if (cIdx != -1) {
          _customProducts[cIdx] = updated;
        } else {
          _customProducts.add(updated);
        }
        OrderCatalogService.addCustomProduct(updated);
        _locallyDeletedProductIds.remove(updated.id);
        _dirtyProductIds.add(updated.id);
        _productMutationRev[updated.id] =
            (_productMutationRev[updated.id] ?? 0) + 1;
        touched.add(updated);
        updatedCount++;
      } else if (createUnmatched) {
        final created = CatalogProduct(
          id: 'cust-tally-$stamp-$i',
          name: row.name.trim(),
          category: row.category.trim().isNotEmpty
              ? row.category.trim()
              : 'General',
          subcategory: row.subcategory.trim().isNotEmpty
              ? row.subcategory.trim()
              : 'General',
          company: row.company.trim().isNotEmpty
              ? row.company.trim()
              : 'General',
          firm: targetFirm,
          packing: row.unit,
          rate: 0.0,
          mrp: 0.0,
          defaultUnit: row.unit,
          unitsPerCase: row.unitsPerCase,
          stock: row.closingQty,
          scheme: row.scheme.trim(),
          availability: row.closingQty > 0 ? 'In Stock' : 'Out of Stock',
        );
        _customProducts.add(created);
        OrderCatalogService.addCustomProduct(created);
        _locallyDeletedProductIds.remove(created.id);
        _dirtyProductIds.add(created.id);
        _productMutationRev[created.id] =
            (_productMutationRev[created.id] ?? 0) + 1;
        touched.add(created);
        addedCount++;
      }
    }

    if (touched.isNotEmpty) {
      await _storage.saveCustomProducts(_customProducts);
      await _storage.saveIdSet(_keyDeletedProducts, _locallyDeletedProductIds);
      await _storage.saveIdSet(_keyDirtyProducts, _dirtyProductIds);
      notifyListeners();

      final pushedRevs = {
        for (final p in touched) p.id: _productMutationRev[p.id] ?? 0,
      };
      if (await _supabase.saveCustomProductsBulk(touched)) {
        for (final entry in pushedRevs.entries) {
          if ((_productMutationRev[entry.key] ?? 0) == entry.value) {
            _dirtyProductIds.remove(entry.key);
          }
        }
        await _storage.saveIdSet(_keyDirtyProducts, _dirtyProductIds);
      }
    }

    return (updatedCount: updatedCount, addedCount: addedCount);
  });

  // --- Salesman Profile Management ---
  Future<void> updateProfile({
    required String name,
    String? phone,
    String? role,
  }) async {
    if (name.trim().isNotEmpty) {
      _salesmanName = name.trim();
      await _storage.saveSalesmanName(_salesmanName);
    }
    if (phone != null && phone.trim().isNotEmpty) {
      _salesmanPhone = phone.trim();
      await _storage.saveSalesmanPhone(_salesmanPhone);
    }
    if (role != null && role.trim().isNotEmpty) {
      _salesmanRole = role.trim();
      await _storage.saveSalesmanRole(_salesmanRole);
    }
    notifyListeners();
  }

  Future<bool> _applyTransactionResetEpoch(DateTime cloudEpoch) async {
    final cutoff = cloudEpoch.toUtc();
    bool keep(DateTime dt) => dt.toUtc().isAfter(cutoff);

    _collections.removeWhere((c) => !keep(c.collectedAt));
    _pendingBills.removeWhere((b) => !keep(b.createdAt));
    _salesOrders.removeWhere((o) => !keep(o.orderDate));
    _salesBills.removeWhere((b) => !keep(b.createdAt));
    _purchaseBills.removeWhere((b) => !keep(b.createdAt));
    _deliveryDispatches.removeWhere((d) => !keep(d.assignedAt));
    _creditNotes.removeWhere((n) => !keep(n.createdAt));
    _debitNotes.removeWhere((n) => !keep(n.createdAt));
    _outletAdvanceDeductions.removeWhere((d) => !keep(d.createdAt));
    _purchaseOrders.removeWhere((p) => !keep(p.createdAt));
    _cashHandovers.removeWhere((h) => !keep(h.createdAt));
    _vehicleCollections.removeWhere((v) => !keep(v.createdAt));

    final keepCollIds = _collections.map((c) => c.id).toSet();
    final keepBillIds = _pendingBills.map((b) => b.id).toSet();
    final keepOrderIds = _salesOrders.map((o) => o.id).toSet();
    final keepSalesBillIds = _salesBills.map((b) => b.id).toSet();
    final keepPurchaseBillIds = _purchaseBills.map((b) => b.id).toSet();
    final keepDispatchIds = _deliveryDispatches
        .map((d) => d.pendingBillId)
        .toSet();
    final keepCreditNoteIds = _creditNotes.map((n) => n.id).toSet();
    final keepDebitNoteIds = _debitNotes.map((n) => n.id).toSet();
    final keepHandoverIds = _cashHandovers.map((h) => h.id).toSet();
    final keepVcIds = _vehicleCollections.map((v) => v.id).toSet();

    _dirtyCollectionIds.removeWhere((id) => !keepCollIds.contains(id));
    _dirtyBillIds.removeWhere((id) => !keepBillIds.contains(id));
    _dirtyOrderIds.removeWhere((id) => !keepOrderIds.contains(id));
    _dirtySalesBillIds.removeWhere((id) => !keepSalesBillIds.contains(id));
    _dirtyPurchaseBillIds.removeWhere(
      (id) => !keepPurchaseBillIds.contains(id),
    );
    _dirtyDispatchIds.removeWhere((id) => !keepDispatchIds.contains(id));
    _dirtyCreditNoteIds.removeWhere((id) => !keepCreditNoteIds.contains(id));
    _dirtyDebitNoteIds.removeWhere((id) => !keepDebitNoteIds.contains(id));
    _dirtyHandoverIds.removeWhere((id) => !keepHandoverIds.contains(id));
    _dirtyVehicleCollectionIds.removeWhere((id) => !keepVcIds.contains(id));

    _locallyDeletedCollectionIds.clear();
    _locallyDeletedBillIds.clear();
    _cloudDeletedBillIds.clear();
    _sessionDeletedBillIds.clear();
    _locallyDeletedOrderIds.clear();
    _cloudDeletedOrderIds.clear();
    _sessionDeletedOrderIds.clear();
    _locallyDeletedPurchaseBillIds.clear();
    _cloudDeletedPurchaseBillIds.clear();
    _sessionDeletedPurchaseBillIds.clear();
    _locallyDeletedSalesBillIds.clear();
    _cloudDeletedSalesBillIds.clear();
    _sessionDeletedSalesBillIds.clear();
    _locallyDeletedDispatchIds.clear();
    _locallyDeletedCreditNoteIds.clear();
    _locallyDeletedDebitNoteIds.clear();
    _locallyDeletedHandoverIds.clear();
    _locallyDeletedVehicleCollectionIds.clear();

    _lastTxResetEpoch = cutoff;
    _syncOpenOrderStockReservations();
    _invalidateCaches();
    await _persistAllTransactionState();
    return true;
  }

  Future<void> _persistAllTransactionState() async {
    await _storage.saveCollections(_collections);
    await _storage.savePendingBills(_pendingBills);
    await _storage.saveSalesOrders(_salesOrders);
    await _storage.saveSalesBills(_salesBills);
    await _storage.savePurchaseBills(_purchaseBills);
    await _storage.saveDeliveryDispatches(_deliveryDispatches);
    await _storage.saveCreditNotes(_creditNotes);
    await _storage.saveDebitNotes(_debitNotes);
    await _storage.saveOutletAdvanceDeductions(_outletAdvanceDeductions);
    await _storage.savePurchaseOrders(_purchaseOrders);
    await _storage.saveCashHandovers(_cashHandovers);
    await _storage.saveVehicleCollections(_vehicleCollections);

    await _storage.saveIdSet(_keyDirtyCollections, _dirtyCollectionIds);
    await _storage.saveIdSet(_keyDirtyBills, _dirtyBillIds);
    await _storage.saveIdSet(_keyDirtyOrders, _dirtyOrderIds);
    await _storage.saveIdSet(_keyDirtySalesBills, _dirtySalesBillIds);
    await _storage.saveIdSet(_keyDirtyPurchaseBills, _dirtyPurchaseBillIds);
    await _storage.saveIdSet(_keyDirtyDispatches, _dirtyDispatchIds);
    await _storage.saveDirtyCreditNoteIds(_dirtyCreditNoteIds);
    await _storage.saveDirtyDebitNoteIds(_dirtyDebitNoteIds);
    await _storage.saveIdSet(_keyDirtyHandovers, _dirtyHandoverIds);
    await _storage.saveIdSet(
      _keyDirtyVehicleCollections,
      _dirtyVehicleCollectionIds,
    );

    await _storage.saveDeletedCollectionIds(_locallyDeletedCollectionIds);
    await _storage.saveDeletedBillIds(_locallyDeletedBillIds);
    await _storage.saveIdSet(_keyCloudDeletedBills, _cloudDeletedBillIds);
    await _storage.saveIdSet(_keyDeletedOrders, _locallyDeletedOrderIds);
    await _storage.saveIdSet(_keyCloudDeletedOrders, _cloudDeletedOrderIds);
    await _storage.saveIdSet(
      _keyDeletedPurchaseBills,
      _locallyDeletedPurchaseBillIds,
    );
    await _storage.saveIdSet(
      _keyCloudDeletedPurchaseBills,
      _cloudDeletedPurchaseBillIds,
    );
    await _storage.saveIdSet(
      _keyDeletedSalesBills,
      _locallyDeletedSalesBillIds,
    );
    await _storage.saveIdSet(
      _keyCloudDeletedSalesBills,
      _cloudDeletedSalesBillIds,
    );
    await _storage.saveIdSet(_keyDeletedDispatches, _locallyDeletedDispatchIds);
    await _storage.saveIdSet(
      _keyDeletedCreditNotes,
      _locallyDeletedCreditNoteIds,
    );
    await _storage.saveIdSet(
      _keyDeletedDebitNotes,
      _locallyDeletedDebitNoteIds,
    );
    await _storage.saveIdSet(_keyDeletedHandovers, _locallyDeletedHandoverIds);
    await _storage.saveIdSet(
      _keyDeletedVehicleCollections,
      _locallyDeletedVehicleCollectionIds,
    );
    await _storage.saveTxResetEpoch(_lastTxResetEpoch);
    await _storage.saveBoolFlag(_keyDirtyTxResetFlag, _dirtyTxResetFlag);
    await _storage.flushDesktopVaultNow();
  }

  /// Clears ALL bills, orders, collections, dispatches, purchases, handovers,
  /// credit/debit notes, and POs locally and across all synced devices, while
  /// keeping routes, outlets, catalog/stock, users, ledgers, and settings safe.
  Future<void> resetTransactions() async {
    final resetEpoch = DateTime.now().toUtc();

    _collections.clear();
    _pendingBills.clear();
    _salesOrders.clear();
    _salesBills.clear();
    _purchaseBills.clear();
    _deliveryDispatches.clear();
    _creditNotes.clear();
    _debitNotes.clear();
    _outletAdvanceDeductions.clear();
    _purchaseOrders.clear();
    _cashHandovers.clear();
    _vehicleCollections.clear();

    _dirtyCollectionIds.clear();
    _dirtyBillIds.clear();
    _dirtyOrderIds.clear();
    _dirtySalesBillIds.clear();
    _dirtyPurchaseBillIds.clear();
    _dirtyDispatchIds.clear();
    _dirtyCreditNoteIds.clear();
    _dirtyDebitNoteIds.clear();
    _dirtyAdvanceDeductionsFlag = false;
    _dirtyHandoverIds.clear();
    _dirtyVehicleCollectionIds.clear();

    _locallyDeletedCollectionIds.clear();
    _locallyDeletedBillIds.clear();
    _cloudDeletedBillIds.clear();
    _sessionDeletedBillIds.clear();
    _locallyDeletedOrderIds.clear();
    _cloudDeletedOrderIds.clear();
    _sessionDeletedOrderIds.clear();
    _locallyDeletedPurchaseBillIds.clear();
    _cloudDeletedPurchaseBillIds.clear();
    _sessionDeletedPurchaseBillIds.clear();
    _locallyDeletedSalesBillIds.clear();
    _cloudDeletedSalesBillIds.clear();
    _sessionDeletedSalesBillIds.clear();
    _locallyDeletedDispatchIds.clear();
    _locallyDeletedCreditNoteIds.clear();
    _locallyDeletedDebitNoteIds.clear();
    _locallyDeletedHandoverIds.clear();
    _locallyDeletedVehicleCollectionIds.clear();

    _lastTxResetEpoch = resetEpoch;
    _dirtyTxResetFlag = true;

    _syncOpenOrderStockReservations();
    _invalidateCaches();
    await _persistAllTransactionState();
    notifyListeners();

    if (await _supabase.clearAllTransactions(resetEpoch: resetEpoch)) {
      _dirtyTxResetFlag = false;
      await _storage.saveBoolFlag(_keyDirtyTxResetFlag, false);
      await _storage.flushDesktopVaultNow();
    }
  }

  // Reset to initial sample data
  Future<void> resetToSample() async {
    _initFuture = null;
    await _storage.clearAll();
    await initialize();
  }

  // ===========================================================================
  // LAPTOP OFFICE ERP: Purchase, Stock Allocation, Billing & Delivery Dispatch
  // ===========================================================================

  Future<void> _upsertUpdatedProductOverride(CatalogProduct? updated) async {
    if (updated == null) return;
    final product = _withoutBatchTrackingForSupportedFirms(updated);
    final key = OrderCatalogService.skuKey(product);
    final duplicateIds = _customProducts
        .where(
          (p) => p.id != product.id && OrderCatalogService.skuKey(p) == key,
        )
        .map((p) => p.id)
        .toList();
    if (duplicateIds.isNotEmpty) {
      _customProducts.removeWhere((p) => duplicateIds.contains(p.id));
      for (final dupId in duplicateIds) {
        _dirtyProductIds.remove(dupId);
        _locallyDeletedProductIds.add(dupId);
      }
    }
    final idx = _customProducts.indexWhere((p) => p.id == product.id);
    if (idx != -1) {
      _customProducts[idx] = product;
    } else {
      _customProducts.add(product);
    }
    _productMutationRev[product.id] =
        (_productMutationRev[product.id] ?? 0) + 1;
    _locallyDeletedProductIds.remove(product.id);
    _dirtyProductIds.add(product.id);
  }

  Future<void> _flushDirtyCustomProducts(Set<String> touchedIds) async {
    if (touchedIds.isEmpty) return;
    // Inside an active _businessWrite + localTransactionActive, cloud pushes wait
    // until commit/sync and _businessWrite commits _customProducts atomically once.
    if (!StorageService.businessTransactionActive) {
      await _storage.saveCustomProducts(_customProducts);
    }
    await _storage.saveIdSet(_keyDeletedProducts, _locallyDeletedProductIds);
    await _storage.saveIdSet(_keyDirtyProducts, _dirtyProductIds);
    if (SupabaseService.localTransactionActive) return;
    final deletedPush = touchedIds
        .where(_locallyDeletedProductIds.contains)
        .toList();
    if (deletedPush.isNotEmpty &&
        await _supabase.deleteCustomProductsBulk(deletedPush)) {
      _locallyDeletedProductIds.removeAll(deletedPush);
      await _storage.saveIdSet(_keyDeletedProducts, _locallyDeletedProductIds);
    }
    final batch = _customProducts
        .where((p) => touchedIds.contains(p.id))
        .toList();
    if (batch.isEmpty) return;
    final pushedRevs = <String, int>{
      for (final p in batch) p.id: _productMutationRev[p.id] ?? 0,
    };
    if (await _supabase.saveCustomProductsBulk(batch)) {
      for (final entry in pushedRevs.entries) {
        if ((_productMutationRev[entry.key] ?? 0) == entry.value) {
          _dirtyProductIds.remove(entry.key);
          _acceptStockAcknowledgement(entry.key);
        }
      }
      await _storage.saveIdSet(_keyDirtyProducts, _dirtyProductIds);
      await _storage.saveCustomProducts(_customProducts);
    }
  }

  void _acceptStockAcknowledgement(String id) {
    final acknowledged = _supabase.takeStockAcknowledgement(id);
    if (acknowledged == null) return;
    final idx = _customProducts.indexWhere((p) => p.id == id);
    if (idx == -1) return;
    _customProducts[idx] = acknowledged;
    OrderCatalogService.addCustomProduct(acknowledged);
    _syncOpenOrderStockReservations();
  }

  Future<({Set<String> touchedIds, Map<String, ProductBatch> resolvedBatches})>
  _applySinglePurchaseBillToInventory(
    PurchaseBillModel bill, {
    PurchaseBillModel? oldBill,
    Map<String, double>? saleRateOverridesByItemKey,
    Map<String, double>? mrpOverridesByItemKey,
  }) async {
    final Map<
      String,
      ({
        String productId,
        String? variantLabel,
        String? batchId,
        String? batchNo,
        double deltaUnits,
        double? pRate,
        double? sRate,
        double? mrp,
        double? gst,
      })
    >
    adjustments = {};

    if (oldBill != null && oldBill.stockPosted) {
      for (final oldIt in oldBill.items) {
        final key = oldIt.itemKey;
        adjustments[key] = (
          productId: oldIt.productId,
          variantLabel: oldIt.variantLabel,
          batchId: oldIt.batchId,
          batchNo: oldIt.batchNo,
          deltaUnits:
              (adjustments[key]?.deltaUnits ?? 0) - oldIt.totalUnits.toDouble(),
          pRate: null,
          sRate: null,
          mrp: null,
          gst: null,
        );
      }
    }
    final Map<String, double> firstPaidRateByBaseKey = {};
    String lotKeyFor(ErpBillLineItem it, double effRate) {
      final baseKey = it.itemKey;
      final hasBatch =
          (it.batchNo != null && it.batchNo!.trim().isNotEmpty) ||
          (it.batchId != null && it.batchId!.trim().isNotEmpty);
      if (hasBatch || effRate < 1.0) return baseKey;
      final recorded = firstPaidRateByBaseKey[baseKey];
      if (recorded == null || (recorded - effRate).abs() <= 0.005) {
        firstPaidRateByBaseKey.putIfAbsent(baseKey, () => effRate);
        return baseKey;
      }
      return '$baseKey#r=${effRate.toStringAsFixed(2)}';
    }

    for (final it in bill.items) {
      // Keep the supplier's purchase rate before discount. The voucher owns
      // the separate discount and net cost; never compound it into this rate.
      final double effectiveItemRate = it.rate;
      final key = lotKeyFor(it, effectiveItemRate);
      final prev = adjustments[key];
      final prevDelta = prev?.deltaUnits ?? 0.0;
      // Preserve real billing rate over Rs 0.05-0.20 promo/scheme lines in Excel imports
      final existingRate = prev?.pRate;
      final double? chosenPurchaseRate = effectiveItemRate > 0
          ? (existingRate != null &&
                    existingRate > effectiveItemRate &&
                    effectiveItemRate < 1.0
                ? existingRate
                : effectiveItemRate)
          : existingRate;
      adjustments[key] = (
        productId: it.productId,
        variantLabel: it.variantLabel,
        batchId: it.batchId ?? prev?.batchId,
        batchNo: it.batchNo ?? prev?.batchNo,
        deltaUnits: prevDelta + it.totalUnits.toDouble(),
        pRate: chosenPurchaseRate,
        sRate: saleRateOverridesByItemKey?[it.itemKey],
        mrp: null,
        gst: null,
      );
    }

    final touchedProductIds = <String>{};
    final resolvedBatches = <String, ProductBatch>{};
    for (final entry in adjustments.entries) {
      final adj = entry.value;
      final existingProd = OrderCatalogService.findProductById(adj.productId);
      if (existingProd == null) continue;
      final existingVariant = existingProd.variants.isNotEmpty
          ? existingProd.variantByLabel(adj.variantLabel)
          : null;
      final currentSale =
          existingProd.resolveVariant(existingVariant).rate;
      // Only seed sale rate for brand-new/unpriced SKUs (currentSale <= 0).
      final initialSaleRate =
          (currentSale <= 0 && adj.sRate != null && adj.sRate! > 0)
          ? adj.sRate
          : null;
      final res = OrderCatalogService.applyStockAndRatesDetailed(
        productId: adj.productId,
        variantLabel: adj.variantLabel,
        batchId: adj.batchId,
        batchNo: adj.batchNo,
        stockDeltaUnits: adj.deltaUnits,
        purchaseRate: adj.pRate,
        saleRate: initialSaleRate,
        mrp: adj.mrp,
        gstPercent: adj.gst,
        autoCreateBatchOnRateChange: false,
        preserveSellingMasterPrices: initialSaleRate == null,
        batchSupplier: bill.supplierName,
        batchDate: bill.purchaseDate,
      );
      await _upsertUpdatedProductOverride(res.product);
      touchedProductIds.add(res.product.id);
      if (res.batch != null) {
        resolvedBatches[entry.key] = res.batch!;
      }
    }
    return (touchedIds: touchedProductIds, resolvedBatches: resolvedBatches);
  }

  /// Saves a Purchase Bill and posts net stock + batch rate updates into inventory.
  Future<PurchaseBillModel> _resolvePurchaseSupplier(PurchaseBillModel bill) async {
    if (bill.supplierName.trim().isEmpty) {
      throw StateError('Enter the supplier name before saving the purchase bill.');
    }
    final firm = normalizeFirmName(bill.firm);
    if (firm.isEmpty) throw StateError('Select Purva Enterprises or Manas Sales.');
    final match = PurchaseSupplierResolver.resolve(name: bill.supplierName,
      gstin: bill.supplierGst, parties: allKnownPurchasePartiesForFirm(firm));
    final name = match?.name ?? bill.supplierName.trim();
    final existingLedger = _tallyLedgers.where((l) =>
      normalizeFirmName(l.firm) == firm &&
      (l.linkedPurchasePartyId == match?.id && match != null ||
       PurchaseSupplierResolver.nameKey(l.name) == PurchaseSupplierResolver.nameKey(name))).toList();
    if (existingLedger.length > 1 || (existingLedger.isNotEmpty &&
        existingLedger.first.groupName != TallyLedgerGroups.sundryCreditors)) {
      throw StateError('The supplier ledger is not unique or is not a purchase creditor. Check the ledger before saving.');
    }
    final ledger = existingLedger.isEmpty ? null : existingLedger.first;
    final canonicalName = ledger?.name ?? name;
    final party = await addPurchaseParty(
      existingId: match != null && _purchaseParties.any((p) => p.id == match.id) ? match.id : null,
      name: canonicalName, firm: firm,
      gstin: match?.gstin.trim().isNotEmpty == true ? match!.gstin : bill.supplierGst,
      mobileNumber: match?.mobileNumber.trim().isNotEmpty == true ? match!.mobileNumber : bill.supplierPhone,
      address: match?.address ?? '',
    );
    if (ledger == null) {
      await addTallyLedger(TallyLedgerModel(id: '', name: party.name, firm: firm,
        groupName: TallyLedgerGroups.sundryCreditors, gstin: party.gstin,
        mobileNumber: party.mobileNumber, address: party.address,
        linkedPurchasePartyId: party.id));
    } else if (ledger.linkedPurchasePartyId != party.id) {
      await addTallyLedger(ledger.copyWith(linkedPurchasePartyId: party.id));
    }
    return bill.copyWith(firm: firm, supplierName: canonicalName,
      supplierGst: party.gstin, supplierPhone: party.mobileNumber);
  }

  Future<PurchaseBillModel> savePurchaseBill(
    PurchaseBillModel bill, {
    Map<String, double>? saleRateOverridesByItemKey,
    Map<String, double>? mrpOverridesByItemKey,
  }) => _businessWrite(() async {
    if (!bill.additionalDiscount.isFinite || bill.additionalDiscount < 0 ||
        bill.additionalDiscount > bill.subtotal + bill.totalGst) {
      throw ArgumentError('Additional discount must be between zero and the bill total.');
    }
    if (bill.additionalDiscount > 0 &&
        (bill.subtotal + bill.totalGst - bill.additionalDiscount + bill.roundOff - bill.grandTotal).abs() > 0.02) {
      throw ArgumentError('Purchase total does not match the discount. Review the bill before saving.');
    }
    bill = await _resolvePurchaseSupplier(bill);
    final oldIdx = _purchaseBills.indexWhere((b) => b.id == bill.id);
    final oldBill = oldIdx != -1 ? _purchaseBills[oldIdx] : null;
    // Historical callers may still pass rate overrides. Purchase entry never
    // applies them: selling masters are edited only in Products.
    bill = bill.copyWith(priceWarnings: {
      ...?oldBill?.priceWarnings, ...bill.priceWarnings,
      ...PurchasePriceGuard.review(bill.items),
    }.toList());

    final invRes = await _applySinglePurchaseBillToInventory(
      bill,
      oldBill: oldBill,
      saleRateOverridesByItemKey: saleRateOverridesByItemKey,
      mrpOverridesByItemKey: mrpOverridesByItemKey,
    );
    final touchedProductIds = invRes.touchedIds;
    final resolvedItems = bill.items.map((it) {
      final effRate = it.rate;
      final rateLotKey = (it.batchNo == null && effRate >= 1.0)
          ? '${it.itemKey}#r=${effRate.toStringAsFixed(2)}'
          : null;
      final matchedBatch =
          (rateLotKey != null ? invRes.resolvedBatches[rateLotKey] : null) ??
          invRes.resolvedBatches[it.itemKey];
      if (matchedBatch == null) return it;
      return it.copyWith(
        batchId: matchedBatch.id,
        batchNo: matchedBatch.batchNo,
      );
    }).toList();

    final savedBill = bill.copyWith(items: resolvedItems, stockPosted: true);
    await _clearPurchaseBillTombstones([savedBill.id]);
    if (oldIdx != -1) {
      _purchaseBills[oldIdx] = savedBill;
    } else {
      _purchaseBills.insert(0, savedBill);
    }
    _purchaseBills.sort((a, b) => b.purchaseDate.compareTo(a.purchaseDate));
    _dirtyPurchaseBillIds.add(savedBill.id);

    await _storage.savePurchaseBills(_purchaseBills);
    await _storage.saveIdSet(_keyDirtyPurchaseBills, _dirtyPurchaseBillIds);
    await _storage.flushDesktopVaultNow();
    notifyListeners();

    await _flushDirtyCustomProducts(touchedProductIds);
    if (await _supabase.savePurchaseBillsBulk([savedBill])) {
      await _clearDirty(_dirtyPurchaseBillIds, _keyDirtyPurchaseBills, [
        savedBill.id,
      ]);
    }
    return savedBill;
  });

  /// Bulk-imports Purchase Vouchers (e.g. from Excel) and creates any missing SKUs in 1 atomic flush.
  Future<List<PurchaseBillModel>> importPurchaseVouchersBatch({
    required List<PurchaseBillModel> bills,
    List<CatalogProduct> newCatalogProducts = const [],
    double defaultSaleMarkupPercent = 10.0,
  }) => _businessWrite(() async {
    if (bills.isEmpty) return const [];

    final touchedProductIds = <String>{};
    for (final prod in newCatalogProducts) {
      // An import can create a missing SKU, never replace an existing master.
      if (OrderCatalogService.findProductById(prod.id) != null) continue;
      OrderCatalogService.addCustomProduct(prod);
      await _upsertUpdatedProductOverride(prod);
      touchedProductIds.add(prod.id);
    }

    final savedBills = <PurchaseBillModel>[];
    for (final draft in bills) {
      final bill = await _resolvePurchaseSupplier(draft);
      // Idempotently match existing voucher by ID or (firm + supplier + voucher number)
      var oldIdx = _purchaseBills.indexWhere((b) => b.id == bill.id);
      if (oldIdx == -1 && bill.billNumber.trim().isNotEmpty) {
        final normVoucher = bill.billNumber.trim().toLowerCase();
        final normSupplier = bill.supplierName.trim().toLowerCase();
        oldIdx = _purchaseBills.indexWhere(
          (b) =>
              b.firm == bill.firm &&
              b.billNumber.trim().toLowerCase() == normVoucher &&
              b.supplierName.trim().toLowerCase() == normSupplier,
        );
      }
      final oldBill = oldIdx != -1 ? _purchaseBills[oldIdx] : null;
      final normalizedBill = bill.copyWith(
        id: oldBill?.id ?? bill.id,
        priceWarnings: {...?oldBill?.priceWarnings, ...bill.priceWarnings,
          ...PurchasePriceGuard.review(bill.items)}.toList(),
      );

      final Map<String, double> saleRateOverrides = {};
      if (defaultSaleMarkupPercent >= 0) {
        for (final it in normalizedBill.items) {
          final existingProd = OrderCatalogService.findProductById(
            it.productId,
          );
          final resolved = existingProd?.resolveVariant(
            existingProd.variantByLabel(it.variantLabel),
          );
          final double currentSaleRate = resolved?.rate ?? 0.0;
          if (currentSaleRate <= 0 && it.rate >= 1.0) {
            saleRateOverrides[it.itemKey] = double.parse(
              (it.rate * (1 + defaultSaleMarkupPercent / 100.0))
                  .toStringAsFixed(2),
            );
          }
        }
      }

      final invRes = await _applySinglePurchaseBillToInventory(
        normalizedBill,
        oldBill: oldBill,
        saleRateOverridesByItemKey: saleRateOverrides.isEmpty
            ? null
            : saleRateOverrides,
      );
      touchedProductIds.addAll(invRes.touchedIds);

      final resolvedItems = normalizedBill.items.map((it) {
        final matchedBatch = invRes.resolvedBatches[it.itemKey];
        if (matchedBatch == null) return it;
        return it.copyWith(
          batchId: matchedBatch.id,
          batchNo: matchedBatch.batchNo,
        );
      }).toList();
      final saved = normalizedBill.copyWith(
        items: resolvedItems,
        stockPosted: true,
      );
      if (oldIdx != -1) {
        _purchaseBills[oldIdx] = saved;
      } else {
        _purchaseBills.insert(0, saved);
      }
      _dirtyPurchaseBillIds.add(saved.id);
      savedBills.add(saved);
    }

    await _clearPurchaseBillTombstones(savedBills.map((b) => b.id));
    _purchaseBills.sort((a, b) => b.purchaseDate.compareTo(a.purchaseDate));
    await _storage.savePurchaseBills(_purchaseBills);
    await _storage.saveIdSet(_keyDirtyPurchaseBills, _dirtyPurchaseBillIds);
    await _storage.flushDesktopVaultNow();
    notifyListeners();

    await _flushDirtyCustomProducts(touchedProductIds);
    if (savedBills.isNotEmpty &&
        await _supabase.savePurchaseBillsBulk(savedBills)) {
      await _clearDirty(
        _dirtyPurchaseBillIds,
        _keyDirtyPurchaseBills,
        savedBills.map((b) => b.id).toList(),
      );
    }
    return savedBills;
  });

  Future<void> _clearPurchaseBillTombstones(Iterable<String> ids) async {
    final targetIds = ids.toSet();
    if (targetIds.isEmpty) return;
    final changedLocal = _locallyDeletedPurchaseBillIds.any(targetIds.contains);
    final changedCloud = _cloudDeletedPurchaseBillIds.any(targetIds.contains);
    _locallyDeletedPurchaseBillIds.removeAll(targetIds);
    _cloudDeletedPurchaseBillIds.removeAll(targetIds);
    _sessionDeletedPurchaseBillIds.removeAll(targetIds);
    if (changedLocal) {
      await _storage.saveIdSet(
        _keyDeletedPurchaseBills,
        _locallyDeletedPurchaseBillIds,
      );
    }
    if (changedCloud) {
      await _storage.saveIdSet(
        _keyCloudDeletedPurchaseBills,
        _cloudDeletedPurchaseBillIds,
      );
    }
  }

  Future<void> deletePurchaseBill(String billId, {bool reverseStock = true}) =>
      _businessWrite(() async {
        final idx = _purchaseBills.indexWhere((b) => b.id == billId);
        if (idx == -1) return;
        final existing = _purchaseBills[idx];
        final touchedProductIds = <String>{};
        if (reverseStock && existing.stockPosted) {
          for (final it in existing.items) {
            final updated = OrderCatalogService.applyStockAndRates(
              productId: it.productId,
              variantLabel: it.variantLabel,
              batchId: it.batchId,
              batchNo: it.batchNo,
              stockDeltaUnits: -it.totalUnits.toDouble(),
            );
            if (updated != null) {
              await _upsertUpdatedProductOverride(updated);
              touchedProductIds.add(updated.id);
            }
          }
        }

        _purchaseBills.removeAt(idx);
        _dirtyPurchaseBillIds.remove(billId);
        _locallyDeletedPurchaseBillIds.add(billId);
        _cloudDeletedPurchaseBillIds.add(billId);
        _sessionDeletedPurchaseBillIds.add(billId);
        await _storage.savePurchaseBills(_purchaseBills);
        await _storage.saveIdSet(_keyDirtyPurchaseBills, _dirtyPurchaseBillIds);
        await _storage.saveIdSet(
          _keyDeletedPurchaseBills,
          _locallyDeletedPurchaseBillIds,
        );
        await _storage.saveIdSet(
          _keyCloudDeletedPurchaseBills,
          _cloudDeletedPurchaseBillIds,
        );
        await _storage.flushDesktopVaultNow();
        notifyListeners();

        await _flushDirtyCustomProducts(touchedProductIds);
        if (await _supabase.deletePurchaseBillsBulk([billId])) {
          _locallyDeletedPurchaseBillIds.remove(billId);
          await _storage.saveIdSet(
            _keyDeletedPurchaseBills,
            _locallyDeletedPurchaseBillIds,
          );
          await _supabase.saveDeletedPurchaseBillTombstones(
            _cloudDeletedPurchaseBillIds.toList(),
          );
        }
      });

  Future<void> adjustProductVariantStock({
    required String productId,
    String? variantLabel,
    String? batchId,
    String? batchNo,
    required double newStockUnits,
    double? purchaseRate,
    double? saleRate,
    double? mrp,
    double? gstPercent,
    String? scheme,
    int? pcsPerPatti,
    int? pattiPerOuter,
    int? pcsPerOuter,
    int? pcsPerJar,
    bool preserveExistingBatchPrices = true,
  }) => _businessWrite(() async {
    final prevProduct = saleRate != null
        ? OrderCatalogService.findProductById(productId)
        : null;
    final preRateSnapshot = prevProduct != null
        ? _snapshotProductRates([prevProduct])
        : const <String, double>{};
    final updated = OrderCatalogService.applyStockAndRates(
      productId: productId,
      variantLabel: variantLabel,
      batchId: batchId,
      batchNo: batchNo,
      absoluteStockUnits: newStockUnits,
      purchaseRate: purchaseRate,
      saleRate: saleRate,
      mrp: mrp,
      gstPercent: gstPercent,
      scheme: scheme,
      pcsPerPatti: pcsPerPatti,
      pattiPerOuter: pattiPerOuter,
      pcsPerOuter: pcsPerOuter,
      pcsPerJar: pcsPerJar,
      preserveExistingBatchPrices:
          preserveExistingBatchPrices && (batchId == null && batchNo == null),
    );
    if (updated == null) return;
    await _upsertUpdatedProductOverride(updated);
    if (saleRate != null && preRateSnapshot.isNotEmpty) {
      final changedRateKeys = _collectChangedRateKeys(
        preRateSnapshot,
        updated,
      );
      if (changedRateKeys.isNotEmpty) {
        await _syncBookedOrderRatesForCatalogUpdates(
          changedRateKeys: changedRateKeys,
          notify: false,
        );
      }
    }
    _syncOpenOrderStockReservations();
    notifyListeners();
    await _flushDirtyCustomProducts({updated.id});
  });

  Future<void> _persistLegacyOrderStockState() async {
    _legacyOrderStock = Map<String, double>.from(
      OrderCatalogService.legacyOrderStockMap,
    );
    _dirtyLegacyOrderStockFlag = true;
    await _storage.saveLegacyOrderStock(_legacyOrderStock);
    await _storage.saveBoolFlag(_keyDirtyLegacyOrderStockFlag, true);
  }

  Future<void> _flushLegacyOrderStockToCloud() async {
    if (!_dirtyLegacyOrderStockFlag) return;
    try {
      if (await _supabase.saveLegacyOrderStock(_legacyOrderStock)) {
        _dirtyLegacyOrderStockFlag = false;
        await _storage.saveBoolFlag(_keyDirtyLegacyOrderStockFlag, false);
      }
    } catch (_) {}
  }

  /// Sets durable allocation stock for an order line item whose SKU/variant was
  /// retired or pruned from the live selling catalog without re-adding it to
  /// salesman booking lists.
  Future<void> setLegacyOrderAllocationStock({
    required String productId,
    String? variantLabel,
    required double newStockUnits,
  }) async {
    await _businessWrite(() async {
      OrderCatalogService.applyLegacyOrderStock(
        productId: productId,
        variantLabel: variantLabel,
        absoluteStockUnits: newStockUnits < 0 ? 0.0 : newStockUnits,
      );
      await _persistLegacyOrderStockState();
      _syncOpenOrderStockReservations();
      await _storage.flushDesktopVaultNow();
      notifyListeners();
    });
    await _flushLegacyOrderStockToCloud();
  }

  Future<CatalogProduct?> upsertProductBatch({
    required String productId,
    required ProductBatch batch,
  }) => _businessWrite(() async {
    final updated = OrderCatalogService.upsertProductBatch(
      productId: productId,
      batch: batch,
    );
    if (updated == null) return null;
    await _upsertUpdatedProductOverride(updated);
    notifyListeners();
    await _flushDirtyCustomProducts({updated.id});
    return updated;
  });

  Future<CatalogProduct?> deleteProductBatch({
    required String productId,
    required String batchId,
  }) => _businessWrite(() async {
    final updated = OrderCatalogService.deleteProductBatch(
      productId: productId,
      batchId: batchId,
    );
    if (updated == null) return null;
    await _upsertUpdatedProductOverride(updated);
    notifyListeners();
    await _flushDirtyCustomProducts({updated.id});
    return updated;
  });

  /// Generates the next readable note number (e.g. CRN-261211-001 / DRN-261211-001).
  String _nextNoteNumber(String type) {
    final prefix = type == 'credit' ? 'CRN' : 'DRN';
    final today = DateFormat('yyMMdd').format(DateTime.now());
    final existing = (type == 'credit' ? _creditNotes : _debitNotes)
        .where((n) => n.noteNumber.startsWith('$prefix-$today-'))
        .length;
    return '$prefix-$today-${(existing + 1).toString().padLeft(3, '0')}';
  }

  Future<DebitCreditNoteModel> _addNote({
    required String type,
    required String partyId,
    required String partyName,
    required String partyType,
    BillingType billingType = BillingType.withGst,
    required String? referencePendingBillId,
    required String? referenceBillNumber,
    required List<ErpBillLineItem> items,
    required double subtotal,
    required double totalGst,
    required double roundOff,
    required double grandTotal,
    String? notes,
    String? returnReason,
    String? ledger,
    DateTime? noteDate,
    required String firm,
  }) => _businessWrite(() async {
    var note = DebitCreditNoteModel(
      id: const Uuid().v4(),
      noteNumber: _nextNoteNumber(type),
      type: type,
      firm: firm,
      partyId: partyId,
      partyName: partyName,
      partyType: partyType,
      billingType: billingType,
      referencePendingBillId: referencePendingBillId,
      referenceBillNumber: referenceBillNumber,
      noteDate: noteDate ?? DateTime.now(),
      items: items,
      subtotal: subtotal,
      totalGst: totalGst,
      roundOff: roundOff,
      grandTotal: grandTotal,
      notes: notes,
      returnReason: returnReason,
      ledger: ledger,
      createdBy: _currentUser?.name ?? 'Office Staff',
    );

    // --- Stock adjustment ---
    // Credit note (customer returns goods)  -> stock INCREASES
    // Debit note   (we return to supplier)  -> stock DECREASES
    final postedItems = <ErpBillLineItem>[];
    for (final it in note.items) {
      if (it.isSchemeFree) {
        postedItems.add(it.copyWith(deductedUnits: 0));
        continue;
      }
      final current = OrderCatalogService.getLiveStock(
        it.productId,
        variantLabel: it.variantLabel,
        includeOrderReservations: false,
      );
      final delta = note.isCredit
          ? it.totalUnits.toDouble()
          : -it.totalUnits.toDouble();
      final newStock = (current + delta).clamp(0.0, double.infinity);
      await adjustProductVariantStock(
        productId: it.productId,
        variantLabel: it.variantLabel,
        newStockUnits: newStock,
      );
      postedItems.add(
        it.copyWith(
          deductedUnits: note.isCredit
              ? it.totalUnits
              : (current - newStock).round(),
        ),
      );
    }
    note = note.copyWith(items: postedItems);

    if (type == 'credit') {
      _creditNotes.insert(0, note);
      _dirtyCreditNoteIds.add(note.id);
      await _storage.saveCreditNotes(_creditNotes);
      await _storage.saveIdSet(_keyDirtyCreditNotes, _dirtyCreditNoteIds);
    } else {
      _debitNotes.insert(0, note);
      _dirtyDebitNoteIds.add(note.id);
      await _storage.saveDebitNotes(_debitNotes);
      await _storage.saveIdSet(_keyDirtyDebitNotes, _dirtyDebitNoteIds);
    }
    await _storage.flushDesktopVaultNow();
    notifyListeners();

    // Push to Supabase (best-effort; dirty ids keep it retry-safe offline).
    try {
      if (await _supabase.saveDebitCreditNotesBulk([note])) {
        if (type == 'credit') {
          _dirtyCreditNoteIds.remove(note.id);
          await _storage.saveIdSet(_keyDirtyCreditNotes, _dirtyCreditNoteIds);
        } else {
          _dirtyDebitNoteIds.remove(note.id);
          await _storage.saveIdSet(_keyDirtyDebitNotes, _dirtyDebitNoteIds);
        }
      }
    } catch (e) {
      debugPrint('Note cloud upsert notice: $e');
    }
    return note;
  });

  /// Records a Credit Note (sales return). Goods come back to us => stock increases.
  Future<DebitCreditNoteModel> addCreditNote({
    required String partyId,
    required String partyName,
    required String? referencePendingBillId,
    required String? referenceBillNumber,
    required List<ErpBillLineItem> items,
    required double subtotal,
    required double totalGst,
    required double roundOff,
    required double grandTotal,
    String? notes,
    String? returnReason,
    String? ledger,
    DateTime? noteDate,
    String firm = OrderCatalogService.purva,
    BillingType billingType = BillingType.withGst,
  }) => _addNote(
    type: 'credit',
    partyId: partyId,
    partyName: partyName,
    partyType: 'customer',
    referencePendingBillId: referencePendingBillId,
    referenceBillNumber: referenceBillNumber,
    items: items,
    subtotal: subtotal,
    totalGst: totalGst,
    roundOff: roundOff,
    grandTotal: grandTotal,
    notes: notes,
    returnReason: returnReason,
    ledger: ledger,
    noteDate: noteDate,
    firm: firm,
    billingType: billingType,
  );

  /// Records a Debit Note (purchase return). Goods go out to supplier => stock decreases.
  Future<DebitCreditNoteModel> addDebitNote({
    required String partyId,
    required String partyName,
    required String? referencePendingBillId,
    required String? referenceBillNumber,
    required List<ErpBillLineItem> items,
    required double subtotal,
    required double totalGst,
    required double roundOff,
    required double grandTotal,
    String? notes,
    String? returnReason,
    String? ledger,
    DateTime? noteDate,
    String firm = OrderCatalogService.purva,
    BillingType billingType = BillingType.withGst,
  }) => _addNote(
    type: 'debit',
    partyId: partyId,
    partyName: partyName,
    partyType: 'supplier',
    referencePendingBillId: referencePendingBillId,
    referenceBillNumber: referenceBillNumber,
    items: items,
    subtotal: subtotal,
    totalGst: totalGst,
    roundOff: roundOff,
    grandTotal: grandTotal,
    notes: notes,
    returnReason: returnReason,
    ledger: ledger,
    noteDate: noteDate,
    firm: firm,
    billingType: billingType,
  );

  /// Removes all line items from an order whose current live stock is zero.
  Future<int> removeZeroStockItemsFromOrder(String orderId) async {
    final idx = _salesOrders.indexWhere((o) => o.id == orderId);
    if (idx == -1) return 0;
    final order = _salesOrders[idx];
    final kept = <OrderItem>[];
    int removedCount = 0;
    for (final it in order.items) {
      final target = OrderCatalogService.resolveOrderItemTarget(
        it,
        firm: order.firm,
      );
      final liveStock = target.hasCatalogTarget && target.product != null
          ? OrderCatalogService.getLiveStock(
              target.product!.id,
              variantLabel: target.variant?.label ?? it.variantLabel,
              includeOrderReservations: false,
            )
          : OrderCatalogService.getLegacyOrderStock(
              it.productId,
              variantLabel: it.variantLabel,
            );
      if (liveStock <= 0.0001) {
        removedCount++;
      } else {
        kept.add(it);
      }
    }
    if (removedCount == 0) return 0;

    final newTotalAmt = kept.fold<double>(0.0, (s, i) => s + i.subtotal);
    final newTotalQty = kept.fold<int>(0, (s, i) => s + i.totalUnits);
    final updated = order.copyWith(
      items: kept,
      totalAmount: newTotalAmt,
      totalQuantity: newTotalQty,
      status: kept.isEmpty ? 'Cancelled' : order.status,
      updatedAt: DateTime.now(),
    );
    await addSalesOrder(updated);
    return removedCount;
  }

  Future<int> removeZeroStockItemsFromOrders(List<String> orderIds) async {
    int totalRemoved = 0;
    for (final id in orderIds) {
      totalRemoved += await removeZeroStockItemsFromOrder(id);
    }
    return totalRemoved;
  }

  /// Applies Load Sheet / SFA Auto-Order edits ("kami jaste", damage, returns,
  /// discount% changes, or zeroing out out-of-stock SKUs) directly onto Booked
  /// orders before invoices are issued so later Bill Conversion uses those exact
  /// adjusted quantities automatically.
  Future<List<SalesOrderModel>> applyLoadSheetAdjustmentsToOrders({
    required List<SalesOrderModel> orders,
    required Map<String, Map<String, int>> finalUnitsByOrderAndItemKey,
    Map<String, Map<String, double>> discountPercentByOrderAndItemKey =
        const {},
    Map<String, Map<String, double>> rateByOrderAndItemKey = const {},
    Map<String, Set<String>> manualRateLockedKeysByOrder = const {},
    List<OrderItem> Function(SalesOrderModel order)? extraItemsForOrder,
    bool removeZeroQtyLines = true,
  }) async {
    final List<SalesOrderModel> updatedOrders = [];
    final List<SalesOrderModel> dirtyToSync = [];
    final now = DateTime.now();

    for (final srcOrder in orders) {
      final idx = _salesOrders.indexWhere((o) => o.id == srcOrder.id);
      if (idx == -1) continue;
      final current = _salesOrders[idx];
      final statusLow = current.status.trim().toLowerCase();
      if (statusLow == 'billed' ||
          statusLow == 'delivered' ||
          statusLow == 'cancelled' ||
          statusLow == 'canceled') {
        updatedOrders.add(current);
        continue;
      }

      final unitEdits = finalUnitsByOrderAndItemKey[current.id];
      final discEdits = discountPercentByOrderAndItemKey[current.id];
      final rateEdits = rateByOrderAndItemKey[current.id];
      final rateLockKeys = manualRateLockedKeysByOrder[current.id];
      final nextItems = <OrderItem>[];
      bool changed = false;

      for (final it in current.items) {
        final key = it.cartKey;
        final targetUnits = unitEdits != null && unitEdits.containsKey(key)
            ? unitEdits[key]!
            : it.totalUnits;
        final nextDisc =
            (discEdits != null && discEdits.containsKey(key)
                    ? discEdits[key]!
                    : it.discountPercent)
                .clamp(0.0, 100.0)
                .toDouble();
        final nextRate = rateEdits != null && rateEdits.containsKey(key)
            ? rateEdits[key]!
            : it.rate;
        final bool rateChanged =
            rateEdits != null &&
            rateEdits.containsKey(key) &&
            (nextRate - it.rate).abs() > 0.0001;
        final bool nextRateLock =
            it.customRateLock ||
            rateChanged ||
            (rateLockKeys?.contains(key) ?? false);

        if (targetUnits <= 0 && removeZeroQtyLines) {
          changed = true;
          continue;
        }
        final safeUnits = targetUnits < 0 ? 0 : targetUnits;
        final norm = OrderCatalogService.comboQuantityForOrderItem(
          current, it, safeUnits,
        );
        if (norm.totalUnits != it.totalUnits ||
            (nextDisc - it.discountPercent).abs() > 0.001 ||
            (nextRate - it.rate).abs() > 0.0001 ||
            nextRateLock != it.customRateLock) {
          changed = true;
        }
        nextItems.add(
          it.copyWith(
            cases: norm.cases,
            units: norm.units,
            quantity: norm.totalUnits,
            discountPercent: nextDisc,
            rate: nextRate,
            customRateLock: nextRateLock,
          ),
        );
      }

      if (extraItemsForOrder != null) {
        final existingKeys = {for (final x in nextItems) x.cartKey};
        for (final extra in extraItemsForOrder(current)) {
          final key = extra.cartKey;
          if (existingKeys.contains(key)) continue;
          final targetUnits = unitEdits != null && unitEdits.containsKey(key)
              ? unitEdits[key]!
              : extra.totalUnits;
          if (targetUnits <= 0 && removeZeroQtyLines) continue;
          final safeUnits = targetUnits < 0 ? 0 : targetUnits;
          final upc = extra.unitsPerCase > 0 ? extra.unitsPerCase : 1;
          final norm = OrderItem.normalizeCaseAndUnits(
            cases: safeUnits ~/ upc,
            units: safeUnits % upc,
            unitsPerCase: upc,
          );
          final nextDisc =
              (discEdits != null && discEdits.containsKey(key)
                      ? discEdits[key]!
                      : extra.discountPercent)
                  .clamp(0.0, 100.0)
                  .toDouble();
          final nextRate = rateEdits != null && rateEdits.containsKey(key)
              ? rateEdits[key]!
              : extra.rate;
          final bool extraRateLock =
              extra.customRateLock ||
              (rateEdits != null &&
                  rateEdits.containsKey(key) &&
                  (nextRate - extra.rate).abs() > 0.0001) ||
              (rateLockKeys?.contains(key) ?? false);
          nextItems.add(
            extra.copyWith(
              cases: norm.cases,
              units: norm.units,
              quantity: norm.totalUnits,
              discountPercent: nextDisc,
              rate: nextRate,
              customRateLock: extraRateLock,
            ),
          );
          existingKeys.add(key);
          changed = true;
        }
      }

      if (!changed) {
        updatedOrders.add(current);
        continue;
      }

      final nextAmt = nextItems.fold<double>(0.0, (s, i) => s + i.subtotal);
      final nextQty = nextItems.fold<int>(0, (s, i) => s + i.totalUnits);
      final updated = current.copyWith(
        items: nextItems,
        totalAmount: nextAmt,
        totalQuantity: nextQty,
        status: nextItems.isEmpty ? 'Cancelled' : current.status,
        updatedAt: now,
      );
      _salesOrders[idx] = updated;
      _dirtyOrderIds.add(updated.id);
      dirtyToSync.add(updated);
      if (updated.items.isNotEmpty) {
        updatedOrders.add(updated);
      }
    }

    if (dirtyToSync.isNotEmpty) {
      _syncOpenOrderStockReservations();
      await _storage.saveSalesOrders(_salesOrders);
      await _storage.saveIdSet(_keyDirtyOrders, _dirtyOrderIds);
      notifyListeners();
      if (await _supabase.saveSalesOrdersBulk(dirtyToSync)) {
        for (final ord in dirtyToSync) {
          _dirtyOrderIds.remove(ord.id);
        }
        await _storage.saveIdSet(_keyDirtyOrders, _dirtyOrderIds);
      }
    }
    return updatedOrders;
  }

  String generateNextSalesInvoiceNumber(String firm, {
    int offset = 0,
    InvoiceSeriesConfig? seriesOverride,
  }) {
    final series = seriesOverride ?? _erpSettings.seriesFor(firm);
    final now = DateTime.now();
    final firmKey = _erpSettings.seriesKeyForFirm(firm);

    final existing = <String>{
      ..._salesBills.where((b) => _erpSettings.seriesKeyForFirm(b.firm) == firmKey)
          .map((b) => b.billNumber.trim().toUpperCase()),
      ..._pendingBills.where((b) => _erpSettings.seriesKeyForFirm(b.businessName) == firmKey)
          .map((b) => b.billNumber.trim().toUpperCase()),
    };

    // Skip past every number already issued in this series so a deleted or
    // edited bill can never hand out a duplicate.
    var highestUsed = 0;
    for (final raw in existing) {
      if (raw.isEmpty) continue;
      final used = series.numberFrom(raw,
          date: series.restartEachPeriod ? now : null) ?? 0;
      if (used > highestUsed) highestUsed = used;
    }

    final start = series.nextNumber <= 0 ? 1 : series.nextNumber;
    var seq = (highestUsed + 1 > start ? highestUsed + 1 : start) + offset;
    var candidate = series.format(now, seq);
    while (existing.contains(candidate.toUpperCase())) {
      seq++;
      candidate = series.format(now, seq);
    }
    return candidate;
  }

  Future<void> _loadErpSettings() async {
    _erpSettings = await _storage.loadErpSettings();
    _applyErpLetterheads();
  }

  void _applyErpLetterheads() {
    final overrides = <String, FirmBankInfo>{};
    _erpSettings.firmProfiles.forEach((id, profile) {
      final base = FirmDetailsHelper.baseFor(id);
      if (base != null) overrides[id] = profile.applyTo(base);
    });
    FirmDetailsHelper.setProfileOverrides(overrides);
    SalesInvoicePdfService.printSettings = _erpSettings.print;
    SalesInvoicePdfService.previousDuesResolver = (bills) {
      if (_disposed) return const {};
      return {for (final b in bills) b.id: getPreviousDueBillsForSalesBill(b)};
    };
    LoadSheetPdfService.settings = _erpSettings.loadSheet;
  }

  /// Saves company configuration from ERP > Settings, updates local storage,
  /// and pushes to Supabase so invoice numbering and letterhead settings sync
  /// across every connected device.
  Future<void> updateErpSettings(ErpSettings settings) async {
    _dirtyErpSettingsFlag = true;
    await _storage.saveErpSettings(settings);
    await _storage.saveBoolFlag(_keyDirtyErpSettingsFlag, true);
    _erpSettings = settings;
    _applyErpLetterheads();
    await _storage.flushDesktopVaultNow();
    notifyListeners();

    try {
      if (await _supabase.saveErpSettings(_erpSettings)) {
        _dirtyErpSettingsFlag = false;
        await _storage.saveBoolFlag(_keyDirtyErpSettingsFlag, false);
      }
    } catch (_) {}
  }

  /// Earliest selectable voucher date for [firm] once a forward date has been locked.
  DateTime? minWorkingDateForFirm(String firm) =>
      _erpSettings.minWorkingDateForFirm(firm);

  /// Strict minimum date for creating a NEW sales bill in [firm]:
  /// blocks billing on any previous date (before today, before the latest
  /// active sales bill date in that firm, or before any forward lock).
  DateTime effectiveMinSalesBillDateForFirm(String firm, {DateTime? now}) {
    final normFirm = normalizeFirmName(firm);
    var minDate = ErpSettings.dateOnly(now ?? DateTime.now());
    final locked = minWorkingDateForFirm(firm);
    if (locked != null && locked.isAfter(minDate)) {
      minDate = locked;
    }
    for (final b in _salesBills) {
      if (b.status.trim().toLowerCase() == 'cancelled') continue;
      if (normFirm.isNotEmpty && normalizeFirmName(b.firm) != normFirm) {
        continue;
      }
      final bd = ErpSettings.dateOnly(b.billDate);
      if (bd.isAfter(minDate)) {
        minDate = bd;
      }
    }
    return minDate;
  }

  /// Default voucher date for [firm]: the firm's forward locked date if ahead
  /// of [now], otherwise today.
  DateTime effectiveVoucherDateForFirm(String firm, {DateTime? now}) {
    final today = ErpSettings.dateOnly(now ?? DateTime.now());
    final locked = minWorkingDateForFirm(firm);
    return (locked != null && locked.isAfter(today)) ? locked : today;
  }

  /// Whether [date] falls before [firm]'s locked minimum date.
  bool isDateBeforeFirmLock(String firm, DateTime date) {
    final locked = minWorkingDateForFirm(firm);
    if (locked == null) return false;
    return ErpSettings.dateOnly(date).isBefore(locked);
  }

  /// Permanently advances [firm]'s minimum selectable date when a forward date
  /// later than [now] (and any previous lock) is chosen.
  Future<bool> lockFirmForwardDateIfNeeded(
    String firm,
    DateTime selectedDate, {
    DateTime? now,
  }) async {
    final picked = ErpSettings.dateOnly(selectedDate);
    final today = ErpSettings.dateOnly(now ?? DateTime.now());
    if (!picked.isAfter(today)) return false;
    final current = minWorkingDateForFirm(firm);
    if (current != null && !picked.isAfter(current)) return false;
    await updateErpSettings(_erpSettings.withMinWorkingDate(firm, picked));
    return true;
  }

  /// Keeps the series' next number ahead of the bill just saved.
  Future<void> advanceSalesInvoiceSeries(String firm, String billNumber) async {
    final series = _erpSettings.seriesFor(firm);
    final saved =
        series.numberFrom(
          billNumber,
          date: series.restartEachPeriod ? DateTime.now() : null,
        ) ??
        0;
    if (saved <= 0) return;
    final current = series.nextNumber <= 0 ? 1 : series.nextNumber;
    if (saved + 1 <= current) return;
    final key = _erpSettings.seriesKeyForFirm(firm);
    await updateErpSettings(
      _erpSettings.copyWith(
        salesSeries: {
          ..._erpSettings.salesSeries,
          key: series.copyWith(nextNumber: saved + 1),
        },
      ),
    );
  }

  /// Remember-rate-back-to-catalog hook removed: per-bill sale rate edits
  /// must apply only to that invoice, never overwriting system master rates.

  /// Creates a Sales Bill, deducts live inventory, and generates a linked PendingBill
  /// for Delivery Dispatch and Collection tracking.
  Future<SalesBillModel> createSalesBill(
    SalesBillModel draftBill, {
    bool deductStock = true,
    Set<String> saleRateUpdateItemKeys = const {},
  }) => _businessWrite(() async {
    final alreadySaved = _salesBills
        .where((b) => b.id == draftBill.id)
        .firstOrNull;
    if (alreadySaved != null) return alreadySaved;
    final hiddenItems = draftBill.items.where((i) =>
        OrderCatalogService.findProductById(i.productId)?.hiddenFromBilling == true).toList();
    if (hiddenItems.isNotEmpty) {
      throw StateError('${hiddenItems.first.productName} is hidden from new billing. Show it again from Product options, or select the new pack.');
    }
    if (draftBill.status == 'Reserved' && (draftBill.items.isNotEmpty || draftBill.grandTotal != 0)) {
      throw StateError('A blank invoice can only reserve a number. Remove all products first.');
    }
    final issuedNumber = await _supabase.claimSalesInvoiceNumber(
      firm: draftBill.firm,
      billId: draftBill.id,
      suggested: draftBill.billNumber,
      localSeries: _erpSettings.seriesFor(draftBill.firm),
      localNumbers: [
        ..._salesBills
            .where((b) => b.firm == draftBill.firm)
            .map((b) => b.billNumber),
        ..._pendingBills
            .where((b) => b.businessName == draftBill.firm)
            .map((b) => b.billNumber),
      ],
    );
    final resolvedPendingId = draftBill.pendingBillId.trim().isNotEmpty
        ? draftBill.pendingBillId.trim()
        : 'pb_sb_${_uuid.v4()}';
    SalesBillModel finalBill = draftBill.copyWith(
      billNumber: issuedNumber,
      pendingBillId: resolvedPendingId,
      buyerGstin: draftBill.billingType == BillingType.withoutGst ? '' :
        (draftBill.buyerGstin.isNotEmpty ? draftBill.buyerGstin :
          (_tallyLedgers.where((l) => l.linkedShopId == draftBill.shopId && l.firm == draftBill.firm).firstOrNull?.gstin.trim().isNotEmpty == true
              ? _tallyLedgers.where((l) => l.linkedShopId == draftBill.shopId && l.firm == draftBill.firm).first.gstin
              : (_shops.where((s) => s.id == draftBill.shopId).firstOrNull?.gstin ?? ''))),
    );
    if (finalBill.shopId.trim().isNotEmpty &&
        !_shops.any((s) => s.id == finalBill.shopId)) {
      final matchingLedger = _tallyLedgers
          .where(
            (l) =>
                l.groupName == TallyLedgerGroups.sundryDebtors &&
                (l.id == finalBill.shopId ||
                    l.linkedShopId == finalBill.shopId),
          )
          .firstOrNull;
      final ensuredShop = await ensureBillingCustomerShop(
        ShopModel(
          id: finalBill.shopId,
          name: finalBill.shopName,
          routeId: finalBill.routeId,
          routeName: finalBill.routeName,
          mobileNumber: finalBill.shopMobile.isNotEmpty
              ? finalBill.shopMobile
              : (matchingLedger?.mobileNumber ?? ''),
          address: finalBill.shopAddress.isNotEmpty
              ? finalBill.shopAddress
              : (matchingLedger?.address ?? ''),
        ),
      );
      finalBill = finalBill.copyWith(
        shopId: ensuredShop.id,
        shopName: ensuredShop.name,
        routeId: ensuredShop.routeId,
        routeName: ensuredShop.routeName,
        shopMobile: ensuredShop.mobileNumber,
        shopAddress: ensuredShop.address,
      );
    }

    final touchedProductIds = <String>{};
    var touchedLegacyStock = false;
    final deductedItems = <ErpBillLineItem>[];
    if (deductStock) {
      for (final it in finalBill.items) {
        if (it.totalUnits <= 0) {
          deductedItems.add(it);
          continue;
        }
        // Stock can run short between picking and saving. Record what the
        // deduction really removed so a cancel or edit puts back exactly that
        // much, never the full billed quantity (which invents stock).
        final before = OrderCatalogService.getBaseStock(
          it.productId,
          variantLabel: it.variantLabel,
          batchId: it.batchId,
          batchNo: it.batchNo,
        );
        final updated = OrderCatalogService.applyStockAndRates(
          productId: it.productId,
          variantLabel: it.variantLabel,
          batchId: it.batchId,
          batchNo: it.batchNo,
          stockDeltaUnits: -it.totalUnits.toDouble(),
        );
        var applied = 0;
        if (updated != null) {
          final after = OrderCatalogService.getBaseStock(
            it.productId,
            variantLabel: it.variantLabel,
            batchId: it.batchId,
            batchNo: it.batchNo,
          );
          final removed = before - after;
          final units = removed <= 0 ? 0 : removed.round();
          applied = units > it.totalUnits ? it.totalUnits : units;
          await _upsertUpdatedProductOverride(updated);
          touchedProductIds.add(updated.id);
        } else if (before > 0.0001) {
          final after = OrderCatalogService.applyLegacyOrderStock(
            productId: it.productId,
            variantLabel: it.variantLabel,
            stockDeltaUnits: -it.totalUnits.toDouble(),
          );
          final removed = before - after;
          final units = removed <= 0 ? 0 : removed.round();
          applied = units > it.totalUnits ? it.totalUnits : units;
          touchedLegacyStock = true;
        }
        deductedItems.add(it.copyWith(deductedUnits: applied));
      }
      if (touchedLegacyStock) {
        await _persistLegacyOrderStockState();
      }
    }
    final persistedBill = deductStock
        ? finalBill.copyWith(items: deductedItems)
        : finalBill;

    await _clearSalesBillTombstones([persistedBill.id]);
    _salesBills.removeWhere((b) => b.id == persistedBill.id);
    _salesBills.insert(0, persistedBill);
    _salesBills.sort(SalesBillModel.compareBySerialDesc);
    _dirtySalesBillIds.add(persistedBill.id);

    await _storage.saveSalesBills(_salesBills);
    await _storage.saveIdSet(_keyDirtySalesBills, _dirtySalesBillIds);
    await advanceSalesInvoiceSeries(
      persistedBill.firm,
      persistedBill.billNumber,
    );

    if (persistedBill.status == 'Reserved') {
      await _storage.flushDesktopVaultNow();
      notifyListeners();
      if (await _supabase.saveSalesBillsBulk([persistedBill])) {
        await _clearDirty(_dirtySalesBillIds, _keyDirtySalesBills, [
          persistedBill.id,
        ]);
      }
      return persistedBill;
    }

    PendingBillModel? previousPending;
    for (final b in _pendingBills) {
      if (b.id == resolvedPendingId) {
        previousPending = b;
        break;
      }
    }
    // Re-creating a bill for an existing pending id must not erase money
    // already collected against it.
    final carriedCollected = previousPending == null
        ? 0.0
        : (previousPending.collectedAmount > finalBill.grandTotal
              ? finalBill.grandTotal
              : previousPending.collectedAmount);
    final pendingBill = PendingBillModel(
      billingType: finalBill.billingType,
      id: resolvedPendingId,
      businessName: finalBill.firm,
      routeId: finalBill.routeId,
      routeName: finalBill.routeName,
      shopId: finalBill.shopId,
      shopName: finalBill.shopName,
      invoiceDate: finalBill.billDate,
      deliveryDate: finalBill.billDate,
      billNumber: finalBill.billNumber,
      totalAmount: finalBill.grandTotal,
      collectedAmount: carriedCollected,
      status: carriedCollected > 0.001
          ? previousPending!.status
          : 'awaiting_delivery',
      createdAt: finalBill.createdAt,
    );
    await _clearPendingBillTombstones([pendingBill.id]);
    _pendingBills.removeWhere((b) => b.id == pendingBill.id);
    _pendingBills.insert(0, pendingBill);
    _dirtyBillIds.add(pendingBill.id);
    await _storage.savePendingBills(_pendingBills);
    await _storage.saveIdSet(_keyDirtyBills, _dirtyBillIds);
    await _storage.flushDesktopVaultNow();

    notifyListeners();
    await _flushDirtyCustomProducts(touchedProductIds);
    if (touchedLegacyStock) {
      await _flushLegacyOrderStockToCloud();
    }
    if (await _supabase.saveSalesBillsBulk([persistedBill])) {
      await _clearDirty(_dirtySalesBillIds, _keyDirtySalesBills, [
        persistedBill.id,
      ]);
    }
    if (await _supabase.savePendingBill(pendingBill)) {
      await _clearDirty(_dirtyBillIds, _keyDirtyBills, [pendingBill.id]);
    }
    await _autoApplyOutletAdvanceToPendingBill(pendingBill);
    return persistedBill;
  });

  /// Note: ensure Order reservations always mirror current stock immediately
  /// after bill deletion or editing.

  double _collectedAmountForSalesBill(SalesBillModel bill) {
    final normalizedNumber = bill.billNumber.trim().toLowerCase();
    final normalizedFirm = bill.firm.trim().toLowerCase();
    final normalizedShopId = bill.shopId.trim().toLowerCase();
    final normalizedShopName = bill.shopName.trim().toLowerCase();
    final pendingBills = _pendingBills.where((pending) {
      if (pending.id == bill.pendingBillId) return true;
      return pending.billNumber.trim().toLowerCase() == normalizedNumber &&
          pending.businessName.trim().toLowerCase() == normalizedFirm &&
          pending.shopId.trim().toLowerCase() == normalizedShopId;
    });
    final pendingCollected = pendingBills.fold<double>(
      0.0,
      (maximum, pending) =>
          pending.collectedAmount > maximum ? pending.collectedAmount : maximum,
    );
    final collectionTotal = _billCollections
        .where((collection) {
          if (collection.billNumber.trim().toLowerCase() != normalizedNumber ||
              collection.businessName.trim().toLowerCase() != normalizedFirm) {
            return false;
          }
          final collectionShopId = collection.shopId.trim().toLowerCase();
          if (collectionShopId.isNotEmpty && normalizedShopId.isNotEmpty) {
            return collectionShopId == normalizedShopId;
          }
          return collection.shopName.trim().toLowerCase() == normalizedShopName;
        })
        .fold<double>(
          0.0,
          (sum, collection) => sum + collection.billAppliedCashAmount,
        );
    return pendingCollected > collectionTotal
        ? pendingCollected
        : collectionTotal;
  }

  Set<String> _matchingPendingIdsForSalesBill(SalesBillModel sb) {
    return <String>{
      if (sb.pendingBillId.trim().isNotEmpty) sb.pendingBillId.trim(),
      for (final b in _pendingBills)
        if (b.billNumber.trim().toLowerCase() ==
                sb.billNumber.trim().toLowerCase() &&
            b.businessName.trim().toLowerCase() ==
                sb.firm.trim().toLowerCase() &&
            b.shopId.trim().toLowerCase() == sb.shopId.trim().toLowerCase())
          b.id,
    };
  }

  /// Cancels a Sales Bill without removing its invoice number or audit history.
  Future<SalesCancellationResult> cancelSalesBill(
    String salesBillId, {
    String? note,
  }) => _businessWrite(() async {
    if (!_cancellingSalesBillIds.add(salesBillId)) {
      return SalesCancellationResult.alreadyCancelled;
    }
    try {
      final idx = _salesBills.indexWhere((b) => b.id == salesBillId);
      if (idx == -1) return SalesCancellationResult.notFound;
      final sb = _salesBills[idx];
      _checkDeliveryLock(sb.pendingBillId);
      if (sb.status.trim().toLowerCase() == 'cancelled') {
        return SalesCancellationResult.alreadyCancelled;
      }
      if (_collectedAmountForSalesBill(sb) > 0.001) {
        return SalesCancellationResult.paymentReceived;
      }

      await _supabase.retainSalesInvoiceNumber(sb.firm, sb.id, sb.billNumber);

      final touchedProductIds = <String>{};
      var touchedLegacyStock = false;
      for (final it in sb.items) {
        if (it.restoreUnits <= 0) continue;
        final updated = OrderCatalogService.applyStockAndRates(
          productId: it.productId,
          variantLabel: it.variantLabel,
          batchId: it.batchId,
          batchNo: it.batchNo,
          stockDeltaUnits: it.restoreUnits.toDouble(),
        );
        if (updated != null) {
          await _upsertUpdatedProductOverride(updated);
          touchedProductIds.add(updated.id);
        } else if ((it.deductedUnits ?? 0) > 0) {
          OrderCatalogService.applyLegacyOrderStock(
            productId: it.productId,
            variantLabel: it.variantLabel,
            stockDeltaUnits: it.restoreUnits.toDouble(),
          );
          touchedLegacyStock = true;
        }
      }
      if (touchedLegacyStock) {
        await _persistLegacyOrderStockState();
      }

      final cancelledBill = sb.copyWith(
        status: 'Cancelled',
        cancelledItems: sb.items,
        items: const [],
        subtotal: 0,
        totalGst: 0,
        roundOff: 0,
        grandTotal: 0,
      );
      _salesBills[idx] = cancelledBill;
      _dirtySalesBillIds.add(salesBillId);

      final matchingPendingIds = _matchingPendingIdsForSalesBill(sb);

      await _storage.saveSalesBills(_salesBills);
      await _storage.saveIdSet(_keyDirtySalesBills, _dirtySalesBillIds);
      if (sb.orderId != null && sb.orderId!.trim().isNotEmpty) {
        final orderIdx = _salesOrders.indexWhere((o) => o.id == sb.orderId);
        if (orderIdx != -1 &&
            _salesOrders[orderIdx].status.trim().toLowerCase() != 'cancelled') {
          final cancelledOrder = _salesOrders[orderIdx].copyWith(
            status: 'Cancelled',
            updatedAt: DateTime.now(),
          );
          _salesOrders[orderIdx] = cancelledOrder;
          _syncOpenOrderStockReservations();
          _dirtyOrderIds.add(cancelledOrder.id);
          await _storage.saveSalesOrders(_salesOrders);
          await _storage.saveIdSet(_keyDirtyOrders, _dirtyOrderIds);
          if (await _supabase.saveSalesOrder(cancelledOrder)) {
            _dirtyOrderIds.remove(cancelledOrder.id);
            await _storage.saveIdSet(_keyDirtyOrders, _dirtyOrderIds);
          }
        }
      }

      for (final pbId in matchingPendingIds) {
        final pendingIdx = _pendingBills.indexWhere((b) => b.id == pbId);
        if (pendingIdx != -1) {
          final cancelledPending = _pendingBills[pendingIdx].copyWith(
            status: 'cancelled',
            totalAmount: 0,
          );
          _pendingBills[pendingIdx] = cancelledPending;
          _dirtyBillIds.add(pbId);
        }
        final dispatch = getDispatchForBill(pbId);
        if (dispatch != null) {
          await _updateDispatchStatus(
            pbId,
            'cancelled',
            note: note?.trim().isNotEmpty == true
                ? note!.trim()
                : 'Sales invoice cancelled',
          );
        }
      }
      _syncOpenOrderStockReservations();
      await _storage.savePendingBills(_pendingBills);
      await _storage.saveIdSet(_keyDirtyBills, _dirtyBillIds);
      await _storage.flushDesktopVaultNow();
      _allBillSummariesCache = null;
      _shopBalanceCache = null;
      notifyListeners();

      await _flushDirtyCustomProducts(touchedProductIds);
      if (touchedLegacyStock) {
        await _flushLegacyOrderStockToCloud();
      }
      if (await _supabase.saveSalesBillsBulk([cancelledBill])) {
        await _clearDirty(_dirtySalesBillIds, _keyDirtySalesBills, [
          cancelledBill.id,
        ]);
      }
      final pendingToSync = _pendingBills
          .where((pending) => matchingPendingIds.contains(pending.id))
          .toList();
      if (pendingToSync.isNotEmpty &&
          await _supabase.savePendingBillsBulk(pendingToSync)) {
        await _clearDirty(
          _dirtyBillIds,
          _keyDirtyBills,
          pendingToSync.map((pending) => pending.id),
        );
      }
      await _reconcileOutletAdvanceDeductions();
      return SalesCancellationResult.cancelled;
    } finally {
      _cancellingSalesBillIds.remove(salesBillId);
    }
  });

  Future<void> _clearSalesBillTombstones(Iterable<String> ids) async {
    final targetIds = ids.toSet();
    if (targetIds.isEmpty) return;
    final changedLocal = _locallyDeletedSalesBillIds.any(targetIds.contains);
    final changedCloud = _cloudDeletedSalesBillIds.any(targetIds.contains);
    _locallyDeletedSalesBillIds.removeAll(targetIds);
    _cloudDeletedSalesBillIds.removeAll(targetIds);
    _sessionDeletedSalesBillIds.removeAll(targetIds);
    if (changedLocal) {
      await _storage.saveIdSet(
        _keyDeletedSalesBills,
        _locallyDeletedSalesBillIds,
      );
    }
    if (changedCloud) {
      await _storage.saveIdSet(
        _keyCloudDeletedSalesBills,
        _cloudDeletedSalesBillIds,
      );
    }
  }

  /// Permanently deletes a Sales Bill, restores uncancelled billed stock,
  /// deletes linked pending-bill/dispatch/collection rows, reverts any billed
  /// source order back to Booked, and removes it from Supabase so it never
  /// comes back after refresh.
  Future<bool> deleteSalesBill(
    String salesBillId, {
    bool reverseStock = true,
    bool detachSharedReceipts = false,
  }) => _businessWrite(
    () => _deleteSalesBillCore(
      salesBillId,
      reverseStock: reverseStock,
      detachSharedReceipts: detachSharedReceipts,
      cascadePendingBills: true,
      skipAdvanceReconcile: false,
    ),
  );

  Future<bool> _deleteSalesBillCore(
    String salesBillId, {
    required bool reverseStock,
    required bool detachSharedReceipts,
    required bool cascadePendingBills,
    required bool skipAdvanceReconcile,
  }) async {
    _requireInvoiceDeleteAccess();
    if (!_deletingSalesBillIds.add(salesBillId)) return false;
    try {
      final idx = _salesBills.indexWhere((b) => b.id == salesBillId);
      if (idx == -1) return false;
      final sb = _salesBills[idx];
      await _supabase.retainSalesInvoiceNumber(sb.firm, sb.id, sb.billNumber);
      final wasCancelled = sb.status.trim().toLowerCase() == 'cancelled';

      if (cascadePendingBills) {
        final matchingPendingIds = _matchingPendingIdsForSalesBill(sb);
        // Clean receipts & pending bills FIRST so a blocked shared receipt never
        // leaves stock or source orders half-reverted.
        for (final pbId in matchingPendingIds) {
          final hasLocalPending = _pendingBills.any((b) => b.id == pbId);
          if (hasLocalPending) {
            await _deletePendingBillCore(
              pbId,
              detachSharedReceipts: detachSharedReceipts,
              deleteLinkedSalesBill: false,
              skipAdvanceReconcile: true,
            );
          } else {
            if (getDispatchForBill(pbId) != null) {
              await unassignDispatch(pbId, updatePendingStatus: false);
            }
          }
        }
        // Also detach/delete any orphan receipt linked by allocation or billNo
        // even if its PendingBill row was already removed earlier.
        final orphanPlan = _planReceiptChangesForDeletedBill(
          pendingIds: matchingPendingIds,
          shopId: sb.shopId,
          businessName: sb.firm,
          billNumber: sb.billNumber,
          billingType: sb.billingType,
          detachSharedReceipts: detachSharedReceipts,
        );
        if (orphanPlan.collectionsToDelete.isNotEmpty ||
            orphanPlan.collectionsToUpdate.isNotEmpty) {
          await _applyAndSyncReceiptMutations(
            deleteCollIds: orphanPlan.collectionsToDelete.map((c) => c.id),
            updatedColls: orphanPlan.collectionsToUpdate,
            candidateDeletedPhotoUrls: [
              for (final c in orphanPlan.collectionsToDelete)
                ...c.allPhotoSources,
              for (final c in orphanPlan.collectionsToDelete) c.photoUrl,
            ],
          );
        }
      }

      final touchedProductIds = <String>{};
      var touchedLegacyStock = false;
      if (reverseStock && !wasCancelled) {
        for (final it in sb.items) {
          if (it.restoreUnits <= 0) continue;
          final updated = OrderCatalogService.applyStockAndRates(
            productId: it.productId,
            variantLabel: it.variantLabel,
            batchId: it.batchId,
            batchNo: it.batchNo,
            stockDeltaUnits: it.restoreUnits.toDouble(),
          );
          if (updated != null) {
            await _upsertUpdatedProductOverride(updated);
            touchedProductIds.add(updated.id);
          } else if ((it.deductedUnits ?? 0) > 0) {
            OrderCatalogService.applyLegacyOrderStock(
              productId: it.productId,
              variantLabel: it.variantLabel,
              stockDeltaUnits: it.restoreUnits.toDouble(),
            );
            touchedLegacyStock = true;
          }
        }
        if (touchedLegacyStock) {
          await _persistLegacyOrderStockState();
        }
      }

      if (sb.orderId != null && sb.orderId!.trim().isNotEmpty) {
        final orderIdx = _salesOrders.indexWhere((o) => o.id == sb.orderId);
        if (orderIdx != -1 && _salesOrders[orderIdx].status == 'Billed') {
          final revertedOrder = _salesOrders[orderIdx].copyWith(
            status: 'Booked',
            updatedAt: DateTime.now(),
          );
          _salesOrders[orderIdx] = revertedOrder;
          _dirtyOrderIds.add(revertedOrder.id);
          await _storage.saveSalesOrders(_salesOrders);
          await _storage.saveIdSet(_keyDirtyOrders, _dirtyOrderIds);
          if (await _supabase.saveSalesOrder(revertedOrder)) {
            _dirtyOrderIds.remove(revertedOrder.id);
            await _storage.saveIdSet(_keyDirtyOrders, _dirtyOrderIds);
          }
        }
      }

      _salesBills.removeWhere((b) => b.id == salesBillId);
      _dirtySalesBillIds.remove(salesBillId);
      _locallyDeletedSalesBillIds.add(salesBillId);
      _cloudDeletedSalesBillIds.add(salesBillId);
      _sessionDeletedSalesBillIds.add(salesBillId);
      _syncOpenOrderStockReservations();
      _invalidateCaches();
      await _storage.saveSalesBills(_salesBills);
      await _storage.saveIdSet(_keyDirtySalesBills, _dirtySalesBillIds);
      await _storage.saveIdSet(
        _keyDeletedSalesBills,
        _locallyDeletedSalesBillIds,
      );
      await _storage.saveIdSet(
        _keyCloudDeletedSalesBills,
        _cloudDeletedSalesBillIds,
      );
      await _storage.flushDesktopVaultNow();
      notifyListeners();

      await _flushDirtyCustomProducts(touchedProductIds);
      if (touchedLegacyStock) {
        await _flushLegacyOrderStockToCloud();
      }
      if (await _supabase.deleteSalesBillsBulk([salesBillId])) {
        _locallyDeletedSalesBillIds.remove(salesBillId);
        await _storage.saveIdSet(
          _keyDeletedSalesBills,
          _locallyDeletedSalesBillIds,
        );
        await _supabase.saveDeletedSalesBillTombstones(
          _cloudDeletedSalesBillIds.toList(),
        );
      }
      if (!skipAdvanceReconcile) {
        await _reconcileOutletAdvanceDeductions();
      }
      return true;
    } finally {
      _deletingSalesBillIds.remove(salesBillId);
    }
  }

  Future<int> deleteSalesBillsBulk(
    List<String> salesBillIds, {
    bool reverseStock = true,
    bool detachSharedReceipts = false,
  }) async {
    var deleted = 0;
    for (final id in salesBillIds.toList()) {
      if (await deleteSalesBill(
        id,
        reverseStock: reverseStock,
        detachSharedReceipts: detachSharedReceipts,
      )) {
        deleted++;
      }
    }
    return deleted;
  }

  /// Updates an existing Sales Bill with net-delta inventory adjustment, updates
  /// its linked PendingBill & DeliveryDispatch metadata, and syncs to cloud.
  Future<SalesBillModel> updateSalesBill({
    required SalesBillModel existingBill,
    required SalesBillModel updatedDraft,
    Set<String> saleRateUpdateItemKeys = const {},
  }) => _businessWrite(() async {
    _checkDeliveryLock(existingBill.pendingBillId);
    if (existingBill.billingType != updatedDraft.billingType &&
        (_collectedAmountForSalesBill(existingBill) > 0.001 ||
         _collections.any((c) => !c.isBounced && c.billEntries.any((e) =>
           e.shopId == existingBill.shopId && e.businessName == existingBill.firm && e.billNumber == existingBill.billNumber)))) {
      throw StateError('Resolve linked payments before changing this bill’s billing type.');
    }
    if (existingBill.billNumber != updatedDraft.billNumber ||
        existingBill.firm != updatedDraft.firm) {
      throw StateError(
        'The invoice number and firm cannot be changed after saving.',
      );
    }
    if (existingBill.status == 'Cancelled')
      throw StateError('A cancelled invoice cannot be changed.');
    final savedBill = updatedDraft.copyWith(
      status: existingBill.status == 'Reserved'
          ? 'Billed'
          : updatedDraft.status,
      buyerGstin: updatedDraft.billingType == BillingType.withoutGst
          ? ''
          : updatedDraft.buyerGstin,
      id: existingBill.id,
      orderId: existingBill.orderId,
      orderNumber: existingBill.orderNumber,
      pendingBillId: existingBill.pendingBillId.isNotEmpty
          ? existingBill.pendingBillId
          : 'pb_sb_${_uuid.v4()}',
      createdAt: existingBill.createdAt,
    );

    // Net unit deltas: restore old billed qty and deduct new billed qty
    final Map<
      String,
      ({
        String productId,
        String? variantLabel,
        String? batchId,
        String? batchNo,
        double deltaUnits,
      })
    >
    deltas = {};
    for (final oldIt in existingBill.items) {
      if (oldIt.restoreUnits <= 0) continue;
      final key = oldIt.itemKey;
      deltas[key] = (
        productId: oldIt.productId,
        variantLabel: oldIt.variantLabel,
        batchId: oldIt.batchId,
        batchNo: oldIt.batchNo,
        deltaUnits:
            (deltas[key]?.deltaUnits ?? 0.0) + oldIt.restoreUnits.toDouble(),
      );
    }
    for (final newIt in savedBill.items) {
      if (newIt.totalUnits <= 0) continue;
      final key = newIt.itemKey;
      final prev = deltas[key];
      deltas[key] = (
        productId: newIt.productId,
        variantLabel: newIt.variantLabel,
        batchId: newIt.batchId ?? prev?.batchId,
        batchNo: newIt.batchNo ?? prev?.batchNo,
        deltaUnits: (prev?.deltaUnits ?? 0.0) - newIt.totalUnits.toDouble(),
      );
    }

    final touchedProductIds = <String>{};
    var touchedLegacyStock = false;
    final heldByKey = <String, int>{};
    for (final entry in deltas.entries) {
      final d = entry.value;
      final restored = existingBill.items
          .where((it) => it.itemKey == entry.key)
          .fold<int>(0, (sum, it) => sum + it.restoreUnits);
      var held = restored;
      if (d.deltaUnits.abs() > 0.0001) {
        final before = OrderCatalogService.getBaseStock(
          d.productId,
          variantLabel: d.variantLabel,
          batchId: d.batchId,
          batchNo: d.batchNo,
        );
        final updated = OrderCatalogService.applyStockAndRates(
          productId: d.productId,
          variantLabel: d.variantLabel,
          batchId: d.batchId,
          batchNo: d.batchNo,
          stockDeltaUnits: d.deltaUnits,
        );
        if (updated != null) {
          final after = OrderCatalogService.getBaseStock(
            d.productId,
            variantLabel: d.variantLabel,
            batchId: d.batchId,
            batchNo: d.batchNo,
          );
          // Stock went up by this much, so the bill now holds that much less.
          held = (restored - (after - before)).round();
          await _upsertUpdatedProductOverride(updated);
          touchedProductIds.add(updated.id);
        } else {
          final existingHadLegacyDeducted = existingBill.items
              .where((it) => it.itemKey == entry.key)
              .any((it) => (it.deductedUnits ?? 0) > 0);
          if (before > 0.0001 || existingHadLegacyDeducted) {
            final after = OrderCatalogService.applyLegacyOrderStock(
              productId: d.productId,
              variantLabel: d.variantLabel,
              stockDeltaUnits: d.deltaUnits,
            );
            held = (restored - (after - before)).round();
            touchedLegacyStock = true;
          }
        }
      }
      heldByKey[entry.key] = held < 0 ? 0 : held;
    }
    if (touchedLegacyStock) {
      await _persistLegacyOrderStockState();
    }

    final remainingByKey = Map<String, int>.from(heldByKey);
    final itemsWithHeld = <ErpBillLineItem>[];
    for (final it in savedBill.items) {
      final remaining = remainingByKey[it.itemKey] ?? it.totalUnits;
      final give = remaining <= 0
          ? 0
          : (remaining > it.totalUnits ? it.totalUnits : remaining);
      remainingByKey[it.itemKey] = remaining - give;
      itemsWithHeld.add(it.copyWith(deductedUnits: give));
    }
    final finalSaved = savedBill.copyWith(items: itemsWithHeld);

    if (existingBill.status == 'Reserved' && getPendingBillById(finalSaved.pendingBillId) == null) {
      await addPendingBill(PendingBillModel(
        id: finalSaved.pendingBillId, businessName: finalSaved.firm,
        shopId: finalSaved.shopId, shopName: finalSaved.shopName,
        routeId: finalSaved.routeId, routeName: finalSaved.routeName,
        invoiceDate: finalSaved.billDate, deliveryDate: finalSaved.billDate,
        billNumber: finalSaved.billNumber, totalAmount: finalSaved.grandTotal,
        billingType: finalSaved.billingType, status: 'awaiting_delivery',
      ));
    }
    await _syncLinkedRecordsForUpdatedSalesBill(finalSaved);
    await _reconcileOutletAdvanceDeductions();
    _syncOpenOrderStockReservations();
    notifyListeners();
    await _flushDirtyCustomProducts(touchedProductIds);
    if (touchedLegacyStock) {
      await _flushLegacyOrderStockToCloud();
    }
    if (await _supabase.saveSalesBillsBulk([finalSaved])) {
      await _clearDirty(_dirtySalesBillIds, _keyDirtySalesBills, [
        finalSaved.id,
      ]);
    }
    return finalSaved;
  });

  Future<void> _syncLinkedRecordsForUpdatedSalesBill(
    SalesBillModel savedBill,
  ) async {
    final idx = _salesBills.indexWhere((b) => b.id == savedBill.id);
    if (idx != -1) {
      _salesBills[idx] = savedBill;
    } else {
      _salesBills.insert(0, savedBill);
    }
    _salesBills.sort(SalesBillModel.compareBySerialDesc);
    _dirtySalesBillIds.add(savedBill.id);
    await _storage.saveSalesBills(_salesBills);
    await _storage.saveIdSet(_keyDirtySalesBills, _dirtySalesBillIds);
    await _storage.flushDesktopVaultNow();

    final existingPending = getPendingBillById(savedBill.pendingBillId);
    if (existingPending != null) {
      final collected = existingPending.collectedAmount;
      final settled =
          collected +
          existingPending.creditAdjustment +
          existingPending.advanceAdjustment +
          existingPending.discountAdjustment;
      final isWaiting =
          existingPending.isAwaitingDelivery && settled <= 0.001;
      final nextStatus = isWaiting
          ? 'awaiting_delivery'
          : ((savedBill.grandTotal > 0 &&
                    settled >= savedBill.grandTotal - 0.50)
                ? 'paid'
                : (collected > 0.001 ? 'partial' : 'pending'));
      await updatePendingBill(
        existingPending.copyWith(
          billingType: savedBill.billingType,
          businessName: savedBill.firm,
          routeId: savedBill.routeId,
          routeName: savedBill.routeName,
          shopId: savedBill.shopId,
          shopName: savedBill.shopName,
          invoiceDate: savedBill.billDate,
          deliveryDate: savedBill.billDate,
          billNumber: savedBill.billNumber,
          totalAmount: savedBill.grandTotal,
          status: nextStatus,
          clearPhoto: nextStatus == 'paid',
        ),
      );
    }

    final dispIdx = _deliveryDispatches.indexWhere(
      (d) => d.pendingBillId == savedBill.pendingBillId,
    );
    if (dispIdx != -1) {
      final prev = _deliveryDispatches[dispIdx];
      final updatedDisp = prev.copyWith(
        salesBillId: savedBill.id,
        billNumber: savedBill.billNumber,
        businessName: savedBill.firm,
        shopId: savedBill.shopId,
        shopName: savedBill.shopName,
        routeId: savedBill.routeId,
        routeName: savedBill.routeName,
        billDate: savedBill.billDate,
      );
      _deliveryDispatches[dispIdx] = updatedDisp;
      _dirtyDispatchIds.add(updatedDisp.pendingBillId);
      await _storage.saveDeliveryDispatches(_deliveryDispatches);
      await _storage.saveIdSet(_keyDirtyDispatches, _dirtyDispatchIds);
      if (await _supabase.saveDeliveryDispatchesBulk([updatedDisp])) {
        await _clearDirty(_dirtyDispatchIds, _keyDirtyDispatches, [
          updatedDisp.pendingBillId,
        ]);
      }
    }
  }

  /// Moves line items belonging to [companiesToSplit] out of [originalBill] into a
  /// brand-new Sales Bill + linked Pending Bill, updating [originalBill] in place
  /// without re-deducting or duplicating stock.
  Future<({SalesBillModel updatedOriginal, SalesBillModel createdNew})>
  divideSalesBillByCompany({
    required SalesBillModel originalBill,
    required Set<String> companiesToSplit,
    String? newInvoiceNumber,
  }) async {
    _checkDeliveryLock(originalBill.pendingBillId);
    final normTargets = companiesToSplit
        .map((c) => c.trim().toLowerCase())
        .toSet();
    return divideSalesBillByItems(
      originalBill: originalBill,
      lineIndicesToSplit: {
        for (var i = 0; i < originalBill.items.length; i++)
          if (normTargets.contains(
            originalBill.items[i].company.trim().isEmpty
                ? 'other'
                : originalBill.items[i].company.trim().toLowerCase(),
          ))
            i,
      },
      newInvoiceNumber: newInvoiceNumber,
    );
  }

  /// Indices distinguish repeated products/batches and free scheme lines. Both
  /// invoices and their pending balances are committed in one local transaction.
  Future<({SalesBillModel updatedOriginal, SalesBillModel createdNew})>
  divideSalesBillByItems({
    required SalesBillModel originalBill,
    required Set<int> lineIndicesToSplit,
    String? newInvoiceNumber,
    BillingType? newBillingType,
  }) => _businessWrite(() async {
    _checkDeliveryLock(originalBill.pendingBillId);
    final current = _salesBills
        .where((b) => b.id == originalBill.id)
        .firstOrNull;
    if (current == null || current.status.toLowerCase() == 'cancelled') {
      throw StateError('This bill is no longer available to divide.');
    }
    if (jsonEncode(current.toJson()) != jsonEncode(originalBill.toJson())) {
      throw StateError(
        'This bill has changed. Reopen Divide Bill and try again.',
      );
    }
    if (_collectedAmountForSalesBill(current) > 0.001 ||
        _collections.any(
          (receipt) =>
              !receipt.isBounced &&
              receipt.billEntries.any(
                (entry) =>
                    entry.businessName == current.firm &&
                    entry.shopId == current.shopId &&
                    entry.billNumber == current.billNumber,
              ),
        )) {
      throw StateError(
        'A payment is linked to this bill. Resolve that payment before dividing it.',
      );
    }
    if (lineIndicesToSplit.any((i) => i < 0 || i >= current.items.length)) {
      throw ArgumentError('The selected product lines are no longer valid.');
    }
    final movingItems = <ErpBillLineItem>[];
    final stayingItems = <ErpBillLineItem>[];
    for (var i = 0; i < current.items.length; i++) {
      (lineIndicesToSplit.contains(i) ? movingItems : stayingItems).add(
        current.items[i],
      );
    }
    if (movingItems.isEmpty || stayingItems.isEmpty) {
      throw ArgumentError(
        'Select at least one product and leave at least one product on the original bill.',
      );
    }
    final nextNo = newInvoiceNumber?.trim().isNotEmpty == true
        ? newInvoiceNumber!.trim()
        : generateNextSalesInvoiceNumber(current.firm);
    if (_salesBills.any(
      (bill) =>
          bill.firm == current.firm &&
          bill.billNumber.trim().toLowerCase() == nextNo.toLowerCase(),
    )) {
      throw ArgumentError(
        'Invoice number $nextNo already exists for ${current.firm}.',
      );
    }

    ({double sub, double gst, double exact}) rawTotalsFor(
      List<ErpBillLineItem> list,
    ) {
      final sub = list.fold<double>(0.0, (s, i) => s + i.taxableAmount);
      final gst = list.fold<double>(0.0, (s, i) => s + i.gstAmount);
      return (sub: sub, gst: gst, exact: sub + gst);
    }

    final origRaw = rawTotalsFor(stayingItems);
    final moveRaw = rawTotalsFor(movingItems);

    // Round each half to the rupee, then push the whole-rupee drift onto the
    // larger half, so splitting a bill never changes the money owed by a paisa.
    var origGrand = origRaw.exact.roundToDouble();
    var moveGrand = moveRaw.exact.roundToDouble();
    final drift = originalBill.grandTotal - (origGrand + moveGrand);
    if (drift.abs() > 0.0001) {
      if (origRaw.exact >= moveRaw.exact) {
        origGrand += drift;
      } else {
        moveGrand += drift;
      }
    }
    final origT = (
      sub: origRaw.sub,
      gst: origRaw.gst,
      roundOff: origGrand - origRaw.exact,
      grand: origGrand,
    );
    final moveT = (
      sub: moveRaw.sub,
      gst: moveRaw.gst,
      roundOff: moveGrand - moveRaw.exact,
      grand: moveGrand,
    );

    final updatedOriginal = originalBill.copyWith(
      items: stayingItems,
      subtotal: origT.sub,
      totalGst: origT.gst,
      roundOff: origT.roundOff,
      grandTotal: origT.grand,
    );

    final createdNewDraft = SalesBillModel(
      billingType: newBillingType ?? originalBill.billingType,
      buyerGstin: (newBillingType ?? originalBill.billingType) == BillingType.withGst ? originalBill.buyerGstin : '',
      id: 'sb_${_uuid.v4()}',
      billNumber: nextNo,
      firm: originalBill.firm,
      routeId: originalBill.routeId,
      routeName: originalBill.routeName,
      shopId: originalBill.shopId,
      shopName: originalBill.shopName,
      shopMobile: originalBill.shopMobile,
      shopAddress: originalBill.shopAddress,
      salesmanName: originalBill.salesmanName,
      salesmanPhone: originalBill.salesmanPhone,
      billDate: originalBill.billDate,
      items: movingItems,
      subtotal: moveT.sub,
      totalGst: moveT.gst,
      roundOff: moveT.roundOff,
      grandTotal: moveT.grand,
      pendingBillId: 'pb_sb_${_uuid.v4()}',
      status: originalBill.status,
      notes:
          'Divided from #${originalBill.billNumber} (${movingItems.length} product lines)',
      createdBy: originalBill.createdBy,
      createdAt: DateTime.now(),
    );

    await _syncLinkedRecordsForUpdatedSalesBill(updatedOriginal);
    final createdNew = await createSalesBill(
      createdNewDraft,
      deductStock: false,
    );

    if (await _supabase.saveSalesBillsBulk([updatedOriginal])) {
      await _clearDirty(_dirtySalesBillIds, _keyDirtySalesBills, [
        updatedOriginal.id,
      ]);
    }
    return (updatedOriginal: updatedOriginal, createdNew: createdNew);
  });

  /// Builds default priced ErpBillLineItems from an order using live catalog Sale Rates & GST%.
  List<ErpBillLineItem> buildBillItemsFromOrder(
    SalesOrderModel order, {
    Map<String, int>? allocatedUnitsByItemKey,
    bool removeZeros = false,
  }) {
    final list = <ErpBillLineItem>[];
    final missingCombos =
        OrderCatalogService.expandMissingComboChildrenForOrder(order);
    final effectiveItems = missingCombos.isEmpty
        ? order.items
        : <OrderItem>[...order.items, ...missingCombos];
    for (final it in effectiveItems) {
      final resolvedTarget = OrderCatalogService.resolveOrderItemTarget(
        it,
        firm: order.firm,
      );
      final effProductId =
          resolvedTarget.hasCatalogTarget && resolvedTarget.product != null
          ? resolvedTarget.product!.id
          : it.productId;
      final effVariantLabel =
          resolvedTarget.hasCatalogTarget && resolvedTarget.product != null
          ? (resolvedTarget.variant?.label ?? it.variantLabel)
          : it.variantLabel;
      final liveStock = resolvedTarget.hasCatalogTarget
          ? OrderCatalogService.getLiveStock(
              effProductId,
              variantLabel: effVariantLabel,
              includeOrderReservations: false,
            )
          : OrderCatalogService.getLegacyOrderStock(
              it.productId,
              variantLabel: it.variantLabel,
            );
      if (removeZeros &&
          liveStock <= 0.0001 &&
          !(allocatedUnitsByItemKey != null &&
              (allocatedUnitsByItemKey[it.cartKey] ?? 0) > 0)) {
        continue;
      }

      final targetTotalUnits =
          allocatedUnitsByItemKey != null &&
              allocatedUnitsByItemKey.containsKey(it.cartKey)
          ? allocatedUnitsByItemKey[it.cartKey]!
          : it.totalUnits;
      if (targetTotalUnits <= 0) continue;

      final pricing = resolvedTarget.hasCatalogTarget
          ? OrderCatalogService.getLivePricing(
              effProductId,
              variantLabel: effVariantLabel,
            )
          : (
              rate: 0.0,
              purchaseRate: 0.0,
              mrp: 0.0,
              gstPercent: it.gstPercent,
              hsnCode: '',
              unitsPerCase: it.unitsPerCase > 0 ? it.unitsPerCase : 24,
              unit: it.unit,
            );
      final prod = resolvedTarget.product;
      final activeBatch = resolvedTarget.hasCatalogTarget
          ? prod?.activeBatchForSale(variantLabel: effVariantLabel)
          : null;
      final upc = it.unitsPerCase > 0 ? it.unitsPerCase : pricing.unitsPerCase;
      final norm = OrderCatalogService.comboQuantityForOrderItem(
        order, it, targetTotalUnits,
      );
      final isFreeCombo = it.isFreeGift;
      final effectiveRate = isFreeCombo
          ? 0.0
          : (it.rate > 0
                ? it.rate
                : (pricing.rate > 0 ? pricing.rate : pricing.purchaseRate));
      final resolvedGst = isFreeCombo
          ? 0.0
          : (pricing.gstPercent > 0 ? pricing.gstPercent : it.gstPercent);
      final resolvedHsn = pricing.hsnCode.isNotEmpty
          ? pricing.hsnCode
          : (prod == null
                ? ''
                : (prod.hsnCode.isNotEmpty ? prod.hsnCode : (prod.code ?? '')));
      final resolvedProd = resolvedTarget.hasCatalogTarget && prod != null
          ? (prod.hasVariants
                ? prod.resolveVariant(resolvedTarget.variant)
                : prod)
          : null;
      final double resolvedDisc;
      if (isFreeCombo) {
        resolvedDisc = 0.0;
      } else {
        final effectiveFirm = resolvedProd?.firm ?? order.firm;
        final effectiveCompany = resolvedProd?.company ?? it.company;
        final rule = OrderCatalogService.getProductSchemeRule(
          firm: effectiveFirm,
          productId: effProductId,
          variantLabel: effVariantLabel,
        );
        if (it.discountPercent > 0.0001) {
          if (allocatedUnitsByItemKey != null &&
              allocatedUnitsByItemKey.containsKey(it.cartKey) &&
              rule != null &&
              rule.percent > 0 &&
              rule.isCaseOnly) {
            resolvedDisc = rule.effectivePercentFor(
              cases: norm.cases,
              units: norm.units,
              unitsPerCase: upc,
            );
          } else {
            resolvedDisc = it.discountPercent.clamp(0.0, 100.0).toDouble();
          }
        } else {
          // Company & Design Schemes are hidden on Salesman login and applied
          // automatically in the backend during billing.
          resolvedDisc = OrderCatalogService.resolveEffectiveSchemePercent(
            firm: effectiveFirm,
            company: effectiveCompany,
            productId: effProductId,
            variantLabel: effVariantLabel,
            cases: norm.cases,
            units: norm.units,
            unitsPerCase: upc,
          ).clamp(0.0, 100.0).toDouble();
        }
      }
      list.add(
        ErpBillLineItem(
          productId: effProductId,
          productName: it.productName,
          variantLabel: effVariantLabel,
          company: it.company,
          category: it.category,
          subcategory: it.subcategory,
          packing: it.packing,
          unit: it.unit,
          unitsPerCase: upc,
          cases: norm.cases,
          units: norm.units,
          mrp: pricing.mrp,
          rate: effectiveRate,
          discountPercent: resolvedDisc,
          gstPercent: resolvedGst,
          hsnCode: resolvedHsn,
          batchId: activeBatch?.id,
          batchNo: activeBatch?.batchNo,
          schemeOffer: isFreeCombo
              ? 'COMBO FREE'
              : (resolvedProd?.scheme ?? ''),
          freeProductId: isFreeCombo ? null : resolvedProd?.freeProductId,
          freeVariantLabel: isFreeCombo ? null : resolvedProd?.freeVariantLabel,
          freeProductName: isFreeCombo ? null : resolvedProd?.freeProductName,
          isSchemeFree: isFreeCombo,
        ),
      );
    }
    return list;
  }

  /// Converts a single booked Sales Order into a GST Sales Bill, deducts stock,
  /// creates the linked Pending Bill, and marks the source Order as 'Billed'.
  /// Round-off that takes an exact amount to the nearest rupee.
  static double _roundOffToRupee(double exact) => exact.roundToDouble() - exact;

  Future<SalesBillModel> convertOrderToBill({
    BillingType billingType = BillingType.withGst,
    required SalesOrderModel order,
    required List<ErpBillLineItem> items,
    String? invoiceNumber,
    String? salesmanName,
    String? salesmanPhone,
    DateTime? billDate,
    double? roundOff,
    String? notes,
    String createdBy = 'Office Staff',
    Set<String> saleRateUpdateItemKeys = const {},
  }) => _businessWrite(() async {
    final existingInvoice = _salesBills
        .where(
          (b) => b.orderId == order.id && b.status.toLowerCase() != 'cancelled',
        )
        .firstOrNull;
    if (existingInvoice != null) return existingInvoice;
    final now = DateTime.now();
    final bDate = billDate ?? effectiveVoucherDateForFirm(order.firm, now: now);
    final cleanItems = items.where((i) => i.totalUnits > 0).toList();
    final subtotal = cleanItems.fold<double>(
      0.0,
      (s, i) => s + i.taxableAmount,
    );
    final totalGst = cleanItems.fold<double>(0.0, (s, i) => s + i.gstAmount);
    // Manual bills round to the rupee; an order-converted invoice must do the
    // same or the ledger and Tally disagree by paise.
    final resolvedRoundOff = roundOff ?? _roundOffToRupee(subtotal + totalGst);
    final grandTotal = subtotal + totalGst + resolvedRoundOff;
    final shop = getShopById(order.shopId);

    final draft = SalesBillModel(
      billingType: billingType,
      id: 'sb_${_uuid.v4()}',
      billNumber: (invoiceNumber != null && invoiceNumber.trim().isNotEmpty)
          ? invoiceNumber.trim()
          : generateNextSalesInvoiceNumber(order.firm),
      firm: order.firm,
      orderId: order.id,
      orderNumber: order.orderNumber,
      routeId: order.routeId,
      routeName: order.routeName,
      shopId: order.shopId,
      shopName: order.shopName,
      shopMobile: order.shopMobile.isNotEmpty
          ? order.shopMobile
          : (shop?.mobileNumber ?? ''),
      shopAddress: shop?.address ?? '',
      salesmanName: salesmanName ?? order.salesmanName,
      salesmanPhone: salesmanPhone ?? order.salesmanPhone,
      billDate: bDate,
      items: cleanItems,
      subtotal: subtotal,
      totalGst: totalGst,
      roundOff: resolvedRoundOff,
      grandTotal: grandTotal,
      pendingBillId: 'pb_sb_${_uuid.v4()}',
      status: 'Billed',
      notes: notes ?? order.notes,
      createdBy: createdBy,
      createdAt: now,
    );

    // Mark order 'Billed' & release reservation BEFORE createSalesBill notifies/pushes
    // so UI and Order Login never observe a double deduction.
    final billedOrder = order.copyWith(status: 'Billed', updatedAt: now);
    final ordIdx = _salesOrders.indexWhere((o) => o.id == billedOrder.id);
    if (ordIdx != -1) {
      _salesOrders[ordIdx] = billedOrder;
    } else {
      _salesOrders.insert(0, billedOrder);
    }
    _syncOpenOrderStockReservations();
    _dirtyOrderIds.add(billedOrder.id);
    await _storage.saveSalesOrders(_salesOrders);
    await _storage.saveIdSet(_keyDirtyOrders, _dirtyOrderIds);

    final savedBill = await createSalesBill(
      draft,
      deductStock: true,
      saleRateUpdateItemKeys: saleRateUpdateItemKeys,
    );
    if (await _supabase.saveSalesOrder(billedOrder)) {
      _dirtyOrderIds.remove(billedOrder.id);
      await _storage.saveIdSet(_keyDirtyOrders, _dirtyOrderIds);
    }
    return savedBill;
  });

  /// Batch converts multiple booked orders into GST Sales Bills using optional
  /// per-order/per-item stock allocation overrides.
  Future<List<SalesBillModel>> convertOrdersBatchToBills({
    required List<SalesOrderModel> orders,
    Map<String, Map<String, int>> allocatedUnitsByOrderAndItemKey = const {},
    Map<String, Set<String>> saleRateUpdateItemKeysByOrder = const {},
    bool removeZeros = true,
    DateTime? billDate,
    String createdBy = 'Office Staff',
  }) async {
    final created = <SalesBillModel>[];
    for (int i = 0; i < orders.length; i++) {
      final order = orders[i];
      if (order.status == 'Billed' || order.status == 'Cancelled') continue;
      final itemAlloc = allocatedUnitsByOrderAndItemKey[order.id];
      final billItems = buildBillItemsFromOrder(
        order,
        allocatedUnitsByItemKey: itemAlloc,
        removeZeros: removeZeros,
      );
      if (billItems.isEmpty) continue;
      final expandedItems = billItems
          .expand(FreeQuantityScheme.expandLineItem)
          .toList();
      final billNo = generateNextSalesInvoiceNumber(order.firm);
      final sb = await convertOrderToBill(
        order: order,
        items: expandedItems,
        invoiceNumber: billNo,
        billDate: billDate,
        createdBy: createdBy,
        saleRateUpdateItemKeys:
            saleRateUpdateItemKeysByOrder[order.id] ?? const {},
      );
      created.add(sb);
    }
    return created;
  }

  /// Assigns ONLY ticked/selected bills to a Delivery Driver.
  Future<void> dispatchBillsToDriver({
    required List<PendingBillModel> bills,
    required UserModel driver,
    DateTime? dispatchDate,
    String vehicleNo = '',
    UserModel? secondDriver,
    String assignedBy = 'Office Staff',
    String? note,
  }) async {
    if (bills.isEmpty) return;
    if (_currentUser?.isDriver == true) throw StateError('Only office can assign delivery bills.');
    if (bills.any((b) => getDispatchForBill(b.id)?.isDelivered == true || b.status.toLowerCase() == 'cancelled')) {
      throw StateError('Delivered or cancelled bills cannot be assigned again.');
    }
    if (!driver.isDriver || !driver.isActive || (secondDriver != null && (!secondDriver.isDriver || !secondDriver.isActive || secondDriver.id == driver.id))) {
      throw StateError('Choose two different active driver logins.');
    }
    if (secondDriver != null && vehicleNo.trim().isEmpty) throw StateError('Select a vehicle for this two-person team.');
    final now = DateTime.now();
    final dDate = dispatchDate ?? now;
    // Windows can return the same clock tick for a report and reassignment.
    // Keep the new run newer than reports already known for these drivers,
    // so a previous report cannot immediately hide the new assignment.
    var assignedAt = now;
    for (final report in _cashHandovers) {
      if (!VehicleTeamReportService.sameDay(report.date, dDate)) continue;
      final matchesDriver = report.collectorId.isNotEmpty
          ? report.collectorId == driver.id || report.collectorId == secondDriver?.id
          : _matchesStaff(report.salesmanName, driver.plainName) ||
              (secondDriver != null && _matchesStaff(report.salesmanName, secondDriver.plainName));
      if (matchesDriver && !report.createdAt.isBefore(assignedAt)) {
        assignedAt = report.createdAt.add(const Duration(milliseconds: 1));
      }
    }
    final salesBillByPendingId = {
      for (final sb in _salesBills) sb.pendingBillId: sb.id,
    };

    final dispatchExpiresAt = DeliveryDispatchModel.computeEffective9PmExpiry(
      assignedAt: assignedAt,
      dispatchDate: dDate,
    );
    final batch = <DeliveryDispatchModel>[];
    for (final bill in bills) {
      final dispatch = DeliveryDispatchModel(
        pendingBillId: bill.id,
        salesBillId: salesBillByPendingId[bill.id],
        billNumber: bill.billNumber,
        businessName: bill.businessName,
        shopId: bill.shopId,
        shopName: bill.shopName,
        routeId: bill.routeId,
        routeName: bill.routeName,
        billDate: bill.invoiceDate,
        dispatchDate: dDate,
        driverId: driver.id,
        driverName: driver.plainName,
        secondDriverId: secondDriver?.id ?? '',
        secondDriverName: secondDriver?.plainName ?? '',
        vehicleNo: vehicleNo.trim(),
        status: 'assigned',
        assignedBy: assignedBy,
        assignedAt: assignedAt,
        expiresAt: dispatchExpiresAt,
        note: note?.trim(),
      );
      _locallyDeletedDispatchIds.remove(dispatch.pendingBillId);
      _deliveryDispatches.removeWhere(
        (d) => d.pendingBillId == dispatch.pendingBillId,
      );
      _deliveryDispatches.insert(0, dispatch);
      _dirtyDispatchIds.add(dispatch.pendingBillId);
      batch.add(dispatch);
    }

    await _storage.saveDeliveryDispatches(_deliveryDispatches);
    await _storage.saveIdSet(_keyDeletedDispatches, _locallyDeletedDispatchIds);
    await _storage.saveIdSet(_keyDirtyDispatches, _dirtyDispatchIds);
    notifyListeners();

    if (await _supabase.saveDeliveryDispatchesBulk(batch)) {
      await _clearDirty(
        _dirtyDispatchIds,
        _keyDirtyDispatches,
        batch.map((d) => d.pendingBillId),
      );
    }
  }

  Future<void> unassignDispatch(
    String pendingBillId, {
    bool updatePendingStatus = true,
  }) async {
    _checkDeliveryLock(pendingBillId);
    _deliveryDispatches.removeWhere((d) => d.pendingBillId == pendingBillId);
    _dirtyDispatchIds.remove(pendingBillId);
    _locallyDeletedDispatchIds.add(pendingBillId);
    await _storage.saveDeliveryDispatches(_deliveryDispatches);
    await _storage.saveIdSet(_keyDirtyDispatches, _dirtyDispatchIds);
    await _storage.saveIdSet(_keyDeletedDispatches, _locallyDeletedDispatchIds);

    final isErpSalesBill =
        pendingBillId.startsWith('pb_sb_') ||
        _salesBills.any((sb) => sb.pendingBillId == pendingBillId);
    final pb = getPendingBillById(pendingBillId);
    if (updatePendingStatus &&
        isErpSalesBill &&
        pb != null &&
        !pb.isAwaitingDelivery &&
        !pb.isPaid &&
        pb.collectedAmount <= 0.001) {
      await updatePendingBill(pb.copyWith(status: 'awaiting_delivery'));
    }

    notifyListeners();

    if (await _supabase.deleteDeliveryDispatchesBulk([pendingBillId])) {
      _locallyDeletedDispatchIds.remove(pendingBillId);
      await _storage.saveIdSet(
        _keyDeletedDispatches,
        _locallyDeletedDispatchIds,
      );
    }
  }

  bool isDispatchReported(DeliveryDispatchModel d) {
    if (d.reportSubmittedAt != null) return true;
    return _cashHandovers.any((h) =>
      !h.createdAt.isBefore(d.assignedAt) &&
      VehicleTeamReportService.sameDay(h.date, d.dispatchDate) &&
      (h.businessName == 'All' || h.businessName == d.businessName) &&
      (h.vehicleNo.isEmpty || VehicleTeamReportService.vehicleKey(h.vehicleNo) == VehicleTeamReportService.vehicleKey(d.vehicleNo)) &&
      (h.collectorId.isNotEmpty ? d.includesDriver(h.collectorId) :
        (_matchesStaff(h.salesmanName, d.driverName) ||
         (d.secondDriverName.isNotEmpty && _matchesStaff(h.salesmanName, d.secondDriverName)))));
  }

  bool isDispatchPendingReassignment(DeliveryDispatchModel d) =>
      d.isPendingReassign || (!d.isDelivered && !d.isCancelled && isDispatchReported(d));

  bool get canDeleteInvoices => _currentUser?.isSuperAdmin == true;

  bool isSalesBillDelivered(SalesBillModel bill) =>
      getDispatchForBill(bill.pendingBillId)?.isDelivered == true;

  bool canChangeSalesBill(SalesBillModel bill) =>
      _currentUser?.isSuperAdmin == true ||
      getDispatchForBill(bill.pendingBillId)?.isOfficeConfirmed != true;

  void _requireInvoiceDeleteAccess() {
    if (!canDeleteInvoices) {
      throw StateError('Only Super Admin can delete an invoice.');
    }
  }

  void _checkDeliveryLock(String pendingBillId) {
    if (getDispatchForBill(pendingBillId)?.isOfficeConfirmed == true &&
        _currentUser?.isSuperAdmin != true) {
      throw StateError('Office has confirmed this delivery. Only Super Admin can edit or cancel this bill.');
    }
  }

  void _checkDriverDeliveryAccess(String pendingBillId) {
    _checkDeliveryLock(pendingBillId);
    final user = _currentUser;
    final dispatch = getDispatchForBill(pendingBillId);
    if (user?.isDriver == true && (dispatch == null ||
        !dispatch.includesDriver(user!.id) || isDispatchReported(dispatch))) {
      throw StateError('This delivery is no longer active for you. Ask office to assign it again.');
    }
  }

  Future<void> confirmDeliveredBills(Set<String> pendingBillIds) => _businessWrite(() async {
    final user = _currentUser;
    if (user == null || !(user.isOffice || user.isSuperAdmin)) {
      throw StateError('Office or Super Admin login is required to confirm deliveries.');
    }
    final selected = pendingBillIds.map(getDispatchForBill).toList();
    if (selected.any((d) => d == null || !d.isDelivered || d.hasPendingIssue)) {
      throw StateError('Select driver-reported delivered bills and resolve their return issues first.');
    }
    for (final d in selected.cast<DeliveryDispatchModel>()) {
      if (d.isOfficeConfirmed) continue;
      await _persistAndSyncDispatch(d.copyWith(
        officeConfirmedAt: DateTime.now(), officeConfirmedBy: user.plainName,
      ));
    }
  });

  DeliveryDispatchModel? getDispatchForBill(String pendingBillId) {
    for (final d in _deliveryDispatches) {
      if (d.pendingBillId == pendingBillId) return d;
    }
    return null;
  }

  /// Resolves the itemized ERP [SalesBillModel] backing [bill], if any.
  SalesBillModel? getSalesBillForPendingBill(PendingBillModel bill) {
    for (final sb in _salesBills) {
      if (sb.pendingBillId == bill.id) return sb;
    }
    final numNorm = bill.billNumber.trim().toLowerCase();
    for (final sb in _salesBills) {
      if (sb.billNumber.trim().toLowerCase() == numNorm &&
          sb.firm == bill.businessName) {
        return sb;
      }
    }
    return null;
  }

  void _scheduleNext9PmDispatchExpiry() {
    _dispatchExpiryTimer?.cancel();
    if (_supabase.isTestMode || _disposed) return;
    final now = DateTime.now();
    final next9Pm = DeliveryDispatchModel.computeNext9PmExpiry(
      now,
    ).add(const Duration(seconds: 2));
    _dispatchExpiryTimer = Timer(next9Pm.difference(now), () async {
      await expireDueDispatchesIfNeeded();
      _scheduleNext9PmDispatchExpiry();
    });
  }

  /// Automatically clears un-acted driver dispatches (`status == 'assigned'`)
  /// past 9:00 PM (`21:00`) by moving them to `pending_redelivery` so they
  /// leave Driver Login at night and return cleanly to ERP Dispatch.
  Future<int> expireDueDispatchesIfNeeded({
    DateTime? now,
    bool notify = true,
  }) async {
    final ref = now ?? DateTime.now();
    final expiredBatch = <DeliveryDispatchModel>[];
    for (int i = 0; i < _deliveryDispatches.length; i++) {
      final d = _deliveryDispatches[i];
      if (!d.isActiveForDriver) continue;
      if (now == null && d.expiresAt == null && _supabase.isTestMode) {
        continue;
      }
      if (d.isExpiredAt(ref)) {
        final next = d.copyWith(
          status: 'pending_redelivery',
          clearExpiresAt: true,
          note: (d.note != null && d.note!.trim().isNotEmpty)
              ? d.note
              : 'Auto-returned after 9:00 PM',
        );
        _deliveryDispatches[i] = next;
        _dirtyDispatchIds.add(next.pendingBillId);
        expiredBatch.add(next);
      }
    }
    if (expiredBatch.isEmpty) return 0;
    await _storage.saveDeliveryDispatches(_deliveryDispatches);
    await _storage.saveIdSet(_keyDirtyDispatches, _dirtyDispatchIds);
    if (notify) notifyListeners();
    if (await _syncWrite(() => _supabase.saveDeliveryDispatchesBulk(expiredBatch))) {
      await _clearDirty(
        _dirtyDispatchIds,
        _keyDirtyDispatches,
        expiredBatch.map((d) => d.pendingBillId),
      );
    }
    return expiredBatch.length;
  }

  bool _isDispatchExpiredForDriver(DeliveryDispatchModel d, [DateTime? now]) {
    if (!d.isActiveForDriver) return false;
    if (now == null && d.expiresAt == null && _supabase.isTestMode) {
      return false;
    }
    return d.isExpiredAt(now);
  }

  /// Driver ONLY sees PendingBills explicitly ticked and dispatched to them
  /// whose 9:00 PM night cutoff has not passed.
  List<PendingBillModel> getDispatchedBillsForDriver(
    UserModel driver, {
    bool includeCompleted = false,
    DateTime? now,
  }) {
    final matchingDispatches = {
      for (final d in _deliveryDispatches)
        if (d.includesDriver(driver.id) &&
            !isDispatchReported(d) &&
            (includeCompleted ||
                (d.isActiveForDriver && !_isDispatchExpiredForDriver(d, now))))
          d.pendingBillId: d,
    };
    if (matchingDispatches.isEmpty) return const [];

    final bills = <PendingBillModel>[];
    for (final bill in _pendingBills) {
      if (bill.status.trim().toLowerCase() == 'cancelled') continue;
      if (bill.isPaid && !includeCompleted) continue;
      if (matchingDispatches.containsKey(bill.id)) {
        bills.add(bill);
      }
    }
    return bills;
  }

  /// Driver map and Outlets list show ONLY exact outlets matching their dispatched bills.
  List<ShopModel> getDispatchedShopsForDriver(
    UserModel driver, {
    bool includeCompleted = false,
    DateTime? now,
  }) {
    final bills = getDispatchedBillsForDriver(
      driver,
      includeCompleted: includeCompleted,
      now: now,
    );
    if (bills.isEmpty) return const [];
    final allShopMap = {for (final s in _shops) s.id: s};
    final result = <ShopModel>[];
    final seenShopIds = <String>{};

    for (final b in bills) {
      if (!seenShopIds.add(b.shopId)) continue;
      final found = allShopMap[b.shopId];
      if (found != null) {
        result.add(found);
      } else {
        result.add(
          ShopModel(
            id: b.shopId,
            name: b.shopName,
            routeId: b.routeId,
            routeName: b.routeName,
            mobileNumber: '',
            address: b.routeName,
          ),
        );
      }
    }
    return result;
  }

  Future<void> _updateDispatchStatus(
    String pendingBillId,
    String nextStatus, {
    String? note,
  }) async {
    if (nextStatus == 'pending_redelivery' || nextStatus == 'cancelled' || nextStatus == 'assigned') {
      _checkDeliveryLock(pendingBillId);
    }
    final idx = _deliveryDispatches.indexWhere(
      (d) => d.pendingBillId == pendingBillId,
    );
    if (idx == -1) return;
    final updated = _deliveryDispatches[idx].copyWith(
      status: nextStatus,
      completedAt: _deliveryDispatches[idx].isDelivered && nextStatus.startsWith('delivered')
          ? (_deliveryDispatches[idx].completedAt ?? DateTime.now())
          : DateTime.now(),
      note: note ?? _deliveryDispatches[idx].note,
    );
    _deliveryDispatches[idx] = updated;
    _dirtyDispatchIds.add(updated.pendingBillId);
    await _storage.saveDeliveryDispatches(_deliveryDispatches);
    await _storage.saveIdSet(_keyDirtyDispatches, _dirtyDispatchIds);
    notifyListeners();

    if (await _supabase.saveDeliveryDispatchesBulk([updated])) {
      await _clearDirty(_dirtyDispatchIds, _keyDirtyDispatches, [
        updated.pendingBillId,
      ]);
    }
  }

  /// Driver selects PAID at outlet: runs full payment collection flow & marks dispatch done.
  Future<void> markDeliveryPaid({
    required PendingBillModel bill,
    required double collectedAmount,
    required PaymentMode paymentMode,
    required DateTime collectionDate,
    String? chequeNumber,
    String? bankName,
    String? referenceNumber,
  }) async {
    _checkDriverDeliveryAccess(bill.id);
    if (bill.totalAmount <= 0.001 && collectedAmount <= 0.001) {
      await updatePendingBill(bill.copyWith(status: 'paid'));
    } else {
      await recordCollectionForPendingBill(
        pendingBill: bill,
        collectedAmount: collectedAmount,
        paymentMode: paymentMode,
        collectionDate: collectionDate,
        chequeNumber: chequeNumber,
        bankName: bankName,
        referenceNumber: referenceNumber,
      );
    }
    await _updateDispatchStatus(bill.id, 'delivered_paid');
  }

  bool isBillPendingCloudSync(String billId) => _dirtyBillIds.contains(billId);

  /// Pending / partial route bills assigned via [driver.assignedRouteIds] that
  /// are NOT active delivery stops on the current dispatched list, so drivers
  /// can also collect pending route balances seamlessly.
  ///
  /// Matches bills by exact route ID, by the outlet's current assigned route,
  /// OR by normalized English/Marathi route name (e.g. "Pabal Road" == "पाबळ रोड")
  /// so bills uploaded under an alternate/English route ID never disappear from
  /// Driver login.
  List<PendingBillModel> getRoutePendingBillsForDriver(UserModel driver) {
    final activeDispatchIds = {
      for (final d in _deliveryDispatches)
        if (d.includesDriver(driver.id) && d.isActiveForDriver) d.pendingBillId,
    };
    final allowedRoutes = driver.effectiveAssignedRouteIds.toSet();
    if (allowedRoutes.isEmpty) return const [];

    String normRouteName(String raw) => MarathiSearchHelper.toEnglishDisplay(
      raw,
    ).toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

    final allowedRouteNames = <String>{
      for (final r in _routes)
        if (allowedRoutes.contains(r.id) && normRouteName(r.name).isNotEmpty)
          normRouteName(r.name),
    };
    final allowedShopIds = <String>{
      for (final s in _shops)
        if (allowedRoutes.contains(s.routeId) ||
            (s.routeName.trim().isNotEmpty &&
                allowedRouteNames.contains(normRouteName(s.routeName))))
          s.id,
    };

    bool matchesDriverRoute(PendingBillModel b) {
      if (allowedRoutes.contains(b.routeId)) return true;
      if (b.shopId.isNotEmpty && allowedShopIds.contains(b.shopId)) return true;
      final billRouteNorm = normRouteName(b.routeName);
      if (billRouteNorm.isNotEmpty &&
          allowedRouteNames.contains(billRouteNorm)) {
        return true;
      }
      return false;
    }

    return _pendingBills
        .where(
          (b) =>
              b.status.trim().toLowerCase() != 'cancelled' &&
              !isBillAwaitingDelivery(b) &&
              !b.isPaid &&
              b.balanceDue > 0.50 &&
              matchesDriverRoute(b) &&
              !activeDispatchIds.contains(b.id),
        )
        .toList()
      ..sort((a, b) => b.invoiceDate.compareTo(a.invoiceDate));
  }

  /// Open collectible bills scoped to the active user (drivers see both their
  /// active dispatched bills across any route and their delivered route dues).
  List<PendingBillModel> collectibleOpenBillsForUser([UserModel? actor]) {
    final user = actor ?? _currentUser;
    if (user != null && user.isDriver) {
      final seen = <String>{};
      final combined = <PendingBillModel>[];
      for (final b in getDispatchedBillsForDriver(user)) {
        if (!b.isPaid && b.balanceDue > 0.50 && seen.add(b.id)) {
          combined.add(b);
        }
      }
      for (final b in getRoutePendingBillsForDriver(user)) {
        if (!b.isPaid && b.balanceDue > 0.50 && seen.add(b.id)) {
          combined.add(b);
        }
      }
      return combined;
    }
    return allPendingBills
        .where((b) => !b.isPaid && b.balanceDue > 0.50)
        .toList();
  }

  /// Driver marks delivery PENDING RE-DELIVERY (not delivered today -> returns to
  /// Dispatch Assign tab with a `Pending • dd MMM` badge so office can re-assign).
  Future<void> markDeliveryRescheduled({
    required PendingBillModel bill,
    required UserModel driver,
    String? note,
  }) async {
    _checkDriverDeliveryAccess(bill.id);
    await _updateDispatchStatus(
      bill.id,
      'pending_redelivery',
      note: (note != null && note.trim().isNotEmpty)
          ? note.trim()
          : 'Returned Pending by ${driver.plainName}',
    );
  }

  double _collectedAmountForPendingBill(PendingBillModel bill) {
    final normalizedNumber = bill.billNumber.trim().toLowerCase();
    final normalizedFirm = bill.businessName.trim().toLowerCase();
    final normalizedShopId = bill.shopId.trim().toLowerCase();
    final normalizedShopName = bill.shopName.trim().toLowerCase();
    final collectionTotal = _billCollections
        .where((collection) {
          if (collection.billNumber.trim().toLowerCase() != normalizedNumber ||
              collection.businessName.trim().toLowerCase() != normalizedFirm) {
            return false;
          }
          final collectionShopId = collection.shopId.trim().toLowerCase();
          if (collectionShopId.isNotEmpty && normalizedShopId.isNotEmpty) {
            return collectionShopId == normalizedShopId;
          }
          return collection.shopName.trim().toLowerCase() == normalizedShopName;
        })
        .fold<double>(
          0.0,
          (sum, collection) => sum + collection.billAppliedCashAmount,
        );
    final storedAmount =
        getPendingBillById(bill.id)?.collectedAmount ?? bill.collectedAmount;
    return storedAmount > collectionTotal ? storedAmount : collectionTotal;
  }

  /// Cancels an unpaid dispatched bill and preserves its bill history.
  Future<SalesCancellationResult> markDeliveryCancelled({
    required PendingBillModel bill,
    required UserModel actor,
    String? note,
  }) async {
    _checkDriverDeliveryAccess(bill.id);
    if (_collectedAmountForPendingBill(bill) > 0.001) {
      return SalesCancellationResult.paymentReceived;
    }

    final sb = getSalesBillForPendingBill(bill);
    if (sb != null) {
      final result = await cancelSalesBill(
        sb.id,
        note: (note != null && note.trim().isNotEmpty)
            ? note.trim()
            : 'Cancelled by ${actor.plainName}',
      );
      if (result != SalesCancellationResult.cancelled &&
          result != SalesCancellationResult.alreadyCancelled) {
        return result;
      }
      if (getDispatchForBill(bill.id) != null) {
        await _updateDispatchStatus(
          bill.id,
          'cancelled',
          note: (note != null && note.trim().isNotEmpty)
              ? note.trim()
              : 'Cancelled by ${actor.plainName}',
        );
      }
      return result;
    }

    await _updateDispatchStatus(
      bill.id,
      'cancelled',
      note: (note != null && note.trim().isNotEmpty)
          ? note.trim()
          : 'Cancelled by ${actor.plainName}',
    );

    final pendingIdx = _pendingBills.indexWhere((b) => b.id == bill.id);
    if (pendingIdx != -1) {
      _pendingBills[pendingIdx] = _pendingBills[pendingIdx].copyWith(
        status: 'cancelled',
      );
      _dirtyBillIds.add(bill.id);
      await _storage.savePendingBills(_pendingBills);
      await _storage.saveIdSet(_keyDirtyBills, _dirtyBillIds);
      _allBillSummariesCache = null;
      _shopBalanceCache = null;
      notifyListeners();
      final cancelledPending = _pendingBills[pendingIdx];
      if (await _supabase.savePendingBill(cancelledPending)) {
        await _clearDirty(_dirtyBillIds, _keyDirtyBills, [cancelledPending.id]);
      }
    }
    return SalesCancellationResult.cancelled;
  }

  /// Records goods delivered on credit / partial or split payment from Driver login.
  Future<void> markDeliverySplitPaid({
    required PendingBillModel bill,
    required List<
      ({
        PaymentMode mode,
        double amount,
        String? bankName,
        String? chequeNumber,
        String? referenceNumber,
      })
    >
    splits,
    required DateTime collectionDate,
    double discountAmount = 0.0,
    double advanceCredited = 0.0,
    DateTime? chequeDate,
    String? chequePhotoBase64,
    String? remarks,
    Map<int, int>? cashDenominations,
    Map<int, int>? cashReturnedDenominations,
    String? collectorName,
  }) => recordSplitCollectionForPendingBill(
    pendingBill: bill,
    splits: splits,
    collectionDate: collectionDate,
    discountAmount: discountAmount,
    advanceCredited: advanceCredited,
    chequeDate: chequeDate,
    chequePhotoBase64: chequePhotoBase64,
    remarks: remarks,
    cashDenominations: cashDenominations,
    cashReturnedDenominations: cashReturnedDenominations,
    markDeliveredDispatch: true,
    collectorName: collectorName,
  );

  /// Driver selects PENDING at outlet: promotes the bill from awaiting_delivery
  /// into Pending Bills for Collection staff and completes this delivery stop.
  Future<void> markDeliveryPending({
    required PendingBillModel bill,
    required UserModel driver,
    String? note,
  }) async {
    _checkDriverDeliveryAccess(bill.id);
    if (bill.isAwaitingDelivery) {
      final promotedStatus = bill.isPaid
          ? 'paid'
          : (bill.collectedAmount > 0.001 ? 'partial' : 'pending');
      await updatePendingBill(
        bill.copyWith(status: promotedStatus, deliveryDate: DateTime.now()),
      );
    }
    await _updateDispatchStatus(
      bill.id,
      'delivered_pending',
      note: (note != null && note.trim().isNotEmpty) ? note.trim() : null,
    );
    try {
      final shop = getShopById(bill.shopId);
      final tl = LocationTimelineEntry(
        id: 'tl_${driver.id}_${DateTime.now().millisecondsSinceEpoch}',
        userId: driver.id,
        staffName: driver.plainName,
        staffRole: driver.role.name,
        timestamp: DateTime.now(),
        latitude: shop?.latitude ?? (driver.latitude ?? 18.8550),
        longitude: shop?.longitude ?? (driver.longitude ?? 73.8880),
        landmark: '${bill.shopName} (${bill.routeName})',
        eventType: 'deliveryPending',
        details:
            'Delivered Bill #${bill.billNumber} (Marked Pending for Collection • ₹${bill.balanceDue.toStringAsFixed(0)})',
        amount: bill.balanceDue,
        shopName: bill.shopName,
        routeName: bill.routeName,
        billNumber: bill.billNumber,
      );
      final inserted = await _storage.addLocationTimelineEntry(
        tl,
        minDuplicateSeconds: 3,
        minMovedDegrees: 0.0,
      );
      if (inserted) {
        final pendingTl = await _storage.loadIdSet(
          StorageService.keyPendingTimelineIds,
        );
        pendingTl.add(tl.id);
        await _storage.saveIdSet(
          StorageService.keyPendingTimelineIds,
          pendingTl,
        );
        if (await _supabase.saveLocationTimelineEntry(tl)) {
          pendingTl.remove(tl.id);
          await _storage.saveIdSet(
            StorageService.keyPendingTimelineIds,
            pendingTl,
          );
        }
      }
    } catch (e) {
      debugPrint('Delivery pending timeline notice: $e');
    }
  }

  Future<void> _persistAndSyncDispatch(DeliveryDispatchModel updatedDisp) async {
    final idx = _deliveryDispatches.indexWhere(
      (d) => d.pendingBillId == updatedDisp.pendingBillId,
    );
    if (idx != -1) {
      _deliveryDispatches[idx] = updatedDisp;
    } else {
      _deliveryDispatches.insert(0, updatedDisp);
    }
    _dirtyDispatchIds.add(updatedDisp.pendingBillId);
    await _storage.saveDeliveryDispatches(_deliveryDispatches);
    await _storage.saveIdSet(_keyDirtyDispatches, _dirtyDispatchIds);
    await _storage.flushDesktopVaultNow();
    notifyListeners();
    if (await _supabase.saveDeliveryDispatchesBulk([updatedDisp])) {
      await _clearDirty(_dirtyDispatchIds, _keyDirtyDispatches, [
        updatedDisp.pendingBillId,
      ]);
    }
  }

  /// Driver reports cancelled item(s) or reduced qty at the outlet without
  /// touching ERP stock or the official Sales Bill until office verifies
  /// vehicle return stock at night and clicks Approve.
  Future<DeliveryIssueModel> submitDeliveryIssue({
    required PendingBillModel bill,
    required UserModel driver,
    required Map<int, int> revisedTotalUnitsByLineIndex,
    String? note,
  }) => _businessWrite(() async {
    _checkDriverDeliveryAccess(bill.id);
    final dispIdx = _deliveryDispatches.indexWhere(
      (d) => d.pendingBillId == bill.id,
    );
    if (dispIdx == -1) {
      throw StateError(
        'Only dispatched delivery bills support item cancellation / qty edits.',
      );
    }
    final disp = _deliveryDispatches[dispIdx];
    if (disp.deliveryIssue?.isApproved == true) {
      throw StateError(
        'Issue on #${bill.billNumber} has already been approved by office.',
      );
    }
    final sb = getSalesBillForPendingBill(bill);
    if (sb == null || sb.items.isEmpty) {
      throw StateError(
        'Itemized Sales Bill not found for #${bill.billNumber}.',
      );
    }
    final issue = DeliveryIssueCalculator.buildIssue(
      salesBill: sb,
      revisedTotalUnitsByLineIndex: revisedTotalUnitsByLineIndex,
      reportedById: driver.id,
      reportedBy: driver.plainName,
      vehicleNo: disp.vehicleNo,
      driverNote: note,
    );
    if (!issue.hasAnyChange) {
      throw StateError('No item was cancelled or changed in quantity.');
    }
    await _persistAndSyncDispatch(disp.copyWith(deliveryIssue: issue));
    return issue;
  });

  /// Removes a pending unapproved issue if the driver restores original qtys.
  Future<void> clearDeliveryIssue(String pendingBillId) => _businessWrite(() async {
    _checkDeliveryLock(pendingBillId);
    final disp = getDispatchForBill(pendingBillId);
    if (disp == null || disp.deliveryIssue == null || disp.deliveryIssue!.isApproved) {
      return;
    }
    await _persistAndSyncDispatch(disp.copyWith(clearDeliveryIssue: true));
  });

  /// Office verifies vehicle return stock in ERP -> Delivery Process -> Issues
  /// and approves: automatically reverts returned stock to inventory AND updates
  /// the Sales Bill & Pending Bill (or cancels if all items were cancelled).
  Future<SalesBillModel?> approveDeliveryIssue({
    required String pendingBillId,
    required UserModel actor,
    String? note,
  }) => _businessWrite(() async {
    _checkDeliveryLock(pendingBillId);
    final disp = getDispatchForBill(pendingBillId);
    if (disp == null || disp.deliveryIssue == null) {
      throw StateError('Delivery issue not found.');
    }
    final issue = disp.deliveryIssue!;
    if (issue.isApproved) {
      throw StateError('This delivery issue is already approved.');
    }

    final pb = getPendingBillById(pendingBillId);
    final sb =
        (pb != null ? getSalesBillForPendingBill(pb) : null) ??
        _salesBills
            .where(
              (s) =>
                  s.pendingBillId == pendingBillId ||
                  (disp.salesBillId != null && s.id == disp.salesBillId),
            )
            .firstOrNull;
    if (sb == null) {
      throw StateError('Linked Sales Bill #${disp.billNumber} not found.');
    }
    if (sb.status.trim().toLowerCase() == 'cancelled') {
      throw StateError('Sales Bill #${sb.billNumber} is already cancelled.');
    }

    final revisedItems = DeliveryIssueCalculator.applyToSalesBillItems(
      sb,
      issue,
    );
    final collected = _collectedAmountForSalesBill(sb);
    final resolvedNote = note?.trim().isNotEmpty == true
        ? note!.trim()
        : 'Approved by ${actor.plainName}';

    if (revisedItems.isEmpty) {
      if (collected > 0.001) {
        throw StateError(
          'Payment of ${CurrencyFormatter.format(collected)} is already recorded on #${sb.billNumber}. Remove/edit the payment in Ledger before cancelling the whole bill.',
        );
      }
      final cancelRes = await cancelSalesBill(
        sb.id,
        note: 'All items cancelled in Delivery Issue ($resolvedNote)',
      );
      if (cancelRes != SalesCancellationResult.cancelled &&
          cancelRes != SalesCancellationResult.alreadyCancelled) {
        throw StateError('Could not cancel Sales Bill #${sb.billNumber}.');
      }
      final cur = getDispatchForBill(pendingBillId) ?? disp;
      final approvedIssue = issue.copyWith(
        status: 'approved',
        approvedBy: actor.plainName,
        approvedAt: DateTime.now(),
        resolutionNote: resolvedNote,
      );
      await _persistAndSyncDispatch(
        cur.copyWith(
          status: 'cancelled',
          completedAt: cur.completedAt ?? DateTime.now(),
          deliveryIssue: approvedIssue,
        ),
      );
      return _salesBills.where((b) => b.id == sb.id).firstOrNull;
    }

    final totals = DeliveryIssueCalculator.computeTotals(revisedItems);
    final existingPb = getPendingBillById(sb.pendingBillId);
    final settledAlready =
        collected +
        (existingPb?.creditAdjustment ?? 0.0) +
        (existingPb?.advanceAdjustment ?? 0.0) +
        (existingPb?.discountAdjustment ?? 0.0);
    if (settledAlready > totals.grandTotal + 0.50) {
      throw StateError(
        'Already recorded receipts/adjustments (${CurrencyFormatter.format(settledAlready)}) exceed the revised total (${CurrencyFormatter.format(totals.grandTotal)}). Edit payment in Ledger first.',
      );
    }

    final savedBill = await updateSalesBill(
      existingBill: sb,
      updatedDraft: sb.copyWith(
        items: revisedItems,
        subtotal: totals.subtotal,
        totalGst: totals.totalGst,
        roundOff: totals.roundOff,
        grandTotal: totals.grandTotal,
      ),
    );

    final cur = getDispatchForBill(pendingBillId) ?? disp;
    final updatedPb = getPendingBillById(savedBill.pendingBillId);
    final isNowPaid =
        updatedPb?.isPaid == true ||
        (totals.grandTotal > 0 && settledAlready >= totals.grandTotal - 0.50);
    final nextDispStatus =
        (cur.isDelivered && isNowPaid) ? 'delivered_paid' : cur.status;
    final approvedIssue = issue.copyWith(
      status: 'approved',
      approvedBy: actor.plainName,
      approvedAt: DateTime.now(),
      resolutionNote: resolvedNote,
    );
    await _persistAndSyncDispatch(
      cur.copyWith(status: nextDispStatus, deliveryIssue: approvedIssue),
    );
    return savedBill;
  });

  /// Office rejects the reported issue without reverting stock or changing bill.
  Future<void> rejectDeliveryIssue({
    required String pendingBillId,
    required UserModel actor,
    String? note,
  }) => _businessWrite(() async {
    _checkDeliveryLock(pendingBillId);
    final disp = getDispatchForBill(pendingBillId);
    if (disp == null || disp.deliveryIssue == null) {
      throw StateError('Delivery issue not found.');
    }
    if (!disp.deliveryIssue!.isPending) {
      throw StateError('Only pending issues can be rejected.');
    }
    final resolvedNote = note?.trim().isNotEmpty == true
        ? note!.trim()
        : 'Rejected by ${actor.plainName}';
    await _persistAndSyncDispatch(
      disp.copyWith(
        deliveryIssue: disp.deliveryIssue!.copyWith(
          status: 'rejected',
          approvedBy: actor.plainName,
          approvedAt: DateTime.now(),
          resolutionNote: resolvedNote,
        ),
      ),
    );
  });
}
