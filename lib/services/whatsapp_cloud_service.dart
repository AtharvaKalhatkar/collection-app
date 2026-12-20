import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/payment_mode.dart';
import '../utils/currency_formatter.dart';
import 'r2_storage_service.dart';
import 'supabase_service.dart';

class WhatsAppOfficialConfig {
  final bool enabled;
  final bool useWorkerProxy;
  final String workerUrl;
  final String workerSecret;
  final String phoneNumberId;
  final String accessToken;
  final String templateName;
  final String templateLang;

  const WhatsAppOfficialConfig({
    this.enabled = false,
    this.useWorkerProxy = true,
    this.workerUrl = R2StorageService.workerBaseUrl,
    this.workerSecret = R2StorageService.uploadSecret,
    this.phoneNumberId = '',
    this.accessToken = '',
    this.templateName = 'purva_payment_receipt',
    this.templateLang = 'en',
  });

  bool get isWorkerModeReady =>
      useWorkerProxy && workerUrl.trim().isNotEmpty;

  bool get isDirectModeReady =>
      !useWorkerProxy &&
      phoneNumberId.trim().isNotEmpty &&
      accessToken.trim().isNotEmpty;

  bool get isConfigured =>
      templateName.trim().isNotEmpty &&
      (isWorkerModeReady || isDirectModeReady);

  WhatsAppOfficialConfig copyWith({
    bool? enabled,
    bool? useWorkerProxy,
    String? workerUrl,
    String? workerSecret,
    String? phoneNumberId,
    String? accessToken,
    String? templateName,
    String? templateLang,
  }) => WhatsAppOfficialConfig(
    enabled: enabled ?? this.enabled,
    useWorkerProxy: useWorkerProxy ?? this.useWorkerProxy,
    workerUrl: workerUrl ?? this.workerUrl,
    workerSecret: workerSecret ?? this.workerSecret,
    phoneNumberId: phoneNumberId ?? this.phoneNumberId,
    accessToken: accessToken ?? this.accessToken,
    templateName: templateName ?? this.templateName,
    templateLang: templateLang ?? this.templateLang,
  );

  /// Public/cloud-syncable subset (never leaks Meta [accessToken] to Supabase!).
  Map<String, dynamic> toCloudJson() => {
    'enabled': enabled,
    'useWorkerProxy': useWorkerProxy,
    'workerUrl': workerUrl.trim(),
    'templateName': templateName.trim(),
    'templateLang': templateLang.trim(),
  };

  Map<String, dynamic> toLocalJson() => {
    ...toCloudJson(),
    'workerSecret': workerSecret.trim(),
    'phoneNumberId': phoneNumberId.trim(),
    'accessToken': accessToken.trim(),
  };

  factory WhatsAppOfficialConfig.fromJson(Map<String, dynamic> json) {
    final rawUrl = (json['workerUrl'] as String? ?? '').trim();
    final rawSecret = (json['workerSecret'] as String? ?? '').trim();
    final rawTpl = (json['templateName'] as String? ?? '').trim();
    final rawLang = (json['templateLang'] as String? ?? '').trim();
    return WhatsAppOfficialConfig(
      enabled: json['enabled'] == true,
      useWorkerProxy: json['useWorkerProxy'] != false,
      workerUrl: rawUrl.isNotEmpty ? rawUrl : R2StorageService.workerBaseUrl,
      workerSecret: rawSecret.isNotEmpty
          ? rawSecret
          : R2StorageService.uploadSecret,
      phoneNumberId: (json['phoneNumberId'] as String? ?? '').trim(),
      accessToken: (json['accessToken'] as String? ?? '').trim(),
      templateName: rawTpl.isNotEmpty ? rawTpl : 'purva_payment_receipt',
      templateLang: rawLang.isNotEmpty ? rawLang : 'en',
    );
  }
}

class WhatsAppSendResult {
  final bool sent;
  final bool skipped;
  final String? messageId;
  final String? error;
  final String? recipientPhone;

  const WhatsAppSendResult({
    required this.sent,
    this.skipped = false,
    this.messageId,
    this.error,
    this.recipientPhone,
  });
}

/// Official Meta WhatsApp Business Cloud API service supporting both:
/// 1. **Cloudflare Worker Proxy** (`purva-photos` Worker keeping `WHATSAPP_TOKEN` in Worker secrets), and
/// 2. **Direct Meta Graph API v22.0** (`phoneNumberId` + permanent `accessToken`).
///
/// Sends approved Utility payment receipts (`purva_payment_receipt`, ₹0.115 + GST/msg in India)
/// automatically in the background without blocking offline collection saves.
class WhatsAppCloudService {
  WhatsAppCloudService._();
  static final WhatsAppCloudService instance = WhatsAppCloudService._();

  static const String _keyConfigLocal = 'whatsapp_official_config_v1';
  static const String _keyCloudConfigId = 'cfg_whatsapp_official';

  /// Utility template recommended for Meta WhatsApp Manager approval (zero marketing phrasing).
  static const String recommendedUtilityTemplateName = 'purva_payment_receipt';
  static const String recommendedUtilityTemplateBody =
      'Payment Receipt ({{1}})\n'
      'Dear {{2}}, received {{3}} via {{4}} for Bill #{{5}}.\n'
      'Balance Due: {{6}}\n'
      'Collected By: {{7}}. Thank you!';

  http.Client? testHttpClient;
  WhatsAppOfficialConfig? _cachedConfig;
  final Set<String> _sentDedupeKeys = <String>{};
  final Map<String, WhatsAppSendResult> _resultsByDedupeKey = {};

  /// Normalizes any Indian outlet phone string (even multi-number strings like
  /// `"9822001122, 9822003344"`) into E.164 digits (`91XXXXXXXXXX`) expected by Meta Cloud API.
  static String? normalizeIndianPhone(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final candidates = trimmed.split(RegExp(r'[,;/|]+'));
    for (final candidate in candidates) {
      var digits = candidate.replaceAll(RegExp(r'[^0-9]'), '');
      if (digits.startsWith('00')) {
        digits = digits.substring(2);
      }
      if (digits.length == 11 && digits.startsWith('0')) {
        digits = '91${digits.substring(1)}';
      } else if (digits.length == 10 && RegExp(r'^[6-9]').hasMatch(digits)) {
        digits = '91$digits';
      } else if (digits.length == 10) {
        digits = '91$digits';
      }
      if (digits.length >= 12 && digits.length <= 15) {
        return digits;
      }
    }
    return null;
  }

  /// Builds the exact 7 Meta Utility template `body` parameters matching
  /// [recommendedUtilityTemplateBody].
  static List<String> buildReceiptParameters({
    required String firmName,
    required String customerName,
    required String billNo,
    required double amountCollected,
    required double balanceRemaining,
    required String modeLabel,
    required String salesmanName,
    required DateTime collectionDate,
  }) {
    final isSettled = balanceRemaining <= 0.01;
    final statusTag = isSettled ? 'FULLY PAID' : 'PARTIAL PAYMENT';
    final cleanFirm = firmName.trim().isEmpty
        ? 'Purva Enterprises'
        : firmName.trim();
    final cleanShop = customerName.trim().isEmpty
        ? 'Valued Customer'
        : customerName.trim();
    final cleanBill = billNo.trim().isEmpty ? '-' : billNo.trim();
    final cleanMode = modeLabel.trim().isEmpty ? 'Cash' : modeLabel.trim();
    final balText = isSettled
        ? '₹0 (Settled)'
        : CurrencyFormatter.format(balanceRemaining);
    final collector = salesmanName.trim().isEmpty
        ? 'Staff'
        : salesmanName.trim();
    final dateStr = DateFormat('dd MMM yyyy, hh:mm a').format(collectionDate);

    return [
      '$cleanFirm - $statusTag',
      cleanShop,
      CurrencyFormatter.format(amountCollected),
      cleanMode,
      cleanBill,
      balText,
      '$collector on $dateStr',
    ];
  }

  WhatsAppSendResult? lastResultForKey(String? dedupeKey) {
    final clean = dedupeKey?.trim() ?? '';
    if (clean.isEmpty) return null;
    return _resultsByDedupeKey[clean];
  }

  @visibleForTesting
  void resetForTest() {
    _cachedConfig = null;
    _sentDedupeKeys.clear();
    _resultsByDedupeKey.clear();
    testHttpClient = null;
  }

  Future<WhatsAppOfficialConfig> loadConfig({bool syncCloud = true}) async {
    if (_cachedConfig != null) return _cachedConfig!;
    final prefs = await SharedPreferences.getInstance();
    WhatsAppOfficialConfig local = const WhatsAppOfficialConfig();
    final raw = prefs.getString(_keyConfigLocal);
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        local = WhatsAppOfficialConfig.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
      } catch (_) {}
    }

    if (syncCloud) {
      try {
        final cloudRes = await SupabaseService()
            .fetchStringListConfigWithStatus(_keyCloudConfigId);
        if (cloudRes.success && cloudRes.items.isNotEmpty) {
          final cloudMap =
              jsonDecode(cloudRes.items.first) as Map<String, dynamic>;
          final cloudCfg = WhatsAppOfficialConfig.fromJson(cloudMap);
          local = local.copyWith(
            enabled: cloudCfg.enabled,
            useWorkerProxy: cloudCfg.useWorkerProxy,
            workerUrl: cloudCfg.workerUrl,
            templateName: cloudCfg.templateName,
            templateLang: cloudCfg.templateLang,
          );
          await prefs.setString(
            _keyConfigLocal,
            jsonEncode(local.toLocalJson()),
          );
        }
      } catch (e) {
        debugPrint('WhatsApp config cloud pull notice: $e');
      }
    }

    _cachedConfig = local;
    return local;
  }

  Future<bool> saveConfig(
    WhatsAppOfficialConfig config, {
    bool syncCloud = true,
  }) async {
    _cachedConfig = config;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyConfigLocal, jsonEncode(config.toLocalJson()));
    if (!syncCloud) return true;
    try {
      return await SupabaseService().saveStringListConfig(
        _keyCloudConfigId,
        'Official WhatsApp Receipt Config',
        [jsonEncode(config.toCloudJson())],
      );
    } catch (e) {
      debugPrint('WhatsApp config cloud save notice: $e');
      return false;
    }
  }

  /// Checks whether the Cloudflare Worker has `WHATSAPP_TOKEN` + `WHATSAPP_PHONE_ID` configured.
  Future<({bool reachable, bool configured, String message})> checkWorkerStatus({
    String? workerUrl,
  }) async {
    final base = (workerUrl ?? _cachedConfig?.workerUrl ?? R2StorageService.workerBaseUrl)
        .trim()
        .replaceFirst(RegExp(r'/+$'), '');
    final ownsClient = testHttpClient == null;
    final client = testHttpClient ?? http.Client();
    try {
      final res = await client
          .get(Uri.parse('$base/whatsapp/health'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map) {
          final configured = data['configured'] == true;
          return (
            reachable: true,
            configured: configured,
            message: configured
                ? 'Worker online & Meta WhatsApp secrets are configured!'
                : 'Worker reachable, but WHATSAPP_PHONE_ID / WHATSAPP_TOKEN secrets are not set yet on Cloudflare.',
          );
        }
      }
      return (
        reachable: true,
        configured: false,
        message: 'Worker returned HTTP ${res.statusCode}. Update Worker script first.',
      );
    } catch (e) {
      return (
        reachable: false,
        configured: false,
        message: 'Could not reach Worker: $e',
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
    required double amountCollected,
    required double balanceRemaining,
    required PaymentMode paymentMode,
    String? modeBreakdownText,
    required String salesmanName,
    required DateTime collectionDate,
    String? dedupeKey,
    bool forceSendEvenIfDisabled = false,
    WhatsAppOfficialConfig? configOverride,
  }) async {
    final cleanKey = dedupeKey?.trim() ?? '';
    if (cleanKey.isNotEmpty && _sentDedupeKeys.contains(cleanKey)) {
      return _resultsByDedupeKey[cleanKey] ??
          const WhatsAppSendResult(sent: false, skipped: true);
    }

    final cfg = configOverride ?? await loadConfig(syncCloud: false);
    if (!forceSendEvenIfDisabled && !cfg.enabled) {
      return const WhatsAppSendResult(sent: false, skipped: true);
    }
    if (!cfg.isConfigured) {
      return const WhatsAppSendResult(
        sent: false,
        skipped: true,
        error: 'Official WhatsApp API not configured',
      );
    }

    final toPhone = normalizeIndianPhone(customerMobile);
    if (toPhone == null) {
      return const WhatsAppSendResult(
        sent: false,
        skipped: true,
        error: 'Outlet phone number is missing or invalid',
      );
    }

    final params = buildReceiptParameters(
      firmName: firmName,
      customerName: customerName,
      billNo: billNo,
      amountCollected: amountCollected,
      balanceRemaining: balanceRemaining,
      modeLabel: modeBreakdownText ?? paymentMode.label,
      salesmanName: salesmanName,
      collectionDate: collectionDate,
    );

    final ownsClient = testHttpClient == null;
    final client = testHttpClient ?? http.Client();
    try {
      final http.Response res;
      if (cfg.useWorkerProxy) {
        final base = cfg.workerUrl.trim().replaceFirst(RegExp(r'/+$'), '');
        res = await client
            .post(
              Uri.parse('$base/whatsapp/receipt'),
              headers: {
                'Content-Type': 'application/json',
                'x-purva-key': cfg.workerSecret.trim(),
              },
              body: jsonEncode({
                'to': toPhone,
                'templateName': cfg.templateName.trim(),
                'templateLang': cfg.templateLang.trim(),
                'parameters': params,
              }),
            )
            .timeout(const Duration(seconds: 15));
      } else {
        final phoneId = Uri.encodeComponent(cfg.phoneNumberId.trim());
        res = await client
            .post(
              Uri.parse('https://graph.facebook.com/v22.0/$phoneId/messages'),
              headers: {
                'Content-Type': 'application/json',
                'Authorization': 'Bearer ${cfg.accessToken.trim()}',
              },
              body: jsonEncode({
                'messaging_product': 'whatsapp',
                'recipient_type': 'individual',
                'to': toPhone,
                'type': 'template',
                'template': {
                  'name': cfg.templateName.trim(),
                  'language': {'code': cfg.templateLang.trim()},
                  'components': [
                    {
                      'type': 'body',
                      'parameters': [
                        for (final p in params) {'type': 'text', 'text': p},
                      ],
                    },
                  ],
                },
              }),
            )
            .timeout(const Duration(seconds: 15));
      }

      Map<String, dynamic> decoded = const {};
      try {
        final rawBody = jsonDecode(res.body);
        if (rawBody is Map<String, dynamic>) decoded = rawBody;
      } catch (_) {}

      if (res.statusCode >= 200 && res.statusCode < 300) {
        String? messageId = decoded['messageId']?.toString();
        if (messageId == null && decoded['messages'] is List) {
          final msgs = decoded['messages'] as List;
          if (msgs.isNotEmpty && msgs.first is Map) {
            messageId = (msgs.first as Map)['id']?.toString();
          }
        }
        final result = WhatsAppSendResult(
          sent: true,
          messageId: messageId,
          recipientPhone: toPhone,
        );
        if (cleanKey.isNotEmpty) {
          _sentDedupeKeys.add(cleanKey);
          _resultsByDedupeKey[cleanKey] = result;
        }
        return result;
      }

      final errMsg =
          decoded['error'] is Map
              ? (decoded['error'] as Map)['message']?.toString()
              : decoded['error']?.toString();
      final result = WhatsAppSendResult(
        sent: false,
        recipientPhone: toPhone,
        error: errMsg?.isNotEmpty == true ? errMsg : 'HTTP ${res.statusCode}',
      );
      if (cleanKey.isNotEmpty) {
        _resultsByDedupeKey[cleanKey] = result;
      }
      return result;
    } catch (e) {
      final result = WhatsAppSendResult(
        sent: false,
        recipientPhone: toPhone,
        error: e.toString(),
      );
      if (cleanKey.isNotEmpty) {
        _resultsByDedupeKey[cleanKey] = result;
      }
      return result;
    } finally {
      if (ownsClient) client.close();
    }
  }
}
