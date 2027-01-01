import 'dart:async';
import '../screens/multi_bill_payment_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../models/collection_model.dart';
import '../models/pending_bill_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/payment_bank_options.dart';
import '../utils/theme.dart';
import '../screens/collection_details_dialog.dart';
import 'erp_receipt_statement_dialog.dart';
import 'payment_adjustment_controls.dart';
import 'payment_receipt_dialog.dart';
import 'tally_voucher_widgets.dart';
import 'erp_accounting_panel.dart';
import 'tally_receipt_sync_dialog.dart';
import 'erp_receipt_register.dart';
import 'desktop_keyboard_workspace.dart';

/// Dedicated ERP F6 Receipt Collection workspace in Billing ERP:
/// Search pending invoices and press Enter to open the keyboard receipt voucher.
/// Recorded receipts remain available in their own register tab.
class ErpReceiptCollectionPanel extends StatefulWidget {
  final ValueNotifier<String?>? modeTriggerNotifier;
  final ValueNotifier<String>? firmNotifier;

  const ErpReceiptCollectionPanel({
    super.key,
    this.modeTriggerNotifier,
    this.firmNotifier,
  });

  @override
  State<ErpReceiptCollectionPanel> createState() =>
      _ErpReceiptCollectionPanelState();
}

class _ErpReceiptCollectionPanelState extends State<ErpReceiptCollectionPanel> {
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _queueFocus = FocusNode();
  String _searchQuery = '';
  String _firmFilter = 'ALL';
  String _routeFilter = 'ALL';
  final DateTime _receiptDate = DateTime.now();
  bool _allDatesReceipts = false;
  String? _selectedPendingBillId;
  bool _saving = false;
  bool _registerOnly = false;
  bool _wizardOpen = false;
  DateTimeRange? _pendingDateRange;
  DateTimeRange? _recordedDateRange;
  bool _showReceiptFilters = false;
  Set<String> _selectedReceiptIds = {};
  String? _lastConsumedTrigger;

  @override
  void initState() {
    super.initState();
    widget.firmNotifier?.addListener(_onExternalFirmChanged);
    widget.modeTriggerNotifier?.addListener(_onModeTrigger);
    if (widget.modeTriggerNotifier?.value != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onModeTrigger();
      });
    }
  }

  void _onExternalFirmChanged() {
    if (!mounted) return;
    setState(() {
      _selectedPendingBillId = null;
      _selectedReceiptIds.clear();
    });
  }

  @override
  void didUpdateWidget(covariant ErpReceiptCollectionPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.firmNotifier != widget.firmNotifier) {
      oldWidget.firmNotifier?.removeListener(_onExternalFirmChanged);
      widget.firmNotifier?.addListener(_onExternalFirmChanged);
    }
    if (oldWidget.modeTriggerNotifier != widget.modeTriggerNotifier) {
      oldWidget.modeTriggerNotifier?.removeListener(_onModeTrigger);
      widget.modeTriggerNotifier?.addListener(_onModeTrigger);
    }
  }

  void _onModeTrigger() {
    final raw = widget.modeTriggerNotifier?.value;
    if (!mounted || raw == null || raw.isEmpty || raw == _lastConsumedTrigger) {
      return;
    }
    _lastConsumedTrigger = raw;
    final mode = raw.split('#').first;
    if (mode == 'register') {
      setState(() => _registerOnly = true);
    } else if (mode == 'statement') {
      setState(() => _registerOnly = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openStatementDialog();
      });
    } else if (mode == 'new') {
      setState(() => _registerOnly = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openKeyboardReceiptWizard();
      });
    }
  }

  @override
  void dispose() {
    widget.firmNotifier?.removeListener(_onExternalFirmChanged);
    widget.modeTriggerNotifier?.removeListener(_onModeTrigger);
    _queueFocus.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _openStatementDialog() {
    final activeFirm = widget.firmNotifier?.value;
    return ErpReceiptStatementDialog.show(
      context,
      initialFirm:
          activeFirm ??
          (_firmFilter == 'ALL' ? OrderCatalogService.purva : _firmFilter),
      initialDate: _receiptDate,
    );
  }

  Future<void> _openTallyReceipts(List<CollectionModel> visibleReceipts) async {
    final provider = context.read<CollectionProvider>();
    final auth = context.read<AuthProvider>();
    if (auth.currentUser?.canAccessTally != true ||
        _saving ||
        provider.restorePaused) {
      return;
    }
    final ids = _selectedReceiptIds.intersection(
      visibleReceipts.map((r) => r.id).toSet(),
    );
    if (ids.isEmpty) return;
    // Resolve full originals, never firm projections: keep linked journals intact.
    final source = provider.collections
        .where((c) => ids.contains(c.id))
        .toList();
    if (source.isEmpty) return;
    await TallyReceiptSyncDialog.show(
      context,
      receipts: source,
      initialSelectedReceiptIds: ids,
      firm:
          widget.firmNotifier?.value ??
          (_firmFilter == 'ALL' ? OrderCatalogService.purva : _firmFilter),
      currentReceipt: (id) =>
          provider.collections.where((c) => c.id == id).firstOrNull,
      canSend: () =>
          auth.currentUser?.canAccessTally == true && !provider.restorePaused,
    );
  }

  Future<void> _openKeyboardReceiptWizard([
    PendingBillModel? initialBill,
  ]) async {
    if (_saving || _wizardOpen) return;
    final provider = context.read<CollectionProvider>();
    final auth = context.read<AuthProvider>();
    final activeFirm =
        widget.firmNotifier?.value ??
        (_firmFilter == 'ALL' ? null : _firmFilter);
    final readyBills = provider.allPendingBills
        .where(
          (b) =>
              (activeFirm == null || b.businessName == activeFirm) &&
              !provider.isBillAwaitingDelivery(b) &&
              !b.isPaid &&
              b.balanceDue > 0.50,
        )
        .toList();
    final dispatchBills = provider.allPendingBills
        .where(
          (b) =>
              (activeFirm == null || b.businessName == activeFirm) &&
              provider.isBillAwaitingDelivery(b) &&
              !b.isPaid &&
              b.balanceDue > 0.50,
        )
        .toList();
    final pendingBills = [...readyBills, ...dispatchBills];
    if (pendingBills.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No pending or partial bills available for receipt.'),
        ),
      );
      return;
    }
    _wizardOpen = true;
    _ReceiptWizardResult? res;
    try {
      res = await _TallyReceiptVoucherDialog.show(
        context,
        provider: provider,
        pendingBills: pendingBills,
        initialDate: _receiptDate,
        initialBill: initialBill,
      );
    } finally {
      _wizardOpen = false;
    }
    if (!mounted || res == null) return;
    setState(() => _saving = true);
    try {
      final isCrossFirmBank =
          res.mode != PaymentMode.cash &&
          res.receivingFirm != res.bill.businessName &&
          res.bankName != null &&
          res.bankName!.trim().isNotEmpty;
      if (isCrossFirmBank) {
        final appliedCash = (res.amount - res.advanceCredited)
            .clamp(0.0, res.bill.balanceDue)
            .toDouble();
        await provider.recordPaymentForBills(
          receivingFirm: res.receivingFirm,
          allocations: {res.bill.id: appliedCash},
          amount: res.amount,
          advanceCredited: res.advanceCredited,
          billDiscounts: res.discountAmount > 0.001
              ? {res.bill.id: res.discountAmount}
              : const {},
          paymentMode: res.mode,
          collectionDate: res.receiptDate,
          receiptId: 'RC-${const Uuid().v4()}',
          chequeNumber: res.chequeNumber,
          bankName: res.bankName,
          referenceNumber: res.reference.isEmpty ? null : res.reference,
          chequeDate: res.chequeDate,
          remarks: res.remarks.isEmpty ? null : res.remarks,
        );
      } else {
        await provider.recordSplitCollectionForPendingBill(
          pendingBill: res.bill,
          splits: [
            (
              mode: res.mode,
              amount: res.amount,
              bankName: res.mode == PaymentMode.cash ? null : res.bankName,
              chequeNumber: res.mode == PaymentMode.cheque
                  ? res.chequeNumber
                  : null,
              referenceNumber:
                  (res.mode == PaymentMode.upi ||
                          res.mode == PaymentMode.netBanking) &&
                      res.reference.isNotEmpty
                  ? res.reference
                  : null,
            ),
          ],
          collectionDate: res.receiptDate,
          discountAmount: res.discountAmount,
          advanceCredited: res.advanceCredited,
          chequeDate: res.mode == PaymentMode.cheque ? res.chequeDate : null,
          remarks: res.remarks.isEmpty ? null : res.remarks,
          collectorName: auth.currentUser?.plainName ?? 'Office Staff',
        );
      }
      if (!mounted) return;
      final firmTarget = res.mode == PaymentMode.cash
          ? res.bill.businessName
          : res.receivingFirm;
      await provider.lockFirmForwardDateIfNeeded(firmTarget, res.receiptDate);
      if (!mounted) return;
      final discApplied = res.discountAmount;
      final advAdded = res.advanceCredited;
      final appliedToBill = (res.amount - advAdded) + discApplied;
      final remAfter = (res.bill.balanceDue - appliedToBill) > 0
          ? (res.bill.balanceDue - appliedToBill)
          : 0.0;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF15803D),
          content: Text(
            'Saved ${CurrencyFormatter.format(res.amount)} (${res.mode.label}${res.bankName != null ? " • ${res.bankName}" : ""}) for #${res.bill.billNumber} on ${TallyDateParser.formatDisplay(res.receiptDate)} • Balance Due: ${CurrencyFormatter.format(remAfter)}',
          ),
        ),
      );
      if (res.printAfterSave) {
        final shop = provider.getShopById(res.bill.shopId);
        await PaymentReceiptDialog.show(
          context,
          customerName: provider.formatBillingDisplay(res.bill.shopName),
          customerMobile: shop?.mobileNumber ?? '',
          firmName: res.receivingFirm,
          billNo: res.bill.billNumber,
          billTotal: res.bill.totalAmount,
          amountCollected: res.amount,
          discountAmount: discApplied,
          advanceCredited: advAdded,
          balanceRemaining: remAfter,
          paymentMode: res.mode,
          salesmanName: auth.currentUser?.plainName ?? 'Office Staff',
          collectionDate: res.receiptDate,
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF991B1B),
            content: Text('Could not save receipt: $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  List<PendingBillModel> _filteredPendingBills(CollectionProvider provider) {
    final activeFirm = widget.firmNotifier?.value;
    final search = MarathiSearchHelper.prepareQuery(_searchCtrl.text);
    return provider.allPendingBills.where((b) {
      if (provider.isBillAwaitingDelivery(b)) return false;
      if (b.isPaid || b.balanceDue <= 0.50) return false;
      if (activeFirm != null) {
        if (b.businessName != activeFirm) return false;
      } else if (_firmFilter != 'ALL' && b.businessName != _firmFilter) {
        return false;
      }
      if (_routeFilter != 'ALL' && b.routeId != _routeFilter) return false;
      if (!_inDateRange(b.invoiceDate, _pendingDateRange)) return false;
      if (!search.matchesFields([
        b.shopName,
        b.billNumber,
        b.routeName,
        provider.englishNameOverrideFor(b.shopName),
      ])) {
        return false;
      }
      return true;
    }).toList()..sort((a, b) => b.invoiceDate.compareTo(a.invoiceDate));
  }

  void _openSearchResult() {
    if (_registerOnly) return;
    final bills = _filteredPendingBills(context.read<CollectionProvider>());
    if (bills.isEmpty) return;
    final query = _searchCtrl.text
        .trim()
        .replaceFirst(RegExp(r'^#'), '')
        .toLowerCase();
    final exact = bills
        .where((b) => b.billNumber.toLowerCase() == query)
        .firstOrNull;
    final selected = bills
        .where((b) => b.id == _selectedPendingBillId)
        .firstOrNull;
    _openKeyboardReceiptWizard(exact ?? selected ?? bills.first);
  }

  bool _inDateRange(DateTime value, DateTimeRange? range) {
    if (range == null) return true;
    final day = DateUtils.dateOnly(value);
    return !day.isBefore(DateUtils.dateOnly(range.start)) &&
        !day.isAfter(DateUtils.dateOnly(range.end));
  }

  String get _dateRangeLabel {
    final range = _registerOnly ? _recordedDateRange : _pendingDateRange;
    final prefix = _registerOnly ? 'Receipt dates' : 'Invoice dates';
    if (range != null) {
      final format = DateFormat('dd MMM yyyy');
      return '$prefix: ${format.format(range.start)} – ${format.format(range.end)}';
    }
    if (_registerOnly && !_allDatesReceipts) {
      return '$prefix: ${DateFormat('dd MMM yyyy').format(_receiptDate)}';
    }
    return '$prefix: All dates';
  }

  Future<void> _pickDateRange() async {
    final forRegister = _registerOnly;
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100, 12, 31),
      initialDateRange: forRegister
          ? (_recordedDateRange ??
                DateTimeRange(start: _receiptDate, end: _receiptDate))
          : _pendingDateRange,
      initialEntryMode: DatePickerEntryMode.input,
      helpText: forRegister ? 'Receipt date range' : 'Invoice date range',
      fieldStartLabelText: 'From date',
      fieldEndLabelText: 'To date',
    );
    if (!mounted || range == null) return;
    setState(() {
      if (forRegister) {
        _recordedDateRange = range;
        _allDatesReceipts = false;
      } else {
        _pendingDateRange = range;
        _selectedPendingBillId = null;
      }
    });
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final search = MarathiSearchHelper.prepareQuery(_searchQuery);

    // Pending & Partial collection bills across routes (strictly scoped by active firm)
    final activeFirm = widget.firmNotifier?.value;
    final pendingQueue = _filteredPendingBills(provider);

    PendingBillModel? selectedBill;
    if (_selectedPendingBillId != null) {
      for (final b in pendingQueue) {
        if (b.id == _selectedPendingBillId) {
          selectedBill = b;
          break;
        }
      }
    }
    selectedBill ??= pendingQueue.isNotEmpty ? pendingQueue.first : null;
    if (selectedBill != null) {
      _selectedPendingBillId = selectedBill.id;
    } else {
      _selectedPendingBillId = null;
    }

    // Receipts for selected date / all dates (respecting firm + route filters)
    final shopRouteMap = {for (final s in provider.allShops) s.id: s.routeId};
    final originals = {for (final r in provider.collections) r.id: r};
    final receipts =
        provider.collections
            .map(
              (r) =>
                  ErpReceiptRegister.viewForFirm(r, activeFirm ?? _firmFilter),
            )
            .whereType<CollectionModel>()
            .where((c) {
              if (_recordedDateRange != null
                  ? !_inDateRange(c.collectedAt, _recordedDateRange)
                  : (!_allDatesReceipts &&
                        !_isSameDay(c.collectedAt, _receiptDate))) {
                return false;
              }
              if (activeFirm != null) {
                if (c.businessName != activeFirm) return false;
              } else if (_firmFilter != 'ALL' &&
                  c.businessName != _firmFilter) {
                return false;
              }
              if (_routeFilter != 'ALL') {
                final effectiveRoute = c.routeId.isNotEmpty
                    ? c.routeId
                    : (shopRouteMap[c.shopId] ?? '');
                if (effectiveRoute != _routeFilter) return false;
              }
              if (!search.matchesFields([
                c.shopName,
                c.billNumber,
                c.routeName,
                provider.englishNameOverrideFor(c.shopName),
                c.referenceNumber ?? '',
                c.chequeNumber ?? '',
                c.bankName ?? '',
              ])) {
                return false;
              }
              return true;
            })
            .toList()
          ..sort((a, b) => b.collectedAt.compareTo(a.collectedAt));

    final totalPendingDue = pendingQueue.fold<double>(
      0.0,
      (s, b) => s + b.balanceDue,
    );
    // Linked settlements belong in this register, not this firm's bank totals.
    final receivedHere = receipts.where(
      (r) => !ErpReceiptRegister.isLinkedView(r, originals[r.id]!),
    );
    final cashTotal = receivedHere
        .where((c) => c.paymentMode == PaymentMode.cash)
        .fold<double>(0.0, (s, c) => s + c.collectedAmount);
    final onlineTotal = receivedHere
        .where(
          (c) =>
              c.paymentMode == PaymentMode.upi ||
              c.paymentMode == PaymentMode.netBanking,
        )
        .fold<double>(0.0, (s, c) => s + c.collectedAmount);
    final chequeTotal = receivedHere
        .where((c) => c.paymentMode == PaymentMode.cheque)
        .fold<double>(0.0, (s, c) => s + c.collectedAmount);

    return LayoutBuilder(
      builder: (context, bounds) => Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: bounds.maxHeight * .48),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 18,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text(
                          'Receipt collection',
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF233D60),
                          ),
                        ),
                        FilledButton.icon(
                          key: const ValueKey('erp_receipt_new_btn'),
                          onPressed: _saving
                              ? null
                              : () {
                                  setState(() => _registerOnly = false);
                                  _openKeyboardReceiptWizard(selectedBill);
                                },
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('New receipt'),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF0F766E),
                          ),
                        ),
                        OutlinedButton.icon(
                          key: const ValueKey('erp_multi_bill_payment'),
                          onPressed: _saving
                              ? null
                              : () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => MultiBillPaymentScreen(
                                      initialBusiness:
                                          widget.firmNotifier?.value ??
                                          (_firmFilter == 'ALL'
                                              ? null
                                              : _firmFilter),
                                      initialBillId: selectedBill?.id,
                                      erpMode: true,
                                    ),
                                  ),
                                ),
                          icon: const Icon(Icons.playlist_add_check, size: 18),
                          label: const Text('Collect multiple bills'),
                        ),
                        if (bounds.maxWidth < 800)
                          OutlinedButton.icon(
                            key: const ValueKey('erp_receipt_filters'),
                            onPressed: () => setState(
                              () => _showReceiptFilters = !_showReceiptFilters,
                            ),
                            icon: Icon(
                              _showReceiptFilters
                                  ? Icons.expand_less
                                  : Icons.tune,
                              size: 17,
                            ),
                            label: Text(
                              _allDatesReceipts
                                  ? 'All dates · Filters'
                                  : '${DateFormat('dd MMM').format(_receiptDate)} · Filters',
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        _metricBadge(
                          'Pending bills · ${pendingQueue.length}',
                          CurrencyFormatter.format(totalPendingDue),
                          const Color(0xFFB45309),
                          const Color(0xFFFFFBEB),
                        ),
                        _metricBadge(
                          'Cash received',
                          CurrencyFormatter.format(cashTotal),
                          const Color(0xFF0F766E),
                          const Color(0xFFF0FDFA),
                        ),
                        _metricBadge(
                          'Online / UPI',
                          CurrencyFormatter.format(onlineTotal),
                          const Color(0xFF1D4ED8),
                          const Color(0xFFEFF6FF),
                        ),
                        _metricBadge(
                          'Cheque received',
                          CurrencyFormatter.format(chequeTotal),
                          const Color(0xFF6D28D9),
                          const Color(0xFFF5F3FF),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (!_registerOnly ||
                        bounds.maxWidth >= 800 ||
                        _showReceiptFilters)
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppTheme.border),
                        ),
                        child: Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            SizedBox(
                              width: 280,
                              child: Focus(
                                skipTraversal: true,
                                onKeyEvent: (_, event) {
                                  if (event is! KeyDownEvent || _registerOnly)
                                    return KeyEventResult.ignored;
                                  if (event.logicalKey ==
                                          LogicalKeyboardKey.enter ||
                                      event.logicalKey ==
                                          LogicalKeyboardKey.numpadEnter) {
                                    _openSearchResult();
                                    return KeyEventResult.handled;
                                  }
                                  if (event.logicalKey ==
                                      LogicalKeyboardKey.arrowDown) {
                                    _queueFocus.requestFocus();
                                    return KeyEventResult.handled;
                                  }
                                  return KeyEventResult.ignored;
                                },
                                child: TextField(
                                  key: const ValueKey('erp_receipt_search'),
                                  controller: _searchCtrl,
                                  textInputAction: TextInputAction.search,
                                  onSubmitted: (_) => _openSearchResult(),
                                  decoration: InputDecoration(
                                    hintText: _registerOnly
                                        ? 'Search recorded receipts...'
                                        : 'Pending invoice / party • Enter',
                                    prefixIcon: const Icon(
                                      Icons.search,
                                      size: 18,
                                    ),
                                    isDense: true,
                                    border: const OutlineInputBorder(),
                                  ),
                                  onChanged: (v) => setState(() {
                                    _searchQuery = v;
                                    _selectedPendingBillId = null;
                                  }),
                                ),
                              ),
                            ),
                            if (widget.firmNotifier == null)
                              Wrap(
                                spacing: 6,
                                children:
                                    [
                                          ('ALL', 'All Firms'),
                                          ('Purva Enterprises', 'Purva'),
                                          ('Manas Sales', 'Manas'),
                                        ]
                                        .map(
                                          (f) => ChoiceChip(
                                            label: Text(
                                              f.$2,
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                              ),
                                            ),
                                            selected: _firmFilter == f.$1,
                                            visualDensity:
                                                VisualDensity.compact,
                                            onSelected: (_) => setState(
                                              () => _firmFilter = f.$1,
                                            ),
                                          ),
                                        )
                                        .toList(),
                              ),
                            SizedBox(
                              width: 170,
                              child: DropdownButtonFormField<String>(
                                key: ValueKey('rc_route_$_routeFilter'),
                                initialValue:
                                    _routeFilter == 'ALL' ||
                                        provider.allRoutes.any(
                                          (r) => r.id == _routeFilter,
                                        )
                                    ? _routeFilter
                                    : 'ALL',
                                isExpanded: true,
                                isDense: true,
                                decoration: const InputDecoration(
                                  labelText: 'Route',
                                  border: OutlineInputBorder(),
                                ),
                                items: [
                                  const DropdownMenuItem(
                                    value: 'ALL',
                                    child: Text('All Routes'),
                                  ),
                                  ...provider.allRoutes.map(
                                    (r) => DropdownMenuItem(
                                      value: r.id,
                                      child: Text(
                                        provider.formatBillingDisplay(r.name),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                ],
                                onChanged: (v) =>
                                    setState(() => _routeFilter = v ?? 'ALL'),
                              ),
                            ),
                            OutlinedButton.icon(
                              key: ValueKey(
                                _registerOnly
                                    ? 'receipt_recorded_date_range'
                                    : 'receipt_pending_date_range',
                              ),
                              onPressed: _pickDateRange,
                              icon: const Icon(Icons.date_range, size: 18),
                              label: Text(_dateRangeLabel),
                            ),
                            TextButton(
                              key: const ValueKey('receipt_all_dates'),
                              onPressed: () => setState(() {
                                if (_registerOnly) {
                                  _recordedDateRange = null;
                                  _allDatesReceipts = true;
                                } else {
                                  _pendingDateRange = null;
                                }
                              }),
                              child: const Text('All dates'),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: 8,
                children: [
                  ChoiceChip(
                    key: const ValueKey('erp_receipt_register_toggle_btn'),
                    label: Text('Recorded receipts (${receipts.length})'),
                    selected: _registerOnly,
                    onSelected: (_) => setState(() => _registerOnly = true),
                  ),
                  ChoiceChip(
                    key: const ValueKey('erp_receipt_pending_tab'),
                    label: Text('Pending bills (${pendingQueue.length})'),
                    selected: !_registerOnly,
                    onSelected: (_) => setState(() => _registerOnly = false),
                  ),
                  TextButton.icon(
                    key: const ValueKey('erp_receipt_statement_btn'),
                    onPressed: _openStatementDialog,
                    icon: const Icon(Icons.summarize_outlined, size: 16),
                    label: const Text('Statement'),
                  ),
                  TextButton.icon(
                    key: const ValueKey('erp_accounting_btn'),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => Scaffold(
                          appBar: AppBar(
                            title: const Text('Accounting & Reports'),
                          ),
                          body: ErpAccountingPanel(
                            firmNotifier: widget.firmNotifier,
                          ),
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.menu_book_outlined, size: 16),
                    label: const Text('Accounting & reports'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: _registerOnly
                  ? _buildRegisterOnlyPane(provider, receipts)
                  : _buildPendingBillsPane(
                      provider,
                      pendingQueue,
                      selectedBill,
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPendingBillsPane(
    CollectionProvider provider,
    List<PendingBillModel> pendingQueue,
    PendingBillModel? selectedBill,
  ) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(11)),
              border: Border(bottom: BorderSide(color: AppTheme.border)),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.pending_actions_rounded,
                  size: 18,
                  color: Color(0xFFD97706),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Pending / Partial Bills (${pendingQueue.length}) • Select a bill and press Enter',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Focus(
              focusNode: _queueFocus,
              onKeyEvent: (_, event) {
                if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                  return KeyEventResult.ignored;
                }
                if (pendingQueue.isEmpty) return KeyEventResult.ignored;
                final k = event.logicalKey;
                final currentIdx = selectedBill == null
                    ? 0
                    : pendingQueue.indexWhere((b) => b.id == selectedBill.id);
                if (k == LogicalKeyboardKey.arrowDown) {
                  final nextIdx =
                      (currentIdx < 0 ? 0 : currentIdx + 1) %
                      pendingQueue.length;
                  setState(
                    () => _selectedPendingBillId = pendingQueue[nextIdx].id,
                  );
                  return KeyEventResult.handled;
                }
                if (k == LogicalKeyboardKey.arrowUp) {
                  final prevIdx = currentIdx <= 0
                      ? pendingQueue.length - 1
                      : currentIdx - 1;
                  setState(
                    () => _selectedPendingBillId = pendingQueue[prevIdx].id,
                  );
                  return KeyEventResult.handled;
                }
                if ((k == LogicalKeyboardKey.enter ||
                        k == LogicalKeyboardKey.numpadEnter) &&
                    event is KeyDownEvent) {
                  _openKeyboardReceiptWizard(
                    selectedBill ?? pendingQueue.first,
                  );
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: pendingQueue.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(20),
                        child: Text(
                          'No pending or partial bills match filters.\nAll selected bills are fully settled!',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Color(0xFF64748B)),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(10),
                      itemCount: pendingQueue.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (ctx, i) {
                        final b = pendingQueue[i];
                        final isSel = selectedBill?.id == b.id;
                        final shopEn = provider.formatBillingDisplay(
                          b.shopName,
                        );
                        return InkWell(
                          key: ValueKey('erp_receipt_bill_${b.id}'),
                          onDoubleTap: () => _openKeyboardReceiptWizard(b),
                          onTap: () {
                            _queueFocus.requestFocus();
                            setState(() => _selectedPendingBillId = b.id);
                          },
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: isSel
                                  ? const Color(0xFFECFDF5)
                                  : const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: isSel
                                    ? const Color(0xFF0F766E)
                                    : const Color(0xFFE2E8F0),
                                width: isSel ? 1.8 : 1.0,
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        shopEn,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 13,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'Bill #${b.billNumber} • ${DateFormat("dd MMM yyyy").format(b.invoiceDate)} • ${b.businessName} • ${provider.formatBillingDisplay(b.routeName)}',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: Color(0xFF64748B),
                                        ),
                                      ),
                                      if (b.collectedAmount > 0.01)
                                        Text(
                                          'Total ${CurrencyFormatter.format(b.totalAmount)} • Recv ${CurrencyFormatter.format(b.collectedAmount)}',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF0F766E),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      CurrencyFormatter.format(b.balanceDue),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w900,
                                        fontSize: 14,
                                        color: Color(0xFFDC2626),
                                      ),
                                    ),
                                    Container(
                                      margin: const EdgeInsets.only(top: 2),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: b.isPartial
                                            ? const Color(0xFFFEF3C7)
                                            : const Color(0xFFFEE2E2),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        b.isPartial ? 'PARTIAL' : 'PENDING',
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                          color: b.isPartial
                                              ? const Color(0xFF92400E)
                                              : const Color(0xFFB91C1C),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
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
    );
  }

  Widget _buildRegisterOnlyPane(
    CollectionProvider provider,
    List<CollectionModel> receipts,
  ) {
    return ErpReceiptRegister(
      receipts: receipts,
      receiptOriginals: {
        for (final receipt in provider.collections) receipt.id: receipt,
      },
      selectedIds: _selectedReceiptIds,
      canSelect:
          context.watch<AuthProvider>().currentUser?.canAccessTally == true,
      busy: _saving || provider.restorePaused,
      displayName: provider.formatBillingDisplay,
      onSelectionChanged: (ids) => setState(() => _selectedReceiptIds = ids),
      onSend: () => _openTallyReceipts(receipts),
      onAllDates: () => setState(() {
        _recordedDateRange = null;
        _allDatesReceipts = true;
      }),
      onOpen: (c) => showDialog(
        context: context,
        builder: (_) => CollectionDetailsDialog(collection: c),
      ),
      onPrint: (c) {
        final shop = provider.getShopById(c.shopId);
        final summary = provider.getBillSummary(c.shopId, c.billNumber);
        PaymentReceiptDialog.show(
          context,
          customerName: provider.formatBillingDisplay(c.shopName),
          customerMobile: shop?.mobileNumber ?? '',
          firmName: c.businessName,
          billNo: c.billNumber,
          billAllocations: c.billAllocations,
          receiptStatus: c.receiptStatus,
          billTotal: c.billAmount,
          amountCollected: c.collectedAmount,
          balanceRemaining: summary?.balanceDue ?? c.balanceRemaining ?? 0,
          paymentMode: c.paymentMode,
          salesmanName: c.salesmanName,
          collectionDate: c.collectedAt,
        );
      },
    );
  }

  Widget _metricBadge(String title, String value, Color fg, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$title: ',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w900,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

class _ReceiptWizardResult {
  final PendingBillModel bill;
  final PaymentMode mode;
  final String receivingFirm;
  final String? bankName;
  final String? chequeNumber;
  final DateTime? chequeDate;
  final double amount;
  final DateTime receiptDate;
  final String reference;
  final String remarks;
  final bool printAfterSave;
  final double discountAmount;
  final double advanceCredited;

  const _ReceiptWizardResult({
    required this.bill,
    required this.mode,
    required this.receivingFirm,
    this.bankName,
    this.chequeNumber,
    this.chequeDate,
    required this.amount,
    required this.receiptDate,
    required this.reference,
    required this.remarks,
    required this.printAfterSave,
    this.discountAmount = 0.0,
    this.advanceCredited = 0.0,
  });
}

/// Tally F6 Keyboard-Driven Receipt Voucher dialog:
/// Bill No / Party -> Date -> Amount -> Payment Mode -> Purva / Manas Account ->
/// UTR or Cheque Details -> Narration -> Save (Enter / Ctrl+S).
/// Intentionally excludes mobile QR, Cheque camera/photo, and Cash Counter.
class _TallyReceiptVoucherDialog extends StatefulWidget {
  final CollectionProvider provider;
  final List<PendingBillModel> pendingBills;
  final DateTime initialDate;
  final PendingBillModel? initialBill;

  const _TallyReceiptVoucherDialog({
    required this.provider,
    required this.pendingBills,
    required this.initialDate,
    this.initialBill,
  });

  static Future<_ReceiptWizardResult?> show(
    BuildContext context, {
    required CollectionProvider provider,
    required List<PendingBillModel> pendingBills,
    required DateTime initialDate,
    PendingBillModel? initialBill,
  }) {
    return showDialog<_ReceiptWizardResult>(
      context: context,
      barrierDismissible: true,
      builder: (_) => _TallyReceiptVoucherDialog(
        provider: provider,
        pendingBills: pendingBills,
        initialDate: initialDate,
        initialBill: initialBill,
      ),
    );
  }

  @override
  State<_TallyReceiptVoucherDialog> createState() =>
      _TallyReceiptVoucherDialogState();
}

class _TallyReceiptVoucherDialogState
    extends State<_TallyReceiptVoucherDialog> {
  final FocusNode _billSearchFocus = FocusNode();
  final FocusNode _dateFocus = FocusNode();
  final FocusNode _amtFocus = FocusNode();
  final FocusNode _modeFocus = FocusNode();
  final FocusNode _firmFocus = FocusNode();
  final FocusNode _bankFocus = FocusNode();
  final FocusNode _refFocus = FocusNode();
  final FocusNode _chequeNoFocus = FocusNode();
  final FocusNode _chequeDateFocus = FocusNode();
  final FocusNode _chequeBankFocus = FocusNode();
  final FocusNode _noteFocus = FocusNode();

  final TextEditingController _billSearchCtrl = TextEditingController();
  final TextEditingController _dateCtrl = TextEditingController();
  final TextEditingController _amtCtrl = TextEditingController();
  final TextEditingController _discountCtrl = TextEditingController();
  final TextEditingController _refCtrl = TextEditingController();
  final TextEditingController _chequeNoCtrl = TextEditingController();
  final TextEditingController _chequeDateCtrl = TextEditingController();
  final TextEditingController _chequeBankCtrl = TextEditingController();
  final TextEditingController _noteCtrl = TextEditingController();
  bool _excessAsAdvance = true;

  late PendingBillModel _selectedBill;
  late DateTime _receiptDate;
  late DateTime _chequeDate;
  PaymentMode _mode = PaymentMode.cash;
  late String _receivingFirm;
  String? _selectedBank;
  String? _errorText;
  String? _chequeNoError;
  bool _handledAmtEnter = false;
  bool _submitting = false;
  bool _accepted = false;
  final ScrollController _formScroll = ScrollController();
  bool _closing = false;
  late String _initialDraft;

  static const List<String> _firms = [
    OrderCatalogService.purva,
    OrderCatalogService.manas,
  ];

  String get _draftSignature =>
      '${_selectedBill.id}|${_dateCtrl.text}|${_amtCtrl.text}|'
      '${_discountCtrl.text}|${_mode.name}|$_receivingFirm|$_selectedBank|'
      '${_refCtrl.text}|${_chequeNoCtrl.text}|${_chequeDateCtrl.text}|'
      '${_chequeBankCtrl.text}|${_noteCtrl.text}|$_excessAsAdvance';

  List<String> _bankOptionsFor(String firm, PaymentMode mode) =>
      paymentBanksForFirm(firm, mode);

  String? get _effectiveBank {
    if (_mode == PaymentMode.cash) return null;
    final opts = _bankOptionsFor(_receivingFirm, _mode);
    if (opts.isEmpty) return null;
    if (_selectedBank != null && opts.contains(_selectedBank)) {
      return _selectedBank;
    }
    return opts.first;
  }

  Future<void> _requestClose() async {
    if (_submitting || _closing) return;
    _closing = true;
    try {
      if (_draftSignature != _initialDraft &&
          !await confirmKeyboardDiscard(context)) {
        return;
      }
      if (mounted) Navigator.of(context).pop();
    } finally {
      _closing = false;
    }
  }

  String get _activeReceiptFirm =>
      _mode == PaymentMode.cash ? _selectedBill.businessName : _receivingFirm;

  DateTime? get _effectiveMinReceiptDate =>
      widget.provider.minWorkingDateForFirm(_activeReceiptFirm);

  @override
  void initState() {
    super.initState();
    _selectedBill = widget.initialBill ?? widget.pendingBills.first;
    _receivingFirm = _selectedBill.businessName == OrderCatalogService.manas
        ? OrderCatalogService.manas
        : OrderCatalogService.purva;
    final minDate = _effectiveMinReceiptDate;
    final initDay = DateTime(
      widget.initialDate.year,
      widget.initialDate.month,
      widget.initialDate.day,
    );
    _receiptDate = (minDate != null && initDay.isBefore(minDate))
        ? minDate
        : widget.initialDate;
    _chequeDate = _receiptDate;
    _dateCtrl.text = TallyDateParser.formatDisplay(_receiptDate);
    _chequeDateCtrl.text = TallyDateParser.formatDisplay(_chequeDate);
    if (widget.initialBill != null) {
      _billSearchCtrl.text =
          '#${_selectedBill.billNumber} • ${widget.provider.formatBillingDisplay(_selectedBill.shopName)}';
    }
    _amtCtrl.text = _formatEditableAmount(_selectedBill.balanceDue);
    _initialDraft = _draftSignature;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _billSearchFocus.requestFocus();
    });
  }

  static String _formatEditableAmount(double v) =>
      (v - v.roundToDouble()).abs() < 0.01
      ? v.round().toString()
      : v.toStringAsFixed(2);

  @override
  void dispose() {
    _formScroll.dispose();
    _billSearchFocus.dispose();
    _dateFocus.dispose();
    _amtFocus.dispose();
    _modeFocus.dispose();
    _firmFocus.dispose();
    _bankFocus.dispose();
    _refFocus.dispose();
    _chequeNoFocus.dispose();
    _chequeDateFocus.dispose();
    _chequeBankFocus.dispose();
    _noteFocus.dispose();
    _billSearchCtrl.dispose();
    _dateCtrl.dispose();
    _amtCtrl.dispose();
    _discountCtrl.dispose();
    _refCtrl.dispose();
    _chequeNoCtrl.dispose();
    _chequeDateCtrl.dispose();
    _chequeBankCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  List<PendingBillModel> _matchingBills(String query) {
    final search = MarathiSearchHelper.prepareQuery(query);
    if (search.isEmpty) return widget.pendingBills.take(40).toList();
    return widget.pendingBills
        .where(
          (b) => search.matchesFields([
            b.billNumber,
            b.shopName,
            b.routeName,
            widget.provider.englishNameOverrideFor(b.shopName),
          ]),
        )
        .take(40)
        .toList();
  }

  void _selectAllAndFocusAmt() {
    _amtFocus.requestFocus();
    if (_amtCtrl.text.isNotEmpty) {
      _amtCtrl.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _amtCtrl.text.length,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_amtFocus.hasFocus) return;
        _amtCtrl.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _amtCtrl.text.length,
        );
      });
    }
  }

  void _advanceFromAmount() {
    final amt = double.tryParse(_amtCtrl.text.trim()) ?? 0.0;
    if (amt <= 0) {
      setState(() => _errorText = 'Enter valid receipt amount (> 0).');
      _selectAllAndFocusAmt();
      return;
    }
    if (amt > _selectedBill.balanceDue + 0.005 && !_excessAsAdvance) {
      setState(
        () => _errorText =
            'Select Advance below to carry extra above ₹${_selectedBill.balanceDue.toStringAsFixed(2)} to next bill.',
      );
      _selectAllAndFocusAmt();
      return;
    }
    setState(() => _errorText = null);
    _modeFocus.requestFocus();
  }

  void _advanceFromMode() {
    if (_mode == PaymentMode.cash) {
      _noteFocus.requestFocus();
      return;
    }
    _firmFocus.requestFocus();
  }

  Future<void> _submitAccept() async {
    if (_submitting || _accepted || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _submitting = true;
    try {
      await _submitAcceptOnce();
    } finally {
      _submitting = false;
    }
  }

  Future<void> _submitAcceptOnce() async {
    final parsedDate = TallyDateParser.parse(_dateCtrl.text.trim());
    if (parsedDate == null) {
      _dateFocus.requestFocus();
      return;
    }
    _receiptDate = parsedDate;
    final minAllowed = _effectiveMinReceiptDate;
    if (minAllowed != null &&
        DateTime(
          parsedDate.year,
          parsedDate.month,
          parsedDate.day,
        ).isBefore(minAllowed)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.balanceDueColor,
          content: Text(
            'Date cannot be earlier than ${TallyDateParser.formatDisplay(minAllowed)} for $_activeReceiptFirm.',
          ),
        ),
      );
      _dateFocus.requestFocus();
      return;
    }
    final amt = double.tryParse(_amtCtrl.text.trim()) ?? 0.0;
    final typedDis = double.tryParse(_discountCtrl.text.trim()) ?? 0.0;
    final adj = computePaymentAdjustments(
      billDue: _selectedBill.balanceDue,
      enteredAmount: amt,
      typedDiscount: typedDis,
      excessAsAdvance: _excessAsAdvance,
    );
    if (amt <= 0) {
      setState(() => _errorText = 'Enter valid receipt amount (> 0).');
      _selectAllAndFocusAmt();
      return;
    }
    if (amt > _selectedBill.balanceDue + 0.005 && !_excessAsAdvance) {
      setState(
        () => _errorText =
            'Select Advance below to carry extra above ₹${_selectedBill.balanceDue.toStringAsFixed(2)} to next bill.',
      );
      _selectAllAndFocusAmt();
      return;
    }
    if (_mode == PaymentMode.cheque && _chequeNoCtrl.text.trim().isEmpty) {
      setState(() => _chequeNoError = 'Enter cheque number');
      _chequeNoFocus.requestFocus();
      return;
    }
    final resolvedBank = _effectiveBank;
    final partyBank = _chequeBankCtrl.text.trim();
    final typedNote = _noteCtrl.text.trim();
    final combinedRemarks = [
      if (typedNote.isNotEmpty) typedNote,
      if (_mode == PaymentMode.cheque && partyBank.isNotEmpty)
        'Cheque issuing bank: $partyBank',
    ].join(' | ');
    final firmTarget = _mode == PaymentMode.cash
        ? _selectedBill.businessName
        : _receivingFirm;

    final ledgerDesc = _mode == PaymentMode.cash
        ? '$firmTarget • Cash Book'
        : '$firmTarget • ${resolvedBank ?? _mode.label}';

    final extraLine = _mode == PaymentMode.cheque
        ? '\nCheque #${_chequeNoCtrl.text.trim()} • ${TallyDateParser.formatDisplay(_chequeDate)}${partyBank.isNotEmpty ? " ($partyBank)" : ""}'
        : ((_mode == PaymentMode.upi || _mode == PaymentMode.netBanking) &&
                  _refCtrl.text.trim().isNotEmpty
              ? '\nRef / UTR: ${_refCtrl.text.trim()}'
              : '');

    final action = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CallbackShortcuts(
        // Keep a repeated save shortcut inside this confirmation. Otherwise
        // the workspace opens a second action chooser for Save / Save & Print.
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {},
        },
        child: TallyAcceptVoucherDialog(
          title: 'Accept Receipt Voucher?',
          message:
              '${widget.provider.formatBillingDisplay(_selectedBill.shopName)} • #${_selectedBill.billNumber}\n'
              'Date: ${TallyDateParser.formatDisplay(_receiptDate)}\n'
              'Account: $ledgerDesc$extraLine\n'
              'Receive ${CurrencyFormatter.format(amt)}?',
        ),
      ),
    );
    if (!mounted || action == null || action == 'cancel') {
      _modeFocus.requestFocus();
      return;
    }
    _accepted = true;
    Navigator.of(context).pop(
      _ReceiptWizardResult(
        bill: _selectedBill,
        mode: _mode,
        receivingFirm: firmTarget,
        bankName: resolvedBank,
        chequeNumber: _mode == PaymentMode.cheque
            ? _chequeNoCtrl.text.trim()
            : null,
        chequeDate: _mode == PaymentMode.cheque ? _chequeDate : null,
        amount: amt,
        receiptDate: _receiptDate,
        reference: _refCtrl.text.trim(),
        remarks: combinedRemarks,
        printAfterSave: action == 'save_print' || action == 'preview',
        discountAmount: adj.discount,
        advanceCredited: adj.advanceCredited,
      ),
    );
  }

  Widget _tallyTextBox({
    Key? fieldKey,
    required TextEditingController controller,
    required FocusNode focusNode,
    required String label,
    String? hintText,
    String? errorText,
    VoidCallback? onPreviousFocus,
    VoidCallback? onSubmittedFocus,
    ValueChanged<String>? onChanged,
  }) {
    var handledEnter = false;
    return ListenableBuilder(
      listenable: focusNode,
      builder: (_, _) => Focus(
        skipTraversal: true,
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          final k = event.logicalKey;
          if ((k == LogicalKeyboardKey.enter ||
                  k == LogicalKeyboardKey.numpadEnter) &&
              onSubmittedFocus != null) {
            handledEnter = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              handledEnter = false;
            });
            onSubmittedFocus();
            return KeyEventResult.handled;
          }
          if (k == LogicalKeyboardKey.arrowUp && onPreviousFocus != null) {
            onPreviousFocus();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: TextField(
          key: fieldKey,
          controller: controller,
          focusNode: focusNode,
          textInputAction: TextInputAction.next,
          onChanged: onChanged,
          onSubmitted: (_) {
            if (handledEnter) return;
            onSubmittedFocus?.call();
          },
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          decoration: InputDecoration(
            labelText: label,
            hintText: hintText,
            errorText: errorText,
            isDense: true,
            filled: true,
            fillColor: focusNode.hasFocus
                ? const Color(0xFFF6CF7D)
                : Colors.white,
            border: const OutlineInputBorder(
              borderRadius: BorderRadius.all(Radius.circular(2)),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const modeOptions = [
      PaymentMode.cash,
      PaymentMode.upi,
      PaymentMode.netBanking,
      PaymentMode.cheque,
    ];
    final bankOptions = _bankOptionsFor(_receivingFirm, _mode);
    final effectiveBank = _effectiveBank;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false):
            _requestClose,
        const SingleActivator(
          LogicalKeyboardKey.keyS,
          control: true,
          includeRepeats: false,
        ): _submitAccept,
      },
      child: Dialog(
        key: const ValueKey('receipt_voucher_window'),
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 1100,
          height: MediaQuery.sizeOf(context).height * .88,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Classic Tally F6 Receipt Voucher Banner
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 9,
                ),
                color: const Color(0xFF0F766E),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFACC15),
                        borderRadius: BorderRadius.circular(3),
                      ),
                      child: const Text(
                        'F6 : RECEIPT VOUCHER',
                        style: TextStyle(
                          color: Color(0xFF0F172A),
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Bill Firm: ${_selectedBill.businessName} • Enter: Next • Ctrl+S: Save • Esc: Cancel',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(
                        Icons.close,
                        size: 18,
                        color: Colors.white,
                      ),
                      onPressed: _requestClose,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Scrollbar(
                  controller: _formScroll,
                  thumbVisibility: true,
                  thickness: 10,
                  child: SingleChildScrollView(
                    controller: _formScroll,
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          key: const ValueKey('receipt_bill_summary'),
                          padding: const EdgeInsets.all(18),
                          margin: const EdgeInsets.only(bottom: 22),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF0FDFA),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFF99F6E4)),
                          ),
                          child: Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            runSpacing: 8,
                            spacing: 24,
                            children: [
                              Text(
                                '${widget.provider.formatBillingDisplay(_selectedBill.shopName)}\nInvoice #${_selectedBill.billNumber}',
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                'Pending amount\n${CurrencyFormatter.format(_selectedBill.balanceDue)}',
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF0F766E),
                                ),
                              ),
                            ],
                          ),
                        ),
                        TallyAutoDropdownAutocomplete<PendingBillModel>(
                          fieldKey: const ValueKey(
                            'receipt_wizard_bill_search',
                          ),
                          controller: _billSearchCtrl,
                          focusNode: _billSearchFocus,
                          labelText:
                              '1. Against Bill / Party Store (Type & Enter)',
                          hintText: 'Type Bill # or Store Name...',
                          dropdownWidth: 560,
                          sharpAccountingStyle: true,
                          optionsBuilder: _matchingBills,
                          displayStringForOption: (b) =>
                              '#${b.billNumber} • ${widget.provider.formatBillingDisplay(b.shopName)}',
                          onSelected: (bill) {
                            setState(() {
                              _selectedBill = bill;
                              _receivingFirm =
                                  bill.businessName == OrderCatalogService.manas
                                  ? OrderCatalogService.manas
                                  : OrderCatalogService.purva;
                              _selectedBank = null;
                              _amtCtrl.text = _formatEditableAmount(
                                bill.balanceDue,
                              );
                              _discountCtrl.clear();
                              _excessAsAdvance = true;
                              _errorText = null;
                              _chequeNoError = null;
                            });
                          },
                          onAdvanceFocus: () => _dateFocus.requestFocus(),
                          itemBuilder: (_, b, _) {
                            final shopEn = widget.provider.formatBillingDisplay(
                              b.shopName,
                            );
                            final routeEn = widget.provider
                                .formatBillingDisplay(b.routeName);
                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 7,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          '#${b.billNumber} • $shopEn',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                        Text(
                                          '$routeEn • ${b.businessName}${widget.provider.isBillAwaitingDelivery(b) ? " • [Dispatch]" : ""}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 10.5,
                                            color: Color(0xFF64748B),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    'Due ${CurrencyFormatter.format(b.balanceDue)}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w900,
                                      color: Color(0xFFD97706),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 10),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: TallyKeyboardDateField(
                                fieldKey: const ValueKey(
                                  'receipt_wizard_date_field',
                                ),
                                controller: _dateCtrl,
                                focusNode: _dateFocus,
                                labelText: '2. Receipt Date (DD/MM/YY)',
                                hintText: '01/05/26',
                                allowEmpty: false,
                                sharpAccountingStyle: true,
                                pickerInitialDate: _receiptDate,
                                minDate: _effectiveMinReceiptDate,
                                onDateChanged: (d) {
                                  if (d != null) {
                                    setState(() => _receiptDate = d);
                                  }
                                },
                                onDateCommitted: (d) => unawaited(
                                  widget.provider.lockFirmForwardDateIfNeeded(
                                    _activeReceiptFirm,
                                    d,
                                  ),
                                ),
                                onPreviousFocus: () =>
                                    _billSearchFocus.requestFocus(),
                                onSubmittedFocus: _selectAllAndFocusAmt,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Focus(
                                skipTraversal: true,
                                onKeyEvent: (_, event) {
                                  if (event is! KeyDownEvent) {
                                    return KeyEventResult.ignored;
                                  }
                                  final k = event.logicalKey;
                                  if (k == LogicalKeyboardKey.enter ||
                                      k == LogicalKeyboardKey.numpadEnter) {
                                    _handledAmtEnter = true;
                                    WidgetsBinding.instance
                                        .addPostFrameCallback((_) {
                                          _handledAmtEnter = false;
                                        });
                                    _advanceFromAmount();
                                    return KeyEventResult.handled;
                                  }
                                  if (k == LogicalKeyboardKey.arrowUp) {
                                    _dateFocus.requestFocus();
                                    return KeyEventResult.handled;
                                  }
                                  return KeyEventResult.ignored;
                                },
                                child: TextField(
                                  key: const ValueKey(
                                    'receipt_wizard_amount_field',
                                  ),
                                  controller: _amtCtrl,
                                  focusNode: _amtFocus,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  textInputAction: TextInputAction.next,
                                  onChanged: (_) =>
                                      setState(() => _errorText = null),
                                  onSubmitted: (_) {
                                    if (_handledAmtEnter) return;
                                    _advanceFromAmount();
                                  },
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                  ),
                                  decoration: InputDecoration(
                                    labelText:
                                        '3. Amount ₹ (Due ${CurrencyFormatter.format(_selectedBill.balanceDue)})',
                                    isDense: true,
                                    filled: true,
                                    fillColor: _amtFocus.hasFocus
                                        ? const Color(0xFFF6CF7D)
                                        : Colors.white,
                                    border: const OutlineInputBorder(
                                      borderRadius: BorderRadius.all(
                                        Radius.circular(2),
                                      ),
                                    ),
                                    errorText: _errorText,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        PaymentAdjustmentControls(
                          billDue: _selectedBill.balanceDue,
                          enteredAmount:
                              double.tryParse(_amtCtrl.text.trim()) ?? 0.0,
                          discountController: _discountCtrl,
                          excessAsAdvance: _excessAsAdvance,
                          availableOutletAdvance: widget.provider
                              .getAvailableAdvanceForShop(
                                _selectedBill.shopId,
                                firm: _selectedBill.businessName,
                                billingType: _selectedBill.billingType,
                              ),
                          compact: true,
                          onExcessModeChanged: (asAdv) =>
                              setState(() => _excessAsAdvance = asAdv),
                          onChanged: () => setState(() => _errorText = null),
                        ),
                        const SizedBox(height: 10),
                        TallyKeyboardDropdown<PaymentMode>(
                          fieldKey: const ValueKey(
                            'receipt_wizard_mode_dropdown',
                          ),
                          focusNode: _modeFocus,
                          value: _mode,
                          items: modeOptions,
                          labelText: '4. Payment Mode (↑↓ Select • Enter Next)',
                          compactAccountingStyle: true,
                          showPopupOnFocus: true,
                          popupWidth: 320,
                          itemLabel: (m) => m.label,
                          onChanged: (m) => setState(() {
                            _mode = m;
                            _selectedBank = null;
                            _chequeNoError = null;
                          }),
                          onAdvanceFocus: _advanceFromMode,
                          onPreviousFocus: _selectAllAndFocusAmt,
                        ),
                        if (_mode != PaymentMode.cash) ...[
                          const SizedBox(height: 10),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: TallyKeyboardDropdown<String>(
                                  fieldKey: const ValueKey(
                                    'receipt_wizard_firm_dropdown',
                                  ),
                                  focusNode: _firmFocus,
                                  value: _receivingFirm,
                                  items: _firms,
                                  labelText:
                                      '5. Receiving Firm (Purva / Manas)',
                                  compactAccountingStyle: true,
                                  showPopupOnFocus: true,
                                  popupWidth: 280,
                                  itemLabel: (f) => f,
                                  onChanged: (f) => setState(() {
                                    _receivingFirm = f;
                                    final opts = _bankOptionsFor(f, _mode);
                                    _selectedBank = opts.isNotEmpty
                                        ? opts.first
                                        : null;
                                  }),
                                  onAdvanceFocus: () =>
                                      _bankFocus.requestFocus(),
                                  onPreviousFocus: () =>
                                      _modeFocus.requestFocus(),
                                ),
                              ),
                              const SizedBox(width: 10),
                              if (effectiveBank != null)
                                Expanded(
                                  child: TallyKeyboardDropdown<String>(
                                    fieldKey: const ValueKey(
                                      'receipt_wizard_bank_dropdown',
                                    ),
                                    focusNode: _bankFocus,
                                    value: effectiveBank,
                                    items: bankOptions,
                                    labelText: _mode == PaymentMode.cheque
                                        ? '6. Deposit Bank Ledger'
                                        : (_mode == PaymentMode.upi
                                              ? '6. UPI Bank Ledger'
                                              : '6. Bank / NEFT Ledger'),
                                    compactAccountingStyle: true,
                                    showPopupOnFocus: true,
                                    popupWidth: 280,
                                    itemLabel: (b) => b,
                                    onChanged: (b) =>
                                        setState(() => _selectedBank = b),
                                    onAdvanceFocus: () {
                                      if (_mode == PaymentMode.cheque) {
                                        _chequeNoFocus.requestFocus();
                                      } else {
                                        _refFocus.requestFocus();
                                      }
                                    },
                                    onPreviousFocus: () =>
                                        _firmFocus.requestFocus(),
                                  ),
                                ),
                            ],
                          ),
                        ],
                        if (_mode == PaymentMode.upi ||
                            _mode == PaymentMode.netBanking) ...[
                          const SizedBox(height: 10),
                          _tallyTextBox(
                            fieldKey: const ValueKey(
                              'receipt_wizard_ref_field',
                            ),
                            controller: _refCtrl,
                            focusNode: _refFocus,
                            label: '7. UTR / Transaction Ref No (Optional)',
                            hintText: 'Enter UTR / Ref & press Enter',
                            onPreviousFocus: () => _bankFocus.requestFocus(),
                            onSubmittedFocus: _submitAccept,
                          ),
                        ],
                        if (_mode == PaymentMode.cheque) ...[
                          const SizedBox(height: 10),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: _tallyTextBox(
                                  fieldKey: const ValueKey(
                                    'receipt_wizard_cheque_no_field',
                                  ),
                                  controller: _chequeNoCtrl,
                                  focusNode: _chequeNoFocus,
                                  label: '7. Cheque Number *',
                                  errorText: _chequeNoError,
                                  onChanged: (_) =>
                                      setState(() => _chequeNoError = null),
                                  onPreviousFocus: () =>
                                      _bankFocus.requestFocus(),
                                  onSubmittedFocus: () =>
                                      _chequeDateFocus.requestFocus(),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TallyKeyboardDateField(
                                  fieldKey: const ValueKey(
                                    'receipt_wizard_cheque_date_field',
                                  ),
                                  controller: _chequeDateCtrl,
                                  focusNode: _chequeDateFocus,
                                  labelText: '8. Cheque Date (DD/MM/YY)',
                                  hintText: '30/12/26',
                                  allowEmpty: false,
                                  sharpAccountingStyle: true,
                                  pickerInitialDate: _chequeDate,
                                  onDateChanged: (d) {
                                    if (d != null) {
                                      setState(() => _chequeDate = d);
                                    }
                                  },
                                  onPreviousFocus: () =>
                                      _chequeNoFocus.requestFocus(),
                                  onSubmittedFocus: () =>
                                      _chequeBankFocus.requestFocus(),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          _tallyTextBox(
                            fieldKey: const ValueKey(
                              'receipt_wizard_cheque_bank_field',
                            ),
                            controller: _chequeBankCtrl,
                            focusNode: _chequeBankFocus,
                            label: '9. Party Issuing Bank (Optional)',
                            hintText: 'e.g. HDFC / SBI',
                            onPreviousFocus: () =>
                                _chequeDateFocus.requestFocus(),
                            onSubmittedFocus: () => _noteFocus.requestFocus(),
                          ),
                        ],
                        const SizedBox(height: 10),
                        _tallyTextBox(
                          fieldKey: const ValueKey('receipt_wizard_note_field'),
                          controller: _noteCtrl,
                          focusNode: _noteFocus,
                          label: 'Narration (Optional • Enter reviews receipt)',
                          onPreviousFocus: () {
                            if (_mode == PaymentMode.cash) {
                              _modeFocus.requestFocus();
                            } else if (_mode == PaymentMode.cheque) {
                              _chequeBankFocus.requestFocus();
                            } else {
                              _refFocus.requestFocus();
                            }
                          },
                          onSubmittedFocus: _submitAccept,
                        ),
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF0FDF4),
                            border: Border.all(color: const Color(0xFFBBF7D0)),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(
                            _mode == PaymentMode.cash
                                ? 'Ledger: ${_selectedBill.businessName} • Cash Book'
                                : 'Ledger: $_receivingFirm • ${effectiveBank ?? _mode.label}${_receivingFirm != _selectedBill.businessName ? " (Auto Inter-Firm JV -> ${_selectedBill.businessName})" : ""}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF166534),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.end,
                          children: [
                            TextButton(
                              onPressed: _requestClose,
                              child: const Text('Cancel (Esc)'),
                            ),
                            FilledButton.icon(
                              key: const ValueKey('receipt_wizard_accept_btn'),
                              onPressed: _submitAccept,
                              icon: const Icon(Icons.keyboard_return, size: 15),
                              label: const Text('Save Receipt (Ctrl+S)'),
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFF0F766E),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
