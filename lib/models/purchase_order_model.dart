import 'package:intl/intl.dart';

class PurchaseOrderItem {
  final String productId;
  final String? variantLabel;
  final String productName;
  final String company;
  final String packing;
  final String hsnCode;
  final int unitsPerCase;
  final int orderCases;
  final int orderUnits;
  final double rate;
  final double gstPercent;
  final double liveStockUnits;
  final int minimumCases;

  const PurchaseOrderItem({
    required this.productId,
    this.variantLabel,
    required this.productName,
    this.company = '',
    this.packing = '',
    this.hsnCode = '',
    this.unitsPerCase = 24,
    this.orderCases = 0,
    this.orderUnits = 0,
    this.rate = 0.0,
    this.gstPercent = 0.0,
    this.liveStockUnits = 0.0,
    this.minimumCases = 0,
  });

  String get itemKey => variantLabel == null || variantLabel!.trim().isEmpty
      ? productId
      : '$productId::${variantLabel!.trim().toLowerCase()}';

  int get safeUnitsPerCase => unitsPerCase > 0 ? unitsPerCase : 1;

  int get totalUnits => (orderCases * safeUnitsPerCase) + orderUnits;

  double get taxableAmount => totalUnits * rate;

  double get gstAmount =>
      taxableAmount * (gstPercent.clamp(0.0, 40.0) / 100.0);

  double get lineTotal => taxableAmount + gstAmount;

  Map<String, dynamic> toJson() => {
        'productId': productId,
        if (variantLabel != null && variantLabel!.trim().isNotEmpty)
          'variantLabel': variantLabel,
        'productName': productName,
        'company': company,
        'packing': packing,
        'hsnCode': hsnCode,
        'unitsPerCase': unitsPerCase,
        'orderCases': orderCases,
        'orderUnits': orderUnits,
        'rate': rate,
        'gstPercent': gstPercent,
        'liveStockUnits': liveStockUnits,
        'minimumCases': minimumCases,
      };

  factory PurchaseOrderItem.fromJson(Map<String, dynamic> json) =>
      PurchaseOrderItem(
        productId: json['productId'] as String? ?? '',
        variantLabel: json['variantLabel'] as String?,
        productName: json['productName'] as String? ?? '',
        company: json['company'] as String? ?? '',
        packing: json['packing'] as String? ?? '',
        hsnCode: json['hsnCode'] as String? ?? '',
        unitsPerCase: (json['unitsPerCase'] as num?)?.toInt() ?? 24,
        orderCases: (json['orderCases'] as num?)?.toInt() ?? 0,
        orderUnits: (json['orderUnits'] as num?)?.toInt() ?? 0,
        rate: (json['rate'] as num?)?.toDouble() ?? 0.0,
        gstPercent: (json['gstPercent'] as num?)?.toDouble() ?? 0.0,
        liveStockUnits: (json['liveStockUnits'] as num?)?.toDouble() ?? 0.0,
        minimumCases: (json['minimumCases'] as num?)?.toInt() ?? 0,
      );
}

/// Auto-generated Purchase Order raised when live stock falls below the
/// office-set minimum (in cases) for a product/variant of a firm.
class PurchaseOrderModel {
  final String id;
  final String poNumber;
  final String firm;
  final DateTime poDate;
  final DateTime? expectedDate;
  final String status; // 'open' | 'cancelled'
  final List<PurchaseOrderItem> items;
  final String? notes;
  final String createdBy;
  final DateTime createdAt;

  PurchaseOrderModel({
    required this.id,
    required this.poNumber,
    required this.firm,
    required this.poDate,
    this.expectedDate,
    this.status = 'open',
    required this.items,
    this.notes,
    this.createdBy = 'Office Staff',
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  bool get isCancelled => status == 'cancelled';

  int get totalCases => items.fold(0, (s, i) => s + i.orderCases);

  int get totalUnits => items.fold(0, (s, i) => s + i.totalUnits);

  double get taxableTotal =>
      items.fold(0.0, (s, i) => s + i.taxableAmount);

  double get gstTotal => items.fold(0.0, (s, i) => s + i.gstAmount);

  double get grandTotal => taxableTotal + gstTotal;

  String get dateLabel => DateFormat('dd-MMM-yy').format(poDate);

  Set<String> get companies =>
      items.map((i) => i.company).where((c) => c.trim().isNotEmpty).toSet();

  PurchaseOrderModel copyWith({
    String? id,
    String? poNumber,
    String? firm,
    DateTime? poDate,
    DateTime? expectedDate,
    String? status,
    List<PurchaseOrderItem>? items,
    String? notes,
    String? createdBy,
    DateTime? createdAt,
  }) =>
      PurchaseOrderModel(
        id: id ?? this.id,
        poNumber: poNumber ?? this.poNumber,
        firm: firm ?? this.firm,
        poDate: poDate ?? this.poDate,
        expectedDate: expectedDate ?? this.expectedDate,
        status: status ?? this.status,
        items: items ?? this.items,
        notes: notes ?? this.notes,
        createdBy: createdBy ?? this.createdBy,
        createdAt: createdAt ?? this.createdAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'poNumber': poNumber,
        'firm': firm,
        'poDate': poDate.toIso8601String(),
        'expectedDate': expectedDate?.toIso8601String(),
        'status': status,
        'items': items.map((i) => i.toJson()).toList(),
        'notes': notes,
        'createdBy': createdBy,
        'createdAt': createdAt.toIso8601String(),
      };

  factory PurchaseOrderModel.fromJson(Map<String, dynamic> json) =>
      PurchaseOrderModel(
        id: json['id'] as String? ?? '',
        poNumber: json['poNumber'] as String? ?? '',
        firm: json['firm'] as String? ?? 'Purva Enterprises',
        poDate: DateTime.tryParse(json['poDate'] as String? ?? '') ??
            DateTime.now(),
        expectedDate: json['expectedDate'] != null
            ? DateTime.tryParse(json['expectedDate'] as String)
            : null,
        status: json['status'] as String? ?? 'open',
        items: (json['items'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => PurchaseOrderItem.fromJson(
                  Map<String, dynamic>.from(e),
                ))
            .toList(),
        notes: json['notes'] as String?,
        createdBy: json['createdBy'] as String? ?? 'Office Staff',
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
            DateTime.now(),
      );
}
