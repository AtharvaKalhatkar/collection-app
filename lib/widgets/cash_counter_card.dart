import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/currency_formatter.dart';

const List<int> kCashDenominations = [
  500,
  200,
  100,
  50,
  20,
  10,
  5,
  2,
  1,
];

Map<int, int> extractCashDenominationCounts(
  Map<int, TextEditingController> controllers,
) {
  final result = <int, int>{};
  for (final denomination in kCashDenominations) {
    final count = int.tryParse(controllers[denomination]?.text.trim() ?? '') ?? 0;
    if (count > 0) {
      result[denomination] = count;
    }
  }
  return result;
}

int sumCashDenominations(Map<int, int> counts) {
  var total = 0;
  for (final entry in counts.entries) {
    if (entry.key > 0 && entry.value > 0) {
      total += entry.key * entry.value;
    }
  }
  return total;
}

/// Returns net cash retained (`received - returned`) from denomination maps.
int netCashDenominationsTotal(
  Map<int, int> received, [
  Map<int, int> returned = const {},
]) => sumCashDenominations(received) - sumCashDenominations(returned);

/// Greedy breakdown of a positive integer rupee [amount] across supported
/// notes and coins (`₹500` down to `₹1`).
Map<int, int> suggestDenominationsForAmount(int amount) {
  if (amount <= 0) return const {};
  var remaining = amount;
  final result = <int, int>{};
  for (final d in kCashDenominations) {
    if (remaining >= d) {
      final cnt = remaining ~/ d;
      result[d] = cnt;
      remaining -= cnt * d;
    }
  }
  return result;
}

/// Validates cash received & change returned denomination maps against
/// [cashAmount]. Returns `null` when valid, or an actionable error message.
String? validateCashCounterEntry({
  required double cashAmount,
  required Map<int, int> received,
  Map<int, int> returned = const {},
  bool requireNonEmpty = true,
}) {
  if (requireNonEmpty && received.isEmpty) {
    return 'Enter cash note or coin counts before saving';
  }
  if (received.isEmpty && returned.isEmpty) {
    return null;
  }
  final receivedTotal = sumCashDenominations(received);
  final returnedTotal = sumCashDenominations(returned);
  if (returnedTotal > receivedTotal) {
    return 'Return given (${CurrencyFormatter.format(returnedTotal.toDouble())}) cannot exceed cash received (${CurrencyFormatter.format(receivedTotal.toDouble())})';
  }
  final netTotal = receivedTotal - returnedTotal;
  if ((netTotal - cashAmount).abs() > 0.50) {
    return returnedTotal > 0
        ? 'Net cash (${CurrencyFormatter.format(receivedTotal.toDouble())} − ${CurrencyFormatter.format(returnedTotal.toDouble())} = ${CurrencyFormatter.format(netTotal.toDouble())}) must match cash amount (${CurrencyFormatter.format(cashAmount)})'
        : 'Cash count (${CurrencyFormatter.format(netTotal.toDouble())}) must match cash amount (${CurrencyFormatter.format(cashAmount)})';
  }
  return null;
}

String _formatNoteList(Map<int, int> counts) {
  final entries = counts.entries
      .where((e) => e.key > 0 && e.value > 0)
      .toList()
    ..sort((a, b) => b.key.compareTo(a.key));
  return entries.map((e) => '₹${e.key}×${e.value}').join(', ');
}

String formatCashDenominationsSummary(
  Map<int, int>? denominations, {
  Map<int, int>? returnedDenominations,
}) {
  final hasIn =
      denominations != null &&
      denominations.entries.any((e) => e.key > 0 && e.value > 0);
  final hasOut =
      returnedDenominations != null &&
      returnedDenominations.entries.any((e) => e.key > 0 && e.value > 0);
  if (!hasIn && !hasOut) return '';
  if (!hasOut) return 'Notes: ${_formatNoteList(denominations!)}';
  if (!hasIn) return 'Return: ${_formatNoteList(returnedDenominations)}';
  return 'In: ${_formatNoteList(denominations)} • Return: ${_formatNoteList(returnedDenominations)}';
}

class CashCounterCard extends StatefulWidget {
  final Map<int, TextEditingController> controllers;
  final Map<int, TextEditingController>? returnedControllers;
  final double cashAmount;
  final double? targetBillAmount;
  final VoidCallback onChanged;
  final Key cardKey;
  final Key totalKey;
  final String fieldKeyPrefix;
  final String? returnedFieldKeyPrefix;

  const CashCounterCard({
    super.key,
    required this.controllers,
    this.returnedControllers,
    required this.cashAmount,
    this.targetBillAmount,
    required this.onChanged,
    this.cardKey = const ValueKey('split_cash_counter'),
    this.totalKey = const ValueKey('split_cash_counter_total'),
    this.fieldKeyPrefix = 'cash_denomination_count_',
    this.returnedFieldKeyPrefix,
  });

  @override
  State<CashCounterCard> createState() => _CashCounterCardState();
}

class _CashCounterCardState extends State<CashCounterCard> {
  late bool _showReturnSection;

  @override
  void initState() {
    super.initState();
    _showReturnSection =
        widget.returnedControllers != null &&
        extractCashDenominationCounts(widget.returnedControllers!).isNotEmpty;
  }

  @override
  void didUpdateWidget(covariant CashCounterCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.returnedControllers != null &&
        extractCashDenominationCounts(widget.returnedControllers!).isNotEmpty &&
        !_showReturnSection) {
      _showReturnSection = true;
    }
  }

  void _applySuggestedReturn(int diff) {
    final returnCtrls = widget.returnedControllers;
    if (returnCtrls == null || diff <= 0) return;
    final suggested = suggestDenominationsForAmount(diff);
    for (final d in kCashDenominations) {
      final cnt = suggested[d] ?? 0;
      if (cnt > 0) {
        returnCtrls[d]?.text = '$cnt';
      } else {
        returnCtrls[d]?.clear();
      }
    }
    setState(() => _showReturnSection = true);
    widget.onChanged();
  }

  void _clearReturnCounts() {
    final returnCtrls = widget.returnedControllers;
    if (returnCtrls == null) return;
    for (final c in returnCtrls.values) {
      c.clear();
    }
    setState(() => _showReturnSection = false);
    widget.onChanged();
  }

  Widget _buildDenominationGrid({
    required Map<int, TextEditingController> ctrls,
    required Map<int, int> counts,
    required String prefix,
    required Color tileColor,
    required Color borderColor,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final itemWidth = constraints.maxWidth >= 420
            ? (constraints.maxWidth - 8) / 2
            : constraints.maxWidth;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final denomination in kCashDenominations)
              SizedBox(
                width: itemWidth,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: tileColor,
                    border: Border.all(color: borderColor),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          CurrencyFormatter.format(denomination.toDouble()),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF0F172A),
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 58,
                        child: TextField(
                          key: ValueKey('$prefix$denomination'),
                          controller: ctrls[denomination],
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          textAlign: TextAlign.center,
                          onChanged: (_) => widget.onChanged(),
                          decoration: InputDecoration(
                            hintText: '0',
                            isDense: true,
                            filled: true,
                            fillColor: Colors.white,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 9,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(7),
                              borderSide: const BorderSide(
                                color: Color(0xFFCBD5E1),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 68,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            CurrencyFormatter.format(
                              (denomination * (counts[denomination] ?? 0))
                                  .toDouble(),
                            ),
                            textAlign: TextAlign.end,
                            style: const TextStyle(
                              color: Color(0xFF334155),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final counts = extractCashDenominationCounts(widget.controllers);
    final receivedTotal = sumCashDenominations(counts);
    final returnCtrls = widget.returnedControllers;
    final returnCounts = returnCtrls != null
        ? extractCashDenominationCounts(returnCtrls)
        : const <int, int>{};
    final returnedTotal = sumCashDenominations(returnCounts);
    final netTotal = receivedTotal - returnedTotal;
    final exceedsReceived = returnedTotal > receivedTotal;
    final matchesAmount =
        !exceedsReceived && (netTotal - widget.cashAmount).abs() <= 0.50;
    final targetDue = widget.targetBillAmount;
    final suggestedDiff =
        (returnCtrls != null &&
            targetDue != null &&
            targetDue > 0.001 &&
            receivedTotal > targetDue + 0.50)
        ? (receivedTotal - targetDue.round())
        : 0;
    final returnPrefix =
        widget.returnedFieldKeyPrefix ?? '${widget.fieldKeyPrefix}return_';

    return Container(
      key: widget.cardKey,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFCBD5E1)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.price_check_outlined,
                color: Color(0xFF15803D),
                size: 19,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Cash counter',
                      style: TextStyle(
                        color: Color(0xFF0F172A),
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Text(
                    'COUNTED',
                    style: TextStyle(
                      color: Color(0xFF64748B),
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.5,
                    ),
                  ),
                  Text(
                    CurrencyFormatter.format(netTotal.toDouble()),
                    key: widget.totalKey,
                    style: TextStyle(
                      color: exceedsReceived
                          ? const Color(0xFFB91C1C)
                          : const Color(0xFF15803D),
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          _buildDenominationGrid(
            ctrls: widget.controllers,
            counts: counts,
            prefix: widget.fieldKeyPrefix,
            tileColor: const Color(0xFFF8FAFC),
            borderColor: const Color(0xFFE2E8F0),
          ),
          if (returnCtrls != null) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                InkWell(
                  key: Key('${returnPrefix}toggle'),
                  borderRadius: BorderRadius.circular(8),
                  onTap: () =>
                      setState(() => _showReturnSection = !_showReturnSection),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: (_showReturnSection || returnedTotal > 0)
                          ? const Color(0xFFFEF3C7)
                          : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: (_showReturnSection || returnedTotal > 0)
                            ? const Color(0xFFF59E0B)
                            : const Color(0xFFCBD5E1),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _showReturnSection
                              ? Icons.keyboard_arrow_up_rounded
                              : Icons.currency_exchange_rounded,
                          size: 15,
                          color: const Color(0xFFB45309),
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            returnedTotal > 0
                                ? 'Return: -${CurrencyFormatter.format(returnedTotal.toDouble())}'
                                : 'Return / Change',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF92400E),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (suggestedDiff > 0 && returnedTotal == 0)
                  ActionChip(
                    key: Key('${returnPrefix}suggest_btn'),
                    avatar: const Icon(
                      Icons.auto_fix_high_rounded,
                      size: 14,
                      color: Color(0xFF92400E),
                    ),
                    backgroundColor: const Color(0xFFFEF3C7),
                    side: const BorderSide(color: Color(0xFFF59E0B)),
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      'Give ${CurrencyFormatter.format(suggestedDiff.toDouble())} Return',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF92400E),
                      ),
                    ),
                    onPressed: () => _applySuggestedReturn(suggestedDiff),
                  ),
                if (_showReturnSection && returnedTotal > 0)
                  TextButton(
                    onPressed: _clearReturnCounts,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                    ),
                    child: const Text(
                      'Clear return',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFB91C1C),
                      ),
                    ),
                  ),
              ],
            ),
            if (_showReturnSection) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFBEB),
                  border: Border.all(color: const Color(0xFFFCD34D)),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'CHANGE RETURNED TO CUSTOMER (-)',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.4,
                              color: Color(0xFF92400E),
                            ),
                          ),
                        ),
                        if (suggestedDiff > 0 && returnedTotal != suggestedDiff)
                          InkWell(
                            key: Key('${returnPrefix}autofill_btn'),
                            onTap: () => _applySuggestedReturn(suggestedDiff),
                            child: Text(
                              'Auto ${CurrencyFormatter.format(suggestedDiff.toDouble())}',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFFB45309),
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 7),
                    _buildDenominationGrid(
                      ctrls: returnCtrls,
                      counts: returnCounts,
                      prefix: returnPrefix,
                      tileColor: Colors.white,
                      borderColor: const Color(0xFFFDE68A),
                    ),
                  ],
                ),
              ),
            ],
          ],
          const SizedBox(height: 8),
          if (returnedTotal > 0 || _showReturnSection) ...[
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Cash given (received)',
                    style: TextStyle(
                      color: Color(0xFF475569),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  CurrencyFormatter.format(receivedTotal.toDouble()),
                  style: const TextStyle(
                    color: Color(0xFF0F172A),
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 3),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Return given (change)',
                    style: TextStyle(
                      color: Color(0xFFB45309),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  '-${CurrencyFormatter.format(returnedTotal.toDouble())}',
                  style: const TextStyle(
                    color: Color(0xFFB45309),
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 3),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Net cash for bill',
                    style: TextStyle(
                      color: Color(0xFF15803D),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Text(
                  CurrencyFormatter.format(netTotal.toDouble()),
                  style: TextStyle(
                    color: exceedsReceived
                        ? const Color(0xFFB91C1C)
                        : const Color(0xFF15803D),
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
            const Divider(height: 12),
          ],
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Cash amount',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Color(0xFF475569),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                CurrencyFormatter.format(widget.cashAmount),
                style: const TextStyle(
                  color: Color(0xFF0F172A),
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          if (exceedsReceived) ...[
            const SizedBox(height: 4),
            const Text(
              'Return given cannot exceed cash received.',
              style: TextStyle(
                color: Color(0xFFB91C1C),
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ] else if (widget.cashAmount > 0.001 &&
              (counts.isEmpty || !matchesAmount)) ...[
            const SizedBox(height: 4),
            Text(
              returnedTotal > 0
                  ? 'Net cash (received − return) must match cash amount.'
                  : 'Counted notes must match cash amount.',
              style: const TextStyle(
                color: Color(0xFFB45309),
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
