import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/payment_mode.dart';
import '../services/r2_storage_service.dart';
import '../services/whatsapp_cloud_service.dart';
import '../utils/theme.dart';

class WhatsAppOfficialSetupDialog extends StatefulWidget {
  const WhatsAppOfficialSetupDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (_) => const WhatsAppOfficialSetupDialog(),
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

  bool _loading = true;
  bool _saving = false;
  bool _testing = false;
  bool _checkingWorker = false;
  bool _enabled = false;
  bool _useWorkerProxy = true;
  bool _obscureToken = true;
  String? _statusMessage;
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    _loadInitial();
  }

  Future<void> _loadInitial() async {
    final cfg = await WhatsAppCloudService.instance.loadConfig(syncCloud: true);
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
      _loading = false;
    });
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

  Future<void> _saveAndClose() async {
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
      titlePadding: const EdgeInsets.fromLTRB(18, 16, 12, 6),
      contentPadding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: const Color(0xFF25D366).withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(
              Icons.verified_outlined,
              color: Color(0xFF15803D),
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Official WhatsApp Cloud API',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 20),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: screenH * 0.68),
          child: _loading
              ? const SizedBox(
                  height: 160,
                  child: Center(child: CircularProgressIndicator()),
                )
              : SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Auto-Send Receipt After Payment',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13.5,
                          ),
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
                              onSelected: (_) =>
                                  setState(() => _useWorkerProxy = true),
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
                              onSelected: (_) =>
                                  setState(() => _useWorkerProxy = false),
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
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.health_and_safety_outlined,
                                    size: 16),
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
                            label: const Text(
                              'Test',
                              style: TextStyle(fontSize: 12),
                            ),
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
                  ),
                ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('wa_save_config_btn'),
          style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
          onPressed: (_loading || _saving) ? null : _saveAndClose,
          child: const Text('Save & Sync'),
        ),
      ],
    );
  }
}
