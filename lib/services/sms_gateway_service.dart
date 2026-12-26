import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/collection_model.dart';
import '../utils/marathi_search_helper.dart';
import 'whatsapp_cloud_service.dart';

class SmsGatewayConfig {
  final bool enabled;
  final int enabledAtEpochMs;
  final int dailyCap;
  final bool includeBalance;

  const SmsGatewayConfig({
    this.enabled = false,
    this.enabledAtEpochMs = 0,
    this.dailyCap = 95,
    this.includeBalance = true,
  });

  SmsGatewayConfig copyWith({
    bool? enabled,
    int? enabledAtEpochMs,
    int? dailyCap,
    bool? includeBalance,
  }) => SmsGatewayConfig(
    enabled: enabled ?? this.enabled,
    enabledAtEpochMs: enabledAtEpochMs ?? this.enabledAtEpochMs,
    dailyCap: dailyCap ?? this.dailyCap,
    includeBalance: includeBalance ?? this.includeBalance,
  );

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'enabledAtEpochMs': enabledAtEpochMs,
    'dailyCap': dailyCap,
    'includeBalance': includeBalance,
  };

  factory SmsGatewayConfig.fromJson(Map<String, dynamic> json) {
    final cap = (json['dailyCap'] as num?)?.toInt() ?? 95;
    return SmsGatewayConfig(
      enabled: json['enabled'] == true,
      enabledAtEpochMs: (json['enabledAtEpochMs'] as num?)?.toInt() ?? 0,
      dailyCap: cap.clamp(1, 500),
      includeBalance: json['includeBalance'] != false,
    );
  }
}

class SmsGatewayLogEntry {
  final String recipient;
  final String shopName;
  final String billNo;
  final double amount;
  final DateTime sentAt;
  final bool sent;
  final String? error;

  const SmsGatewayLogEntry({
    required this.recipient,
    required this.shopName,
    required this.billNo,
    required this.amount,
    required this.sentAt,
    required this.sent,
    this.error,
  });

  Map<String, dynamic> toJson() => {
    'recipient': recipient,
    'shopName': shopName,
    'billNo': billNo,
    'amount': amount,
    'sentAt': sentAt.toIso8601String(),
    'sent': sent,
    if (error != null) 'error': error,
  };

  factory SmsGatewayLogEntry.fromJson(Map<String, dynamic> json) =>
      SmsGatewayLogEntry(
        recipient: json['recipient']?.toString() ?? '',
        shopName: json['shopName']?.toString() ?? '',
        billNo: json['billNo']?.toString() ?? '',
        amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
        sentAt:
            DateTime.tryParse(json['sentAt']?.toString() ?? '') ??
            DateTime.now(),
        sent: json['sent'] == true,
        error: json['error']?.toString(),
      );
}

class SmsSendResult {
  final bool sent;
  final bool skipped;
  final String? recipientPhone;
  final String? messageText;
  final String? error;

  const SmsSendResult({
    required this.sent,
    this.skipped = false,
    this.recipientPhone,
    this.messageText,
    this.error,
  });
}

/// Device-local **Office Mobile Auto-SMS Gateway** using Android's native
/// `SmsManager` (`com.purva.daily_collection/sms`) so an Android phone kept in
/// the office sends detailed receipt SMS (supporting multipart >160 chars)
/// automatically on the SIM's daily pack (`₹0` extra cost) whenever any device
/// records a payment.
class SmsGatewayService {
  SmsGatewayService._();
  static final SmsGatewayService instance = SmsGatewayService._();

  static const MethodChannel _channel = MethodChannel(
    'com.purva.daily_collection/sms',
  );

  static const String _keyConfig = 'sms_gateway_config_v1';
  static const String _keySentIds = 'sms_gateway_sent_ids_v1';
  static const String _keyDailyCounterDate = 'sms_gateway_daily_date_v1';
  static const String _keyDailyCounterCount = 'sms_gateway_daily_count_v1';
  static const String _keyLogs = 'sms_gateway_logs_v1';

  SmsGatewayConfig? _cachedConfig;
  Set<String>? _sentDedupeIds;
  List<SmsGatewayLogEntry>? _logs;
  String? _counterDateKey;
  int _counterCount = 0;

  @visibleForTesting
  Future<bool> Function(String phone, String message)? testSmsSender;

  @visibleForTesting
  Future<bool> Function()? testPermissionChecker;

  @visibleForTesting
  Future<bool> Function()? testPermissionRequester;

  @visibleForTesting
  bool? testAndroidPlatformOverride;

  bool get isAndroidDeviceSupported {
    if (testAndroidPlatformOverride != null) {
      return testAndroidPlatformOverride!;
    }
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      if (WidgetsBinding.instance.runtimeType.toString().contains('Test')) {
        return false;
      }
    } catch (_) {}
    return true;
  }

  @visibleForTesting
  void resetForTest() {
    _cachedConfig = null;
    _sentDedupeIds = null;
    _logs = null;
    _counterDateKey = null;
    _counterCount = 0;
    testSmsSender = null;
    testPermissionChecker = null;
    testPermissionRequester = null;
    testAndroidPlatformOverride = null;
  }

  /// Normalizes any Indian outlet number into `+91XXXXXXXXXX` for SIM delivery.
  static String? formatSmsPhone(String? raw) {
    final e164Digits = WhatsAppCloudService.normalizeIndianPhone(raw);
    if (e164Digits == null) return null;
    return '+$e164Digits';
  }

  static String _formatAmountPlain(double val) {
    if ((val - val.roundToDouble()).abs() < 0.01) {
      return '${val.round()}';
    }
    return val.toStringAsFixed(2);
  }

  static String _cleanSmsAscii(String raw) {
    final normalized = raw.replaceAll(RegExp(r'[\r\n\s]+'), ' ').trim();
    if (normalized.isEmpty) return '';
    return MarathiSearchHelper.toEnglishDisplay(
      normalized,
    ).replaceAll(RegExp(r'[\r\n\s]+'), ' ').trim();
  }

  /// Builds a clear, complete ASCII receipt SMS with full firm name, outlet
  /// name, full bill number(s), received amount & mode, optional bill total,
  /// date, balance due / paid status, and collector name. Android `SmsManager`
  /// handles multipart delivery cleanly when longer than 160 characters.
  static String buildCompactReceiptSms({
    required String firmName,
    required String customerName,
    required String billNo,
    required double amountCollected,
    required double balanceRemaining,
    required String modeLabel,
    double? billTotal,
    DateTime? collectionDate,
    String? salesmanName,
    bool includeBalance = true,
  }) {
    final cleanFirmRaw = firmName.replaceAll(RegExp(r'[\r\n\s]+'), ' ').trim();
    final firm = cleanFirmRaw.isEmpty ? 'Purva Enterprises' : cleanFirmRaw;
    final recd = _formatAmountPlain(amountCollected);
    final mode = modeLabel.replaceAll(RegExp(r'[\r\n\s]+'), ' ').trim().isEmpty
        ? 'Cash'
        : modeLabel.replaceAll(RegExp(r'[\r\n\s]+'), ' ').trim();
    final cleanBill = billNo
        .replaceAll(RegExp(r'[\r\n\s]+'), ' ')
        .trim()
        .replaceFirst(RegExp(r'^#+'), '');
    final bill = cleanBill.isEmpty ? 'On Account' : cleanBill;

    var shop = _cleanSmsAscii(customerName);
    if (shop.isEmpty) shop = 'Valued Customer';

    final billAmtPart = (billTotal != null && billTotal > 0.50)
        ? ' (Bill Amt: Rs.${_formatAmountPlain(billTotal)})'
        : '';
    final datePart = collectionDate != null
        ? ' on ${DateFormat('dd-MMM-yy').format(collectionDate)}'
        : '';
    final balPart = !includeBalance
        ? ''
        : (balanceRemaining <= 0.50
              ? ' Status: Fully Paid.'
              : ' Balance Due: Rs.${_formatAmountPlain(balanceRemaining)}.');
    final collector = _cleanSmsAscii(salesmanName ?? '');
    final byPart =
        collector.isNotEmpty && collector.toLowerCase() != 'office staff'
        ? ' Collected by: $collector.'
        : '';

    return 'Payment Receipt - $firm: Dear $shop, thank you! Payment of Rs.$recd ($mode) received against Bill No: $bill$billAmtPart$datePart.$balPart$byPart';
  }

  Future<bool> hasSmsPermission() async {
    if (testPermissionChecker != null) {
      return testPermissionChecker!();
    }
    if (!isAndroidDeviceSupported) return false;
    try {
      final res = await _channel
          .invokeMethod<bool>('hasPermission')
          .timeout(const Duration(seconds: 2));
      return res == true;
    } catch (e) {
      debugPrint('SMS permission check notice: $e');
      return false;
    }
  }

  Future<bool> requestSmsPermission() async {
    if (testPermissionRequester != null) {
      return testPermissionRequester!();
    }
    if (!isAndroidDeviceSupported) return false;
    try {
      final res = await _channel
          .invokeMethod<bool>('requestPermission')
          .timeout(const Duration(seconds: 20));
      return res == true;
    } catch (e) {
      debugPrint('SMS permission request notice: $e');
      return false;
    }
  }

  Future<SmsGatewayConfig> loadConfig() async {
    if (_cachedConfig != null) return _cachedConfig!;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyConfig);
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        _cachedConfig = SmsGatewayConfig.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
        return _cachedConfig!;
      } catch (_) {}
    }
    _cachedConfig = const SmsGatewayConfig();
    return _cachedConfig!;
  }

  Future<void> saveConfig(SmsGatewayConfig config) async {
    var finalConfig = config;
    if (finalConfig.enabled && finalConfig.enabledAtEpochMs <= 0) {
      finalConfig = finalConfig.copyWith(
        enabledAtEpochMs: DateTime.now().millisecondsSinceEpoch,
      );
    }
    _cachedConfig = finalConfig;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyConfig, jsonEncode(finalConfig.toJson()));
  }

  /// Marks existing collection IDs as already processed when enabling the
  /// gateway so historical bills are never texted retroactively.
  Future<void> acknowledgeBaselineIds(Iterable<String> existingIds) async {
    final ids = await _loadSentIds();
    var added = false;
    for (final id in existingIds) {
      final clean = id.trim();
      if (clean.isNotEmpty && ids.add(clean)) {
        added = true;
      }
    }
    if (added) {
      await _persistSentIds();
    }
  }

  Future<int> getTodaySentCount() async {
    await _ensureCounterForToday();
    return _counterCount;
  }

  Future<List<SmsGatewayLogEntry>> getRecentLogs() async {
    if (_logs != null) return List.unmodifiable(_logs!);
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_keyLogs) ?? const <String>[];
    final loaded = <SmsGatewayLogEntry>[];
    for (final item in rawList) {
      try {
        loaded.add(
          SmsGatewayLogEntry.fromJson(jsonDecode(item) as Map<String, dynamic>),
        );
      } catch (_) {}
    }
    _logs = loaded;
    return List.unmodifiable(loaded);
  }

  Future<Set<String>> _loadSentIds() async {
    if (_sentDedupeIds != null) return _sentDedupeIds!;
    final prefs = await SharedPreferences.getInstance();
    _sentDedupeIds = (prefs.getStringList(_keySentIds) ?? const <String>[])
        .toSet();
    return _sentDedupeIds!;
  }

  Future<void> _persistSentIds() async {
    final ids = _sentDedupeIds;
    if (ids == null) return;
    // Keep bounded (latest 500 keys) so SharedPreferences stays tiny
    final trimmed = ids.length > 500
        ? ids.skip(ids.length - 500).toList()
        : ids.toList();
    _sentDedupeIds = trimmed.toSet();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_keySentIds, trimmed);
  }

  Future<void> _ensureCounterForToday() async {
    final todayKey = DateFormat('yyyy-MM-dd').format(DateTime.now());
    if (_counterDateKey == todayKey) return;
    final prefs = await SharedPreferences.getInstance();
    final storedDate = prefs.getString(_keyDailyCounterDate);
    if (storedDate == todayKey) {
      _counterDateKey = todayKey;
      _counterCount = prefs.getInt(_keyDailyCounterCount) ?? 0;
    } else {
      _counterDateKey = todayKey;
      _counterCount = 0;
      await prefs.setString(_keyDailyCounterDate, todayKey);
      await prefs.setInt(_keyDailyCounterCount, 0);
    }
  }

  Future<void> _incrementDailyCount() async {
    await _ensureCounterForToday();
    _counterCount += 1;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyDailyCounterDate, _counterDateKey!);
    await prefs.setInt(_keyDailyCounterCount, _counterCount);
  }

  Future<void> _appendLog(SmsGatewayLogEntry entry) async {
    await getRecentLogs();
    final next = [entry, ...?_logs];
    if (next.length > 25) next.removeRange(25, next.length);
    _logs = next;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _keyLogs,
      next.map((e) => jsonEncode(e.toJson())).toList(),
    );
  }

  Future<SmsSendResult> sendReceiptSms({
    required String customerMobile,
    required String customerName,
    required String firmName,
    required String billNo,
    required double amountCollected,
    required double balanceRemaining,
    required String modeLabel,
    double? billTotal,
    DateTime? collectionDate,
    String? salesmanName,
    String? dedupeKey,
    List<String> extraDedupeIds = const [],
    bool forceSendEvenIfDisabled = false,
  }) async {
    final cfg = await loadConfig();
    if (!forceSendEvenIfDisabled && !cfg.enabled) {
      return const SmsSendResult(sent: false, skipped: true);
    }
    if (testSmsSender == null && !isAndroidDeviceSupported) {
      return const SmsSendResult(
        sent: false,
        skipped: true,
        error: 'SIM Auto-SMS only runs on Android APK (not web/desktop)',
      );
    }

    final sentIds = await _loadSentIds();
    final cleanKey = dedupeKey?.trim() ?? '';
    if (cleanKey.isNotEmpty && sentIds.contains(cleanKey)) {
      return const SmsSendResult(sent: false, skipped: true);
    }
    if (extraDedupeIds.isNotEmpty &&
        extraDedupeIds.every((id) => sentIds.contains(id.trim()))) {
      return const SmsSendResult(sent: false, skipped: true);
    }

    await _ensureCounterForToday();
    if (!forceSendEvenIfDisabled && _counterCount >= cfg.dailyCap) {
      return SmsSendResult(
        sent: false,
        skipped: true,
        error: 'Daily SMS limit (${cfg.dailyCap}/day) reached',
      );
    }

    final formattedPhone = formatSmsPhone(customerMobile);
    if (formattedPhone == null) {
      return const SmsSendResult(
        sent: false,
        skipped: true,
        error: 'Valid 10-digit outlet mobile number is missing',
      );
    }

    final hasPerm = await hasSmsPermission();
    if (!hasPerm) {
      return SmsSendResult(
        sent: false,
        recipientPhone: formattedPhone,
        error: 'SMS permission not granted on this Android phone',
      );
    }

    final smsText = buildCompactReceiptSms(
      firmName: firmName,
      customerName: customerName,
      billNo: billNo,
      amountCollected: amountCollected,
      balanceRemaining: balanceRemaining,
      modeLabel: modeLabel,
      billTotal: billTotal,
      collectionDate: collectionDate,
      salesmanName: salesmanName,
      includeBalance: cfg.includeBalance,
    );

    try {
      bool ok;
      if (testSmsSender != null) {
        ok = await testSmsSender!(formattedPhone, smsText);
      } else {
        final raw = await _channel.invokeMapMethod<String, dynamic>('sendSms', {
          'phone': formattedPhone,
          'message': smsText,
        });
        ok = raw?['ok'] == true;
      }

      if (ok) {
        if (cleanKey.isNotEmpty) sentIds.add(cleanKey);
        for (final extra in extraDedupeIds) {
          if (extra.trim().isNotEmpty) sentIds.add(extra.trim());
        }
        await _persistSentIds();
        await _incrementDailyCount();
        await _appendLog(
          SmsGatewayLogEntry(
            recipient: formattedPhone,
            shopName: customerName,
            billNo: billNo,
            amount: amountCollected,
            sentAt: DateTime.now(),
            sent: true,
          ),
        );
        return SmsSendResult(
          sent: true,
          recipientPhone: formattedPhone,
          messageText: smsText,
        );
      }
      await _appendLog(
        SmsGatewayLogEntry(
          recipient: formattedPhone,
          shopName: customerName,
          billNo: billNo,
          amount: amountCollected,
          sentAt: DateTime.now(),
          sent: false,
          error: 'SIM send declined',
        ),
      );
      return SmsSendResult(
        sent: false,
        recipientPhone: formattedPhone,
        messageText: smsText,
        error: 'Could not send SMS via SIM',
      );
    } catch (e) {
      await _appendLog(
        SmsGatewayLogEntry(
          recipient: formattedPhone,
          shopName: customerName,
          billNo: billNo,
          amount: amountCollected,
          sentAt: DateTime.now(),
          sent: false,
          error: e.toString(),
        ),
      );
      return SmsSendResult(
        sent: false,
        recipientPhone: formattedPhone,
        messageText: smsText,
        error: e.toString(),
      );
    }
  }

  /// Processes newly arrived remote collections on the Office Mobile SMS Gateway:
  /// - Skips historical collections collected BEFORE [SmsGatewayConfig.enabledAtEpochMs] (or older than 2 hours before enabling)
  /// - Groups split-payment legs for the same shop & bill within seconds into 1 single SMS
  Future<void> handleRemoteSyncedCollections({
    required List<CollectionModel> newCollections,
    required String? Function(String shopId) phoneForShop,
    required String Function(String shopName) formatShopName,
  }) async {
    if (newCollections.isEmpty) return;
    final cfg = await loadConfig();
    if (!cfg.enabled) return;
    if (testSmsSender == null && !isAndroidDeviceSupported) return;

    final sentIds = await _loadSentIds();
    final cutoffMs = cfg.enabledAtEpochMs > 0
        ? cfg.enabledAtEpochMs - 15000 // allow 15s clock skew
        : DateTime.now().millisecondsSinceEpoch - 60000;

    final eligible = newCollections.where((c) {
      if (sentIds.contains(c.id.trim())) return false;
      return c.collectedAt.millisecondsSinceEpoch >= cutoffMs;
    }).toList();
    if (eligible.isEmpty) return;

    // Group legs belonging to the same split payment session (same shop & bill within 10s)
    final grouped = <String, List<CollectionModel>>{};
    for (final c in eligible) {
      final timeBucket = c.collectedAt.millisecondsSinceEpoch ~/ 10000;
      final groupKey =
          '${c.shopId.trim().toLowerCase()}|${c.billNumber.trim().toLowerCase()}|$timeBucket';
      grouped.putIfAbsent(groupKey, () => <CollectionModel>[]).add(c);
    }

    for (final legs in grouped.values) {
      final first = legs.first;
      final rawPhone = phoneForShop(first.shopId);
      if (rawPhone == null || rawPhone.trim().isEmpty) continue;

      final totalAmount = legs.fold<double>(0.0, (s, e) => s + e.collectedAmount);
      final maxBillTotal = legs.fold<double>(
        0.0,
        (m, e) => e.billAmount > m ? e.billAmount : m,
      );
      final minRemaining = legs
          .map((e) => e.balanceRemaining ?? 0.0)
          .reduce((a, b) => a < b ? a : b);
      final modesText = legs.length > 1
          ? legs
                .map(
                  (e) =>
                      '${e.paymentMode.label} ${_formatAmountPlain(e.collectedAmount)}',
                )
                .join('+')
          : first.paymentMode.label;

      await sendReceiptSms(
        customerMobile: rawPhone,
        customerName: formatShopName(first.shopName),
        firmName: first.businessName,
        billNo: first.billNumber,
        amountCollected: totalAmount,
        balanceRemaining: minRemaining,
        modeLabel: modesText,
        billTotal: maxBillTotal > 0 ? maxBillTotal : null,
        collectionDate: first.collectedAt,
        salesmanName: first.salesmanName,
        dedupeKey: first.id,
        extraDedupeIds: legs.map((e) => e.id).toList(),
      );
    }
  }
}
