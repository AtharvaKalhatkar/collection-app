import '../models/erp_billing_models.dart';

/// Last actual invoice, including one where no discount was given.
SalesBillModel? previousDiscountBill(
  Iterable<SalesBillModel> bills, {
  required String shopId,
  required String firm,
  required BillingType billingType,
  required DateTime billDate,
  String? excludeId,
}) {
  final end = DateTime(billDate.year, billDate.month, billDate.day + 1);
  final matches =
      bills
          .where(
            (b) =>
                b.id != excludeId &&
                b.shopId == shopId &&
                b.firm.trim().toLowerCase() == firm.trim().toLowerCase() &&
                b.billingType == billingType &&
                b.status.toLowerCase() == 'billed' &&
                b.items.isNotEmpty &&
                b.billDate.isBefore(end),
          )
          .toList()
        ..sort(SalesBillModel.compareBySerialDesc);
  return matches.isEmpty ? null : matches.first;
}
