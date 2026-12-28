import 'multi_bill_payment_screen.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../models/collection_model.dart';
import '../providers/collection_provider.dart';
import '../utils/currency_formatter.dart';
import '../utils/theme.dart';
import 'record_collection_screen.dart';
import 'send_reminder_dialog.dart';
import '../widgets/fullscreen_image_viewer.dart';
import '../widgets/payment_receipt_dialog.dart';
import '../widgets/edit_invoice_payment_dialog.dart';
import '../widgets/edit_receipt_date_dialog.dart';
import '../widgets/clean_ui.dart';
import '../models/bill_summary.dart';

class CollectionDetailsDialog extends StatelessWidget {
  final CollectionModel collection;

  const CollectionDetailsDialog({super.key, required this.collection});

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

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    var collection = this.collection;
    for (final saved in provider.collections) {
      if (saved.id == collection.id) {
        collection = saved;
        break;
      }
    }
    final billSummary = collection.hasBillAllocations
        ? null
        : provider.getBillSummary(collection.shopId, collection.billNumber);
    final overallPending = collection.hasBillAllocations
        ? collection.isAwaitingClearance || collection.isBounced ||
            collection.billAllocations.any((a) =>
              (provider.getPendingBillById(a.pendingBillId)?.balanceDue ?? a.balanceRemaining) > 0.50)
        : billSummary != null ? billSummary.isPending : collection.isPartial;
    final balanceDue = collection.hasBillAllocations
        ? collection.billAllocations.fold<double>(
            0,
            (s, a) =>
                s +
                (provider.getPendingBillById(a.pendingBillId)?.balanceDue ??
                    a.balanceRemaining),
          )
        : billSummary != null
        ? billSummary.balanceDue
        : collection.balanceAmount;
    final totalBill = billSummary != null
        ? billSummary.billTotal
        : collection.billAmount;
    final totalCollectedOnBill = billSummary != null
        ? billSummary.totalCollected
        : collection.billAppliedCashAmount;

    final modeColor = _getModeColor(collection.paymentMode);
    final timeStr = DateFormat(
      'hh:mm a, dd MMM yyyy',
    ).format(collection.collectedAt);

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 460,
          maxHeight: MediaQuery.sizeOf(context).height * 0.88,
        ),
        child: SingleChildScrollView(
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(18.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Header with Business and close
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.getBusinessLightColor(
                            collection.businessName,
                          ),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: AppTheme.getBusinessBorderColor(
                              collection.businessName,
                            ),
                          ),
                        ),
                        child: Text(
                          collection.businessName,
                          style: TextStyle(
                            color: AppTheme.getBusinessTextColor(
                              collection.businessName,
                            ),
                            fontWeight: FontWeight.w800,
                            fontSize: 12,
                          ),
                        ),
                      )),
                      IconButton(
                        icon: const Icon(Icons.close, size: 20),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Shop Name & Route
                  Text(
                    collection.shopName,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.location_on_outlined,
                            size: 15,
                            color: Colors.blueGrey,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              collection.routeName.isNotEmpty
                                  ? collection.routeName
                                  : 'General Beat',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.blueGrey.shade700,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.access_time,
                            size: 15,
                            color: Colors.blueGrey,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              timeStr,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.blueGrey.shade700,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const Divider(height: 24),

                  // Overall Invoice Status Banner
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: overallPending
                          ? AppTheme.chequeColor.withValues(alpha: 0.08)
                          : AppTheme.cashColor.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: overallPending
                            ? AppTheme.chequeColor.withValues(alpha: 0.3)
                            : AppTheme.cashColor.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Icon(
                                overallPending
                                    ? Icons.pending_outlined
                                    : Icons.check_circle_outline,
                                size: 18,
                                color: overallPending
                                    ? AppTheme.chequeColor
                                    : AppTheme.cashColor,
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  overallPending
                                      ? 'Status: PENDING'
                                      : 'Status: PAID',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                    color: overallPending
                                        ? AppTheme.chequeColor
                                        : AppTheme.cashColor,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            overallPending
                                ? 'Due: ${CurrencyFormatter.format(balanceDue)}'
                                : 'Fully Settled',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                              color: overallPending
                                  ? AppTheme.balanceDueColor
                                  : AppTheme.cashColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Financial Breakdown Card (Bill Amount, Collected, Balance)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.border),
                    ),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Received',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.blueGrey,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  CurrencyFormatter.format(
                                    collection.collectedAmount,
                                  ),
                                  style: TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.w900,
                                    color: modeColor,
                                  ),
                                ),
                              ],
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: modeColor.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: modeColor.withValues(alpha: 0.3),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    collection.paymentMode.icon,
                                    size: 14,
                                    color: modeColor,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    collection.paymentMode.label,
                                    style: TextStyle(
                                      color: modeColor,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const Divider(height: 18),
                        Wrap(
                          spacing: 12,
                          runSpacing: 4,
                          alignment: WrapAlignment.spaceBetween,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text(
                                  'Bill Total: ',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: Colors.blueGrey,
                                  ),
                                ),
                                Text(
                                  CurrencyFormatter.format(totalBill),
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text(
                                  'Collected: ',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: Colors.blueGrey,
                                  ),
                                ),
                                Text(
                                  CurrencyFormatter.format(
                                    totalCollectedOnBill,
                                  ),
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: AppTheme.primary,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  if (collection.isAccountingReceipt) ...[
                    _buildInfoRow('Receiving firm', collection.businessName, Icons.account_balance),
                    _buildInfoRow('On Account', CurrencyFormatter.format(collection.advanceCredited), Icons.account_balance_wallet_outlined),
                    for (final journal in collection.interFirmJournals)
                      _buildInfoRow('Inter-firm entry · ${DateFormat('dd MMM yyyy').format(journal.date)}',
                        '${journal.number}\n${collection.businessName} → ${journal.targetFirm}\n${CurrencyFormatter.format(journal.amount)} · ${journal.narration}', Icons.swap_horiz),
                  ],
                  if (collection.hasBillAllocations || collection.isAccountingReceipt) ...[
                    const Text(
                      'Bill allocations',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    for (final allocation in collection.billAllocations)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(
                          '${allocation.businessName ?? collection.businessName} • ${allocation.billNumber}: ${CurrencyFormatter.format(allocation.amount)} applied • Remaining ${CurrencyFormatter.format(provider.getPendingBillById(allocation.pendingBillId)?.balanceDue ?? allocation.balanceRemaining)}',
                        ),
                      ),
                    if (collection.isAwaitingClearance ||
                        collection.isBounced ||
                        collection.receiptStatus == 'cleared')
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Text(
                          collection.isBounced
                              ? 'Cheque bounced — allocations reversed. Original cheque: ${CurrencyFormatter.format(collection.receivedAmount)}'
                              : collection.isAwaitingClearance
                              ? 'Cheque awaiting clearance — allocations are provisional.'
                              : 'Cheque cleared',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    if (collection.isAwaitingClearance &&
                        (provider.currentUser?.canAccessBillingErp ?? false))
                      Wrap(
                        spacing: 8,
                        children: [
                          FilledButton(
                            onPressed: () =>
                                _updateCheque(context, collection, false),
                            child: const Text('Mark cleared'),
                          ),
                          OutlinedButton(
                            onPressed: () =>
                                _updateCheque(context, collection, true),
                            child: const Text('Cheque bounced'),
                          ),
                        ],
                      ),
                    if (balanceDue > 0.50)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.payments_outlined),
                        label: const Text('Collect remaining bills'),
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => MultiBillPaymentScreen(
                              initialBusiness: collection.businessName,
                              initialShopId: collection.shopId,
                            ),
                          ),
                        ),
                      ),
                    const Divider(),
                  ],

                  // Details Table
                  _buildInfoRow(
                    'Invoice No.',
                    collection.billNumber.isNotEmpty
                        ? collection.billNumber
                        : 'N/A',
                    Icons.receipt_outlined,
                  ),
                  _buildInfoRow(
                    'Bill Date',
                    DateFormat('dd MMM yyyy').format(collection.billDate),
                    Icons.calendar_today_outlined,
                  ),
                  _buildInfoRow(
                    'Collected On',
                    DateFormat(
                      'hh:mm a, dd MMM yyyy',
                    ).format(collection.collectedAt),
                    Icons.event_available_outlined,
                  ),
                  if (collection.chequeNumber != null &&
                      collection.chequeNumber!.isNotEmpty)
                    _buildInfoRow(
                      'Cheque No.',
                      collection.chequeNumber!,
                      Icons.numbers_outlined,
                    ),
                  if (collection.bankName != null &&
                      collection.bankName!.isNotEmpty)
                    _buildInfoRow(
                      'Bank Name',
                      collection.bankName!,
                      Icons.account_balance_outlined,
                    ),
                  if (collection.chequeDate != null)
                    _buildInfoRow(
                      'Cheque Date',
                      DateFormat('dd MMM yyyy').format(collection.chequeDate!),
                      Icons.event_outlined,
                    ),
                  if (collection.referenceNumber != null &&
                      collection.referenceNumber!.isNotEmpty)
                    _buildInfoRow(
                      'Ref / UTR',
                      collection.referenceNumber!,
                      Icons.tag_outlined,
                    ),
                  _buildInfoRow(
                    'Collected By',
                    collection.salesmanName,
                    Icons.person_outline,
                  ),
                  if (collection.discountAmount > 0.005)
                    _buildInfoRow(
                      'Outlet Discount (Dis)',
                      CurrencyFormatter.format(collection.discountAmount),
                      Icons.discount_outlined,
                    ),
                  if (collection.advanceCredited > 0.005)
                    _buildInfoRow(
                      'Advance Credit (Next Bill)',
                      '+${CurrencyFormatter.format(collection.advanceCredited)}',
                      Icons.savings_outlined,
                    ),
                  if (collection.remarks != null &&
                      collection.remarks!.isNotEmpty)
                    _buildInfoRow(
                      'Remarks',
                      collection.remarks!,
                      Icons.notes_outlined,
                    ),
                  if (collection.paymentMode == PaymentMode.cash &&
                      (collection.cashDenominations?.isNotEmpty == true ||
                          collection.cashReturnedDenominations?.isNotEmpty ==
                              true)) ...[
                    const SizedBox(height: 14),
                    _buildCashCounterBreakdown(),
                  ],

                  // Multi-Installment History if more than 1 payment
                  if (billSummary != null &&
                      billSummary.collections.length > 1) ...[
                    const SizedBox(height: 14),
                    const Text(
                      'PAYMENT HISTORY FOR THIS INVOICE',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 11,
                        letterSpacing: 0.8,
                        color: Colors.blueGrey,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.grey.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppTheme.border),
                      ),
                      child: ListView.separated(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: billSummary.collections.length,
                        separatorBuilder: (context, index) =>
                            const Divider(height: 1),
                        itemBuilder: (ctx, idx) {
                          final hist = billSummary.collections[idx];
                          final histTime = DateFormat(
                            'dd MMM, hh:mm a',
                          ).format(hist.collectedAt);
                          final isCurrent = hist.id == collection.id;
                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      hist.paymentMode.icon,
                                      size: 15,
                                      color: _getModeColor(hist.paymentMode),
                                    ),
                                    const SizedBox(width: 8),
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${hist.paymentMode.label} ${isCurrent ? "(This Entry)" : ""}',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: isCurrent
                                                ? FontWeight.bold
                                                : FontWeight.w600,
                                          ),
                                        ),
                                        Text(
                                          histTime,
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: Colors.blueGrey.shade600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                                Text(
                                  CurrencyFormatter.format(
                                    hist.collectedAmount,
                                  ),
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],

                  // Photo preview if available (Clickable & Zoomable)
                  Builder(
                    builder: (ctx) {
                      final docPhotos = collection.allPhotoSources.isNotEmpty
                          ? collection.allPhotoSources
                          : provider.getPhotosForBill(
                              collection.billNumber,
                              businessName: collection.businessName,
                              shopId: collection.shopId,
                              shopName: collection.shopName,
                            );
                      final firstPhoto = docPhotos.isNotEmpty
                          ? docPhotos.first
                          : (collection.photoBase64 ??
                                provider.getPhotoForBill(
                                  collection.billNumber,
                                  businessName: collection.businessName,
                                  shopId: collection.shopId,
                                  shopName: collection.shopName,
                                ));

                      if (firstPhoto == null || firstPhoto.trim().isEmpty) {
                        return const SizedBox.shrink();
                      }

                      final hasMultiple = docPhotos.length > 1;
                      final isUrl =
                          firstPhoto.trim().startsWith('http://') ||
                          firstPhoto.trim().startsWith('https://');

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 16),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text(
                                    'DOCUMENT PROOF (बिल फोटो)',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 11,
                                      letterSpacing: 0.8,
                                      color: Colors.blueGrey,
                                    ),
                                  ),
                                  if (hasMultiple) ...[
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.amber.shade100,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: Colors.amber.shade400,
                                        ),
                                      ),
                                      child: Text(
                                        '${docPhotos.length} Photos',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.amber.shade900,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              InkWell(
                                onTap: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => FullScreenImageViewer(
                                        imagesBase64: docPhotos.isNotEmpty
                                            ? docPhotos
                                            : [firstPhoto],
                                        title:
                                            'Bill Photo - Bill No: ${collection.billNumber}',
                                        subtitle: hasMultiple
                                            ? '${docPhotos.length} Photos Attached • ${collection.shopName}'
                                            : '${collection.shopName} • ${collection.businessName}',
                                      ),
                                    ),
                                  );
                                },
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: const [
                                    Icon(
                                      Icons.fullscreen,
                                      size: 16,
                                      color: AppTheme.primary,
                                    ),
                                    SizedBox(width: 4),
                                    Text(
                                      'Full Screen Zoom',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: AppTheme.primary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          InkWell(
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => FullScreenImageViewer(
                                    imagesBase64: docPhotos.isNotEmpty
                                        ? docPhotos
                                        : [firstPhoto],
                                    title:
                                        'Bill Photo - Bill No: ${collection.billNumber}',
                                    subtitle: hasMultiple
                                        ? '${docPhotos.length} Photos Attached • ${collection.shopName}'
                                        : '${collection.shopName} • ${collection.businessName}',
                                  ),
                                ),
                              );
                            },
                            borderRadius: BorderRadius.circular(8),
                            child: Stack(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    height: 180,
                                    width: double.infinity,
                                    decoration: BoxDecoration(
                                      color: Colors.grey.shade100,
                                      border: Border.all(
                                        color: AppTheme.border,
                                      ),
                                    ),
                                    child: CatalogProductImage(
                                      photoBase64: isUrl ? null : firstPhoto,
                                      photoUrl: isUrl ? firstPhoto : null,
                                      fit: BoxFit.contain,
                                      iconSize: 42,
                                      cacheWidth: 480,
                                    ),
                                  ),
                                ),
                                Positioned(
                                  bottom: 8,
                                  right: 8,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(
                                        alpha: 0.75,
                                      ),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.zoom_in,
                                          size: 14,
                                          color: Colors.white,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          hasMultiple
                                              ? 'Tap to View All ${docPhotos.length} Photos'
                                              : 'Tap to Zoom & Enlarge',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),

                  // Pending Actions: Collect Balance & Send Reminder
                  if (!collection.hasBillAllocations &&
                      overallPending &&
                      balanceDue > 0) ...[
                    const SizedBox(height: 16),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.add_card_outlined, size: 17),
                      label: Text(
                        'Collect Remaining Balance (${CurrencyFormatter.format(balanceDue)})',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => RecordCollectionScreen(
                              initialShopId: collection.shopId,
                              initialBillNumber: collection.billNumber,
                              initialBillTotal: totalBill,
                              initialBalanceDue: balanceDue,
                              initialBusiness: collection.businessName,
                              isFollowUp: true,
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      icon: const Icon(
                        Icons.notifications_active_outlined,
                        size: 16,
                        color: AppTheme.chequeColor,
                      ),
                      label: Text(
                        'Send Payment Reminder (${CurrencyFormatter.format(balanceDue)})',
                        style: const TextStyle(
                          color: AppTheme.chequeColor,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: AppTheme.chequeColor),
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: () {
                        final shop = provider.getShopById(collection.shopId);
                        showDialog(
                          context: context,
                          builder: (ctx) => SendReminderDialog(
                            shopName: collection.shopName,
                            mobileNumber: shop?.mobileNumber ?? '',
                            businessName: collection.businessName,
                            salesmanName: collection.salesmanName,
                            balanceAmount: balanceDue,
                            billNumber: collection.billNumber,
                            billTotal: totalBill,
                          ),
                        );
                      },
                    ),
                  ],

                  const SizedBox(height: 16),

                  // 2-Factor Customer Receipt
                  ElevatedButton.icon(
                    icon: const Icon(Icons.send_rounded, size: 16),
                    label: const Text(
                      'Send Customer Receipt (WhatsApp/SMS)',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0F172A),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onPressed: () {
                      final shop = provider.getShopById(collection.shopId);
                      PaymentReceiptDialog.show(
                        context,
                        customerName: collection.shopName,
                        customerMobile: shop?.mobileNumber ?? '',
                        firmName: collection.businessName,
                        billNo: collection.billNumber,
                        billAllocations: collection.billAllocations,
                        receiptStatus: collection.receiptStatus,
                        billTotal: totalBill,
                        amountCollected: collection.collectedAmount,
                        balanceRemaining: balanceDue,
                        paymentMode: collection.paymentMode,
                        salesmanName: collection.salesmanName,
                        collectionDate: collection.collectedAt,
                      );
                    },
                  ),

                  const SizedBox(height: 10),

                  // Action Buttons
                  if ((provider.currentUser?.canEditRecordedPayments ?? false) &&
                      (collection.hasBillAllocations || collection.isAccountingReceipt)) ...[
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        key: const ValueKey('edit_receipt_payment_date'),
                        icon: const Icon(Icons.edit_calendar_outlined),
                        label: const Text('Edit Payment Date'),
                        onPressed: () async {
                          final saved = await showDialog<bool>(
                            context: context,
                            barrierDismissible: false,
                            builder: (_) => EditReceiptDateDialog(receipt: collection),
                          );
                          if (saved == true && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Payment date updated')),
                            );
                          }
                        },
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  Row(
                    children: [
                      if ((provider.currentUser?.canEditRecordedPayments ??
                              false) &&
                          !collection.hasBillAllocations &&
                          !collection.isAccountingReceipt &&
                          collection.billNumber.trim().isNotEmpty) ...[
                        Expanded(
                          child: OutlinedButton.icon(
                            key: ValueKey(
                              'collection_details_edit_btn_${collection.id}',
                            ),
                            icon: const Icon(
                              Icons.edit_outlined,
                              color: Color(0xFF1D4ED8),
                              size: 17,
                            ),
                            label: const Text(
                              'Edit',
                              style: TextStyle(
                                color: Color(0xFF1D4ED8),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 44),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              side: const BorderSide(color: Color(0xFF93C5FD)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            onPressed: () async {
                              final targetBill =
                                  billSummary ??
                                  BillSummary(
                                    billingType: collection.billingType,
                                    billNumber: collection.billNumber,
                                    shopId: collection.shopId,
                                    shopName: collection.shopName,
                                    routeId: collection.routeId,
                                    routeName: collection.routeName,
                                    businessName: collection.businessName,
                                    billTotal: totalBill,
                                    totalCollected: totalCollectedOnBill,
                                    discountAmount: collection.discountAmount,
                                    collections: [collection],
                                    lastPaymentDate: collection.collectedAt,
                                  );
                              final saved = await EditInvoicePaymentDialog.show(
                                context,
                                targetBill,
                              );
                              if (saved == true && context.mounted) {
                                Navigator.pop(context);
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(
                            Icons.delete_outline,
                            color: AppTheme.balanceDueColor,
                            size: 18,
                          ),
                          label: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'Delete Entry',
                              style: TextStyle(color: AppTheme.balanceDueColor),
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            side: const BorderSide(color: AppTheme.border),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          onPressed: () async {
                            final confirm = await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Text('Delete Record?'),
                                content: Text(collection.hasInterFirmJournals
                                  ? 'Delete this receipt and its linked inter-firm entries? All affected bill allocations will be reversed. This cannot be undone.'
                                  : 'This cannot be undone.'),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(ctx, false),
                                    child: const Text('Cancel'),
                                  ),
                                  ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppTheme.balanceDueColor,
                                    ),
                                    onPressed: () => Navigator.pop(ctx, true),
                                    child: const Text('Delete'),
                                  ),
                                ],
                              ),
                            );
                            if (confirm == true && context.mounted) {
                              await context
                                  .read<CollectionProvider>()
                                  .deleteCollection(collection.id);
                              if (context.mounted) Navigator.pop(context);
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primary,
                            minimumSize: const Size(0, 44),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          onPressed: () => Navigator.pop(context),
                          child: const Text(
                            'Close',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _updateCheque(
    BuildContext context,
    CollectionModel receipt,
    bool bounced,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          bounced ? 'Mark cheque bounced?' : 'Confirm cheque clearance?',
        ),
        content: Text(
          bounced
              ? 'This restores the allocated amount to every bill and keeps the cheque in receipt history.'
              : 'Confirm that this cheque has cleared your bank.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await context.read<CollectionProvider>().updateAllocatedChequeStatus(
        receipt.id,
        bounced: bounced,
      );
    } catch (e) {
      if (context.mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Widget _buildCashCounterBreakdown() {
    final counts = (collection.cashDenominations ?? const {}).entries.toList()
      ..sort((a, b) => b.key.compareTo(a.key));
    final returnedCounts =
        (collection.cashReturnedDenominations ?? const {}).entries.toList()
          ..sort((a, b) => b.key.compareTo(a.key));
    final hasReturn = returnedCounts.isNotEmpty;

    return Container(
      key: const ValueKey('collection_cash_counter_details'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        border: Border.all(color: AppTheme.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.price_check_outlined,
                color: Color(0xFF15803D),
                size: 18,
              ),
              const SizedBox(width: 7),
              const Expanded(
                child: Text(
                  'CASH COUNTER',
                  style: TextStyle(
                    color: Color(0xFF334155),
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
              Text(
                CurrencyFormatter.format(
                  collection.cashCountedTotal.toDouble(),
                ),
                style: const TextStyle(
                  color: Color(0xFF15803D),
                  fontSize: 13,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
          const Divider(height: 18),
          for (final entry in counts)
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${entry.value} × ${CurrencyFormatter.format(entry.key.toDouble())}',
                    style: const TextStyle(
                      color: Color(0xFF475569),
                      fontSize: 12,
                    ),
                  ),
                  Text(
                    CurrencyFormatter.format(
                      (entry.key * entry.value).toDouble(),
                    ),
                    style: const TextStyle(
                      color: Color(0xFF0F172A),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          if (hasReturn) ...[
            const Divider(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Cash given (received)',
                  style: TextStyle(
                    color: Color(0xFF334155),
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  CurrencyFormatter.format(
                    collection.cashReceivedTotal.toDouble(),
                  ),
                  style: const TextStyle(
                    color: Color(0xFF0F172A),
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'RETURN / CHANGE GIVEN (-)',
              style: TextStyle(
                color: Color(0xFFB45309),
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.4,
              ),
            ),
            const SizedBox(height: 4),
            for (final entry in returnedCounts)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '${entry.value} × ${CurrencyFormatter.format(entry.key.toDouble())}',
                      style: const TextStyle(
                        color: Color(0xFF92400E),
                        fontSize: 12,
                      ),
                    ),
                    Text(
                      '-${CurrencyFormatter.format((entry.key * entry.value).toDouble())}',
                      style: const TextStyle(
                        color: Color(0xFFB45309),
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
          ],
          const Divider(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                hasReturn ? 'Net cash received' : 'Cash received',
                style: const TextStyle(
                  color: Color(0xFF334155),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                CurrencyFormatter.format(collection.collectedAmount),
                style: const TextStyle(
                  color: Color(0xFF0F172A),
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInfoRow(String label, String value, IconData icon) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 17, color: Colors.blueGrey.shade600),
          const SizedBox(width: 8),
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: TextStyle(fontSize: 13, color: Colors.blueGrey.shade700),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Color(0xFF0F172A),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
