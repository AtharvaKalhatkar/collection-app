import 'vehicle_team_report_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';
import '../models/cash_handover_model.dart';
import '../models/collection_model.dart';
import '../models/payment_mode.dart';
import '../models/user_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../utils/currency_formatter.dart';
import '../utils/theme.dart';
import '../widgets/cash_counter_card.dart';
import 'collection_details_dialog.dart';

class CashHandoverScreen extends StatefulWidget {
  final DateTime? initialDate;
  final String? initialBusiness;
  final String? initialStaffName;
  final bool isSubmitReportFlow;

  const CashHandoverScreen({
    super.key,
    this.initialDate,
    this.initialBusiness,
    this.initialStaffName,
    this.isSubmitReportFlow = false,
  });

  @override
  State<CashHandoverScreen> createState() => _CashHandoverScreenState();
}

class _CashHandoverScreenState extends State<CashHandoverScreen> {
  late DateTime _selectedDate;
  String _selectedBusiness = 'All';
  String _selectedStaffName = '';
  bool _initializedDefaultStaff = false;
  final TextEditingController _receivedByController =
      TextEditingController(text: 'Office / Owner');
  final TextEditingController _remarksController = TextEditingController();

  final Map<int, TextEditingController> _noteControllers = {
    500: TextEditingController(text: '0'),
    200: TextEditingController(text: '0'),
    100: TextEditingController(text: '0'),
    50: TextEditingController(text: '0'),
    20: TextEditingController(text: '0'),
    10: TextEditingController(text: '0'),
  };
  final TextEditingController _coinsController = TextEditingController(text: '0');

  final Uuid _uuid = const Uuid();
  bool _isSaving = false;

  /// Set when a handover for this date/firm/staff already exists, so saving
  /// again updates it instead of creating a duplicate.
  String? _existingHandoverId;
  CashHandoverModel? _loadedHandover;
  bool _prefilledFromReceipts = false;

  @override
  void initState() {
    super.initState();
    _selectedDate = widget.initialDate ?? DateTime.now();
    _selectedBusiness = widget.initialBusiness ?? 'All';

    // Check if an existing handover was already saved for this date
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initDefaultStaffAndLoadHandover();
    });
  }

  void _initDefaultStaffAndLoadHandover() {
    if (!mounted) return;
    if (!_initializedDefaultStaff) {
      _initializedDefaultStaff = true;
      AuthProvider? auth;
      try {
        auth = context.read<AuthProvider>();
      } catch (_) {
        auth = null;
      }
      final currentUser = auth?.currentUser;
      final canSelectAny =
          currentUser == null ||
          currentUser.isSuperAdmin ||
          currentUser.isOffice ||
          currentUser.isAkashUser;
      final explicitStaff = widget.initialStaffName?.trim() ?? '';
      if (explicitStaff.isNotEmpty) {
        _selectedStaffName = explicitStaff;
      } else if (!canSelectAny) {
        _selectedStaffName = currentUser.plainName;
      } else {
        final provider = context.read<CollectionProvider>();
        final staffUsers = auth?.users ?? UserModel.getInitialUsers();
        final breakdown = provider.getCashCounterStaffBreakdown(
          forDate: _selectedDate,
          business: _selectedBusiness,
          staffUsers: staffUsers,
        );
        _selectedStaffName = breakdown.isNotEmpty
            ? breakdown.first.staffName
            : (currentUser?.plainName ?? '');
      }
    }
    _loadExistingHandoverIfAny();
  }

  bool get _isAllStaffSelected =>
      _selectedStaffName.trim().toLowerCase() == 'all' ||
      _selectedStaffName.trim().toLowerCase() == 'all staff';

  String? get _effectiveStaffFilter =>
      (_selectedStaffName.trim().isEmpty || _isAllStaffSelected)
      ? null
      : _selectedStaffName.trim();

  String get _effectiveStaffDisplay => _isAllStaffSelected
      ? 'All Staff'
      : (_selectedStaffName.trim().isEmpty ? 'Staff' : _selectedStaffName.trim());

  void _applyReceiptDenominationSummary(CollectionProvider provider) {
    if (_isAllStaffSelected) {
      final combined = provider.getCombinedStaffHandoverNotesSummary(
        forDate: _selectedDate,
        business: _selectedBusiness,
      );
      _noteControllers[500]?.text = combined.count500.toString();
      _noteControllers[200]?.text = combined.count200.toString();
      _noteControllers[100]?.text = combined.count100.toString();
      _noteControllers[50]?.text = combined.count50.toString();
      _noteControllers[20]?.text = combined.count20.toString();
      _noteControllers[10]?.text = combined.count10.toString();
      _coinsController.text =
          combined.coinsAmount == combined.coinsAmount.roundToDouble()
          ? combined.coinsAmount.toInt().toString()
          : combined.coinsAmount.toStringAsFixed(2);
      _prefilledFromReceipts =
          combined.handoverCount > 0 || combined.receiptStaffCount > 0;
      return;
    }
    final summary = provider.getCollectedCashDenominationsSummary(
      forDate: _selectedDate,
      business: _selectedBusiness,
      forStaffName: _effectiveStaffFilter,
    );
    _noteControllers[500]?.text = summary.count500.toString();
    _noteControllers[200]?.text = summary.count200.toString();
    _noteControllers[100]?.text = summary.count100.toString();
    _noteControllers[50]?.text = summary.count50.toString();
    _noteControllers[20]?.text = summary.count20.toString();
    _noteControllers[10]?.text = summary.count10.toString();
    _coinsController.text = summary.coinsAmount == summary.coinsAmount.roundToDouble()
        ? summary.coinsAmount.toInt().toString()
        : summary.coinsAmount.toStringAsFixed(2);
    _prefilledFromReceipts = summary.receiptCountWithNotes > 0;
  }

  void _loadExistingHandoverIfAny() {
    final provider = context.read<CollectionProvider>();
    final staff = _effectiveStaffFilter;
    final existing = staff != null
        ? provider.getLatestReportForStaff(
            _selectedDate,
            staffName: staff,
            business: _selectedBusiness,
          )
        : null;
    if (!mounted) return;
    setState(() {
      _loadedHandover = existing;
      if (existing != null) {
        _existingHandoverId = existing.id;
        _prefilledFromReceipts = false;
        _noteControllers[500]?.text = existing.count500.toString();
        _noteControllers[200]?.text = existing.count200.toString();
        _noteControllers[100]?.text = existing.count100.toString();
        _noteControllers[50]?.text = existing.count50.toString();
        _noteControllers[20]?.text = existing.count20.toString();
        _noteControllers[10]?.text = existing.count10.toString();
        _coinsController.text = existing.coinsAmount.toStringAsFixed(0);
        _receivedByController.text = existing.receivedByName;
        _remarksController.text = existing.remarks ?? '';
      } else {
        _existingHandoverId = null;
        _applyReceiptDenominationSummary(provider);
        _receivedByController.text = 'Office / Owner';
        _remarksController.text = '';
      }
    });
  }

  @override
  void dispose() {
    _receivedByController.dispose();
    _remarksController.dispose();
    for (final c in _noteControllers.values) {
      c.dispose();
    }
    _coinsController.dispose();
    super.dispose();
  }

  int _getNoteCount(int note) {
    return int.tryParse(_noteControllers[note]?.text.trim() ?? '0') ?? 0;
  }

  void _updateNoteCount(int note, int delta) {
    final current = _getNoteCount(note);
    final updated = (current + delta).clamp(0, 9999);
    setState(() {
      _noteControllers[note]?.text = updated.toString();
    });
  }

  double _getCoinsAmount() {
    return double.tryParse(_coinsController.text.trim()) ?? 0.0;
  }

  double _calculateTotalCounted() {
    double total = 0.0;
    for (final note in [500, 200, 100, 50, 20, 10]) {
      total += note * _getNoteCount(note);
    }
    total += _getCoinsAmount();
    return total;
  }

  ({
    double collectedCash,
    double handedOverCash,
    double netCashInHand,
    int receiptCount,
  })
  _getCashSummary(CollectionProvider provider) =>
      provider.getCashCounterSummary(
        forDate: _selectedDate,
        business: _selectedBusiness,
        forStaffName: _effectiveStaffFilter,
        excludeHandoverId: _existingHandoverId,
      );

  double _getExpectedCash(CollectionProvider provider) {
    final s = _getCashSummary(provider);
    return _isAllStaffSelected ? s.collectedCash : s.netCashInHand;
  }

  void _clearAllCounts() {
    setState(() {
      for (final c in _noteControllers.values) {
        c.text = '0';
      }
      _coinsController.text = '0';
    });
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked != null) {
      setState(() => _selectedDate = picked);
      _loadExistingHandoverIfAny();
    }
  }

  CashHandoverModel _buildModel(CollectionProvider provider) {
    final totalCounted = _calculateTotalCounted();
    final totalExpected = _getExpectedCash(provider);
    final variance = totalCounted - totalExpected;

    return CashHandoverModel(
      id: _existingHandoverId ?? _uuid.v4(),
      date: _selectedDate,
      businessName: _selectedBusiness,
      salesmanName: _effectiveStaffDisplay,
      receivedByName: _receivedByController.text.trim().isNotEmpty
          ? _receivedByController.text.trim()
          : 'Office / Owner',
      count500: _getNoteCount(500),
      count200: _getNoteCount(200),
      count100: _getNoteCount(100),
      count50: _getNoteCount(50),
      count20: _getNoteCount(20),
      count10: _getNoteCount(10),
      coinsAmount: _getCoinsAmount(),
      totalCounted: totalCounted,
      totalExpected: totalExpected,
      variance: variance,
      remarks: _remarksController.text.trim().isNotEmpty ? _remarksController.text.trim() : null,
    );
  }

  Future<void> _saveHandover() async {
    final provider = context.read<CollectionProvider>();
    final handover = _buildModel(provider);

    AuthProvider? auth;
    try {
      auth = context.read<AuthProvider>();
    } catch (_) {
      auth = null;
    }
    if (auth?.currentUser?.isDriver == true) {
      final notesParts = <String>[
        if (handover.count500 > 0) '₹500×${handover.count500}',
        if (handover.count200 > 0) '₹200×${handover.count200}',
        if (handover.count100 > 0) '₹100×${handover.count100}',
        if (handover.count50 > 0) '₹50×${handover.count50}',
        if (handover.count20 > 0) '₹20×${handover.count20}',
        if (handover.count10 > 0) '₹10×${handover.count10}',
        if (handover.coinsAmount > 0.005)
          'Coins ${CurrencyFormatter.format(handover.coinsAmount)}',
      ];
      final confirm1 = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const ValueKey('cash_handover_confirm_1'),
          title: const Text('Confirm 1 of 2: Verify Cash & Notes'),
          content: Text(
            [
              'System cash: ${CurrencyFormatter.format(handover.totalExpected)}',
              'Counted notes cash: ${CurrencyFormatter.format(handover.totalCounted)}',
              'Notes: ${notesParts.isEmpty ? "No notes entered" : notesParts.join(" • ")}',
              '',
              handover.variance.abs() <= 0.01
                  ? 'MATCHED: Counted notes match system cash.'
                  : 'DIFFERENCE: ${handover.variance >= 0 ? "+" : ""}${CurrencyFormatter.format(handover.variance)} vs system cash.',
            ].join('\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Edit Notes'),
            ),
            FilledButton(
              key: const ValueKey('cash_handover_confirm_1_next'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Continue (1/2)'),
            ),
          ],
        ),
      );
      if (confirm1 != true || !mounted) return;

      final confirm2 = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const ValueKey('cash_handover_confirm_2'),
          title: const Text('Confirm 2 of 2: Final Submit'),
          content: Text(
            'Submit ${CurrencyFormatter.format(handover.totalCounted)} report for ${DateFormat('dd MMM yyyy').format(_selectedDate)}?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const ValueKey('cash_handover_confirm_2_submit'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Yes, Submit Report'),
            ),
          ],
        ),
      );
      if (confirm2 != true || !mounted) return;
    }

    setState(() => _isSaving = true);
    try {
      await provider.saveCashHandover(handover);
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e.toString().replaceFirst('Bad state: ', '')),
        ));
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _existingHandoverId = handover.id;
      _loadedHandover = handover;
      _isSaving = false;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.check_circle_rounded, color: Colors.white, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Daily Report (${handover.salesmanName}) submitted: ${CurrencyFormatter.format(handover.totalCounted)}',
              ),
            ),
          ],
        ),
        backgroundColor: AppTheme.secondary,
      ),
    );
  }

  Future<void> _shareOnWhatsApp() async {
    final provider = context.read<CollectionProvider>();
    final handover = _buildModel(provider);
    final text = provider.generateCashHandoverWhatsAppText(handover);

    // Also copy to clipboard for convenience
    Clipboard.setData(ClipboardData(text: text));

    final waUrl = Uri.parse('https://api.whatsapp.com/send?text=${Uri.encodeComponent(text)}');
    try {
      final launched = await launchUrl(waUrl, mode: LaunchMode.externalApplication);
      if (!launched && mounted) {
        _showCopyAlert();
      }
    } catch (_) {
      if (mounted) {
        _showCopyAlert();
      }
    }
  }

  void _showCopyAlert() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Handover report copied to clipboard! Paste directly into WhatsApp.'),
        backgroundColor: AppTheme.primary,
      ),
    );
  }

  void _showHistoryModal(BuildContext context) {
    final provider = context.read<CollectionProvider>();
    final handovers = provider.cashHandovers;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.65,
          maxChildSize: 0.9,
          builder: (_, scrollController) {
            return Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade300,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Saved Reports',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                  ),
                  const Divider(height: 16),
                  Expanded(
                    child: handovers.isEmpty
                        ? Center(
                            child: Text(
                              'No saved reports yet',
                              style: TextStyle(color: Colors.blueGrey.shade400),
                            ),
                          )
                        : ListView.separated(
                            controller: scrollController,
                            itemCount: handovers.length,
                            separatorBuilder: (context, index) => const Divider(height: 1),
                            itemBuilder: (_, idx) {
                              final h = handovers[idx];
                              final reportDayStr = DateFormat('dd MMM yyyy').format(h.date);
                              final isMatch = h.isMatched;

                              final parts = <String>[
                                if (h.count500 > 0) '500×${h.count500}',
                                if (h.count200 > 0) '200×${h.count200}',
                                if (h.count100 > 0) '100×${h.count100}',
                                if (h.count50 > 0) '50×${h.count50}',
                                if (h.count20 > 0) '20×${h.count20}',
                                if (h.count10 > 0) '10×${h.count10}',
                                if (h.coinsAmount > 0)
                                  'Coins ₹${h.coinsAmount.toStringAsFixed(0)}',
                              ];
                              final denomLine = parts.isNotEmpty
                                  ? '\nNotes: ${parts.join(' • ')}'
                                  : '';
                              return ListTile(
                                contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                                onTap: () {
                                  Navigator.pop(ctx);
                                  setState(() {
                                    _selectedDate = h.date;
                                    _selectedBusiness = h.businessName;
                                    _selectedStaffName = h.salesmanName;
                                  });
                                  _loadExistingHandoverIfAny();
                                },
                                leading: CircleAvatar(
                                  backgroundColor: isMatch
                                      ? const Color(0xFF10B981).withValues(alpha: 0.15)
                                      : (h.hasShortage
                                          ? const Color(0xFFEF4444).withValues(alpha: 0.15)
                                          : const Color(0xFF3B82F6).withValues(alpha: 0.15)),
                                  child: Icon(
                                    isMatch
                                        ? Icons.check_circle_outline
                                        : (h.hasShortage ? Icons.warning_amber_rounded : Icons.info_outline),
                                    color: isMatch
                                        ? const Color(0xFF059669)
                                        : (h.hasShortage ? const Color(0xFFDC2626) : const Color(0xFF2563EB)),
                                    size: 20,
                                  ),
                                ),
                                title: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '${h.vehicleNo.isEmpty ? '' : '${h.vehicleNo} • '}${h.salesmanName} • $reportDayStr',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      CurrencyFormatter.format(h.totalCounted),
                                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14, color: AppTheme.primary),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: isMatch ? Colors.green.shade50 : Colors.red.shade50,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        isMatch
                                            ? 'MATCH'
                                            : (h.hasShortage
                                                ? '-${CurrencyFormatter.format(h.variance.abs())}'
                                                : '+${CurrencyFormatter.format(h.variance)}'),
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: isMatch ? Colors.green.shade800 : Colors.red.shade800,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                subtitle: Padding(
                                  padding: const EdgeInsets.only(top: 4.0),
                                  child: Text(
                                    '${h.businessName == "All" ? "Both Firms" : h.businessName}$denomLine',
                                    style: TextStyle(fontSize: 11, color: Colors.blueGrey.shade600),
                                  ),
                                ),
                                trailing: IconButton(
                                  icon: const Icon(Icons.share, size: 18, color: AppTheme.primary),
                                  onPressed: () {
                                    Navigator.pop(ctx);
                                    final text = provider.generateCashHandoverWhatsAppText(h);
                                    Clipboard.setData(ClipboardData(text: text));
                                    launchUrl(
                                      Uri.parse('https://api.whatsapp.com/send?text=${Uri.encodeComponent(text)}'),
                                      mode: LaunchMode.externalApplication,
                                    );
                                  },
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _showModeBillsSheet(
    BuildContext context,
    CollectionProvider provider,
    PaymentMode mode,
  ) {
    final bills = provider.getStaffCollectionsForReport(
      forDate: _selectedDate,
      business: _selectedBusiness,
      forStaffName: _effectiveStaffFilter,
      mode: mode,
    );
    final total = bills.fold<double>(0.0, (s, c) => s + c.collectedAmount);
    final dateStr = DateFormat('dd MMM yyyy').format(_selectedDate);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        builder: (_, scrollCtrl) => Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${mode.label} Bills • $_effectiveStaffDisplay ($dateStr)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    CurrencyFormatter.format(total),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      color: AppTheme.cashColor,
                    ),
                  ),
                ],
              ),
              const Divider(height: 16),
              Expanded(
                child: bills.isEmpty
                    ? Center(
                        child: Text(
                          'No ${mode.label} bills on $dateStr',
                          style: TextStyle(color: Colors.blueGrey.shade500),
                        ),
                      )
                    : ListView.separated(
                        controller: scrollCtrl,
                        itemCount: bills.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (_, idx) {
                          final item = bills[idx];
                          final timeStr = DateFormat('hh:mm a').format(item.collectedAt);
                          final notesText = item.paymentMode == PaymentMode.cash
                              ? formatCashDenominationsSummary(
                                  item.cashDenominations,
                                  returnedDenominations:
                                      item.cashReturnedDenominations,
                                )
                              : '';
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 4,
                            ),
                            title: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    provider.formatOutletDisplay(item.shopName),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  CurrencyFormatter.format(item.collectedAmount),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 14,
                                    color: AppTheme.cashColor,
                                  ),
                                ),
                              ],
                            ),
                            subtitle: Text(
                              'Bill #${item.billNumber} • ${item.businessName} • $timeStr'
                              '${notesText.isNotEmpty ? '\n$notesText' : ''}',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: Colors.blueGrey.shade600,
                              ),
                            ),
                            onTap: () {
                              Navigator.pop(ctx);
                              showDialog(
                                context: context,
                                builder: (_) => CollectionDetailsDialog(
                                  collection: item,
                                ),
                              );
                            },
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    AuthProvider? auth;
    try {
      auth = context.watch<AuthProvider>();
    } catch (_) {
      auth = null;
    }
    final currentUser = auth?.currentUser;
    final staffUsers = auth?.users ?? UserModel.getInitialUsers();
    final canSelectAnyStaff =
        currentUser == null ||
        currentUser.isSuperAdmin ||
        currentUser.isOffice ||
        currentUser.isAkashUser;
    final staffBreakdown = provider.getCashCounterStaffBreakdown(
      forDate: _selectedDate,
      business: _selectedBusiness,
      staffUsers: staffUsers,
    );
    final dropdownStaffValue = _isAllStaffSelected
        ? 'All'
        : (staffBreakdown.any((s) => s.staffName == _selectedStaffName)
              ? _selectedStaffName
              : (staffBreakdown.isNotEmpty
                    ? staffBreakdown.first.staffName
                    : 'All'));

    if (canSelectAnyStaff &&
        dropdownStaffValue != _selectedStaffName &&
        !(dropdownStaffValue == 'All' && _isAllStaffSelected)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _selectedStaffName = dropdownStaffValue);
        _loadExistingHandoverIfAny();
      });
    }

    final cashSummary = _getCashSummary(provider);
    final modeBreakdown = provider.getStaffCollectionModeBreakdown(
      forDate: _selectedDate,
      business: _selectedBusiness,
      forStaffName: _effectiveStaffFilter,
    );
    final receiptNotesSummary = provider.getCollectedCashDenominationsSummary(
      forDate: _selectedDate,
      business: _selectedBusiness,
      forStaffName: _effectiveStaffFilter,
    );
    final combinedNotesSummary = _isAllStaffSelected
        ? provider.getCombinedStaffHandoverNotesSummary(
            forDate: _selectedDate,
            business: _selectedBusiness,
          )
        : null;
    final expectedCash = _isAllStaffSelected
        ? cashSummary.collectedCash
        : cashSummary.netCashInHand;
    final totalCounted = _isAllStaffSelected && combinedNotesSummary != null
        ? combinedNotesSummary.totalFromNotes
        : _calculateTotalCounted();
    final variance = totalCounted - expectedCash;
    final isMatch = variance.abs() <= 0.01;
    final isShortage = variance < -0.01;
    final dateStr = DateFormat('dd MMM yyyy').format(_selectedDate);
    final isSubmitMode = widget.isSubmitReportFlow || !canSelectAnyStaff;
    final canEditCounts = isSubmitMode;
    final loadedReport = _loadedHandover;
    final allStaffTotalCash = staffBreakdown.fold<double>(
      0.0,
      (sum, e) => sum + e.cashCollected,
    );
    final submittedStaffCount = staffBreakdown
        .where(
          (e) =>
              provider.getLatestReportForStaff(
                _selectedDate,
                staffName: e.staffName,
                business: _selectedBusiness,
              ) !=
              null,
        )
        .length;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: Text(
          isSubmitMode ? 'Submit Report' : 'Staff Reports',
        ),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'Back',
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.history_rounded),
            tooltip: 'Saved Reports',
            onPressed: () => _showHistoryModal(context),
          ),
          if (canEditCounts)
            IconButton(
              icon: const Icon(Icons.refresh_rounded),
              tooltip: 'Reset Counts',
              onPressed: _clearAllCounts,
            ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (currentUser?.isSuperAdmin == true || currentUser?.isOffice == true)
              Padding(padding: const EdgeInsets.only(bottom: 12), child: FilledButton.icon(
                key: const ValueKey('open_vehicle_reports'),
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const VehicleTeamReportScreen())),
                icon: const Icon(Icons.local_shipping), label: const Text('Vehicle reports & person shortages'))),
            // Filter Bar: Date & Firm Selectors
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.border),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      // Date Selector
                      Expanded(
                        child: InkWell(
                          onTap: _pickDate,
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            decoration: BoxDecoration(
                              color: Colors.grey.shade50,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: AppTheme.border),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.calendar_month_outlined, size: 16, color: AppTheme.primary),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      dateStr,
                                      maxLines: 1,
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      // Business Filter Dropdown
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            color: Colors.grey.shade50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppTheme.border),
                          ),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              isExpanded: true,
                              itemHeight: kMinInteractiveDimension,
                              onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
                              value: _selectedBusiness,
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                              items: const [
                                DropdownMenuItem(value: 'All', child: Text('Both Firms')),
                                DropdownMenuItem(value: 'Purva Enterprises', child: Text('Purva')),
                                DropdownMenuItem(value: 'Manas Sales', child: Text('Manas')),
                              ],
                              onChanged: (val) {
                                if (val != null) {
                                  setState(() => _selectedBusiness = val);
                                  _loadExistingHandoverIfAny();
                                }
                              },
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (canSelectAnyStaff) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppTheme.border),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          key: const ValueKey('cash_counter_staff_dropdown'),
                          isExpanded: true,
                          itemHeight: kMinInteractiveDimension,
                          onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
                          value: dropdownStaffValue,
                          hint: const Text('Select Staff'),
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF0F172A),
                          ),
                          items: [
                            DropdownMenuItem<String>(
                              value: 'All',
                              child: Text(
                                'All Staff • ${CurrencyFormatter.format(allStaffTotalCash)}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            for (final entry in staffBreakdown)
                              DropdownMenuItem<String>(
                                value: entry.staffName,
                                child: Text(
                                  '${entry.staffName} • ${CurrencyFormatter.format(entry.cashCollected)}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (val) {
                            if (val == null) return;
                            setState(() => _selectedStaffName = val);
                            _loadExistingHandoverIfAny();
                          },
                        ),
                      ),
                    ),
                    if (staffBreakdown.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 32,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                key: const ValueKey('cash_counter_chip_All'),
                                avatar: submittedStaffCount > 0 &&
                                        submittedStaffCount ==
                                            staffBreakdown.length
                                    ? const Icon(
                                        Icons.check_circle,
                                        size: 14,
                                        color: Color(0xFF059669),
                                      )
                                    : null,
                                label: Text(
                                  'All Staff • ${CurrencyFormatter.format(allStaffTotalCash)}',
                                  style: const TextStyle(fontSize: 11),
                                ),
                                selected: dropdownStaffValue == 'All',
                                visualDensity: VisualDensity.compact,
                                onSelected: (_) {
                                  setState(() => _selectedStaffName = 'All');
                                  _loadExistingHandoverIfAny();
                                },
                              ),
                            ),
                            for (final entry in staffBreakdown)
                              Builder(
                                builder: (_) {
                                  final hasRep =
                                      provider.getLatestReportForStaff(
                                        _selectedDate,
                                        staffName: entry.staffName,
                                        business: _selectedBusiness,
                                      ) !=
                                      null;
                                  final selected =
                                      dropdownStaffValue == entry.staffName;
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: ChoiceChip(
                                      key: ValueKey(
                                        'cash_counter_chip_${entry.staffName}',
                                      ),
                                      avatar: hasRep
                                          ? const Icon(
                                              Icons.check_circle,
                                              size: 14,
                                              color: Color(0xFF059669),
                                            )
                                          : null,
                                      label: Text(
                                        '${entry.staffName} • ${CurrencyFormatter.format(entry.cashCollected)}',
                                        style: const TextStyle(fontSize: 11),
                                      ),
                                      selected: selected,
                                      visualDensity: VisualDensity.compact,
                                      onSelected: (_) {
                                        setState(
                                          () => _selectedStaffName =
                                              entry.staffName,
                                        );
                                        _loadExistingHandoverIfAny();
                                      },
                                    ),
                                  );
                                },
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Total Collection Summary Card (Cash + UPI + Cheque + Bank)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '$_effectiveStaffDisplay • $dateStr',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.2,
                            color: Color(0xFF1E293B),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: (_isAllStaffSelected
                                  ? submittedStaffCount > 0
                                  : loadedReport != null)
                              ? const Color(0xFFECFDF5)
                              : const Color(0xFFFEF3C7),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: (_isAllStaffSelected
                                    ? submittedStaffCount > 0
                                    : loadedReport != null)
                                ? const Color(0xFF6EE7B7)
                                : const Color(0xFFFCD34D),
                          ),
                        ),
                        child: Text(
                          _isAllStaffSelected
                              ? '$submittedStaffCount/${staffBreakdown.length} SUBMITTED'
                              : (loadedReport != null
                                    ? 'SUBMITTED ${DateFormat('hh:mm a').format(loadedReport.createdAt)}'
                                    : 'NOT SUBMITTED'),
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: (_isAllStaffSelected
                                    ? submittedStaffCount > 0
                                    : loadedReport != null)
                                ? const Color(0xFF047857)
                                : const Color(0xFF92400E),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            CurrencyFormatter.format(
                              modeBreakdown.totalCollected,
                            ),
                            key: const ValueKey('report_total_collected_value'),
                            style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          '${modeBreakdown.totalReceipts} receipts',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (loadedReport != null &&
                      _selectedBusiness != 'All' &&
                      loadedReport.businessName != _selectedBusiness)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Showing report submitted under ${loadedReport.businessName == "All" ? "Both Firms" : loadedReport.businessName}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF1D4ED8),
                        ),
                      ),
                    ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _buildModeStatBadge(
                        'Cash',
                        modeBreakdown.cashCollected,
                        AppTheme.cashColor,
                        badgeKey: const ValueKey('report_cash_mode_badge'),
                        onTap: () => _showModeBillsSheet(
                          context,
                          provider,
                          PaymentMode.cash,
                        ),
                      ),
                      _buildModeStatBadge(
                        'UPI',
                        modeBreakdown.upiCollected,
                        AppTheme.upiColor,
                        badgeKey: const ValueKey('report_upi_mode_badge'),
                        onTap: () => _showModeBillsSheet(
                          context,
                          provider,
                          PaymentMode.upi,
                        ),
                      ),
                      _buildModeStatBadge(
                        'Cheque',
                        modeBreakdown.chequeCollected,
                        AppTheme.chequeColor,
                        badgeKey: const ValueKey('report_cheque_mode_badge'),
                        onTap: () => _showModeBillsSheet(
                          context,
                          provider,
                          PaymentMode.cheque,
                        ),
                      ),
                      _buildModeStatBadge(
                        'NEFT/Bank',
                        modeBreakdown.neftCollected,
                        AppTheme.netBankingColor,
                        badgeKey: const ValueKey('report_neft_mode_badge'),
                        onTap: () => _showModeBillsSheet(
                          context,
                          provider,
                          PaymentMode.netBanking,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Live Reconciliation Matcher Card
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: isMatch
                      ? [const Color(0xFF065F46), const Color(0xFF047857)]
                      : (isShortage
                          ? [const Color(0xFF991B1B), const Color(0xFFB91C1C)]
                          : [const Color(0xFF1E40AF), const Color(0xFF2563EB)]),
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: (isMatch
                            ? const Color(0xFF047857)
                            : (isShortage ? const Color(0xFFB91C1C) : const Color(0xFF2563EB)))
                        .withValues(alpha: 0.3),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'CASH COUNT',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.85),
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.7,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              isMatch
                                  ? Icons.check_circle_rounded
                                  : (isShortage ? Icons.error_rounded : Icons.info_rounded),
                              size: 13,
                              color: Colors.white,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              isMatch ? 'MATCH' : (isShortage ? 'SHORT' : 'EXTRA'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      CurrencyFormatter.format(totalCounted),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 32,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.5,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: () => _showModeBillsSheet(
                              context,
                              provider,
                              PaymentMode.cash,
                            ),
                            borderRadius: BorderRadius.circular(6),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        _isAllStaffSelected
                                            ? 'All System Cash (Submitted ${CurrencyFormatter.format(cashSummary.handedOverCash)})'
                                            : (cashSummary.handedOverCash > 0.01
                                                  ? 'System (-${CurrencyFormatter.format(cashSummary.handedOverCash)})'
                                                  : 'System Cash'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 11),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Icon(Icons.open_in_new_rounded, size: 11, color: Colors.white.withValues(alpha: 0.8)),
                                  ],
                                ),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    CurrencyFormatter.format(expectedCash),
                                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Container(
                          width: 1,
                          height: 24,
                          margin: const EdgeInsets.symmetric(horizontal: 10),
                          color: Colors.white.withValues(alpha: 0.2),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                'Difference',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 11),
                              ),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Text(
                                  isMatch
                                      ? '₹0'
                                      : (isShortage
                                          ? '-${CurrencyFormatter.format(variance.abs())}'
                                          : '+${CurrencyFormatter.format(variance)}'),
                                  style: TextStyle(
                                    color: isMatch ? Colors.greenAccent : (isShortage ? const Color(0xFFFCA5A5) : Colors.yellowAccent),
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Denomination Counter Heading
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Cash Notes',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                  ),
                ),
                if (canEditCounts && receiptNotesSummary.receiptCountWithNotes > 0)
                  TextButton.icon(
                    onPressed: () {
                      setState(() => _applyReceiptDenominationSummary(provider));
                    },
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    ),
                    icon: const Icon(Icons.sync_rounded, size: 14),
                    label: Text(
                      _prefilledFromReceipts
                          ? 'From ${receiptNotesSummary.receiptCountWithNotes} receipts'
                          : 'Fill from receipts',
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                    ),
                  ),
              ],
            ),
            if (receiptNotesSummary.totalReturned > 0.01) ...[
              const SizedBox(height: 4),
              Text(
                'Includes -${CurrencyFormatter.format(receiptNotesSummary.totalReturned)} change returned (Net ${CurrencyFormatter.format(receiptNotesSummary.totalFromNotes)})',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFB45309),
                ),
              ),
            ],
            const SizedBox(height: 10),

            // Denominations List
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.border),
              ),
              child: Column(
                children: [
                  _buildNoteRow(
                    500,
                    const Color(0xFF065F46),
                    editable: canEditCounts,
                    overrideCount: combinedNotesSummary?.count500,
                  ),
                  const Divider(height: 1),
                  _buildNoteRow(
                    200,
                    const Color(0xFFC2410C),
                    editable: canEditCounts,
                    overrideCount: combinedNotesSummary?.count200,
                  ),
                  const Divider(height: 1),
                  _buildNoteRow(
                    100,
                    const Color(0xFF4338CA),
                    editable: canEditCounts,
                    overrideCount: combinedNotesSummary?.count100,
                  ),
                  const Divider(height: 1),
                  _buildNoteRow(
                    50,
                    const Color(0xFF0284C7),
                    editable: canEditCounts,
                    overrideCount: combinedNotesSummary?.count50,
                  ),
                  const Divider(height: 1),
                  _buildNoteRow(
                    20,
                    const Color(0xFF0D9488),
                    editable: canEditCounts,
                    overrideCount: combinedNotesSummary?.count20,
                  ),
                  const Divider(height: 1),
                  _buildNoteRow(
                    10,
                    const Color(0xFF78350F),
                    editable: canEditCounts,
                    overrideCount: combinedNotesSummary?.count10,
                  ),
                  const Divider(height: 1),
                  _buildCoinsRow(
                    editable: canEditCounts,
                    overrideCoins: combinedNotesSummary?.coinsAmount,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          border: const Border(top: BorderSide(color: Color(0xFFE2E8F0))),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 8,
              offset: const Offset(0, -2),
            ),
          ],
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: Row(
              children: [
                if (isSubmitMode) ...[
                  Expanded(
                    child: ElevatedButton.icon(
                      key: const ValueKey('cash_counter_submit_btn'),
                      icon: _isSaving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.fact_check_rounded, size: 17),
                      label: Text(
                        _isSaving
                            ? 'Saving...'
                            : (_existingHandoverId != null
                                  ? 'Update Report'
                                  : 'Submit Report'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        minimumSize: const Size(0, 48),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: _isSaving ? null : _saveHandover,
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: ElevatedButton.icon(
                    icon: const Icon(Icons.share, size: 18),
                    label: const Text(
                      'WhatsApp',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF25D366),
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 48),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: _shareOnWhatsApp,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNoteRow(
    int note,
    Color badgeColor, {
    bool editable = true,
    int? overrideCount,
  }) {
    final count = (!editable && overrideCount != null)
        ? overrideCount
        : _getNoteCount(note);
    final subtotal = note * count;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          // Currency Badge
          Container(
            width: 58,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: badgeColor.withValues(alpha: 0.3)),
            ),
            child: Text(
              '₹$note',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w900,
                color: badgeColor,
              ),
            ),
          ),
          const SizedBox(width: 10),

          // Count Controls: [-] [TextField] [+]
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (editable) ...[
                _buildStepperButton(
                  icon: Icons.remove,
                  onPressed: () => _updateNoteCount(note, -1),
                ),
                const SizedBox(width: 4),
              ],
              SizedBox(
                width: 48,
                height: 36,
                child: !editable && overrideCount != null
                    ? Container(
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.grey.shade300),
                        ),
                        child: Text(
                          '$overrideCount',
                          key: ValueKey('cash_note_input_$note'),
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                      )
                    : TextField(
                        key: ValueKey('cash_note_input_$note'),
                        controller: _noteControllers[note],
                        readOnly: !editable,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        decoration: InputDecoration(
                          contentPadding: EdgeInsets.zero,
                          filled: !editable,
                          fillColor: !editable ? const Color(0xFFF8FAFC) : null,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(6),
                            borderSide: BorderSide(color: Colors.grey.shade300),
                          ),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
              ),
              if (editable) ...[
                const SizedBox(width: 4),
                _buildStepperButton(
                  icon: Icons.add,
                  onPressed: () => _updateNoteCount(note, 1),
                ),
              ],
            ],
          ),

          const SizedBox(width: 8),

          // Subtotal
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  CurrencyFormatter.format(subtotal.toDouble()),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: count > 0 ? const Color(0xFF0F172A) : Colors.grey.shade400,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCoinsRow({bool editable = true, double? overrideCoins}) {
    final coins = (!editable && overrideCoins != null)
        ? overrideCoins
        : _getCoinsAmount();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Container(
            width: 58,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.amber.shade50,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: Colors.amber.shade300),
            ),
            child: Text(
              'Coins',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w900,
                color: Colors.amber.shade900,
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 100,
            height: 36,
            child: !editable && overrideCoins != null
                ? Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Colors.grey.shade300),
                    ),
                    child: Text(
                      CurrencyFormatter.format(overrideCoins),
                      key: const ValueKey('cash_coins_input'),
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                  )
                : TextField(
                    key: const ValueKey('cash_coins_input'),
                    controller: _coinsController,
                    readOnly: !editable,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                    decoration: InputDecoration(
                      prefixText: '₹ ',
                      prefixStyle: TextStyle(
                        color: Colors.blueGrey.shade600,
                        fontSize: 13,
                      ),
                      filled: !editable,
                      fillColor: !editable ? const Color(0xFFF8FAFC) : null,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(6),
                        borderSide: BorderSide(color: Colors.grey.shade300),
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  CurrencyFormatter.format(coins),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: coins > 0 ? const Color(0xFF0F172A) : Colors.grey.shade400,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModeStatBadge(
    String label,
    double amount,
    Color color, {
    Key? badgeKey,
    VoidCallback? onTap,
  }) {
    return InkWell(
      key: badgeKey,
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$label: ',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
            Text(
              CurrencyFormatter.format(amount),
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 3),
              Icon(Icons.chevron_right_rounded, size: 14, color: color),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildStepperButton({required IconData icon, required VoidCallback onPressed}) {
    return InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: Colors.grey.shade100,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: Colors.grey.shade300),
        ),
        child: Icon(icon, size: 16, color: Colors.blueGrey.shade800),
      ),
    );
  }
}
