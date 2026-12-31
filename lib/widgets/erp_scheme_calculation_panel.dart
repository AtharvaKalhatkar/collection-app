import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../providers/collection_provider.dart';
import '../services/scheme_calculation_service.dart';
import '../utils/file_download/file_download.dart';
import 'erp_sales_invoice_editor_dialog.dart';

enum _SchemeViewMode { voucherWise, brandWise, productWise }

/// ERP Accounting Report: "Scheme calculation"
/// Tracks schemes given by salesmen on orders and via ERP billing per firm,
/// supplier company, date range, Brand (e.g. Dettol, Durex), and Product,
/// with interactive "In Detail" drilldown + Excel (.xlsx) and PDF downloads.
class ErpSchemeCalculationPanel extends StatefulWidget {
  final ValueNotifier<String>? firmNotifier;
  final bool showFirmSelector;

  const ErpSchemeCalculationPanel({
    super.key,
    this.firmNotifier,
    this.showFirmSelector = true,
  });

  @override
  State<ErpSchemeCalculationPanel> createState() =>
      _ErpSchemeCalculationPanelState();
}

class _ErpSchemeCalculationPanelState extends State<ErpSchemeCalculationPanel> {
  String _firm = 'Purva Enterprises';
  String _supplierCompany = 'All Companies';
  String _salesman = 'All Salesmen';
  SchemeSourceFilter _sourceFilter = SchemeSourceFilter.allCombined;
  DateTimeRange? _period;
  String _query = '';
  _SchemeViewMode _viewMode = _SchemeViewMode.voucherWise;

  @override
  void initState() {
    super.initState();
    final initialFirm = widget.firmNotifier?.value;
    if (initialFirm != null && initialFirm.isNotEmpty) {
      _firm = initialFirm;
    }
    widget.firmNotifier?.addListener(_onFirmNotifierChanged);
  }

  @override
  void didUpdateWidget(covariant ErpSchemeCalculationPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.firmNotifier != widget.firmNotifier) {
      oldWidget.firmNotifier?.removeListener(_onFirmNotifierChanged);
      widget.firmNotifier?.addListener(_onFirmNotifierChanged);
      _onFirmNotifierChanged();
    }
  }

  @override
  void dispose() {
    widget.firmNotifier?.removeListener(_onFirmNotifierChanged);
    super.dispose();
  }

  void _onFirmNotifierChanged() {
    final next = widget.firmNotifier?.value;
    if (!mounted || next == null || next.isEmpty) return;
    if (_firm != 'All Firms' && _firm != next) {
      setState(() => _firm = next);
    }
  }

  String _money(num v) => NumberFormat('#,##0.00', 'en_IN').format(v);
  String _date(DateTime d) => DateFormat('dd-MMM-yyyy').format(d);

  Future<void> _downloadExcel(
    BuildContext ctx,
    SchemeCalculationResult result, {
    String? scopedTitle,
    List<SchemeBrandSummary>? brandsOverride,
    List<SchemeProductSummary>? productsOverride,
    List<SchemeLineRecord>? linesOverride,
    String fileTag = 'Scheme_Calculation',
    String Function(String text)? displayFormatter,
  }) async {
    try {
      final bytes = SchemeCalculationService.buildExcelBytes(
        result,
        scopedTitle: scopedTitle,
        brandsOverride: brandsOverride,
        productsOverride: productsOverride,
        linesOverride: linesOverride,
        displayFormatter: displayFormatter,
      );
      final stamp = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
      final safeFirm = result.firmLabel.replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_');
      await downloadFile(
        bytes: bytes,
        fileName: '${safeFirm}_${fileTag}_$stamp.xlsx',
        mimeType:
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      );
      if (ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(
          const SnackBar(
            backgroundColor: Color(0xFF15803D),
            content: Text('Scheme Calculation Excel (.xlsx) downloaded.'),
          ),
        );
      }
    } catch (e) {
      if (ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(
          SnackBar(content: Text('Excel export failed: $e')),
        );
      }
    }
  }

  Future<void> _downloadPdf(
    BuildContext ctx,
    SchemeCalculationResult result, {
    String? scopedTitle,
    List<SchemeBrandSummary>? brandsOverride,
    List<SchemeProductSummary>? productsOverride,
    List<SchemeLineRecord>? linesOverride,
    String fileTag = 'Scheme_Calculation',
    String Function(String text)? displayFormatter,
  }) async {
    try {
      final bytes = await SchemeCalculationService.buildPdfBytes(
        result,
        scopedTitle: scopedTitle,
        brandsOverride: brandsOverride,
        productsOverride: productsOverride,
        linesOverride: linesOverride,
        displayFormatter: displayFormatter,
      );
      final stamp = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
      final safeFirm = result.firmLabel.replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_');
      await downloadFile(
        bytes: bytes,
        fileName: '${safeFirm}_${fileTag}_$stamp.pdf',
        mimeType: 'application/pdf',
      );
      if (ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(
          const SnackBar(
            backgroundColor: Color(0xFF15803D),
            content: Text('Scheme Calculation PDF downloaded.'),
          ),
        );
      }
    } catch (e) {
      if (ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(
          SnackBar(content: Text('PDF export failed: $e')),
        );
      }
    }
  }

  Future<void> _openVoucher(
    BuildContext ctx,
    CollectionProvider provider, {
    required String sourceChannel,
    required String voucherId,
    required String voucherNo,
    bool popDialogIfEdited = false,
  }) async {
    SalesBillModel? targetBill;
    SalesOrderModel? targetOrder;

    if (sourceChannel == 'Billing') {
      for (final b in provider.salesBills) {
        if (b.id == voucherId ||
            (voucherNo.isNotEmpty && b.billNumber == voucherNo)) {
          targetBill = b;
          break;
        }
      }
    } else {
      for (final b in provider.salesBills) {
        if ((b.orderId ?? '').trim() == voucherId &&
            b.status.trim().toLowerCase() != 'cancelled') {
          targetBill = b;
          break;
        }
      }
      if (targetBill == null) {
        for (final o in provider.salesOrders) {
          if (o.id == voucherId ||
              (voucherNo.isNotEmpty && o.orderNumber == voucherNo)) {
            targetOrder = o;
            break;
          }
        }
      }
    }

    if (targetBill != null &&
        targetBill.status.trim().toLowerCase() == 'cancelled') {
      if (ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(
          SnackBar(content: Text('Bill $voucherNo is cancelled.')),
        );
      }
      return;
    }

    if (targetBill == null && targetOrder == null) {
      if (ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(
          SnackBar(content: Text('Voucher $voucherNo not found.')),
        );
      }
      return;
    }

    final savedBill = await ErpSalesInvoiceEditorDialog.show(
      ctx,
      existingBill: targetBill,
      sourceOrder: targetOrder,
    );
    if (savedBill != null && ctx.mounted) {
      ScaffoldMessenger.of(ctx).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF15803D),
          content: Text('Sales Bill #${savedBill.billNumber} updated.'),
        ),
      );
      if (popDialogIfEdited && Navigator.of(ctx).canPop()) {
        Navigator.of(ctx).pop();
      }
    }
  }

  Future<void> _openInDetailModal(
    SchemeCalculationResult result, {
    SchemeVoucherSummary? voucher,
    SchemeBrandSummary? brand,
    SchemeProductSummary? product,
    required String Function(String text) displayFormatter,
  }) async {
    final provider = context.read<CollectionProvider>();
    final baseLines = voucher?.lines ??
        brand?.lines ??
        product?.lines ??
        result.lines;
    final scopedTitle = voucher != null
        ? 'In Detail: ${voucher.voucherNo} (${displayFormatter(voucher.shopName)})'
        : brand != null
            ? 'In Detail: Brand ${brand.brand} (${brand.supplierCompany})'
            : product != null
                ? 'In Detail: ${product.displayName}'
                : 'In Detail Breakdown (${result.supplierCompanyLabel})';

    await showDialog<void>(
      context: context,
      builder: (dlgCtx) => _SchemeInDetailDialog(
        title: scopedTitle,
        result: result,
        initialLines: baseLines,
        initialVoucher: voucher,
        initialBrandFilter: brand?.brand,
        initialTab: (voucher != null || product != null) ? 2 : 0,
        displayFormatter: displayFormatter,
        onOpenVoucher: (src, id, no) => _openVoucher(
          dlgCtx,
          provider,
          sourceChannel: src,
          voucherId: id,
          voucherNo: no,
          popDialogIfEdited: true,
        ),
        onExportExcel: (b, p, l, tag) => _downloadExcel(
          dlgCtx,
          result,
          scopedTitle: scopedTitle,
          brandsOverride: b,
          productsOverride: p,
          linesOverride: l,
          fileTag: tag,
          displayFormatter: displayFormatter,
        ),
        onExportPdf: (b, p, l, tag) => _downloadPdf(
          dlgCtx,
          result,
          scopedTitle: scopedTitle,
          brandsOverride: b,
          productsOverride: p,
          linesOverride: l,
          fileTag: tag,
          displayFormatter: displayFormatter,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    String display(String s) => provider.formatBillingDisplay(s);

    final result = SchemeCalculationService.calculate(
      salesBills: provider.salesBills,
      salesOrders: provider.salesOrders,
      firmFilter: _firm,
      supplierCompanyFilter: _supplierCompany,
      salesmanFilter: _salesman,
      fromDate: _period?.start,
      toDate: _period?.end,
      sourceFilter: _sourceFilter,
      query: _query,
      displayFormatter: display,
    );

    final companyOptions = [
      'All Companies',
      ...result.availableSupplierCompanies,
    ];
    final effectiveCompany = companyOptions.contains(_supplierCompany)
        ? _supplierCompany
        : 'All Companies';
    final salesmanOptions = ['All Salesmen', ...result.availableSalesmen];
    final effectiveSalesman = salesmanOptions.contains(_salesman)
        ? _salesman
        : 'All Salesmen';

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Filters + Export Bar
              Container(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border(
                    bottom: BorderSide(color: Colors.grey.shade300),
                  ),
                ),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (widget.showFirmSelector)
                      SizedBox(
                        width: 175,
                        child: DropdownButtonFormField<String>(
                          key: ValueKey('scheme_calc_firm_$_firm'),
                          initialValue: _firm,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Firm',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            'Purva Enterprises',
                            'Manas Sales',
                            'All Firms',
                          ]
                              .map(
                                (f) => DropdownMenuItem(
                                  value: f,
                                  child: Text(
                                    f,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (v) {
                            if (v == null) return;
                            setState(() => _firm = v);
                            if (v != 'All Firms' &&
                                widget.firmNotifier != null) {
                              widget.firmNotifier!.value = v;
                            }
                          },
                        ),
                      ),
                    SizedBox(
                      width: 195,
                      child: DropdownButtonFormField<String>(
                        key: const ValueKey('scheme_calc_company_dropdown'),
                        initialValue: effectiveCompany,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Product Company',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        items: companyOptions
                            .map(
                              (c) => DropdownMenuItem(
                                value: c,
                                child: Text(c, overflow: TextOverflow.ellipsis),
                              ),
                            )
                            .toList(),
                        onChanged: (v) => setState(
                          () => _supplierCompany = v ?? 'All Companies',
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 195,
                      child: DropdownButtonFormField<SchemeSourceFilter>(
                        key: const ValueKey('scheme_calc_source_dropdown'),
                        initialValue: _sourceFilter,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Scheme Given Via',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        items: SchemeSourceFilter.values
                            .map(
                              (s) => DropdownMenuItem(
                                value: s,
                                child: Text(
                                  s.label,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _sourceFilter = v);
                        },
                      ),
                    ),
                    SizedBox(
                      width: 165,
                      child: DropdownButtonFormField<String>(
                        key: const ValueKey('scheme_calc_salesman_dropdown'),
                        initialValue: effectiveSalesman,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Salesman',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        items: salesmanOptions
                            .map(
                              (s) => DropdownMenuItem(
                                value: s,
                                child: Text(s, overflow: TextOverflow.ellipsis),
                              ),
                            )
                            .toList(),
                        onChanged: (v) =>
                            setState(() => _salesman = v ?? 'All Salesmen'),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('scheme_calc_date_range_btn'),
                      icon: const Icon(Icons.date_range, size: 17),
                      label: Text(
                        SchemeCalculationService.formatPeriodLabel(
                          _period?.start,
                          _period?.end,
                        ),
                      ),
                      onPressed: () async {
                        final picked = await showDateRangePicker(
                          context: context,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2035),
                          initialDateRange: _period,
                        );
                        if (picked != null && mounted) {
                          setState(() => _period = picked);
                        }
                      },
                    ),
                    ActionChip(
                      label: const Text(
                        'Today',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      onPressed: () => setState(
                        () => _period = DateTimeRange(start: today, end: today),
                      ),
                    ),
                    ActionChip(
                      label: const Text(
                        'Month',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      onPressed: () => setState(
                        () => _period = DateTimeRange(
                          start: DateTime(today.year, today.month, 1),
                          end: today,
                        ),
                      ),
                    ),
                    if (_period != null)
                      ActionChip(
                        label: const Text(
                          'All Dates',
                          style: TextStyle(fontSize: 11.5),
                        ),
                        onPressed: () => setState(() => _period = null),
                      ),
                    SizedBox(
                      width: 220,
                      child: TextField(
                        key: const ValueKey('scheme_calc_search_field'),
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search, size: 18),
                          hintText: 'Search Dettol, Durex, store...',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (v) => setState(() => _query = v),
                      ),
                    ),
                    FilledButton.icon(
                      key: const ValueKey('scheme_calc_excel_btn'),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF15803D),
                      ),
                      onPressed: result.lines.isEmpty
                          ? null
                          : () => _downloadExcel(
                              context,
                              result,
                              displayFormatter: display,
                            ),
                      icon: const Icon(Icons.table_view_rounded, size: 17),
                      label: const Text('Download Excel'),
                    ),
                    FilledButton.icon(
                      key: const ValueKey('scheme_calc_pdf_btn'),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFB91C1C),
                      ),
                      onPressed: result.lines.isEmpty
                          ? null
                          : () => _downloadPdf(
                              context,
                              result,
                              displayFormatter: display,
                            ),
                      icon: const Icon(Icons.picture_as_pdf_rounded, size: 17),
                      label: const Text('Download PDF'),
                    ),
                  ],
                ),
              ),

              // KPI Strip + Prominent In Detail Trigger
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                color: const Color(0xFFF8FAFC),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _kpiPill(
                      'Total Scheme Given',
                      '₹${_money(result.totalSchemeValue)}',
                      '${result.overallSchemePercent.toStringAsFixed(1)}% of Gross (Incl. GST)',
                      const Color(0xFF0F766E),
                    ),
                    _kpiPill(
                      'Discount Scheme',
                      '₹${_money(result.totalDiscountScheme)}',
                      '${result.totalPaidUnits} paid UT',
                      const Color(0xFF1D4ED8),
                    ),
                    _kpiPill(
                      'Free Qty Value',
                      '₹${_money(result.totalFreeGiftValue)}',
                      '${result.totalFreeUnits} free UT',
                      const Color(0xFFB45309),
                    ),
                    _kpiPill(
                      'Salesman vs Billing',
                      '₹${_money(result.totalSalesmanScheme)} / ₹${_money(result.totalBillingScheme)}',
                      '${result.totalStores} stores • ${result.totalVouchers} vouchers',
                      const Color(0xFF475569),
                    ),
                    const SizedBox(width: 4),
                    FilledButton.tonalIcon(
                      key: const ValueKey('scheme_calc_open_in_detail_btn'),
                      onPressed: result.lines.isEmpty
                          ? null
                          : () => _openInDetailModal(
                              result,
                              displayFormatter: display,
                            ),
                      icon: const Icon(Icons.analytics_outlined, size: 18),
                      label: Text(
                        'In Detail (Brands: ${result.brands.length} • SKUs: ${result.products.length})',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
              ),

              // View Mode Switcher
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFEEF2F6),
                  border: Border(
                    top: BorderSide(color: Colors.grey.shade300),
                    bottom: BorderSide(color: Colors.grey.shade300),
                  ),
                ),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      key: const ValueKey('scheme_view_vouchers_chip'),
                      label: Text('Store / Voucher (${result.vouchers.length})'),
                      selected: _viewMode == _SchemeViewMode.voucherWise,
                      onSelected: (_) =>
                          setState(() => _viewMode = _SchemeViewMode.voucherWise),
                    ),
                    ChoiceChip(
                      key: const ValueKey('scheme_view_brands_chip'),
                      label: Text(
                        'Brand-wise — Dettol, Durex... (${result.brands.length})',
                      ),
                      selected: _viewMode == _SchemeViewMode.brandWise,
                      onSelected: (_) =>
                          setState(() => _viewMode = _SchemeViewMode.brandWise),
                    ),
                    ChoiceChip(
                      key: const ValueKey('scheme_view_products_chip'),
                      label: Text('Product-wise (${result.products.length})'),
                      selected: _viewMode == _SchemeViewMode.productWise,
                      onSelected: (_) =>
                          setState(() => _viewMode = _SchemeViewMode.productWise),
                    ),
                  ],
                ),
              ),

              // Main Table Body
              if (result.lines.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(
                    child: Text(
                      'No schemes recorded for the selected company and time range.',
                      style: TextStyle(fontSize: 13.5, color: Color(0xFF64748B)),
                    ),
                  ),
                )
              else
                switch (_viewMode) {
                  _SchemeViewMode.voucherWise => _buildVoucherTable(
                    result,
                    provider,
                    display,
                  ),
                  _SchemeViewMode.brandWise => _buildBrandTable(
                    result,
                    display,
                  ),
                  _SchemeViewMode.productWise => _buildProductTable(
                    result,
                    display,
                  ),
                },
            ],
          ),
        ),
      ],
    );
  }

  Widget _kpiPill(String label, String value, String sub, Color accent) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: accent.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: accent,
            ),
          ),
          Text(
            value,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900),
          ),
          Text(
            sub,
            style: const TextStyle(fontSize: 10, color: Color(0xFF64748B)),
          ),
        ],
      ),
    );
  }

  Widget _buildVoucherTable(
    SchemeCalculationResult result,
    CollectionProvider provider,
    String Function(String) display,
  ) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(10),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowHeight: 38,
          dataRowMinHeight: 42,
          dataRowMaxHeight: 54,
          columnSpacing: 14,
          columns: const [
            DataColumn(label: Text('Date', style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(label: Text('Source', style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(label: Text('Bill / Order #', style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(label: Text('Store / Party', style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(label: Text('Salesman', style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(label: Text('Brands', style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(label: Text('Paid / Free', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
            DataColumn(label: Text('Disc Scheme ₹', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
            DataColumn(label: Text('Free Value ₹', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
            DataColumn(label: Text('Total Scheme ₹', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
            DataColumn(label: Text('Actions', style: TextStyle(fontWeight: FontWeight.bold))),
          ],
          rows: [
            for (final v in result.vouchers)
              DataRow(
                onSelectChanged: (_) => _openInDetailModal(
                  result,
                  voucher: v,
                  displayFormatter: display,
                ),
                cells: [
                  DataCell(Text(_date(v.date))),
                  DataCell(
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: v.sourceChannel == 'Billing'
                            ? const Color(0xFFDCFCE7)
                            : const Color(0xFFDBEAFE),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        v.subSourceLabel,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: v.sourceChannel == 'Billing'
                              ? const Color(0xFF166534)
                              : const Color(0xFF1E40AF),
                        ),
                      ),
                    ),
                  ),
                  DataCell(
                    Tooltip(
                      message: v.sourceChannel == 'Billing'
                          ? 'Click to open Sales Bill ${v.voucherNo}'
                          : 'Click to open Order ${v.voucherNo} in Billing',
                      child: InkWell(
                        key: ValueKey('scheme_voucher_link_${v.voucherId}'),
                        borderRadius: BorderRadius.circular(5),
                        onTap: () => _openVoucher(
                          context,
                          provider,
                          sourceChannel: v.sourceChannel,
                          voucherId: v.voucherId,
                          voucherNo: v.voucherNo,
                        ),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEFF6FF),
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(
                              color: const Color(0xFF93C5FD),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.receipt_long_outlined,
                                size: 13,
                                color: Color(0xFF1D4ED8),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                v.voucherNo,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF1D4ED8),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  DataCell(Text(display(v.shopName))),
                  DataCell(Text(v.salesmanName)),
                  DataCell(Text(v.brands.join(', '))),
                  DataCell(Text('${v.paidUnits} / ${v.freeUnits} UT')),
                  DataCell(Text(_money(v.discountSchemeAmount))),
                  DataCell(Text(_money(v.freeGiftValue))),
                  DataCell(
                    Text(
                      '₹${_money(v.totalSchemeValue)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F766E),
                      ),
                    ),
                  ),
                  DataCell(
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        OutlinedButton.icon(
                          key: ValueKey('scheme_open_bill_${v.voucherId}'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF1D4ED8),
                            side: const BorderSide(color: Color(0xFF93C5FD)),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                          ),
                          onPressed: () => _openVoucher(
                            context,
                            provider,
                            sourceChannel: v.sourceChannel,
                            voucherId: v.voucherId,
                            voucherNo: v.voucherNo,
                          ),
                          icon: const Icon(
                            Icons.receipt_long_outlined,
                            size: 15,
                          ),
                          label: Text(
                            v.sourceChannel == 'Billing'
                                ? 'Open Bill'
                                : 'Open Order',
                          ),
                        ),
                        const SizedBox(width: 6),
                        OutlinedButton(
                          key: ValueKey('scheme_voucher_detail_${v.voucherId}'),
                          onPressed: () => _openInDetailModal(
                            result,
                            voucher: v,
                            displayFormatter: display,
                          ),
                          child: const Text('In Detail'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildBrandTable(
    SchemeCalculationResult result,
    String Function(String) display,
  ) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(10),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowHeight: 38,
          dataRowMinHeight: 42,
          dataRowMaxHeight: 54,
          columnSpacing: 14,
          columns: const [
            DataColumn(label: Text('Brand', style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(label: Text('Company', style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(label: Text('SKUs', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
            DataColumn(label: Text('Bills / Orders', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
            DataColumn(label: Text('Stores', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
            DataColumn(label: Text('Paid UT', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
            DataColumn(label: Text('Free UT', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
            DataColumn(label: Text('Gross Sale ₹', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
            DataColumn(label: Text('Disc Scheme ₹', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
            DataColumn(label: Text('Free Value ₹', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
            DataColumn(label: Text('Total Scheme ₹', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
            DataColumn(label: Text('Scheme %', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
            DataColumn(label: Text('Product Breakdown', style: TextStyle(fontWeight: FontWeight.bold))),
          ],
          rows: [
            for (final b in result.brands)
              DataRow(
                onSelectChanged: (_) => _openInDetailModal(
                  result,
                  brand: b,
                  displayFormatter: display,
                ),
                cells: [
                  DataCell(
                    Text(
                      b.brand,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  DataCell(Text(b.supplierCompany)),
                  DataCell(Text('${b.productCount}')),
                  DataCell(Text('${b.voucherCount}')),
                  DataCell(Text('${b.storeCount}')),
                  DataCell(Text('${b.paidUnits}')),
                  DataCell(Text('${b.freeUnits}')),
                  DataCell(Text(_money(b.grossAmount))),
                  DataCell(Text(_money(b.discountSchemeAmount))),
                  DataCell(Text(_money(b.freeGiftValue))),
                  DataCell(
                    Text(
                      '₹${_money(b.totalSchemeValue)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F766E),
                      ),
                    ),
                  ),
                  DataCell(Text('${b.effectiveSchemePercent.toStringAsFixed(1)}%')),
                  DataCell(
                    OutlinedButton(
                      key: ValueKey('scheme_brand_detail_${b.key}'),
                      onPressed: () => _openInDetailModal(
                        result,
                        brand: b,
                        displayFormatter: display,
                      ),
                      child: const Text('In Detail'),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildProductTable(
    SchemeCalculationResult result,
    String Function(String) display,
  ) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(10),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowHeight: 38,
          dataRowMinHeight: 42,
          dataRowMaxHeight: 54,
          columnSpacing: 14,
          columns: const [
            DataColumn(label: Text('Product / SKU', style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(label: Text('Brand', style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(label: Text('Company', style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(label: Text('Stores', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
            DataColumn(label: Text('Paid UT', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
            DataColumn(label: Text('Free UT', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
            DataColumn(label: Text('Gross Sale ₹', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
            DataColumn(label: Text('Disc Scheme ₹', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
            DataColumn(label: Text('Free Value ₹', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
            DataColumn(label: Text('Total Scheme ₹', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
            DataColumn(label: Text('Detail', style: TextStyle(fontWeight: FontWeight.bold))),
          ],
          rows: [
            for (final p in result.products)
              DataRow(
                onSelectChanged: (_) => _openInDetailModal(
                  result,
                  product: p,
                  displayFormatter: display,
                ),
                cells: [
                  DataCell(
                    Text(
                      p.displayName,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  DataCell(Text(p.brand)),
                  DataCell(Text(p.supplierCompany)),
                  DataCell(Text('${p.storeCount}')),
                  DataCell(Text('${p.paidUnits}')),
                  DataCell(Text('${p.freeUnits}')),
                  DataCell(Text(_money(p.grossAmount))),
                  DataCell(Text(_money(p.discountSchemeAmount))),
                  DataCell(Text(_money(p.freeGiftValue))),
                  DataCell(
                    Text(
                      '₹${_money(p.totalSchemeValue)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F766E),
                      ),
                    ),
                  ),
                  DataCell(
                    OutlinedButton(
                      key: ValueKey('scheme_product_detail_${p.key}'),
                      onPressed: () => _openInDetailModal(
                        result,
                        product: p,
                        displayFormatter: display,
                      ),
                      child: const Text('In Detail'),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _SchemeInDetailDialog extends StatefulWidget {
  final String title;
  final SchemeCalculationResult result;
  final List<SchemeLineRecord> initialLines;
  final SchemeVoucherSummary? initialVoucher;
  final String? initialBrandFilter;
  final int initialTab;
  final String Function(String text) displayFormatter;
  final Future<void> Function(
    String sourceChannel,
    String voucherId,
    String voucherNo,
  ) onOpenVoucher;
  final Future<void> Function(
    List<SchemeBrandSummary> brands,
    List<SchemeProductSummary> products,
    List<SchemeLineRecord> lines,
    String fileTag,
  ) onExportExcel;
  final Future<void> Function(
    List<SchemeBrandSummary> brands,
    List<SchemeProductSummary> products,
    List<SchemeLineRecord> lines,
    String fileTag,
  ) onExportPdf;

  const _SchemeInDetailDialog({
    required this.title,
    required this.result,
    required this.initialLines,
    this.initialVoucher,
    this.initialBrandFilter,
    this.initialTab = 0,
    required this.displayFormatter,
    required this.onOpenVoucher,
    required this.onExportExcel,
    required this.onExportPdf,
  });

  @override
  State<_SchemeInDetailDialog> createState() => _SchemeInDetailDialogState();
}

class _SchemeInDetailDialogState extends State<_SchemeInDetailDialog> {
  late int _tabIndex;
  String? _selectedBrand;

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTab;
    _selectedBrand = widget.initialBrandFilter;
  }

  String _money(num v) => NumberFormat('#,##0.00', 'en_IN').format(v);

  @override
  Widget build(BuildContext context) {
    final brands = SchemeCalculationService.aggregateBrands(widget.initialLines);
    final scopedLines = _selectedBrand == null
        ? widget.initialLines
        : widget.initialLines
            .where(
              (l) =>
                  l.brand.trim().toLowerCase() ==
                  _selectedBrand!.trim().toLowerCase(),
            )
            .toList();
    final products = SchemeCalculationService.aggregateProducts(scopedLines);
    final totalScheme = scopedLines.fold(0.0, (s, l) => s + l.totalSchemeValue);
    final totalDisc = scopedLines.fold(
      0.0,
      (s, l) => s + l.discountSchemeAmount,
    );
    final totalFreeVal = scopedLines.fold(0.0, (s, l) => s + l.freeGiftValue);
    final totalFreeUt = scopedLines.fold(0, (s, l) => s + l.freeUnits);

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: SizedBox(
        width: 1020,
        height: MediaQuery.sizeOf(context).height * 0.82,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              decoration: const BoxDecoration(
                color: Color(0xFF0F172A),
                borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'Total Scheme ₹${_money(totalScheme)} (Disc ₹${_money(totalDisc)} + Free ₹${_money(totalFreeVal)} / $totalFreeUt UT)',
                          style: const TextStyle(
                            color: Color(0xFF99F6E4),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.initialVoucher != null) ...[
                    FilledButton.icon(
                      key: const ValueKey('scheme_detail_header_open_bill_btn'),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF1D4ED8),
                      ),
                      onPressed: () => widget.onOpenVoucher(
                        widget.initialVoucher!.sourceChannel,
                        widget.initialVoucher!.voucherId,
                        widget.initialVoucher!.voucherNo,
                      ),
                      icon: const Icon(Icons.receipt_long_outlined, size: 16),
                      label: Text(
                        widget.initialVoucher!.sourceChannel == 'Billing'
                            ? 'Open Bill'
                            : 'Open Order',
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  FilledButton.icon(
                    key: const ValueKey('scheme_detail_excel_btn'),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF15803D),
                    ),
                    onPressed: () => widget.onExportExcel(
                      brands,
                      products,
                      scopedLines,
                      _selectedBrand != null
                          ? 'Scheme_${_selectedBrand!.replaceAll(' ', '_')}'
                          : 'Scheme_In_Detail',
                    ),
                    icon: const Icon(Icons.table_view_rounded, size: 16),
                    label: const Text('Excel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: const ValueKey('scheme_detail_pdf_btn'),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFB91C1C),
                    ),
                    onPressed: () => widget.onExportPdf(
                      brands,
                      products,
                      scopedLines,
                      _selectedBrand != null
                          ? 'Scheme_${_selectedBrand!.replaceAll(' ', '_')}'
                          : 'Scheme_In_Detail',
                    ),
                    icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                    label: const Text('PDF'),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white70),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            // Brand quick filter chips + Mode switcher
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              color: const Color(0xFFF1F5F9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        key: const ValueKey('scheme_detail_tab_brand'),
                        label: Text('Brand-wise (${brands.length})'),
                        selected: _tabIndex == 0,
                        onSelected: (_) => setState(() => _tabIndex = 0),
                      ),
                      ChoiceChip(
                        key: const ValueKey('scheme_detail_tab_product'),
                        label: Text('Product-wise (${products.length})'),
                        selected: _tabIndex == 1,
                        onSelected: (_) => setState(() => _tabIndex = 1),
                      ),
                      ChoiceChip(
                        key: const ValueKey('scheme_detail_tab_stores'),
                        label: Text('Store / Lines (${scopedLines.length})'),
                        selected: _tabIndex == 2,
                        onSelected: (_) => setState(() => _tabIndex = 2),
                      ),
                    ],
                  ),
                  if (brands.length > 1) ...[
                    const SizedBox(height: 6),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          FilterChip(
                            label: const Text('All Brands'),
                            selected: _selectedBrand == null,
                            onSelected: (_) =>
                                setState(() => _selectedBrand = null),
                          ),
                          for (final b in brands)
                            Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: FilterChip(
                                key: ValueKey('scheme_detail_brand_chip_${b.brand}'),
                                label: Text(
                                  '${b.brand} (₹${_money(b.totalSchemeValue)})',
                                ),
                                selected:
                                    _selectedBrand?.toLowerCase() ==
                                    b.brand.toLowerCase(),
                                onSelected: (_) => setState(() {
                                  _selectedBrand = b.brand;
                                  _tabIndex = 1; // Jump to that brand's SKUs
                                }),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),

            // Detail Content
            Expanded(
              child: switch (_tabIndex) {
                0 => SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        columns: const [
                          DataColumn(label: Text('Brand', style: TextStyle(fontWeight: FontWeight.bold))),
                          DataColumn(label: Text('Company', style: TextStyle(fontWeight: FontWeight.bold))),
                          DataColumn(label: Text('SKUs', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
                          DataColumn(label: Text('Paid UT', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
                          DataColumn(label: Text('Free UT', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
                          DataColumn(label: Text('Disc ₹', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
                          DataColumn(label: Text('Free ₹', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
                          DataColumn(label: Text('Total Scheme ₹', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
                        ],
                        rows: [
                          for (final b in brands)
                            DataRow(
                              onSelectChanged: (_) => setState(() {
                                _selectedBrand = b.brand;
                                _tabIndex = 1;
                              }),
                              cells: [
                                DataCell(
                                  Text(
                                    b.brand,
                                    style: const TextStyle(fontWeight: FontWeight.w800),
                                  ),
                                ),
                                DataCell(Text(b.supplierCompany)),
                                DataCell(Text('${b.productCount}')),
                                DataCell(Text('${b.paidUnits}')),
                                DataCell(Text('${b.freeUnits}')),
                                DataCell(Text(_money(b.discountSchemeAmount))),
                                DataCell(Text(_money(b.freeGiftValue))),
                                DataCell(
                                  Text(
                                    '₹${_money(b.totalSchemeValue)}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF0F766E),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                1 => SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        columns: const [
                          DataColumn(label: Text('Product', style: TextStyle(fontWeight: FontWeight.bold))),
                          DataColumn(label: Text('Brand', style: TextStyle(fontWeight: FontWeight.bold))),
                          DataColumn(label: Text('Paid UT', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
                          DataColumn(label: Text('Free UT', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
                          DataColumn(label: Text('Disc ₹', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
                          DataColumn(label: Text('Free ₹', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
                          DataColumn(label: Text('Total Scheme ₹', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
                        ],
                        rows: [
                          for (final p in products)
                            DataRow(
                              onSelectChanged: (_) => setState(() => _tabIndex = 2),
                              cells: [
                                DataCell(
                                  Text(
                                    p.displayName,
                                    style: const TextStyle(fontWeight: FontWeight.w700),
                                  ),
                                ),
                                DataCell(Text(p.brand)),
                                DataCell(Text('${p.paidUnits}')),
                                DataCell(Text('${p.freeUnits}')),
                                DataCell(Text(_money(p.discountSchemeAmount))),
                                DataCell(Text(_money(p.freeGiftValue))),
                                DataCell(
                                  Text(
                                    '₹${_money(p.totalSchemeValue)}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF0F766E),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                _ => SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        columns: const [
                          DataColumn(label: Text('Date', style: TextStyle(fontWeight: FontWeight.bold))),
                          DataColumn(label: Text('Source', style: TextStyle(fontWeight: FontWeight.bold))),
                          DataColumn(label: Text('Ref #', style: TextStyle(fontWeight: FontWeight.bold))),
                          DataColumn(label: Text('Store', style: TextStyle(fontWeight: FontWeight.bold))),
                          DataColumn(label: Text('Salesman', style: TextStyle(fontWeight: FontWeight.bold))),
                          DataColumn(label: Text('Product', style: TextStyle(fontWeight: FontWeight.bold))),
                          DataColumn(label: Text('Scheme', style: TextStyle(fontWeight: FontWeight.bold))),
                          DataColumn(label: Text('Total Scheme ₹', style: TextStyle(fontWeight: FontWeight.bold)), numeric: true),
                          DataColumn(label: Text('Bill', style: TextStyle(fontWeight: FontWeight.bold))),
                        ],
                        rows: [
                          for (final entry in scopedLines.asMap().entries)
                            DataRow(
                              cells: [
                                DataCell(
                                  Text(
                                    DateFormat(
                                      'dd-MMM-yyyy',
                                    ).format(entry.value.date),
                                  ),
                                ),
                                DataCell(Text(entry.value.subSourceLabel)),
                                DataCell(
                                  InkWell(
                                    key: ValueKey(
                                      'scheme_detail_voucher_link_${entry.key}',
                                    ),
                                    borderRadius: BorderRadius.circular(5),
                                    onTap: () => widget.onOpenVoucher(
                                      entry.value.sourceChannel,
                                      entry.value.voucherId,
                                      entry.value.voucherNo,
                                    ),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFEFF6FF),
                                        borderRadius: BorderRadius.circular(5),
                                        border: Border.all(
                                          color: const Color(0xFF93C5FD),
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.receipt_long_outlined,
                                            size: 13,
                                            color: Color(0xFF1D4ED8),
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            entry.value.voucherNo,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w800,
                                              color: Color(0xFF1D4ED8),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                DataCell(
                                  Text(
                                    widget.displayFormatter(
                                      entry.value.shopName,
                                    ),
                                  ),
                                ),
                                DataCell(Text(entry.value.salesmanName)),
                                DataCell(Text(entry.value.displayName)),
                                DataCell(Text(entry.value.schemeTag)),
                                DataCell(
                                  Text(
                                    '₹${_money(entry.value.totalSchemeValue)}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF0F766E),
                                    ),
                                  ),
                                ),
                                DataCell(
                                  OutlinedButton.icon(
                                    key: ValueKey(
                                      'scheme_detail_open_bill_${entry.key}',
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: const Color(0xFF1D4ED8),
                                      side: const BorderSide(
                                        color: Color(0xFF93C5FD),
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                    ),
                                    onPressed: () => widget.onOpenVoucher(
                                      entry.value.sourceChannel,
                                      entry.value.voucherId,
                                      entry.value.voucherNo,
                                    ),
                                    icon: const Icon(
                                      Icons.receipt_long_outlined,
                                      size: 14,
                                    ),
                                    label: Text(
                                      entry.value.sourceChannel == 'Billing'
                                          ? 'Open Bill'
                                          : 'Open Order',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
              },
            ),
          ],
        ),
      ),
    );
  }
}
