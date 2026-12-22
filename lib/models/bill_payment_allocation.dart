/// Immutable bill-level breakdown of one receipt. Amounts are validated in
/// integer paise before the provider commits the payment.
class BillPaymentAllocation {
  final String pendingBillId;
  final String billNumber;
  final String? businessName;
  final double billAmount;
  final double amount;
  final double balanceRemaining;
  final DateTime billDate;

  const BillPaymentAllocation({
    required this.pendingBillId,
    required this.billNumber,
    this.businessName,
    required this.billAmount,
    required this.amount,
    required this.balanceRemaining,
    required this.billDate,
  });

  Map<String, dynamic> toJson() => {
    'pendingBillId': pendingBillId,
    'billNumber': billNumber,
    if (businessName != null) 'businessName': businessName,
    'billAmount': billAmount,
    'amount': amount,
    'balanceRemaining': balanceRemaining,
    'billDate': billDate.toIso8601String(),
  };

  factory BillPaymentAllocation.fromJson(Map<String, dynamic> json) =>
      BillPaymentAllocation(
        pendingBillId: json['pendingBillId'] as String,
        billNumber: json['billNumber'] as String,
        businessName: json['businessName'] as String?,
        billAmount: (json['billAmount'] as num).toDouble(),
        amount: (json['amount'] as num).toDouble(),
        balanceRemaining: (json['balanceRemaining'] as num).toDouble(),
        billDate: DateTime.parse(json['billDate'] as String),
      );
}
