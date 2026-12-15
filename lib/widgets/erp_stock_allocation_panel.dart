import 'package:flutter/material.dart';

import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../services/order_catalog_service.dart';
import 'erp_order_billing_sheet_dialog.dart';

/// Laptop Stock Shortage & Multi-Shop Allocation Dialog:
/// Delegates to the unified 2-view SFA Auto Order Billing & Load Sheet desktop
/// grid ([ErpOrderBillingSheetDialog]) starting on View 2 (`Products` / Stock
/// Allocation & Outlet Breakdown), with one-click switching to View 1 (`Outlets`),
/// Company filters, inline godown stock edits, `Remove Zero Stock`, `Auto Split
/// Pro-Rata`, `Save & Generate Load Sheet (PDF)`, and batch billing conversion.
class ErpStockAllocationDialog {
  static Future<List<SalesBillModel>?> show(
    BuildContext context, {
    required List<SalesOrderModel> orders,
  }) async {
    final firmName = orders.isNotEmpty
        ? orders.first.firm
        : OrderCatalogService.purva;
    final res = await ErpOrderBillingSheetDialog.show(
      context,
      firmName: firmName,
      orders: orders,
      initialStep: 1,
      stockAllocationMode: true,
      titleOverride:
          'SFA Stock Allocation & Batch Billing (${orders.length} Orders)  •  ${firmName.toUpperCase()}',
    );
    if (res == null || res.generatedBills.isEmpty) return null;
    return res.generatedBills;
  }
}
