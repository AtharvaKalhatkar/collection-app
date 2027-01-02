import '../data/manas_catalog_data.dart';
import '../data/purva_catalog_data.dart';
import '../data/purva_tax_rates_data.dart';
import '../data/tally_stock_names_data.dart';
import '../models/order_model.dart';
import '../utils/marathi_search_helper.dart';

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
  static Map<String, CatalogProduct>? _productsByIdCache;
  static Map<String, CatalogProduct>? _builtInByIdCache;
  static Map<String, List<CatalogProduct>>? _productsByNormNameCache;
  static int _catalogRevision = 0;
  static final Map<(CatalogProduct, ProductPackVariant?), _ProductSearchCorpus>
  _searchCorpusCache = {};
  static final Map<String, RegExp> _numericTokenPatternCache = {};
  static final Map<String, RegExp> _digitStartTokenPatternCache = {};

  // Hidden/deleted built-in or catalog product IDs (synced across devices)
  static final Set<String> _hiddenProductIds = {};

  // Company-level default scheme % keyed by "firmLower::companyLower"
  static final Map<String, double> _companySchemePercents = {};

  // Per-product scheme % rules (with 'PCS' or 'CV' unit scope)
  static final List<ProductSchemeRule> _productSchemeRules = [];

  // Scheduled Force Sale products with date interval + 'NEW' badge
  static final List<ForceSaleRule> _forceSaleRules = [];

  // Parent -> Child combo product rules (synced across devices)
  static final List<ParentChildComboRule> _comboRules = [];

  // Persistent order-allocation stock for unlisted/pruned SKUs (synced across devices)
  // Keyed by legacyOrderStockKey(productId, variantLabel).
  static final Map<String, double> _legacyOrderStockByKey = {};

  static String legacyOrderStockKey(String productId, [String? variantLabel]) =>
      '${productId.trim()}::${(variantLabel ?? '').trim().toLowerCase()}';

  static String _normalizeLegacyStockKey(String rawKey) {
    final clean = rawKey.trim();
    final sepIdx = clean.indexOf('::');
    if (sepIdx >= 0) {
      return '${clean.substring(0, sepIdx).trim()}::${clean.substring(sepIdx + 2).trim().toLowerCase()}';
    }
    // Support older cartKey format (`productId__variantLabel`) if ever present
    final doubleUnderscore = clean.indexOf('__');
    if (doubleUnderscore >= 0 && !clean.startsWith('cust')) {
      return legacyOrderStockKey(
        clean.substring(0, doubleUnderscore),
        clean.substring(doubleUnderscore + 2),
      );
    }
    return legacyOrderStockKey(clean);
  }

  static void setLegacyOrderStockMap(Map<String, double> stocks) {
    _legacyOrderStockByKey.clear();
    for (final entry in stocks.entries) {
      if (entry.value <= 0.0001) continue;
      final normKey = _normalizeLegacyStockKey(entry.key);
      if (normKey == '::' || normKey.startsWith('::')) continue;
      _legacyOrderStockByKey[normKey] = entry.value;
    }
    _catalogRevision++;
  }

  static Map<String, double> get legacyOrderStockMap =>
      Map.unmodifiable(_legacyOrderStockByKey);

  static double getLegacyOrderStock(String productId, {String? variantLabel}) =>
      _legacyOrderStockByKey[legacyOrderStockKey(productId, variantLabel)] ??
      0.0;

  static double applyLegacyOrderStock({
    required String productId,
    String? variantLabel,
    double? absoluteStockUnits,
    double? stockDeltaUnits,
  }) {
    final key = legacyOrderStockKey(productId, variantLabel);
    final prev = _legacyOrderStockByKey[key] ?? 0.0;
    double next = prev;
    if (absoluteStockUnits != null) {
      next = absoluteStockUnits < 0.0 ? 0.0 : absoluteStockUnits;
    } else if (stockDeltaUnits != null) {
      final cand = prev + stockDeltaUnits;
      next = cand < 0.0 ? 0.0 : cand;
    }
    if (next <= 0.0001) {
      _legacyOrderStockByKey.remove(key);
      _catalogRevision++;
      return 0.0;
    }
    _legacyOrderStockByKey[key] = next;
    _catalogRevision++;
    return next;
  }

  static String companySchemeKey(String firm, String company) =>
      '${firm.trim().toLowerCase()}::${company.trim().toLowerCase()}';

  static void setCompanySchemePercents(Map<String, double> schemes) {
    _companySchemePercents
      ..clear()
      ..addEntries(
        schemes.entries
            .where((e) => e.key.trim().isNotEmpty && e.value > 0)
            .map((e) => MapEntry(e.key.trim().toLowerCase(), e.value)),
      );
  }

  static Map<String, double> get companySchemePercents =>
      Map.unmodifiable(_companySchemePercents);

  static double getCompanySchemePercent(String firm, String company) {
    final cleanCo = company.trim().toLowerCase();
    if (cleanCo.isEmpty) return 0.0;
    return _companySchemePercents[companySchemeKey(firm, company)] ?? 0.0;
  }

  static void setProductSchemeRules(Iterable<ProductSchemeRule> rules) {
    _productSchemeRules
      ..clear()
      ..addAll(
        rules.where((r) => r.productId.trim().isNotEmpty && r.percent > 0),
      );
  }

  static void setForceSaleRules(Iterable<ForceSaleRule> rules) {
    _forceSaleRules
      ..clear()
      ..addAll(rules.where((r) => r.productId.trim().isNotEmpty));
    _catalogRevision++;
  }

  static List<ForceSaleRule> get forceSaleRules =>
      List.unmodifiable(_forceSaleRules);

  static ForceSaleRule? forceSaleRuleFor({
    required String firm,
    required String productId,
    String? variantLabel,
  }) {
    final fLower = firm.trim().toLowerCase();
    final pLower = productId.trim().toLowerCase();
    final cleanVar = (variantLabel ?? '').trim().toLowerCase();
    ForceSaleRule? fallbackWholeProduct;
    for (final r in _forceSaleRules) {
      if (r.firm.trim().toLowerCase() != fLower ||
          r.productId.trim().toLowerCase() != pLower) {
        continue;
      }
      final rVar = (r.variantLabel ?? '').trim().toLowerCase();
      if (cleanVar.isNotEmpty && rVar == cleanVar) {
        return r;
      }
      if (rVar.isEmpty) {
        fallbackWholeProduct ??= r;
      } else if (cleanVar.isEmpty) {
        fallbackWholeProduct ??= r;
      }
    }
    return fallbackWholeProduct;
  }

  static ForceSaleRule? activeForceSaleRuleFor({
    required String firm,
    required String productId,
    String? variantLabel,
    DateTime? asOf,
  }) {
    final fLower = firm.trim().toLowerCase();
    final pLower = productId.trim().toLowerCase();
    final cleanVar = (variantLabel ?? '').trim().toLowerCase();
    ForceSaleRule? fallbackWholeProduct;
    for (final r in _forceSaleRules) {
      if (!r.isActiveOn(asOf)) continue;
      if (r.firm.trim().toLowerCase() != fLower ||
          r.productId.trim().toLowerCase() != pLower) {
        continue;
      }
      final rVar = (r.variantLabel ?? '').trim().toLowerCase();
      if (cleanVar.isNotEmpty && rVar == cleanVar) {
        return r;
      }
      if (rVar.isEmpty || cleanVar.isEmpty) {
        fallbackWholeProduct ??= r;
      }
    }
    return fallbackWholeProduct;
  }

  static bool isForceSaleActiveForProduct(
    CatalogProduct product, {
    ProductPackVariant? variant,
    DateTime? asOf,
  }) {
    if (variant != null) {
      return activeForceSaleRuleFor(
            firm: product.firm,
            productId: product.id,
            variantLabel: variant.label,
            asOf: asOf,
          ) !=
          null;
    }
    if (activeForceSaleRuleFor(
          firm: product.firm,
          productId: product.id,
          asOf: asOf,
        ) !=
        null) {
      return true;
    }
    for (final v in product.variants) {
      if (activeForceSaleRuleFor(
            firm: product.firm,
            productId: product.id,
            variantLabel: v.label,
            asOf: asOf,
          ) !=
          null) {
        return true;
      }
    }
    return false;
  }

  static bool isForceSaleActiveForGroup(
    OrderProductGroup group, {
    DateTime? asOf,
  }) => group.skus.any((s) => isForceSaleActiveForProduct(s, asOf: asOf));

  static List<ProductSchemeRule> get productSchemeRules =>
      List.unmodifiable(_productSchemeRules);

  static List<ProductSchemeRule> productSchemeRulesForCompany(
    String firm,
    String company,
  ) {
    final fLower = firm.trim().toLowerCase();
    final cLower = company.trim().toLowerCase();
    return _productSchemeRules
        .where(
          (r) =>
              r.firm.trim().toLowerCase() == fLower &&
              r.company.trim().toLowerCase() == cLower,
        )
        .toList(growable: false);
  }

  static ProductSchemeRule? getProductSchemeRule({
    required String firm,
    required String productId,
    String? variantLabel,
  }) {
    final fLower = firm.trim().toLowerCase();
    final pLower = productId.trim().toLowerCase();
    final vLower = (variantLabel ?? '').trim().toLowerCase();
    ProductSchemeRule? fallback;
    for (final r in _productSchemeRules) {
      if (r.firm.trim().toLowerCase() != fLower ||
          r.productId.trim().toLowerCase() != pLower) {
        continue;
      }
      final rVar = (r.variantLabel ?? '').trim().toLowerCase();
      if (rVar == vLower) return r;
      if (rVar.isEmpty && fallback == null) fallback = r;
    }
    if (fallback != null) return fallback;
    if (vLower.isEmpty) {
      final prod = findProductById(productId);
      if (prod == null || prod.variants.length <= 1) {
        for (final r in _productSchemeRules) {
          if (r.firm.trim().toLowerCase() == fLower &&
              r.productId.trim().toLowerCase() == pLower) {
            return r;
          }
        }
      }
    }
    return null;
  }

  /// Resolves the effective Discount % for a SKU:
  /// 1. If a custom [ProductSchemeRule] exists (`percent > 0`), applies it on
  ///    `'PCS'` (all units) or strictly `'CV'` (full cases only).
  /// 2. Otherwise falls back to [getCompanySchemePercent].
  static double resolveEffectiveSchemePercent({
    required String firm,
    required String company,
    required String productId,
    String? variantLabel,
    required int cases,
    required int units,
    required int unitsPerCase,
    bool previewWhenEmpty = false,
  }) {
    final rule = getProductSchemeRule(
      firm: firm,
      productId: productId,
      variantLabel: variantLabel,
    );
    if (rule != null && rule.percent > 0) {
      return rule.effectivePercentFor(
        cases: cases,
        units: units,
        unitsPerCase: unitsPerCase,
        previewWhenEmpty: previewWhenEmpty,
      );
    }
    return getCompanySchemePercent(firm, company);
  }

  static void setComboRules(Iterable<ParentChildComboRule> rules) {
    _comboRules
      ..clear()
      ..addAll(rules.where((r) => r.parentProductId.trim().isNotEmpty));
  }

  static List<ParentChildComboRule> get comboRules =>
      List.unmodifiable(_comboRules);

  static bool hasQuantityScopedCombo({
    required String firm,
    required String productId,
    String? variantLabel,
  }) => findComboRulesFor(
    firm: firm,
    parentProductId: productId,
    parentVariantLabel: variantLabel,
  ).any((r) => r.quantityScope != ComboQuantityScope.both);

  /// Retain the entered case/loose split when billing a scoped offer. If the
  /// office reduces a total, allocate complete entered cases first, then loose.
  static ({int cases, int units, int totalUnits}) comboQuantityForOrderItem(
    SalesOrderModel order,
    OrderItem item,
    int totalUnits,
  ) {
    final total = totalUnits < 0 ? 0 : totalUnits;
    final upc = item.unitsPerCase > 0 ? item.unitsPerCase : 1;
    final scoped = hasQuantityScopedCombo(
      firm: order.firm,
      productId: item.productId,
      variantLabel: item.variantLabel,
    );
    final cases = scoped ? item.cases.clamp(0, total ~/ upc) : total ~/ upc;
    return (cases: cases, units: total - cases * upc, totalUnits: total);
  }

  static List<ParentChildComboRule> findComboRulesFor({
    required String firm,
    required String parentProductId,
    String? parentVariantLabel,
  }) => _comboRules
      .where(
        (r) => r.matchesParent(
          productId: parentProductId,
          variantLabel: parentVariantLabel,
          ruleFirm: firm,
        ),
      )
      .toList(growable: false);

  /// Computes any active [ParentChildComboRule] child [OrderItem]s that are
  /// missing from [order] (e.g. orders booked before the combo rule existed or
  /// before combo rules synced to the salesman phone). Orders that already have
  /// explicit child lines linked via [OrderItem.comboParentKey] are never
  /// double-counted.
  static List<OrderItem> expandMissingComboChildrenForOrder(
    SalesOrderModel order,
  ) {
    if (order.items.isEmpty || _comboRules.isEmpty) return const [];
    final existingComboParents = <String>{
      for (final it in order.items)
        if (it.comboParentKey != null && it.comboParentKey!.trim().isNotEmpty)
          it.comboParentKey!.trim(),
    };
    final out = <OrderItem>[];
    for (final parent in order.items) {
      if (parent.comboParentKey != null &&
          parent.comboParentKey!.trim().isNotEmpty) {
        continue;
      }
      if (parent.isFreeGift || parent.totalUnits <= 0) continue;
      final parentKey = parent.baseCartKey;
      if (existingComboParents.contains(parentKey)) continue;

      final rules = findComboRulesFor(
        firm: order.firm,
        parentProductId: parent.productId,
        parentVariantLabel: parent.variantLabel,
      );
      if (rules.isEmpty) continue;

      final merged =
          <
            String,
            ({
              ParentChildComboChild child,
              CatalogProduct? childProduct,
              ProductPackVariant? childVariant,
              int totalUnits,
              int cases,
              int units,
              int unitsPerCase,
            })
          >{};
      for (final rule in rules) {
        final grants = rule.computeGrants(
          parentTotalUnits: parent.totalUnits,
          parentUnitsPerCase: parent.unitsPerCase,
          parentCases: parent.cases,
          parentLooseUnits: parent.units,
          parentPcsPerPatti: parent.pcsPerPatti,
          lookupProduct: findProductById,
        );
        for (final g in grants) {
          final childBaseKey = OrderItem.cartKeyFor(
            g.child.childProductId,
            g.childVariant?.label ?? g.child.childVariantLabel,
          );
          final prev = merged[childBaseKey];
          if (prev == null) {
            merged[childBaseKey] = g;
          } else {
            final sum = prev.totalUnits + g.totalUnits;
            final upc = prev.unitsPerCase > 0 ? prev.unitsPerCase : 1;
            merged[childBaseKey] = (
              child: prev.child,
              childProduct: prev.childProduct,
              childVariant: prev.childVariant,
              totalUnits: sum,
              cases: upc > 1 ? sum ~/ upc : 0,
              units: upc > 1 ? sum % upc : sum,
              unitsPerCase: upc,
            );
          }
        }
      }

      for (final g in merged.values) {
        final prod = g.childProduct;
        final resolved = prod?.resolveVariant(g.childVariant);
        final variantLabel = g.childVariant?.label ?? g.child.childVariantLabel;
        final childName = prod != null ? prod.name : g.child.childProductName;
        final childRate = g.child.isFree
            ? 0.0
            : (resolved != null
                  ? (resolved.rate > 0 ? resolved.rate : resolved.purchaseRate)
                  : 0.0);
        final childGst = g.child.isFree ? 0.0 : (resolved?.gstPercent ?? 0.0);
        final childBackendScheme = (g.child.isFree || resolved == null)
            ? 0.0
            : resolveEffectiveSchemePercent(
                firm: resolved.firm,
                company: resolved.company,
                productId: resolved.id,
                variantLabel: variantLabel,
                cases: g.cases,
                units: g.units,
                unitsPerCase: g.unitsPerCase,
              );
        out.add(
          OrderItem(
            productId: prod?.id ?? g.child.childProductId,
            productName: childName,
            company: resolved?.company ?? parent.company,
            category: resolved?.category ?? 'General',
            subcategory: resolved?.subcategory ?? 'General',
            packing: resolved?.packing ?? variantLabel ?? '',
            rate: childRate,
            gstPercent: childGst,
            discountPercent: 0.0,
            backendSchemePercent: childBackendScheme,
            quantity: g.totalUnits,
            unit: resolved?.defaultUnit ?? 'Pcs',
            cases: g.cases,
            units: g.units,
            unitsPerCase: g.unitsPerCase,
            pcsPerPatti: resolved?.pcsPerPatti ?? 0,
            pattiPerOuter: resolved?.pattiPerOuter ?? 0,
            pcsPerOuter: resolved?.effectivePcsPerOuter ?? 0,
            pcsPerJar: resolved?.pcsPerJar ?? 0,
            weightKg: resolved?.weightKg ?? 0.0,
            photoUrl: resolved?.photoUrl,
            photoBase64: resolved?.photoBase64,
            variantLabel: variantLabel,
            isFreeGift: g.child.isFree,
            comboParentKey: parentKey,
          ),
        );
      }
    }
    return out;
  }

  /// Returns a compact list of combo child summaries (existing + missing from
  /// rules) attached to a given parent line item in [order].
  static List<OrderItem> comboChildrenForParent(
    SalesOrderModel order,
    OrderItem parent,
  ) {
    if (parent.comboParentKey != null &&
        parent.comboParentKey!.trim().isNotEmpty) {
      return const [];
    }
    final parentKey = parent.baseCartKey;
    final existing = order.items
        .where((it) => it.comboParentKey?.trim() == parentKey)
        .toList(growable: false);
    if (existing.isNotEmpty) return existing;
    return expandMissingComboChildrenForOrder(order)
        .where((it) => it.comboParentKey?.trim() == parentKey)
        .toList(growable: false);
  }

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

  static final Map<String, String> _builtInPhotoById = {
    for (final p in catalog)
      if (p.photoUrl != null && p.photoUrl!.trim().isNotEmpty)
        p.id: p.photoUrl!,
  };

  static final Map<String, String> _builtInNameById = {
    for (final p in catalog) p.id: p.name.trim().toLowerCase(),
  };

  /// Returns `true` when [productId] belongs to the built-in catalog and
  /// [productName] was explicitly modified away from its default base name.
  static bool isBuiltInProductRenamed(String productId, String productName) {
    final baseName = _builtInNameById[productId];
    if (baseName == null) return false;
    return productName.trim().toLowerCase() != baseName;
  }

  /// Format the name stored on the line, without replacing an edited SKU with
  /// its bundled Tally description. Old invoices keep their own name snapshot.
  static String formatLineItemName({
    required String productId,
    required String productName,
    String? variantLabel,
    String packing = '',
    double mrp = 0,
    int unitsPerCase = 0,
  }) {
    final product = findProductById(productId);
    final builtIn = findBuiltInProductById(productId);
    // Older orders saved "Family name (pack label)" as their product name.
    // That suffix is not a user rename: retain the SKU/variant lookup so bills
    // use its exact Tally name. Real custom names still remain untouched.
    var lookupName = productName;
    var strippedVariantSuffix = false;
    for (final label in [variantLabel ?? '', packing]) {
      if (label.trim().isEmpty) continue;
      final suffix = ' (${label.trim()})';
      if (!productName.trim().endsWith(suffix)) continue;
      final baseName = productName.trim().substring(
        0,
        productName.trim().length - suffix.length,
      );
      if (_builtInNameById[productId] == baseName.trim().toLowerCase()) {
        lookupName = baseName;
        strippedVariantSuffix = true;
        break;
      }
    }
    final renamed =
        isBuiltInProductRenamed(productId, lookupName) ||
        (product?.customNameLock == true && product?.name == lookupName);
    final multiVariant = product?.hasMultiVariants ?? false;
    final hasAnyVariant = product?.hasVariants ?? false;
    final effectiveVariantLabel =
        (variantLabel != null && variantLabel.trim().isNotEmpty)
        ? variantLabel
        : (product?.variants.length == 1
              ? product!.variants.first.label
              : variantLabel);
    // Split/custom flat SKUs (not un-renamed built-in families) keep their
    // exact catalog name instead of falling back to another SKU's name.
    final isFlatCatalogSnapshot =
        product != null &&
        builtIn == null &&
        !hasAnyVariant &&
        !strippedVariantSuffix &&
        lookupName.trim() == product.name.trim();
    return formatOfficialTallyStockItemName(
      productId: productId,
      productName: lookupName,
      variantLabel: effectiveVariantLabel,
      packing: packing,
      mrp: mrp,
      unitsPerCase: unitsPerCase,
      allowOfficialLookup: !renamed,
      preserveExactName:
          isFlatCatalogSnapshot ||
          (renamed && (!multiVariant || variantLabel == null)),
    );
  }

  static void _ensureBuiltInRenameCheckerRegistered() {
    CatalogProduct.builtInRenamedChecker ??= isBuiltInProductRenamed;
  }

  /// Restores the bundled Manas catalog photo when a saved Manas override
  /// lacks both `photoUrl` and `photoBase64`; leaves Purva untouched.
  static CatalogProduct _applyManasBuiltInPhotoFallback(CatalogProduct p) {
    if (p.firm != manas) return p;
    final hasUrl = p.photoUrl != null && p.photoUrl!.trim().isNotEmpty;
    final hasB64 = p.photoBase64 != null && p.photoBase64!.trim().isNotEmpty;
    if (hasUrl || hasB64) return p;
    final fallback = _builtInPhotoById[p.id];
    if (fallback == null || fallback.isEmpty) return p;
    return p.copyWith(photoUrl: fallback);
  }

  static bool isBuiltInProduct(String productId) =>
      findBuiltInProductById(productId) != null;

  static CatalogProduct? findBuiltInProductById(String productId) {
    final cleanId = productId.trim();
    if (cleanId.isEmpty) return null;
    final map = _builtInByIdCache ??= {for (final p in catalog) p.id: p};
    return map[cleanId];
  }

  static Set<String> get hiddenProductIds =>
      Set.unmodifiable(_hiddenProductIds);

  static int get catalogRevision => _catalogRevision;

  static void _invalidateCatalogSearchData() {
    _allProductsCache = null;
    _productsByIdCache = null;
    _productsByNormNameCache = null;
    _searchCorpusCache.clear();
    _catalogRevision++;
  }

  static void setHiddenProductIds(Iterable<String> ids) {
    _ensureBuiltInRenameCheckerRegistered();
    _hiddenProductIds
      ..clear()
      ..addAll(ids.where((e) => e.trim().isNotEmpty));
    _invalidateCatalogSearchData();
  }

  /// Fills missing GST% / HSN on Purva products using the official
  /// `HSN & GST rate Purva.xlsx` master keyed by Tally stock item name.
  /// Existing non-zero values are never overwritten.
  static CatalogProduct applyPurvaTaxDefaults(CatalogProduct product) {
    final taxType = product.taxabilityType.trim().toLowerCase();
    if (product.firm.trim().toLowerCase() != purva.toLowerCase() ||
        !product.gstApplicable ||
        (taxType.isNotEmpty && taxType != 'taxable')) {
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
    _ensureBuiltInRenameCheckerRegistered();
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
      final p = _applyManasBuiltInPhotoFallback(applyPurvaTaxDefaults(tracked));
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

  static const String ungroupedOrderGroupMarker = '__UNGROUPED__';

  static void addCustomProduct(CatalogProduct product) {
    _ensureBuiltInRenameCheckerRegistered();
    final tracked = _batchTrackingDisabledFor(product)
        ? product.withoutBatchTracking()
        : product;
    final normalized = _applyManasBuiltInPhotoFallback(
      applyPurvaTaxDefaults(tracked),
    );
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
    'harpic': ['harpic', 'hrp'],
    'dtl': ['dtl', 'dettol'],
    'dettol': ['dettol', 'dtl'],
    'lzl': ['lzl', 'lizol', 'lysol', 'lys'],
    'lizol': ['lizol', 'lysol', 'lys', 'lzl'],
    'lysol': ['lysol', 'lizol', 'lys', 'lzl'],
    'lys': ['lys', 'lysol', 'lizol', 'lzl'],
    'arw': ['arw', 'airwick', 'awick'],
    'awick': ['awick', 'airwick', 'arw'],
    'airwick': ['airwick', 'arw', 'awick'],
    'col': ['col', 'colin'],
    'colin': ['colin', 'col'],
    'brass': ['brass', 'brasso'],
    'brasso': ['brasso', 'brass'],
    'cdm': ['cdm', 'cadbury', 'dairy milk'],
    'dm': ['dm', 'dairy milk', 'cadbury', 'cdm'],
    'gow': ['gow', 'gowardhan'],
    'gowardhan': ['gowardhan', 'gow'],
    'mts': ['mts', 'maha tea'],
    'sham': ['sham', 'shampoo', 'shp', 'shmp'],
    'shampoo': ['shampoo', 'sham', 'shp', 'shmp'],
    'lhw': ['lhw', 'handwash', 'liquid handwash', 'hw'],
    'hwash': ['hwash', 'handwash', 'hand wash', 'hw'],
    'handwash': ['handwash', 'hand wash', 'hw', 'lhw', 'hwash', 'lsr'],
    'lsr': ['lsr', 'liquid soap refill', 'handwash'],
    'cws': ['cws', 'wax', 'cold wax'],
    'wax': ['wax', 'cws'],
    'choco': ['choco', 'chocolate'],
    'chocolate': ['chocolate', 'choco'],
    'roast': ['roast', 'roasted'],
    'roasted': ['roasted', 'roast'],
    'blk': ['blk', 'black'],
    'org': ['org', 'orange', 'original', 'orignal'],
    'original': ['original', 'org', 'orignal'],
    'reg': ['reg', 'regular', 'reguler'],
    'regular': ['regular', 'reg', 'reguler'],
    'sen': ['sen', 'sensitive', 'sensetive'],
    'sensitive': ['sensitive', 'sen', 'sensetive'],
    'grn': ['grn', 'green'],
    'lmn': ['lmn', 'lemon'],
    'lem': ['lem', 'lemon'],
    'lav': ['lav', 'lavender', 'mlav'],
    'mlav': ['mlav', 'lavender', 'lav'],
    'cit': ['cit', 'citrus', 'ncit', 'lemon'],
    'ncit': ['ncit', 'citrus', 'lemon'],
    'ros': ['ros', 'rose', 'kros'],
    'kros': ['kros', 'rose', 'ros'],
    'mar': ['mar', 'marine'],
    'marine': ['marine', 'mar'],
    'pwd': ['pwd', 'powder', 'pwdr', 'pdr'],
    'powder': ['powder', 'pwd', 'pwdr', 'pdr'],
    'pwr': ['pwr', 'power'],
    'power': ['power', 'pwr'],
    'ble': ['ble', 'bleach', 'bcl'],
    'bcl': ['bcl', 'bleach', 'ble', 'dfc'],
    'bleach': ['bleach', 'ble', 'bcl'],
    'vpr': ['vpr', 'vaporiser', 'vaporizer', 'liquid', 'refill'],
    'inst': ['inst', 'instant'],
    'plstr': ['plstr', 'plaster'],
    'plaster': ['plaster', 'plstr'],
    'scht': ['scht', 'sachet'],
    'sachet': ['sachet', 'scht'],
    'envl': ['envl', 'envelope', 'pouch'],
    'trg': ['trg', 'trigger', 'spray'],
    'pmp': ['pmp', 'pump', 'spray'],
    'ref': ['ref', 'refill'],
    'fmr': ['fmr', 'refill', 'freshmatic'],
    'fmc': ['fmc', 'machine', 'freshmatic'],
    'aer': ['aer', 'aerosol', 'spray'],
    'spray': ['spray', 'spary'],
    'spary': ['spary', 'spray'],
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
        .replaceAll(RegExp(r'\bsantur\b'), 'santoor')
        .replaceAll(RegExp(r'\bcadbur+y\b'), 'cadbury')
        .replaceAll(RegExp(r'\bb[ou]+rn\s*vit+a\b'), 'bournvita')
        .replaceAll(RegExp(r'\bb[ou]+rn\s*vil+[ae]\b'), 'bournville')
        .replaceAll(RegExp(r'\bdet+ol+\b'), 'dettol')
        .replaceAll(RegExp(r'\bgovardhan\b'), 'gowardhan')
        .replaceAll(RegExp(r'\bav[a]+tar\b'), 'avvatar')
        .replaceAll(RegExp(r'\bmort[ei]+n\b'), 'mortein')
        .replaceAll(RegExp(r'\bsaniti[sz]er\b'), 'sanitiser')
        .replaceAll(RegExp(r'\bch[ay]*[vw]+anp[a]?rash\b'), 'chyawanprash')
        .replaceAll(RegExp(r'\bspary\b'), 'spray')
        .replaceAll(RegExp(r'\bcleasner\b'), 'cleanser')
        .replaceAll(RegExp(r'\bsqure\b'), 'square')
        .replaceAll(RegExp(r'\breguler\b'), 'regular')
        .replaceAll(RegExp(r'\bsensetive\b'), 'sensitive')
        .replaceAll(RegExp(r'\bven+il+a\b'), 'vanilla')
        .replaceAll(RegExp(r'\bvanila\b'), 'vanilla')
        .replaceAll(RegExp(r'\balovera\b'), 'aloevera')
        .replaceAll(RegExp(r'\braq[ou]?et\b'), 'racket');
  }

  /// Normalizes a typed billing/stock search string into crisp tokens:
  /// strips currency prefixes (`rs 129`, `₹129`, `mrp 129` -> `129`) and aligns
  /// compact units (`500 ml` -> `500ml`, `50 gm` -> `50g`).
  static List<String> tokenizeProductQuery(String rawQuery) {
    var s = _normalizeBrandTypos(
      MarathiSearchHelper.toEnglishDisplay(rawQuery).trim(),
    );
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
      if (p.orderGroup != null &&
          p.orderGroup!.trim().isNotEmpty &&
          p.orderGroup != ungroupedOrderGroupMarker)
        p.orderGroup!,
    ];

    final skipOldOfficialName =
        p.customNameLock || isBuiltInProductRenamed(p.id, p.name);
    if (!skipOldOfficialName) {
      if (variant != null) {
        final tName =
            tallyExactStockItemNames['${p.id}|${variant.label.trim()}'] ??
            manasExactStockItemNames['${p.id}|${variant.label.trim()}'];
        if (tName != null && tName.isNotEmpty) {
          extraParts.add(tName);
        }
      } else {
        final baseTally =
            tallyExactStockItemNames['${p.id}|'] ??
            manasExactStockItemNames['${p.id}|'];
        if (baseTally != null && baseTally.isNotEmpty) {
          extraParts.add(baseTally);
        }
        for (final v in p.variants) {
          final tName =
              tallyExactStockItemNames['${p.id}|${v.label.trim()}'] ??
              manasExactStockItemNames['${p.id}|${v.label.trim()}'];
          if (tName != null && tName.isNotEmpty) {
            extraParts.add(tName);
          }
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
    // Separate stuck units/labels in Tally names (`cool250ml`, `200mlrs.49`, `cl180new`)
    coreRaw = coreRaw
        .replaceAllMapped(
          RegExp(r'(cool|lime|org|normal)(?=\d)'),
          (m) => '${m[1]} ',
        )
        .replaceAllMapped(RegExp(r'(rs|mrp)(?=\d)'), (m) => '${m[1]} ')
        .replaceAllMapped(
          RegExp(r'(\d(?:ml|g|gm|ltr|l|kg)?)(?=(?:rs|cl|new)\b)'),
          (m) => '${m[1]} ',
        )
        // Normalize space-separated units (`500 ml` -> `500ml`, `50 g` -> `50g`)
        .replaceAllMapped(
          RegExp(r'(\d+(?:\.\d+)?)\s*(?:gm|grms|grams|gr|g)\b'),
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
    final wordTokens = combinedBase
        .split(RegExp(r'[^a-z0-9]+'))
        .where((w) => w.isNotEmpty)
        .toSet();
    final aliases = <String>[];
    if (combinedBase.contains('disinfectant') ||
        combinedBase.contains('floor cleaner') ||
        combinedBase.contains('surface cleaner') ||
        combinedBase.contains('lizol') ||
        combinedBase.contains('lysol') ||
        wordTokens.contains('lys') ||
        wordTokens.contains('dfc') ||
        wordTokens.contains('bcl')) {
      aliases.add(
        'dfc dsc sfc floor cleaner surface cleaner lizol lysol lys lzl',
      );
    }
    if (combinedBase.contains('dishwash') ||
        combinedBase.contains('dish wash') ||
        combinedBase.contains('nip') ||
        combinedBase.contains('giffy')) {
      aliases.add('dw dishwash');
    }
    if (combinedBase.contains('detergent')) aliases.add('dtg det');
    if (combinedBase.contains('powder') || wordTokens.contains('pwd')) {
      aliases.add('pwd pwdr pdr powder');
    }
    if (combinedBase.contains('liquid') || wordTokens.contains('liq')) {
      aliases.add('liq ld liquid');
    }
    if (combinedBase.contains('handwash') ||
        combinedBase.contains('hand wash') ||
        wordTokens.contains('lhw') ||
        wordTokens.contains('hwash') ||
        wordTokens.contains('lsr')) {
      aliases.add('hw lhw hwash lsr handwash hand wash liquid soap');
    }
    if (combinedBase.contains('bodywash') ||
        combinedBase.contains('body wash')) {
      aliases.add('bw bodywash');
    }
    if (combinedBase.contains('facewash') ||
        combinedBase.contains('face wash')) {
      aliases.add('fw facewash');
    }
    if (combinedBase.contains('hair oil') || wordTokens.contains('ho')) {
      aliases.add('ho hair oil hairoil');
    }
    if (combinedBase.contains('shampoo') || wordTokens.contains('sham')) {
      aliases.add('shp shmp sham shampoo');
    }
    if (combinedBase.contains('toothpaste') ||
        wordTokens.contains('babool') ||
        wordTokens.contains('meswak')) {
      aliases.add('tp toothpaste paste');
    }
    if (combinedBase.contains('boroplus')) aliases.add('bpr bp');
    if (combinedBase.contains('santoor')) aliases.add('sntr sant');
    if (combinedBase.contains('fena')) aliases.add('fna');
    if (combinedBase.contains('harpic') || wordTokens.contains('hrp')) {
      aliases.add('hrp har harpic toilet cleaner');
    }
    if (combinedBase.contains('dettol') || wordTokens.contains('dtl')) {
      aliases.add('dtl detl dettol');
    }
    if (combinedBase.contains('cadbury') ||
        combinedBase.contains('dairy milk') ||
        wordTokens.contains('cdm')) {
      aliases.add('cdm dm cadbury dairy milk dairymilk');
    }
    if (wordTokens.contains('arw') ||
        wordTokens.contains('awick') ||
        combinedBase.contains('airwick')) {
      aliases.add('arw awick airwick air wick room freshener');
    }
    if (wordTokens.contains('fmr')) aliases.add('freshmatic refill');
    if (wordTokens.contains('fmc')) aliases.add('freshmatic machine');
    if (wordTokens.contains('aer')) aliases.add('aerosol spray');
    if (wordTokens.contains('col')) aliases.add('colin glass cleaner spray');
    if (wordTokens.contains('brass')) aliases.add('brasso metal polish');
    if (wordTokens.contains('cws')) aliases.add('cold wax strips wax');
    if (wordTokens.contains('spary')) aliases.add('spray');
    if (wordTokens.contains('raqoet'))
      aliases.add('racket racquet mosquito bat');
    if (wordTokens.contains('vpr')) {
      aliases.add('vaporiser vaporizer machine liquid refill');
    }
    if (wordTokens.contains('durex') || wordTokens.contains('kohinoor')) {
      aliases.add('condom condoms');
    }
    if (wordTokens.contains('dabar')) aliases.add('dabur');
    if (wordTokens.contains('chawanprash') || wordTokens.contains('awala')) {
      aliases.add('chyawanprash chyavanprash chawanprash amla awala');
    }
    if (wordTokens.contains('cleasner')) aliases.add('cleanser');
    if (wordTokens.contains('venilla') || wordTokens.contains('vanila')) {
      aliases.add('vanilla');
    }
    if (wordTokens.contains('choco')) aliases.add('chocolate');
    if (wordTokens.contains('roast')) aliases.add('roasted');
    if (wordTokens.contains('alovera')) aliases.add('aloevera aloe vera');
    if (wordTokens.contains('sensetive') || wordTokens.contains('sen')) {
      aliases.add('sensitive');
    }
    if (wordTokens.contains('orignal') || wordTokens.contains('org')) {
      aliases.add('original orange');
    }
    if (wordTokens.contains('reguler') || wordTokens.contains('reg')) {
      aliases.add('regular');
    }
    if (wordTokens.contains('gow')) aliases.add('gowardhan cow');
    if (wordTokens.contains('mts')) aliases.add('maha tea tea');
    if (wordTokens.contains('plstr')) aliases.add('plaster bandage');
    if (wordTokens.contains('cit') || wordTokens.contains('ncit')) {
      aliases.add('citrus lemon');
    }
    if (wordTokens.contains('lav') || wordTokens.contains('mlav')) {
      aliases.add('lavender');
    }
    if (wordTokens.contains('ros') || wordTokens.contains('kros')) {
      aliases.add('rose');
    }
    if (wordTokens.contains('mar')) aliases.add('marine');
    if (wordTokens.contains('pwr')) aliases.add('power');
    if (wordTokens.contains('ble')) aliases.add('bleach');
    if (wordTokens.contains('trg')) aliases.add('trigger spray');
    if (wordTokens.contains('pmp')) aliases.add('pump spray');
    if (wordTokens.contains('ref')) aliases.add('refill');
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
    bool forBilling = false,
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
      if (forBilling && p.hiddenFromBilling) return false;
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
        if (tokens.isEmpty) return MarathiSearchHelper.matches(p.name, cleanQ);
        final customGroup = _customOrderGroupFor(p);
        if (customGroup != null &&
            _matchesCustomOrderGroupQuery(customGroup, tokens)) {
          return true;
        }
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
        final customGroup = _customOrderGroupFor(p);
        if (customGroup != null) {
          score += _customGroupQueryScore(customGroup, cleanQ, tokens);
        }
        return score;
      }

      // Scoring traverses variants and aliases; evaluate once per result,
      // rather than repeating it for every comparison during sorting.
      final scores = {for (final p in matched) p: productScore(p)};
      matched.sort((a, b) => scores[a]!.compareTo(scores[b]!));
    }
    return matched;
  }

  static String? _customOrderGroupFor(CatalogProduct p) {
    if (p.hasMultiVariants) return null;
    final custom = p.orderGroup?.trim() ?? '';
    if (custom.isEmpty || custom == ungroupedOrderGroupMarker) return null;
    return custom;
  }

  static bool _isSameStartSubsequence(String query, String target) {
    if (query.length < 2 || query.length > target.length) return false;
    if (query[0] != target[0]) return false;
    var qi = 0;
    for (var ti = 0; ti < target.length && qi < query.length; ti++) {
      if (target[ti] == query[qi]) qi++;
    }
    return qi == query.length;
  }

  static int _customGroupTokenTier(
    List<String> groupWords,
    String compactGroup,
    String initials,
    String token,
  ) {
    if (token.isEmpty || groupWords.isEmpty) return 0;
    if (groupWords.contains(token)) return 5;
    final aliases = productSearchAliasesForToken(token);
    for (final alt in aliases) {
      if (alt == token) continue;
      final altWords = alt
          .split(RegExp(r'[^a-z0-9]+'))
          .where((w) => w.isNotEmpty)
          .toList(growable: false);
      if (altWords.isNotEmpty && altWords.every(groupWords.contains)) {
        return 4;
      }
    }
    if (groupWords.any((w) => w.startsWith(token))) return 3;
    for (final alt in aliases) {
      if (alt != token && groupWords.any((w) => w.startsWith(alt))) return 3;
    }
    if (token.length >= 2 && initials == token) return 2;
    if (token.length >= 2 &&
        groupWords.any((w) => _isSameStartSubsequence(token, w))) {
      return 2;
    }
    if (token.length >= 3 && _isSameStartSubsequence(token, compactGroup)) {
      return 2;
    }
    if (token.length >= 2 && compactGroup.contains(token)) return 1;
    return 0;
  }

  static bool _matchesCustomOrderGroupQuery(
    String customGroup,
    List<String> tokens,
  ) {
    if (tokens.isEmpty) return false;
    final normGroup = customGroup
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();
    if (normGroup.isEmpty) return false;
    final groupWords = normGroup
        .split(' ')
        .where((w) => w.isNotEmpty)
        .toList(growable: false);
    final compactGroup = groupWords.join();
    final initials = groupWords.map((w) => w[0]).join();
    return tokens.every(
      (t) => _customGroupTokenTier(groupWords, compactGroup, initials, t) > 0,
    );
  }

  static int _customGroupQueryScore(
    String customGroup,
    String cleanQ,
    List<String> tokens,
  ) {
    final normGroup = customGroup
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();
    if (normGroup.isEmpty) return 0;
    final normQ = cleanQ.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
    final groupWords = normGroup
        .split(' ')
        .where((w) => w.isNotEmpty)
        .toList(growable: false);
    final compactGroup = groupWords.join();
    final initials = groupWords.map((w) => w[0]).join();

    var bonus = 0;
    if (normQ.isNotEmpty && normGroup == normQ) {
      bonus -= 2200;
    } else if (normQ.isNotEmpty && normGroup.startsWith(normQ)) {
      bonus -= 1600;
    } else if (normQ.isNotEmpty && normGroup.contains(normQ)) {
      bonus -= 1100;
    }

    var matchedTokens = 0;
    var tierSum = 0;
    for (final t in tokens) {
      final tier = _customGroupTokenTier(groupWords, compactGroup, initials, t);
      if (tier > 0) {
        matchedTokens++;
        tierSum += tier;
      }
    }
    if (tokens.isNotEmpty && matchedTokens == tokens.length) {
      bonus -= 1400;
    }
    bonus -= tierSum * 80;
    if (matchedTokens > 0) {
      bonus += normGroup.length.clamp(0, 60);
    }
    return bonus;
  }

  /// Looks up the active CatalogProduct (including custom overrides on built-in items).
  static CatalogProduct? findProductById(String productId) {
    final cleanId = productId.trim();
    if (cleanId.isEmpty) return null;
    final index = _productsByIdCache ??= {
      for (final product in _catalogSnapshot) product.id: product,
    };
    return index[cleanId];
  }

  static final RegExp _trailingBracketTagReg = RegExp(r'\s*\[[^\]]*\]\s*$');
  static final RegExp _standaloneNewWordReg = RegExp(
    r'\bnew\b',
    caseSensitive: false,
  );
  static final RegExp _nonAlnumSpaceReg = RegExp(r'[^a-z0-9]+');
  static final RegExp _mrpHintReg = RegExp(
    r'(?:₹|rs\.?|mrp)\s*([0-9]+(?:\.[0-9]+)?)',
    caseSensitive: false,
  );

  static String _normalizeMatchText(String raw) {
    var cleaned = raw
        .trim()
        .replaceAll(_trailingBracketTagReg, '')
        .toLowerCase();
    cleaned = cleaned.replaceAll(_standaloneNewWordReg, ' ');
    cleaned = cleaned.replaceAll(_nonAlnumSpaceReg, ' ').trim();
    return cleaned;
  }

  static double? _extractMrpHint(String raw) {
    final m = _mrpHintReg.firstMatch(raw);
    if (m == null) return null;
    return double.tryParse(m.group(1)!);
  }

  /// Resolves a variant on [product] using exact or normalized label matching
  /// (e.g. matching `"₹30 • 100x4 GREEN"` to `"₹30 • 100x4 GREEN New"`).
  /// When [fallbackToFirst] is false and a non-empty [variantLabel] does not match
  /// any existing variant, returns `null` rather than substituting sibling pack 0.
  static ProductPackVariant? findLiveVariant(
    CatalogProduct product,
    String? variantLabel, {
    bool fallbackToFirst = false,
  }) {
    if (product.variants.isEmpty) return null;
    final raw = variantLabel?.trim() ?? '';
    if (raw.isEmpty) {
      if (fallbackToFirst || product.variants.length == 1) {
        return product.variants.first;
      }
      return null;
    }
    final exactLower = raw.toLowerCase();
    for (final v in product.variants) {
      if (v.label.trim().toLowerCase() == exactLower) return v;
    }
    final normTarget = _normalizeMatchText(raw);
    if (normTarget.isEmpty) {
      return fallbackToFirst ? product.variants.first : null;
    }
    final targetMrp = _extractMrpHint(raw);
    final matches = <ProductPackVariant>[];
    for (final v in product.variants) {
      if (_normalizeMatchText(v.label) != normTarget) continue;
      if (targetMrp != null &&
          targetMrp > 0 &&
          v.mrp > 0 &&
          (v.mrp - targetMrp).abs() > 0.5) {
        continue;
      }
      matches.add(v);
    }
    if (matches.length == 1) return matches.single;
    if (fallbackToFirst) return product.variants.first;
    return null;
  }

  static Map<String, List<CatalogProduct>> _getNormNameIndex() {
    final cached = _productsByNormNameCache;
    if (cached != null) return cached;
    final map = <String, List<CatalogProduct>>{};
    void addKey(String key, CatalogProduct p) {
      if (key.isEmpty) return;
      final list = map.putIfAbsent(key, () => []);
      if (!list.contains(p)) list.add(p);
    }

    for (final p in _catalogSnapshot) {
      addKey(_normalizeMatchText(p.name), p);
      addKey(_normalizeMatchText(p.tallyDisplayName()), p);
      for (final v in p.variants) {
        addKey(_normalizeMatchText(p.tallyDisplayName(v)), p);
      }
    }
    return _productsByNormNameCache = map;
  }

  /// Finds the live active [CatalogProduct] for a historical order/bill item.
  /// First tries exact [findProductById]; if that ID was retired during catalog
  /// deduplication/updates, resolves an unambiguous normalized-name + MRP match
  /// inside the same firm (e.g. `NAVRATNA OIL 2.7ML Rs.1 CL3840` -> `... New`).
  static CatalogProduct? findLiveProductForOrderItem({
    required String productId,
    String? productName,
    String? firm,
    double? mrp,
  }) {
    final exact = findProductById(productId);
    if (exact != null) return exact;
    final rawName = productName?.trim() ?? '';
    if (rawName.isEmpty) return null;

    final normName = _normalizeMatchText(rawName);
    if (normName.isEmpty) return null;

    final candidates = _getNormNameIndex()[normName];
    if (candidates == null || candidates.isEmpty) return null;

    final firmLower = firm?.trim().toLowerCase() ?? '';
    final effectiveMrp = (mrp != null && mrp > 0)
        ? mrp
        : _extractMrpHint(rawName);

    final filtered = candidates.where((p) {
      if (firmLower.isNotEmpty && p.firm.trim().toLowerCase() != firmLower) {
        return false;
      }
      if (effectiveMrp != null && effectiveMrp > 0) {
        if (p.hasVariants) {
          final hasCompatVar = p.variants.any(
            (v) => v.mrp <= 0 || (v.mrp - effectiveMrp).abs() <= 0.5,
          );
          if (!hasCompatVar) return false;
        } else if (p.mrp > 0 && (p.mrp - effectiveMrp).abs() > 0.5) {
          return false;
        }
      }
      return true;
    }).toList();

    if (filtered.length == 1) return filtered.single;
    // Prefer exact standalone/direct name match (custom over built-in) over a sibling
    // multi-variant parent when both carry the same normalized display name.
    final customIds = _customProducts.map((c) => c.id).toSet();
    final directMatches = filtered
        .where((p) => _normalizeMatchText(p.name) == normName)
        .toList();
    if (directMatches.length == 1) return directMatches.single;
    final pool = directMatches.isNotEmpty ? directMatches : filtered;
    final customPool = pool.where((p) => customIds.contains(p.id)).toList();
    if (customPool.length == 1) return customPool.single;
    return null;
  }

  static ({
    CatalogProduct? product,
    ProductPackVariant? variant,
    bool hasCatalogTarget,
  })
  resolveOrderItemTarget(OrderItem item, {String? firm}) {
    final mrpHint =
        _extractMrpHint(item.variantLabel ?? '') ??
        _extractMrpHint(item.productName);
    final prod = findLiveProductForOrderItem(
      productId: item.productId,
      productName: item.productName,
      firm: firm,
      mrp: mrpHint,
    );
    if (prod == null) {
      return (product: null, variant: null, hasCatalogTarget: false);
    }
    if (!prod.hasVariants) {
      return (product: prod, variant: null, hasCatalogTarget: true);
    }
    ProductPackVariant? v = findLiveVariant(
      prod,
      item.variantLabel,
      fallbackToFirst:
          (item.variantLabel ?? '').trim().isEmpty && prod.variants.length == 1,
    );
    if (v == null && (item.variantLabel ?? '').trim().isEmpty) {
      final normItemName = _normalizeMatchText(item.productName);
      for (final cand in prod.variants) {
        if (_normalizeMatchText(prod.tallyDisplayName(cand)) == normItemName) {
          v = cand;
          break;
        }
      }
      v ??= prod.variants.first;
    }
    return (product: prod, variant: v, hasCatalogTarget: v != null);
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
        final target = resolveOrderItemTarget(it, firm: ord.firm);
        final resolvedId = target.product?.id ?? it.productId;
        final resolvedVariant =
            (target.product != null && target.product!.hasVariants)
            ? (target.variant?.label ?? it.variantLabel)
            : it.variantLabel;
        final key = _reservationKey(resolvedId, resolvedVariant);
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
        ? (findLiveVariant(
                p,
                variantLabel,
                fallbackToFirst: (variantLabel ?? '').trim().isEmpty,
              )?.label ??
              variantLabel)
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
    if (p == null) {
      return getLegacyOrderStock(productId, variantLabel: variantLabel);
    }
    if ((batchNo != null && batchNo.trim().isNotEmpty) ||
        (batchId != null && batchId.trim().isNotEmpty)) {
      final b = p.batchByNoOrId(batchNo, batchId: batchId);
      if (b != null) return b.stock;
    }
    if (p.hasVariants) {
      final v = findLiveVariant(
        p,
        variantLabel,
        fallbackToFirst: (variantLabel ?? '').trim().isEmpty,
      );
      if (v == null) {
        return getLegacyOrderStock(productId, variantLabel: variantLabel);
      }
      return v.stock;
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
    final matchedVar = p.hasVariants
        ? findLiveVariant(
            p,
            variantLabel,
            fallbackToFirst: (variantLabel ?? '').trim().isEmpty,
          )
        : null;
    if (p.hasVariants && matchedVar == null) {
      return (
        rate: 0.0,
        purchaseRate: 0.0,
        mrp: 0.0,
        gstPercent: p.gstPercent,
        hsnCode: p.hsnCode,
        unitsPerCase: p.unitsPerCase > 0 ? p.unitsPerCase : 24,
        unit: p.defaultUnit,
      );
    }
    final variantResolved = p.hasVariants ? p.resolveVariant(matchedVar) : p;
    final batch =
        variantResolved.batchByNoOrId(batchNo, batchId: batchId) ??
        variantResolved.activeBatchForSale(
          variantLabel: matchedVar?.label ?? variantLabel,
        );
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
    bool preserveSellingMasterPrices = false,
    String? batchSupplier,
    DateTime? batchDate,
    String? batchNotes,
    int? pcsPerPatti,
    int? pattiPerOuter,
    int? pcsPerOuter,
    int? pcsPerJar,
  }) {
    final base = findProductById(productId);
    if (base == null) {
      throw StateError('Product not found: $productId');
    }

    CatalogProduct updated = base;
    ProductBatch? touchedBatch;
    void protectSellingPrices() {
      if (preserveSellingMasterPrices) {
        // Receiving a purchase must not promote a batch price into the selling
        // master or overwrite sibling variants. Only stock and cost may change.
        updated = updated.copyWith(
          rate: base.rate,
          mrp: base.mrp,
          gstPercent: base.gstPercent,
          variants: updated.variants.map((v) {
            final old = base.variantByLabel(v.label);
            return old == null
                ? v
                : v.copyWith(
                    rate: old.rate,
                    mrp: old.mrp,
                    gstPercent: old.gstPercent,
                  );
          }).toList(),
          batches: updated.batches.map((b) {
            final old = base.batchByNoOrId(b.batchNo, batchId: b.id);
            return old == null
                ? b
                : b.copyWith(
                    saleRate: old.saleRate,
                    mrp: old.mrp,
                    gstPercent: old.gstPercent,
                  );
          }).toList(),
        );
      }
    }

    final batchTrackingAllowed = !_batchTrackingDisabledFor(base);
    final hasExplicitBatchRef =
        batchTrackingAllowed &&
        ((batchId != null && batchId.trim().isNotEmpty) ||
            (batchNo != null && batchNo.trim().isNotEmpty));

    final targetVariant = base.hasVariants
        ? findLiveVariant(
            base,
            variantLabel,
            fallbackToFirst: (variantLabel ?? '').trim().isEmpty,
          )
        : null;
    if (base.hasVariants &&
        (variantLabel?.trim().isNotEmpty ?? false) &&
        targetVariant == null) {
      // Never silently overwrite sibling variant 0 when a pruned/non-existent variant is adjusted.
      return (product: base, batch: null);
    }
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
                      scheme: (isTargetedVariant && scheme != null)
                          ? scheme
                          : v.scheme,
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
          scheme: nextVariants.length > 1
              ? ''
              : ((editingPrimaryHeader && scheme != null)
                    ? scheme
                    : base.scheme),
          availability: sumStock > 0 ? 'In Stock' : 'Out of Stock',
        );
        protectSellingPrices();
        addCustomProduct(updated);
        return (product: updated, batch: touchedBatch);
      }
    }

    if (base.hasVariants) {
      final targetLabel = normCanonicalVar.isNotEmpty
          ? normCanonicalVar
          : ((variantLabel == null || variantLabel.trim().isEmpty)
                ? base.variants.first.label.trim().toLowerCase()
                : variantLabel.trim().toLowerCase());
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
          pcsPerPatti: pcsPerPatti != null && pcsPerPatti >= 0
              ? pcsPerPatti
              : v.pcsPerPatti,
          pattiPerOuter: pattiPerOuter != null && pattiPerOuter >= 0
              ? pattiPerOuter
              : v.pattiPerOuter,
          pcsPerOuter: pcsPerOuter != null && pcsPerOuter >= 0
              ? pcsPerOuter
              : v.pcsPerOuter,
          pcsPerJar: pcsPerJar != null && pcsPerJar >= 0
              ? pcsPerJar
              : v.pcsPerJar,
        );
      }).toList();

      if (!matched &&
          (variantLabel == null || variantLabel.trim().isEmpty) &&
          nextVariants.isNotEmpty) {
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
          pcsPerPatti: pcsPerPatti != null && pcsPerPatti >= 0
              ? pcsPerPatti
              : v.pcsPerPatti,
          pattiPerOuter: pattiPerOuter != null && pattiPerOuter >= 0
              ? pattiPerOuter
              : v.pattiPerOuter,
          pcsPerOuter: pcsPerOuter != null && pcsPerOuter >= 0
              ? pcsPerOuter
              : v.pcsPerOuter,
          pcsPerJar: pcsPerJar != null && pcsPerJar >= 0
              ? pcsPerJar
              : v.pcsPerJar,
        );
      }

      final totalVariantStock = nextVariants.fold<double>(
        0.0,
        (s, v) => s + v.stock,
      );
      final editingFirstVar =
          nextVariants.isNotEmpty &&
          (nextVariants.first.label.trim().toLowerCase() == targetLabel ||
              (!matched && targetLabel.isEmpty));
      final clearParentMultiTierLeak = nextVariants.length > 1;
      final syncSingleVarPackToParent =
          editingFirstVar && nextVariants.length == 1;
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
        scheme: clearParentMultiTierLeak
            ? ''
            : (editingFirstVar && scheme != null ? scheme : base.scheme),
        pcsPerPatti: clearParentMultiTierLeak
            ? 0
            : (syncSingleVarPackToParent &&
                      pcsPerPatti != null &&
                      pcsPerPatti >= 0
                  ? pcsPerPatti
                  : base.pcsPerPatti),
        pattiPerOuter: clearParentMultiTierLeak
            ? 0
            : (syncSingleVarPackToParent &&
                      pattiPerOuter != null &&
                      pattiPerOuter >= 0
                  ? pattiPerOuter
                  : base.pattiPerOuter),
        pcsPerOuter: clearParentMultiTierLeak
            ? 0
            : (syncSingleVarPackToParent &&
                      pcsPerOuter != null &&
                      pcsPerOuter >= 0
                  ? pcsPerOuter
                  : base.pcsPerOuter),
        pcsPerJar: clearParentMultiTierLeak
            ? 0
            : (syncSingleVarPackToParent && pcsPerJar != null && pcsPerJar >= 0
                  ? pcsPerJar
                  : base.pcsPerJar),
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
        pcsPerPatti: pcsPerPatti != null && pcsPerPatti >= 0
            ? pcsPerPatti
            : base.pcsPerPatti,
        pattiPerOuter: pattiPerOuter != null && pattiPerOuter >= 0
            ? pattiPerOuter
            : base.pattiPerOuter,
        pcsPerOuter: pcsPerOuter != null && pcsPerOuter >= 0
            ? pcsPerOuter
            : base.pcsPerOuter,
        pcsPerJar: pcsPerJar != null && pcsPerJar >= 0
            ? pcsPerJar
            : base.pcsPerJar,
        availability: nextStock > 0 ? 'In Stock' : 'Out of Stock',
      );
    }

    protectSellingPrices();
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
    int? pcsPerPatti,
    int? pattiPerOuter,
    int? pcsPerOuter,
    int? pcsPerJar,
  }) {
    final base = findProductById(productId);
    if (base == null) return null;
    if (base.hasVariants &&
        (variantLabel?.trim().isNotEmpty ?? false) &&
        findLiveVariant(base, variantLabel, fallbackToFirst: false) == null) {
      return null;
    }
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
      pcsPerPatti: pcsPerPatti,
      pattiPerOuter: pattiPerOuter,
      pcsPerOuter: pcsPerOuter,
      pcsPerJar: pcsPerJar,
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

  /// Extracts a canonical product family key for flat Manas SKUs so packs of
  /// the same product across different MRPs/weights (e.g. Dairy Milk Rs.5,
  /// Rs.10, Rs.20, Rs.45, Rs.100) collapse into one order-booking dropdown.
  static String manasFamilyKeyFor(CatalogProduct product) {
    var s = product.name.toUpperCase();
    s = s.replaceAll(RegExp(r'\bTOILET\s+SOAP\b'), 'T SOAP');
    s = s.replaceAll(RegExp(r'\(\s*MRP[^)]*\)', caseSensitive: false), ' ');
    s = s.replaceAll(RegExp(r'(?:RS|MRP)\.?\s*\d+(?:\.\d+)?'), ' ');
    s = s.replaceAll(RegExp(r'\bCL\.?\s*\d*(?:\s*NEW)?'), ' ');
    s = s.replaceAllMapped(
      RegExp(r'(COOL|LIME|ORG|NORMAL|CHK|OIL|SHAM|SHMP|WHITE|CREAMY)(?=\d)'),
      (m) => '${m[1]} ',
    );
    s = s.replaceAll(
      RegExp(
        r'\b(?:NEW\s+PACK|NEW\s+PK|NW\s+PRO|NEW|GST|PEN\s+OFFER|HANDWASH\s+OFFER|SOAP\s+OFFER|FREE\s+WITH\s+SOAP|SHELF\s+DISP|BOGO|BUY\s*\d+\s*GET\s*\d+|B\s*\d+\s*G\s*\d+[A-Z]*|CP|PRC|SS|EMB|JAR|POUCH|BOTTLE|BLISTER|SACHET|SCHT|ENVL|FLOW\s+WRAP|SMALL|LARGE|FREE|FRAG|SQUEZY|SQUEEZY|OINTMENT|OINT|FLAVORS|CONDOMS?|STD|PACK)\b',
      ),
      ' ',
    );
    s = s.replaceAll(RegExp(r'\bDLS\s*\d*[A-Z]*\b'), ' ');
    for (var i = 0; i < 3; i++) {
      s = s.replaceAll(
        RegExp(
          r'\d+(?:\.\d+)?\s*(?:GMS?|GR|GM|G|ML|M|LTR|L|KG|U|UN|S|P|H|%)?\s*(?:[+X×*]\s*\d+(?:\.\d+)?[A-Z0-9.+%]*)+',
        ),
        ' ',
      );
    }
    s = s.replaceAll(RegExp(r'(?:^|\s)\+\s*\d+\b'), ' ');
    s = s.replaceAll(
      RegExp(
        r'\b\d+(?:\.\d+)?\s*(?:GMS?|GR|GM|G|ML|M0L|LTR|L|KG|U|UN|S|H|M|TAB|TABS|SS|PRC)?\b|\b\d+(?:\.\d+)?%',
      ),
      ' ',
    );
    s = s.replaceAll(RegExp(r'\b\d+[MLGU]+\b'), ' ');
    s = s.replaceAll(RegExp(r'[+\-/,&().%]'), ' ');
    final words = s
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isNotEmpty) {
      if (words.first == 'HRP') {
        words[0] = 'HARPIC';
      } else if (words.first == 'AWICK' || words.first == 'ARW') {
        words[0] = 'AIRWICK';
      } else if (words.first == 'LYS') {
        words[0] = 'LYSOL';
      } else if (words.first == 'DABAR') {
        words[0] = 'DABUR';
      }
      if (words.length >= 2 && words[0] == 'GO' && words[1] == 'AVVATAR') {
        words.removeAt(0);
      }
      if (words.length == 3 &&
          words[0] == 'MTS' &&
          words[1] == 'FAMILY' &&
          words[2] == 'MIX') {
        words.insert(1, 'MAHA');
      }
      if (words.first == 'JO') {
        words.insertAll(0, const ['T', 'SOAP']);
      }
    }

    const tokenReplacements = <String, String>{
      'HO': 'HAIR OIL',
      'CHOCO': 'CHOCOLATE',
      'VENILLA': 'VANILLA',
      'VANILA': 'VANILLA',
      'JASMIN': 'JASMINE',
      'SENSETIVE': 'SENSITIVE',
      'SEN': 'SENSITIVE',
      'REGULER': 'REGULAR',
      'REG': 'REGULAR',
      'ORG': 'ORIGINAL',
      'ORIGNAL': 'ORIGINAL',
      'SPARY': 'SPRAY',
      'CLEASNER': 'CLEANSER',
      'ROAST': 'ROASTED',
      'ALOVERA': 'ALOE VERA',
      'STRAWT': 'STRAWBERRY',
      'ZIPPER': 'ZIPP',
      'AWALA': 'AWLE',
      'CHAWANPRASH': 'CHYAWANPRASH',
      'LHW': 'LIQUID HANDWASH',
      'HWASH': 'HANDWASH',
      'DFC': 'DISINFECTANT LIQUID',
      'EXTRATIME': 'EXTRA TIME',
      'FREASH': 'FRESH',
      'PIZA': 'PIZZA',
      'CRUN': 'CRUNCHY',
      'SHMP': 'SHAMPOO',
      'SHAM': 'SHAMPOO',
      'IN': '',
      'INDIA': '',
      'DLS': '',
      'DTAN': 'D TAN',
      'WAK': 'WAX',
      'SQURE': 'SQUARE',
      'PASTE': '',
      'CREAM': 'CREAM',
    };

    final normalized = <String>[];
    final isMoov = words.isNotEmpty && words.first == 'MOOV';
    for (int wi = 0; wi < words.length; wi++) {
      var w = words[wi];
      if (isMoov && w == 'REGULAR') continue;
      if (w == 'N' &&
          wi > 0 &&
          words[wi - 1] == 'FAIR' &&
          wi + 1 < words.length &&
          words[wi + 1] == 'HANDSOME') {
        w = 'AND';
      } else if (w == 'BUT' && wi > 0 && words[wi - 1] == 'PEANUT') {
        w = 'BUTTER';
      } else if (w == 'ALM' && words.contains('JO')) {
        w = 'ALMOND';
      }
      final mapped = tokenReplacements[w] ?? w;
      for (final part in mapped.split(' ')) {
        if (part.isEmpty || part == 'X') continue;
        if (normalized.isEmpty || normalized.last != part) {
          normalized.add(part);
        }
      }
    }
    var joined = normalized.join(' ').trim();
    if (joined == 'DETTOL ORIGINAL LIQUID HANDWASH') {
      joined = 'DETTOL LIQUID HANDWASH ORIGINAL';
    } else if (joined == 'HARPIC POWER ORIGINAL') {
      joined = 'HARPIC PWR ORIGINAL';
    } else if (joined == 'MOOV') {
      joined = 'MOOV CREAM';
    } else if (joined == 'BOROPLUS') {
      joined = 'BOROPLUS ANTISEPTIC';
    } else if (joined.startsWith('T SOAP ')) {
      final soapClean = joined
          .replaceAll(
            RegExp(r'\b(STR|PEN|COL|AGR|MH|ABHGLOW|ABHAYANG|GOLD\s+STR)\b'),
            ' ',
          )
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (soapClean == 'T SOAP ORIGINAL' ||
          soapClean.startsWith('T SOAP ORIGINAL ')) {
        joined = 'T SOAP SANTOOR ORANGE';
      } else if (soapClean == 'T SOAP WH' ||
          soapClean == 'T SOAP WHITE' ||
          soapClean.startsWith('T SOAP WHITE ')) {
        joined = 'T SOAP SANTOOR WHITE';
      } else if (soapClean == 'T SOAP ALOE VERA' ||
          soapClean.startsWith('T SOAP ALOE VERA ')) {
        joined = 'T SOAP SANTOOR ALOE VERA';
      } else if (soapClean == 'T SOAP CHK' ||
          soapClean.startsWith('T SOAP CHK ')) {
        joined = 'T SOAP CHANDRIKA';
      } else {
        joined = soapClean;
      }
    }
    return joined.isNotEmpty ? joined : product.name.trim().toUpperCase();
  }

  static double effectiveSerialMrp(CatalogProduct p) {
    final parsed = ProductPackVariant.extractSerialPrice(
      '${p.name} ${p.packing}',
    );
    if (p.mrp > 0) {
      if (parsed >= 20 && p.mrp < 10 && parsed > p.mrp * 5) {
        return parsed;
      }
      return p.mrp;
    }
    if (parsed > 0) return parsed;
    return p.rate > 0 ? p.rate : 0.0;
  }

  static double effectiveSerialMeasure(CatalogProduct p) {
    final fromName = ProductPackVariant.extractSerialPackMeasure(p.name);
    if (fromName > 0) return fromName;
    return ProductPackVariant.extractSerialPackMeasure(p.packing);
  }

  static int compareSerialProducts(CatalogProduct a, CatalogProduct b) {
    final rankA = a.sortOrder ?? 999999;
    final rankB = b.sortOrder ?? 999999;
    if (rankA != rankB) return rankA.compareTo(rankB);
    final priceA = effectiveSerialMrp(a);
    final priceB = effectiveSerialMrp(b);
    if (priceA > 0 && priceB > 0) {
      final pCmp = priceA.compareTo(priceB);
      if (pCmp != 0) return pCmp;
    } else if ((priceA > 0) != (priceB > 0)) {
      return priceA > 0 ? -1 : 1;
    }
    final sizeA = effectiveSerialMeasure(a);
    final sizeB = effectiveSerialMeasure(b);
    if (sizeA > 0 && sizeB > 0) {
      final sCmp = sizeA.compareTo(sizeB);
      if (sCmp != 0) return sCmp;
    } else if ((sizeA > 0) != (sizeB > 0)) {
      return sizeA > 0 ? -1 : 1;
    }
    final upcCmp = b.unitsPerCase.compareTo(a.unitsPerCase);
    if (upcCmp != 0) return upcCmp;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  }

  static int _compareGroupedManasSkus(CatalogProduct a, CatalogProduct b) =>
      compareSerialProducts(a, b);

  static bool _hasTokenAny(String text, List<String> needles) {
    for (final n in needles) {
      if (text.contains(n)) return true;
    }
    return false;
  }

  static int _reckittFamilyBucket(int rank) {
    if (rank < 20) return 0; // Soaps: org -> cool -> skincare -> lem fresh
    if (rank < 30) return 1; // Hand wash
    if (rank < 40) return 2; // Antiseptic
    if (rank < 50) return 3; // Kitchen cleaner
    if (rank < 70) return 4; // Harpic groups
    return 5; // Other Reckitt groups
  }

  /// Catalog hot-selling & serial priority rank per company (lower = higher at top).
  /// Keeps all user-created catalog groups intact while promoting core hot sellers.
  static int _catalogHotGroupRank(OrderProductGroup group) {
    final first = group.primarySku;
    final comp = first.company.trim().toLowerCase();
    final keyText = '${group.title} ${group.skus.map((s) => s.name).join(' ')}'
        .toLowerCase();
    final titleLower = group.title.trim().toLowerCase();

    if (comp == 'reckitt') {
      final isBodyWash =
          titleLower == 'body wash' ||
          titleLower.contains('bodywash') ||
          titleLower.contains('body wash') ||
          (keyText.contains('dettol bodywash') && !titleLower.contains('soap'));
      final isHandwash =
          !isBodyWash &&
          (titleLower.contains('handwash') ||
              titleLower.contains('hand wash') ||
              titleLower.contains('foaming hw') ||
              _hasTokenAny(keyText, [
                'handwash',
                'hand wash',
                'lhw',
                'hwash',
                'foaming hw',
                'dettol lsr',
              ]));
      final isSoapGroup =
          !isBodyWash &&
          !isHandwash &&
          !titleLower.contains('mortein') &&
          !keyText.contains('dettol disinfectant') &&
          !keyText.contains('harpic') &&
          !keyText.contains('hrp ') &&
          !keyText.contains('lizol') &&
          !keyText.contains('lysol') &&
          !keyText.contains('lys ') &&
          (titleLower.contains('soap') ||
              keyText.contains('dettol soap') ||
              _hasTokenAny(titleLower, [
                'lem fresh',
                'lime fresh',
                'lemon fresh',
              ]));

      // 1. All Dettol Soaps at the top: Org -> Cool -> Skincare -> Lem Fresh -> other soaps
      if (isSoapGroup) {
        if (titleLower == 'org soap' ||
            titleLower.contains('org') ||
            keyText.contains('soap original')) {
          return 10;
        }
        if (titleLower.contains('cool') || keyText.contains('soap cool')) {
          return 12;
        }
        if (titleLower.contains('skin care') ||
            titleLower.contains('skincare') ||
            keyText.contains('skin care') ||
            keyText.contains('skincare')) {
          return 14;
        }
        if (_hasTokenAny(titleLower, [
              'lem fresh',
              'lime fresh',
              'lemon fresh',
              'lem',
              'lime',
              'lemon',
            ]) ||
            _hasTokenAny(keyText, [
              'lem fresh',
              'lime fresh',
              'lemon fresh',
              'deo fresh',
              'soap lime',
              'soap lemon',
            ])) {
          return 16;
        }
        return 18;
      }

      // 2. Hand Wash (all groups right after soaps)
      if (isHandwash) {
        if (!titleLower.contains('foaming') &&
            (titleLower.contains('original') ||
                titleLower.contains('org') ||
                keyText.contains('lhw org') ||
                keyText.contains('orignal liquid handwash'))) {
          return 20;
        }
        if (titleLower.contains('skincare') ||
            titleLower.contains('skin care') ||
            keyText.contains('skincare') ||
            keyText.contains('skin care')) {
          return 22;
        }
        if (titleLower.contains('sensitive') ||
            keyText.contains('sensitive') ||
            keyText.contains('sensetive') ||
            keyText.contains('lhw sen')) {
          return 24;
        }
        return 26;
      }

      // 3. Antiseptic Liquid
      if (titleLower == 'anti liquid' ||
          titleLower.contains('antiseptic') ||
          titleLower.contains('anti ceptic') ||
          keyText.contains('dettol antiseptic')) {
        return 30;
      }

      // 4. Kitchen Cleaner
      if (titleLower.contains('kitchen') ||
          keyText.contains('kitchen cleaner') ||
          keyText.contains('dettol kitchen')) {
        return 40;
      }

      // 5. Harpic groups
      if (titleLower == 'harpic org' ||
          (titleLower.contains('harpic') && titleLower.contains('org')) ||
          keyText.contains('pwr org') ||
          keyText.contains('pwr plus')) {
        return 50;
      }
      if (titleLower == 'harpic lemon' || keyText.contains('pwr lemon')) {
        return 52;
      }
      if (titleLower == 'harpic jasmine' || keyText.contains('pwr jasmine')) {
        return 54;
      }
      if (keyText.contains('pwr marine') ||
          keyText.contains('organic fresh citrus')) {
        return 56;
      }
      if (titleLower.startsWith('red harpic') ||
          keyText.contains('hrp bcl floral') ||
          keyText.contains('hrp bcl lemon')) {
        return 58;
      }
      if (titleLower == 'citrus/petal' || keyText.contains('hrp bcl ultra')) {
        return 60;
      }
      if (titleLower == 'harpic white' ||
          keyText.contains('arrow bleach white') ||
          keyText.contains('ble reg white')) {
        return 62;
      }
      if (titleLower == 'flushmatic' ||
          keyText.contains('flushmatic') ||
          keyText.contains('stfish')) {
        return 64;
      }
      if (titleLower.contains('harpic') ||
          keyText.contains('harpic') ||
          keyText.contains('hrp ')) {
        return 66;
      }

      // 6. All remaining Reckitt categories
      if (titleLower.contains('lizol 500')) return 70;
      if (titleLower.startsWith('lizol') ||
          keyText.contains('lizol') ||
          keyText.contains('lysol') ||
          keyText.contains('lys ')) {
        return 72;
      }
      if (keyText.contains('colin')) return 80;
      if (keyText.contains('mortein') &&
          _hasTokenAny(keyText, ['liquid', 'machine', 'smart', 'inst'])) {
        return 85;
      }
      if (keyText.contains('mortein')) return 88;
      if (keyText.contains('moov')) return 95;
      if (keyText.contains('strepsils')) return 100;
      if (titleLower == 'cherry' ||
          keyText.contains('cherry') ||
          keyText.contains('brass')) {
        return 105;
      }
      if (keyText.contains('durex 3')) return 110;
      if (keyText.contains('durex') || keyText.contains('kohinoor')) {
        return 114;
      }
      if (keyText.contains('veet')) return 120;
      if (titleLower == 'dettol disinfectant liq' ||
          keyText.contains('dettol disinfectant')) {
        return 125;
      }
      if (isBodyWash) return 130;
      if (titleLower == 'bandage' ||
          keyText.contains('plaster') ||
          keyText.contains('plstr')) {
        return 135;
      }
      if (keyText.contains('vanish')) return 140;
      if (keyText.contains('ring guard') || keyText.contains('itch guard')) {
        return 145;
      }
      if (titleLower == 'dettol other' || keyText.contains('dettol')) {
        return 150;
      }
      if (titleLower.contains('airwick') ||
          _hasTokenAny(keyText, ['airwick', 'awick', 'arw '])) {
        return 160;
      }
      if (titleLower == 'disprin' || keyText.contains('disprin')) return 200;
      return 300;
    }

    if (comp == 'wipro') {
      if (titleLower == 'santoor org' ||
          keyText.contains('santoor sandal') ||
          keyText.contains('t soap str org') ||
          keyText.contains('t soap org')) {
        return 10;
      }
      if (titleLower == 'white soap' ||
          keyText.contains('santoor white') ||
          keyText.contains('t soap white')) {
        return 15;
      }
      if (keyText.contains('santoor alo') || keyText.contains('aloe fresh')) {
        return 20;
      }
      if (keyText.contains('santoor hand wash') ||
          (keyText.contains('santoor') && keyText.contains('hand wash'))) {
        return 25;
      }
      if (keyText.contains('abhyang') ||
          keyText.contains('santoor gold') ||
          keyText.contains('royal sandal')) {
        return 30;
      }
      if (keyText.contains('chandrika') ||
          titleLower.contains('c.s') ||
          keyText.contains('chk')) {
        return 35;
      }
      if (keyText.contains('softouch')) return 40;
      if (keyText.contains('giffy')) return 45;
      if (keyText.contains('led bulb') || keyText.contains('garnet')) return 50;
      if (_hasTokenAny(keyText, ['gls', '0 bulb', 'safelite', 'nite lamp'])) {
        return 55;
      }
      if (keyText.contains('top/front') || keyText.contains('safewash')) {
        return 60;
      }
      if (keyText.contains('maxkleen') || keyText.contains('max clean')) {
        return 65;
      }
      if (keyText.contains('body wash') || keyText.contains('b wash')) {
        return 70;
      }
      if (keyText.contains('body lotion') || keyText.contains('b lotion')) {
        return 75;
      }
      if (keyText.contains('glucovita') || keyText.contains('talc')) return 80;
      if (keyText.contains('jo soap') || keyText.contains('jo perfume')) {
        return 90;
      }
      if (keyText.contains('agarbatti')) return 100;
      return 300;
    }

    if (comp == 'fena') {
      if (titleLower == 'test item') return 990;
      if (keyText.contains('fena detergent powder') ||
          keyText.contains('fena powermax')) {
        return 10;
      }
      if (keyText.contains('fena detergent soap')) return 20;
      if (keyText.contains('fena superwash') || keyText.contains('fena')) {
        return 30;
      }
      if (keyText.contains('nip')) return 40;
      return 300;
    }

    if (comp == 'emami') {
      if (titleLower == 'z.b regular' ||
          (keyText.contains('zandu balm') && !keyText.contains('ultra'))) {
        return 10;
      }
      if (keyText.contains('z.b. ultra') || keyText.contains('ultra power')) {
        return 15;
      }
      if (titleLower == 'b p cream' ||
          keyText.contains('boroplus antiseptic')) {
        return 20;
      }
      if (titleLower == 'n.o oil' || keyText.contains('navratna cool hair')) {
        return 25;
      }
      if (titleLower == 'k k shampoo' || keyText.contains('anti-hairfall')) {
        return 30;
      }
      if (keyText.contains('f & h cream') ||
          keyText.contains('fairness cream')) {
        return 35;
      }
      if (keyText.contains('b p bodylotion') ||
          keyText.contains('body lotion')) {
        return 40;
      }
      if (keyText.contains('navratna')) return 45;
      if (keyText.contains('kesh king') || keyText.contains('k k ')) return 50;
      if (keyText.contains('boroplus') || keyText.contains('b p ')) return 55;
      if (keyText.contains('dermicool') || keyText.contains('dermi cool')) {
        return 60;
      }
      if (keyText.contains('7 oils')) return 65;
      if (keyText.contains('fair & handsome') || keyText.contains('f & h')) {
        return 70;
      }
      if (keyText.contains('pure glow')) return 75;
      if (keyText.contains('zendu') || keyText.contains('zandu')) return 80;
      return 300;
    }

    if (comp == 'funfoods') {
      if (titleLower == 'v m original' ||
          keyText.contains('veg mayonnaise original')) {
        return 10;
      }
      if (_hasTokenAny(keyText, [
        'veg mayo',
        'mayonnaise',
        'delite mayo',
        'mayo',
      ])) {
        return 20;
      }
      if (titleLower == 'cake' || keyText.contains('kuppies')) return 30;
      if (keyText.contains('pizza') || keyText.contains('pasta')) return 40;
      if (keyText.contains('sandwich spread')) return 50;
      if (keyText.contains('peanut butter') ||
          keyText.contains('chocolate milk spread')) {
        return 60;
      }
      if (keyText.contains('custard')) return 70;
      return 300;
    }

    if (comp == 'cadbury') {
      if (titleLower == 'cdm') return 10;
      if (keyText.contains('cadbury dairy milk') &&
          !_hasTokenAny(keyText, ['crackle', 'lollyb', 'lick'])) {
        return 12;
      }
      if (keyText.contains('silk')) return 15;
      if (keyText.contains('crispello')) return 20;
      if (keyText.contains('five star') || keyText.contains('5star')) {
        return 25;
      }
      if (keyText.contains('oreo')) return 30;
      if (keyText.contains('perk')) return 35;
      if (titleLower == 'cdm 50/105' ||
          _hasTokenAny(keyText, ['crackle', 'roast almond', 'fruit & nut'])) {
        return 40;
      }
      if (keyText.contains('bournville')) return 45;
      if (keyText.contains('gems')) return 50;
      if (keyText.contains('fuse')) return 55;
      if (keyText.contains('bournvita')) return 60;
      if (keyText.contains('shot')) return 65;
      if (keyText.contains('celebration')) return 70;
      if (keyText.contains('chocobakes')) return 75;
      if (keyText.contains('choclairs')) return 80;
      if (keyText.contains('temptation')) return 85;
      if (keyText.contains('lickables')) return 90;
      if (keyText.contains('milkinis')) return 95;
      if (keyText.contains('tang')) return 100;
      return 300;
    }

    if (comp == 'dabur') {
      if (keyText.contains('red paste') || keyText.contains('dabur red')) {
        return 10;
      }
      if (keyText.contains('amla oil') || keyText.contains('amla hair oil')) {
        return 15;
      }
      if (keyText.contains('vatika') && keyText.contains('sham')) return 20;
      if (keyText.contains('honey')) return 25;
      if (keyText.contains('meswak')) return 30;
      if (keyText.contains('sarso')) return 35;
      if (keyText.contains('dantmanjan')) return 40;
      if (keyText.contains('hajmola')) return 45;
      if (keyText.contains('gulabari')) return 50;
      if (keyText.contains('chyawanprash') || keyText.contains('chawanprash')) {
        return 55;
      }
      if (keyText.contains('lal tail')) return 60;
      if (keyText.contains('almond')) return 65;
      if (keyText.contains('vatika')) return 70;
      if (keyText.contains('jasmin')) return 75;
      if (keyText.contains('babool')) return 80;
      if (keyText.contains('odonil')) return 85;
      if (keyText.contains('odomos')) return 90;
      if (keyText.contains('odopic')) return 95;
      if (keyText.contains('coconut oil')) return 100;
      if (keyText.contains('sanifresh')) return 110;
      if (keyText.contains('dazzl')) return 120;
      return 300;
    }

    if (comp == 'gowardhan') {
      if (keyText.contains('ghee')) return 10;
      if (keyText.contains('cheese')) return 20;
      if (keyText.contains('paneer')) return 30;
      if (keyText.contains('chikki')) return 40;
      if (keyText.contains('gulab jamun')) return 50;
      if (keyText.contains('avvatar')) return 60;
      if (keyText.contains('sweets') ||
          _hasTokenAny(keyText, ['kaju', 'pedha'])) {
        return 70;
      }
      return 300;
    }

    if (comp == 'maha tea') {
      if (keyText.contains('special tea')) return 10;
      if (keyText.contains('bahana')) return 20;
      if (keyText.contains('family mix')) return 30;
      if (keyText.contains('maha gold')) return 40;
      return 300;
    }

    return 300;
  }

  /// Returns the effective Order Booking group title for a product:
  /// - Explicit [CatalogProduct.orderGroup] == [ungroupedOrderGroupMarker] -> `null` (standalone)
  /// - Multi-variant Purva products (2+ internal variants) -> custom `orderGroup` if set, otherwise [product.name] so they appear as Order Screen dropdown groups (while Manas stays untouched)
  /// - Explicit non-empty [CatalogProduct.orderGroup] (on single-SKU items) -> that custom group name
  /// - Default single-SKU items (both Manas and Purva, including 1-variant split SKUs) -> auto-detected [manasFamilyKeyFor]
  static String? effectiveOrderGroupTitle(CatalogProduct product) {
    final custom = product.orderGroup?.trim() ?? '';
    if (custom == ungroupedOrderGroupMarker) return null;
    if (product.hasMultiVariants) {
      if (custom.isNotEmpty) return custom;
      if (product.firm.trim().toLowerCase() == purva.toLowerCase()) {
        return product.name.trim();
      }
      return null;
    }
    if (custom.isNotEmpty) {
      return custom;
    }
    return manasFamilyKeyFor(product);
  }

  /// Groups flat SKUs by their custom or auto-detected product family for
  /// Order Booking dropdowns and ERP group-wise organization, keeping user
  /// catalog groups intact while sorting hot-selling groups first and products
  /// inside every group serially (MRP ascending, then ml/g/pcs ascending).
  static List<OrderProductGroup> groupProductsForOrderBooking(
    List<CatalogProduct> products, {
    Map<String, int>? orderCountsByProductId,
    Map<String, int>? unitsSoldByProductId,
    DateTime? asOf,
  }) {
    final groupsByKey = <String, List<CatalogProduct>>{};
    final groupTitles = <String, String>{};
    final hasCustomTitle = <String>{};
    final orderedKeys = <String>[];

    for (final p in products) {
      final groupTitle = effectiveOrderGroupTitle(p);
      final String key;
      final String title;
      if (groupTitle != null && groupTitle.isNotEmpty) {
        final normName = groupTitle.trim().toUpperCase();
        key =
            'grp::${p.firm.trim().toLowerCase()}::${p.company.trim().toLowerCase()}::$normName';
        title = groupTitle;
      } else {
        key = 'sku::${p.id}';
        title = p.name;
      }
      if (!groupsByKey.containsKey(key)) {
        orderedKeys.add(key);
        groupsByKey[key] = <CatalogProduct>[];
        groupTitles[key] = title;
      }
      final custom = p.orderGroup?.trim() ?? '';
      if (custom.isNotEmpty &&
          custom != ungroupedOrderGroupMarker &&
          !hasCustomTitle.contains(key)) {
        groupTitles[key] = custom;
        hasCustomTitle.add(key);
      }
      groupsByKey[key]!.add(p);
    }

    final builtGroups = orderedKeys
        .map((key) {
          final list = groupsByKey[key]!;
          if (list.length > 1) {
            list.sort((a, b) {
              final fa = isForceSaleActiveForProduct(a, asOf: asOf);
              final fb = isForceSaleActiveForProduct(b, asOf: asOf);
              if (fa != fb) return fa ? -1 : 1;
              return _compareGroupedManasSkus(a, b);
            });
          }
          final title = list.length == 1 && !hasCustomTitle.contains(key)
              ? list.first.name
              : (groupTitles[key] ?? list.first.name);
          return OrderProductGroup(
            groupKey: key,
            title: title,
            skus: List<CatalogProduct>.unmodifiable(list),
          );
        })
        .toList(growable: false);

    if (builtGroups.length <= 1) return builtGroups;

    double groupStockSum(OrderProductGroup g) {
      var sum = 0.0;
      for (final s in g.skus) {
        if (findProductById(s.id) == null) {
          if (s.variants.isNotEmpty) {
            for (final v in s.variants) {
              sum += v.stock > 0 ? v.stock : 0.0;
            }
          } else {
            sum += s.stock > 0 ? s.stock : 0.0;
          }
          continue;
        }
        if (s.variants.isNotEmpty) {
          for (final v in s.variants) {
            sum += getLiveStock(s.id, variantLabel: v.label);
          }
        } else {
          sum += getLiveStock(s.id);
        }
      }
      return sum;
    }

    int groupOrdersCount(OrderProductGroup g) {
      if (orderCountsByProductId == null || orderCountsByProductId.isEmpty) {
        return 0;
      }
      var sum = 0;
      for (final s in g.skus) {
        sum += orderCountsByProductId[s.id] ?? 0;
      }
      return sum;
    }

    int groupUnitsSold(OrderProductGroup g) {
      if (unitsSoldByProductId == null || unitsSoldByProductId.isEmpty) {
        return 0;
      }
      var sum = 0;
      for (final s in g.skus) {
        sum += unitsSoldByProductId[s.id] ?? 0;
      }
      return sum;
    }

    final meta =
        <
          String,
          ({bool forceSale, int orders, int units, double stock, int catRank})
        >{
          for (final g in builtGroups)
            g.groupKey: (
              forceSale: isForceSaleActiveForGroup(g, asOf: asOf),
              orders: groupOrdersCount(g),
              units: groupUnitsSold(g),
              stock: groupStockSum(g),
              catRank: _catalogHotGroupRank(g),
            ),
        };

    final indexed = builtGroups.asMap().entries.toList();
    indexed.sort((ea, eb) {
      final a = ea.value;
      final b = eb.value;
      final ma = meta[a.groupKey]!;
      final mb = meta[b.groupKey]!;

      if (ma.forceSale != mb.forceSale) return ma.forceSale ? -1 : 1;

      final aIsTest = a.title.trim().toLowerCase() == 'test item';
      final bIsTest = b.title.trim().toLowerCase() == 'test item';
      if (aIsTest != bIsTest) return aIsTest ? 1 : -1;

      final aActive = ma.orders > 0 || ma.stock > 0.0001;
      final bActive = mb.orders > 0 || mb.stock > 0.0001;
      final sameComp =
          a.primarySku.company.trim().toLowerCase() ==
          b.primarySku.company.trim().toLowerCase();
      if (sameComp && a.primarySku.company.trim().toLowerCase() == 'reckitt') {
        final bucketA = _reckittFamilyBucket(ma.catRank);
        final bucketB = _reckittFamilyBucket(mb.catRank);
        if (bucketA != bucketB) return bucketA.compareTo(bucketB);
        if (bucketA >= 4 && aActive != bActive) return aActive ? -1 : 1;
        if (ma.catRank != mb.catRank) return ma.catRank.compareTo(mb.catRank);
        if (aActive != bActive) return aActive ? -1 : 1;
      } else {
        if (aActive != bActive) return aActive ? -1 : 1;
      }

      if (ma.orders != mb.orders) return mb.orders.compareTo(ma.orders);
      if (ma.catRank != mb.catRank) return ma.catRank.compareTo(mb.catRank);
      if (ma.orders == 0 && sameComp && ma.catRank < 300) {
        // Within the same catalog family tier (e.g. standalone SKUs of same brand), keep serial price/ml order
        final serialCmp = compareSerialProducts(a.primarySku, b.primarySku);
        if (serialCmp != 0) return serialCmp;
      }
      if (ma.units != mb.units) return mb.units.compareTo(ma.units);
      if (ma.stock != mb.stock) return mb.stock.compareTo(ma.stock);
      final serialCmp = compareSerialProducts(a.primarySku, b.primarySku);
      if (serialCmp != 0) return serialCmp;
      return ea.key.compareTo(eb.key);
    });
    return indexed.map((e) => e.value).toList(growable: false);
  }
}

/// Display group for order booking cards: wraps either a variant-native Purva
/// product or 1..N flat Manas SKUs sharing the same product family.
class OrderProductGroup {
  final String groupKey;
  final String title;
  final List<CatalogProduct> skus;

  const OrderProductGroup({
    required this.groupKey,
    required this.title,
    required this.skus,
  });

  CatalogProduct get primarySku => skus.first;
  bool get hasGroupedSkus => skus.length > 1;
  bool get hasCustomOrderGroup => skus.any(
    (s) =>
        (s.orderGroup ?? '').trim().isNotEmpty &&
        s.orderGroup!.trim() != OrderCatalogService.ungroupedOrderGroupMarker,
  );
}
