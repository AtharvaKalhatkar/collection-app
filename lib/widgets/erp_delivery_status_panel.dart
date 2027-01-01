import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/erp_billing_models.dart';
import '../models/pending_bill_model.dart';
import '../models/user_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/sales_invoice_pdf_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/marathi_search_helper.dart';
import 'erp_delivery_process_panel.dart';

/// Delivery progress and office verification are independent of payment status.
class ErpDeliveryStatusPanel extends StatefulWidget {
  const ErpDeliveryStatusPanel({
    super.key,
    required this.firmNotifier,
    required this.onEdit,
    required this.onCancel,
    required this.onDelete,
    required this.onSendToTally,
  });
  final ValueNotifier<String> firmNotifier;
  final Future<void> Function(SalesBillModel) onEdit, onCancel, onDelete;
  final Future<void> Function(List<SalesBillModel>) onSendToTally;
  @override
  State<ErpDeliveryStatusPanel> createState() => _ErpDeliveryStatusPanelState();
}

class _ErpDeliveryStatusPanelState extends State<ErpDeliveryStatusPanel> {
  String _mode = 'Pending delivery';
  DateTimeRange? _range;
  String _query = '';
  final _selected = <String>{};
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    widget.firmNotifier.addListener(_firmChanged);
  }

  void _firmChanged() {
    if (mounted) setState(_selected.clear);
  }

  @override
  void dispose() {
    widget.firmNotifier.removeListener(_firmChanged);
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) setState(_selected.clear);
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Bad state: ', ''))),
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _assign(
    CollectionProvider p,
    List<PendingBillModel> bills,
  ) async {
    final drivers = context
        .read<AuthProvider>()
        .users
        .where((u) => u.isActive && u.isDriver)
        .toList();
    if (drivers.isEmpty)
      throw StateError('Create an active driver login before assigning bills.');
    UserModel driver = drivers.first;
    UserModel? second;
    final vehicles = p.vehicles
        .where((v) => v.trim().isNotEmpty)
        .toSet()
        .toList();
    var vehicle = vehicles.firstOrNull ?? '';
    var date = DateTime.now();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) => AlertDialog(
          title: Text('Assign ${bills.length} pending deliveries'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: driver.id,
                  decoration: const InputDecoration(labelText: 'Driver'),
                  items: drivers
                      .map(
                        (d) => DropdownMenuItem(
                          value: d.id,
                          child: Text(d.plainName),
                        ),
                      )
                      .toList(),
                  onChanged: (id) => refresh(() {
                    driver = drivers.firstWhere((d) => d.id == id);
                    if (second?.id == id) second = null;
                  }),
                ),
                DropdownButtonFormField<String>(
                  key: ValueKey(driver.id),
                  initialValue: second?.id ?? '',
                  decoration: const InputDecoration(
                    labelText: 'Second person (optional)',
                  ),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('None')),
                    ...drivers
                        .where((d) => d.id != driver.id)
                        .map(
                          (d) => DropdownMenuItem(
                            value: d.id,
                            child: Text(d.plainName),
                          ),
                        ),
                  ],
                  onChanged: (id) => refresh(
                    () => second = drivers.where((d) => d.id == id).firstOrNull,
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: const ValueKey('status_assign_vehicle'),
                  initialValue: vehicle,
                  isExpanded: true,
                  menuMaxHeight: 320,
                  decoration: const InputDecoration(
                    labelText: 'Vehicle number',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: '',
                      child: Text('No vehicle selected'),
                    ),
                    ...vehicles.map(
                      (v) => DropdownMenuItem(
                        value: v,
                        child: Text(v, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                  ],
                  onChanged: (v) => refresh(() => vehicle = v ?? ''),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.date_range),
                  label: Text(
                    'Delivery date: ${DateFormat('dd MMM yyyy').format(date)}',
                  ),
                  onPressed: () async {
                    final value = await showDatePicker(
                      context: ctx,
                      initialDate: date,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2040),
                    );
                    if (value != null) refresh(() => date = value);
                  },
                ),
                const Text(
                  'The new assignment replaces the active driver assignment. Previous submitted reports stay saved.',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Back'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Assign'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    await p.dispatchBillsToDriver(
      bills: bills,
      driver: driver,
      secondDriver: second,
      vehicleNo: vehicle,
      dispatchDate: date,
      assignedBy: p.currentUser?.plainName ?? 'Office',
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<CollectionProvider>();
    final admin =
        context.watch<AuthProvider>().currentUser?.isSuperAdmin == true;
    final search = MarathiSearchHelper.prepareQuery(_query);
    final bills = p.allPendingBills.where((b) {
      if (b.businessName != widget.firmNotifier.value ||
          b.status.toLowerCase() == 'cancelled')
        return false;
      final d = p.getDispatchForBill(b.id);
      if (d?.isCancelled == true) return false;
      if (_mode == 'Delivered') {
        if (d?.isDelivered != true) return false;
      } else if (_mode == 'Pending delivery') {
        if (d?.isDelivered == true ||
            (d == null && !p.isBillForDeliveryDispatch(b)))
          return false;
      }
      final date = DateUtils.dateOnly(
        _mode == 'Delivered'
            ? (d?.completedAt ?? d?.dispatchDate ?? b.invoiceDate)
            : (d?.dispatchDate ?? b.invoiceDate),
      );
      if (_range != null &&
          (date.isBefore(DateUtils.dateOnly(_range!.start)) ||
              date.isAfter(DateUtils.dateOnly(_range!.end))))
        return false;
      return search.matchesFields([
        b.billNumber,
        b.shopName,
        b.routeName,
        d?.crewNames ?? '',
        d?.vehicleNo ?? '',
      ]);
    }).toList()..sort((a, b) => b.invoiceDate.compareTo(a.invoiceDate));
    final selected = bills.where((b) => _selected.contains(b.id)).toList();
    final toConfirm = selected
        .where((b) {
          final d = p.getDispatchForBill(b.id);
          return d?.isDelivered == true && d?.isOfficeConfirmed != true;
        })
        .map((b) => b.id)
        .toSet();
    final sales = selected
        .map(p.getSalesBillForPendingBill)
        .whereType<SalesBillModel>()
        .toList();
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final mode in [
                        'Pending delivery',
                        'Delivered',
                        'Issues',
                      ])
                        ChoiceChip(
                          key: ValueKey('delivery_status_$mode'),
                          label: Text(mode),
                          selected: _mode == mode,
                          onSelected: _busy
                              ? null
                              : (_) => setState(() {
                                  _mode = mode;
                                  _selected.clear();
                                }),
                        ),
                      if (_mode != 'Issues')
                        OutlinedButton.icon(
                          key: const ValueKey('status_date_range'),
                          icon: const Icon(Icons.date_range),
                          label: Text(
                            _range == null
                                ? 'Date range: All dates'
                                : '${DateFormat('dd MMM yy').format(_range!.start)} – ${DateFormat('dd MMM yy').format(_range!.end)}',
                          ),
                          onPressed: () async {
                            final result = await showDateRangePicker(
                              context: context,
                              initialEntryMode: DatePickerEntryMode.input,
                              firstDate: DateTime(2020),
                              lastDate: DateTime(2040),
                              initialDateRange: _range,
                            );
                            if (result != null && mounted)
                              setState(() {
                                _range = result;
                                _selected.clear();
                              });
                          },
                        ),
                      if (_range != null)
                        TextButton(
                          onPressed: () => setState(() {
                            _range = null;
                            _selected.clear();
                          }),
                          child: const Text('All dates'),
                        ),
                    ],
                  ),
                  if (_mode != 'Issues') ...[
                    const SizedBox(height: 10),
                    TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: 'Search invoice, outlet, driver or vehicle',
                      ),
                      onChanged: (v) => setState(() {
                        _query = v;
                        _selected.clear();
                      }),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '${bills.length} bills • ${CurrencyFormatter.format(bills.fold<double>(0, (v, b) => v + b.totalAmount))}',
                        ),
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() {
                                  if (selected.length == bills.length) {
                                    _selected.clear();
                                  } else {
                                    _selected.addAll(bills.map((b) => b.id));
                                  }
                                }),
                          child: Text(
                            selected.length == bills.length && bills.isNotEmpty
                                ? 'Clear selection'
                                : 'Select all',
                          ),
                        ),
                        if (_mode == 'Pending delivery')
                          FilledButton.icon(
                            key: const ValueKey('status_assign'),
                            onPressed: _busy || selected.isEmpty
                                ? null
                                : () => _run(() => _assign(p, selected)),
                            icon: const Icon(Icons.local_shipping_outlined),
                            label: Text('Assign selected (${selected.length})'),
                          ),
                        if (_mode == 'Delivered')
                          FilledButton.icon(
                            key: const ValueKey('status_confirm'),
                            onPressed: _busy || toConfirm.isEmpty
                                ? null
                                : () => _run(() async {
                                    final yes = await showDialog<bool>(
                                      context: context,
                                      builder: (ctx) => AlertDialog(
                                        title: const Text(
                                          'Confirm these deliveries?',
                                        ),
                                        content: Text(
                                          'Office confirms ${toConfirm.length} deliveries. Only Super Admin can edit or cancel these bills afterwards. Payments can still be collected.',
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(ctx, false),
                                            child: const Text('Back'),
                                          ),
                                          FilledButton(
                                            onPressed: () =>
                                                Navigator.pop(ctx, true),
                                            child: const Text(
                                              'Confirm delivered',
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (yes == true)
                                      await p.confirmDeliveredBills(toConfirm);
                                  }),
                            icon: const Icon(Icons.verified_outlined),
                            label: Text(
                              'Confirm delivered (${toConfirm.length})',
                            ),
                          ),
                        OutlinedButton(
                          onPressed: _busy || sales.isEmpty
                              ? null
                              : () => _run(() => widget.onSendToTally(sales)),
                          child: const Text('Send selected to Tally'),
                        ),
                      ],
                    ),
                    if (_mode == 'Delivered')
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          'Awaiting office check = driver reported delivery. Office confirmed = checked and locked. Payment due is tracked separately.',
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
          if (_busy) const LinearProgressIndicator(),
          Expanded(
            child: _mode == 'Issues'
                ? ErpDeliveryProcessPanel(
                    firmNotifier: widget.firmNotifier,
                    issuesOnly: true,
                  )
                : bills.isEmpty
                ? const Center(
                    child: Text('No bills match this status and date range.'),
                  )
                : ListView.builder(
                    itemCount: bills.length,
                    itemBuilder: (ctx, i) {
                      final b = bills[i];
                      final d = p.getDispatchForBill(b.id);
                      final sb = p.getSalesBillForPendingBill(b);
                      final delivered = d?.isDelivered == true;
                      final status = d?.isOfficeConfirmed == true
                          ? 'Office confirmed'
                          : delivered
                          ? 'Awaiting office check'
                          : d != null && p.isDispatchPendingReassignment(d)
                          ? 'Pending reassignment'
                          : d == null
                          ? 'Not assigned'
                          : 'Out for delivery';
                      return Card(
                        key: ValueKey('status_bill_${b.id}'),
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Checkbox(
                                value: _selected.contains(b.id),
                                onChanged: _busy
                                    ? null
                                    : (v) => setState(() {
                                        if (v == true) {
                                          _selected.add(b.id);
                                        } else {
                                          _selected.remove(b.id);
                                        }
                                      }),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '#${b.billNumber} • ${p.formatBillingDisplay(b.shopName)}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    Text(
                                      '${DateFormat('dd MMM yyyy').format(d?.dispatchDate ?? b.invoiceDate)} • ${b.routeName} • ${CurrencyFormatter.format(b.totalAmount)}',
                                    ),
                                    Text(
                                      '$status${d == null ? '' : ' • ${d.crewNames} • ${d.vehicleNo}'}',
                                    ),
                                    if (d?.isOfficeConfirmed == true)
                                      Text(
                                        'Checked by ${d!.officeConfirmedBy} • ${DateFormat('dd MMM, HH:mm').format(d.officeConfirmedAt!)}',
                                      ),
                                    if (sb != null)
                                      Wrap(
                                        spacing: 4,
                                        children: [
                                          TextButton.icon(
                                            onPressed: () =>
                                                SalesInvoicePdfService.showSalesInvoicePreviewDialog(
                                                  context,
                                                  sb,
                                                ),
                                            icon: const Icon(
                                              Icons.visibility_outlined,
                                            ),
                                            label: const Text('View / Print'),
                                          ),
                                          if (!delivered || admin)
                                            TextButton(
                                              onPressed: _busy
                                                  ? null
                                                  : () => _run(
                                                      () => widget.onEdit(sb),
                                                    ),
                                              child: const Text('Edit'),
                                            ),
                                          if (!delivered || admin)
                                            TextButton(
                                              onPressed: _busy
                                                  ? null
                                                  : () => _run(
                                                      () => widget.onCancel(sb),
                                                    ),
                                              child: const Text('Cancel bill'),
                                            ),
                                          if (admin)
                                            TextButton(
                                              onPressed: _busy
                                                  ? null
                                                  : () => _run(
                                                      () => widget.onDelete(sb),
                                                    ),
                                              child: const Text('Delete'),
                                            ),
                                        ],
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
