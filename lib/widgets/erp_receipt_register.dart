import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/collection_model.dart';
import '../utils/currency_formatter.dart';
import 'tally_transfer_badge.dart';

/// Selection is controlled by the parent so filters cannot send hidden receipts.
class ErpReceiptRegister extends StatelessWidget {
  /// UI-only view: a linked settlement is selectable in its destination firm,
  /// but must never become another cash/bank receipt in accounting reports.
  static CollectionModel? viewForFirm(CollectionModel receipt, String? firm) {
    final actual = receipt.forBusiness(firm);
    if (actual != null) return actual;
    if (!receipt.isAccountingReceipt || firm == null) return null;
    final journals = receipt.interFirmJournals
        .where((j) => j.targetFirm == firm)
        .toList();
    if (journals.isEmpty) return null;
    final ids = journals.map((j) => j.id).toSet();
    final allocations = receipt.billAllocations
        .where((a) => a.businessName == firm && ids.contains(a.journalId))
        .toList();
    return receipt.copyWith(
      businessName: firm,
      billNumber: allocations.isEmpty
          ? journals.map((j) => j.number).join(', ')
          : allocations.map((a) => a.billNumber).join(', '),
      collectedAmount: journals.fold<double>(0, (sum, j) => sum + j.amount),
      billAmount: allocations.fold<double>(0, (sum, a) => sum + a.billAmount),
      discountAmount: allocations.fold<double>(
        0,
        (sum, a) => sum + a.discountAmount,
      ),
      advanceCredited: 0,
      billAllocations: allocations,
      clearCashDenominations: true,
      clearCashReturnedDenominations: true,
    );
  }

  static bool isLinkedView(CollectionModel view, CollectionModel original) =>
      original.isAccountingReceipt &&
      view.businessName != original.businessName;

  final List<CollectionModel> receipts;
  final Map<String, CollectionModel> receiptOriginals;
  final Set<String> selectedIds;
  final bool canSelect;
  final bool busy;
  final String Function(String) displayName;
  final void Function(Set<String>) onSelectionChanged;
  final VoidCallback onSend;
  final void Function(CollectionModel) onOpen;
  final void Function(CollectionModel) onPrint;
  final VoidCallback onAllDates;
  const ErpReceiptRegister({
    super.key,
    required this.receipts,
    this.receiptOriginals = const {},
    required this.selectedIds,
    required this.canSelect,
    required this.busy,
    required this.displayName,
    required this.onSelectionChanged,
    required this.onSend,
    required this.onOpen,
    required this.onPrint,
    required this.onAllDates,
  });

  @override
  Widget build(BuildContext context) {
    final visibleIds = receipts.map((r) => r.id).toSet();
    final selected = selectedIds.intersection(visibleIds);
    final amount = receipts
        .where((r) => selected.contains(r.id))
        .fold<double>(0, (sum, r) => sum + r.collectedAmount);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFDCE4EE)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'Recorded receipts · ${receipts.length}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
                ),
                if (canSelect) ...[
                  Text(
                    '${selected.length} selected · ${CurrencyFormatter.format(amount)}',
                    style: const TextStyle(color: Color(0xFF475569)),
                  ),
                  if (selected.isNotEmpty)
                    TextButton(
                      onPressed: busy ? null : () => onSelectionChanged({}),
                      child: const Text('Clear selection'),
                    ),
                  FilledButton.icon(
                    key: const ValueKey('erp_send_receipts_tally'),
                    onPressed: busy || selected.isEmpty ? null : onSend,
                    icon: const Icon(Icons.sync_alt, size: 17),
                    label: Text('Send selected to Tally (${selected.length})'),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF284F81),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: receipts.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.receipt_long_outlined,
                            size: 36,
                            color: Color(0xFF94A3B8),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'No receipts for these filters',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Choose another date or view all dates.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Color(0xFF64748B)),
                          ),
                          TextButton(
                            onPressed: onAllDates,
                            child: const Text('View all dates'),
                          ),
                        ],
                      ),
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 900;
                      Widget selectAll() => SizedBox(
                        width: 46,
                        child: Checkbox(
                          key: const ValueKey('receipt_register_select_all'),
                          tristate: true,
                          value: selected.isEmpty
                              ? false
                              : selected.length == visibleIds.length
                              ? true
                              : null,
                          onChanged: !canSelect || busy
                              ? null
                              : (_) => onSelectionChanged(
                                  selected.length == visibleIds.length
                                      ? {}
                                      : visibleIds,
                                ),
                        ),
                      );
                      return Column(
                        children: [
                          Container(
                            color: const Color(0xFFF3F6FA),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Row(
                              children: [
                                if (canSelect) selectAll(),
                                if (wide) ...[
                                  _cell('Date / time', 2, header: true),
                                  _cell('Outlet / bill', 5, header: true),
                                  _cell('Payment', 2, header: true),
                                  _cell('Collected by', 2, header: true),
                                  _cell('Amount', 2, header: true, right: true),
                                  const SizedBox(width: 84),
                                ] else
                                  const Expanded(
                                    child: Text(
                                      'Select receipts to review and send',
                                      style: TextStyle(
                                        color: Color(0xFF475569),
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: ListView.builder(
                              itemCount: receipts.length,
                              itemBuilder: (context, index) {
                                final r = receipts[index];
                                final original = receiptOriginals[r.id] ?? r;
                                final linked = isLinkedView(r, original);
                                final details = linked ? original : r;
                                final checked = selected.contains(r.id);
                                return Material(
                                  color: checked
                                      ? const Color(0xFFEFF6FF)
                                      : index.isEven
                                      ? Colors.white
                                      : const Color(0xFFFAFBFD),
                                  child: InkWell(
                                    key: ValueKey(
                                      'receipt_register_row_${r.id}',
                                    ),
                                    onTap: () => onOpen(details),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 8,
                                      ),
                                      decoration: const BoxDecoration(
                                        border: Border(
                                          bottom: BorderSide(
                                            color: Color(0xFFEDF1F5),
                                          ),
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          if (canSelect)
                                            SizedBox(
                                              width: 46,
                                              child: Checkbox(
                                                key: ValueKey(
                                                  'receipt_register_select_${r.id}',
                                                ),
                                                value: checked,
                                                onChanged: busy
                                                    ? null
                                                    : (v) => onSelectionChanged(
                                                        {...selected}
                                                          ..removeWhere(
                                                            (id) => id == r.id,
                                                          )
                                                          ..addAll(
                                                            v == true
                                                                ? [r.id]
                                                                : [],
                                                          ),
                                                      ),
                                              ),
                                            ),
                                          if (wide) ...[
                                            _cell(
                                              DateFormat(
                                                'dd MMM yyyy\nhh:mm a',
                                              ).format(r.collectedAt),
                                              2,
                                            ),
                                            Expanded(
                                              flex: 5,
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 8,
                                                    ),
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      '${displayName(r.shopName)}\n${r.billNumber} · ${r.businessName}',
                                                      maxLines: 2,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        fontSize: 12,
                                                        color: Color(
                                                          0xFF1E293B,
                                                        ),
                                                      ),
                                                    ),
                                                    TallyTransferBadge.receipt(
                                                      receiptOriginals[r.id] ??
                                                          r,
                                                    ),
                                                    if (linked)
                                                      _linkedLabel(original),
                                                  ],
                                                ),
                                              ),
                                            ),
                                            _cell(
                                              linked
                                                  ? 'Linked settlement'
                                                  : r.paymentMode.label,
                                              2,
                                            ),
                                            _cell(
                                              r.salesmanName.isEmpty
                                                  ? '—'
                                                  : r.salesmanName,
                                              2,
                                            ),
                                            _cell(
                                              CurrencyFormatter.format(
                                                r.collectedAmount,
                                              ),
                                              2,
                                              right: true,
                                            ),
                                          ] else
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    displayName(r.shopName),
                                                    style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                  Text(
                                                    r.billNumber,
                                                    style: const TextStyle(
                                                      color: Color(0xFF64748B),
                                                      fontSize: 12,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 4),
                                                  Text(
                                                    '${DateFormat('dd MMM').format(r.collectedAt)} · ${r.paymentMode.label} · ${CurrencyFormatter.format(r.collectedAmount)}',
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                    ),
                                                  ),
                                                  TallyTransferBadge.receipt(
                                                    receiptOriginals[r.id] ?? r,
                                                  ),
                                                  if (linked)
                                                    _linkedLabel(original),
                                                ],
                                              ),
                                            ),
                                          if (wide)
                                            IconButton(
                                              tooltip: 'View receipt',
                                              onPressed: () => onOpen(details),
                                              icon: const Icon(
                                                Icons.open_in_new,
                                                size: 17,
                                              ),
                                            ),
                                          IconButton(
                                            tooltip: 'Print / share receipt',
                                            onPressed: () => onPrint(details),
                                            icon: const Icon(
                                              Icons.print_outlined,
                                              size: 17,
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
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _linkedLabel(CollectionModel original) => Text(
    'Received by ${displayName(original.businessName)} · linked settlement',
    style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
  );

  Widget _cell(
    String text,
    int flex, {
    bool header = false,
    bool right = false,
  }) => Expanded(
    flex: flex,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Text(
        text,
        textAlign: right ? TextAlign.right : TextAlign.left,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: header ? 11 : 12,
          fontWeight: header || right ? FontWeight.w600 : FontWeight.w400,
          color: header ? const Color(0xFF64748B) : const Color(0xFF1E293B),
        ),
      ),
    ),
  );
}
