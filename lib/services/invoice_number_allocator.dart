import '../models/erp_settings_model.dart';

/// Claims are insert-only: the server's unique key serializes competing PCs.
class InvoiceNumberAllocator {
  static Future<String> allocate({
    required InvoiceSeriesConfig series,
    required DateTime date,
    required Iterable<String> usedNumbers,
    required Future<bool> Function(String number) tryClaim,
  }) async {
    var next = series.nextNumber < 1 ? 1 : series.nextNumber;
    for (final value in usedNumbers) {
      final used = series.numberFrom(
        value,
        date: series.restartEachPeriod ? date : null,
      );
      if (used != null && used >= next) next = used + 1;
    }
    for (var attempt = 0; attempt < 100; attempt++, next++) {
      final number = series.format(date, next);
      if (await tryClaim(number)) return number;
    }
    throw StateError('Many invoices are being saved. Please try saving again.');
  }
}
