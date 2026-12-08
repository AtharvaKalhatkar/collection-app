import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/collection_model.dart';
import '../models/pending_bill_model.dart';
import '../models/route_model.dart';
import '../models/shop_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../utils/currency_formatter.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/theme.dart';
import 'payment_receipt_dialog.dart';
import 'split_payment_sheet.dart';
import 'tally_voucher_widgets.dart';

/// Dedicated ERP F6 Receipt Collection workspace in Billing ERP:
/// Select any Pending / Partial bill on the left -> record single or mixed split
/// payments (e.g., Cash ₹3,000 + Online/UPI ₹5,000 leaving ₹2,000 Pending) ->
/// review live Cash/Online breakdown & recorded receipts register on the right.
class ErpReceiptCollectionPanel extends StatefulWidget {
  final ValueNotifier<String?>? modeTriggerNotifier;

  const ErpReceiptCollectionPanel({
    super.key,
    this.modeTriggerNotifier,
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
    widget.modeTriggerNotifier?.addListener(_onModeTrigger);
    if (widget.modeTriggerNotifier?.value != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onModeTrigger();
      });
    }
  }

  @override
  void didUpdateWidget(covariant ErpReceiptCollectionPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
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
    } else if (mode == 'new') {
      setState(() => _registerOnly = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openKeyboardReceiptWizard();
      });
    }
  }

  @override
  void dispose() {
    widget.modeTriggerNotifier?.removeListener(_onModeTrigger);
    _queueFocus.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _openKeyboardReceiptWizard([PendingBillModel? initialBill]) async {
    final provider = context.read<CollectionProvider>();
    final auth = context.read<AuthProvider>();
    final pendingBills = provider.allPendingBills
        .where((b) =>
            !provider.isBillAwaitingDelivery(b) &&
            !b.isPaid &&
            b.balanceDue > 0.50)
        .toList();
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
      initialRouteId: _routeFilter,
      initialBill: initialBill,
    );
    if (!mounted || res == null) return;
    setState(() => _saving = true);
    try {
      await provider.recordSplitCollectionForPendingBill(
        pendingBill: res.bill,
        splits: [
          (
            mode: res.mode,
            amount: res.amount,
            bankName: null,
            chequeNumber: null,
            referenceNumber: res.reference.isEmpty ? null : res.reference,
          ),
        ],
        collectionDate: _receiptDate,
        collectorName: auth.currentUser?.plainName ?? 'Office Staff',
      );
      if (!mounted) return;
      final remAfter =
          (res.bill.balanceDue - res.amount) > 0 ? (res.bill.balanceDue - res.amount) : 0.0;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF15803D),
          content: Text(
            'Saved ${CurrencyFormatter.format(res.amount)} (${res.mode.label}) for #${res.bill.billNumber} • Balance Due: ${CurrencyFormatter.format(remAfter)}',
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
          balanceRemaining: remAfter,
          paymentMode: res.mode,
          salesmanName: auth.currentUser?.plainName ?? 'Office Staff',
          collectionDate: _receiptDate,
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

    // Pending & Partial collection bills across firms/routes (excluding undelivered dispatch queue)
    final pendingQueue = provider.allPendingBills.where((b) {
      if (provider.isBillAwaitingDelivery(b)) return false;
      if (b.isPaid || b.balanceDue <= 0.50) return false;
      if (_firmFilter != 'ALL' && b.businessName != _firmFilter) return false;
      if (_routeFilter != 'ALL' && b.routeId != _routeFilter) return false;
      if (_searchQuery.trim().isNotEmpty) {
        final q = _searchQuery.trim().toLowerCase();
        final shopEn = provider.formatBillingDisplay(b.shopName).toLowerCase();
        if (!MarathiSearchHelper.matches(b.shopName, q) &&
            !shopEn.contains(q) &&
            !b.billNumber.toLowerCase().contains(q) &&
            !b.routeName.toLowerCase().contains(q) &&
            !MarathiSearchHelper.matches(b.routeName, q)) {
          return false;
        }
      }
      return true;
    }).toList()
      ..sort((a, b) => b.invoiceDate.compareTo(a.invoiceDate));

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
    final receipts = provider.collections.where((c) {
      if (!_allDatesReceipts && !_isSameDay(c.collectedAt, _receiptDate)) {
        return false;
      }
      if (_firmFilter != 'ALL' && c.businessName != _firmFilter) return false;
      if (_routeFilter != 'ALL') {
        final effectiveRoute =
            c.routeId.isNotEmpty ? c.routeId : (shopRouteMap[c.shopId] ?? '');
        if (effectiveRoute != _routeFilter) return false;
      }
      if (_searchQuery.trim().isNotEmpty) {
        final q = _searchQuery.trim().toLowerCase();
        final shopEn = provider.formatBillingDisplay(c.shopName).toLowerCase();
        if (!MarathiSearchHelper.matches(c.shopName, q) &&
            !shopEn.contains(q) &&
            !c.billNumber.toLowerCase().contains(q)) {
          return false;
        }
      }
      return true;
    }).toList()
      ..sort((a, b) => b.collectedAt.compareTo(a.collectedAt));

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
                    Wrap(
                      spacing: 6,
                      children: [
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
                        initialValue: _routeFilter == 'ALL' ||
                                provider.allRoutes
                                    .any((r) => r.id == _routeFilter)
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
                        SegmentedButton<bool>(
                          segments: const [
                            ButtonSegment<bool>(
                              value: false,
                              icon: Icon(Icons.payments_outlined, size: 14),
                              label: Text(
                                'New Receipt',
                                style: TextStyle(fontSize: 11.5),
                              ),
                            ),
                            ButtonSegment<bool>(
                              value: true,
                              icon: Icon(Icons.list_alt_rounded, size: 14),
                              label: Text(
                                'Register',
                                style: TextStyle(fontSize: 11.5),
                              ),
                            ),
                          ],
                          selected: {_registerOnly},
                          onSelectionChanged: (s) =>
                              setState(() => _registerOnly = s.first),
                        ),
                        FilledButton.icon(
                          key: const ValueKey('erp_receipt_keyboard_wizard_btn'),
                          onPressed: () => _openKeyboardReceiptWizard(selectedBill),
                          icon: const Icon(Icons.keyboard_return, size: 14),
                          label: const Text(
                            'Quick Entry (Enter)',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF0F766E),
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 7,
                            ),
                          ),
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
                      (currentIdx < 0 ? 0 : currentIdx + 1) % pendingQueue.length;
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
                  _openKeyboardReceiptWizard(selectedBill ?? pendingQueue.first);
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
                        final shopEn = provider.formatBillingDisplay(b.shopName);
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
                                  crossAxisAlignment: CrossAxisAlignment.start,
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
                      style: TextStyle(color: Color(0xFF64748B), fontSize: 12.5),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: receipts.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (_, idx) {
                      final c = receipts[idx];
                      return Container(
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
                                    '${c.paymentMode.label} • By ${c.salesmanName} • ${DateFormat("dd MMM hh:mm a").format(c.collectedAt)}',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: Color(0xFF64748B),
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
                                  customerName: provider.formatBillingDisplay(c.shopName),
                                  customerMobile: shop?.mobileNumber ?? '',
                                  firmName: c.businessName,
                                  billNo: c.billNumber,
                                  billTotal: c.billAmount,
                                  amountCollected: c.collectedAmount,
                                  balanceRemaining:
                                      summary?.balanceDue ?? (c.balanceRemaining ?? 0.0),
                                  paymentMode: c.paymentMode,
                                  salesmanName: c.salesmanName,
                                  collectionDate: c.collectedAt,
                                );
                              },
                            ),
                          ],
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
                      key: ValueKey('erp_rc_form_${selectedBill.id}_${selectedBill.collectedAmount}'),
                      billTotal: selectedBill.totalAmount,
                      balanceDue: selectedBill.balanceDue,
                      firmName: selectedBill.businessName,
                      allowZeroCredit: false,
                      prefillFullCash: false,
                      submitLabel: 'Update & Save Receipt',
                      onSubmit: (res) async {
                        final currentBill = selectedBill;
                        final shop = provider.getShopById(currentBill.shopId);
                        final remAfter =
                            (currentBill.balanceDue - res.totalPaid) > 0
                                ? (currentBill.balanceDue - res.totalPaid)
                                : 0.0;
                        setState(() => _saving = true);
                        try {
                          await provider.recordSplitCollectionForPendingBill(
                            pendingBill: currentBill,
                            splits: res.legs,
                            collectionDate: _receiptDate,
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
                        style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                      ),
                    ),
                  )
                else
                  for (final c in receipts.take(40))
                    Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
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
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                  ),
                                ),
                                Text(
                                  '${c.paymentMode.label}${c.bankName != null ? " (${c.bankName})" : ""} • By ${c.salesmanName} • ${DateFormat("dd MMM hh:mm a").format(c.collectedAt)}',
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                CurrencyFormatter.format(c.collectedAmount),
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
                                customerName:
                                    provider.formatBillingDisplay(c.shopName),
                                customerMobile: shop?.mobileNumber ?? '',
                                firmName: c.businessName,
                                billNo: c.billNumber,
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
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _metricBadge(
    String title,
    String value,
    Color fg,
    Color bg,
  ) {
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
  final String reference;
  final bool printAfterSave;

  const _ReceiptWizardResult({
    required this.bill,
    required this.mode,
    required this.amount,
    required this.reference,
    required this.printAfterSave,
  });
}

/// Tally/Marg keyboard-driven Receipt Voucher wizard:
/// Route -> Outlet -> Pending Bill -> Mode -> Amount -> Save / Save & Print.
class _TallyReceiptVoucherDialog extends StatefulWidget {
  final CollectionProvider provider;
  final List<PendingBillModel> pendingBills;
  final String initialRouteId;
  final PendingBillModel? initialBill;

  const _TallyReceiptVoucherDialog({
    required this.provider,
    required this.pendingBills,
    required this.initialRouteId,
    this.initialBill,
  });

  static Future<_ReceiptWizardResult?> show(
    BuildContext context, {
    required CollectionProvider provider,
    required List<PendingBillModel> pendingBills,
    String initialRouteId = 'ALL',
    PendingBillModel? initialBill,
  }) {
    return showDialog<_ReceiptWizardResult>(
      context: context,
      barrierDismissible: true,
      builder: (_) => _TallyReceiptVoucherDialog(
        provider: provider,
        pendingBills: pendingBills,
        initialRouteId: initialRouteId,
        initialBill: initialBill,
      ),
    );
  }

  @override
  State<_TallyReceiptVoucherDialog> createState() =>
      _TallyReceiptVoucherDialogState();
}

class _TallyReceiptVoucherDialogState extends State<_TallyReceiptVoucherDialog> {
  final FocusNode _routeFocus = FocusNode();
  final FocusNode _shopFocus = FocusNode();
  final FocusNode _billFocus = FocusNode();
  final FocusNode _modeFocus = FocusNode();
  final FocusNode _amtFocus = FocusNode();
  final TextEditingController _shopCtrl = TextEditingController();
  final TextEditingController _amtCtrl = TextEditingController();
  final TextEditingController _refCtrl = TextEditingController();

  late String _routeId;
  ShopModel? _selectedShop;
  late PendingBillModel _selectedBill;
  PaymentMode _mode = PaymentMode.cash;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _selectedBill = widget.initialBill ?? widget.pendingBills.first;
    _routeId = widget.initialBill?.routeId.isNotEmpty == true
        ? widget.initialBill!.routeId
        : widget.initialRouteId;
    _selectedShop = widget.provider.getShopById(_selectedBill.shopId);
    _shopCtrl.text = widget.provider.formatBillingDisplay(
      _selectedShop?.name ?? _selectedBill.shopName,
    );
    _amtCtrl.text = _selectedBill.balanceDue.toStringAsFixed(0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _routeFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _routeFocus.dispose();
    _shopFocus.dispose();
    _billFocus.dispose();
    _modeFocus.dispose();
    _amtFocus.dispose();
    _shopCtrl.dispose();
    _amtCtrl.dispose();
    _refCtrl.dispose();
    super.dispose();
  }

  List<PendingBillModel> _billsForSelection() {
    return widget.pendingBills.where((b) {
      if (_routeId != 'ALL' && b.routeId != _routeId) return false;
      if (_selectedShop != null && b.shopId != _selectedShop!.id) return false;
      return true;
    }).toList();
  }

  List<ShopModel> _outletsForRoute(String query) {
    final ids = widget.pendingBills
        .where((b) => _routeId == 'ALL' || b.routeId == _routeId)
        .map((b) => b.shopId)
        .toSet();
    final list = <ShopModel>[];
    for (final s in widget.provider.allShops) {
      if (!ids.contains(s.id)) continue;
      if (query.trim().isNotEmpty) {
        final q = query.trim().toLowerCase();
        final en = widget.provider.formatBillingDisplay(s.name).toLowerCase();
        if (!en.contains(q) && !MarathiSearchHelper.matches(s.name, q)) {
          continue;
        }
      }
      list.add(s);
    }
    return list;
  }

  void _syncBillSelection() {
    final candidate = _billsForSelection();
    if (candidate.isNotEmpty && !candidate.any((b) => b.id == _selectedBill.id)) {
      _selectedBill = candidate.first;
      _amtCtrl.text = _selectedBill.balanceDue.toStringAsFixed(0);
    }
  }

  Future<void> _submitAccept() async {
    final amt = double.tryParse(_amtCtrl.text.trim()) ?? 0.0;
    if (amt <= 0) {
      setState(() => _errorText = 'Enter valid receipt amount (> 0).');
      _amtFocus.requestFocus();
      return;
    }
    if (amt > _selectedBill.balanceDue + 0.50) {
      setState(() => _errorText = 'Amount exceeds due ₹${_selectedBill.balanceDue.toStringAsFixed(2)}.');
      _amtFocus.requestFocus();
      return;
    }
    final action = await TallyAcceptVoucherDialog.show(
      context,
      title: 'Accept Receipt Voucher?',
      message:
          '${widget.provider.formatBillingDisplay(_selectedBill.shopName)} • #${_selectedBill.billNumber}\nReceive ${CurrencyFormatter.format(amt)} via ${_mode.label}?',
    );
    if (!mounted || action == null || action == 'cancel') {
      _amtFocus.requestFocus();
      return;
    }
    Navigator.of(context).pop(
      _ReceiptWizardResult(
        bill: _selectedBill,
        mode: _mode,
        amount: amt,
        reference: _refCtrl.text.trim(),
        printAfterSave: action == 'save_print' || action == 'preview',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final routeChoices = <RouteModel>[
      RouteModel(
        id: 'ALL',
        name: 'All Routes',
        description: '',
        createdAt: DateTime.now(),
      ),
      ...widget.provider.allRoutes,
    ];
    final currentRoute = routeChoices.firstWhere(
      (r) => r.id == _routeId,
      orElse: () => routeChoices.first,
    );
    final candidateBills = _billsForSelection();
    final safeBills =
        candidateBills.isEmpty ? widget.pendingBills : candidateBills;
    if (!safeBills.any((b) => b.id == _selectedBill.id)) {
      _selectedBill = safeBills.first;
    }
    const modeOptions = [
      PaymentMode.cash,
      PaymentMode.upi,
      PaymentMode.netBanking,
      PaymentMode.cheque,
    ];

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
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
                      'F6 RECEIPT ENTRY',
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
                      'Enter navigates Route -> Outlet -> Bill -> Save',
                      style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TallyKeyboardDropdown<RouteModel>(
                fieldKey: const ValueKey('receipt_wizard_route_dropdown'),
                focusNode: _routeFocus,
                value: currentRoute,
                items: routeChoices,
                labelText: 'Route / Beat',
                compactAccountingStyle: true,
                showPopupOnFocus: true,
                itemLabel: (r) =>
                    r.id == 'ALL' ? 'All Routes' : widget.provider.formatBillingDisplay(r.name),
                onChanged: (r) {
                  setState(() {
                    _routeId = r.id;
                    _selectedShop = null;
                    _shopCtrl.clear();
                    _syncBillSelection();
                  });
                },
                onAdvanceFocus: () => _shopFocus.requestFocus(),
              ),
              const SizedBox(height: 10),
              TallyAutoDropdownAutocomplete<ShopModel>(
                fieldKey: const ValueKey('receipt_wizard_outlet_autocomplete'),
                controller: _shopCtrl,
                focusNode: _shopFocus,
                labelText: 'Party / Outlet (Type & Enter)',
                dropdownWidth: 440,
                sharpAccountingStyle: true,
                optionsBuilder: _outletsForRoute,
                displayStringForOption: (s) =>
                    widget.provider.formatBillingDisplay(s.name),
                onSelected: (shop) {
                  setState(() {
                    _selectedShop = shop;
                    _syncBillSelection();
                  });
                },
                onAdvanceFocus: () => _billFocus.requestFocus(),
                onPreviousFocus: () => _routeFocus.requestFocus(),
                itemBuilder: (_, s, _) => Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  child: Text(
                    widget.provider.formatBillingDisplay(s.name),
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TallyKeyboardDropdown<PendingBillModel>(
                fieldKey: const ValueKey('receipt_wizard_bill_dropdown'),
                focusNode: _billFocus,
                value: _selectedBill,
                items: safeBills,
                labelText: 'Pending Bill (#No • Due)',
                compactAccountingStyle: true,
                showPopupOnFocus: true,
                popupWidth: 440,
                itemLabel: (b) =>
                    '#${b.billNumber} • ${widget.provider.formatBillingDisplay(b.shopName)} • Due ${CurrencyFormatter.format(b.balanceDue)}',
                onChanged: (b) {
                  setState(() {
                    _selectedBill = b;
                    _amtCtrl.text = b.balanceDue.toStringAsFixed(0);
                  });
                },
                onAdvanceFocus: () => _modeFocus.requestFocus(),
                onPreviousFocus: () => _shopFocus.requestFocus(),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TallyKeyboardDropdown<PaymentMode>(
                      fieldKey: const ValueKey('receipt_wizard_mode_dropdown'),
                      focusNode: _modeFocus,
                      value: _mode,
                      items: modeOptions,
                      labelText: 'Payment Mode',
                      compactAccountingStyle: true,
                      itemLabel: (m) => m.label,
                      onChanged: (m) => setState(() => _mode = m),
                      onAdvanceFocus: () {
                        _amtFocus.requestFocus();
                        _amtCtrl.selection = TextSelection(
                          baseOffset: 0,
                          extentOffset: _amtCtrl.text.length,
                        );
                      },
                      onPreviousFocus: () => _billFocus.requestFocus(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('receipt_wizard_amount_field'),
                      controller: _amtCtrl,
                      focusNode: _amtFocus,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      onSubmitted: (_) => _submitAccept(),
                      decoration: InputDecoration(
                        labelText: 'Amount ₹ (Due ${CurrencyFormatter.format(_selectedBill.balanceDue)})',
                        isDense: true,
                        border: const OutlineInputBorder(),
                        errorText: _errorText,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel (Esc)'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: const ValueKey('receipt_wizard_accept_btn'),
                    onPressed: _submitAccept,
                    icon: const Icon(Icons.keyboard_return, size: 15),
                    label: const Text('Accept (Enter)'),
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
