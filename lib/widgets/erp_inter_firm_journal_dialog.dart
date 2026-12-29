import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import '../models/collection_model.dart';
import '../models/pending_bill_model.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../services/receipt_accounting_service.dart';
import '../services/tally_integration_service.dart';
import '../utils/payment_bank_options.dart';
import '../utils/currency_formatter.dart';
import '../utils/marathi_search_helper.dart';

class ErpInterFirmJournalDialog extends StatefulWidget {
  final String initialFirm;
  final int initialTab;
  const ErpInterFirmJournalDialog({
    super.key,
    this.initialFirm = OrderCatalogService.purva,
    this.initialTab = 1,
  });

  static Future<void> show(BuildContext context, {String? firm, int tab = 1}) =>
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => ErpInterFirmJournalDialog(
          initialFirm: firm ?? OrderCatalogService.purva,
          initialTab: tab,
        ),
      );

  @override
  State<ErpInterFirmJournalDialog> createState() =>
      _ErpInterFirmJournalDialogState();
}

class _ErpInterFirmJournalDialogState extends State<ErpInterFirmJournalDialog> {
  static const firms = [OrderCatalogService.purva, OrderCatalogService.manas];
  late String _firm;
  late int _tab;
  String? _shopId, _sourceId;
  String _query = '';
  String _bank = 'Union Bank';
  PaymentMode _mode = PaymentMode.upi;
  BillingType _billingType = BillingType.withGst;
  DateTime _date = DateTime.now(), _chequeDate = DateTime.now();
  final _amount = TextEditingController();
  final _reference = TextEditingController();
  final _narration = TextEditingController();
  final _cheque = TextEditingController();
  final Map<String, TextEditingController> _billAmounts = {};
  String _receiptId = const Uuid().v4(), _journalId = const Uuid().v4();
  bool _saving = false;
  String? _error;
  String? _ledger;
  String _voucherType = 'All';
  bool _allDates = true;

  @override
  void initState() {
    super.initState();
    _firm = firms.contains(widget.initialFirm)
        ? widget.initialFirm
        : firms.first;
    _tab = widget.initialTab;
    _bank = paymentBanksForFirm(_firm, _mode).first;
  }

  @override
  void dispose() {
    for (final c in [
      _amount,
      _reference,
      _narration,
      _cheque,
      ..._billAmounts.values,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _clearBills() {
    for (final c in _billAmounts.values) {
      c.dispose();
    }
    _billAmounts.clear();
    _error = null;
  }

  Map<String, double> get _allocations => {
    for (final e in _billAmounts.entries)
      e.key: double.tryParse(e.value.text) ?? double.nan,
  };
  double get _total =>
      _allocations.values.fold(0.0, (s, a) => s + (a.isFinite ? a : 0));
  String money(double value) => CurrencyFormatter.format(value);
  String dateText(DateTime date) => DateFormat('dd MMM yyyy').format(date);

  Future<void> _pickDate({bool cheque = false}) async {
    final d = await showDatePicker(
      context: context,
      initialDate: cheque ? _chequeDate : _date,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (d != null && mounted)
      setState(() {
        if (cheque) {
          _chequeDate = d;
        } else {
          _date = d;
        }
      });
  }

  Future<void> _save() async {
    if (_saving || _tab == 2) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final p = context.read<CollectionProvider>();
      if (_tab == 0) {
        final receipt = await p.recordAccountingReceipt(
          receiptId: _receiptId,
          firm: _firm,
          shopId: _shopId ?? '',
          amount: double.tryParse(_amount.text) ?? double.nan,
          mode: _mode,
          bankLedger: _mode == PaymentMode.cash ? 'Cash' : _bank,
          date: _date,
          allocations: _allocations,
          billingType: _billingType,
          reference: _reference.text.trim(),
          narration: _narration.text.trim(),
          chequeNumber: _mode == PaymentMode.cheque ? _cheque.text : null,
          chequeDate: _mode == PaymentMode.cheque ? _chequeDate : null,
        );
        if (!mounted) return;
        setState(() {
          _sourceId = receipt.id;
          _receiptId = const Uuid().v4();
          _clearBills();
          _tab = receipt.advanceCredited > 0 ? 1 : 2;
          _narration.text =
              'Payment received by ${receipt.businessName} for ${receipt.shopName}';
        });
      } else {
        final source = p.collections
            .where((c) => c.id == _sourceId)
            .firstOrNull;
        if (source == null) throw StateError('Select the original receipt.');
        await p.postInterFirmJournal(
          receiptId: source.id,
          journalId: _journalId,
          targetFirm: firms.firstWhere((f) => f != source.businessName),
          date: _date,
          allocations: _allocations,
          narration: _narration.text,
        );
        if (!mounted) return;
        setState(() {
          _journalId = const Uuid().v4();
          _clearBills();
          _tab = 2;
        });
      }
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Voucher saved. Ledger and bill balances updated.'),
          ),
        );
    } catch (e) {
      if (mounted)
        setState(
          () => _error = e.toString().replaceFirst(
            RegExp(r'^(Bad state: |Invalid argument\(s\): )'),
            '',
          ),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _field(
    String label,
    TextEditingController ctrl, {
    bool amount = false,
    Key? key,
  }) => TextField(
    key: key,
    controller: ctrl,
    keyboardType: amount
        ? const TextInputType.numberWithOptions(decimal: true)
        : TextInputType.text,
    decoration: InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
      isDense: true,
    ),
    onChanged: (_) => setState(() {}),
  );

  Widget _select<T>(
    String label,
    T? value,
    List<DropdownMenuItem<T>> items,
    ValueChanged<T?> change, {
    Key? key,
  }) => DropdownButtonFormField<T>(
    key: key ?? ValueKey('$label-$value'),
    initialValue: value,
    isExpanded: true,
    items: items,
    onChanged: _saving ? null : change,
    decoration: InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
      isDense: true,
    ),
  );

  Widget _bills(List<PendingBillModel> bills) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 12),
      const Text(
        'Bill-wise details · Agst Ref',
        style: TextStyle(fontWeight: FontWeight.bold),
      ),
      if (bills.isEmpty)
        const Padding(
          padding: EdgeInsets.all(12),
          child: Text('No pending bills for this selection.'),
        ),
      for (final bill in bills)
        Container(
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFFD9E2EC)),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: [
              Checkbox(
                key: ValueKey('jv-bill-${bill.id}'),
                value: _billAmounts.containsKey(bill.id),
                onChanged: _saving
                    ? null
                    : (v) => setState(() {
                        if (v == true) {
                          _billAmounts[bill.id] = TextEditingController(
                            text: bill.balanceDue.toStringAsFixed(2),
                          );
                        } else {
                          _billAmounts.remove(bill.id)?.dispose();
                        }
                      }),
              ),
              Expanded(
                child: Text(
                  '${bill.billNumber} · ${bill.billingType.label}\n${dateText(bill.invoiceDate)} · Due ${money(bill.balanceDue)}',
                ),
              ),
              if (_billAmounts.containsKey(bill.id))
                SizedBox(
                  width: 125,
                  child: _field(
                    'Amount',
                    _billAmounts[bill.id]!,
                    amount: true,
                    key: ValueKey('jv-amount-${bill.id}'),
                  ),
                ),
            ],
          ),
        ),
    ],
  );

  Widget _lines(String title, List<ReceiptLedgerEntry> entries) => Container(
    margin: const EdgeInsets.only(top: 12),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: const Color(0xFFF1F6FA),
      border: Border.all(color: const Color(0xFFD9E2EC)),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        const Row(
          children: [
            Expanded(child: Text('Particulars')),
            SizedBox(
              width: 95,
              child: Text('Debit', textAlign: TextAlign.right),
            ),
            SizedBox(
              width: 95,
              child: Text('Credit', textAlign: TextAlign.right),
            ),
          ],
        ),
        const Divider(),
        for (final e in entries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text('${e.isDebit ? 'Dr' : 'Cr'}  ${e.ledger}'),
                    ),
                    SizedBox(
                      width: 95,
                      child: Text(
                        e.isDebit ? money(e.amount) : '—',
                        textAlign: TextAlign.right,
                      ),
                    ),
                    SizedBox(
                      width: 95,
                      child: Text(
                        !e.isDebit ? money(e.amount) : '—',
                        textAlign: TextAlign.right,
                      ),
                    ),
                  ],
                ),
                for (final ref in e.references)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '    ${ref.type}: ${ref.name}  ${money(ref.amount)}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF52677B),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    ),
  );

  Widget _receipt(CollectionProvider p) {
    final shops = p.allShops
        .where(
          (s) =>
              _query.isEmpty ||
              MarathiSearchHelper.matches(s.name, _query) ||
              p
                  .formatBillingDisplay(s.name)
                  .toLowerCase()
                  .contains(_query.toLowerCase()) ||
              s.id == _shopId,
        )
        .toList();
    final bills = p.allPendingBills
        .where(
          (b) =>
              b.shopId == _shopId &&
              b.businessName == _firm &&
              b.billingType == _billingType &&
              !b.isPaid &&
              b.status != 'cancelled' &&
              b.balanceDue > 0.50,
        )
        .toList();
    final total = double.tryParse(_amount.text) ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'F6 · Receipt Voucher',
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 6),
        const Text(
          'Record the full amount in the firm that received the money. Allocate its own bills below; the remainder stays On Account for F7 Journal.',
        ),
        const SizedBox(height: 16),
        _select(
          'Receiving firm',
          _firm,
          firms.map((f) => DropdownMenuItem(value: f, child: Text(f))).toList(),
          (v) => setState(() {
            _firm = v!;
            _clearBills();
            _bank = paymentBanksForFirm(_firm, _mode).firstOrNull ?? 'Cash';
          }),
        ),
        const SizedBox(height: 12),
        TextField(
          decoration: const InputDecoration(
            labelText: 'Search outlet',
            prefixIcon: Icon(Icons.search),
            border: OutlineInputBorder(),
            isDense: true,
          ),
          onChanged: (v) => setState(() => _query = v),
        ),
        const SizedBox(height: 12),
        _select(
          'Party A/c',
          _shopId,
          shops
              .map(
                (s) => DropdownMenuItem(
                  value: s.id,
                  child: Text(p.formatBillingDisplay(s.name)),
                ),
              )
              .toList(),
          (v) => setState(() {
            _shopId = v;
            _clearBills();
          }),
        ),
        const SizedBox(height: 12),
        _select(
          'Party billing type',
          _billingType,
          BillingType.values
              .map((t) => DropdownMenuItem(value: t, child: Text(t.label)))
              .toList(),
          (v) => setState(() {
            _billingType = v!;
            _clearBills();
          }),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _select(
                'Mode',
                _mode,
                PaymentMode.values
                    .map(
                      (m) => DropdownMenuItem(value: m, child: Text(m.label)),
                    )
                    .toList(),
                (v) => setState(() {
                  _mode = v!;
                  _bank =
                      paymentBanksForFirm(_firm, _mode).firstOrNull ?? 'Cash';
                }),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _field(
                'Total received',
                _amount,
                amount: true,
                key: const ValueKey('jv-receipt-total'),
              ),
            ),
          ],
        ),
        if (_mode != PaymentMode.cash) ...[
          const SizedBox(height: 12),
          _select(
            'Bank ledger',
            _bank,
            paymentBanksForFirm(
              _firm,
              _mode,
            ).map((b) => DropdownMenuItem(value: b, child: Text(b))).toList(),
            (v) => setState(() => _bank = v!),
          ),
          const SizedBox(height: 12),
          _field('UTR / transaction reference', _reference),
        ],
        if (_mode == PaymentMode.cheque) ...[
          const SizedBox(height: 12),
          _field('Cheque number', _cheque),
          TextButton.icon(
            onPressed: () => _pickDate(cheque: true),
            icon: const Icon(Icons.calendar_month),
            label: Text('Cheque date: ${dateText(_chequeDate)}'),
          ),
        ],
        _bills(bills),
        const SizedBox(height: 12),
        Text(
          'Agst Ref: ${money(_total)}     On Account: ${money(total - _total)}',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        _lines('Receipt · $_firm', [
          ReceiptLedgerEntry(
            _mode == PaymentMode.cash ? 'Cash' : _bank,
            true,
            total,
          ),
          ReceiptLedgerEntry(
            p.getShopById(_shopId ?? '')?.name ?? 'Party A/c',
            false,
            total,
          ),
        ]),
      ],
    );
  }

  Widget _journal(CollectionProvider p) {
    final receipts =
        p.collections
            .where(
              (c) => p.availableForInterFirmJournal(c) > 0 || c.id == _sourceId,
            )
            .toList()
          ..sort((a, b) => b.collectedAt.compareTo(a.collectedAt));
    final source = receipts.where((c) => c.id == _sourceId).firstOrNull;
    final target = source == null
        ? null
        : firms.firstWhere((f) => f != source.businessName);
    final bills = p.allPendingBills
        .where(
          (b) =>
              source != null &&
              b.shopId == source.shopId &&
              b.businessName == target &&
              !b.isPaid &&
              b.status != 'cancelled' &&
              b.balanceDue > 0.50,
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'F7 · Journal Voucher',
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 6),
        const Text(
          'Use a received payment’s unused On Account balance to settle the same outlet’s bills in the other firm. Matching JVs are posted in both firms.',
        ),
        const SizedBox(height: 12),
        if (receipts.isEmpty)
          const Text(
            'No unused On Account receipt available. Record the full payment using F6 Receipt first. Cheques must be cleared before posting a JV.',
          ),
        _select(
          'Original receipt / On Account',
          source?.id,
          receipts
              .map(
                (c) => DropdownMenuItem(
                  value: c.id,
                  child: Text(
                    '${c.shopName} · ${c.businessName} · ${dateText(c.collectedAt)} · ${money(p.availableForInterFirmJournal(c))} · ${c.id.substring(0, c.id.length.clamp(0, 8))}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(),
          (v) => setState(() {
            _sourceId = v;
            _clearBills();
            final c = receipts.firstWhere((c) => c.id == v);
            _firm = c.businessName;
            _narration.text =
                'Payment received by ${c.businessName} for ${c.shopName}';
          }),
        ),
        if (source != null) ...[
          const SizedBox(height: 12),
          Text(
            '${source.businessName} → $target\nReceived ${money(source.receivedAmount)} into ${source.bankName ?? source.paymentMode.label} · Available On Account ${money(p.availableForInterFirmJournal(source))}',
          ),
          _bills(bills),
          _lines('Source books · ${source.businessName}', [
            ReceiptLedgerEntry(
              '${source.shopName}${source.billingType == BillingType.withoutGst ? ' [Without GST]' : ''}',
              true,
              _total,
            ),
            ReceiptLedgerEntry(
              ReceiptAccountingService.interFirmLedger(target!),
              false,
              _total,
            ),
          ]),
          _lines('Destination books · $target', [
            ReceiptLedgerEntry(
              ReceiptAccountingService.interFirmLedger(source.businessName),
              true,
              _total,
            ),
            for (final type in BillingType.values)
              if (bills.any(
                (b) => b.billingType == type && _billAmounts.containsKey(b.id),
              ))
                ReceiptLedgerEntry(
                  '${source.shopName}${type == BillingType.withoutGst ? ' [Without GST]' : ''}',
                  false,
                  bills
                      .where((b) => b.billingType == type)
                      .fold(
                        0.0,
                        (s, b) =>
                            s +
                            (double.tryParse(_billAmounts[b.id]?.text ?? '') ??
                                0),
                      ),
                ),
          ]),
          const SizedBox(height: 8),
          const Text(
            'Bank movement: ₹0 · This adjustment is not another collection.',
          ),
        ],
      ],
    );
  }

  Widget _register(CollectionProvider p) {
    final all =
        p.collections
            .where((c) => c.isAccountingReceipt || c.hasInterFirmJournals)
            .expand(TallyIntegrationService.accountingVouchersForReceipt)
            .where((v) => v.firm == _firm)
            .toList()
          ..sort((a, b) => b.date.compareTo(a.date));
    final ledgers =
        all.expand((v) => v.entries.map((e) => e.ledger)).toSet().toList()
          ..sort();
    final filtered = all
        .where(
          (v) =>
              (_allDates || dateText(v.date) == dateText(_date)) &&
              (_voucherType == 'All' || v.type == _voucherType) &&
              (_ledger == null || v.entries.any((e) => e.ledger == _ledger)),
        )
        .toList();
    final balance = all
        .expand((v) => v.entries)
        .where((e) => e.ledger == _ledger)
        .fold<double>(0, (s, e) => s + (e.isDebit ? e.amount : -e.amount));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Receipt / Journal Register & Ledger',
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),
        _select(
          'Company books',
          _firm,
          firms.map((f) => DropdownMenuItem(value: f, child: Text(f))).toList(),
          (v) => setState(() {
            _firm = v!;
            _ledger = null;
          }),
        ),
        const SizedBox(height: 12),
        _select(
          'Voucher type',
          _voucherType,
          [
            'All',
            'Receipt',
            'Journal',
          ].map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
          (v) => setState(() => _voucherType = v!),
        ),
        const SizedBox(height: 12),
        _select<String>('Ledger', ledgers.contains(_ledger) ? _ledger : '', [
          const DropdownMenuItem(value: '', child: Text('All voucher ledgers')),
          ...ledgers.map((l) => DropdownMenuItem(value: l, child: Text(l))),
        ], (v) => setState(() => _ledger = v == '' ? null : v)),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('All dates'),
          value: _allDates,
          onChanged: (v) => setState(() => _allDates = v!),
        ),
        if (_ledger != null)
          Text(
            'Net movement in this register (all dates): ${money(balance.abs())} ${balance >= 0 ? 'Dr' : 'Cr'}',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        const Text(
          'This register contains receipts created here and their linked JVs. Customer invoice history remains in the outlet ledger.',
        ),
        if (filtered.any((v) => v.type == 'Journal'))
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'Tally import: the party, bank and Inter-firm Current A/c ledgers shown below must exist in the selected company. Enable bill-wise tracking on party and inter-firm ledgers.',
              style: TextStyle(fontSize: 12),
            ),
          ),
        Align(
          alignment: Alignment.centerRight,
          child: OutlinedButton.icon(
            onPressed: filtered.isEmpty
                ? null
                : () async {
                    try {
                      await TallyIntegrationService.exportAccountingVouchersToTallyXml(
                        vouchers: filtered,
                        companyName: _firm,
                      );
                    } catch (e) {
                      if (mounted) setState(() => _error = 'Export failed: $e');
                    }
                  },
            icon: const Icon(Icons.download),
            label: const Text('Export Tally XML'),
          ),
        ),
        if (filtered.isEmpty)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Text('No vouchers for these filters.'),
          ),
        for (final v in filtered)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _lines(
                '${v.type} · ${v.number}\n${dateText(v.date)}',
                _ledger == null
                    ? v.entries
                    : v.entries.where((e) => e.ledger == _ledger).toList(),
              ),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(v.narration, style: const TextStyle(fontSize: 12)),
              ),
            ],
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<CollectionProvider>();
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f6): () {
          if (!_saving)
            setState(() {
              _clearBills();
              _tab = 0;
            });
        },
        const SingleActivator(LogicalKeyboardKey.f7): () {
          if (!_saving)
            setState(() {
              _clearBills();
              _tab = 1;
            });
        },
        const SingleActivator(LogicalKeyboardKey.f2): _pickDate,
        const SingleActivator(LogicalKeyboardKey.keyA, control: true): _save,
        const SingleActivator(LogicalKeyboardKey.keyS, control: true, includeRepeats: false): () {
          if (!_saving && _tab != 2) _save();
        },
      },
      child: Focus(
        autofocus: true,
        child: Dialog(
          insetPadding: const EdgeInsets.all(16),
          child: SizedBox(
            width: 900,
            height: MediaQuery.sizeOf(context).height * .90,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  color: const Color(0xFF214C80),
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Accounting Vouchers · Receipt & Journal',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: _saving
                            ? null
                            : () => Navigator.pop(context),
                        icon: const Icon(Icons.close, color: Colors.white),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var i = 0; i < 3; i++)
                        ChoiceChip(
                          label: Text(
                            [
                              'F6 Receipt',
                              'F7 Journal',
                              'Register / Ledger',
                            ][i],
                          ),
                          selected: _tab == i,
                          onSelected: _saving
                              ? null
                              : (_) => setState(() {
                                  _clearBills();
                                  _tab = i;
                                }),
                        ),
                      OutlinedButton.icon(
                        onPressed: _saving ? null : _pickDate,
                        icon: const Icon(Icons.calendar_month, size: 16),
                        label: Text('F2: ${dateText(_date)}'),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_tab == 0)
                          _receipt(p)
                        else if (_tab == 1)
                          _journal(p)
                        else
                          _register(p),
                        if (_tab != 2) ...[
                          const SizedBox(height: 16),
                          _field('Narration', _narration),
                        ],
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              _error!,
                              key: const ValueKey('jv-error'),
                              style: const TextStyle(color: Colors.red),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (_tab != 2)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        TextButton(
                          onPressed: _saving
                              ? null
                              : () => Navigator.pop(context),
                          child: const Text('Cancel'),
                        ),
                        FilledButton.icon(
                          key: const ValueKey('jv-save'),
                          onPressed: _saving ? null : _save,
                          icon: _saving
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.check),
                          label: Text(
                            _tab == 0
                                ? 'Accept Receipt · Ctrl+A'
                                : 'Accept Journal · Ctrl+A',
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
