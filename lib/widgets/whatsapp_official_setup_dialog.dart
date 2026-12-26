import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/payment_mode.dart';
import '../providers/collection_provider.dart';
import '../services/r2_storage_service.dart';
import '../services/sms_gateway_service.dart';
import '../services/whatsapp_cloud_service.dart';
import '../services/whatsapp_free_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/theme.dart';

class WhatsAppOfficialSetupDialog extends StatefulWidget {
  final int initialTabIndex;

  const WhatsAppOfficialSetupDialog({super.key, this.initialTabIndex = 0});

  static Future<void> show(BuildContext context, {int initialTabIndex = 0}) {
    return showDialog<void>(
      context: context,
      builder: (_) =>
          WhatsAppOfficialSetupDialog(initialTabIndex: initialTabIndex),
    );
  }

  @override
  State<WhatsAppOfficialSetupDialog> createState() =>
      _WhatsAppOfficialSetupDialogState();
}

class _WhatsAppOfficialSetupDialogState
    extends State<WhatsAppOfficialSetupDialog> {
  final _workerUrlCtrl = TextEditingController();
  final _workerSecretCtrl = TextEditingController();
  final _phoneIdCtrl = TextEditingController();
  final _accessTokenCtrl = TextEditingController();
  final _templateNameCtrl = TextEditingController();
  final _templateLangCtrl = TextEditingController();
  final _testPhoneCtrl = TextEditingController();

  final _smsDailyCapCtrl = TextEditingController();
  final _smsTestPhoneCtrl = TextEditingController();

  final _freeWaUrlCtrl = TextEditingController();
  final _freeWaSecretCtrl = TextEditingController();
  final _freeWaCapCtrl = TextEditingController();
  final _freeWaTestPhoneCtrl = TextEditingController();

  late int _activeTab;
  bool _loading = true;
  bool _saving = false;
  bool _testing = false;
  bool _checkingWorker = false;
  bool _enabled = false;
  bool _useWorkerProxy = true;
  bool _obscureToken = true;
  String? _statusMessage;
  bool _statusIsError = false;

  bool _smsEnabled = false;
  int _smsEnabledAtMs = 0;
  bool _smsIncludeBalance = true;
  bool _smsHasPermission = false;
  int _smsTodaySent = 0;
  bool _smsTesting = false;
  bool _smsSaving = false;
  String? _smsStatusMessage;
  bool _smsStatusIsError = false;
  List<SmsGatewayLogEntry> _smsLogs = const [];

  bool _freeWaEnabled = false;
  bool _freeWaRelayRemote = false;
  int _freeWaEnabledAtMs = 0;
  int _freeWaTodaySent = 0;
  bool _freeWaChecking = false;
  bool _freeWaTesting = false;
  bool _freeWaSaving = false;
  String? _freeWaStatusMessage;
  bool _freeWaStatusIsError = false;
  Uint8List? _freeWaQrBytes;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTabIndex.clamp(0, 2);
    _loadInitial();
  }

  Future<void> _loadInitial() async {
    try {
      final cfg = await WhatsAppCloudService.instance.loadConfig(
        syncCloud: true,
      );
      final freeCfg = await WhatsAppFreeService.instance.loadConfig(
        syncCloud: true,
      );
      final freeToday = await WhatsAppFreeService.instance.getTodaySentCount();
      final smsCfg = await SmsGatewayService.instance.loadConfig();
      final hasSmsPerm = await SmsGatewayService.instance.hasSmsPermission();
      final todayCount = await SmsGatewayService.instance.getTodaySentCount();
      final logs = await SmsGatewayService.instance.getRecentLogs();
      if (!mounted) return;
      setState(() {
        _enabled = cfg.enabled;
        _useWorkerProxy = cfg.useWorkerProxy;
        _workerUrlCtrl.text = cfg.workerUrl;
        _workerSecretCtrl.text = cfg.workerSecret;
        _phoneIdCtrl.text = cfg.phoneNumberId;
        _accessTokenCtrl.text = cfg.accessToken;
        _templateNameCtrl.text = cfg.templateName;
        _templateLangCtrl.text = cfg.templateLang;

        _smsEnabled = smsCfg.enabled;
        _smsEnabledAtMs = smsCfg.enabledAtEpochMs;
        _smsIncludeBalance = smsCfg.includeBalance;
        _smsDailyCapCtrl.text = '${smsCfg.dailyCap}';
        _smsHasPermission = hasSmsPerm;
        _smsTodaySent = todayCount;
        _smsLogs = logs;

        _freeWaEnabled = freeCfg.enabled;
        _freeWaRelayRemote = freeCfg.relayRemoteFromThisDevice;
        _freeWaEnabledAtMs = freeCfg.enabledAtEpochMs;
        _freeWaUrlCtrl.text = freeCfg.serverUrl;
        _freeWaSecretCtrl.text = freeCfg.secretKey;
        _freeWaCapCtrl.text = '${freeCfg.dailyCap}';
        _freeWaTodaySent = freeToday;
      });
    } catch (e) {
      debugPrint('Receipt settings load notice: $e');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  void dispose() {
    _workerUrlCtrl.dispose();
    _workerSecretCtrl.dispose();
    _phoneIdCtrl.dispose();
    _accessTokenCtrl.dispose();
    _templateNameCtrl.dispose();
    _templateLangCtrl.dispose();
    _testPhoneCtrl.dispose();
    _smsDailyCapCtrl.dispose();
    _smsTestPhoneCtrl.dispose();
    _freeWaUrlCtrl.dispose();
    _freeWaSecretCtrl.dispose();
    _freeWaCapCtrl.dispose();
    _freeWaTestPhoneCtrl.dispose();
    super.dispose();
  }

  WhatsAppOfficialConfig _buildConfigFromFields() => WhatsAppOfficialConfig(
    enabled: _enabled,
    useWorkerProxy: _useWorkerProxy,
    workerUrl: _workerUrlCtrl.text.trim().isNotEmpty
        ? _workerUrlCtrl.text.trim()
        : R2StorageService.workerBaseUrl,
    workerSecret: _workerSecretCtrl.text.trim().isNotEmpty
        ? _workerSecretCtrl.text.trim()
        : R2StorageService.uploadSecret,
    phoneNumberId: _phoneIdCtrl.text.trim(),
    accessToken: _accessTokenCtrl.text.trim(),
    templateName: _templateNameCtrl.text.trim().isNotEmpty
        ? _templateNameCtrl.text.trim()
        : WhatsAppCloudService.recommendedUtilityTemplateName,
    templateLang: _templateLangCtrl.text.trim().isNotEmpty
        ? _templateLangCtrl.text.trim()
        : 'en',
  );

  SmsGatewayConfig _buildSmsConfigFromFields() {
    final cap = (int.tryParse(_smsDailyCapCtrl.text.trim()) ?? 95).clamp(
      1,
      500,
    );
    return SmsGatewayConfig(
      enabled: _smsEnabled,
      enabledAtEpochMs: _smsEnabled
          ? (_smsEnabledAtMs > 0
                ? _smsEnabledAtMs
                : DateTime.now().millisecondsSinceEpoch)
          : 0,
      dailyCap: cap,
      includeBalance: _smsIncludeBalance,
    );
  }

  Future<void> _checkWorker() async {
    setState(() {
      _checkingWorker = true;
      _statusMessage = null;
    });
    final res = await WhatsAppCloudService.instance.checkWorkerStatus(
      workerUrl: _workerUrlCtrl.text.trim(),
    );
    if (!mounted) return;
    setState(() {
      _checkingWorker = false;
      _statusMessage = res.message;
      _statusIsError = !res.reachable || !res.configured;
    });
  }

  Future<void> _sendTestReceipt() async {
    final phone = _testPhoneCtrl.text.trim();
    if (WhatsAppCloudService.normalizeIndianPhone(phone) == null) {
      setState(() {
        _statusMessage = 'Enter a valid 10-digit WhatsApp test number first.';
        _statusIsError = true;
      });
      return;
    }
    setState(() {
      _testing = true;
      _statusMessage = null;
    });
    final cfg = _buildConfigFromFields();
    final res = await WhatsAppCloudService.instance.sendPaymentReceipt(
      customerMobile: phone,
      customerName: 'Test Store (Purva Check)',
      firmName: 'Purva Enterprises',
      billNo: 'TEST-001',
      amountCollected: 500,
      balanceRemaining: 250,
      paymentMode: PaymentMode.upi,
      salesmanName: 'Office Admin',
      collectionDate: DateTime.now(),
      forceSendEvenIfDisabled: true,
      configOverride: cfg,
    );
    if (!mounted) return;
    setState(() {
      _testing = false;
      if (res.sent) {
        _statusIsError = false;
        _statusMessage =
            'Sent official WhatsApp test message to +${res.recipientPhone}! ID: ${res.messageId ?? "OK"}';
      } else {
        _statusIsError = true;
        _statusMessage = res.error ?? 'Failed to send test WhatsApp message.';
      }
    });
  }

  Future<void> _grantSmsPermission() async {
    final granted = await SmsGatewayService.instance.requestSmsPermission();
    if (!mounted) return;
    setState(() {
      _smsHasPermission = granted;
      _smsStatusIsError = !granted;
      _smsStatusMessage = granted
          ? 'SEND_SMS permission granted on this Android phone!'
          : 'SMS permission was declined. Allow SMS permission in Android App Settings.';
    });
  }

  Future<void> _toggleSmsEnabled(bool nextValue) async {
    if (!nextValue) {
      setState(() {
        _smsEnabled = false;
        _smsStatusMessage = null;
      });
      return;
    }
    if (!SmsGatewayService.instance.isAndroidDeviceSupported) {
      setState(() {
        _smsEnabled = false;
        _smsStatusIsError = true;
        _smsStatusMessage =
            'Browser / Desktop cannot send SIM SMS directly. Install & open PurvaEnterprises.apk on your Office Android phone and enable this toggle there.';
      });
      return;
    }
    var granted = _smsHasPermission;
    if (!granted) {
      granted = await SmsGatewayService.instance.requestSmsPermission();
    }
    if (!mounted) return;
    if (!granted) {
      setState(() {
        _smsEnabled = false;
        _smsHasPermission = false;
        _smsStatusIsError = true;
        _smsStatusMessage =
            'Please allow SEND_SMS permission on this Android phone first.';
      });
      return;
    }
    setState(() {
      _smsHasPermission = true;
      _smsEnabled = true;
      if (_smsEnabledAtMs <= 0) {
        _smsEnabledAtMs = DateTime.now().millisecondsSinceEpoch;
      }
      _smsStatusIsError = false;
      _smsStatusMessage =
          'Ready! Tap Save to start sending SIM receipt SMS for all new payments.';
    });
  }

  Future<void> _sendTestSms() async {
    final phone = _smsTestPhoneCtrl.text.trim();
    if (SmsGatewayService.formatSmsPhone(phone) == null) {
      setState(() {
        _smsStatusIsError = true;
        _smsStatusMessage = 'Enter a valid 10-digit mobile number first.';
      });
      return;
    }
    setState(() {
      _smsTesting = true;
      _smsStatusMessage = null;
    });
    // Persist latest toggle/balance options first so preview & send match
    await SmsGatewayService.instance.saveConfig(_buildSmsConfigFromFields());
    final res = await SmsGatewayService.instance.sendReceiptSms(
      customerMobile: phone,
      customerName: 'Shree Sai Medical',
      firmName: 'Purva Enterprises',
      billNo: 'PE-2612-001',
      billTotal: 750,
      amountCollected: 500,
      balanceRemaining: _smsIncludeBalance ? 250 : 0,
      modeLabel: 'UPI',
      collectionDate: DateTime.now(),
      salesmanName: 'Akash',
      forceSendEvenIfDisabled: true,
    );
    final count = await SmsGatewayService.instance.getTodaySentCount();
    final logs = await SmsGatewayService.instance.getRecentLogs();
    if (!mounted) return;
    setState(() {
      _smsTesting = false;
      _smsTodaySent = count;
      _smsLogs = logs;
      if (res.sent) {
        _smsStatusIsError = false;
        _smsStatusMessage =
            'Test SMS sent via SIM to ${res.recipientPhone}! (${res.messageText?.length ?? 0} chars)';
      } else {
        _smsStatusIsError = true;
        _smsStatusMessage = res.error ?? 'Failed to send SMS.';
      }
    });
  }

  FreeWhatsAppConfig _buildFreeWaConfigFromFields() {
    final cap = (int.tryParse(_freeWaCapCtrl.text.trim()) ?? 90).clamp(1, 500);
    final url = _freeWaUrlCtrl.text.trim();
    final sec = _freeWaSecretCtrl.text.trim();
    return FreeWhatsAppConfig(
      enabled: _freeWaEnabled,
      serverUrl: url.isNotEmpty ? url : 'http://localhost:8787',
      secretKey: sec.isNotEmpty ? sec : 'purva_wa_free_2026',
      dailyCap: cap,
      relayRemoteFromThisDevice: _freeWaRelayRemote,
      enabledAtEpochMs: _freeWaRelayRemote
          ? (_freeWaEnabledAtMs > 0
                ? _freeWaEnabledAtMs
                : DateTime.now().millisecondsSinceEpoch)
          : 0,
    );
  }

  Future<void> _checkFreeWaBot() async {
    setState(() {
      _freeWaChecking = true;
      _freeWaStatusMessage = null;
      _freeWaQrBytes = null;
    });
    final health = await WhatsAppFreeService.instance.checkServerHealth(
      serverUrl: _freeWaUrlCtrl.text.trim(),
    );
    if (!mounted) return;
    setState(() {
      _freeWaChecking = false;
      _freeWaTodaySent = health.dailySent > 0 ? health.dailySent : _freeWaTodaySent;
      _freeWaQrBytes = health.qrBytes;
      _freeWaStatusMessage = health.message;
      _freeWaStatusIsError = !health.reachable;
    });
  }

  Future<void> _sendTestFreeWa() async {
    final phone = _freeWaTestPhoneCtrl.text.trim();
    if (WhatsAppCloudService.normalizeIndianPhone(phone) == null) {
      setState(() {
        _freeWaStatusIsError = true;
        _freeWaStatusMessage = 'Enter a valid 10-digit WhatsApp test number first.';
      });
      return;
    }
    setState(() {
      _freeWaTesting = true;
      _freeWaStatusMessage = null;
    });
    final cfg = _buildFreeWaConfigFromFields();
    final res = await WhatsAppFreeService.instance.sendPaymentReceipt(
      customerMobile: phone,
      customerName: 'Test Store (Purva Check)',
      firmName: 'Purva Enterprises',
      billNo: 'TEST-FREE-1',
      billTotal: 750,
      amountCollected: 500,
      balanceRemaining: 250,
      paymentMode: PaymentMode.upi,
      salesmanName: 'Office Admin',
      collectionDate: DateTime.now(),
      forceSendEvenIfDisabled: true,
      configOverride: cfg,
    );
    final count = await WhatsAppFreeService.instance.getTodaySentCount();
    if (!mounted) return;
    setState(() {
      _freeWaTesting = false;
      _freeWaTodaySent = count;
      if (res.sent) {
        _freeWaStatusIsError = false;
        _freeWaStatusMessage =
            'Free WhatsApp test queued/sent to +${res.recipientPhone}! ID: ${res.messageId ?? "OK"}';
      } else {
        _freeWaStatusIsError = true;
        _freeWaStatusMessage = res.error ?? 'Failed to reach Free WhatsApp Bot.';
      }
    });
  }

  Future<void> _saveCurrentTab() async {
    if (_activeTab == 2) {
      setState(() => _freeWaSaving = true);
      final cfg = _buildFreeWaConfigFromFields();
      final synced = await WhatsAppFreeService.instance.saveConfig(cfg);
      if (cfg.enabled && cfg.relayRemoteFromThisDevice && mounted) {
        try {
          final existingIds = context
              .read<CollectionProvider>()
              .collections
              .map((c) => c.id);
          await WhatsAppFreeService.instance.acknowledgeBaselineIds(
            existingIds,
          );
        } catch (_) {}
      }
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            synced
                ? (cfg.enabled
                      ? 'Free WhatsApp Bot enabled & synced across devices!'
                      : 'Free WhatsApp Bot settings saved.')
                : 'Saved locally (offline — will sync later).',
          ),
          backgroundColor: cfg.enabled ? const Color(0xFF047857) : null,
        ),
      );
      return;
    }

    if (_activeTab == 1) {
      setState(() => _smsSaving = true);
      final cfg = _buildSmsConfigFromFields();
      await SmsGatewayService.instance.saveConfig(cfg);
      if (cfg.enabled && mounted) {
        try {
          final existingIds = context
              .read<CollectionProvider>()
              .collections
              .map((c) => c.id);
          await SmsGatewayService.instance.acknowledgeBaselineIds(existingIds);
        } catch (_) {}
      }
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            cfg.enabled
                ? 'Office Mobile Auto-SMS enabled on this phone!'
                : 'Office Mobile SMS settings saved.',
          ),
          backgroundColor: cfg.enabled ? const Color(0xFF0F766E) : null,
        ),
      );
      return;
    }

    setState(() => _saving = true);
    final cfg = _buildConfigFromFields();
    final cloudSynced = await WhatsAppCloudService.instance.saveConfig(cfg);
    if (!mounted) return;
    Navigator.pop(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          cloudSynced
              ? (cfg.enabled
                    ? 'Official Auto-WhatsApp enabled & synced across devices!'
                    : 'Official WhatsApp settings saved.')
              : 'Saved locally (offline — will sync later).',
        ),
        backgroundColor: cfg.enabled ? const Color(0xFF15803D) : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenH = MediaQuery.sizeOf(context).height;
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      titlePadding: const EdgeInsets.fromLTRB(18, 16, 12, 8),
      contentPadding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: (_activeTab == 0
                      ? const Color(0xFF25D366)
                      : (_activeTab == 1
                            ? const Color(0xFF0F766E)
                            : const Color(0xFFD97706)))
                  .withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              _activeTab == 0
                  ? Icons.verified_outlined
                  : (_activeTab == 1 ? Icons.sms_outlined : Icons.bolt_rounded),
              color: _activeTab == 0
                  ? const Color(0xFF15803D)
                  : (_activeTab == 1
                        ? const Color(0xFF0F766E)
                        : const Color(0xFFB45309)),
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _activeTab == 0
                  ? 'Official WhatsApp Cloud API'
                  : (_activeTab == 1
                        ? 'Office Mobile Auto-SMS (Free)'
                        : 'Free WhatsApp Bot (Wi-Fi / PC)'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 20),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
      content: SizedBox(
        width: 470,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: screenH * 0.70),
          child: _loading
              ? const SizedBox(
                  height: 160,
                  child: Center(child: CircularProgressIndicator()),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 3-Tab Selector: Official WA | Free WA Bot | Office SMS
                    Container(
                      padding: const EdgeInsets.all(3),
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        children: [
                          _buildTabChip(
                            index: 0,
                            chipKey: const ValueKey('receipt_tab_whatsapp'),
                            icon: Icons.verified_outlined,
                            activeColor: const Color(0xFF15803D),
                            label: 'Official WA',
                          ),
                          _buildTabChip(
                            index: 2,
                            chipKey: const ValueKey('receipt_tab_free_wa'),
                            icon: Icons.bolt_rounded,
                            activeColor: const Color(0xFFB45309),
                            label: 'Free WA Bot',
                          ),
                          _buildTabChip(
                            index: 1,
                            chipKey: const ValueKey('receipt_tab_sms'),
                            icon: Icons.sms_outlined,
                            activeColor: const Color(0xFF0F766E),
                            label: 'Office SMS',
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: SingleChildScrollView(
                        child: _activeTab == 0
                            ? _buildWhatsAppTab()
                            : (_activeTab == 1
                                  ? _buildSmsTab()
                                  : _buildFreeWhatsAppTab()),
                      ),
                    ),
                  ],
                ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: ValueKey(
            _activeTab == 0
                ? 'wa_save_config_btn'
                : (_activeTab == 1
                      ? 'sms_save_config_btn'
                      : 'free_wa_save_config_btn'),
          ),
          style: FilledButton.styleFrom(
            backgroundColor: _activeTab == 0
                ? AppTheme.primary
                : (_activeTab == 1
                      ? const Color(0xFF0F766E)
                      : const Color(0xFF047857)),
          ),
          onPressed: (_loading || _saving || _smsSaving || _freeWaSaving)
              ? null
              : _saveCurrentTab,
          child: Text(
            _activeTab == 0
                ? 'Save & Sync'
                : (_activeTab == 1 ? 'Save SMS Setup' : 'Save Free WA'),
          ),
        ),
      ],
    );
  }

  Widget _buildTabChip({
    required int index,
    required Key chipKey,
    required IconData icon,
    required Color activeColor,
    required String label,
  }) {
    final selected = _activeTab == index;
    return Expanded(
      child: InkWell(
        key: chipKey,
        borderRadius: BorderRadius.circular(8),
        onTap: () => setState(() => _activeTab = index),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
          decoration: BoxDecoration(
            color: selected ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.05),
                      blurRadius: 3,
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 14,
                color: selected ? activeColor : const Color(0xFF64748B),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    color: selected
                        ? const Color(0xFF0F172A)
                        : const Color(0xFF64748B),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWhatsAppTab() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Auto-Send Receipt After Payment',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
          ),
          subtitle: Text(
            _enabled
                ? 'Enabled • Sends automatically whenever any collection is saved'
                : 'Off • Manual WhatsApp/SMS buttons stay available',
            style: TextStyle(
              fontSize: 11.5,
              color: _enabled
                  ? const Color(0xFF15803D)
                  : Colors.blueGrey.shade600,
            ),
          ),
          value: _enabled,
          activeTrackColor: const Color(0xFF16A34A),
          onChanged: (v) => setState(() => _enabled = v),
        ),
        const Divider(height: 12),
        const Text(
          'Connection Mode',
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            color: Colors.blueGrey,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: ChoiceChip(
                key: const ValueKey('wa_mode_worker_chip'),
                label: const Text(
                  'Cloudflare Worker (Recommended)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5),
                ),
                selected: _useWorkerProxy,
                onSelected: (_) => setState(() => _useWorkerProxy = true),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ChoiceChip(
                key: const ValueKey('wa_mode_direct_chip'),
                label: const Text(
                  'Direct Meta API',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5),
                ),
                selected: !_useWorkerProxy,
                onSelected: (_) => setState(() => _useWorkerProxy = false),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (_useWorkerProxy) ...[
          TextField(
            key: const ValueKey('wa_worker_url_input'),
            controller: _workerUrlCtrl,
            decoration: const InputDecoration(
              labelText: 'Cloudflare Worker URL',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            style: const TextStyle(fontSize: 12.5),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _workerSecretCtrl,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Worker Secret (x-purva-key)',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            style: const TextStyle(fontSize: 12.5),
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              onPressed: _checkingWorker ? null : _checkWorker,
              icon: _checkingWorker
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.health_and_safety_outlined, size: 16),
              label: const Text(
                'Check Worker Status',
                style: TextStyle(fontSize: 12),
              ),
            ),
          ),
        ] else ...[
          TextField(
            key: const ValueKey('wa_phone_id_input'),
            controller: _phoneIdCtrl,
            decoration: const InputDecoration(
              labelText: 'Meta Phone Number ID',
              hintText: 'e.g. 512345678901234',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            style: const TextStyle(fontSize: 12.5),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('wa_access_token_input'),
            controller: _accessTokenCtrl,
            obscureText: _obscureToken,
            decoration: InputDecoration(
              labelText: 'Meta System User Permanent Token',
              hintText: 'EAA...',
              isDense: true,
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscureToken
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 18,
                ),
                onPressed: () =>
                    setState(() => _obscureToken = !_obscureToken),
              ),
            ),
            style: const TextStyle(fontSize: 12.5),
          ),
        ],
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              flex: 2,
              child: TextField(
                key: const ValueKey('wa_template_name_input'),
                controller: _templateNameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Utility Template Name',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                key: const ValueKey('wa_template_lang_input'),
                controller: _templateLangCtrl,
                decoration: const InputDecoration(
                  labelText: 'Lang',
                  hintText: 'en',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(
                    child: Text(
                      'Required Meta Utility Template (7 Vars)',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                    ),
                    icon: const Icon(Icons.copy, size: 14),
                    label: const Text(
                      'Copy Body',
                      style: TextStyle(fontSize: 11),
                    ),
                    onPressed: () {
                      Clipboard.setData(
                        const ClipboardData(
                          text: WhatsAppCloudService
                              .recommendedUtilityTemplateBody,
                        ),
                      );
                      setState(() {
                        _statusIsError = false;
                        _statusMessage =
                            'Template body copied! Create template "purva_payment_receipt" (Category: Utility, Language: en) in Meta WhatsApp Manager.';
                      });
                    },
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                WhatsAppCloudService.recommendedUtilityTemplateBody,
                style: TextStyle(
                  fontSize: 11,
                  color: Color(0xFF334155),
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('wa_test_phone_input'),
                controller: _testPhoneCtrl,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Test Mobile (10 digits)',
                  hintText: '9822001234',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton.icon(
              key: const ValueKey('wa_send_test_btn'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF15803D),
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 40),
              ),
              onPressed: _testing ? null : _sendTestReceipt,
              icon: _testing
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2,
                      ),
                    )
                  : const Icon(Icons.send_rounded, size: 15),
              label: const Text('Test', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        if (_statusMessage != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: _statusIsError
                  ? const Color(0xFFFEF2F2)
                  : const Color(0xFFF0FDF4),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: _statusIsError
                    ? const Color(0xFFFECACA)
                    : const Color(0xFFBBF7D0),
              ),
            ),
            child: Text(
              _statusMessage!,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: _statusIsError
                    ? const Color(0xFF991B1B)
                    : const Color(0xFF166534),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSmsTab() {
    final isAndroid = SmsGatewayService.instance.isAndroidDeviceSupported;
    final sampleSms = SmsGatewayService.buildCompactReceiptSms(
      firmName: 'Purva Enterprises',
      customerName: 'Shree Sai Medical',
      billNo: 'PE-2612-001',
      billTotal: 402,
      amountCollected: 200,
      balanceRemaining: 202,
      modeLabel: 'UPI',
      collectionDate: DateTime.now(),
      salesmanName: 'Akash',
      includeBalance: _smsIncludeBalance,
    );
    final sampleParts = sampleSms.length <= 160
        ? 1
        : (sampleSms.length / 153).ceil();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: isAndroid
                ? (_smsHasPermission
                      ? const Color(0xFFF0FDF4)
                      : const Color(0xFFFFFBEB))
                : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isAndroid
                  ? (_smsHasPermission
                        ? const Color(0xFFBBF7D0)
                        : const Color(0xFFFDE68A))
                  : const Color(0xFFCBD5E1),
            ),
          ),
          child: Row(
            children: [
              Icon(
                isAndroid
                    ? (_smsHasPermission
                          ? Icons.sim_card_outlined
                          : Icons.perm_device_information_rounded)
                    : Icons.phone_android_rounded,
                size: 18,
                color: isAndroid
                    ? (_smsHasPermission
                          ? const Color(0xFF15803D)
                          : const Color(0xFFD97706))
                    : const Color(0xFF475569),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  !isAndroid
                      ? 'Open PurvaEnterprises.apk on ONE Office Android Mobile and enable this switch there to send SIM SMS automatically (₹0 extra cost).'
                      : (_smsHasPermission
                            ? 'Android SIM SMS ready • Permission allowed'
                            : 'Allow SMS permission once so this Office phone can send SIM receipts automatically.'),
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: !isAndroid
                        ? const Color(0xFF334155)
                        : (_smsHasPermission
                              ? const Color(0xFF166534)
                              : const Color(0xFF92400E)),
                  ),
                ),
              ),
              if (isAndroid && !_smsHasPermission)
                TextButton(
                  key: const ValueKey('sms_grant_perm_btn'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: _grantSmsPermission,
                  child: const Text(
                    'Allow',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        SwitchListTile.adaptive(
          key: const ValueKey('sms_gateway_enable_switch'),
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Use This Mobile as Auto-SMS Gateway',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
          ),
          subtitle: Text(
            _smsEnabled
                ? 'Active • Automatically texts every new payment synced to this phone'
                : 'Turn ON only on 1 Office Mobile to avoid duplicate SMS',
            style: TextStyle(
              fontSize: 11.5,
              color: _smsEnabled
                  ? const Color(0xFF0F766E)
                  : Colors.blueGrey.shade600,
            ),
          ),
          value: _smsEnabled,
          activeTrackColor: const Color(0xFF0F766E),
          onChanged: _toggleSmsEnabled,
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          controlAffinity: ListTileControlAffinity.leading,
          value: _smsIncludeBalance,
          title: const Text(
            'Include Balance Due / Paid status in SMS',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          onChanged: (v) => setState(() => _smsIncludeBalance = v ?? true),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('sms_daily_cap_input'),
                controller: _smsDailyCapCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Daily SMS Limit (SIM Pack)',
                  helperText: 'Max receipts per day (>160 chars uses 2 SIM parts)',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFF0FDFA),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF99F6E4)),
              ),
              child: Column(
                children: [
                  const Text(
                    'Today Sent',
                    style: TextStyle(fontSize: 10, color: Color(0xFF0F766E)),
                  ),
                  Text(
                    '$_smsTodaySent',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F766E),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(
                    child: Text(
                      'Payment Receipt SMS Preview',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${sampleSms.length} chars ($sampleParts SMS part${sampleParts == 1 ? '' : 's'})',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0F766E),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                sampleSms,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: Color(0xFF334155),
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('sms_test_phone_input'),
                controller: _smsTestPhoneCtrl,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Test SMS Receiver (10 digits)',
                  hintText: '8390768833',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton.icon(
              key: const ValueKey('sms_send_test_btn'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0F766E),
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 40),
              ),
              onPressed: _smsTesting ? null : _sendTestSms,
              icon: _smsTesting
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2,
                      ),
                    )
                  : const Icon(Icons.send_rounded, size: 15),
              label: const Text('Test SMS', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        if (_smsStatusMessage != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: _smsStatusIsError
                  ? const Color(0xFFFEF2F2)
                  : const Color(0xFFF0FDF4),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: _smsStatusIsError
                    ? const Color(0xFFFECACA)
                    : const Color(0xFFBBF7D0),
              ),
            ),
            child: Text(
              _smsStatusMessage!,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: _smsStatusIsError
                    ? const Color(0xFF991B1B)
                    : const Color(0xFF166534),
              ),
            ),
          ),
        ],
        if (_smsLogs.isNotEmpty) ...[
          const SizedBox(height: 10),
          const Text(
            'Recent Auto-SMS Activity',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: Colors.blueGrey,
            ),
          ),
          const SizedBox(height: 4),
          for (final log in _smsLogs.take(4))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Icon(
                    log.sent ? Icons.check_circle : Icons.error_outline,
                    size: 13,
                    color: log.sent
                        ? const Color(0xFF15803D)
                        : const Color(0xFFDC2626),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${log.shopName} • ${CurrencyFormatter.format(log.amount)} • ${log.recipient}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                  Text(
                    DateFormat('hh:mm a').format(log.sentAt),
                    style: const TextStyle(fontSize: 10, color: Colors.grey),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildFreeWhatsAppTab() {
    const pcRunCmd =
        'cd workers/free_whatsapp_bot && npm install && node whatsapp_bot_server.js';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFFFFFBEB),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFFDE68A)),
          ),
          child: const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: 18,
                color: Color(0xFFD97706),
              ),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Unofficial WhatsApp Web Bridge (₹0 / No Meta Fee, works on Wi-Fi). Link a SPARE secondary WhatsApp number — WhatsApp can ban unofficial numbers if abused.',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF92400E),
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        SwitchListTile.adaptive(
          key: const ValueKey('free_wa_enable_switch'),
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Auto-Send via Free WhatsApp Bot',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
          ),
          subtitle: Text(
            _freeWaEnabled
                ? 'Active • Synced URL sends free WhatsApp receipts automatically'
                : 'Off • Turn ON once your Office PC / Oracle bot QR is linked',
            style: TextStyle(
              fontSize: 11.5,
              color: _freeWaEnabled
                  ? const Color(0xFF047857)
                  : Colors.blueGrey.shade600,
            ),
          ),
          value: _freeWaEnabled,
          activeTrackColor: const Color(0xFF047857),
          onChanged: (v) => setState(() => _freeWaEnabled = v),
        ),
        TextField(
          key: const ValueKey('free_wa_url_input'),
          controller: _freeWaUrlCtrl,
          decoration: const InputDecoration(
            labelText: 'Office PC / Server Bot URL',
            hintText: 'http://192.168.1.10:8787 or https://xxx.trycloudflare.com',
            isDense: true,
            border: OutlineInputBorder(),
          ),
          style: const TextStyle(fontSize: 12.5),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              flex: 2,
              child: TextField(
                key: const ValueKey('free_wa_secret_input'),
                controller: _freeWaSecretCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Bot Secret (x-purva-key)',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                key: const ValueKey('free_wa_cap_input'),
                controller: _freeWaCapCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Daily Cap',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
          ],
        ),
        CheckboxListTile(
          key: const ValueKey('free_wa_relay_switch'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          controlAffinity: ListTileControlAffinity.leading,
          value: _freeWaRelayRemote,
          title: const Text(
            'Also forward remote team payments from this PC/phone',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          subtitle: const Text(
            'Keep ticked only on ONE Office PC/phone if bot runs locally without internet tunnel',
            style: TextStyle(fontSize: 10.5, color: Colors.blueGrey),
          ),
          onChanged: (v) => setState(() => _freeWaRelayRemote = v ?? false),
        ),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('free_wa_check_btn'),
                onPressed: _freeWaChecking ? null : _checkFreeWaBot,
                icon: _freeWaChecking
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.qr_code_scanner_rounded, size: 16),
                label: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'Check Bot & Show QR',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFFECFDF5),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFA7F3D0)),
              ),
              child: Text(
                'Today: $_freeWaTodaySent',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF047857),
                ),
              ),
            ),
          ],
        ),
        if (_freeWaQrBytes != null) ...[
          const SizedBox(height: 10),
          Center(
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFCBD5E1)),
              ),
              child: Column(
                children: [
                  Image.memory(_freeWaQrBytes!, width: 170, height: 170),
                  const SizedBox(height: 4),
                  const Text(
                    'Scan with WhatsApp -> Linked Devices',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF334155),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(
                    child: Text(
                      'Office PC / Server Setup (One-Time)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                    ),
                    icon: const Icon(Icons.copy, size: 14),
                    label: const Text(
                      'Copy Cmd',
                      style: TextStyle(fontSize: 11),
                    ),
                    onPressed: () {
                      Clipboard.setData(const ClipboardData(text: pcRunCmd));
                      setState(() {
                        _freeWaStatusIsError = false;
                        _freeWaStatusMessage =
                            'Run command copied! Or double-click workers/free_whatsapp_bot/START-WHATSAPP-BOT.bat on your Office PC.';
                      });
                    },
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                'Run workers/free_whatsapp_bot/START-WHATSAPP-BOT.bat on Windows Office PC (or Node script on Oracle VM), scan QR with your spare WhatsApp number, then paste the URL above.',
                style: TextStyle(
                  fontSize: 11,
                  color: Color(0xFF334155),
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('free_wa_test_phone_input'),
                controller: _freeWaTestPhoneCtrl,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Test Receiver (10 digits)',
                  hintText: '8390768833',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton.icon(
              key: const ValueKey('free_wa_send_test_btn'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF047857),
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 40),
              ),
              onPressed: _freeWaTesting ? null : _sendTestFreeWa,
              icon: _freeWaTesting
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2,
                      ),
                    )
                  : const Icon(Icons.send_rounded, size: 15),
              label: const Text('Test', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        if (_freeWaStatusMessage != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: _freeWaStatusIsError
                  ? const Color(0xFFFEF2F2)
                  : const Color(0xFFF0FDF4),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: _freeWaStatusIsError
                    ? const Color(0xFFFECACA)
                    : const Color(0xFFBBF7D0),
              ),
            ),
            child: Text(
              _freeWaStatusMessage!,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: _freeWaStatusIsError
                    ? const Color(0xFF991B1B)
                    : const Color(0xFF166534),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
