import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';

/// Saved on the bill so an office scan is visible to the super admin after sync.
class PurchasePriceAlerts extends StatelessWidget {
  final bool compact;
  const PurchasePriceAlerts({super.key, this.compact = false});

  @override
  Widget build(BuildContext context) {
    if (context.watch<AuthProvider>().currentUser?.isSuperAdmin != true) {
      return const SizedBox.shrink();
    }
    final bills = context
        .watch<CollectionProvider>()
        .purchaseBills
        .where((b) => b.priceWarnings.isNotEmpty)
        .toList();
    if (bills.isEmpty) return const SizedBox.shrink();
    void showWarnings() => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Purchase price warnings'),
        content: SizedBox(
          width: 680,
          height: MediaQuery.sizeOf(ctx).height * .6,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'These checks were recorded when the bills were saved. '
                'MRP and sale rates were kept unchanged. Costs are per PCS, '
                'excluding GST and before bill-level discount. '
                'Sudden purchase-rate change: 20% or more before discount. Review the original bill and '
                'use Products to correct a selling price if needed.',
              ),
              const SizedBox(height: 12),
              Expanded(
                child: ListView.separated(
                  itemCount: bills.length,
                  separatorBuilder: (_, _) => const Divider(),
                  itemBuilder: (_, index) {
                    final b = bills[index];
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${b.firm} • #${b.billNumber}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        Text(
                          '${b.supplierName} • ${DateFormat('dd MMM yyyy').format(b.purchaseDate)} • ${b.createdBy}',
                        ),
                        ...b.priceWarnings.map(
                          (warning) => Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              warning,
                              style: const TextStyle(color: Color(0xFF9A3412)),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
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
    if (compact) {
      return IconButton(
        key: const ValueKey('purchase_price_alerts'),
        tooltip: 'Purchase price warnings (${bills.length} bills)',
        onPressed: showWarnings,
        icon: Badge(
          label: Text('${bills.length}'),
          child: const Icon(
            Icons.price_change_outlined,
            color: Color(0xFFEA580C),
          ),
        ),
      );
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        key: const ValueKey('purchase_price_alerts'),
        icon: const Icon(Icons.warning_amber_rounded, color: Color(0xFFEA580C)),
        label: Text(
          'Price warnings on ${bills.length} purchase bill(s) — Review',
        ),
        onPressed: showWarnings,
      ),
    );
  }
}
