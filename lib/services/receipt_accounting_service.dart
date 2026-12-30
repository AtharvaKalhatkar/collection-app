import '../models/collection_model.dart';

class VoucherBillReference {
  final String name;
  final String type;
  final double amount;
  const VoucherBillReference(this.name, this.type, this.amount);
}

class ReceiptLedgerEntry {
  final String ledger;
  final bool isDebit;
  final double amount;
  final List<VoucherBillReference> references;
  const ReceiptLedgerEntry(
    this.ledger,
    this.isDebit,
    this.amount, [
    this.references = const [],
  ]);
}

class ReceiptAccountingVoucher {
  final String number;
  final String receiptId;
  final String firm;
  final String type;
  final DateTime date;
  final String narration;
  final List<ReceiptLedgerEntry> entries;
  const ReceiptAccountingVoucher({
    required this.number,
    required this.receiptId,
    required this.firm,
    required this.type,
    required this.date,
    required this.narration,
    required this.entries,
  });
  double get debit =>
      entries.where((e) => e.isDebit).fold(0.0, (s, e) => s + e.amount);
  double get credit =>
      entries.where((e) => !e.isDebit).fold(0.0, (s, e) => s + e.amount);
  bool get isBalanced => (debit * 100).round() == (credit * 100).round();
}

/// Shared by the accounting register and Tally export: never turn a journal
/// allocation into a second bank receipt in the destination firm's books.
class ReceiptAccountingService {
  static String interFirmLedger(String firm) =>
      '$firm - Inter-firm Current A/c';

  /// Only allocations made with the original payment belong in its receipt.
  /// Later/manual transfers retain their own date and paired journals.
  static List<InterFirmJournal> directInterFirmJournals(CollectionModel c) => c
      .interFirmJournals
      .where(
        (j) =>
            j.number.startsWith('AUTO-') &&
            j.date.year == c.collectedAt.year &&
            j.date.month == c.collectedAt.month &&
            j.date.day == c.collectedAt.day,
      )
      .toList();

  static List<ReceiptAccountingVoucher> vouchers(
    CollectionModel receipt, {
    String Function(String)? partyName,
    bool legacyInterFirmLayout = false,
  }) {
    if (receipt.isBounced) return const [];
    if (receipt.isConsolidatedCash) {
      if (receipt.paymentMode != PaymentMode.cash ||
          receipt.isAccountingReceipt ||
          receipt.hasInterFirmJournals ||
          receipt.billAllocations.any((a) => a.journalId != null)) {
        throw StateError('Invalid consolidated cash receipt ${receipt.id}.');
      }
      final firms = receipt.billAllocations
          .map((a) => a.businessName ?? receipt.businessName)
          .toSet();
      if (firms.length > 1) {
        final portions = firms.map((f) => receipt.forBusiness(f)!).toList();
        if ((portions.fold<double>(0, (s, c) => s + c.receivedAmount) * 100)
                .round() !=
            (receipt.receivedAmount * 100).round()) {
          throw StateError(
            'Cash allocations do not match receipt ${receipt.id}.',
          );
        }
        return [
          for (final portion in portions)
            ...vouchers(
              portion.copyWith(isConsolidatedCash: false),
              partyName: partyName,
              legacyInterFirmLayout: legacyInterFirmLayout,
            ),
        ];
      }
    }
    final c = receipt;
    String party(BillingType type) =>
        '${partyName?.call(c.shopName) ?? c.shopName}${type == BillingType.withoutGst ? ' [Without GST]' : ''}';
    final ordinary = c.billAllocations
        .where((a) => a.journalId == null)
        .toList();
    if (ordinary.isEmpty &&
        c.billAllocations.isEmpty &&
        c.billNumber.isNotEmpty) {
      ordinary.add(
        BillPaymentAllocation(
          pendingBillId: '',
          billNumber: c.billNumber,
          billingType: c.billingType,
          billAmount: c.billAmount,
          amount: c.billAppliedCashAmount,
          discountAmount: c.discountAmount,
          balanceRemaining: c.balanceAmount,
          billDate: c.billDate,
        ),
      );
    }
    final direct = legacyInterFirmLayout
        ? <InterFirmJournal>[]
        : directInterFirmJournals(c);
    final directIds = direct.map((j) => j.id).toSet();
    final originalAdvance =
        c.advanceCredited +
        c.interFirmJournals
            .where((j) => !directIds.contains(j.id))
            .fold<double>(0, (s, j) => s + j.amount);
    final receivingBank = c.paymentMode == PaymentMode.cash
        ? 'Cash'
        : (c.bankName?.trim().isNotEmpty == true
              ? c.bankName!
              : c.businessName == 'Purva Enterprises'
              ? 'Union Bank'
              : 'CC Bank');
    final heldCheque =
        c.paymentMode == PaymentMode.cheque &&
        (c.isAwaitingClearance || c.chequeClearedAt != null);
    final bank = heldCheque ? 'Cheques Awaiting Clearance' : receivingBank;
    final receiptLines = <ReceiptLedgerEntry>[
      ReceiptLedgerEntry(bank, true, c.receivedAmount),
    ];
    final ownDiscount = ordinary.fold<double>(
      0,
      (s, a) => s + a.discountAmount,
    );
    if (ownDiscount > 0) {
      receiptLines.add(
        ReceiptLedgerEntry('Discount Allowed', true, ownDiscount),
      );
    }
    for (final type in BillingType.values) {
      final rows = ordinary.where((a) => a.billingType == type).toList();
      final advance = type == c.billingType ? originalAdvance : 0.0;
      final amount = rows.fold<double>(
        advance,
        (s, a) => s + a.amount + a.discountAmount,
      );
      if (amount <= 0) continue;
      receiptLines.add(
        ReceiptLedgerEntry(party(type), false, amount, [
          for (final a in rows)
            VoucherBillReference(
              a.billNumber,
              'Agst Ref',
              a.amount + a.discountAmount,
            ),
          if (advance > 0) VoucherBillReference('', 'On Account', advance),
        ]),
      );
    }
    for (final j in direct) {
      receiptLines.add(
        ReceiptLedgerEntry(interFirmLedger(j.targetFirm), false, j.amount, [
          VoucherBillReference(j.number, 'New Ref', j.amount),
        ]),
      );
    }
    final result = <ReceiptAccountingVoucher>[
      ReceiptAccountingVoucher(
        number: 'RC-${c.id}',
        receiptId: c.id,
        firm: c.businessName,
        type: 'Receipt',
        date: c.collectedAt,
        narration: [
          'Received from ${c.shopName}',
          'By ${c.salesmanName}',
          if (c.referenceNumber?.isNotEmpty == true)
            'Ref: ${c.referenceNumber}',
          if (c.chequeNumber?.isNotEmpty == true) 'Cheque: ${c.chequeNumber}',
          if (c.remarks?.isNotEmpty == true) c.remarks!,
        ].join(' | '),
        entries: receiptLines,
      ),
    ];
    for (final j in c.interFirmJournals) {
      final allocated = c.billAllocations
          .where((a) => a.journalId == j.id)
          .toList();
      final narration =
          '${j.narration} | Receipt RC-${c.id} | ${c.shopName} | By ${j.createdBy}';
      if (!directIds.contains(j.id)) {
        result.add(
          ReceiptAccountingVoucher(
            number: j.number,
            receiptId: c.id,
            firm: c.businessName,
            type: 'Journal',
            date: j.date,
            narration: narration,
            entries: [
              ReceiptLedgerEntry(party(c.billingType), true, j.amount, [
                VoucherBillReference('', 'On Account', j.amount),
              ]),
              ReceiptLedgerEntry(
                interFirmLedger(j.targetFirm),
                false,
                j.amount,
                [VoucherBillReference(j.number, 'New Ref', j.amount)],
              ),
            ],
          ),
        );
      }
      result.add(
        ReceiptAccountingVoucher(
          number: j.number,
          receiptId: c.id,
          firm: j.targetFirm,
          type: 'Journal',
          date: j.date,
          narration: narration,
          entries: [
            ReceiptLedgerEntry(
              interFirmLedger(c.businessName),
              true,
              j.amount,
              [VoucherBillReference(j.number, 'New Ref', j.amount)],
            ),
            if (allocated.any((a) => a.discountAmount > 0))
              ReceiptLedgerEntry(
                'Discount Allowed',
                true,
                allocated.fold<double>(0, (s, a) => s + a.discountAmount),
              ),
            for (final type in BillingType.values)
              if (allocated.any((a) => a.billingType == type))
                ReceiptLedgerEntry(
                  party(type),
                  false,
                  allocated
                      .where((a) => a.billingType == type)
                      .fold(0.0, (s, a) => s + a.amount + a.discountAmount),
                  [
                    for (final a in allocated.where(
                      (a) => a.billingType == type,
                    ))
                      VoucherBillReference(
                        a.billNumber,
                        'Agst Ref',
                        a.amount + a.discountAmount,
                      ),
                  ],
                ),
          ],
        ),
      );
    }
    if (heldCheque &&
        c.chequeClearedAt != null &&
        c.receiptStatus == 'cleared') {
      result.add(
        ReceiptAccountingVoucher(
          number: 'CLR-${c.id}',
          receiptId: c.id,
          firm: c.businessName,
          type: 'Contra',
          date: c.chequeClearedAt!,
          narration:
              'Cheque ${c.chequeNumber ?? ""} cleared • Receipt RC-${c.id}',
          entries: [
            ReceiptLedgerEntry(receivingBank, true, c.receivedAmount),
            ReceiptLedgerEntry(
              'Cheques Awaiting Clearance',
              false,
              c.receivedAmount,
            ),
          ],
        ),
      );
    }
    for (final voucher in result) {
      if (!voucher.isBalanced) {
        throw StateError('Unbalanced voucher ${voucher.number}.');
      }
    }
    return result;
  }
}
