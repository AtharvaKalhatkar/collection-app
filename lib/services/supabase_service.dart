import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/collection_model.dart';
import '../models/shop_model.dart';
import '../models/route_model.dart';
import '../models/pending_bill_model.dart';
import '../models/user_model.dart';
import '../models/location_timeline_entry.dart';
import '../models/attendance_record.dart';
import '../models/order_model.dart';
import '../models/erp_billing_models.dart';
import '../models/erp_settings_model.dart';
import '../models/debit_credit_note.dart';
import '../models/cash_handover_model.dart';
import '../models/vehicle_collection_model.dart';
import '../models/outlet_advance_deduction.dart';
import '../utils/image_compress_helper.dart';
import 'r2_storage_service.dart';
import 'inventory_sync_service.dart';
import 'invoice_number_allocator.dart';

class CloudFetchResult<T> {
  final bool success;
  final List<T> items;
  const CloudFetchResult({required this.success, required this.items});
}

class SupabaseService {
  /// Local transactions must commit before any cloud write becomes visible.
  static bool localTransactionActive = false;
  final Map<String, CatalogProduct> _stockAcknowledgements = {};
  CatalogProduct? takeStockAcknowledgement(String id) =>
      _stockAcknowledgements.remove(id);
  static final SupabaseService _instance = SupabaseService._internal();
  factory SupabaseService() => _instance;
  SupabaseService._internal();

  @visibleForTesting
  SupabaseService.forTesting();

  static const String supabaseUrl = 'https://ytetqikoinacavzsxgop.supabase.co';
  static const String supabaseAnonKey =
      'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Inl0ZXRxaWtvaW5hY2F2enN4Z29wIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTE4NjIyMzksImV4cCI6MjEwNzQzODIzOX0.jTMxPpzD_llgfLgg1hH4zdJyADCD0BXxcuNwZdggpJU';

  static const String productImagesBucket = 'product-images';
  static const String productImagesBucketSetupSql = '''
insert into storage.buckets (id, name, public)
values ('product-images', 'product-images', true)
on conflict (id) do update set public = true;

drop policy if exists "Anon read product-images bucket" on storage.buckets;
create policy "Anon read product-images bucket"
on storage.buckets for select to anon, authenticated
using (id = 'product-images');

drop policy if exists "Public read product-images" on storage.objects;
create policy "Public read product-images"
on storage.objects for select to anon, authenticated
using (bucket_id = 'product-images');

drop policy if exists "Anon write product-images" on storage.objects;
create policy "Anon write product-images"
on storage.objects for insert to anon, authenticated
with check (bucket_id = 'product-images');

drop policy if exists "Anon update product-images" on storage.objects;
create policy "Anon update product-images"
on storage.objects for update to anon, authenticated
using (bucket_id = 'product-images')
with check (bucket_id = 'product-images');

drop policy if exists "Anon delete product-images" on storage.objects;
create policy "Anon delete product-images"
on storage.objects for delete to anon, authenticated
using (bucket_id = 'product-images');
''';

  @visibleForTesting
  static bool allowNetworkInTests = false;

  @visibleForTesting
  static bool? forceTestOffline;

  @visibleForTesting
  Future<String?> Function(String productId, Uint8List bytes)?
  testPhotoUploader;

  @visibleForTesting
  bool? testBucketReady;

  @visibleForTesting
  void Function(String productId)? testPhotoDeleter;

  @visibleForTesting
  R2StorageService? testR2Storage;

  final R2StorageService _defaultR2 = R2StorageService();
  R2StorageService get _r2 => testR2Storage ?? _defaultR2;

  bool? _cachedBucketReady;

  bool _isInitialized = false;
  String? _lastError;

  /// Reactive cloud/internet reachability status (true = connected, false = offline/disconnected).
  final ValueNotifier<bool> cloudOnlineNotifier = ValueNotifier<bool>(false);

  void _setCloudOnline(bool value) {
    if (cloudOnlineNotifier.value != value) {
      cloudOnlineNotifier.value = value;
    }
  }

  @visibleForTesting
  void setMockCloudOnline(bool value) {
    _setCloudOnline(value);
  }

  bool get isInitialized => _isInitialized && !_isTestEnvironment;
  bool get isCloudOnline => isInitialized && cloudOnlineNotifier.value;
  bool get isTestMode => _isTestEnvironment;
  String? get lastError => _lastError;

  bool get _isTestEnvironment {
    if (forceTestOffline != null) return forceTestOffline!;
    if (allowNetworkInTests) return false;
    if (const bool.fromEnvironment('FLUTTER_TEST')) return true;
    try {
      return WidgetsBinding.instance.runtimeType.toString().contains(
        'TestWidgetsFlutterBinding',
      );
    } catch (_) {
      return false;
    }
  }

  SupabaseClient get client => Supabase.instance.client;

  Future<void> init() async {
    if (_isTestEnvironment) {
      _isInitialized = false;
      return;
    }
    try {
      if (_isInitialized) {
        _setCloudOnline(true);
        return;
      }
      try {
        final _ = Supabase.instance.client;
        _isInitialized = true;
        _setCloudOnline(true);
        return;
      } catch (_) {}

      await Supabase.initialize(
        url: supabaseUrl,
        publishableKey: supabaseAnonKey,
      );
      _isInitialized = true;
      _lastError = null;
      _setCloudOnline(true);
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Supabase init notice: $e');
      try {
        final _ = Supabase.instance.client;
        _isInitialized = true;
        _lastError = null;
        _setCloudOnline(true);
      } catch (_) {
        _setCloudOnline(false);
      }
    }
  }

  /// Performs a quick lightweight query to verify live cloud reachability and
  /// updates [cloudOnlineNotifier] immediately.
  Future<bool> checkCloudConnectivity() async {
    if (!await _ensureReady()) {
      _setCloudOnline(false);
      return false;
    }
    try {
      await client
          .from('routes')
          .select('id')
          .limit(1)
          .timeout(const Duration(seconds: 4));
      _lastError = null;
      _setCloudOnline(true);
      return true;
    } catch (e) {
      _lastError = e.toString();
      _setCloudOnline(false);
      return false;
    }
  }

  Future<bool> _ensureReady() async {
    if (localTransactionActive) return false;
    if (_isTestEnvironment) return false;
    if (!_isInitialized) await init();
    return _isInitialized;
  }

  Future<List<Map<String, dynamic>>> _fetchPaginated(
    String table, {
    String columns = '*',
    String orderColumn = 'createdAt',
    bool ascending = true,
    PostgrestFilterBuilder<PostgrestList> Function(
      PostgrestFilterBuilder<PostgrestList> q,
    )?
    filter,
    int pageSize = 1000,
  }) async {
    final allRows = <Map<String, dynamic>>[];
    int offset = 0;
    try {
      while (true) {
        var query = client.from(table).select(columns);
        if (filter != null) {
          query = filter(query);
        }
        final List<dynamic> batch = await query
            .order(orderColumn, ascending: ascending)
            .range(offset, offset + pageSize - 1)
            .timeout(const Duration(seconds: 12));
        for (final row in batch) {
          allRows.add(Map<String, dynamic>.from(row as Map));
        }
        if (batch.length < pageSize) break;
        offset += pageSize;
      }
      _setCloudOnline(true);
      return allRows;
    } catch (_) {
      _setCloudOnline(false);
      rethrow;
    }
  }

  Future<bool> _upsertChunked(
    String table,
    List<Map<String, dynamic>> rows, {
    int chunkSize = 200,
    String errorLabel = 'records',
  }) async {
    if (rows.isEmpty) return true;
    if (!await _ensureReady()) {
      _setCloudOnline(false);
      return false;
    }

    try {
      for (int i = 0; i < rows.length; i += chunkSize) {
        final end = (i + chunkSize < rows.length) ? i + chunkSize : rows.length;
        await client
            .from(table)
            .upsert(rows.sublist(i, end))
            .timeout(const Duration(seconds: 12));
      }
      _setCloudOnline(true);
      return true;
    } catch (e) {
      _lastError = e.toString();
      _setCloudOnline(false);
      debugPrint('Error saving $errorLabel to Supabase: $e');
      return false;
    }
  }

  Future<bool> _deleteChunked(
    String table,
    List<String> ids, {
    String column = 'id',
    int chunkSize = 100,
    String errorLabel = 'records',
  }) async {
    if (ids.isEmpty) return true;
    if (!await _ensureReady()) {
      _setCloudOnline(false);
      return false;
    }

    try {
      for (int i = 0; i < ids.length; i += chunkSize) {
        final end = (i + chunkSize < ids.length) ? i + chunkSize : ids.length;
        await client
            .from(table)
            .delete()
            .inFilter(column, ids.sublist(i, end))
            .timeout(const Duration(seconds: 12));
      }
      _setCloudOnline(true);
      return true;
    } catch (e) {
      _lastError = e.toString();
      _setCloudOnline(false);
      debugPrint('Error deleting $errorLabel from Supabase: $e');
      return false;
    }
  }

  // --- Routes ---
  Future<CloudFetchResult<RouteModel>> fetchRoutesWithStatus() async {
    if (!await _ensureReady()) {
      return const CloudFetchResult(success: false, items: []);
    }

    try {
      final data = await _fetchPaginated(
        'routes',
        orderColumn: 'priority',
        ascending: true,
      );
      final items = data.map((row) => RouteModel.fromJson(row)).toList();
      return CloudFetchResult(success: true, items: items);
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error fetching routes from Supabase: $e');
      return const CloudFetchResult(success: false, items: []);
    }
  }

  Future<List<RouteModel>> fetchRoutes() async =>
      (await fetchRoutesWithStatus()).items;

  Future<bool> saveRoute(RouteModel route) async {
    if (!await _ensureReady()) return false;

    try {
      await client.from('routes').upsert(route.toJson());
      return true;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error saving route to Supabase: $e');
      return false;
    }
  }

  Future<bool> saveRoutesBulk(List<RouteModel> routes) => _upsertChunked(
    'routes',
    routes.map((r) => r.toJson()).toList(),
    errorLabel: 'routes',
  );

  Future<bool> deleteRoute(String id) async {
    if (!await _ensureReady()) return false;

    try {
      await client.from('routes').delete().eq('id', id);
      return true;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error deleting route from Supabase: $e');
      return false;
    }
  }

  Future<bool> deleteRoutesBulk(List<String> ids) =>
      _deleteChunked('routes', ids, errorLabel: 'routes');

  Stream<List<RouteModel>>? streamRoutes() {
    if (!_isInitialized) return null;

    try {
      return client
          .from('routes')
          .stream(primaryKey: ['id'])
          .order('priority', ascending: true)
          .map(
            (rows) => rows
                .map((r) => RouteModel.fromJson(Map<String, dynamic>.from(r)))
                .toList(),
          );
    } catch (e) {
      debugPrint('Error streaming routes from Supabase: $e');
      return null;
    }
  }

  // --- Shops ---
  Future<CloudFetchResult<ShopModel>> fetchShopsWithStatus() async {
    if (!await _ensureReady()) {
      return const CloudFetchResult(success: false, items: []);
    }

    try {
      final data = await _fetchPaginated(
        'shops',
        orderColumn: 'name',
        ascending: true,
      );
      return CloudFetchResult(
        success: true,
        items: data.map((row) => ShopModel.fromJson(row)).toList(),
      );
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error fetching shops from Supabase: $e');
      return const CloudFetchResult(success: false, items: []);
    }
  }

  Future<List<ShopModel>> fetchShops() async =>
      (await fetchShopsWithStatus()).items;

  Future<bool> saveShop(ShopModel shop) async {
    if (!await _ensureReady()) return false;

    try {
      await client.from('shops').upsert(shop.toSupabaseJson());
      return true;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error saving shop to Supabase: $e');
      return false;
    }
  }

  Future<bool> saveShopsBulk(List<ShopModel> shops) => _upsertChunked(
    'shops',
    shops.map((s) => s.toSupabaseJson()).toList(),
    errorLabel: 'shops',
  );

  Future<bool> deleteShop(String id) async {
    if (!await _ensureReady()) return false;

    try {
      await client.from('shops').delete().eq('id', id);
      return true;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error deleting shop from Supabase: $e');
      return false;
    }
  }

  Future<bool> deleteShopsBulk(List<String> ids) =>
      _deleteChunked('shops', ids, errorLabel: 'shops');

  Stream<List<ShopModel>>? streamShops() {
    if (!isInitialized) return null;

    try {
      return client
          .from('shops')
          .stream(primaryKey: ['id'])
          .order('name', ascending: true)
          .map(
            (rows) => rows
                .map((r) => ShopModel.fromJson(Map<String, dynamic>.from(r)))
                .toList(),
          );
    } catch (e) {
      debugPrint('Error streaming shops from Supabase: $e');
      return null;
    }
  }

  // --- Pending Bills ---
  Future<CloudFetchResult<PendingBillModel>>
  fetchPendingBillsWithStatus() async {
    if (!await _ensureReady()) {
      return const CloudFetchResult(success: false, items: []);
    }

    try {
      final List<Map<String, dynamic>> data = await _fetchPaginated(
        'pending_bills',
        orderColumn: 'createdAt',
        ascending: false,
      );
      return CloudFetchResult(
        success: true,
        items: data.map((row) => PendingBillModel.fromJson(row)).toList(),
      );
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error fetching pending bills from Supabase: $e');
      return const CloudFetchResult(success: false, items: []);
    }
  }

  Future<List<PendingBillModel>> fetchPendingBills() async =>
      (await fetchPendingBillsWithStatus()).items;

  static const Duration _emptyPendingPhotoRetryCooldown = Duration(minutes: 2);
  final Map<String, DateTime> _emptyPendingPhotoCheckedAt = {};

  @visibleForTesting
  void clearPendingPhotoCheckCache() => _emptyPendingPhotoCheckedAt.clear();

  /// Uploads compressed image [bytes] to Cloudflare R2 first (10 GB free, zero
  /// egress), falling back to Supabase Storage only when R2 is unreachable.
  Future<String?> _uploadCloudPhoto({
    required String storagePath,
    required Uint8List bytes,
    String contentType = 'image/jpeg',
    String? cacheNonce,
    String logLabel = 'Photo',
  }) async {
    if (testR2Storage != null || !_isTestEnvironment) {
      final r2Url = await _r2.uploadBytes(
        key: storagePath,
        bytes: bytes,
        contentType: contentType,
      );
      if (r2Url != null && r2Url.trim().isNotEmpty) {
        _cachedBucketReady = true;
        return r2Url.trim();
      }
    }
    if (testR2Storage != null || !await _ensureReady()) {
      return null;
    }
    try {
      await client.storage
          .from(productImagesBucket)
          .uploadBinary(
            storagePath,
            bytes,
            fileOptions: FileOptions(
              cacheControl: '31536000',
              upsert: true,
              contentType: contentType,
            ),
          )
          .timeout(const Duration(seconds: 20));
      _cachedBucketReady = true;
      return client.storage
          .from(productImagesBucket)
          .getPublicUrl(storagePath, cacheNonce: cacheNonce);
    } catch (e) {
      _lastError = e.toString();
      if (_lastError!.toLowerCase().contains('not found') ||
          _lastError!.toLowerCase().contains('nosuchbucket')) {
        _cachedBucketReady = false;
      }
      debugPrint('$logLabel fallback upload notice ($storagePath): $e');
      return null;
    }
  }

  /// Deletes cloud-stored image URLs from Cloudflare R2 (or legacy Supabase
  /// Storage bucket `product-images`) once no longer needed (e.g. settled bills).
  Future<void> deleteCloudPhotosByUrls(Iterable<String?> urls) async {
    final seen = <String>{};
    final supaPaths = <String>[];
    const supaMarker = '/storage/v1/object/public/product-images/';

    for (final raw in urls) {
      final url = raw?.trim() ?? '';
      if (url.isEmpty || !seen.add(url)) continue;

      if (R2StorageService.isR2Url(url)) {
        if (testR2Storage != null || !_isTestEnvironment) {
          await _r2.deleteByUrl(url);
        }
        continue;
      }

      final markerIdx = url.indexOf(supaMarker);
      if (markerIdx != -1) {
        final afterMarker = url.substring(markerIdx + supaMarker.length);
        final cleanPath = afterMarker.split('?').first.trim();
        if (cleanPath.isNotEmpty) {
          supaPaths.add(cleanPath);
        }
      }
    }

    if (supaPaths.isNotEmpty && await _ensureReady()) {
      try {
        await client.storage.from(productImagesBucket).remove(supaPaths);
      } catch (e) {
        debugPrint('Supabase storage cleanup notice: $e');
      }
    }
  }

  /// Uploads pending bill/chitti photos to Cloudflare R2
  /// (`pending_bills/<billId>_<idx>_<ts>.jpg`, with Supabase Storage fallback)
  /// so Postgres rows stay tiny (<1 KB) instead of stuffing multi-MB base64 strings.
  /// Any photo that fails to upload offline keeps its original base64 inline.
  Future<PendingBillModel> offloadPendingBillPhotos(
    PendingBillModel bill,
  ) async {
    final photos = bill.allPhotos;
    if (photos.isEmpty) return bill;
    if (testPhotoUploader == null &&
        testR2Storage == null &&
        !await _ensureReady()) {
      return bill;
    }

    bool changed = false;
    final out = <String>[];
    for (int i = 0; i < photos.length; i++) {
      final src = photos[i].trim();
      if (src.isEmpty) continue;
      if (src.startsWith('http://') ||
          src.startsWith('https://') ||
          src.startsWith('asset:')) {
        out.add(src);
        continue;
      }
      final rawBytes = ImageCompressHelper.safeBase64Decode(src);
      if (rawBytes == null || rawBytes.isEmpty) {
        out.add(src);
        continue;
      }
      final compressed = ImageCompressHelper.compressToJpegBytes(
        rawBytes,
        maxDimension: 1600,
        quality: 78,
        skipIfBelowBytes: 90000,
      );
      String? url;
      if (testPhotoUploader != null) {
        url = await testPhotoUploader!('pending_${bill.id}_$i', compressed);
      } else {
        final safeId = bill.id.trim().replaceAll(
          RegExp(r'[^a-zA-Z0-9_-]'),
          '_',
        );
        final nonce = DateTime.now().millisecondsSinceEpoch;
        final path = 'pending_bills/${safeId}_${i}_$nonce.jpg';
        url = await _uploadCloudPhoto(
          storagePath: path,
          bytes: compressed,
          contentType: 'image/jpeg',
          cacheNonce: '$nonce',
          logLabel: 'Pending bill photo',
        );
      }
      if (url != null && url.trim().isNotEmpty) {
        out.add(url.trim());
        changed = true;
      } else {
        out.add(src);
      }
    }
    if (!changed) return bill;
    return bill.copyWith(photosBase64: out);
  }

  Future<bool> savePendingBill(PendingBillModel bill) async {
    if (!await _ensureReady()) return false;

    try {
      final prepared = await offloadPendingBillPhotos(bill);
      await client
          .from('pending_bills')
          .upsert(prepared.toSupabaseJson())
          .timeout(const Duration(seconds: 25));
      return true;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error saving pending bill to Supabase: $e');
      return false;
    }
  }

  Future<bool> deletePendingBill(String id) async {
    if (!await _ensureReady()) {
      _setCloudOnline(false);
      return false;
    }

    try {
      await client
          .from('pending_bills')
          .delete()
          .eq('id', id.trim())
          .select('id')
          .timeout(const Duration(seconds: 12));
      _setCloudOnline(true);
      return true;
    } catch (e) {
      _lastError = e.toString();
      _setCloudOnline(false);
      debugPrint('Error deleting pending bill from Supabase: $e');
      return false;
    }
  }

  Future<bool> deletePendingBillsBulk(List<String> ids) =>
      _deleteChunked('pending_bills', ids, errorLabel: 'pending bills');

  /// Cross-device tombstone list so deleted pending bills cannot be
  /// resurrected by another device or offline cache. Capped to recent 500 IDs.
  Future<CloudFetchResult<String>>
  fetchDeletedPendingBillTombstonesWithStatus() =>
      fetchStringListConfigWithStatus('cfg_deleted_pending_bills');

  Future<bool> saveDeletedPendingBillTombstones(List<String> billIds) {
    final bounded = billIds.length > 1000
        ? billIds.sublist(billIds.length - 1000)
        : billIds;
    return saveStringListConfig(
      'cfg_deleted_pending_bills',
      'Deleted Pending Bills Tombstones',
      bounded,
    );
  }

  /// Cross-device tombstone list so deleted Sales Bills cannot resurrect after
  /// refresh or concurrent sync from another device. Capped to recent 1000 IDs.
  Future<CloudFetchResult<String>>
  fetchDeletedSalesBillTombstonesWithStatus() =>
      fetchStringListConfigWithStatus('cfg_deleted_sales_bills');

  Future<bool> saveDeletedSalesBillTombstones(List<String> billIds) {
    final bounded = billIds.length > 1000
        ? billIds.sublist(billIds.length - 1000)
        : billIds;
    return saveStringListConfig(
      'cfg_deleted_sales_bills',
      'Deleted Sales Bills Tombstones',
      bounded,
    );
  }

  /// Cross-device tombstone list so deleted Purchase Bills cannot resurrect
  /// after refresh or concurrent sync from another device. Capped to 1000 IDs.
  Future<CloudFetchResult<String>>
  fetchDeletedPurchaseBillTombstonesWithStatus() =>
      fetchStringListConfigWithStatus('cfg_deleted_purchase_bills');

  Future<bool> saveDeletedPurchaseBillTombstones(List<String> billIds) {
    final bounded = billIds.length > 1000
        ? billIds.sublist(billIds.length - 1000)
        : billIds;
    return saveStringListConfig(
      'cfg_deleted_purchase_bills',
      'Deleted Purchase Bills Tombstones',
      bounded,
    );
  }

  Future<CloudFetchResult<DateTime?>>
  fetchTransactionResetEpochWithStatus() async {
    final res = await fetchStringListConfigWithStatus('cfg_tx_reset_epoch');
    if (!res.success) {
      return const CloudFetchResult(success: false, items: []);
    }
    if (res.items.isEmpty) {
      return const CloudFetchResult(success: true, items: []);
    }
    final parsed = DateTime.tryParse(res.items.first.trim())?.toUtc();
    return CloudFetchResult(
      success: true,
      items: parsed == null ? const [] : [parsed],
    );
  }

  Future<bool> saveTransactionResetEpoch(DateTime epoch) =>
      saveStringListConfig('cfg_tx_reset_epoch', 'Transaction Reset Epoch', [
        epoch.toUtc().toIso8601String(),
      ]);

  Stream<List<PendingBillModel>>? streamPendingBills() {
    if (!isInitialized) return null;

    try {
      return client
          .from('pending_bills')
          .stream(primaryKey: ['id'])
          .order('createdAt', ascending: false)
          .map(
            (rows) => rows
                .map(
                  (r) =>
                      PendingBillModel.fromJson(Map<String, dynamic>.from(r)),
                )
                .toList(),
          );
    } catch (e) {
      debugPrint('Error streaming pending bills from Supabase: $e');
      return null;
    }
  }

  static const String _pendingBillMetaColumns =
      'id,businessName,routeId,routeName,shopId,shopName,invoiceDate,deliveryDate,billNumber,totalAmount,collectedAmount,photoPath,status,createdAt';
  static const String _collectionMetaColumns =
      'id,businessName,routeId,routeName,shopId,shopName,paymentMode,amount,billNumber,photoPath,photoUrl,chequeNumber,bankName,referenceNumber,remarks,salesmanName,collectedAt,billDate,billAmount,collectedAmount,balanceRemaining';

  /// Fetches pending bills incrementally: retrieves lightweight metadata first
  /// and downloads `photoBase64`/`photosBase64` only for bills not already in [cachedById].
  Future<CloudFetchResult<PendingBillModel>> fetchPendingBillsIncremental({
    Map<String, PendingBillModel> cachedById = const {},
  }) async {
    if (_isTestEnvironment) {
      return fetchPendingBillsWithStatus();
    }
    if (!await _ensureReady()) {
      return const CloudFetchResult(success: false, items: []);
    }

    try {
      final List<Map<String, dynamic>> metaRows = await _fetchPaginated(
        'pending_bills',
        columns: _pendingBillMetaColumns,
        orderColumn: 'createdAt',
        ascending: false,
      );

      final now = DateTime.now();
      final needPhotoIds = <String>[];
      for (final row in metaRows) {
        final id = row['id'] as String?;
        if (id == null) continue;
        final cached = cachedById[id];
        if (cached == null) {
          needPhotoIds.add(id);
          continue;
        }
        // Recover missing photos if a bill was previously cached empty (e.g. failed
        // download, localStorage fallback, or photo added on another device).
        if (cached.allPhotos.isEmpty) {
          final lastEmptyCheck = _emptyPendingPhotoCheckedAt[id];
          if (lastEmptyCheck == null ||
              now.difference(lastEmptyCheck) >=
                  _emptyPendingPhotoRetryCooldown) {
            needPhotoIds.add(id);
          }
        }
      }

      final Map<String, ({String? single, List<String>? list})> fetchedPhotos =
          {};
      if (needPhotoIds.isNotEmpty) {
        // Fetch in small chunks of 10 with per-chunk error isolation so one large
        // legacy base64 bill can never time out or blank out all other bills' photos.
        const chunkSize = 10;
        for (int i = 0; i < needPhotoIds.length; i += chunkSize) {
          final end = (i + chunkSize < needPhotoIds.length)
              ? i + chunkSize
              : needPhotoIds.length;
          final slice = needPhotoIds.sublist(i, end);
          try {
            final List<dynamic> pRows = await client
                .from('pending_bills')
                .select('id,photoBase64,photosBase64')
                .inFilter('id', slice)
                .timeout(const Duration(seconds: 15));
            final foundWithPhotos = <String>{};
            for (final raw in pRows) {
              final m = Map<String, dynamic>.from(raw as Map);
              final id = m['id'] as String?;
              if (id == null) continue;
              final rawList = m['photosBase64'] as List<dynamic>?;
              final list = rawList
                  ?.map((e) => e.toString().trim())
                  .where((s) => s.isNotEmpty)
                  .toList();
              final single = (m['photoBase64'] as String?)?.trim();
              if ((list?.isNotEmpty ?? false) ||
                  (single?.isNotEmpty ?? false)) {
                foundWithPhotos.add(id);
                _emptyPendingPhotoCheckedAt.remove(id);
              }
              fetchedPhotos[id] = (single: single, list: list);
            }
            for (final id in slice) {
              if (!foundWithPhotos.contains(id)) {
                _emptyPendingPhotoCheckedAt[id] = now;
              }
            }
          } catch (chunkErr) {
            debugPrint(
              'Pending bill photo chunk fetch notice (${slice.length} ids): $chunkErr',
            );
          }
        }
      }

      final items = metaRows.map((row) {
        final bill = PendingBillModel.fromJson(row);
        final cached = cachedById[bill.id];
        if (cached != null && cached.allPhotos.isNotEmpty) {
          return bill.copyWith(photosBase64: cached.allPhotos);
        }
        final downloaded = fetchedPhotos[bill.id];
        if (downloaded != null &&
            ((downloaded.list?.isNotEmpty ?? false) ||
                (downloaded.single?.isNotEmpty ?? false))) {
          return bill.copyWith(
            photoBase64: downloaded.single,
            photosBase64: downloaded.list,
          );
        }
        return bill;
      }).toList();

      return CloudFetchResult(success: true, items: items);
    } catch (e) {
      _lastError = e.toString();
      debugPrint(
        'Error incrementally fetching pending bills, falling back: $e',
      );
      return fetchPendingBillsWithStatus();
    }
  }

  // --- Collections ---
  Future<CloudFetchResult<CollectionModel>> fetchCollectionsWithStatus() async {
    if (!await _ensureReady()) {
      return const CloudFetchResult(success: false, items: []);
    }

    try {
      final List<Map<String, dynamic>> data = await _fetchPaginated(
        'collections',
        orderColumn: 'collectedAt',
        ascending: false,
      );
      return CloudFetchResult(
        success: true,
        items: data.map((row) => CollectionModel.fromJson(row)).toList(),
      );
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error fetching collections from Supabase: $e');
      return const CloudFetchResult(success: false, items: []);
    }
  }

  /// Fetches collections incrementally: retrieves lightweight metadata (~9 KB vs 1.4 MB)
  /// and fetches legacy inline base64 photos ONLY for new IDs without `photoUrl` or local cache.
  Future<CloudFetchResult<CollectionModel>> fetchCollectionsIncremental({
    Map<String, CollectionModel> cachedById = const {},
  }) async {
    if (_isTestEnvironment) {
      return fetchCollectionsWithStatus();
    }
    if (!await _ensureReady()) {
      return const CloudFetchResult(success: false, items: []);
    }

    try {
      final List<Map<String, dynamic>> metaRows = await _fetchPaginated(
        'collections',
        columns: _collectionMetaColumns,
        orderColumn: 'collectedAt',
        ascending: false,
      );

      final needPhotoIds = <String>[];
      for (final row in metaRows) {
        final id = row['id'] as String?;
        if (id == null) continue;
        final url = (row['photoUrl'] as String?)?.trim() ?? '';
        if (url.isNotEmpty) continue;
        // Fetch legacy inline photos ONCE when a collection first appears locally
        if (!cachedById.containsKey(id)) {
          needPhotoIds.add(id);
        }
      }

      final Map<String, ({String? single, List<String>? list})> fetchedPhotos =
          {};
      if (needPhotoIds.isNotEmpty) {
        for (int i = 0; i < needPhotoIds.length; i += 50) {
          final end = (i + 50 < needPhotoIds.length)
              ? i + 50
              : needPhotoIds.length;
          final List<dynamic> pRows = await client
              .from('collections')
              .select('id,photoBase64,photosBase64')
              .inFilter('id', needPhotoIds.sublist(i, end));
          for (final raw in pRows) {
            final m = Map<String, dynamic>.from(raw as Map);
            final id = m['id'] as String?;
            if (id == null) continue;
            final rawList = m['photosBase64'] as List<dynamic>?;
            final list = rawList
                ?.map((e) => e.toString())
                .where((s) => s.isNotEmpty)
                .toList();
            fetchedPhotos[id] = (
              single: m['photoBase64'] as String?,
              list: list,
            );
          }
        }
      }

      final items = metaRows.map((row) {
        final col = CollectionModel.fromJson(row);
        if (col.photoUrl != null && col.photoUrl!.trim().isNotEmpty) {
          return col;
        }
        final cached = cachedById[col.id];
        if (cached != null && cached.allPhotos.isNotEmpty) {
          return col.copyWith(photosBase64: cached.allPhotos);
        }
        final downloaded = fetchedPhotos[col.id];
        if (downloaded != null &&
            ((downloaded.list?.isNotEmpty ?? false) ||
                (downloaded.single?.isNotEmpty ?? false))) {
          return col.copyWith(
            photoBase64: downloaded.single,
            photosBase64: downloaded.list,
          );
        }
        return col;
      }).toList();

      return CloudFetchResult(success: true, items: items);
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error incrementally fetching collections, falling back: $e');
      return fetchCollectionsWithStatus();
    }
  }

  /// Compresses and uploads a collection receipt photo to Cloudflare R2
  /// (`receipts/<id>_<ts>.jpg`, with Supabase fallback) so Postgres rows stay < 1 KB.
  Future<String?> uploadReceiptPhoto({
    required String collectionId,
    required Uint8List imageBytes,
  }) async {
    if (imageBytes.isEmpty) return null;
    final compressed = ImageCompressHelper.compressToJpegBytes(
      imageBytes,
      maxDimension: 1400,
      quality: 76,
      skipIfBelowBytes: 80000,
    );
    if (testPhotoUploader != null) {
      return testPhotoUploader!('receipt_$collectionId', compressed);
    }
    if (testR2Storage == null && !await _ensureReady()) return null;
    final safe = collectionId.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final nonce = DateTime.now().millisecondsSinceEpoch;
    final path = 'receipts/${safe}_$nonce.jpg';
    return _uploadCloudPhoto(
      storagePath: path,
      bytes: compressed,
      contentType: 'image/jpeg',
      cacheNonce: '$nonce',
      logLabel: 'Receipt photo',
    );
  }

  /// Compresses and uploads an outlet storefront photo to Cloudflare R2
  /// (`shops/<shopId>_<ts>.jpg`, with Supabase Storage fallback).
  Future<String?> uploadShopPhoto({
    required String shopId,
    required Uint8List imageBytes,
  }) async {
    if (imageBytes.isEmpty) return null;
    final compressed = ImageCompressHelper.compressToJpegBytes(
      imageBytes,
      maxDimension: 1280,
      quality: 78,
      skipIfBelowBytes: 80000,
    );
    if (testPhotoUploader != null) {
      return testPhotoUploader!('shop_$shopId', compressed);
    }
    if (testR2Storage == null && !await _ensureReady()) return null;
    final safe = shopId.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final nonce = DateTime.now().millisecondsSinceEpoch;
    final isPng = ImageCompressHelper.isPngBytes(compressed);
    final path = 'shops/${safe}_$nonce.${isPng ? 'png' : 'jpg'}';
    return _uploadCloudPhoto(
      storagePath: path,
      bytes: compressed,
      contentType: isPng ? 'image/png' : 'image/jpeg',
      cacheNonce: '$nonce',
      logLabel: 'Shop photo',
    );
  }

  Map<String, dynamic> _collectionCloudJson(CollectionModel collection) {
    final json = collection.toSupabaseJson();
    if (collection.photoUrl != null && collection.photoUrl!.trim().isNotEmpty) {
      json['photoBase64'] = null;
      json['photosBase64'] = const <String>[];
    }
    return json;
  }

  @visibleForTesting
  Map<String, dynamic> collectionCloudJsonForTest(CollectionModel collection) =>
      _collectionCloudJson(collection);

  /// Classifies a Postgres Realtime payload into a narrow table/bucket signal so
  /// routine GPS pings (`tl_*`, `att_*`, or staff lat/lng heartbeats) never
  /// trigger full-app bill/catalog re-downloads across connected clients.
  @visibleForTesting
  static String? classifyRealtimeSignal(
    String table, {
    Map<String, dynamic> newRecord = const {},
    Map<String, dynamic> oldRecord = const {},
  }) {
    if (table != 'app_users') return table;
    final id = (newRecord['id'] ?? oldRecord['id'] ?? '').toString().trim();
    final role = (newRecord['role'] ?? oldRecord['role'] ?? '')
        .toString()
        .trim();

    if (id.startsWith('tl_') || id.startsWith('att_')) {
      return null;
    }
    if (id == 'cfg_deleted_orders' ||
        id.startsWith('so_') ||
        role == 'sales_order') {
      return 'app_users:orders';
    }
    if (id.startsWith('sbill_') || role == 'sales_bill') {
      return 'app_users:sales_bills';
    }
    if (id.startsWith('pbill_') || role == 'purchase_bill') {
      return 'app_users:purchase_bills';
    }
    if (id.startsWith('disp_') || role == 'delivery_dispatch') {
      return 'app_users:dispatches';
    }
    if (id.startsWith('cnote_') ||
        id.startsWith('dnote_') ||
        role == 'credit_note' ||
        role == 'debit_note') {
      return 'app_users:notes';
    }
    if (id.startsWith('cp_') ||
        id == 'cfg_hidden_products' ||
        id == 'cfg_company_schemes' ||
        id == 'cfg_legacy_order_stock' ||
        id == 'cfg_product_schemes' ||
        id == 'cfg_force_sale_products' ||
        id == 'cfg_combo_rules' ||
        role == 'custom_product') {
      return 'app_users:products';
    }
    if (id.startsWith('ch_') || role == 'cash_handover') {
      return 'app_users:cash_handovers';
    }
    if (id.startsWith('vc_') || role == 'vehicle_collection') {
      return 'app_users:vehicle_collections';
    }
    if (id.startsWith('route_order_') || role == 'route_order') {
      return 'routes';
    }
    if (id == 'cfg_outlet_advance_deductions') {
      return 'pending_bills';
    }
    if (id.startsWith('cfg_') || role == 'app_config') {
      return 'app_users:configs';
    }
    if (id == 'config_gemini_api') {
      return null;
    }
    if (id.isNotEmpty) {
      return 'app_users:staff';
    }
    return 'app_users';
  }

  /// Single lightweight Realtime change notification channel (0 bytes on connect/reconnect,
  /// unlike `.stream()` which re-downloads full tables on every connect).
  RealtimeChannel? subscribeToLightweightChanges({
    required void Function(String table) onTableChanged,
    void Function(bool connected)? onConnectionChanged,
  }) {
    if (!isInitialized) return null;
    try {
      final channel = client.channel('db-sync-signals');
      for (final table in const [
        'routes',
        'shops',
        'pending_bills',
        'collections',
        'app_users',
      ]) {
        channel.onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: table,
          callback: (payload) {
            final signal = classifyRealtimeSignal(
              table,
              newRecord: payload.newRecord,
              oldRecord: payload.oldRecord,
            );
            if (signal != null) {
              onTableChanged(signal);
            }
          },
        );
      }
      channel.subscribe((status, [error]) {
        onConnectionChanged?.call(status == RealtimeSubscribeStatus.subscribed);
        if (status == RealtimeSubscribeStatus.subscribed) {
          _setCloudOnline(true);
        } else if (status == RealtimeSubscribeStatus.channelError ||
            status == RealtimeSubscribeStatus.timedOut ||
            status == RealtimeSubscribeStatus.closed) {
          _setCloudOnline(false);
        }
      });
      return channel;
    } catch (e) {
      debugPrint('Error subscribing to lightweight changes: $e');
      return null;
    }
  }

  Future<List<CollectionModel>> fetchCollections() async =>
      (await fetchCollectionsWithStatus()).items;

  Future<bool> saveCollection(CollectionModel collection) async {
    if (!await _ensureReady()) return false;

    try {
      await client.from('collections').upsert(_collectionCloudJson(collection));
      return true;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error saving collection to Supabase: $e');
      return false;
    }
  }

  Stream<List<CollectionModel>>? streamCollections() {
    if (!isInitialized) return null;

    try {
      return client
          .from('collections')
          .stream(primaryKey: ['id'])
          .order('collectedAt', ascending: false)
          .map(
            (rows) => rows
                .map(
                  (r) => CollectionModel.fromJson(Map<String, dynamic>.from(r)),
                )
                .toList(),
          );
    } catch (e) {
      debugPrint('Error streaming collections from Supabase: $e');
      return null;
    }
  }

  Future<bool> savePendingBillsBulk(List<PendingBillModel> bills) async {
    if (bills.isEmpty) return true;
    final prepared = <PendingBillModel>[];
    for (final b in bills) {
      prepared.add(await offloadPendingBillPhotos(b));
    }
    return _upsertChunked(
      'pending_bills',
      prepared.map((b) => b.toSupabaseJson()).toList(),
      chunkSize: 50,
      errorLabel: 'pending bills',
    );
  }

  Future<bool> saveCollectionsBulk(List<CollectionModel> collections) =>
      _upsertChunked(
        'collections',
        collections.map(_collectionCloudJson).toList(),
        errorLabel: 'collections',
      );

  Future<bool> deleteCollection(String id) async {
    if (!await _ensureReady()) {
      debugPrint('Supabase not initialized for deleting collection $id');
      return false;
    }

    try {
      final cleanId = id.trim();
      final res = await client
          .from('collections')
          .delete()
          .eq('id', cleanId)
          .select();
      debugPrint('Supabase deleteCollection successfully removed: $res');
      return true;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error deleting collection from Supabase: $e');
      return false;
    }
  }

  Future<bool> deleteCollectionsBulk(List<String> ids) => _deleteChunked(
    'collections',
    ids.map((id) => id.trim()).toList(),
    errorLabel: 'collections',
  );

  Future<bool> clearAllBillsAndCollections() async {
    if (!await _ensureReady()) {
      _setCloudOnline(false);
      return false;
    }

    try {
      await client
          .from('collections')
          .delete()
          .neq('id', '00000000-0000-0000-0000-000000000000')
          .timeout(const Duration(seconds: 15));
      await client
          .from('pending_bills')
          .delete()
          .neq('id', '00000000-0000-0000-0000-000000000000')
          .timeout(const Duration(seconds: 15));
      _setCloudOnline(true);
      debugPrint(
        'Successfully wiped all collections and pending bills from Supabase',
      );
      return true;
    } catch (e) {
      _lastError = e.toString();
      _setCloudOnline(false);
      debugPrint('Error clearing all bills and collections: $e');
      return false;
    }
  }

  /// Deletes all transactional records in Supabase (`collections`,
  /// `pending_bills`, and transactional `app_users` documents) and publishes a
  /// monotonic [resetEpoch] so stale devices clear old caches before pushing,
  /// while leaving routes, outlets, catalog/stock, users, and settings intact.
  Future<bool> clearAllTransactions({DateTime? resetEpoch}) async {
    if (!await _ensureReady()) {
      _setCloudOnline(false);
      return false;
    }

    try {
      await client
          .from('collections')
          .delete()
          .neq('id', '00000000-0000-0000-0000-000000000000')
          .timeout(const Duration(seconds: 15));
      await client
          .from('pending_bills')
          .delete()
          .neq('id', '00000000-0000-0000-0000-000000000000')
          .timeout(const Duration(seconds: 15));
      await client
          .from('app_users')
          .delete()
          .or(
            'id.like.so_%,id.like.sbill_%,id.like.pbill_%,'
            'id.like.disp_%,id.like.ch_%,id.like.vc_%,'
            'id.like.cnote_%,id.like.dnote_%,id.like.po_%',
          )
          .timeout(const Duration(seconds: 20));
      await saveDeletedOrderTombstones(const []);
      await saveDeletedPendingBillTombstones(const []);
      await saveDeletedSalesBillTombstones(const []);
      await saveDeletedPurchaseBillTombstones(const []);
      await saveTransactionResetEpoch((resetEpoch ?? DateTime.now()).toUtc());
      _setCloudOnline(true);
      debugPrint(
        'Successfully cleared all cloud bills, orders, and transactions',
      );
      return true;
    } catch (e) {
      _lastError = e.toString();
      _setCloudOnline(false);
      debugPrint('Error clearing all cloud transactions: $e');
      return false;
    }
  }

  static const List<String> nonStaffIdPrefixes = [
    'config_',
    'tl_',
    'timeline_',
    'att_',
    'route_order_',
    'so_',
    'cp_',
    'ch_',
    'vc_',
    'cfg_',
    'pbill_',
    'sbill_',
    'disp_',
    'cnote_',
    'dnote_',
    'po_',
    'ledger_',
  ];

  static const Set<String> _validStaffRoles = {
    'superadmin',
    'super_admin',
    'office',
    'salesman',
    'collection',
    'driver',
    'order',
    'order_man',
    'orderman',
    'location',
    'loc',
    'user',
  };

  /// Returns true only for genuine staff accounts stored in `app_users`,
  /// rejecting all prefixed ERP/note documents, unknown roles, and JSON blobs.
  static bool isStaffUserMap(Map<String, dynamic> row) {
    final id = (row['id'] as String? ?? '').trim();
    final lowerId = id.toLowerCase();
    if (lowerId.isEmpty || lowerId == 'config_gemini_api') return false;
    for (final prefix in nonStaffIdPrefixes) {
      if (lowerId.startsWith(prefix)) return false;
    }
    final role = (row['role'] as String? ?? '').trim().toLowerCase();
    if (role.isNotEmpty && !_validStaffRoles.contains(role)) {
      return false;
    }
    final rawPass = (row['password'] as String? ?? '').trim();
    final basePass = rawPass.split(':::').first.trim();
    if ((basePass.startsWith('{') && basePass.endsWith('}')) ||
        (basePass.startsWith('[') && basePass.endsWith(']')) ||
        basePass.startsWith('{"')) {
      return false;
    }
    final lowerName = (row['name'] as String? ?? '').trim().toLowerCase();
    if (lowerName == 'b g mart' ||
        lowerName == 'g r mart' ||
        lowerName.contains('unknown')) {
      return false;
    }
    return true;
  }

  bool _isStaffUserRow(Map<String, dynamic> row) => isStaffUserMap(row);

  // --- Users ---
  Future<CloudFetchResult<UserModel>> fetchUsersWithStatus() async {
    if (!await _ensureReady()) {
      return const CloudFetchResult(success: false, items: []);
    }

    try {
      final List<Map<String, dynamic>> data = await _fetchPaginated(
        'app_users',
        orderColumn: 'createdAt',
        ascending: true,
        filter: (q) => q
            .not('id', 'like', 'tl_%')
            .not('id', 'like', 'so_%')
            .not('id', 'like', 'cp_%')
            .not('id', 'like', 'att_%')
            .not('id', 'like', 'route_order_%')
            .not('id', 'like', 'ch_%')
            .not('id', 'like', 'vc_%')
            .not('id', 'like', 'cfg_%')
            .not('id', 'like', 'pbill_%')
            .not('id', 'like', 'sbill_%')
            .not('id', 'like', 'disp_%')
            .not('id', 'like', 'cnote_%')
            .not('id', 'like', 'dnote_%')
            .neq('id', 'config_gemini_api'),
      );
      final items = data
          .where(_isStaffUserRow)
          .map((row) => UserModel.fromJson(row))
          .toList();
      return CloudFetchResult(success: true, items: items);
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error fetching users from Supabase: $e');
      return const CloudFetchResult(success: false, items: []);
    }
  }

  Future<List<UserModel>> fetchUsers() async =>
      (await fetchUsersWithStatus()).items;

  Future<UserModel?> fetchUserById(String userId) async {
    if (!await _ensureReady()) return null;
    try {
      final row = await client
          .from('app_users')
          .select()
          .eq('id', userId)
          .maybeSingle();
      if (row == null) return null;
      final map = Map<String, dynamic>.from(row);
      if (!_isStaffUserRow(map)) return null;
      return UserModel.fromJson(map);
    } catch (e) {
      debugPrint('Error fetching user $userId from Supabase: $e');
      return null;
    }
  }

  // --- Gemini Cloud API Key Sync ---
  Future<void> syncGeminiApiKey(String apiKey) async {
    if (!await _ensureReady()) return;
    try {
      await client.from('app_users').upsert({
        'id': 'config_gemini_api',
        'phone': 'config_gemini',
        'name': 'Cloud Gemini Key',
        'role': 'office',
        'password': apiKey.trim(),
        'isActive': true,
      });
      debugPrint('Successfully synced Gemini API key to Supabase');
    } catch (e) {
      debugPrint('Error syncing Gemini API key to Supabase: $e');
    }
  }

  Future<String?> fetchGeminiApiKey() async {
    if (!await _ensureReady()) return null;
    try {
      final res = await client
          .from('app_users')
          .select('password')
          .eq('id', 'config_gemini_api')
          .maybeSingle();
      if (res != null && res['password'] != null) {
        final key = (res['password'] as String).trim();
        if (key.isNotEmpty) return key;
      }
    } catch (e) {
      debugPrint('Error fetching Gemini API key from Supabase: $e');
    }
    return null;
  }

  Future<bool> saveUser(UserModel user) async {
    if (!await _ensureReady()) return false;

    try {
      await client
          .from('app_users')
          .upsert(user.toJson())
          .timeout(const Duration(seconds: 8));
      _setCloudOnline(true);
      return true;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error saving user to Supabase: $e');
      return false;
    }
  }

  Future<bool> deleteUser(String id) async {
    if (!await _ensureReady()) return false;

    try {
      await client.from('app_users').delete().eq('id', id);
      return true;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error deleting user from Supabase: $e');
      return false;
    }
  }

  // --- Location Timeline Breadcrumbs & Live Tracking ---
  Future<bool> saveLocationTimelineEntry(LocationTimelineEntry entry) async {
    if (!await _ensureReady()) return false;

    try {
      await client.from('app_users').upsert(entry.toSupabaseUserRow());
      return true;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error saving location timeline entry to Supabase: $e');
      return false;
    }
  }

  Future<bool> saveLocationTimelineEntriesBulk(
    List<LocationTimelineEntry> entries,
  ) => _upsertChunked(
    'app_users',
    entries.map((e) => e.toSupabaseUserRow()).toList(),
    errorLabel: 'location timeline',
  );

  Future<bool> pruneOldLocationTimelineEntries([DateTime? now]) async {
    if (!await _ensureReady()) return false;

    try {
      final ref = now ?? DateTime.now();
      final startOfToday = DateTime(ref.year, ref.month, ref.day);
      await client
          .from('app_users')
          .delete()
          .like('id', 'tl_%')
          .lt('createdAt', startOfToday.toIso8601String());
      return true;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error pruning old location timeline rows: $e');
      return false;
    }
  }

  Future<List<LocationTimelineEntry>> fetchLocationTimeline({
    DateTime? date,
    String? staffName,
  }) async {
    if (!await _ensureReady()) return [];

    // Timeline only retains Today's activity; do not load yesterday/historical rows.
    final now = DateTime.now();
    if (date != null &&
        (date.year != now.year ||
            date.month != now.month ||
            date.day != now.day)) {
      return [];
    }

    try {
      final startOfToday = DateTime(now.year, now.month, now.day);
      final data = await _fetchPaginated(
        'app_users',
        orderColumn: 'createdAt',
        ascending: true,
        filter: (q) => q
            .like('id', 'tl_%')
            .gte('createdAt', startOfToday.toIso8601String()),
      );

      final entries = data
          .map((row) => LocationTimelineEntry.fromSupabaseUserRow(row))
          .whereType<LocationTimelineEntry>()
          .toList();

      return entries.where((e) {
        if (!e.isToday) return false;
        if (staffName != null &&
            staffName.isNotEmpty &&
            staffName.toLowerCase() != 'all' &&
            staffName.toLowerCase() != 'all staff') {
          final s = staffName.toLowerCase();
          final matchesStaff =
              e.staffName.toLowerCase() == s ||
              e.userId.toLowerCase() == s ||
              e.staffName.toLowerCase().contains(s) ||
              s.contains(e.staffName.toLowerCase());
          if (!matchesStaff) return false;
        }
        return true;
      }).toList();
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error fetching location timeline from Supabase: $e');
      return [];
    }
  }

  // --- Attendance Employees Cloud Sync ---
  Future<List<AttendanceEmployee>> fetchAttendanceEmployees() async {
    if (!_isInitialized) await init();
    if (!_isInitialized) return [];

    try {
      final List<dynamic> data = await client
          .from('app_users')
          .select()
          .like('id', 'att_emp_%')
          .order('createdAt', ascending: true);

      final list = <AttendanceEmployee>[];
      for (final row in data) {
        try {
          final pass = row['password'] as String? ?? '';
          if (pass.startsWith('{') && pass.endsWith('}')) {
            final json = jsonDecode(pass) as Map<String, dynamic>;
            list.add(AttendanceEmployee.fromJson(json));
          } else {
            list.add(
              AttendanceEmployee(
                id: (row['id'] as String).replaceFirst('att_emp_', ''),
                name: row['name'] as String? ?? '',
                role: row['role'] as String? ?? 'Sales & Collection',
                phone: row['phone'] as String? ?? '',
                isActive: row['isActive'] as bool? ?? true,
              ),
            );
          }
        } catch (e) {
          debugPrint('Error parsing attendance employee row: $e');
        }
      }
      return list;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error fetching attendance employees from Supabase: $e');
      return [];
    }
  }

  Future<bool> saveAttendanceEmployee(AttendanceEmployee emp) async {
    if (!_isInitialized) await init();
    if (!_isInitialized) return false;

    try {
      await client.from('app_users').upsert({
        'id': 'att_emp_${emp.id}',
        'name': emp.name,
        'role': emp.role,
        'phone': emp.phone,
        'password': jsonEncode(emp.toJson()),
        'isActive': emp.isActive,
        'createdAt':
            emp.joinedAt?.toIso8601String() ?? DateTime.now().toIso8601String(),
      });
      return true;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error saving attendance employee to Supabase: $e');
      return false;
    }
  }

  Future<bool> deleteAttendanceEmployee(String id) async {
    if (!_isInitialized) await init();
    if (!_isInitialized) return false;

    try {
      await client.from('app_users').delete().eq('id', 'att_emp_$id');
      return true;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error deleting attendance employee from Supabase: $e');
      return false;
    }
  }

  // --- Attendance Records Cloud Sync ---
  Future<List<AttendanceRecord>> fetchAttendanceRecords(
    int year,
    int month,
  ) async {
    if (!_isInitialized) await init();
    if (!_isInitialized) return [];

    try {
      final monthStr = '$year${month.toString().padLeft(2, '0')}';
      final List<dynamic> data = await client
          .from('app_users')
          .select()
          .like('id', 'att_rec_%$monthStr%');

      final list = <AttendanceRecord>[];
      for (final row in data) {
        try {
          final pass = row['password'] as String? ?? '';
          if (pass.startsWith('{') && pass.endsWith('}')) {
            final json = jsonDecode(pass) as Map<String, dynamic>;
            list.add(AttendanceRecord.fromJson(json));
          }
        } catch (_) {}
      }
      return list;
    } catch (e) {
      debugPrint('Error fetching attendance records: $e');
      return [];
    }
  }

  Future<bool> saveAttendanceRecord(AttendanceRecord record) async {
    if (!_isInitialized) await init();
    if (!_isInitialized) return false;

    try {
      await client.from('app_users').upsert({
        'id': 'att_rec_${record.id}',
        'name': record.staffName,
        'role': record.staffRole,
        'phone': record.userId,
        'password': jsonEncode(record.toJson()),
        'isActive': true,
        'createdAt': record.date.toIso8601String(),
      });
      return true;
    } catch (e) {
      debugPrint('Error saving attendance record to Supabase: $e');
      return false;
    }
  }

  // --- Attendance Monthly Adjustments / Advances Cloud Sync ---
  Future<List<SalaryMonthlyAdjustment>> fetchAttendanceAdjustments(
    int year,
    int month,
  ) async {
    if (!_isInitialized) await init();
    if (!_isInitialized) return [];

    try {
      final List<dynamic> data = await client
          .from('app_users')
          .select()
          .like('id', 'att_adj_${year}_${month}_%');

      final list = <SalaryMonthlyAdjustment>[];
      for (final row in data) {
        try {
          final pass = row['password'] as String? ?? '';
          if (pass.startsWith('{') && pass.endsWith('}')) {
            final json = jsonDecode(pass) as Map<String, dynamic>;
            list.add(SalaryMonthlyAdjustment.fromJson(json));
          }
        } catch (_) {}
      }
      return list;
    } catch (e) {
      debugPrint('Error fetching attendance adjustments: $e');
      return [];
    }
  }

  Future<bool> saveAttendanceAdjustment(SalaryMonthlyAdjustment adj) async {
    if (!_isInitialized) await init();
    if (!_isInitialized) return false;

    try {
      await client.from('app_users').upsert({
        'id': 'att_adj_${adj.year}_${adj.month}_${adj.employeeId}',
        'name': adj.employeeId,
        'role': 'advance',
        'phone': '${adj.year}-${adj.month}',
        'password': jsonEncode(adj.toJson()),
        'isActive': true,
        'createdAt':
            adj.disbursedAt?.toIso8601String() ??
            DateTime.now().toIso8601String(),
      });
      return true;
    } catch (e) {
      debugPrint('Error saving attendance adjustment to Supabase: $e');
      return false;
    }
  }

  // --- Route Outlet Order Cloud Sync ---
  Future<List<String>> fetchRouteOutletOrder(String routeId) async {
    if (!await _ensureReady()) return [];

    try {
      final res = await client
          .from('app_users')
          .select('password')
          .eq('id', 'route_order_$routeId')
          .maybeSingle();

      if (res != null && res['password'] != null) {
        final pass = res['password'] as String;
        final decoded = jsonDecode(pass);
        if (decoded is List) {
          return decoded.map((e) => e.toString()).toList();
        }
        if (decoded is Map<String, dynamic> && decoded['shopIds'] is List) {
          return (decoded['shopIds'] as List).map((e) => e.toString()).toList();
        }
      }
    } catch (e) {
      debugPrint('Error fetching route outlet order: $e');
    }
    return [];
  }

  Future<CloudFetchResult<MapEntry<String, List<String>>>>
  fetchAllRouteOutletOrdersWithStatus() async {
    if (!await _ensureReady()) {
      return const CloudFetchResult(success: false, items: []);
    }

    try {
      final data = await _fetchPaginated(
        'app_users',
        columns: 'id,phone,password',
        orderColumn: 'createdAt',
        ascending: true,
        filter: (q) => q.like('id', 'route_order_%'),
      );
      final list = <MapEntry<String, List<String>>>[];
      for (final row in data) {
        try {
          final id = (row['id'] as String? ?? '');
          final routeId = id.startsWith('route_order_')
              ? id.substring('route_order_'.length)
              : (row['phone'] as String? ?? '');
          final pass = row['password'] as String? ?? '';
          if (routeId.isEmpty || pass.isEmpty) continue;
          final decoded = jsonDecode(pass);
          if (decoded is List) {
            list.add(
              MapEntry(routeId, decoded.map((e) => e.toString()).toList()),
            );
          } else if (decoded is Map<String, dynamic> &&
              decoded['shopIds'] is List) {
            list.add(
              MapEntry(
                routeId,
                (decoded['shopIds'] as List).map((e) => e.toString()).toList(),
              ),
            );
          }
        } catch (e) {
          debugPrint('Error parsing route outlet order row: $e');
        }
      }
      return CloudFetchResult(success: true, items: list);
    } catch (e) {
      debugPrint('Error fetching route outlet orders from Supabase: $e');
      return const CloudFetchResult(success: false, items: []);
    }
  }

  Future<bool> saveRouteOutletOrder(
    String routeId,
    List<String> shopIds,
  ) async {
    if (!await _ensureReady()) return false;

    try {
      await client.from('app_users').upsert({
        'id': 'route_order_$routeId',
        'name': 'Route Order $routeId',
        'role': 'route_order',
        'phone': routeId,
        'password': jsonEncode(shopIds),
        'isActive': true,
        'createdAt': DateTime.now().toIso8601String(),
      });
      return true;
    } catch (e) {
      debugPrint('Error saving route outlet order to Supabase: $e');
      return false;
    }
  }

  // --- Sales Orders Cloud Sync (Stored in app_users with prefix so_) ---
  Future<CloudFetchResult<SalesOrderModel>> fetchSalesOrdersWithStatus() async {
    if (!await _ensureReady()) {
      return const CloudFetchResult(success: false, items: []);
    }

    try {
      final data = await _fetchPaginated(
        'app_users',
        columns: 'id,password',
        orderColumn: 'createdAt',
        ascending: false,
        filter: (q) => q.like('id', 'so_%'),
      );

      final list = <SalesOrderModel>[];
      for (final row in data) {
        try {
          final pass = row['password'] as String? ?? '';
          if (pass.startsWith('{') && pass.endsWith('}')) {
            final json = jsonDecode(pass) as Map<String, dynamic>;
            list.add(SalesOrderModel.fromJson(json));
          }
        } catch (e) {
          debugPrint('Error parsing sales order row: $e');
        }
      }
      return CloudFetchResult(success: true, items: list);
    } catch (e) {
      debugPrint('Error fetching sales orders from Supabase: $e');
      return const CloudFetchResult(success: false, items: []);
    }
  }

  Future<List<SalesOrderModel>> fetchSalesOrders() async =>
      (await fetchSalesOrdersWithStatus()).items;

  Map<String, dynamic> _salesOrderRow(SalesOrderModel order) {
    final compactOrder = order.copyWith(
      items: order.items.map((i) => i.withoutPhotoBase64()).toList(),
      updatedAt: order.updatedAt,
    );
    return {
      'id': 'so_${order.id}',
      'name': order.shopName,
      'role': 'sales_order',
      'phone': order.salesmanName,
      'password': jsonEncode(compactOrder.toJson()),
      'isActive': true,
      'createdAt': order.orderDate.toIso8601String(),
    };
  }

  @visibleForTesting
  Map<String, dynamic> salesOrderRowForTest(SalesOrderModel order) =>
      _salesOrderRow(order);

  Future<bool> saveSalesOrder(SalesOrderModel order) async {
    if (!await _ensureReady()) {
      _setCloudOnline(false);
      return false;
    }

    try {
      await client.from('app_users').upsert(_salesOrderRow(order));
      _setCloudOnline(true);
      return true;
    } catch (e) {
      _lastError = e.toString();
      _setCloudOnline(false);
      debugPrint('Error saving sales order to Supabase: $e');
      return false;
    }
  }

  Future<bool> saveSalesOrdersBulk(List<SalesOrderModel> orders) =>
      _upsertChunked(
        'app_users',
        orders.map(_salesOrderRow).toList(),
        errorLabel: 'sales orders',
      );

  Future<bool> deleteSalesOrder(String orderId) async {
    if (!await _ensureReady()) return false;

    final cleanId = orderId.trim();
    if (cleanId.isEmpty) return true;
    try {
      await client
          .from('app_users')
          .delete()
          .inFilter('id', ['so_$cleanId', cleanId])
          .select('id');
      return true;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error deleting sales order from Supabase: $e');
      return false;
    }
  }

  Future<bool> deleteSalesOrdersBulk(List<String> orderIds) {
    final targetIds = <String>{
      for (final raw in orderIds)
        if (raw.trim().isNotEmpty) ...['so_${raw.trim()}', raw.trim()],
    }.toList();
    return _deleteChunked('app_users', targetIds, errorLabel: 'sales orders');
  }

  /// Cross-device tombstone list so deleted sales orders cannot be resurrected by
  /// another device or offline cache. Capped to recent 500 IDs.
  Future<CloudFetchResult<String>> fetchDeletedOrderTombstonesWithStatus() =>
      fetchStringListConfigWithStatus('cfg_deleted_orders');

  Future<bool> saveDeletedOrderTombstones(List<String> orderIds) {
    final bounded = orderIds.length > 500
        ? orderIds.sublist(orderIds.length - 500)
        : orderIds;
    return saveStringListConfig(
      'cfg_deleted_orders',
      'Deleted Sales Orders Tombstones',
      bounded,
    );
  }

  // --- Custom Products Master Cloud Sync (Stored in app_users with prefix cp_) ---
  String _productStoragePath(String productId, {bool isPng = false}) {
    final safe = productId.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return 'products/$safe.${isPng ? 'png' : 'jpg'}';
  }

  /// Checks whether Cloudflare R2 (`purva-photos`) or Supabase Storage fallback
  /// is ready for product & bill image uploads.
  Future<bool> checkProductImagesBucketReady({
    bool forceRefresh = false,
  }) async {
    if (testBucketReady != null) return testBucketReady!;
    if (testR2Storage != null) {
      return testR2Storage!.checkReady(forceRefresh: forceRefresh);
    }
    if (!forceRefresh && _cachedBucketReady == true) return true;
    if (_isTestEnvironment) return false;
    if (await _r2.checkReady(forceRefresh: forceRefresh)) {
      _cachedBucketReady = true;
      return true;
    }
    if (!await _ensureReady()) return false;
    try {
      await client.storage.getBucket(productImagesBucket);
      _cachedBucketReady = true;
      return true;
    } catch (_) {
      // If `storage.buckets` select policy isn't set, test read access on objects list:
      // `uploadProductPhoto` also handles actual upload attempt cleanly.
      try {
        await client.storage.from(productImagesBucket).list(path: 'products');
        // Distinguish real bucket vs generic empty list by probing getBucket result above
        _cachedBucketReady = false;
        return false;
      } catch (_) {
        _cachedBucketReady = false;
        return false;
      }
    }
  }

  /// Compresses and uploads a product photo to Cloudflare R2 (`products/<id>`),
  /// with Supabase Storage fallback, so the database & localStorage stay < 1 KB.
  /// Returns `null` cleanly if offline.
  Future<String?> uploadProductPhoto({
    required String productId,
    required Uint8List imageBytes,
  }) async {
    if (imageBytes.isEmpty) return null;
    final compressed = ImageCompressHelper.compressProductPhotoBytes(
      imageBytes,
    );
    final isPng = ImageCompressHelper.isPngBytes(compressed);

    if (testPhotoUploader != null) {
      return testPhotoUploader!(productId, compressed);
    }
    if (testR2Storage == null && !await _ensureReady()) return null;

    final path = _productStoragePath(productId, isPng: isPng);
    return _uploadCloudPhoto(
      storagePath: path,
      bytes: compressed,
      contentType: isPng ? 'image/png' : 'image/jpeg',
      cacheNonce: '${DateTime.now().millisecondsSinceEpoch}',
      logLabel: 'Product photo',
    );
  }

  /// Removes a product's stored photo file from Cloudflare R2 (and Supabase Storage if present).
  Future<void> deleteProductPhoto(String productId) async {
    testPhotoDeleter?.call(productId);
    final jpgPath = _productStoragePath(productId);
    final pngPath = _productStoragePath(productId, isPng: true);
    if (testR2Storage != null || !_isTestEnvironment) {
      await _r2.deleteObject(jpgPath);
      await _r2.deleteObject(pngPath);
    }
    if (!await _ensureReady()) return;
    try {
      await client.storage.from(productImagesBucket).remove([jpgPath, pngPath]);
    } catch (_) {}
  }

  CatalogProduct _compactProductForCloudRow(CatalogProduct product) {
    // Strip redundant base64 once a cloud photoUrl is stored
    if (product.photoUrl != null && product.photoUrl!.trim().isNotEmpty) {
      return product.photoBase64 != null
          ? product.copyWith(clearPhotoBase64: true)
          : product;
    }
    // Re-compress oversized inline base64 fallback so Postgres rows stay small
    if (product.photoBase64 != null && product.photoBase64!.length > 90000) {
      final raw = ImageCompressHelper.safeBase64Decode(product.photoBase64);
      if (raw != null) {
        return product.copyWith(
          photoBase64: ImageCompressHelper.compressProductPhotoBase64(raw),
        );
      }
    }
    return product;
  }

  Future<CloudFetchResult<CatalogProduct>>
  fetchCustomProductsWithStatus() async {
    if (!await _ensureReady()) {
      return const CloudFetchResult(success: false, items: []);
    }

    try {
      final data = await _fetchPaginated(
        'app_users',
        columns: 'id,password',
        orderColumn: 'createdAt',
        ascending: true,
        filter: (q) => q.like('id', 'cp_%'),
      );

      final list = <CatalogProduct>[];
      for (final row in data) {
        try {
          final pass = row['password'] as String? ?? '';
          if (pass.startsWith('{') && pass.endsWith('}')) {
            final json = jsonDecode(pass) as Map<String, dynamic>;
            list.add(CatalogProduct.fromJson(json));
          }
        } catch (e) {
          debugPrint('Error parsing custom product row: $e');
        }
      }
      return CloudFetchResult(success: true, items: list);
    } catch (e) {
      debugPrint('Error fetching custom products from Supabase: $e');
      return const CloudFetchResult(success: false, items: []);
    }
  }

  Future<List<CatalogProduct>> fetchCustomProducts() async =>
      (await fetchCustomProductsWithStatus()).items;

  Map<String, dynamic> _customProductRow(CatalogProduct product) {
    final compact = _compactProductForCloudRow(product);
    return {
      'id': 'cp_${compact.id}',
      'name': compact.name,
      'role': 'custom_product',
      'phone': compact.company,
      'password': jsonEncode(compact.toJson()),
      'isActive': true,
      'createdAt': DateTime.now().toIso8601String(),
    };
  }

  Future<bool> saveCustomProduct(CatalogProduct product) async {
    if (!await _ensureReady()) return false;

    try {
      final row = _customProductRow(product);
      final incomingMap = Map<String, dynamic>.from(
        jsonDecode(row['password'] as String) as Map,
      );
      final pendingRemoved = await InventorySyncService.pendingRemovedVariants(
        product.id,
      );
      if (pendingRemoved.isNotEmpty) {
        incomingMap[InventorySyncService.removedVariantsMetaKey] =
            pendingRemoved.toList();
      }
      final saved = await InventorySyncService.push(
        incoming: incomingMap,
        read: () async {
          final found = await client
              .from('app_users')
              .select('password')
              .eq('id', row['id'])
              .maybeSingle()
              .timeout(const Duration(seconds: 12));
          return found?['password'] as String?;
        },
        compareAndSwap: (expected, replacement) async {
          if (expected == null) {
            try {
              await client
                  .from('app_users')
                  .insert({...row, 'password': replacement})
                  .timeout(const Duration(seconds: 12));
              return true;
            } on PostgrestException catch (e) {
              if (e.code == '23505') return false;
              rethrow;
            }
          }
          final changed = await client
              .from('app_users')
              .update({...row, 'password': replacement})
              .eq('id', row['id'])
              .eq('password', expected)
              .select('id')
              .timeout(const Duration(seconds: 12));
          return changed.isNotEmpty;
        },
      );
      await InventorySyncService.clearRemovedVariants(product.id);
      _stockAcknowledgements[product.id] = CatalogProduct.fromJson(saved);
      return true;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error saving custom product to Supabase: $e');
      return false;
    }
  }

  Future<bool> saveCustomProductsBulk(List<CatalogProduct> products) async {
    if (products.isEmpty) return true;
    var success = true;
    const batchSize = 6;
    for (var i = 0; i < products.length; i += batchSize) {
      final slice = products.skip(i).take(batchSize).toList();
      final results = await Future.wait(slice.map(saveCustomProduct));
      if (results.any((ok) => !ok)) success = false;
    }
    return success;
  }

  Future<bool> deleteCustomProduct(String productId) async {
    if (!await _ensureReady()) return false;

    try {
      await client
          .from('app_users')
          .delete()
          .eq('id', 'cp_$productId')
          .timeout(const Duration(seconds: 10));
      if (_isTestEnvironment) {
        await deleteProductPhoto(productId);
      } else {
        unawaited(deleteProductPhoto(productId));
      }
      return true;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error deleting custom product from Supabase: $e');
      return false;
    }
  }

  Future<bool> deleteCustomProductsBulk(List<String> productIds) async {
    final ok = await _deleteChunked(
      'app_users',
      productIds.map((id) => 'cp_$id').toList(),
      errorLabel: 'custom products',
    );
    if (ok) {
      if (_isTestEnvironment) {
        for (final id in productIds) {
          await deleteProductPhoto(id);
        }
      } else {
        unawaited(Future.wait(productIds.map(deleteProductPhoto)));
      }
    }
    return ok;
  }

  // --- Cash Handovers Cloud Sync (Stored in app_users with prefix ch_) ---
  Future<CloudFetchResult<CashHandoverModel>>
  fetchCashHandoversWithStatus() async {
    if (!await _ensureReady()) {
      return const CloudFetchResult(success: false, items: []);
    }

    try {
      final data = await _fetchPaginated(
        'app_users',
        columns: 'id,password',
        orderColumn: 'createdAt',
        ascending: false,
        filter: (q) => q.like('id', 'ch_%'),
      );
      final list = <CashHandoverModel>[];
      for (final row in data) {
        try {
          final pass = row['password'] as String? ?? '';
          if (pass.startsWith('{') && pass.endsWith('}')) {
            list.add(
              CashHandoverModel.fromJson(
                jsonDecode(pass) as Map<String, dynamic>,
              ),
            );
          }
        } catch (e) {
          debugPrint('Error parsing cash handover row: $e');
        }
      }
      return CloudFetchResult(success: true, items: list);
    } catch (e) {
      debugPrint('Error fetching cash handovers from Supabase: $e');
      return const CloudFetchResult(success: false, items: []);
    }
  }

  Map<String, dynamic> _cashHandoverRow(CashHandoverModel h) => {
    'id': 'ch_${h.id}',
    'name': '${h.businessName} | ${h.date.toIso8601String().substring(0, 10)}',
    'role': 'cash_handover',
    'phone': 'ch_${h.id}',
    'password': jsonEncode(h.toJson()),
    'isActive': true,
    'createdAt': h.createdAt.toIso8601String(),
  };

  Future<bool> saveCashHandover(CashHandoverModel h) async {
    if (!await _ensureReady()) return false;
    try {
      await client.from('app_users').upsert(_cashHandoverRow(h));
      return true;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error saving cash handover to Supabase: $e');
      return false;
    }
  }

  Future<bool> saveCashHandoversBulk(List<CashHandoverModel> list) =>
      _upsertChunked(
        'app_users',
        list.map(_cashHandoverRow).toList(),
        errorLabel: 'cash handovers',
      );

  Future<bool> deleteCashHandover(String id) async {
    if (!await _ensureReady()) return false;
    try {
      await client.from('app_users').delete().eq('id', 'ch_$id');
      return true;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error deleting cash handover from Supabase: $e');
      return false;
    }
  }

  Future<bool> deleteCashHandoversBulk(List<String> ids) => _deleteChunked(
    'app_users',
    ids.map((id) => 'ch_$id').toList(),
    errorLabel: 'cash handovers',
  );

  // --- Vehicle Collections Cloud Sync (Stored in app_users with prefix vc_) ---
  Future<CloudFetchResult<VehicleCollectionModel>>
  fetchVehicleCollectionsWithStatus() async {
    if (!await _ensureReady()) {
      return const CloudFetchResult(success: false, items: []);
    }

    try {
      final data = await _fetchPaginated(
        'app_users',
        columns: 'id,password',
        orderColumn: 'createdAt',
        ascending: false,
        filter: (q) => q.like('id', 'vc_%'),
      );
      final list = <VehicleCollectionModel>[];
      for (final row in data) {
        try {
          final pass = row['password'] as String? ?? '';
          if (pass.startsWith('{') && pass.endsWith('}')) {
            list.add(
              VehicleCollectionModel.fromJson(
                jsonDecode(pass) as Map<String, dynamic>,
              ),
            );
          }
        } catch (e) {
          debugPrint('Error parsing vehicle collection row: $e');
        }
      }
      return CloudFetchResult(success: true, items: list);
    } catch (e) {
      debugPrint('Error fetching vehicle collections from Supabase: $e');
      return const CloudFetchResult(success: false, items: []);
    }
  }

  Map<String, dynamic> _vehicleCollectionRow(VehicleCollectionModel vc) => {
    'id': 'vc_${vc.id}',
    'name': '${vc.vehicleNo} | ${vc.employeeName}',
    'role': 'vehicle_collection',
    'phone': 'vc_${vc.id}',
    'password': jsonEncode(vc.toJson()),
    'isActive': true,
    'createdAt': vc.createdAt.toIso8601String(),
  };

  Future<bool> saveVehicleCollection(VehicleCollectionModel vc) async {
    if (!await _ensureReady()) return false;
    try {
      await client.from('app_users').upsert(_vehicleCollectionRow(vc));
      return true;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error saving vehicle collection to Supabase: $e');
      return false;
    }
  }

  Future<bool> saveVehicleCollectionsBulk(List<VehicleCollectionModel> list) =>
      _upsertChunked(
        'app_users',
        list.map(_vehicleCollectionRow).toList(),
        errorLabel: 'vehicle collections',
      );

  Future<bool> deleteVehicleCollection(String id) async {
    if (!await _ensureReady()) return false;
    try {
      await client.from('app_users').delete().eq('id', 'vc_$id');
      return true;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('Error deleting vehicle collection from Supabase: $e');
      return false;
    }
  }

  Future<bool> deleteVehicleCollectionsBulk(List<String> ids) => _deleteChunked(
    'app_users',
    ids.map((id) => 'vc_$id').toList(),
    errorLabel: 'vehicle collections',
  );

  // --- Shared App Fleet Config (Vehicles & Employees) Sync ---
  Future<CloudFetchResult<String>> fetchStringListConfigWithStatus(
    String configId,
  ) async {
    if (!await _ensureReady()) {
      return const CloudFetchResult(success: false, items: []);
    }
    try {
      final res = await client
          .from('app_users')
          .select('password')
          .eq('id', configId)
          .maybeSingle();
      if (res == null || res['password'] == null) {
        return const CloudFetchResult(success: true, items: []);
      }
      final pass = res['password'] as String;
      final decoded = jsonDecode(pass);
      if (decoded is List) {
        return CloudFetchResult(
          success: true,
          items: decoded.map((e) => e.toString()).toList(),
        );
      }
      if (decoded is Map<String, dynamic> && decoded['items'] is List) {
        return CloudFetchResult(
          success: true,
          items: (decoded['items'] as List).map((e) => e.toString()).toList(),
        );
      }
      return const CloudFetchResult(success: true, items: []);
    } catch (e) {
      debugPrint('Error fetching config $configId from Supabase: $e');
      return const CloudFetchResult(success: false, items: []);
    }
  }

  Future<bool> saveStringListConfig(
    String configId,
    String displayName,
    List<String> items,
  ) async {
    if (!await _ensureReady()) return false;
    try {
      await client.from('app_users').upsert({
        'id': configId,
        'name': displayName,
        'role': 'app_config',
        'phone': configId,
        'password': jsonEncode({
          'items': items,
          'updatedAt': DateTime.now().toUtc().toIso8601String(),
        }),
        'isActive': true,
        'createdAt': DateTime.now().toIso8601String(),
      });
      return true;
    } catch (e) {
      debugPrint('Error saving config $configId to Supabase: $e');
      return false;
    }
  }

  Future<CloudFetchResult<String>> fetchManagedVehiclesWithStatus() =>
      fetchStringListConfigWithStatus('cfg_vehicles');

  Future<bool> saveManagedVehicles(List<String> vehicles) =>
      saveStringListConfig('cfg_vehicles', 'Managed Vehicles', vehicles);

  Future<CloudFetchResult<String>> fetchManagedEmployeesWithStatus() =>
      fetchStringListConfigWithStatus('cfg_employees');

  Future<bool> saveManagedEmployees(List<String> employees) =>
      saveStringListConfig('cfg_employees', 'Managed Employees', employees);

  Future<CloudFetchResult<String>> fetchHiddenProductIdsWithStatus() =>
      fetchStringListConfigWithStatus('cfg_hidden_products');

  Future<bool> saveHiddenProductIds(List<String> productIds) =>
      saveStringListConfig(
        'cfg_hidden_products',
        'Hidden Catalog Products',
        productIds,
      );

  Future<CloudFetchResult<Map<String, double>>>
  fetchCompanySchemesWithStatus() async {
    final res = await fetchStringListConfigWithStatus('cfg_company_schemes');
    if (!res.success) {
      return const CloudFetchResult(success: false, items: []);
    }
    final map = <String, double>{};
    if (res.items.isNotEmpty) {
      try {
        final decoded = jsonDecode(res.items.first);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final val = (entry.value as num?)?.toDouble() ?? 0.0;
            if (val > 0) map[entry.key.toString()] = val;
          }
        }
      } catch (_) {}
    }
    return CloudFetchResult(success: true, items: [map]);
  }

  Future<bool> saveCompanySchemes(Map<String, double> schemes) =>
      saveStringListConfig(
        'cfg_company_schemes',
        'Company Default Scheme Percents',
        [jsonEncode(schemes)],
      );

  Future<CloudFetchResult<Map<String, double>>>
  fetchLegacyOrderStockWithStatus() async {
    final res = await fetchStringListConfigWithStatus('cfg_legacy_order_stock');
    if (!res.success) {
      return const CloudFetchResult(success: false, items: []);
    }
    final map = <String, double>{};
    if (res.items.isNotEmpty) {
      try {
        final decoded = jsonDecode(res.items.first);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final val = (entry.value as num?)?.toDouble() ?? 0.0;
            if (val > 0.0001) map[entry.key.toString()] = val;
          }
        }
      } catch (_) {}
    }
    return CloudFetchResult(success: true, items: [map]);
  }

  Future<bool> saveLegacyOrderStock(Map<String, double> stocks) {
    final clean = {
      for (final entry in stocks.entries)
        if (entry.value > 0.0001) entry.key: entry.value,
    };
    return saveStringListConfig(
      'cfg_legacy_order_stock',
      'Legacy Order Allocation Stock',
      [jsonEncode(clean)],
    );
  }

  Future<CloudFetchResult<ProductSchemeRule>>
  fetchProductSchemesWithStatus() async {
    final res = await fetchStringListConfigWithStatus('cfg_product_schemes');
    if (!res.success) {
      return const CloudFetchResult(success: false, items: []);
    }
    final items = <ProductSchemeRule>[];
    for (final raw in res.items) {
      try {
        final r = ProductSchemeRule.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
        if (r.productId.trim().isNotEmpty && r.percent > 0) {
          items.add(r);
        }
      } catch (_) {}
    }
    return CloudFetchResult(success: true, items: items);
  }

  Future<bool> saveProductSchemes(List<ProductSchemeRule> rules) =>
      saveStringListConfig(
        'cfg_product_schemes',
        'Per-Product Design Scheme Percents',
        rules.map((r) => jsonEncode(r.toJson())).toList(),
      );

  Future<CloudFetchResult<ForceSaleRule>> fetchForceSaleRulesWithStatus() async {
    final res = await fetchStringListConfigWithStatus(
      'cfg_force_sale_products',
    );
    if (!res.success) {
      return const CloudFetchResult(success: false, items: []);
    }
    final items = <ForceSaleRule>[];
    for (final raw in res.items) {
      try {
        final r = ForceSaleRule.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
        if (r.productId.trim().isNotEmpty) {
          items.add(r);
        }
      } catch (_) {}
    }
    return CloudFetchResult(success: true, items: items);
  }

  Future<bool> saveForceSaleRules(List<ForceSaleRule> rules) =>
      saveStringListConfig(
        'cfg_force_sale_products',
        'Force Sale Products and Periods',
        rules.map((r) => jsonEncode(r.toJson())).toList(),
      );

  Future<CloudFetchResult<ErpSettings>> fetchErpSettingsWithStatus() async {
    final res = await fetchStringListConfigWithStatus('cfg_erp_settings');
    if (!res.success) {
      return const CloudFetchResult(success: false, items: []);
    }
    for (final raw in res.items) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return CloudFetchResult(
            success: true,
            items: [ErpSettings.fromJson(Map<String, dynamic>.from(decoded))],
          );
        }
      } catch (_) {}
    }
    return const CloudFetchResult(success: true, items: []);
  }

  Future<bool> saveErpSettings(ErpSettings settings) => saveStringListConfig(
    'cfg_erp_settings',
    'ERP Company Configuration and Invoice Series',
    [jsonEncode(settings.toJson())],
  );

  Future<CloudFetchResult<ParentChildComboRule>>
  fetchComboRulesWithStatus() async {
    final res = await fetchStringListConfigWithStatus('cfg_combo_rules');
    if (!res.success) {
      return const CloudFetchResult(success: false, items: []);
    }
    final items = <ParentChildComboRule>[];
    for (final raw in res.items) {
      try {
        final r = ParentChildComboRule.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
        if (r.id.trim().isNotEmpty && r.parentProductId.trim().isNotEmpty) {
          items.add(r);
        }
      } catch (_) {}
    }
    return CloudFetchResult(success: true, items: items);
  }

  Future<bool> saveComboRules(List<ParentChildComboRule> rules) =>
      saveStringListConfig(
        'cfg_combo_rules',
        'Parent Child Combo Product Rules',
        rules.map((r) => jsonEncode(r.toJson())).toList(),
      );

  Future<CloudFetchResult<OutletAdvanceDeduction>>
  fetchOutletAdvanceDeductionsWithStatus() async {
    final res = await fetchStringListConfigWithStatus(
      'cfg_outlet_advance_deductions',
    );
    if (!res.success) {
      return const CloudFetchResult(success: false, items: []);
    }
    final items = <OutletAdvanceDeduction>[];
    for (final raw in res.items) {
      try {
        final d = OutletAdvanceDeduction.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
        if (d.id.trim().isNotEmpty && d.shopId.trim().isNotEmpty) {
          items.add(d);
        }
      } catch (_) {}
    }
    return CloudFetchResult(success: true, items: items);
  }

  Future<bool> saveOutletAdvanceDeductions(
    List<OutletAdvanceDeduction> list,
  ) => saveStringListConfig(
    'cfg_outlet_advance_deductions',
    'Outlet Advance Auto Deductions',
    list.map((d) => jsonEncode(d.toJson())).toList(),
  );

  Future<CloudFetchResult<PurchasePartyModel>>
  fetchPurchasePartiesWithStatus() async {
    final res = await fetchStringListConfigWithStatus('cfg_purchase_parties');
    if (!res.success) {
      return const CloudFetchResult(success: false, items: []);
    }
    final items = <PurchasePartyModel>[];
    for (final raw in res.items) {
      try {
        final p = PurchasePartyModel.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
        if (p.name.trim().isNotEmpty) items.add(p);
      } catch (_) {}
    }
    return CloudFetchResult(success: true, items: items);
  }

  Future<bool> savePurchaseParties(List<PurchasePartyModel> parties) =>
      saveStringListConfig(
        'cfg_purchase_parties',
        'Purchase Suppliers',
        parties.map((p) => jsonEncode(p.toJson())).toList(),
      );

  Future<CloudFetchResult<TallyLedgerModel>>
  fetchTallyLedgersWithStatus() async {
    final res = await fetchStringListConfigWithStatus('cfg_tally_ledgers');
    if (!res.success) {
      return const CloudFetchResult(success: false, items: []);
    }
    final items = <TallyLedgerModel>[];
    for (final raw in res.items) {
      try {
        final l = TallyLedgerModel.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
        if (l.name.trim().isNotEmpty) items.add(l);
      } catch (_) {}
    }
    return CloudFetchResult(success: true, items: items);
  }

  Future<bool> saveTallyLedgers(List<TallyLedgerModel> ledgers) =>
      saveStringListConfig(
        'cfg_tally_ledgers',
        'Accounting Ledgers',
        ledgers.map((l) => jsonEncode(l.toJson())).toList(),
      );

  Future<CloudFetchResult<Map<String, Map<String, dynamic>>>>
  fetchOutletTaxDetailsWithStatus() async {
    final res = await fetchStringListConfigWithStatus('cfg_outlet_tax_details');
    if (!res.success) {
      return const CloudFetchResult(success: false, items: []);
    }
    final map = <String, Map<String, dynamic>>{};
    if (res.items.isNotEmpty) {
      try {
        final decoded = jsonDecode(res.items.first);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            if (entry.key is String && entry.value is Map) {
              map[entry.key as String] = Map<String, dynamic>.from(
                entry.value as Map,
              );
            }
          }
        }
      } catch (_) {}
    }
    return CloudFetchResult(success: true, items: [map]);
  }

  Future<bool> saveOutletTaxDetails(
    Map<String, Map<String, dynamic>> details,
  ) => saveStringListConfig(
    'cfg_outlet_tax_details',
    'Outlet GST and PAN Details',
    [jsonEncode(details)],
  );

  Future<CloudFetchResult<Map<String, dynamic>>>
  fetchPurchaseAiItemMappingsWithStatus() async {
    final res = await fetchStringListConfigWithStatus(
      'cfg_purchase_ai_item_mappings',
    );
    if (!res.success) {
      return const CloudFetchResult(success: false, items: []);
    }
    final map = <String, dynamic>{};
    if (res.items.isNotEmpty) {
      try {
        final decoded = jsonDecode(res.items.first);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            if (entry.key is String && entry.value is Map) {
              map[entry.key as String] = Map<String, dynamic>.from(
                entry.value as Map,
              );
            }
          }
        }
      } catch (_) {}
    }
    return CloudFetchResult(success: true, items: [map]);
  }

  Future<bool> savePurchaseAiItemMappings(Map<String, dynamic> mappings) =>
      saveStringListConfig(
        'cfg_purchase_ai_item_mappings',
        'Purchase Bill AI Item Choices',
        [jsonEncode(mappings)],
      );

  @visibleForTesting
  Future<String> Function(String firm, String billId, String suggested)?
  testInvoiceNumberClaimer;

  String _invoiceClaimPrefix(String firm) =>
      'cfg_invoice_claim_${ErpSettings.defaults.seriesKeyForFirm(firm)}_';

  /// Deliberately persists outside the local transaction: a reserved number
  /// stays used even if the bill save fails, is cancelled, or is deleted.
  Future<bool> _claimInvoice(String firm, String billId, String number) async {
    final id =
        '${_invoiceClaimPrefix(firm)}${base64Url.encode(utf8.encode(number.trim().toUpperCase()))}';
    try {
      await client
          .from('app_users')
          .insert({
            'id': id,
            'name': billId,
            'phone': number,
            'role': 'app_config',
            'password': jsonEncode({
              'firm': firm,
              'billId': billId,
              'number': number,
            }),
            'isActive': true,
            'createdAt': DateTime.now().toUtc().toIso8601String(),
          })
          .timeout(const Duration(seconds: 15));
      return true;
    } on PostgrestException catch (error) {
      if (error.code != '23505') rethrow;
      final row = await client
          .from('app_users')
          .select('name')
          .eq('id', id)
          .maybeSingle();
      return row?['name'] == billId;
    }
  }

  Future<void> retainSalesInvoiceNumber(
    String firm,
    String billId,
    String number,
  ) async {
    if (_isTestEnvironment) return;
    if (!_isInitialized) await init();
    if (!_isInitialized) {
      throw StateError('Connect to the internet to protect this invoice number before deleting or cancelling.');
    }
    // A claim owned by an earlier record also permanently protects this number.
    await _claimInvoice(firm, billId, number);
  }

  Future<String> claimSalesInvoiceNumber({
    required String firm,
    required String billId,
    required String suggested,
    required InvoiceSeriesConfig localSeries,
    required Iterable<String> localNumbers,
  }) async {
    if (testInvoiceNumberClaimer != null) {
      return testInvoiceNumberClaimer!(firm, billId, suggested);
    }
    if (_isTestEnvironment) return suggested;
    try {
      if (!_isInitialized) await init();
      if (!_isInitialized) throw StateError('No connection');
      final key = ErpSettings.defaults.seriesKeyForFirm(firm);
      final rows = await _fetchPaginated(
        'app_users',
        columns: 'id,name,phone,password',
        filter: (q) => q.or(
          'id.like.sbill_%,id.like.${_invoiceClaimPrefix(firm)}%,id.eq.cfg_erp_settings',
        ),
      );
      final used = <String>[...localNumbers];
      var series = localSeries;
      for (final row in rows) {
        final id = row['id'] as String;
        if (id.startsWith(_invoiceClaimPrefix(firm))) {
          if (row['name'] == billId) return row['phone'] as String;
          used.add(row['phone'] as String);
        } else if (id == 'cfg_erp_settings') {
          final config = jsonDecode(row['password'] as String);
          final entries = config is List ? config : config['items'] as List;
          if (entries.isNotEmpty) {
            series = ErpSettings.fromJson(
              jsonDecode(entries.first as String),
            ).seriesFor(firm);
          }
        } else {
          final bill = SalesBillModel.fromJson(
            jsonDecode(row['password'] as String),
          );
          if (ErpSettings.defaults.seriesKeyForFirm(bill.firm) == key) {
            used.add(bill.billNumber);
          }
        }
      }
      final pending = await _fetchPaginated(
        'pending_bills',
        columns: 'billNumber,businessName',
      );
      for (final row in pending) {
        if (ErpSettings.defaults.seriesKeyForFirm(
              row['businessName'] as String? ?? '',
            ) ==
            key) {
          used.add(row['billNumber'] as String? ?? '');
        }
      }
      return await InvoiceNumberAllocator.allocate(
        series: series,
        date: DateTime.now(),
        usedNumbers: used,
        tryClaim: (number) => _claimInvoice(firm, billId, number),
      );
    } catch (error) {
      throw StateError(
        'Could not reserve an invoice number. Keep this form open, check the internet, and save again. No new bill was saved.',
      );
    }
  }

  // --- Laptop Office ERP: Purchase Bills (pbill_), Sales Bills (sbill_), Delivery Dispatches (disp_) ---
  Future<CloudFetchResult<T>> _fetchAppUsersJsonEntities<T>({
    required String prefix,
    required T Function(Map<String, dynamic>) fromJson,
    required String errorLabel,
  }) async {
    if (_isTestEnvironment || !await _ensureReady()) {
      return const CloudFetchResult(success: false, items: []);
    }
    try {
      final data = await _fetchPaginated(
        'app_users',
        columns: 'id,password',
        orderColumn: 'createdAt',
        ascending: false,
        filter: (q) => q.like('id', '$prefix%'),
      );
      final list = <T>[];
      for (final row in data) {
        try {
          final pass = row['password'] as String? ?? '';
          if (pass.startsWith('{') && pass.endsWith('}')) {
            list.add(fromJson(jsonDecode(pass) as Map<String, dynamic>));
          }
        } catch (e) {
          debugPrint('Error parsing $errorLabel row: $e');
        }
      }
      return CloudFetchResult(success: true, items: list);
    } catch (e) {
      debugPrint('Error fetching $errorLabel from Supabase: $e');
      return const CloudFetchResult(success: false, items: []);
    }
  }

  Future<CloudFetchResult<PurchaseBillModel>> fetchPurchaseBillsWithStatus() =>
      _fetchAppUsersJsonEntities(
        prefix: 'pbill_',
        fromJson: PurchaseBillModel.fromJson,
        errorLabel: 'purchase bills',
      );

  Future<bool> savePurchaseBillsBulk(List<PurchaseBillModel> bills) {
    if (_isTestEnvironment) return Future.value(false);
    return _upsertChunked(
      'app_users',
      bills.map((b) => b.toSupabaseRow()).toList(),
      errorLabel: 'purchase bills',
    );
  }

  Future<bool> deletePurchaseBillsBulk(List<String> ids) {
    if (_isTestEnvironment) return Future.value(false);
    return _deleteChunked(
      'app_users',
      ids.map((id) => 'pbill_$id').toList(),
      errorLabel: 'purchase bills',
    );
  }

  Future<CloudFetchResult<SalesBillModel>> fetchSalesBillsWithStatus() =>
      _fetchAppUsersJsonEntities(
        prefix: 'sbill_',
        fromJson: SalesBillModel.fromJson,
        errorLabel: 'sales bills',
      );

  Future<bool> saveSalesBillsBulk(List<SalesBillModel> bills) {
    if (_isTestEnvironment) return Future.value(false);
    return _upsertChunked(
      'app_users',
      bills.map((b) => b.toSupabaseRow()).toList(),
      errorLabel: 'sales bills',
    );
  }

  Future<bool> deleteSalesBillsBulk(List<String> ids) {
    if (_isTestEnvironment) return Future.value(false);
    return _deleteChunked(
      'app_users',
      ids.map((id) => 'sbill_$id').toList(),
      errorLabel: 'sales bills',
    );
  }

  Future<CloudFetchResult<DeliveryDispatchModel>>
  fetchDeliveryDispatchesWithStatus() => _fetchAppUsersJsonEntities(
    prefix: 'disp_',
    fromJson: DeliveryDispatchModel.fromJson,
    errorLabel: 'delivery dispatches',
  );

  Future<bool> saveDeliveryDispatchesBulk(List<DeliveryDispatchModel> list) {
    if (_isTestEnvironment) return Future.value(false);
    return _upsertChunked(
      'app_users',
      list.map((d) => d.toSupabaseRow()).toList(),
      errorLabel: 'delivery dispatches',
    );
  }

  Future<bool> deleteDeliveryDispatchesBulk(List<String> pendingBillIds) {
    if (_isTestEnvironment) return Future.value(false);
    return _deleteChunked(
      'app_users',
      pendingBillIds.map((id) => 'disp_$id').toList(),
      errorLabel: 'delivery dispatches',
    );
  }

  Future<CloudFetchResult<DebitCreditNoteModel>> fetchCreditNotesWithStatus() =>
      _fetchAppUsersJsonEntities(
        prefix: 'cnote_',
        fromJson: DebitCreditNoteModel.fromJson,
        errorLabel: 'credit notes',
      );

  Future<CloudFetchResult<DebitCreditNoteModel>> fetchDebitNotesWithStatus() =>
      _fetchAppUsersJsonEntities(
        prefix: 'dnote_',
        fromJson: DebitCreditNoteModel.fromJson,
        errorLabel: 'debit notes',
      );

  Future<bool> saveDebitCreditNotesBulk(List<DebitCreditNoteModel> notes) {
    if (_isTestEnvironment) return Future.value(false);
    return _upsertChunked(
      'app_users',
      notes.map((n) => n.toSupabaseRow()).toList(),
      errorLabel: 'debit/credit notes',
    );
  }

  Future<bool> deleteDebitCreditNotesBulk(
    List<String> ids, {
    required bool isCredit,
  }) {
    if (_isTestEnvironment) return Future.value(false);
    final prefix = isCredit ? 'cnote_' : 'dnote_';
    return _deleteChunked(
      'app_users',
      ids.map((id) => '$prefix$id').toList(),
      errorLabel: isCredit ? 'credit notes' : 'debit notes',
    );
  }
}
