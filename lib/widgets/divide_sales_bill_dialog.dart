import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'billing_type_dropdown.dart';

import '../models/erp_billing_models.dart';
import '../providers/collection_provider.dart';
import '../utils/currency_formatter.dart';

/// Dialog that lets the operator tick companies or individual product lines in an existing
/// [SalesBillModel] and split those items into a brand-new Sales Bill with a fresh
/// invoice number while updating the original bill without distorting stock.
class DivideSalesBillDialog extends StatefulWidget {
  final SalesBillModel bill;

  const DivideSalesBillDialog({super.key, required this.bill});

  static Future<({SalesBillModel updatedOriginal, SalesBillModel createdNew})?>
  show(BuildContext context, {required SalesBillModel bill}) {
    return showDialog<
      ({SalesBillModel updatedOriginal, SalesBillModel createdNew})
    >(
      context: context,
      builder: (_) => DivideSalesBillDialog(bill: bill),
    );
  }

  @override
  State<DivideSalesBillDialog> createState() => _DivideSalesBillDialogState();
}

class _DivideSalesBillDialogState extends State<DivideSalesBillDialog> {
  final Set<int> _selectedLines = {};
  final Set<String> _expandedCompanies = {};
  late final TextEditingController _invCtrl;
  bool _saving = false;
  String? _error;
  late BillingType _billingType;

  late final Map<String, List<int>> _byCompany;

  @override
  void initState() {
    super.initState();
    _billingType = widget.bill.billingType;
    _byCompany = <String, List<int>>{};
    for (var i = 0; i < widget.bill.items.length; i++) {
      final it = widget.bill.items[i];
      final comp = it.company.trim().isEmpty ? 'Other' : it.company.trim();
      _byCompany.putIfAbsent(comp, () => []).add(i);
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
        _selectedLines.isNotEmpty &&
        _selectedLines.length < widget.bill.items.length &&
        _invCtrl.text.trim().isNotEmpty;

    final movingItems = [
      for (var i = 0; i < widget.bill.items.length; i++)
        if (_selectedLines.contains(i)) widget.bill.items[i],
    ];
    final stayingItems = [
      for (var i = 0; i < widget.bill.items.length; i++)
        if (!_selectedLines.contains(i)) widget.bill.items[i],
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
                'Select a company or expand it to choose individual products. Selected products move to a new bill; the remaining products stay here.',
                style: TextStyle(fontSize: 12.5, color: Color(0xFF334155)),
              ),
              const SizedBox(height: 10),
              if (widget.bill.items.length <= 1)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFFCD34D)),
                  ),
                  child: Text(
                    'At least two product lines are needed to divide a bill.',
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF92400E),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ...companies.map((comp) {
                final indices = _byCompany[comp]!;
                final items = indices.map((i) => widget.bill.items[i]).toList();
                final units = items.fold<int>(0, (s, i) => s + i.totalUnits);
                final amt = _groupTotal(items);
                final selectedCount = indices
                    .where(_selectedLines.contains)
                    .length;
                final bool? checked = selectedCount == 0
                    ? false
                    : selectedCount == indices.length
                    ? true
                    : null;
                final expanded = _expandedCompanies.contains(comp);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Material(
                    color: checked != false
                        ? const Color(0xFFF0FDFA)
                        : const Color(0xFFF8FAFC),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                      side: BorderSide(
                        color: checked != false
                            ? const Color(0xFF0F766E)
                            : const Color(0xFFE2E8F0),
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        CheckboxListTile(
                          key: ValueKey('divide_bill_company_$comp'),
                          value: checked,
                          tristate: true,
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
                          secondary: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                CurrencyFormatter.format(amt),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 13,
                                ),
                              ),
                              IconButton(
                                key: ValueKey('divide_bill_expand_$comp'),
                                tooltip: expanded
                                    ? 'Hide products'
                                    : 'Show products',
                                icon: Icon(
                                  expanded
                                      ? Icons.expand_less
                                      : Icons.expand_more,
                                ),
                                onPressed: _saving
                                    ? null
                                    : () => setState(() {
                                        if (expanded) {
                                          _expandedCompanies.remove(comp);
                                        } else {
                                          _expandedCompanies.add(comp);
                                        }
                                      }),
                              ),
                            ],
                          ),
                          onChanged: _saving
                              ? null
                              : (_) {
                                  setState(() {
                                    _error = null;
                                    if (checked != true) {
                                      _selectedLines.addAll(indices);
                                    } else {
                                      _selectedLines.removeAll(indices);
                                    }
                                  });
                                },
                        ),
                        if (expanded)
                          ...indices.map((index) {
                            final item = widget.bill.items[index];
                            return Padding(
                              padding: const EdgeInsets.only(left: 16),
                              child: CheckboxListTile(
                                key: ValueKey('divide_bill_line_$index'),
                                value: _selectedLines.contains(index),
                                dense: true,
                                controlAffinity:
                                    ListTileControlAffinity.leading,
                                title: Text(
                                  item.displayNameWithBatch,
                                  style: const TextStyle(fontSize: 12),
                                ),
                                subtitle: Text(
                                  '${item.totalUnits} ${item.unit}',
                                ),
                                secondary: Text(
                                  CurrencyFormatter.format(item.lineTotal),
                                ),
                                onChanged: _saving
                                    ? null
                                    : (selected) => setState(() {
                                        _error = null;
                                        if (selected == true) {
                                          _selectedLines.add(index);
                                        } else {
                                          _selectedLines.remove(index);
                                        }
                                      }),
                              ),
                            );
                          }),
                      ],
                    ),
                  ),
                );
              }),
              const SizedBox(height: 10),
              TextField(
                key: const ValueKey('divide_bill_new_invoice_field'),
                readOnly: true,
                controller: _invCtrl,
                enabled: !_saving,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'New Bill Invoice No · Auto',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              BillingTypeDropdown(
                key: const ValueKey('divide_bill_billing_type'),
                value: _billingType,
                onChanged: _saving ? null : (type) => setState(() => _billingType = type!),
              ),
              if (widget.bill.items.length > 1) ...[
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
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _error!,
                    key: const ValueKey('divide_bill_error'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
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
                  setState(() {
                    _saving = true;
                    _error = null;
                  });
                  try {
                    final result = await provider.divideSalesBillByItems(
                      originalBill: widget.bill,
                      lineIndicesToSplit: _selectedLines,
                      newInvoiceNumber: _invCtrl.text.trim(),
                      newBillingType: _billingType,
                    );
                    if (context.mounted) Navigator.pop(context, result);
                  } catch (error) {
                    if (mounted) {
                      setState(
                        () => _error = error.toString().replaceFirst(
                          RegExp(r'^(Bad state|Invalid argument\(s\)?):\s*'),
                          '',
                        ),
                      );
                    }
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
