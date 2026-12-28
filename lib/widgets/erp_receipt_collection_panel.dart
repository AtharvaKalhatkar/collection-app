import '../screens/multi_bill_payment_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/collection_model.dart';
import '../models/pending_bill_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/theme.dart';
import '../screens/collection_details_dialog.dart';
import 'cash_counter_card.dart';
import 'erp_receipt_statement_dialog.dart';
import 'payment_adjustment_controls.dart';
import 'payment_receipt_dialog.dart';
import 'split_payment_sheet.dart';
import 'tally_voucher_widgets.dart';
import 'erp_accounting_panel.dart';
import 'tally_receipt_sync_dialog.dart';

/// Dedicated ERP F6 Receipt Collection workspace in Billing ERP:
/// Select any Pending / Partial bill on the left -> record single or mixed split
/// payments (e.g., Cash ₹3,000 + Online/UPI ₹5,000 leaving ₹2,000 Pending) ->
/// review live Cash/Online breakdown & recorded receipts register on the right.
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
  DateTime _receiptDate = DateTime.now();
  bool _allDatesReceipts = false;
  String? _selectedPendingBillId;
  bool _saving = false;
  bool _registerOnly = false;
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
    setState(() => _selectedPendingBillId = null);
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

  Future<void> _openTallyReceipts() async {
    final provider = context.read<CollectionProvider>();
    final auth = context.read<AuthProvider>();
    if (auth.currentUser?.canAccessTally != true) return;
    final search = MarathiSearchHelper.prepareQuery(_searchQuery);
    // Keep original receipts: projecting to a firm would lose the paired
    // journals and can incorrectly duplicate a cross-firm bank receipt.
    final source = provider.collections.where((c) {
      if (!_allDatesReceipts && !_isSameDay(c.collectedAt, _receiptDate) &&
          !c.interFirmJournals.any((j) => _isSameDay(j.date, _receiptDate)) &&
          !(c.chequeClearedAt != null && _isSameDay(c.chequeClearedAt!, _receiptDate))) return false;
      if (_routeFilter != 'ALL' && c.routeId != _routeFilter) return false;
      return search.matchesFields([c.shopName, c.billNumber, c.routeName,
        provider.englishNameOverrideFor(c.shopName), c.referenceNumber ?? '', c.bankName ?? '']);
    }).toList()..sort((a, b) => a.collectedAt.compareTo(b.collectedAt));
    await TallyReceiptSyncDialog.show(context, receipts: source,
      firm: widget.firmNotifier?.value ?? (_firmFilter == 'ALL' ? OrderCatalogService.purva : _firmFilter),
      currentReceipt: (id) => provider.collections.where((c) => c.id == id).firstOrNull,
      canSend: () => auth.currentUser?.canAccessTally == true && !provider.restorePaused);
  }

  Future<void> _openKeyboardReceiptWizard([
    PendingBillModel? initialBill,
  ]) async {
    final provider = context.read<CollectionProvider>();
    final auth = context.read<AuthProvider>();
    final activeFirm = widget.firmNotifier?.value;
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
    final res = await _TallyReceiptVoucherDialog.show(
      context,
      provider: provider,
      pendingBills: pendingBills,
      initialDate: _receiptDate,
      initialBill: initialBill,
    );
    if (!mounted || res == null) return;
    setState(() => _saving = true);
    try {
      await provider.recordSplitCollectionForPendingBill(
        pendingBill: res.bill,
        splits:
            res.payment?.legs ??
            [
              (
                mode: res.mode,
                amount: res.amount,
                bankName: null,
                chequeNumber: null,
                referenceNumber: res.reference.isEmpty ? null : res.reference,
              ),
            ],
        collectionDate: res.receiptDate,
        discountAmount: res.payment?.discountAmount ?? res.discountAmount,
        advanceCredited: res.payment?.advanceCredited ?? res.advanceCredited,
        chequeDate: res.payment?.chequeDate,
        chequePhotoBase64: res.payment?.chequePhotoBase64,
        remarks: res.payment?.note,
        cashDenominations: res.payment?.cashDenominations,
        cashReturnedDenominations: res.payment?.cashReturnedDenominations,
        collectorName: auth.currentUser?.plainName ?? 'Office Staff',
      );
      if (!mounted) return;
      final discApplied = res.payment?.discountAmount ?? res.discountAmount;
      final advAdded = res.payment?.advanceCredited ?? res.advanceCredited;
      final appliedToBill = (res.amount - advAdded) + discApplied;
      final remAfter = (res.bill.balanceDue - appliedToBill) > 0
          ? (res.bill.balanceDue - appliedToBill)
          : 0.0;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF15803D),
          content: Text(
            'Saved ${CurrencyFormatter.format(res.amount)} (${res.mode.label}) for #${res.bill.billNumber} on ${TallyDateParser.formatDisplay(res.receiptDate)} • Balance Due: ${CurrencyFormatter.format(remAfter)}',
          ),
        ),
      );
      if (res.printAfterSave) {
        final shop = provider.getShopById(res.bill.shopId);
        await PaymentReceiptDialog.show(
          context,
          customerName: provider.formatBillingDisplay(res.bill.shopName),
          customerMobile: shop?.mobileNumber ?? '',
          firmName: res.bill.businessName,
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
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final auth = context.watch<AuthProvider>();
    final search = MarathiSearchHelper.prepareQuery(_searchQuery);

    // Pending & Partial collection bills across routes (strictly scoped by active firm)
    final activeFirm = widget.firmNotifier?.value;
    final pendingQueue = provider.allPendingBills.where((b) {
      if (provider.isBillAwaitingDelivery(b)) return false;
      if (b.isPaid || b.balanceDue <= 0.50) return false;
      if (activeFirm != null) {
        if (b.businessName != activeFirm) return false;
      } else if (_firmFilter != 'ALL' && b.businessName != _firmFilter) {
        return false;
      }
      if (_routeFilter != 'ALL' && b.routeId != _routeFilter) return false;
      if (!search.matchesFields([b.shopName, b.billNumber, b.routeName,
          provider.englishNameOverrideFor(b.shopName)])) return false;
      return true;
    }).toList()..sort((a, b) => b.invoiceDate.compareTo(a.invoiceDate));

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
    final receipts = provider.collections.forBusiness(activeFirm ?? _firmFilter).where((c) {
      if (!_allDatesReceipts && !_isSameDay(c.collectedAt, _receiptDate)) {
        return false;
      }
      if (activeFirm != null) {
        if (c.businessName != activeFirm) return false;
      } else if (_firmFilter != 'ALL' && c.businessName != _firmFilter) {
        return false;
      }
      if (_routeFilter != 'ALL') {
        final effectiveRoute = c.routeId.isNotEmpty
            ? c.routeId
            : (shopRouteMap[c.shopId] ?? '');
        if (effectiveRoute != _routeFilter) return false;
      }
      if (!search.matchesFields([c.shopName, c.billNumber, c.routeName,
          provider.englishNameOverrideFor(c.shopName),
          c.referenceNumber ?? '', c.chequeNumber ?? '', c.bankName ?? ''])) return false;
      return true;
    }).toList()..sort((a, b) => b.collectedAt.compareTo(a.collectedAt));

    final totalPendingDue = pendingQueue.fold<double>(
      0.0,
      (s, b) => s + b.balanceDue,
    );
    final cashTotal = receipts
        .where((c) => c.paymentMode == PaymentMode.cash)
        .fold<double>(0.0, (s, c) => s + c.collectedAmount);
    final onlineTotal = receipts
        .where(
          (c) =>
              c.paymentMode == PaymentMode.upi ||
              c.paymentMode == PaymentMode.netBanking,
        )
        .fold<double>(0.0, (s, c) => s + c.collectedAmount);
    final chequeTotal = receipts
        .where((c) => c.paymentMode == PaymentMode.cheque)
        .fold<double>(0.0, (s, c) => s + c.collectedAmount);

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top Filter & KPI Strip
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 230,
                      child: TextField(
                        controller: _searchCtrl,
                        decoration: const InputDecoration(
                          hintText: 'Search party / bill #...',
                          prefixIcon: Icon(Icons.search, size: 18),
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (v) => setState(() => _searchQuery = v),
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
                                      style: const TextStyle(fontSize: 11.5),
                                    ),
                                    selected: _firmFilter == f.$1,
                                    visualDensity: VisualDensity.compact,
                                    onSelected: (_) =>
                                        setState(() => _firmFilter = f.$1),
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
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.chevron_left, size: 19),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => setState(() {
                            _allDatesReceipts = false;
                            _receiptDate = _receiptDate.subtract(
                              const Duration(days: 1),
                            );
                          }),
                        ),
                        InkWell(
                          onTap: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _receiptDate,
                              firstDate: DateTime(2020),
                              lastDate: DateTime(2035),
                            );
                            if (picked != null) {
                              setState(() {
                                _allDatesReceipts = false;
                                _receiptDate = picked;
                              });
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: _allDatesReceipts
                                  ? const Color(0xFFF1F5F9)
                                  : const Color(0xFFEFF6FF),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: const Color(0xFFBFDBFE),
                              ),
                            ),
                            child: Text(
                              _allDatesReceipts
                                  ? 'All Receipts'
                                  : 'Receipt Date: ${DateFormat("dd MMM").format(_receiptDate)}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.chevron_right, size: 19),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => setState(() {
                            _allDatesReceipts = false;
                            _receiptDate = _receiptDate.add(
                              const Duration(days: 1),
                            );
                          }),
                        ),
                        FilterChip(
                          label: const Text(
                            'All',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          selected: _allDatesReceipts,
                          visualDensity: VisualDensity.compact,
                          onSelected: (v) =>
                              setState(() => _allDatesReceipts = v),
                        ),
                      ],
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.icon(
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
                                ),
                              ),
                            ),
                      icon: const Icon(Icons.playlist_add_check, size: 18),
                      label: const Text('Multiple bills'),
                    ),
                    FilledButton.icon(
                      key: const ValueKey('erp_receipt_new_btn'),
                      onPressed: () {
                        setState(() => _registerOnly = false);
                        _openKeyboardReceiptWizard(selectedBill);
                      },
                      icon: const Icon(Icons.payments_outlined, size: 14),
                      label: const Text(
                        'New Receipt',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF0F766E),
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 7,
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('erp_accounting_btn'),
                      onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => Scaffold(appBar: AppBar(title: const Text('Accounting & Reports')),
                          body: ErpAccountingPanel(firmNotifier: widget.firmNotifier)))),
                      icon: const Icon(Icons.menu_book, size: 16),
                      label: const Text('Accounting & Reports'),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('erp_receipt_register_toggle_btn'),
                      onPressed: () =>
                          setState(() => _registerOnly = !_registerOnly),
                      icon: const Icon(Icons.list_alt_rounded, size: 14),
                      label: Text(
                        _registerOnly
                            ? 'Split Entry View'
                            : 'Register (${receipts.length})',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: _registerOnly
                            ? const Color(0xFFEFF6FF)
                            : Colors.white,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('erp_receipt_statement_btn'),
                      onPressed: _openStatementDialog,
                      icon: const Icon(
                        Icons.summarize_outlined,
                        size: 14,
                        color: Color(0xFFB45309),
                      ),
                      label: const Text(
                        'Statement',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFFB45309),
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: const Color(0xFFFFFBEB),
                        side: const BorderSide(color: Color(0xFFF59E0B)),
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                      ),
                    ),
                    if (auth.currentUser?.canAccessTally == true)
                      OutlinedButton.icon(
                        key: const ValueKey('erp_send_receipts_tally'),
                        onPressed: _saving || provider.restorePaused ? null : _openTallyReceipts,
                        icon: const Icon(Icons.sync_alt, size: 16),
                        label: const Text('Send Receipts to Tally'),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _metricBadge(
                      'Pending Queue (${pendingQueue.length})',
                      CurrencyFormatter.format(totalPendingDue),
                      const Color(0xFFD97706),
                      const Color(0xFFFEF3C7),
                    ),
                    _metricBadge(
                      'Cash Recv',
                      CurrencyFormatter.format(cashTotal),
                      const Color(0xFF15803D),
                      const Color(0xFFDCFCE7),
                    ),
                    _metricBadge(
                      'Online / UPI',
                      CurrencyFormatter.format(onlineTotal),
                      const Color(0xFF0369A1),
                      const Color(0xFFE0F2FE),
                    ),
                    _metricBadge(
                      'Cheque Recv',
                      CurrencyFormatter.format(chequeTotal),
                      const Color(0xFF7C3AED),
                      const Color(0xFFF3E8FF),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          // Split Master-Detail Body (or Register-only full list)
          Expanded(
            child: _registerOnly
                ? _buildRegisterOnlyPane(provider, receipts)
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final isWide = constraints.maxWidth >= 860;
                      final pendingPane = _buildPendingBillsPane(
                        provider,
                        pendingQueue,
                        selectedBill,
                      );
                      final entryAndRegisterPane = _buildEntryAndRegisterPane(
                        context,
                        provider,
                        auth,
                        selectedBill,
                        receipts,
                      );
                      if (isWide) {
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(flex: 5, child: pendingPane),
                            const SizedBox(width: 12),
                            Expanded(flex: 6, child: entryAndRegisterPane),
                          ],
                        );
                      }
                      return Column(
                        children: [
                          Expanded(child: pendingPane),
                          const SizedBox(height: 10),
                          Expanded(child: entryAndRegisterPane),
                        ],
                      );
                    },
                  ),
          ),
        ],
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
                    'Pending / Partial Bills (${pendingQueue.length})',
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
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: const BoxDecoration(
              color: Color(0xFF1E3A8A),
              borderRadius: BorderRadius.vertical(top: Radius.circular(11)),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.list_alt_rounded,
                  color: Color(0xFFFACC15),
                  size: 16,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Receipt Register (${receipts.length})',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => setState(() => _registerOnly = false),
                  icon: const Icon(
                    Icons.add_rounded,
                    size: 15,
                    color: Colors.white,
                  ),
                  label: const Text(
                    'New Receipt',
                    style: TextStyle(color: Colors.white, fontSize: 11.5),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: receipts.isEmpty
                ? const Center(
                    child: Text(
                      'No receipts recorded for this filter.',
                      style: TextStyle(
                        color: Color(0xFF64748B),
                        fontSize: 12.5,
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: receipts.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (_, idx) {
                      final c = receipts[idx];
                      final notesSummary = c.paymentMode == PaymentMode.cash
                          ? formatCashDenominationsSummary(
                              c.cashDenominations,
                              returnedDenominations:
                                  c.cashReturnedDenominations,
                            )
                          : '';
                      return InkWell(
                        onTap: () {
                          showDialog(
                            context: context,
                            builder: (_) =>
                                CollectionDetailsDialog(collection: c),
                          );
                        },
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${provider.formatBillingDisplay(c.shopName)} • #${c.billNumber}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 12.5,
                                      ),
                                    ),
                                    Text(
                                      '${c.paymentMode.label}${c.chequeNumber != null ? " • Chq ${c.chequeNumber}" : ""}${c.chequeDate != null ? " • ${DateFormat("dd MMM yyyy").format(c.chequeDate!)}" : ""} • By ${c.salesmanName} • ${DateFormat("dd MMM hh:mm a").format(c.collectedAt)}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: Color(0xFF64748B),
                                      ),
                                    ),
                                    if (notesSummary.isNotEmpty)
                                      Text(
                                        notesSummary,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF15803D),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              Text(
                                CurrencyFormatter.format(c.collectedAmount),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 13.5,
                                  color: Color(0xFF15803D),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Print / Share Receipt',
                                icon: const Icon(
                                  Icons.print_outlined,
                                  size: 17,
                                  color: Color(0xFF0F766E),
                                ),
                                onPressed: () {
                                  final shop = provider.getShopById(c.shopId);
                                  final summary = provider.getBillSummary(
                                    c.shopId,
                                    c.billNumber,
                                  );
                                  PaymentReceiptDialog.show(
                                    context,
                                    customerName: provider.formatBillingDisplay(
                                      c.shopName,
                                    ),
                                    customerMobile: shop?.mobileNumber ?? '',
                                    firmName: c.businessName,
                                    billNo: c.billNumber,
                                    billAllocations: c.billAllocations,
                                    receiptStatus: c.receiptStatus,
                                    billTotal: c.billAmount,
                                    amountCollected: c.collectedAmount,
                                    balanceRemaining:
                                        summary?.balanceDue ??
                                        (c.balanceRemaining ?? 0.0),
                                    paymentMode: c.paymentMode,
                                    salesmanName: c.salesmanName,
                                    collectionDate: c.collectedAt,
                                  );
                                },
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
    );
  }

  Widget _buildEntryAndRegisterPane(
    BuildContext context,
    CollectionProvider provider,
    AuthProvider auth,
    PendingBillModel? selectedBill,
    List<CollectionModel> receipts,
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
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: const BoxDecoration(
              color: Color(0xFF0F766E),
              borderRadius: BorderRadius.vertical(top: Radius.circular(11)),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFACC15),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text(
                    'F6 : RECEIPT',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    selectedBill == null
                        ? 'Select a Pending Bill to Receive Payment'
                        : '${provider.formatBillingDisplay(selectedBill.shopName)} • #${selectedBill.billNumber} (Due ${CurrencyFormatter.format(selectedBill.balanceDue)})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 12.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                if (selectedBill != null) ...[
                  if (_saving)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(20),
                        child: CircularProgressIndicator(),
                      ),
                    )
                  else
                    SplitPaymentEntryForm(
                      key: ValueKey(
                        'erp_rc_form_${selectedBill.id}_${selectedBill.collectedAmount}',
                      ),
                      billTotal: selectedBill.totalAmount,
                      balanceDue: selectedBill.balanceDue,
                      firmName: selectedBill.businessName,
                      availableOutletAdvance: provider.getAvailableAdvanceForShop(
                        selectedBill.shopId,
                        firm: selectedBill.businessName,
                        billingType: selectedBill.billingType,
                      ),
                      allowZeroCredit: false,
                      prefillFullCash: false,
                      showCashCounterOnCash: true,
                      submitLabel: 'Update & Save Receipt',
                      onSubmit: (res) async {
                        final currentBill = selectedBill;
                        final shop = provider.getShopById(currentBill.shopId);
                        final settled =
                            (res.totalPaid - res.advanceCredited) +
                            res.discountAmount;
                        final remAfter = (currentBill.balanceDue - settled) > 0
                            ? (currentBill.balanceDue - settled)
                            : 0.0;
                        setState(() => _saving = true);
                        try {
                          await provider.recordSplitCollectionForPendingBill(
                            pendingBill: currentBill,
                            splits: res.legs,
                            collectionDate: _receiptDate,
                            discountAmount: res.discountAmount,
                            advanceCredited: res.advanceCredited,
                            chequeDate: res.chequeDate,
                            chequePhotoBase64: res.chequePhotoBase64,
                            cashDenominations: res.cashDenominations,
                            cashReturnedDenominations:
                                res.cashReturnedDenominations,
                            remarks: res.note,
                            collectorName:
                                auth.currentUser?.plainName ?? 'Office Staff',
                          );
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              backgroundColor: const Color(0xFF15803D),
                              content: Text(
                                'Saved ${CurrencyFormatter.format(res.totalPaid)} (${res.breakdownSummary}) for #${currentBill.billNumber} • Balance Due: ${CurrencyFormatter.format(remAfter)}',
                              ),
                            ),
                          );
                        } finally {
                          if (mounted) setState(() => _saving = false);
                        }
                        if (shop != null && context.mounted) {
                          // Receipt already persisted cleanly; optional WhatsApp preview stays available in Recent Receipts below!
                        }
                      },
                    ),
                  const Divider(height: 24),
                ],
                Text(
                  'Receipts Recorded (${receipts.length})',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 8),
                if (receipts.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Center(
                      child: Text(
                        'No receipts recorded for this filter.',
                        style: TextStyle(
                          color: Color(0xFF64748B),
                          fontSize: 12,
                        ),
                      ),
                    ),
                  )
                else
                  for (final c in receipts.take(40))
                    Builder(
                      builder: (_) {
                        final notesSummary = c.paymentMode == PaymentMode.cash
                            ? formatCashDenominationsSummary(
                                c.cashDenominations,
                                returnedDenominations:
                                    c.cashReturnedDenominations,
                              )
                            : '';
                        return InkWell(
                          onTap: () {
                            showDialog(
                              context: context,
                              builder: (_) =>
                                  CollectionDetailsDialog(collection: c),
                            );
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: const Color(0xFFE2E8F0),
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
                                        '${provider.formatBillingDisplay(c.shopName)} • #${c.billNumber}',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 12,
                                        ),
                                      ),
                                      Text(
                                        '${c.paymentMode.label}${c.bankName != null ? " (${c.bankName})" : ""}${c.chequeNumber != null ? " • Chq ${c.chequeNumber}" : ""}${c.chequeDate != null ? " • ${DateFormat("dd MMM yyyy").format(c.chequeDate!)}" : ""} • By ${c.salesmanName} • ${DateFormat("dd MMM hh:mm a").format(c.collectedAt)}',
                                        style: const TextStyle(
                                          fontSize: 10.5,
                                          color: Color(0xFF64748B),
                                        ),
                                      ),
                                      if (notesSummary.isNotEmpty)
                                        Text(
                                          notesSummary,
                                          style: const TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF15803D),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      CurrencyFormatter.format(
                                        c.collectedAmount,
                                      ),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w900,
                                        fontSize: 13,
                                        color: Color(0xFF15803D),
                                      ),
                                    ),
                                    Builder(
                                      builder: (_) {
                                        final summary = provider.getBillSummary(
                                          c.shopId,
                                          c.billNumber,
                                        );
                                        final liveBal = summary != null
                                            ? summary.balanceDue
                                            : (c.balanceRemaining ?? 0.0);
                                        if (liveBal <= 0.5) {
                                          return const SizedBox.shrink();
                                        }
                                        return Text(
                                          'Due: ${CurrencyFormatter.format(liveBal)}',
                                          style: const TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFFD97706),
                                          ),
                                        );
                                      },
                                    ),
                                  ],
                                ),
                                IconButton(
                                  tooltip: 'Share Receipt',
                                  icon: const Icon(
                                    Icons.share_outlined,
                                    size: 17,
                                    color: Color(0xFF0F766E),
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () {
                                    final shop = provider.getShopById(c.shopId);
                                    final summary = provider.getBillSummary(
                                      c.shopId,
                                      c.billNumber,
                                    );
                                    final liveBal = summary != null
                                        ? summary.balanceDue
                                        : (c.balanceRemaining ?? 0.0);
                                    PaymentReceiptDialog.show(
                                      context,
                                      customerName: provider
                                          .formatBillingDisplay(c.shopName),
                                      customerMobile: shop?.mobileNumber ?? '',
                                      firmName: c.businessName,
                                      billNo: c.billNumber,
                                      billAllocations: c.billAllocations,
                                      receiptStatus: c.receiptStatus,
                                      billTotal: c.billAmount,
                                      amountCollected: c.collectedAmount,
                                      balanceRemaining: liveBal,
                                      paymentMode: c.paymentMode,
                                      salesmanName: c.salesmanName,
                                      collectionDate: c.collectedAt,
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
              ],
            ),
          ),
        ],
      ),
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
  final double amount;
  final DateTime receiptDate;
  final String reference;
  final bool printAfterSave;
  final SplitPaymentResult? payment;
  final double discountAmount;
  final double advanceCredited;

  const _ReceiptWizardResult({
    required this.bill,
    required this.mode,
    required this.amount,
    required this.receiptDate,
    required this.reference,
    required this.printAfterSave,
    this.payment,
    this.discountAmount = 0.0,
    this.advanceCredited = 0.0,
  });
}

/// Tally/Marg keyboard-driven Receipt Voucher dialog:
/// Bill No or Store (Type & Enter) -> Receipt Date -> Amount (Default Balance Due) -> Payment Mode (Enter) -> Save / Save & Print.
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

  final TextEditingController _billSearchCtrl = TextEditingController();
  final TextEditingController _dateCtrl = TextEditingController();
  final TextEditingController _amtCtrl = TextEditingController();
  final TextEditingController _discountCtrl = TextEditingController();
  bool _excessAsAdvance = true;

  late PendingBillModel _selectedBill;
  late DateTime _receiptDate;
  PaymentMode _mode = PaymentMode.cash;
  String? _errorText;
  bool _handledAmtEnter = false;

  @override
  void initState() {
    super.initState();
    _selectedBill = widget.initialBill ?? widget.pendingBills.first;
    _receiptDate = widget.initialDate;
    _dateCtrl.text = TallyDateParser.formatDisplay(_receiptDate);
    if (widget.initialBill != null) {
      _billSearchCtrl.text =
          '#${_selectedBill.billNumber} • ${widget.provider.formatBillingDisplay(_selectedBill.shopName)}';
    }
    _amtCtrl.text = _formatEditableAmount(_selectedBill.balanceDue);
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
    _billSearchFocus.dispose();
    _dateFocus.dispose();
    _amtFocus.dispose();
    _modeFocus.dispose();
    _billSearchCtrl.dispose();
    _dateCtrl.dispose();
    _amtCtrl.dispose();
    _discountCtrl.dispose();
    super.dispose();
  }

  List<PendingBillModel> _matchingBills(String query) {
    final search = MarathiSearchHelper.prepareQuery(query);
    if (search.isEmpty) return widget.pendingBills.take(40).toList();
    return widget.pendingBills
        .where((b) => search.matchesFields([b.billNumber, b.shopName, b.routeName,
            widget.provider.englishNameOverrideFor(b.shopName)]))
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

  Future<void> _submitAccept() async {
    var amt = double.tryParse(_amtCtrl.text.trim()) ?? 0.0;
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
    SplitPaymentResult? payment;
    if (_mode == PaymentMode.cheque || _mode == PaymentMode.cash) {
      payment = await SplitPaymentBottomSheet.show(
        context,
        bill: _selectedBill,
        shopDisplayName: widget.provider.formatBillingDisplay(
          _selectedBill.shopName,
        ),
        title: _mode == PaymentMode.cash
            ? 'Cash Counter & Receipt'
            : 'Cheque Receipt',
        prefillFullCash: false,
        initialAmount: amt,
        initialMode: _mode,
        showCashCounter: true,
        availableOutletAdvance: widget.provider.getAvailableAdvanceForShop(
          _selectedBill.shopId,
          firm: _selectedBill.businessName,
          billingType: _selectedBill.billingType,
        ),
        submitLabel: 'Review Receipt',
      );
      if (!mounted || payment == null) return;
      amt = payment.totalPaid;
    }
    final action = await TallyAcceptVoucherDialog.show(
      context,
      title: 'Accept Receipt Voucher?',
      message:
          '${widget.provider.formatBillingDisplay(_selectedBill.shopName)} • #${_selectedBill.billNumber}\nDate: ${TallyDateParser.formatDisplay(_receiptDate)}\nReceive ${CurrencyFormatter.format(amt)} via ${_mode.label}?',
    );
    if (!mounted || action == null || action == 'cancel') {
      _modeFocus.requestFocus();
      return;
    }
    Navigator.of(context).pop(
      _ReceiptWizardResult(
        bill: _selectedBill,
        mode: payment?.primaryMode ?? _mode,
        amount: amt,
        receiptDate: _receiptDate,
        reference: '',
        printAfterSave: action == 'save_print' || action == 'preview',
        payment: payment,
        discountAmount: payment?.discountAmount ?? adj.discount,
        advanceCredited: payment?.advanceCredited ?? adj.advanceCredited,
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

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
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
                      'F6 NEW RECEIPT',
                      style: TextStyle(
                        color: Color(0xFFFACC15),
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Bill No / Store -> Date -> Amount -> Mode -> Save (Enter)',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TallyAutoDropdownAutocomplete<PendingBillModel>(
                fieldKey: const ValueKey('receipt_wizard_bill_search'),
                controller: _billSearchCtrl,
                focusNode: _billSearchFocus,
                labelText: '1. Enter Bill No or Select Store (Type & Enter)',
                hintText: 'Type Bill # or Store Name...',
                dropdownWidth: 460,
                sharpAccountingStyle: true,
                optionsBuilder: _matchingBills,
                displayStringForOption: (b) =>
                    '#${b.billNumber} • ${widget.provider.formatBillingDisplay(b.shopName)}',
                onSelected: (bill) {
                  setState(() {
                    _selectedBill = bill;
                    _amtCtrl.text = _formatEditableAmount(bill.balanceDue);
                    _discountCtrl.clear();
                    _excessAsAdvance = true;
                    _errorText = null;
                  });
                },
                onAdvanceFocus: () => _dateFocus.requestFocus(),
                itemBuilder: (_, b, _) {
                  final shopEn = widget.provider.formatBillingDisplay(
                    b.shopName,
                  );
                  final routeEn = widget.provider.formatBillingDisplay(
                    b.routeName,
                  );
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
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
                      fieldKey: const ValueKey('receipt_wizard_date_field'),
                      controller: _dateCtrl,
                      focusNode: _dateFocus,
                      labelText: '2. Receipt Date (e.g. 01/5/26)',
                      hintText: '01/05/26',
                      allowEmpty: false,
                      sharpAccountingStyle: true,
                      pickerInitialDate: _receiptDate,
                      onDateChanged: (d) {
                        if (d != null) setState(() => _receiptDate = d);
                      },
                      onPreviousFocus: () => _billSearchFocus.requestFocus(),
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
                          WidgetsBinding.instance.addPostFrameCallback((_) {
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
                        key: const ValueKey('receipt_wizard_amount_field'),
                        controller: _amtCtrl,
                        focusNode: _amtFocus,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        textInputAction: TextInputAction.next,
                        onChanged: (_) => setState(() => _errorText = null),
                        onSubmitted: (_) {
                          if (_handledAmtEnter) return;
                          _advanceFromAmount();
                        },
                        style: const TextStyle(
                          fontSize: 12.5,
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
                          border: const OutlineInputBorder(),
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
                enteredAmount: double.tryParse(_amtCtrl.text.trim()) ?? 0.0,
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
                fieldKey: const ValueKey('receipt_wizard_mode_dropdown'),
                focusNode: _modeFocus,
                value: _mode,
                items: modeOptions,
                labelText: '4. Payment Mode (↑↓ Select • Enter Save)',
                compactAccountingStyle: true,
                showPopupOnFocus: true,
                popupWidth: 320,
                itemLabel: (m) => m.label,
                onChanged: (m) => setState(() => _mode = m),
                onAdvanceFocus: _submitAccept,
                onPreviousFocus: _selectAllAndFocusAmt,
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel (Esc)'),
                  ),
                  FilledButton.icon(
                    key: const ValueKey('receipt_wizard_accept_btn'),
                    onPressed: _submitAccept,
                    icon: const Icon(Icons.keyboard_return, size: 15),
                    label: const Text('Save Receipt (Enter)'),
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
    );
  }
}
