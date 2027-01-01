import '../models/erp_billing_models.dart';
import 'order_catalog_service.dart';

/// Compares per-piece prices excluding GST, after item discounts. A voucher
/// keeps its own tax/printed values; it must never rewrite selling masters.
class PurchasePriceGuard {
  static const suddenChangePercent = 20.0;

  static List<String> review(Iterable<ErpBillLineItem> items) {
    final warnings = <String>{};
    for (final item in items) {
      if (item.totalUnits <= 0) continue;
      final price = OrderCatalogService.getLivePricing(
        item.productId,
        variantLabel: item.variantLabel,
        batchId: item.batchId,
        batchNo: item.batchNo,
      );
      final name = [
        item.productName,
        if (item.variantLabel?.isNotEmpty == true) item.variantLabel!,
      ].join(' • ');
      final cost = item.taxableAmount / item.totalUnits;
      if (!cost.isFinite || cost < 0) continue;
      if (price.purchaseRate > 0 && item.rate > 0) {
        final percent =
            (item.rate - price.purchaseRate) / price.purchaseRate * 100;
        if (percent.abs() + 0.000001 >= suddenChangePercent) {
          warnings.add(
            '$name: Purchase rate changed ${percent.abs().toStringAsFixed(1)}% ${percent >= 0 ? "up" : "down"}, from ₹${price.purchaseRate.toStringAsFixed(2)} to ₹${item.rate.toStringAsFixed(2)} per PCS before discount. Check the bill rate, pack size and discount.',
          );
        }
      }
      if (price.rate > 0 && price.rate + 0.005 < cost) {
        warnings.add(
          '$name: Sale rate ₹${price.rate.toStringAsFixed(2)} is below purchase cost ₹${cost.toStringAsFixed(2)} by ₹${(cost - price.rate).toStringAsFixed(2)} per PCS. Review the selling price in Products.',
        );
      } else if (price.rate <= 0 && cost > 0) {
        warnings.add(
          '$name: No sale rate is set. Purchase cost is ₹${cost.toStringAsFixed(2)} per PCS. Set the sale rate in Products before billing.',
        );
      }
      if (item.mrp > 0 &&
          price.mrp > 0 &&
          (item.mrp - price.mrp).abs() > 0.005) {
        warnings.add(
          '$name: Bill MRP ₹${item.mrp.toStringAsFixed(2)} differs from system MRP ₹${price.mrp.toStringAsFixed(2)}. System MRP was kept. Check the selected product and pack.',
        );
      }
    }
    return warnings.toList();
  }
}
