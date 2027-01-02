import 'package:flutter/material.dart';
import 'billing_type_dropdown.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/collection_model.dart';
import '../providers/collection_provider.dart';
import '../screens/collection_details_dialog.dart';
import '../screens/statement_screen.dart';
import '../services/order_catalog_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/theme.dart';
import 'cash_counter_card.dart';
import 'tally_voucher_widgets.dart';

/// Tally-style keyboard-driven Statement dialog launched from Billing ERP / F6 Receipt:
/// 1. Select Firm (`Purva Enterprises` / `Manas Sales` / `All Firms`) with Arrow/Enter
/// 2. Enter Single Date (`From Date` + blank `To Date`) OR Date Range (`From Date` -> `To Date`)
/// 3. View full Collection Statement + filter by Mode + live Search by Outlet Name or Bill No.
class ErpReceiptStatementDialog extends StatefulWidget {
  final String initialFirm;
  final DateTime initialDate;

  const ErpReceiptStatementDialog({
    super.key,
    this.initialFirm = OrderCatalogService.purva,
    required this.initialDate,
  });

  static Future<void> show(
    BuildContext context, {
    String initialFirm = OrderCatalogService.purva,
    DateTime? initialDate,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => ErpReceiptStatementDialog(
        initialFirm: initialFirm,
        initialDate: initialDate ?? DateTime.now(),
      ),
    );
  }

  @override
  State<ErpReceiptStatementDialog> createState() =>
      _ErpReceiptStatementDialogState();
}

class _ErpReceiptStatementDialogState extends State<ErpReceiptStatementDialog> {
  BillingType? _billingType;
  static const List<String> _firmOptions = [
    OrderCatalogService.purva,
    OrderCatalogService.manas,
    'ALL',
  ];

  final FocusNode _firmFocus = FocusNode();
  final FocusNode _fromDateFocus = FocusNode();
  final FocusNode _toDateFocus = FocusNode();
  final FocusNode _searchFocus = FocusNode();

  final TextEditingController _fromDateCtrl = TextEditingController();
  final TextEditingController _toDateCtrl = TextEditingController();
  final TextEditingController _searchCtrl = TextEditingController();

  late String _selectedFirm;
  late DateTime _fromDate;
  DateTime? _toDate; // null -> single date (_fromDate only)
  bool _allDates = false;
  PaymentMode? _selectedMode;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _selectedFirm = _firmOptions.contains(widget.initialFirm)
        ? widget.initialFirm
        : OrderCatalogService.purva;
    _fromDate = DateTime(
      widget.initialDate.year,
      widget.initialDate.month,
      widget.initialDate.day,
    );
    _fromDateCtrl.text = TallyDateParser.formatDisplay(_fromDate);
    _toDate = null;
    _toDateCtrl.text = '';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _firmFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _firmFocus.dispose();
    _fromDateFocus.dispose();
    _toDateFocus.dispose();
    _searchFocus.dispose();
    _fromDateCtrl.dispose();
    _toDateCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  DateTime get _effectiveStart {
    if (_toDate == null) return _fromDate;
    return _fromDate.isAfter(_toDate!) ? _toDate! : _fromDate;
  }

  DateTime get _effectiveEnd {
    if (_toDate == null) return _fromDate;
    return _toDate!.isBefore(_fromDate) ? _fromDate : _toDate!;
  }

  String _periodSummaryLabel() {
    if (_allDates) return 'All Dates';
    final s = DateTime(
      _effectiveStart.year,
      _effectiveStart.month,
      _effectiveStart.day,
    );
    final e = DateTime(
      _effectiveEnd.year,
      _effectiveEnd.month,
      _effectiveEnd.day,
    );
    if (s == e) {
      return TallyDateParser.formatDisplay(s);
    }
    return '${TallyDateParser.formatDisplay(s)} to ${TallyDateParser.formatDisplay(e)}';
  }

  String _firmLabel(String firm) {
    if (firm == OrderCatalogService.purva) return 'Purva Enterprises';
    if (firm == OrderCatalogService.manas) return 'Manas Sales';
    return 'All Firms';
  }

  void _stepFirm(int delta) {
    final idx = _firmOptions.indexOf(_selectedFirm);
    final safeIdx = idx < 0 ? 0 : idx;
    final nextIdx = (safeIdx + delta) % _firmOptions.length;
    setState(() {
      _selectedFirm =
          _firmOptions[nextIdx < 0 ? _firmOptions.length - 1 : nextIdx];
    });
  }

  void _confirmFirmAndFocusFromDate([String? explicitFirm]) {
    if (explicitFirm != null && explicitFirm != _selectedFirm) {
      setState(() => _selectedFirm = explicitFirm);
    }
    _focusDateSelectAll(_fromDateFocus, _fromDateCtrl);
  }

  void _focusDateSelectAll(FocusNode node, TextEditingController ctrl) {
    node.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ctrl.selection = TextSelection(
        baseOffset: 0,
        extentOffset: ctrl.text.length,
      );
    });
  }

  Future<void> _pickRangeCalendar() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
      initialDateRange: DateTimeRange(
        start: _effectiveStart,
        end: _effectiveEnd,
      ),
      helpText: 'SELECT STATEMENT DATE RANGE',
    );
    if (picked == null || !mounted) return;
    final sameDay =
        picked.start.year == picked.end.year &&
        picked.start.month == picked.end.month &&
        picked.start.day == picked.end.day;
    setState(() {
      _allDates = false;
      _fromDate = picked.start;
      _fromDateCtrl.text = TallyDateParser.formatDisplay(picked.start);
      if (sameDay) {
        _toDate = null;
        _toDateCtrl.text = '';
      } else {
        _toDate = picked.end;
        _toDateCtrl.text = TallyDateParser.formatDisplay(picked.end);
      }
    });
    _searchFocus.requestFocus();
  }

  List<CollectionModel> _filteredRecords(CollectionProvider provider) {
    final search = MarathiSearchHelper.prepareQuery(_searchQuery);

    final list = provider.collections.forBusiness(_selectedFirm)
        .map((c) => c.forBillingType(_billingType)).whereType<CollectionModel>().where((c) {
      if (_selectedFirm != 'ALL' && c.businessName != _selectedFirm) {
        return false;
      }
      if (!_allDates) {
        if (!c.isCollectedInDateRange(_effectiveStart, _effectiveEnd)) {
          return false;
        }
      }
      if (_selectedMode != null && c.paymentMode != _selectedMode) {
        return false;
      }
      if (!search.matchesFields([c.shopName, c.routeName, c.billNumber,
          c.referenceNumber ?? '', c.chequeNumber ?? '', c.bankName ?? '',
          provider.englishNameOverrideFor(c.shopName)])) return false;
      return true;
    }).toList();

    list.sort((a, b) => b.collectedAt.compareTo(a.collectedAt));
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final records = _filteredRecords(provider);
    final modeFilterValue = _selectedMode?.name ?? 'ALL';

    final totalCollected = records.fold<double>(
      0.0,
      (s, c) => s + c.collectedAmount,
    );
    final cashTotal = records
        .where((c) => c.paymentMode == PaymentMode.cash)
        .fold<double>(0.0, (s, c) => s + c.collectedAmount);
    final upiTotal = records
        .where((c) => c.paymentMode == PaymentMode.upi)
        .fold<double>(0.0, (s, c) => s + c.collectedAmount);
    final chequeTotal = records
        .where((c) => c.paymentMode == PaymentMode.cheque)
        .fold<double>(0.0, (s, c) => s + c.collectedAmount);
    final bankTotal = records
        .where((c) => c.paymentMode == PaymentMode.netBanking)
        .fold<double>(0.0, (s, c) => s + c.collectedAmount);
    final totalBalanceDue = provider.calculateTotalBalanceDue(records);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120, maxHeight: 740),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Header Bar ─────────────────────────────────────────────────
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: const BoxDecoration(
                  color: Color(0xFF0F172A),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
                ),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F766E),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: const Text(
                        'F6 STATEMENT',
                        style: TextStyle(
                          color: Color(0xFFFACC15),
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    const Text(
                      '1. Firm (↑↓ Enter)  →  2. Single Date or Range (Enter)  →  3. Search Outlet / Bill #',
                      style: TextStyle(
                        color: Color(0xFFE2E8F0),
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      key: const ValueKey('erp_stmt_export_screen_btn'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Color(0xFF475569)),
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                      ),
                      icon: const Icon(Icons.picture_as_pdf_outlined, size: 14),
                      label: const Text(
                        'PDF / Excel',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => StatementScreen(
                              initialBillingType: _billingType,
                              initialBusiness: _selectedFirm == 'ALL'
                                  ? null
                                  : _selectedFirm,
                              initialDateRange: _allDates
                                  ? null
                                  : DateTimeRange(
                                      start: _effectiveStart,
                                      end: _effectiveEnd,
                                    ),
                            ),
                          ),
                        );
                      },
                    ),
                    IconButton(
                      tooltip: 'Close (Esc)',
                      icon: const Icon(
                        Icons.close,
                        size: 19,
                        color: Colors.white,
                      ),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),

              // ── Step 1 (Firm) & Step 2 (Date / Date Range) Setup Strip ───────
              Container(
                padding: const EdgeInsets.all(12),
                decoration: const BoxDecoration(
                  color: Color(0xFFF8FAFC),
                  border: Border(bottom: BorderSide(color: AppTheme.border)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        // Step 1: Purva / Manas / All keyboard selector
                        SizedBox(width: 170, child: BillingTypeDropdown(
                          key: const ValueKey('erp_statement_billing_type'),
                          value: _billingType, allowAll: true,
                          onChanged: (type) => setState(() => _billingType = type),
                        )),
                        Focus(
                          focusNode: _firmFocus,
                          onKeyEvent: (_, event) {
                            if (event is! KeyDownEvent &&
                                event is! KeyRepeatEvent) {
                              return KeyEventResult.ignored;
                            }
                            final k = event.logicalKey;
                            if (k == LogicalKeyboardKey.arrowRight ||
                                k == LogicalKeyboardKey.arrowDown) {
                              _stepFirm(1);
                              return KeyEventResult.handled;
                            }
                            if (k == LogicalKeyboardKey.arrowLeft ||
                                k == LogicalKeyboardKey.arrowUp) {
                              _stepFirm(-1);
                              return KeyEventResult.handled;
                            }
                            if ((k == LogicalKeyboardKey.enter ||
                                    k == LogicalKeyboardKey.numpadEnter) &&
                                event is KeyDownEvent) {
                              _confirmFirmAndFocusFromDate();
                              return KeyEventResult.handled;
                            }
                            return KeyEventResult.ignored;
                          },
                          child: ListenableBuilder(
                            listenable: _firmFocus,
                            builder: (_, _) {
                              final focused = _firmFocus.hasFocus;
                              return Container(
                                key: const ValueKey('erp_stmt_firm_selector'),
                                padding: const EdgeInsets.all(4),
                                decoration: BoxDecoration(
                                  color: focused
                                      ? const Color(0xFFFEF3C7)
                                      : Colors.white,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: focused
                                        ? const Color(0xFFD97706)
                                        : AppTheme.border,
                                    width: focused ? 1.8 : 1.0,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: 6,
                                      ),
                                      child: Text(
                                        '1. Firm:',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF334155),
                                        ),
                                      ),
                                    ),
                                    ..._firmOptions.map((firm) {
                                      final sel = _selectedFirm == firm;
                                      final keyTag =
                                          firm == OrderCatalogService.purva
                                          ? 'purva'
                                          : (firm == OrderCatalogService.manas
                                                ? 'manas'
                                                : 'all');
                                      final bg = !sel
                                          ? Colors.transparent
                                          : (firm == OrderCatalogService.manas
                                                ? AppTheme.manasPrimary
                                                : (firm ==
                                                          OrderCatalogService
                                                              .purva
                                                      ? AppTheme.purvaPrimary
                                                      : const Color(
                                                          0xFF0F172A,
                                                        )));
                                      return Padding(
                                        padding: const EdgeInsets.only(left: 3),
                                        child: InkWell(
                                          key: ValueKey(
                                            'erp_stmt_firm_$keyTag',
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                          onTap: () =>
                                              _confirmFirmAndFocusFromDate(
                                                firm,
                                              ),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 6,
                                            ),
                                            decoration: BoxDecoration(
                                              color: bg,
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              firm == OrderCatalogService.purva
                                                  ? 'Purva'
                                                  : (firm ==
                                                            OrderCatalogService
                                                                .manas
                                                        ? 'Manas'
                                                        : 'All Firms'),
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w800,
                                                color: sel
                                                    ? Colors.white
                                                    : const Color(0xFF475569),
                                              ),
                                            ),
                                          ),
                                        ),
                                      );
                                    }),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),

                        // Step 2a: From Date (or Only Single Date)
                        SizedBox(
                          width: 175,
                          child: TallyKeyboardDateField(
                            fieldKey: const ValueKey('erp_stmt_from_date'),
                            controller: _fromDateCtrl,
                            focusNode: _fromDateFocus,
                            labelText: '2. From / Single Date',
                            hintText: '01/05/26',
                            allowEmpty: false,
                            sharpAccountingStyle: true,
                            pickerInitialDate: _fromDate,
                            onDateChanged: (d) {
                              if (d != null) {
                                setState(() {
                                  _allDates = false;
                                  _fromDate = d;
                                });
                              }
                            },
                            onPreviousFocus: () => _firmFocus.requestFocus(),
                            onSubmittedFocus: () =>
                                _focusDateSelectAll(_toDateFocus, _toDateCtrl),
                          ),
                        ),

                        // Step 2b: To Date (blank => Single Date only!)
                        SizedBox(
                          width: 185,
                          child: TallyKeyboardDateField(
                            fieldKey: const ValueKey('erp_stmt_to_date'),
                            controller: _toDateCtrl,
                            focusNode: _toDateFocus,
                            labelText: 'To Date (Blank = 1 Day)',
                            hintText: 'End Date / Enter',
                            allowEmpty: true,
                            sharpAccountingStyle: true,
                            pickerInitialDate: _toDate ?? _fromDate,
                            onDateChanged: (d) {
                              setState(() {
                                _allDates = false;
                                _toDate = d;
                              });
                            },
                            onPreviousFocus: () => _focusDateSelectAll(
                              _fromDateFocus,
                              _fromDateCtrl,
                            ),
                            onSubmittedFocus: () => _searchFocus.requestFocus(),
                          ),
                        ),

                        OutlinedButton.icon(
                          key: const ValueKey('erp_stmt_range_picker_btn'),
                          onPressed: _pickRangeCalendar,
                          icon: const Icon(Icons.date_range_outlined, size: 15),
                          label: const Text(
                            'Range Picker',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            backgroundColor: Colors.white,
                          ),
                        ),

                        FilterChip(
                          key: const ValueKey('erp_stmt_all_dates_chip'),
                          label: const Text(
                            'All Dates',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          selected: _allDates,
                          visualDensity: VisualDensity.compact,
                          onSelected: (v) {
                            setState(() => _allDates = v);
                            _searchFocus.requestFocus();
                          },
                        ),

                        FilledButton.icon(
                          key: const ValueKey('erp_stmt_apply_btn'),
                          onPressed: () {
                            final parsedFrom = TallyDateParser.parse(
                              _fromDateCtrl.text.trim(),
                            );
                            final rawTo = _toDateCtrl.text.trim();
                            final parsedTo = rawTo.isEmpty
                                ? null
                                : TallyDateParser.parse(rawTo);
                            setState(() {
                              _allDates = false;
                              if (parsedFrom != null) _fromDate = parsedFrom;
                              _toDate = parsedTo;
                            });
                            _searchFocus.requestFocus();
                          },
                          icon: const Icon(Icons.fact_check_outlined, size: 15),
                          label: const Text(
                            'Show Statement',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF0F766E),
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    // Step 3: Live Outlet Name / Bill No Search + Payment Mode filter
                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 38,
                            child: TextField(
                              key: const ValueKey('erp_stmt_search_field'),
                              controller: _searchCtrl,
                              focusNode: _searchFocus,
                              onChanged: (v) =>
                                  setState(() => _searchQuery = v),
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                              decoration: InputDecoration(
                                hintText:
                                    '3. Search by Outlet Name (EN/MR) or Bill No...',
                                hintStyle: const TextStyle(fontSize: 12),
                                prefixIcon: const Icon(Icons.search, size: 18),
                                suffixIcon: _searchQuery.isNotEmpty
                                    ? IconButton(
                                        key: const ValueKey(
                                          'erp_stmt_search_clear_btn',
                                        ),
                                        icon: const Icon(Icons.clear, size: 16),
                                        onPressed: () {
                                          _searchCtrl.clear();
                                          setState(() => _searchQuery = '');
                                        },
                                      )
                                    : null,
                                isDense: true,
                                filled: true,
                                fillColor: Colors.white,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          width: 150,
                          height: 38,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              border: Border.all(color: AppTheme.border),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                key: const ValueKey('erp_stmt_mode_dropdown'),
                                value: modeFilterValue,
                                isExpanded: true,
                                icon: const Icon(
                                  Icons.arrow_drop_down_rounded,
                                  color: Color(0xFF475569),
                                ),
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF334155),
                                  fontWeight: FontWeight.w600,
                                ),
                                items: [
                                  DropdownMenuItem<String>(
                                    key: const ValueKey(
                                      'erp_stmt_mode_option_all',
                                    ),
                                    value: 'ALL',
                                    child: const Text('All Modes'),
                                  ),
                                  ...PaymentMode.values.map(
                                    (mode) => DropdownMenuItem<String>(
                                      key: ValueKey(
                                        'erp_stmt_mode_option_${mode.name}',
                                      ),
                                      value: mode.name,
                                      child: Text(mode.label),
                                    ),
                                  ),
                                ],
                                onChanged: (value) {
                                  if (value == null) return;
                                  setState(() {
                                    _selectedMode = value == 'ALL'
                                        ? null
                                        : PaymentMode.values.firstWhere(
                                            (mode) => mode.name == value,
                                          );
                                  });
                                },
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              // ── Live KPI Summary Strip ─────────────────────────────────────
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(bottom: BorderSide(color: AppTheme.border)),
                ),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Text(
                        '${_firmLabel(_selectedFirm)} • ${_periodSummaryLabel()} (${records.length} Receipts)',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    _kpiBadge(
                      'Collected',
                      CurrencyFormatter.format(totalCollected),
                      const Color(0xFF15803D),
                      const Color(0xFFDCFCE7),
                    ),
                    if (cashTotal > 0)
                      _kpiBadge(
                        'Cash',
                        CurrencyFormatter.format(cashTotal),
                        const Color(0xFF15803D),
                        const Color(0xFFF0FDF4),
                      ),
                    if (upiTotal > 0)
                      _kpiBadge(
                        'UPI',
                        CurrencyFormatter.format(upiTotal),
                        const Color(0xFF0369A1),
                        const Color(0xFFE0F2FE),
                      ),
                    if (chequeTotal > 0)
                      _kpiBadge(
                        'Cheque',
                        CurrencyFormatter.format(chequeTotal),
                        const Color(0xFF7C3AED),
                        const Color(0xFFF3E8FF),
                      ),
                    if (bankTotal > 0)
                      _kpiBadge(
                        'Bank',
                        CurrencyFormatter.format(bankTotal),
                        const Color(0xFF0F766E),
                        const Color(0xFFCCFBF1),
                      ),
                    if (totalBalanceDue > 0.5)
                      _kpiBadge(
                        'Pending Due',
                        CurrencyFormatter.format(totalBalanceDue),
                        const Color(0xFFD97706),
                        const Color(0xFFFEF3C7),
                      ),
                  ],
                ),
              ),

              // ── Statement List Body ────────────────────────────────────────
              Expanded(
                child: records.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.receipt_long_outlined,
                              size: 40,
                              color: Color(0xFF94A3B8),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'No receipts in ${_firmLabel(_selectedFirm)} for ${_periodSummaryLabel()}'
                              '${_searchQuery.trim().isNotEmpty ? ' matching "$_searchQuery"' : ''}.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Color(0xFF64748B),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (!_allDates) ...[
                              const SizedBox(height: 10),
                              OutlinedButton(
                                onPressed: () =>
                                    setState(() => _allDates = true),
                                child: const Text('Show All Dates'),
                              ),
                            ],
                          ],
                        ),
                      )
                    : Column(
                        children: [
                          Container(
                            color: const Color(0xFFF1F5F9),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            child: const Row(
                              children: [
                                SizedBox(
                                  width: 92,
                                  child: Text(
                                    'Date',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF475569),
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: 115,
                                  child: Text(
                                    'Bill No',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF475569),
                                    ),
                                  ),
                                ),
                                Expanded(
                                  flex: 3,
                                  child: Text(
                                    'Outlet Name & Route',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF475569),
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: 105,
                                  child: Text(
                                    'Mode / Firm',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF475569),
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: 110,
                                  child: Text(
                                    'Collected',
                                    textAlign: TextAlign.right,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF475569),
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: 95,
                                  child: Text(
                                    'Balance Due',
                                    textAlign: TextAlign.right,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF475569),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: ListView.separated(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                              itemCount: records.length,
                              separatorBuilder: (_, _) =>
                                  const Divider(height: 1),
                              itemBuilder: (ctx, i) {
                                final c = records[i];
                                final shopEn = provider.formatBillingDisplay(
                                  c.shopName,
                                );
                                final routeEn = provider.formatBillingDisplay(
                                  c.routeName,
                                );
                                final summary = provider.getBillSummary(
                                  c.shopId,
                                  c.billNumber,
                                  businessName: c.businessName,
                                  billingType: c.billingType,
                                );
                                final due = c.hasBillAllocations
                                    ? provider.calculateTotalBalanceDue([c])
                                    : summary != null
                                    ? summary.balanceDue
                                    : (c.balanceRemaining ?? 0.0);
                                final firmTag =
                                    c.businessName == OrderCatalogService.purva
                                    ? 'Purva'
                                    : (c.businessName ==
                                              OrderCatalogService.manas
                                          ? 'Manas'
                                          : c.businessName);
                                return InkWell(
                                  key: ValueKey('erp_stmt_row_${c.id}'),
                                  onTap: () {
                                    showDialog(
                                      context: context,
                                      builder: (_) => CollectionDetailsDialog(
                                        collection: c,
                                      ),
                                    );
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 8,
                                    ),
                                    child: Row(
                                      children: [
                                        SizedBox(
                                          width: 92,
                                          child: Text(
                                            DateFormat(
                                              'dd MMM yy',
                                            ).format(c.collectedAt),
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        SizedBox(
                                          width: 115,
                                          child: Text(
                                            c.hasBillAllocations
                                                ? '${c.billAllocations.length} bills • ${c.billNumber}'
                                                : '#${c.billNumber}',
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w800,
                                              color: Color(0xFF0F172A),
                                            ),
                                          ),
                                        ),
                                        Expanded(
                                          flex: 3,
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                shopEn,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w800,
                                                ),
                                              ),
                                              Text(
                                                '$routeEn • By ${c.salesmanName}'
                                                '${c.bankName != null && c.bankName!.trim().isNotEmpty ? ' • ${c.bankName!.trim()}' : ''}'
                                                '${c.chequeNumber != null && c.chequeNumber!.trim().isNotEmpty ? ' • Chq #${c.chequeNumber!.trim()}' : ''}'
                                                '${c.referenceNumber != null && c.referenceNumber!.isNotEmpty ? ' • Ref: ${c.referenceNumber}' : ''}'
                                                '${c.paymentMode == PaymentMode.cash && (c.cashDenominations?.isNotEmpty == true || c.cashReturnedDenominations?.isNotEmpty == true) ? ' • ${formatCashDenominationsSummary(c.cashDenominations, returnedDenominations: c.cashReturnedDenominations)}' : ''}'
                                                '${c.remarks != null && c.remarks!.trim().isNotEmpty ? ' • ${c.remarks!.trim()}' : ''}',
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 10.5,
                                                  color: Color(0xFF64748B),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        SizedBox(
                                          width: 105,
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                c.paymentMode.label,
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                              Text(
                                                firmTag,
                                                style: const TextStyle(
                                                  fontSize: 10.5,
                                                  color: Color(0xFF64748B),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        SizedBox(
                                          width: 110,
                                          child: Text(
                                            CurrencyFormatter.format(
                                              c.collectedAmount,
                                            ),
                                            textAlign: TextAlign.right,
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w900,
                                              color: Color(0xFF15803D),
                                            ),
                                          ),
                                        ),
                                        SizedBox(
                                          width: 95,
                                          child: Text(
                                            due > 0.5
                                                ? CurrencyFormatter.format(due)
                                                : 'Settled',
                                            textAlign: TextAlign.right,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w800,
                                              color: due > 0.5
                                                  ? const Color(0xFFD97706)
                                                  : const Color(0xFF64748B),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _kpiBadge(String label, String value, Color fg, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        '$label: $value',
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          color: fg,
        ),
      ),
    );
  }
}
