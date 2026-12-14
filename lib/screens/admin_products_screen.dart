import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/order_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../services/supabase_service.dart';
import '../services/tally_integration_service.dart';
import '../utils/quick_alert.dart';
import '../utils/theme.dart';
import '../widgets/add_product_dialog.dart';
import '../widgets/clean_ui.dart';

class AdminProductsScreen extends StatefulWidget {
  const AdminProductsScreen({super.key});

  /// Shared Tally Stock XML/Excel picker + preview + bulk apply helper.
  /// Used by both AdminProductsScreen and TallySyncDialog.
  static Future<void> pickAndImportTallyStock(
    BuildContext context,
    CollectionProvider provider, {
    String defaultFirm = OrderCatalogService.purva,
  }) async {
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xml', 'xlsx', 'xls'],
      );
      if (files.isEmpty || !context.mounted) return;

      final file = files.first;
      final bytes = await file.xFile.readAsBytes();
      if (bytes.isEmpty) {
        if (context.mounted) {
          QuickAlert.error(
            context,
            'Selected file is empty or could not be read.',
          );
        }
        return;
      }

      final fileName = file.name.toLowerCase();
      final TallyStockImportResult result = fileName.endsWith('.xml')
          ? TallyIntegrationService.parseStockSummaryFromTallyXml(
              xmlContent: utf8.decode(bytes, allowMalformed: true),
              defaultFirm: defaultFirm,
            )
          : TallyIntegrationService.parseStockSummaryFromExcel(
              bytes: bytes,
              defaultFirm: defaultFirm,
            );

      if (!context.mounted) return;
      if (!result.success || result.items.isEmpty) {
        QuickAlert.error(context, result.message);
        return;
      }

      await _showTallyStockPreviewDialog(
        context,
        provider,
        result,
        defaultFirm: defaultFirm,
      );
    } catch (e) {
      if (context.mounted) {
        QuickAlert.error(context, 'Failed to read Stock file: $e');
      }
    }
  }

  static Future<void> _showTallyStockPreviewDialog(
    BuildContext context,
    CollectionProvider provider,
    TallyStockImportResult result, {
    required String defaultFirm,
  }) async {
    final existingByNormName = <String, CatalogProduct>{
      for (final p in OrderCatalogService.getProducts())
        p.name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' '): p,
      for (final p in OrderCatalogService.getProducts())
        for (final v in p.variants)
          '${p.name} ${v.label}'.trim().toLowerCase().replaceAll(
            RegExp(r'\s+'),
            ' ',
          ): p,
      for (final p in provider.customProducts)
        p.name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' '): p,
      for (final p in provider.customProducts)
        for (final v in p.variants)
          '${p.name} ${v.label}'.trim().toLowerCase().replaceAll(
            RegExp(r'\s+'),
            ' ',
          ): p,
    };

    int matchedCount = 0;
    for (final row in result.items) {
      final norm = row.name.trim().toLowerCase().replaceAll(
        RegExp(r'\s+'),
        ' ',
      );
      if (existingByNormName.containsKey(norm)) {
        matchedCount++;
      }
    }
    final unmatchedCount = result.items.length - matchedCount;
    bool createUnmatched = true;
    String chosenFirm = defaultFirm;

    await showDialog<void>(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: const Row(
            children: [
              Icon(Icons.inventory_rounded, color: AppTheme.primary, size: 22),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Stock Summary Import Preview',
                  style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        _statBox(
                          'Parsed',
                          '${result.items.length}',
                          const Color(0xFF15429E),
                        ),
                        const SizedBox(width: 8),
                        _statBox(
                          'Matched',
                          '$matchedCount',
                          const Color(0xFF16A34A),
                        ),
                        const SizedBox(width: 8),
                        _statBox(
                          'New Items',
                          '$unmatchedCount',
                          const Color(0xFFD97706),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (unmatchedCount > 0) ...[
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text(
                          'Add unmatched imported items as new products',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        value: createUnmatched,
                        onChanged: (v) =>
                            setDlgState(() => createUnmatched = v),
                      ),
                      if (createUnmatched) ...[
                        const SizedBox(height: 4),
                        DropdownButtonFormField<String>(
                          initialValue: chosenFirm,
                          decoration: InputDecoration(
                            labelText: 'Default Firm for New Items',
                            isDense: true,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: OrderCatalogService.purva,
                              child: Text('Purva Enterprises'),
                            ),
                            DropdownMenuItem(
                              value: OrderCatalogService.manas,
                              child: Text('Manas Sales'),
                            ),
                          ],
                          onChanged: (val) {
                            if (val != null)
                              setDlgState(() => chosenFirm = val);
                          },
                        ),
                      ],
                      const SizedBox(height: 10),
                    ],
                    const Text(
                      'Preview (first 15 items):',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      constraints: const BoxConstraints(maxHeight: 220),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppTheme.border),
                      ),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: result.items.length > 15
                            ? 15
                            : result.items.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (_, idx) {
                          final item = result.items[idx];
                          final norm = item.name
                              .trim()
                              .toLowerCase()
                              .replaceAll(RegExp(r'\s+'), ' ');
                          final existing = existingByNormName[norm];
                          final qtyLabel =
                              item.closingQty == item.closingQty.roundToDouble()
                              ? '${item.closingQty.toInt()}'
                              : item.closingQty.toStringAsFixed(1);
                          return ListTile(
                            dense: true,
                            title: Text(
                              item.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: Text(
                              existing != null
                                  ? 'Updates existing (${existing.formattedStock} -> $qtyLabel ${item.unit})'
                                  : 'New item • $qtyLabel ${item.unit}${item.scheme.isNotEmpty ? " • ${item.scheme}" : ""}',
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            trailing: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: existing != null
                                    ? const Color(0xFFDCFCE7)
                                    : const Color(0xFFFEF3C7),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                existing != null ? 'Match' : 'New',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: existing != null
                                      ? const Color(0xFF15803D)
                                      : const Color(0xFFB45309),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dlgCtx),
              child: const Text('Cancel'),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF15429E),
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.check_rounded, size: 18),
              label: const Text('Update Stock'),
              onPressed: () async {
                Navigator.pop(dlgCtx);
                final summary = await provider.importTallyStock(
                  result.items,
                  defaultFirm: chosenFirm,
                  createUnmatched: createUnmatched,
                );
                if (context.mounted) {
                  QuickAlert.success(
                    context,
                    'Stock updated! ${summary.updatedCount} updated, ${summary.addedCount} added.',
                  );
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  static Widget _statBox(String label, String value, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.2)),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
            Text(
              label,
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  State<AdminProductsScreen> createState() => _AdminProductsScreenState();
}

class _AdminProductsScreenState extends State<AdminProductsScreen> {
  static const Color _adminBlue = Color(0xFF15429E);

  double _totalLiveStock(CatalogProduct p) => p.hasVariants
      ? p.variants.fold<double>(
          0.0,
          (s, v) =>
              s + OrderCatalogService.getLiveStock(p.id, variantLabel: v.label),
        )
      : OrderCatalogService.getLiveStock(p.id);
  static const List<String> _schemePresets = [
    '10+1 Free',
    '12+1 Free',
    '24+2 Free',
    '5% Off',
    '2% Cash Disc',
    'No Scheme',
  ];
  static const List<String> _marginPresets = [
    '5%',
    '8%',
    '10%',
    '12%',
    '15%',
    '18%',
    '20%',
    'No Margin',
  ];

  final TextEditingController _searchCtrl = TextEditingController();
  String _searchQuery = '';
  String _firmFilter = 'All'; // 'All', 'Purva Enterprises', 'Manas Sales'
  String _companyFilter = 'All Companies';
  String _quickFilter =
      'All'; // 'All', 'Has Scheme', 'Has Margin', 'In Stock', 'No Stock'
  bool _showBuiltInDabar = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<CatalogProduct> _filterProducts(List<CatalogProduct> all) {
    final q = _searchQuery.trim().toLowerCase();
    final searchRank = <String, int>{};
    if (q.isNotEmpty) {
      final matches = OrderCatalogService.getProducts(query: _searchQuery);
      for (var i = 0; i < matches.length; i++) {
        searchRank.putIfAbsent(matches[i].id, () => i);
      }
    }

    final filtered = all.where((p) {
      if (_firmFilter != 'All' &&
          p.firm.toLowerCase() != _firmFilter.toLowerCase()) {
        return false;
      }
      if (_companyFilter != 'All Companies' &&
          p.company.toLowerCase() != _companyFilter.toLowerCase()) {
        return false;
      }
      if (_quickFilter == 'Has Scheme' && p.scheme.trim().isEmpty) return false;
      if (_quickFilter == 'Has Margin' && p.margin.trim().isEmpty) return false;
      final liveStk = _totalLiveStock(p);
      if (_quickFilter == 'In Stock' && liveStk <= 0) return false;
      if (_quickFilter == 'No Stock' && liveStk > 0) return false;

      if (q.isNotEmpty) {
        final schemeOrMargin = '${p.scheme} ${p.margin}'.toLowerCase().contains(
          q,
        );
        if (!searchRank.containsKey(p.id) && !schemeOrMargin) return false;
      }
      return true;
    }).toList();

    filtered.sort((a, b) {
      final aRank = searchRank[a.id];
      final bRank = searchRank[b.id];
      if (aRank != null || bRank != null) {
        if (aRank == null) return 1;
        if (bRank == null) return -1;
        final rankComparison = aRank.compareTo(bRank);
        if (rankComparison != 0) return rankComparison;
      }
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return filtered;
  }

  Future<void> _openAddOrEditDialog({CatalogProduct? existing}) async {
    await showDialog<CatalogProduct>(
      context: context,
      builder: (_) => AddProductDialog(
        initialFirm: _firmFilter == 'All' ? null : _firmFilter,
        existingProduct: existing,
        enableSchemeAndStock: true,
      ),
    );
  }

  Future<void> _showQuickSchemeDialog(
    CatalogProduct product,
    CollectionProvider provider,
  ) async {
    final result =
        await showDialog<
          ({
            String scheme,
            String? freeProductId,
            String? freeVariantLabel,
            String? freeProductName,
          })
        >(
          context: context,
          builder: (_) => _QuickSchemeEditorDialog(
            product: product,
            presets: _schemePresets,
          ),
        );
    if (result == null) return;
    final cleanScheme = result.scheme.trim();
    final updatedVariants = product.hasVariants
        ? [
            for (int i = 0; i < product.variants.length; i++)
              i == 0
                  ? product.variants[i].copyWith(
                      scheme: cleanScheme,
                      freeProductId: cleanScheme.isEmpty
                          ? null
                          : result.freeProductId,
                      freeVariantLabel: cleanScheme.isEmpty
                          ? null
                          : result.freeVariantLabel,
                      freeProductName: cleanScheme.isEmpty
                          ? null
                          : result.freeProductName,
                      clearFreeProduct:
                          cleanScheme.isEmpty || result.freeProductId == null,
                    )
                  : product.variants[i],
          ]
        : product.variants;
    await provider.addCustomProduct(
      product.copyWith(
        scheme: cleanScheme,
        freeProductId: cleanScheme.isEmpty ? null : result.freeProductId,
        freeVariantLabel: cleanScheme.isEmpty ? null : result.freeVariantLabel,
        freeProductName: cleanScheme.isEmpty ? null : result.freeProductName,
        clearFreeProduct: cleanScheme.isEmpty || result.freeProductId == null,
        variants: updatedVariants,
      ),
    );
    if (mounted) {
      QuickAlert.success(
        context,
        cleanScheme.isEmpty
            ? 'Scheme cleared for ${product.name}'
            : 'Scheme "$cleanScheme" saved for ${product.name}',
      );
    }
  }

  Future<void> _showQuickMarginDialog(
    CatalogProduct product,
    CollectionProvider provider,
  ) async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _QuickTagEditorDialog(
        titlePrefix: 'Margin',
        productName: product.name,
        initialValue: product.margin,
        presets: _marginPresets,
        clearPresetLabel: 'No Margin',
        fieldLabel: 'Retailer / Product Margin',
        fieldHint: 'e.g. 12%, 15%, ₹20/CS (leave empty to clear)',
        clearTooltip: 'Clear Margin',
        saveButtonLabel: 'Save Margin',
        icon: Icons.percent_rounded,
        iconColor: const Color(0xFF4F46E5),
        chipBgColor: const Color(0xFFEEF2FF),
        chipBorderColor: const Color(0xFFC7D2FE),
      ),
    );
    if (result == null) return;
    await provider.addCustomProduct(product.copyWith(margin: result));
    if (mounted) {
      QuickAlert.success(
        context,
        result.isEmpty
            ? 'Margin cleared for ${product.name}'
            : 'Margin "$result" saved for ${product.name}',
      );
    }
  }

  Future<void> _confirmDelete(
    CatalogProduct product,
    CollectionProvider provider,
  ) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text('Delete Product?'),
        content: Text(
          'Delete "${product.name}" (${product.company}) from the product catalog?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dlgCtx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      await provider.deleteCustomProduct(product.id);
      if (mounted) {
        QuickAlert.success(context, '"${product.name}" deleted from catalog.');
      }
    }
  }

  Widget _buildThumbnail(CatalogProduct product) {
    return Container(
      width: 54,
      height: 54,
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: CatalogProductImage(
          photoBase64: product.photoBase64,
          photoUrl: product.photoUrl,
          fit: BoxFit.contain,
          iconSize: 24,
          cacheWidth: 160,
        ),
      ),
    );
  }

  Future<void> _showCloudPhotoManagerDialog(CollectionProvider provider) async {
    bool? bucketReady = await provider.checkProductPhotoBucketReady(
      forceRefresh: true,
    );
    bool isMigrating = false;
    int done = 0;
    int total = 0;
    String? statusNote;

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final products = ctx.watch<CollectionProvider>().customProducts;
          final cloudCount = products
              .where(
                (p) =>
                    p.photoUrl != null &&
                    p.photoUrl!.trim().isNotEmpty &&
                    !p.photoUrl!.startsWith('asset:'),
              )
              .length;
          final inlineCount = products
              .where(
                (p) =>
                    (p.photoUrl == null || p.photoUrl!.trim().isEmpty) &&
                    p.photoBase64 != null &&
                    p.photoBase64!.trim().isNotEmpty,
              )
              .length;

          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            title: const Row(
              children: [
                Icon(Icons.cloud_done_outlined, color: _adminBlue, size: 22),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '700+ Product Photo Cloud Storage',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: bucketReady == true
                            ? const Color(0xFFF0FDF4)
                            : const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: bucketReady == true
                              ? const Color(0xFF86EFAC)
                              : const Color(0xFFFCD34D),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            bucketReady == true
                                ? Icons.check_circle_rounded
                                : Icons.info_outline_rounded,
                            color: bucketReady == true
                                ? const Color(0xFF15803D)
                                : const Color(0xFFB45309),
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              bucketReady == true
                                  ? 'Supabase Cloud Bucket "product-images" is active (1 GB Free).'
                                  : 'Supabase Bucket "product-images" needs 1-time SQL setup for full Cloud URLs (app still optimizes & compresses photos automatically).',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: bucketReady == true
                                    ? const Color(0xFF166534)
                                    : const Color(0xFF92400E),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: _miniStatPill(
                            'In Cloud URL',
                            '$cloudCount',
                            const Color(0xFF0369A1),
                            const Color(0xFFE0F2FE),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _miniStatPill(
                            'Inline Photos',
                            '$inlineCount',
                            const Color(0xFFB45309),
                            const Color(0xFFFEF3C7),
                          ),
                        ),
                      ],
                    ),
                    if (isMigrating) ...[
                      const SizedBox(height: 12),
                      LinearProgressIndicator(
                        value: total > 0 ? done / total : null,
                        backgroundColor: Colors.grey.shade200,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Uploading & optimizing photo $done of $total...',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    if (statusNote != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        statusNote!,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _adminBlue,
                        ),
                      ),
                    ],
                    if (bucketReady != true) ...[
                      const SizedBox(height: 12),
                      const Text(
                        'One-Time Setup in Supabase Dashboard:',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        '1. Open Supabase Dashboard -> SQL Editor -> New Query\n'
                        '2. Tap "Copy Bucket SQL" below, paste & click Run\n'
                        '3. Come back and tap "Move Photos to Cloud"',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppTheme.textSecondary,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: () async {
                          await Clipboard.setData(
                            const ClipboardData(
                              text: SupabaseService.productImagesBucketSetupSql,
                            ),
                          );
                          if (ctx.mounted) {
                            QuickAlert.success(
                              ctx,
                              'Bucket SQL copied! Paste & Run in Supabase SQL Editor.',
                            );
                          }
                        },
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: const Text(
                          'Copy Bucket SQL',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isMigrating ? null : () => Navigator.pop(dlgCtx),
                child: const Text('Close'),
              ),
              if (inlineCount > 0 || bucketReady != true)
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: _adminBlue),
                  icon: const Icon(
                    Icons.cloud_upload_outlined,
                    size: 16,
                    color: Colors.white,
                  ),
                  label: Text(
                    inlineCount > 0
                        ? 'Move $inlineCount Photo(s) to Cloud'
                        : 'Verify Bucket',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onPressed: isMigrating
                      ? null
                      : () async {
                          setDlgState(() {
                            isMigrating = true;
                            done = 0;
                            total = inlineCount;
                            statusNote = null;
                          });
                          final res = await provider
                              .migrateProductPhotosToCloud(
                                onProgress: (d, t) {
                                  if (ctx.mounted) {
                                    setDlgState(() {
                                      done = d;
                                      total = t;
                                    });
                                  }
                                },
                              );
                          if (ctx.mounted) {
                            setDlgState(() {
                              isMigrating = false;
                              bucketReady = res.bucketReady;
                              statusNote = res.migrated > 0
                                  ? 'Moved ${res.migrated} photo(s) to Cloud Storage!'
                                  : (res.compacted > 0
                                        ? 'Compacted ${res.compacted} photo(s) for lightweight offline storage. ${res.bucketReady ? '' : 'Run Bucket SQL to enable Cloud URLs.'}'
                                        : (res.bucketReady
                                              ? 'Cloud bucket verified! All photos will upload cleanly.'
                                              : 'Bucket "product-images" not found yet. Run the SQL in Supabase Dashboard first.'));
                            });
                          }
                        },
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _miniStatPill(String label, String value, Color fg, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w900,
              color: fg,
            ),
          ),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentUser = context.watch<AuthProvider>().currentUser;
    if (currentUser?.isSuperAdmin != true) {
      return Scaffold(
        backgroundColor: AppTheme.background,
        appBar: AppBar(
          backgroundColor: _adminBlue,
          foregroundColor: Colors.white,
          iconTheme: const IconThemeData(color: Colors.white, size: 22),
          title: const Text(
            'Products & Schemes',
            style: TextStyle(color: Colors.white),
          ),
        ),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.lock_outline_rounded,
                  size: 48,
                  color: Color(0xFFDC2626),
                ),
                SizedBox(height: 12),
                Text(
                  'Super Admin Access Only',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                SizedBox(height: 6),
                Text(
                  'Only Super Admin login can edit, delete, import stock, and update product schemes.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final provider = context.watch<CollectionProvider>();
    final customProducts = provider.customProducts;
    final includeCatalog =
        _showBuiltInDabar ||
        _firmFilter == OrderCatalogService.manas ||
        _companyFilter.toLowerCase() == 'dabur' ||
        _companyFilter.toLowerCase() == 'dabar';
    final allProducts = includeCatalog
        ? OrderCatalogService.allProducts
        : customProducts;
    final companies = <String>{
      'All Companies',
      ...allProducts
          .where(
            (p) =>
                _firmFilter == 'All' ||
                p.firm.toLowerCase() == _firmFilter.toLowerCase(),
          )
          .map((p) => p.company)
          .where((c) => c.trim().isNotEmpty),
      if (_firmFilter == OrderCatalogService.manas || _firmFilter == 'All')
        'Dabur',
    }.toList();
    if (!companies.contains(_companyFilter)) {
      _companyFilter = 'All Companies';
    }

    final filtered = _filterProducts(allProducts);
    final withSchemeCount = allProducts
        .where((p) => p.scheme.trim().isNotEmpty)
        .length;
    final withMarginCount = allProducts
        .where((p) => p.margin.trim().isNotEmpty)
        .length;
    final inStockCount = allProducts
        .where((p) => _totalLiveStock(p) > 0)
        .length;

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        backgroundColor: _adminBlue,
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white, size: 22),
        actionsIconTheme: const IconThemeData(color: Colors.white, size: 22),
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Products, Stock & Schemes',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 16,
                color: Colors.white,
              ),
            ),
            Text(
              '${allProducts.length} SKUs • $withSchemeCount Schemes • $withMarginCount Margins • $inStockCount In Stock',
              style: TextStyle(
                fontSize: 11,
                color: Colors.white.withValues(alpha: 0.85),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.cloud_done_outlined),
            tooltip: 'Cloud Photo Storage',
            onPressed: () => _showCloudPhotoManagerDialog(provider),
          ),
          IconButton(
            icon: const Icon(Icons.add_box_outlined),
            tooltip: 'Add New Product',
            onPressed: () => _openAddOrEditDialog(),
          ),
          IconButton(
            icon: const Icon(Icons.sync_rounded),
            tooltip: 'Sync Catalog',
            onPressed: () => provider.syncAllWithCloud(notify: true),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: _adminBlue,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_rounded, color: Colors.white),
        label: const Text(
          'Add Product',
          style: TextStyle(fontWeight: FontWeight.w700, color: Colors.white),
        ),
        onPressed: () => _openAddOrEditDialog(),
      ),
      body: ResponsiveContent(
        maxWidth: 860,
        child: CustomScrollView(
          slivers: [
            // Top Controls & Tally Stock Import Strip (Scrollable on tiny screens!)
            SliverToBoxAdapter(
              child: Container(
                color: Colors.white,
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Firm Toggle + Company Dropdown
                    Row(
                      children: [
                        _firmPill('All'),
                        const SizedBox(width: 6),
                        _firmPill(
                          OrderCatalogService.purva,
                          shortLabel: 'Purva',
                        ),
                        const SizedBox(width: 6),
                        _firmPill(
                          OrderCatalogService.manas,
                          shortLabel: 'Manas',
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Container(
                            height: 36,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: AppTheme.border),
                            ),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                value: _companyFilter,
                                isExpanded: true,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.textPrimary,
                                ),
                                items: companies
                                    .map(
                                      (c) => DropdownMenuItem(
                                        value: c,
                                        child: Text(
                                          c,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (v) {
                                  if (v != null)
                                    setState(() => _companyFilter = v);
                                },
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    // Search Box
                    TextField(
                      controller: _searchCtrl,
                      onChanged: (v) => setState(() => _searchQuery = v),
                      decoration: InputDecoration(
                        hintText:
                            'Search product, company, scheme, or margin...',
                        isDense: true,
                        prefixIcon: const Icon(Icons.search_rounded, size: 20),
                        suffixIcon: _searchQuery.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  _searchCtrl.clear();
                                  setState(() => _searchQuery = '');
                                },
                              )
                            : null,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),

                    // Filter Chips
                    Row(
                      children: [
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: FilterChip(
                                    label: Text(
                                      'Dabur (${OrderCatalogService.catalog.length})',
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    selected: includeCatalog,
                                    selectedColor: const Color(0xFFDCFCE7),
                                    checkmarkColor: const Color(0xFF15803D),
                                    labelStyle: TextStyle(
                                      color: includeCatalog
                                          ? const Color(0xFF15803D)
                                          : AppTheme.textSecondary,
                                    ),
                                    onSelected: (v) => setState(() {
                                      _showBuiltInDabar = v;
                                      if (!v &&
                                          (_companyFilter.toLowerCase() ==
                                                  'dabur' ||
                                              _companyFilter.toLowerCase() ==
                                                  'dabar')) {
                                        _companyFilter = 'All Companies';
                                      }
                                    }),
                                  ),
                                ),
                                for (final f in [
                                  'All',
                                  'Has Scheme',
                                  'Has Margin',
                                  'In Stock',
                                  'No Stock',
                                ])
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: ChoiceChip(
                                      label: Text(
                                        f,
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      selected: _quickFilter == f,
                                      selectedColor: _adminBlue.withValues(
                                        alpha: 0.12,
                                      ),
                                      labelStyle: TextStyle(
                                        color: _quickFilter == f
                                            ? _adminBlue
                                            : AppTheme.textSecondary,
                                      ),
                                      onSelected: (_) =>
                                          setState(() => _quickFilter = f),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),

                    // Tally Stock Import Bar (Wraps cleanly on narrow phones)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF0F9FF),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFBAE6FD)),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.upload_file_rounded,
                            color: Color(0xFF0369A1),
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Import Closing Stock',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0C4A6E),
                                  ),
                                ),
                                Text(
                                  'Import XML or Excel stock summary to update quantities',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: Color(0xFF0369A1),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: () async {
                              await TallyIntegrationService.downloadSampleStockExcel();
                              if (context.mounted) {
                                QuickAlert.success(
                                  context,
                                  'Sample Stock Excel downloaded!',
                                );
                              }
                            },
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text(
                              'Sample',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF0369A1),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 7,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            icon: const Icon(
                              Icons.file_upload_outlined,
                              size: 15,
                            ),
                            label: const Text(
                              'Import Stock',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            onPressed: () =>
                                AdminProductsScreen.pickAndImportTallyStock(
                                  context,
                                  provider,
                                  defaultFirm: _firmFilter == 'All'
                                      ? OrderCatalogService.purva
                                      : _firmFilter,
                                ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),

                    // Cloud Photo Storage Strip (keeps 700+ products super light)
                    Builder(
                      builder: (_) {
                        final cloudPhotoCount = customProducts
                            .where(
                              (p) =>
                                  p.photoUrl != null &&
                                  p.photoUrl!.trim().isNotEmpty &&
                                  !p.photoUrl!.startsWith('asset:'),
                            )
                            .length;
                        final inlinePhotoCount = customProducts
                            .where(
                              (p) =>
                                  (p.photoUrl == null ||
                                      p.photoUrl!.trim().isEmpty) &&
                                  p.photoBase64 != null &&
                                  p.photoBase64!.trim().isNotEmpty,
                            )
                            .length;
                        return InkWell(
                          onTap: () => _showCloudPhotoManagerDialog(provider),
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: inlinePhotoCount > 0
                                  ? const Color(0xFFFFFBEB)
                                  : const Color(0xFFF0FDF4),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: inlinePhotoCount > 0
                                    ? const Color(0xFFFDE68A)
                                    : const Color(0xFFBBF7D0),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  inlinePhotoCount > 0
                                      ? Icons.cloud_upload_outlined
                                      : Icons.cloud_done_outlined,
                                  size: 18,
                                  color: inlinePhotoCount > 0
                                      ? const Color(0xFFB45309)
                                      : const Color(0xFF15803D),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Cloud Photo Storage: $cloudPhotoCount Cloud • $inlinePhotoCount Inline',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: inlinePhotoCount > 0
                                          ? const Color(0xFF92400E)
                                          : const Color(0xFF166534),
                                    ),
                                  ),
                                ),
                                Text(
                                  inlinePhotoCount > 0
                                      ? 'Move to Cloud'
                                      : 'Setup / Info',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: inlinePhotoCount > 0
                                        ? const Color(0xFFB45309)
                                        : const Color(0xFF15803D),
                                  ),
                                ),
                                const SizedBox(width: 2),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  size: 16,
                                  color: inlinePhotoCount > 0
                                      ? const Color(0xFFB45309)
                                      : const Color(0xFF15803D),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SliverToBoxAdapter(child: Divider(height: 1)),

            // Product Catalog List
            if (filtered.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.inventory_2_outlined,
                          size: 48,
                          color: Colors.grey.shade400,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          allProducts.isEmpty
                              ? 'No products in catalog yet'
                              : 'No products match current filters',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Tap "Add Product" or import Stock XML/Excel above.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  12,
                  12,
                  12,
                  responsiveListBottomPadding(context),
                ),
                sliver: SliverList.separated(
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, idx) {
                    final product = filtered[idx];
                    final isManas = product.firm.toLowerCase().contains(
                      'manas',
                    );
                    final hasScheme = product.scheme.trim().isNotEmpty;
                    final hasMargin = product.margin.trim().isNotEmpty;
                    final liveStock = product.hasVariants
                        ? product.variants.fold<double>(
                            0.0,
                            (s, v) =>
                                s +
                                OrderCatalogService.getLiveStock(
                                  product.id,
                                  variantLabel: v.label,
                                ),
                          )
                        : OrderCatalogService.getLiveStock(product.id);
                    final hasStock = liveStock > 0;

                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildThumbnail(product),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            product.name,
                                            style: const TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w800,
                                              color: AppTheme.textPrimary,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: isManas
                                                ? AppTheme.manasLight
                                                : AppTheme.purvaLight,
                                            borderRadius: BorderRadius.circular(
                                              5,
                                            ),
                                          ),
                                          child: Text(
                                            isManas ? 'Manas' : 'Purva',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                              color: isManas
                                                  ? AppTheme.manasText
                                                  : AppTheme.purvaText,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      '${product.company} • ${product.category} (${product.subcategory}) • 1 CS = ${product.unitsPerCase} ${product.defaultUnit}${product.hasVariants ? " • ${product.variants.length} Packs" : ""}',
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: AppTheme.textSecondary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      children: [
                                        // Stock Pill
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: hasStock
                                                ? const Color(0xFFDCFCE7)
                                                : const Color(0xFFF1F5F9),
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.inventory_2_outlined,
                                                size: 12,
                                                color: hasStock
                                                    ? const Color(0xFF15803D)
                                                    : const Color(0xFF64748B),
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                'Stock: ${liveStock == liveStock.roundToDouble() ? liveStock.toInt() : liveStock.toStringAsFixed(2)} ${product.defaultUnit}',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: hasStock
                                                      ? const Color(0xFF15803D)
                                                      : const Color(0xFF64748B),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        // Margin Pill (Tap to Set / Change)
                                        InkWell(
                                          onTap: () => _showQuickMarginDialog(
                                            product,
                                            provider,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: hasMargin
                                                  ? const Color(0xFFEEF2FF)
                                                  : const Color(0xFFF8FAFC),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                              border: Border.all(
                                                color: hasMargin
                                                    ? const Color(0xFFC7D2FE)
                                                    : const Color(0xFFE2E8F0),
                                              ),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  Icons.percent_rounded,
                                                  size: 12,
                                                  color: hasMargin
                                                      ? const Color(0xFF4338CA)
                                                      : const Color(0xFF64748B),
                                                ),
                                                const SizedBox(width: 4),
                                                Flexible(
                                                  child: Text(
                                                    hasMargin
                                                        ? 'Margin: ${product.margin}'
                                                        : 'No Margin',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: hasMargin
                                                          ? const Color(
                                                              0xFF4338CA,
                                                            )
                                                          : const Color(
                                                              0xFF64748B,
                                                            ),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        // Scheme Pill
                                        InkWell(
                                          onTap: () => _showQuickSchemeDialog(
                                            product,
                                            provider,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: hasScheme
                                                  ? const Color(0xFFFEF3C7)
                                                  : const Color(0xFFF8FAFC),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                              border: Border.all(
                                                color: hasScheme
                                                    ? const Color(0xFFFCD34D)
                                                    : const Color(0xFFE2E8F0),
                                              ),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  Icons.local_offer_outlined,
                                                  size: 12,
                                                  color: hasScheme
                                                      ? const Color(0xFFB45309)
                                                      : const Color(0xFF64748B),
                                                ),
                                                const SizedBox(width: 4),
                                                Flexible(
                                                  child: Text(
                                                    hasScheme
                                                        ? 'Scheme: ${product.schemeDisplayLabel}'
                                                        : 'No Scheme',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: hasScheme
                                                          ? const Color(
                                                              0xFFB45309,
                                                            )
                                                          : const Color(
                                                              0xFF64748B,
                                                            ),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          const Divider(height: 1),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () =>
                                      _showQuickSchemeDialog(product, provider),
                                  icon: const Icon(
                                    Icons.local_offer_outlined,
                                    size: 14,
                                    color: Color(0xFFD97706),
                                  ),
                                  label: Text(
                                    hasScheme ? 'Scheme' : 'Add Scheme',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFFB45309),
                                    ),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 6,
                                      horizontal: 6,
                                    ),
                                    minimumSize: Size.zero,
                                    side: const BorderSide(
                                      color: Color(0xFFFCD34D),
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () =>
                                      _showQuickMarginDialog(product, provider),
                                  icon: const Icon(
                                    Icons.percent_rounded,
                                    size: 14,
                                    color: Color(0xFF4F46E5),
                                  ),
                                  label: Text(
                                    hasMargin ? 'Margin' : 'Add Margin',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF4338CA),
                                    ),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 6,
                                      horizontal: 6,
                                    ),
                                    minimumSize: Size.zero,
                                    side: const BorderSide(
                                      color: Color(0xFFC7D2FE),
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              OutlinedButton.icon(
                                onPressed: () =>
                                    _openAddOrEditDialog(existing: product),
                                icon: const Icon(
                                  Icons.edit_outlined,
                                  size: 14,
                                  color: _adminBlue,
                                ),
                                label: const Text(
                                  'Edit',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: _adminBlue,
                                  ),
                                ),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 6,
                                    horizontal: 8,
                                  ),
                                  minimumSize: Size.zero,
                                  side: const BorderSide(
                                    color: Color(0xFFCBD5E1),
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              IconButton(
                                onPressed: () =>
                                    _confirmDelete(product, provider),
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 19,
                                  color: Color(0xFFDC2626),
                                ),
                                tooltip: 'Delete Product',
                                padding: const EdgeInsets.all(6),
                                constraints: const BoxConstraints(),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _firmPill(String firmValue, {String? shortLabel}) {
    final selected = _firmFilter == firmValue;
    return InkWell(
      onTap: () => setState(() => _firmFilter = firmValue),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? _adminBlue : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          shortLabel ?? firmValue,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : AppTheme.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _QuickTagEditorDialog extends StatefulWidget {
  final String titlePrefix;
  final String productName;
  final String initialValue;
  final List<String> presets;
  final String clearPresetLabel;
  final String fieldLabel;
  final String fieldHint;
  final String clearTooltip;
  final String saveButtonLabel;
  final IconData icon;
  final Color iconColor;
  final Color chipBgColor;
  final Color chipBorderColor;

  const _QuickTagEditorDialog({
    required this.titlePrefix,
    required this.productName,
    required this.initialValue,
    required this.presets,
    required this.clearPresetLabel,
    required this.fieldLabel,
    required this.fieldHint,
    required this.clearTooltip,
    required this.saveButtonLabel,
    required this.icon,
    required this.iconColor,
    required this.chipBgColor,
    required this.chipBorderColor,
  });

  @override
  State<_QuickTagEditorDialog> createState() => _QuickTagEditorDialogState();
}

class _QuickTagEditorDialogState extends State<_QuickTagEditorDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Icon(widget.icon, color: widget.iconColor, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '${widget.titlePrefix}: ${widget.productName}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _ctrl,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: widget.fieldLabel,
                    hintText: widget.fieldHint,
                    prefixIcon: Icon(widget.icon, size: 18),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.clear, size: 18),
                      tooltip: widget.clearTooltip,
                      onPressed: () => _ctrl.clear(),
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Quick Select:',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: widget.presets.map((preset) {
                    final isClear = preset == widget.clearPresetLabel;
                    return ActionChip(
                      label: Text(
                        preset,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      backgroundColor: isClear
                          ? const Color(0xFFF1F5F9)
                          : widget.chipBgColor,
                      side: BorderSide(
                        color: isClear
                            ? const Color(0xFFCBD5E1)
                            : widget.chipBorderColor,
                      ),
                      onPressed: () {
                        _ctrl.text = isClear ? '' : preset;
                      },
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF15429E),
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.pop(context, _ctrl.text.trim()),
          child: Text(widget.saveButtonLabel),
        ),
      ],
    );
  }
}

class _QuickSchemeEditorDialog extends StatefulWidget {
  final CatalogProduct product;
  final List<String> presets;

  const _QuickSchemeEditorDialog({
    required this.product,
    required this.presets,
  });

  @override
  State<_QuickSchemeEditorDialog> createState() =>
      _QuickSchemeEditorDialogState();
}

class _QuickSchemeEditorDialogState extends State<_QuickSchemeEditorDialog> {
  late final TextEditingController _ctrl;
  String? _freeProductId;
  String? _freeVariantLabel;
  String? _freeProductName;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.product.scheme);
    _freeProductId = widget.product.freeProductId;
    _freeVariantLabel = widget.product.freeVariantLabel;
    _freeProductName = widget.product.freeProductName;
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          const Icon(
            Icons.local_offer_rounded,
            color: Color(0xFFD97706),
            size: 22,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Scheme: ${widget.product.name}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _ctrl,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: 'Active Scheme / Offer',
                    hintText: 'e.g. 25+2 Free (leave empty to clear)',
                    prefixIcon: const Icon(Icons.local_offer_rounded, size: 18),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.clear, size: 18),
                      tooltip: 'Clear Scheme',
                      onPressed: () => setState(() {
                        _ctrl.clear();
                        _freeProductId = null;
                        _freeVariantLabel = null;
                        _freeProductName = null;
                      }),
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                const Text(
                  'Free Gift Item:',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      label: const Text(
                        'Same Item Free',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      selected: _freeProductId == null,
                      onSelected: (_) => setState(() {
                        _freeProductId = null;
                        _freeVariantLabel = null;
                        _freeProductName = null;
                      }),
                    ),
                    ActionChip(
                      avatar: const Icon(
                        Icons.card_giftcard_outlined,
                        size: 16,
                      ),
                      label: Text(
                        _freeProductId != null &&
                                (_freeProductName ?? '').isNotEmpty
                            ? 'Free: $_freeProductName'
                            : 'Pick Different Product',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      onPressed: () async {
                        final picked =
                            await AddProductDialog.pickFreeProductDialog(
                              context,
                              firm: widget.product.firm,
                            );
                        if (picked != null && mounted) {
                          setState(() {
                            _freeProductId = picked.productId;
                            _freeVariantLabel = picked.variantLabel;
                            _freeProductName = picked.displayName;
                          });
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text(
                  'Quick Select:',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: widget.presets.map((preset) {
                    final isClear = preset == 'No Scheme';
                    return ActionChip(
                      label: Text(
                        preset,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      backgroundColor: isClear
                          ? const Color(0xFFF1F5F9)
                          : const Color(0xFFFEF3C7),
                      side: BorderSide(
                        color: isClear
                            ? const Color(0xFFCBD5E1)
                            : const Color(0xFFFCD34D),
                      ),
                      onPressed: () {
                        setState(() {
                          _ctrl.text = isClear ? '' : preset;
                          if (isClear) {
                            _freeProductId = null;
                            _freeVariantLabel = null;
                            _freeProductName = null;
                          }
                        });
                      },
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF15429E),
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.pop(context, (
            scheme: _ctrl.text.trim(),
            freeProductId: _freeProductId,
            freeVariantLabel: _freeVariantLabel,
            freeProductName: _freeProductName,
          )),
          child: const Text('Save Scheme'),
        ),
      ],
    );
  }
}
