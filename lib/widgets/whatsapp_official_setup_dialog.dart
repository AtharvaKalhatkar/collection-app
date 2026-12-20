import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/payment_mode.dart';
import '../providers/collection_provider.dart';
import '../services/r2_storage_service.dart';
import '../services/sms_gateway_service.dart';
import '../services/whatsapp_cloud_service.dart';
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

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTabIndex.clamp(0, 1);
    _loadInitial();
  }

  Future<void> _loadInitial() async {
    try {
      final cfg = await WhatsAppCloudService.instance.loadConfig(
        syncCloud: true,
      );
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
      billNo: 'TEST-1',
      amountCollected: 500,
      balanceRemaining: _smsIncludeBalance ? 250 : 0,
      modeLabel: 'UPI',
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
            'Test SMS sent via SIM to ${res.recipientPhone}! (${res.messageText?.length ?? 0}/160 chars)';
      } else {
        _smsStatusIsError = true;
        _smsStatusMessage = res.error ?? 'Failed to send SMS.';
      }
    });
  }

  Future<void> _saveCurrentTab() async {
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
                      : const Color(0xFF0F766E))
                  .withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              _activeTab == 0
                  ? Icons.verified_outlined
                  : Icons.sms_outlined,
              color: _activeTab == 0
                  ? const Color(0xFF15803D)
                  : const Color(0xFF0F766E),
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _activeTab == 0
                  ? 'Official WhatsApp Cloud API'
                  : 'Office Mobile Auto-SMS (Free)',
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
                    // 2-Tab Selector: Official WhatsApp | Office SMS (Free)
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
                          Expanded(
                            child: InkWell(
                              key: const ValueKey('receipt_tab_whatsapp'),
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => setState(() => _activeTab = 0),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                  horizontal: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: _activeTab == 0
                                      ? Colors.white
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(8),
                                  boxShadow: _activeTab == 0
                                      ? [
                                          BoxShadow(
                                            color: Colors.black.withValues(
                                              alpha: 0.05,
                                            ),
                                            blurRadius: 3,
                                          ),
                                        ]
                                      : null,
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.verified_outlined,
                                      size: 15,
                                      color: _activeTab == 0
                                          ? const Color(0xFF15803D)
                                          : const Color(0xFF64748B),
                                    ),
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        'Official WhatsApp',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: _activeTab == 0
                                              ? FontWeight.w800
                                              : FontWeight.w600,
                                          color: _activeTab == 0
                                              ? const Color(0xFF0F172A)
                                              : const Color(0xFF64748B),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: InkWell(
                              key: const ValueKey('receipt_tab_sms'),
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => setState(() => _activeTab = 1),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                  horizontal: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: _activeTab == 1
                                      ? Colors.white
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(8),
                                  boxShadow: _activeTab == 1
                                      ? [
                                          BoxShadow(
                                            color: Colors.black.withValues(
                                              alpha: 0.05,
                                            ),
                                            blurRadius: 3,
                                          ),
                                        ]
                                      : null,
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.sms_outlined,
                                      size: 15,
                                      color: _activeTab == 1
                                          ? const Color(0xFF0F766E)
                                          : const Color(0xFF64748B),
                                    ),
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        'Office SMS (Free)',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: _activeTab == 1
                                              ? FontWeight.w800
                                              : FontWeight.w600,
                                          color: _activeTab == 1
                                              ? const Color(0xFF0F172A)
                                              : const Color(0xFF64748B),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: SingleChildScrollView(
                        child: _activeTab == 0
                            ? _buildWhatsAppTab()
                            : _buildSmsTab(),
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
            _activeTab == 0 ? 'wa_save_config_btn' : 'sms_save_config_btn',
          ),
          style: FilledButton.styleFrom(
            backgroundColor: _activeTab == 0
                ? AppTheme.primary
                : const Color(0xFF0F766E),
          ),
          onPressed: (_loading || _saving || _smsSaving)
              ? null
              : _saveCurrentTab,
          child: Text(_activeTab == 0 ? 'Save & Sync' : 'Save SMS Setup'),
        ),
      ],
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
      billNo: 'P',
      amountCollected: 200,
      balanceRemaining: 202,
      modeLabel: 'UPI',
      includeBalance: _smsIncludeBalance,
    );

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
                  helperText: 'Keep <= 95 for 100/day Jio/Airtel plans',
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
                      'Compact SMS Preview (1 SIM Credit)',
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
                    '${sampleSms.length}/160 chars',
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
}
