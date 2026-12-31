import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/collection_model.dart';
import '../models/erp_billing_models.dart';

/// Display-only view of durable transfer logs. It never authorizes a resend;
/// the send services still query Tally immediately before every write.
class TallyTransferStatusService {
  static final revision = ValueNotifier<int>(0);
  static Future<TallyTransferSnapshot>? _cached;

  static void invalidate() {
    _cached = null;
    revision.value++;
  }

  static Future<TallyTransferSnapshot> snapshot() => _cached ??= _load();

  static Future<TallyTransferSnapshot> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final histories = <String, Map<String, dynamic>>{};
    final companies = <String, String>{};
    for (final key in prefs.getKeys()) {
      if (key.startsWith('app_tally_company_v1:')) {
        companies[key.substring('app_tally_company_v1:'.length)] = prefs
            .getString(key)!
            .trim()
            .toLowerCase();
      } else if (key.startsWith('app_tally_sales_send_v1:') ||
          key.startsWith('app_tally_purchase_send_v1:') ||
          key.startsWith('app_tally_receipt_history_v1:')) {
        try {
          histories[key] = Map<String, dynamic>.from(
            jsonDecode(prefs.getString(key)!) as Map,
          );
        } catch (_) {
          // An unreadable local record must never become a success badge.
        }
      }
    }
    return TallyTransferSnapshot(histories, companies);
  }

  static String _fingerprint(Map<String, dynamic> data) =>
      sha256.convert(utf8.encode(jsonEncode(data))).toString();

  static String salesFingerprint(SalesBillModel bill) => _fingerprint(
    bill.toJson()..removeWhere(
      (key, _) => {
        'routeId',
        'routeName',
        'salesmanName',
        'salesmanPhone',
        'pendingBillId',
        'status',
        'createdBy',
        'createdAt',
      }.contains(key),
    ),
  );

  static String purchaseFingerprint(PurchaseBillModel bill) => _fingerprint(
    bill.toJson()
      ..removeWhere((key, _) => {'createdAt'}.contains(key)),
  );

  static String receiptFingerprint(CollectionModel receipt) => _fingerprint(
    receipt.toJson()..removeWhere(
      (key, _) => {
        'routeId',
        'routeName',
        'photoBase64',
        'photosBase64',
        'photoPath',
        'photoUrl',
        'cashDenominations',
        'cashReturnedDenominations',
        'balanceRemaining',
        'salesmanName',
      }.contains(key),
    ),
  );
}

class TallyTransferState {
  final String status;
  final String detail;
  final DateTime? at;
  final String company;
  const TallyTransferState(
    this.status, {
    this.detail = '',
    this.at,
    this.company = '',
  });
  bool get confirmed => status == 'sent' || status == 'existing';
}

class TallyTransferSnapshot {
  final Map<String, Map<String, dynamic>> histories;
  final Map<String, String> companies;
  const TallyTransferSnapshot(this.histories, this.companies);

  TallyTransferState lookup({
    required bool receipt,
    bool purchase = false,
    required String firm,
    required String id,
    required String fingerprint,
  }) {
    final normalizedFirm = firm.trim().toLowerCase();
    final company = companies[normalizedFirm] ?? normalizedFirm;
    final scope = jsonEncode([normalizedFirm, company]);
    final prefix = purchase
        ? 'app_tally_purchase_send_v1:'
        : receipt
        ? 'app_tally_receipt_history_v1:'
        : 'app_tally_sales_send_v1:';
    final record = histories['$prefix$scope']?[id];
    if (record is! Map) return const TallyTransferState('not_sent');
    var status = (record['displayStatus'] ?? record['status'] ?? 'not_sent')
        .toString();
    var detail = (record['displayDetail'] ?? '').toString();
    if ({'sent', 'existing'}.contains(status) &&
        record['sourceFingerprint'] != null &&
        record['sourceFingerprint'] != fingerprint) {
      status = 'changed';
      detail =
          'ERP details changed after the last confirmed transfer. Review this entry in Send to Tally.';
    }
    if (status == 'ready' && record['status'] == 'sent') {
      status = 'missing';
    }
    return TallyTransferState(
      status,
      detail: detail,
      at: DateTime.tryParse(
        (record['displayAt'] ?? record['at'] ?? '').toString(),
      ),
      company: company,
    );
  }
}
