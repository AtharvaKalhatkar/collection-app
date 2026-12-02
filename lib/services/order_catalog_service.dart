import '../data/dabur_catalog_data.dart';
import '../models/order_model.dart';

class OrderCatalogService {
  static const String purva = 'Purva Enterprises';
  static const String manas = 'Manas Sales';

  // Default companies if user has not entered any products yet
  static const Map<String, List<String>> companiesByFirm = {
    purva: ['Wipro', 'Fena', 'Funfood', 'Imami'],
    manas: ['Racket', 'Imami', 'Dabar', 'Cadbury', 'Gowardhan'],
  };

  static const List<String> defaultCompanies = ['Fena', 'Wipro', 'Purva Enterprises', 'Manas Sales'];
  static const List<String> defaultCategories = ['HC', 'PC', 'FC'];
  static const List<String> defaultSubcategories = ['NSB', 'NSP', 'General'];

  static const List<String> availableUnits = ['Pcs', 'Outer', 'Box', 'Nodes'];

  // Dynamic custom products added/edited by user (stored locally & synced to Supabase)
  static final List<CatalogProduct> _customProducts = [];

  // Hidden/deleted built-in or catalog product IDs (synced across devices)
  static final Set<String> _hiddenProductIds = {};

  // Built-in Dabur catalog (zero Supabase DB/egress footprint, bundled local images)
  static const List<CatalogProduct> catalog = daburBuiltInCatalog;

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

  /// Merges built-in catalog with user overrides cleanly so edited built-in
  /// SKUs replace their built-in counterpart without creating duplicates.
  static List<CatalogProduct> get allProducts {
    final customById = {for (final p in _customProducts) p.id: p};
    final seenIds = <String>{};
    final merged = <CatalogProduct>[];
    for (final base in catalog) {
      if (_hiddenProductIds.contains(base.id)) continue;
      final override = customById[base.id];
      final item = override ?? base;
      if (_hiddenProductIds.contains(item.id)) continue;
      seenIds.add(item.id);
      merged.add(item);
    }
    for (final custom in _customProducts) {
      if (_hiddenProductIds.contains(custom.id)) continue;
      if (!seenIds.contains(custom.id)) {
        merged.add(custom);
      }
    }
    return merged;
  }

  static List<String> getCompanies([String? firm]) {
    final bool allFirms = firm == null || firm.trim().isEmpty || firm == 'All';
    final List<String> base = allFirms
        ? <String>[
            for (final list in companiesByFirm.values) ...list,
          ]
        : List<String>.from(companiesByFirm[firm] ?? defaultCompanies);

    void addUnique(String comp) {
      final trimmed = comp.trim();
      if (trimmed.isEmpty) return;
      if (!base.any((c) => c.toLowerCase() == trimmed.toLowerCase())) {
        base.add(trimmed);
      }
    }

    if (allFirms) {
      for (final c in defaultCompanies) {
        addUnique(c);
      }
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
    if (categories.isEmpty) {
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
    if (subcategories.isEmpty) {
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
            p.variants.any((v) => v.label.toLowerCase().contains(q)) ||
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

  /// Returns live stock in base units for a product (or specific pack variant).
  static double getLiveStock(String productId, {String? variantLabel}) {
    final p = findProductById(productId);
    if (p == null) return 0.0;
    if (p.hasVariants) {
      final v = p.variantByLabel(variantLabel);
      return v?.stock ?? p.stock;
    }
    return p.stock;
  }

  /// Returns live effective pricing, GST, and packaging for a product/variant.
  static ({
    double rate,
    double purchaseRate,
    double mrp,
    double gstPercent,
    int unitsPerCase,
    String unit,
  }) getLivePricing(String productId, {String? variantLabel}) {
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
    final resolved = p.hasVariants ? p.resolveVariant(p.variantByLabel(variantLabel)) : p;
    return (
      rate: resolved.rate,
      purchaseRate: resolved.purchaseRate,
      mrp: resolved.mrp,
      gstPercent: resolved.gstPercent,
      unitsPerCase: resolved.unitsPerCase > 0 ? resolved.unitsPerCase : 24,
      unit: resolved.defaultUnit,
    );
  }

  /// Atomically adjusts stock (delta or absolute units) and optionally updates rates/GST
  /// for a standalone SKU or a specific pack variant. Automatically promotes a built-in
  /// Dabur catalog item into `_customProducts` so overrides persist cleanly.
  static CatalogProduct? applyStockAndRates({
    required String productId,
    String? variantLabel,
    double? stockDeltaUnits,
    double? absoluteStockUnits,
    double? purchaseRate,
    double? saleRate,
    double? mrp,
    double? gstPercent,
  }) {
    final base = findProductById(productId);
    if (base == null) return null;

    CatalogProduct updated;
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
    return updated;
  }
}
