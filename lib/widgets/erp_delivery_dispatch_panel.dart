import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/erp_billing_models.dart';
import '../models/pending_bill_model.dart';
import '../models/user_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/sales_invoice_pdf_service.dart';
import '../utils/confirm_delete_helper.dart';
import '../utils/currency_formatter.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/theme.dart';

class ErpDeliveryDispatchPanel extends StatefulWidget {
  final ValueNotifier<String>? firmNotifier;

  const ErpDeliveryDispatchPanel({super.key, this.firmNotifier});

  @override
  State<ErpDeliveryDispatchPanel> createState() =>
      _ErpDeliveryDispatchPanelState();
}

class _ErpDeliveryDispatchPanelState extends State<ErpDeliveryDispatchPanel> {
  DateTime _selectedDate = DateTime.now();
  bool _allDates = true;
  String _selectedFirm = 'All';
  String _selectedRouteId = 'All';
  String _assignFilter = 'Unassigned'; // 'Unassigned', 'Dispatched', 'All'
  String _searchQuery = '';
  final _searchCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  final Set<String> _selectedBillIds = {};
  String? _selectedDriverId;
  String _secondDriverId = '';
  String _selectedVehicle = '';
  bool _dispatching = false;

  @override
  void initState() {
    super.initState();
    widget.firmNotifier?.addListener(_onExternalFirmChanged);
  }

  @override
  void didUpdateWidget(covariant ErpDeliveryDispatchPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.firmNotifier != widget.firmNotifier) {
      oldWidget.firmNotifier?.removeListener(_onExternalFirmChanged);
      widget.firmNotifier?.addListener(_onExternalFirmChanged);
    }
  }

  void _onExternalFirmChanged() {
    if (!mounted) return;
    setState(() => _selectedBillIds.clear());
  }

  @override
  void dispose() {
    widget.firmNotifier?.removeListener(_onExternalFirmChanged);
    _searchCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final auth = context.watch<AuthProvider>();
    final drivers = auth.users.where((u) => u.isActive && u.isDriver).toList();
    if (_selectedDriverId == null && drivers.isNotEmpty) {
      _selectedDriverId = drivers.first.id;
    } else if (_selectedDriverId != null &&
        drivers.every((d) => d.id != _selectedDriverId)) {
      _selectedDriverId = drivers.isNotEmpty ? drivers.first.id : null;
    }
    if (_secondDriverId == _selectedDriverId ||
        !drivers.any((d) => d.id == _secondDriverId)) {
      _secondDriverId = '';
    }
    if (_selectedVehicle.isEmpty && provider.vehicles.isNotEmpty) {
      _selectedVehicle = provider.vehicles.first;
    }

    final dispatchMap = {
      for (final d in provider.deliveryDispatches) d.pendingBillId: d,
    };

    final search = MarathiSearchHelper.prepareQuery(_searchQuery);
    final filteredBills = provider.allPendingBills.where((bill) {
      if (!provider.isBillForDeliveryDispatch(bill)) return false;
      final disp = dispatchMap[bill.id];
      final isPendingReassign = disp != null && provider.isDispatchPendingReassignment(disp);
      if (_assignFilter == 'Unassigned') {
        if (bill.status == 'paid' || bill.isPaid) return false;
        if (disp != null && !isPendingReassign) return false;
      } else if (_assignFilter == 'Dispatched') {
        if (disp == null || isPendingReassign) return false;
      } else {
        if ((disp == null || isPendingReassign) &&
            (bill.status == 'paid' || bill.isPaid)) {
          return false;
        }
      }
      if (!isPendingReassign &&
          !_allDates &&
          !_isSameDay(bill.invoiceDate, _selectedDate) &&
          !_isSameDay(bill.deliveryDate, _selectedDate) &&
          !(disp != null && _isSameDay(disp.dispatchDate, _selectedDate))) {
        return false;
      }
      final activeFirm = widget.firmNotifier?.value;
      if (activeFirm != null) {
        if (bill.businessName != activeFirm) return false;
      } else if (_selectedFirm != 'All' && bill.businessName != _selectedFirm) {
        return false;
      }
      if (_selectedRouteId != 'All' && bill.routeId != _selectedRouteId) {
        return false;
      }
      if (!search.matchesFields([bill.shopName, bill.billNumber, bill.routeName,
          provider.englishNameOverrideFor(bill.shopName)])) return false;
      return true;
    }).toList();

    final visibleSelected = filteredBills.where((b) {
      final d = dispatchMap[b.id];
      final locked = d != null && (d.isDelivered || d.isCancelled);
      return !locked && _selectedBillIds.contains(b.id);
    }).toList();
    final selectedTotal = visibleSelected.fold<double>(
      0.0,
      (s, b) => s + b.balanceDue,
    );
    final selectableBills = filteredBills.where((b) {
      final d = dispatchMap[b.id];
      return d == null || (!d.isDelivered && !d.isCancelled);
    }).toList();
    final allChecked =
        selectableBills.isNotEmpty &&
        visibleSelected.length == selectableBills.length;

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Filter Header
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.chevron_left),
                          tooltip: 'Previous Day',
                          onPressed: () => setState(() {
                            _allDates = false;
                            _selectedDate = _selectedDate.subtract(
                              const Duration(days: 1),
                            );
                          }),
                        ),
                        InkWell(
                          onTap: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _selectedDate,
                              firstDate: DateTime(2020),
                              lastDate: DateTime(2035),
                            );
                            if (picked != null) {
                              setState(() {
                                _allDates = false;
                                _selectedDate = picked;
                              });
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: _allDates
                                  ? const Color(0xFFF1F5F9)
                                  : const Color(0xFFEFF6FF),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: const Color(0xFFBFDBFE),
                              ),
                            ),
                            child: Text(
                              _allDates
                                  ? 'All Dates'
                                  : DateFormat(
                                      'dd MMM yyyy',
                                    ).format(_selectedDate),
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.chevron_right),
                          tooltip: 'Next Day',
                          onPressed: () => setState(() {
                            _allDates = false;
                            _selectedDate = _selectedDate.add(
                              const Duration(days: 1),
                            );
                          }),
                        ),
                        FilterChip(
                          label: const Text(
                            'All Dates',
                            style: TextStyle(fontSize: 12),
                          ),
                          selected: _allDates,
                          onSelected: (v) => setState(() => _allDates = v),
                        ),
                      ],
                    ),
                    if (widget.firmNotifier == null)
                      SizedBox(
                        width: 185,
                        child: DropdownButtonFormField<String>(
                          key: ValueKey('disp_firm_$_selectedFirm'),
                          initialValue: _selectedFirm,
                          isExpanded: true,
                          isDense: true,
                          decoration: const InputDecoration(
                            labelText: 'Firm',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 'All',
                              child: Text(
                                'All Firms',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            DropdownMenuItem(
                              value: 'Purva Enterprises',
                              child: Text(
                                'Purva Enterprises',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            DropdownMenuItem(
                              value: 'Manas Sales',
                              child: Text(
                                'Manas Sales',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                          onChanged: (v) =>
                              setState(() => _selectedFirm = v ?? 'All'),
                        ),
                      ),
                    SizedBox(
                      width: 185,
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('disp_route_$_selectedRouteId'),
                        initialValue:
                            provider.allRoutes.any(
                              (r) => r.id == _selectedRouteId,
                            )
                            ? _selectedRouteId
                            : 'All',
                        isExpanded: true,
                        isDense: true,
                        decoration: const InputDecoration(
                          labelText: 'Route Filter',
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          const DropdownMenuItem(
                            value: 'All',
                            child: Text('All Routes'),
                          ),
                          ...provider.allRoutes.map(
                            (r) => DropdownMenuItem(
                              value: r.id,
                              child: Text(
                                provider.formatBillingDisplay(r.name),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                        onChanged: (v) =>
                            setState(() => _selectedRouteId = v ?? 'All'),
                      ),
                    ),
                    SizedBox(
                      width: 220,
                      child: TextField(
                        controller: _searchCtrl,
                        decoration: const InputDecoration(
                          hintText: 'Search shop / bill #...',
                          prefixIcon: Icon(Icons.search, size: 18),
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (v) => setState(() => _searchQuery = v),
                      ),
                    ),
                    Wrap(
                      spacing: 6,
                      children: ['Unassigned', 'Dispatched', 'All']
                          .map(
                            (mode) => ChoiceChip(
                              label: Text(
                                mode,
                                style: const TextStyle(fontSize: 12),
                              ),
                              selected: _assignFilter == mode,
                              onSelected: (_) =>
                                  setState(() => _assignFilter = mode),
                            ),
                          )
                          .toList(),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(height: 1),
                const SizedBox(height: 10),
                // Driver Assignment Controls Bar
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Checkbox(
                      value: allChecked,
                      onChanged: filteredBills.isEmpty
                          ? null
                          : (checked) {
                              setState(() {
                                if (checked == true) {
                                  _selectedBillIds.addAll(
                                    filteredBills.map((b) => b.id),
                                  );
                                } else {
                                  _selectedBillIds.removeAll(
                                    filteredBills.map((b) => b.id),
                                  );
                                }
                              });
                            },
                    ),
                    Text(
                      'Select All (${visibleSelected.length}/${filteredBills.length}) • ${CurrencyFormatter.format(selectedTotal)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                      ),
                    ),
                    SizedBox(
                      width: 230,
                      child: DropdownButtonFormField<String>(
                        key: ValueKey(
                          'disp_driver_${_selectedDriverId}_${drivers.length}',
                        ),
                        initialValue: _selectedDriverId,
                        isExpanded: true,
                        isDense: true,
                        decoration: const InputDecoration(
                          labelText: 'Assign to Delivery Driver',
                          border: OutlineInputBorder(),
                        ),
                        items: drivers
                            .map(
                              (d) => DropdownMenuItem(
                                value: d.id,
                                child: Text(
                                  '${d.plainName} (${d.phone})',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (v) => setState(() {
                          _selectedDriverId = v;
                          if (_secondDriverId == v) _secondDriverId = '';
                        }),
                      ),
                    ),
                    SizedBox(
                      width: 230,
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('disp_second_${_selectedDriverId}_$_secondDriverId'),
                        initialValue: drivers.any((d) => d.id == _secondDriverId) ? _secondDriverId : '',
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Second person (driver login)', border: OutlineInputBorder()),
                        items: [
                          const DropdownMenuItem(value: '', child: Text('None — one person')),
                          ...drivers.where((d) => d.id != _selectedDriverId).map((d) => DropdownMenuItem(value: d.id, child: Text(d.plainName))),
                        ],
                        onChanged: (v) => setState(() => _secondDriverId = v ?? ''),
                      ),
                    ),
                    SizedBox(
                      width: 190,
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('disp_veh_$_selectedVehicle'),
                        initialValue:
                            provider.vehicles.contains(_selectedVehicle)
                            ? _selectedVehicle
                            : null,
                        isExpanded: true,
                        isDense: true,
                        decoration: const InputDecoration(
                          labelText: 'Vehicle (Opt)',
                          border: OutlineInputBorder(),
                        ),
                        items: provider.vehicles
                            .map(
                              (v) => DropdownMenuItem(
                                value: v,
                                child: Text(v, overflow: TextOverflow.ellipsis),
                              ),
                            )
                            .toList(),
                        onChanged: (v) =>
                            setState(() => _selectedVehicle = v ?? ''),
                      ),
                    ),
                    ElevatedButton.icon(
                      key: const ValueKey('dispatch_assign_btn'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF0284C7),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                      ),
                      onPressed:
                          (_dispatching ||
                              visibleSelected.isEmpty ||
                              _selectedDriverId == null)
                          ? null
                          : () async {
                              final driver = drivers.firstWhere(
                                (d) => d.id == _selectedDriverId,
                              );
                              final assignedCount = visibleSelected.length;
                              setState(() => _dispatching = true);
                              try {
                              await provider.dispatchBillsToDriver(
                                bills: visibleSelected,
                                driver: driver,
                                secondDriver: drivers.where((d) => d.id == _secondDriverId).firstOrNull,
                                dispatchDate: _selectedDate,
                                vehicleNo: _selectedVehicle,
                                assignedBy:
                                    auth.currentUser?.plainName ??
                                    'Office Staff',
                                note: _noteCtrl.text.trim(),
                              );
                              } catch (e) {
                                if (!context.mounted) return;
                                setState(() => _dispatching = false);
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Bad state: ', ''))));
                                return;
                              }
                              if (!mounted) return;
                              setState(() {
                                _selectedBillIds.clear();
                                _dispatching = false;
                              });
                              if (context.mounted) {
                                final messenger = ScaffoldMessenger.of(context);
                                messenger.clearSnackBars();
                                messenger.showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      'Assigned $assignedCount bill(s) to ${driver.plainName}',
                                    ),
                                    backgroundColor: const Color(0xFF0284C7),
                                    duration: const Duration(seconds: 2),
                                    showCloseIcon: true,
                                    closeIconColor: Colors.white,
                                  ),
                                );
                                await _showAssignedDispatchesDialog(
                                  context,
                                  highlightDriverId: driver.id,
                                  initialDate: _selectedDate,
                                  initialAllDates: false,
                                );
                              }
                            },
                      icon: const Icon(Icons.local_shipping_rounded, size: 18),
                      label: Text(
                        _dispatching ? 'Assigning...' : 'Assign',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('dispatch_view_assigned_btn'),
                      onPressed: () => _showAssignedDispatchesDialog(
                        context,
                        highlightDriverId: _selectedDriverId,
                        initialDate: _selectedDate,
                        initialAllDates: false,
                      ),
                      icon: const Icon(
                        Icons.assignment_turned_in_outlined,
                        size: 17,
                      ),
                      label: Text(
                        'Assigned (${provider.deliveryDispatches.length})',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (_selectedDriverId != null)
                      OutlinedButton.icon(
                        onPressed: () {
                          final driver = drivers.firstWhere(
                            (d) => d.id == _selectedDriverId,
                          );
                          final driverBills = provider
                              .getDispatchedBillsForDriver(driver);
                          if (driverBills.isEmpty) {
                            final messenger = ScaffoldMessenger.of(context);
                            messenger.clearSnackBars();
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(
                                  'No active dispatched bills for ${driver.plainName} yet.',
                                ),
                                duration: const Duration(seconds: 2),
                                showCloseIcon: true,
                                closeIconColor: Colors.white,
                              ),
                            );
                            return;
                          }
                          SalesInvoicePdfService.printOrDownloadDriverTripSheet(
                            context,
                            driverName: driver.plainName,
                            vehicleNo: _selectedVehicle,
                            dispatchDate: _selectedDate,
                            bills: driverBills,
                            shops: provider.allShops,
                          );
                        },
                        icon: const Icon(Icons.print_outlined, size: 17),
                        label: const Text('Trip PDF'),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // Selectable Bills Table
          Expanded(
            child: filteredBills.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        _assignFilter == 'Unassigned'
                            ? 'No Sales Bills waiting for Delivery Dispatch (${_allDates ? "all dates" : DateFormat("dd MMM yyyy").format(_selectedDate)}).\nCreate a Manual Sales Bill or Convert Order to Bill — collection-only Pending Bills stay in Pending Bills.'
                            : 'No dispatched bills found for ${_allDates ? "all dates" : DateFormat("dd MMM yyyy").format(_selectedDate)} in this filter.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Color(0xFF64748B)),
                      ),
                    ),
                  )
                : ListView.separated(
                    itemCount: filteredBills.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (ctx, i) {
                      final bill = filteredBills[i];
                      final isChecked = _selectedBillIds.contains(bill.id);
                      final disp = dispatchMap[bill.id];
                      return InkWell(
                        onTap: () {
                          setState(() {
                            if (isChecked) {
                              _selectedBillIds.remove(bill.id);
                            } else {
                              _selectedBillIds.add(bill.id);
                            }
                          });
                        },
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: isChecked
                                ? const Color(0xFFEFF6FF)
                                : Colors.white,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isChecked
                                  ? const Color(0xFF3B82F6)
                                  : AppTheme.border,
                            ),
                          ),
                          child: Row(
                            children: [
                              Checkbox(
                                value: isChecked,
                                onChanged:
                                    (disp != null &&
                                        (disp.isDelivered || disp.isCancelled))
                                    ? null
                                    : (v) {
                                        setState(() {
                                          if (v == true) {
                                            _selectedBillIds.add(bill.id);
                                          } else {
                                            _selectedBillIds.remove(bill.id);
                                          }
                                        });
                                      },
                              ),
                              Expanded(
                                flex: 3,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      MarathiSearchHelper.toEnglishDisplay(
                                        bill.shopName,
                                      ),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                    Text(
                                      'Bill #${bill.billNumber} • ${DateFormat('dd MMM yyyy').format(bill.invoiceDate)} • ${bill.businessName} • Route: ${MarathiSearchHelper.toEnglishDisplay(bill.routeName)}',
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: Color(0xFF64748B),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (disp != null && disp.isPendingReassign)
                                Container(
                                  margin: const EdgeInsets.only(right: 10),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFEF3C7),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                      color: const Color(0xFFF59E0B),
                                    ),
                                  ),
                                  child: Text(
                                    'Pending • ${DateFormat('dd MMM').format(disp.dispatchDate)}',
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF92400E),
                                    ),
                                  ),
                                )
                              else if (disp != null) ...[
                                Container(
                                  margin: const EdgeInsets.only(right: 10),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: disp.status == 'assigned'
                                        ? const Color(0xFFE0F2FE)
                                        : (disp.isCancelled
                                              ? const Color(0xFFFEE2E2)
                                              : (disp.status == 'delivered_paid'
                                                    ? const Color(0xFFDCFCE7)
                                                    : const Color(0xFFFEF3C7))),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '${disp.vehicleNo.isNotEmpty ? "${disp.vehicleNo} • " : ""}${disp.crewNames} (${_statusTag(disp)})',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      if (!disp.isDelivered &&
                                          !disp.isCancelled) ...[
                                        const SizedBox(width: 4),
                                        InkWell(
                                          onTap: () => provider
                                              .unassignDispatch(bill.id),
                                          child: const Icon(
                                            Icons.close,
                                            size: 14,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                              Text(
                                CurrencyFormatter.format(bill.balanceDue),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 14,
                                  color: Color(0xFF0F172A),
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

  String _statusTag(DeliveryDispatchModel d) {
    if (d.status == 'delivered_paid') return 'Delivered (Paid)';
    if (d.status == 'delivered_pending' || d.status == 'delivered') {
      return 'Delivered (Credit)';
    }
    if (d.status == 'pending_redelivery') return 'Pending';
    if (d.status == 'cancelled') return 'Cancelled';
    return 'Assigned';
  }

  Future<void> _showAssignedDispatchesDialog(
    BuildContext context, {
    String? highlightDriverId,
    DateTime? initialDate,
    bool initialAllDates = false,
  }) async {
    DateTime popupDate = initialDate ?? DateTime.now();
    bool popupAllDates = initialAllDates;
    String filterVehicleKey = 'ALL';

    await showDialog<void>(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (dlgCtx, setDlgState) => Consumer2<CollectionProvider, AuthProvider>(
          builder: (ctx, provider, auth, _) {
            final billById = <String, PendingBillModel>{
              for (final b in provider.allPendingBills) b.id: b,
            };
            final driverById = <String, UserModel>{
              for (final u in auth.users) u.id: u,
            };

            final activeFirm = widget.firmNotifier?.value;
            final dateScoped = provider.deliveryDispatches.where((d) {
              if (d.isPendingReassign) return false;
              if (activeFirm != null &&
                  billById[d.pendingBillId]?.businessName != activeFirm) {
                return false;
              }
              if (!popupAllDates && !_isSameDay(d.dispatchDate, popupDate)) {
                return false;
              }
              return true;
            }).toList();

            // Group assigned bills by Date + Vehicle + Driver so user can see
            // exact vehicle count & exact bills per vehicle cleanly!
            String groupKeyOf(DeliveryDispatchModel d) {
              final veh = d.vehicleNo.trim().isEmpty
                  ? 'No Vehicle'
                  : d.vehicleNo.trim();
              final datePart = DateFormat('yyyy-MM-dd').format(d.dispatchDate);
              return '$datePart|$veh|${d.driverId}|${d.secondDriverId}';
            }

            final Map<String, List<DeliveryDispatchModel>> grouped = {};
            for (final d in dateScoped) {
              grouped.putIfAbsent(groupKeyOf(d), () => []).add(d);
            }
            final groupKeys = grouped.keys.toList()
              ..sort((a, b) {
                final da = grouped[a]!.first;
                final db = grouped[b]!.first;
                final dateCmp = db.dispatchDate.compareTo(da.dispatchDate);
                if (dateCmp != 0) return dateCmp;
                if (da.includesDriver(highlightDriverId ?? '') &&
                    !db.includesDriver(highlightDriverId ?? '')) {
                  return -1;
                }
                if (db.includesDriver(highlightDriverId ?? '') &&
                    !da.includesDriver(highlightDriverId ?? '')) {
                  return 1;
                }
                return da.vehicleNo.compareTo(db.vehicleNo);
              });

            final vehicleOptions =
                dateScoped
                    .map(
                      (d) => d.vehicleNo.trim().isEmpty
                          ? 'No Vehicle'
                          : d.vehicleNo.trim(),
                    )
                    .toSet()
                    .toList()
                  ..sort();
            if (filterVehicleKey != 'ALL' &&
                !vehicleOptions.contains(filterVehicleKey)) {
              filterVehicleKey = 'ALL';
            }

            final visibleKeys = filterVehicleKey == 'ALL'
                ? groupKeys
                : groupKeys.where((k) {
                    final d = grouped[k]!.first;
                    final veh = d.vehicleNo.trim().isEmpty
                        ? 'No Vehicle'
                        : d.vehicleNo.trim();
                    return veh == filterVehicleKey;
                  }).toList();

            final totalBills = visibleKeys.fold<int>(
              0,
              (s, k) => s + grouped[k]!.length,
            );
            final totalAmt = visibleKeys.fold<double>(
              0.0,
              (s, k) =>
                  s +
                  grouped[k]!.fold<double>(
                    0.0,
                    (bs, d) =>
                        bs + (billById[d.pendingBillId]?.totalAmount ?? 0.0),
                  ),
            );

            return AlertDialog(
              key: const ValueKey('assigned_dispatches_popup'),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              title: Row(
                children: [
                  const Icon(
                    Icons.local_shipping_rounded,
                    color: Color(0xFF0284C7),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Assigned Delivery Bills',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        Text(
                          '${popupAllDates ? "All Dates" : DateFormat("dd MMM yyyy").format(popupDate)} • $totalBills Bill(s) • ${CurrencyFormatter.format(totalAmt)}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF64748B),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(dlgCtx).pop(),
                  ),
                ],
              ),
              content: SizedBox(
                width: 720,
                height: 490,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Date + Vehicle Filter Strip
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.chevron_left, size: 19),
                              visualDensity: VisualDensity.compact,
                              onPressed: () => setDlgState(() {
                                popupAllDates = false;
                                popupDate = popupDate.subtract(
                                  const Duration(days: 1),
                                );
                              }),
                            ),
                            InkWell(
                              onTap: () async {
                                final picked = await showDatePicker(
                                  context: dlgCtx,
                                  initialDate: popupDate,
                                  firstDate: DateTime(2020),
                                  lastDate: DateTime(2035),
                                );
                                if (picked != null) {
                                  setDlgState(() {
                                    popupAllDates = false;
                                    popupDate = picked;
                                  });
                                }
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: popupAllDates
                                      ? const Color(0xFFF1F5F9)
                                      : const Color(0xFFEFF6FF),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: const Color(0xFFBFDBFE),
                                  ),
                                ),
                                child: Text(
                                  popupAllDates
                                      ? 'All Dates'
                                      : DateFormat(
                                          'dd MMM yyyy',
                                        ).format(popupDate),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.chevron_right, size: 19),
                              visualDensity: VisualDensity.compact,
                              onPressed: () => setDlgState(() {
                                popupAllDates = false;
                                popupDate = popupDate.add(
                                  const Duration(days: 1),
                                );
                              }),
                            ),
                          ],
                        ),
                        ChoiceChip(
                          label: const Text(
                            'Today',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          selected:
                              !popupAllDates &&
                              _isSameDay(popupDate, DateTime.now()),
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) => setDlgState(() {
                            popupAllDates = false;
                            popupDate = DateTime.now();
                          }),
                        ),
                        ChoiceChip(
                          label: const Text(
                            'All Dates',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          selected: popupAllDates,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) =>
                              setDlgState(() => popupAllDates = !popupAllDates),
                        ),
                        if (vehicleOptions.isNotEmpty) ...[
                          const Text(
                            '|',
                            style: TextStyle(color: Color(0xFFCBD5E1)),
                          ),
                          SizedBox(
                            key: const ValueKey(
                              'assigned_vehicle_filter_container',
                            ),
                            width: 210,
                            height: 38,
                            child: InputDecorator(
                              decoration: InputDecoration(
                                labelText: 'Vehicle',
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 3,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<String>(
                                  key: const ValueKey(
                                    'assigned_vehicle_filter_dropdown',
                                  ),
                                  isExpanded: true,
                                  value: filterVehicleKey,
                                  items: [
                                    DropdownMenuItem<String>(
                                      value: 'ALL',
                                      child: Text(
                                        'All Vehicles (${dateScoped.length})',
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                    ),
                                    ...vehicleOptions.map((veh) {
                                      final count = dateScoped
                                          .where(
                                            (dispatch) =>
                                                (dispatch.vehicleNo
                                                        .trim()
                                                        .isEmpty
                                                    ? 'No Vehicle'
                                                    : dispatch.vehicleNo
                                                          .trim()) ==
                                                veh,
                                          )
                                          .length;
                                      return DropdownMenuItem<String>(
                                        value: veh,
                                        child: Text(
                                          '$veh ($count)',
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 12),
                                        ),
                                      );
                                    }),
                                  ],
                                  onChanged: (value) {
                                    if (value == null) return;
                                    setDlgState(() => filterVehicleKey = value);
                                  },
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const Divider(height: 16),
                    Expanded(
                      child: visibleKeys.isEmpty
                          ? Center(
                              child: Text(
                                popupAllDates
                                    ? 'No bills assigned yet.\nSelect bills and click Assign.'
                                    : 'No bills assigned for ${DateFormat("dd MMM yyyy").format(popupDate)}.\nChange date or tap All Dates.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Color(0xFF64748B),
                                ),
                              ),
                            )
                          : ListView.separated(
                              itemCount: visibleKeys.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 12),
                              itemBuilder: (ctx, idx) {
                                final list = grouped[visibleKeys[idx]]!;
                                final first = list.first;
                                final driverUser = driverById[first.driverId];
                                final vehLabel = first.vehicleNo.trim().isEmpty
                                    ? 'Unassigned Vehicle'
                                    : first.vehicleNo.trim();
                                final driverTotal = list.fold<double>(
                                  0.0,
                                  (s, d) =>
                                      s +
                                      (billById[d.pendingBillId]?.totalAmount ??
                                          0.0),
                                );
                                final isHighlighted =
                                    first.includesDriver(highlightDriverId ?? '');

                                return Container(
                                  decoration: BoxDecoration(
                                    color: isHighlighted
                                        ? const Color(0xFFF0F9FF)
                                        : const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: isHighlighted
                                          ? const Color(0xFF0284C7)
                                          : const Color(0xFFE2E8F0),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 9,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isHighlighted
                                              ? const Color(0xFFE0F2FE)
                                              : const Color(0xFFF1F5F9),
                                          borderRadius:
                                              const BorderRadius.vertical(
                                                top: Radius.circular(11),
                                              ),
                                        ),
                                        child: Row(
                                          children: [
                                            const Icon(
                                              Icons.local_shipping_outlined,
                                              size: 18,
                                              color: Color(0xFF0369A1),
                                            ),
                                            const SizedBox(width: 6),
                                            Expanded(
                                              child: Text(
                                                '${DateFormat("dd MMM").format(first.dispatchDate)} • $vehLabel • ${first.crewNames} • ${list.length} bill(s) • ${CurrencyFormatter.format(driverTotal)}',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w800,
                                                  fontSize: 12.5,
                                                  color: Color(0xFF0F172A),
                                                ),
                                              ),
                                            ),
                                            if (driverUser != null)
                                              OutlinedButton.icon(
                                                style: OutlinedButton.styleFrom(
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 4,
                                                      ),
                                                ),
                                                icon: const Icon(
                                                  Icons.print_outlined,
                                                  size: 14,
                                                ),
                                                label: const Text(
                                                  'Trip PDF',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                  ),
                                                ),
                                                onPressed: () {
                                                  final dBills = list
                                                      .map(
                                                        (d) =>
                                                            billById[d
                                                                .pendingBillId],
                                                      )
                                                      .whereType<
                                                        PendingBillModel
                                                      >()
                                                      .toList();
                                                  if (dBills.isEmpty) return;
                                                  SalesInvoicePdfService.printOrDownloadDriverTripSheet(
                                                    context,
                                                    driverName:
                                                        first.crewNames,
                                                    vehicleNo: first.vehicleNo,
                                                    dispatchDate:
                                                        first.dispatchDate,
                                                    bills: dBills,
                                                    shops: provider.allShops,
                                                  );
                                                },
                                              ),
                                          ],
                                        ),
                                      ),
                                      ...list.map((d) {
                                        final bill = billById[d.pendingBillId];
                                        final salesBill = bill == null
                                            ? null
                                            : provider
                                                  .getSalesBillForPendingBill(
                                                    bill,
                                                  );
                                        final shopDisplay = bill != null
                                            ? MarathiSearchHelper.toEnglishDisplay(
                                                bill.shopName,
                                              )
                                            : d.pendingBillId;
                                        return Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 8,
                                          ),
                                          decoration: const BoxDecoration(
                                            border: Border(
                                              top: BorderSide(
                                                color: Color(0xFFE2E8F0),
                                              ),
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      shopDisplay,
                                                      style: const TextStyle(
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        fontSize: 12.5,
                                                      ),
                                                    ),
                                                    Text(
                                                      bill == null
                                                          ? 'Dispatch #${d.pendingBillId}'
                                                          : 'Bill #${bill.billNumber} • ${DateFormat("dd MMM").format(bill.invoiceDate)}${salesBill != null ? " • ${salesBill.items.length} items (${salesBill.totalUnits} UT)" : ""}',
                                                      style: const TextStyle(
                                                        fontSize: 11,
                                                        color: Color(
                                                          0xFF64748B,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              Container(
                                                margin: const EdgeInsets.only(
                                                  right: 8,
                                                ),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 7,
                                                      vertical: 3,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: d.status == 'assigned'
                                                      ? const Color(0xFFE0F2FE)
                                                      : (d.isCancelled
                                                            ? const Color(
                                                                0xFFFEE2E2,
                                                              )
                                                            : (d.status ==
                                                                      'delivered_paid'
                                                                  ? const Color(
                                                                      0xFFDCFCE7,
                                                                    )
                                                                  : const Color(
                                                                      0xFFFEF3C7,
                                                                    ))),
                                                  borderRadius:
                                                      BorderRadius.circular(5),
                                                ),
                                                child: Text(
                                                  _statusTag(d),
                                                  style: const TextStyle(
                                                    fontSize: 10.5,
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                                ),
                                              ),
                                              if (bill != null)
                                                Text(
                                                  CurrencyFormatter.format(
                                                    bill.totalAmount,
                                                  ),
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w800,
                                                    fontSize: 12.5,
                                                  ),
                                                ),
                                              const SizedBox(width: 6),
                                              if (!d.isDelivered &&
                                                  !d.isCancelled)
                                                IconButton(
                                                  key: ValueKey(
                                                    'popup_unassign_dispatch_${d.pendingBillId}',
                                                  ),
                                                  tooltip:
                                                      'Return to pending delivery',
                                                  icon: const Icon(
                                                    Icons.assignment_return_outlined,
                                                    size: 18,
                                                    color: Color(0xFFDC2626),
                                                  ),
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  onPressed: () async {
                                                    final ok =
                                                        await confirmDeleteAction(
                                                      context,
                                                      title:
                                                          'Return to pending delivery?',
                                                      message:
                                                          'Unassign Bill ${bill != null ? "#${bill.billNumber}" : ""} from Driver and return it to Assign queue?',
                                                      confirmLabel: 'Remove',
                                                    );
                                                    if (!ok ||
                                                        !context.mounted) {
                                                      return;
                                                    }
                                                    await provider
                                                        .unassignDispatch(
                                                          d.pendingBillId,
                                                        );
                                                    if (context.mounted) {
                                                      final messenger =
                                                          ScaffoldMessenger.of(
                                                            context,
                                                          );
                                                      messenger.clearSnackBars();
                                                      messenger.showSnackBar(
                                                        SnackBar(
                                                          content: Text(
                                                            'Bill ${bill != null ? "#${bill.billNumber}" : ""} returned to Assign queue',
                                                          ),
                                                          backgroundColor:
                                                              const Color(
                                                                0xFF0F766E,
                                                              ),
                                                          duration: const Duration(
                                                            seconds: 2,
                                                          ),
                                                          showCloseIcon: true,
                                                          closeIconColor:
                                                              Colors.white,
                                                        ),
                                                      );
                                                    }
                                                  },
                                                ),
                                            ],
                                          ),
                                        );
                                      }),
                                    ],
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                FilledButton(
                  onPressed: () => Navigator.of(dlgCtx).pop(),
                  child: const Text('Done'),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
