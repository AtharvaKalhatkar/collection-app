import '../models/collection_model.dart';

/// All calculations use physical receipts, never their per-bill projections.
class VehicleTeamReportService {
  static String vehicleKey(String value) =>
      value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
  static bool sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
  static Map<String, int> cashSnapshot(Iterable<CollectionModel> receipts) => {
    for (final c in receipts)
      if (c.paymentMode == PaymentMode.cash && !c.isBounced)
        c.id: (c.receivedAmount * 100).round(),
  };
  static int totalPaise(Map<String, int> snapshot) =>
      snapshot.values.fold(0, (a, b) => a + b);
  static bool sameSnapshot(Map<String, int> a, Map<String, int> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  /// Deterministic one-paise remainder goes to the first selected ID.
  static Map<String, int> splitShortage(
    int shortagePaise,
    Iterable<String> selectedIds,
  ) {
    final ids = selectedIds.where((id) => id.isNotEmpty).toSet().toList()
      ..sort();
    if (shortagePaise <= 0) return {};
    if (ids.isEmpty) {
      throw StateError('Tick the people responsible for the cash shortage.');
    }
    return {
      for (var i = 0; i < ids.length; i++)
        ids[i]:
            shortagePaise ~/ ids.length +
            (i < shortagePaise % ids.length ? 1 : 0),
    };
  }
}
