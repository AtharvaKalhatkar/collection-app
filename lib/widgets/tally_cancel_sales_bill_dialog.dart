import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'tally_creation_chrome.dart';

class TallyCancelSalesBillDialog extends StatelessWidget {
  final String billNumber;
  final String outletName;
  final int stockUnits;
  final String consequenceNote;

  const TallyCancelSalesBillDialog({
    super.key,
    required this.billNumber,
    required this.outletName,
    required this.stockUnits,
    required this.consequenceNote,
  });

  static Future<bool?> show(
    BuildContext context, {
    required String billNumber,
    required String outletName,
    required int stockUnits,
    required String consequenceNote,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (_) => TallyCancelSalesBillDialog(
        billNumber: billNumber,
        outletName: outletName,
        stockUnits: stockUnits,
        consequenceNote: consequenceNote,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      key: const ValueKey('tally_cancel_sales_bill_dialog'),
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Focus(
          autofocus: true,
          onKeyEvent: (_, event) {
            if (event is! KeyDownEvent) return KeyEventResult.ignored;
            if (event.logicalKey == LogicalKeyboardKey.escape) {
              Navigator.of(context).pop(false);
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.numpadEnter) {
              Navigator.of(context).pop(true);
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Material(
            color: TallyPalette.paperBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(5),
              side: const BorderSide(color: TallyPalette.borderSlate),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  color: TallyPalette.navyHeader,
                  padding: const EdgeInsets.fromLTRB(18, 14, 10, 14),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.receipt_long_outlined,
                        color: Colors.white,
                        size: 22,
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'CANCEL SALES VOUCHER',
                              style: TextStyle(
                                color: Colors.white70,
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.8,
                              ),
                            ),
                            SizedBox(height: 3),
                            Text(
                              'Confirm Cancellation',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(false),
                        icon: const Icon(Icons.close, color: Colors.white),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'This action will cancel the voucher and return its stock.',
                        style: TextStyle(
                          color: TallyPalette.textDark,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Container(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          border: Border.all(color: TallyPalette.borderSlate),
                        ),
                        child: Column(
                          children: [
                            _VoucherDetailRow(
                              label: 'Voucher No.',
                              value: billNumber,
                            ),
                            const Divider(
                              height: 1,
                              color: TallyPalette.borderSlate,
                            ),
                            _VoucherDetailRow(
                              label: 'Outlet',
                              value: outletName,
                            ),
                            const Divider(
                              height: 1,
                              color: TallyPalette.borderSlate,
                            ),
                            _VoucherDetailRow(
                              label: 'Stock to restore',
                              value: '$stockUnits UT',
                              valueColor: TallyPalette.navyHeader,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: TallyPalette.focusGoldSoft,
                          border: Border.all(color: TallyPalette.focusGold),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(
                              Icons.warning_amber_rounded,
                              color: Color(0xFF92400E),
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                consequenceNote,
                                style: const TextStyle(
                                  color: Color(0xFF78350F),
                                  fontSize: 12,
                                  height: 1.35,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: const BoxDecoration(
                    color: TallyPalette.fKeyPanelBg,
                    border: Border(
                      top: BorderSide(color: TallyPalette.borderSlate),
                    ),
                  ),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    runSpacing: 8,
                    spacing: 12,
                    children: [
                      const Text(
                        'Esc: Back   •   Enter: Confirm',
                        style: TextStyle(
                          color: TallyPalette.textMuted,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          OutlinedButton(
                            key: const ValueKey('tally_cancel_voucher_back'),
                            onPressed: () => Navigator.of(context).pop(false),
                            child: const Text('Go Back'),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            key: const ValueKey('tally_cancel_voucher_confirm'),
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFFB91C1C),
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () => Navigator.of(context).pop(true),
                            icon: const Icon(Icons.delete_outline, size: 17),
                            label: const Text('Cancel Voucher'),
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
      ),
    );
  }
}

class _VoucherDetailRow extends StatelessWidget {
  final String label;
  final String value;
  final Color valueColor;

  const _VoucherDetailRow({
    required this.label,
    required this.value,
    this.valueColor = TallyPalette.textDark,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          SizedBox(
            width: 130,
            child: Text(
              label,
              style: const TextStyle(
                color: TallyPalette.textMuted,
                fontSize: 12,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(
                color: valueColor,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
