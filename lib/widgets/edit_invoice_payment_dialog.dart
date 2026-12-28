import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/bill_summary.dart';
import '../models/collection_model.dart';
import '../providers/collection_provider.dart';
import '../utils/currency_formatter.dart';
import '../utils/theme.dart';
import 'split_payment_sheet.dart';

/// Modal editor allowing Super Admin and Akash to modify recorded invoice
/// payments (amount, payment mode/split, cash notes, discount, advance,
/// cheque/UTR reference, remarks, and collection date).
class EditInvoicePaymentDialog extends StatefulWidget {
  final BillSummary bill;

  const EditInvoicePaymentDialog({super.key, required this.bill});

  static Future<bool?> show(BuildContext context, BillSummary bill) {
    return showDialog<bool>(
      context: context,
      builder: (_) => EditInvoicePaymentDialog(bill: bill),
    );
  }

  @override
  State<EditInvoicePaymentDialog> createState() =>
      _EditInvoicePaymentDialogState();
}

class _EditInvoicePaymentDialogState extends State<EditInvoicePaymentDialog> {
  late DateTime _collectionDate;
  late final List<CollectionModel> _directMatches;
  late final bool _hasAllocatedConflict;
  late final Map<PaymentMode, double> _initialModeAmounts;
  late final Map<int, int>? _initialCashDenominations;
  late final Map<int, int>? _initialCashReturnedDenominations;
  late final double _initialDiscount;
  late final String? _initialBankName;
  late final String? _initialRefNo;
  late final String? _initialChequeBankName;
  late final String? _initialChequeNo;
  late final DateTime? _initialChequeDate;
  late final String? _initialChequePhoto;
  late final String? _initialNote;
  bool _isSaving = false;

  static String? _stripAutoChequeDateNote(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final parts = raw
        .split('|')
        .map((p) => p.trim())
        .where(
          (p) =>
              p.isNotEmpty && !p.toLowerCase().startsWith('cheque date:'),
        )
        .toList();
    return parts.isEmpty ? null : parts.join(' | ');
  }

  @override
  void initState() {
    super.initState();
    final provider = context.read<CollectionProvider>();
    final bill = widget.bill;
    final targetBillNum = bill.billNumber.trim().toLowerCase();
    final targetFirm = bill.businessName.trim().toLowerCase();
    final targetShopId = bill.shopId.trim().toLowerCase();

    bool matches(
      String shopId,
      String firm,
      String billNo,
      BillingType billingType,
    ) {
      if (firm.trim().toLowerCase() != targetFirm) return false;
      if (billNo.trim().toLowerCase() != targetBillNum) return false;
      if (billingType != bill.billingType) return false;
      if (targetShopId.isEmpty) return shopId.trim().isEmpty;
      return shopId.trim().toLowerCase() == targetShopId;
    }

    _hasAllocatedConflict = provider.collections.any(
      (c) =>
          c.hasBillAllocations &&
          (targetShopId.isEmpty ||
              c.shopId.trim().toLowerCase() == targetShopId) &&
          c.billAllocations.any(
            (a) =>
                (a.businessName ?? c.businessName).trim().toLowerCase() ==
                    targetFirm &&
                a.billNumber.trim().toLowerCase() == targetBillNum &&
                a.billingType == bill.billingType,
          ),
    );

    _directMatches =
        provider.collections
            .where(
              (c) =>
                  !c.hasBillAllocations &&
                  matches(
                    c.shopId,
                    c.businessName,
                    c.billNumber,
                    c.billingType,
                  ),
            )
            .toList()
          ..sort((a, b) => b.collectedAt.compareTo(a.collectedAt));

    _collectionDate = _directMatches.isNotEmpty
        ? _directMatches.first.collectedAt
        : bill.lastPaymentDate;

    final modeTotals = <PaymentMode, double>{};
    final cashNotes = <int, int>{};
    final cashReturnedNotes = <int, int>{};
    double discountTotal = 0.0;
    String? bankName;
    String? refNo;
    String? chqBank;
    String? chqNo;
    DateTime? chqDate;
    String? chqPhoto;
    String? note;

    for (final c in _directMatches) {
      if (c.isBounced) continue;
      if (c.receivedAmount > 0.001) {
        modeTotals[c.paymentMode] =
            (modeTotals[c.paymentMode] ?? 0.0) + c.receivedAmount;
      }
      discountTotal += c.discountAmount;
      if (c.paymentMode == PaymentMode.cash && c.cashDenominations != null) {
        for (final entry in c.cashDenominations!.entries) {
          if (entry.value > 0) {
            cashNotes[entry.key] = (cashNotes[entry.key] ?? 0) + entry.value;
          }
        }
      }
      if (c.paymentMode == PaymentMode.cash &&
          c.cashReturnedDenominations != null) {
        for (final entry in c.cashReturnedDenominations!.entries) {
          if (entry.value > 0) {
            cashReturnedNotes[entry.key] =
                (cashReturnedNotes[entry.key] ?? 0) + entry.value;
          }
        }
      }
      if (c.paymentMode == PaymentMode.upi ||
          c.paymentMode == PaymentMode.netBanking) {
        if (bankName == null && (c.bankName?.trim().isNotEmpty ?? false)) {
          bankName = c.bankName!.trim();
        }
        if (refNo == null && (c.referenceNumber?.trim().isNotEmpty ?? false)) {
          refNo = c.referenceNumber!.trim();
        }
      }
      if (c.paymentMode == PaymentMode.cheque) {
        if (chqBank == null && (c.bankName?.trim().isNotEmpty ?? false)) {
          chqBank = c.bankName!.trim();
        }
        if (chqNo == null && (c.chequeNumber?.trim().isNotEmpty ?? false)) {
          chqNo = c.chequeNumber!.trim();
        }
        chqDate ??= c.chequeDate;
        if (chqPhoto == null && c.allPhotos.isNotEmpty) {
          chqPhoto = c.allPhotos.first;
        }
      }
      note ??= _stripAutoChequeDateNote(c.remarks);
    }

    if (_directMatches.isEmpty && bill.totalCollected > 0.005) {
      modeTotals[PaymentMode.cash] = bill.totalCollected;
    }

    final cashSum = modeTotals[PaymentMode.cash] ?? 0.0;
    final notesValue = cashNotes.entries.fold<int>(
      0,
      (s, e) => s + (e.key * e.value),
    );
    final returnedValue = cashReturnedNotes.entries.fold<int>(
      0,
      (s, e) => s + (e.key * e.value),
    );
    final netMatched = (notesValue - returnedValue - cashSum).abs() <= 0.50;
    _initialModeAmounts = modeTotals;
    _initialCashDenominations = (cashNotes.isNotEmpty && netMatched)
        ? cashNotes
        : null;
    _initialCashReturnedDenominations =
        (cashReturnedNotes.isNotEmpty && netMatched)
        ? cashReturnedNotes
        : null;
    _initialDiscount = discountTotal > 0.001
        ? discountTotal
        : bill.discountAmount;
    _initialBankName = bankName;
    _initialRefNo = refNo;
    _initialChequeBankName = chqBank;
    _initialChequeNo = chqNo;
    _initialChequeDate = chqDate;
    _initialChequePhoto = chqPhoto;
    _initialNote = note;
  }

  Future<void> _pickCollectionDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _collectionDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 2),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _collectionDate = DateTime(
        picked.year,
        picked.month,
        picked.day,
        _collectionDate.hour,
        _collectionDate.minute,
        _collectionDate.second,
      );
    });
  }

  Future<void> _handleSubmit(SplitPaymentResult result) async {
    if (_isSaving) return;
    setState(() => _isSaving = true);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      await context.read<CollectionProvider>().editInvoicePayment(
        bill: widget.bill,
        splits: result.legs,
        collectionDate: _collectionDate,
        discountAmount: result.discountAmount,
        advanceCredited: result.advanceCredited,
        chequeDate: result.chequeDate,
        chequePhotoBase64: result.chequePhotoBase64,
        remarks: result.note,
        cashDenominations: result.cashDenominations,
        cashReturnedDenominations: result.cashReturnedDenominations,
      );
      if (!mounted) return;
      navigator.pop(true);
      messenger.showSnackBar(
        SnackBar(
          content: Text('Payment updated for Bill #${widget.bill.billNumber}'),
          backgroundColor: const Color(0xFF15803D),
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text('$e'.replaceFirst('Bad state: ', '')),
          backgroundColor: const Color(0xFFB91C1C),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.read<CollectionProvider>();
    final bill = widget.bill;
    final editableDue = (bill.billTotal - bill.advanceAmount)
        .clamp(0.0, double.infinity)
        .toDouble();
    final availableAdvance = provider.getAvailableAdvanceForShop(
      bill.shopId,
      firm: bill.businessName,
      billingType: bill.billingType,
    );

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 500,
          maxHeight: MediaQuery.sizeOf(context).height * 0.90,
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              top: 14,
              bottom: MediaQuery.viewInsetsOf(context).bottom + 14,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(7),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          Icons.edit_note_rounded,
                          color: Color(0xFF1D4ED8),
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Edit Payment',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                            Text(
                              '${provider.formatOutletDisplay(bill.shopName)} • Bill #${bill.billNumber}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF475569),
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, size: 20),
                        visualDensity: VisualDensity.compact,
                        onPressed: _isSaving
                            ? null
                            : () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.border),
                    ),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.getBusinessLightColor(
                              bill.businessName,
                            ),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: AppTheme.getBusinessBorderColor(
                                bill.businessName,
                              ),
                              width: 0.8,
                            ),
                          ),
                          child: Text(
                            bill.businessName == 'Purva Enterprises'
                                ? 'PURVA'
                                : (bill.businessName == 'Manas Sales'
                                      ? 'MANAS'
                                      : bill.businessName),
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.getBusinessTextColor(
                                bill.businessName,
                              ),
                            ),
                          ),
                        ),
                        Text(
                          'Bill: ${CurrencyFormatter.format(bill.billTotal)}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (bill.advanceAmount > 0.005)
                          Text(
                            'Prior Adv: ${CurrencyFormatter.format(bill.advanceAmount)}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F766E),
                            ),
                          ),
                        Text(
                          'Paid Now: ${CurrencyFormatter.format(bill.totalCollected)}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.cashColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (_hasAllocatedConflict) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF2F2),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFFCA5A5)),
                      ),
                      child: const Text(
                        'This invoice was settled in a combined multi-bill receipt. Edit or delete that combined receipt from the Daily tab / Receipt Register first.',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF991B1B),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Close'),
                    ),
                  ] else ...[
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text(
                          'Payment Date:',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF334155),
                          ),
                        ),
                        OutlinedButton.icon(
                          key: const ValueKey('edit_payment_date_btn'),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                          ),
                          onPressed: _isSaving ? null : _pickCollectionDate,
                          icon: const Icon(Icons.calendar_today, size: 14),
                          label: Text(
                            DateFormat('dd MMM yyyy').format(_collectionDate),
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_directMatches.length > 1)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFFBEB),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: const Color(0xFFFCD34D),
                            ),
                          ),
                          child: Text(
                            'Combining ${_directMatches.length} payment entries on this bill. Saving replaces them with the breakdown below.',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF92400E),
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: 10),
                    SplitPaymentEntryForm(
                      billTotal: bill.billTotal,
                      balanceDue: editableDue,
                      firmName: bill.businessName,
                      allowZeroCredit: true,
                      prefillFullCash: false,
                      showCashCounter: true,
                      showCashCounterOnCash: true,
                      requireCashCounter: false,
                      availableOutletAdvance: availableAdvance,
                      initialModeAmounts: _initialModeAmounts,
                      initialCashDenominations: _initialCashDenominations,
                      initialCashReturnedDenominations:
                          _initialCashReturnedDenominations,
                      initialDiscount: _initialDiscount,
                      initialBankName: _initialBankName,
                      initialReferenceNumber: _initialRefNo,
                      initialChequeBankName: _initialChequeBankName,
                      initialChequeNumber: _initialChequeNo,
                      initialChequeDate: _initialChequeDate,
                      initialChequePhotoBase64: _initialChequePhoto,
                      initialNote: _initialNote,
                      submitLabel: _isSaving
                          ? 'Saving...'
                          : 'Save Payment Changes',
                      onCancel: _isSaving
                          ? null
                          : () => Navigator.of(context).pop(),
                      onSubmit: _handleSubmit,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
