import '../data/dabur_catalog_data.dart';
import '../data/purva_catalog_data.dart';
import '../models/order_model.dart';

class OrderCatalogService {
  static const String purva = 'Purva Enterprises';
  static const String manas = 'Manas Sales';

  // Default companies per firm (Purva real brands + Manas brands)
  static const Map<String, List<String>> companiesByFirm = {
    purva: ['Wipro', 'Fena', 'Funfood', 'Imami', 'Himalaya'],
    manas: ['Racket', 'Imami', 'Dabar', 'Cadbury', 'Gowardhan'],
  };

  static const List<String> defaultCompanies = ['Fena', 'Wipro', 'Funfood', 'Imami', 'Himalaya'];
  static const List<String> defaultCategories = ['HC', 'PC', 'FC'];
  static const List<String> defaultSubcategories = ['NSB', 'NSP', 'General'];

  static const List<String> availableUnits = ['Pcs', 'Outer', 'Box', 'Nodes'];

  // Dynamic custom products added/edited by user (stored locally & synced to Supabase)
  static final List<CatalogProduct> _customProducts = [];

  // Hidden/deleted built-in or catalog product IDs (synced across devices)
  static final Set<String> _hiddenProductIds = {};

  // Explicit taxonomy nodes (companies / categories / subcategories added or hidden
  // even before products are created or when built-in defaults are removed)
  static final List<String> _extraCompanies = [];
  static final List<String> _extraCategories = [];
  static final List<String> _extraSubcategories = [];
  static final Set<String> _hiddenCompanies = {};

  // Built-in Purva Enterprises & Dabur (Manas Sales) catalogs (0 KB cloud DB egress)
  static const List<CatalogProduct> catalog = [
    ...purvaBuiltInCatalog,
    ...daburBuiltInCatalog,
  ];

  static bool isBuiltInProduct(String productId) =>
      catalog.any((p) => p.id == productId);

  static Set<String> get hiddenProductIds => Set.unmodifiable(_hiddenProductIds);

  static void setHiddenProductIds(Iterable<String> ids) {
    _hiddenProductIds
      ..clear()
      ..addAll(ids.where((e) => e.trim().isNotEmpty));
  }

  static String skuKey(CatalogProduct p) => [
        p.firm.trim().toLowerCase(),
        p.company.trim().toLowerCase(),
        p.category.trim().toLowerCase(),
        p.subcategory.trim().toLowerCase(),
        p.name.trim().toLowerCase(),
        p.defaultUnit.trim().toLowerCase(),
        p.unitsPerCase.toString(),
      ].join('|');

  static void setCustomProducts(List<CatalogProduct> products) {
    _customProducts.clear();
    final seenIds = <String>{};
    final seenSkus = <String>{};
    for (final p in products) {
      final key = skuKey(p);
      if (seenIds.add(p.id) && seenSkus.add(key)) {
        _customProducts.add(p);
      }
    }
  }

  static void addCustomProduct(CatalogProduct product) {
    _hiddenProductIds.remove(product.id);
    final key = skuKey(product);
    _customProducts.removeWhere((p) => p.id == product.id || skuKey(p) == key);
    _customProducts.add(product);
  }

  static void deleteCustomProduct(String productId) {
    _customProducts.removeWhere((p) => p.id == productId);
    if (isBuiltInProduct(productId)) {
      _hiddenProductIds.add(productId);
    }
  }

  static List<CatalogProduct> get customProducts => List.unmodifiable(_customProducts);

  /// Merges built-in catalog with user overrides cleanly so custom/edited SKUs
  /// appear prominently first without creating duplicates.
  static List<CatalogProduct> get allProducts {
    final seenIds = <String>{};
    final merged = <CatalogProduct>[];
    for (final custom in _customProducts) {
      if (_hiddenProductIds.contains(custom.id)) continue;
      if (seenIds.add(custom.id)) {
        merged.add(custom);
      }
    }
    for (final base in catalog) {
      if (_hiddenProductIds.contains(base.id)) continue;
      if (seenIds.add(base.id)) {
        merged.add(base);
      }
    }
    return merged;
  }

  static List<String> getCompanies([String? firm]) {
    final bool allFirms = firm == null || firm.trim().isEmpty || firm == 'All';
    final List<String> base = [];

    void addUnique(String comp) {
      final trimmed = comp.trim();
      if (trimmed.isEmpty) return;
      if (_hiddenCompanies.any((h) => h.toLowerCase() == trimmed.toLowerCase())) {
        return;
      }
      if (!base.any((c) => c.toLowerCase() == trimmed.toLowerCase())) {
        base.add(trimmed);
      }
    }

    final seeded = allFirms
        ? <String>[
            for (final list in companiesByFirm.values) ...list,
            ...defaultCompanies,
          ]
        : List<String>.from(companiesByFirm[firm] ?? defaultCompanies);
    for (final c in seeded) {
      addUnique(c);
    }
    for (final c in _extraCompanies) {
      addUnique(c);
    }
    for (final p in allProducts) {
      if (allFirms || p.firm.toLowerCase() == firm.toLowerCase()) {
        addUnique(p.company);
      }
    }
    return base;
  }

  static List<String> getCategories([String? firm, String? company]) {
    final Set<String> categories = {};
    for (final p in allProducts) {
      final firmMatch = firm == null || firm.isEmpty || firm == 'All' || p.firm.toLowerCase() == firm.toLowerCase();
      final compMatch = company == null || company.isEmpty || company == 'All' || company == 'All Companies' || p.company.toLowerCase() == company.toLowerCase();
      if (firmMatch && compMatch && p.category.trim().isNotEmpty) {
        categories.add(p.category.trim());
      }
    }
    for (final c in _extraCategories) {
      if (c.trim().isNotEmpty &&
          !categories.any((e) => e.toLowerCase() == c.trim().toLowerCase())) {
        categories.add(c.trim());
      }
    }
    if (categories.isEmpty &&
        (firm == null || firm.toLowerCase() != purva.toLowerCase())) {
      return List.from(defaultCategories);
    }
    final list = categories.toList()..sort();
    return list;
  }

  static List<String> getSubcategories([String? firm, String? company, String? category]) {
    final Set<String> subcategories = {};
    for (final p in allProducts) {
      final firmMatch = firm == null || firm.isEmpty || firm == 'All' || p.firm.toLowerCase() == firm.toLowerCase();
      final compMatch = company == null || company.isEmpty || company == 'All' || company == 'All Companies' || p.company.toLowerCase() == company.toLowerCase();
      final catMatch = category == null || category.isEmpty || category == 'All' || category == 'All Category' || p.category.toLowerCase() == category.toLowerCase();
      if (firmMatch && compMatch && catMatch && p.subcategory.trim().isNotEmpty) {
        subcategories.add(p.subcategory.trim());
      }
    }
    for (final s in _extraSubcategories) {
      if (s.trim().isNotEmpty &&
          !subcategories.any((e) => e.toLowerCase() == s.trim().toLowerCase())) {
        subcategories.add(s.trim());
      }
    }
    if (subcategories.isEmpty &&
        (firm == null || firm.toLowerCase() != purva.toLowerCase())) {
      return List.from(defaultSubcategories);
    }
    final list = subcategories.toList()..sort();
    return list;
  }

  static List<CatalogProduct> getProducts({
    String? firm,
    String? company,
    String? category,
    String? subcategory,
    String? query,
  }) {
    return allProducts.where((p) {
      if (firm != null && firm.isNotEmpty && firm != 'All' && p.firm.toLowerCase() != firm.toLowerCase()) {
        return false;
      }
      if (company != null && company.isNotEmpty && company != 'All' && company != 'All Companies' && p.company.toLowerCase() != company.toLowerCase()) {
        return false;
      }
      if (category != null && category.isNotEmpty && category != 'All' && category != 'All Category' && category != 'All (Category)' && p.category.toLowerCase() != category.toLowerCase()) {
        return false;
      }
      if (subcategory != null && subcategory.isNotEmpty && subcategory != 'All' && subcategory != 'All Subcategory' && p.subcategory.toLowerCase() != subcategory.toLowerCase()) {
        return false;
      }
      if (query != null && query.trim().isNotEmpty) {
        final q = query.toLowerCase().trim();
        final normQ = q == 'dabur' ? 'dabar' : q;
        final match = p.name.toLowerCase().contains(q) ||
            p.company.toLowerCase().contains(q) ||
            p.company.toLowerCase().contains(normQ) ||
            p.category.toLowerCase().contains(q) ||
            p.subcategory.toLowerCase().contains(q) ||
            p.packing.toLowerCase().contains(q) ||
            (q == 'ononil' && p.name.toLowerCase().contains('odonil')) ||
            p.variants.any(
              (v) =>
                  v.label.toLowerCase().contains(q) ||
                  (v.mrp > 0 && v.mrp.toStringAsFixed(0) == q),
            ) ||
            (p.code != null && p.code!.toLowerCase().contains(q));
        if (!match) return false;
      }
      return true;
    }).toList();
  }

  /// Looks up the active CatalogProduct (including custom overrides on built-in items).
  static CatalogProduct? findProductById(String productId) {
    final cleanId = productId.trim();
    if (cleanId.isEmpty) return null;
    for (final p in allProducts) {
      if (p.id == cleanId) return p;
    }
    return null;
  }

  /// Returns live stock in base units for a product (or specific variant / batch).
  static double getLiveStock(
    String productId, {
    String? variantLabel,
    String? batchNo,
    String? batchId,
  }) {
    final p = findProductById(productId);
    if (p == null) return 0.0;
    if ((batchNo != null && batchNo.trim().isNotEmpty) ||
        (batchId != null && batchId.trim().isNotEmpty)) {
      final b = p.batchByNoOrId(batchNo, batchId: batchId);
      if (b != null) return b.stock;
    }
    if (p.hasVariants) {
      final v = p.variantByLabel(variantLabel);
      return v?.stock ?? p.stock;
    }
    return p.stock;
  }

  /// Returns live effective pricing, GST, and packaging for a product/variant/batch.
  static ({
    double rate,
    double purchaseRate,
    double mrp,
    double gstPercent,
    int unitsPerCase,
    String unit,
  }) getLivePricing(
    String productId, {
    String? variantLabel,
    String? batchNo,
    String? batchId,
  }) {
    final p = findProductById(productId);
    if (p == null) {
      return (
        rate: 0.0,
        purchaseRate: 0.0,
        mrp: 0.0,
        gstPercent: 0.0,
        unitsPerCase: 24,
        unit: 'Pcs',
      );
    }
    final variantResolved =
        p.hasVariants ? p.resolveVariant(p.variantByLabel(variantLabel)) : p;
    final batch = variantResolved.batchByNoOrId(batchNo, batchId: batchId) ??
        variantResolved.activeBatchForSale(variantLabel: variantLabel);
    final resolved = batch != null ? variantResolved.resolveBatch(batch) : variantResolved;
    return (
      rate: resolved.rate,
      purchaseRate: resolved.purchaseRate,
      mrp: resolved.mrp,
      gstPercent: resolved.gstPercent,
      unitsPerCase: resolved.unitsPerCase > 0 ? resolved.unitsPerCase : 24,
      unit: resolved.defaultUnit,
    );
  }

  /// Resolves which `ProductBatch` should own an inventory adjustment and returns
  /// the updated product + resolved batch (if batch-tracked).
  static ({CatalogProduct product, ProductBatch? batch}) applyStockAndRatesDetailed({
    required String productId,
    String? variantLabel,
    String? batchId,
    String? batchNo,
    double? stockDeltaUnits,
    double? absoluteStockUnits,
    double? purchaseRate,
    double? saleRate,
    double? mrp,
    double? gstPercent,
    bool autoCreateBatchOnRateChange = false,
    String? batchSupplier,
    DateTime? batchDate,
    String? batchNotes,
  }) {
    final base = findProductById(productId);
    if (base == null) {
      throw StateError('Product not found: $productId');
    }

    CatalogProduct updated = base;
    ProductBatch? touchedBatch;

    final hasExplicitBatchRef =
        (batchId != null && batchId.trim().isNotEmpty) ||
        (batchNo != null && batchNo.trim().isNotEmpty);

    // 1. Update batch list when batches already exist OR auto-batch purchase mode is enabled
    if (base.hasBatches || hasExplicitBatchRef || autoCreateBatchOnRateChange) {
      final batches = List<ProductBatch>.from(base.batches);

      // Seed legacy single-rate stock into Batch 1 before introducing batch inward
      // so old-rate stock is always preserved accurately (merged if same rate, split if different)
      if (batches.isEmpty && base.stock > 0.0001 && autoCreateBatchOnRateChange) {
        batches.add(
          ProductBatch(
            id: 'b_${base.id}_seed1',
            batchNo: ProductBatch.generateBatchNo(
              purchaseRate: base.purchaseRate,
              saleRate: base.rate,
              existingBatches: batches,
            ),
            purchaseRate: base.purchaseRate,
            saleRate: base.rate,
            mrp: base.mrp,
            gstPercent: base.gstPercent,
            stock: base.stock,
            variantLabel: variantLabel,
            notes: 'Opening / Previous Stock Batch',
          ),
        );
      }

      if (autoCreateBatchOnRateChange && (stockDeltaUnits ?? 0.0) > 0) {
        // Purchase Inward: match an explicit batchNo OR an existing batch with the exact same price
        int matchIdx = -1;
        if (hasExplicitBatchRef) {
          matchIdx = batches.indexWhere(
            (b) =>
                (batchId != null && b.id == batchId) ||
                (batchNo != null &&
                    b.batchNo.trim().toLowerCase() == batchNo.trim().toLowerCase()),
          );
        }
        final double targetPRate =
            (purchaseRate != null && purchaseRate > 0) ? purchaseRate : base.purchaseRate;
        final double targetSRate =
            (saleRate != null && saleRate > 0) ? saleRate : base.rate;

        if (matchIdx == -1) {
          matchIdx = batches.indexWhere((b) {
            final sameVar = (b.variantLabel ?? '') == (variantLabel ?? '');
            final samePurchase = targetPRate <= 0 ||
                (b.purchaseRate - targetPRate).abs() <= 0.005;
            final sameSale = targetSRate <= 0 ||
                b.saleRate <= 0 ||
                (b.saleRate - targetSRate).abs() <= 0.005;
            return sameVar && samePurchase && sameSale;
          });
        }

        if (matchIdx != -1) {
          final existing = batches[matchIdx];
          final nextBatchStock =
              (existing.stock + (stockDeltaUnits ?? 0.0)).clamp(0.0, 1e12).toDouble();
          touchedBatch = existing.copyWith(
            stock: nextBatchStock,
            purchaseRate:
                purchaseRate != null && purchaseRate > 0 ? purchaseRate : existing.purchaseRate,
            saleRate: saleRate != null && saleRate > 0 ? saleRate : existing.saleRate,
            mrp: mrp != null && mrp > 0 ? mrp : existing.mrp,
            gstPercent: gstPercent != null && gstPercent >= 0 ? gstPercent : existing.gstPercent,
            supplierName: batchSupplier ?? existing.supplierName,
          );
          batches[matchIdx] = touchedBatch;
        } else {
          final resolvedBatchNo =
              (batchNo != null && batchNo.trim().isNotEmpty)
                  ? batchNo.trim()
                  : ProductBatch.generateBatchNo(
                      purchaseRate: targetPRate,
                      saleRate: targetSRate,
                      existingBatches: batches,
                    );
          final nextBatchStock = (stockDeltaUnits ?? 0.0).clamp(0.0, 1e12).toDouble();
          touchedBatch = ProductBatch(
            id: (batchId != null && batchId.trim().isNotEmpty)
                ? batchId.trim()
                : 'b_${base.id}_${DateTime.now().microsecondsSinceEpoch}',
            batchNo: resolvedBatchNo,
            purchaseRate: targetPRate,
            saleRate: targetSRate,
            mrp: mrp ?? base.mrp,
            gstPercent: gstPercent ?? base.gstPercent,
            stock: nextBatchStock,
            supplierName: batchSupplier,
            variantLabel: variantLabel,
            receivedDate: batchDate ?? DateTime.now(),
            notes: batchNotes,
          );
          batches.add(touchedBatch);
        }
      } else if (batches.isNotEmpty) {
        // Explicit batch adjustment, Sales deduction, or Purchase reversal
        if (hasExplicitBatchRef) {
          final matchIdx = batches.indexWhere(
            (b) =>
                (batchId != null && b.id == batchId) ||
                (batchNo != null &&
                    b.batchNo.trim().toLowerCase() == batchNo.trim().toLowerCase()),
          );
          if (matchIdx != -1) {
            final existing = batches[matchIdx];
            final nextBatchStock = absoluteStockUnits != null
                ? (absoluteStockUnits < 0 ? 0.0 : absoluteStockUnits)
                : (existing.stock + (stockDeltaUnits ?? 0.0)).clamp(0.0, 1e12).toDouble();
            touchedBatch = existing.copyWith(
              stock: nextBatchStock,
              purchaseRate:
                  purchaseRate != null && purchaseRate >= 0 ? purchaseRate : existing.purchaseRate,
              saleRate: saleRate != null && saleRate >= 0 ? saleRate : existing.saleRate,
              mrp: mrp != null && mrp >= 0 ? mrp : existing.mrp,
              gstPercent: gstPercent != null && gstPercent >= 0 ? gstPercent : existing.gstPercent,
            );
            batches[matchIdx] = touchedBatch;
          }
        } else if (stockDeltaUnits != null && stockDeltaUnits < 0) {
          // FIFO deduction across active batches matching variant (if specified)
          final normVar = variantLabel?.trim().toLowerCase() ?? '';
          double remainingToDeduct = -stockDeltaUnits;
          for (int i = 0; i < batches.length && remainingToDeduct > 0.0001; i++) {
            final b = batches[i];
            if (normVar.isNotEmpty &&
                (b.variantLabel ?? '').trim().isNotEmpty &&
                b.variantLabel!.trim().toLowerCase() != normVar) {
              continue;
            }
            if (b.stock <= 0) continue;
            final take = b.stock >= remainingToDeduct ? remainingToDeduct : b.stock;
            batches[i] = b.copyWith(stock: b.stock - take);
            touchedBatch ??= batches[i];
            remainingToDeduct -= take;
          }
        } else if (stockDeltaUnits != null && stockDeltaUnits > 0) {
          final normVar = variantLabel?.trim().toLowerCase() ?? '';
          int targetIdx = batches.indexWhere(
            (b) =>
                (normVar.isEmpty ||
                    (b.variantLabel ?? '').trim().toLowerCase() == normVar) &&
                b.stock > 0,
          );
          if (targetIdx == -1 && normVar.isNotEmpty) {
            targetIdx = batches.indexWhere(
              (b) => (b.variantLabel ?? '').trim().toLowerCase() == normVar,
            );
          }
          final idxToUse = targetIdx != -1 ? targetIdx : 0;
          final existing = batches[idxToUse];
          touchedBatch = existing.copyWith(
            stock: (existing.stock + stockDeltaUnits).clamp(0.0, 1e12).toDouble(),
          );
          batches[idxToUse] = touchedBatch;
        }
      }

      if (batches.isNotEmpty) {
        final nextVariants = base.hasVariants
            ? base.variants.map((v) {
                final vNorm = v.label.trim().toLowerCase();
                final vBatches = batches
                    .where((b) => (b.variantLabel ?? '').trim().toLowerCase() == vNorm)
                    .toList();
                if (vBatches.isEmpty) return v;
                final vStock = vBatches.fold<double>(0.0, (s, b) => s + b.stock);
                final vActive = vBatches.firstWhere(
                  (b) => b.stock > 0.0001,
                  orElse: () => vBatches.last,
                );
                return v.copyWith(
                  stock: vStock,
                  purchaseRate:
                      vActive.purchaseRate > 0 ? vActive.purchaseRate : v.purchaseRate,
                  rate: vActive.saleRate > 0 ? vActive.saleRate : v.rate,
                  mrp: vActive.mrp > 0 ? vActive.mrp : v.mrp,
                  gstPercent:
                      vActive.gstPercent > 0 ? vActive.gstPercent : v.gstPercent,
                );
              }).toList()
            : base.variants;

        final batchTotalStock = batches.fold<double>(0.0, (s, b) => s + b.stock);
        final variantTotalStock =
            nextVariants.fold<double>(0.0, (s, v) => s + v.stock);
        final sumStock =
            base.hasVariants && variantTotalStock > batchTotalStock
                ? variantTotalStock
                : batchTotalStock;
        final active = batches.firstWhere(
          (b) => b.stock > 0.0001,
          orElse: () => batches.last,
        );
        updated = base.copyWith(
          batches: batches,
          variants: nextVariants,
          stock: sumStock,
          purchaseRate: active.purchaseRate > 0 ? active.purchaseRate : base.purchaseRate,
          rate: active.saleRate > 0 ? active.saleRate : base.rate,
          mrp: active.mrp > 0 ? active.mrp : base.mrp,
          gstPercent: active.gstPercent > 0 ? active.gstPercent : base.gstPercent,
          availability: sumStock > 0 ? 'In Stock' : 'Out of Stock',
        );
        addCustomProduct(updated);
        return (product: updated, batch: touchedBatch);
      }
    }

    if (base.hasVariants) {
      final targetLabel = (variantLabel != null && variantLabel.trim().isNotEmpty)
          ? variantLabel.trim().toLowerCase()
          : base.variants.first.label.trim().toLowerCase();
      bool matched = false;
      final nextVariants = base.variants.map((v) {
        if (v.label.trim().toLowerCase() != targetLabel) return v;
        matched = true;
        final nextStock = absoluteStockUnits != null
            ? (absoluteStockUnits < 0 ? 0.0 : absoluteStockUnits)
            : (v.stock + (stockDeltaUnits ?? 0.0)).clamp(0.0, 1e12).toDouble();
        return v.copyWith(
          stock: nextStock,
          purchaseRate: purchaseRate != null && purchaseRate >= 0 ? purchaseRate : v.purchaseRate,
          rate: saleRate != null && saleRate >= 0 ? saleRate : v.rate,
          mrp: mrp != null && mrp >= 0 ? mrp : v.mrp,
          gstPercent: gstPercent != null && gstPercent >= 0 ? gstPercent : v.gstPercent,
        );
      }).toList();

      if (!matched && nextVariants.isNotEmpty) {
        final v = nextVariants.first;
        final nextStock = absoluteStockUnits != null
            ? (absoluteStockUnits < 0 ? 0.0 : absoluteStockUnits)
            : (v.stock + (stockDeltaUnits ?? 0.0)).clamp(0.0, 1e12).toDouble();
        nextVariants[0] = v.copyWith(
          stock: nextStock,
          purchaseRate: purchaseRate != null && purchaseRate >= 0 ? purchaseRate : v.purchaseRate,
          rate: saleRate != null && saleRate >= 0 ? saleRate : v.rate,
          mrp: mrp != null && mrp >= 0 ? mrp : v.mrp,
          gstPercent: gstPercent != null && gstPercent >= 0 ? gstPercent : v.gstPercent,
        );
      }

      final totalVariantStock = nextVariants.fold<double>(0.0, (s, v) => s + v.stock);
      updated = base.copyWith(
        variants: nextVariants,
        stock: totalVariantStock,
        availability: totalVariantStock > 0 ? 'In Stock' : 'Out of Stock',
      );
    } else {
      final nextStock = absoluteStockUnits != null
          ? (absoluteStockUnits < 0 ? 0.0 : absoluteStockUnits)
          : (base.stock + (stockDeltaUnits ?? 0.0)).clamp(0.0, 1e12).toDouble();
      updated = base.copyWith(
        stock: nextStock,
        purchaseRate: purchaseRate != null && purchaseRate >= 0 ? purchaseRate : base.purchaseRate,
        rate: saleRate != null && saleRate >= 0 ? saleRate : base.rate,
        mrp: mrp != null && mrp >= 0 ? mrp : base.mrp,
        gstPercent: gstPercent != null && gstPercent >= 0 ? gstPercent : base.gstPercent,
        availability: nextStock > 0 ? 'In Stock' : 'Out of Stock',
      );
    }

    addCustomProduct(updated);
    return (product: updated, batch: touchedBatch);
  }

  /// Atomically adjusts stock (delta or absolute units) and optionally updates rates/GST
  /// for a standalone SKU, pack variant, or batch. Automatically promotes a built-in
  /// Dabur catalog item into `_customProducts` so overrides persist cleanly.
  static CatalogProduct? applyStockAndRates({
    required String productId,
    String? variantLabel,
    String? batchId,
    String? batchNo,
    double? stockDeltaUnits,
    double? absoluteStockUnits,
    double? purchaseRate,
    double? saleRate,
    double? mrp,
    double? gstPercent,
    bool autoCreateBatchOnRateChange = false,
    String? batchSupplier,
    DateTime? batchDate,
    String? batchNotes,
  }) {
    if (findProductById(productId) == null) return null;
    return applyStockAndRatesDetailed(
      productId: productId,
      variantLabel: variantLabel,
      batchId: batchId,
      batchNo: batchNo,
      stockDeltaUnits: stockDeltaUnits,
      absoluteStockUnits: absoluteStockUnits,
      purchaseRate: purchaseRate,
      saleRate: saleRate,
      mrp: mrp,
      gstPercent: gstPercent,
      autoCreateBatchOnRateChange: autoCreateBatchOnRateChange,
      batchSupplier: batchSupplier,
      batchDate: batchDate,
      batchNotes: batchNotes,
    ).product;
  }

  /// Adds or edits a batch on [productId], preserving any existing unbatched stock as Batch 1
  /// when the first explicit batch is added, and syncing total product stock & active rate.
  static CatalogProduct? upsertProductBatch({
    required String productId,
    required ProductBatch batch,
  }) {
    final base = findProductById(productId);
    if (base == null) return null;
    final batches = List<ProductBatch>.from(base.batches);

    // Preserve pre-existing unbatched stock as Batch 1 so old-rate inventory is never lost
    if (batches.isEmpty && base.stock > 0.0001) {
      batches.add(
        ProductBatch(
          id: 'b_${base.id}_seed1',
          batchNo: ProductBatch.generateBatchNo(
            purchaseRate: base.purchaseRate,
            saleRate: base.rate,
            existingBatches: batches,
          ),
          purchaseRate: base.purchaseRate,
          saleRate: base.rate,
          mrp: base.mrp,
          gstPercent: base.gstPercent,
          stock: base.stock,
          notes: 'Previous Stock Batch',
        ),
      );
    }

    final idx = batches.indexWhere((b) => b.id == batch.id);
    final normalizedNo = batch.batchNo.trim().isNotEmpty
        ? batch.batchNo.trim()
        : ProductBatch.generateBatchNo(
            purchaseRate: batch.purchaseRate,
            saleRate: batch.saleRate,
            existingBatches: batches.where((b) => b.id != batch.id),
          );
    final finalBatch = batch.copyWith(batchNo: normalizedNo);
    if (idx != -1) {
      batches[idx] = finalBatch;
    } else {
      batches.add(finalBatch);
    }

    final totalStock = batches.fold<double>(0.0, (s, b) => s + b.stock);
    final active = batches.firstWhere(
      (b) => b.stock > 0.0001,
      orElse: () => batches.last,
    );
    final updated = base.copyWith(
      batches: batches,
      stock: totalStock,
      purchaseRate: active.purchaseRate > 0 ? active.purchaseRate : base.purchaseRate,
      rate: active.saleRate > 0 ? active.saleRate : base.rate,
      mrp: active.mrp > 0 ? active.mrp : base.mrp,
      gstPercent: active.gstPercent > 0 ? active.gstPercent : base.gstPercent,
      availability: totalStock > 0 ? 'In Stock' : 'Out of Stock',
    );
    addCustomProduct(updated);
    return updated;
  }

  static CatalogProduct? deleteProductBatch({
    required String productId,
    required String batchId,
  }) {
    final base = findProductById(productId);
    if (base == null) return null;
    final batches = base.batches.where((b) => b.id != batchId).toList();
    final totalStock = batches.fold<double>(0.0, (s, b) => s + b.stock);
    final active = batches.isEmpty
        ? null
        : batches.firstWhere(
            (b) => b.stock > 0.0001,
            orElse: () => batches.last,
          );
    final updated = base.copyWith(
      batches: batches,
      stock: totalStock,
      purchaseRate: active != null && active.purchaseRate > 0
          ? active.purchaseRate
          : base.purchaseRate,
      rate: active != null && active.saleRate > 0 ? active.saleRate : base.rate,
      availability: totalStock > 0 ? 'In Stock' : 'Out of Stock',
    );
    addCustomProduct(updated);
    return updated;
  }

  /// Registers / updates / removes explicit taxonomy labels so Company, Category
  /// and Subcategory hierarchies can be managed cleanly even without SKUs yet.
  static void setTaxonomyOverrides({
    Iterable<String> extraCompanies = const [],
    Iterable<String> extraCategories = const [],
    Iterable<String> extraSubcategories = const [],
    Iterable<String> hiddenCompanies = const [],
  }) {
    _extraCompanies
      ..clear()
      ..addAll(extraCompanies.where((e) => e.trim().isNotEmpty));
    _extraCategories
      ..clear()
      ..addAll(extraCategories.where((e) => e.trim().isNotEmpty));
    _extraSubcategories
      ..clear()
      ..addAll(extraSubcategories.where((e) => e.trim().isNotEmpty));
    _hiddenCompanies
      ..clear()
      ..addAll(hiddenCompanies.where((e) => e.trim().isNotEmpty));
  }

  static List<String> get extraCompanies => List.unmodifiable(_extraCompanies);
  static List<String> get extraCategories => List.unmodifiable(_extraCategories);
  static List<String> get extraSubcategories => List.unmodifiable(_extraSubcategories);
  static Set<String> get hiddenCompanies => Set.unmodifiable(_hiddenCompanies);

  static void addExtraCompany(String name) {
    final t = name.trim();
    if (t.isEmpty) return;
    _hiddenCompanies.removeWhere((c) => c.toLowerCase() == t.toLowerCase());
    if (!_extraCompanies.any((c) => c.toLowerCase() == t.toLowerCase())) {
      _extraCompanies.add(t);
    }
  }

  static void hideCompany(String name) {
    final t = name.trim();
    if (t.isEmpty) return;
    _extraCompanies.removeWhere((c) => c.toLowerCase() == t.toLowerCase());
    _hiddenCompanies.add(t);
  }

  static void addExtraCategory(String name) {
    final t = name.trim();
    if (t.isEmpty) return;
    if (!_extraCategories.any((c) => c.toLowerCase() == t.toLowerCase())) {
      _extraCategories.add(t);
    }
  }

  static void removeExtraCategory(String name) {
    _extraCategories.removeWhere((c) => c.toLowerCase() == name.trim().toLowerCase());
  }

  static void addExtraSubcategory(String name) {
    final t = name.trim();
    if (t.isEmpty) return;
    if (!_extraSubcategories.any((c) => c.toLowerCase() == t.toLowerCase())) {
      _extraSubcategories.add(t);
    }
  }

  static void removeExtraSubcategory(String name) {
    _extraSubcategories.removeWhere((c) => c.toLowerCase() == name.trim().toLowerCase());
  }

  /// Automatically resolves a matching bundled catalog image from [productName]
  /// or returns a deterministic `'auto:...'` pack graphic URI when no bundled
  /// asset matches.
  static String suggestAutoPhotoUrl(
    String productName, {
    String company = '',
    String category = '',
  }) {
    final trimmed = productName.trim();
    if (trimmed.isEmpty) return '';

    final tokens = trimmed
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.length >= 3 && w != 'mrp' && w != 'pcs' && w != 'box')
        .toSet();

    if (tokens.isNotEmpty) {
      CatalogProduct? bestMatch;
      int bestScore = 0;
      for (final p in allProducts) {
        final photo = p.photoUrl?.trim() ?? '';
        if (!photo.startsWith('asset:')) continue;
        final pWords = p.name
            .toLowerCase()
            .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
            .split(RegExp(r'\s+'))
            .where((w) => w.length >= 3)
            .toSet();
        int score = 0;
        for (final t in tokens) {
          if (pWords.contains(t)) score += 2;
        }
        if (score > bestScore) {
          bestScore = score;
          bestMatch = p;
        }
      }
      if (bestMatch != null && bestScore >= 3) {
        return bestMatch.photoUrl!;
      }
    }

    return 'auto:${Uri.encodeComponent(trimmed)}|${Uri.encodeComponent(company.trim())}|${Uri.encodeComponent(category.trim())}';
  }
}
