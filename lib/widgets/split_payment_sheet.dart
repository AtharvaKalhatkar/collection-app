import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/payment_mode.dart';
import '../models/pending_bill_model.dart';
import '../utils/currency_formatter.dart';
import '../utils/payment_bank_options.dart';
import 'cash_counter_card.dart';
import 'cheque_camera_capture.dart';
import '../services/cheque_ocr_service.dart';
import 'payment_adjustment_controls.dart';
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
  final Map<int, int>? cashReturnedDenominations;
  final DateTime? chequeDate;
  final String? chequePhotoBase64;
  final String? note;
  final double discountAmount;
  final double advanceCredited;

  const SplitPaymentResult({
    required this.legs,
    this.cashDenominations,
    this.cashReturnedDenominations,
    this.chequeDate,
    this.chequePhotoBase64,
    this.note,
    this.discountAmount = 0.0,
    this.advanceCredited = 0.0,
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
  final bool showCashCounterOnCash;
  final bool requireCashCounter;
  final bool erpMode;
  final bool compact;
  final double availableOutletAdvance;
  final Map<PaymentMode, double>? initialModeAmounts;
  final Map<int, int>? initialCashDenominations;
  final Map<int, int>? initialCashReturnedDenominations;
  final double initialDiscount;
  final bool initialExcessAsAdvance;
  final String? initialBankName;
  final String? initialReferenceNumber;
  final String? initialChequeBankName;
  final String? initialChequeNumber;
  final DateTime? initialChequeDate;
  final String? initialChequePhotoBase64;
  final String? initialNote;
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
    this.showCashCounterOnCash = false,
    this.requireCashCounter = true,
    this.erpMode = false,
    this.compact = false,
    this.availableOutletAdvance = 0.0,
    this.initialModeAmounts,
    this.initialCashDenominations,
    this.initialCashReturnedDenominations,
    this.initialDiscount = 0.0,
    this.initialExcessAsAdvance = true,
    this.initialBankName,
    this.initialReferenceNumber,
    this.initialChequeBankName,
    this.initialChequeNumber,
    this.initialChequeDate,
    this.initialChequePhotoBase64,
    this.initialNote,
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
  static const List<int> _cashDenominations = kCashDenominations;

  late TextEditingController _cashCtrl;
  late TextEditingController _upiCtrl;
  late TextEditingController _bankCtrl;
  late TextEditingController _chequeCtrl;
  late final Map<int, TextEditingController> _cashCountCtrls;
  late final Map<int, TextEditingController> _cashReturnCtrls;
  final TextEditingController _refNoCtrl = TextEditingController();
  final TextEditingController _chequeNoCtrl = TextEditingController();
  final TextEditingController _chequeBankCtrl = TextEditingController();
  final TextEditingController _noteCtrl = TextEditingController();
  final TextEditingController _discountCtrl = TextEditingController();
  bool _excessAsAdvance = true;
  final Set<PaymentMode> _selectedModes = {};
  late String _receivingFirm;
  String? _selectedBank;
  DateTime? _chequeDate;
  String? _chequePhotoBase64;
  bool _isReadingCheque = false;
  bool _updatingCashFromCounter = false;

  @override
  void initState() {
    super.initState();
    _cashCountCtrls = {
      for (final denomination in _cashDenominations)
        denomination: TextEditingController(),
    };
    _cashReturnCtrls = {
      for (final denomination in _cashDenominations)
        denomination: TextEditingController(),
    };
    _initAmounts();
    _applyInitialPrefill();
    _cashCtrl.addListener(_handleCashControllerChanged);
  }

  void _applyInitialPrefill() {
    _updatingCashFromCounter = true;
    try {
      _cashCtrl.clear();
      _upiCtrl.clear();
      _bankCtrl.clear();
      _chequeCtrl.clear();
      _selectedModes.clear();
      _clearCashCounterCounts();

      _excessAsAdvance = widget.initialExcessAsAdvance;
      _receivingFirm = widget.firmName == 'Manas Sales'
          ? 'Manas Sales'
          : 'Purva Enterprises';
      if (widget.initialDiscount > 0.001) {
        _discountCtrl.text = _fmtInit(widget.initialDiscount);
      } else {
        _discountCtrl.clear();
      }
      _selectedBank =
          (widget.initialBankName != null &&
              widget.initialBankName!.trim().isNotEmpty)
          ? widget.initialBankName
          : null;
      if (_selectedBank != null) {
        _receivingFirm = firmForPaymentBank(_selectedBank!);
      }
      _refNoCtrl.text = widget.initialReferenceNumber ?? '';
      _chequeBankCtrl.text = widget.initialChequeBankName ?? '';
      _chequeNoCtrl.text = widget.initialChequeNumber ?? '';
      _chequeDate = widget.initialChequeDate;
      _chequePhotoBase64 = widget.initialChequePhotoBase64;
      _noteCtrl.text = widget.initialNote ?? '';

      if (widget.initialCashDenominations != null) {
        for (final entry in widget.initialCashDenominations!.entries) {
          if (entry.value > 0 && _cashCountCtrls.containsKey(entry.key)) {
            _cashCountCtrls[entry.key]!.text = '${entry.value}';
          }
        }
      }
      if (widget.initialCashReturnedDenominations != null) {
        for (final entry in widget.initialCashReturnedDenominations!.entries) {
          if (entry.value > 0 && _cashReturnCtrls.containsKey(entry.key)) {
            _cashReturnCtrls[entry.key]!.text = '${entry.value}';
          }
        }
      }

      final modeAmounts = widget.initialModeAmounts;
      if (modeAmounts != null && modeAmounts.isNotEmpty) {
        for (final entry in modeAmounts.entries) {
          if (entry.value > 0.001) {
            _controllerFor(entry.key).text = _fmtInit(entry.value);
            _selectedModes.add(entry.key);
          }
        }
        return;
      }

      final initAmt = widget.initialAmount;
      if (initAmt != null && initAmt > 0.001) {
        final mode = widget.initialMode ?? PaymentMode.cash;
        _controllerFor(mode).text = _fmtInit(initAmt);
        _selectedModes.add(mode);
        return;
      }
      if (widget.prefillFullCash && widget.balanceDue > 0) {
        _cashCtrl.text = _fmtInit(widget.balanceDue);
        _selectedModes.add(PaymentMode.cash);
      }
    } finally {
      _updatingCashFromCounter = false;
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
    for (final controller in _cashReturnCtrls.values) {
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
    for (final controller in _cashReturnCtrls.values) {
      controller.dispose();
    }
    _refNoCtrl.dispose();
    _chequeNoCtrl.dispose();
    _chequeBankCtrl.dispose();
    _noteCtrl.dispose();
    _discountCtrl.dispose();
    super.dispose();
  }

  double _val(TextEditingController c) =>
      (double.tryParse(c.text.trim()) ?? 0.0).clamp(0.0, 1e12).toDouble();

  double get _cashAmt => _val(_cashCtrl);
  double get _upiAmt => _val(_upiCtrl);
  double get _bankAmt => _val(_bankCtrl);
  double get _chequeAmt => _val(_chequeCtrl);
  double get _totalReceiving => _cashAmt + _upiAmt + _bankAmt + _chequeAmt;

  Map<int, int> _cashCounts() => extractCashDenominationCounts(_cashCountCtrls);

  Map<int, int> _cashReturnCounts() =>
      extractCashDenominationCounts(_cashReturnCtrls);

  int get _cashCounterTotal =>
      netCashDenominationsTotal(_cashCounts(), _cashReturnCounts());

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
        _chequePhotoBase64 = null;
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
    final firm = widget.erpMode
        ? _receivingFirm
        : (widget.firmName == 'Manas Sales'
              ? 'Manas Sales'
              : 'Purva Enterprises');
    final modes = <PaymentMode>[
      if (_upiAmt > 0.001) PaymentMode.upi,
      if (_bankAmt > 0.001) PaymentMode.netBanking,
      if (_chequeAmt > 0.001 || _selectedModes.contains(PaymentMode.cheque))
        PaymentMode.cheque,
    ];
    if (modes.isEmpty) {
      return paymentBanksForFirm(firm, PaymentMode.netBanking);
    }
    return {
      for (final mode in modes) ...paymentBanksForFirm(firm, mode),
    }.toList();
  }

  void _submit() {
    if (_isReadingCheque) return;
    final total = _totalReceiving;
    final counts = _cashCounts();
    final returnCounts = _cashReturnCounts();
    final allowCashCounter = !widget.erpMode &&
        (widget.showCashCounter || widget.showCashCounterOnCash);
    if (((!widget.erpMode && widget.showCashCounter && widget.requireCashCounter) ||
            ((counts.isNotEmpty || returnCounts.isNotEmpty) && allowCashCounter)) &&
        _cashAmt > 0.001) {
      final err = validateCashCounterEntry(
        cashAmount: _cashAmt,
        received: counts,
        returned: returnCounts,
        requireNonEmpty: widget.showCashCounter && widget.requireCashCounter,
      );
      if (err != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(err)),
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
    final typedDis = double.tryParse(_discountCtrl.text.trim()) ?? 0.0;
    final adj = computePaymentAdjustments(
      billDue: widget.balanceDue,
      enteredAmount: total,
      typedDiscount: typedDis,
      excessAsAdvance: _excessAsAdvance,
    );
    if (total > widget.balanceDue + 0.005 && !_excessAsAdvance) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Extra amount exceeds balance due (${CurrencyFormatter.format(widget.balanceDue)}). Select Advance to carry extra to next bill.',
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
    final typedNote = _noteCtrl.text.trim();
    final combinedNote = [
      if (typedNote.isNotEmpty) typedNote,
      if (widget.erpMode && _chequeAmt > 0.001 && chqBank != null)
        'Cheque issuing bank: $chqBank',
    ].join(' | ');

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
              bankName: widget.erpMode
                  ? resolvedBank
                  : (chqBank ??
                        ((_upiAmt > 0 || _bankAmt > 0) ? resolvedBank : null)),
              chequeNumber: chq,
              referenceNumber: null,
            ),
        ];

    widget.onSubmit(
      SplitPaymentResult(
        legs: legs,
        cashDenominations:
            allowCashCounter && _cashAmt > 0.001 && counts.isNotEmpty
            ? Map.unmodifiable(counts)
            : null,
        cashReturnedDenominations:
            allowCashCounter && _cashAmt > 0.001 && returnCounts.isNotEmpty
            ? Map.unmodifiable(returnCounts)
            : null,
        chequeDate: _chequeAmt > 0.001 ? _chequeDate : null,
        chequePhotoBase64: !widget.erpMode && _chequeAmt > 0.001
            ? _chequePhotoBase64
            : null,
        note: combinedNote.isEmpty ? null : combinedNote,
        discountAmount: adj.discount,
        advanceCredited: adj.advanceCredited,
      ),
    );
  }

  Future<void> _scanChequePhoto() async {
    if (_isReadingCheque) return;
    setState(() => _isReadingCheque = true);
    try {
      final photo = await captureChequePhoto(context);
      if (photo == null || !mounted) return;
      setState(() {
        _chequePhotoBase64 = photo;
        _isReadingCheque = true;
      });
      final extracted = await ChequeOcrService.extract(photo);
      if (!mounted) return;
      setState(() {
        if (extracted.chequeNumber != null) {
          _chequeNoCtrl.text = extracted.chequeNumber!;
        }
        if (extracted.bankName != null) {
          _chequeBankCtrl.text = extracted.bankName!;
        }
        if (extracted.chequeDate != null) _chequeDate = extracted.chequeDate;
        if (extracted.amount != null &&
            extracted.amount! > 0 &&
            _chequeAmt <= 0) {
          _chequeCtrl.text = extracted.amount!.toStringAsFixed(
            extracted.amount! % 1 == 0 ? 0 : 2,
          );
        }
        _isReadingCheque = false;
      });
      final found = extracted.hasAnyField;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            found
                ? 'Cheque details extracted. Please verify before saving.'
                : 'Cheque photo saved. Enter details manually and verify before saving.',
          ),
          backgroundColor: found
              ? const Color(0xFF15803D)
              : const Color(0xFFD97706),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isReadingCheque = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not scan cheque photo: $e')),
      );
    } finally {
      if (mounted) setState(() => _isReadingCheque = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final banks = _bankOptions();
    final effectiveBank = banks.isEmpty
        ? null
        : ((_selectedBank != null && banks.contains(_selectedBank))
              ? _selectedBank
              : banks.first);
    final typedDis = double.tryParse(_discountCtrl.text.trim()) ?? 0.0;
    final adj = computePaymentAdjustments(
      billDue: widget.balanceDue,
      enteredAmount: _totalReceiving,
      typedDiscount: typedDis,
      excessAsAdvance: _excessAsAdvance,
    );
    final remainingPending = adj.remainingDue;
    final needsOnlineBankOrRef = _upiAmt > 0 || _bankAmt > 0;
    final hasChequeAmt =
        _chequeAmt > 0 || _selectedModes.contains(PaymentMode.cheque);
    final needsFirmBankSelector =
        needsOnlineBankOrRef || (widget.erpMode && hasChequeAmt);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.erpMode && widget.showCashCounter) ...[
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
                const SizedBox(height: 2),
                const Text(
                  'Select one or tap multiple modes to split (Cash + UPI / Bank / Cheque)',
                  style: TextStyle(
                    color: Color(0xFF64748B),
                    fontSize: 11,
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
                avatar: const Icon(
                  Icons.money,
                  size: 15,
                  color: Color(0xFF15803D),
                ),
                label: const Text(
                  'Full Cash',
                  style: TextStyle(fontSize: 11.5),
                ),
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
                avatar: const Icon(
                  Icons.qr_code_2,
                  size: 15,
                  color: Color(0xFF0284C7),
                ),
                label: const Text(
                  'Full UPI / Online',
                  style: TextStyle(fontSize: 11.5),
                ),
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
                  avatar: const Icon(
                    Icons.schedule_outlined,
                    size: 15,
                    color: Color(0xFFD97706),
                  ),
                  label: const Text(
                    'Credit (₹0 Now)',
                    style: TextStyle(fontSize: 11.5),
                  ),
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
                  _chequePhotoBase64 = null;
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
          if (!widget.erpMode &&
              widget.showCashCounterOnCash &&
              _cashAmt > 0.001) ...[
            const SizedBox(height: 10),
            _buildCashCounter(),
          ],
        ],
        if (needsFirmBankSelector) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (widget.erpMode)
                ...const [
                  ('Purva Enterprises', 'Purva A/c'),
                  ('Manas Sales', 'Manas A/c'),
                ].map(
                  (f) => ChoiceChip(
                    key: ValueKey('split_erp_firm_${f.$1}'),
                    label: Text(
                      f.$2,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    selected: _receivingFirm == f.$1,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => setState(() {
                      _receivingFirm = f.$1;
                      final opts = _bankOptions();
                      _selectedBank = opts.isNotEmpty ? opts.first : null;
                    }),
                  ),
                ),
              ...banks.map(
                (b) => ChoiceChip(
                  key: ValueKey('split_bank_chip_$b'),
                  label: Text(b, style: const TextStyle(fontSize: 11)),
                  selected: effectiveBank == b,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _selectedBank = b),
                ),
              ),
              if (!widget.erpMode && _upiAmt > 0)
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
              if (needsOnlineBankOrRef)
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
          if (!widget.erpMode) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const ValueKey('split_cheque_scan_button'),
              onPressed: _isReadingCheque ? null : _scanChequePhoto,
              icon: _isReadingCheque
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.document_scanner_outlined, size: 16),
              label: Text(
                _isReadingCheque
                    ? 'Reading cheque…'
                    : (_chequePhotoBase64 == null
                          ? 'Capture cheque photo'
                          : 'Retake cheque photo'),
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
          const SizedBox(height: 6),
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
                  decoration: InputDecoration(
                    labelText: widget.erpMode
                        ? 'Party Bank Name'
                        : 'Bank Name',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    border: const OutlineInputBorder(),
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
        PaymentAdjustmentControls(
          billDue: widget.balanceDue,
          enteredAmount: _totalReceiving,
          discountController: _discountCtrl,
          excessAsAdvance: _excessAsAdvance,
          availableOutletAdvance: widget.availableOutletAdvance,
          compact: widget.compact,
          onExcessModeChanged: (asAdv) =>
              setState(() => _excessAsAdvance = asAdv),
          onChanged: () => setState(() {}),
        ),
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
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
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
              if (adj.discount > 0.005) ...[
                const SizedBox(height: 3),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Outlet Dis:',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF1D4ED8),
                        ),
                      ),
                    ),
                    Text(
                      CurrencyFormatter.format(adj.discount),
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF1D4ED8),
                      ),
                    ),
                  ],
                ),
              ],
              if (adj.advanceCredited > 0.005) ...[
                const SizedBox(height: 3),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Advance (Next Bill):',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F766E),
                        ),
                      ),
                    ),
                    Text(
                      '+${CurrencyFormatter.format(adj.advanceCredited)}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF0F766E),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 3),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Remaining Due:',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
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
                onPressed: _isReadingCheque ? null : _submit,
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
    return CashCounterCard(
      controllers: _cashCountCtrls,
      returnedControllers: _cashReturnCtrls,
      cashAmount: _cashAmt,
      targetBillAmount: widget.balanceDue > 0
          ? widget.balanceDue
          : widget.billTotal,
      onChanged: _updateCashFromCounts,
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
    double availableOutletAdvance = 0.0,
    double? balanceDueOverride,
    String? subtitleNote,
    String submitLabel = 'Save & Verify',
  }) {
    final effectiveDue = balanceDueOverride ?? bill.balanceDue;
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
                                  '$shopDisplayName • Bill #${bill.billNumber} • Due ${CurrencyFormatter.format(effectiveDue)}',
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
                      if (subtitleNote != null &&
                          subtitleNote.trim().isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFFBEB),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: const Color(0xFFFCD34D),
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.info_outline_rounded,
                                size: 15,
                                color: Color(0xFFB45309),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  subtitleNote.trim(),
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF92400E),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      SplitPaymentEntryForm(
                        billTotal: bill.totalAmount,
                        balanceDue: effectiveDue,
                        firmName: bill.businessName,
                        allowZeroCredit: allowZeroCredit,
                        prefillFullCash: prefillFullCash,
                        initialAmount: initialAmount,
                        initialMode: initialMode,
                        showCashCounter: showCashCounter,
                        availableOutletAdvance: availableOutletAdvance,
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
