import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/erp_billing_models.dart';
import '../services/previous_discount_service.dart';
import '../utils/currency_formatter.dart';

class PreviousDiscountButton extends StatelessWidget {
  final List<SalesBillModel> bills;
  final String? shopId;
  final String firm;
  final BillingType billingType;
  final DateTime billDate;
  final String? excludeId;
  const PreviousDiscountButton({
    super.key,
    required this.bills,
    required this.shopId,
    required this.firm,
    required this.billingType,
    required this.billDate,
    this.excludeId,
  });

  @override
  Widget build(BuildContext context) => TextButton(
    key: const ValueKey('previous_discount_button'),
    onPressed: shopId == null || shopId!.isEmpty
        ? null
        : () {
            final bill = previousDiscountBill(
              bills,
              shopId: shopId!,
              firm: firm,
              billingType: billingType,
              billDate: billDate,
              excludeId: excludeId,
            );
            showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Previous discount'),
                content: SizedBox(
                  width: 560,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (bill == null)
                          const Text(
                            'No previous invoice for this customer in this firm and billing type.',
                          )
                        else ...[
                          Text(
                            '${bill.shopName}\n${bill.billNumber} • ${DateFormat('dd MMM yyyy').format(bill.billDate)} • ${bill.firm}',
                          ),
                          const SizedBox(height: 12),
                          if (!bill.items.any((i) => i.discountPercent > 0))
                            const Text(
                              'No discount was given on the last invoice.',
                            )
                          else ...[
                            for (final item in bill.items.where(
                              (i) => i.discountPercent > 0,
                            ))
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(item.productName),
                                subtitle: Text(
                                  '${item.totalUnits} ${item.unit}',
                                ),
                                trailing: Text(
                                  '${item.discountPercent.toStringAsFixed(2)}%\n${CurrencyFormatter.format(item.discountAmount)}',
                                ),
                              ),
                            Text(
                              'Total item discount: ${CurrencyFormatter.format(bill.items.fold<double>(0, (v, i) => v + i.discountAmount))}',
                            ),
                          ],
                        ],
                        const SizedBox(height: 12),
                        const Text(
                          'For reference only. Enter this invoice’s discount yourself.',
                        ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Close'),
                  ),
                ],
              ),
            );
          },
    style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
    child: const Text('Prev disc', style: TextStyle(fontSize: 11)),
  );
}
