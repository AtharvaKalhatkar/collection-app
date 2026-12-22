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

String formatCashDenominationsSummary(Map<int, int>? denominations) {
  if (denominations == null || denominations.isEmpty) return '';
  final entries = denominations.entries
      .where((e) => e.key > 0 && e.value > 0)
      .toList()
    ..sort((a, b) => b.key.compareTo(a.key));
  if (entries.isEmpty) return '';
  return 'Notes: ${entries.map((e) => '₹${e.key}×${e.value}').join(', ')}';
}

class CashCounterCard extends StatelessWidget {
  final Map<int, TextEditingController> controllers;
  final double cashAmount;
  final VoidCallback onChanged;
  final Key cardKey;
  final Key totalKey;
  final String fieldKeyPrefix;

  const CashCounterCard({
    super.key,
    required this.controllers,
    required this.cashAmount,
    required this.onChanged,
    this.cardKey = const ValueKey('split_cash_counter'),
    this.totalKey = const ValueKey('split_cash_counter_total'),
    this.fieldKeyPrefix = 'cash_denomination_count_',
  });

  @override
  Widget build(BuildContext context) {
    final counts = extractCashDenominationCounts(controllers);
    final countedTotal = sumCashDenominations(counts);
    final matchesAmount = (countedTotal - cashAmount).abs() <= 0.50;

    return Container(
      key: cardKey,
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
                    CurrencyFormatter.format(countedTotal.toDouble()),
                    key: totalKey,
                    style: const TextStyle(
                      color: Color(0xFF15803D),
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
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
                          color: const Color(0xFFF8FAFC),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                CurrencyFormatter.format(
                                  denomination.toDouble(),
                                ),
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
                                key: ValueKey('$fieldKeyPrefix$denomination'),
                                controller: controllers[denomination],
                                keyboardType: TextInputType.number,
                                inputFormatters: [
                                  FilteringTextInputFormatter.digitsOnly,
                                ],
                                textAlign: TextAlign.center,
                                onChanged: (_) => onChanged(),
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
                                    (denomination *
                                            (counts[denomination] ?? 0))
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
          ),
          const SizedBox(height: 8),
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
                CurrencyFormatter.format(cashAmount),
                style: const TextStyle(
                  color: Color(0xFF0F172A),
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          if (cashAmount > 0.001 && (counts.isEmpty || !matchesAmount)) ...[
            const SizedBox(height: 4),
            const Text(
              'Counted notes must match cash amount.',
              style: TextStyle(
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
