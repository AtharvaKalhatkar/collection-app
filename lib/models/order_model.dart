import '../data/tally_stock_names_data.dart';
import '../services/order_catalog_service.dart';
import '../utils/gowardhan_ghee_helper.dart';
import '../utils/pack_hierarchy_helper.dart';

class ProductBatch {
  final String id;
  final String batchNo;
  final double purchaseRate;
  final double saleRate;
  final double mrp;
  final double gstPercent;
  final double stock;
  final String? supplierName;
  final String? variantLabel;
  final DateTime receivedDate;
  final String? notes;

  ProductBatch({
    required this.id,
    required this.batchNo,
    this.purchaseRate = 0.0,
    this.saleRate = 0.0,
    this.mrp = 0.0,
    this.gstPercent = 0.0,
    this.stock = 0.0,
    this.supplierName,
    this.variantLabel,
    DateTime? receivedDate,
    this.notes,
  }) : receivedDate = receivedDate ?? DateTime.now();

  static String formatPriceToken(double rate) {
    if (rate <= 0) return '0';
    if ((rate - rate.roundToDouble()).abs() < 0.005) {
      return '${rate.round()}';
    }
    return rate.toStringAsFixed(2);
  }

  /// Auto-generates a human-readable, rate-encoded batch number such as
  /// `B-R9.30-01` or `B-P9-S10-01` so every invoice/stock row immediately
  /// identifies the price batch it came from.
  static String generateBatchNo({
    required double purchaseRate,
    required double saleRate,
    Iterable<ProductBatch> existingBatches = const [],
  }) {
    final p = purchaseRate < 0 ? 0.0 : purchaseRate;
    final s = saleRate < 0 ? 0.0 : saleRate;
    final String base;
    if (p > 0 && s > 0 && (p - s).abs() > 0.005) {
      base = 'B-P${formatPriceToken(p)}-S${formatPriceToken(s)}';
    } else if (p > 0) {
      base = 'B-R${formatPriceToken(p)}';
    } else if (s > 0) {
      base = 'B-R${formatPriceToken(s)}';
    } else {
      base = 'B-STK';
    }

    final taken = existingBatches
        .map((b) => b.batchNo.trim().toUpperCase())
        .toSet();
    int seq = 1;
    String candidate = '$base-${seq.toString().padLeft(2, '0')}';
    while (taken.contains(candidate.toUpperCase())) {
      seq++;
      candidate = '$base-${seq.toString().padLeft(2, '0')}';
    }
    return candidate;
  }

  double get effectiveRate => saleRate > 0 ? saleRate : purchaseRate;

  String get formattedStock => stock == stock.roundToDouble()
      ? '${stock.toInt()}'
      : stock.toStringAsFixed(2);

  ProductBatch copyWith({
    String? id,
    String? batchNo,
    double? purchaseRate,
    double? saleRate,
    double? mrp,
    double? gstPercent,
    double? stock,
    String? supplierName,
    String? variantLabel,
    DateTime? receivedDate,
    String? notes,
  }) => ProductBatch(
    id: id ?? this.id,
    batchNo: batchNo ?? this.batchNo,
    purchaseRate: purchaseRate ?? this.purchaseRate,
    saleRate: saleRate ?? this.saleRate,
    mrp: mrp ?? this.mrp,
    gstPercent: gstPercent ?? this.gstPercent,
    stock: stock ?? this.stock,
    supplierName: supplierName ?? this.supplierName,
    variantLabel: variantLabel ?? this.variantLabel,
    receivedDate: receivedDate ?? this.receivedDate,
    notes: notes ?? this.notes,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'batchNo': batchNo,
    'purchaseRate': purchaseRate,
    'saleRate': saleRate,
    if (mrp > 0) 'mrp': mrp,
    if (gstPercent > 0) 'gstPercent': gstPercent,
    'stock': stock,
    if (supplierName != null && supplierName!.isNotEmpty)
      'supplierName': supplierName,
    if (variantLabel != null && variantLabel!.isNotEmpty)
      'variantLabel': variantLabel,
    'receivedDate': receivedDate.toIso8601String(),
    if (notes != null && notes!.isNotEmpty) 'notes': notes,
  };

  factory ProductBatch.fromJson(Map<String, dynamic> json) => ProductBatch(
    id:
        json['id'] as String? ??
        'batch_${DateTime.now().microsecondsSinceEpoch}',
    batchNo: json['batchNo'] as String? ?? 'B-01',
    purchaseRate: (json['purchaseRate'] as num?)?.toDouble() ?? 0.0,
    saleRate: (json['saleRate'] as num?)?.toDouble() ?? 0.0,
    mrp: (json['mrp'] as num?)?.toDouble() ?? 0.0,
    gstPercent: (json['gstPercent'] as num?)?.toDouble() ?? 0.0,
    stock: (json['stock'] as num?)?.toDouble() ?? 0.0,
    supplierName: json['supplierName'] as String?,
    variantLabel: json['variantLabel'] as String?,
    receivedDate:
        DateTime.tryParse(json['receivedDate'] as String? ?? '') ??
        DateTime.now(),
    notes: json['notes'] as String?,
  );
}

class ProductPackVariant {
  final String label;
  final int unitsPerCase;
  final int pcsPerPatti;
  final int pattiPerOuter;
  final int pcsPerOuter;
  final int pcsPerJar;
  final String margin;
  final String defaultUnit;
  final double rate;
  final double purchaseRate;
  final double mrp;
  final double gstPercent;
  final String hsnCode;
  final double stock;
  final String scheme;
  final String? freeProductId;
  final String? freeVariantLabel;
  final String? freeProductName;
  final String? caseNote;
  final int? sortOrder;

  const ProductPackVariant({
    required this.label,
    required this.unitsPerCase,
    this.pcsPerPatti = 0,
    this.pattiPerOuter = 0,
    this.pcsPerOuter = 0,
    this.pcsPerJar = 0,
    this.margin = '',
    this.defaultUnit = 'Pcs',
    this.rate = 0.0,
    this.purchaseRate = 0.0,
    this.mrp = 0.0,
    this.gstPercent = 0.0,
    this.hsnCode = '',
    this.stock = 0.0,
    this.scheme = '',
    this.freeProductId,
    this.freeVariantLabel,
    this.freeProductName,
    this.caseNote,
    this.sortOrder,
  });

  String get schemeDisplayLabel {
    final s = scheme.trim();
    if (s.isEmpty) return '';
    final fn = freeProductName?.trim() ?? '';
    return fn.isNotEmpty ? '$s ($fn Free)' : s;
  }

  double get saleRateWithGst =>
      rate > 0 ? rate * (1.0 + (gstPercent.clamp(0.0, 100.0) / 100.0)) : 0.0;

  int get effectivePcsPerOuter => PackHierarchyHelper.effectivePcsPerOuter(
    pcsPerPatti: pcsPerPatti,
    pattiPerOuter: pattiPerOuter,
    pcsPerOuter: pcsPerOuter,
  );

  bool get hasMultiTierPacking =>
      pcsPerPatti > 0 || pcsPerJar > 0 || effectivePcsPerOuter > 0;

  ProductPackVariant copyWith({
    String? label,
    int? unitsPerCase,
    int? pcsPerPatti,
    int? pattiPerOuter,
    int? pcsPerOuter,
    int? pcsPerJar,
    String? margin,
    String? defaultUnit,
    double? rate,
    double? purchaseRate,
    double? mrp,
    double? gstPercent,
    String? hsnCode,
    double? stock,
    String? scheme,
    String? freeProductId,
    String? freeVariantLabel,
    String? freeProductName,
    bool clearFreeProduct = false,
    String? caseNote,
    int? sortOrder,
    bool clearSortOrder = false,
  }) => ProductPackVariant(
    label: label ?? this.label,
    unitsPerCase: unitsPerCase ?? this.unitsPerCase,
    pcsPerPatti: pcsPerPatti ?? this.pcsPerPatti,
    pattiPerOuter: pattiPerOuter ?? this.pattiPerOuter,
    pcsPerOuter: pcsPerOuter ?? this.pcsPerOuter,
    pcsPerJar: pcsPerJar ?? this.pcsPerJar,
    margin: margin ?? this.margin,
    defaultUnit: defaultUnit ?? this.defaultUnit,
    rate: rate ?? this.rate,
    purchaseRate: purchaseRate ?? this.purchaseRate,
    mrp: mrp ?? this.mrp,
    gstPercent: gstPercent ?? this.gstPercent,
    hsnCode: hsnCode ?? this.hsnCode,
    stock: stock ?? this.stock,
    scheme: scheme ?? this.scheme,
    freeProductId: clearFreeProduct
        ? null
        : (freeProductId ?? this.freeProductId),
    freeVariantLabel: clearFreeProduct
        ? null
        : (freeVariantLabel ?? this.freeVariantLabel),
    freeProductName: clearFreeProduct
        ? null
        : (freeProductName ?? this.freeProductName),
    caseNote: caseNote ?? this.caseNote,
    sortOrder: clearSortOrder ? null : (sortOrder ?? this.sortOrder),
  );

  Map<String, dynamic> toJson() => {
    'label': label,
    'unitsPerCase': unitsPerCase,
    if (pcsPerPatti > 0) 'pcsPerPatti': pcsPerPatti,
    if (pattiPerOuter > 0) 'pattiPerOuter': pattiPerOuter,
    if (pcsPerOuter > 0) 'pcsPerOuter': pcsPerOuter,
    if (pcsPerJar > 0) 'pcsPerJar': pcsPerJar,
    if (margin.isNotEmpty) 'margin': margin,
    if (defaultUnit != 'Pcs') 'defaultUnit': defaultUnit,
    if (rate > 0) 'rate': rate,
    if (purchaseRate > 0) 'purchaseRate': purchaseRate,
    if (mrp > 0) 'mrp': mrp,
    if (gstPercent > 0) 'gstPercent': gstPercent,
    if (hsnCode.isNotEmpty) 'hsnCode': hsnCode,
    if (stock > 0) 'stock': stock,
    if (scheme.isNotEmpty) 'scheme': scheme,
    if (freeProductId != null && freeProductId!.isNotEmpty)
      'freeProductId': freeProductId,
    if (freeVariantLabel != null && freeVariantLabel!.isNotEmpty)
      'freeVariantLabel': freeVariantLabel,
    if (freeProductName != null && freeProductName!.isNotEmpty)
      'freeProductName': freeProductName,
    if (caseNote != null && caseNote!.isNotEmpty) 'caseNote': caseNote,
    if (sortOrder != null) 'sortOrder': sortOrder,
  };

  factory ProductPackVariant.fromJson(Map<String, dynamic> json) =>
      ProductPackVariant(
        label: json['label'] as String? ?? '',
        unitsPerCase: (json['unitsPerCase'] as num?)?.toInt() ?? 24,
        pcsPerPatti: (json['pcsPerPatti'] as num?)?.toInt() ?? 0,
        pattiPerOuter: (json['pattiPerOuter'] as num?)?.toInt() ?? 0,
        pcsPerOuter: (json['pcsPerOuter'] as num?)?.toInt() ?? 0,
        pcsPerJar: (json['pcsPerJar'] as num?)?.toInt() ?? 0,
        margin: json['margin'] as String? ?? '',
        defaultUnit: json['defaultUnit'] as String? ?? 'Pcs',
        rate: (json['rate'] as num?)?.toDouble() ?? 0.0,
        purchaseRate: (json['purchaseRate'] as num?)?.toDouble() ?? 0.0,
        mrp: (json['mrp'] as num?)?.toDouble() ?? 0.0,
        gstPercent: (json['gstPercent'] as num?)?.toDouble() ?? 0.0,
        hsnCode: json['hsnCode'] as String? ?? '',
        stock: (json['stock'] as num?)?.toDouble() ?? 0.0,
        scheme: json['scheme'] as String? ?? '',
        freeProductId: json['freeProductId'] as String?,
        freeVariantLabel: json['freeVariantLabel'] as String?,
        freeProductName: json['freeProductName'] as String?,
        caseNote: json['caseNote'] as String?,
        sortOrder: (json['sortOrder'] as num?)?.toInt(),
      );

  static final RegExp _serialPriceRegex = RegExp(
    r'(?:RS\.?|MRP\.?|₹)\s*(\d+(?:\.\d+)?)',
    caseSensitive: false,
  );
  static final RegExp _serialComboMeasureRegex = RegExp(
    r'(\d+(?:\.\d+)?)\s*\+\s*(\d+(?:\.\d+)?)\s*(KG|GMS?|GR|GM|G|LTR|L|ML|W|UN|PCS|U|S)\b',
    caseSensitive: false,
  );
  static final RegExp _serialMultiPackMeasureRegex = RegExp(
    r'(\d+(?:\.\d+)?)\s*(KG|GMS?|GR|GM|G|LTR|L|ML|W|UN|PCS|U|S)?\s*[x×*]\s*(\d+(?:\.\d+)?)\s*(KG|GMS?|GR|GM|G|LTR|L|ML|W|UN|PCS|U|S)?\b',
    caseSensitive: false,
  );
  static final RegExp _serialSingleMeasureRegex = RegExp(
    r'(\d+(?:\.\d+)?)\s*(KG|GMS?|GR|GM|G|LTR|L|ML|W|UN|PCS|U|S|HR|HRS|H)\b',
    caseSensitive: false,
  );

  static double _unitScaleForMeasure(String unitUpper) {
    if (unitUpper == 'KG' || unitUpper == 'LTR' || unitUpper == 'L') {
      return 1000.0;
    }
    return 1.0;
  }

  /// Extracts explicit MRP/Rs price from a product or pack label (e.g. `Rs.35`).
  static double extractSerialPrice(String text) {
    final m = _serialPriceRegex.firstMatch(text);
    if (m == null) return 0.0;
    return double.tryParse(m.group(1)!) ?? 0.0;
  }

  /// Extracts comparable serial pack measure (ml / g / watts / count) ascending
  /// so `100ml -> 200ml -> 300ml -> 1L` and `100g -> 100gx4 -> 150gx4` sort cleanly.
  static double extractSerialPackMeasure(String text) {
    final combo = _serialComboMeasureRegex.firstMatch(text);
    if (combo != null) {
      final a = double.tryParse(combo.group(1)!) ?? 0.0;
      final b = double.tryParse(combo.group(2)!) ?? 0.0;
      final scale = _unitScaleForMeasure(combo.group(3)!.toUpperCase());
      if (a > 0 || b > 0) return (a + b) * scale;
    }
    final multi = _serialMultiPackMeasureRegex.firstMatch(text);
    if (multi != null) {
      final a = double.tryParse(multi.group(1)!) ?? 0.0;
      final b = double.tryParse(multi.group(3)!) ?? 0.0;
      final u1 = (multi.group(2) ?? '').toUpperCase();
      final u2 = (multi.group(4) ?? '').toUpperCase();
      final unit = u1.isNotEmpty ? u1 : u2;
      if (unit.isNotEmpty && a > 0 && b > 0) {
        return a * b * _unitScaleForMeasure(unit);
      }
    }
    final single = _serialSingleMeasureRegex.firstMatch(text);
    if (single == null) return 0.0;
    final val = double.tryParse(single.group(1)!) ?? 0.0;
    return val * _unitScaleForMeasure(single.group(2)!.toUpperCase());
  }

  /// Sorts variants by custom [sortOrder] first when any variant is ranked,
  /// otherwise MRP-wise ascending and then serial pack size (ml/g/pcs) ascending
  /// (preserving original relative order on ties).
  static List<ProductPackVariant> sortMrpWise(
    List<ProductPackVariant> variants,
  ) {
    if (variants.length <= 1) return variants;
    final hasCustomOrder = variants.any((v) => v.sortOrder != null);
    final indexed = variants.asMap().entries.toList();
    indexed.sort((a, b) {
      if (hasCustomOrder) {
        final ar = a.value.sortOrder ?? 999999;
        final br = b.value.sortOrder ?? 999999;
        final rCmp = ar.compareTo(br);
        if (rCmp != 0) return rCmp;
      }
      final parsedA = extractSerialPrice(a.value.label);
      final parsedB = extractSerialPrice(b.value.label);
      final priceA = a.value.mrp > 0 ? a.value.mrp : parsedA;
      final priceB = b.value.mrp > 0 ? b.value.mrp : parsedB;
      if (priceA > 0 || priceB > 0) {
        final am = priceA > 0 ? priceA : double.infinity;
        final bm = priceB > 0 ? priceB : double.infinity;
        final cmp = am.compareTo(bm);
        if (cmp != 0) return cmp;
      }
      final sizeA = extractSerialPackMeasure(a.value.label);
      final sizeB = extractSerialPackMeasure(b.value.label);
      if (sizeA > 0 && sizeB > 0) {
        final sCmp = sizeA.compareTo(sizeB);
        if (sCmp != 0) return sCmp;
      } else if ((sizeA > 0) != (sizeB > 0)) {
        return sizeA > 0 ? -1 : 1;
      }
      if (a.value.unitsPerCase != b.value.unitsPerCase &&
          a.value.unitsPerCase > 0 &&
          b.value.unitsPerCase > 0) {
        return b.value.unitsPerCase.compareTo(a.value.unitsPerCase);
      }
      return a.key.compareTo(b.key);
    });
    return indexed.map((e) => e.value).toList(growable: false);
  }

  /// Formats variant dropdown label placing MRP first whenever MRP > 0.
  String dropdownDisplayLabel({
    bool includeCaseTag = true,
    bool includeMargin = true,
  }) {
    final trimmed = label.trim();
    final hasLeadingMrp =
        trimmed.startsWith('₹') || trimmed.toUpperCase().startsWith('MRP');
    final mrpPrefix = (mrp > 0 && !hasLeadingMrp)
        ? 'MRP ₹${mrp == mrp.roundToDouble() ? '${mrp.toInt()}' : mrp.toStringAsFixed(2)} • '
        : '';
    final hasCaseSuffix = RegExp(
      r'\([^)]*/CS\)$',
      caseSensitive: false,
    ).hasMatch(trimmed);
    final casePart = (includeCaseTag && !hasCaseSuffix)
        ? ' • ${caseNote ?? '$unitsPerCase'}/CS'
        : '';
    final marginPart = (includeMargin && margin.trim().isNotEmpty)
        ? ' • $margin'
        : '';
    return '$mrpPrefix$trimmed$casePart$marginPart';
  }
}

class CatalogProduct {
  /// Local durable stock movement counters, removed from the public cloud row.
  final Map<String, dynamic>? inventoryMutation;
  final String id;
  final String name;
  final String category;
  final String subcategory;
  final String company;
  final String firm;
  final String packing;
  final double mrp;
  final double rate;
  final double purchaseRate;
  final double gstPercent;
  final String defaultUnit; // 'Pcs', 'Outer', 'Box', 'Nodes'
  final String? code;
  final String hsnCode;
  final int unitsPerCase;
  final double weightKg;
  final String? photoUrl;
  final String? photoBase64;
  final String availability;
  final double stock;
  final String scheme;
  final String? freeProductId;
  final String? freeVariantLabel;
  final String? freeProductName;
  final String margin;
  final List<ProductPackVariant> variants;
  final List<ProductBatch> batches;
  final String alternateUnit;
  final bool gstApplicable;
  final String hsnSource;
  final String hsnDescription;
  final String gstRateSource;
  final String taxabilityType;
  final String typeOfSupply;
  final String reportingUom;
  final String rateOfDuty;
  final bool maintainInBatches;
  final String? orderGroup;
  final int? sortOrder;
  final int pcsPerPatti;
  final int pattiPerOuter;
  final int pcsPerOuter;
  final int pcsPerJar;
  final bool customNameLock;
  /// Manual sales visibility only. Stock, purchases and historical bills remain.
  final bool hiddenFromBilling;

  const CatalogProduct({
    this.inventoryMutation,
    required this.id,
    required this.name,
    required this.category,
    this.subcategory = 'General',
    required this.company,
    this.firm = 'Purva Enterprises',
    this.packing = '',
    this.mrp = 0.0,
    required this.rate,
    this.purchaseRate = 0.0,
    this.gstPercent = 0.0,
    this.defaultUnit = 'Pcs',
    this.code,
    this.hsnCode = '',
    this.unitsPerCase = 24,
    this.weightKg = 0.0,
    this.photoUrl,
    this.photoBase64,
    this.availability = 'In Stock',
    this.stock = 0.0,
    this.scheme = '',
    this.freeProductId,
    this.freeVariantLabel,
    this.freeProductName,
    this.margin = '',
    this.variants = const [],
    this.batches = const [],
    this.alternateUnit = 'CV',
    this.gstApplicable = true,
    this.hsnSource = 'Specify Details Here',
    this.hsnDescription = '',
    this.gstRateSource = 'Specify Details Here',
    this.taxabilityType = 'Taxable',
    this.typeOfSupply = 'Goods',
    this.reportingUom = '',
    this.rateOfDuty = '',
    this.maintainInBatches = false,
    this.orderGroup,
    this.sortOrder,
    this.pcsPerPatti = 0,
    this.pattiPerOuter = 0,
    this.pcsPerOuter = 0,
    this.pcsPerJar = 0,
    this.customNameLock = false,
    this.hiddenFromBilling = false,
  });

  /// Registered by `OrderCatalogService` to detect when a built-in SKU's `name`
  /// was explicitly changed by the user away from its catalog default.
  static bool Function(String productId, String productName)?
  builtInRenamedChecker;

  int get effectivePcsPerOuter => PackHierarchyHelper.effectivePcsPerOuter(
    pcsPerPatti: pcsPerPatti,
    pattiPerOuter: pattiPerOuter,
    pcsPerOuter: pcsPerOuter,
  );

  bool get hasMultiTierPacking =>
      pcsPerPatti > 0 || pcsPerJar > 0 || effectivePcsPerOuter > 0;

  bool get hasVariants => variants.isNotEmpty;

  /// True only when a product bundles 2+ internal pack variants.
  /// Single-SKU records with 1 variant behave like flat SKUs for Order Grouping.
  bool get hasMultiVariants => variants.length > 1;
  bool get hasBatches => batches.isNotEmpty;

  CatalogProduct withoutBatchTracking() {
    if (batches.isEmpty && !maintainInBatches) return this;
    return copyWith(batches: const <ProductBatch>[], maintainInBatches: false);
  }

  String tallyDisplayName([ProductPackVariant? variant]) {
    final effectiveVariant =
        variant ?? (variants.length == 1 ? variants.first : null);
    final renamed =
        customNameLock || (builtInRenamedChecker?.call(id, name) ?? false);
    if (!hasMultiVariants && renamed) {
      return formatOfficialTallyStockItemName(
        productId: id,
        productName: name,
        variantLabel: effectiveVariant?.label,
        packing: packing,
        mrp: (effectiveVariant != null && effectiveVariant.mrp > 0)
            ? effectiveVariant.mrp
            : mrp,
        unitsPerCase:
            (effectiveVariant != null && effectiveVariant.unitsPerCase > 0)
            ? effectiveVariant.unitsPerCase
            : unitsPerCase,
        allowOfficialLookup: false,
        preserveExactName: true,
      );
    }
    return formatOfficialTallyStockItemName(
      productId: id,
      productName: name,
      variantLabel: effectiveVariant?.label,
      packing: packing,
      mrp: (effectiveVariant != null && effectiveVariant.mrp > 0)
          ? effectiveVariant.mrp
          : mrp,
      unitsPerCase:
          (effectiveVariant != null && effectiveVariant.unitsPerCase > 0)
          ? effectiveVariant.unitsPerCase
          : unitsPerCase,
      allowOfficialLookup: !renamed,
      preserveExactName: renamed && effectiveVariant == null,
    );
  }

  List<ProductBatch> batchesForVariant(String? variantLabel) {
    if (batches.isEmpty) return const [];
    final norm = variantLabel?.trim().toLowerCase() ?? '';
    if (norm.isEmpty) return batches;
    return batches
        .where(
          (b) =>
              (b.variantLabel == null || b.variantLabel!.trim().isEmpty) ||
              b.variantLabel!.trim().toLowerCase() == norm,
        )
        .toList();
  }

  ProductBatch? batchByNoOrId(String? batchNo, {String? batchId}) {
    if (batches.isEmpty) return null;
    if (batchId != null && batchId.trim().isNotEmpty) {
      for (final b in batches) {
        if (b.id == batchId.trim()) return b;
      }
    }
    if (batchNo != null && batchNo.trim().isNotEmpty) {
      final norm = batchNo.trim().toLowerCase();
      for (final b in batches) {
        if (b.batchNo.trim().toLowerCase() == norm) return b;
      }
    }
    return null;
  }

  ProductBatch? activeBatchForSale({String? variantLabel}) {
    final candidates = batchesForVariant(variantLabel);
    if (candidates.isEmpty) return null;
    for (final b in candidates) {
      if (b.stock > 0.0001) return b;
    }
    return candidates.first;
  }

  CatalogProduct resolveBatch(ProductBatch? batch) {
    if (batch == null) return this;
    return copyWith(
      rate: batch.saleRate > 0 ? batch.saleRate : rate,
      purchaseRate: batch.purchaseRate > 0 ? batch.purchaseRate : purchaseRate,
      mrp: batch.mrp > 0 ? batch.mrp : mrp,
      gstPercent: batch.gstPercent > 0 ? batch.gstPercent : gstPercent,
      stock: batch.stock,
    );
  }

  ProductPackVariant? variantByLabel(String? label) {
    if (variants.isEmpty) return null;
    if (label == null || label.trim().isEmpty) return variants.first;
    final norm = label.trim().toLowerCase();
    for (final v in variants) {
      if (v.label.trim().toLowerCase() == norm) return v;
    }
    return variants.first;
  }

  String get schemeDisplayLabel {
    final s = scheme.trim();
    if (s.isEmpty) return '';
    final fn = freeProductName?.trim() ?? '';
    return fn.isNotEmpty ? '$s ($fn Free)' : s;
  }

  CatalogProduct resolveVariant(ProductPackVariant? variant) {
    if (variant == null) return this;
    final isolateMultiVariant = variants.length > 1;
    final useVariantFree =
        (variant.scheme.isNotEmpty || isolateMultiVariant) &&
        variant.freeProductId != null &&
        variant.freeProductId!.isNotEmpty;
    final String resolvedScheme = isolateMultiVariant
        ? variant.scheme
        : (variant.scheme.isNotEmpty ? variant.scheme : scheme);
    final String resolvedMargin = isolateMultiVariant
        ? variant.margin
        : (variant.margin.isNotEmpty ? variant.margin : margin);
    final String? resolvedFreeId = isolateMultiVariant
        ? (useVariantFree ? variant.freeProductId : null)
        : (variant.scheme.isNotEmpty
              ? (useVariantFree ? variant.freeProductId : null)
              : freeProductId);
    final String? resolvedFreeVar = isolateMultiVariant
        ? (useVariantFree ? variant.freeVariantLabel : null)
        : (variant.scheme.isNotEmpty
              ? (useVariantFree ? variant.freeVariantLabel : null)
              : freeVariantLabel);
    final String? resolvedFreeName = isolateMultiVariant
        ? (useVariantFree ? variant.freeProductName : null)
        : (variant.scheme.isNotEmpty
              ? (useVariantFree ? variant.freeProductName : null)
              : freeProductName);
    final bool shouldClearFree = isolateMultiVariant
        ? !useVariantFree
        : (variant.scheme.isNotEmpty && !useVariantFree);
    return copyWith(
      packing: variant.label,
      unitsPerCase: variant.unitsPerCase > 0
          ? variant.unitsPerCase
          : unitsPerCase,
      pcsPerPatti: isolateMultiVariant
          ? variant.pcsPerPatti
          : (variant.pcsPerPatti > 0 ? variant.pcsPerPatti : pcsPerPatti),
      pattiPerOuter: isolateMultiVariant
          ? variant.pattiPerOuter
          : (variant.pattiPerOuter > 0 ? variant.pattiPerOuter : pattiPerOuter),
      pcsPerOuter: isolateMultiVariant
          ? variant.pcsPerOuter
          : (variant.pcsPerOuter > 0 ? variant.pcsPerOuter : pcsPerOuter),
      pcsPerJar: isolateMultiVariant
          ? variant.pcsPerJar
          : (variant.pcsPerJar > 0 ? variant.pcsPerJar : pcsPerJar),
      margin: resolvedMargin,
      defaultUnit: variant.defaultUnit.isNotEmpty
          ? variant.defaultUnit
          : defaultUnit,
      rate: isolateMultiVariant
          ? variant.rate
          : (variant.rate > 0 ? variant.rate : rate),
      purchaseRate: isolateMultiVariant
          ? variant.purchaseRate
          : (variant.purchaseRate > 0 ? variant.purchaseRate : purchaseRate),
      mrp: isolateMultiVariant
          ? variant.mrp
          : (variant.mrp > 0 ? variant.mrp : mrp),
      gstPercent: !gstApplicable
          ? 0.0
          : (variant.gstPercent > 0 ? variant.gstPercent : gstPercent),
      hsnCode: (variant.hsnCode.isNotEmpty) ? variant.hsnCode : hsnCode,
      stock: variant.stock,
      scheme: resolvedScheme,
      freeProductId: resolvedFreeId,
      freeVariantLabel: resolvedFreeVar,
      freeProductName: resolvedFreeName,
      clearFreeProduct: shouldClearFree,
    );
  }

  double get unitPrice => rate;

  double get saleRateWithGst =>
      rate > 0 ? rate * (1.0 + (gstPercent.clamp(0.0, 100.0) / 100.0)) : 0.0;

  String get formattedStock {
    if (stock == stock.roundToDouble()) {
      return '${stock.toInt()}';
    }
    return stock.toStringAsFixed(2);
  }

  CatalogProduct copyWith({
    Map<String, dynamic>? inventoryMutation,
    String? id,
    String? name,
    String? category,
    String? subcategory,
    String? company,
    String? firm,
    String? packing,
    double? mrp,
    double? rate,
    double? purchaseRate,
    double? gstPercent,
    String? defaultUnit,
    String? code,
    String? hsnCode,
    int? unitsPerCase,
    double? weightKg,
    String? photoUrl,
    String? photoBase64,
    bool clearPhotoUrl = false,
    bool clearPhotoBase64 = false,
    String? availability,
    double? stock,
    String? scheme,
    String? freeProductId,
    String? freeVariantLabel,
    String? freeProductName,
    bool clearFreeProduct = false,
    String? margin,
    List<ProductPackVariant>? variants,
    List<ProductBatch>? batches,
    String? alternateUnit,
    bool? gstApplicable,
    String? hsnSource,
    String? hsnDescription,
    String? gstRateSource,
    String? taxabilityType,
    String? typeOfSupply,
    String? reportingUom,
    String? rateOfDuty,
    bool? maintainInBatches,
    String? orderGroup,
    bool clearOrderGroup = false,
    int? sortOrder,
    bool clearSortOrder = false,
    int? pcsPerPatti,
    int? pattiPerOuter,
    int? pcsPerOuter,
    int? pcsPerJar,
    bool? customNameLock,
    bool? hiddenFromBilling,
  }) => CatalogProduct(
    inventoryMutation: inventoryMutation ?? this.inventoryMutation,
    id: id ?? this.id,
    name: name ?? this.name,
    category: category ?? this.category,
    subcategory: subcategory ?? this.subcategory,
    company: company ?? this.company,
    firm: firm ?? this.firm,
    packing: packing ?? this.packing,
    mrp: mrp ?? this.mrp,
    rate: rate ?? this.rate,
    purchaseRate: purchaseRate ?? this.purchaseRate,
    gstPercent: gstPercent ?? this.gstPercent,
    defaultUnit: defaultUnit ?? this.defaultUnit,
    code: code ?? this.code,
    hsnCode: hsnCode ?? this.hsnCode,
    unitsPerCase: unitsPerCase ?? this.unitsPerCase,
    weightKg: weightKg ?? this.weightKg,
    photoUrl: clearPhotoUrl ? null : (photoUrl ?? this.photoUrl),
    photoBase64: clearPhotoBase64 ? null : (photoBase64 ?? this.photoBase64),
    availability: availability ?? this.availability,
    stock: stock ?? this.stock,
    scheme: scheme ?? this.scheme,
    freeProductId: clearFreeProduct
        ? null
        : (freeProductId ?? this.freeProductId),
    freeVariantLabel: clearFreeProduct
        ? null
        : (freeVariantLabel ?? this.freeVariantLabel),
    freeProductName: clearFreeProduct
        ? null
        : (freeProductName ?? this.freeProductName),
    margin: margin ?? this.margin,
    variants: variants ?? this.variants,
    batches: batches ?? this.batches,
    alternateUnit: alternateUnit ?? this.alternateUnit,
    gstApplicable: gstApplicable ?? this.gstApplicable,
    hsnSource: hsnSource ?? this.hsnSource,
    hsnDescription: hsnDescription ?? this.hsnDescription,
    gstRateSource: gstRateSource ?? this.gstRateSource,
    taxabilityType: taxabilityType ?? this.taxabilityType,
    typeOfSupply: typeOfSupply ?? this.typeOfSupply,
    reportingUom: reportingUom ?? this.reportingUom,
    rateOfDuty: rateOfDuty ?? this.rateOfDuty,
    maintainInBatches: maintainInBatches ?? this.maintainInBatches,
    orderGroup: clearOrderGroup ? null : (orderGroup ?? this.orderGroup),
    sortOrder: clearSortOrder ? null : (sortOrder ?? this.sortOrder),
    pcsPerPatti: pcsPerPatti ?? this.pcsPerPatti,
    pattiPerOuter: pattiPerOuter ?? this.pattiPerOuter,
    pcsPerOuter: pcsPerOuter ?? this.pcsPerOuter,
    pcsPerJar: pcsPerJar ?? this.pcsPerJar,
    customNameLock: customNameLock ?? this.customNameLock,
    hiddenFromBilling: hiddenFromBilling ?? this.hiddenFromBilling,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'category': category,
    if (inventoryMutation != null) '_inventoryMutation': inventoryMutation,
    'subcategory': subcategory,
    'company': company,
    'firm': firm,
    'packing': packing,
    'mrp': mrp,
    'rate': rate,
    if (purchaseRate > 0) 'purchaseRate': purchaseRate,
    if (gstPercent > 0) 'gstPercent': gstPercent,
    'defaultUnit': defaultUnit,
    'code': code,
    if (hsnCode.isNotEmpty) 'hsnCode': hsnCode,
    'unitsPerCase': unitsPerCase,
    'weightKg': weightKg,
    'photoUrl': photoUrl,
    'photoBase64': photoBase64,
    'availability': availability,
    'stock': stock,
    'scheme': scheme,
    if (freeProductId != null && freeProductId!.isNotEmpty)
      'freeProductId': freeProductId,
    if (freeVariantLabel != null && freeVariantLabel!.isNotEmpty)
      'freeVariantLabel': freeVariantLabel,
    if (freeProductName != null && freeProductName!.isNotEmpty)
      'freeProductName': freeProductName,
    'margin': margin,
    if (variants.isNotEmpty)
      'variants': variants.map((v) => v.toJson()).toList(),
    if (batches.isNotEmpty) 'batches': batches.map((b) => b.toJson()).toList(),
    if (alternateUnit != 'CV') 'alternateUnit': alternateUnit,
    if (!gstApplicable) 'gstApplicable': gstApplicable,
    if (hsnSource != 'Specify Details Here') 'hsnSource': hsnSource,
    if (hsnDescription.isNotEmpty) 'hsnDescription': hsnDescription,
    if (gstRateSource != 'Specify Details Here') 'gstRateSource': gstRateSource,
    if (taxabilityType != 'Taxable') 'taxabilityType': taxabilityType,
    if (typeOfSupply != 'Goods') 'typeOfSupply': typeOfSupply,
    if (reportingUom.isNotEmpty) 'reportingUom': reportingUom,
    if (rateOfDuty.isNotEmpty) 'rateOfDuty': rateOfDuty,
    if (maintainInBatches) 'maintainInBatches': maintainInBatches,
    if (orderGroup != null && orderGroup!.trim().isNotEmpty)
      'orderGroup': orderGroup!.trim(),
    if (sortOrder != null) 'sortOrder': sortOrder,
    if (pcsPerPatti > 0) 'pcsPerPatti': pcsPerPatti,
    if (pattiPerOuter > 0) 'pattiPerOuter': pattiPerOuter,
    if (pcsPerOuter > 0) 'pcsPerOuter': pcsPerOuter,
    if (pcsPerJar > 0) 'pcsPerJar': pcsPerJar,
    if (customNameLock) 'customNameLock': customNameLock,
    if (hiddenFromBilling) 'hiddenFromBilling': true,
  };

  factory CatalogProduct.fromJson(Map<String, dynamic> json) => CatalogProduct(
    hiddenFromBilling: json['hiddenFromBilling'] == true,
    inventoryMutation: json['_inventoryMutation'] is Map
        ? Map<String, dynamic>.from(json['_inventoryMutation'] as Map)
        : null,
    id: json['id'] as String,
    name: json['name'] as String,
    category: json['category'] as String? ?? 'General',
    subcategory: json['subcategory'] as String? ?? 'General',
    company: json['company'] as String? ?? '',
    firm: json['firm'] as String? ?? 'Purva Enterprises',
    packing: json['packing'] as String? ?? '',
    mrp: (json['mrp'] as num?)?.toDouble() ?? 0.0,
    rate: (json['rate'] as num?)?.toDouble() ?? 0.0,
    purchaseRate: (json['purchaseRate'] as num?)?.toDouble() ?? 0.0,
    gstPercent: (json['gstPercent'] as num?)?.toDouble() ?? 0.0,
    defaultUnit: json['defaultUnit'] as String? ?? 'Pcs',
    code: json['code'] as String?,
    hsnCode: json['hsnCode'] as String? ?? '',
    unitsPerCase: (json['unitsPerCase'] as num?)?.toInt() ?? 24,
    weightKg: (json['weightKg'] as num?)?.toDouble() ?? 0.0,
    photoUrl: json['photoUrl'] as String?,
    photoBase64: json['photoBase64'] as String?,
    availability: json['availability'] as String? ?? 'In Stock',
    stock: (json['stock'] as num?)?.toDouble() ?? 0.0,
    scheme: json['scheme'] as String? ?? '',
    freeProductId: json['freeProductId'] as String?,
    freeVariantLabel: json['freeVariantLabel'] as String?,
    freeProductName: json['freeProductName'] as String?,
    margin: json['margin'] as String? ?? '',
    variants: (json['variants'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((v) => ProductPackVariant.fromJson(Map<String, dynamic>.from(v)))
        .toList(),
    batches: (json['batches'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((b) => ProductBatch.fromJson(Map<String, dynamic>.from(b)))
        .toList(),
    alternateUnit: json['alternateUnit'] as String? ?? 'CV',
    gstApplicable: json['gstApplicable'] as bool? ?? true,
    hsnSource: json['hsnSource'] as String? ?? 'Specify Details Here',
    hsnDescription: json['hsnDescription'] as String? ?? '',
    gstRateSource: json['gstRateSource'] as String? ?? 'Specify Details Here',
    taxabilityType: json['taxabilityType'] as String? ?? 'Taxable',
    typeOfSupply: json['typeOfSupply'] as String? ?? 'Goods',
    reportingUom: json['reportingUom'] as String? ?? '',
    rateOfDuty: json['rateOfDuty'] as String? ?? '',
    maintainInBatches: json['maintainInBatches'] as bool? ?? false,
    orderGroup: (json['orderGroup'] as String?)?.trim(),
    sortOrder: (json['sortOrder'] as num?)?.toInt(),
    pcsPerPatti: (json['pcsPerPatti'] as num?)?.toInt() ?? 0,
    pattiPerOuter: (json['pattiPerOuter'] as num?)?.toInt() ?? 0,
    pcsPerOuter: (json['pcsPerOuter'] as num?)?.toInt() ?? 0,
    pcsPerJar: (json['pcsPerJar'] as num?)?.toInt() ?? 0,
    customNameLock: json['customNameLock'] as bool? ?? false,
  );
}

class OrderItem {
  /// Converts excess units (>= unitsPerCase) into whole Cases + remainder Units
  /// so entering 24 Pcs on a 1 CS = 24 Pcs item shows 1 CS, 0 UT.
  static ({int cases, int units, int totalUnits}) normalizeCaseAndUnits({
    required int cases,
    required int units,
    required int unitsPerCase,
    bool preserveLooseUnits = false,
  }) {
    final safeCases = cases < 0 ? 0 : cases;
    final safeUnits = units < 0 ? 0 : units;
    final upc = unitsPerCase > 0 ? unitsPerCase : 1;
    final total = (safeCases * upc) + safeUnits;
    if (preserveLooseUnits) {
      return (cases: safeCases, units: safeUnits, totalUnits: total);
    }
    if (upc > 1 && safeUnits >= upc) {
      return (cases: total ~/ upc, units: total % upc, totalUnits: total);
    }
    if (upc == 1 && safeUnits > 0) {
      return (cases: total, units: 0, totalUnits: total);
    }
    return (cases: safeCases, units: safeUnits, totalUnits: total);
  }

  /// Converts a target selling price for 1 Case (`schemePerCase`, GST-inclusive)
  /// into the equivalent `discountPercent` against the catalog Case value
  /// (`saleRateWithGst * unitsPerCase`).
  /// Example: 1 CS = ₹640.08, target = ₹500 -> `(640.08 - 500) / 640.08 * 100 = 21.8848%`.
  static double discountPercentForCaseScheme({
    required double schemePerCase,
    required double rate,
    double gstPercent = 0.0,
    required int unitsPerCase,
  }) {
    if (schemePerCase <= 0 || rate <= 0) return 0.0;
    final safeUpc = unitsPerCase > 0 ? unitsPerCase : 1;
    final saleRateWithGst =
        rate * (1.0 + (gstPercent.clamp(0.0, 100.0) / 100.0));
    final caseValueWithGst = saleRateWithGst * safeUpc;
    if (caseValueWithGst <= 0 || schemePerCase >= caseValueWithGst) return 0.0;
    return (((caseValueWithGst - schemePerCase) / caseValueWithGst) * 100.0)
        .clamp(0.0, 100.0)
        .toDouble();
  }

  /// Derives the discounted 1-Case selling price (`₹/CS`, GST-inclusive) from `discountPercent`.
  static double caseSchemeFromDiscountPercent({
    required double discountPercent,
    required double rate,
    double gstPercent = 0.0,
    required int unitsPerCase,
  }) {
    if (discountPercent <= 0 || rate <= 0) return 0.0;
    final safeUpc = unitsPerCase > 0 ? unitsPerCase : 1;
    final saleRateWithGst =
        rate * (1.0 + (gstPercent.clamp(0.0, 100.0) / 100.0));
    return saleRateWithGst *
        safeUpc *
        (1.0 - (discountPercent.clamp(0.0, 100.0) / 100.0));
  }

  /// Formats a discount/scheme percentage cleanly up to 2 trimmed decimals (e.g. `5%`, `2.5%`, `21.88%`).
  static String formatDiscountPercent(double pct) {
    if (pct <= 0) return '';
    final rounded2 = (pct * 100).round() / 100.0;
    if (rounded2 <= 0) return '0.01%';
    if ((rounded2 - rounded2.roundToDouble()).abs() < 0.005) {
      return '${rounded2.round()}%';
    }
    if ((rounded2 * 10 - (rounded2 * 10).roundToDouble()).abs() < 0.01) {
      return '${rounded2.toStringAsFixed(1)}%';
    }
    return '${rounded2.toStringAsFixed(2)}%';
  }

  final String productId;
  final String productName;
  final String company;
  final String category;
  final String subcategory;
  final String packing;
  final double rate;
  final double gstPercent;
  final double discountPercent;
  final double backendSchemePercent;
  final double schemePerCase;
  final double gheeMarginPerKg;
  final int pcsPerPatti;
  final int pattiPerOuter;
  final int pcsPerOuter;
  final int pcsPerJar;
  int quantity;
  String unit; // 'Pcs', 'Outer', 'Box', 'Nodes'
  int cases;
  int units;
  int unitsPerCase;
  double weightKg;
  final String? photoUrl;
  final String? photoBase64;
  final String? variantLabel;
  final bool isFreeGift;
  final String? comboParentKey;
  final bool customRateLock;

  static String _formatCompactSchemeRupee(double val) {
    if ((val - val.roundToDouble()).abs() < 0.005) {
      return '₹${val.round()}';
    }
    return '₹${val.toStringAsFixed(2)}';
  }

  /// Human-readable summary of any scheme, case rate, margin, or free-gift
  /// tag applied by the salesman to this line item (empty when none).
  String get schemeShareSummary {
    if (isFreeGift) return 'Free';
    final pctLabel = formatDiscountPercent(discountPercent);
    if (gheeMarginPerKg > 0) {
      final marginText =
          'Margin ${_formatCompactSchemeRupee(gheeMarginPerKg)}/kg';
      return pctLabel.isNotEmpty ? '$marginText ($pctLabel)' : marginText;
    }
    if (schemePerCase > 0) {
      final caseText = 'Scheme: ${_formatCompactSchemeRupee(schemePerCase)}/CS';
      return pctLabel.isNotEmpty ? '$caseText ($pctLabel)' : caseText;
    }
    if (pctLabel.isNotEmpty) {
      return 'Scheme: $pctLabel';
    }
    return '';
  }

  OrderItem({
    required this.productId,
    required this.productName,
    required this.company,
    required this.category,
    this.subcategory = 'General',
    required this.packing,
    required this.rate,
    this.gstPercent = 0.0,
    this.discountPercent = 0.0,
    this.backendSchemePercent = 0.0,
    this.schemePerCase = 0.0,
    this.gheeMarginPerKg = 0.0,
    this.pcsPerPatti = 0,
    this.pattiPerOuter = 0,
    this.pcsPerOuter = 0,
    this.pcsPerJar = 0,
    required this.quantity,
    this.unit = 'Pcs',
    this.cases = 0,
    this.units = 0,
    this.unitsPerCase = 24,
    this.weightKg = 0.0,
    this.photoUrl,
    this.photoBase64,
    this.variantLabel,
    this.isFreeGift = false,
    this.comboParentKey,
    this.customRateLock = false,
  });

  static String cartKeyFor(
    String productId, [
    String? variantLabel,
    String? batchNo,
    String? comboChildParentKey,
  ]) {
    final trimmed = variantLabel?.trim() ?? '';
    final base = trimmed.isEmpty ? productId : '${productId}__$trimmed';
    final cleanBatch = batchNo?.trim() ?? '';
    final withBatch = cleanBatch.isEmpty ? base : '$base@@$cleanBatch';
    final cleanParent = comboChildParentKey?.trim() ?? '';
    return cleanParent.isEmpty ? withBatch : '$withBatch::combo::$cleanParent';
  }

  String get cartKey =>
      cartKeyFor(productId, variantLabel, null, comboParentKey);

  String get baseCartKey => cartKeyFor(productId, variantLabel);

  String get displayName => OrderCatalogService.formatLineItemName(
    productId: productId,
    productName: productName,
    variantLabel: variantLabel,
    packing: packing,
    unitsPerCase: unitsPerCase,
  );

  OrderItem withoutPhotoBase64() =>
      (photoBase64 == null || photoBase64!.isEmpty)
      ? this
      : OrderItem(
          productId: productId,
          productName: productName,
          company: company,
          category: category,
          subcategory: subcategory,
          packing: packing,
          rate: rate,
          gstPercent: gstPercent,
          discountPercent: discountPercent,
          backendSchemePercent: backendSchemePercent,
          schemePerCase: schemePerCase,
          gheeMarginPerKg: gheeMarginPerKg,
          pcsPerPatti: pcsPerPatti,
          pattiPerOuter: pattiPerOuter,
          pcsPerOuter: pcsPerOuter,
          pcsPerJar: pcsPerJar,
          quantity: quantity,
          unit: unit,
          cases: cases,
          units: units,
          unitsPerCase: unitsPerCase,
          weightKg: weightKg,
          photoUrl: photoUrl,
          photoBase64: null,
          variantLabel: variantLabel,
          isFreeGift: isFreeGift,
          comboParentKey: comboParentKey,
          customRateLock: customRateLock,
        );

  double get unitPrice => rate;

  double get saleRateWithGst =>
      rate > 0 ? rate * (1.0 + (gstPercent.clamp(0.0, 100.0) / 100.0)) : 0.0;

  bool get isGowardhanGhee => GowardhanGheeHelper.isGowardhanGhee(
    productName: productName,
    company: company,
    productId: productId,
    variantLabel: variantLabel,
  );

  double get gheeUnitsPerKg => isGowardhanGhee
      ? GowardhanGheeHelper.unitsPerKg(
          productName: productName,
          packing: packing,
          variantLabel: variantLabel,
        )
      : 0.0;

  double get orderedKg => isGowardhanGhee && gheeUnitsPerKg > 0
      ? GowardhanGheeHelper.kgFromUnits(
          totalUnits: totalUnits,
          unitsPerKg: gheeUnitsPerKg,
        )
      : totalWeightKg;

  int get effectivePcsPerOuter => PackHierarchyHelper.effectivePcsPerOuter(
    pcsPerPatti: pcsPerPatti,
    pattiPerOuter: pattiPerOuter,
    pcsPerOuter: pcsPerOuter,
  );

  bool get hasMultiTierPacking =>
      pcsPerPatti > 0 || pcsPerJar > 0 || effectivePcsPerOuter > 0;

  String get tierBreakdownLabel => PackHierarchyHelper.formatBreakdown(
    totalUnits: totalUnits,
    unitsPerCase: unitsPerCase,
    pcsPerPatti: pcsPerPatti,
    pattiPerOuter: pattiPerOuter,
    pcsPerOuter: pcsPerOuter,
    pcsPerJar: pcsPerJar,
  );

  double get effectiveSchemePerCase => schemePerCase > 0
      ? schemePerCase
      : caseSchemeFromDiscountPercent(
          discountPercent: discountPercent,
          rate: rate,
          gstPercent: gstPercent,
          unitsPerCase: unitsPerCase,
        );

  int get totalUnits {
    if (cases > 0 || units > 0) {
      return (cases * (unitsPerCase > 0 ? unitsPerCase : 1)) + units;
    }
    return quantity;
  }

  double get totalWeightKg {
    if (weightKg <= 0) return 0.0;
    if (unitsPerCase > 0) {
      return weightKg * (totalUnits / unitsPerCase);
    }
    return weightKg * (cases > 0 ? cases : 1);
  }

  double get grossSubtotal {
    final effectiveUnits = totalUnits;
    return rate * (effectiveUnits > 0 ? effectiveUnits : quantity);
  }

  double get effectiveDiscountPercent => discountPercent > 0.0001
      ? discountPercent.clamp(0.0, 100.0).toDouble()
      : backendSchemePercent.clamp(0.0, 100.0).toDouble();

  double get discountAmount =>
      grossSubtotal * (effectiveDiscountPercent / 100.0);

  double get taxableSubtotal => grossSubtotal - discountAmount;

  double get gstAmount =>
      taxableSubtotal * (gstPercent.clamp(0.0, 100.0) / 100.0);

  double get subtotal => taxableSubtotal + gstAmount;

  double get total => subtotal;

  Map<String, dynamic> toJson() => {
    'productId': productId,
    'productName': productName,
    'company': company,
    'category': category,
    'subcategory': subcategory,
    'packing': packing,
    'rate': rate,
    if (gstPercent > 0) 'gstPercent': gstPercent,
    if (discountPercent > 0) 'discountPercent': discountPercent,
    if (backendSchemePercent > 0) 'backendSchemePercent': backendSchemePercent,
    if (schemePerCase > 0) 'schemePerCase': schemePerCase,
    if (gheeMarginPerKg > 0) 'gheeMarginPerKg': gheeMarginPerKg,
    if (pcsPerPatti > 0) 'pcsPerPatti': pcsPerPatti,
    if (pattiPerOuter > 0) 'pattiPerOuter': pattiPerOuter,
    if (pcsPerOuter > 0) 'pcsPerOuter': pcsPerOuter,
    if (pcsPerJar > 0) 'pcsPerJar': pcsPerJar,
    'quantity': totalUnits,
    'unit': unit,
    'cases': cases,
    'units': units,
    'unitsPerCase': unitsPerCase,
    'weightKg': weightKg,
    'photoUrl': photoUrl,
    'photoBase64': photoBase64,
    if (variantLabel != null && variantLabel!.isNotEmpty)
      'variantLabel': variantLabel,
    if (isFreeGift) 'isFreeGift': true,
    if (comboParentKey != null && comboParentKey!.isNotEmpty)
      'comboParentKey': comboParentKey,
    if (customRateLock) 'customRateLock': true,
    'subtotal': subtotal,
  };

  factory OrderItem.fromJson(Map<String, dynamic> json) => OrderItem(
    productId: json['productId'] as String,
    productName: json['productName'] as String,
    company: json['company'] as String? ?? '',
    category: json['category'] as String? ?? '',
    subcategory: json['subcategory'] as String? ?? 'General',
    packing: json['packing'] as String? ?? '',
    rate: (json['rate'] as num?)?.toDouble() ?? 0.0,
    gstPercent: ((json['gstPercent'] as num?)?.toDouble() ?? 0.0)
        .clamp(0.0, 100.0)
        .toDouble(),
    discountPercent:
        ((json['discountPercent'] as num?)?.toDouble() ??
                (json['schemePercent'] as num?)?.toDouble() ??
                0.0)
            .clamp(0.0, 100.0)
            .toDouble(),
    backendSchemePercent:
        ((json['backendSchemePercent'] as num?)?.toDouble() ?? 0.0)
            .clamp(0.0, 100.0)
            .toDouble(),
    schemePerCase: ((json['schemePerCase'] as num?)?.toDouble() ?? 0.0)
        .clamp(0.0, 999999.0)
        .toDouble(),
    gheeMarginPerKg:
        ((json['gheeMarginPerKg'] as num?)?.toDouble() ??
                (json['marginPercent'] as num?)?.toDouble() ??
                0.0)
            .clamp(0.0, 99999.0)
            .toDouble(),
    pcsPerPatti: (json['pcsPerPatti'] as num?)?.toInt() ?? 0,
    pattiPerOuter: (json['pattiPerOuter'] as num?)?.toInt() ?? 0,
    pcsPerOuter: (json['pcsPerOuter'] as num?)?.toInt() ?? 0,
    pcsPerJar: (json['pcsPerJar'] as num?)?.toInt() ?? 0,
    quantity: (json['quantity'] as num?)?.toInt() ?? 0,
    unit: json['unit'] as String? ?? 'Pcs',
    cases: (json['cases'] as num?)?.toInt() ?? 0,
    units: (json['units'] as num?)?.toInt() ?? 0,
    unitsPerCase: (json['unitsPerCase'] as num?)?.toInt() ?? 24,
    weightKg: (json['weightKg'] as num?)?.toDouble() ?? 0.0,
    photoUrl: json['photoUrl'] as String?,
    photoBase64: json['photoBase64'] as String?,
    variantLabel: json['variantLabel'] as String?,
    isFreeGift: json['isFreeGift'] as bool? ?? false,
    comboParentKey: json['comboParentKey'] as String?,
    customRateLock: json['customRateLock'] as bool? ?? false,
  );

  OrderItem copyWith({
    double? rate,
    double? gstPercent,
    double? discountPercent,
    double? backendSchemePercent,
    double? schemePerCase,
    double? gheeMarginPerKg,
    int? pcsPerPatti,
    int? pattiPerOuter,
    int? pcsPerOuter,
    int? pcsPerJar,
    int? quantity,
    String? unit,
    int? cases,
    int? units,
    int? unitsPerCase,
    double? weightKg,
    String? photoUrl,
    String? photoBase64,
    String? variantLabel,
    bool? isFreeGift,
    String? comboParentKey,
    bool? customRateLock,
  }) => OrderItem(
    productId: productId,
    productName: productName,
    company: company,
    category: category,
    subcategory: subcategory,
    packing: packing,
    rate: rate ?? this.rate,
    gstPercent: gstPercent ?? this.gstPercent,
    discountPercent: discountPercent ?? this.discountPercent,
    backendSchemePercent: backendSchemePercent ?? this.backendSchemePercent,
    schemePerCase: schemePerCase ?? this.schemePerCase,
    gheeMarginPerKg: gheeMarginPerKg ?? this.gheeMarginPerKg,
    pcsPerPatti: pcsPerPatti ?? this.pcsPerPatti,
    pattiPerOuter: pattiPerOuter ?? this.pattiPerOuter,
    pcsPerOuter: pcsPerOuter ?? this.pcsPerOuter,
    pcsPerJar: pcsPerJar ?? this.pcsPerJar,
    quantity: quantity ?? this.quantity,
    unit: unit ?? this.unit,
    cases: cases ?? this.cases,
    units: units ?? this.units,
    unitsPerCase: unitsPerCase ?? this.unitsPerCase,
    weightKg: weightKg ?? this.weightKg,
    photoUrl: photoUrl ?? this.photoUrl,
    photoBase64: photoBase64 ?? this.photoBase64,
    variantLabel: variantLabel ?? this.variantLabel,
    isFreeGift: isFreeGift ?? this.isFreeGift,
    comboParentKey: comboParentKey ?? this.comboParentKey,
    customRateLock: customRateLock ?? this.customRateLock,
  );
}

class SalesOrderModel {
  final String id;
  final String orderNumber;
  final String firm; // 'Purva Enterprises' or 'Manas Sales'
  final String routeId;
  final String routeName;
  final String shopId;
  final String shopName;
  final String shopAddress;
  final String shopMobile;
  final String salesmanName;
  final String salesmanPhone;
  final DateTime orderDate;
  final List<OrderItem> items;
  final double totalAmount;
  final int totalQuantity;
  final String
  status; // 'Booked', 'Dispatched', 'Billed', 'Delivered', 'Cancelled', 'No Order'
  final String? notes;
  final String? noOrderReason;
  final bool? visitedOnLocation;
  final double? visitDistanceMeters;
  final double? visitLatitude;
  final double? visitLongitude;
  final DateTime updatedAt;

  /// Fixed 5-item "Reason for Not Ordering" catalog shown to salesmen.
  static const List<String> kNoOrderReasons = <String>[
    'Outlet closed',
    'Adequate Stock Available',
    'Previous Outstanding not clear',
    'Owner Not Available',
    'No Sale',
  ];

  SalesOrderModel({
    required this.id,
    required this.orderNumber,
    required this.firm,
    required this.routeId,
    required this.routeName,
    required this.shopId,
    required this.shopName,
    this.shopAddress = '',
    required this.shopMobile,
    required this.salesmanName,
    this.salesmanPhone = '',
    required this.orderDate,
    required this.items,
    required this.totalAmount,
    required this.totalQuantity,
    this.status = 'Booked',
    this.notes,
    this.noOrderReason,
    this.visitedOnLocation,
    this.visitDistanceMeters,
    this.visitLatitude,
    this.visitLongitude,
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? orderDate;

  SalesOrderModel copyWith({
    String? id,
    String? orderNumber,
    String? firm,
    String? routeId,
    String? routeName,
    String? shopId,
    String? shopName,
    String? shopAddress,
    String? shopMobile,
    String? salesmanName,
    String? salesmanPhone,
    DateTime? orderDate,
    List<OrderItem>? items,
    double? totalAmount,
    int? totalQuantity,
    String? status,
    String? notes,
    String? noOrderReason,
    bool clearNoOrderReason = false,
    bool? visitedOnLocation,
    double? visitDistanceMeters,
    double? visitLatitude,
    double? visitLongitude,
    DateTime? updatedAt,
  }) {
    return SalesOrderModel(
      id: id ?? this.id,
      orderNumber: orderNumber ?? this.orderNumber,
      firm: firm ?? this.firm,
      routeId: routeId ?? this.routeId,
      routeName: routeName ?? this.routeName,
      shopId: shopId ?? this.shopId,
      shopName: shopName ?? this.shopName,
      shopAddress: shopAddress ?? this.shopAddress,
      shopMobile: shopMobile ?? this.shopMobile,
      salesmanName: salesmanName ?? this.salesmanName,
      salesmanPhone: salesmanPhone ?? this.salesmanPhone,
      orderDate: orderDate ?? this.orderDate,
      items: items ?? this.items,
      totalAmount: totalAmount ?? this.totalAmount,
      totalQuantity: totalQuantity ?? this.totalQuantity,
      status: status ?? this.status,
      notes: notes ?? this.notes,
      noOrderReason: clearNoOrderReason
          ? null
          : (noOrderReason ?? this.noOrderReason),
      visitedOnLocation: visitedOnLocation ?? this.visitedOnLocation,
      visitDistanceMeters: visitDistanceMeters ?? this.visitDistanceMeters,
      visitLatitude: visitLatitude ?? this.visitLatitude,
      visitLongitude: visitLongitude ?? this.visitLongitude,
      updatedAt: updatedAt ?? DateTime.now(),
    );
  }

  String get businessName => firm;

  bool get isCancelled {
    final s = status.trim().toLowerCase();
    return s == 'cancelled' || s == 'canceled';
  }

  bool get isNoOrder {
    final s = status.trim().toLowerCase();
    return s == 'no order' ||
        (items.isEmpty &&
            noOrderReason != null &&
            noOrderReason!.trim().isNotEmpty);
  }

  String get formattedVisitDistance {
    final d = visitDistanceMeters;
    if (d == null) return '';
    if (d < 10) return 'At Store';
    if (d < 1000) return '${d.round()}m';
    return '${(d / 1000).toStringAsFixed(1)}km';
  }

  int get totalCases => items.fold(0, (sum, i) => sum + i.cases);
  int get totalLooseUnits => items.fold(0, (sum, i) => sum + i.units);
  double get totalWeightKg =>
      items.fold(0.0, (sum, i) => sum + i.totalWeightKg);
  int get linesCount => items.length;

  /// Resolves whether an order line belongs to Purva Enterprises, Manas Sales,
  /// or another custom firm using an optional catalog lookup, `productId`
  /// prefix, known company names, or [fallbackFirm].
  static String resolveItemFirm(
    OrderItem item, {
    String? Function(OrderItem item)? resolveCatalogFirm,
    String fallbackFirm = 'Purva Enterprises',
  }) {
    final catalogFirm = resolveCatalogFirm?.call(item)?.trim() ?? '';
    if (catalogFirm.isNotEmpty) return catalogFirm;
    final idLower = item.productId.trim().toLowerCase();
    if (idLower.startsWith('purva_') || idLower.startsWith('cp_purva_')) {
      return 'Purva Enterprises';
    }
    if (idLower.startsWith('manas_') || idLower.startsWith('cp_manas_')) {
      return 'Manas Sales';
    }
    final compLower = item.company.trim().toLowerCase();
    const purvaCompanies = {
      'wipro',
      'fena',
      'emami',
      'funfoods',
      'santoor',
      'boroplus',
      'zandu',
      'dermicool',
      'navratna',
      'kesh king',
    };
    const manasCompanies = {
      'cadbury',
      'dabur',
      'gowardhan',
      'reckitt',
      'maha tea',
    };
    if (purvaCompanies.contains(compLower)) return 'Purva Enterprises';
    if (manasCompanies.contains(compLower)) return 'Manas Sales';
    return fallbackFirm;
  }

  /// Resolves an order line's firm strictly from the live product catalog or
  /// explicit `purva_`/`manas_` SKU ID prefixes, falling back to [fallbackFirm]
  /// for legacy/custom lines without heuristics that could misclassify fixtures.
  static String resolveStrictItemFirm(
    OrderItem item, {
    String? Function(OrderItem item)? resolveCatalogFirm,
    required String fallbackFirm,
  }) {
    final catalogFirm = resolveCatalogFirm?.call(item)?.trim() ?? '';
    if (catalogFirm.isNotEmpty) return catalogFirm;
    final idLower = item.productId.trim().toLowerCase();
    if (idLower.startsWith('purva_') || idLower.startsWith('cp_purva_')) {
      return 'Purva Enterprises';
    }
    if (idLower.startsWith('manas_') || idLower.startsWith('cp_manas_')) {
      return 'Manas Sales';
    }
    return fallbackFirm;
  }

  static String firmTag(String firm) {
    if (firm == 'Purva Enterprises') return 'P';
    if (firm == 'Manas Sales') return 'M';
    final clean = firm.trim().toUpperCase().replaceAll(
      RegExp(r'[^A-Z0-9]'),
      '',
    );
    return clean.isEmpty ? 'F' : clean.substring(0, 1);
  }

  static String firmSlug(String firm) {
    if (firm == 'Purva Enterprises') return 'purva';
    if (firm == 'Manas Sales') return 'manas';
    final clean = firm
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return clean.isEmpty ? 'firm' : clean;
  }

  static String _stripSplitIdSuffix(String rawId) {
    var s = rawId.trim();
    for (final suffix in const ['__purva', '__manas', '-p', '-m']) {
      if (s.toLowerCase().endsWith(suffix)) {
        return s.substring(0, s.length - suffix.length);
      }
    }
    return s;
  }

  static String _stripSplitOrderNoSuffix(String rawOrderNo) {
    var s = rawOrderNo.trim();
    for (final suffix in const ['-P', '-M', '-p', '-m']) {
      if (s.endsWith(suffix)) {
        return s.substring(0, s.length - suffix.length);
      }
    }
    return s;
  }

  /// Splits [order] into one firm-pure [SalesOrderModel] per catalog firm if
  /// it contains lines from multiple firms (or fixes [firm] when all lines belong
  /// to a single different catalog firm).
  static List<SalesOrderModel> splitByFirm(
    SalesOrderModel order, {
    String? Function(OrderItem item)? resolveCatalogFirm,
    bool keepOriginalPrimaryId = true,
  }) {
    if (order.items.isEmpty) return <SalesOrderModel>[order];

    final Map<String, List<OrderItem>> byFirm = {};
    for (final it in order.items) {
      final f = resolveStrictItemFirm(
        it,
        resolveCatalogFirm: resolveCatalogFirm,
        fallbackFirm: order.firm,
      );
      byFirm.putIfAbsent(f, () => <OrderItem>[]).add(it);
    }

    final orderedFirms = <String>[
      if (byFirm.containsKey('Purva Enterprises')) 'Purva Enterprises',
      if (byFirm.containsKey('Manas Sales')) 'Manas Sales',
      ...byFirm.keys.where(
        (k) => k != 'Purva Enterprises' && k != 'Manas Sales',
      ),
    ];

    if (orderedFirms.length == 1) {
      final onlyFirm = orderedFirms.first;
      if (onlyFirm == order.firm) return <SalesOrderModel>[order];
      return <SalesOrderModel>[
        order.copyWith(firm: onlyFirm, updatedAt: order.updatedAt),
      ];
    }

    final primaryFirm = byFirm.containsKey(order.firm)
        ? order.firm
        : orderedFirms.first;
    final baseId = _stripSplitIdSuffix(order.id);
    final baseOrderNo = _stripSplitOrderNoSuffix(order.orderNumber);

    return orderedFirms
        .map((f) {
          final firmItems = byFirm[f]!;
          final sliceAmount = firmItems.fold<double>(
            0.0,
            (sum, it) => sum + it.subtotal,
          );
          final sliceQty = firmItems.fold<int>(
            0,
            (sum, it) => sum + it.totalUnits,
          );
          final isPrimary = keepOriginalPrimaryId && f == primaryFirm;
          return order.copyWith(
            id: isPrimary
                ? order.id
                : (keepOriginalPrimaryId
                      ? '${baseId}__${firmSlug(f)}'
                      : '${baseId}_${firmSlug(f)}'),
            orderNumber: isPrimary
                ? order.orderNumber
                : '$baseOrderNo-${firmTag(f)}',
            firm: f,
            items: firmItems,
            totalAmount: sliceAmount,
            totalQuantity: sliceQty,
            updatedAt: order.updatedAt,
          );
        })
        .toList(growable: false);
  }

  /// Combines one or more firm orders from the same outlet booking session into
  /// a single plain-text WhatsApp message with separated Purva / Manas blocks.
  static String formatPlainShareTextForOrders(
    List<SalesOrderModel> orders, {
    String? shopAddress,
    String? Function(OrderItem item)? resolveCatalogFirm,
  }) {
    if (orders.isEmpty) return '';
    String resolvedAddress = (shopAddress ?? '').trim();
    if (resolvedAddress.isEmpty) {
      for (final ord in orders) {
        if (ord.shopAddress.trim().isNotEmpty) {
          resolvedAddress = ord.shopAddress.trim();
          break;
        }
      }
    }
    if (orders.length == 1) {
      return orders.first.toPlainShareText(
        shopAddress: resolvedAddress,
        resolveCatalogFirm: resolveCatalogFirm,
      );
    }
    final first = orders.first;
    final combinedItems = <OrderItem>[for (final ord in orders) ...ord.items];
    final combinedOrder = first.copyWith(
      shopAddress: resolvedAddress,
      items: combinedItems,
      totalAmount: orders.fold<double>(0.0, (s, o) => s + o.totalAmount),
      totalQuantity: orders.fold<int>(0, (s, o) => s + o.totalQuantity),
    );
    return combinedOrder.toPlainShareText(
      shopAddress: resolvedAddress,
      resolveCatalogFirm: (item) {
        final direct = resolveCatalogFirm?.call(item)?.trim() ?? '';
        if (direct.isNotEmpty) return direct;
        for (final ord in orders) {
          if (ord.items.any((it) => identical(it, item))) return ord.firm;
        }
        return null;
      },
    );
  }

  /// Plain-text order summary containing Outlet, Route, Address (when known),
  /// Date, and items grouped cleanly with Purva Enterprises first and Manas
  /// Sales second (if any).
  String toPlainShareText({
    String? shopAddress,
    String? Function(OrderItem item)? resolveCatalogFirm,
  }) {
    final cleanOutlet = shopName.trim();
    final cleanRoute = routeName.trim().isNotEmpty
        ? routeName.trim()
        : 'General Route';
    final cleanAddress = (shopAddress ?? this.shopAddress).trim();
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final dateStr =
        '${orderDate.day.toString().padLeft(2, '0')} ${months[orderDate.month - 1]} ${orderDate.year}';

    String formatLine(int idx, OrderItem it) {
      final qtyStr = it.hasMultiTierPacking
          ? '${it.tierBreakdownLabel} (${it.totalUnits} UT)'
          : () {
              final qtyParts = <String>[
                if (it.cases > 0) '${it.cases} CS',
                if (it.units > 0) '${it.units} UT',
              ];
              return qtyParts.isNotEmpty
                  ? qtyParts.join(' ')
                  : '${it.quantity} ${it.unit}';
            }();
      final schemeTag = it.schemeShareSummary;
      if (schemeTag.isNotEmpty) {
        return '${idx + 1}. ${it.displayName} - $qtyStr [$schemeTag]';
      }
      return '${idx + 1}. ${it.displayName} - $qtyStr';
    }

    final buffer = StringBuffer()
      ..writeln('Outlet: $cleanOutlet')
      ..writeln('Route: $cleanRoute');
    if (cleanAddress.isNotEmpty) {
      buffer.writeln('Address: $cleanAddress');
    }
    buffer.writeln('Date: $dateStr');

    if (isNoOrder) {
      buffer.writeln('No Order Reason: ${noOrderReason ?? "Not specified"}');
      return buffer.toString().trim();
    }

    final Map<String, List<OrderItem>> byFirm = {};
    for (final it in items) {
      final f = resolveItemFirm(
        it,
        resolveCatalogFirm: resolveCatalogFirm,
        fallbackFirm: firm,
      );
      byFirm.putIfAbsent(f, () => <OrderItem>[]).add(it);
    }

    final orderedFirms = <String>[
      if (byFirm.containsKey('Purva Enterprises')) 'Purva Enterprises',
      if (byFirm.containsKey('Manas Sales')) 'Manas Sales',
      ...byFirm.keys.where(
        (k) => k != 'Purva Enterprises' && k != 'Manas Sales',
      ),
    ];

    for (final fName in orderedFirms) {
      final firmItems = byFirm[fName]!;
      final header = fName.trim().isNotEmpty ? '$fName Order:' : 'Order:';
      buffer.writeln();
      buffer.writeln(header);
      for (var i = 0; i < firmItems.length; i++) {
        buffer.writeln(formatLine(i, firmItems[i]));
      }
    }
    if (notes != null && notes!.trim().isNotEmpty) {
      buffer.writeln();
      buffer.writeln('Note: ${notes!.trim()}');
    }
    return buffer.toString().trim();
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'orderNumber': orderNumber,
    'firm': firm,
    'routeId': routeId,
    'routeName': routeName,
    'shopId': shopId,
    'shopName': shopName,
    if (shopAddress.trim().isNotEmpty) 'shopAddress': shopAddress,
    'shopMobile': shopMobile,
    'salesmanName': salesmanName,
    'salesmanPhone': salesmanPhone,
    'orderDate': orderDate.toIso8601String(),
    'items': items.map((i) => i.toJson()).toList(),
    'totalAmount': totalAmount,
    'totalQuantity': totalQuantity,
    'status': status,
    'notes': notes,
    if (noOrderReason != null) 'noOrderReason': noOrderReason,
    if (visitedOnLocation != null) 'visitedOnLocation': visitedOnLocation,
    if (visitDistanceMeters != null) 'visitDistanceMeters': visitDistanceMeters,
    if (visitLatitude != null) 'visitLatitude': visitLatitude,
    if (visitLongitude != null) 'visitLongitude': visitLongitude,
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory SalesOrderModel.fromJson(Map<String, dynamic> json) {
    final parsedOrderDate = json['orderDate'] != null
        ? DateTime.tryParse(json['orderDate'] as String) ?? DateTime.now()
        : DateTime.now();
    final parsedUpdatedAt = json['updatedAt'] != null
        ? DateTime.tryParse(json['updatedAt'] as String) ?? parsedOrderDate
        : parsedOrderDate;
    return SalesOrderModel(
      id: json['id'] as String,
      orderNumber: json['orderNumber'] as String,
      firm: json['firm'] as String,
      routeId: json['routeId'] as String,
      routeName: json['routeName'] as String? ?? 'General Route',
      shopId: json['shopId'] as String,
      shopName: json['shopName'] as String,
      shopAddress: json['shopAddress'] as String? ?? '',
      shopMobile: json['shopMobile'] as String? ?? '',
      salesmanName: json['salesmanName'] as String? ?? 'Akash',
      salesmanPhone: json['salesmanPhone'] as String? ?? '',
      orderDate: parsedOrderDate,
      items: (json['items'] as List<dynamic>? ?? [])
          .map((i) => OrderItem.fromJson(i as Map<String, dynamic>))
          .toList(),
      totalAmount: (json['totalAmount'] as num).toDouble(),
      totalQuantity: (json['totalQuantity'] as num).toInt(),
      status: json['status'] as String? ?? 'Booked',
      notes: json['notes'] as String?,
      noOrderReason: json['noOrderReason'] as String?,
      visitedOnLocation: json['visitedOnLocation'] as bool?,
      visitDistanceMeters: (json['visitDistanceMeters'] as num?)?.toDouble(),
      visitLatitude: (json['visitLatitude'] as num?)?.toDouble(),
      visitLongitude: (json['visitLongitude'] as num?)?.toDouble(),
      updatedAt: parsedUpdatedAt,
    );
  }
}

/// A child SKU attached to a [ParentChildComboRule] that automatically populates
/// when a matching parent product quantity is added to a sales bill or order.
class ParentChildComboChild {
  final String childProductId;
  final String? childVariantLabel;
  final String childProductName;
  final int childQty;
  final String childUnit; // 'PCS', 'PATTI' or 'CS'
  final bool isFree;

  const ParentChildComboChild({
    required this.childProductId,
    this.childVariantLabel,
    required this.childProductName,
    required this.childQty,
    this.childUnit = 'PCS',
    this.isFree = true,
  });

  String get childKey =>
      OrderItem.cartKeyFor(childProductId, childVariantLabel);

  ParentChildComboChild copyWith({
    String? childProductId,
    String? childVariantLabel,
    bool clearChildVariantLabel = false,
    String? childProductName,
    int? childQty,
    String? childUnit,
    bool? isFree,
  }) => ParentChildComboChild(
    childProductId: childProductId ?? this.childProductId,
    childVariantLabel: clearChildVariantLabel
        ? null
        : (childVariantLabel ?? this.childVariantLabel),
    childProductName: childProductName ?? this.childProductName,
    childQty: childQty ?? this.childQty,
    childUnit: childUnit ?? this.childUnit,
    isFree: isFree ?? this.isFree,
  );

  Map<String, dynamic> toJson() => {
    'childProductId': childProductId,
    if (childVariantLabel != null && childVariantLabel!.trim().isNotEmpty)
      'childVariantLabel': childVariantLabel!.trim(),
    'childProductName': childProductName,
    'childQty': childQty,
    'childUnit': childUnit,
    'isFree': isFree,
  };

  factory ParentChildComboChild.fromJson(Map<String, dynamic> json) =>
      ParentChildComboChild(
        childProductId: json['childProductId'] as String? ?? '',
        childVariantLabel: json['childVariantLabel'] as String?,
        childProductName: json['childProductName'] as String? ?? '',
        childQty: ((json['childQty'] as num?)?.toInt() ?? 1).clamp(1, 999999),
        childUnit: ParentChildComboRule.normalizeUnit(
          json['childUnit'] as String? ?? 'PCS',
        ),
        isFree: json['isFree'] as bool? ?? true,
      );
}

enum ComboQuantityScope {
  loose('Loose Patti / PCS only'),
  cases('Cases only'),
  both('Cases + loose units');

  const ComboQuantityScope(this.label);
  final String label;

  static ComboQuantityScope fromJson(Object? value) =>
      values.firstWhere((s) => s.name == value, orElse: () => both);
}

/// Parent -> Child combo product rule configured in Stock & Catalog.
class ParentChildComboRule {
  final String id;
  final String firm;
  final String parentProductId;
  final String? parentVariantLabel;
  final String parentProductName;
  final int triggerQty;
  final String triggerUnit; // 'PCS', 'PATTI' or 'CS'
  final ComboQuantityScope quantityScope;
  final bool enabled;
  final List<ParentChildComboChild> children;

  const ParentChildComboRule({
    required this.id,
    required this.firm,
    required this.parentProductId,
    this.parentVariantLabel,
    required this.parentProductName,
    this.triggerQty = 1,
    this.triggerUnit = 'CS',
    this.quantityScope = ComboQuantityScope.both,
    this.enabled = true,
    required this.children,
  });

  static String normalizeUnit(String raw) => switch (raw.toUpperCase()) {
    'CS' => 'CS',
    'PATTI' || 'PT' => 'PATTI',
    _ => 'PCS',
  };

  static int unitsFor(String unit, int unitsPerCase, int pcsPerPatti) =>
      switch (normalizeUnit(unit)) {
        'CS' => unitsPerCase > 0 ? unitsPerCase : 1,
        'PATTI' => pcsPerPatti > 0 ? pcsPerPatti : 1,
        _ => 1,
      };

  bool matchesParent({
    required String productId,
    String? variantLabel,
    String? ruleFirm,
  }) {
    if (!enabled) return false;
    if (ruleFirm != null &&
        ruleFirm.trim().toLowerCase() != firm.trim().toLowerCase()) {
      return false;
    }
    if (parentProductId.trim() != productId.trim()) return false;
    final pVar = (parentVariantLabel ?? '').trim().toLowerCase();
    if (pVar.isEmpty) return true;
    return pVar == (variantLabel ?? '').trim().toLowerCase();
  }

  /// Calculates total child units to add for [parentTotalUnits] paid units.
  List<
    ({
      ParentChildComboChild child,
      CatalogProduct? childProduct,
      ProductPackVariant? childVariant,
      int totalUnits,
      int cases,
      int units,
      int unitsPerCase,
    })
  >
  computeGrants({
    required int parentTotalUnits,
    required int parentUnitsPerCase,
    int? parentCases,
    int? parentLooseUnits,
    int parentPcsPerPatti = 0,
    required CatalogProduct? Function(String id) lookupProduct,
  }) {
    if (!enabled || parentTotalUnits <= 0 || triggerQty <= 0) {
      return const [];
    }
    final safeParentUpc = parentUnitsPerCase > 0 ? parentUnitsPerCase : 1;
    // Scoped rules require the entered split. Never infer loose units from a
    // total: a case and the same quantity entered loose are different offers.
    final eligibleUnits = switch (quantityScope) {
      ComboQuantityScope.loose => (parentLooseUnits ?? 0).clamp(0, parentTotalUnits),
      ComboQuantityScope.cases => ((parentCases ?? 0) * safeParentUpc).clamp(0, parentTotalUnits),
      ComboQuantityScope.both => parentTotalUnits,
    };
    final triggerInParentUnits = triggerQty *
        unitsFor(triggerUnit, safeParentUpc, parentPcsPerPatti);
    if (triggerInParentUnits <= 0) return const [];
    final multiplier = eligibleUnits ~/ triggerInParentUnits;
    if (multiplier <= 0) return const [];

    final out =
        <
          ({
            ParentChildComboChild child,
            CatalogProduct? childProduct,
            ProductPackVariant? childVariant,
            int totalUnits,
            int cases,
            int units,
            int unitsPerCase,
          })
        >[];
    for (final child in children) {
      if (child.childProductId.trim().isEmpty || child.childQty <= 0) {
        continue;
      }
      final prod = lookupProduct(child.childProductId);
      final variant = prod?.variantByLabel(child.childVariantLabel);
      final resolved = prod?.resolveVariant(variant);
      final rawUpc = resolved?.unitsPerCase ?? 24;
      final upc = rawUpc > 0 ? rawUpc : 1;
      final perTriggerChildUnits = child.childQty *
          unitsFor(child.childUnit, upc, resolved?.pcsPerPatti ?? 0);
      final total = multiplier * perTriggerChildUnits;
      if (total <= 0) continue;
      out.add((
        child: child,
        childProduct: prod,
        childVariant: variant,
        totalUnits: total,
        cases: upc > 1 ? total ~/ upc : 0,
        units: upc > 1 ? total % upc : total,
        unitsPerCase: upc,
      ));
    }
    return out;
  }

  ParentChildComboRule copyWith({
    String? id,
    String? firm,
    String? parentProductId,
    String? parentVariantLabel,
    bool clearParentVariantLabel = false,
    String? parentProductName,
    int? triggerQty,
    String? triggerUnit,
    ComboQuantityScope? quantityScope,
    bool? enabled,
    List<ParentChildComboChild>? children,
  }) => ParentChildComboRule(
    id: id ?? this.id,
    firm: firm ?? this.firm,
    parentProductId: parentProductId ?? this.parentProductId,
    parentVariantLabel: clearParentVariantLabel
        ? null
        : (parentVariantLabel ?? this.parentVariantLabel),
    parentProductName: parentProductName ?? this.parentProductName,
    triggerQty: triggerQty ?? this.triggerQty,
    triggerUnit: triggerUnit ?? this.triggerUnit,
    quantityScope: quantityScope ?? this.quantityScope,
    enabled: enabled ?? this.enabled,
    children: children ?? this.children,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'firm': firm,
    'parentProductId': parentProductId,
    if (parentVariantLabel != null && parentVariantLabel!.trim().isNotEmpty)
      'parentVariantLabel': parentVariantLabel!.trim(),
    'parentProductName': parentProductName,
    'triggerQty': triggerQty,
    'triggerUnit': triggerUnit,
    'quantityScope': quantityScope.name,
    'enabled': enabled,
    'children': children.map((c) => c.toJson()).toList(),
  };

  factory ParentChildComboRule.fromJson(
    Map<String, dynamic> json,
  ) => ParentChildComboRule(
    id: json['id'] as String? ?? '',
    firm: json['firm'] as String? ?? 'Purva Enterprises',
    parentProductId: json['parentProductId'] as String? ?? '',
    parentVariantLabel: json['parentVariantLabel'] as String?,
    parentProductName: json['parentProductName'] as String? ?? '',
    triggerQty: ((json['triggerQty'] as num?)?.toInt() ?? 1).clamp(1, 999999),
    triggerUnit: normalizeUnit(json['triggerUnit'] as String? ?? 'CS'),
    quantityScope: ComboQuantityScope.fromJson(json['quantityScope']),
    enabled: json['enabled'] as bool? ?? true,
    children: (json['children'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map(
          (c) => ParentChildComboChild.fromJson(Map<String, dynamic>.from(c)),
        )
        .where((c) => c.childProductId.trim().isNotEmpty)
        .toList(),
  );
}

/// Per-product/variant % scheme configured from "Design Scheme" under a company.
/// [applyOn] is `'PCS'` (applies to every unit, loose or case) or `'CV'` (applies
/// only to full cases / cartons; loose pieces do not get the scheme).
class ProductSchemeRule {
  final String id;
  final String firm;
  final String company;
  final String productId;
  final String? variantLabel;
  final String productName;
  final double percent;
  final String applyOn; // 'PCS' | 'CV'

  const ProductSchemeRule({
    required this.id,
    required this.firm,
    required this.company,
    required this.productId,
    this.variantLabel,
    required this.productName,
    required this.percent,
    this.applyOn = 'PCS',
  });

  static String normalizeApplyOn(String? raw) =>
      (raw ?? '').trim().toUpperCase() == 'CV' ? 'CV' : 'PCS';

  static String ruleKey(String firm, String productId, [String? variantLabel]) {
    final cleanVar = (variantLabel ?? '').trim().toLowerCase();
    return '${firm.trim().toLowerCase()}::${productId.trim().toLowerCase()}::$cleanVar';
  }

  String get normalizedApplyOn => normalizeApplyOn(applyOn);
  bool get isCaseOnly => normalizedApplyOn == 'CV';

  bool matchesProduct({
    required String targetFirm,
    required String targetProductId,
    String? targetVariantLabel,
  }) {
    if (firm.trim().toLowerCase() != targetFirm.trim().toLowerCase()) {
      return false;
    }
    if (productId.trim().toLowerCase() !=
        targetProductId.trim().toLowerCase()) {
      return false;
    }
    final ruleVar = (variantLabel ?? '').trim().toLowerCase();
    if (ruleVar.isEmpty) return true;
    return ruleVar == (targetVariantLabel ?? '').trim().toLowerCase();
  }

  /// Computes the effective percentage discount on the total line so that:
  /// - `'PCS'` rules apply [percent] uniformly across cases & loose pieces.
  /// - `'CV'` rules apply [percent] strictly on full cases ([cases] * [unitsPerCase]),
  ///   giving `0.0` for loose-piece-only lines and a proportional % on mixed lines.
  double effectivePercentFor({
    required int cases,
    required int units,
    required int unitsPerCase,
    bool previewWhenEmpty = false,
  }) {
    if (percent <= 0) return 0.0;
    if (!isCaseOnly) return percent;
    final safeCases = cases < 0 ? 0 : cases;
    final safeUnits = units < 0 ? 0 : units;
    if (safeCases == 0 && safeUnits == 0) {
      return previewWhenEmpty ? percent : 0.0;
    }
    if (safeCases <= 0) return 0.0;
    if (safeUnits <= 0) return percent;
    final safeUpc = unitsPerCase > 0 ? unitsPerCase : 1;
    final caseUnits = safeCases * safeUpc;
    final totalUnits = caseUnits + safeUnits;
    if (totalUnits <= 0) return 0.0;
    return double.parse(
      (percent * (caseUnits / totalUnits)).toStringAsFixed(2),
    );
  }

  ProductSchemeRule copyWith({
    String? id,
    String? firm,
    String? company,
    String? productId,
    String? variantLabel,
    bool clearVariantLabel = false,
    String? productName,
    double? percent,
    String? applyOn,
  }) => ProductSchemeRule(
    id: id ?? this.id,
    firm: firm ?? this.firm,
    company: company ?? this.company,
    productId: productId ?? this.productId,
    variantLabel: clearVariantLabel
        ? null
        : (variantLabel ?? this.variantLabel),
    productName: productName ?? this.productName,
    percent: percent ?? this.percent,
    applyOn: applyOn ?? this.applyOn,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'firm': firm,
    'company': company,
    'productId': productId,
    if (variantLabel != null && variantLabel!.trim().isNotEmpty)
      'variantLabel': variantLabel!.trim(),
    'productName': productName,
    'percent': percent,
    'applyOn': normalizedApplyOn,
  };

  factory ProductSchemeRule.fromJson(Map<String, dynamic> json) {
    final firm = json['firm'] as String? ?? 'Purva Enterprises';
    final productId = json['productId'] as String? ?? '';
    final variantLabel = json['variantLabel'] as String?;
    final rawId = (json['id'] as String? ?? '').trim();
    return ProductSchemeRule(
      id: rawId.isNotEmpty
          ? rawId
          : ProductSchemeRule.ruleKey(firm, productId, variantLabel),
      firm: firm,
      company: json['company'] as String? ?? '',
      productId: productId,
      variantLabel: variantLabel,
      productName: json['productName'] as String? ?? '',
      percent: ((json['percent'] as num?)?.toDouble() ?? 0.0)
          .clamp(0.0, 100.0)
          .toDouble(),
      applyOn: normalizeApplyOn(json['applyOn'] as String?),
    );
  }
}

/// A scheduled Force Sale promotion rule created from ERP (`Stock & Catalog >
/// Force Sale`). Within the inclusive calendar-day interval
/// `[startDate, endDate]`, matching products and their order-booking groups
/// float to the top of their company with a `NEW` badge across ERP and Order
/// Booking logins.
class ForceSaleRule {
  final String id;
  final String firm;
  final String company;
  final String productId;
  final String? variantLabel;
  final String productName;
  final DateTime startDate;
  final DateTime endDate;

  const ForceSaleRule({
    required this.id,
    required this.firm,
    required this.company,
    required this.productId,
    this.variantLabel,
    required this.productName,
    required this.startDate,
    required this.endDate,
  });

  static DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  static String ruleKey(String firm, String productId, [String? variantLabel]) {
    final cleanVar = (variantLabel ?? '').trim().toLowerCase();
    return '${firm.trim().toLowerCase()}::${productId.trim().toLowerCase()}::$cleanVar';
  }

  bool isActiveOn([DateTime? reference]) {
    final day = dateOnly(reference ?? DateTime.now());
    final start = dateOnly(startDate);
    final end = dateOnly(endDate);
    return !day.isBefore(start) && !day.isAfter(end);
  }

  bool isUpcomingOn([DateTime? reference]) {
    final day = dateOnly(reference ?? DateTime.now());
    return day.isBefore(dateOnly(startDate));
  }

  bool isExpiredOn([DateTime? reference]) {
    final day = dateOnly(reference ?? DateTime.now());
    return day.isAfter(dateOnly(endDate));
  }

  bool matchesProduct({
    required String targetFirm,
    required String targetProductId,
    String? targetVariantLabel,
  }) {
    if (firm.trim().toLowerCase() != targetFirm.trim().toLowerCase()) {
      return false;
    }
    if (productId.trim().toLowerCase() !=
        targetProductId.trim().toLowerCase()) {
      return false;
    }
    final ruleVar = (variantLabel ?? '').trim().toLowerCase();
    if (ruleVar.isEmpty) return true;
    return ruleVar == (targetVariantLabel ?? '').trim().toLowerCase();
  }

  ForceSaleRule copyWith({
    String? id,
    String? firm,
    String? company,
    String? productId,
    String? variantLabel,
    bool clearVariantLabel = false,
    String? productName,
    DateTime? startDate,
    DateTime? endDate,
  }) => ForceSaleRule(
    id: id ?? this.id,
    firm: firm ?? this.firm,
    company: company ?? this.company,
    productId: productId ?? this.productId,
    variantLabel: clearVariantLabel
        ? null
        : (variantLabel ?? this.variantLabel),
    productName: productName ?? this.productName,
    startDate: dateOnly(startDate ?? this.startDate),
    endDate: dateOnly(endDate ?? this.endDate),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'firm': firm,
    'company': company,
    'productId': productId,
    if (variantLabel != null && variantLabel!.trim().isNotEmpty)
      'variantLabel': variantLabel!.trim(),
    'productName': productName,
    'startDate': dateOnly(startDate).toIso8601String(),
    'endDate': dateOnly(endDate).toIso8601String(),
  };

  factory ForceSaleRule.fromJson(Map<String, dynamic> json) {
    final firm = json['firm'] as String? ?? 'Purva Enterprises';
    final productId = json['productId'] as String? ?? '';
    final variantLabel = json['variantLabel'] as String?;
    final rawId = (json['id'] as String? ?? '').trim();
    final now = DateTime.now();
    final parsedStart =
        DateTime.tryParse(json['startDate']?.toString() ?? '') ?? now;
    final parsedEnd =
        DateTime.tryParse(json['endDate']?.toString() ?? '') ?? parsedStart;
    final startDay = dateOnly(parsedStart);
    final rawEndDay = dateOnly(parsedEnd);
    final endDay = rawEndDay.isBefore(startDay) ? startDay : rawEndDay;
    return ForceSaleRule(
      id: rawId.isNotEmpty
          ? rawId
          : ForceSaleRule.ruleKey(firm, productId, variantLabel),
      firm: firm,
      company: json['company'] as String? ?? '',
      productId: productId,
      variantLabel: variantLabel,
      productName: json['productName'] as String? ?? '',
      startDate: startDay,
      endDate: endDay,
    );
  }
}
