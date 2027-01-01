import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/vehicle_collection_model.dart';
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
  final _responsible = <String>{};
  bool _saving = false;
  String? _error;
  String? _loadedKey;
  @override
  void dispose() {
    _cash.dispose();
    super.dispose();
  }

  void _reset() {
    _loadedKey = null;
    _cash.clear();
    _responsible.clear();
    _error = null;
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
      _cash.text = admin
          ? settlement?.actualCash?.toStringAsFixed(2) ?? ''
          : ownReport?.totalCounted.toStringAsFixed(2) ?? '';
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
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(member.value),
                      subtitle: Text(
                        report == null
                            ? 'Report not submitted'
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
      for (final u in auth.users)
        if (u.isDriver) u.id: u.plainName,
      for (final v in p.vehicleCollections.where((v) => v.isTeamSettlement))
        ...v.crewNames,
    };
    if (!names.containsKey(_person)) _person = names.keys.firstOrNull;
    final entries = _person == null
        ? <VehicleCollectionModel>[]
        : p.shortagesForPerson(_person!, _range.start, _range.end);
    final total = entries.fold<int>(
      0,
      (sum, v) => sum + (v.shortageSharesPaise[_person] ?? 0),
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
                  (v.shortageSharesPaise[_person] ?? 0) / 100,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
