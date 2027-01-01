import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/erp_billing_models.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../services/sales_invoice_pdf_service.dart';
import '../services/tally_integration_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/theme.dart';
import 'tally_cancel_sales_bill_dialog.dart';
import 'tally_ledger_match_dialog.dart';
import 'divide_sales_bill_dialog.dart';
import 'erp_sales_invoice_editor_dialog.dart';

enum DayBookVoucherType { all, sales, purchase }

class _DayBookEntry {
  final DateTime date;
  final DayBookVoucherType type;
  final String vchKeyLabel;
  final String vchTypeName;
  final String voucherNo;
  final String partyName;
  final String firm;
  final String particulars;
  final double debit;
  final double credit;
  final SalesBillModel? salesBill;
  final PurchaseBillModel? purchaseBill;

  const _DayBookEntry({
    required this.date,
    required this.type,
    required this.vchKeyLabel,
    required this.vchTypeName,
    required this.voucherNo,
    required this.partyName,
    required this.firm,
    required this.particulars,
    required this.debit,
    required this.credit,
    this.salesBill,
    this.purchaseBill,
  });
}

/// Tally Prime Style Day Book (`F10`) showing ONLY Sales (F8) and Purchase (F9) bills
/// (payment collections remain in F6 Receipt Collection) with keyboard navigation.
class TallyDayBookPanel extends StatefulWidget {
  final ValueNotifier<DateTime?>? dateFilterNotifier;
  final ValueNotifier<String>? firmNotifier;
  final VoidCallback? onSwitchToSales;
  final VoidCallback? onSwitchToPurchase;
  final ValueChanged<PurchaseBillModel>? onEditPurchaseBill;

  const TallyDayBookPanel({
    super.key,
    this.dateFilterNotifier,
    this.firmNotifier,
    this.onSwitchToSales,
    this.onSwitchToPurchase,
    this.onEditPurchaseBill,
  });

  @override
  State<TallyDayBookPanel> createState() => _TallyDayBookPanelState();
}

class _TallyDayBookPanelState extends State<TallyDayBookPanel> {
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _listFocusNode = FocusNode();
  String _search = '';
  DayBookVoucherType _typeFilter = DayBookVoucherType.all;
  String _firmFilter = 'ALL';
  DateTime? _localDateFilter; // null = All Dates
  int _selectedIdx = 0;

  DateTime? get _effectiveDate => widget.dateFilterNotifier != null
      ? widget.dateFilterNotifier!.value
      : _localDateFilter;

  void _setDateFilter(DateTime? d) {
    if (widget.dateFilterNotifier != null) {
      widget.dateFilterNotifier!.value = d;
    } else {
      setState(() => _localDateFilter = d);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.dateFilterNotifier?.addListener(_onExternalDateChanged);
    widget.firmNotifier?.addListener(_onExternalFirmChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _listFocusNode.requestFocus();
    });
  }

  @override
  void didUpdateWidget(covariant TallyDayBookPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dateFilterNotifier != widget.dateFilterNotifier) {
      oldWidget.dateFilterNotifier?.removeListener(_onExternalDateChanged);
      widget.dateFilterNotifier?.addListener(_onExternalDateChanged);
    }
    if (oldWidget.firmNotifier != widget.firmNotifier) {
      oldWidget.firmNotifier?.removeListener(_onExternalFirmChanged);
      widget.firmNotifier?.addListener(_onExternalFirmChanged);
    }
  }

  void _onExternalDateChanged() {
    if (mounted) setState(() {});
  }

  void _onExternalFirmChanged() {
    if (mounted) {
      setState(() => _selectedIdx = 0);
    }
  }

  @override
  void dispose() {
    widget.dateFilterNotifier?.removeListener(_onExternalDateChanged);
    widget.firmNotifier?.removeListener(_onExternalFirmChanged);
    _searchCtrl.dispose();
    _listFocusNode.dispose();
    super.dispose();
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final activeDate = _effectiveDate;
    final allDates = activeDate == null;
    final pickerDate = activeDate ?? DateTime.now();

    final entries = <_DayBookEntry>[];

    for (final sb in provider.salesBills) {
      if (sb.status.toLowerCase() == 'reserved') continue;
      entries.add(
        _DayBookEntry(
          date: sb.billDate,
          type: DayBookVoucherType.sales,
          vchKeyLabel: 'F8',
          vchTypeName: 'Sales',
          voucherNo: sb.billNumber,
          partyName: provider.formatBillingDisplay(sb.shopName),
          firm: sb.firm,
          particulars:
              '${provider.formatBillingDisplay(sb.routeName)} • ${sb.items.length} items (${sb.totalUnits} UT)',
          debit: sb.grandTotal,
          credit: 0.0,
          salesBill: sb,
        ),
      );
    }

    for (final pb in provider.purchaseBills) {
      entries.add(
        _DayBookEntry(
          date: pb.purchaseDate,
          type: DayBookVoucherType.purchase,
          vchKeyLabel: 'F9',
          vchTypeName: 'Purchase',
          voucherNo: pb.billNumber,
          partyName: provider.formatBillingDisplay(pb.supplierName),
          firm: pb.firm,
          particulars:
              '${pb.items.length} items (${pb.totalUnits} UT) • Stock Posted',
          debit: 0.0,
          credit: pb.grandTotal,
          purchaseBill: pb,
        ),
      );
    }

    entries.sort((a, b) {
      final aDay = DateTime(a.date.year, a.date.month, a.date.day);
      final bDay = DateTime(b.date.year, b.date.month, b.date.day);
      final dayCmp = bDay.compareTo(aDay);
      if (dayCmp != 0) return dayCmp;
      if (a.salesBill != null && b.salesBill != null) {
        return SalesBillModel.compareBySerialDesc(a.salesBill!, b.salesBill!);
      }
      final vchCmp = SalesBillModel.compareVoucherNumberDesc(
        a.voucherNo,
        b.voucherNo,
      );
      if (vchCmp != 0) return vchCmp;
      return b.date.compareTo(a.date);
    });

    final activeFirm = widget.firmNotifier?.value;
    final filtered = entries.where((e) {
      if (!allDates && !_isSameDay(e.date, activeDate)) return false;
      if (_typeFilter != DayBookVoucherType.all && e.type != _typeFilter) {
        return false;
      }
      final effectiveFirm = activeFirm ?? _firmFilter;
      if (effectiveFirm != 'ALL' && e.firm != effectiveFirm) return false;
      if (_search.trim().isNotEmpty) {
        final q = _search.trim().toLowerCase();
        return e.voucherNo.toLowerCase().contains(q) ||
            e.partyName.toLowerCase().contains(q) ||
            MarathiSearchHelper.matches(e.partyName, q) ||
            e.firm.toLowerCase().contains(q) ||
            e.vchTypeName.toLowerCase().contains(q) ||
            e.particulars.toLowerCase().contains(q);
      }
      return true;
    }).toList();

    final filteredSales = filtered
        .where((e) => e.salesBill != null)
        .map((e) => e.salesBill!)
        .toList();
    final filteredPurchases = filtered
        .where((e) => e.purchaseBill != null)
        .map((e) => e.purchaseBill!)
        .toList();

    final totalDebit = filtered.fold<double>(0.0, (s, e) => s + e.debit);
    final totalCredit = filtered.fold<double>(0.0, (s, e) => s + e.credit);

    return Padding(
      padding: const EdgeInsets.all(10),
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFCBD5E1)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Tally Day Book Title Banner
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: const BoxDecoration(
                color: Color(0xFF0F172A),
                borderRadius: BorderRadius.vertical(top: Radius.circular(11)),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFACC15),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'F10 : DAY BOOK',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'All Bills (Sales F8 • Purchase F9)',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  Text(
                    allDates
                        ? 'Period: All Dates'
                        : 'Date: ${TallyIntegrationService.formatDisplayDate(pickerDate)}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF99F6E4),
                    ),
                  ),
                ],
              ),
            ),

            // Filter & Date Controls + Export Actions
            Padding(
              padding: const EdgeInsets.all(10),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 230,
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (v) => setState(() {
                        _search = v;
                        _selectedIdx = 0;
                      }),
                      style: const TextStyle(fontSize: 12),
                      decoration: InputDecoration(
                        hintText: 'Search party, voucher no, firm...',
                        prefixIcon: const Icon(Icons.search, size: 17),
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                  ChoiceChip(
                    label: const Text(
                      'All Dates',
                      style: TextStyle(fontSize: 11.5),
                    ),
                    selected: allDates,
                    onSelected: (v) =>
                        _setDateFilter(v ? null : DateTime.now()),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.chevron_left, size: 19),
                        tooltip: 'Previous Day',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _setDateFilter(
                          pickerDate.subtract(const Duration(days: 1)),
                        ),
                      ),
                      InkWell(
                        onTap: () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: pickerDate,
                            firstDate: DateTime(2020),
                            lastDate: DateTime(2035),
                          );
                          if (picked != null) _setDateFilter(picked);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: allDates
                                ? const Color(0xFFF1F5F9)
                                : const Color(0xFFCCFBF1),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFF99F6E4)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.calendar_today_outlined,
                                size: 14,
                                color: Color(0xFF0F766E),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                allDates
                                    ? 'F2 Pick Date'
                                    : TallyIntegrationService.formatDisplayDate(
                                        pickerDate,
                                      ),
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.chevron_right, size: 19),
                        tooltip: 'Next Day',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _setDateFilter(
                          pickerDate.add(const Duration(days: 1)),
                        ),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 5,
                    children:
                        [
                              (DayBookVoucherType.all, 'All Bills'),
                              (DayBookVoucherType.sales, 'Sales (F8)'),
                              (DayBookVoucherType.purchase, 'Purchase (F9)'),
                            ]
                            .map(
                              (item) => ChoiceChip(
                                label: Text(
                                  item.$2,
                                  style: const TextStyle(fontSize: 11.5),
                                ),
                                selected: _typeFilter == item.$1,
                                onSelected: (_) =>
                                    setState(() => _typeFilter = item.$1),
                              ),
                            )
                            .toList(),
                  ),
                  if (widget.firmNotifier == null)
                    Wrap(
                      spacing: 5,
                      children:
                          [
                                ('ALL', 'All Firms'),
                                (OrderCatalogService.purva, 'Purva'),
                                (OrderCatalogService.manas, 'Manas'),
                              ]
                              .map(
                                (f) => ChoiceChip(
                                  label: Text(
                                    f.$2,
                                    style: const TextStyle(fontSize: 11.5),
                                  ),
                                  selected: _firmFilter == f.$1,
                                  onSelected: (_) =>
                                      setState(() => _firmFilter = f.$1),
                                ),
                              )
                              .toList(),
                    ),
                  OutlinedButton.icon(
                    key: const ValueKey('daybook_export_excel_btn'),
                    onPressed:
                        (filteredSales.isEmpty && filteredPurchases.isEmpty)
                        ? null
                        : () async {
                            await TallyIntegrationService.exportSalesAndPurchaseRegisterExcel(
                              salesBills: filteredSales,
                              purchaseBills: filteredPurchases,
                              fileNamePrefix: 'Bill_DayBook',
                              sheetTitle: 'Day_Book',
                            );
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Exported ${filteredSales.length} Sales + ${filteredPurchases.length} Purchase vouchers to Excel',
                                ),
                              ),
                            );
                          },
                    icon: const Icon(Icons.table_view_outlined, size: 15),
                    label: const Text(
                      'Export Excel',
                      style: TextStyle(fontSize: 11.5),
                    ),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      foregroundColor: const Color(0xFF0F766E),
                      side: const BorderSide(color: Color(0xFF5EEAD4)),
                    ),
                  ),
                ],
              ),
            ),

            // Totals Bar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              color: const Color(0xFFF8FAFC),
              child: Wrap(
                spacing: 16,
                runSpacing: 4,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Text(
                    'Showing ${filtered.length} Bill(s) • ↑↓ Select • Enter Alter • Ctrl+P Preview',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  Wrap(
                    spacing: 14,
                    children: [
                      Text(
                        'Total Sales (Dr): ${CurrencyFormatter.format(totalDebit)}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F766E),
                        ),
                      ),
                      Text(
                        'Total Purchase (Cr): ${CurrencyFormatter.format(totalCredit)}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1E3A8A),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Divider(height: 1),

            // Voucher Register Rows
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.menu_book_rounded,
                              size: 36,
                              color: Color(0xFF94A3B8),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              allDates
                                  ? 'No bills recorded in Day Book yet.'
                                  : 'No bills found for ${TallyIntegrationService.formatDisplayDate(pickerDate)}.',
                              style: const TextStyle(
                                fontSize: 13,
                                color: Color(0xFF64748B),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : Focus(
                      focusNode: _listFocusNode,
                      onKeyEvent: (_, event) {
                        if (event is! KeyDownEvent &&
                            event is! KeyRepeatEvent) {
                          return KeyEventResult.ignored;
                        }
                        if (filtered.isEmpty) return KeyEventResult.ignored;
                        final k = event.logicalKey;
                        if (k == LogicalKeyboardKey.arrowDown) {
                          setState(() {
                            _selectedIdx = (_selectedIdx + 1) % filtered.length;
                          });
                          return KeyEventResult.handled;
                        }
                        if (k == LogicalKeyboardKey.arrowUp) {
                          setState(() {
                            _selectedIdx =
                                (_selectedIdx - 1 + filtered.length) %
                                filtered.length;
                          });
                          return KeyEventResult.handled;
                        }
                        final picked =
                            filtered[_selectedIdx.clamp(
                              0,
                              filtered.length - 1,
                            )];
                        if (k == LogicalKeyboardKey.enter ||
                            k == LogicalKeyboardKey.numpadEnter) {
                          if (picked.salesBill != null && provider.canChangeSalesBill(picked.salesBill!)) {
                            ErpSalesInvoiceEditorDialog.show(
                              context,
                              existingBill: picked.salesBill!,
                            );
                          } else if (picked.purchaseBill != null &&
                              widget.onEditPurchaseBill != null) {
                            widget.onEditPurchaseBill!(picked.purchaseBill!);
                          }
                          return KeyEventResult.handled;
                        }
                        if (k == LogicalKeyboardKey.keyP &&
                            HardwareKeyboard.instance.isControlPressed) {
                          if (picked.salesBill != null) {
                            SalesInvoicePdfService.showSalesInvoicePreviewDialog(
                              context,
                              picked.salesBill!,
                            );
                          } else if (picked.purchaseBill != null) {
                            SalesInvoicePdfService.showPurchaseVoucherPreviewDialog(
                              context,
                              picked.purchaseBill!,
                            );
                          }
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      child: ListView.separated(
                        padding: const EdgeInsets.all(10),
                        itemCount: filtered.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (context, idx) {
                          final e = filtered[idx];
                          final isKeyboardSelected =
                              _listFocusNode.hasFocus &&
                              idx == _selectedIdx.clamp(0, filtered.length - 1);
                          final badgeColor = switch (e.type) {
                            DayBookVoucherType.sales => const Color(0xFF0F766E),
                            DayBookVoucherType.purchase => const Color(
                              0xFF1D4ED8,
                            ),
                            DayBookVoucherType.all => const Color(0xFF334155),
                          };
                          return InkWell(
                            onTap: () {
                              setState(() => _selectedIdx = idx);
                              _listFocusNode.requestFocus();
                            },
                            borderRadius: BorderRadius.circular(9),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: isKeyboardSelected
                                    ? const Color(0xFFFEF3C7)
                                    : const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(
                                  color: isKeyboardSelected
                                      ? const Color(0xFFD97706)
                                      : AppTheme.border,
                                  width: isKeyboardSelected ? 1.5 : 1.0,
                                ),
                              ),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 88,
                                    child: Text(
                                      TallyIntegrationService.formatDisplayDate(
                                        e.date,
                                      ),
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF475569),
                                      ),
                                    ),
                                  ),
                                  Container(
                                    width: 78,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: badgeColor.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(5),
                                      border: Border.all(
                                        color: badgeColor.withValues(
                                          alpha: 0.4,
                                        ),
                                      ),
                                    ),
                                    child: Text(
                                      '${e.vchKeyLabel} ${e.vchTypeName}',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w800,
                                        color: badgeColor,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${e.partyName} • #${e.voucherNo}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF0F172A),
                                          ),
                                        ),
                                        Text(
                                          '${e.firm} • ${e.particulars}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: Color(0xFF64748B),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  SizedBox(
                                    width: 92,
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: [
                                        if (e.debit > 0)
                                          Text(
                                            'Dr ${CurrencyFormatter.format(e.debit)}',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w800,
                                              color: Color(0xFF0F766E),
                                            ),
                                          ),
                                        if (e.credit > 0)
                                          Text(
                                            'Cr ${CurrencyFormatter.format(e.credit)}',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w800,
                                              color: Color(0xFF1E3A8A),
                                            ),
                                          ),
                                        if (e.debit == 0 && e.credit == 0)
                                          const Text(
                                            '₹0',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF64748B),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  if (e.salesBill != null) ...[
                                    const SizedBox(width: 6),
                                    IconButton(
                                      tooltip: 'Preview Tax Invoice',
                                      icon: const Icon(
                                        Icons.visibility_outlined,
                                        size: 18,
                                        color: Color(0xFF334155),
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () =>
                                          SalesInvoicePdfService.showSalesInvoicePreviewDialog(
                                            context,
                                            e.salesBill!,
                                          ),
                                    ),
                                    IconButton(
                                      tooltip: 'Print 2-Up Tax Invoice PDF',
                                      icon: const Icon(
                                        Icons.print_outlined,
                                        size: 18,
                                        color: Color(0xFF0F766E),
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () =>
                                          SalesInvoicePdfService.printSalesInvoice(
                                            context,
                                            e.salesBill!,
                                          ),
                                    ),
                                    if (provider.canChangeSalesBill(e.salesBill!)) IconButton(
                                      tooltip: 'Edit Sales Bill',
                                      icon: const Icon(
                                        Icons.edit_outlined,
                                        size: 18,
                                        color: AppTheme.purvaPrimary,
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      onPressed:
                                          e.salesBill!.status
                                                  .trim()
                                                  .toLowerCase() ==
                                              'cancelled'
                                          ? null
                                          : () =>
                                                ErpSalesInvoiceEditorDialog.show(
                                                  context,
                                                  existingBill: e.salesBill!,
                                                ),
                                    ),
                                    if (provider.canChangeSalesBill(e.salesBill!)) IconButton(
                                      tooltip: 'Cancel Sales Bill',
                                      icon: const Icon(
                                        Icons.cancel_outlined,
                                        size: 18,
                                        color: AppTheme.balanceDueColor,
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      onPressed:
                                          e.salesBill!.status
                                                  .trim()
                                                  .toLowerCase() ==
                                              'cancelled'
                                          ? null
                                          : () async {
                                              final sb = e.salesBill!;
                                              final ok =
                                                  await TallyCancelSalesBillDialog.show(
                                                    context,
                                                    billNumber: sb.billNumber,
                                                    outletName: provider
                                                        .formatBillingDisplay(
                                                          sb.shopName,
                                                        ),
                                                    stockUnits: sb.totalUnits,
                                                    consequenceNote:
                                                        'A linked sales order will also be canceled. Bills with received payments cannot be canceled.',
                                                  );
                                              if (ok == true) {
                                                final result = await provider
                                                    .cancelSalesBill(sb.id);
                                                if (context.mounted &&
                                                    result ==
                                                        SalesCancellationResult
                                                            .paymentReceived) {
                                                  ScaffoldMessenger.of(
                                                    context,
                                                  ).showSnackBar(
                                                    const SnackBar(
                                                      content: Text(
                                                        'This invoice has received payment and cannot be canceled.',
                                                      ),
                                                    ),
                                                  );
                                                }
                                              }
                                            },
                                    ),
                                    if (provider.canDeleteInvoices) IconButton(
                                      key: ValueKey(
                                        'daybook_delete_sales_bill_${e.salesBill!.id}',
                                      ),
                                      tooltip: 'Delete Sales Bill Permanently',
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 18,
                                        color: Color(0xFF991B1B),
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () async {
                                        final sb = e.salesBill!;
                                        final messenger = ScaffoldMessenger.of(
                                          context,
                                        );
                                        final isCancelled =
                                            sb.status.trim().toLowerCase() ==
                                            'cancelled';
                                        final hasSharedReceipt = provider
                                            .hasSharedReceiptForSalesBill(sb);
                                        final ok = await showDialog<bool>(
                                          context: context,
                                          builder: (dCtx) => AlertDialog(
                                            title: Text(
                                              'Delete Sales Bill #${sb.billNumber}?',
                                            ),
                                            content: Text(
                                              'Permanently delete Sales #${sb.billNumber} (${provider.formatBillingDisplay(sb.shopName)})? '
                                              '${isCancelled ? "This cancelled voucher and linked pending/dispatch records will be deleted." : "Its ${sb.totalUnits} UT stock will be restored and linked pending/dispatch/collection rows removed."}'
                                              '${hasSharedReceipt ? "\n\nNote: This bill shares a combined receipt; only this bill will be detached from it." : ""}',
                                            ),
                                            actions: [
                                              TextButton(
                                                onPressed: () =>
                                                    Navigator.pop(dCtx, false),
                                                child: const Text('Cancel'),
                                              ),
                                              FilledButton(
                                                style: FilledButton.styleFrom(
                                                  backgroundColor: const Color(
                                                    0xFF991B1B,
                                                  ),
                                                ),
                                                onPressed: () =>
                                                    Navigator.pop(dCtx, true),
                                                child: const Text('Delete'),
                                              ),
                                            ],
                                          ),
                                        );
                                        if (ok == true) {
                                          try {
                                            await provider.deleteSalesBill(
                                              sb.id,
                                              reverseStock: true,
                                              detachSharedReceipts:
                                                  hasSharedReceipt,
                                            );
                                          } catch (err) {
                                            if (context.mounted) {
                                              messenger.showSnackBar(
                                                SnackBar(
                                                  backgroundColor: const Color(
                                                    0xFF991B1B,
                                                  ),
                                                  content: Text(
                                                    'Could not delete #${sb.billNumber}: $err',
                                                  ),
                                                ),
                                              );
                                            }
                                          }
                                        }
                                      },
                                    ),
                                    PopupMenuButton<String>(
                                      key: ValueKey(
                                        'daybook_more_sales_bill_${e.salesBill!.id}',
                                      ),
                                      tooltip: 'More Actions (Divide Bill)',
                                      icon: const Icon(
                                        Icons.more_vert,
                                        size: 18,
                                        color: Color(0xFF475569),
                                      ),
                                      padding: EdgeInsets.zero,
                                      onSelected: (action) async {
                                        if (action != 'divide') return;
                                        final sb = e.salesBill!;
                                        final messenger = ScaffoldMessenger.of(
                                          context,
                                        );
                                        final res =
                                            await DivideSalesBillDialog.show(
                                              context,
                                              bill: sb,
                                            );
                                        if (res != null && mounted) {
                                          messenger.showSnackBar(
                                            SnackBar(
                                              backgroundColor: const Color(
                                                0xFF15803D,
                                              ),
                                              content: Text(
                                                'Divided #${res.updatedOriginal.billNumber} -> New Bill #${res.createdNew.billNumber}!',
                                              ),
                                            ),
                                          );
                                        }
                                      },
                                      itemBuilder: (_) => [
                                        PopupMenuItem<String>(
                                          key: ValueKey(
                                            'daybook_divide_sales_bill_${e.salesBill!.id}',
                                          ),
                                          value: 'divide',
                                          child: const Row(
                                            children: [
                                              Icon(
                                                Icons.call_split_rounded,
                                                size: 16,
                                                color: Color(0xFF0F766E),
                                              ),
                                              SizedBox(width: 8),
                                              Expanded(
                                                child: Text(
                                                  'Divide Bill (By Company)',
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 12.5,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ] else if (e.purchaseBill != null) ...[
                                    const SizedBox(width: 6),
                                    IconButton(
                                      key: ValueKey(
                                        'daybook_send_purchase_tally_${e.purchaseBill!.id}',
                                      ),
                                      tooltip: 'Send Purchase Voucher to Tally',
                                      icon: const Icon(
                                        Icons.sync_alt_rounded,
                                        size: 18,
                                        color: Color(0xFF1D4ED8),
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () =>
                                          TallyLedgerMatchDialog.showPurchase(
                                            context,
                                            bills: [e.purchaseBill!],
                                            firm: e.purchaseBill!.firm,
                                          ),
                                    ),
                                    IconButton(
                                      tooltip: 'Preview Purchase Voucher',
                                      icon: const Icon(
                                        Icons.visibility_outlined,
                                        size: 18,
                                        color: Color(0xFF334155),
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () =>
                                          SalesInvoicePdfService.showPurchaseVoucherPreviewDialog(
                                            context,
                                            e.purchaseBill!,
                                          ),
                                    ),
                                    IconButton(
                                      tooltip: 'Print Purchase Voucher',
                                      icon: const Icon(
                                        Icons.print_outlined,
                                        size: 18,
                                        color: Color(0xFF0F766E),
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () =>
                                          SalesInvoicePdfService.printPurchaseVoucher(
                                            context,
                                            e.purchaseBill!,
                                          ),
                                    ),
                                    if (widget.onEditPurchaseBill != null)
                                      IconButton(
                                        tooltip: 'Edit Purchase Bill',
                                        icon: const Icon(
                                          Icons.edit_outlined,
                                          size: 18,
                                          color: Color(0xFF1D4ED8),
                                        ),
                                        visualDensity: VisualDensity.compact,
                                        onPressed: () =>
                                            widget.onEditPurchaseBill!(
                                              e.purchaseBill!,
                                            ),
                                      ),
                                    IconButton(
                                      tooltip:
                                          'Delete Purchase Bill & Reverse Stock',
                                      icon: const Icon(
                                        Icons.delete_outline,
                                        size: 18,
                                        color: AppTheme.balanceDueColor,
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () async {
                                        final pb = e.purchaseBill!;
                                        final ok = await showDialog<bool>(
                                          context: context,
                                          builder: (dCtx) => AlertDialog(
                                            title: const Text(
                                              'Delete Purchase Bill?',
                                            ),
                                            content: Text(
                                              'Delete Purchase #${pb.billNumber} (${provider.formatBillingDisplay(pb.supplierName)}) and reverse ${pb.totalUnits} UT from stock?',
                                            ),
                                            actions: [
                                              TextButton(
                                                onPressed: () =>
                                                    Navigator.pop(dCtx, false),
                                                child: const Text('Cancel'),
                                              ),
                                              FilledButton(
                                                style: FilledButton.styleFrom(
                                                  backgroundColor:
                                                      AppTheme.balanceDueColor,
                                                ),
                                                onPressed: () =>
                                                    Navigator.pop(dCtx, true),
                                                child: const Text(
                                                  'Delete & Reverse Stock',
                                                ),
                                              ),
                                            ],
                                          ),
                                        );
                                        if (ok == true) {
                                          try {
                                            await provider.deletePurchaseBill(
                                              pb.id,
                                              reverseStock: true,
                                            );
                                          } catch (err) {
                                            if (context.mounted) {
                                              ScaffoldMessenger.of(
                                                context,
                                              ).showSnackBar(
                                                SnackBar(
                                                  backgroundColor: const Color(
                                                    0xFF991B1B,
                                                  ),
                                                  content: Text(
                                                    'Could not delete #${pb.billNumber}: $err',
                                                  ),
                                                ),
                                              );
                                            }
                                          }
                                        }
                                      },
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
