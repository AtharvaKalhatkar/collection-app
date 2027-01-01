import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/collection_provider.dart';

import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import 'erp_sales_invoice_builder.dart';

class ErpSalesInvoiceEditorDialog extends StatelessWidget {
  final SalesOrderModel? sourceOrder;
  final SalesBillModel? existingBill;
  final Map<String, int>? initialAllocatedUnits;

  const ErpSalesInvoiceEditorDialog({
    super.key,
    this.sourceOrder,
    this.existingBill,
    this.initialAllocatedUnits,
  });

  static Future<SalesBillModel?> show(
    BuildContext context, {
    SalesOrderModel? sourceOrder,
    SalesBillModel? existingBill,
    Map<String, int>? initialAllocatedUnits,
  }) {
    if (existingBill != null && !context.read<CollectionProvider>().canChangeSalesBill(existingBill)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Office confirmed this delivery. Only Super Admin can edit this bill.')));
      return Future.value(null);
    }
    return showDialog<SalesBillModel>(
      context: context,
      builder: (_) => ErpSalesInvoiceEditorDialog(
        sourceOrder: sourceOrder,
        existingBill: existingBill,
        initialAllocatedUnits: initialAllocatedUnits,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.sizeOf(context);
    return Dialog(
      insetPadding: EdgeInsets.symmetric(
        horizontal: media.width >= 900 ? 24 : 8,
        vertical: media.height >= 700 ? 20 : 8,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: media.width >= 1400
              ? math.min(media.width - 48, 1520)
              : 1220,
          maxHeight: media.height * 0.92,
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: ErpSalesInvoiceBuilder(
            sourceOrder: sourceOrder,
            existingBill: existingBill,
            initialAllocatedUnits: initialAllocatedUnits,
            onClose: () => Navigator.pop(context),
            onBillSaved: (savedBill) => Navigator.pop(context, savedBill),
          ),
        ),
      ),
    );
  }
}
