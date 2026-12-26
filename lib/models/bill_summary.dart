import 'collection_model.dart';

class BillSummary {
  final BillingType billingType;
  final String billNumber;
  final String shopId;
  final String shopName;
  final String? routeId;
  final String routeName;
  final String businessName;
  final double billTotal;
  final double totalCollected;
  final double discountAmount;
  final double advanceAmount;
  final List<CollectionModel> collections;
  final DateTime lastPaymentDate;
  final DateTime? deliveryDate;

  BillSummary({
    this.billingType = BillingType.withGst,
    required this.billNumber,
    required this.shopId,
    required this.shopName,
    this.routeId,
    required this.routeName,
    required this.businessName,
    required this.billTotal,
    required this.totalCollected,
    this.discountAmount = 0.0,
    this.advanceAmount = 0.0,
    required this.collections,
    required this.lastPaymentDate,
    this.deliveryDate,
  });

  double get balanceDue =>
      (billTotal - discountAmount - advanceAmount - totalCollected) > 0
      ? (billTotal - discountAmount - advanceAmount - totalCollected)
      : 0.0;

  DateTime get billDate =>
      collections.isNotEmpty ? collections.first.billDate : lastPaymentDate;

  DateTime get effectiveDeliveryDate => deliveryDate ?? billDate;

  /// Whole calendar days elapsed since [effectiveDeliveryDate] while due > 0.
  int dueDaysFromDelivery([DateTime? anchor]) {
    if (!isPending) return 0;
    final now = anchor ?? DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final deliv = effectiveDeliveryDate;
    final delivDay = DateTime(deliv.year, deliv.month, deliv.day);
    final days = today.difference(delivDay).inDays;
    return days < 0 ? 0 : days;
  }

  bool get isPaid => balanceDue <= 0.50;

  bool get isPending => !isPaid;

  double get settledAmount => totalCollected + discountAmount + advanceAmount;

  double get percentPaid => billTotal > 0
      ? ((settledAmount / billTotal) * 100).clamp(0.0, 100.0)
      : 100.0;
}
