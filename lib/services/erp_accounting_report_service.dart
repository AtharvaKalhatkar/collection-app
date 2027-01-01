import '../models/collection_model.dart';
import '../models/debit_credit_note.dart';
import '../models/erp_billing_models.dart';
import '../models/pending_bill_model.dart';
import '../models/shop_model.dart';
import '../utils/payment_bank_options.dart';
import 'receipt_accounting_service.dart';

/// Read-only books built from the same persisted vouchers as billing/collections.
/// Historical imports without a sales invoice are opening receivables, not sales.
class ErpAccountingBooks {
  final List<ReceiptAccountingVoucher> vouchers;
  final Map<String, String> groups;
  final List<String> issues;
  const ErpAccountingBooks(this.vouchers, this.groups, this.issues);

  List<ReceiptAccountingVoucher> period(
    String firm, {
    DateTime? from,
    DateTime? to,
  }) => vouchers
      .where(
        (v) =>
            v.firm == firm &&
            (from == null || !day(v.date).isBefore(day(from))) &&
            (to == null || !day(v.date).isAfter(day(to))),
      )
      .toList();

  static DateTime day(DateTime d) => DateTime(d.year, d.month, d.day);
  String group(String firm, String ledger) =>
      groups['$firm|$ledger'] ?? 'Unclassified';

  List<AccountLedgerBalance> balances(
    String firm, {
    DateTime? from,
    DateTime? to,
  }) {
    final result = <String, AccountLedgerBalance>{};
    for (final key in groups.keys.where((k) => k.startsWith('$firm|'))) {
      final name = key.substring(firm.length + 1);
      result[name] = AccountLedgerBalance(name, group(firm, name));
    }
    for (final v in period(firm, to: to)) {
      for (final e in v.entries) {
        final row = result.putIfAbsent(
          e.ledger,
          () => AccountLedgerBalance(e.ledger, group(firm, e.ledger)),
        );
        final cents = (e.amount * 100).round();
        if (v.type == 'Opening Balance' ||
            (from != null && day(v.date).isBefore(day(from)))) {
          row.openingPaise += e.isDebit ? cents : -cents;
        } else if (e.isDebit) {
          row.debitPaise += cents;
        } else {
          row.creditPaise += cents;
        }
      }
    }
    return result.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  }
}

class AccountLedgerBalance {
  final String name;
  final String group;
  int openingPaise = 0, debitPaise = 0, creditPaise = 0;
  AccountLedgerBalance(this.name, this.group);
  int get closingPaise => openingPaise + debitPaise - creditPaise;
}

class ErpAccountingReportService {
  static ErpAccountingBooks build({
    required List<SalesBillModel> sales,
    required List<PurchaseBillModel> purchases,
    required List<CollectionModel> receipts,
    required List<PendingBillModel> pending,
    required List<TallyLedgerModel> masters,
    required List<ShopModel> shops,
    List<DebitCreditNoteModel> notes = const [],
  }) {
    final vouchers = <ReceiptAccountingVoucher>[];
    final groups = <String, String>{};
    final issues = <String>[];
    final shopNames = {for (final s in shops) s.id: s.name};
    final namesToIds = <String, Set<String>>{};
    for (final b in pending) {
      shopNames.putIfAbsent(b.shopId, () => b.shopName);
    }
    for (final c in receipts) {
      shopNames.putIfAbsent(c.shopId, () => c.shopName);
    }
    for (final e in shopNames.entries) {
      namesToIds.putIfAbsent(e.value, () => {}).add(e.key);
    }
    String baseParty(String id, String name) {
      final canonical = shopNames[id] ?? name;
      return (namesToIds[canonical]?.length ?? 0) > 1
          ? '$canonical [$id]'
          : canonical;
    }

    String party(String id, String name, BillingType type) =>
        '${baseParty(id, name)}${type == BillingType.withoutGst ? ' [Without GST]' : ''}';
    double money(double n) => (n * 100).round() / 100;
    ReceiptLedgerEntry line(
      String firm,
      String name,
      String group,
      bool dr,
      double value, [
      List<VoucherBillReference> refs = const [],
    ]) {
      groups['$firm|$name'] = group;
      return ReceiptLedgerEntry(name, dr, money(value), refs);
    }

    void add(ReceiptAccountingVoucher v) {
      if (!v.isBalanced) {
        issues.add(
          '${v.firm} / ${v.number}: unbalanced source voucher; excluded from totals.',
        );
        return;
      }
      vouchers.add(v);
    }

    List<ReceiptLedgerEntry> trade(
      String firm,
      String partyName,
      String number,
      double total,
      double taxable,
      double gst, {
      required bool sale,
      bool reversal = false,
      String? account,
      double additionalDiscount = 0,
    }) {
      final partyDr = sale != reversal;
      final taxHalf = money(gst / 2);
      final lines = <ReceiptLedgerEntry>[
        line(
          firm,
          partyName,
          sale ? 'Sundry Debtors' : 'Sundry Creditors',
          partyDr,
          total,
          [
            VoucherBillReference(
              number,
              reversal ? 'Agst Ref' : 'New Ref',
              total,
            ),
          ],
        ),
        line(
          firm,
          account ?? (sale ? 'Sales' : 'Purchases'),
          sale ? 'Sales Accounts' : 'Purchase Accounts',
          !partyDr,
          taxable,
        ),
        if (gst != 0) ...[
          line(
            firm,
            sale ? 'Output CGST' : 'Input CGST',
            'Duties & Taxes',
            !partyDr,
            taxHalf,
          ),
          line(
            firm,
            sale ? 'Output SGST' : 'Input SGST',
            'Duties & Taxes',
            !partyDr,
            money(gst - taxHalf),
          ),
        ],
      ];
      if (!sale && additionalDiscount > 0) {
        lines.add(line(firm, 'Discount Received', 'Indirect Incomes', partyDr, additionalDiscount));
      }
      final difference = money(total - money(taxable) - money(gst) + additionalDiscount);
      if (difference != 0)
        lines.add(
          line(
            firm,
            'Round Off',
            'Indirect Expenses',
            difference > 0 ? !partyDr : partyDr,
            difference.abs(),
          ),
        );
      return lines;
    }

    final activeSales = sales
        .where((b) => b.status.toLowerCase() != 'cancelled' && b.status.toLowerCase() != 'reserved')
        .toList();
    final linkedPendingIds = activeSales.map((s) => s.pendingBillId).toSet();
    String billKey(String firm, String shop, String number, BillingType type) =>
        '$firm|$shop|$number|${type.name}';
    final salesKeys = activeSales
        .map((s) => billKey(s.firm, s.shopId, s.billNumber, s.billingType))
        .toSet();
    final knownCashByBill = <String, double>{};
    for (final receipt in receipts.where((r) => !r.isBounced)) {
      for (final r in receipt.billEntries) {
        final key = billKey(
          r.businessName,
          r.shopId,
          r.billNumber,
          r.billingType,
        );
        knownCashByBill.update(
          key,
          (v) => v + r.billAppliedCashAmount,
          ifAbsent: () => r.billAppliedCashAmount,
        );
      }
    }
    final importedIds = <String>{};
    for (final b in activeSales) {
      add(
        ReceiptAccountingVoucher(
          number: b.billNumber,
          receiptId: 'sale:${b.id}',
          firm: b.firm,
          type: 'Sales',
          date: b.billDate,
          narration: '${b.shopName} • ${b.billingType.label}',
          entries: trade(
            b.firm,
            party(b.shopId, b.shopName, b.billingType),
            b.billNumber,
            b.grandTotal,
            b.subtotal,
            b.totalGst,
            sale: true,
          ),
        ),
      );
    }
    for (final b in pending.where(
      (b) => b.status.toLowerCase() != 'cancelled',
    )) {
      if (linkedPendingIds.contains(b.id) ||
          salesKeys.contains(
            billKey(b.businessName, b.shopId, b.billNumber, b.billingType),
          ))
        continue;
      importedIds.add('${b.businessName}|${b.shopId}');
      // Import records may already include receipts not available as vouchers.
      final knownCash =
          knownCashByBill[billKey(
            b.businessName,
            b.shopId,
            b.billNumber,
            b.billingType,
          )] ??
          0;
      final historicalPaid = (b.collectedAmount - knownCash).clamp(
        0.0,
        b.totalAmount,
      );
      final opening = money(b.totalAmount - historicalPaid);
      if (opening <= 0) continue;
      add(
        ReceiptAccountingVoucher(
          number: b.billNumber,
          receiptId: 'import:${b.id}',
          firm: b.businessName,
          type: 'Imported Receivable',
          date: b.invoiceDate,
          narration:
              'Imported bill opening receivable; item/tax breakup unavailable. Previously paid ${money(historicalPaid)}.',
          entries: [
            line(
              b.businessName,
              party(b.shopId, b.shopName, b.billingType),
              'Sundry Debtors',
              true,
              opening,
              [VoucherBillReference(b.billNumber, 'New Ref', opening)],
            ),
            line(
              b.businessName,
              'Imported Opening Balances',
              'Suspense A/c',
              false,
              opening,
            ),
          ],
        ),
      );
    }
    for (final b in purchases) {
      add(
        ReceiptAccountingVoucher(
          number: b.billNumber,
          receiptId: 'purchase:${b.id}',
          firm: b.firm,
          type: 'Purchase',
          date: b.purchaseDate,
          narration: b.supplierName,
          entries: trade(
            b.firm,
            b.supplierName,
            b.billNumber,
            b.grandTotal,
            b.subtotal,
            b.totalGst,
            sale: false,
            additionalDiscount: b.additionalDiscount,
          ),
        ),
      );
    }
    for (final n in notes.where((n) => n.cancelledAt == null)) {
      final sale = n.partyType == 'customer';
      final reversal = sale ? n.type == 'credit' : n.type == 'debit';
      add(
        ReceiptAccountingVoucher(
          number: n.noteNumber,
          receiptId: 'note:${n.id}',
          firm: n.firm,
          type: n.type == 'credit' ? 'Credit Note' : 'Debit Note',
          date: n.noteDate,
          narration: '${n.partyName} • ${n.referenceBillNumber ?? ''}',
          entries: trade(
            n.firm,
            sale ? party(n.partyId, n.partyName, n.billingType) : n.partyName,
            n.referenceBillNumber ?? n.noteNumber,
            n.grandTotal,
            n.subtotal,
            n.totalGst,
            sale: sale,
            reversal: reversal,
            account: n.ledger?.trim().isNotEmpty == true ? n.ledger : null,
          ),
        ),
      );
    }
    for (final original in receipts.where((c) => !c.isBounced)) {
      var c = original;
      // Existing multi-firm receipts have no explicit receiving company. Infer
      // only when their persisted bank identifies it. Never guess cash ownership.
      if (!c.isAccountingReceipt &&
          !c.isConsolidatedCash &&
          c.hasBillAllocations &&
          c.billAllocations
                  .map((a) => a.businessName ?? c.businessName)
                  .toSet()
                  .length >
              1) {
        final bank = c.bankName;
        if (c.paymentMode == PaymentMode.cash ||
            bank == null ||
            !['Union Bank', 'RSBL', 'CC Bank', 'Current Bank'].contains(bank)) {
          issues.add(
            'Receipt ${c.id}: historical mixed-firm payment has no receiving firm. Excluded from accounting; original collection is preserved.',
          );
          continue;
        }
        final firm = firmForPaymentBank(bank);
        final id = 'legacy-${c.id}';
        final other = c.billAllocations
            .where((a) => a.businessName != firm)
            .toList();
        c = c.copyWith(
          businessName: firm,
          isAccountingReceipt: true,
          billAllocations: c.billAllocations
              .map(
                (a) => BillPaymentAllocation.fromJson({
                  ...a.toJson(),
                  if (a.businessName != firm) 'journalId': id,
                }),
              )
              .toList(),
          interFirmJournals: [
            InterFirmJournal(
              id: id,
              number: 'AUTO-${c.id}',
              targetFirm: other.first.businessName!,
              date: c.collectedAt,
              amount: other.fold<double>(0, (s, a) => s + a.amount),
              narration:
                  'Historical payment allocated using its recorded receiving bank',
              createdBy: c.salesmanName,
            ),
          ],
        );
      }
      try {
        for (final v in ReceiptAccountingService.vouchers(
          c,
          partyName: (_) => baseParty(c.shopId, c.shopName),
        )) {
          for (final e in v.entries) {
            final group = e.ledger.endsWith('Inter-firm Current A/c')
                ? 'Branch / Divisions'
                : e.ledger == 'Cash'
                ? 'Cash-in-Hand'
                : e.ledger == 'Cheques Awaiting Clearance'
                ? 'Current Assets'
                : e.ledger == 'Discount Allowed'
                ? 'Indirect Expenses'
                : [
                    'Union Bank',
                    'RSBL',
                    'CC Bank',
                    'Current Bank',
                  ].contains(e.ledger)
                ? 'Bank Accounts'
                : 'Sundry Debtors';
            groups['${v.firm}|${e.ledger}'] = group;
          }
          add(v);
        }
      } catch (_) {
        issues.add(
          'Receipt ${c.id}: allocation totals need reconciliation; excluded from accounting.',
        );
      }
    }
    for (final m in masters) {
      final name = m.linkedShopId != null
          ? baseParty(m.linkedShopId!, m.name)
          : m.name;
      groups['${m.firm}|$name'] = m.groupName;
      if (m.openingBalance == 0) continue;
      if (m.linkedShopId != null &&
          importedIds.contains('${m.firm}|${m.linkedShopId}')) {
        issues.add(
          '${m.firm} / $name: ledger opening balance overlaps imported bills. Imported bill detail is used; reconcile the master opening balance.',
        );
        continue;
      }
      final dr = m.openingBalanceDrCr.toLowerCase() == 'dr';
      add(
        ReceiptAccountingVoucher(
          number: 'OPEN-${m.id}',
          receiptId: 'opening:${m.id}',
          firm: m.firm,
          type: 'Opening Balance',
          date: DateTime(1900),
          narration: 'Ledger master opening balance',
          entries: [
            line(m.firm, name, m.groupName, dr, m.openingBalance.abs()),
            line(
              m.firm,
              'Opening Balance Difference',
              'Suspense A/c',
              !dr,
              m.openingBalance.abs(),
            ),
          ],
        ),
      );
    }
    vouchers.sort((a, b) {
      final d = a.date.compareTo(b.date);
      return d != 0 ? d : a.number.compareTo(b.number);
    });
    return ErpAccountingBooks(vouchers, groups, issues);
  }
}
