import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../models/payment_mode.dart';
import '../models/pending_bill_model.dart';
import '../utils/currency_formatter.dart';
import 'payment_qr_dialog.dart';

/// Represents a single mode leg in a split or single-mode bill receipt
/// (e.g., ₹3,000 Cash + ₹5,000 UPI/Online leaving ₹2,000 Pending).
class SplitPaymentResult {
  final List<
    ({
      PaymentMode mode,
      double amount,
      String? bankName,
      String? chequeNumber,
      String? referenceNumber,
    })
  >
  legs;
  final Map<int, int>? cashDenominations;
  final DateTime? chequeDate;
  final String? note;

  const SplitPaymentResult({
    required this.legs,
    this.cashDenominations,
    this.chequeDate,
    this.note,
  });

  double get totalPaid => legs.fold<double>(0.0, (s, l) => s + l.amount);

  PaymentMode get primaryMode {
    if (legs.isEmpty) return PaymentMode.cash;
    var best = legs.first;
    for (final l in legs) {
      if (l.amount > best.amount) best = l;
    }
    return best.mode;
  }

  String get breakdownSummary {
    if (legs.isEmpty) return 'Credit / Pay Later';
    return legs
        .map((l) => '${l.mode.label} ${CurrencyFormatter.format(l.amount)}')
        .join(' + ');
  }
}

/// Reusable multi-mode split payment entry widget supporting simultaneous
/// Cash + Online (UPI / Bank) + Cheque inputs with live Remaining Pending math.
class SplitPaymentEntryForm extends StatefulWidget {
  final double billTotal;
  final double balanceDue;
  final String firmName;
  final bool allowZeroCredit;
  final bool prefillFullCash;
  final double? initialAmount;
  final PaymentMode? initialMode;
  final bool showCashCounter;
  final bool compact;
  final String submitLabel;
  final ValueChanged<SplitPaymentResult> onSubmit;
  final VoidCallback? onCancel;

  const SplitPaymentEntryForm({
    super.key,
    required this.billTotal,
    required this.balanceDue,
    required this.firmName,
    this.allowZeroCredit = false,
    this.prefillFullCash = true,
    this.initialAmount,
    this.initialMode,
    this.showCashCounter = false,
    this.compact = false,
    this.submitLabel = 'Save Receipt',
    required this.onSubmit,
    this.onCancel,
  });

  @override
  State<SplitPaymentEntryForm> createState() => _SplitPaymentEntryFormState();
}

class _SplitPaymentEntryFormState extends State<SplitPaymentEntryForm> {
  static const List<PaymentMode> _availablePaymentModes = [
    PaymentMode.cash,
    PaymentMode.upi,
    PaymentMode.netBanking,
    PaymentMode.cheque,
  ];
  static const List<int> _cashDenominations = [
    500,
    200,
    100,
    50,
    20,
    10,
    5,
    2,
    1,
  ];

  late TextEditingController _cashCtrl;
  late TextEditingController _upiCtrl;
  late TextEditingController _bankCtrl;
  late TextEditingController _chequeCtrl;
  late final Map<int, TextEditingController> _cashCountCtrls;
  final TextEditingController _refNoCtrl = TextEditingController();
  final TextEditingController _chequeNoCtrl = TextEditingController();
  final TextEditingController _chequeBankCtrl = TextEditingController();
  final TextEditingController _noteCtrl = TextEditingController();
  final Set<PaymentMode> _selectedModes = {};
  String? _selectedBank;
  DateTime? _chequeDate;
  bool _updatingCashFromCounter = false;

  @override
  void initState() {
    super.initState();
    _cashCountCtrls = {
      for (final denomination in _cashDenominations)
        denomination: TextEditingController(),
    };
    _initAmounts();
    _applyInitialPrefill();
    _cashCtrl.addListener(_handleCashControllerChanged);
  }

  void _applyInitialPrefill() {
    _cashCtrl.clear();
    _upiCtrl.clear();
    _bankCtrl.clear();
    _chequeCtrl.clear();
    _selectedModes.clear();

    final initAmt = widget.initialAmount;
    if (initAmt != null && initAmt > 0.001) {
      final capped = widget.balanceDue > 0
          ? initAmt.clamp(0.0, widget.balanceDue).toDouble()
          : initAmt;
      final mode = widget.initialMode ?? PaymentMode.cash;
      _controllerFor(mode).text = _fmtInit(capped);
      _selectedModes.add(mode);
      return;
    }
    if (widget.prefillFullCash && widget.balanceDue > 0) {
      _cashCtrl.text = _fmtInit(widget.balanceDue);
      _selectedModes.add(PaymentMode.cash);
    }
  }

  @override
  void didUpdateWidget(covariant SplitPaymentEntryForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.balanceDue != widget.balanceDue ||
        oldWidget.prefillFullCash != widget.prefillFullCash ||
        oldWidget.initialAmount != widget.initialAmount ||
        oldWidget.initialMode != widget.initialMode ||
        oldWidget.firmName != widget.firmName) {
      _refNoCtrl.clear();
      _chequeNoCtrl.clear();
      _chequeBankCtrl.clear();
      _noteCtrl.clear();
      _selectedBank = null;
      _chequeDate = null;
      _clearCashCounterCounts();
      _applyInitialPrefill();
    }
  }

  void _initAmounts() {
    _cashCtrl = TextEditingController();
    _upiCtrl = TextEditingController();
    _bankCtrl = TextEditingController();
    _chequeCtrl = TextEditingController();
  }

  String _fmtInit(double v) =>
      v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  void _handleCashControllerChanged() {
    if (_updatingCashFromCounter) return;
    _clearCashCounterCounts();
  }

  void _clearCashCounterCounts() {
    for (final controller in _cashCountCtrls.values) {
      controller.clear();
    }
  }

  void _updateCashFromCounts() {
    final total = _cashCounterTotal;
    _updatingCashFromCounter = true;
    if (total > 0) {
      _cashCtrl.text = total.toString();
    } else {
      _cashCtrl.clear();
    }
    _updatingCashFromCounter = false;
    setState(() {});
  }

  @override
  void dispose() {
    _cashCtrl.removeListener(_handleCashControllerChanged);
    _cashCtrl.dispose();
    _upiCtrl.dispose();
    _bankCtrl.dispose();
    _chequeCtrl.dispose();
    for (final controller in _cashCountCtrls.values) {
      controller.dispose();
    }
    _refNoCtrl.dispose();
    _chequeNoCtrl.dispose();
    _chequeBankCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  double _val(TextEditingController c) =>
      (double.tryParse(c.text.trim()) ?? 0.0).clamp(0.0, 1e12).toDouble();

  double get _cashAmt => _val(_cashCtrl);
  double get _upiAmt => _val(_upiCtrl);
  double get _bankAmt => _val(_bankCtrl);
  double get _chequeAmt => _val(_chequeCtrl);
  double get _totalReceiving => _cashAmt + _upiAmt + _bankAmt + _chequeAmt;

  Map<int, int> _cashCounts() => {
    for (final denomination in _cashDenominations)
      if ((int.tryParse(_cashCountCtrls[denomination]!.text.trim()) ?? 0) > 0)
        denomination: int.parse(_cashCountCtrls[denomination]!.text.trim()),
  };

  int get _cashCounterTotal => _cashCounts().entries.fold<int>(
    0,
    (total, entry) => total + entry.key * entry.value,
  );

  TextEditingController _controllerFor(PaymentMode mode) {
    switch (mode) {
      case PaymentMode.cash:
        return _cashCtrl;
      case PaymentMode.upi:
        return _upiCtrl;
      case PaymentMode.netBanking:
        return _bankCtrl;
      case PaymentMode.cheque:
        return _chequeCtrl;
    }
  }

  String _modeLabel(PaymentMode mode) {
    switch (mode) {
      case PaymentMode.cash:
        return 'Cash';
      case PaymentMode.upi:
        return 'UPI / Online';
      case PaymentMode.netBanking:
        return 'Bank / NEFT';
      case PaymentMode.cheque:
        return 'Cheque';
    }
  }

  Color _modeColor(PaymentMode mode) {
    switch (mode) {
      case PaymentMode.cash:
        return const Color(0xFF15803D);
      case PaymentMode.upi:
        return const Color(0xFF0284C7);
      case PaymentMode.netBanking:
        return const Color(0xFF7C3AED);
      case PaymentMode.cheque:
        return const Color(0xFFD97706);
    }
  }

  void _setModeSelected(PaymentMode mode, bool selected) {
    setState(() {
      if (selected) {
        _selectedModes.add(mode);
        return;
      }

      _selectedModes.remove(mode);
      _controllerFor(mode).clear();
      if (mode == PaymentMode.cash) _clearCashCounterCounts();
      if (mode == PaymentMode.cheque) {
        _chequeNoCtrl.clear();
        _chequeBankCtrl.clear();
        _chequeDate = null;
      }
      if (_upiAmt <= 0.001 && _bankAmt <= 0.001) {
        _refNoCtrl.clear();
        _selectedBank = null;
      }
    });
  }

  Widget _modeAmountField(PaymentMode mode) {
    switch (mode) {
      case PaymentMode.cash:
        return _modeField(
          key: const ValueKey('split_cash_input'),
          controller: _cashCtrl,
          label: 'Cash ₹',
          icon: mode.icon,
          color: _modeColor(mode),
        );
      case PaymentMode.upi:
        return _modeField(
          key: const ValueKey('split_upi_input'),
          controller: _upiCtrl,
          label: 'UPI / Online ₹',
          icon: mode.icon,
          color: _modeColor(mode),
        );
      case PaymentMode.netBanking:
        return _modeField(
          key: const ValueKey('split_bank_input'),
          controller: _bankCtrl,
          label: 'Bank / NEFT ₹',
          icon: mode.icon,
          color: _modeColor(mode),
        );
      case PaymentMode.cheque:
        return _modeField(
          key: const ValueKey('split_cheque_input'),
          controller: _chequeCtrl,
          label: 'Cheque ₹',
          icon: mode.icon,
          color: _modeColor(mode),
        );
    }
  }

  List<String> _bankOptions() {
    final isPurva = widget.firmName == 'Purva Enterprises';
    return isPurva
        ? const ['Union Bank', 'RSBL']
        : const ['CC Bank', 'Current Bank'];
  }

  void _submit() {
    final total = _totalReceiving;
    if (widget.showCashCounter && _cashAmt > 0.001) {
      final counts = _cashCounts();
      if (counts.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Enter cash note or coin counts before saving'),
          ),
        );
        return;
      }
      if ((_cashCounterTotal - _cashAmt).abs() > 0.50) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Cash count (${CurrencyFormatter.format(_cashCounterTotal.toDouble())}) must match cash amount (${CurrencyFormatter.format(_cashAmt)})',
            ),
          ),
        );
        return;
      }
    }
    if (!widget.allowZeroCredit &&
        widget.balanceDue > 0.001 &&
        total <= 0.001) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter amount in Cash, Online/UPI, Bank or Cheque'),
        ),
      );
      return;
    }
    if (total > widget.balanceDue + 1.0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Total (${CurrencyFormatter.format(total)}) exceeds balance due (${CurrencyFormatter.format(widget.balanceDue)})',
          ),
        ),
      );
      return;
    }

    final banks = _bankOptions();
    final resolvedBank =
        (_selectedBank != null && banks.contains(_selectedBank))
        ? _selectedBank
        : (banks.isNotEmpty ? banks.first : null);
    final ref = _refNoCtrl.text.trim().isEmpty ? null : _refNoCtrl.text.trim();
    final chq = _chequeNoCtrl.text.trim().isEmpty
        ? null
        : _chequeNoCtrl.text.trim();
    final chqBank = _chequeBankCtrl.text.trim().isEmpty
        ? null
        : _chequeBankCtrl.text.trim();

    final legs =
        <
          ({
            PaymentMode mode,
            double amount,
            String? bankName,
            String? chequeNumber,
            String? referenceNumber,
          })
        >[
          if (_cashAmt > 0.001)
            (
              mode: PaymentMode.cash,
              amount: _cashAmt,
              bankName: null,
              chequeNumber: null,
              referenceNumber: null,
            ),
          if (_upiAmt > 0.001)
            (
              mode: PaymentMode.upi,
              amount: _upiAmt,
              bankName: resolvedBank,
              chequeNumber: null,
              referenceNumber: ref,
            ),
          if (_bankAmt > 0.001)
            (
              mode: PaymentMode.netBanking,
              amount: _bankAmt,
              bankName: resolvedBank,
              chequeNumber: null,
              referenceNumber: ref,
            ),
          if (_chequeAmt > 0.001)
            (
              mode: PaymentMode.cheque,
              amount: _chequeAmt,
              bankName:
                  chqBank ??
                  ((_upiAmt > 0 || _bankAmt > 0) ? resolvedBank : null),
              chequeNumber: chq,
              referenceNumber: null,
            ),
        ];

    widget.onSubmit(
      SplitPaymentResult(
        legs: legs,
        cashDenominations: widget.showCashCounter && _cashAmt > 0.001
            ? Map.unmodifiable(_cashCounts())
            : null,
        chequeDate: _chequeAmt > 0.001 ? _chequeDate : null,
        note: _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final banks = _bankOptions();
    final effectiveBank =
        (_selectedBank != null && banks.contains(_selectedBank))
        ? _selectedBank
        : banks.first;
    final remainingPending = (widget.balanceDue - _totalReceiving) > 0
        ? (widget.balanceDue - _totalReceiving)
        : 0.0;
    final needsOnlineBankOrRef = _upiAmt > 0 || _bankAmt > 0;
    final hasChequeAmt = _chequeAmt > 0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showCashCounter) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              border: Border.all(color: const Color(0xFFE2E8F0)),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Payment modes',
                  style: TextStyle(
                    color: Color(0xFF0F172A),
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final mode in _availablePaymentModes)
                      FilterChip(
                        key: ValueKey('split_mode_${mode.name}'),
                        selected: _selectedModes.contains(mode),
                        showCheckmark: false,
                        avatar: Icon(
                          mode.icon,
                          size: 17,
                          color: _selectedModes.contains(mode)
                              ? _modeColor(mode)
                              : const Color(0xFF64748B),
                        ),
                        label: Text(_modeLabel(mode)),
                        labelStyle: TextStyle(
                          color: _selectedModes.contains(mode)
                              ? _modeColor(mode)
                              : const Color(0xFF334155),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                        selectedColor: _modeColor(mode).withValues(alpha: 0.1),
                        backgroundColor: Colors.white,
                        side: BorderSide(
                          color: _selectedModes.contains(mode)
                              ? _modeColor(mode).withValues(alpha: 0.45)
                              : const Color(0xFFCBD5E1),
                        ),
                        onSelected: (selected) =>
                            _setModeSelected(mode, selected),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          if (_selectedModes.isNotEmpty)
            LayoutBuilder(
              builder: (context, constraints) {
                final fieldWidth = constraints.maxWidth >= 420
                    ? (constraints.maxWidth - 8) / 2
                    : constraints.maxWidth;
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final mode in _availablePaymentModes)
                      if (_selectedModes.contains(mode))
                        SizedBox(
                          width: fieldWidth,
                          child: _modeAmountField(mode),
                        ),
                  ],
                );
              },
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                widget.allowZeroCredit
                    ? 'Leave all modes unselected to keep this bill pending.'
                    : 'Choose a payment mode to enter an amount.',
                style: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
              ),
            ),
          if (_selectedModes.contains(PaymentMode.cash)) ...[
            const SizedBox(height: 10),
            _buildCashCounter(),
          ],
        ] else ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ActionChip(
                key: const ValueKey('split_preset_full_cash'),
                avatar: const Icon(Icons.money, size: 15, color: Color(0xFF15803D)),
                label: const Text('Full Cash', style: TextStyle(fontSize: 11.5)),
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() {
                  _cashCtrl.text = _fmtInit(widget.balanceDue);
                  _upiCtrl.clear();
                  _bankCtrl.clear();
                  _chequeCtrl.clear();
                }),
              ),
              ActionChip(
                key: const ValueKey('split_preset_full_upi'),
                avatar: const Icon(Icons.qr_code_2, size: 15, color: Color(0xFF0284C7)),
                label: const Text('Full UPI / Online', style: TextStyle(fontSize: 11.5)),
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() {
                  _cashCtrl.clear();
                  _upiCtrl.text = _fmtInit(widget.balanceDue);
                  _bankCtrl.clear();
                  _chequeCtrl.clear();
                }),
              ),
              if (widget.allowZeroCredit)
                ActionChip(
                  key: const ValueKey('split_preset_credit'),
                  avatar: const Icon(Icons.schedule_outlined, size: 15, color: Color(0xFFD97706)),
                  label: const Text('Credit (₹0 Now)', style: TextStyle(fontSize: 11.5)),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() {
                    _cashCtrl.clear();
                    _upiCtrl.clear();
                    _bankCtrl.clear();
                    _chequeCtrl.clear();
                  }),
                ),
              ActionChip(
                label: const Text('Clear', style: TextStyle(fontSize: 11.5)),
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() {
                  _cashCtrl.clear();
                  _upiCtrl.clear();
                  _bankCtrl.clear();
                  _chequeCtrl.clear();
                  _chequeNoCtrl.clear();
                  _chequeBankCtrl.clear();
                  _chequeDate = null;
                }),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _modeField(
                  key: const ValueKey('split_cash_input'),
                  controller: _cashCtrl,
                  label: 'Cash ₹',
                  icon: Icons.payments_outlined,
                  color: const Color(0xFF15803D),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _modeField(
                  key: const ValueKey('split_upi_input'),
                  controller: _upiCtrl,
                  label: 'UPI / Online ₹',
                  icon: Icons.qr_code_2_rounded,
                  color: const Color(0xFF0284C7),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _modeField(
                  key: const ValueKey('split_bank_input'),
                  controller: _bankCtrl,
                  label: 'Bank / NEFT ₹',
                  icon: Icons.account_balance_outlined,
                  color: const Color(0xFF7C3AED),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _modeField(
                  key: const ValueKey('split_cheque_input'),
                  controller: _chequeCtrl,
                  label: 'Cheque ₹',
                  icon: Icons.receipt_long_outlined,
                  color: const Color(0xFFD97706),
                ),
              ),
            ],
          ),
        ],
        if (needsOnlineBankOrRef) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ...banks.map(
                (b) => ChoiceChip(
                  label: Text(b, style: const TextStyle(fontSize: 11)),
                  selected: effectiveBank == b,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _selectedBank = b),
                ),
              ),
              if (_upiAmt > 0)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  onPressed: () => PaymentQrDialog.show(
                    context,
                    initialFirm: widget.firmName,
                    initialBankHint: effectiveBank,
                  ),
                  icon: const Icon(Icons.qr_code_scanner, size: 15),
                  label: const Text(
                    'Show QR',
                    style: TextStyle(fontSize: 11.5),
                  ),
                ),
              SizedBox(
                width: 148,
                child: TextField(
                  controller: _refNoCtrl,
                  style: const TextStyle(fontSize: 12),
                  decoration: const InputDecoration(
                    labelText: 'UTR / Ref No',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            ],
          ),
        ],
        if (hasChequeAmt) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 126,
                child: TextField(
                  key: const ValueKey('split_cheque_no_input'),
                  controller: _chequeNoCtrl,
                  style: const TextStyle(fontSize: 12),
                  decoration: const InputDecoration(
                    labelText: 'Cheque No',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              SizedBox(
                width: 150,
                child: TextField(
                  key: const ValueKey('split_cheque_bank_input'),
                  controller: _chequeBankCtrl,
                  style: const TextStyle(fontSize: 12),
                  decoration: const InputDecoration(
                    labelText: 'Bank Name',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              OutlinedButton.icon(
                key: const ValueKey('split_cheque_date_btn'),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 9,
                  ),
                  side: BorderSide(
                    color: _chequeDate != null
                        ? const Color(0xFFD97706)
                        : const Color(0xFF94A3B8),
                  ),
                  foregroundColor: _chequeDate != null
                      ? const Color(0xFFB45309)
                      : const Color(0xFF334155),
                ),
                onPressed: () async {
                  final now = DateTime.now();
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _chequeDate ?? now,
                    firstDate: DateTime(now.year - 1),
                    lastDate: DateTime(now.year + 2),
                  );
                  if (picked != null && mounted) {
                    setState(() => _chequeDate = picked);
                  }
                },
                icon: const Icon(Icons.event_outlined, size: 15),
                label: Text(
                  _chequeDate == null
                      ? 'Cheque Date'
                      : DateFormat('dd MMM yyyy').format(_chequeDate!),
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (_chequeDate != null)
                IconButton(
                  tooltip: 'Clear cheque date',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: () => setState(() => _chequeDate = null),
                ),
            ],
          ),
        ],
        if (!widget.compact) ...[
          const SizedBox(height: 6),
          TextField(
            controller: _noteCtrl,
            style: const TextStyle(fontSize: 12),
            decoration: const InputDecoration(
              labelText: 'Note',
              isDense: true,
              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              border: OutlineInputBorder(),
            ),
          ),
        ],
        const SizedBox(height: 8),
        // Live Settlement Math Readout
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: remainingPending <= 0.50
                ? const Color(0xFFF0FDF4)
                : const Color(0xFFFFFBEB),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: remainingPending <= 0.50
                  ? const Color(0xFF86EFAC)
                  : const Color(0xFFFCD34D),
            ),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Receiving:',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    CurrencyFormatter.format(_totalReceiving),
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF15803D),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Remaining Due:',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    CurrencyFormatter.format(remainingPending),
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w900,
                      color: remainingPending <= 0.50
                          ? const Color(0xFF15803D)
                          : const Color(0xFFD97706),
                    ),
                  ),
                ],
              ),
              if (_cashAmt > 0 &&
                  (_upiAmt > 0 || _bankAmt > 0 || _chequeAmt > 0))
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Split: Cash ${CurrencyFormatter.format(_cashAmt)}'
                    '${_upiAmt > 0 ? " + UPI ${CurrencyFormatter.format(_upiAmt)}" : ""}'
                    '${_bankAmt > 0 ? " + Bank ${CurrencyFormatter.format(_bankAmt)}" : ""}'
                    '${_chequeAmt > 0 ? " + Cheque ${CurrencyFormatter.format(_chequeAmt)}" : ""}',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF334155),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            if (widget.onCancel != null) ...[
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 46),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: widget.onCancel,
                  child: const Text('Cancel'),
                ),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              flex: 2,
              child: FilledButton.icon(
                key: const ValueKey('split_payment_submit_btn'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF0F172A),
                  minimumSize: const Size(0, 46),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: _submit,
                icon: const Icon(Icons.check_circle_outline, size: 17),
                label: Text(
                  widget.submitLabel,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
      ],
    );
  }

  Widget _buildCashCounter() {
    final counts = _cashCounts();
    final matchesAmount = (_cashCounterTotal - _cashAmt).abs() <= 0.50;

    return Container(
      key: const ValueKey('split_cash_counter'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFCBD5E1)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.price_check_outlined,
                color: Color(0xFF15803D),
                size: 19,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Cash counter',
                      style: TextStyle(
                        color: Color(0xFF0F172A),
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Text(
                    'COUNTED',
                    style: TextStyle(
                      color: Color(0xFF64748B),
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.5,
                    ),
                  ),
                  Text(
                    CurrencyFormatter.format(_cashCounterTotal.toDouble()),
                    key: const ValueKey('split_cash_counter_total'),
                    style: const TextStyle(
                      color: Color(0xFF15803D),
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final itemWidth = constraints.maxWidth >= 420
                  ? (constraints.maxWidth - 8) / 2
                  : constraints.maxWidth;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final denomination in _cashDenominations)
                    SizedBox(
                      width: itemWidth,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                CurrencyFormatter.format(
                                  denomination.toDouble(),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xFF0F172A),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 58,
                              child: TextField(
                                key: ValueKey(
                                  'cash_denomination_count_$denomination',
                                ),
                                controller: _cashCountCtrls[denomination],
                                keyboardType: TextInputType.number,
                                inputFormatters: [
                                  FilteringTextInputFormatter.digitsOnly,
                                ],
                                textAlign: TextAlign.center,
                                onChanged: (_) => _updateCashFromCounts(),
                                decoration: InputDecoration(
                                  hintText: '0',
                                  isDense: true,
                                  filled: true,
                                  fillColor: Colors.white,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 9,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(7),
                                    borderSide: const BorderSide(
                                      color: Color(0xFFCBD5E1),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 68,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Text(
                                  CurrencyFormatter.format(
                                    (denomination * (counts[denomination] ?? 0))
                                        .toDouble(),
                                  ),
                                  textAlign: TextAlign.end,
                                  style: const TextStyle(
                                    color: Color(0xFF334155),
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Cash amount',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Color(0xFF475569),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                CurrencyFormatter.format(_cashAmt),
                style: const TextStyle(
                  color: Color(0xFF0F172A),
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          if (_cashAmt > 0.001 && (counts.isEmpty || !matchesAmount)) ...[
            const SizedBox(height: 4),
            const Text(
              'Counted notes must match cash amount.',
              style: TextStyle(
                color: Color(0xFFB45309),
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _modeField({
    required Key key,
    required TextEditingController controller,
    required String label,
    required IconData icon,
    required Color color,
  }) {
    return TextField(
      key: key,
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      onChanged: (_) => setState(() {}),
      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(fontSize: 11.5, color: color),
        prefixIcon: Icon(icon, size: 16, color: color),
        isDense: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 10,
        ),
      ),
    );
  }
}

/// Modal bottom sheet wrapper around [SplitPaymentEntryForm] for Driver and
/// field collections.
class SplitPaymentBottomSheet {
  static Future<SplitPaymentResult?> show(
    BuildContext context, {
    required PendingBillModel bill,
    required String shopDisplayName,
    String title = 'Split Payment',
    bool allowZeroCredit = false,
    bool prefillFullCash = true,
    double? initialAmount,
    PaymentMode? initialMode,
    bool showCashCounter = false,
    String submitLabel = 'Save & Verify',
  }) {
    return showModalBottomSheet<SplitPaymentResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 520,
            maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.90,
          ),
          child: Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black26,
                  blurRadius: 20,
                  spreadRadius: 4,
                ),
              ],
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.only(
                  left: 18,
                  right: 18,
                  top: 14,
                  bottom: MediaQuery.viewInsetsOf(sheetCtx).bottom + 14,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.payments_rounded,
                            color: Color(0xFF0F766E),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 15.5,
                                  ),
                                ),
                                Text(
                                  '$shopDisplayName • Bill #${bill.billNumber} • Due ${CurrencyFormatter.format(bill.balanceDue)}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: Color(0xFF64748B),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () => Navigator.of(sheetCtx).pop(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      SplitPaymentEntryForm(
                        billTotal: bill.totalAmount,
                        balanceDue: bill.balanceDue,
                        firmName: bill.businessName,
                        allowZeroCredit: allowZeroCredit,
                        prefillFullCash: prefillFullCash,
                        initialAmount: initialAmount,
                        initialMode: initialMode,
                        showCashCounter: showCashCounter,
                        submitLabel: submitLabel,
                        onCancel: () => Navigator.of(sheetCtx).pop(),
                        onSubmit: (res) => Navigator.of(sheetCtx).pop(res),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
