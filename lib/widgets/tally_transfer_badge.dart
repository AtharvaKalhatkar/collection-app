import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/collection_model.dart';
import '../models/erp_billing_models.dart';
import '../services/tally_receipt_sync_service.dart';
import '../services/tally_transfer_status_service.dart';

/// Colour is paired with an explicit label; selection and paid status remain
/// visually distinct from confirmation that a voucher reached Tally.
class TallyTransferBadge extends StatelessWidget {
  final SalesBillModel? bill;
  final PurchaseBillModel? purchaseBill;
  final CollectionModel? receipt;
  const TallyTransferBadge.sales(SalesBillModel value, {super.key})
    : bill = value,
      purchaseBill = null,
      receipt = null;
  const TallyTransferBadge.purchase(PurchaseBillModel value, {super.key})
    : purchaseBill = value,
      bill = null,
      receipt = null;
  const TallyTransferBadge.receipt(CollectionModel value, {super.key})
    : receipt = value,
      purchaseBill = null,
      bill = null;

  List<TallyTransferState> _states(TallyTransferSnapshot snapshot) {
    final purchase = purchaseBill;
    if (purchase != null) {
      return [
        snapshot.lookup(
          receipt: false,
          purchase: true,
          firm: purchase.firm,
          id: purchase.id,
          fingerprint: TallyTransferStatusService.purchaseFingerprint(purchase),
        ),
      ];
    }
    final sales = bill;
    if (sales != null) {
      if (sales.status.toLowerCase() == 'cancelled') {
        return const [
          TallyTransferState(
            'changed',
            detail: 'This ERP invoice is cancelled. Check its status in Tally.',
          ),
        ];
      }
      return [
        snapshot.lookup(
          receipt: false,
          firm: sales.firm,
          id: sales.id,
          fingerprint: TallyTransferStatusService.salesFingerprint(sales),
        ),
      ];
    }
    try {
      final original = receipt!;
      final fingerprint = TallyTransferStatusService.receiptFingerprint(
        original,
      );
      final drafts = TallyReceiptSyncService.drafts(original);
      if (drafts.isEmpty) return const [TallyTransferState('review')];
      return [
        for (final draft in drafts)
          snapshot.lookup(
            receipt: true,
            firm: draft.voucher.firm,
            id: draft.id,
            fingerprint: fingerprint,
          ),
      ];
    } catch (_) {
      return const [TallyTransferState('review')];
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: TallyTransferStatusService.revision,
    builder: (context, revision, _) => FutureBuilder<TallyTransferSnapshot>(
      key: ValueKey(revision),
      future: TallyTransferStatusService.snapshot(),
      builder: (context, result) {
        if (!result.hasData) return const SizedBox.shrink();
        final states = _states(result.data!);
        final sent = states.where((s) => s.confirmed).length;
        final allSent = sent == states.length;
        final failed = states.any((s) => s.status == 'failed');
        final uncertain = states.any(
          (s) => {
            'sending',
            'uncertain',
            'verification_failed',
            'review',
          }.contains(s.status),
        );
        final changed = states.any((s) => s.status == 'changed');
        final missing = states.any((s) => s.status == 'missing');
        final attention = states.any(
          (s) => !{'not_sent', 'ready'}.contains(s.status),
        );
        final label = allSent
            ? (states.any((s) => s.status == 'existing')
                  ? 'Already in Tally'
                  : 'Sent to Tally')
            : sent > 0
            ? 'Partly sent to Tally ($sent/${states.length})'
            : failed
            ? 'Tally transfer failed'
            : changed
            ? 'Changed · check Tally'
            : missing
            ? 'Not in Tally · resend'
            : uncertain || attention
            ? 'Check Tally status'
            : 'Not sent to Tally';
        final color = allSent
            ? const Color(0xFF15803D)
            : failed
            ? const Color(0xFFB91C1C)
            : sent > 0 || attention
            ? const Color(0xFFB45309)
            : const Color(0xFF64748B);
        final icon = allSent
            ? Icons.check_circle
            : failed
            ? Icons.error_outline
            : sent > 0 || attention
            ? Icons.info_outline
            : Icons.schedule;
        final details = states
            .map(
              (s) => [
                if (s.company.isNotEmpty) s.company,
                if (s.at != null)
                  'Last recorded: ${DateFormat('dd MMM yyyy, hh:mm a').format(s.at!.toLocal())}',
                if (s.detail.isNotEmpty) s.detail,
              ].join('\n'),
            )
            .where((s) => s.isNotEmpty)
            .toSet()
            .join('\n\n');
        return Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Tooltip(
            message:
                '$label${details.isEmpty ? '' : '\n$details'}\nStatus from this device’s transfer log. Sending checks Tally again.',
            child: Container(
              key: ValueKey(
                'tally_transfer_${bill?.id ?? purchaseBill?.id ?? receipt!.id}',
              ),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.09),
                border: Border.all(color: color.withValues(alpha: 0.25)),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: color, size: 13),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      label,
                      style: TextStyle(
                        color: color,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}
