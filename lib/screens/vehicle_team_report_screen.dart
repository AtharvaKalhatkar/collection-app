import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/vehicle_collection_model.dart';
import '../models/cash_handover_model.dart';
import '../models/collection_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/vehicle_team_report_service.dart';
import '../utils/currency_formatter.dart';

class VehicleTeamReportScreen extends StatefulWidget {
  const VehicleTeamReportScreen({super.key, this.initialDate});
  final DateTime? initialDate;
  @override
  State<VehicleTeamReportScreen> createState() =>
      _VehicleTeamReportScreenState();
}

class _VehicleTeamReportScreenState extends State<VehicleTeamReportScreen> {
  late DateTime _date;
  @override
  void initState() {
    super.initState();
    _date = widget.initialDate ?? DateTime.now();
  }

  String? _vehicle;
  final _cash = TextEditingController();
  final Map<int, TextEditingController> _noteControllers = {
    500: TextEditingController(text: '0'),
    200: TextEditingController(text: '0'),
    100: TextEditingController(text: '0'),
    50: TextEditingController(text: '0'),
    20: TextEditingController(text: '0'),
    10: TextEditingController(text: '0'),
  };
  final TextEditingController _coinsController = TextEditingController(text: '0');
  final _responsible = <String>{};
  bool _saving = false;
  String? _error;
  String? _loadedKey;
  @override
  void dispose() {
    _cash.dispose();
    for (final c in _noteControllers.values) {
      c.dispose();
    }
    _coinsController.dispose();
    super.dispose();
  }

  void _reset() {
    _loadedKey = null;
    _cash.clear();
    _clearNotesOnly();
    _responsible.clear();
    _error = null;
  }

  void _clearNotesOnly() {
    for (final c in _noteControllers.values) {
      c.text = '0';
    }
    _coinsController.text = '0';
  }

  int _noteCount(int denom) =>
      int.tryParse(_noteControllers[denom]?.text.trim() ?? '0') ?? 0;

  double _coinsAmt() => double.tryParse(_coinsController.text.trim()) ?? 0.0;

  bool get _hasAnyNotes =>
      _noteControllers.keys.any((d) => _noteCount(d) > 0) ||
      _coinsAmt() > 0.005;

  double _notesTotal() {
    double sum = 0.0;
    for (final d in const [500, 200, 100, 50, 20, 10]) {
      sum += d * _noteCount(d);
    }
    sum += _coinsAmt();
    return sum;
  }

  void _syncCashFromNotes() {
    final total = _notesTotal();
    _cash.text = total == total.roundToDouble()
        ? total.toInt().toString()
        : total.toStringAsFixed(2);
    _error = null;
  }

  void _adjustNote(int denom, int delta) {
    final updated = (_noteCount(denom) + delta).clamp(0, 9999);
    setState(() {
      _noteControllers[denom]?.text = updated.toString();
      _syncCashFromNotes();
    });
  }

  void _loadNotesFromHandover(CashHandoverModel report) {
    _noteControllers[500]?.text = report.count500.toString();
    _noteControllers[200]?.text = report.count200.toString();
    _noteControllers[100]?.text = report.count100.toString();
    _noteControllers[50]?.text = report.count50.toString();
    _noteControllers[20]?.text = report.count20.toString();
    _noteControllers[10]?.text = report.count10.toString();
    _coinsController.text =
        report.coinsAmount == report.coinsAmount.roundToDouble()
        ? report.coinsAmount.toInt().toString()
        : report.coinsAmount.toStringAsFixed(2);
  }

  bool _prefillFromReceipts(List<CollectionModel> receipts) {
    int c500 = 0, c200 = 0, c100 = 0, c50 = 0, c20 = 0, c10 = 0;
    double coins = 0.0;
    bool hasAny = false;
    void applyMap(Map<int, int>? map, int sign) {
      if (map == null || map.isEmpty) return;
      for (final e in map.entries) {
        if (e.key <= 0 || e.value <= 0) continue;
        hasAny = true;
        final d = e.value * sign;
        switch (e.key) {
          case 500:
            c500 += d;
          case 200:
            c200 += d;
          case 100:
            c100 += d;
          case 50:
            c50 += d;
          case 20:
            c20 += d;
          case 10:
            c10 += d;
          default:
            coins += e.key * d;
        }
      }
    }

    for (final c in receipts) {
      if (c.paymentMode != PaymentMode.cash || c.isBounced) continue;
      applyMap(c.cashDenominations, 1);
      applyMap(c.cashReturnedDenominations, -1);
    }
    _noteControllers[500]?.text = (c500 < 0 ? 0 : c500).toString();
    _noteControllers[200]?.text = (c200 < 0 ? 0 : c200).toString();
    _noteControllers[100]?.text = (c100 < 0 ? 0 : c100).toString();
    _noteControllers[50]?.text = (c50 < 0 ? 0 : c50).toString();
    _noteControllers[20]?.text = (c20 < 0 ? 0 : c20).toString();
    _noteControllers[10]?.text = (c10 < 0 ? 0 : c10).toString();
    final safeCoins = coins < 0 ? 0.0 : coins;
    _coinsController.text = safeCoins == safeCoins.roundToDouble()
        ? safeCoins.toInt().toString()
        : safeCoins.toStringAsFixed(2);
    return hasAny;
  }

  String _formatNotesSummary({
    required int c500,
    required int c200,
    required int c100,
    required int c50,
    required int c20,
    required int c10,
    required double coins,
  }) {
    final parts = <String>[
      if (c500 > 0) '₹500×$c500',
      if (c200 > 0) '₹200×$c200',
      if (c100 > 0) '₹100×$c100',
      if (c50 > 0) '₹50×$c50',
      if (c20 > 0) '₹20×$c20',
      if (c10 > 0) '₹10×$c10',
      if (coins > 0.005) 'Coins ${CurrencyFormatter.format(coins)}',
    ];
    return parts.isEmpty ? 'No notes entered' : parts.join(' • ');
  }

  Future<void> _save(
    CollectionProvider p,
    bool admin,
    Map<String, int> snapshot,
  ) async {
    final amount = double.tryParse(_cash.text.trim());
    if (amount == null || !amount.isFinite || amount < 0) {
      setState(() => _error = 'Enter the cash amount, zero or more.');
      return;
    }
    if (!admin && _hasAnyNotes && (_notesTotal() - amount).abs() > 0.01) {
      setState(
        () => _error =
            'Cash notes total (${CurrencyFormatter.format(_notesTotal())}) must match handed cash (${CurrencyFormatter.format(amount)}). Adjust notes or clear notes.',
      );
      return;
    }
    if (admin) {
      final shortage =
          VehicleTeamReportService.totalPaise(snapshot) -
          (amount * 100).round();
      Map<String, int> shares;
      try {
        shares = VehicleTeamReportService.splitShortage(shortage, _responsible);
      } catch (e) {
        setState(() => _error = e.toString().replaceFirst('Bad state: ', ''));
        return;
      }
      final crew = p.vehicleCrew(_date, _vehicle!);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Confirm vehicle cash'),
          content: Text(
            [
              'Vehicle: $_vehicle',
              'Actual cash: ${CurrencyFormatter.format(amount)}',
              if (shares.isEmpty)
                'No cash shortage will be charged.'
              else
                ...shares.entries.map(
                  (e) =>
                      '${crew[e.key]}: ${CurrencyFormatter.format(e.value / 100)} shortage',
                ),
              '',
              'Saving again replaces the previous confirmation for this vehicle and date.',
            ].join('\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Back'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirm'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    } else {
      final systemCash = VehicleTeamReportService.totalPaise(snapshot) / 100;
      final diffPaise =
          (amount * 100).round() - VehicleTeamReportService.totalPaise(snapshot);
      final notesSummary = _formatNotesSummary(
        c500: _noteCount(500),
        c200: _noteCount(200),
        c100: _noteCount(100),
        c50: _noteCount(50),
        c20: _noteCount(20),
        c10: _noteCount(10),
        coins: _coinsAmt(),
      );
      final statusLine = diffPaise == 0
          ? 'MATCHED: Cash equals your system cash.'
          : diffPaise < 0
          ? 'SHORTAGE WARNING: ${CurrencyFormatter.format(diffPaise.abs() / 100)} short vs system cash. Please adjust notes if needed.'
          : 'EXTRA CASH: ${CurrencyFormatter.format(diffPaise / 100)} above system cash.';
      final firstConfirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const ValueKey('driver_report_confirm_1'),
          title: const Text('Confirm 1 of 2: Verify Cash & Notes'),
          content: Text(
            [
              'Vehicle: $_vehicle',
              'Your system cash: ${CurrencyFormatter.format(systemCash)}',
              'Cash handing to office: ${CurrencyFormatter.format(amount)}',
              'Notes: $notesSummary',
              '',
              statusLine,
            ].join('\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Adjust Notes'),
            ),
            FilledButton(
              key: const ValueKey('driver_report_confirm_1_next'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Continue (1/2)'),
            ),
          ],
        ),
      );
      if (firstConfirm != true || !mounted) return;

      final secondConfirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const ValueKey('driver_report_confirm_2'),
          title: const Text('Confirm 2 of 2: Final Submission'),
          content: Text(
            'Final confirmation: Submit ${CurrencyFormatter.format(amount)} for $_vehicle on ${DateFormat('dd MMM yyyy').format(_date)}? Pending deliveries will return to office.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const ValueKey('driver_report_confirm_2_submit'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Yes, Submit Report'),
            ),
          ],
        ),
      );
      if (secondConfirm != true || !mounted) return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (admin) {
        await p.confirmVehicleCash(
          date: _date,
          vehicle: _vehicle!,
          actualCash: amount,
          responsibleIds: _responsible,
          reviewedCashSnapshot: snapshot,
        );
      } else {
        await p.submitVehicleReport(
          date: _date,
          vehicle: _vehicle!,
          countedCash: amount,
          count500: _noteCount(500),
          count200: _noteCount(200),
          count100: _noteCount(100),
          count50: _noteCount(50),
          count20: _noteCount(20),
          count10: _noteCount(10),
          coinsAmount: _coinsAmt(),
        );
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            admin
                ? 'Vehicle cash confirmed. Shortage totals updated.'
                : 'Report submitted under $_vehicle. Pending deliveries returned to office for reassignment.',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Bad state: ', ''));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<CollectionProvider>();
    final user = context.watch<AuthProvider>().currentUser;
    final admin = user?.isSuperAdmin == true || user?.isOffice == true;
    if (user == null || (!admin && !user.isDriver)) {
      return const Scaffold(
        body: Center(
          child: Text('Driver, Office or Super Admin login required.'),
        ),
      );
    }
    final vehicleOptions = <String>{
      for (final d in p.vehicleAssignments(
        _date,
        driverId: admin ? null : user.id,
      ))
        d.vehicleNo,
      ...p.vehicleNumbersForDate(_date, collectorId: admin ? null : user.id),
      for (final h in p.cashHandovers)
        if (VehicleTeamReportService.sameDay(h.date, _date) &&
            h.vehicleNo.isNotEmpty &&
            (admin || h.collectorId == user.id))
          h.vehicleNo,
    };
    final vehicles = {
      for (final v in vehicleOptions) VehicleTeamReportService.vehicleKey(v): v,
    }.values.toList()..sort();
    if (!vehicles.contains(_vehicle)) {
      _vehicle = vehicles.firstOrNull;
      _reset();
    }
    final deliveryRun = p.deliveryDispatches
        .where(
          (d) =>
              VehicleTeamReportService.sameDay(d.dispatchDate, _date) &&
              VehicleTeamReportService.vehicleKey(d.vehicleNo) ==
                  VehicleTeamReportService.vehicleKey(_vehicle ?? '') &&
              (admin || d.includesDriver(user.id)),
        )
        .toList();
    final deliveredCount = deliveryRun.where((d) => d.isDelivered).length;
    final pendingCount = deliveryRun
        .where((d) => !d.isDelivered && !d.isCancelled)
        .length;
    final cancelledCount = deliveryRun.where((d) => d.isCancelled).length;
    final runSubmitted =
        deliveryRun.isNotEmpty && deliveryRun.every(p.isDispatchReported);
    final crew = _vehicle == null
        ? <String, String>{}
        : p.vehicleCrew(_date, _vehicle!);
    final receipts = _vehicle == null
        ? <CollectionModel>[]
        : p.vehicleReceipts(
            _date,
            _vehicle!,
            collectorId: admin ? null : user.id,
          );
    final snapshot = _vehicle == null
        ? <String, int>{}
        : VehicleTeamReportService.cashSnapshot(
            p.vehicleReceipts(
              _date,
              _vehicle!,
              collectorId: admin ? null : user.id,
            ),
          );
    final expected = VehicleTeamReportService.totalPaise(snapshot) / 100;
    final reports = _vehicle == null
        ? null
        : p.vehicleReports(_date, _vehicle!);
    final ownReport = reports
        ?.where((h) => h.collectorId == user.id)
        .firstOrNull;
    final settlement = _vehicle == null
        ? null
        : p.vehicleSettlement(_date, _vehicle!);
    final locked =
        settlement != null &&
        VehicleTeamReportService.sameSnapshot(
          settlement.receiptCashPaise,
          VehicleTeamReportService.cashSnapshot(
            p.vehicleReceipts(_date, _vehicle!),
          ),
        );
    final key = '${DateFormat('yyyyMMdd').format(_date)}|$_vehicle|${user.id}';
    if (_loadedKey != key) {
      _loadedKey = key;
      _clearNotesOnly();
      if (admin) {
        _cash.text = settlement?.actualCash?.toStringAsFixed(2) ?? '';
      } else if (ownReport != null) {
        final hasSavedNotes =
            ownReport.count500 > 0 ||
            ownReport.count200 > 0 ||
            ownReport.count100 > 0 ||
            ownReport.count50 > 0 ||
            ownReport.count20 > 0 ||
            ownReport.count10 > 0 ||
            ownReport.coinsAmount > 0;
        if (hasSavedNotes) {
          _loadNotesFromHandover(ownReport);
          _syncCashFromNotes();
        } else {
          _prefillFromReceipts(receipts);
          _cash.text = ownReport.totalCounted.toStringAsFixed(2);
        }
      } else {
        final hasReceiptNotes = _prefillFromReceipts(receipts);
        if (hasReceiptNotes) {
          _syncCashFromNotes();
        } else {
          _cash.text = '';
        }
      }
      _responsible.clear(); // Explicit selection is required on every review.
    }
    final parsedActual = double.tryParse(_cash.text);
    final actual =
        parsedActual != null && parsedActual.isFinite && parsedActual >= 0
        ? parsedActual
        : 0.0;
    final shortage =
        ((expected * 100).round() - (actual * 100).round()).clamp(0, 1 << 53) /
        100;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          admin ? 'Vehicle reports & cash check' : 'Submit vehicle report',
        ),
        actions: [
          if (admin)
            IconButton(
              tooltip: 'Person shortage totals',
              icon: const Icon(Icons.person_search),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const StaffShortageScreen()),
              ),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          OutlinedButton.icon(
            icon: const Icon(Icons.calendar_today),
            label: Text(DateFormat('dd MMM yyyy').format(_date)),
            onPressed: _saving
                ? null
                : () async {
                    final date = await showDatePicker(
                      context: context,
                      initialDate: _date,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2040),
                    );
                    if (date != null && mounted) {
                      setState(() {
                        _date = date;
                        _reset();
                      });
                    }
                  },
          ),
          if (vehicles.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'No vehicle assignment or vehicle report for this date.',
              ),
            ),
          if (vehicles.isNotEmpty) ...[
            DropdownButtonFormField<String>(
              key: ValueKey('vehicle_report_$_vehicle'),
              initialValue: _vehicle,
              decoration: const InputDecoration(
                labelText: 'Vehicle name / number',
              ),
              isExpanded: true,
              items: vehicles
                  .map((v) => DropdownMenuItem(value: v, child: Text(v)))
                  .toList(),
              onChanged: _saving
                  ? null
                  : (v) => setState(() {
                      _vehicle = v;
                      _reset();
                    }),
            ),
            const SizedBox(height: 16),
            Text(
              'Team: ${crew.values.join(' + ')}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            if (!admin && deliveryRun.isNotEmpty) ...[
              Card(
                key: const ValueKey('vehicle_delivery_summary'),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Delivery report',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          Text('Delivered: $deliveredCount'),
                          Text('Pending delivery: $pendingCount'),
                          if (cancelledCount > 0)
                            Text('Cancelled: $cancelledCount'),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        runSubmitted
                            ? 'Report submitted. Pending deliveries are with office for reassignment.'
                            : 'Submit this report to finish this run. Pending deliveries automatically return to office for reassignment; delivered bills go for office checking.',
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            Text(
              '${admin ? 'Vehicle system cash' : 'Your system cash'}: ${CurrencyFormatter.format(expected)}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text(
              '${receipts.length} receipts • UPI, bank and cheques are excluded from cash.',
            ),
            if (admin) ...[
              const SizedBox(height: 12),
              for (final member in crew.entries)
                Builder(
                  builder: (_) {
                    final report = reports
                        ?.where((h) => h.collectorId == member.key)
                        .firstOrNull;
                    final notesText = report == null
                        ? ''
                        : _formatNotesSummary(
                            c500: report.count500,
                            c200: report.count200,
                            c100: report.count100,
                            c50: report.count50,
                            c20: report.count20,
                            c10: report.count10,
                            coins: report.coinsAmount,
                          );
                    final hasReportNotes =
                        notesText.isNotEmpty && notesText != 'No notes entered';
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(member.value),
                      subtitle: Text(
                        report == null
                            ? 'Report not submitted'
                            : hasReportNotes
                            ? 'System ${CurrencyFormatter.format(report.totalExpected)} • submitted cash ${CurrencyFormatter.format(report.totalCounted)}\nNotes: $notesText'
                            : 'System ${CurrencyFormatter.format(report.totalExpected)} • submitted cash ${CurrencyFormatter.format(report.totalCounted)}',
                      ),
                      leading: Icon(
                        report == null
                            ? Icons.pending_outlined
                            : Icons.check_circle_outline,
                      ),
                    );
                  },
                ),
              OutlinedButton.icon(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const StaffShortageScreen(),
                  ),
                ),
                icon: const Icon(Icons.person_search),
                label: const Text('Person shortage totals'),
              ),
            ],
            if (settlement != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  VehicleTeamReportService.sameSnapshot(
                        settlement.receiptCashPaise,
                        VehicleTeamReportService.cashSnapshot(
                          p.vehicleReceipts(_date, _vehicle!),
                        ),
                      )
                      ? 'Office checked: ${CurrencyFormatter.format(settlement.actualCash ?? 0)} received.'
                      : 'Collections changed after office confirmation. Office must review this vehicle again.',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('vehicle_actual_cash'),
              controller: _cash,
              enabled: !_saving && (admin || !locked),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: admin
                    ? 'Actual cash received at office'
                    : 'Cash you are handing to office',
                prefixText: '₹ ',
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
            if (!admin) ...[
              const SizedBox(height: 8),
              Builder(
                builder: (_) {
                  final diffPaise =
                      (actual * 100).round() - (expected * 100).round();
                  final isMatched = diffPaise == 0;
                  final isExtra = diffPaise > 0;
                  final color = isMatched
                      ? Colors.green.shade700
                      : isExtra
                      ? Colors.blue.shade700
                      : Colors.red.shade700;
                  return Container(
                    key: const ValueKey('vehicle_cash_match_banner'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: color.withValues(alpha: 0.4)),
                    ),
                    child: Text(
                      isMatched
                          ? 'System cash matched: ${CurrencyFormatter.format(expected)}'
                          : isExtra
                          ? 'Extra cash vs system: +${CurrencyFormatter.format(diffPaise / 100)}'
                          : 'Cash mismatch: ${CurrencyFormatter.format(diffPaise.abs() / 100)} short vs system cash — adjust notes below.',
                      style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 10),
              Card(
                key: const ValueKey('vehicle_cash_counter_card'),
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: Colors.grey.shade300),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Cash Counter (Adjust Notes)',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                            ),
                          ),
                          TextButton(
                            key: const ValueKey(
                              'vehicle_fill_notes_from_receipts',
                            ),
                            onPressed: _saving || locked
                                ? null
                                : () => setState(() {
                                    if (_prefillFromReceipts(receipts)) {
                                      _syncCashFromNotes();
                                    }
                                  }),
                            child: const Text('From receipts'),
                          ),
                          TextButton(
                            key: const ValueKey('vehicle_clear_notes'),
                            onPressed: _saving || locked
                                ? null
                                : () => setState(() {
                                    _clearNotesOnly();
                                    _syncCashFromNotes();
                                  }),
                            child: const Text('Clear'),
                          ),
                        ],
                      ),
                      for (final denom in const [500, 200, 100, 50, 20, 10])
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 58,
                                child: Text(
                                  '₹$denom',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.remove_circle_outline),
                                visualDensity: VisualDensity.compact,
                                onPressed: _saving || locked
                                    ? null
                                    : () => _adjustNote(denom, -1),
                              ),
                              SizedBox(
                                width: 54,
                                height: 36,
                                child: TextField(
                                  key: ValueKey('vehicle_note_input_$denom'),
                                  controller: _noteControllers[denom],
                                  enabled: !_saving && !locked,
                                  keyboardType: TextInputType.number,
                                  textAlign: TextAlign.center,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly,
                                  ],
                                  decoration: const InputDecoration(
                                    contentPadding: EdgeInsets.symmetric(
                                      vertical: 6,
                                      horizontal: 6,
                                    ),
                                    border: OutlineInputBorder(),
                                  ),
                                  onChanged: (_) =>
                                      setState(_syncCashFromNotes),
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.add_circle_outline),
                                visualDensity: VisualDensity.compact,
                                onPressed: _saving || locked
                                    ? null
                                    : () => _adjustNote(denom, 1),
                              ),
                              Expanded(
                                child: Text(
                                  CurrencyFormatter.format(
                                    denom * _noteCount(denom).toDouble(),
                                  ),
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          const SizedBox(
                            width: 58,
                            child: Text(
                              'Coins',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 110,
                            height: 36,
                            child: TextField(
                              key: const ValueKey('vehicle_coins_input'),
                              controller: _coinsController,
                              enabled: !_saving && !locked,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              textAlign: TextAlign.center,
                              decoration: const InputDecoration(
                                prefixText: '₹',
                                contentPadding: EdgeInsets.symmetric(
                                  vertical: 6,
                                  horizontal: 8,
                                ),
                                border: OutlineInputBorder(),
                              ),
                              onChanged: (_) => setState(_syncCashFromNotes),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              'Notes Total: ${CurrencyFormatter.format(_notesTotal())}',
                              textAlign: TextAlign.right,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Text('Cash shortage: ${CurrencyFormatter.format(shortage)}'),
            if (admin && shortage > 0) ...[
              const Text(
                'Tick the people to charge. The shortage is split equally; a one-paisa remainder is assigned once.',
              ),
              for (final member in crew.entries)
                CheckboxListTile(
                  key: ValueKey('shortage_person_${member.key}'),
                  title: Text(member.value),
                  value: _responsible.contains(member.key),
                  onChanged: _saving
                      ? null
                      : (yes) => setState(() {
                          if (yes == true) {
                            _responsible.add(member.key);
                          } else {
                            _responsible.remove(member.key);
                          }
                        }),
                ),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(_error!, style: const TextStyle(color: Colors.red)),
              ),
            FilledButton.icon(
              key: const ValueKey('save_vehicle_report'),
              onPressed: _saving || (!admin && locked)
                  ? null
                  : () => _save(p, admin, snapshot),
              icon: const Icon(Icons.save),
              label: Text(
                _saving
                    ? 'Saving…'
                    : admin
                    ? 'Confirm cash & save shortage'
                    : 'Submit my report',
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class StaffShortageScreen extends StatefulWidget {
  const StaffShortageScreen({super.key});
  @override
  State<StaffShortageScreen> createState() => _StaffShortageScreenState();
}

class _StaffShortageScreenState extends State<StaffShortageScreen> {
  String? _person;
  DateTimeRange _range = DateTimeRange(
    start: DateTime(DateTime.now().year, DateTime.now().month, 1),
    end: DateTime.now(),
  );
  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final p = context.watch<CollectionProvider>();
    if (auth.currentUser?.isSuperAdmin != true &&
        auth.currentUser?.isOffice != true) {
      return const Scaffold(
        body: Center(child: Text('Office or Super Admin login required.')),
      );
    }
    final names = <String, String>{
      '__ALL__': 'All Staff',
      for (final u in auth.users)
        if (u.isDriver) u.id: u.plainName,
      for (final v in p.vehicleCollections.where((v) => v.isTeamSettlement))
        ...v.crewNames,
    };
    if (!names.containsKey(_person)) _person = '__ALL__';
    final isAllPeople = _person == '__ALL__';
    final entries = _person == null
        ? <VehicleCollectionModel>[]
        : isAllPeople
        ? p.vehicleCollections
              .where(
                (v) =>
                    v.isTeamSettlement &&
                    !v.date.isBefore(
                      DateTime(_range.start.year, _range.start.month, _range.start.day),
                    ) &&
                    !v.date.isAfter(
                      DateTime(_range.end.year, _range.end.month, _range.end.day, 23, 59, 59),
                    ) &&
                    v.shortageSharesPaise.values.any((s) => s > 0),
              )
              .toList()
        : p.shortagesForPerson(_person!, _range.start, _range.end);
    final total = entries.fold<int>(
      0,
      (sum, v) =>
          sum +
          (isAllPeople
              ? v.shortageSharesPaise.values.fold<int>(0, (a, b) => a + b)
              : (v.shortageSharesPaise[_person] ?? 0)),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Person shortage totals')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButtonFormField<String>(
            key: ValueKey('shortage_filter_$_person'),
            initialValue: _person,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Person'),
            items: names.entries
                .map(
                  (e) => DropdownMenuItem(value: e.key, child: Text(e.value)),
                )
                .toList(),
            onChanged: (v) => setState(() => _person = v),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.date_range),
            label: Text(
              '${DateFormat('dd MMM yyyy').format(_range.start)} – ${DateFormat('dd MMM yyyy').format(_range.end)}',
            ),
            onPressed: () async {
              final range = await showDateRangePicker(
                context: context,
                firstDate: DateTime(2020),
                lastDate: DateTime(2040),
                initialDateRange: _range,
              );
              if (range != null && mounted) setState(() => _range = range);
            },
          ),
          Text(
            'Total shortage assigned: ${CurrencyFormatter.format(total / 100)}',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const Text(
            'Confirmed cash shortages for the selected dates. Each vehicle confirmation is counted once.',
          ),
          if (entries.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text('No shortage assigned in this date range.'),
            ),
          for (final v in entries)
            ListTile(
              title: Text(v.vehicleNo),
              subtitle: Text(
                '${DateFormat('dd MMM yyyy').format(v.date)} • confirmed by ${v.receivedByName}',
              ),
              trailing: Text(
                CurrencyFormatter.format(
                  (isAllPeople
                          ? v.shortageSharesPaise.values.fold<int>(
                              0,
                              (a, b) => a + b,
                            )
                          : (v.shortageSharesPaise[_person] ?? 0)) /
                      100,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
