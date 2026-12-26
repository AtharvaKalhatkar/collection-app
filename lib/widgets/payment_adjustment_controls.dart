import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/currency_formatter.dart';
import '../utils/theme.dart';

({double discount, double advanceCredited, double remainingDue})
computePaymentAdjustments({
  required double billDue,
  required double enteredAmount,
  required double typedDiscount,
  required bool excessAsAdvance,
}) {
  final safeDue = billDue > 0 ? billDue : 0.0;
  final safeEntered = enteredAmount > 0 ? enteredAmount : 0.0;
  if (safeEntered > safeDue + 0.005) {
    final excess = ((safeEntered - safeDue) * 100).round() / 100.0;
    return (
      discount: 0.0,
      advanceCredited: excessAsAdvance ? excess : 0.0,
      remainingDue: 0.0,
    );
  }
  final shortfall = (safeDue - safeEntered) > 0
      ? (safeDue - safeEntered)
      : 0.0;
  final clampedDis = typedDiscount > 0
      ? (typedDiscount > shortfall ? shortfall : typedDiscount)
      : 0.0;
  final roundedDis = (clampedDis * 100).round() / 100.0;
  final rem = ((shortfall - roundedDis) * 100).round() / 100.0;
  return (
    discount: roundedDis,
    advanceCredited: 0.0,
    remainingDue: rem < 0 ? 0.0 : rem,
  );
}

String _fmtAdjAmount(double value) =>
    (value - value.roundToDouble()).abs() < 0.01
    ? value.round().toString()
    : value.toStringAsFixed(2);

/// Reusable `Dis` (outlet discount) & `Advance` (auto-cut on next bill) controls
/// displayed when received amount differs from the bill balance or when an outlet
/// already carries an available advance balance.
class PaymentAdjustmentControls extends StatelessWidget {
  final double billDue;
  final double enteredAmount;
  final TextEditingController discountController;
  final bool excessAsAdvance;
  final ValueChanged<bool> onExcessModeChanged;
  final VoidCallback onChanged;
  final double availableOutletAdvance;
  final bool compact;

  const PaymentAdjustmentControls({
    super.key,
    required this.billDue,
    required this.enteredAmount,
    required this.discountController,
    required this.excessAsAdvance,
    required this.onExcessModeChanged,
    required this.onChanged,
    this.availableOutletAdvance = 0.0,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final typedDis = double.tryParse(discountController.text.trim()) ?? 0.0;
    final hasEntered = enteredAmount > 0.005;
    final exceeds = hasEntered && enteredAmount > billDue + 0.005;
    final isShortfall = hasEntered && enteredAmount < billDue - 0.005;
    final adj = computePaymentAdjustments(
      billDue: billDue,
      enteredAmount: enteredAmount,
      typedDiscount: typedDis,
      excessAsAdvance: excessAsAdvance,
    );
    final diffAmt = (enteredAmount - billDue).abs();

    if (!exceeds &&
        !isShortfall &&
        typedDis <= 0.001 &&
        availableOutletAdvance <= 0.005) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (availableOutletAdvance > 0.005) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFA7F3D0)),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.account_balance_wallet_outlined,
                  size: 14,
                  color: Color(0xFF047857),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Outlet Advance Balance: ${CurrencyFormatter.format(availableOutletAdvance)} (auto-cut from next bill)',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF065F46),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (exceeds || isShortfall || typedDis > 0.001)
            const SizedBox(height: 8),
        ],
        if (exceeds || isShortfall || typedDis > 0.001)
          Container(
            key: const ValueKey('payment_adjustment_box'),
            padding: EdgeInsets.all(compact ? 8 : 10),
            decoration: BoxDecoration(
              color: exceeds
                  ? const Color(0xFFF0FDFA)
                  : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: exceeds
                    ? const Color(0xFF5EEAD4)
                    : const Color(0xFFCBD5E1),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      exceeds
                          ? Icons.savings_outlined
                          : Icons.discount_outlined,
                      size: 15,
                      color: exceeds
                          ? const Color(0xFF0F766E)
                          : AppTheme.primary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        exceeds
                            ? 'Extra money received: +${CurrencyFormatter.format(diffAmt)}'
                            : 'Less money (${CurrencyFormatter.format(diffAmt)} short) • Dis / Advance',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: exceeds
                              ? const Color(0xFF0F766E)
                              : const Color(0xFF334155),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ChoiceChip(
                      key: const ValueKey('payment_adj_dis_chip'),
                      label: Text(
                        isShortfall
                            ? 'Dis (${CurrencyFormatter.format(diffAmt)})'
                            : 'Dis',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      selected: exceeds ? !excessAsAdvance : adj.discount > 0.005,
                      selectedColor: const Color(0xFFDBEAFE),
                      visualDensity: VisualDensity.compact,
                      onSelected: (selected) {
                        if (exceeds) {
                          discountController.clear();
                          onExcessModeChanged(false);
                        } else {
                          if ((adj.discount - diffAmt).abs() <= 0.05 &&
                              adj.discount > 0) {
                            discountController.clear();
                          } else {
                            discountController.text = _fmtAdjAmount(diffAmt);
                          }
                          onChanged();
                        }
                      },
                    ),
                    ChoiceChip(
                      key: const ValueKey('payment_adj_advance_chip'),
                      label: Text(
                        exceeds
                            ? 'Advance (+${CurrencyFormatter.format(diffAmt)})'
                            : 'Advance',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      selected: exceeds && excessAsAdvance,
                      selectedColor: const Color(0xFFCCFBF1),
                      visualDensity: VisualDensity.compact,
                      onSelected: exceeds
                          ? (_) {
                              discountController.clear();
                              onExcessModeChanged(true);
                            }
                          : null,
                    ),
                    if (isShortfall || typedDis > 0.001)
                      SizedBox(
                        width: 115,
                        child: TextField(
                          key: const ValueKey('payment_adj_dis_input'),
                          controller: discountController,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          inputFormatters: [
                            FilteringTextInputFormatter.allow(
                              RegExp(r'^\d*\.?\d{0,2}'),
                            ),
                          ],
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Dis ₹',
                            isDense: true,
                            filled: true,
                            fillColor: Colors.white,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 7,
                            ),
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (_) => onChanged(),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  exceeds
                      ? (excessAsAdvance
                            ? '₹${_fmtAdjAmount(adj.advanceCredited)} will be saved in Outlet Advance and automatically deducted from the next bill.'
                            : 'Select Advance to carry +${CurrencyFormatter.format(diffAmt)} into the next bill, or enter exact bill amount.')
                      : (adj.discount > 0.005
                            ? (adj.remainingDue <= 0.50
                                  ? 'Outlet Dis: ${CurrencyFormatter.format(adj.discount)} • Bill will be marked Fully Settled (Due ₹0).'
                                  : 'Outlet Dis: ${CurrencyFormatter.format(adj.discount)} • Remaining Due: ${CurrencyFormatter.format(adj.remainingDue)}.')
                            : 'Leaving Dis ₹0 keeps ${CurrencyFormatter.format(diffAmt)} as Pending Due, or tap Dis to write it off as outlet discount.'),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: exceeds && !excessAsAdvance
                        ? const Color(0xFFB45309)
                        : const Color(0xFF475569),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
