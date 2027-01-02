import '../utils/firm_details.dart';
import '../utils/payment_bank_options.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/theme.dart';
import '../widgets/payment_qr_dialog.dart';
import '../widgets/cheque_photo_button.dart';
import '../widgets/pending_bill_photo_attach_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../models/collection_model.dart';
import '../models/pending_bill_model.dart';
import '../providers/collection_provider.dart';
import '../utils/currency_formatter.dart';
import '../widgets/cash_counter_card.dart';
import '../widgets/payment_adjustment_controls.dart';
import 'collection_details_dialog.dart';

/// A single receipt covering explicitly selected bills of one outlet, including bills from both firms.
class MultiBillPaymentScreen extends StatefulWidget {
  final String? initialBusiness;
  final String? initialShopId;
  final String? initialBillId;
  final bool erpMode;
  const MultiBillPaymentScreen({
    super.key,
    this.initialBusiness,
    this.initialShopId,
    this.initialBillId,
    this.erpMode = false,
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
  final _splitCashCtrl = TextEditingController();
  final _splitUpiCtrl = TextEditingController();
  final _splitBankCtrl = TextEditingController();
  final _splitChequeCtrl = TextEditingController();
  final _allocations = <String, TextEditingController>{};
  final _billDiscounts = <String, TextEditingController>{};
  late final Map<int, TextEditingController> _cashCounts;
  late final Map<int, TextEditingController> _cashReturnCounts;
  final _receiptId = const Uuid().v4();
  String _firm = 'All';
  String? _routeId;
  String? _selectedBank;
  final _partial = <String>{};
  final _excessDummyDisCtrl = TextEditingController();
  bool _excessAsAdvance = true;
  bool _useSplitModes = false;
  String? _chequePhoto;
  bool _readingCheque = false;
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
    _cashReturnCounts = {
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
      _routeId = bill.routeId;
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
      _splitCashCtrl,
      _splitUpiCtrl,
      _splitBankCtrl,
      _splitChequeCtrl,
      ..._allocations.values,
      ..._billDiscounts.values,
      ..._cashCounts.values,
      ..._cashReturnCounts.values,
      _excessDummyDisCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _clearCashCounts() {
    for (final c in _cashCounts.values) {
      c.clear();
    }
    for (final c in _cashReturnCounts.values) {
      c.clear();
    }
  }

  double _value(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;
  double get _allocated => _allocations.values.fold(0, (s, c) => s + _value(c));
  double _discountValue(String billId) {
    final c = _billDiscounts[billId];
    return c == null ? 0.0 : _value(c);
  }

  double get _excessAmount {
    final diff = ((_value(_amount) - _allocated) * 100).round() / 100.0;
    return diff > 0.005 ? diff : 0.0;
  }

  void _clearSelection() {
    for (final c in _allocations.values) {
      c.dispose();
    }
    _allocations.clear();
    for (final c in _billDiscounts.values) {
      c.dispose();
    }
    _billDiscounts.clear();
    _partial.clear();
    _excessAsAdvance = true;
    _selectedBank = null;
    _chequePhoto = null;
    _chequeDate = null;
    _cheque.clear();
    _bank.clear();
    _reference.clear();
    _splitCashCtrl.clear();
    _splitUpiCtrl.clear();
    _splitBankCtrl.clear();
    _splitChequeCtrl.clear();
    _amount.clear();
    _clearCashCounts();
    _error = null;
  }

  List<PendingBillModel> _bills(CollectionProvider provider) =>
      provider.collectibleOpenBillsForUser()
          .where(
            (b) =>
                (_firm == 'All' || b.businessName == _firm) &&
                (_routeId == null || b.routeId == _routeId) &&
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
      if (applied < due) {
        _partial.add(b.id);
      } else {
        _partial.remove(b.id);
      }
    }
    setState(() => _error = null);
  }

  double get _splitCashAmt =>
      _useSplitModes ? _value(_splitCashCtrl) : (_mode == PaymentMode.cash ? _value(_amount) : 0.0);
  double get _splitUpiAmt =>
      _useSplitModes ? _value(_splitUpiCtrl) : (_mode == PaymentMode.upi ? _value(_amount) : 0.0);
  double get _splitBankAmt =>
      _useSplitModes ? _value(_splitBankCtrl) : (_mode == PaymentMode.netBanking ? _value(_amount) : 0.0);
  double get _splitChequeAmt =>
      _useSplitModes ? _value(_splitChequeCtrl) : (_mode == PaymentMode.cheque ? _value(_amount) : 0.0);
  bool get _hasCashPart => _splitCashAmt > 0.005;
  bool get _hasOnlineOrBankPart => _splitUpiAmt > 0.005 || _splitBankAmt > 0.005;
  bool get _hasChequePart => _splitChequeAmt > 0.005;
  bool get _hasNonCashPart => _hasOnlineOrBankPart || _hasChequePart;

  void _syncSplitAmount(List<PendingBillModel> bills) {
    final sum = _value(_splitCashCtrl) +
        _value(_splitUpiCtrl) +
        _value(_splitBankCtrl) +
        _value(_splitChequeCtrl);
    _amount.text = sum > 0 ? sum.toStringAsFixed(2) : '';
    _autoAllocate(bills);
  }

  void _updateTotal() {
    if (!_useSplitModes) {
      _amount.text = _allocated.toStringAsFixed(2);
      _clearCashCounts();
    }
    _error = null;
  }

  List<String> _banks() {
    // The bank that received the money can belong to either firm, regardless
    // of which firm's invoices are being settled.
    if (!_useSplitModes) {
      return {
        for (final firm in ['Purva Enterprises', 'Manas Sales'])
          ...paymentBanksForFirm(firm, _mode),
      }.toList();
    }
    final activeModes = <PaymentMode>[
      if (_splitUpiAmt > 0.005) PaymentMode.upi,
      if (_splitBankAmt > 0.005) PaymentMode.netBanking,
      if (_splitChequeAmt > 0.005) PaymentMode.cheque,
    ];
    if (activeModes.isEmpty) {
      activeModes.add(PaymentMode.netBanking);
    }
    return {
      for (final firm in ['Purva Enterprises', 'Manas Sales'])
        for (final mode in activeModes) ...paymentBanksForFirm(firm, mode),
    }.toList();
  }

  String? _receivingFirm(CollectionProvider provider) =>
      !_hasNonCashPart
      ? null
      : firmForPaymentBank(_bankSelection(provider) ?? 'Union Bank');

  String? _bankSelection(CollectionProvider provider) {
    final banks = _banks();
    if (banks.contains(_selectedBank)) return _selectedBank;
    final selectedFirms = _bills(provider)
        .where((b) => _allocations.containsKey(b.id))
        .map((b) => b.businessName)
        .toSet();
    final defaultFirm = selectedFirms.length == 1
        ? selectedFirms.single
        : _firm == 'Manas Sales'
        ? _firm
        : 'Purva Enterprises';
    final fallbackMode = _useSplitModes
        ? (_splitUpiAmt > 0.005
              ? PaymentMode.upi
              : (_splitBankAmt > 0.005
                    ? PaymentMode.netBanking
                    : PaymentMode.cheque))
        : _mode;
    return paymentBanksForFirm(defaultFirm, fallbackMode).firstOrNull ??
        banks.firstOrNull;
  }

  String? _moneyError(String? text) {
    final value = double.tryParse(text?.trim() ?? '');
    if (value == null || !value.isFinite || value <= 0)
      return 'Enter an amount greater than zero';
    if ((value * 100 - (value * 100).round()).abs() > 0.0001)
      return 'Use at most two decimals';
    return null;
  }

  Future<void> _searchOutlet(Map<String, String> shops) async {
    final id = await showDialog<String>(
      context: context,
      builder: (_) => _OutletSearchDialog(shops: shops, selectedId: _shopId),
    );
    if (id == null || !mounted || id == _shopId) return;
    setState(() {
      _clearSelection();
      _shopId = id;
    });
  }

  Widget _section(String title, IconData icon, List<Widget> children) {
    return Card(
      key: ValueKey(title),
      margin: const EdgeInsets.only(bottom: 12),
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: AppTheme.border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 19, color: AppTheme.secondary),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (title == 'Customer' && MediaQuery.sizeOf(context).width >= 1100)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: children[0]),
                  const SizedBox(width: 10),
                  Expanded(child: children[2]),
                  const SizedBox(width: 10),
                  Expanded(flex: 2, child: children[4]),
                ],
              )
            else
              ...children,
          ],
        ),
      ),
    );
  }

  Widget _workspace(List<Widget> children) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 1100) {
          return ListView(
            padding: const EdgeInsets.all(12),
            children: children,
          );
        }
        final split = children.indexWhere(
          (w) => w.key == const ValueKey('Payment details'),
        );
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 7,
                child: ListView(children: children.take(split).toList()),
              ),
              const SizedBox(width: 16),
              Expanded(
                flex: 4,
                child: ListView(children: children.skip(split).toList()),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _accountingPreview(CollectionProvider provider) {
    final receiving = _receivingFirm(provider);
    final totals = <String, double>{};
    for (final b in _bills(provider)) {
      final c = _allocations[b.id];
      if (c != null)
        totals.update(
          b.businessName,
          (v) => v + _value(c),
          ifAbsent: () => _value(c),
        );
    }
    return _section('Accounting preview', Icons.menu_book_outlined, [
      Text(
        !_hasNonCashPart
            ? 'Combined cash: ${CurrencyFormatter.format(_value(_amount))}'
            : _useSplitModes
            ? 'Cash ${CurrencyFormatter.format(_splitCashAmt)} + ${receiving ?? "Bank"} ${CurrencyFormatter.format(_value(_amount) - _splitCashAmt)}'
            : '$receiving receives ${CurrencyFormatter.format(_value(_amount))}',
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 8),
      for (final e in totals.entries)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            '${e.key}: ${CurrencyFormatter.format(e.value)} applied to bills',
          ),
        ),
      if (_excessAmount > 0)
        Text(
          'On Account in ${receiving ?? (totals.length == 1 ? totals.keys.single : "one firm required")}: ${CurrencyFormatter.format(_excessAmount)}',
        ),
      if (_mode == PaymentMode.cash)
        const Text(
          'Cash is collected together. Each firm’s share stays in its own cash and customer ledgers for later settlement.',
          style: TextStyle(color: Color(0xFF0F766E), fontSize: 12),
        ),
      if (_mode != PaymentMode.cash &&
          totals.keys.any((f) => f != receiving)) ...[
        const Divider(),
        const Text(
          'Inter-firm entries are created automatically. Each firm keeps its own bills and ledger.',
          style: TextStyle(color: Color(0xFF0F766E), fontSize: 12),
        ),
      ],
      if (_mode == PaymentMode.cheque)
        const Text(
          'Held as cheque receivable until cleared. A bounce reverses the bill settlements.',
          style: TextStyle(fontSize: 12),
        ),
    ]);
  }

  Future<void> _save() async {
    if (_saving || _saved || _readingCheque || !_form.currentState!.validate())
      return;
    if (_allocations.isEmpty) {
      setState(() => _error = 'Select at least one bill.');
      return;
    }
    final allocatedPaise = (_allocated * 100).round();
    final totalPaise = (_value(_amount) * 100).round();
    var advanceCredited = 0.0;
    if (totalPaise > allocatedPaise) {
      if (!_excessAsAdvance) {
        setState(
          () => _error =
              'Select Advance to carry extra ${CurrencyFormatter.format((totalPaise - allocatedPaise) / 100)} to the next bill.',
        );
        return;
      }
      advanceCredited = (totalPaise - allocatedPaise) / 100;
    } else if (allocatedPaise != totalPaise) {
      setState(
        () => _error = 'Allocated amounts must equal the total received.',
      );
      return;
    }
    if (_hasChequePart && _chequeDate == null) {
      setState(() => _error = 'Select the cheque date.');
      return;
    }
    if (_useSplitModes &&
        !_hasCashPart &&
        !_hasOnlineOrBankPart &&
        !_hasChequePart) {
      setState(() => _error = 'Enter at least one payment mode amount.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final provider = context.read<CollectionProvider>();
      final discountsByBill = <String, double>{
        for (final id in _allocations.keys)
          if (_discountValue(id) > 0.001) id: _discountValue(id),
      };
      final bank = _bankSelection(provider);
      final cashCountsMap = _hasCashPart
          ? extractCashDenominationCounts(_cashCounts)
          : const <int, int>{};
      final cashReturnMap = _hasCashPart
          ? extractCashDenominationCounts(_cashReturnCounts)
          : const <int, int>{};
      final remarksText = [
        if (_note.text.trim().isNotEmpty) _note.text.trim(),
        if (_hasChequePart && _bank.text.trim().isNotEmpty)
          'Cheque issuing bank: ${_bank.text.trim()}',
      ].join(' | ');

      late final CollectionModel primaryReceipt;
      late final int receiptCount;
      if (_useSplitModes) {
        final legs = <
          ({
            PaymentMode mode,
            double amount,
            String? bankName,
            String? referenceNumber,
            String? chequeNumber,
            DateTime? chequeDate,
            String? chequePhotoBase64,
            Map<int, int>? cashDenominations,
            Map<int, int>? cashReturnedDenominations,
          })
        >[
          if (_splitCashAmt > 0.005)
            (
              mode: PaymentMode.cash,
              amount: _splitCashAmt,
              bankName: null,
              referenceNumber: null,
              chequeNumber: null,
              chequeDate: null,
              chequePhotoBase64: null,
              cashDenominations: cashCountsMap.isEmpty ? null : cashCountsMap,
              cashReturnedDenominations:
                  cashReturnMap.isEmpty ? null : cashReturnMap,
            ),
          if (_splitUpiAmt > 0.005)
            (
              mode: PaymentMode.upi,
              amount: _splitUpiAmt,
              bankName: bank,
              referenceNumber: _reference.text,
              chequeNumber: null,
              chequeDate: null,
              chequePhotoBase64: null,
              cashDenominations: null,
              cashReturnedDenominations: null,
            ),
          if (_splitBankAmt > 0.005)
            (
              mode: PaymentMode.netBanking,
              amount: _splitBankAmt,
              bankName: bank,
              referenceNumber: _reference.text,
              chequeNumber: null,
              chequeDate: null,
              chequePhotoBase64: null,
              cashDenominations: null,
              cashReturnedDenominations: null,
            ),
          if (_splitChequeAmt > 0.005)
            (
              mode: PaymentMode.cheque,
              amount: _splitChequeAmt,
              bankName: bank,
              referenceNumber: null,
              chequeNumber: _cheque.text,
              chequeDate: _chequeDate,
              chequePhotoBase64: _chequePhoto,
              cashDenominations: null,
              cashReturnedDenominations: null,
            ),
        ];
        final receipts = await provider.recordMultiModePaymentForBills(
          allocations: {
            for (final e in _allocations.entries) e.key: _value(e.value),
          },
          legs: legs,
          collectionDate: _date,
          baseReceiptId: _receiptId,
          receivingFirm: _receivingFirm(provider),
          advanceCredited: advanceCredited,
          billDiscounts: discountsByBill,
          remarks: remarksText,
        );
        primaryReceipt = receipts.first;
        receiptCount = receipts.length;
      } else {
        primaryReceipt = await provider.recordPaymentForBills(
          receivingFirm: _receivingFirm(provider),
          allocations: {
            for (final e in _allocations.entries) e.key: _value(e.value),
          },
          amount: _value(_amount),
          advanceCredited: advanceCredited,
          billDiscounts: discountsByBill,
          paymentMode: _mode,
          collectionDate: _date,
          receiptId: _receiptId,
          chequeNumber: _cheque.text,
          bankName: bank,
          chequePhotoBase64: _mode == PaymentMode.cheque ? _chequePhoto : null,
          referenceNumber: _reference.text,
          chequeDate: _chequeDate,
          remarks: remarksText,
          cashDenominations: _mode == PaymentMode.cash ? cashCountsMap : null,
          cashReturnedDenominations:
              _mode == PaymentMode.cash ? cashReturnMap : null,
        );
        receiptCount = 1;
      }
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saved = true;
      });
      if (receiptCount > 1) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Recorded $receiptCount split payment receipts.')),
        );
      }
      await showDialog<void>(
        context: context,
        builder: (_) => CollectionDetailsDialog(collection: primaryReceipt),
      );
      if (mounted) Navigator.pop(context, primaryReceipt);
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
    final openBills = provider.collectibleOpenBillsForUser()
        .where((b) => !b.isPaid && b.status != 'cancelled')
        .toList();
    final firms = {
      'All',
      'Purva Enterprises',
      'Manas Sales',
      _firm,
      ...openBills.map((b) => b.businessName),
    }.toList();
    final shops = <String, String>{
      for (final b in openBills.where(
        (b) =>
            (_firm == 'All' || b.businessName == _firm) &&
            (_routeId == null || b.routeId == _routeId),
      ))
        b.shopId: b.shopName,
    };
    final routes = <String, String>{
      for (final b in openBills.where(
        (b) => _firm == 'All' || b.businessName == _firm,
      ))
        b.routeId: b.routeName,
    };
    final banks = _banks();
    final bank = _bankSelection(provider);
    final bills = _bills(provider);
    final shopOptions = shops.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF234D83),
        foregroundColor: Colors.white,
        title: const Text('Receipt • Multiple bills'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Text(
                DateFormat('dd MMM yyyy').format(_date),
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ),
        ],
      ),
      backgroundColor: AppTheme.background,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1600),
          child: Theme(
            data: Theme.of(context).copyWith(
              inputDecorationTheme: InputDecorationTheme(
                filled: true,
                fillColor: AppTheme.background,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 14,
                ),
                labelStyle: const TextStyle(
                  fontSize: 13,
                  color: AppTheme.textSecondary,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: AppTheme.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(
                    color: AppTheme.secondary,
                    width: 1.5,
                  ),
                ),
              ),
              textTheme: Theme.of(context).textTheme.copyWith(
                titleMedium: const TextStyle(
                  fontSize: 15,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
            child: AbsorbPointer(
              absorbing: _saving || _saved || _readingCheque,
              child: Form(
                key: _form,
                child: _workspace([
                  const Padding(
                    padding: EdgeInsets.only(bottom: 16),
                    child: Text(
                      'RECEIPT ENTRY  /  Select bills → Payment details → Save',
                      style: TextStyle(
                        fontSize: 13,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ),
                  _section('Customer', Icons.storefront_outlined, [
                    DropdownButtonFormField<String>(
                      key: ValueKey('multi_firm_$_firm'),
                      initialValue: _firm,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Bills from',
                        border: OutlineInputBorder(),
                      ),
                      items: firms
                          .map(
                            (f) => DropdownMenuItem(
                              value: f,
                              child: Text(
                                f == 'All' ? 'Purva + Manas' : f,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => setState(() {
                        _clearSelection();
                        _firm = v!;
                        _routeId = null;
                        _shopId = null;
                      }),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      key: ValueKey('multi_route_${_firm}_$_routeId'),
                      initialValue: routes.containsKey(_routeId)
                          ? _routeId
                          : 'All',
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Route',
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: 'All',
                          child: Text('All routes'),
                        ),
                        for (final e in routes.entries)
                          DropdownMenuItem(
                            value: e.key,
                            child: Text(
                              e.value,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) => setState(() {
                        _clearSelection();
                        _routeId = v == 'All' ? null : v;
                        _shopId = null;
                      }),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      key: ValueKey('multi_shop_${_firm}_$_shopId'),
                      initialValue: shops.containsKey(_shopId) ? _shopId : null,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: 'Outlet',
                        border: OutlineInputBorder(),
                        suffixIcon: IconButton(
                          key: const ValueKey('multi_outlet_search'),
                          tooltip: 'Search outlets',
                          icon: const Icon(Icons.search, size: 22),
                          onPressed: () => _searchOutlet(shops),
                        ),
                      ),
                      items: shopOptions
                          .map(
                            (e) => DropdownMenuItem(
                              value: e.key,
                              child: Text(
                                e.value,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => setState(() {
                        _clearSelection();
                        _shopId = v;
                      }),
                      validator: (v) => v == null ? 'Select an outlet' : null,
                    ),
                  ]),
                  _section('Payment amount', Icons.payments_outlined, [
                    TextFormField(
                      key: const ValueKey('multi_payment_total'),
                      controller: _amount,
                      readOnly: _useSplitModes,
                      style: AppTheme.tabularAmount(fontSize: 23),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: _useSplitModes
                            ? 'Total received (Cash + UPI + Bank + Cheque)'
                            : 'Total received',
                        prefixText: '₹ ',
                        border: const OutlineInputBorder(),
                      ),
                      validator: _moneyError,
                      onChanged: _useSplitModes
                          ? null
                          : (_) {
                              _clearCashCounts();
                              _autoAllocate(bills);
                            },
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Select bills below, or enter a total to allocate oldest first.',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ]),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${_allocations.length} ${_allocations.length == 1 ? 'bill' : 'bills'} selected',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => _autoAllocate(bills),
                        style: TextButton.styleFrom(
                          textStyle: const TextStyle(fontSize: 12),
                        ),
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
                      color: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(
                          color: _allocations.containsKey(bill.id)
                              ? const Color(0xFFBAE6FD)
                              : AppTheme.border,
                        ),
                      ),
                      margin: const EdgeInsets.only(bottom: 10),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            CheckboxListTile(
                              key: ValueKey('select_bill_${bill.id}'),
                              contentPadding: EdgeInsets.zero,
                              value: _allocations.containsKey(bill.id),
                              controlAffinity: ListTileControlAffinity.leading,
                              dense: true,
                              title: Text(
                                'Bill ${bill.billNumber}',
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              subtitle: Text(
                                '${bill.businessName} • ${DateFormat('dd MMM yyyy').format(bill.invoiceDate)}\nDue ${CurrencyFormatter.format(bill.balanceDue)}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  height: 1.5,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                              onChanged: (selected) {
                                setState(() {
                                  if (selected == true) {
                                    _allocations[bill
                                        .id] = TextEditingController(
                                      text: bill.balanceDue.toStringAsFixed(2),
                                    );
                                  } else {
                                    _allocations.remove(bill.id)?.dispose();
                                    _billDiscounts.remove(bill.id)?.dispose();
                                    _partial.remove(bill.id);
                                  }
                                  _updateTotal();
                                });
                              },
                            ),
                            if (_allocations.containsKey(bill.id)) ...[
                              const Divider(height: 18, color: AppTheme.border),
                              Wrap(
                                spacing: 8,
                                children: [
                                  ChoiceChip(
                                    key: ValueKey('full_bill_${bill.id}'),
                                    label: const Text('Full'),
                                    visualDensity: VisualDensity.compact,
                                    selected: !_partial.contains(bill.id),
                                    onSelected: (_) => setState(() {
                                      _partial.remove(bill.id);
                                      _billDiscounts.remove(bill.id)?.dispose();
                                      _allocations[bill.id]!.text = bill
                                          .balanceDue
                                          .toStringAsFixed(2);
                                      _updateTotal();
                                    }),
                                  ),
                                  ChoiceChip(
                                    key: ValueKey('partial_bill_${bill.id}'),
                                    label: const Text('Partial'),
                                    visualDensity: VisualDensity.compact,
                                    selected: _partial.contains(bill.id),
                                    onSelected: (_) => setState(() {
                                      _partial.add(bill.id);
                                      _allocations[bill.id]!.text = '0';
                                      _updateTotal();
                                    }),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              TextFormField(
                                key: ValueKey('allocate_bill_${bill.id}'),
                                controller: _allocations[bill.id],
                                readOnly: !_partial.contains(bill.id),
                                style: AppTheme.tabularAmount(fontSize: 18),
                                onTap: () {
                                  final controller = _allocations[bill.id]!;
                                  if (_partial.contains(bill.id) &&
                                      _value(controller) == 0) {
                                    controller.selection = TextSelection(
                                      baseOffset: 0,
                                      extentOffset: controller.text.length,
                                    );
                                  }
                                },
                                keyboardType:
                                    const TextInputType.numberWithOptions(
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
                                  final applied = double.parse(text!);
                                  final disc = _discountValue(bill.id);
                                  if ((applied * 100).round() >
                                      (bill.balanceDue * 100).round()) {
                                    return 'Cannot exceed this bill’s due';
                                  }
                                  if (((applied + disc) * 100).round() >
                                      (bill.balanceDue * 100).round()) {
                                    return 'Paid + Dis exceeds due';
                                  }
                                  return null;
                                },
                                onChanged: (_) => setState(_updateTotal),
                              ),
                              const SizedBox(height: 6),
                              Builder(
                                builder: (context) {
                                  final applied = _value(
                                    _allocations[bill.id]!,
                                  );
                                  final disc = _discountValue(bill.id);
                                  final remBeforeDis =
                                      (bill.balanceDue - applied).clamp(
                                        0.0,
                                        double.infinity,
                                      );
                                  final remAfterDis =
                                      (bill.balanceDue - applied - disc).clamp(
                                        0.0,
                                        double.infinity,
                                      );
                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        disc > 0.005
                                            ? 'Remaining: ${CurrencyFormatter.format(remAfterDis)} (after Dis ${CurrencyFormatter.format(disc)})'
                                            : 'Remaining: ${CurrencyFormatter.format(remAfterDis)}',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: AppTheme.textSecondary,
                                        ),
                                      ),
                                      if (_partial.contains(bill.id) &&
                                          remBeforeDis > 0.005) ...[
                                        const SizedBox(height: 6),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 6,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            ChoiceChip(
                                              key: ValueKey(
                                                'multi_bill_dis_chip_${bill.id}',
                                              ),
                                              label: Text(
                                                'Dis (${CurrencyFormatter.format(remBeforeDis)})',
                                                style: const TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                              selected: disc > 0.005,
                                              selectedColor: const Color(
                                                0xFFDBEAFE,
                                              ),
                                              visualDensity:
                                                  VisualDensity.compact,
                                              onSelected: (_) {
                                                setState(() {
                                                  if ((disc - remBeforeDis)
                                                              .abs() <=
                                                          0.05 &&
                                                      disc > 0) {
                                                    _billDiscounts
                                                        .remove(bill.id)
                                                        ?.dispose();
                                                  } else {
                                                    final ctrl = _billDiscounts
                                                        .putIfAbsent(
                                                          bill.id,
                                                          TextEditingController
                                                              .new,
                                                        );
                                                    ctrl.text = remBeforeDis
                                                        .toStringAsFixed(2);
                                                  }
                                                  _error = null;
                                                });
                                              },
                                            ),
                                            SizedBox(
                                              width: 110,
                                              child: TextField(
                                                key: ValueKey(
                                                  'multi_bill_dis_input_${bill.id}',
                                                ),
                                                controller: _billDiscounts
                                                    .putIfAbsent(
                                                      bill.id,
                                                      TextEditingController.new,
                                                    ),
                                                keyboardType:
                                                    const TextInputType.numberWithOptions(
                                                      decimal: true,
                                                    ),
                                                inputFormatters: [
                                                  FilteringTextInputFormatter.allow(
                                                    RegExp(r'^\d*\.?\d{0,2}'),
                                                  ),
                                                ],
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                                decoration:
                                                    const InputDecoration(
                                                      labelText: 'Dis ₹',
                                                      isDense: true,
                                                      contentPadding:
                                                          EdgeInsets.symmetric(
                                                            horizontal: 8,
                                                            vertical: 6,
                                                          ),
                                                      border:
                                                          OutlineInputBorder(),
                                                    ),
                                                onChanged: (_) => setState(
                                                  () => _error = null,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ],
                                  );
                                },
                              ),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                  key: ValueKey('attach_bill_${bill.id}'),
                                  onPressed: () =>
                                      PendingBillPhotoAttachSheet.show(
                                        context,
                                        bill: bill,
                                      ),
                                  icon: const Icon(Icons.attach_file, size: 18),
                                  label: const Text('Bill / chitti photos'),
                                  style: TextButton.styleFrom(
                                    textStyle: const TextStyle(fontSize: 12),
                                    padding: EdgeInsets.zero,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  Text(
                    'Allocated: ${CurrencyFormatter.format(_allocated)} / ${CurrencyFormatter.format(_value(_amount))}',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.manasPrimary,
                    ),
                  ),
                  if (_excessAmount > 0.005 && _allocations.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    PaymentAdjustmentControls(
                      billDue: _allocated,
                      enteredAmount: _value(_amount),
                      discountController: _excessDummyDisCtrl,
                      excessAsAdvance: _excessAsAdvance,
                      compact: true,
                      onExcessModeChanged: (asAdv) => setState(() {
                        _excessAsAdvance = asAdv;
                        _error = null;
                      }),
                      onChanged: () => setState(() {}),
                    ),
                  ],
                  const SizedBox(height: 16),
                  _section('Payment details', Icons.account_balance_wallet_outlined, [
                    FilterChip(
                      key: const ValueKey('multi_split_mode_toggle'),
                      selected: _useSplitModes,
                      label: const Text(
                        'Multi-mode split (Cash + UPI / Bank / Cheque)',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      avatar: Icon(
                        _useSplitModes ? Icons.call_split : Icons.payments,
                        size: 16,
                      ),
                      onSelected: (enabled) => setState(() {
                        _useSplitModes = enabled;
                        _error = null;
                        if (enabled &&
                            _value(_splitCashCtrl) == 0 &&
                            _value(_splitUpiCtrl) == 0 &&
                            _value(_splitBankCtrl) == 0 &&
                            _value(_splitChequeCtrl) == 0 &&
                            _value(_amount) > 0) {
                          final seed = _value(_amount).toStringAsFixed(2);
                          switch (_mode) {
                            case PaymentMode.cash:
                              _splitCashCtrl.text = seed;
                            case PaymentMode.upi:
                              _splitUpiCtrl.text = seed;
                            case PaymentMode.netBanking:
                              _splitBankCtrl.text = seed;
                            case PaymentMode.cheque:
                              _splitChequeCtrl.text = seed;
                          }
                        } else if (!enabled) {
                          _amount.text = _allocated > 0
                              ? _allocated.toStringAsFixed(2)
                              : _amount.text;
                        }
                      }),
                    ),
                    const SizedBox(height: 10),
                    if (!_useSplitModes)
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: PaymentMode.values
                            .map(
                              (m) => ChoiceChip(
                                key: ValueKey('multi_mode_${m.name}'),
                                label: Text(m.label),
                                labelStyle: const TextStyle(fontSize: 13),
                                visualDensity: VisualDensity.compact,
                                selected: _mode == m,
                                onSelected: (_) => setState(() {
                                  _mode = m;
                                  _error = null;
                                }),
                              ),
                            )
                            .toList(),
                      )
                    else ...[
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          SizedBox(
                            width: 150,
                            child: TextFormField(
                              key: const ValueKey('multi_split_cash_input'),
                              controller: _splitCashCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              decoration: const InputDecoration(
                                labelText: 'Cash ₹',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              onChanged: (_) =>
                                  setState(() => _syncSplitAmount(bills)),
                            ),
                          ),
                          SizedBox(
                            width: 150,
                            child: TextFormField(
                              key: const ValueKey('multi_split_upi_input'),
                              controller: _splitUpiCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              decoration: const InputDecoration(
                                labelText: 'UPI / Online ₹',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              onChanged: (_) =>
                                  setState(() => _syncSplitAmount(bills)),
                            ),
                          ),
                          SizedBox(
                            width: 150,
                            child: TextFormField(
                              key: const ValueKey('multi_split_bank_input'),
                              controller: _splitBankCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              decoration: const InputDecoration(
                                labelText: 'Bank / NEFT ₹',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              onChanged: (_) =>
                                  setState(() => _syncSplitAmount(bills)),
                            ),
                          ),
                          SizedBox(
                            width: 150,
                            child: TextFormField(
                              key: const ValueKey('multi_split_cheque_input'),
                              controller: _splitChequeCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              decoration: const InputDecoration(
                                labelText: 'Cheque ₹',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              onChanged: (_) =>
                                  setState(() => _syncSplitAmount(bills)),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 12),
                    if (_hasCashPart && !widget.erpMode)
                      ExpansionTile(
                        title: const Text('Cash counter (optional)'),
                        children: [
                          CashCounterCard(
                            controllers: _cashCounts,
                            returnedControllers: _cashReturnCounts,
                            cashAmount: _splitCashAmt,
                            targetBillAmount:
                                !_useSplitModes && _allocated > 0
                                    ? _allocated
                                    : null,
                            onChanged: () {
                              final net = netCashDenominationsTotal(
                                extractCashDenominationCounts(_cashCounts),
                                extractCashDenominationCounts(_cashReturnCounts),
                              );
                              final positive = net > 0 ? net : 0.0;
                              if (_useSplitModes) {
                                _splitCashCtrl.text = positive.toStringAsFixed(2);
                                _syncSplitAmount(bills);
                              } else {
                                _amount.text = positive.toStringAsFixed(2);
                                _autoAllocate(bills);
                              }
                            },
                          ),
                        ],
                      ),
                    if (_hasNonCashPart) ...[
                      DropdownButtonFormField<String>(
                        key: ValueKey(
                          'multi_bank_options_${_mode.name}_${banks.join('_')}_$bank',
                        ),
                        initialValue: bank,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Receive in account',
                          border: OutlineInputBorder(),
                        ),
                        items: banks
                            .map(
                              (b) => DropdownMenuItem(
                                value: b,
                                child: Text(
                                  '${firmForPaymentBank(b)} • $b',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (v) => setState(() => _selectedBank = v),
                        validator: (v) => v == null
                            ? 'Select bills and a receiving account'
                            : null,
                      ),
                      if (bank != null && bank != 'RSBL') ...[
                        const SizedBox(height: 8),
                        Builder(
                          builder: (context) {
                            final info = FirmDetailsHelper.getInfo(
                              firmForPaymentBank(bank),
                              bankHint: bank,
                            );
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${info.bankName} • ${info.accountType}\nA/c: ${info.accountNumber} • IFSC: ${info.ifscCode}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    height: 1.6,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                Wrap(
                                  spacing: 8,
                                  children: [
                                    if (!widget.erpMode)
                                      OutlinedButton.icon(
                                        key: const ValueKey('multi_show_qr'),
                                        icon: const Icon(Icons.qr_code),
                                        label: const Text('Show QR'),
                                        onPressed: () => PaymentQrDialog.show(
                                          context,
                                          initialFirm: firmForPaymentBank(bank),
                                          initialBankHint: bank,
                                        ),
                                      ),
                                    OutlinedButton.icon(
                                      icon: const Icon(
                                        Icons.account_balance_outlined,
                                      ),
                                      label: const Text('Bank details'),
                                      onPressed: () => showDialog<void>(
                                        context: context,
                                        builder: (ctx) => AlertDialog(
                                          title: const Text('Bank details'),
                                          content: SelectableText(
                                            info.formattedShareText,
                                          ),
                                          actions: [
                                            TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(ctx),
                                              child: const Text('Close'),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            );
                          },
                        ),
                      ],
                    ],
                    if (_hasChequePart) ...[
                      if (!widget.erpMode) ...[
                        const SizedBox(height: 12),
                        ChequePhotoButton(
                          allowUpload: true,
                          onBusyChanged: (busy) {
                            if (mounted) setState(() => _readingCheque = busy);
                          },
                          onScanned: (photo, result) => setState(() {
                            _chequePhoto = photo;
                            if (result.chequeNumber != null)
                              _cheque.text = result.chequeNumber!;
                            if (result.bankName != null)
                              _bank.text = result.bankName!;
                            if (result.chequeDate != null)
                              _chequeDate = result.chequeDate;
                            if (result.amount != null && result.amount! > 0) {
                              if (_useSplitModes) {
                                _splitChequeCtrl.text =
                                    result.amount!.toStringAsFixed(2);
                                _syncSplitAmount(bills);
                              } else {
                                _amount.text =
                                    result.amount!.toStringAsFixed(2);
                                _autoAllocate(bills);
                              }
                            }
                          }),
                        ),
                        if (_chequePhoto != null)
                          const Text(
                            'Cheque photo attached. Verify details before saving.',
                          ),
                      ],
                      const SizedBox(height: 12),
                      TextFormField(
                        key: const ValueKey('multi_bank'),
                        controller: _bank,
                        decoration: const InputDecoration(
                          labelText: 'Cheque issuing bank (optional)',
                          border: OutlineInputBorder(),
                        ),
                      ),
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
                    if (_hasOnlineOrBankPart) ...[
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
                        if (date != null && mounted)
                          setState(() => _date = date);
                      },
                    ),
                    TextFormField(
                      controller: _note,
                      decoration: const InputDecoration(
                        labelText: 'Note (optional)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ]),
                  _accountingPreview(provider),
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
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.primary,
                      foregroundColor: Colors.white,
                      minimumSize: const Size.fromHeight(52),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: _saving || _saved || _readingCheque
                        ? null
                        : _save,
                    icon: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check_circle_outline),
                    label: Text(
                      _saving
                          ? 'Saving payment…'
                          : _saved
                          ? 'Payment saved'
                          : 'Save payment • ${CurrencyFormatter.format(_value(_amount))}',
                    ),
                  ),
                  const SizedBox(height: 24),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OutletSearchDialog extends StatefulWidget {
  final Map<String, String> shops;
  final String? selectedId;
  const _OutletSearchDialog({required this.shops, this.selectedId});

  @override
  State<_OutletSearchDialog> createState() => _OutletSearchDialogState();
}

class _OutletSearchDialogState extends State<_OutletSearchDialog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final matches =
        widget.shops.entries
            .where(
              (entry) =>
                  _query.trim().isEmpty ||
                  MarathiSearchHelper.matches(entry.value, _query.trim()),
            )
            .toList()
          ..sort((a, b) => a.value.compareTo(b.value));
    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      child: SizedBox(
        width: 480,
        height: MediaQuery.sizeOf(context).height * .65,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Search outlets',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('multi_outlet_query'),
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Search in English or Marathi',
                  prefixIcon: Icon(Icons.search),
                  border: OutlineInputBorder(),
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: matches.isEmpty
                    ? const Center(child: Text('No outlets match your search.'))
                    : ListView.builder(
                        itemCount: matches.length,
                        itemBuilder: (context, index) {
                          final entry = matches[index];
                          return ListTile(
                            key: ValueKey('multi_outlet_result_${entry.key}'),
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.storefront_outlined),
                            title: Text(entry.value),
                            trailing: entry.key == widget.selectedId
                                ? const Icon(
                                    Icons.check,
                                    color: AppTheme.secondary,
                                  )
                                : null,
                            onTap: () => Navigator.pop(context, entry.key),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
