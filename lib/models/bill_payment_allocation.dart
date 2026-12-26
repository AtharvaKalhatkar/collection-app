import 'billing_type.dart';

/// Immutable bill-level breakdown of one receipt. Amounts are validated in
/// integer paise before the provider commits the payment.
class BillPaymentAllocation {
  final String? journalId;
  final BillingType billingType;
  final String pendingBillId;
  final String billNumber;
  final String? businessName;
  final double billAmount;
  final double amount;
  final double discountAmount;
  final double balanceRemaining;
  final DateTime billDate;

  const BillPaymentAllocation({
    this.journalId,
    this.billingType = BillingType.withGst,
    required this.pendingBillId,
    required this.billNumber,
    this.businessName,
    required this.billAmount,
    required this.amount,
    this.discountAmount = 0.0,
    required this.balanceRemaining,
    required this.billDate,
  });

  Map<String, dynamic> toJson() => {
    if (journalId != null) 'journalId': journalId,
    'billingType': billingType.name,
    'pendingBillId': pendingBillId,
    'billNumber': billNumber,
    if (businessName != null) 'businessName': businessName,
    'billAmount': billAmount,
    'amount': amount,
    if (discountAmount > 0.0001) 'discountAmount': discountAmount,
    'balanceRemaining': balanceRemaining,
    'billDate': billDate.toIso8601String(),
  };

  factory BillPaymentAllocation.fromJson(Map<String, dynamic> json) =>
      BillPaymentAllocation(
        journalId: json['journalId'] as String?,
        billingType: BillingType.fromJson(json['billingType']),
        pendingBillId: json['pendingBillId'] as String,
        billNumber: json['billNumber'] as String,
        businessName: json['businessName'] as String?,
        billAmount: (json['billAmount'] as num).toDouble(),
        amount: (json['amount'] as num).toDouble(),
        discountAmount: (json['discountAmount'] as num?)?.toDouble() ?? 0.0,
        balanceRemaining: (json['balanceRemaining'] as num).toDouble(),
        billDate: DateTime.parse(json['billDate'] as String),
      );
}
