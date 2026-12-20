import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/collection_model.dart';
import '../utils/currency_formatter.dart';
import 'supabase_service.dart';
import 'whatsapp_cloud_service.dart';

class FreeWhatsAppConfig {
  final bool enabled;
  final String serverUrl;
  final String secretKey;
  final int dailyCap;
  final bool relayRemoteFromThisDevice;
  final int enabledAtEpochMs;

  const FreeWhatsAppConfig({
    this.enabled = false,
    this.serverUrl = 'http://localhost:8787',
    this.secretKey = 'purva_wa_free_2026',
    this.dailyCap = 90,
    this.relayRemoteFromThisDevice = false,
    this.enabledAtEpochMs = 0,
  });

  bool get isConfigured => serverUrl.trim().isNotEmpty;

  FreeWhatsAppConfig copyWith({
    bool? enabled,
    String? serverUrl,
    String? secretKey,
    int? dailyCap,
    bool? relayRemoteFromThisDevice,
    int? enabledAtEpochMs,
  }) => FreeWhatsAppConfig(
    enabled: enabled ?? this.enabled,
    serverUrl: serverUrl ?? this.serverUrl,
    secretKey: secretKey ?? this.secretKey,
    dailyCap: dailyCap ?? this.dailyCap,
    relayRemoteFromThisDevice:
        relayRemoteFromThisDevice ?? this.relayRemoteFromThisDevice,
    enabledAtEpochMs: enabledAtEpochMs ?? this.enabledAtEpochMs,
  );

  Map<String, dynamic> toCloudJson() => {
    'enabled': enabled,
    'serverUrl': serverUrl.trim(),
    'secretKey': secretKey.trim(),
    'dailyCap': dailyCap,
  };

  Map<String, dynamic> toLocalJson() => {
    ...toCloudJson(),
    'relayRemoteFromThisDevice': relayRemoteFromThisDevice,
    'enabledAtEpochMs': enabledAtEpochMs,
  };

  factory FreeWhatsAppConfig.fromJson(Map<String, dynamic> json) {
    final rawUrl = (json['serverUrl'] as String? ?? '').trim();
    final rawSecret = (json['secretKey'] as String? ?? '').trim();
    final cap = (json['dailyCap'] as num?)?.toInt() ?? 90;
    return FreeWhatsAppConfig(
      enabled: json['enabled'] == true,
      serverUrl: rawUrl.isNotEmpty ? rawUrl : 'http://localhost:8787',
      secretKey: rawSecret.isNotEmpty ? rawSecret : 'purva_wa_free_2026',
      dailyCap: cap.clamp(1, 500),
      relayRemoteFromThisDevice: json['relayRemoteFromThisDevice'] == true,
      enabledAtEpochMs: (json['enabledAtEpochMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class FreeWhatsAppHealth {
  final bool reachable;
  final bool connected;
  final String status;
  final String? phone;
  final Uint8List? qrBytes;
  final int dailySent;
  final String message;

  const FreeWhatsAppHealth({
    required this.reachable,
    required this.connected,
    required this.status,
    this.phone,
    this.qrBytes,
    this.dailySent = 0,
    required this.message,
  });
}

/// Client for the self-hosted **Free WhatsApp Web Bot** (`whatsapp_bot_server.js`)
/// running over Office Wi-Fi / Cloudflare Quick Tunnel / Oracle VM (₹0 per message).
class WhatsAppFreeService {
  WhatsAppFreeService._();
  static final WhatsAppFreeService instance = WhatsAppFreeService._();

  static const String _keyConfigLocal = 'whatsapp_free_bot_config_v1';
  static const String _keyCloudConfigId = 'cfg_whatsapp_free_bot';
  static const String _keySentIds = 'whatsapp_free_sent_ids_v1';
  static const String _keyDailyDate = 'whatsapp_free_daily_date_v1';
  static const String _keyDailyCount = 'whatsapp_free_daily_count_v1';

  @visibleForTesting
  http.Client? testHttpClient;

  FreeWhatsAppConfig? _cachedConfig;
  Set<String>? _sentDedupeIds;
  String? _counterDateKey;
  int _counterCount = 0;

  @visibleForTesting
  void resetForTest() {
    _cachedConfig = null;
    _sentDedupeIds = null;
    _counterDateKey = null;
    _counterCount = 0;
    testHttpClient = null;
  }

  static String buildFreeWhatsAppText({
    required String firmName,
    required String customerName,
    required String billNo,
    required double billTotal,
    required double amountCollected,
    required double balanceRemaining,
    required PaymentMode paymentMode,
    String? modeBreakdownText,
    required String salesmanName,
    required DateTime collectionDate,
  }) {
    final dateStr = DateFormat('dd/MM/yyyy, hh:mm a').format(collectionDate);
    final isSettled = balanceRemaining <= 0.01;
    final header = isSettled ? 'FULLY PAID' : 'PARTIAL PAYMENT';
    final cleanFirm = firmName.trim().isEmpty
        ? 'Purva Enterprises'
        : firmName.trim();
    final modeText = (modeBreakdownText != null && modeBreakdownText.trim().isNotEmpty)
        ? modeBreakdownText.trim()
        : paymentMode.label;

    return '''*Payment Receipt ($header)*
Dear ${customerName.trim()},
Payment received with thanks:
• Bill No: $billNo
• Bill Amount: ${CurrencyFormatter.format(billTotal)}
• Received: ${CurrencyFormatter.format(amountCollected)} ($modeText)
• Balance Remaining: ${CurrencyFormatter.format(balanceRemaining <= 0 ? 0 : balanceRemaining)}
• Collected By: ${salesmanName.trim()}
• Date: $dateStr

Thank you!
-$cleanFirm''';
  }

  Future<FreeWhatsAppConfig> loadConfig({bool syncCloud = true}) async {
    if (_cachedConfig != null) return _cachedConfig!;
    final prefs = await SharedPreferences.getInstance();
    var local = const FreeWhatsAppConfig();
    final raw = prefs.getString(_keyConfigLocal);
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        local = FreeWhatsAppConfig.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
      } catch (_) {}
    }

    if (syncCloud) {
      try {
        final res = await SupabaseService().fetchStringListConfigWithStatus(
          _keyCloudConfigId,
        );
        if (res.success && res.items.isNotEmpty) {
          final cloudCfg = FreeWhatsAppConfig.fromJson(
            jsonDecode(res.items.first) as Map<String, dynamic>,
          );
          local = local.copyWith(
            enabled: cloudCfg.enabled,
            serverUrl: cloudCfg.serverUrl,
            secretKey: cloudCfg.secretKey,
            dailyCap: cloudCfg.dailyCap,
          );
          await prefs.setString(
            _keyConfigLocal,
            jsonEncode(local.toLocalJson()),
          );
        }
      } catch (e) {
        debugPrint('Free WhatsApp config cloud pull notice: $e');
      }
    }

    _cachedConfig = local;
    return local;
  }

  Future<bool> saveConfig(
    FreeWhatsAppConfig config, {
    bool syncCloud = true,
  }) async {
    var finalCfg = config;
    if (finalCfg.relayRemoteFromThisDevice && finalCfg.enabledAtEpochMs <= 0) {
      finalCfg = finalCfg.copyWith(
        enabledAtEpochMs: DateTime.now().millisecondsSinceEpoch,
      );
    }
    _cachedConfig = finalCfg;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyConfigLocal, jsonEncode(finalCfg.toLocalJson()));
    if (!syncCloud) return true;
    try {
      return await SupabaseService().saveStringListConfig(
        _keyCloudConfigId,
        'Free WhatsApp Bot Config',
        [jsonEncode(finalCfg.toCloudJson())],
      );
    } catch (e) {
      debugPrint('Free WhatsApp config cloud save notice: $e');
      return false;
    }
  }

  Future<void> acknowledgeBaselineIds(Iterable<String> existingIds) async {
    final ids = await _loadSentIds();
    var added = false;
    for (final id in existingIds) {
      final clean = id.trim();
      if (clean.isNotEmpty && ids.add(clean)) added = true;
    }
    if (added) await _persistSentIds();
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
    if (prefs.getString(_keyDailyDate) == todayKey) {
      _counterDateKey = todayKey;
      _counterCount = prefs.getInt(_keyDailyCount) ?? 0;
    } else {
      _counterDateKey = todayKey;
      _counterCount = 0;
      await prefs.setString(_keyDailyDate, todayKey);
      await prefs.setInt(_keyDailyCount, 0);
    }
  }

  Future<int> getTodaySentCount() async {
    await _ensureCounterForToday();
    return _counterCount;
  }

  Future<void> _incrementDailyCount() async {
    await _ensureCounterForToday();
    _counterCount += 1;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyDailyDate, _counterDateKey!);
    await prefs.setInt(_keyDailyCount, _counterCount);
  }

  static Uint8List? _decodeQrDataUrl(String? dataUrl) {
    final s = dataUrl?.trim() ?? '';
    if (s.isEmpty) return null;
    final idx = s.indexOf('base64,');
    final b64 = idx == -1 ? s : s.substring(idx + 7);
    try {
      return base64Decode(b64);
    } catch (_) {
      return null;
    }
  }

  Future<FreeWhatsAppHealth> checkServerHealth({String? serverUrl}) async {
    final rawBase = (serverUrl ?? _cachedConfig?.serverUrl ?? '').trim();
    if (rawBase.isEmpty) {
      return const FreeWhatsAppHealth(
        reachable: false,
        connected: false,
        status: 'unconfigured',
        message: 'Enter your Office PC / Oracle VM Bot Server URL first.',
      );
    }
    final base = rawBase.replaceFirst(RegExp(r'/+$'), '');
    final ownsClient = testHttpClient == null;
    final client = testHttpClient ?? http.Client();
    try {
      final res = await client
          .get(Uri.parse('$base/health'))
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map) {
          final connected = decoded['connected'] == true;
          final status = decoded['status']?.toString() ?? 'unknown';
          final phone = decoded['phone']?.toString();
          final dailySent = (decoded['dailySent'] as num?)?.toInt() ?? 0;
          final qrBytes = _decodeQrDataUrl(decoded['qrDataUrl']?.toString());
          return FreeWhatsAppHealth(
            reachable: true,
            connected: connected,
            status: status,
            phone: phone,
            qrBytes: qrBytes,
            dailySent: dailySent,
            message: connected
                ? 'Connected to Free WhatsApp Bot (+${phone ?? "linked"})! Sent today: $dailySent'
                : (qrBytes != null
                      ? 'Bot running — scan the QR code below using WhatsApp -> Linked Devices!'
                      : 'Bot reachable (status: $status). Waiting for QR link...'),
          );
        }
      }
      return FreeWhatsAppHealth(
        reachable: true,
        connected: false,
        status: 'http_${res.statusCode}',
        message: 'Bot server returned HTTP ${res.statusCode}.',
      );
    } catch (e) {
      return FreeWhatsAppHealth(
        reachable: false,
        connected: false,
        status: 'offline',
        message:
            'Could not reach bot at $base ($e). Make sure START-WHATSAPP-BOT is running.',
      );
    } finally {
      if (ownsClient) client.close();
    }
  }

  Future<WhatsAppSendResult> sendPaymentReceipt({
    required String customerMobile,
    required String customerName,
    required String firmName,
    required String billNo,
    required double billTotal,
    required double amountCollected,
    required double balanceRemaining,
    required PaymentMode paymentMode,
    String? modeBreakdownText,
    required String salesmanName,
    required DateTime collectionDate,
    String? dedupeKey,
    List<String> extraDedupeIds = const [],
    bool forceSendEvenIfDisabled = false,
    FreeWhatsAppConfig? configOverride,
  }) async {
    final cfg = configOverride ?? await loadConfig(syncCloud: false);
    if (!forceSendEvenIfDisabled && !cfg.enabled) {
      return const WhatsAppSendResult(sent: false, skipped: true);
    }
    if (!cfg.isConfigured) {
      return const WhatsAppSendResult(
        sent: false,
        skipped: true,
        error: 'Free WhatsApp Bot Server URL is empty',
      );
    }

    final sentIds = await _loadSentIds();
    final cleanKey = dedupeKey?.trim() ?? '';
    if (cleanKey.isNotEmpty && sentIds.contains(cleanKey)) {
      return const WhatsAppSendResult(sent: false, skipped: true);
    }
    if (extraDedupeIds.isNotEmpty &&
        extraDedupeIds.every((id) => sentIds.contains(id.trim()))) {
      return const WhatsAppSendResult(sent: false, skipped: true);
    }

    await _ensureCounterForToday();
    if (!forceSendEvenIfDisabled && _counterCount >= cfg.dailyCap) {
      return WhatsAppSendResult(
        sent: false,
        skipped: true,
        error: 'Daily Free WhatsApp cap (${cfg.dailyCap}/day) reached',
      );
    }

    final toPhone = WhatsAppCloudService.normalizeIndianPhone(customerMobile);
    if (toPhone == null) {
      return const WhatsAppSendResult(
        sent: false,
        skipped: true,
        error: 'Valid 10-digit outlet phone number missing',
      );
    }

    final text = buildFreeWhatsAppText(
      firmName: firmName,
      customerName: customerName,
      billNo: billNo,
      billTotal: billTotal,
      amountCollected: amountCollected,
      balanceRemaining: balanceRemaining,
      paymentMode: paymentMode,
      modeBreakdownText: modeBreakdownText,
      salesmanName: salesmanName,
      collectionDate: collectionDate,
    );

    final base = cfg.serverUrl.trim().replaceFirst(RegExp(r'/+$'), '');
    final ownsClient = testHttpClient == null;
    final client = testHttpClient ?? http.Client();
    try {
      final res = await client
          .post(
            Uri.parse('$base/send'),
            headers: {
              'Content-Type': 'application/json',
              'x-purva-key': cfg.secretKey.trim(),
            },
            body: jsonEncode({
              'to': toPhone,
              'message': text,
              if (cleanKey.isNotEmpty) 'dedupeKey': cleanKey,
            }),
          )
          .timeout(const Duration(seconds: 20));

      Map<String, dynamic> decoded = const {};
      try {
        final raw = jsonDecode(res.body);
        if (raw is Map<String, dynamic>) decoded = raw;
      } catch (_) {}

      if (res.statusCode >= 200 && res.statusCode < 300 && decoded['ok'] == true) {
        if (cleanKey.isNotEmpty) sentIds.add(cleanKey);
        for (final extra in extraDedupeIds) {
          if (extra.trim().isNotEmpty) sentIds.add(extra.trim());
        }
        await _persistSentIds();
        await _incrementDailyCount();
        return WhatsAppSendResult(
          sent: true,
          messageId: decoded['messageId']?.toString(),
          recipientPhone: toPhone,
        );
      }
      return WhatsAppSendResult(
        sent: false,
        recipientPhone: toPhone,
        error: decoded['error']?.toString() ?? 'HTTP ${res.statusCode}',
      );
    } catch (e) {
      return WhatsAppSendResult(
        sent: false,
        recipientPhone: toPhone,
        error: e.toString(),
      );
    } finally {
      if (ownsClient) client.close();
    }
  }

  Future<void> handleRemoteSyncedCollections({
    required List<CollectionModel> newCollections,
    required String? Function(String shopId) phoneForShop,
    required String Function(String shopName) formatShopName,
  }) async {
    if (newCollections.isEmpty) return;
    final cfg = await loadConfig(syncCloud: false);
    if (!cfg.enabled || !cfg.relayRemoteFromThisDevice || !cfg.isConfigured) {
      return;
    }

    final sentIds = await _loadSentIds();
    final cutoffMs = cfg.enabledAtEpochMs > 0
        ? cfg.enabledAtEpochMs - 15000
        : DateTime.now().millisecondsSinceEpoch - 60000;

    final eligible = newCollections.where((c) {
      if (sentIds.contains(c.id.trim())) return false;
      return c.collectedAt.millisecondsSinceEpoch >= cutoffMs;
    }).toList();
    if (eligible.isEmpty) return;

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
      final minRemaining = legs
          .map((e) => e.balanceRemaining ?? 0.0)
          .reduce((a, b) => a < b ? a : b);
      final modesText = legs.length > 1
          ? legs
                .map(
                  (e) =>
                      '${e.paymentMode.label} ${CurrencyFormatter.format(e.collectedAmount)}',
                )
                .join(' + ')
          : null;

      await sendPaymentReceipt(
        customerMobile: rawPhone,
        customerName: formatShopName(first.shopName),
        firmName: first.businessName,
        billNo: first.billNumber,
        billTotal: first.billAmount,
        amountCollected: totalAmount,
        balanceRemaining: minRemaining,
        paymentMode: first.paymentMode,
        modeBreakdownText: modesText,
        salesmanName: first.salesmanName,
        collectionDate: first.collectedAt,
        dedupeKey: first.id,
        extraDedupeIds: legs.map((e) => e.id).toList(),
        configOverride: cfg,
      );
    }
  }
}
