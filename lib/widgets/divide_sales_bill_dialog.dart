import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/erp_billing_models.dart';
import '../providers/collection_provider.dart';
import '../utils/currency_formatter.dart';

/// Dialog that lets the operator tick one or more companies inside an existing
/// [SalesBillModel] and split those items into a brand-new Sales Bill with a fresh
/// invoice number while updating the original bill without distorting stock.
class DivideSalesBillDialog extends StatefulWidget {
  final SalesBillModel bill;

  const DivideSalesBillDialog({
    super.key,
    required this.bill,
  });

  static Future<({SalesBillModel updatedOriginal, SalesBillModel createdNew})?>
      show(
    BuildContext context, {
    required SalesBillModel bill,
  }) {
    return showDialog<
        ({SalesBillModel updatedOriginal, SalesBillModel createdNew})>(
      context: context,
      builder: (_) => DivideSalesBillDialog(bill: bill),
    );
  }

  @override
  State<DivideSalesBillDialog> createState() => _DivideSalesBillDialogState();
}

class _DivideSalesBillDialogState extends State<DivideSalesBillDialog> {
  final Set<String> _selectedCompanies = {};
  late final TextEditingController _invCtrl;
  bool _saving = false;

  late final Map<String, List<ErpBillLineItem>> _byCompany;

  @override
  void initState() {
    super.initState();
    _byCompany = <String, List<ErpBillLineItem>>{};
    for (final it in widget.bill.items) {
      final comp = it.company.trim().isEmpty ? 'Other' : it.company.trim();
      _byCompany.putIfAbsent(comp, () => []).add(it);
    }
    final provider = context.read<CollectionProvider>();
    _invCtrl = TextEditingController(
      text: provider.generateNextSalesInvoiceNumber(widget.bill.firm),
    );
  }

  @override
  void dispose() {
    _invCtrl.dispose();
    super.dispose();
  }

  double _groupTotal(List<ErpBillLineItem> items) =>
      items.fold<double>(0.0, (s, i) => s + i.lineTotal);

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final companies = _byCompany.keys.toList()..sort();
    final canSplit =
        companies.length > 1 &&
        _selectedCompanies.isNotEmpty &&
        _selectedCompanies.length < companies.length &&
        _invCtrl.text.trim().isNotEmpty;

    final movingItems = [
      for (final entry in _byCompany.entries)
        if (_selectedCompanies.contains(entry.key)) ...entry.value,
    ];
    final stayingItems = [
      for (final entry in _byCompany.entries)
        if (!_selectedCompanies.contains(entry.key)) ...entry.value,
    ];

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.call_split_rounded, color: Color(0xFF0F766E)),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Divide Bill #${widget.bill.billNumber}',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                Text(
                  provider.formatBillingDisplay(widget.bill.shopName),
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF64748B),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Tick company items to move into a separate New Bill (e.g. Cadbury). The original bill stays updated cleanly without changing stock:',
                style: TextStyle(fontSize: 12.5, color: Color(0xFF334155)),
              ),
              const SizedBox(height: 10),
              if (companies.length <= 1)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFFCD34D)),
                  ),
                  child: Text(
                    'All items in #${widget.bill.billNumber} belong to a single company (${companies.firstOrNull ?? "N/A"}), so at least 2 companies are needed to divide.',
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF92400E),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                )
              else
                ...companies.map((comp) {
                  final items = _byCompany[comp]!;
                  final units = items.fold<int>(0, (s, i) => s + i.totalUnits);
                  final amt = _groupTotal(items);
                  final checked = _selectedCompanies.contains(comp);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Material(
                      color: checked
                          ? const Color(0xFFF0FDFA)
                          : const Color(0xFFF8FAFC),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                        side: BorderSide(
                          color: checked
                              ? const Color(0xFF0F766E)
                              : const Color(0xFFE2E8F0),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: CheckboxListTile(
                        key: ValueKey('divide_bill_company_$comp'),
                        value: checked,
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        activeColor: const Color(0xFF0F766E),
                        title: Text(
                          comp,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                          ),
                        ),
                        subtitle: Text(
                          '${items.length} items • $units UT',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        secondary: Text(
                          CurrencyFormatter.format(amt),
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 13,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        onChanged: (v) {
                          setState(() {
                            if (v == true) {
                              _selectedCompanies.add(comp);
                            } else {
                              _selectedCompanies.remove(comp);
                            }
                          });
                        },
                      ),
                    ),
                  );
                }),
              const SizedBox(height: 10),
              TextField(
                key: const ValueKey('divide_bill_new_invoice_field'),
                controller: _invCtrl,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'New Bill Invoice No *',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              if (companies.length > 1) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Staying in #${widget.bill.billNumber}: ${stayingItems.length} items (${CurrencyFormatter.format(_groupTotal(stayingItems))})',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF334155),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Moving to #${_invCtrl.text.trim()}: ${movingItems.length} items (${CurrencyFormatter.format(_groupTotal(movingItems))})',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F766E),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          key: const ValueKey('divide_bill_create_btn'),
          onPressed: (!canSplit || _saving)
              ? null
              : () async {
                  setState(() => _saving = true);
                  try {
                    final result = await provider.divideSalesBillByCompany(
                      originalBill: widget.bill,
                      companiesToSplit: _selectedCompanies,
                      newInvoiceNumber: _invCtrl.text.trim(),
                    );
                    if (context.mounted) Navigator.pop(context, result);
                  } finally {
                    if (mounted) setState(() => _saving = false);
                  }
                },
          icon: const Icon(Icons.call_split_rounded, size: 16),
          label: Text(_saving ? 'Creating...' : 'Create New Bill'),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF0F766E),
          ),
        ),
      ],
    );
  }
}
