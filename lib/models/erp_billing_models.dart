import 'dart:convert';
import 'billing_type.dart';
export 'billing_type.dart';
import '../services/order_catalog_service.dart';
import 'order_model.dart';

class FreeQuantityScheme {
  static final RegExp _offerPattern = RegExp(
    r'^\s*(?:buy\s*)?(\d+)\s*\+\s*(\d+)(?:\s*(?:pcs?|units?|cs|cases?|bottles?|jars?|patti|outers?))?(?:\s*free)?\s*$',
    caseSensitive: false,
  );

  static ({int buy, int free})? parse(String scheme) {
    final match = _offerPattern.firstMatch(scheme);
    if (match == null) return null;
    final buy = int.tryParse(match.group(1) ?? '');
    final free = int.tryParse(match.group(2) ?? '');
    if (buy == null || free == null || buy <= 0 || free <= 0) return null;
    return (buy: buy, free: free);
  }

  static int freeUnitsFor(String scheme, int purchasedUnits) {
    final offer = parse(scheme);
    if (offer == null || purchasedUnits <= 0) return 0;
    return (purchasedUnits ~/ offer.buy) * offer.free;
  }

  static bool isCrossProductScheme({
    required String paidProductId,
    String? paidVariantLabel,
    String? freeProductId,
    String? freeVariantLabel,
  }) {
    final fid = freeProductId?.trim() ?? '';
    if (fid.isEmpty) return false;
    if (fid != paidProductId) return true;
    final pVar = (paidVariantLabel ?? '').trim().toLowerCase();
    final fVar = (freeVariantLabel ?? '').trim().toLowerCase();
    return fVar.isNotEmpty && fVar != pVar;
  }

  static int maxPaidUnitsForStock(
    String scheme,
    double availableStock, {
    bool sameItemFree = true,
  }) {
    final maxStock = availableStock.floor();
    final offer = parse(scheme);
    if (maxStock <= 0) return 0;
    if (offer == null || !sameItemFree) return maxStock;

    var paidUnits = (maxStock * offer.buy / (offer.buy + offer.free)).floor();
    while (paidUnits > 0 &&
        paidUnits + freeUnitsFor(scheme, paidUnits) > availableStock) {
      paidUnits--;
    }
    while (paidUnits < maxStock &&
        paidUnits + 1 + freeUnitsFor(scheme, paidUnits + 1) <= availableStock) {
      paidUnits++;
    }
    return paidUnits;
  }

  static List<ErpBillLineItem> expandLineItem(
    ErpBillLineItem paidItem, {
    CatalogProduct? Function(String id)? productLookup,
  }) {
    if (paidItem.isSchemeFree) return [paidItem];
    final freeUnits = freeUnitsFor(paidItem.schemeOffer, paidItem.totalUnits);
    if (freeUnits <= 0) return [paidItem];

    final isCross = isCrossProductScheme(
      paidProductId: paidItem.productId,
      paidVariantLabel: paidItem.variantLabel,
      freeProductId: paidItem.freeProductId,
      freeVariantLabel: paidItem.freeVariantLabel,
    );
    if (!isCross) {
      final unitsPerCase = paidItem.safeUnitsPerCase;
      return [
        paidItem,
        paidItem.copyWith(
          cases: freeUnits ~/ unitsPerCase,
          units: freeUnits % unitsPerCase,
          rate: 0,
          discountPercent: 0,
          gstPercent: 0,
          isSchemeFree: true,
          clearFreeProduct: true,
        ),
      ];
    }

    final targetId = paidItem.freeProductId!.trim();
    final lookup = productLookup ?? OrderCatalogService.findProductById;
    final freeProd = lookup(targetId);
    if (freeProd != null) {
      final freeVar = freeProd.variantByLabel(paidItem.freeVariantLabel);
      final freeRes = freeProd.resolveVariant(freeVar);
      final upc = freeRes.unitsPerCase > 0 ? freeRes.unitsPerCase : 1;
      return [
        paidItem,
        ErpBillLineItem(
          productId: freeProd.id,
          productName: freeProd.name,
          variantLabel: freeVar?.label,
          company: freeProd.company,
          category: freeProd.category,
          subcategory: freeProd.subcategory,
          packing: freeRes.packing,
          unit: freeRes.defaultUnit,
          unitsPerCase: upc,
          cases: freeUnits ~/ upc,
          units: freeUnits % upc,
          mrp: freeRes.mrp,
          rate: 0,
          discountPercent: 0,
          gstPercent: 0,
          hsnCode: freeRes.hsnCode,
          schemeOffer:
              'FREE w/ ${paidItem.productName} (${paidItem.schemeOffer})',
          isSchemeFree: true,
        ),
      ];
    }

    return [
      paidItem,
      ErpBillLineItem(
        productId: targetId,
        productName: (paidItem.freeProductName ?? '').trim().isNotEmpty
            ? paidItem.freeProductName!.trim()
            : 'Free Scheme Item',
        variantLabel: paidItem.freeVariantLabel,
        company: paidItem.company,
        category: paidItem.category,
        subcategory: paidItem.subcategory,
        packing: paidItem.freeVariantLabel ?? 'Standard Pack',
        unit: paidItem.unit,
        unitsPerCase: 1,
        cases: 0,
        units: freeUnits,
        rate: 0,
        discountPercent: 0,
        gstPercent: 0,
        schemeOffer:
            'FREE w/ ${paidItem.productName} (${paidItem.schemeOffer})',
        isSchemeFree: true,
      ),
    ];
  }
}

/// Shared line-item model for both Purchase Bills and Sales (Tax) Bills.
class ErpBillLineItem {
  final String productId;
  final String productName;
  final String? variantLabel;
  final String company;
  final String category;
  final String subcategory;
  final String packing;
  final String unit;
  final int unitsPerCase;
  final int cases;
  final int units;
  final double mrp;
  final double rate;
  final double discountPercent;
  final double gstPercent;
  final String hsnCode;
  final String? batchId;
  final String? batchNo;
  final String schemeOffer;
  final String? freeProductId;
  final String? freeVariantLabel;
  final String? freeProductName;
  final bool isSchemeFree;

  /// Units actually taken out of inventory for this line when the bill was
  /// saved. Null on bills saved before this was tracked; in that case the
  /// full [totalUnits] is assumed to have been deducted.
  final int? deductedUnits;

  const ErpBillLineItem({
    required this.productId,
    required this.productName,
    this.variantLabel,
    this.company = '',
    this.category = '',
    this.subcategory = 'General',
    this.packing = '',
    this.unit = 'Pcs',
    this.unitsPerCase = 24,
    this.cases = 0,
    this.units = 0,
    this.mrp = 0.0,
    this.rate = 0.0,
    this.discountPercent = 0.0,
    this.gstPercent = 0.0,
    this.hsnCode = '',
    this.batchId,
    this.batchNo,
    this.schemeOffer = '',
    this.freeProductId,
    this.freeVariantLabel,
    this.freeProductName,
    this.isSchemeFree = false,
    this.deductedUnits,
  });

  String get itemKey => OrderItem.cartKeyFor(productId, variantLabel, batchNo);

  String get displayName => tallyBillDisplayName;

  String get displayNameWithBatch => tallyBillDisplayNameWithBatch;

  /// Canonical Tally stock item description matching Purva / Manas official
  /// Tally Stock Summary & Paper Invoice format (e.g. `FAIR AND HANDSOME 8GM Rs.10 CL432`).
  String get tallyBillDisplayName => formatTallyStockItemName(
    productId: productId,
    productName: productName,
    variantLabel: variantLabel,
    packing: packing,
    mrp: mrp,
    unitsPerCase: unitsPerCase,
  );

  String get tallyBillDisplayNameWithBatch => isSchemeFree
      ? '$tallyBillDisplayName (FREE)'
      : (batchNo != null &&
            batchNo!.trim().isNotEmpty &&
            batchNo!.trim().toUpperCase() != 'FREE')
      ? '$tallyBillDisplayName [Batch: ${batchNo!.trim()}]'
      : (batchNo != null && batchNo!.trim().toUpperCase() == 'FREE'
            ? '$tallyBillDisplayName (FREE)'
            : tallyBillDisplayName);

  static String formatTallyStockItemName({
    required String productId,
    required String productName,
    String? variantLabel,
    String packing = '',
    double mrp = 0.0,
    int unitsPerCase = 0,
  }) => OrderCatalogService.formatLineItemName(
    productId: productId,
    productName: productName,
    variantLabel: variantLabel,
    packing: packing,
    mrp: mrp,
    unitsPerCase: unitsPerCase,
  );

  int get safeUnitsPerCase => unitsPerCase > 0 ? unitsPerCase : 1;

  int get totalUnits => (cases * safeUnitsPerCase) + units;

  /// Units to put back into inventory when this line is cancelled or removed:
  /// exactly what was taken out, never more.
  int get restoreUnits {
    final recorded = deductedUnits;
    if (recorded == null) return totalUnits;
    return recorded < 0 ? 0 : recorded;
  }

  double get grossAmount => totalUnits * rate;

  double get discountAmount =>
      grossAmount * (discountPercent.clamp(0.0, 100.0) / 100.0);

  double get taxableAmount => grossAmount - discountAmount;

  double get gstAmount => taxableAmount * (gstPercent.clamp(0.0, 40.0) / 100.0);

  double get cgstAmount => gstAmount / 2.0;

  double get sgstAmount => gstAmount / 2.0;

  double get lineTotal => taxableAmount + gstAmount;

  ErpBillLineItem copyWith({
    String? productId,
    String? productName,
    String? variantLabel,
    String? company,
    String? category,
    String? subcategory,
    String? packing,
    String? unit,
    int? unitsPerCase,
    int? cases,
    int? units,
    double? mrp,
    double? rate,
    double? discountPercent,
    double? gstPercent,
    String? hsnCode,
    String? batchId,
    String? batchNo,
    String? schemeOffer,
    String? freeProductId,
    String? freeVariantLabel,
    String? freeProductName,
    bool clearFreeProduct = false,
    bool? isSchemeFree,
    int? deductedUnits,
  }) => ErpBillLineItem(
    productId: productId ?? this.productId,
    productName: productName ?? this.productName,
    variantLabel: variantLabel ?? this.variantLabel,
    company: company ?? this.company,
    category: category ?? this.category,
    subcategory: subcategory ?? this.subcategory,
    packing: packing ?? this.packing,
    unit: unit ?? this.unit,
    unitsPerCase: unitsPerCase ?? this.unitsPerCase,
    cases: cases ?? this.cases,
    units: units ?? this.units,
    mrp: mrp ?? this.mrp,
    rate: rate ?? this.rate,
    discountPercent: discountPercent ?? this.discountPercent,
    gstPercent: gstPercent ?? this.gstPercent,
    hsnCode: hsnCode ?? this.hsnCode,
    batchId: batchId ?? this.batchId,
    batchNo: batchNo ?? this.batchNo,
    schemeOffer: schemeOffer ?? this.schemeOffer,
    freeProductId: clearFreeProduct
        ? null
        : (freeProductId ?? this.freeProductId),
    freeVariantLabel: clearFreeProduct
        ? null
        : (freeVariantLabel ?? this.freeVariantLabel),
    freeProductName: clearFreeProduct
        ? null
        : (freeProductName ?? this.freeProductName),
    isSchemeFree: isSchemeFree ?? this.isSchemeFree,
    deductedUnits: deductedUnits ?? this.deductedUnits,
  );

  Map<String, dynamic> toJson() => {
    'productId': productId,
    'productName': productName,
    if (variantLabel != null && variantLabel!.isNotEmpty)
      'variantLabel': variantLabel,
    'company': company,
    'category': category,
    'subcategory': subcategory,
    'packing': packing,
    'unit': unit,
    'unitsPerCase': unitsPerCase,
    'cases': cases,
    'units': units,
    'mrp': mrp,
    'rate': rate,
    'discountPercent': discountPercent,
    'gstPercent': gstPercent,
    if (hsnCode.isNotEmpty) 'hsnCode': hsnCode,
    if (batchId != null && batchId!.isNotEmpty) 'batchId': batchId,
    if (batchNo != null && batchNo!.isNotEmpty) 'batchNo': batchNo,
    if (schemeOffer.isNotEmpty) 'schemeOffer': schemeOffer,
    if (freeProductId != null && freeProductId!.isNotEmpty)
      'freeProductId': freeProductId,
    if (freeVariantLabel != null && freeVariantLabel!.isNotEmpty)
      'freeVariantLabel': freeVariantLabel,
    if (freeProductName != null && freeProductName!.isNotEmpty)
      'freeProductName': freeProductName,
    if (isSchemeFree) 'isSchemeFree': true,
    if (deductedUnits != null) 'deductedUnits': deductedUnits,
  };

  factory ErpBillLineItem.fromJson(Map<String, dynamic> json) =>
      ErpBillLineItem(
        productId: json['productId'] as String? ?? '',
        productName: json['productName'] as String? ?? '',
        variantLabel: json['variantLabel'] as String?,
        company: json['company'] as String? ?? '',
        category: json['category'] as String? ?? '',
        subcategory: json['subcategory'] as String? ?? 'General',
        packing: json['packing'] as String? ?? '',
        unit: json['unit'] as String? ?? 'Pcs',
        unitsPerCase: (json['unitsPerCase'] as num?)?.toInt() ?? 24,
        cases: (json['cases'] as num?)?.toInt() ?? 0,
        units: (json['units'] as num?)?.toInt() ?? 0,
        mrp: (json['mrp'] as num?)?.toDouble() ?? 0.0,
        rate: (json['rate'] as num?)?.toDouble() ?? 0.0,
        discountPercent: (json['discountPercent'] as num?)?.toDouble() ?? 0.0,
        gstPercent: (json['gstPercent'] as num?)?.toDouble() ?? 0.0,
        hsnCode: json['hsnCode'] as String? ?? '',
        batchId: json['batchId'] as String?,
        batchNo: json['batchNo'] as String?,
        schemeOffer: json['schemeOffer'] as String? ?? '',
        freeProductId: json['freeProductId'] as String?,
        freeVariantLabel: json['freeVariantLabel'] as String?,
        freeProductName: json['freeProductName'] as String?,
        isSchemeFree: json['isSchemeFree'] as bool? ?? false,
        deductedUnits: (json['deductedUnits'] as num?)?.toInt(),
      );

  OrderItem toOrderItem() => OrderItem(
    productId: productId,
    productName: displayName,
    company: company,
    category: category,
    subcategory: subcategory,
    packing: packing.isNotEmpty ? packing : (variantLabel ?? unit),
    rate: rate,
    quantity: totalUnits,
    unit: unit,
    cases: cases,
    units: units,
    unitsPerCase: safeUnitsPerCase,
    variantLabel: variantLabel,
  );
}

/// Purchase Invoice uploaded/entered by Office Staff to add stock into inventory.
class PurchaseBillModel {
  final String id;
  final String billNumber;
  final String firm; // 'Purva Enterprises' or 'Manas Sales'
  final String supplierName;
  final String supplierGst;
  final String supplierPhone;
  final DateTime purchaseDate;
  final List<ErpBillLineItem> items;
  final double subtotal;
  final double totalGst;
  final double roundOff;
  final double additionalDiscount;
  final double grandTotal;
  final String? notes;
  final List<String> priceWarnings;
  final String createdBy;
  final bool stockPosted;
  final DateTime createdAt;

  PurchaseBillModel({
    required this.id,
    required this.billNumber,
    required this.firm,
    required this.supplierName,
    this.supplierGst = '',
    this.supplierPhone = '',
    required this.purchaseDate,
    required this.items,
    required this.subtotal,
    required this.totalGst,
    this.roundOff = 0.0,
    this.additionalDiscount = 0.0,
    required this.grandTotal,
    this.notes,
    this.priceWarnings = const [],
    this.createdBy = 'Office Staff',
    this.stockPosted = true,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  int get totalUnits => items.fold(0, (s, i) => s + i.totalUnits);
  int get totalCases => items.fold(0, (s, i) => s + i.cases);
  int get totalLooseUnits => items.fold(0, (s, i) => s + i.units);

  PurchaseBillModel copyWith({
    String? id,
    String? billNumber,
    String? firm,
    String? supplierName,
    String? supplierGst,
    String? supplierPhone,
    DateTime? purchaseDate,
    List<ErpBillLineItem>? items,
    double? subtotal,
    double? totalGst,
    double? roundOff,
    double? additionalDiscount,
    double? grandTotal,
    String? notes,
    List<String>? priceWarnings,
    String? createdBy,
    bool? stockPosted,
    DateTime? createdAt,
  }) => PurchaseBillModel(
    id: id ?? this.id,
    billNumber: billNumber ?? this.billNumber,
    firm: firm ?? this.firm,
    supplierName: supplierName ?? this.supplierName,
    supplierGst: supplierGst ?? this.supplierGst,
    supplierPhone: supplierPhone ?? this.supplierPhone,
    purchaseDate: purchaseDate ?? this.purchaseDate,
    items: items ?? this.items,
    subtotal: subtotal ?? this.subtotal,
    totalGst: totalGst ?? this.totalGst,
    roundOff: roundOff ?? this.roundOff,
    additionalDiscount: additionalDiscount ?? this.additionalDiscount,
    grandTotal: grandTotal ?? this.grandTotal,
    notes: notes ?? this.notes,
    priceWarnings: priceWarnings ?? this.priceWarnings,
    createdBy: createdBy ?? this.createdBy,
    stockPosted: stockPosted ?? this.stockPosted,
    createdAt: createdAt ?? this.createdAt,
  );

  bool get isWithGst => totalGst > 0.005 || supplierGst.trim().isNotEmpty;
  String get taxTypeLabel => isWithGst ? 'With GST' : 'Without GST';

  Map<String, dynamic> toJson() => {
    'id': id,
    'billNumber': billNumber,
    'firm': firm,
    'supplierName': supplierName,
    'supplierGst': supplierGst,
    'supplierPhone': supplierPhone,
    'purchaseDate': purchaseDate.toIso8601String(),
    'items': items.map((e) => e.toJson()).toList(),
    'subtotal': subtotal,
    'totalGst': totalGst,
    'roundOff': roundOff,
    'additionalDiscount': additionalDiscount,
    'grandTotal': grandTotal,
    'notes': notes,
    'priceWarnings': priceWarnings,
    'createdBy': createdBy,
    'stockPosted': stockPosted,
    'createdAt': createdAt.toIso8601String(),
  };

  factory PurchaseBillModel.fromJson(
    Map<String, dynamic> json,
  ) => PurchaseBillModel(
    id: json['id'] as String,
    billNumber: json['billNumber'] as String? ?? '',
    firm: json['firm'] as String? ?? 'Purva Enterprises',
    supplierName: json['supplierName'] as String? ?? '',
    supplierGst: json['supplierGst'] as String? ?? '',
    supplierPhone: json['supplierPhone'] as String? ?? '',
    purchaseDate:
        DateTime.tryParse(json['purchaseDate'] as String? ?? '') ??
        DateTime.now(),
    items: (json['items'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((e) => ErpBillLineItem.fromJson(Map<String, dynamic>.from(e)))
        .toList(),
    subtotal: (json['subtotal'] as num?)?.toDouble() ?? 0.0,
    totalGst: (json['totalGst'] as num?)?.toDouble() ?? 0.0,
    roundOff: (json['roundOff'] as num?)?.toDouble() ?? 0.0,
    additionalDiscount: (json['additionalDiscount'] as num?)?.toDouble() ?? 0.0,
    grandTotal: (json['grandTotal'] as num?)?.toDouble() ?? 0.0,
    notes: json['notes'] as String?,
    priceWarnings: (json['priceWarnings'] as List<dynamic>? ?? const [])
        .whereType<String>()
        .toList(),
    createdBy: json['createdBy'] as String? ?? 'Office Staff',
    stockPosted: json['stockPosted'] as bool? ?? true,
    createdAt:
        DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
  );

  Map<String, dynamic> toSupabaseRow() => {
    'id': 'pbill_$id',
    'name': supplierName,
    'role': 'purchase_bill',
    'phone': billNumber,
    'password': jsonEncode(toJson()),
    'isActive': true,
    'createdAt': purchaseDate.toIso8601String(),
  };
}

/// GST Sales Bill created directly or by converting a field Sales Order.
class SalesBillModel {
  final BillingType billingType;
  final String buyerGstin;
  final String id;
  final String billNumber;
  final String firm;
  final String? orderId;
  final String? orderNumber;
  final String routeId;
  final String routeName;
  final String shopId;
  final String shopName;
  final String shopMobile;
  final String shopAddress;
  final String salesmanName;
  final String salesmanPhone;
  final DateTime billDate;
  final List<ErpBillLineItem> items;
  final List<ErpBillLineItem> cancelledItems;
  final double subtotal;
  final double totalGst;
  final double roundOff;
  final double grandTotal;
  final String pendingBillId;
  final String status; // 'Billed', 'Cancelled'
  final String? notes;
  final String createdBy;
  final DateTime createdAt;

  SalesBillModel({
    this.billingType = BillingType.withGst,
    this.buyerGstin = '',
    required this.id,
    required this.billNumber,
    required this.firm,
    this.orderId,
    this.orderNumber,
    required this.routeId,
    required this.routeName,
    required this.shopId,
    required this.shopName,
    this.shopMobile = '',
    this.shopAddress = '',
    this.salesmanName = 'Office Staff',
    this.salesmanPhone = '',
    required this.billDate,
    required this.items,
    this.cancelledItems = const [],
    required this.subtotal,
    required this.totalGst,
    this.roundOff = 0.0,
    required this.grandTotal,
    required this.pendingBillId,
    this.status = 'Billed',
    this.notes,
    this.createdBy = 'Office Staff',
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  int get totalUnits => items.fold(0, (s, i) => s + i.totalUnits);
  int get totalCases => items.fold(0, (s, i) => s + i.cases);
  int get totalLooseUnits => items.fold(0, (s, i) => s + i.units);

  static final RegExp _serialTokenRe = RegExp(r'\d+|\D+');

  /// Compares two voucher/bill numbers descending using numeric chunks so
  /// serial sequences like M262707759..M262707753 or PE-2612-10..PE-2612-1
  /// stay in true numeric order instead of raw timestamp or lexical order.
  static int compareVoucherNumberDesc(String aNo, String bNo) {
    final aTokens = _serialTokenRe
        .allMatches(aNo.trim())
        .map((m) => m.group(0)!)
        .toList();
    final bTokens = _serialTokenRe
        .allMatches(bNo.trim())
        .map((m) => m.group(0)!)
        .toList();
    final minLen = aTokens.length < bTokens.length
        ? aTokens.length
        : bTokens.length;
    for (int i = 0; i < minLen; i++) {
      final aTok = aTokens[i];
      final bTok = bTokens[i];
      final aNum = BigInt.tryParse(aTok);
      final bNum = BigInt.tryParse(bTok);
      if (aNum != null && bNum != null) {
        final cmp = bNum.compareTo(aNum);
        if (cmp != 0) return cmp;
        continue;
      }
      final strCmp = bTok.toLowerCase().compareTo(aTok.toLowerCase());
      if (strCmp != 0) return strCmp;
    }
    return bTokens.length.compareTo(aTokens.length);
  }

  /// Sorts sales bills newest calendar day first, then descending by bill
  /// serial number within the same day (ignoring intraday time jitter).
  static int compareBySerialDesc(SalesBillModel a, SalesBillModel b) {
    final aDay = DateTime(a.billDate.year, a.billDate.month, a.billDate.day);
    final bDay = DateTime(b.billDate.year, b.billDate.month, b.billDate.day);
    final dayCmp = bDay.compareTo(aDay);
    if (dayCmp != 0) return dayCmp;

    final serialCmp = compareVoucherNumberDesc(a.billNumber, b.billNumber);
    if (serialCmp != 0) return serialCmp;

    final createdCmp = b.createdAt.compareTo(a.createdAt);
    if (createdCmp != 0) return createdCmp;
    return b.billDate.compareTo(a.billDate);
  }

  SalesBillModel copyWith({
    BillingType? billingType,
    String? buyerGstin,
    String? id,
    String? billNumber,
    String? firm,
    String? orderId,
    String? orderNumber,
    String? routeId,
    String? routeName,
    String? shopId,
    String? shopName,
    String? shopMobile,
    String? shopAddress,
    String? salesmanName,
    String? salesmanPhone,
    DateTime? billDate,
    List<ErpBillLineItem>? items,
    List<ErpBillLineItem>? cancelledItems,
    double? subtotal,
    double? totalGst,
    double? roundOff,
    double? grandTotal,
    String? pendingBillId,
    String? status,
    String? notes,
    String? createdBy,
    DateTime? createdAt,
  }) => SalesBillModel(
    billingType: billingType ?? this.billingType,
    buyerGstin: buyerGstin ?? this.buyerGstin,
    id: id ?? this.id,
    billNumber: billNumber ?? this.billNumber,
    firm: firm ?? this.firm,
    orderId: orderId ?? this.orderId,
    orderNumber: orderNumber ?? this.orderNumber,
    routeId: routeId ?? this.routeId,
    routeName: routeName ?? this.routeName,
    shopId: shopId ?? this.shopId,
    shopName: shopName ?? this.shopName,
    shopMobile: shopMobile ?? this.shopMobile,
    shopAddress: shopAddress ?? this.shopAddress,
    salesmanName: salesmanName ?? this.salesmanName,
    salesmanPhone: salesmanPhone ?? this.salesmanPhone,
    billDate: billDate ?? this.billDate,
    items: items ?? this.items,
    cancelledItems: cancelledItems ?? this.cancelledItems,
    subtotal: subtotal ?? this.subtotal,
    totalGst: totalGst ?? this.totalGst,
    roundOff: roundOff ?? this.roundOff,
    grandTotal: grandTotal ?? this.grandTotal,
    pendingBillId: pendingBillId ?? this.pendingBillId,
    status: status ?? this.status,
    notes: notes ?? this.notes,
    createdBy: createdBy ?? this.createdBy,
    createdAt: createdAt ?? this.createdAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'billNumber': billNumber,
    'firm': firm,
    if (orderId != null) 'orderId': orderId,
    if (orderNumber != null) 'orderNumber': orderNumber,
    'routeId': routeId,
    'routeName': routeName,
    'shopId': shopId,
    'shopName': shopName,
    'billingType': billingType.name,
    'buyerGstin': buyerGstin,
    'shopMobile': shopMobile,
    'shopAddress': shopAddress,
    'salesmanName': salesmanName,
    'salesmanPhone': salesmanPhone,
    'billDate': billDate.toIso8601String(),
    'items': items.map((e) => e.toJson()).toList(),
    if (cancelledItems.isNotEmpty)
      'cancelledItems': cancelledItems.map((e) => e.toJson()).toList(),
    'subtotal': subtotal,
    'totalGst': totalGst,
    'roundOff': roundOff,
    'grandTotal': grandTotal,
    'pendingBillId': pendingBillId,
    'status': status,
    'notes': notes,
    'createdBy': createdBy,
    'createdAt': createdAt.toIso8601String(),
  };

  factory SalesBillModel.fromJson(Map<String, dynamic> json) => SalesBillModel(
    billingType: BillingType.fromJson(json['billingType']),
    buyerGstin: json['buyerGstin'] as String? ?? '',
    id: json['id'] as String,
    billNumber: json['billNumber'] as String? ?? '',
    firm: json['firm'] as String? ?? 'Purva Enterprises',
    orderId: json['orderId'] as String?,
    orderNumber: json['orderNumber'] as String?,
    routeId: json['routeId'] as String? ?? '',
    routeName: json['routeName'] as String? ?? '',
    shopId: json['shopId'] as String? ?? '',
    shopName: json['shopName'] as String? ?? '',
    shopMobile: json['shopMobile'] as String? ?? '',
    shopAddress: json['shopAddress'] as String? ?? '',
    salesmanName: json['salesmanName'] as String? ?? 'Office Staff',
    salesmanPhone: json['salesmanPhone'] as String? ?? '',
    billDate:
        DateTime.tryParse(json['billDate'] as String? ?? '') ?? DateTime.now(),
    cancelledItems: (json['cancelledItems'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => ErpBillLineItem.fromJson(Map<String, dynamic>.from(e)))
        .toList(),
    items: (json['items'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((e) => ErpBillLineItem.fromJson(Map<String, dynamic>.from(e)))
        .toList(),
    subtotal: (json['subtotal'] as num?)?.toDouble() ?? 0.0,
    totalGst: (json['totalGst'] as num?)?.toDouble() ?? 0.0,
    roundOff: (json['roundOff'] as num?)?.toDouble() ?? 0.0,
    grandTotal: (json['grandTotal'] as num?)?.toDouble() ?? 0.0,
    pendingBillId: json['pendingBillId'] as String? ?? '',
    status: json['status'] as String? ?? 'Billed',
    notes: json['notes'] as String?,
    createdBy: json['createdBy'] as String? ?? 'Office Staff',
    createdAt:
        DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
  );

  Map<String, dynamic> toSupabaseRow() => {
    'id': 'sbill_$id',
    'name': shopName,
    'role': 'sales_bill',
    'phone': billNumber,
    'password': jsonEncode(toJson()),
    'isActive': true,
    'createdAt': billDate.toIso8601String(),
  };
}

/// One item-level cancellation or quantity reduction reported by a Driver
/// at the outlet during delivery, awaiting night-time warehouse verification.
class DeliveryIssueItemChange {
  final int lineIndex;
  final String productId;
  final String productName;
  final String? variantLabel;
  final String company;
  final String packing;
  final String unit;
  final int unitsPerCase;
  final double rate;
  final double discountPercent;
  final double gstPercent;
  final bool isSchemeFree;
  final int originalCases;
  final int originalUnits;
  final int originalTotalUnits;
  final int revisedCases;
  final int revisedUnits;
  final int revisedTotalUnits;
  final double originalLineTotal;
  final double revisedLineTotal;

  const DeliveryIssueItemChange({
    required this.lineIndex,
    required this.productId,
    required this.productName,
    this.variantLabel,
    this.company = '',
    this.packing = '',
    this.unit = 'Pcs',
    this.unitsPerCase = 1,
    this.rate = 0.0,
    this.discountPercent = 0.0,
    this.gstPercent = 0.0,
    this.isSchemeFree = false,
    required this.originalCases,
    required this.originalUnits,
    required this.originalTotalUnits,
    required this.revisedCases,
    required this.revisedUnits,
    required this.revisedTotalUnits,
    required this.originalLineTotal,
    required this.revisedLineTotal,
  });

  int get returnedUnits =>
      (originalTotalUnits - revisedTotalUnits).clamp(0, originalTotalUnits);

  bool get isCancelled => revisedTotalUnits <= 0 && originalTotalUnits > 0;

  bool get hasChange => revisedTotalUnits != originalTotalUnits;

  double get returnedLineTotal => (originalLineTotal - revisedLineTotal) > 0
      ? (originalLineTotal - revisedLineTotal)
      : 0.0;

  int get returnedCases => unitsPerCase > 0 ? returnedUnits ~/ unitsPerCase : 0;

  int get returnedLooseUnits =>
      unitsPerCase > 0 ? returnedUnits % unitsPerCase : returnedUnits;

  Map<String, dynamic> toJson() => {
    'lineIndex': lineIndex,
    'productId': productId,
    'productName': productName,
    if (variantLabel != null && variantLabel!.isNotEmpty)
      'variantLabel': variantLabel,
    if (company.isNotEmpty) 'company': company,
    if (packing.isNotEmpty) 'packing': packing,
    'unit': unit,
    'unitsPerCase': unitsPerCase,
    'rate': rate,
    'discountPercent': discountPercent,
    'gstPercent': gstPercent,
    if (isSchemeFree) 'isSchemeFree': true,
    'originalCases': originalCases,
    'originalUnits': originalUnits,
    'originalTotalUnits': originalTotalUnits,
    'revisedCases': revisedCases,
    'revisedUnits': revisedUnits,
    'revisedTotalUnits': revisedTotalUnits,
    'originalLineTotal': originalLineTotal,
    'revisedLineTotal': revisedLineTotal,
  };

  factory DeliveryIssueItemChange.fromJson(Map<String, dynamic> json) =>
      DeliveryIssueItemChange(
        lineIndex: (json['lineIndex'] as num?)?.toInt() ?? 0,
        productId: json['productId'] as String? ?? '',
        productName: json['productName'] as String? ?? '',
        variantLabel: json['variantLabel'] as String?,
        company: json['company'] as String? ?? '',
        packing: json['packing'] as String? ?? '',
        unit: json['unit'] as String? ?? 'Pcs',
        unitsPerCase: (json['unitsPerCase'] as num?)?.toInt() ?? 1,
        rate: (json['rate'] as num?)?.toDouble() ?? 0.0,
        discountPercent: (json['discountPercent'] as num?)?.toDouble() ?? 0.0,
        gstPercent: (json['gstPercent'] as num?)?.toDouble() ?? 0.0,
        isSchemeFree: json['isSchemeFree'] as bool? ?? false,
        originalCases: (json['originalCases'] as num?)?.toInt() ?? 0,
        originalUnits: (json['originalUnits'] as num?)?.toInt() ?? 0,
        originalTotalUnits: (json['originalTotalUnits'] as num?)?.toInt() ?? 0,
        revisedCases: (json['revisedCases'] as num?)?.toInt() ?? 0,
        revisedUnits: (json['revisedUnits'] as num?)?.toInt() ?? 0,
        revisedTotalUnits: (json['revisedTotalUnits'] as num?)?.toInt() ?? 0,
        originalLineTotal:
            (json['originalLineTotal'] as num?)?.toDouble() ?? 0.0,
        revisedLineTotal: (json['revisedLineTotal'] as num?)?.toDouble() ?? 0.0,
      );
}

/// Delivery return / quantity-change issue reported by Driver at an outlet,
/// displayed in ERP -> Delivery Process -> Issues for night verification.
class DeliveryIssueModel {
  final String status; // 'pending', 'approved', 'rejected'
  final String reportedById;
  final String reportedBy;
  final DateTime reportedAt;
  final String vehicleNo;
  final String? driverNote;
  final double originalSubtotal;
  final double originalTotalGst;
  final double originalGrandTotal;
  final double revisedSubtotal;
  final double revisedTotalGst;
  final double revisedRoundOff;
  final double revisedGrandTotal;
  final List<DeliveryIssueItemChange> items;
  final String? approvedBy;
  final DateTime? approvedAt;
  final String? resolutionNote;

  const DeliveryIssueModel({
    this.status = 'pending',
    required this.reportedById,
    required this.reportedBy,
    required this.reportedAt,
    this.vehicleNo = '',
    this.driverNote,
    required this.originalSubtotal,
    required this.originalTotalGst,
    required this.originalGrandTotal,
    required this.revisedSubtotal,
    required this.revisedTotalGst,
    this.revisedRoundOff = 0.0,
    required this.revisedGrandTotal,
    required this.items,
    this.approvedBy,
    this.approvedAt,
    this.resolutionNote,
  });

  bool get isPending => status == 'pending';
  bool get isApproved => status == 'approved';
  bool get isRejected => status == 'rejected';

  List<DeliveryIssueItemChange> get changedItems =>
      items.where((i) => i.hasChange).toList();

  bool get hasAnyChange => items.any((i) => i.hasChange);

  int get cancelledItemsCount => items.where((i) => i.isCancelled).length;

  int get qtyReducedItemsCount =>
      items.where((i) => i.hasChange && !i.isCancelled).length;

  int get totalReturnedUnits =>
      items.fold<int>(0, (s, i) => s + i.returnedUnits);

  double get returnTotal => (originalGrandTotal - revisedGrandTotal) > 0
      ? (originalGrandTotal - revisedGrandTotal)
      : 0.0;

  bool get isFullCancellation => items.every((i) => i.revisedTotalUnits <= 0);

  DeliveryIssueModel copyWith({
    String? status,
    String? reportedById,
    String? reportedBy,
    DateTime? reportedAt,
    String? vehicleNo,
    String? driverNote,
    double? originalSubtotal,
    double? originalTotalGst,
    double? originalGrandTotal,
    double? revisedSubtotal,
    double? revisedTotalGst,
    double? revisedRoundOff,
    double? revisedGrandTotal,
    List<DeliveryIssueItemChange>? items,
    String? approvedBy,
    DateTime? approvedAt,
    String? resolutionNote,
  }) => DeliveryIssueModel(
    status: status ?? this.status,
    reportedById: reportedById ?? this.reportedById,
    reportedBy: reportedBy ?? this.reportedBy,
    reportedAt: reportedAt ?? this.reportedAt,
    vehicleNo: vehicleNo ?? this.vehicleNo,
    driverNote: driverNote ?? this.driverNote,
    originalSubtotal: originalSubtotal ?? this.originalSubtotal,
    originalTotalGst: originalTotalGst ?? this.originalTotalGst,
    originalGrandTotal: originalGrandTotal ?? this.originalGrandTotal,
    revisedSubtotal: revisedSubtotal ?? this.revisedSubtotal,
    revisedTotalGst: revisedTotalGst ?? this.revisedTotalGst,
    revisedRoundOff: revisedRoundOff ?? this.revisedRoundOff,
    revisedGrandTotal: revisedGrandTotal ?? this.revisedGrandTotal,
    items: items ?? this.items,
    approvedBy: approvedBy ?? this.approvedBy,
    approvedAt: approvedAt ?? this.approvedAt,
    resolutionNote: resolutionNote ?? this.resolutionNote,
  );

  Map<String, dynamic> toJson() => {
    'status': status,
    'reportedById': reportedById,
    'reportedBy': reportedBy,
    'reportedAt': reportedAt.toIso8601String(),
    if (vehicleNo.isNotEmpty) 'vehicleNo': vehicleNo,
    if (driverNote != null && driverNote!.isNotEmpty) 'driverNote': driverNote,
    'originalSubtotal': originalSubtotal,
    'originalTotalGst': originalTotalGst,
    'originalGrandTotal': originalGrandTotal,
    'revisedSubtotal': revisedSubtotal,
    'revisedTotalGst': revisedTotalGst,
    'revisedRoundOff': revisedRoundOff,
    'revisedGrandTotal': revisedGrandTotal,
    'items': items.map((i) => i.toJson()).toList(),
    if (approvedBy != null && approvedBy!.isNotEmpty) 'approvedBy': approvedBy,
    if (approvedAt != null) 'approvedAt': approvedAt!.toIso8601String(),
    if (resolutionNote != null && resolutionNote!.isNotEmpty)
      'resolutionNote': resolutionNote,
  };

  factory DeliveryIssueModel.fromJson(
    Map<String, dynamic> json,
  ) => DeliveryIssueModel(
    status: json['status'] as String? ?? 'pending',
    reportedById: json['reportedById'] as String? ?? '',
    reportedBy: json['reportedBy'] as String? ?? '',
    reportedAt:
        DateTime.tryParse(json['reportedAt'] as String? ?? '') ??
        DateTime.now(),
    vehicleNo: json['vehicleNo'] as String? ?? '',
    driverNote: json['driverNote'] as String?,
    originalSubtotal: (json['originalSubtotal'] as num?)?.toDouble() ?? 0.0,
    originalTotalGst: (json['originalTotalGst'] as num?)?.toDouble() ?? 0.0,
    originalGrandTotal: (json['originalGrandTotal'] as num?)?.toDouble() ?? 0.0,
    revisedSubtotal: (json['revisedSubtotal'] as num?)?.toDouble() ?? 0.0,
    revisedTotalGst: (json['revisedTotalGst'] as num?)?.toDouble() ?? 0.0,
    revisedRoundOff: (json['revisedRoundOff'] as num?)?.toDouble() ?? 0.0,
    revisedGrandTotal: (json['revisedGrandTotal'] as num?)?.toDouble() ?? 0.0,
    items: (json['items'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map(
          (e) => DeliveryIssueItemChange.fromJson(Map<String, dynamic>.from(e)),
        )
        .toList(),
    approvedBy: json['approvedBy'] as String?,
    approvedAt: DateTime.tryParse(json['approvedAt'] as String? ?? ''),
    resolutionNote: json['resolutionNote'] as String?,
  );
}

/// Shared calculation helper used by both Driver item-qty/cancel UI and ERP
/// Issue approval so displayed amounts and updated invoice totals match 100%.
class DeliveryIssueCalculator {
  static ({
    double subtotal,
    double totalGst,
    double roundOff,
    double grandTotal,
  })
  computeTotals(List<ErpBillLineItem> items) {
    final kept = items.where((i) => i.totalUnits > 0).toList();
    if (kept.isEmpty) {
      return (subtotal: 0.0, totalGst: 0.0, roundOff: 0.0, grandTotal: 0.0);
    }
    final subtotal = kept.fold<double>(0.0, (s, i) => s + i.taxableAmount);
    final totalGst = kept.fold<double>(0.0, (s, i) => s + i.gstAmount);
    final exact = subtotal + totalGst;
    final rounded = exact.roundToDouble();
    return (
      subtotal: subtotal,
      totalGst: totalGst,
      roundOff: rounded - exact,
      grandTotal: rounded,
    );
  }

  static DeliveryIssueModel buildIssue({
    required SalesBillModel salesBill,
    required Map<int, int> revisedTotalUnitsByLineIndex,
    required String reportedById,
    required String reportedBy,
    String vehicleNo = '',
    String? driverNote,
    DateTime? reportedAt,
  }) {
    final changes = <DeliveryIssueItemChange>[];
    final revisedLineItems = <ErpBillLineItem>[];

    for (var i = 0; i < salesBill.items.length; i++) {
      final orig = salesBill.items[i];
      final upc = orig.safeUnitsPerCase;
      final origUnits = orig.totalUnits;
      final requested = revisedTotalUnitsByLineIndex[i] ?? origUnits;
      final clampedTotal = requested.clamp(0, origUnits);
      final revCases = clampedTotal ~/ upc;
      final revUnits = clampedTotal % upc;
      final revItem = orig.copyWith(cases: revCases, units: revUnits);
      if (clampedTotal > 0) {
        revisedLineItems.add(revItem);
      }
      changes.add(
        DeliveryIssueItemChange(
          lineIndex: i,
          productId: orig.productId,
          productName: orig.displayName,
          variantLabel: orig.variantLabel,
          company: orig.company,
          packing: orig.packing,
          unit: orig.unit,
          unitsPerCase: upc,
          rate: orig.rate,
          discountPercent: orig.discountPercent,
          gstPercent: orig.gstPercent,
          isSchemeFree: orig.isSchemeFree,
          originalCases: orig.cases,
          originalUnits: orig.units,
          originalTotalUnits: origUnits,
          revisedCases: revCases,
          revisedUnits: revUnits,
          revisedTotalUnits: clampedTotal,
          originalLineTotal: orig.lineTotal,
          revisedLineTotal: clampedTotal > 0 ? revItem.lineTotal : 0.0,
        ),
      );
    }

    final totals = computeTotals(revisedLineItems);
    return DeliveryIssueModel(
      status: 'pending',
      reportedById: reportedById,
      reportedBy: reportedBy,
      reportedAt: reportedAt ?? DateTime.now(),
      vehicleNo: vehicleNo,
      driverNote: driverNote?.trim().isEmpty == true
          ? null
          : driverNote?.trim(),
      originalSubtotal: salesBill.subtotal,
      originalTotalGst: salesBill.totalGst,
      originalGrandTotal: salesBill.grandTotal,
      revisedSubtotal: totals.subtotal,
      revisedTotalGst: totals.totalGst,
      revisedRoundOff: totals.roundOff,
      revisedGrandTotal: totals.grandTotal,
      items: changes,
    );
  }

  /// Applies approved [issue] line changes onto [salesBill.items], validating
  /// that the underlying invoice lines still match what the driver edited.
  static List<ErpBillLineItem> applyToSalesBillItems(
    SalesBillModel salesBill,
    DeliveryIssueModel issue,
  ) {
    final byIndex = {for (final c in issue.items) c.lineIndex: c};
    final out = <ErpBillLineItem>[];
    for (var i = 0; i < salesBill.items.length; i++) {
      final orig = salesBill.items[i];
      final change = byIndex[i];
      if (change == null) {
        out.add(orig);
        continue;
      }
      if (change.productId != orig.productId) {
        throw StateError(
          'Invoice #${salesBill.billNumber} items changed after driver reported the issue. Reject and review manually.',
        );
      }
      final upc = orig.safeUnitsPerCase;
      final clampedTotal = change.revisedTotalUnits.clamp(0, orig.totalUnits);
      if (clampedTotal <= 0) continue;
      out.add(
        orig.copyWith(cases: clampedTotal ~/ upc, units: clampedTotal % upc),
      );
    }
    return out;
  }
}

/// Assignment linking one specific PendingBill to a Delivery Driver for a dispatch run.
/// Ensures the Driver dashboard & Delivery Map show ONLY ticked/dispatched bills & outlets.
class DeliveryDispatchModel {
  final String pendingBillId;
  final String? salesBillId;
  final String billNumber;
  final String businessName;
  final String shopId;
  final String shopName;
  final String routeId;
  final String routeName;
  final DateTime billDate;
  final DateTime dispatchDate;
  final String driverId;
  final String driverName;
  final String vehicleNo;
  final String secondDriverId;
  final String secondDriverName;
  final String
  status; // 'assigned', 'delivered_paid', 'delivered_pending', 'pending_redelivery', 'cancelled'
  final String assignedBy;
  final DateTime assignedAt;
  final DateTime? completedAt;
  final String? note;
  final DeliveryIssueModel? deliveryIssue;
  final DateTime? officeConfirmedAt;
  final String officeConfirmedBy;
  final DateTime? reportSubmittedAt;
  final DateTime? expiresAt;

  /// Computes the next 9:00 PM (21:00) cutoff for driver delivery bills.
  /// Assignments made before 9:00 PM expire tonight at 9:00 PM; assignments
  /// made at or after 9:00 PM stay active until 9:00 PM next day.
  static DateTime computeNext9PmExpiry([DateTime? now]) {
    final ref = (now ?? DateTime.now()).toLocal();
    final tonight9Pm = DateTime(ref.year, ref.month, ref.day, 21, 0, 0);
    if (ref.isBefore(tonight9Pm)) return tonight9Pm;
    return tonight9Pm.add(const Duration(days: 1));
  }

  /// Computes the effective 9:00 PM expiration timestamp for a dispatch
  /// assigned at [assignedAt] for [dispatchDate].
  static DateTime computeEffective9PmExpiry({
    required DateTime assignedAt,
    required DateTime dispatchDate,
  }) {
    final localAssigned = assignedAt.toLocal();
    final localDispatch = dispatchDate.toLocal();
    final assignedDay = DateTime(
      localAssigned.year,
      localAssigned.month,
      localAssigned.day,
    );
    final dispatchDay = DateTime(
      localDispatch.year,
      localDispatch.month,
      localDispatch.day,
    );
    final anchor = dispatchDay.isAfter(assignedDay)
        ? DateTime(
            dispatchDay.year,
            dispatchDay.month,
            dispatchDay.day,
            20,
            59,
            59,
          )
        : localAssigned;
    return computeNext9PmExpiry(anchor);
  }

  const DeliveryDispatchModel({
    required this.pendingBillId,
    this.salesBillId,
    required this.billNumber,
    required this.businessName,
    required this.shopId,
    required this.shopName,
    required this.routeId,
    required this.routeName,
    required this.billDate,
    required this.dispatchDate,
    required this.driverId,
    required this.driverName,
    this.vehicleNo = '',
    this.secondDriverId = '',
    this.secondDriverName = '',
    this.status = 'assigned',
    this.assignedBy = 'Office Staff',
    required this.assignedAt,
    this.completedAt,
    this.note,
    this.deliveryIssue,
    this.officeConfirmedAt,
    this.officeConfirmedBy = '',
    this.reportSubmittedAt,
    this.expiresAt,
  });

  String get id => pendingBillId;
  bool includesDriver(String id) =>
      id.isNotEmpty && (driverId == id || secondDriverId == id);
  String get crewNames =>
      secondDriverName.isEmpty ? driverName : '$driverName + $secondDriverName';

  bool get isActiveForDriver => status == 'assigned' && reportSubmittedAt == null;
  DateTime get effectiveExpiresAt =>
      expiresAt?.toLocal() ??
      computeEffective9PmExpiry(
        assignedAt: assignedAt,
        dispatchDate: dispatchDate,
      );
  bool isExpiredAt([DateTime? now]) {
    if (!isActiveForDriver) return false;
    return !(now ?? DateTime.now()).toLocal().isBefore(effectiveExpiresAt);
  }
  bool get isOfficeConfirmed => officeConfirmedAt != null;
  bool get isDelivered =>
      status == 'delivered' ||
      status == 'delivered_paid' ||
      status == 'delivered_pending';
  bool get isPendingReassign => status == 'pending_redelivery';
  bool get isCancelled => status == 'cancelled';
  bool get isCompleted => isDelivered || isCancelled;
  bool get hasPendingIssue => deliveryIssue?.isPending == true;
  bool get hasAnyIssue => deliveryIssue != null;

  DeliveryDispatchModel copyWith({
    String? pendingBillId,
    String? salesBillId,
    String? billNumber,
    String? businessName,
    String? shopId,
    String? shopName,
    String? routeId,
    String? routeName,
    DateTime? billDate,
    DateTime? dispatchDate,
    String? driverId,
    String? driverName,
    String? vehicleNo,
    String? secondDriverId,
    String? secondDriverName,
    String? status,
    String? assignedBy,
    DateTime? assignedAt,
    DateTime? completedAt,
    String? note,
    DeliveryIssueModel? deliveryIssue,
    bool clearDeliveryIssue = false,
    DateTime? officeConfirmedAt,
    String? officeConfirmedBy,
    DateTime? reportSubmittedAt,
    DateTime? expiresAt,
    bool clearExpiresAt = false,
  }) => DeliveryDispatchModel(
    pendingBillId: pendingBillId ?? this.pendingBillId,
    salesBillId: salesBillId ?? this.salesBillId,
    billNumber: billNumber ?? this.billNumber,
    businessName: businessName ?? this.businessName,
    shopId: shopId ?? this.shopId,
    shopName: shopName ?? this.shopName,
    routeId: routeId ?? this.routeId,
    routeName: routeName ?? this.routeName,
    billDate: billDate ?? this.billDate,
    dispatchDate: dispatchDate ?? this.dispatchDate,
    driverId: driverId ?? this.driverId,
    driverName: driverName ?? this.driverName,
    vehicleNo: vehicleNo ?? this.vehicleNo,
    secondDriverId: secondDriverId ?? this.secondDriverId,
    secondDriverName: secondDriverName ?? this.secondDriverName,
    status: status ?? this.status,
    assignedBy: assignedBy ?? this.assignedBy,
    assignedAt: assignedAt ?? this.assignedAt,
    completedAt: completedAt ?? this.completedAt,
    note: note ?? this.note,
    officeConfirmedAt: officeConfirmedAt ?? this.officeConfirmedAt,
    officeConfirmedBy: officeConfirmedBy ?? this.officeConfirmedBy,
    reportSubmittedAt: reportSubmittedAt ?? this.reportSubmittedAt,
    expiresAt: clearExpiresAt ? null : (expiresAt ?? this.expiresAt),
    deliveryIssue: clearDeliveryIssue
        ? null
        : (deliveryIssue ?? this.deliveryIssue),
  );

  Map<String, dynamic> toJson() => {
    'pendingBillId': pendingBillId,
    if (salesBillId != null) 'salesBillId': salesBillId,
    'billNumber': billNumber,
    'businessName': businessName,
    'shopId': shopId,
    'shopName': shopName,
    'routeId': routeId,
    'routeName': routeName,
    'billDate': billDate.toIso8601String(),
    'dispatchDate': dispatchDate.toIso8601String(),
    'driverId': driverId,
    'driverName': driverName,
    'vehicleNo': vehicleNo,
    'secondDriverId': secondDriverId,
    'secondDriverName': secondDriverName,
    'status': status,
    'officeConfirmedAt': officeConfirmedAt?.toIso8601String(),
    'officeConfirmedBy': officeConfirmedBy,
    'reportSubmittedAt': reportSubmittedAt?.toIso8601String(),
    'assignedBy': assignedBy,
    'assignedAt': assignedAt.toIso8601String(),
    if (completedAt != null) 'completedAt': completedAt!.toIso8601String(),
    if (expiresAt != null) 'expiresAt': expiresAt!.toIso8601String(),
    if (note != null && note!.isNotEmpty) 'note': note,
    if (deliveryIssue != null) 'deliveryIssue': deliveryIssue!.toJson(),
  };

  factory DeliveryDispatchModel.fromJson(Map<String, dynamic> json) =>
      DeliveryDispatchModel(
        pendingBillId: json['pendingBillId'] as String? ?? '',
        salesBillId: json['salesBillId'] as String?,
        billNumber: json['billNumber'] as String? ?? '',
        businessName: json['businessName'] as String? ?? 'Purva Enterprises',
        shopId: json['shopId'] as String? ?? '',
        shopName: json['shopName'] as String? ?? '',
        routeId: json['routeId'] as String? ?? '',
        routeName: json['routeName'] as String? ?? '',
        billDate:
            DateTime.tryParse(json['billDate'] as String? ?? '') ??
            DateTime.now(),
        dispatchDate:
            DateTime.tryParse(json['dispatchDate'] as String? ?? '') ??
            DateTime.now(),
        driverId: json['driverId'] as String? ?? '',
        driverName: json['driverName'] as String? ?? '',
        vehicleNo: json['vehicleNo'] as String? ?? '',
        secondDriverId: json['secondDriverId'] as String? ?? '',
        secondDriverName: json['secondDriverName'] as String? ?? '',
        officeConfirmedAt: DateTime.tryParse(json['officeConfirmedAt'] as String? ?? ''),
        officeConfirmedBy: json['officeConfirmedBy'] as String? ?? '',
        reportSubmittedAt: DateTime.tryParse(json['reportSubmittedAt'] as String? ?? ''),
        status: json['status'] as String? ?? 'assigned',
        assignedBy: json['assignedBy'] as String? ?? 'Office Staff',
        assignedAt:
            DateTime.tryParse(json['assignedAt'] as String? ?? '') ??
            DateTime.now(),
        completedAt: DateTime.tryParse(json['completedAt'] as String? ?? ''),
        expiresAt: DateTime.tryParse(json['expiresAt'] as String? ?? ''),
        note: json['note'] as String?,
        deliveryIssue: json['deliveryIssue'] is Map
            ? DeliveryIssueModel.fromJson(
                Map<String, dynamic>.from(json['deliveryIssue'] as Map),
              )
            : null,
      );

  Map<String, dynamic> toSupabaseRow() => {
    'id': 'disp_$pendingBillId',
    'name': shopName,
    'role': 'delivery_dispatch',
    'phone': driverId,
    'password': jsonEncode(toJson()),
    'isActive': true,
    'createdAt': assignedAt.toIso8601String(),
  };
}

/// Saved Purchase Supplier / Creditor party master created directly in Billing ERP.
class PurchasePartyModel {
  final String id;
  final String name;
  final String firm;
  final String gstin;
  final String mobileNumber;
  final String address;
  final DateTime createdAt;

  PurchasePartyModel({
    required this.id,
    required this.name,
    this.firm = 'Purva Enterprises',
    this.gstin = '',
    this.mobileNumber = '',
    this.address = '',
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  PurchasePartyModel copyWith({
    String? id,
    String? name,
    String? firm,
    String? gstin,
    String? mobileNumber,
    String? address,
    DateTime? createdAt,
  }) => PurchasePartyModel(
    id: id ?? this.id,
    name: name ?? this.name,
    firm: firm ?? this.firm,
    gstin: gstin ?? this.gstin,
    mobileNumber: mobileNumber ?? this.mobileNumber,
    address: address ?? this.address,
    createdAt: createdAt ?? this.createdAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'firm': firm,
    'gstin': gstin,
    'mobileNumber': mobileNumber,
    'address': address,
    'createdAt': createdAt.toIso8601String(),
  };

  factory PurchasePartyModel.fromJson(Map<String, dynamic> json) =>
      PurchasePartyModel(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        firm: (json['firm'] as String?)?.trim().isNotEmpty == true
            ? (json['firm'] as String).trim()
            : 'Purva Enterprises',
        gstin: json['gstin'] as String? ?? '',
        mobileNumber: json['mobileNumber'] as String? ?? '',
        address: json['address'] as String? ?? '',
        createdAt:
            DateTime.tryParse(json['createdAt'] as String? ?? '') ??
            DateTime.now(),
      );
}

/// Standard Tally Prime accounting group catalog & parent classifications.
class TallyLedgerGroups {
  TallyLedgerGroups._();

  static const String sundryDebtors = 'Sundry Debtors';
  static const String sundryCreditors = 'Sundry Creditors';

  static const List<String> standardGroups = [
    'Bank Accounts',
    'Bank OCC A/c',
    'Bank OD A/c',
    'Branch / Divisions',
    'Capital Account',
    'Cash-in-Hand',
    'Current Assets',
    'Current Liabilities',
    'Deposits (Asset)',
    'Direct Expenses',
    'Direct Incomes',
    'Duties & Taxes',
    'Expenses (Direct)',
    'Expenses (Indirect)',
    'Fixed Assets',
    'Income (Direct)',
    'Income (Indirect)',
    'Indirect Expenses',
    'Indirect Incomes',
    'Investments',
    'Loans & Advances (Asset)',
    'Loans (Liability)',
    'Misc. Expenses (ASSET)',
    'Provisions',
    'Purchase Accounts',
    'Reserves & Surplus',
    'Retained Earnings',
    'Sales Accounts',
    'Secured Loans',
    'Stock-in-Hand',
    'Sundry Creditors',
    'Sundry Debtors',
    'Suspense A/c',
    'Unsecured Loans',
  ];

  static const List<String> gstRegistrationTypes = [
    'Unknown',
    'Composition',
    'Regular',
    'Unregistered/Consumer',
  ];

  static const Map<String, String> _parentByGroup = {
    'Bank Accounts': 'Current Assets',
    'Bank OCC A/c': 'Loans (Liability)',
    'Bank OD A/c': 'Loans (Liability)',
    'Branch / Divisions': 'Primary',
    'Capital Account': 'Primary',
    'Cash-in-Hand': 'Current Assets',
    'Current Assets': 'Primary',
    'Current Liabilities': 'Primary',
    'Deposits (Asset)': 'Current Assets',
    'Direct Expenses': 'Primary',
    'Direct Incomes': 'Primary',
    'Duties & Taxes': 'Current Liabilities',
    'Expenses (Direct)': 'Primary',
    'Expenses (Indirect)': 'Primary',
    'Fixed Assets': 'Primary',
    'Income (Direct)': 'Primary',
    'Income (Indirect)': 'Primary',
    'Indirect Expenses': 'Primary',
    'Indirect Incomes': 'Primary',
    'Investments': 'Primary',
    'Loans & Advances (Asset)': 'Current Assets',
    'Loans (Liability)': 'Primary',
    'Misc. Expenses (ASSET)': 'Primary',
    'Provisions': 'Current Liabilities',
    'Purchase Accounts': 'Primary',
    'Reserves & Surplus': 'Capital Account',
    'Retained Earnings': 'Capital Account',
    'Sales Accounts': 'Primary',
    'Secured Loans': 'Loans (Liability)',
    'Stock-in-Hand': 'Current Assets',
    'Sundry Creditors': 'Current Liabilities',
    'Sundry Debtors': 'Current Assets',
    'Suspense A/c': 'Primary',
    'Unsecured Loans': 'Loans (Liability)',
  };

  static String parentOf(String group) => _parentByGroup[group] ?? 'Primary';

  static bool isPartyGroup(String group) =>
      group == sundryDebtors || group == sundryCreditors;

  static String defaultDrCr(String group) {
    const creditGroups = {
      'Sundry Creditors',
      'Current Liabilities',
      'Duties & Taxes',
      'Provisions',
      'Loans (Liability)',
      'Secured Loans',
      'Unsecured Loans',
      'Bank OCC A/c',
      'Bank OD A/c',
      'Capital Account',
      'Reserves & Surplus',
      'Retained Earnings',
      'Sales Accounts',
      'Direct Incomes',
      'Indirect Incomes',
      'Income (Direct)',
      'Income (Indirect)',
    };
    return creditGroups.contains(group) ? 'Cr' : 'Dr';
  }
}

/// GSTIN state-code & PAN extractor powering Tally's "L: Fetch Details Using GSTIN/UIN".
class TallyGstUtils {
  TallyGstUtils._();

  static const Map<String, String> stateByCode = {
    '01': 'Jammu & Kashmir',
    '02': 'Himachal Pradesh',
    '03': 'Punjab',
    '04': 'Chandigarh',
    '05': 'Uttarakhand',
    '06': 'Haryana',
    '07': 'Delhi',
    '08': 'Rajasthan',
    '09': 'Uttar Pradesh',
    '10': 'Bihar',
    '11': 'Sikkim',
    '12': 'Arunachal Pradesh',
    '13': 'Nagaland',
    '14': 'Manipur',
    '15': 'Mizoram',
    '16': 'Tripura',
    '17': 'Meghalaya',
    '18': 'Assam',
    '19': 'West Bengal',
    '20': 'Jharkhand',
    '21': 'Odisha',
    '22': 'Chhattisgarh',
    '23': 'Madhya Pradesh',
    '24': 'Gujarat',
    '26': 'Dadra & Nagar Haveli and Daman & Diu',
    '27': 'Maharashtra',
    '29': 'Karnataka',
    '30': 'Goa',
    '31': 'Lakshadweep',
    '32': 'Kerala',
    '33': 'Tamil Nadu',
    '34': 'Puducherry',
    '35': 'Andaman & Nicobar Islands',
    '36': 'Telangana',
    '37': 'Andhra Pradesh',
    '38': 'Ladakh',
  };

  static List<String> get states => stateByCode.values.toList()..sort();

  static ({bool valid, String? state, String? pan}) parseGstin(String raw) {
    final g = raw.trim().toUpperCase();
    if (g.length < 2) return (valid: false, state: null, pan: null);
    final code = g.substring(0, 2);
    final state = stateByCode[code];
    final pan = g.length >= 12 ? g.substring(2, 12) : null;
    final valid = RegExp(
      r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z]{1}[1-9A-Z]{1}Z[0-9A-Z]{1}$',
    ).hasMatch(g);
    return (valid: valid, state: state, pan: pan);
  }
}

/// Full Tally Prime Accounting Ledger master (supporting Debtors, Creditors, and all Tally Groups).
class TallyLedgerModel {
  final String id;
  final String name;
  final String alias;
  final String firm;
  final String groupName;
  final String mailingName;
  final String address;
  final String state;
  final String country;
  final String pincode;
  final String mobileNumber;
  final String panNo;
  final String gstRegistrationType;
  final String gstin;
  final bool maintainBillByBill;
  final String defaultCreditPeriod;
  final bool checkCreditDays;
  final bool provideBankDetails;
  final String bankName;
  final String bankAccountNo;
  final String bankIfsc;
  final bool setAlterAdditionalGst;
  final double openingBalance;
  final String openingBalanceDrCr;
  final String? linkedShopId;
  final String? linkedPurchasePartyId;
  final String? routeId;
  final String? routeName;
  final DateTime createdAt;

  TallyLedgerModel({
    required this.id,
    required this.name,
    this.alias = '',
    this.firm = 'Purva Enterprises',
    this.groupName = TallyLedgerGroups.sundryDebtors,
    String? mailingName,
    this.address = '',
    this.state = 'Maharashtra',
    this.country = 'India',
    this.pincode = '',
    this.mobileNumber = '',
    this.panNo = '',
    this.gstRegistrationType = 'Regular',
    this.gstin = '',
    this.maintainBillByBill = true,
    this.defaultCreditPeriod = '',
    this.checkCreditDays = false,
    this.provideBankDetails = false,
    this.bankName = '',
    this.bankAccountNo = '',
    this.bankIfsc = '',
    this.setAlterAdditionalGst = false,
    this.openingBalance = 0.0,
    String? openingBalanceDrCr,
    this.linkedShopId,
    this.linkedPurchasePartyId,
    this.routeId,
    this.routeName,
    DateTime? createdAt,
  }) : mailingName = mailingName ?? name,
       openingBalanceDrCr =
           openingBalanceDrCr ?? TallyLedgerGroups.defaultDrCr(groupName),
       createdAt = createdAt ?? DateTime.now();

  TallyLedgerModel copyWith({
    String? id,
    String? name,
    String? alias,
    String? firm,
    String? groupName,
    String? mailingName,
    String? address,
    String? state,
    String? country,
    String? pincode,
    String? mobileNumber,
    String? panNo,
    String? gstRegistrationType,
    String? gstin,
    bool? maintainBillByBill,
    String? defaultCreditPeriod,
    bool? checkCreditDays,
    bool? provideBankDetails,
    String? bankName,
    String? bankAccountNo,
    String? bankIfsc,
    bool? setAlterAdditionalGst,
    double? openingBalance,
    String? openingBalanceDrCr,
    String? linkedShopId,
    String? linkedPurchasePartyId,
    String? routeId,
    String? routeName,
    DateTime? createdAt,
  }) => TallyLedgerModel(
    id: id ?? this.id,
    name: name ?? this.name,
    alias: alias ?? this.alias,
    firm: firm ?? this.firm,
    groupName: groupName ?? this.groupName,
    mailingName: mailingName ?? this.mailingName,
    address: address ?? this.address,
    state: state ?? this.state,
    country: country ?? this.country,
    pincode: pincode ?? this.pincode,
    mobileNumber: mobileNumber ?? this.mobileNumber,
    panNo: panNo ?? this.panNo,
    gstRegistrationType: gstRegistrationType ?? this.gstRegistrationType,
    gstin: gstin ?? this.gstin,
    maintainBillByBill: maintainBillByBill ?? this.maintainBillByBill,
    defaultCreditPeriod: defaultCreditPeriod ?? this.defaultCreditPeriod,
    checkCreditDays: checkCreditDays ?? this.checkCreditDays,
    provideBankDetails: provideBankDetails ?? this.provideBankDetails,
    bankName: bankName ?? this.bankName,
    bankAccountNo: bankAccountNo ?? this.bankAccountNo,
    bankIfsc: bankIfsc ?? this.bankIfsc,
    setAlterAdditionalGst: setAlterAdditionalGst ?? this.setAlterAdditionalGst,
    openingBalance: openingBalance ?? this.openingBalance,
    openingBalanceDrCr: openingBalanceDrCr ?? this.openingBalanceDrCr,
    linkedShopId: linkedShopId ?? this.linkedShopId,
    linkedPurchasePartyId: linkedPurchasePartyId ?? this.linkedPurchasePartyId,
    routeId: routeId ?? this.routeId,
    routeName: routeName ?? this.routeName,
    createdAt: createdAt ?? this.createdAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (alias.isNotEmpty) 'alias': alias,
    'firm': firm,
    'groupName': groupName,
    if (mailingName.isNotEmpty && mailingName != name)
      'mailingName': mailingName,
    if (address.isNotEmpty) 'address': address,
    if (state != 'Maharashtra') 'state': state,
    if (country != 'India') 'country': country,
    if (pincode.isNotEmpty) 'pincode': pincode,
    if (mobileNumber.isNotEmpty) 'mobileNumber': mobileNumber,
    if (panNo.isNotEmpty) 'panNo': panNo,
    'gstRegistrationType': gstRegistrationType,
    if (gstin.isNotEmpty) 'gstin': gstin,
    'maintainBillByBill': maintainBillByBill,
    if (defaultCreditPeriod.isNotEmpty)
      'defaultCreditPeriod': defaultCreditPeriod,
    if (checkCreditDays) 'checkCreditDays': checkCreditDays,
    if (provideBankDetails) 'provideBankDetails': provideBankDetails,
    if (bankName.isNotEmpty) 'bankName': bankName,
    if (bankAccountNo.isNotEmpty) 'bankAccountNo': bankAccountNo,
    if (bankIfsc.isNotEmpty) 'bankIfsc': bankIfsc,
    if (setAlterAdditionalGst) 'setAlterAdditionalGst': setAlterAdditionalGst,
    if (openingBalance != 0) 'openingBalance': openingBalance,
    'openingBalanceDrCr': openingBalanceDrCr,
    if (linkedShopId != null) 'linkedShopId': linkedShopId,
    if (linkedPurchasePartyId != null)
      'linkedPurchasePartyId': linkedPurchasePartyId,
    if (routeId != null) 'routeId': routeId,
    if (routeName != null) 'routeName': routeName,
    'createdAt': createdAt.toIso8601String(),
  };

  factory TallyLedgerModel.fromJson(Map<String, dynamic> json) {
    final name = json['name'] as String? ?? '';
    final group =
        json['groupName'] as String? ?? TallyLedgerGroups.sundryDebtors;
    return TallyLedgerModel(
      id: json['id'] as String? ?? '',
      name: name,
      alias: json['alias'] as String? ?? '',
      firm: json['firm'] as String? ?? 'Purva Enterprises',
      groupName: group,
      mailingName: json['mailingName'] as String? ?? name,
      address: json['address'] as String? ?? '',
      state: json['state'] as String? ?? 'Maharashtra',
      country: json['country'] as String? ?? 'India',
      pincode: json['pincode'] as String? ?? '',
      mobileNumber: json['mobileNumber'] as String? ?? '',
      panNo: json['panNo'] as String? ?? '',
      gstRegistrationType: json['gstRegistrationType'] as String? ?? 'Regular',
      gstin: json['gstin'] as String? ?? '',
      maintainBillByBill: json['maintainBillByBill'] as bool? ?? true,
      defaultCreditPeriod: json['defaultCreditPeriod'] as String? ?? '',
      checkCreditDays: json['checkCreditDays'] as bool? ?? false,
      provideBankDetails: json['provideBankDetails'] as bool? ?? false,
      bankName: json['bankName'] as String? ?? '',
      bankAccountNo: json['bankAccountNo'] as String? ?? '',
      bankIfsc: json['bankIfsc'] as String? ?? '',
      setAlterAdditionalGst: json['setAlterAdditionalGst'] as bool? ?? false,
      openingBalance: (json['openingBalance'] as num?)?.toDouble() ?? 0.0,
      openingBalanceDrCr:
          json['openingBalanceDrCr'] as String? ??
          TallyLedgerGroups.defaultDrCr(group),
      linkedShopId: json['linkedShopId'] as String?,
      linkedPurchasePartyId: json['linkedPurchasePartyId'] as String?,
      routeId: json['routeId'] as String?,
      routeName: json['routeName'] as String?,
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}
