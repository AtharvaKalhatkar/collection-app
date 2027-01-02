import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:excel/excel.dart' as xl;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../models/collection_model.dart';
import '../widgets/billing_type_dropdown.dart';
import '../models/user_model.dart';
import '../providers/collection_provider.dart';
import '../utils/currency_formatter.dart';
import '../utils/theme.dart';
import '../utils/file_download/file_download.dart';
import 'collection_details_dialog.dart';
import '../utils/marathi_search_helper.dart';
import '../widgets/tally_sync_dialog.dart';
import '../widgets/cash_counter_card.dart';
import '../providers/auth_provider.dart';

class StatementScreen extends StatefulWidget {
  final BillingType? initialBillingType;
  final String? initialBusiness;
  final PaymentMode? initialMode;
  final String? initialRouteId;
  final String? initialShopId;
  final DateTime? initialDate;
  final DateTimeRange? initialDateRange;

  const StatementScreen({
    super.key,
    this.initialBillingType,
    this.initialBusiness,
    this.initialMode,
    this.initialRouteId,
    this.initialShopId,
    this.initialDate,
    this.initialDateRange,
  });

  @override
  State<StatementScreen> createState() => _StatementScreenState();
}

class _StatementScreenState extends State<StatementScreen> {
  BillingType? _billingType;
  String? _selectedBusiness; // null means 'All'
  DateTime? _startDate;
  DateTime? _endDate;
  bool _filterByDate = true;
  String? _selectedRouteId; // null means 'All Routes'
  String? _selectedShopId; // null means 'All Outlets'
  String? _selectedCollectionStaff; // null means all collection staff
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();
  PaymentMode? _selectedMode; // null means 'All Modes'
  bool _isExporting = false;

  @override
  void initState() {
    super.initState();
    _billingType = widget.initialBillingType;
    _selectedBusiness = widget.initialBusiness;
    _selectedMode = widget.initialMode;
    _selectedRouteId = widget.initialRouteId;
    _selectedShopId = widget.initialShopId;

    if (widget.initialDateRange != null) {
      _startDate = widget.initialDateRange!.start;
      _endDate = widget.initialDateRange!.end;
      _filterByDate = true;
    } else if (widget.initialDate != null) {
      _startDate = widget.initialDate;
      _endDate = widget.initialDate;
      _filterByDate = true;
    } else {
      final now = DateTime.now();
      _startDate = DateTime(now.year, now.month, now.day);
      _endDate = DateTime(now.year, now.month, now.day);
      _filterByDate = true;
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _pickDateRange() async {
    final now = DateTime.now();
    final initialRange = (_startDate != null && _endDate != null)
        ? DateTimeRange(start: _startDate!, end: _endDate!)
        : DateTimeRange(start: now, end: now);

    final picked = await showDateRangePicker(
      context: context,
      initialDateRange: initialRange,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
      helpText: 'SELECT STATEMENT DATE RANGE',
      saveText: 'APPLY',
    );
    if (picked != null) {
      setState(() {
        _startDate = picked.start;
        _endDate = picked.end;
        _filterByDate = true;
      });
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _startDate ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
      helpText: 'SELECT STATEMENT DATE',
    );
    if (picked != null) {
      setState(() {
        _startDate = picked;
        _endDate = picked;
        _filterByDate = true;
      });
    }
  }

  String _getDateRangeDisplay() {
    if (!_filterByDate || _startDate == null || _endDate == null) {
      return 'All Dates';
    }
    final sameDay =
        _startDate!.year == _endDate!.year &&
        _startDate!.month == _endDate!.month &&
        _startDate!.day == _endDate!.day;
    if (sameDay) {
      return DateFormat('dd MMM yyyy').format(_startDate!);
    }
    return '${DateFormat('dd MMM').format(_startDate!)} - ${DateFormat('dd MMM yyyy').format(_endDate!)}';
  }

  bool get _hasActiveFilters {
    final now = DateTime.now();
    final isToday =
        _startDate != null &&
        _endDate != null &&
        _startDate!.year == now.year &&
        _startDate!.month == now.month &&
        _startDate!.day == now.day &&
        _endDate!.year == now.year &&
        _endDate!.month == now.month &&
        _endDate!.day == now.day;

    return _selectedBusiness != null ||
        !_filterByDate ||
        !isToday ||
        _selectedRouteId != null ||
        _selectedShopId != null ||
        _selectedCollectionStaff != null ||
        _selectedMode != null ||
        _searchQuery.isNotEmpty;
  }

  void _resetFilters() {
    final now = DateTime.now();
    setState(() {
      _selectedBusiness = null;
      _startDate = DateTime(now.year, now.month, now.day);
      _endDate = DateTime(now.year, now.month, now.day);
      _filterByDate = true;
      _selectedRouteId = null;
      _selectedShopId = null;
      _selectedCollectionStaff = null;
      _selectedMode = null;
      _searchQuery = '';
      _searchController.clear();
    });
  }

  List<CollectionModel> _getFilteredCollections(CollectionProvider provider) {
    return provider.collections.forBusiness(_selectedBusiness)
        .map((c) => c.forBillingType(_billingType)).whereType<CollectionModel>().where((c) {
      // 1. Date Range Filter
      if (_filterByDate && _startDate != null && _endDate != null) {
        if (!c.isCollectedInDateRange(_startDate!, _endDate!)) {
          return false;
        }
      }

      // 2. Firm Filter
      if (_selectedBusiness != null && _selectedBusiness != 'All') {
        if (c.businessName != _selectedBusiness) return false;
      }

      // 3. Route Filter
      if (_selectedRouteId != null && _selectedRouteId!.isNotEmpty) {
        if (c.routeId != _selectedRouteId) return false;
      }

      // 4. Outlet / Shop Filter
      if (_selectedShopId != null && _selectedShopId!.isNotEmpty) {
        if (c.shopId != _selectedShopId) return false;
      }

      // 5. Payment Mode Filter
      if (_selectedMode != null) {
        if (c.paymentMode != _selectedMode) return false;
      }

      // 6. Collection Staff Filter
      if (_selectedCollectionStaff != null) {
        final target = _selectedCollectionStaff!.trim().toLowerCase();
        final rawStaff = c.salesmanName.trim().toLowerCase();
        final plainStaff = UserModel.cleanPlainName(
          c.salesmanName,
        ).trim().toLowerCase();
        if (rawStaff != target && plainStaff != target) {
          return false;
        }
      }

      // 7. Outlet Name, Bill #, Reference Search Filter
      if (_searchQuery.trim().isNotEmpty) {
        final q = _searchQuery.toLowerCase().trim();
        final matchShop = MarathiSearchHelper.matches(c.shopName, q);
        final matchBill = c.billNumber.toLowerCase().contains(q);
        final matchRoute = MarathiSearchHelper.matches(c.routeName, q);
        final matchRef = c.referenceNumber?.toLowerCase().contains(q) ?? false;
        final matchCheque = c.chequeNumber?.toLowerCase().contains(q) ?? false;
        final matchBank = c.bankName?.toLowerCase().contains(q) ?? false;
        if (!matchShop &&
            !matchBill &&
            !matchRoute &&
            !matchRef &&
            !matchCheque &&
            !matchBank) {
          return false;
        }
      }

      return true;
    }).toList()..sort((a, b) => b.collectedAt.compareTo(a.collectedAt));
  }

  List<String> _getCollectionStaffNames(
    CollectionProvider provider,
    AuthProvider? auth,
  ) {
    final names = <String>{
      for (final user in auth?.users ?? const [])
        if (user.isSalesman || user.isCollection || user.isDriver)
          user.plainName,
      for (final collection in provider.collections)
        if (collection.salesmanName.trim().isNotEmpty)
          UserModel.cleanPlainName(collection.salesmanName).trim(),
    };
    final sorted = names.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return sorted;
  }

  Widget _buildStaffCollectionSummary(List<CollectionModel> records) {
    final totals = <String, double>{};
    final receiptCounts = <String, int>{};
    for (final record in records) {
      final name = record.salesmanName.trim().isEmpty
          ? 'Unknown staff'
          : record.salesmanName.trim();
      totals.update(
        name,
        (total) => total + record.collectedAmount,
        ifAbsent: () => record.collectedAmount,
      );
      receiptCounts.update(name, (count) => count + 1, ifAbsent: () => 1);
    }

    final staffNames = totals.keys.toList()
      ..sort((a, b) => totals[b]!.compareTo(totals[a]!));
    return Container(
      key: const ValueKey('statement_staff_collection_summary'),
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.badge_outlined,
                size: 13,
                color: Color(0xFF475569),
              ),
              const SizedBox(width: 5),
              const Text(
                'COLLECTION BY STAFF',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.4,
                  color: Color(0xFF475569),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (staffNames.isEmpty)
            const Text(
              'No collections for the selected filters.',
              style: TextStyle(fontSize: 11, color: Colors.blueGrey),
            )
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: staffNames.map((name) {
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFCBD5E1)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '(${receiptCounts[name]} receipts)',
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: Color(0xFF64748B),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        CurrencyFormatter.format(totals[name]!),
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.primary,
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }

  Color _getModeColor(PaymentMode mode) {
    switch (mode) {
      case PaymentMode.cash:
        return AppTheme.cashColor;
      case PaymentMode.upi:
        return AppTheme.upiColor;
      case PaymentMode.cheque:
        return AppTheme.chequeColor;
      case PaymentMode.netBanking:
        return AppTheme.netBankingColor;
    }
  }

  // --- EXCEL (.xlsx) EXPORT ---
  Future<void> _exportToExcel(List<CollectionModel> records) async {
    setState(() => _isExporting = true);
    try {
      final excel = xl.Excel.createExcel();
      final sheetName = excel.getDefaultSheet() ?? 'Statement';
      final sheet = excel[sheetName];

      // Professional column widths for Collection Statement
      final colWidths = <int, double>{
        0: 8.0, // S.No
        1: 22.0, // Date & Time
        2: 20.0, // Firm Name
        3: 18.0, // Route
        4: 30.0, // Outlet / Shop Name
        5: 16.0, // Bill Number
        6: 14.0, // Bill Date
        7: 16.0, // Payment Mode
        8: 18.0, // Deposit Bank
        9: 22.0, // Collected Amount (INR)
        10: 22.0, // Total Bill Amount (INR)
        11: 22.0, // Pending Balance (INR)
        12: 24.0, // Payment Reference / Cheque
        13: 16.0, // Salesman
      };
      colWidths.forEach((col, w) => sheet.setColumnWidth(col, w));

      // Executive Header Style
      final headerStyle = xl.CellStyle(
        bold: true,
        fontColorHex: xl.ExcelColor.fromHexString('#FFFFFF'),
        backgroundColorHex: xl.ExcelColor.fromHexString('#1E293B'),
        horizontalAlign: xl.HorizontalAlign.Center,
        verticalAlign: xl.VerticalAlign.Center,
        topBorder: xl.Border(
          borderStyle: xl.BorderStyle.Thin,
          borderColorHex: xl.ExcelColor.fromHexString('#0F172A'),
        ),
        bottomBorder: xl.Border(
          borderStyle: xl.BorderStyle.Medium,
          borderColorHex: xl.ExcelColor.fromHexString('#0F172A'),
        ),
      );

      final thinBorder = xl.Border(
        borderStyle: xl.BorderStyle.Thin,
        borderColorHex: xl.ExcelColor.fromHexString('#E2E8F0'),
      );

      final headers = [
        'S.No',
        'Date & Time',
        'Firm Name',
        'Route',
        'Outlet / Shop Name',
        'Bill Number',
        'Bill Date',
        'Payment Mode',
        'Deposit Bank',
        'Collected Amount (INR)',
        'Total Bill Amount (INR)',
        'Pending Balance (INR)',
        'Payment Reference / Cheque',
        'Salesman',
      ];

      for (int c = 0; c < headers.length; c++) {
        final cell = sheet.cell(
          xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0),
        );
        cell.value = xl.TextCellValue(headers[c]);
        cell.cellStyle = headerStyle;
      }

      // Data rows
      for (int i = 0; i < records.length; i++) {
        final c = records[i];
        final timeStr = DateFormat('dd-MM-yyyy hh:mm a').format(c.collectedAt);
        final billDateStr = DateFormat('dd-MM-yyyy').format(c.billDate);
        final bank = (c.bankName != null && c.bankName!.trim().isNotEmpty)
            ? c.bankName!.trim()
            : '-';
        final ref =
            c.referenceNumber ??
            (c.chequeNumber != null ? 'Chq #${c.chequeNumber}' : '-');
        final isEven = (i % 2 == 0);
        final rowBg = isEven
            ? xl.ExcelColor.fromHexString('#FFFFFF')
            : xl.ExcelColor.fromHexString('#F8FAFC');

        final rowValues = <xl.CellValue>[
          xl.IntCellValue(i + 1),
          xl.TextCellValue(timeStr),
          xl.TextCellValue(c.businessName),
          xl.TextCellValue(c.routeName),
          xl.TextCellValue(c.shopName),
          xl.TextCellValue(c.billNumber),
          xl.TextCellValue(billDateStr),
          xl.TextCellValue(c.paymentMode.label),
          xl.TextCellValue(bank),
          xl.DoubleCellValue(c.collectedAmount),
          xl.DoubleCellValue(c.billAmount),
          xl.DoubleCellValue(c.balanceAmount),
          xl.TextCellValue(ref),
          xl.TextCellValue(c.salesmanName),
        ];

        for (int col = 0; col < rowValues.length; col++) {
          final cell = sheet.cell(
            xl.CellIndex.indexByColumnRow(columnIndex: col, rowIndex: i + 1),
          );
          cell.value = rowValues[col];
          final isCenter =
              (col == 0 ||
              col == 1 ||
              col == 6 ||
              col == 7 ||
              col == 8 ||
              col == 13);
          final isRight = (col == 9 || col == 10 || col == 11);
          cell.cellStyle = xl.CellStyle(
            horizontalAlign: isRight
                ? xl.HorizontalAlign.Right
                : (isCenter
                      ? xl.HorizontalAlign.Center
                      : xl.HorizontalAlign.Left),
            verticalAlign: xl.VerticalAlign.Center,
            backgroundColorHex: rowBg,
            bottomBorder: thinBorder,
          );
        }
      }

      final bytes = excel.encode();
      if (bytes != null) {
        final dateStr = !_filterByDate
            ? 'All_Dates'
            : (_startDate != null && _endDate != null && _startDate == _endDate
                  ? DateFormat('yyyy-MM-dd').format(_startDate!)
                  : '${_startDate != null ? DateFormat('yyyy-MM-dd').format(_startDate!) : 'start'}_to_${_endDate != null ? DateFormat('yyyy-MM-dd').format(_endDate!) : 'end'}');
        final firmTag = _selectedBusiness?.replaceAll(' ', '_') ?? 'All_Firms';
        final modeTag = '${_selectedMode?.name ?? "All_Modes"}_${_billingType?.name ?? "All_Types"}';
        final routeTag = _selectedRouteId != null ? '_Route' : '';
        final fileName =
            'Collection_Statement_${firmTag}_${modeTag}_$dateStr$routeTag.xlsx';

        await downloadFile(
          bytes: bytes,
          fileName: fileName,
          mimeType:
              'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        );

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Row(
                children: [
                  const Icon(
                    Icons.table_view_outlined,
                    color: Colors.white,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('Excel file "$fileName" ready and downloaded!'),
                  ),
                ],
              ),
              backgroundColor: const Color(0xFF10B981),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error generating Excel: $e'),
            backgroundColor: AppTheme.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  // --- PDF EXPORT ---
  Future<void> _exportToPdf(
    List<CollectionModel> records,
    CollectionProvider provider,
  ) async {
    setState(() => _isExporting = true);
    try {
      final devanagariFont = await PdfGoogleFonts.notoSansDevanagariRegular();
      final devanagariBoldFont = await PdfGoogleFonts.notoSansDevanagariBold();
      final baseStyle = pw.TextStyle(font: devanagariFont, fontSize: 8.5);

      final headerTextStyle = pw.TextStyle(
        font: devanagariBoldFont,
        fontSize: 9,
        fontWeight: pw.FontWeight.bold,
        color: PdfColors.white,
      );

      final doc = pw.Document();
      final dateStr = _getDateRangeDisplay();
      final routeName = _selectedRouteId != null
          ? (provider.routes
                    .where((r) => r.id == _selectedRouteId)
                    .firstOrNull
                    ?.name ??
                'Route')
          : null;
      final shopName = _selectedShopId != null
          ? (provider.shops
                    .where((s) => s.id == _selectedShopId)
                    .firstOrNull
                    ?.name ??
                'Outlet')
          : null;
      final totalCollected = records.fold(0.0, (s, c) => s + c.collectedAmount);
      final totalBilled = provider.calculateTotalBilled(records);
      final totalDue = provider.calculateTotalBalanceDue(records);

      final firmTitle = _selectedBusiness ?? 'Purva Enterprises & Manas Sales';
      final modeTitle = '${_selectedMode?.label ?? "All Modes"} · ${_billingType?.label ?? "All billing types"}';

      doc.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(24),
          build: (pw.Context context) {
            return [
              // Header
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        firmTitle.toUpperCase(),
                        style: pw.TextStyle(
                          font: devanagariBoldFont,
                          fontSize: 16,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.indigo900,
                        ),
                      ),
                      pw.SizedBox(height: 2),
                      pw.Text(
                        'DAILY COLLECTION STATEMENT',
                        style: pw.TextStyle(
                          font: devanagariBoldFont,
                          fontSize: 12,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.grey700,
                        ),
                      ),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text(
                        'Date: $dateStr',
                        style: pw.TextStyle(font: devanagariFont, fontSize: 11),
                      ),
                      pw.Text(
                        'Mode: $modeTitle',
                        style: pw.TextStyle(font: devanagariFont, fontSize: 11),
                      ),
                      if (routeName != null)
                        pw.Text(
                          'Route: $routeName',
                          style: pw.TextStyle(
                            font: devanagariFont,
                            fontSize: 10,
                          ),
                        ),
                      if (shopName != null)
                        pw.Text(
                          'Outlet: $shopName',
                          style: pw.TextStyle(
                            font: devanagariFont,
                            fontSize: 10,
                          ),
                        ),
                      pw.Text(
                        'Officer: ${provider.salesmanName}',
                        style: pw.TextStyle(font: devanagariFont, fontSize: 11),
                      ),
                    ],
                  ),
                ],
              ),
              pw.Divider(thickness: 1.5, color: PdfColors.indigo800),
              pw.SizedBox(height: 8),

              // Summary Box
              pw.Container(
                padding: const pw.EdgeInsets.all(10),
                decoration: pw.BoxDecoration(
                  color: PdfColors.grey100,
                  borderRadius: const pw.BorderRadius.all(
                    pw.Radius.circular(6),
                  ),
                ),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
                  children: [
                    pw.Column(
                      children: [
                        pw.Text(
                          'TOTAL COLLECTED',
                          style: pw.TextStyle(
                            font: devanagariBoldFont,
                            fontSize: 9,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.grey700,
                          ),
                        ),
                        pw.SizedBox(height: 2),
                        pw.Text(
                          'INR ${totalCollected.toStringAsFixed(2)}',
                          style: pw.TextStyle(
                            font: devanagariBoldFont,
                            fontSize: 12,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.green800,
                          ),
                        ),
                      ],
                    ),
                    pw.Column(
                      children: [
                        pw.Text(
                          'TOTAL INVOICED',
                          style: pw.TextStyle(
                            font: devanagariBoldFont,
                            fontSize: 9,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.grey700,
                          ),
                        ),
                        pw.SizedBox(height: 2),
                        pw.Text(
                          'INR ${totalBilled.toStringAsFixed(2)}',
                          style: pw.TextStyle(
                            font: devanagariBoldFont,
                            fontSize: 12,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    pw.Column(
                      children: [
                        pw.Text(
                          'BALANCE DUE',
                          style: pw.TextStyle(
                            font: devanagariBoldFont,
                            fontSize: 9,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.grey700,
                          ),
                        ),
                        pw.SizedBox(height: 2),
                        pw.Text(
                          'INR ${totalDue.toStringAsFixed(2)}',
                          style: pw.TextStyle(
                            font: devanagariBoldFont,
                            fontSize: 12,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.red800,
                          ),
                        ),
                      ],
                    ),
                    pw.Column(
                      children: [
                        pw.Text(
                          'RECEIPTS',
                          style: pw.TextStyle(
                            font: devanagariBoldFont,
                            fontSize: 9,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.grey700,
                          ),
                        ),
                        pw.SizedBox(height: 2),
                        pw.Text(
                          '${records.length}',
                          style: pw.TextStyle(
                            font: devanagariBoldFont,
                            fontSize: 12,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              pw.SizedBox(height: 14),

              // Table
              pw.TableHelper.fromTextArray(
                headers: [
                  '#',
                  'Outlet / Shop',
                  'Firm',
                  'Route',
                  'Bill No',
                  'Mode',
                  'Deposit Bank',
                  'Collected',
                  'Balance',
                ],
                headerStyle: headerTextStyle,
                headerDecoration: const pw.BoxDecoration(
                  color: PdfColors.indigo900,
                ),
                cellStyle: baseStyle,
                cellAlignment: pw.Alignment.centerLeft,
                headerAlignment: pw.Alignment.centerLeft,
                cellPadding: const pw.EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 4,
                ),
                data: List.generate(records.length, (idx) {
                  final c = records[idx];
                  final bank =
                      (c.bankName != null && c.bankName!.trim().isNotEmpty)
                      ? c.bankName!.trim()
                      : '-';
                  return [
                    '${idx + 1}',
                    c.shopName,
                    c.businessName == 'Purva Enterprises'
                        ? 'Purva'
                        : c.businessName == 'Manas Sales'
                        ? 'Manas'
                        : 'Purva + Manas',
                    c.routeName,
                    c.billNumber,
                    c.paymentMode.label,
                    bank,
                    'INR ${c.collectedAmount.toStringAsFixed(0)}',
                    (() {
                      final bSum = provider.getBillSummary(
                        c.shopId,
                        c.billNumber,
                        businessName: c.businessName,
                        billingType: c.billingType,
                      );
                      final due = bSum != null
                          ? bSum.balanceDue
                          : (c.balanceRemaining ?? 0.0);
                      return due > 0.50
                          ? 'INR ${due.toStringAsFixed(0)}'
                          : 'Settled';
                    })(),
                  ];
                }),
              ),
              pw.SizedBox(height: 16),
              pw.Align(
                alignment: pw.Alignment.centerRight,
                child: pw.Text(
                  'Generated via Daily Collection Pro on ${DateFormat('dd-MM-yyyy hh:mm a').format(DateTime.now())}',
                  style: pw.TextStyle(
                    font: devanagariFont,
                    fontSize: 8,
                    color: PdfColors.grey600,
                  ),
                ),
              ),
            ];
          },
        ),
      );

      final pdfBytes = await doc.save();
      final dateTag = !_filterByDate
          ? 'All_Dates'
          : (_startDate != null && _endDate != null && _startDate == _endDate
                ? DateFormat('yyyy-MM-dd').format(_startDate!)
                : '${_startDate != null ? DateFormat('yyyy-MM-dd').format(_startDate!) : 'start'}_to_${_endDate != null ? DateFormat('yyyy-MM-dd').format(_endDate!) : 'end'}');
      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => pdfBytes,
        name: 'Collection_Statement_$dateTag.pdf',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error generating PDF: $e'),
            backgroundColor: AppTheme.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  void _showStatementPreview(
    List<CollectionModel> records,
    CollectionProvider provider,
  ) {
    final dateStr = _getDateRangeDisplay();
    final routeName = _selectedRouteId != null
        ? (provider.routes
                  .where((r) => r.id == _selectedRouteId)
                  .firstOrNull
                  ?.name ??
              'Route')
        : null;
    final shopName = _selectedShopId != null
        ? (provider.shops
                  .where((s) => s.id == _selectedShopId)
                  .firstOrNull
                  ?.name ??
              'Outlet')
        : null;
    final totalCollected = records.fold(0.0, (s, c) => s + c.collectedAmount);
    final totalBilled = provider.calculateTotalBilled(records);
    final totalDue = provider.calculateTotalBalanceDue(records);

    final firmTitle = _selectedBusiness ?? 'Purva Enterprises & Manas Sales';
    final modeTitle = '${_selectedMode?.label ?? "All Modes"} · ${_billingType?.label ?? "All billing types"}';

    showDialog(
      context: context,
      useSafeArea: false,
      builder: (ctx) => Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Statement Preview'),
            leading: IconButton(
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.pop(ctx),
            ),
          ),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                firmTitle.toUpperCase(),
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.indigo.shade900,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'DAILY COLLECTION STATEMENT',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.grey.shade700,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                'Date: $dateStr',
                                style: const TextStyle(fontSize: 11),
                                textAlign: TextAlign.end,
                              ),
                              Text(
                                'Mode: $modeTitle',
                                style: const TextStyle(fontSize: 11),
                                textAlign: TextAlign.end,
                              ),
                              if (routeName != null)
                                Text(
                                  'Route: $routeName',
                                  style: const TextStyle(fontSize: 10),
                                  textAlign: TextAlign.end,
                                ),
                              if (shopName != null)
                                Text(
                                  'Outlet: $shopName',
                                  style: const TextStyle(fontSize: 10),
                                  textAlign: TextAlign.end,
                                ),
                              Text(
                                'Officer: ${provider.salesmanName}',
                                style: const TextStyle(fontSize: 11),
                                textAlign: TextAlign.end,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const Divider(thickness: 1.5, color: Colors.indigo),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade100,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Wrap(
                        alignment: WrapAlignment.spaceAround,
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          Column(
                            children: [
                              Text(
                                'TOTAL COLLECTED',
                                style: TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.grey.shade700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'INR ${totalCollected.toStringAsFixed(2)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.green.shade800,
                                ),
                              ),
                            ],
                          ),
                          Column(
                            children: [
                              Text(
                                'TOTAL INVOICED',
                                style: TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.grey.shade700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'INR ${totalBilled.toStringAsFixed(2)}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                          Column(
                            children: [
                              Text(
                                'BALANCE DUE',
                                style: TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.grey.shade700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'INR ${totalDue.toStringAsFixed(2)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.red.shade800,
                                ),
                              ),
                            ],
                          ),
                          Column(
                            children: [
                              Text(
                                'RECEIPTS',
                                style: TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.grey.shade700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${records.length}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: records.length,
                  itemBuilder: (context, index) {
                    final c = records[index];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            Text(
                              '${index + 1}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              flex: 3,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    c.shopName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  Text(
                                    '${c.businessName == 'Purva Enterprises'
                                        ? 'Purva'
                                        : c.businessName == 'Manas Sales'
                                        ? 'Manas'
                                        : 'Purva + Manas'} • ${c.routeName}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              flex: 2,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Bill: ${c.billNumber}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                  Wrap(
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    spacing: 4,
                                    children: [
                                      Text(
                                        c.paymentMode.label,
                                        style: const TextStyle(fontSize: 11),
                                      ),
                                      if (c.bankName != null &&
                                          c.bankName!.trim().isNotEmpty)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 4,
                                            vertical: 1,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Colors.blueGrey.shade100,
                                            borderRadius: BorderRadius.circular(
                                              3,
                                            ),
                                          ),
                                          child: Text(
                                            c.bankName!.trim(),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w700,
                                              color: Colors.blueGrey.shade800,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              flex: 2,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerRight,
                                    child: Text(
                                      'INR ${c.collectedAmount.toStringAsFixed(0)}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerRight,
                                    child: Text(
                                      c.balanceAmount > 0
                                          ? 'Due: INR ${c.balanceAmount.toStringAsFixed(0)}'
                                          : 'Settled',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: c.balanceAmount > 0
                                            ? Colors.red
                                            : Colors.green,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16.0),
                child: Text(
                  'Generated via Daily Collection Pro on ${DateFormat('dd-MM-yyyy hh:mm a').format(DateTime.now())}',
                  style: const TextStyle(fontSize: 10, color: Colors.grey),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final auth = Provider.of<AuthProvider?>(context);
    final isSuperAdmin = auth?.currentUser?.isSuperAdmin ?? false;
    final collectionStaffNames = _getCollectionStaffNames(provider, auth);
    final filteredRecords = _getFilteredCollections(provider);

    final totalCollected = filteredRecords.fold(
      0.0,
      (s, c) => s + c.collectedAmount,
    );
    final totalBilled = provider.calculateTotalBilled(filteredRecords);
    final totalBalance = provider.calculateTotalBalanceDue(filteredRecords);
    final rawPriorPaid = totalBilled - totalCollected - totalBalance;
    final priorPaid = rawPriorPaid > 0.50 ? rawPriorPaid : 0.0;
    final cashCollected = filteredRecords
        .where((c) => c.paymentMode == PaymentMode.cash)
        .fold(0.0, (s, c) => s + c.collectedAmount);
    final upiCollected = filteredRecords
        .where((c) => c.paymentMode == PaymentMode.upi)
        .fold(0.0, (s, c) => s + c.collectedAmount);
    final chequeCollected = filteredRecords
        .where((c) => c.paymentMode == PaymentMode.cheque)
        .fold(0.0, (s, c) => s + c.collectedAmount);
    final bankCollected = filteredRecords
        .where((c) => c.paymentMode == PaymentMode.netBanking)
        .fold(0.0, (s, c) => s + c.collectedAmount);

    final isPurva = _selectedBusiness == 'Purva Enterprises';
    final isManas = _selectedBusiness == 'Manas Sales';

    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      appBar: AppBar(
        elevation: 0,
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        title: const Text(
          'Statement',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          if (Provider.of<AuthProvider?>(
                context,
              )?.currentUser?.canAccessTally ==
              true)
            IconButton(
              icon: const Icon(Icons.swap_horiz_rounded),
              tooltip: 'Accounting Hub (Export Receipts)',
              onPressed: () => TallySyncDialog.show(
                context,
                initialTabIndex: 0,
                initialFirm: _selectedBusiness,
              ),
            ),
          IconButton(
            icon: const Icon(Icons.calendar_month_outlined, size: 20),
            tooltip: 'Select Date',
            onPressed: _pickDate,
          ),
        ],
      ),
      body: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: BillingTypeDropdown(key: const ValueKey('statement_billing_type'),
              value: _billingType, allowAll: true,
              onChanged: (type) => setState(() => _billingType = type)),
          )),
          SliverToBoxAdapter(
            child: Column(
              children: [
                // Compact Professional Filter Bar
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    border: Border(
                      bottom: BorderSide(color: Color(0xFFE2E8F0)),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 1. FIRM SELECTOR (Purva / Manas / All)
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Row(
                          children: [
                            // All Firms
                            Expanded(
                              child: InkWell(
                                onTap: () =>
                                    setState(() => _selectedBusiness = null),
                                borderRadius: BorderRadius.circular(7),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _selectedBusiness == null
                                        ? AppTheme.primary
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(7),
                                  ),
                                  child: Center(
                                    child: Text(
                                      'ALL FIRMS',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: _selectedBusiness == null
                                            ? Colors.white
                                            : const Color(0xFF475569),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),

                            // Purva Enterprises
                            Expanded(
                              child: InkWell(
                                onTap: () => setState(
                                  () => _selectedBusiness = 'Purva Enterprises',
                                ),
                                borderRadius: BorderRadius.circular(7),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isPurva
                                        ? AppTheme.purvaPrimary
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(7),
                                  ),
                                  child: Center(
                                    child: Text(
                                      'PURVA',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: isPurva
                                            ? Colors.white
                                            : AppTheme.purvaText,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),

                            // Manas Sales
                            Expanded(
                              child: InkWell(
                                onTap: () => setState(
                                  () => _selectedBusiness = 'Manas Sales',
                                ),
                                borderRadius: BorderRadius.circular(7),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isManas
                                        ? AppTheme.manasPrimary
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(7),
                                  ),
                                  child: Center(
                                    child: Text(
                                      'MANAS',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: isManas
                                            ? Colors.white
                                            : AppTheme.manasText,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),

                      // 2. DATE RANGE & STAFF / MODE ROW
                      Row(
                        children: [
                          // Date Range Selector
                          Expanded(
                            flex: 5,
                            child: InkWell(
                              onTap: _pickDateRange,
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                height: 36,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                ),
                                decoration: BoxDecoration(
                                  color: _filterByDate
                                      ? AppTheme.primary.withValues(alpha: 0.06)
                                      : const Color(0xFFF8FAFC),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: _filterByDate
                                        ? AppTheme.primary
                                        : const Color(0xFFCBD5E1),
                                    width: _filterByDate ? 1.2 : 1.0,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.date_range_outlined,
                                      size: 15,
                                      color: _filterByDate
                                          ? AppTheme.primary
                                          : Colors.blueGrey,
                                    ),
                                    const SizedBox(width: 5),
                                    Expanded(
                                      child: Text(
                                        _getDateRangeDisplay(),
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 11.5,
                                          color: _filterByDate
                                              ? AppTheme.primary
                                              : const Color(0xFF1E293B),
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (_filterByDate)
                                      InkWell(
                                        onTap: () => setState(
                                          () => _filterByDate = false,
                                        ),
                                        borderRadius: BorderRadius.circular(12),
                                        child: const Padding(
                                          padding: EdgeInsets.all(2.0),
                                          child: Icon(
                                            Icons.close,
                                            size: 14,
                                            color: Colors.blueGrey,
                                          ),
                                        ),
                                      )
                                    else
                                      const Icon(
                                        Icons.arrow_drop_down,
                                        size: 18,
                                        color: Colors.blueGrey,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),

                          // Staff Filter (Super Admin) or Mode Filter
                          if (isSuperAdmin)
                            Expanded(
                              flex: 5,
                              child: Container(
                                key: const ValueKey('statement_staff_filter'),
                                height: 36,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                ),
                                decoration: BoxDecoration(
                                  color: _selectedCollectionStaff != null
                                      ? AppTheme.primary.withValues(alpha: 0.06)
                                      : const Color(0xFFF8FAFC),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: _selectedCollectionStaff != null
                                        ? AppTheme.primary
                                        : const Color(0xFFCBD5E1),
                                    width: _selectedCollectionStaff != null
                                        ? 1.2
                                        : 1.0,
                                  ),
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<String?>(
                                    key: const ValueKey(
                                      'statement_staff_dropdown',
                                    ),
                                    isExpanded: true,
                                    isDense: true,
                                    value:
                                        collectionStaffNames.contains(
                                          _selectedCollectionStaff,
                                        )
                                        ? _selectedCollectionStaff
                                        : null,
                                    hint: const Row(
                                      children: [
                                        Icon(
                                          Icons.person_outline,
                                          size: 14,
                                          color: AppTheme.primary,
                                        ),
                                        SizedBox(width: 5),
                                        Flexible(
                                          child: Text(
                                            'All Collection',
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    items: [
                                      const DropdownMenuItem<String?>(
                                        value: null,
                                        child: Row(
                                          children: [
                                            Icon(
                                              Icons.groups_2_outlined,
                                              size: 14,
                                              color: AppTheme.primary,
                                            ),
                                            SizedBox(width: 5),
                                            Flexible(
                                              child: Text(
                                                'All Collection',
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      ...collectionStaffNames.map(
                                        (name) => DropdownMenuItem<String?>(
                                          value: name,
                                          child: Text(
                                            name,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                    onChanged: (value) => setState(
                                      () => _selectedCollectionStaff = value,
                                    ),
                                  ),
                                ),
                              ),
                            )
                          else
                            Expanded(
                              flex: 5,
                              child: Container(
                                height: 36,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF8FAFC),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: _selectedMode != null
                                        ? AppTheme.primary
                                        : const Color(0xFFCBD5E1),
                                    width: _selectedMode != null ? 1.2 : 1.0,
                                  ),
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<PaymentMode?>(
                                    isExpanded: true,
                                    isDense: true,
                                    value: _selectedMode,
                                    hint: const Text(
                                      'All Modes',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    items: [
                                      const DropdownMenuItem<PaymentMode?>(
                                        value: null,
                                        child: Text(
                                          'All Modes',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                      ...PaymentMode.values.map((mode) {
                                        return DropdownMenuItem<PaymentMode?>(
                                          value: mode,
                                          child: Row(
                                            children: [
                                              Icon(
                                                mode.icon,
                                                size: 14,
                                                color: _getModeColor(mode),
                                              ),
                                              const SizedBox(width: 5),
                                              Flexible(
                                                child: Text(
                                                  mode.label,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        );
                                      }),
                                    ],
                                    onChanged: (val) =>
                                        setState(() => _selectedMode = val),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),

                      // 3. MODE (for Super Admin) + ROUTE + OUTLET ROW
                      Row(
                        children: [
                          if (isSuperAdmin) ...[
                            Expanded(
                              flex: 4,
                              child: Container(
                                height: 36,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF8FAFC),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: _selectedMode != null
                                        ? AppTheme.primary
                                        : const Color(0xFFCBD5E1),
                                    width: _selectedMode != null ? 1.2 : 1.0,
                                  ),
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<PaymentMode?>(
                                    isExpanded: true,
                                    isDense: true,
                                    value: _selectedMode,
                                    hint: const Text(
                                      'All Modes',
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    items: [
                                      const DropdownMenuItem<PaymentMode?>(
                                        value: null,
                                        child: Text(
                                          'All Modes',
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                      ...PaymentMode.values.map((mode) {
                                        return DropdownMenuItem<PaymentMode?>(
                                          value: mode,
                                          child: Row(
                                            children: [
                                              Icon(
                                                mode.icon,
                                                size: 14,
                                                color: _getModeColor(mode),
                                              ),
                                              const SizedBox(width: 5),
                                              Flexible(
                                                child: Text(
                                                  mode.label,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        );
                                      }),
                                    ],
                                    onChanged: (val) =>
                                        setState(() => _selectedMode = val),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],

                          // Route Filter Dropdown
                          Expanded(
                            flex: 5,
                            child: Container(
                              height: 36,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: _selectedRouteId != null
                                      ? AppTheme.primary
                                      : const Color(0xFFCBD5E1),
                                  width: _selectedRouteId != null ? 1.2 : 1.0,
                                ),
                              ),
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<String?>(
                                  isExpanded: true,
                                  isDense: true,
                                  value:
                                      provider.routes.any(
                                        (r) => r.id == _selectedRouteId,
                                      )
                                      ? _selectedRouteId
                                      : null,
                                  hint: const Row(
                                    children: [
                                      Icon(
                                        Icons.alt_route,
                                        size: 14,
                                        color: Colors.blueGrey,
                                      ),
                                      SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          'All Routes',
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  items: [
                                    const DropdownMenuItem<String?>(
                                      value: null,
                                      child: Row(
                                        children: [
                                          Icon(
                                            Icons.alt_route,
                                            size: 14,
                                            color: Colors.blueGrey,
                                          ),
                                          SizedBox(width: 4),
                                          Flexible(
                                            child: Text(
                                              'All Routes',
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    ...provider.routes.map((r) {
                                      return DropdownMenuItem<String?>(
                                        value: r.id,
                                        child: Text(
                                          r.name,
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      );
                                    }),
                                  ],
                                  onChanged: (val) {
                                    setState(() {
                                      _selectedRouteId = val;
                                      if (_selectedShopId != null &&
                                          val != null) {
                                        final shopsInRoute = provider
                                            .getShopsForRoute(val);
                                        if (!shopsInRoute.any(
                                          (s) => s.id == _selectedShopId,
                                        )) {
                                          _selectedShopId = null;
                                        }
                                      }
                                    });
                                  },
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),

                          // Outlet Filter Dropdown
                          Expanded(
                            flex: 5,
                            child: Builder(
                              builder: (context) {
                                final availableShops =
                                    _selectedRouteId != null &&
                                        _selectedRouteId!.isNotEmpty
                                    ? provider.getShopsForRoute(
                                        _selectedRouteId!,
                                      )
                                    : provider.shops;

                                final effectiveShopId =
                                    availableShops.any(
                                      (s) => s.id == _selectedShopId,
                                    )
                                    ? _selectedShopId
                                    : null;

                                return Container(
                                  height: 36,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: effectiveShopId != null
                                          ? AppTheme.primary
                                          : const Color(0xFFCBD5E1),
                                      width: effectiveShopId != null
                                          ? 1.2
                                          : 1.0,
                                    ),
                                  ),
                                  child: DropdownButtonHideUnderline(
                                    child: DropdownButton<String?>(
                                      isExpanded: true,
                                      isDense: true,
                                      value: effectiveShopId,
                                      hint: const Row(
                                        children: [
                                          Icon(
                                            Icons.storefront_outlined,
                                            size: 14,
                                            color: Colors.blueGrey,
                                          ),
                                          SizedBox(width: 4),
                                          Flexible(
                                            child: Text(
                                              'All Outlets',
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      items: [
                                        const DropdownMenuItem<String?>(
                                          value: null,
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.storefront_outlined,
                                                size: 14,
                                                color: Colors.blueGrey,
                                              ),
                                              SizedBox(width: 4),
                                              Flexible(
                                                child: Text(
                                                  'All Outlets',
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        ...availableShops.map((s) {
                                          return DropdownMenuItem<String?>(
                                            value: s.id,
                                            child: Text(
                                              s.name,
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          );
                                        }),
                                      ],
                                      onChanged: (val) =>
                                          setState(() => _selectedShopId = val),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),

                      // 4. SEARCH BAR & RESET FILTERS BUTTON
                      Row(
                        children: [
                          Expanded(
                            child: SizedBox(
                              height: 36,
                              child: TextField(
                                controller: _searchController,
                                style: const TextStyle(fontSize: 12),
                                decoration: InputDecoration(
                                  hintText:
                                      'Search outlet, bill #, reference...',
                                  hintStyle: const TextStyle(fontSize: 11.5),
                                  prefixIcon: const Icon(
                                    Icons.search,
                                    size: 17,
                                  ),
                                  suffixIcon: _searchQuery.isNotEmpty
                                      ? IconButton(
                                          icon: const Icon(
                                            Icons.clear,
                                            size: 15,
                                          ),
                                          onPressed: () {
                                            _searchController.clear();
                                            setState(() => _searchQuery = '');
                                          },
                                        )
                                      : null,
                                  filled: true,
                                  fillColor: const Color(0xFFF8FAFC),
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(8),
                                    borderSide: const BorderSide(
                                      color: Color(0xFFCBD5E1),
                                    ),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(8),
                                    borderSide: const BorderSide(
                                      color: Color(0xFFCBD5E1),
                                    ),
                                  ),
                                ),
                                onChanged: (val) =>
                                    setState(() => _searchQuery = val),
                              ),
                            ),
                          ),
                          if (_hasActiveFilters) ...[
                            const SizedBox(width: 6),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                minimumSize: const Size(0, 36),
                                foregroundColor: AppTheme.error,
                                side: const BorderSide(
                                  color: AppTheme.error,
                                  width: 0.9,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              icon: const Icon(Icons.filter_alt_off, size: 14),
                              label: const Text(
                                'Reset',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              onPressed: _resetFilters,
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),

                // Professional Financial Summary Card
                Container(
                  margin: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFCBD5E1)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.03),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 4,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _selectedMode != null
                                      ? 'TOTAL ${_selectedMode!.label.toUpperCase()}'
                                      : 'NET COLLECTED',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.5,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    CurrencyFormatter.format(totalCollected),
                                    style: TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w900,
                                      color: _selectedMode != null
                                          ? _getModeColor(_selectedMode!)
                                          : const Color(0xFF0F172A),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 6,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEEF2FF),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      '${filteredRecords.length} Receipts • Billed: ${CurrencyFormatter.format(totalBilled)}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF1E3A8A),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Wrap(
                                  alignment: WrapAlignment.end,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  runSpacing: 2,
                                  children: [
                                    if (priorPaid > 0.50) ...[
                                      Text(
                                        'Earlier Paid: ${CurrencyFormatter.format(priorPaid)} • ',
                                        style: const TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF475569),
                                        ),
                                      ),
                                    ],
                                    Text(
                                      totalBalance > 0.50
                                          ? 'Due: ${CurrencyFormatter.format(totalBalance)}'
                                          : 'Settled (₹0 Due)',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: totalBalance > 0.50
                                            ? AppTheme.balanceDueColor
                                            : const Color(0xFF15803D),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (cashCollected > 0 ||
                          upiCollected > 0 ||
                          chequeCollected > 0 ||
                          bankCollected > 0) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            if (cashCollected > 0)
                              _buildSummaryModeChip(
                                'Cash',
                                cashCollected,
                                AppTheme.cashColor,
                              ),
                            if (upiCollected > 0)
                              _buildSummaryModeChip(
                                'UPI',
                                upiCollected,
                                AppTheme.upiColor,
                              ),
                            if (chequeCollected > 0)
                              _buildSummaryModeChip(
                                'Cheque',
                                chequeCollected,
                                AppTheme.chequeColor,
                              ),
                            if (bankCollected > 0)
                              _buildSummaryModeChip(
                                'NEFT',
                                bankCollected,
                                AppTheme.netBankingColor,
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),

                if (isSuperAdmin) _buildStaffCollectionSummary(filteredRecords),

                // Download Action Buttons Bar (Even-Height, Single-Line Labels)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 38,
                          child: ElevatedButton.icon(
                            icon: const Icon(
                              Icons.visibility_outlined,
                              size: 15,
                            ),
                            label: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'Preview',
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF0F172A),
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            onPressed: filteredRecords.isEmpty
                                ? null
                                : () => _showStatementPreview(
                                    filteredRecords,
                                    provider,
                                  ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: SizedBox(
                          height: 38,
                          child: ElevatedButton.icon(
                            icon: const Icon(
                              Icons.table_view_outlined,
                              size: 15,
                            ),
                            label: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'Excel (.xlsx)',
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF15803D),
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            onPressed: _isExporting || filteredRecords.isEmpty
                                ? null
                                : () => _exportToExcel(filteredRecords),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: SizedBox(
                          height: 38,
                          child: ElevatedButton.icon(
                            icon: const Icon(
                              Icons.picture_as_pdf_outlined,
                              size: 15,
                            ),
                            label: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'PDF Document',
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFB91C1C),
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            onPressed: _isExporting || filteredRecords.isEmpty
                                ? null
                                : () => _exportToPdf(filteredRecords, provider),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // List of Statement Bills / Collections
              ],
            ),
          ),
          if (filteredRecords.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    24,
                    24,
                    24,
                    MediaQuery.paddingOf(context).bottom + 24,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.description_outlined,
                        size: 48,
                        color: Colors.blueGrey.shade300,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'No records found',
                        style: TextStyle(
                          fontSize: 14,
                          color: Colors.blueGrey.shade600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                12,
                2,
                12,
                MediaQuery.paddingOf(context).bottom + 24,
              ),
              sliver: SliverList.builder(
                itemCount: filteredRecords.length,
                itemBuilder: (context, index) {
                  final item = filteredRecords[index];
                  final modeColor = _getModeColor(item.paymentMode);
                  final timeStr = DateFormat(
                    'hh:mm a',
                  ).format(item.collectedAt);
                  final billSummary = provider.getBillSummary(
                    item.shopId,
                    item.billNumber,
                    businessName: item.businessName,
                    billingType: item.billingType,
                  );
                  final currentDue = item.hasBillAllocations
                      ? provider.calculateTotalBalanceDue([item])
                      : billSummary != null
                      ? billSummary.balanceDue
                      : (item.balanceRemaining ?? 0.0);
                  final isPending = currentDue > 0.50;
                  final showBillTotal =
                      item.billAmount > item.collectedAmount + 0.50;

                  return Container(
                    key: ValueKey('statement_receipt_${item.id}'),
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () {
                        showDialog(
                          context: context,
                          builder: (ctx) =>
                              CollectionDetailsDialog(collection: item),
                        );
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(12.0),
                        child: Row(
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: modeColor.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Center(
                                child: Icon(
                                  item.paymentMode.icon,
                                  size: 20,
                                  color: modeColor,
                                ),
                              ),
                            ),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.shopName,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 14,
                                      color: Color(0xFF0F172A),
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 3),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 2,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 5,
                                          vertical: 1.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AppTheme.getBusinessLightColor(
                                            item.businessName,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                          border: Border.all(
                                            color:
                                                AppTheme.getBusinessBorderColor(
                                                  item.businessName,
                                                ),
                                            width: 0.8,
                                          ),
                                        ),
                                        child: Text(
                                          item.businessName ==
                                                  'Purva Enterprises'
                                              ? 'PURVA'
                                              : 'MANAS',
                                          style: TextStyle(
                                            fontSize: 9,
                                            fontWeight: FontWeight.w800,
                                            color:
                                                AppTheme.getBusinessTextColor(
                                                  item.businessName,
                                                ),
                                          ),
                                        ),
                                      ),
                                      Text(
                                        'Bill: ${item.billNumber}',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: Color(0xFF334155),
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      if (showBillTotal)
                                        Text(
                                          'of ${CurrencyFormatter.format(item.billAmount)}',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: Color(0xFF64748B),
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 2,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        '${item.routeName} • $timeStr',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: Color(0xFF64748B),
                                        ),
                                      ),
                                      if (isPending)
                                        Text(
                                          'Due: ${CurrencyFormatter.format(currentDue)}',
                                          style: const TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w800,
                                            color: AppTheme.balanceDueColor,
                                          ),
                                        )
                                      else
                                        const Text(
                                          'Settled',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF15803D),
                                          ),
                                        ),
                                      if (item.chequeNumber != null &&
                                          item.chequeNumber!.trim().isNotEmpty)
                                        Text(
                                          'Chq #${item.chequeNumber!.trim()}',
                                          style: const TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w600,
                                            color: Color(0xFFB45309),
                                          ),
                                        ),
                                      if (item.paymentMode ==
                                              PaymentMode.cash &&
                                          (item.cashDenominations?.isNotEmpty ==
                                                  true ||
                                              item.cashReturnedDenominations
                                                      ?.isNotEmpty ==
                                                  true))
                                        Text(
                                          formatCashDenominationsSummary(
                                            item.cashDenominations,
                                            returnedDenominations:
                                                item.cashReturnedDenominations,
                                          ),
                                          style: const TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            color: AppTheme.cashColor,
                                          ),
                                        ),
                                      if (item.remarks != null &&
                                          item.remarks!.trim().isNotEmpty)
                                        Text(
                                          item.remarks!.trim(),
                                          style: const TextStyle(
                                            fontSize: 10.5,
                                            color: Color(0xFF475569),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 130),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerRight,
                                    child: Text(
                                      CurrencyFormatter.format(
                                        item.collectedAmount,
                                      ),
                                      style: TextStyle(
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w900,
                                        color: modeColor,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Wrap(
                                    spacing: 4,
                                    runSpacing: 2,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    alignment: WrapAlignment.end,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: modeColor.withValues(
                                            alpha: 0.12,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            5,
                                          ),
                                        ),
                                        child: Text(
                                          item.paymentMode.label,
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w800,
                                            color: modeColor,
                                          ),
                                        ),
                                      ),
                                      if (item.bankName != null &&
                                          item.bankName!.trim().isNotEmpty)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 5,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFF1F5F9),
                                            borderRadius: BorderRadius.circular(
                                              5,
                                            ),
                                            border: Border.all(
                                              color: const Color(0xFFCBD5E1),
                                              width: 0.8,
                                            ),
                                          ),
                                          child: Text(
                                            item.bankName!.trim(),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF334155),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSummaryModeChip(String label, double amount, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Text(
        '$label ${CurrencyFormatter.format(amount)}',
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }
}
