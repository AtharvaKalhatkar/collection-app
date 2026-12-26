import 'billing_type.dart';

/// Persistent record of an outlet's pre-existing Advance balance
/// automatically deducted against a subsequent bill.
class OutletAdvanceDeduction {
  final BillingType billingType;
  final String id;
  final String firm;
  final String shopId;
  final String shopName;
  final String pendingBillId;
  final String billNumber;
  final double amount;
  final DateTime createdAt;
  final bool isCancelled;

  const OutletAdvanceDeduction({
    this.billingType = BillingType.withGst,
    required this.id,
    required this.firm,
    required this.shopId,
    required this.shopName,
    required this.pendingBillId,
    required this.billNumber,
    required this.amount,
    required this.createdAt,
    this.isCancelled = false,
  });

  OutletAdvanceDeduction copyWith({
    BillingType? billingType,
    String? id,
    String? firm,
    String? shopId,
    String? shopName,
    String? pendingBillId,
    String? billNumber,
    double? amount,
    DateTime? createdAt,
    bool? isCancelled,
  }) => OutletAdvanceDeduction(
    billingType: billingType ?? this.billingType,
    id: id ?? this.id,
    firm: firm ?? this.firm,
    shopId: shopId ?? this.shopId,
    shopName: shopName ?? this.shopName,
    pendingBillId: pendingBillId ?? this.pendingBillId,
    billNumber: billNumber ?? this.billNumber,
    amount: amount ?? this.amount,
    createdAt: createdAt ?? this.createdAt,
    isCancelled: isCancelled ?? this.isCancelled,
  );

  Map<String, dynamic> toJson() => {
    'billingType': billingType.name,
    'id': id,
    'firm': firm,
    'shopId': shopId,
    'shopName': shopName,
    'pendingBillId': pendingBillId,
    'billNumber': billNumber,
    'amount': amount,
    'createdAt': createdAt.toIso8601String(),
    if (isCancelled) 'isCancelled': true,
  };

  factory OutletAdvanceDeduction.fromJson(Map<String, dynamic> json) =>
      OutletAdvanceDeduction(
        billingType: BillingType.fromJson(json['billingType']),
        id: json['id'] as String? ?? '',
        firm: json['firm'] as String? ?? 'Purva Enterprises',
        shopId: json['shopId'] as String? ?? '',
        shopName: json['shopName'] as String? ?? '',
        pendingBillId: json['pendingBillId'] as String? ?? '',
        billNumber: json['billNumber'] as String? ?? '',
        amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
        createdAt:
            DateTime.tryParse(json['createdAt'] as String? ?? '') ??
            DateTime.now(),
        isCancelled: json['isCancelled'] as bool? ?? false,
      );
}
