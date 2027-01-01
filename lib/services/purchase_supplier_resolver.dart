import '../models/erp_billing_models.dart';

class PurchaseSupplierResolver {
  static String nameKey(String s) =>
      s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  static String gstKey(String s) =>
      s.replaceAll(RegExp(r'\s+'), '').toUpperCase();

  /// Caller supplies only the selected firm's parties. Never guess by fuzzy name.
  static PurchasePartyModel? resolve({
    required String name,
    required String gstin,
    required Iterable<PurchasePartyModel> parties,
  }) {
    final gst = gstKey(gstin);
    final all = parties.toList();
    final byName = all.where((p) => nameKey(p.name) == nameKey(name)).toList();
    final byGst = gst.isEmpty
        ? <PurchasePartyModel>[]
        : all.where((p) => gstKey(p.gstin) == gst).toList();
    if (byGst.length > 1 || byName.length > 1) {
      throw StateError(
        'More than one supplier matches. Select and correct the supplier before saving.',
      );
    }
    if (byName.isNotEmpty &&
        gst.isNotEmpty &&
        byName.first.gstin.trim().isNotEmpty &&
        gstKey(byName.first.gstin) != gst) {
      throw StateError(
        'This supplier name has a different GST number. Check the supplier GSTIN before saving.',
      );
    }
    if (byGst.isNotEmpty) {
      if (byName.isNotEmpty && byName.first.id != byGst.first.id) {
        throw StateError(
          'The supplier name and GST number match different parties. Please check them.',
        );
      }
      return byGst.first;
    }
    return byName.isEmpty ? null : byName.first;
  }
}
