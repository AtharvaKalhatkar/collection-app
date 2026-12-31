import '../models/erp_billing_models.dart';

/// Numbers actually returned by the selected Tally company's sales export.
class TallySalesExistingInvoice {
  final String number;
  final DateTime date;
  const TallySalesExistingInvoice(this.number, this.date);
}

class TallySalesNumberGap {
  final String first;
  final String last;
  final int count;
  const TallySalesNumberGap(this.first, this.last, this.count);
  String get label => count == 1 ? first : '$first – $last ($count numbers)';
}

class TallySalesSequenceWarning {
  final String beforeInvoice;
  final List<TallySalesNumberGap> gaps;
  const TallySalesSequenceWarning({
    required this.beforeInvoice,
    required this.gaps,
  });
}

/// Uses the existing live duplicate-check snapshot; never changes bill numbers
/// or invents missing vouchers. Separate prefixes/periods and financial years
/// are separate sequences. No starting number is guessed for a new series.
class TallySalesSequence {
  static List<SalesBillModel> ordered(Iterable<SalesBillModel> bills) {
    final sorted = bills.toList()
      ..sort((a, b) {
        final number = _naturalCompare(
          a.billNumber.trim(),
          b.billNumber.trim(),
        );
        if (number != 0) return number;
        final date = a.billDate.compareTo(b.billDate);
        return date != 0 ? date : a.id.compareTo(b.id);
      });
    return List.unmodifiable(sorted);
  }

  /// Warn at the next selected invoice after each uncovered range. Existing
  /// Tally numbers fill gaps, including an unselected invoice between two
  /// selected ones. The closest preceding Tally invoice anchors the first
  /// selected invoice; older history before that anchor is not re-audited.
  static Map<String, TallySalesSequenceWarning> warnings({
    required Iterable<SalesBillModel> bills,
    required Iterable<TallySalesExistingInvoice> existing,
  }) {
    final selected = <String, List<(SalesBillModel, _InvoiceNumber)>>{};
    for (final bill in ordered(bills)) {
      final parsed = _InvoiceNumber.parse(bill.billNumber, bill.billDate);
      if (parsed != null) {
        selected.putIfAbsent(parsed.series, () => []).add((bill, parsed));
      }
    }
    final remote = <String, Set<int>>{};
    for (final invoice in existing) {
      final parsed = _InvoiceNumber.parse(invoice.number, invoice.date);
      if (parsed != null && selected.containsKey(parsed.series)) {
        remote.putIfAbsent(parsed.series, () => {}).add(parsed.value);
      }
    }
    final result = <String, TallySalesSequenceWarning>{};
    for (final entry in selected.entries) {
      final rows = entry.value
        ..sort((a, b) => a.$2.value.compareTo(b.$2.value));
      final first = rows.first.$2.value;
      final last = rows.last.$2.value;
      final inTally = remote[entry.key] ?? const <int>{};
      var anchor = first;
      for (final number in inTally) {
        if (number < first && (anchor == first || number > anchor)) {
          anchor = number;
        }
      }
      final present = <int>{
        anchor,
        for (final row in rows) row.$2.value,
        ...inTally.where((n) => n >= anchor && n <= last),
      }.toList()..sort();
      var nextSelected = 0;
      for (var i = 1; i < present.length; i++) {
        final previous = present[i - 1];
        final next = present[i];
        if (next <= previous + 1) continue;
        while (rows[nextSelected].$2.value < next) {
          nextSelected++;
        }
        final (bill, format) = rows[nextSelected];
        final gap = TallySalesNumberGap(
          format.format(previous + 1),
          format.format(next - 1),
          next - previous - 1,
        );
        result[bill.id] = TallySalesSequenceWarning(
          beforeInvoice: bill.billNumber,
          gaps: List.unmodifiable([...?result[bill.id]?.gaps, gap]),
        );
      }
    }
    return Map.unmodifiable(result);
  }

  static int _naturalCompare(String a, String b) {
    final parts = RegExp(r'[0-9]+|[^0-9]+');
    final left = parts.allMatches(a.toLowerCase()).map((m) => m[0]!).toList();
    final right = parts.allMatches(b.toLowerCase()).map((m) => m[0]!).toList();
    for (var i = 0; i < left.length && i < right.length; i++) {
      var x = left[i];
      var y = right[i];
      final numeric = RegExp(r'^[0-9]+$');
      if (numeric.hasMatch(x) && numeric.hasMatch(y)) {
        x = x.replaceFirst(RegExp(r'^0+'), '');
        y = y.replaceFirst(RegExp(r'^0+'), '');
        if (x.length != y.length) return x.length.compareTo(y.length);
      }
      final comparison = x.compareTo(y);
      if (comparison != 0) return comparison;
    }
    return left.length.compareTo(right.length);
  }
}

class _InvoiceNumber {
  final String prefix;
  final String series;
  final int value;
  final int padding;
  const _InvoiceNumber(this.prefix, this.series, this.value, this.padding);

  static _InvoiceNumber? parse(String number, DateTime date) {
    final match = RegExp(r'^(.*?)([0-9]+)$').firstMatch(number.trim());
    if (match == null) return null;
    final digits = match[2]!;
    // Keep arithmetic exact on both Dart native and JavaScript targets.
    if (digits.length > 15) return null;
    final prefix = match[1]!;
    final year = date.month >= 4 ? date.year : date.year - 1;
    return _InvoiceNumber(
      prefix,
      '${prefix.toLowerCase()}\u0000$year',
      int.parse(digits),
      digits.startsWith('0') ? digits.length : 0,
    );
  }

  String format(int number) =>
      '$prefix${number.toString().padLeft(padding, '0')}';
}
