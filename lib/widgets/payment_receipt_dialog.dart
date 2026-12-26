import '../models/bill_payment_allocation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/payment_mode.dart';
import '../services/whatsapp_cloud_service.dart';
import '../services/whatsapp_free_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/theme.dart';

class PaymentReceiptDialog extends StatefulWidget {
  final List<BillPaymentAllocation> billAllocations;
  final String receiptStatus;
  final String customerName;
  final String customerMobile;
  final String firmName;
  final String billNo;
  final double billTotal;
  final double amountCollected;
  final double discountAmount;
  final double advanceCredited;
  final double balanceRemaining;
  final PaymentMode paymentMode;
  final String? modeBreakdownText;
  final String salesmanName;
  final DateTime collectionDate;

  const PaymentReceiptDialog({
    super.key,
    this.billAllocations = const [],
    this.receiptStatus = 'received',
    required this.customerName,
    required this.customerMobile,
    required this.firmName,
    required this.billNo,
    required this.billTotal,
    required this.amountCollected,
    this.discountAmount = 0.0,
    this.advanceCredited = 0.0,
    required this.balanceRemaining,
    required this.paymentMode,
    this.modeBreakdownText,
    required this.salesmanName,
    required this.collectionDate,
  });

  static Future<void> show(
    BuildContext context, {
    List<BillPaymentAllocation> billAllocations = const [],
    String receiptStatus = 'received',
    required String customerName,
    required String customerMobile,
    required String firmName,
    required String billNo,
    required double billTotal,
    required double amountCollected,
    double discountAmount = 0.0,
    double advanceCredited = 0.0,
    required double balanceRemaining,
    required PaymentMode paymentMode,
    String? modeBreakdownText,
    required String salesmanName,
    required DateTime collectionDate,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PaymentReceiptDialog(
        billAllocations: billAllocations,
        receiptStatus: receiptStatus,
        customerName: customerName,
        customerMobile: customerMobile,
        firmName: firmName,
        billNo: billNo,
        billTotal: billTotal,
        amountCollected: amountCollected,
        discountAmount: discountAmount,
        advanceCredited: advanceCredited,
        balanceRemaining: balanceRemaining,
        paymentMode: paymentMode,
        modeBreakdownText: modeBreakdownText,
        salesmanName: salesmanName,
        collectionDate: collectionDate,
      ),
    );
  }

  @override
  State<PaymentReceiptDialog> createState() => _PaymentReceiptDialogState();
}

class _PaymentReceiptDialogState extends State<PaymentReceiptDialog> {
  late TextEditingController _messageController;
  bool _isCopied = false;
  WhatsAppOfficialConfig? _waConfig;
  FreeWhatsAppConfig? _freeWaConfig;
  WhatsAppSendResult? _officialSendResult;
  bool _sendingOfficial = false;

  @override
  void initState() {
    super.initState();
    _messageController = TextEditingController(text: _generateReceiptText());
    _loadOfficialWhatsAppStatus();
  }

  Future<void> _loadOfficialWhatsAppStatus() async {
    final cfg = await WhatsAppCloudService.instance.loadConfig(
      syncCloud: false,
    );
    final freeCfg = await WhatsAppFreeService.instance.loadConfig(
      syncCloud: false,
    );
    if (!mounted) return;
    setState(() {
      _waConfig = cfg;
      _freeWaConfig = freeCfg;
    });
  }

  bool get _hasOfficialActive =>
      _waConfig != null && _waConfig!.enabled && _waConfig!.isConfigured;

  bool get _hasFreeBotActive =>
      _freeWaConfig != null &&
      _freeWaConfig!.enabled &&
      _freeWaConfig!.isConfigured;

  Future<void> _sendViaOfficialApi() async {
    if (_sendingOfficial) return;
    setState(() => _sendingOfficial = true);
    final res = _hasOfficialActive
        ? await WhatsAppCloudService.instance.sendPaymentReceipt(
            customerMobile: widget.customerMobile,
            customerName: widget.customerName,
            firmName: widget.firmName,
            billNo: widget.billNo,
            amountCollected: widget.amountCollected,
            balanceRemaining: widget.balanceRemaining,
            paymentMode: widget.paymentMode,
            modeBreakdownText: widget.modeBreakdownText,
            salesmanName: widget.salesmanName,
            collectionDate: widget.collectionDate,
            forceSendEvenIfDisabled: true,
          )
        : await WhatsAppFreeService.instance.sendPaymentReceipt(
            customerMobile: widget.customerMobile,
            customerName: widget.customerName,
            firmName: widget.firmName,
            billNo: widget.billNo,
            billTotal: widget.billTotal,
            amountCollected: widget.amountCollected,
            balanceRemaining: widget.balanceRemaining,
            paymentMode: widget.paymentMode,
            modeBreakdownText: widget.modeBreakdownText,
            salesmanName: widget.salesmanName,
            collectionDate: widget.collectionDate,
            forceSendEvenIfDisabled: true,
          );
    if (!mounted) return;
    setState(() {
      _sendingOfficial = false;
      _officialSendResult = res;
    });
  }

  @override
  void dispose() {
    _messageController.dispose();
    super.dispose();
  }

  String _generateReceiptText() {
    final dateStr = DateFormat(
      'dd/MM/yyyy, hh:mm a',
    ).format(widget.collectionDate);
    final isSettled = widget.balanceRemaining <= 0.01;
    final statusHeader = widget.receiptStatus == 'awaiting_clearance'
        ? 'CHEQUE AWAITING CLEARANCE'
        : widget.receiptStatus == 'bounced'
        ? 'CHEQUE BOUNCED — REVERSED'
        : isSettled
        ? 'FULLY PAID'
        : 'PARTIAL PAYMENT';
    final allocationText = widget.billAllocations.isEmpty
        ? ''
        : '\nBill-wise allocation:\n${widget.billAllocations.map((a) => '• ${a.businessName ?? widget.firmName} • ${a.billNumber}: ${CurrencyFormatter.format(a.amount)} applied; remaining at receipt: ${CurrencyFormatter.format(a.balanceRemaining)}').join('\n')}\n';

    return '''*Payment Receipt ($statusHeader)*
Dear ${widget.customerName},
Payment received with thanks:
• Bill No: ${widget.billNo}
• Bill Amount: ${CurrencyFormatter.format(widget.billTotal)}
• Received: ${CurrencyFormatter.format(widget.amountCollected)} (${widget.modeBreakdownText ?? widget.paymentMode.label})${widget.discountAmount > 0.005 ? '\n• Discount (Dis): ${CurrencyFormatter.format(widget.discountAmount)}' : ''}${widget.advanceCredited > 0.005 ? '\n• Advance (Next Bill): ${CurrencyFormatter.format(widget.advanceCredited)}' : ''}
• Balance Remaining: ${CurrencyFormatter.format(widget.balanceRemaining <= 0 ? 0 : widget.balanceRemaining)}
• Collected By: ${widget.salesmanName}
• Date: $dateStr
$allocationText
Thank you!
-${widget.firmName}''';
  }

  Future<void> _sendWhatsApp() async {
    final cleanPhone = widget.customerMobile.replaceAll(RegExp(r'[^0-9]'), '');
    final formattedPhone = cleanPhone.length == 10
        ? '91$cleanPhone'
        : cleanPhone;
    final text = Uri.encodeComponent(_messageController.text.trim());

    final webUrl = Uri.parse(
      'https://api.whatsapp.com/send?phone=$formattedPhone&text=$text',
    );
    final appUrl = Uri.parse(
      'whatsapp://send?phone=$formattedPhone&text=$text',
    );

    try {
      if (await canLaunchUrl(appUrl)) {
        await launchUrl(appUrl, mode: LaunchMode.externalApplication);
        return;
      }
    } catch (_) {}

    try {
      await launchUrl(webUrl, mode: LaunchMode.externalApplication);
    } catch (_) {
      _copyMessage('Could not open WhatsApp. Message copied to clipboard!');
    }
  }

  Future<void> _sendSms() async {
    final cleanPhone = widget.customerMobile.replaceAll(RegExp(r'[^0-9]'), '');
    final text = _messageController.text.trim();
    final smsUri = Uri(
      scheme: 'sms',
      path: cleanPhone,
      queryParameters: {'body': text},
    );

    try {
      await launchUrl(smsUri);
    } catch (_) {
      _copyMessage('Could not open SMS. Message copied to clipboard!');
    }
  }

  void _copyMessage([String? feedback]) {
    Clipboard.setData(ClipboardData(text: _messageController.text.trim()));
    setState(() => _isCopied = true);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(feedback ?? 'Receipt copied to clipboard!'),
        duration: const Duration(seconds: 2),
        backgroundColor: const Color(0xFF0F172A),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isFullyPaid = widget.balanceRemaining <= 0.01;
    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final maxSheetHeight = MediaQuery.sizeOf(context).height * 0.88;

    return Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 520, maxHeight: maxSheetHeight),
        child: Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.only(bottom: viewInsetsBottom),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Top grab handle
                          Center(
                            child: Container(
                              width: 40,
                              height: 4,
                              margin: const EdgeInsets.only(bottom: 12),
                              decoration: BoxDecoration(
                                color: Colors.grey.shade300,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),

                          // Header Row
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: const Color(
                                    0xFF10B981,
                                  ).withValues(alpha: 0.12),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.check_circle,
                                  color: Color(0xFF059669),
                                  size: 24,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Payment Recorded Successfully',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                    Text(
                                      'Send 2-way receipt confirmation to customer',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Colors.grey.shade600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.close, size: 20),
                                onPressed: () => Navigator.pop(context),
                              ),
                            ],
                          ),

                          const SizedBox(height: 14),

                          // Payment Summary Card
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: Colors.grey.shade200),
                            ),
                            child: Column(
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        widget.customerName,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isFullyPaid
                                            ? const Color(0xFFDCFCE7)
                                            : const Color(0xFFFEF3C7),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        isFullyPaid ? 'FULLY PAID' : 'PARTIAL',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: isFullyPaid
                                              ? const Color(0xFF15803D)
                                              : const Color(0xFFB45309),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (widget.customerMobile.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      'Phone: ${widget.customerMobile}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Colors.grey.shade600,
                                      ),
                                    ),
                                  ),
                                ],
                                const Divider(height: 16),
                                Row(
                                  children: [
                                    Expanded(
                                      child: _buildSummaryItem(
                                        'Bill No',
                                        widget.billNo,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: _buildSummaryItem(
                                        'Bill Total',
                                        CurrencyFormatter.format(
                                          widget.billTotal,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: _buildSummaryItem(
                                        'Received',
                                        CurrencyFormatter.format(
                                          widget.amountCollected,
                                        ),
                                        highlight: true,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: _buildSummaryItem(
                                        'Balance',
                                        CurrencyFormatter.format(
                                          widget.balanceRemaining <= 0
                                              ? 0
                                              : widget.balanceRemaining,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),

                          const SizedBox(height: 12),

                          if (_hasOfficialActive || _hasFreeBotActive) ...[
                            Container(
                              margin: const EdgeInsets.only(bottom: 10),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color:
                                    _officialSendResult == null ||
                                        _officialSendResult!.sent
                                    ? const Color(0xFFF0FDF4)
                                    : const Color(0xFFFEF2F2),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color:
                                      _officialSendResult == null ||
                                          _officialSendResult!.sent
                                      ? const Color(0xFFBBF7D0)
                                      : const Color(0xFFFECACA),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    _officialSendResult != null &&
                                            !_officialSendResult!.sent
                                        ? Icons.error_outline
                                        : Icons.verified_rounded,
                                    size: 16,
                                    color:
                                        _officialSendResult != null &&
                                            !_officialSendResult!.sent
                                        ? const Color(0xFFDC2626)
                                        : const Color(0xFF15803D),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      _sendingOfficial
                                          ? 'Sending Auto-WhatsApp receipt...'
                                          : (_officialSendResult == null
                                                ? '${_hasOfficialActive ? "Official WhatsApp" : "Free WhatsApp Bot"} auto-receipt queued for this outlet.'
                                                : (_officialSendResult!.sent
                                                      ? 'WhatsApp sent to +${_officialSendResult!.recipientPhone}'
                                                      : (_officialSendResult!
                                                                .error ??
                                                            'Auto-WhatsApp send failed'))),
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color:
                                            _officialSendResult != null &&
                                                !_officialSendResult!.sent
                                            ? const Color(0xFF991B1B)
                                            : const Color(0xFF166534),
                                      ),
                                    ),
                                  ),
                                  if (_officialSendResult == null ||
                                      !_officialSendResult!.sent)
                                    TextButton(
                                      style: TextButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                        ),
                                      ),
                                      onPressed: _sendingOfficial
                                          ? null
                                          : _sendViaOfficialApi,
                                      child: const Text(
                                        'Send Now',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],

                          // Message Preview Box
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.grey.shade300),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Customer Confirmation Message',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.blueGrey.shade700,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    InkWell(
                                      onTap: () => _copyMessage(),
                                      child: Row(
                                        children: [
                                          Icon(
                                            _isCopied
                                                ? Icons.check
                                                : Icons.copy,
                                            size: 13,
                                            color: AppTheme.primary,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            _isCopied ? 'Copied' : 'Copy',
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              color: AppTheme.primary,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                TextField(
                                  controller: _messageController,
                                  minLines: 3,
                                  maxLines: 5,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    height: 1.35,
                                    fontFamily: 'monospace',
                                  ),
                                  decoration: const InputDecoration(
                                    isDense: true,
                                    border: InputBorder.none,
                                    contentPadding: EdgeInsets.zero,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // Pinned, spacious mobile action footer clear of system navigation bar
                  Container(
                    padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton.icon(
                                icon: const Icon(Icons.send_rounded, size: 16),
                                label: const FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    'WhatsApp',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF25D366),
                                  foregroundColor: Colors.white,
                                  minimumSize: const Size(0, 44),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                onPressed: _sendWhatsApp,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.sms_outlined, size: 16),
                                label: const FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    'SMS',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFF0F172A),
                                  side: BorderSide(color: Colors.grey.shade400),
                                  minimumSize: const Size(0, 44),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                onPressed: _sendSms,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        FilledButton(
                          key: const ValueKey('payment_receipt_done_btn'),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF0F172A),
                            foregroundColor: Colors.white,
                            minimumSize: const Size.fromHeight(46),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onPressed: () => Navigator.pop(context),
                          child: const Text(
                            'Done / Skip',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSummaryItem(
    String label,
    String value, {
    bool highlight = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.bold,
              color: highlight
                  ? const Color(0xFF059669)
                  : const Color(0xFF0F172A),
            ),
          ),
        ),
      ],
    );
  }
}
