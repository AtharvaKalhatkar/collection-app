import '../services/order_catalog_service.dart';
import '../utils/marathi_search_helper.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/collection_model.dart';
import '../providers/collection_provider.dart';
import '../services/erp_accounting_report_service.dart';
import '../services/receipt_accounting_service.dart';
import '../services/tally_integration_service.dart';
import '../utils/file_download/file_download.dart';
import '../screens/collection_details_dialog.dart';
import 'erp_scheme_calculation_panel.dart';
import 'tally_ledger_browser_panel.dart';

class ErpAccountingPanel extends StatefulWidget {
  final ValueNotifier<String>? firmNotifier;
  const ErpAccountingPanel({super.key, this.firmNotifier});
  @override
  State<ErpAccountingPanel> createState() => _ErpAccountingPanelState();
}

class _ReportRow {
  final List<String> values;
  final ReceiptAccountingVoucher? voucher;
  const _ReportRow(this.values, [this.voucher]);
}

class _ErpAccountingPanelState extends State<ErpAccountingPanel> {
  static const reports = [
    'Ledger balances',
    'Ledger statement',
    'Day book',
    'Trial balance',
    'Sales register',
    'Party-wise sales',
    'Item-wise sales',
    'Purchase register',
    'Receivables',
    'Cash & bank book',
    'Inter-firm accounts',
    'GST summary',
    'Income & expense activity',
    'Balance sheet overview',
    'Payables',
    'Stock summary',
    'Debit / Credit notes',
    'Monthly sales',
    'Scheme calculation',
  ];
  String _firm = 'Purva Enterprises', _report = reports.first, _query = '';
  String? _ledger;
  DateTimeRange? _period;
  BillingType? _billingType;
  CollectionProvider? _provider;
  ErpAccountingBooks? _cachedBooks;
  final _horizontal = ScrollController();
  late final ValueNotifier<String> _accountingFirmNotifier;
  @override
  void initState() {
    super.initState();
    _firm = widget.firmNotifier?.value == 'Manas Sales'
        ? 'Manas Sales'
        : 'Purva Enterprises';
    _accountingFirmNotifier = ValueNotifier<String>(_firm);
    widget.firmNotifier?.addListener(_firmChanged);
  }

  @override
  void didUpdateWidget(covariant ErpAccountingPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.firmNotifier != widget.firmNotifier) {
      oldWidget.firmNotifier?.removeListener(_firmChanged);
      widget.firmNotifier?.addListener(_firmChanged);
      _firmChanged();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final p = context.read<CollectionProvider>();
    if (_provider != p) {
      _provider?.removeListener(_dataChanged);
      _provider = p;
      _cachedBooks = null;
      p.addListener(_dataChanged);
    }
  }

  void _dataChanged() {
    if (mounted) setState(() => _cachedBooks = null);
  }

  void _firmChanged() {
    if (mounted) {
      final next = widget.firmNotifier?.value == 'Manas Sales'
          ? 'Manas Sales'
          : 'Purva Enterprises';
      _accountingFirmNotifier.value = next;
      setState(() {
        _firm = next;
        _ledger = null;
      });
    }
  }

  @override
  void dispose() {
    widget.firmNotifier?.removeListener(_firmChanged);
    _provider?.removeListener(_dataChanged);
    _accountingFirmNotifier.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  // Format only the presentation; raw ledger names remain the accounting keys.
  String display(String text) => _provider!.formatBillingDisplay(text);

  String money(num value) => NumberFormat('#,##0.00', 'en_IN').format(value);
  String balance(int paise) =>
      '${money(paise.abs() / 100)} ${paise < 0 ? 'Cr' : 'Dr'}';
  String date(DateTime d) => DateFormat('dd MMM yyyy').format(d);
  bool inPeriod(DateTime d) =>
      _period == null ||
      (!ErpAccountingBooks.day(d).isBefore(_period!.start) &&
          !ErpAccountingBooks.day(d).isAfter(_period!.end));

  Future<void> _detail(ReceiptAccountingVoucher v) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${v.type} • ${v.number}'),
        content: SizedBox(
          width: 650,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${v.firm} • ${date(v.date)}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                Text(display(v.narration)),
                const Divider(),
                for (final e in v.entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${e.isDebit ? 'Dr' : 'Cr'}  ${display(e.ledger)}   ₹${money(e.amount)}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        for (final ref in e.references)
                          Text(
                            '${ref.type} • ${ref.name.isEmpty ? 'On Account' : ref.name} • ₹${money(ref.amount)}',
                            style: const TextStyle(fontSize: 12),
                          ),
                      ],
                    ),
                  ),
                const Divider(),
                Text('Debit ₹${money(v.debit)}  =  Credit ₹${money(v.credit)}'),
              ],
            ),
          ),
        ),
        actions: [
          if (_provider!.collections.any((c) => c.id == v.receiptId))
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                showDialog<void>(
                  context: context,
                  builder: (_) => CollectionDetailsDialog(
                    collection: _provider!.collections.firstWhere(
                      (c) => c.id == v.receiptId,
                    ),
                  ),
                );
              },
              child: const Text('Original receipt'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = _provider!;
    final books = _cachedBooks ??= ErpAccountingReportService.build(
      sales: p.salesBills,
      purchases: p.purchaseBills,
      receipts: p.collections,
      pending: p.allPendingBills,
      masters: p.tallyLedgers,
      shops: p.allShops,
      notes: [...p.creditNotes, ...p.debitNotes],
    );
    final balances = books.balances(
      _firm,
      from: _period?.start,
      to: _period?.end,
    );
    final vouchers = books.period(
      _firm,
      from: _period?.start,
      to: _period?.end,
    );
    final ledgerNames = balances.map((b) => b.name).toList();
    final selectedLedger = ledgerNames.contains(_ledger) ? _ledger : null;
    var headers = <String>[];
    var rows = <_ReportRow>[];
    String note =
        'Select a row to open its voucher. All amounts belong to $_firm.';
    final isSales = [
      'Sales register',
      'Party-wise sales',
      'Item-wise sales',
      'Monthly sales',
    ].contains(_report);
    final sales = p.salesBills
        .where(
          (b) =>
              b.firm == _firm &&
              b.status.toLowerCase() != 'cancelled' &&
              inPeriod(b.billDate) &&
              (_billingType == null || b.billingType == _billingType),
        )
        .toList();
    final hasLedger = _report == 'Ledger statement';
    switch (_report) {
      case 'Ledger balances':
      case 'Trial balance':
      case 'Cash & bank book':
      case 'Inter-firm accounts':
      case 'Balance sheet overview':
      case 'Payables':
        headers = ['Ledger', 'Group', 'Opening', 'Debit', 'Credit', 'Closing'];
        var filtered = balances;
        if (_report == 'Payables') {
          filtered = balances
              .where((b) => b.group == 'Sundry Creditors')
              .toList();
          note =
              'Supplier balances from recorded purchases, notes and openings. Supplier payments made outside this ERP are not included.';
        }
        if (_report == 'Cash & bank book')
          filtered = balances
              .where(
                (b) =>
                    ['Bank Accounts', 'Cash-in-Hand'].contains(b.group) ||
                    b.name == 'Cheques Awaiting Clearance',
              )
              .toList();
        if (_report == 'Inter-firm accounts')
          filtered = balances
              .where((b) => b.group == 'Branch / Divisions')
              .toList();
        if (_report == 'Balance sheet overview') {
          filtered = balances
              .where(
                (b) => ![
                  'Sales Accounts',
                  'Purchase Accounts',
                  'Indirect Expenses',
                  'Indirect Incomes',
                  'Direct Expenses',
                  'Direct Incomes',
                ].contains(b.group),
              )
              .toList();
          note =
              'Provisional balance overview from recorded vouchers. Opening stock valuation, unrecorded expenses/payments and year-end adjustments are not included. This is not a finalized balance sheet.';
        }
        rows = filtered
            .map(
              (b) => _ReportRow([
                b.name,
                b.group,
                balance(b.openingPaise),
                money(b.debitPaise / 100),
                money(b.creditPaise / 100),
                balance(b.closingPaise),
              ]),
            )
            .toList();
        if (_report == 'Trial balance') {
          final dr = balances.fold<int>(
            0,
            (s, b) => s + (b.closingPaise > 0 ? b.closingPaise : 0),
          );
          final cr = balances.fold<int>(
            0,
            (s, b) => s + (b.closingPaise < 0 ? -b.closingPaise : 0),
          );
          note =
              'Closing debit ₹${money(dr / 100)} • Closing credit ₹${money(cr / 100)} • Difference ₹${money((dr - cr) / 100)}. Opening/import differences remain visible in Suspense accounts.';
        }
        break;
      case 'Ledger statement':
        headers = [
          'Date',
          'Voucher',
          'Type',
          'Particulars / Bill reference',
          'Debit',
          'Credit',
          'Balance',
        ];
        final b = balances.where((b) => b.name == selectedLedger).firstOrNull;
        var running = b?.openingPaise ?? 0;
        if (b != null)
          rows.add(
            _ReportRow([
              '',
              'Opening balance',
              '',
              '',
              '',
              '',
              balance(running),
            ]),
          );
        for (final v in vouchers.where((v) => v.type != 'Opening Balance')) {
          for (final e in v.entries.where((e) => e.ledger == selectedLedger)) {
            final cents = (e.amount * 100).round();
            running += e.isDebit ? cents : -cents;
            rows.add(
              _ReportRow([
                date(v.date),
                v.number,
                v.type,
                '${v.narration}\n${e.references.map((r) => '${r.type}: ${r.name}').join(', ')}',
                e.isDebit ? money(e.amount) : '',
                !e.isDebit ? money(e.amount) : '',
                balance(running),
              ], v),
            );
          }
        }
        note = selectedLedger == null
            ? 'Select a ledger to view its opening balance, transactions and running balance.'
            : '$selectedLedger • Closing ${balance(running)}';
        break;
      case 'Day book':
        headers = ['Date', 'Voucher', 'Type', 'Particulars', 'Debit', 'Credit'];
        rows = vouchers
            .where((v) => v.type != 'Opening Balance')
            .map(
              (v) => _ReportRow([
                date(v.date),
                v.number,
                v.type,
                v.narration,
                money(v.debit),
                money(v.credit),
              ], v),
            )
            .toList();
        break;
      case 'Sales register':
        headers = [
          'Date',
          'Invoice',
          'Party ledger',
          'Billing type',
          'Taxable',
          'GST',
          'Invoice total',
        ];
        rows = sales
            .map(
              (b) => _ReportRow(
                [
                  date(b.billDate),
                  b.billNumber,
                  b.shopName,
                  b.billingType.label,
                  money(b.subtotal),
                  money(b.totalGst),
                  money(b.grandTotal),
                ],
                vouchers
                    .where((v) => v.receiptId == 'sale:${b.id}')
                    .firstOrNull,
              ),
            )
            .toList();
        note =
            '${sales.length} invoices • Invoice total ₹${money(sales.fold<double>(0, (s, b) => s + b.grandTotal))}. Imported opening receivables are excluded from sales.';
        break;
      case 'Party-wise sales':
        headers = [
          'Party ledger',
          'Billing type',
          'Invoices',
          'Taxable',
          'GST',
          'Invoice total',
        ];
        final grouped = <String, List<dynamic>>{};
        for (final b in sales) {
          final row = grouped.putIfAbsent(
            '${b.shopId}|${b.billingType.name}',
            () => [b.shopName, b.billingType.label, 0, 0.0, 0.0, 0.0],
          );
          row[2]++;
          row[3] += b.subtotal;
          row[4] += b.totalGst;
          row[5] += b.grandTotal;
        }
        rows = grouped.values
            .map(
              (r) => _ReportRow([
                r[0],
                r[1],
                '${r[2]}',
                money(r[3]),
                money(r[4]),
                money(r[5]),
              ]),
            )
            .toList();
        break;
      case 'Item-wise sales':
        headers = [
          'Item / Variant',
          'Company',
          'Units',
          'Taxable sales',
          'GST',
          'Line total',
        ];
        final grouped = <String, List<dynamic>>{};
        for (final b in sales) {
          for (final i in b.items) {
            final row = grouped.putIfAbsent(
              '${i.productId}|${i.variantLabel}|${i.unit}|${i.safeUnitsPerCase}',
              () => [i.displayName, i.company, 0, 0.0, 0.0, 0.0],
            );
            row[2] += i.totalUnits;
            row[3] += i.taxableAmount;
            row[4] += i.gstAmount;
            row[5] += i.lineTotal;
          }
        }
        rows = grouped.values
            .map(
              (r) => _ReportRow([
                r[0],
                r[1],
                '${r[2]}',
                money(r[3]),
                money(r[4]),
                money(r[5]),
              ]),
            )
            .toList();
        note =
            'Gross item sales from active invoices; includes free scheme units. Credit notes are shown separately in Day book. Invoice rounding is excluded.';
        break;
      case 'Purchase register':
        headers = [
          'Date',
          'Bill',
          'Supplier ledger',
          'Taxable',
          'GST',
          'Total',
        ];
        rows = p.purchaseBills
            .where((b) => b.firm == _firm && inPeriod(b.purchaseDate))
            .map(
              (b) => _ReportRow(
                [
                  date(b.purchaseDate),
                  b.billNumber,
                  b.supplierName,
                  money(b.subtotal),
                  money(b.totalGst),
                  money(b.grandTotal),
                ],
                vouchers
                    .where((v) => v.receiptId == 'purchase:${b.id}')
                    .firstOrNull,
              ),
            )
            .toList();
        break;
      case 'Receivables':
        headers = [
          'Bill date',
          'Bill',
          'Party',
          'Billing type',
          'Invoice',
          'Received',
          'Adjustments',
          'Due',
        ];
        final bills = p.allPendingBills
            .where(
              (b) =>
                  b.businessName == _firm &&
                  b.status != 'cancelled' &&
                  b.balanceDue > 0.005 &&
                  inPeriod(b.invoiceDate) &&
                  (_billingType == null || b.billingType == _billingType),
            )
            .toList();
        rows = bills
            .map(
              (b) => _ReportRow([
                date(b.invoiceDate),
                b.billNumber,
                b.shopName,
                b.billingType.label,
                money(b.totalAmount),
                money(b.collectedAmount),
                money(
                  b.creditAdjustment +
                      b.discountAdjustment +
                      b.advanceAdjustment,
                ),
                money(b.balanceDue),
              ]),
            )
            .toList();
        note =
            'Current outstanding ₹${money(bills.fold<double>(0, (s, b) => s + b.balanceDue))}. Period filters invoice dates, not a historical outstanding snapshot. Pending cheque settlements remain provisional.';
        break;
      case 'Debit / Credit notes':
        headers = [
          'Date',
          'Voucher',
          'Type',
          'Party / Reference',
          'Debit',
          'Credit',
        ];
        rows = vouchers
            .where((v) => ['Credit Note', 'Debit Note'].contains(v.type))
            .map(
              (v) => _ReportRow([
                date(v.date),
                v.number,
                v.type,
                v.narration,
                money(v.debit),
                money(v.credit),
              ], v),
            )
            .toList();
        break;
      case 'Monthly sales':
        headers = ['Month', 'Invoices', 'Taxable', 'GST', 'Invoice total'];
        final months = <String, List<double>>{};
        for (final b in sales) {
          final m = DateFormat('yyyy-MM').format(b.billDate);
          final row = months.putIfAbsent(m, () => [0, 0, 0, 0]);
          row[0]++;
          row[1] += b.subtotal;
          row[2] += b.totalGst;
          row[3] += b.grandTotal;
        }
        final keys = months.keys.toList()..sort();
        rows = keys
            .map(
              (m) => _ReportRow([
                m,
                months[m]![0].toInt().toString(),
                ...months[m]!.skip(1).map(money),
              ]),
            )
            .toList();
        break;
      case 'Stock summary':
        headers = [
          'Item / Variant',
          'Company',
          'Physical units',
          'Available units',
          'Sale rate',
        ];
        for (final product in OrderCatalogService.allProducts.where(
          (p) => p.firm == _firm,
        )) {
          if (product.variants.isEmpty) {
            rows.add(
              _ReportRow([
                product.name,
                product.company,
                money(OrderCatalogService.getBaseStock(product.id)),
                money(OrderCatalogService.getLiveStock(product.id)),
                money(product.rate),
              ]),
            );
          } else {
            for (final variant in product.variants) {
              rows.add(
                _ReportRow([
                  '${product.name} / ${variant.label}',
                  product.company,
                  money(
                    OrderCatalogService.getBaseStock(
                      product.id,
                      variantLabel: variant.label,
                    ),
                  ),
                  money(
                    OrderCatalogService.getLiveStock(
                      product.id,
                      variantLabel: variant.label,
                    ),
                  ),
                  money(variant.rate),
                ]),
              );
            }
          }
        }
        note =
            'Current stock quantities, not a historical valuation. Available units exclude reserved orders. Sale rates are not inventory cost.';
        break;
      case 'GST summary':
        headers = ['Tax ledger', 'Opening', 'Debit', 'Credit', 'Closing'];
        rows = balances
            .where((b) => b.group == 'Duties & Taxes')
            .map(
              (b) => _ReportRow([
                b.name,
                balance(b.openingPaise),
                money(b.debitPaise / 100),
                money(b.creditPaise / 100),
                balance(b.closingPaise),
              ]),
            )
            .toList();
        note =
            'Tax ledger movement from recorded invoices and notes; this is not a GST return. Without GST registration bills retain their tax amounts.';
        break;
      case 'Income & expense activity':
        headers = ['Ledger', 'Group', 'Debit', 'Credit', 'Net movement'];
        rows = balances
            .where(
              (b) => [
                'Sales Accounts',
                'Purchase Accounts',
                'Indirect Expenses',
                'Indirect Incomes',
                'Direct Expenses',
                'Direct Incomes',
              ].contains(b.group),
            )
            .map(
              (b) => _ReportRow([
                b.name,
                b.group,
                money(b.debitPaise / 100),
                money(b.creditPaise / 100),
                balance(b.debitPaise - b.creditPaise),
              ]),
            )
            .toList();
        note =
            'Recorded income and expense activity only. Purchases are not cost of goods sold. Final profit requires opening/closing stock valuation, expenses, depreciation and other adjustments.';
        break;
    }
    final search = MarathiSearchHelper.prepareQuery(_query);
    rows = rows.where((r) => search.matchesFields(r.values)).toList();
    return ColoredBox(
      color: const Color(0xFFF2F6FA),
      child: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            color: const Color(0xFF234D83),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'ACCOUNTING & REPORTS',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('accounting_quick_scheme_calc_btn'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Color(0xFF93C5FD)),
                    backgroundColor: _report == 'Scheme calculation'
                        ? const Color(0xFF0F766E)
                        : Colors.transparent,
                  ),
                  onPressed: () =>
                      setState(() => _report = 'Scheme calculation'),
                  icon: const Icon(Icons.calculate_outlined, size: 17),
                  label: const Text('Scheme Calculation'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 210,
                  child: DropdownButtonFormField<String>(
                    isExpanded: true,
                    key: ValueKey('accounting_firm_$_firm'),
                    initialValue: _firm,
                    decoration: const InputDecoration(
                      labelText: 'Company',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    items: ['Purva Enterprises', 'Manas Sales']
                        .map(
                          (f) => DropdownMenuItem(
                            value: f,
                            child: Text(f, overflow: TextOverflow.ellipsis),
                          ),
                        )
                        .toList(),
                    onChanged: (f) {
                      setState(() {
                        _firm = f!;
                        _ledger = null;
                      });
                      _accountingFirmNotifier.value = f!;
                      widget.firmNotifier?.value = f;
                    },
                  ),
                ),
                SizedBox(
                  width: 235,
                  child: DropdownButtonFormField<String>(
                    isExpanded: true,
                    key: const ValueKey('accounting_report'),
                    initialValue: _report,
                    decoration: const InputDecoration(
                      labelText: 'Report',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    items: reports
                        .map(
                          (r) => DropdownMenuItem(
                            value: r,
                            child: Text(r, overflow: TextOverflow.ellipsis),
                          ),
                        )
                        .toList(),
                    onChanged: (r) => setState(() => _report = r!),
                  ),
                ),
                if (_report != 'Scheme calculation') ...[
                OutlinedButton.icon(
                  icon: const Icon(Icons.date_range, size: 18),
                  label: Text(
                    _period == null
                        ? 'All dates'
                        : '${date(_period!.start)} – ${date(_period!.end)}',
                  ),
                  onPressed: () async {
                    final range = await showDateRangePicker(
                      context: context,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                      initialDateRange: _period,
                    );
                    if (range != null && mounted)
                      setState(() => _period = range);
                  },
                ),
                if (_period != null)
                  IconButton(
                    tooltip: 'All dates',
                    onPressed: () => setState(() => _period = null),
                    icon: const Icon(Icons.clear),
                  ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.account_tree_outlined, size: 18),
                  label: const Text('Ledger masters'),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => Scaffold(
                        appBar: AppBar(title: const Text('Ledgers & Groups')),
                        body: TallyLedgerBrowserPanel(
                          firmNotifier: widget.firmNotifier,
                        ),
                      ),
                    ),
                  ),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.download, size: 18),
                  label: const Text('Export CSV'),
                  onPressed: rows.isEmpty
                      ? null
                      : () async {
                          String cell(String s) =>
                              '"${(RegExp(r'^[=+@\-\t\r]').hasMatch(s) ? "'" : "") + s.replaceAll('"', '""')}"';
                          try {
                            await downloadFile(
                              bytes: utf8.encode(
                                '\uFEFF${[
                                  ['Company', _firm],
                                  ['Report', _report],
                                  ['Period', _period == null ? 'All dates' : '${date(_period!.start)} - ${date(_period!.end)}'],
                                  headers,
                                  ...rows.map((r) => r.values.map(display).toList()),
                                ].map((r) => r.map(cell).join(',')).join('\r\n')}',
                              ),
                              fileName: '${_firm}_$_report.csv',
                              mimeType: 'text/csv',
                            );
                          } catch (e) {
                            if (context.mounted)
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Export failed: $e')),
                              );
                          }
                        },
                ),
                if (_report == 'Day book')
                  OutlinedButton(
                    onPressed: vouchers.isEmpty
                        ? null
                        : () async {
                            try {
                              await TallyIntegrationService.exportAccountingVouchersToTallyXml(
                                vouchers: vouchers
                                    .where(
                                      (v) => ![
                                        'Opening Balance',
                                        'Imported Receivable',
                                      ].contains(v.type),
                                    )
                                    .toList(),
                                companyName: _firm,
                              );
                            } catch (e) {
                              if (context.mounted)
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Export failed: $e')),
                                );
                            }
                          },
                    child: const Text('Tally XML'),
                  ),
                SizedBox(
                  width: 260,
                  child: TextField(
                    key: const ValueKey('accounting_search'),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Search ledger, bill or item',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (v) => setState(() => _query = v),
                  ),
                ),
                if (hasLedger)
                  SizedBox(
                    width: 300,
                    child: DropdownButtonFormField<String>(
                      isExpanded: true,
                      key: ValueKey('accounting_ledger_$_firm'),
                      initialValue: selectedLedger,
                      decoration: const InputDecoration(
                        labelText: 'Ledger',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      items: ledgerNames
                          .map(
                            (n) => DropdownMenuItem(
                              value: n,
                              child: Text(
                                display(n),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => setState(() => _ledger = v),
                    ),
                  ),
                if (isSales || _report == 'Receivables')
                  SizedBox(
                    width: 200,
                    child: DropdownButtonFormField<String>(
                      isExpanded: true,
                      key: const ValueKey('accounting_billing_type'),
                      initialValue: _billingType?.name ?? 'All',
                      decoration: const InputDecoration(
                        labelText: 'With GST / Without GST',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: 'All',
                          child: Text('All billing types'),
                        ),
                        ...BillingType.values.map(
                          (t) => DropdownMenuItem(
                            value: t.name,
                            child: Text(t.label),
                          ),
                        ),
                      ],
                      onChanged: (v) => setState(
                        () => _billingType = v == 'All'
                            ? null
                            : BillingType.values.firstWhere((t) => t.name == v),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (_report == 'Scheme calculation')
            Expanded(
              child: ErpSchemeCalculationPanel(
                firmNotifier: _accountingFirmNotifier,
                showFirmSelector: false,
              ),
            )
          else ...[
          if (books.issues.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(
                  '${books.issues.length} accounting reconciliation notice(s)',
                  style: const TextStyle(
                    color: Color(0xFF92400E),
                    fontSize: 12,
                  ),
                ),
                children: books.issues
                    .map(
                      (i) => ListTile(
                        dense: true,
                        title: Text(
                          display(i),
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    )
                    .toList(),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                display(note),
                style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
              ),
            ),
          ),
          Expanded(
            child: rows.isEmpty
                ? const Center(
                    child: Text('No entries for this company and selection.'),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) => SingleChildScrollView(
                      child: Scrollbar(
                        controller: _horizontal,
                        thumbVisibility: true,
                        child: SingleChildScrollView(
                          controller: _horizontal,
                          scrollDirection: Axis.horizontal,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minWidth: constraints.maxWidth,
                              maxWidth: constraints.maxWidth < 1100
                                  ? 1100
                                  : constraints.maxWidth,
                            ),
                            child: PaginatedDataTable(
                              key: ValueKey(
                                '$_firm|$_report|$_ledger|$_query|$_period|$_billingType',
                              ),
                              header: Text(
                                '$_firm • $_report',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              showCheckboxColumn: false,
                              rowsPerPage: rows.length < 25 ? rows.length : 25,
                              availableRowsPerPage: const [25],
                              columnSpacing: 24,
                              horizontalMargin: 16,
                              columns: headers
                                  .map(
                                    (h) => DataColumn(
                                      label: Text(
                                        h,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  )
                                  .toList(),
                              source: _AccountingRows(rows, display, (row) {
                                if (row.voucher != null) {
                                  _detail(row.voucher!);
                                } else if ([
                                  'Ledger balances',
                                  'Trial balance',
                                  'Cash & bank book',
                                  'Inter-firm accounts',
                                  'Balance sheet overview',
                                  'Payables',
                                  'GST summary',
                                  'Income & expense activity',
                                ].contains(_report)) {
                                  setState(() {
                                    _ledger = row.values.first;
                                    _report = 'Ledger statement';
                                  });
                                }
                              }),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
          ],
        ],
      ),
    );
  }
}

class _AccountingRows extends DataTableSource {
  final List<_ReportRow> rows;
  final void Function(_ReportRow) onTap;
  final String Function(String) display;
  _AccountingRows(this.rows, this.display, this.onTap);
  @override
  DataRow? getRow(int index) {
    if (index >= rows.length) return null;
    final row = rows[index];
    return DataRow.byIndex(
      index: index,
      onSelectChanged: (_) => onTap(row),
      cells: row.values
          .map(
            (v) => DataCell(
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 330),
                child: Text(
                  display(v),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
          )
          .toList(),
    );
  }

  @override
  int get rowCount => rows.length;
  @override
  bool get isRowCountApproximate => false;
  @override
  int get selectedRowCount => 0;
}
