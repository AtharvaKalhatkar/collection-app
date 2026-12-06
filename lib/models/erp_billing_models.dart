import 'dart:convert';
import 'order_model.dart';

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
  });

  String get itemKey => OrderItem.cartKeyFor(productId, variantLabel, batchNo);

  String get displayName =>
      (variantLabel != null && variantLabel!.trim().isNotEmpty && !productName.contains('(${variantLabel!.trim()})'))
          ? '$productName (${variantLabel!.trim()})'
          : productName;

  String get displayNameWithBatch =>
      (batchNo != null && batchNo!.trim().isNotEmpty)
          ? '$displayName [Batch: ${batchNo!.trim()}]'
          : displayName;

  int get safeUnitsPerCase => unitsPerCase > 0 ? unitsPerCase : 1;

  int get totalUnits => (cases * safeUnitsPerCase) + units;

  double get grossAmount => totalUnits * rate;

  double get discountAmount => grossAmount * (discountPercent.clamp(0.0, 100.0) / 100.0);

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
  }) =>
      ErpBillLineItem(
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
      );

  Map<String, dynamic> toJson() => {
        'productId': productId,
        'productName': productName,
        if (variantLabel != null && variantLabel!.isNotEmpty) 'variantLabel': variantLabel,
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
      };

  factory ErpBillLineItem.fromJson(Map<String, dynamic> json) => ErpBillLineItem(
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
  final double grandTotal;
  final String? notes;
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
    required this.grandTotal,
    this.notes,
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
    double? grandTotal,
    String? notes,
    String? createdBy,
    bool? stockPosted,
    DateTime? createdAt,
  }) =>
      PurchaseBillModel(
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
        grandTotal: grandTotal ?? this.grandTotal,
        notes: notes ?? this.notes,
        createdBy: createdBy ?? this.createdBy,
        stockPosted: stockPosted ?? this.stockPosted,
        createdAt: createdAt ?? this.createdAt,
      );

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
        'grandTotal': grandTotal,
        'notes': notes,
        'createdBy': createdBy,
        'stockPosted': stockPosted,
        'createdAt': createdAt.toIso8601String(),
      };

  factory PurchaseBillModel.fromJson(Map<String, dynamic> json) => PurchaseBillModel(
        id: json['id'] as String,
        billNumber: json['billNumber'] as String? ?? '',
        firm: json['firm'] as String? ?? 'Purva Enterprises',
        supplierName: json['supplierName'] as String? ?? '',
        supplierGst: json['supplierGst'] as String? ?? '',
        supplierPhone: json['supplierPhone'] as String? ?? '',
        purchaseDate: DateTime.tryParse(json['purchaseDate'] as String? ?? '') ?? DateTime.now(),
        items: (json['items'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => ErpBillLineItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        subtotal: (json['subtotal'] as num?)?.toDouble() ?? 0.0,
        totalGst: (json['totalGst'] as num?)?.toDouble() ?? 0.0,
        roundOff: (json['roundOff'] as num?)?.toDouble() ?? 0.0,
        grandTotal: (json['grandTotal'] as num?)?.toDouble() ?? 0.0,
        notes: json['notes'] as String?,
        createdBy: json['createdBy'] as String? ?? 'Office Staff',
        stockPosted: json['stockPosted'] as bool? ?? true,
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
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
  final DateTime billDate;
  final List<ErpBillLineItem> items;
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
    required this.billDate,
    required this.items,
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

  SalesBillModel copyWith({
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
    DateTime? billDate,
    List<ErpBillLineItem>? items,
    double? subtotal,
    double? totalGst,
    double? roundOff,
    double? grandTotal,
    String? pendingBillId,
    String? status,
    String? notes,
    String? createdBy,
    DateTime? createdAt,
  }) =>
      SalesBillModel(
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
        billDate: billDate ?? this.billDate,
        items: items ?? this.items,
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
        'shopMobile': shopMobile,
        'shopAddress': shopAddress,
        'salesmanName': salesmanName,
        'billDate': billDate.toIso8601String(),
        'items': items.map((e) => e.toJson()).toList(),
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
        billDate: DateTime.tryParse(json['billDate'] as String? ?? '') ?? DateTime.now(),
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
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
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
  final String status; // 'assigned', 'delivered_paid', 'delivered_pending', 'pending_redelivery', 'cancelled'
  final String assignedBy;
  final DateTime assignedAt;
  final DateTime? completedAt;
  final String? note;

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
    this.status = 'assigned',
    this.assignedBy = 'Office Staff',
    required this.assignedAt,
    this.completedAt,
    this.note,
  });

  String get id => pendingBillId;

  bool get isActiveForDriver => status == 'assigned';
  bool get isDelivered =>
      status == 'delivered' ||
      status == 'delivered_paid' ||
      status == 'delivered_pending';
  bool get isPendingReassign => status == 'pending_redelivery';
  bool get isCancelled => status == 'cancelled';
  bool get isCompleted => isDelivered || isCancelled;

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
    String? status,
    String? assignedBy,
    DateTime? assignedAt,
    DateTime? completedAt,
    String? note,
  }) =>
      DeliveryDispatchModel(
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
        status: status ?? this.status,
        assignedBy: assignedBy ?? this.assignedBy,
        assignedAt: assignedAt ?? this.assignedAt,
        completedAt: completedAt ?? this.completedAt,
        note: note ?? this.note,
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
        'status': status,
        'assignedBy': assignedBy,
        'assignedAt': assignedAt.toIso8601String(),
        if (completedAt != null) 'completedAt': completedAt!.toIso8601String(),
        if (note != null && note!.isNotEmpty) 'note': note,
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
        billDate: DateTime.tryParse(json['billDate'] as String? ?? '') ?? DateTime.now(),
        dispatchDate: DateTime.tryParse(json['dispatchDate'] as String? ?? '') ?? DateTime.now(),
        driverId: json['driverId'] as String? ?? '',
        driverName: json['driverName'] as String? ?? '',
        vehicleNo: json['vehicleNo'] as String? ?? '',
        status: json['status'] as String? ?? 'assigned',
        assignedBy: json['assignedBy'] as String? ?? 'Office Staff',
        assignedAt: DateTime.tryParse(json['assignedAt'] as String? ?? '') ?? DateTime.now(),
        completedAt: DateTime.tryParse(json['completedAt'] as String? ?? ''),
        note: json['note'] as String?,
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
  }) =>
      PurchasePartyModel(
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
        firm: json['firm'] as String? ?? 'Purva Enterprises',
        gstin: json['gstin'] as String? ?? '',
        mobileNumber: json['mobileNumber'] as String? ?? '',
        address: json['address'] as String? ?? '',
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
            DateTime.now(),
      );
}
