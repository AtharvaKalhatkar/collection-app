import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../models/collection_model.dart';
import '../models/pending_bill_model.dart';
import '../providers/collection_provider.dart';
import '../utils/currency_formatter.dart';
import '../widgets/cash_counter_card.dart';
import 'collection_details_dialog.dart';

/// A single receipt covering explicitly selected bills of one firm and outlet.
class MultiBillPaymentScreen extends StatefulWidget {
  final String? initialBusiness;
  final String? initialShopId;
  final String? initialBillId;
  const MultiBillPaymentScreen({
    super.key,
    this.initialBusiness,
    this.initialShopId,
    this.initialBillId,
  });

  @override
  State<MultiBillPaymentScreen> createState() => _MultiBillPaymentScreenState();
}

class _MultiBillPaymentScreenState extends State<MultiBillPaymentScreen> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _cheque = TextEditingController();
  final _bank = TextEditingController();
  final _reference = TextEditingController();
  final _note = TextEditingController();
  final _allocations = <String, TextEditingController>{};
  late final Map<int, TextEditingController> _cashCounts;
  final _receiptId = const Uuid().v4();
  String _firm = 'Purva Enterprises';
  String? _shopId;
  PaymentMode _mode = PaymentMode.cash;
  DateTime _date = DateTime.now();
  DateTime? _chequeDate;
  bool _saving = false;
  bool _saved = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cashCounts = {
      for (final d in kCashDenominations) d: TextEditingController(),
    };
    _firm = widget.initialBusiness ?? _firm;
    _shopId = widget.initialShopId;
    final bill = context.read<CollectionProvider>().getPendingBillById(
      widget.initialBillId ?? '',
    );
    if (bill != null && !bill.isPaid) {
      _firm = bill.businessName;
      _shopId = bill.shopId;
      _allocations[bill.id] = TextEditingController(
        text: bill.balanceDue.toStringAsFixed(2),
      );
      _amount.text = bill.balanceDue.toStringAsFixed(2);
    }
  }

  @override
  void dispose() {
    for (final c in [
      _amount,
      _cheque,
      _bank,
      _reference,
      _note,
      ..._allocations.values,
      ..._cashCounts.values,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  double _value(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;
  double get _allocated => _allocations.values.fold(0, (s, c) => s + _value(c));

  void _clearSelection() {
    for (final c in _allocations.values) {
      c.dispose();
    }
    _allocations.clear();
    _amount.clear();
    for (final c in _cashCounts.values) {
      c.clear();
    }
    _error = null;
  }

  List<PendingBillModel> _bills(CollectionProvider provider) =>
      provider.allPendingBills
          .where(
            (b) =>
                b.businessName == _firm &&
                b.shopId == _shopId &&
                !b.isPaid &&
                b.status != 'cancelled',
          )
          .toList()
        ..sort((a, b) {
          final byDate = a.invoiceDate.compareTo(b.invoiceDate);
          return byDate != 0 ? byDate : a.billNumber.compareTo(b.billNumber);
        });

  void _autoAllocate(List<PendingBillModel> bills) {
    final value = _value(_amount);
    var remaining = value.isFinite && value > 0 ? (value * 100).round() : 0;
    for (final b in bills) {
      final controller = _allocations[b.id];
      if (controller == null) continue;
      final due = (b.balanceDue * 100).round();
      final applied = remaining < due ? remaining : due;
      controller.text = (applied / 100).toStringAsFixed(2);
      remaining -= applied;
    }
    setState(() => _error = null);
  }

  String? _moneyError(String? text) {
    final value = double.tryParse(text?.trim() ?? '');
    if (value == null || !value.isFinite || value <= 0)
      return 'Enter an amount greater than zero';
    if ((value * 100 - (value * 100).round()).abs() > 0.0001)
      return 'Use at most two decimals';
    return null;
  }

  Future<void> _save() async {
    if (_saving || _saved || !_form.currentState!.validate()) return;
    if (_allocations.isEmpty) {
      setState(() => _error = 'Select at least one bill.');
      return;
    }
    if ((_allocated * 100).round() != (_value(_amount) * 100).round()) {
      setState(
        () => _error = 'Allocated amounts must equal the total received.',
      );
      return;
    }
    if (_mode == PaymentMode.cheque && _chequeDate == null) {
      setState(() => _error = 'Select the cheque date.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final receipt = await context
          .read<CollectionProvider>()
          .recordPaymentForBills(
            allocations: {
              for (final e in _allocations.entries) e.key: _value(e.value),
            },
            amount: _value(_amount),
            paymentMode: _mode,
            collectionDate: _date,
            receiptId: _receiptId,
            chequeNumber: _cheque.text,
            bankName: _bank.text,
            referenceNumber: _reference.text,
            chequeDate: _chequeDate,
            remarks: _note.text,
            cashDenominations: _mode == PaymentMode.cash
                ? extractCashDenominationCounts(_cashCounts)
                : null,
          );
      if (!mounted) return;
      setState(() { _saving = false; _saved = true; });
      await showDialog<void>(
        context: context,
        builder: (_) => CollectionDetailsDialog(collection: receipt),
      );
      if (mounted) Navigator.pop(context, receipt);
    } catch (e) {
      if (mounted)
        setState(() {
          _saving = false;
          _error = e.toString().replaceFirst(
            RegExp(r'^(Bad state: |Invalid argument\(s\): )'),
            '',
          );
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final openBills = provider.allPendingBills
        .where((b) => !b.isPaid && b.status != 'cancelled')
        .toList();
    final firms = {
      'Purva Enterprises',
      'Manas Sales',
      _firm,
      ...openBills.map((b) => b.businessName),
    }.toList();
    final shops = <String, String>{
      for (final b in openBills.where((b) => b.businessName == _firm))
        b.shopId: b.shopName,
    };
    final bills = _bills(provider);
    final shopOptions = shops.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    return Scaffold(
      appBar: AppBar(title: const Text('Pay multiple bills')),
      body: AbsorbPointer(
        absorbing: _saving || _saved,
        child: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                'One payment • One receipt',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              const Text(
                'Select bills from one outlet. Enter the payment total, then adjust each bill amount if needed.',
              ),
              const SizedBox(height: 18),
              DropdownButtonFormField<String>(
                key: ValueKey('multi_firm_$_firm'),
                initialValue: _firm,
                decoration: const InputDecoration(
                  labelText: 'Firm',
                  border: OutlineInputBorder(),
                ),
                items: firms
                    .map((f) => DropdownMenuItem(value: f, child: Text(f)))
                    .toList(),
                onChanged: (v) => setState(() {
                  _clearSelection();
                  _firm = v!;
                  _shopId = null;
                }),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: ValueKey('multi_shop_${_firm}_$_shopId'),
                initialValue: shops.containsKey(_shopId) ? _shopId : null,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Outlet',
                  border: OutlineInputBorder(),
                ),
                items: shopOptions
                    .map(
                      (e) => DropdownMenuItem(
                        value: e.key,
                        child: Text(e.value, overflow: TextOverflow.ellipsis),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setState(() {
                  _clearSelection();
                  _shopId = v;
                }),
                validator: (v) => v == null ? 'Select an outlet' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('multi_payment_total'),
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Total received',
                  prefixText: '₹ ',
                  border: OutlineInputBorder(),
                ),
                validator: _moneyError,
                onChanged: (_) {
                  for (final c in _cashCounts.values) {
                    c.clear();
                  }
                  _autoAllocate(bills);
                },
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${_allocations.length} bills selected',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  TextButton(
                    onPressed: () => _autoAllocate(bills),
                    child: const Text('Allocate oldest first'),
                  ),
                ],
              ),
              if (bills.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Text('Choose an outlet with pending bills.'),
                ),
              for (final bill in bills)
                Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        CheckboxListTile(
                          key: ValueKey('select_bill_${bill.id}'),
                          contentPadding: EdgeInsets.zero,
                          value: _allocations.containsKey(bill.id),
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text('Bill ${bill.billNumber}'),
                          subtitle: Text(
                            '${DateFormat('dd MMM yyyy').format(bill.invoiceDate)} • Due ${CurrencyFormatter.format(bill.balanceDue)}',
                          ),
                          onChanged: (selected) {
                            setState(() {
                              if (selected == true) {
                                _allocations[bill.id] = TextEditingController(
                                  text: '0.00',
                                );
                              } else {
                                _allocations.remove(bill.id)?.dispose();
                              }
                            });
                            _autoAllocate(bills);
                          },
                        ),
                        if (_allocations.containsKey(bill.id)) ...[
                          TextFormField(
                            key: ValueKey('allocate_bill_${bill.id}'),
                            controller: _allocations[bill.id],
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Apply to this bill',
                              prefixText: '₹ ',
                              border: OutlineInputBorder(),
                            ),
                            validator: (text) {
                              final error = _moneyError(text);
                              if (error != null) return error;
                              return (double.parse(text!) * 100).round() >
                                      (bill.balanceDue * 100).round()
                                  ? 'Cannot exceed this bill’s due'
                                  : null;
                            },
                            onChanged: (_) => setState(() => _error = null),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Remaining: ${CurrencyFormatter.format((bill.balanceDue - _value(_allocations[bill.id]!)).clamp(0.0, double.infinity))}',
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              Text(
                'Allocated: ${CurrencyFormatter.format(_allocated)} / ${CurrencyFormatter.format(_value(_amount))}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: PaymentMode.values
                    .map(
                      (m) => ChoiceChip(
                        key: ValueKey('multi_mode_${m.name}'),
                        label: Text(m.label),
                        selected: _mode == m,
                        onSelected: (_) => setState(() {
                          _mode = m;
                          _error = null;
                        }),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 12),
              if (_mode == PaymentMode.cash)
                ExpansionTile(
                  title: const Text('Cash counter (optional)'),
                  children: [CashCounterCard(
                    controllers: _cashCounts, cashAmount: _value(_amount),
                    onChanged: () {
                      _amount.text = sumCashDenominations(extractCashDenominationCounts(_cashCounts)).toStringAsFixed(2);
                      _autoAllocate(bills);
                    },
                  )],
                ),
              if (_mode != PaymentMode.cash)
                TextFormField(
                  key: const ValueKey('multi_bank'),
                  controller: _bank,
                  decoration: InputDecoration(
                    labelText: _mode == PaymentMode.cheque
                        ? 'Cheque bank'
                        : 'Bank (optional)',
                    border: const OutlineInputBorder(),
                  ),
                  validator: (v) =>
                      _mode == PaymentMode.cheque && (v?.trim().isEmpty ?? true)
                      ? 'Enter the cheque bank'
                      : null,
                ),
              if (_mode == PaymentMode.cheque) ...[
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('multi_cheque_number'),
                  controller: _cheque,
                  decoration: const InputDecoration(
                    labelText: 'Cheque number',
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) => v?.trim().isEmpty ?? true
                      ? 'Enter the cheque number'
                      : null,
                ),
                TextButton.icon(
                  icon: const Icon(Icons.calendar_month),
                  label: Text(
                    _chequeDate == null
                        ? 'Select cheque date'
                        : 'Cheque: ${DateFormat('dd MMM yyyy').format(_chequeDate!)}',
                  ),
                  onPressed: () async {
                    final date = await showDatePicker(
                      context: context,
                      initialDate: _chequeDate ?? DateTime.now(),
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2100),
                    );
                    if (date != null && mounted)
                      setState(() => _chequeDate = date);
                  },
                ),
                const Text(
                  'One cheque for the full payment. The receipt stays awaiting clearance; a bounced cheque restores every bill balance.',
                ),
              ],
              if (_mode == PaymentMode.upi ||
                  _mode == PaymentMode.netBanking) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: _reference,
                  decoration: const InputDecoration(
                    labelText: 'UTR / transaction reference (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              TextButton.icon(
                icon: const Icon(Icons.calendar_today),
                label: Text(
                  'Payment date: ${DateFormat('dd MMM yyyy').format(_date)}',
                ),
                onPressed: () async {
                  final date = await showDatePicker(
                    context: context,
                    initialDate: _date,
                    firstDate: DateTime(2020),
                    lastDate: DateTime.now(),
                  );
                  if (date != null && mounted) setState(() => _date = date);
                },
              ),
              TextFormField(
                controller: _note,
                decoration: const InputDecoration(
                  labelText: 'Note (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    _error!,
                    key: const ValueKey('multi_payment_error'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const ValueKey('multi_payment_save'),
                onPressed: _saving || _saved ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check_circle_outline),
                label: Text(_saving ? 'Saving payment…' : _saved ? 'Payment saved' : 'Save one payment'),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}
