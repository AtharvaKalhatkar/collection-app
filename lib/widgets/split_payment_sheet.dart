import 'package:flutter/material.dart';

import '../models/payment_mode.dart';
import '../models/pending_bill_model.dart';
import '../utils/currency_formatter.dart';
import 'payment_qr_dialog.dart';

/// Represents a single mode leg in a split or single-mode bill receipt
/// (e.g., ₹3,000 Cash + ₹5,000 UPI/Online leaving ₹2,000 Pending).
class SplitPaymentResult {
  final List<({
    PaymentMode mode,
    double amount,
    String? bankName,
    String? chequeNumber,
    String? referenceNumber,
  })> legs;
  final String? note;

  const SplitPaymentResult({
    required this.legs,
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
    this.compact = false,
    this.submitLabel = 'Save Receipt',
    required this.onSubmit,
    this.onCancel,
  });

  @override
  State<SplitPaymentEntryForm> createState() => _SplitPaymentEntryFormState();
}

class _SplitPaymentEntryFormState extends State<SplitPaymentEntryForm> {
  late TextEditingController _cashCtrl;
  late TextEditingController _upiCtrl;
  late TextEditingController _bankCtrl;
  late TextEditingController _chequeCtrl;
  final TextEditingController _refNoCtrl = TextEditingController();
  final TextEditingController _chequeNoCtrl = TextEditingController();
  final TextEditingController _noteCtrl = TextEditingController();
  String? _selectedBank;

  @override
  void initState() {
    super.initState();
    _initAmounts();
  }

  @override
  void didUpdateWidget(covariant SplitPaymentEntryForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.balanceDue != widget.balanceDue ||
        oldWidget.prefillFullCash != widget.prefillFullCash ||
        oldWidget.firmName != widget.firmName) {
      _cashCtrl.text = widget.prefillFullCash && widget.balanceDue > 0
          ? _fmtInit(widget.balanceDue)
          : '';
      _upiCtrl.clear();
      _bankCtrl.clear();
      _chequeCtrl.clear();
      _refNoCtrl.clear();
      _chequeNoCtrl.clear();
      _noteCtrl.clear();
      _selectedBank = null;
    }
  }

  void _initAmounts() {
    _cashCtrl = TextEditingController(
      text: widget.prefillFullCash && widget.balanceDue > 0
          ? _fmtInit(widget.balanceDue)
          : '',
    );
    _upiCtrl = TextEditingController();
    _bankCtrl = TextEditingController();
    _chequeCtrl = TextEditingController();
  }

  String _fmtInit(double v) =>
      v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  @override
  void dispose() {
    _cashCtrl.dispose();
    _upiCtrl.dispose();
    _bankCtrl.dispose();
    _chequeCtrl.dispose();
    _refNoCtrl.dispose();
    _chequeNoCtrl.dispose();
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

  List<String> _bankOptions() {
    final isPurva = widget.firmName == 'Purva Enterprises';
    return isPurva
        ? const ['Union Bank', 'RSBL']
        : const ['CC Bank', 'Current Bank'];
  }

  void _submit() {
    final total = _totalReceiving;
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
    final resolvedBank = (_selectedBank != null && banks.contains(_selectedBank))
        ? _selectedBank
        : (banks.isNotEmpty ? banks.first : null);
    final ref = _refNoCtrl.text.trim().isEmpty ? null : _refNoCtrl.text.trim();
    final chq =
        _chequeNoCtrl.text.trim().isEmpty ? null : _chequeNoCtrl.text.trim();

    final legs = <({
      PaymentMode mode,
      double amount,
      String? bankName,
      String? chequeNumber,
      String? referenceNumber,
    })>[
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
          bankName: resolvedBank,
          chequeNumber: chq,
          referenceNumber: null,
        ),
    ];

    widget.onSubmit(
      SplitPaymentResult(
        legs: legs,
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
    final needsBankOrRef = _upiAmt > 0 || _bankAmt > 0 || _chequeAmt > 0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Quick Fill Presets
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
              }),
            ),
          ],
        ),
        const SizedBox(height: 10),
        // Split Payment Amount Boxes (Cash + UPI Online + Bank + Cheque)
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
        if (needsBankOrRef) ...[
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
                  label: const Text('Show QR', style: TextStyle(fontSize: 11.5)),
                ),
              if (_upiAmt > 0 || _bankAmt > 0)
                SizedBox(
                  width: 148,
                  child: TextField(
                    controller: _refNoCtrl,
                    style: const TextStyle(fontSize: 12),
                    decoration: const InputDecoration(
                      labelText: 'UTR / Ref No (Opt)',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              if (_chequeAmt > 0)
                SizedBox(
                  width: 132,
                  child: TextField(
                    controller: _chequeNoCtrl,
                    style: const TextStyle(fontSize: 12),
                    decoration: const InputDecoration(
                      labelText: 'Cheque No (Opt)',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                      border: OutlineInputBorder(),
                    ),
                  ),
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
              labelText: 'Remark / Delivery Note (Opt)',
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
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Receiving Now:',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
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
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Balance Remaining Pending:',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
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
              if (_cashAmt > 0 && (_upiAmt > 0 || _bankAmt > 0 || _chequeAmt > 0))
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
        const SizedBox(height: 12),
        Row(
          children: [
            if (widget.onCancel != null) ...[
              Expanded(
                child: OutlinedButton(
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
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: _submit,
                icon: const Icon(Icons.check_circle_outline, size: 17),
                label: Text(widget.submitLabel),
              ),
            ),
          ],
        ),
      ],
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
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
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
    String title = 'Collect Payment (Cash + Online + Pending)',
    bool allowZeroCredit = false,
    bool prefillFullCash = true,
    String submitLabel = 'Save & Verify',
  }) {
    return showModalBottomSheet<SplitPaymentResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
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
            padding: EdgeInsets.only(
              left: 18,
              right: 18,
              top: 14,
              bottom: MediaQuery.of(sheetCtx).viewInsets.bottom + 18,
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
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 15.5,
                              ),
                            ),
                            Text(
                              '$shopDisplayName • Bill #${bill.billNumber} • Due ${CurrencyFormatter.format(bill.balanceDue)}',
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
    );
  }
}
