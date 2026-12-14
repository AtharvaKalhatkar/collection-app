import '../data/manas_catalog_data.dart';
import '../data/purva_catalog_data.dart';
import '../data/purva_tax_rates_data.dart';
import '../data/tally_stock_names_data.dart';
import '../models/order_model.dart';

typedef _ProductSearchCorpus = ({
  String spaced,
  String compact,
  String coreText,
});

class OrderCatalogService {
  static const String purva = 'Purva Enterprises';
  static const String manas = 'Manas Sales';

  static bool _batchTrackingDisabledFor(CatalogProduct product) {
    final firm = product.firm.trim().toLowerCase();
    return firm == purva.toLowerCase() || firm == manas.toLowerCase();
  }

  // Active companies per firm (exact companies from Purva & Manas catalogs)
  static const Map<String, List<String>> companiesByFirm = {
    purva: ['Wipro', 'Fena', 'Emami', 'Funfoods'],
    manas: ['Cadbury', 'Dabur', 'Gowardhan', 'Reckitt', 'Maha Tea'],
  };

  static const List<String> defaultCompanies = [
    'Wipro',
    'Fena',
    'Emami',
    'Funfoods',
  ];
  static const List<String> defaultCategories = [];
  static const List<String> defaultSubcategories = [];

  static const List<String> availableUnits = ['Pcs', 'Outer', 'Box', 'Nodes'];

  // Dynamic custom products added/edited by user (stored locally & synced to Supabase)
  static final List<CatalogProduct> _customProducts = [];
  static List<CatalogProduct>? _allProductsCache;
  static int _catalogRevision = 0;
  static final Map<(CatalogProduct, ProductPackVariant?), _ProductSearchCorpus>
  _searchCorpusCache = {};
  static final Map<String, RegExp> _numericTokenPatternCache = {};
  static final Map<String, RegExp> _digitStartTokenPatternCache = {};

  // Hidden/deleted built-in or catalog product IDs (synced across devices)
  static final Set<String> _hiddenProductIds = {};

  // Live open-order stock reservations (unbilled & non-cancelled SalesOrders)
  static final Map<String, double> _reservedByProductVariant = {};
  static final Map<String, Map<String, double>> _reservedByOrder = {};

  // Explicit taxonomy nodes (companies / categories / subcategories added or hidden
  // even before products are created or when built-in defaults are removed)
  static final List<String> _extraCompanies = [];
  static final List<String> _extraCategories = [];
  static final List<String> _extraSubcategories = [];
  static final Set<String> _hiddenCompanies = {};

  // Built-in Purva Enterprises & Manas Sales catalogs (0 KB cloud DB egress)
  static const List<CatalogProduct> catalog = [
    ...purvaBuiltInCatalog,
    ...manasBuiltInCatalog,
  ];

  static bool isBuiltInProduct(String productId) =>
      catalog.any((p) => p.id == productId);

  static Set<String> get hiddenProductIds =>
      Set.unmodifiable(_hiddenProductIds);

  static int get catalogRevision => _catalogRevision;

  static void _invalidateCatalogSearchData() {
    _allProductsCache = null;
    _searchCorpusCache.clear();
    _catalogRevision++;
  }

  static void setHiddenProductIds(Iterable<String> ids) {
    _hiddenProductIds
      ..clear()
      ..addAll(ids.where((e) => e.trim().isNotEmpty));
    _invalidateCatalogSearchData();
  }

  /// Fills missing GST% / HSN on Purva products using the official
  /// `HSN & GST rate Purva.xlsx` master keyed by Tally stock item name.
  /// Existing non-zero values are never overwritten.
  static CatalogProduct applyPurvaTaxDefaults(CatalogProduct product) {
    if (product.firm.trim().toLowerCase() != purva.toLowerCase() ||
        !product.gstApplicable) {
      return product;
    }
    CatalogProduct? base;
    if (isBuiltInProduct(product.id)) {
      for (final p in catalog) {
        if (p.id == product.id) {
          base = p;
          break;
        }
      }
    }

    var variantsChanged = false;
    final nextVariants = product.variants.map((variant) {
      final tax =
          purvaTaxByTallyStockName[product
              .tallyDisplayName(variant)
              .trim()
              .toUpperCase()];
      final nextGst = variant.gstPercent > 0
          ? variant.gstPercent
          : (tax?.gstPercent ?? base?.gstPercent ?? 0.0);
      final nextHsn = variant.hsnCode.trim().isNotEmpty
          ? variant.hsnCode
          : (tax?.hsnCode ?? base?.hsnCode ?? '');
      if (nextGst == variant.gstPercent && nextHsn == variant.hsnCode) {
        return variant;
      }
      variantsChanged = true;
      return variant.copyWith(gstPercent: nextGst, hsnCode: nextHsn);
    }).toList();

    var fallbackGst = base?.gstPercent ?? 0.0;
    var fallbackHsn = base?.hsnCode ?? '';
    for (final variant in nextVariants) {
      if (fallbackGst <= 0 && variant.gstPercent > 0) {
        fallbackGst = variant.gstPercent;
      }
      if (fallbackHsn.trim().isEmpty && variant.hsnCode.trim().isNotEmpty) {
        fallbackHsn = variant.hsnCode;
      }
    }
    if (fallbackGst <= 0 || fallbackHsn.trim().isEmpty) {
      final tax =
          purvaTaxByTallyStockName[product
              .tallyDisplayName()
              .trim()
              .toUpperCase()];
      if (tax != null) {
        if (fallbackGst <= 0) fallbackGst = tax.gstPercent;
        if (fallbackHsn.trim().isEmpty) fallbackHsn = tax.hsnCode;
      }
    }

    final nextGst = product.gstPercent > 0 ? product.gstPercent : fallbackGst;
    final nextHsn = product.hsnCode.trim().isNotEmpty
        ? product.hsnCode
        : fallbackHsn;
    if (!variantsChanged &&
        nextGst == product.gstPercent &&
        nextHsn == product.hsnCode) {
      return product;
    }
    return product.copyWith(
      gstPercent: nextGst,
      hsnCode: nextHsn,
      variants: nextVariants,
    );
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
    final List<CatalogProduct> deduped = [];
    final Map<String, int> idxById = {};
    final Map<String, int> idxBySku = {};

    bool shouldReplaceSkuTwin(
      CatalogProduct existing,
      CatalogProduct incoming,
    ) {
      final exBuiltIn = isBuiltInProduct(existing.id);
      final inBuiltIn = isBuiltInProduct(incoming.id);
      if (inBuiltIn && !exBuiltIn) return true;
      if (exBuiltIn && !inBuiltIn) return false;
      final exHasData =
          existing.stock > 0 ||
          existing.batches.isNotEmpty ||
          existing.variants.any((v) => v.stock > 0);
      final inHasData =
          incoming.stock > 0 ||
          incoming.batches.isNotEmpty ||
          incoming.variants.any((v) => v.stock > 0);
      if (inHasData && !exHasData) return true;
      if (exHasData && !inHasData) return false;
      return true; // prefer latest entry
    }

    for (final incoming in products) {
      final tracked = _batchTrackingDisabledFor(incoming)
          ? incoming.withoutBatchTracking()
          : incoming;
      final p = applyPurvaTaxDefaults(tracked);
      final key = skuKey(p);
      final exIdIdx = idxById[p.id];
      if (exIdIdx != null) {
        deduped[exIdIdx] = p;
        idxBySku[key] = exIdIdx;
        continue;
      }
      final exSkuIdx = idxBySku[key];
      if (exSkuIdx != null) {
        final existing = deduped[exSkuIdx];
        if (shouldReplaceSkuTwin(existing, p)) {
          idxById.remove(existing.id);
          deduped[exSkuIdx] = p;
          idxById[p.id] = exSkuIdx;
        }
        continue;
      }
      final nextIdx = deduped.length;
      deduped.add(p);
      idxById[p.id] = nextIdx;
      idxBySku[key] = nextIdx;
    }
    _customProducts.addAll(deduped);
    _invalidateCatalogSearchData();
  }

  static void addCustomProduct(CatalogProduct product) {
    final tracked = _batchTrackingDisabledFor(product)
        ? product.withoutBatchTracking()
        : product;
    final normalized = applyPurvaTaxDefaults(tracked);
    _hiddenProductIds.remove(normalized.id);
    final key = skuKey(normalized);
    _customProducts.removeWhere(
      (p) => p.id == normalized.id || skuKey(p) == key,
    );
    _customProducts.add(normalized);
    _invalidateCatalogSearchData();
  }

  static void deleteCustomProduct(String productId) {
    _customProducts.removeWhere((p) => p.id == productId);
    if (isBuiltInProduct(productId)) {
      _hiddenProductIds.add(productId);
    }
    _invalidateCatalogSearchData();
  }

  static List<CatalogProduct> get customProducts =>
      List.unmodifiable(_customProducts);

  /// Merges built-in catalog with user overrides cleanly so custom/edited SKUs
  /// appear prominently first without creating duplicates.
  static List<CatalogProduct> get allProducts => List.of(_catalogSnapshot);

  static List<CatalogProduct> get _catalogSnapshot {
    final cached = _allProductsCache;
    if (cached != null) return cached;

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
    final snapshot = List<CatalogProduct>.unmodifiable(merged);
    _allProductsCache = snapshot;
    return snapshot;
  }

  static ({String? firm, String? company, String name}) _parseScopedNode(
    String raw,
  ) {
    final trimmed = raw.trim();
    if (!trimmed.contains('::')) {
      return (firm: null, company: null, name: trimmed);
    }
    final parts = trimmed.split('::');
    if (parts.length == 2) {
      return (firm: parts[0].trim(), company: null, name: parts[1].trim());
    }
    return (
      firm: parts[0].trim(),
      company: parts[1].trim(),
      name: parts.sublist(2).join('::').trim(),
    );
  }

  static String encodeScopedNode(String name, {String? firm, String? company}) {
    final t = name.trim();
    if (t.isEmpty) return '';
    final cleanFirm = (firm == null || firm.trim().isEmpty || firm == 'All')
        ? ''
        : firm.trim();
    final cleanComp =
        (company == null ||
            company.trim().isEmpty ||
            company == 'All' ||
            company == 'All Companies')
        ? ''
        : company.trim();
    if (cleanFirm.isNotEmpty && cleanComp.isNotEmpty) {
      return '$cleanFirm::$cleanComp::$t';
    }
    if (cleanFirm.isNotEmpty) {
      return '$cleanFirm::$t';
    }
    return t;
  }

  static bool _isCompanyHiddenForFirm(String companyName, String? firm) {
    final cNorm = companyName.trim().toLowerCase();
    final allFirms = firm == null || firm.trim().isEmpty || firm == 'All';
    for (final rawHidden in _hiddenCompanies) {
      final parsed = _parseScopedNode(rawHidden);
      if (parsed.name.toLowerCase() != cNorm) continue;
      if (parsed.firm == null || parsed.firm!.isEmpty) return true;
      if (!allFirms && parsed.firm!.toLowerCase() == firm.toLowerCase()) {
        return true;
      }
    }
    return false;
  }

  static List<String> getCompanies([String? firm]) {
    final bool allFirms = firm == null || firm.trim().isEmpty || firm == 'All';
    final List<String> base = [];

    void addUnique(String comp) {
      final trimmed = comp.trim();
      if (trimmed.isEmpty) return;
      if (_isCompanyHiddenForFirm(trimmed, firm)) return;
      if (!base.any((c) => c.toLowerCase() == trimmed.toLowerCase())) {
        base.add(trimmed);
      }
    }

    final seeded = allFirms
        ? <String>[for (final list in companiesByFirm.values) ...list]
        : List<String>.from(companiesByFirm[firm] ?? const <String>[]);
    for (final c in seeded) {
      addUnique(c);
    }
    for (final rawExtra in _extraCompanies) {
      final parsed = _parseScopedNode(rawExtra);
      if (parsed.name.isEmpty) continue;
      if (!allFirms &&
          parsed.firm != null &&
          parsed.firm!.isNotEmpty &&
          parsed.firm!.toLowerCase() != firm.toLowerCase()) {
        continue;
      }
      addUnique(parsed.name);
    }
    for (final p in allProducts) {
      if (allFirms || p.firm.toLowerCase() == firm.toLowerCase()) {
        addUnique(p.company);
      }
    }
    return base;
  }

  static List<String> getCategories([String? firm, String? company]) {
    final bool allFirms = firm == null || firm.isEmpty || firm == 'All';
    final bool allComp =
        company == null ||
        company.isEmpty ||
        company == 'All' ||
        company == 'All Companies';
    final Set<String> categories = {};
    for (final p in allProducts) {
      final firmMatch = allFirms || p.firm.toLowerCase() == firm.toLowerCase();
      final compMatch =
          allComp || p.company.toLowerCase() == company.toLowerCase();
      if (firmMatch && compMatch && p.category.trim().isNotEmpty) {
        categories.add(p.category.trim());
      }
    }
    for (final rawCat in _extraCategories) {
      final parsed = _parseScopedNode(rawCat);
      if (parsed.name.isEmpty) continue;
      if (!allFirms &&
          parsed.firm != null &&
          parsed.firm!.isNotEmpty &&
          parsed.firm!.toLowerCase() != firm.toLowerCase()) {
        continue;
      }
      if (!allComp &&
          parsed.company != null &&
          parsed.company!.isNotEmpty &&
          parsed.company!.toLowerCase() != company.toLowerCase()) {
        continue;
      }
      if (!categories.any(
        (e) => e.toLowerCase() == parsed.name.toLowerCase(),
      )) {
        categories.add(parsed.name);
      }
    }
    final list = categories.toList()..sort();
    return list;
  }

  static List<String> getSubcategories([
    String? firm,
    String? company,
    String? category,
  ]) {
    final bool allFirms = firm == null || firm.isEmpty || firm == 'All';
    final bool allComp =
        company == null ||
        company.isEmpty ||
        company == 'All' ||
        company == 'All Companies';
    final bool allCat =
        category == null ||
        category.isEmpty ||
        category == 'All' ||
        category == 'All Category';
    final Set<String> subcategories = {};
    for (final p in allProducts) {
      final firmMatch = allFirms || p.firm.toLowerCase() == firm.toLowerCase();
      final compMatch =
          allComp || p.company.toLowerCase() == company.toLowerCase();
      final catMatch =
          allCat || p.category.toLowerCase() == category.toLowerCase();
      if (firmMatch &&
          compMatch &&
          catMatch &&
          p.subcategory.trim().isNotEmpty) {
        subcategories.add(p.subcategory.trim());
      }
    }
    for (final rawSub in _extraSubcategories) {
      final parsed = _parseScopedNode(rawSub);
      if (parsed.name.isEmpty) continue;
      if (!allFirms &&
          parsed.firm != null &&
          parsed.firm!.isNotEmpty &&
          parsed.firm!.toLowerCase() != firm.toLowerCase()) {
        continue;
      }
      if (!allComp &&
          parsed.company != null &&
          parsed.company!.isNotEmpty &&
          parsed.company!.toLowerCase() != company.toLowerCase()) {
        continue;
      }
      if (!subcategories.any(
        (e) => e.toLowerCase() == parsed.name.toLowerCase(),
      )) {
        subcategories.add(parsed.name);
      }
    }
    final list = subcategories.toList()..sort();
    return list;
  }

  static final RegExp _digitStartReg = RegExp(r'^\d');
  static final RegExp _pureNumericReg = RegExp(r'^\d+(?:\.\d+)?$');
  static final RegExp _unitTokenReg = RegExp(
    r'^(\d+(?:\.\d+)?)(g|gm|ml|ltr|l|kg)$',
  );

  static const Set<String> _currencyNoiseTokens = {
    'rs',
    'inr',
    'mrp',
    'rupee',
    'rupees',
  };

  static const Map<String, List<String>> _fmcgShorthandAliases = {
    'dfc': ['dfc', 'disinfectant', 'floor cleaner', 'surface cleaner', 'lizol'],
    'dsc': ['dsc', 'dfc', 'disinfectant', 'surface cleaner', 'lizol'],
    'sfc': ['sfc', 'surface cleaner', 'dfc'],
    'dw': ['dw', 'dishwash', 'dish wash'],
    'dtg': ['dtg', 'detergent', 'det'],
    'det': ['det', 'detergent', 'dtg'],
    'pwdr': ['pwdr', 'powder', 'pdr'],
    'pdr': ['pdr', 'powder', 'pwdr'],
    'hw': ['hw', 'handwash', 'hand wash'],
    'bw': ['bw', 'bodywash', 'body wash'],
    'fw': ['fw', 'facewash', 'face wash'],
    'ho': ['ho', 'hair oil', 'hairoil'],
    'shp': ['shp', 'shampoo', 'shmp'],
    'shmp': ['shmp', 'shampoo', 'shp'],
    'tp': ['tp', 'toothpaste'],
    'liq': ['liq', 'liquid', 'ld'],
    'ld': ['ld', 'liquid', 'liq'],
    'nw': ['nw', 'new'],
    'cre': ['cre', 'cream', 'creme', 'crm'],
    'crm': ['crm', 'cream', 'creme', 'cre'],
    'jaz': ['jaz', 'jasmin', 'jasmine'],
    'jasmin': ['jasmin', 'jaz', 'jasmine'],
    'jasmine': ['jasmine', 'jasmin', 'jaz'],
    'bpr': ['bpr', 'boroplus'],
    'sntr': ['sntr', 'santoor'],
    'fna': ['fna', 'fena'],
    'hrp': ['hrp', 'harpic'],
    'dtl': ['dtl', 'dettol'],
    'lzl': ['lzl', 'lizol'],
    'cdm': ['cdm', 'cadbury', 'dairy milk'],
    'dm': ['dm', 'dairy milk', 'cadbury'],
    'blk': ['blk', 'black'],
    'org': ['org', 'orange'],
    'grn': ['grn', 'green'],
    'lmn': ['lmn', 'lemon'],
    'lem': ['lem', 'lemon'],
  };

  static String _normalizeBrandTypos(String input) {
    return input
        .toLowerCase()
        .replaceAll(RegExp(r'\bdabar\b'), 'dabur')
        .replaceAll(RegExp(r'\brack[ei]tt?\b'), 'reckitt')
        .replaceAll(RegExp(r'\bimami\b'), 'emami')
        .replaceAll(RegExp(r'\bfunfoods?\b'), 'funfoods')
        .replaceAll(RegExp(r'\bononil\b'), 'odonil')
        .replaceAll(RegExp(r'\bly[sz]ol[e]?\b'), 'lizol')
        .replaceAll(RegExp(r'\blizole\b'), 'lizol')
        .replaceAll(RegExp(r'\bharpick\b'), 'harpic')
        .replaceAll(RegExp(r'\bsantur\b'), 'santoor');
  }

  /// Normalizes a typed billing/stock search string into crisp tokens:
  /// strips currency prefixes (`rs 129`, `₹129`, `mrp 129` -> `129`) and aligns
  /// compact units (`500 ml` -> `500ml`, `50 gm` -> `50g`).
  static List<String> tokenizeProductQuery(String rawQuery) {
    var s = _normalizeBrandTypos(rawQuery.trim());
    if (s.isEmpty) return const [];
    s = s
        .replaceAll('₹', ' ')
        .replaceAll('/-', ' ')
        .replaceAllMapped(
          RegExp(r'(?:rs\.?|inr|mrp|rupees?)\s*(\d+(?:\.\d+)?)'),
          (m) => ' ${m[1]} ',
        )
        .replaceAllMapped(
          RegExp(r'(\d+(?:\.\d+)?)\s*(?:rs\.?|inr)\b'),
          (m) => ' ${m[1]} ',
        )
        .replaceAllMapped(
          RegExp(r'(\d+(?:\.\d+)?)\s*(?:gm|grms|grams|gr|g)\b'),
          (m) => ' ${m[1]}g ',
        )
        .replaceAllMapped(
          RegExp(r'(\d+(?:\.\d+)?)\s*ml\b'),
          (m) => ' ${m[1]}ml ',
        )
        .replaceAllMapped(
          RegExp(r'(\d+(?:\.\d+)?)\s*(?:ltr|ltrs|litre|litres|l)\b'),
          (m) => ' ${m[1]}ltr ',
        )
        .replaceAllMapped(
          RegExp(r'(\d+(?:\.\d+)?)\s*(?:kg|kgs)\b'),
          (m) => ' ${m[1]}kg ',
        );

    final rawParts = s
        .split(RegExp(r'[^a-z0-9.]+'))
        .map((t) => t.replaceAll(RegExp(r'^\.+|\.+$'), ''))
        .where((t) => t.isNotEmpty)
        .toList();
    if (rawParts.isEmpty) return const [];

    final nonNoise = rawParts
        .where((t) => !_currencyNoiseTokens.contains(t))
        .toList();
    return nonNoise.isNotEmpty ? nonNoise : rawParts;
  }

  /// Builds spaced & compact search strings containing SKU name, pack/variant labels,
  /// MRP/rates, company, category, HSN, and industry shorthands (e.g. `dfc`, `dw`, `hw`).
  static ({String spaced, String compact, String coreText}) buildSearchCorpus(
    CatalogProduct p, {
    ProductPackVariant? variant,
  }) {
    final cacheKey = (p, variant);
    final cached = _searchCorpusCache[cacheKey];
    if (cached != null) return cached;

    final coreParts = <String>[
      p.name,
      if (variant != null)
        variant.label
      else ...[
        p.packing,
        for (final v in p.variants) v.label,
      ],
    ];
    final extraParts = <String>[
      p.company,
      p.category,
      p.subcategory,
      p.hsnCode,
      p.firm,
      if (p.code != null && p.code!.isNotEmpty) p.code!,
    ];

    if (variant != null) {
      final tName = tallyExactStockItemNames['${p.id}|${variant.label.trim()}'];
      if (tName != null && tName.isNotEmpty) {
        extraParts.add(tName);
      }
    } else {
      final baseTally = tallyExactStockItemNames['${p.id}|'];
      if (baseTally != null && baseTally.isNotEmpty) {
        extraParts.add(baseTally);
      }
      for (final v in p.variants) {
        final tName = tallyExactStockItemNames['${p.id}|${v.label.trim()}'];
        if (tName != null && tName.isNotEmpty) {
          extraParts.add(tName);
        }
      }
    }

    void addPrice(double val) {
      if (val <= 0) return;
      extraParts.add(val % 1 == 0 ? '${val.toInt()}' : val.toStringAsFixed(2));
    }

    if (variant != null) {
      addPrice(variant.mrp);
      addPrice(variant.rate);
      addPrice(variant.purchaseRate);
    } else {
      addPrice(p.mrp);
      addPrice(p.rate);
      for (final v in p.variants) {
        addPrice(v.mrp);
      }
    }

    var coreRaw = coreParts.join(' ').toLowerCase();
    // Normalize space-separated units inside variant/product labels (`500 ml` -> `500ml`, `50 g` -> `50g`)
    coreRaw = coreRaw
        .replaceAllMapped(
          RegExp(r'(\d+(?:\.\d+)?)\s*(?:gm|grms|gr|g)\b'),
          (m) => '${m[1]}g',
        )
        .replaceAllMapped(RegExp(r'(\d+(?:\.\d+)?)\s*ml\b'), (m) => '${m[1]}ml')
        .replaceAllMapped(
          RegExp(r'(\d+(?:\.\d+)?)\s*(?:ltrs?|litres?|l)\b'),
          (m) => '${m[1]}ltr',
        )
        .replaceAllMapped(
          RegExp(r'(\d+(?:\.\d+)?)\s*kgs?\b'),
          (m) => '${m[1]}kg',
        );

    final combinedBase =
        '$coreRaw ${coreParts.join(' ')} ${extraParts.join(' ')}'.toLowerCase();
    final aliases = <String>[];
    if (combinedBase.contains('disinfectant') ||
        combinedBase.contains('floor cleaner') ||
        combinedBase.contains('surface cleaner') ||
        combinedBase.contains('lizol')) {
      aliases.add('dfc dsc sfc floor cleaner surface cleaner lzl');
    }
    if (combinedBase.contains('dishwash') ||
        combinedBase.contains('dish wash') ||
        combinedBase.contains('nip') ||
        combinedBase.contains('giffy')) {
      aliases.add('dw dishwash');
    }
    if (combinedBase.contains('detergent')) aliases.add('dtg det');
    if (combinedBase.contains('powder')) aliases.add('pwdr pdr');
    if (combinedBase.contains('liquid')) aliases.add('liq ld');
    if (combinedBase.contains('handwash') ||
        combinedBase.contains('hand wash')) {
      aliases.add('hw handwash');
    }
    if (combinedBase.contains('bodywash') ||
        combinedBase.contains('body wash')) {
      aliases.add('bw bodywash');
    }
    if (combinedBase.contains('facewash') ||
        combinedBase.contains('face wash')) {
      aliases.add('fw facewash');
    }
    if (combinedBase.contains('hair oil')) aliases.add('ho hairoil');
    if (combinedBase.contains('shampoo')) aliases.add('shp shmp');
    if (combinedBase.contains('toothpaste')) aliases.add('tp');
    if (combinedBase.contains('boroplus')) aliases.add('bpr bp');
    if (combinedBase.contains('santoor')) aliases.add('sntr sant');
    if (combinedBase.contains('fena')) aliases.add('fna');
    if (combinedBase.contains('harpic')) aliases.add('hrp har');
    if (combinedBase.contains('dettol')) aliases.add('dtl detl');
    if (combinedBase.contains('cadbury') ||
        combinedBase.contains('dairy milk')) {
      aliases.add('cdm dm');
    }
    if (combinedBase.contains('jasmin') || combinedBase.contains('jaz')) {
      aliases.add('jaz jasmin jasmine');
    }
    if (combinedBase.contains('1ltr') || combinedBase.contains('1l')) {
      aliases.add('1000ml 1l 1ltr');
    }
    if (combinedBase.contains('1000ml')) {
      aliases.add('1l 1ltr 1000ml');
    }
    if (combinedBase.contains('2ltr') || combinedBase.contains('2l')) {
      aliases.add('2000ml 2l 2ltr');
    }
    if (combinedBase.contains('5ltr') || combinedBase.contains('5l')) {
      aliases.add('5000ml 5l 5ltr');
    }

    final spaced = '$combinedBase ${aliases.join(' ')}';
    final compact = spaced.replaceAll(RegExp(r'[^a-z0-9]'), '');
    final corpus = (
      spaced: spaced,
      compact: compact,
      coreText: '$coreRaw ${coreParts.join(' ').toLowerCase()}',
    );
    _searchCorpusCache[cacheKey] = corpus;
    return corpus;
  }

  static RegExp _cachedTokenPattern(
    Map<String, RegExp> cache,
    String token,
    String pattern,
  ) {
    if (cache.length >= 128 && !cache.containsKey(token)) cache.clear();
    return cache.putIfAbsent(token, () => RegExp(pattern));
  }

  static bool _matchesRawToken(String spaced, String compact, String alt) {
    if (_pureNumericReg.hasMatch(alt)) {
      final esc = RegExp.escape(alt);
      return _cachedTokenPattern(
        _numericTokenPatternCache,
        alt,
        '(?<!\\d)$esc(?!\\d|\\.\\d)',
      ).hasMatch(spaced);
    }
    if (_digitStartReg.hasMatch(alt)) {
      final esc = RegExp.escape(alt);
      final pattern = _cachedTokenPattern(
        _digitStartTokenPatternCache,
        alt,
        '(?<!\\d)$esc',
      );
      return pattern.hasMatch(spaced) || pattern.hasMatch(compact);
    }
    return spaced.contains(alt) || compact.contains(alt);
  }

  static bool _fuzzyMatchesCoreText(String coreText, String token) {
    if (token.length < 4 ||
        _pureNumericReg.hasMatch(token) ||
        _unitTokenReg.hasMatch(token)) {
      return false;
    }

    final maxDistance = token.length >= 8 ? 2 : 1;
    final words = coreText
        .toLowerCase()
        .split(RegExp(r'[^a-z]+'))
        .where((word) => word.length >= 4);
    return words.any((word) {
      if ((word.length - token.length).abs() > maxDistance) return false;
      return _withinEditDistance(token, word, maxDistance);
    });
  }

  static bool _withinEditDistance(String left, String right, int limit) {
    final rows = List<List<int>>.generate(
      left.length + 1,
      (i) => List<int>.generate(right.length + 1, (j) => i == 0 ? j : 0),
    );
    for (var i = 1; i <= left.length; i++) {
      rows[i][0] = i;
      var rowMinimum = rows[i][0];
      for (var j = 1; j <= right.length; j++) {
        final substitutionCost = left[i - 1] == right[j - 1] ? 0 : 1;
        var distance = [
          rows[i - 1][j] + 1,
          rows[i][j - 1] + 1,
          rows[i - 1][j - 1] + substitutionCost,
        ].reduce((a, b) => a < b ? a : b);
        if (i > 1 &&
            j > 1 &&
            left[i - 1] == right[j - 2] &&
            left[i - 2] == right[j - 1]) {
          final transposed = rows[i - 2][j - 2] + 1;
          if (transposed < distance) distance = transposed;
        }
        rows[i][j] = distance;
        if (distance < rowMinimum) rowMinimum = distance;
      }
      if (rowMinimum > limit) return false;
    }
    return rows[left.length][right.length] <= limit;
  }

  static List<String> productSearchAliasesForToken(String token) =>
      _fmcgShorthandAliases[token] ?? [token];

  /// Checks whether one normalized query [token] matches a search corpus,
  /// expanding FMCG shorthand codes and equivalent metric units cleanly.
  static bool tokenMatchesCorpus(
    ({String spaced, String compact, String coreText}) corpus,
    String token,
  ) {
    if (_matchesRawToken(corpus.spaced, corpus.compact, token)) return true;

    final unitMatch = _unitTokenReg.firstMatch(token);
    if (unitMatch != null) {
      final numPart = unitMatch.group(1)!;
      final unitPart = unitMatch.group(2)!;
      final unitAlts = <String>[];
      if (unitPart == 'g' || unitPart == 'gm') {
        unitAlts.addAll(['${numPart}g', '${numPart}gm']);
      } else if (unitPart == 'l' || unitPart == 'ltr') {
        unitAlts.addAll(['${numPart}l', '${numPart}ltr']);
        final numVal = double.tryParse(numPart);
        if (numVal != null) {
          unitAlts.add('${(numVal * 1000).round()}ml');
        }
      } else if (unitPart == 'ml') {
        unitAlts.add('${numPart}ml');
        final numVal = double.tryParse(numPart);
        if (numVal != null && numVal >= 1000 && numVal % 1000 == 0) {
          final lInt = (numVal / 1000).round();
          unitAlts.addAll(['${lInt}l', '${lInt}ltr']);
        }
      } else {
        unitAlts.add('$numPart$unitPart');
      }
      for (final a in unitAlts) {
        if (_matchesRawToken(corpus.spaced, corpus.compact, a)) return true;
      }
    }

    for (final alt in productSearchAliasesForToken(token)) {
      if (alt != token &&
          _matchesRawToken(corpus.spaced, corpus.compact, alt)) {
        return true;
      }
    }
    return _fuzzyMatchesCoreText(corpus.coreText, token);
  }

  static List<CatalogProduct> getProducts({
    String? firm,
    String? company,
    String? category,
    String? subcategory,
    String? query,
  }) {
    final tokens = query != null
        ? tokenizeProductQuery(query)
        : const <String>[];
    final cleanQ = query?.toLowerCase().trim() ?? '';
    final matched = _catalogSnapshot.where((p) {
      if (firm != null &&
          firm.isNotEmpty &&
          firm != 'All' &&
          p.firm.toLowerCase() != firm.toLowerCase()) {
        return false;
      }
      if (company != null &&
          company.isNotEmpty &&
          company != 'All' &&
          company != 'All Companies' &&
          p.company.toLowerCase() != company.toLowerCase()) {
        return false;
      }
      if (category != null &&
          category.isNotEmpty &&
          category != 'All' &&
          category != 'All Category' &&
          category != 'All (Category)' &&
          p.category.toLowerCase() != category.toLowerCase()) {
        return false;
      }
      if (subcategory != null &&
          subcategory.isNotEmpty &&
          subcategory != 'All' &&
          subcategory != 'All Subcategory' &&
          p.subcategory.toLowerCase() != subcategory.toLowerCase()) {
        return false;
      }
      if (cleanQ.isNotEmpty) {
        if (tokens.isEmpty) return true;
        final corpus = buildSearchCorpus(p);
        if (tokens.every((t) => tokenMatchesCorpus(corpus, t))) return true;
        // Also check individual variant corpora so one variant's MRP/pack matches cleanly
        for (final v in p.variants) {
          final vCorpus = buildSearchCorpus(p, variant: v);
          if (tokens.every((t) => tokenMatchesCorpus(vCorpus, t))) return true;
        }
        return false;
      }
      return true;
    }).toList();

    if (cleanQ.isNotEmpty && tokens.isNotEmpty && matched.length > 1) {
      final queryNumbers = tokens.where(_pureNumericReg.hasMatch).toList();
      int productScore(CatalogProduct p) {
        final nameLower = p.name.trim().toLowerCase();
        var score = 500;
        if (nameLower == cleanQ) {
          score -= 300;
        } else if (nameLower.startsWith(cleanQ)) {
          score -= 220;
        } else if (nameLower.contains(' $cleanQ')) {
          score -= 160;
        } else if (nameLower.contains(cleanQ)) {
          score -= 120;
        }

        final coreText = buildSearchCorpus(p).coreText;
        final coreCorpus = (
          spaced: coreText,
          compact: coreText.replaceAll(RegExp(r'[^a-z0-9]'), ''),
          coreText: coreText,
        );
        final coreTokenHits = tokens
            .where((token) => tokenMatchesCorpus(coreCorpus, token))
            .length;
        score -= coreTokenHits * 250;

        // Strongly prefer products where a single variant matches every token (+ MRP).
        var hasSingleVariantMatch = !p.hasVariants;
        var hasVariantMrpMatch = false;
        if (p.hasVariants) {
          for (final v in p.variants) {
            final vCorpus = buildSearchCorpus(p, variant: v);
            if (tokens.every((t) => tokenMatchesCorpus(vCorpus, t))) {
              hasSingleVariantMatch = true;
              final mrpStr = v.mrp > 0 ? '${v.mrp.round()}' : '';
              if (queryNumbers.contains(mrpStr)) {
                hasVariantMrpMatch = true;
              }
            }
          }
        } else if (p.mrp > 0 && queryNumbers.contains('${p.mrp.round()}')) {
          hasVariantMrpMatch = true;
        }
        if (hasSingleVariantMatch) score -= 250;
        if (hasVariantMrpMatch) score -= 200;

        var nameTokenHits = 0;
        for (final t in tokens) {
          if (nameLower.contains(t)) {
            nameTokenHits++;
            continue;
          }
          final aliases = productSearchAliasesForToken(t);
          if (aliases.any(
            (alias) => alias.contains(' ') && nameLower.contains(alias),
          )) {
            nameTokenHits += 3;
          } else if (aliases.any(nameLower.contains)) {
            nameTokenHits++;
          }
        }
        score -= nameTokenHits * 30;
        return score;
      }

      matched.sort((a, b) => productScore(a).compareTo(productScore(b)));
    }
    return matched;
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

  static String _reservationKey(String productId, String? variantLabel) =>
      '${productId.trim()}::${(variantLabel ?? '').trim().toLowerCase()}';

  /// Synchronizes open-order stock reservations from active (non-Billed, non-Cancelled)
  /// SalesOrders so Order Login and Catalog screens immediately show live available stock.
  static void setReservedOrderStock(Iterable<SalesOrderModel> orders) {
    _reservedByProductVariant.clear();
    _reservedByOrder.clear();
    for (final ord in orders) {
      final st = ord.status.trim().toLowerCase();
      if (st == 'billed' || st == 'cancelled') continue;
      final ordMap = <String, double>{};
      for (final it in ord.items) {
        final qty = it.totalUnits.toDouble();
        if (qty <= 0) continue;
        final p = findProductById(it.productId);
        final resolvedVariant = (p != null && p.hasVariants)
            ? (p.variantByLabel(it.variantLabel)?.label ?? it.variantLabel)
            : it.variantLabel;
        final key = _reservationKey(it.productId, resolvedVariant);
        _reservedByProductVariant[key] =
            (_reservedByProductVariant[key] ?? 0.0) + qty;
        ordMap[key] = (ordMap[key] ?? 0.0) + qty;
      }
      if (ordMap.isNotEmpty) {
        _reservedByOrder[ord.id] = ordMap;
      }
    }
  }

  /// Returns reserved units held by active unbilled/non-cancelled orders
  /// (optionally excluding [excludingOrderId] when converting/editing that order).
  static double getReservedStock(
    String productId, {
    String? variantLabel,
    String? excludingOrderId,
  }) {
    final p = findProductById(productId);
    final resolvedVariant = (p != null && p.hasVariants)
        ? (p.variantByLabel(variantLabel)?.label ?? variantLabel)
        : variantLabel;
    final key = _reservationKey(productId, resolvedVariant);
    double total = _reservedByProductVariant[key] ?? 0.0;
    if (excludingOrderId != null && excludingOrderId.isNotEmpty) {
      total -= _reservedByOrder[excludingOrderId]?[key] ?? 0.0;
    }
    return total > 0.0 ? total : 0.0;
  }

  /// Returns physical stock in base units before deducting unbilled order reservations.
  static double getBaseStock(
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

  /// Returns live available stock in base units for a product (or variant / batch),
  /// deducting active unbilled/non-cancelled orders unless [includeOrderReservations]
  /// is false (used by godown stock allocation vs booked demand views).
  static double getLiveStock(
    String productId, {
    String? variantLabel,
    String? batchNo,
    String? batchId,
    String? excludingOrderId,
    bool includeOrderReservations = true,
  }) {
    final base = getBaseStock(
      productId,
      variantLabel: variantLabel,
      batchNo: batchNo,
      batchId: batchId,
    );
    if (!includeOrderReservations) return base;
    final reserved = getReservedStock(
      productId,
      variantLabel: variantLabel,
      excludingOrderId: excludingOrderId,
    );
    final avail = base - reserved;
    return avail > 0.0 ? avail : 0.0;
  }

  /// Returns live effective pricing, GST, HSN, and packaging for a product/variant/batch.
  static ({
    double rate,
    double purchaseRate,
    double mrp,
    double gstPercent,
    String hsnCode,
    int unitsPerCase,
    String unit,
  })
  getLivePricing(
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
        hsnCode: '',
        unitsPerCase: 24,
        unit: 'Pcs',
      );
    }
    final variantResolved = p.hasVariants
        ? p.resolveVariant(p.variantByLabel(variantLabel))
        : p;
    final batch =
        variantResolved.batchByNoOrId(batchNo, batchId: batchId) ??
        variantResolved.activeBatchForSale(variantLabel: variantLabel);
    final resolved = batch != null
        ? variantResolved.resolveBatch(batch)
        : variantResolved;
    return (
      rate: resolved.rate,
      purchaseRate: resolved.purchaseRate,
      mrp: resolved.mrp,
      gstPercent: resolved.gstPercent,
      hsnCode: resolved.hsnCode,
      unitsPerCase: resolved.unitsPerCase > 0 ? resolved.unitsPerCase : 24,
      unit: resolved.defaultUnit,
    );
  }

  /// Resolves which `ProductBatch` should own an inventory adjustment and returns
  /// the updated product + resolved batch (if batch-tracked).
  static ({CatalogProduct product, ProductBatch? batch})
  applyStockAndRatesDetailed({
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
    String? scheme,
    bool autoCreateBatchOnRateChange = false,
    bool preserveExistingBatchPrices = false,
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

    final batchTrackingAllowed = !_batchTrackingDisabledFor(base);
    final hasExplicitBatchRef =
        batchTrackingAllowed &&
        ((batchId != null && batchId.trim().isNotEmpty) ||
            (batchNo != null && batchNo.trim().isNotEmpty));

    final targetVariant = base.hasVariants
        ? base.variantByLabel(variantLabel)
        : null;
    final String? canonicalVariantLabel = base.hasVariants
        ? targetVariant?.label
        : (variantLabel != null && variantLabel.trim().isNotEmpty
              ? variantLabel.trim()
              : null);
    final String normCanonicalVar = (canonicalVariantLabel ?? '')
        .trim()
        .toLowerCase();

    bool batchMatchesVariant(
      ProductBatch b, {
      bool allowUnlabeledFallback = false,
    }) {
      if (normCanonicalVar.isEmpty) {
        return true;
      }
      final bVar = (b.variantLabel ?? '').trim().toLowerCase();
      if (bVar.isEmpty) return allowUnlabeledFallback;
      return bVar == normCanonicalVar;
    }

    // 1. Update batch list when batches already exist OR auto-batch purchase mode is enabled
    if (batchTrackingAllowed &&
        (base.hasBatches ||
            hasExplicitBatchRef ||
            autoCreateBatchOnRateChange)) {
      final batches = List<ProductBatch>.from(base.batches);

      // Seed legacy single-rate stock into an opening batch before introducing batch inward
      // so old-rate stock is always preserved accurately per variant.
      final double seedStock = base.hasVariants
          ? (targetVariant?.stock ?? 0.0)
          : base.stock;
      final bool hasBatchesForTarget = base.hasVariants
          ? batches.any(
              (b) =>
                  (b.variantLabel ?? '').trim().toLowerCase() ==
                  normCanonicalVar,
            )
          : batches.isNotEmpty;
      final double effBasePRate =
          (targetVariant != null && targetVariant.purchaseRate > 0)
          ? targetVariant.purchaseRate
          : base.purchaseRate;
      final double effBaseSRate =
          (targetVariant != null && targetVariant.rate > 0)
          ? targetVariant.rate
          : base.rate;
      final double effBaseMrp = (targetVariant != null && targetVariant.mrp > 0)
          ? targetVariant.mrp
          : base.mrp;
      final double effBaseGst =
          (targetVariant != null && targetVariant.gstPercent > 0)
          ? targetVariant.gstPercent
          : base.gstPercent;

      if (!hasBatchesForTarget &&
          seedStock > 0.0001 &&
          autoCreateBatchOnRateChange) {
        batches.add(
          ProductBatch(
            id: 'b_${base.id}_seed_${batches.length + 1}',
            batchNo: ProductBatch.generateBatchNo(
              purchaseRate: effBasePRate,
              saleRate: effBaseSRate,
              existingBatches: batches,
            ),
            purchaseRate: effBasePRate,
            saleRate: effBaseSRate,
            mrp: effBaseMrp,
            gstPercent: effBaseGst,
            stock: seedStock,
            variantLabel: canonicalVariantLabel,
            notes: 'Opening / Previous Stock Batch',
          ),
        );
      }

      if (autoCreateBatchOnRateChange && (stockDeltaUnits ?? 0.0) > 0) {
        // Purchase Inward: match an explicit batchNo OR an existing batch with the exact same price & variant
        int matchIdx = -1;
        if (hasExplicitBatchRef) {
          matchIdx = batches.indexWhere(
            (b) =>
                (batchId != null && b.id == batchId) ||
                (batchNo != null &&
                    b.batchNo.trim().toLowerCase() ==
                        batchNo.trim().toLowerCase() &&
                    batchMatchesVariant(b, allowUnlabeledFallback: true)),
          );
        }
        final double targetPRate = (purchaseRate != null && purchaseRate > 0)
            ? purchaseRate
            : effBasePRate;
        final double targetSRate = (saleRate != null && saleRate > 0)
            ? saleRate
            : effBaseSRate;
        final double targetMrp = (mrp != null && mrp > 0) ? mrp : effBaseMrp;
        final double targetGst = (gstPercent != null && gstPercent >= 0)
            ? gstPercent
            : effBaseGst;

        if (matchIdx == -1) {
          matchIdx = batches.indexWhere((b) {
            final sameVar = normCanonicalVar.isEmpty
                ? (b.variantLabel ?? '').trim().isEmpty
                : (b.variantLabel ?? '').trim().toLowerCase() ==
                      normCanonicalVar;
            final samePurchase =
                targetPRate <= 0 ||
                (b.purchaseRate - targetPRate).abs() <= 0.005;
            final sameSale =
                targetSRate <= 0 ||
                b.saleRate <= 0 ||
                (b.saleRate - targetSRate).abs() <= 0.005;
            return sameVar && samePurchase && sameSale;
          });
        }

        if (matchIdx != -1) {
          final existing = batches[matchIdx];
          final nextBatchStock = (existing.stock + (stockDeltaUnits ?? 0.0))
              .clamp(0.0, 1e12)
              .toDouble();
          touchedBatch = existing.copyWith(
            stock: nextBatchStock,
            purchaseRate: purchaseRate != null && purchaseRate > 0
                ? purchaseRate
                : existing.purchaseRate,
            saleRate: saleRate != null && saleRate > 0
                ? saleRate
                : existing.saleRate,
            mrp: mrp != null && mrp > 0 ? mrp : existing.mrp,
            gstPercent: gstPercent != null && gstPercent >= 0
                ? gstPercent
                : existing.gstPercent,
            supplierName: batchSupplier ?? existing.supplierName,
            variantLabel: canonicalVariantLabel ?? existing.variantLabel,
          );
          batches[matchIdx] = touchedBatch;
        } else {
          final resolvedBatchNo = (batchNo != null && batchNo.trim().isNotEmpty)
              ? batchNo.trim()
              : ProductBatch.generateBatchNo(
                  purchaseRate: targetPRate,
                  saleRate: targetSRate,
                  existingBatches: batches,
                );
          final nextBatchStock = (stockDeltaUnits ?? 0.0)
              .clamp(0.0, 1e12)
              .toDouble();
          touchedBatch = ProductBatch(
            id: (batchId != null && batchId.trim().isNotEmpty)
                ? batchId.trim()
                : 'b_${base.id}_${DateTime.now().microsecondsSinceEpoch}',
            batchNo: resolvedBatchNo,
            purchaseRate: targetPRate,
            saleRate: targetSRate,
            mrp: targetMrp,
            gstPercent: targetGst,
            stock: nextBatchStock,
            supplierName: batchSupplier,
            variantLabel: canonicalVariantLabel,
            receivedDate: batchDate ?? DateTime.now(),
            notes: batchNotes,
          );
          batches.add(touchedBatch);
        }
      } else if (batches.isNotEmpty) {
        // Explicit batch adjustment, Sales deduction (with FIFO spillover), Stock/Rate edit, or Purchase reversal
        final strictVariantIndices = <int>[
          for (int i = 0; i < batches.length; i++)
            if (batchMatchesVariant(batches[i], allowUnlabeledFallback: false))
              i,
        ];
        final candidateIndices = strictVariantIndices.isNotEmpty
            ? strictVariantIndices
            : (!base.hasVariants
                  ? [for (int i = 0; i < batches.length; i++) i]
                  : [
                      for (int i = 0; i < batches.length; i++)
                        if (batchMatchesVariant(
                          batches[i],
                          allowUnlabeledFallback: true,
                        ))
                          i,
                    ]);

        int explicitIdx = -1;
        if (hasExplicitBatchRef) {
          explicitIdx = batches.indexWhere(
            (b) =>
                (batchId != null && b.id == batchId) ||
                (batchNo != null &&
                    b.batchNo.trim().toLowerCase() ==
                        batchNo.trim().toLowerCase() &&
                    batchMatchesVariant(b, allowUnlabeledFallback: true)),
          );
        }

        if (absoluteStockUnits != null) {
          final double nextTargetStock = absoluteStockUnits < 0
              ? 0.0
              : absoluteStockUnits;
          if (explicitIdx != -1) {
            final existing = batches[explicitIdx];
            touchedBatch = existing.copyWith(
              stock: nextTargetStock,
              purchaseRate: purchaseRate != null && purchaseRate >= 0
                  ? purchaseRate
                  : existing.purchaseRate,
              saleRate: saleRate != null && saleRate >= 0
                  ? saleRate
                  : existing.saleRate,
              mrp: mrp != null && mrp >= 0 ? mrp : existing.mrp,
              gstPercent: gstPercent != null && gstPercent >= 0
                  ? gstPercent
                  : existing.gstPercent,
            );
            batches[explicitIdx] = touchedBatch;
          } else if (candidateIndices.isNotEmpty) {
            final double curVarTotal = candidateIndices.fold<double>(
              0.0,
              (s, idx) => s + batches[idx].stock,
            );
            final double diff = nextTargetStock - curVarTotal;
            int activeIdx = candidateIndices.firstWhere(
              (idx) => batches[idx].stock > 0.0001,
              orElse: () => candidateIndices.last,
            );
            final active = batches[activeIdx];
            // Per Master Hub rule: when editing Master Stock/Rate (preserveExistingBatchPrices: true),
            // keep existing historical batch lot prices unchanged and update Master/future rates instead.
            final updatedRatesBatch = preserveExistingBatchPrices
                ? active
                : active.copyWith(
                    purchaseRate: purchaseRate != null && purchaseRate >= 0
                        ? purchaseRate
                        : active.purchaseRate,
                    saleRate: saleRate != null && saleRate >= 0
                        ? saleRate
                        : active.saleRate,
                    mrp: mrp != null && mrp >= 0 ? mrp : active.mrp,
                    gstPercent: gstPercent != null && gstPercent >= 0
                        ? gstPercent
                        : active.gstPercent,
                  );
            batches[activeIdx] = updatedRatesBatch;
            touchedBatch = updatedRatesBatch;

            if (diff > 0.0001) {
              touchedBatch = updatedRatesBatch.copyWith(
                stock: (updatedRatesBatch.stock + diff)
                    .clamp(0.0, 1e12)
                    .toDouble(),
              );
              batches[activeIdx] = touchedBatch;
            } else if (diff < -0.0001) {
              double toDeduct = -diff;
              for (final idx in candidateIndices) {
                if (toDeduct <= 0.0001) break;
                final b = batches[idx];
                if (b.stock <= 0) continue;
                final take = b.stock >= toDeduct ? toDeduct : b.stock;
                batches[idx] = b.copyWith(stock: b.stock - take);
                touchedBatch ??= batches[idx];
                toDeduct -= take;
              }
            }
          }
        } else if (stockDeltaUnits != null && stockDeltaUnits < 0) {
          double remainingToDeduct = -stockDeltaUnits;
          if (explicitIdx != -1) {
            final b = batches[explicitIdx];
            final take = b.stock >= remainingToDeduct
                ? remainingToDeduct
                : b.stock;
            if (take > 0) {
              batches[explicitIdx] = b.copyWith(stock: b.stock - take);
              touchedBatch = batches[explicitIdx];
              remainingToDeduct -= take;
            }
          }
          // Spillover FIFO across remaining batches of the targeted variant/product
          for (final idx in candidateIndices) {
            if (remainingToDeduct <= 0.0001) break;
            if (idx == explicitIdx) continue;
            final b = batches[idx];
            if (b.stock <= 0) continue;
            final take = b.stock >= remainingToDeduct
                ? remainingToDeduct
                : b.stock;
            batches[idx] = b.copyWith(stock: b.stock - take);
            touchedBatch ??= batches[idx];
            remainingToDeduct -= take;
          }
        } else if (stockDeltaUnits != null && stockDeltaUnits > 0) {
          if (explicitIdx != -1) {
            final existing = batches[explicitIdx];
            touchedBatch = existing.copyWith(
              stock: (existing.stock + stockDeltaUnits)
                  .clamp(0.0, 1e12)
                  .toDouble(),
              purchaseRate: purchaseRate != null && purchaseRate >= 0
                  ? purchaseRate
                  : existing.purchaseRate,
              saleRate: saleRate != null && saleRate >= 0
                  ? saleRate
                  : existing.saleRate,
              mrp: mrp != null && mrp >= 0 ? mrp : existing.mrp,
              gstPercent: gstPercent != null && gstPercent >= 0
                  ? gstPercent
                  : existing.gstPercent,
            );
            batches[explicitIdx] = touchedBatch;
          } else if (candidateIndices.isNotEmpty) {
            final int targetIdx = candidateIndices.firstWhere(
              (idx) => batches[idx].stock > 0,
              orElse: () => candidateIndices.first,
            );
            final existing = batches[targetIdx];
            touchedBatch = existing.copyWith(
              stock: (existing.stock + stockDeltaUnits)
                  .clamp(0.0, 1e12)
                  .toDouble(),
            );
            batches[targetIdx] = touchedBatch;
          } else {
            // Restore qty into a recovered batch so bill deletions/edits never lose units
            touchedBatch = ProductBatch(
              id: (batchId != null && batchId.trim().isNotEmpty)
                  ? batchId.trim()
                  : 'b_${base.id}_restored_${DateTime.now().microsecondsSinceEpoch}',
              batchNo: (batchNo != null && batchNo.trim().isNotEmpty)
                  ? batchNo.trim()
                  : ProductBatch.generateBatchNo(
                      purchaseRate: effBasePRate,
                      saleRate: effBaseSRate,
                      existingBatches: batches,
                    ),
              purchaseRate: purchaseRate != null && purchaseRate >= 0
                  ? purchaseRate
                  : effBasePRate,
              saleRate: saleRate != null && saleRate >= 0
                  ? saleRate
                  : effBaseSRate,
              mrp: mrp != null && mrp >= 0 ? mrp : effBaseMrp,
              gstPercent: gstPercent != null && gstPercent >= 0
                  ? gstPercent
                  : effBaseGst,
              stock: stockDeltaUnits.clamp(0.0, 1e12).toDouble(),
              variantLabel: canonicalVariantLabel,
              notes: 'Restored on Sales Bill Edit / Cancellation',
            );
            batches.add(touchedBatch);
          }
        } else if (explicitIdx != -1) {
          // Rate/GST-only update on explicit batch
          final existing = batches[explicitIdx];
          touchedBatch = existing.copyWith(
            purchaseRate: purchaseRate != null && purchaseRate >= 0
                ? purchaseRate
                : existing.purchaseRate,
            saleRate: saleRate != null && saleRate >= 0
                ? saleRate
                : existing.saleRate,
            mrp: mrp != null && mrp >= 0 ? mrp : existing.mrp,
            gstPercent: gstPercent != null && gstPercent >= 0
                ? gstPercent
                : existing.gstPercent,
          );
          batches[explicitIdx] = touchedBatch;
        }
      }

      if (batches.isNotEmpty) {
        final nextVariants = base.hasVariants
            ? base.variants.map((v) {
                final vNorm = v.label.trim().toLowerCase();
                final vBatches = batches
                    .where(
                      (b) =>
                          (b.variantLabel ?? '').trim().toLowerCase() == vNorm,
                    )
                    .toList();
                if (vBatches.isNotEmpty) {
                  final vStock = vBatches.fold<double>(
                    0.0,
                    (s, b) => s + b.stock,
                  );
                  final vActive = vBatches.firstWhere(
                    (b) => b.stock > 0.0001,
                    orElse: () => vBatches.last,
                  );
                  final isTargetedVariant = normCanonicalVar.isEmpty
                      ? base.variants.indexOf(v) == 0
                      : vNorm == normCanonicalVar;
                  if (preserveExistingBatchPrices && isTargetedVariant) {
                    return v.copyWith(
                      stock: vStock,
                      purchaseRate: purchaseRate != null && purchaseRate >= 0
                          ? purchaseRate
                          : v.purchaseRate,
                      rate: saleRate != null && saleRate >= 0
                          ? saleRate
                          : v.rate,
                      mrp: mrp != null && mrp >= 0 ? mrp : v.mrp,
                      gstPercent: gstPercent != null && gstPercent >= 0
                          ? gstPercent
                          : v.gstPercent,
                      scheme: scheme ?? v.scheme,
                    );
                  }
                  return v.copyWith(
                    stock: vStock,
                    purchaseRate: vActive.purchaseRate > 0
                        ? vActive.purchaseRate
                        : v.purchaseRate,
                    rate: vActive.saleRate > 0 ? vActive.saleRate : v.rate,
                    mrp: vActive.mrp > 0 ? vActive.mrp : v.mrp,
                    gstPercent: vActive.gstPercent > 0
                        ? vActive.gstPercent
                        : v.gstPercent,
                    scheme: (isTargetedVariant && scheme != null)
                        ? scheme
                        : v.scheme,
                  );
                }
                // Unbatched variant in a partially-batched product (e.g. Sales or Quick Edit)
                if (normCanonicalVar.isNotEmpty && vNorm == normCanonicalVar) {
                  final nextStock = absoluteStockUnits != null
                      ? (absoluteStockUnits < 0 ? 0.0 : absoluteStockUnits)
                      : (v.stock + (stockDeltaUnits ?? 0.0))
                            .clamp(0.0, 1e12)
                            .toDouble();
                  return v.copyWith(
                    stock: nextStock,
                    purchaseRate: purchaseRate != null && purchaseRate >= 0
                        ? purchaseRate
                        : v.purchaseRate,
                    rate: saleRate != null && saleRate >= 0 ? saleRate : v.rate,
                    mrp: mrp != null && mrp >= 0 ? mrp : v.mrp,
                    gstPercent: gstPercent != null && gstPercent >= 0
                        ? gstPercent
                        : v.gstPercent,
                    scheme: scheme ?? v.scheme,
                  );
                }
                return v;
              }).toList()
            : base.variants;

        final batchTotalStock = batches.fold<double>(
          0.0,
          (s, b) => s + b.stock,
        );
        final variantTotalStock = nextVariants.fold<double>(
          0.0,
          (s, v) => s + v.stock,
        );
        final sumStock = base.hasVariants
            ? (variantTotalStock > batchTotalStock
                  ? variantTotalStock
                  : batchTotalStock)
            : batchTotalStock;
        final active = batches.firstWhere(
          (b) => b.stock > 0.0001,
          orElse: () => batches.last,
        );
        final editingPrimaryHeader =
            !base.hasVariants ||
            normCanonicalVar.isEmpty ||
            (nextVariants.isNotEmpty &&
                nextVariants.first.label.trim().toLowerCase() ==
                    normCanonicalVar);
        updated = base.copyWith(
          batches: batches,
          variants: nextVariants,
          stock: sumStock,
          purchaseRate:
              (preserveExistingBatchPrices &&
                  editingPrimaryHeader &&
                  purchaseRate != null &&
                  purchaseRate >= 0)
              ? purchaseRate
              : (active.purchaseRate > 0
                    ? active.purchaseRate
                    : base.purchaseRate),
          rate:
              (preserveExistingBatchPrices &&
                  editingPrimaryHeader &&
                  saleRate != null &&
                  saleRate >= 0)
              ? saleRate
              : (active.saleRate > 0 ? active.saleRate : base.rate),
          mrp:
              (preserveExistingBatchPrices &&
                  editingPrimaryHeader &&
                  mrp != null &&
                  mrp >= 0)
              ? mrp
              : (active.mrp > 0 ? active.mrp : base.mrp),
          gstPercent:
              (preserveExistingBatchPrices &&
                  editingPrimaryHeader &&
                  gstPercent != null &&
                  gstPercent >= 0)
              ? gstPercent
              : (active.gstPercent > 0 ? active.gstPercent : base.gstPercent),
          scheme: (editingPrimaryHeader && scheme != null)
              ? scheme
              : base.scheme,
          availability: sumStock > 0 ? 'In Stock' : 'Out of Stock',
        );
        addCustomProduct(updated);
        return (product: updated, batch: touchedBatch);
      }
    }

    if (base.hasVariants) {
      final targetLabel =
          (variantLabel != null && variantLabel.trim().isNotEmpty)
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
          purchaseRate: purchaseRate != null && purchaseRate >= 0
              ? purchaseRate
              : v.purchaseRate,
          rate: saleRate != null && saleRate >= 0 ? saleRate : v.rate,
          mrp: mrp != null && mrp >= 0 ? mrp : v.mrp,
          gstPercent: gstPercent != null && gstPercent >= 0
              ? gstPercent
              : v.gstPercent,
          scheme: scheme ?? v.scheme,
        );
      }).toList();

      if (!matched && nextVariants.isNotEmpty) {
        final v = nextVariants.first;
        final nextStock = absoluteStockUnits != null
            ? (absoluteStockUnits < 0 ? 0.0 : absoluteStockUnits)
            : (v.stock + (stockDeltaUnits ?? 0.0)).clamp(0.0, 1e12).toDouble();
        nextVariants[0] = v.copyWith(
          stock: nextStock,
          purchaseRate: purchaseRate != null && purchaseRate >= 0
              ? purchaseRate
              : v.purchaseRate,
          rate: saleRate != null && saleRate >= 0 ? saleRate : v.rate,
          mrp: mrp != null && mrp >= 0 ? mrp : v.mrp,
          gstPercent: gstPercent != null && gstPercent >= 0
              ? gstPercent
              : v.gstPercent,
          scheme: scheme ?? v.scheme,
        );
      }

      final totalVariantStock = nextVariants.fold<double>(
        0.0,
        (s, v) => s + v.stock,
      );
      final editingFirstVar =
          nextVariants.isNotEmpty &&
          nextVariants.first.label.trim().toLowerCase() == targetLabel;
      updated = base.copyWith(
        variants: nextVariants,
        stock: totalVariantStock,
        purchaseRate:
            editingFirstVar && purchaseRate != null && purchaseRate >= 0
            ? purchaseRate
            : base.purchaseRate,
        rate: editingFirstVar && saleRate != null && saleRate >= 0
            ? saleRate
            : base.rate,
        mrp: editingFirstVar && mrp != null && mrp >= 0 ? mrp : base.mrp,
        gstPercent: editingFirstVar && gstPercent != null && gstPercent >= 0
            ? gstPercent
            : base.gstPercent,
        scheme: editingFirstVar && scheme != null ? scheme : base.scheme,
        availability: totalVariantStock > 0 ? 'In Stock' : 'Out of Stock',
      );
    } else {
      final nextStock = absoluteStockUnits != null
          ? (absoluteStockUnits < 0 ? 0.0 : absoluteStockUnits)
          : (base.stock + (stockDeltaUnits ?? 0.0)).clamp(0.0, 1e12).toDouble();
      updated = base.copyWith(
        stock: nextStock,
        purchaseRate: purchaseRate != null && purchaseRate >= 0
            ? purchaseRate
            : base.purchaseRate,
        rate: saleRate != null && saleRate >= 0 ? saleRate : base.rate,
        mrp: mrp != null && mrp >= 0 ? mrp : base.mrp,
        gstPercent: gstPercent != null && gstPercent >= 0
            ? gstPercent
            : base.gstPercent,
        scheme: scheme ?? base.scheme,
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
    String? scheme,
    bool autoCreateBatchOnRateChange = false,
    bool preserveExistingBatchPrices = false,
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
      scheme: scheme,
      autoCreateBatchOnRateChange: autoCreateBatchOnRateChange,
      preserveExistingBatchPrices: preserveExistingBatchPrices,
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
    if (_batchTrackingDisabledFor(base)) {
      final normalized = base.withoutBatchTracking();
      addCustomProduct(normalized);
      return normalized;
    }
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
    final nextVariants = base.hasVariants
        ? base.variants.map((v) {
            final vNorm = v.label.trim().toLowerCase();
            final vBatches = batches
                .where(
                  (b) => (b.variantLabel ?? '').trim().toLowerCase() == vNorm,
                )
                .toList();
            if (vBatches.isEmpty) return v;
            final vStock = vBatches.fold<double>(0.0, (s, b) => s + b.stock);
            final vActive = vBatches.firstWhere(
              (b) => b.stock > 0.0001,
              orElse: () => vBatches.last,
            );
            return v.copyWith(
              stock: vStock,
              purchaseRate: vActive.purchaseRate > 0
                  ? vActive.purchaseRate
                  : v.purchaseRate,
              rate: vActive.saleRate > 0 ? vActive.saleRate : v.rate,
              mrp: vActive.mrp > 0 ? vActive.mrp : v.mrp,
              gstPercent: vActive.gstPercent > 0
                  ? vActive.gstPercent
                  : v.gstPercent,
            );
          }).toList()
        : base.variants;
    final variantTotalStock = nextVariants.fold<double>(
      0.0,
      (s, v) => s + v.stock,
    );
    final resolvedTotal = base.hasVariants && variantTotalStock > totalStock
        ? variantTotalStock
        : totalStock;
    final active = batches.firstWhere(
      (b) => b.stock > 0.0001,
      orElse: () => batches.last,
    );
    final updated = base.copyWith(
      batches: batches,
      variants: nextVariants,
      stock: resolvedTotal,
      purchaseRate: active.purchaseRate > 0
          ? active.purchaseRate
          : base.purchaseRate,
      rate: active.saleRate > 0 ? active.saleRate : base.rate,
      mrp: active.mrp > 0 ? active.mrp : base.mrp,
      gstPercent: active.gstPercent > 0 ? active.gstPercent : base.gstPercent,
      availability: resolvedTotal > 0 ? 'In Stock' : 'Out of Stock',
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
    if (_batchTrackingDisabledFor(base)) {
      final normalized = base.withoutBatchTracking();
      addCustomProduct(normalized);
      return normalized;
    }
    final batches = base.batches.where((b) => b.id != batchId).toList();
    final totalStock = batches.fold<double>(0.0, (s, b) => s + b.stock);
    final nextVariants = base.hasVariants
        ? base.variants.map((v) {
            final vNorm = v.label.trim().toLowerCase();
            final vBatches = batches
                .where(
                  (b) => (b.variantLabel ?? '').trim().toLowerCase() == vNorm,
                )
                .toList();
            if (vBatches.isEmpty) return v;
            final vStock = vBatches.fold<double>(0.0, (s, b) => s + b.stock);
            final vActive = vBatches.firstWhere(
              (b) => b.stock > 0.0001,
              orElse: () => vBatches.last,
            );
            return v.copyWith(
              stock: vStock,
              purchaseRate: vActive.purchaseRate > 0
                  ? vActive.purchaseRate
                  : v.purchaseRate,
              rate: vActive.saleRate > 0 ? vActive.saleRate : v.rate,
              mrp: vActive.mrp > 0 ? vActive.mrp : v.mrp,
              gstPercent: vActive.gstPercent > 0
                  ? vActive.gstPercent
                  : v.gstPercent,
            );
          }).toList()
        : base.variants;
    final variantTotalStock = nextVariants.fold<double>(
      0.0,
      (s, v) => s + v.stock,
    );
    final resolvedTotal = base.hasVariants && variantTotalStock > totalStock
        ? variantTotalStock
        : totalStock;
    final active = batches.isEmpty
        ? null
        : batches.firstWhere(
            (b) => b.stock > 0.0001,
            orElse: () => batches.last,
          );
    final updated = base.copyWith(
      batches: batches,
      variants: nextVariants,
      stock: resolvedTotal,
      purchaseRate: active != null && active.purchaseRate > 0
          ? active.purchaseRate
          : base.purchaseRate,
      rate: active != null && active.saleRate > 0 ? active.saleRate : base.rate,
      availability: resolvedTotal > 0 ? 'In Stock' : 'Out of Stock',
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
  static List<String> get extraCategories =>
      List.unmodifiable(_extraCategories);
  static List<String> get extraSubcategories =>
      List.unmodifiable(_extraSubcategories);
  static Set<String> get hiddenCompanies => Set.unmodifiable(_hiddenCompanies);

  static void addExtraCompany(String name, {String? firm}) {
    final t = name.trim();
    if (t.isEmpty) return;
    _hiddenCompanies.removeWhere((h) {
      final p = _parseScopedNode(h);
      if (p.name.toLowerCase() != t.toLowerCase()) return false;
      if (firm == null || firm.trim().isEmpty || firm == 'All') return true;
      return p.firm == null ||
          p.firm!.toLowerCase() == firm.trim().toLowerCase();
    });
    final encoded = encodeScopedNode(t, firm: firm);
    if (!_extraCompanies.any((c) => c.toLowerCase() == encoded.toLowerCase())) {
      _extraCompanies.add(encoded);
    }
  }

  static void hideCompany(String name, {String? firm}) {
    final t = name.trim();
    if (t.isEmpty) return;
    _extraCompanies.removeWhere((c) {
      final p = _parseScopedNode(c);
      if (p.name.toLowerCase() != t.toLowerCase()) return false;
      if (firm == null || firm.trim().isEmpty || firm == 'All') return true;
      return p.firm == null ||
          p.firm!.toLowerCase() == firm.trim().toLowerCase();
    });
    _hiddenCompanies.add(encodeScopedNode(t, firm: firm));
  }

  static void addExtraCategory(String name, {String? firm, String? company}) {
    final encoded = encodeScopedNode(name, firm: firm, company: company);
    if (encoded.isEmpty) return;
    if (!_extraCategories.any(
      (c) => c.toLowerCase() == encoded.toLowerCase(),
    )) {
      _extraCategories.add(encoded);
    }
  }

  static void removeExtraCategory(
    String name, {
    String? firm,
    String? company,
  }) {
    final t = name.trim().toLowerCase();
    _extraCategories.removeWhere((c) {
      final p = _parseScopedNode(c);
      if (p.name.toLowerCase() != t) return false;
      if (firm != null &&
          firm != 'All' &&
          p.firm != null &&
          p.firm!.toLowerCase() != firm.trim().toLowerCase()) {
        return false;
      }
      if (company != null &&
          company != 'All' &&
          company != 'All Companies' &&
          p.company != null &&
          p.company!.toLowerCase() != company.trim().toLowerCase()) {
        return false;
      }
      return true;
    });
  }

  static void addExtraSubcategory(
    String name, {
    String? firm,
    String? company,
  }) {
    final encoded = encodeScopedNode(name, firm: firm, company: company);
    if (encoded.isEmpty) return;
    if (!_extraSubcategories.any(
      (c) => c.toLowerCase() == encoded.toLowerCase(),
    )) {
      _extraSubcategories.add(encoded);
    }
  }

  static void removeExtraSubcategory(
    String name, {
    String? firm,
    String? company,
  }) {
    final t = name.trim().toLowerCase();
    _extraSubcategories.removeWhere((c) {
      final p = _parseScopedNode(c);
      if (p.name.toLowerCase() != t) return false;
      if (firm != null &&
          firm != 'All' &&
          p.firm != null &&
          p.firm!.toLowerCase() != firm.trim().toLowerCase()) {
        return false;
      }
      if (company != null &&
          company != 'All' &&
          company != 'All Companies' &&
          p.company != null &&
          p.company!.toLowerCase() != company.trim().toLowerCase()) {
        return false;
      }
      return true;
    });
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
