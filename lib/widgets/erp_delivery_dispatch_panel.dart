import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/erp_billing_models.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/sales_invoice_pdf_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/theme.dart';

class ErpDeliveryDispatchPanel extends StatefulWidget {
  const ErpDeliveryDispatchPanel({super.key});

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
  String _selectedVehicle = '';
  bool _dispatching = false;

  @override
  void dispose() {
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
    if (_selectedVehicle.isEmpty && provider.vehicles.isNotEmpty) {
      _selectedVehicle = provider.vehicles.first;
    }

    final dispatchMap = {
      for (final d in provider.deliveryDispatches) d.pendingBillId: d,
    };

    final filteredBills = provider.allPendingBills.where((bill) {
      if (!provider.isBillForDeliveryDispatch(bill)) return false;
      final disp = dispatchMap[bill.id];
      if (_assignFilter == 'Unassigned') {
        if (disp != null || bill.status == 'paid' || bill.isPaid) return false;
      } else if (_assignFilter == 'Dispatched') {
        if (disp == null) return false;
      } else {
        if (disp == null && (bill.status == 'paid' || bill.isPaid)) {
          return false;
        }
      }
      if (!_allDates &&
          !_isSameDay(bill.invoiceDate, _selectedDate) &&
          !_isSameDay(bill.deliveryDate, _selectedDate)) {
        return false;
      }
      if (_selectedFirm != 'All' && bill.businessName != _selectedFirm) {
        return false;
      }
      if (_selectedRouteId != 'All' && bill.routeId != _selectedRouteId) {
        return false;
      }
      if (_searchQuery.trim().isNotEmpty) {
        final q = _searchQuery.trim().toLowerCase();
        if (!MarathiSearchHelper.matches(bill.shopName, q) &&
            !provider.formatOutletDisplay(bill.shopName).toLowerCase().contains(q) &&
            !bill.billNumber.toLowerCase().contains(q) &&
            !MarathiSearchHelper.matches(bill.routeName, q)) {
          return false;
        }
      }
      return true;
    }).toList();

    final visibleSelected = filteredBills
        .where((b) => _selectedBillIds.contains(b.id))
        .toList();
    final selectedTotal = visibleSelected.fold<double>(0.0, (s, b) => s + b.balanceDue);
    final allChecked =
        filteredBills.isNotEmpty && visibleSelected.length == filteredBills.length;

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
                            _selectedDate =
                                _selectedDate.subtract(const Duration(days: 1));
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
                                horizontal: 10, vertical: 7),
                            decoration: BoxDecoration(
                              color: _allDates
                                  ? const Color(0xFFF1F5F9)
                                  : const Color(0xFFEFF6FF),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFFBFDBFE)),
                            ),
                            child: Text(
                              _allDates
                                  ? 'All Dates'
                                  : DateFormat('dd MMM yyyy').format(_selectedDate),
                              style: const TextStyle(
                                  fontWeight: FontWeight.w800, fontSize: 12.5),
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.chevron_right),
                          tooltip: 'Next Day',
                          onPressed: () => setState(() {
                            _allDates = false;
                            _selectedDate =
                                _selectedDate.add(const Duration(days: 1));
                          }),
                        ),
                        FilterChip(
                          label: const Text('All Dates', style: TextStyle(fontSize: 12)),
                          selected: _allDates,
                          onSelected: (v) => setState(() => _allDates = v),
                        ),
                      ],
                    ),
                    SizedBox(
                      width: 185,
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('disp_firm_$_selectedFirm'),
                        initialValue: _selectedFirm,
                        isExpanded: true,
                        isDense: true,
                        decoration: const InputDecoration(
                            labelText: 'Firm', border: OutlineInputBorder()),
                        items: const [
                          DropdownMenuItem(value: 'All', child: Text('All Firms', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(
                              value: 'Purva Enterprises',
                              child: Text('Purva Enterprises', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(
                              value: 'Manas Sales',
                              child: Text('Manas Sales', overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (v) =>
                            setState(() => _selectedFirm = v ?? 'All'),
                      ),
                    ),
                    SizedBox(
                      width: 185,
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('disp_route_$_selectedRouteId'),
                        initialValue: provider.allRoutes
                                .any((r) => r.id == _selectedRouteId)
                            ? _selectedRouteId
                            : 'All',
                        isExpanded: true,
                        isDense: true,
                        decoration: const InputDecoration(
                            labelText: 'Route Filter', border: OutlineInputBorder()),
                        items: [
                          const DropdownMenuItem(value: 'All', child: Text('All Routes')),
                          ...provider.allRoutes.map((r) => DropdownMenuItem(
                                value: r.id,
                                child: Text(
                                  r.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              )),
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
                          .map((mode) => ChoiceChip(
                                label: Text(mode, style: const TextStyle(fontSize: 12)),
                                selected: _assignFilter == mode,
                                onSelected: (_) =>
                                    setState(() => _assignFilter = mode),
                              ))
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
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                    ),
                    SizedBox(
                      width: 230,
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('disp_driver_${_selectedDriverId}_${drivers.length}'),
                        initialValue: _selectedDriverId,
                        isExpanded: true,
                        isDense: true,
                        decoration: const InputDecoration(
                          labelText: 'Assign to Delivery Driver',
                          border: OutlineInputBorder(),
                        ),
                        items: drivers
                            .map((d) => DropdownMenuItem(
                                  value: d.id,
                                  child: Text(
                                    '${d.plainName} (${d.phone})',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ))
                            .toList(),
                        onChanged: (v) => setState(() => _selectedDriverId = v),
                      ),
                    ),
                    SizedBox(
                      width: 190,
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('disp_veh_$_selectedVehicle'),
                        initialValue: provider.vehicles.contains(_selectedVehicle)
                            ? _selectedVehicle
                            : null,
                        isExpanded: true,
                        isDense: true,
                        decoration: const InputDecoration(
                          labelText: 'Vehicle (Opt)',
                          border: OutlineInputBorder(),
                        ),
                        items: provider.vehicles
                            .map((v) => DropdownMenuItem(
                                  value: v,
                                  child: Text(v, overflow: TextOverflow.ellipsis),
                                ))
                            .toList(),
                        onChanged: (v) =>
                            setState(() => _selectedVehicle = v ?? ''),
                      ),
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF0284C7),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                      ),
                      onPressed: (_dispatching ||
                              visibleSelected.isEmpty ||
                              _selectedDriverId == null)
                          ? null
                          : () async {
                              final driver = drivers
                                  .firstWhere((d) => d.id == _selectedDriverId);
                              setState(() => _dispatching = true);
                              await provider.dispatchBillsToDriver(
                                bills: visibleSelected,
                                driver: driver,
                                dispatchDate: _selectedDate,
                                vehicleNo: _selectedVehicle,
                                assignedBy:
                                    auth.currentUser?.plainName ?? 'Office Staff',
                                note: _noteCtrl.text.trim(),
                              );
                              if (!mounted) return;
                              setState(() {
                                _selectedBillIds.clear();
                                _dispatching = false;
                              });
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      'Dispatched ${visibleSelected.length} bill(s) & outlets to ${driver.plainName}!',
                                    ),
                                    backgroundColor: const Color(0xFF0284C7),
                                  ),
                                );
                              }
                            },
                      icon: const Icon(Icons.local_shipping_rounded, size: 18),
                      label: Text(
                        _dispatching
                            ? 'Dispatching...'
                            : 'Assign Ticked Bills to Driver',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                    if (_selectedDriverId != null)
                      OutlinedButton.icon(
                        onPressed: () {
                          final driver = drivers
                              .firstWhere((d) => d.id == _selectedDriverId);
                          final driverBills =
                              provider.getDispatchedBillsForDriver(driver);
                          if (driverBills.isEmpty) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                    'No active dispatched bills for ${driver.plainName} yet.'),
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
                        label: const Text('Trip Sheet PDF'),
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
                              horizontal: 12, vertical: 10),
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
                                onChanged: (v) {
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
                                      provider.formatOutletDisplay(bill.shopName),
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 13.5),
                                    ),
                                    Text(
                                      'Bill #${bill.billNumber} • ${DateFormat('dd MMM yyyy').format(bill.invoiceDate)} • ${bill.businessName} • Route: ${bill.routeName}',
                                      style: const TextStyle(
                                          fontSize: 11.5,
                                          color: Color(0xFF64748B)),
                                    ),
                                  ],
                                ),
                              ),
                              if (disp != null) ...[
                                Container(
                                  margin: const EdgeInsets.only(right: 10),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: disp.status == 'assigned'
                                        ? const Color(0xFFE0F2FE)
                                        : (disp.status == 'delivered_paid'
                                            ? const Color(0xFFDCFCE7)
                                            : const Color(0xFFFEF3C7)),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        'Driver: ${disp.driverName} (${_statusTag(disp)})',
                                        style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w800),
                                      ),
                                      const SizedBox(width: 4),
                                      InkWell(
                                        onTap: () => provider
                                            .unassignDispatch(bill.id),
                                        child: const Icon(Icons.close, size: 14),
                                      ),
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
    if (d.status == 'delivered_paid') return 'Paid';
    if (d.status == 'delivered_pending') return 'Pending Coll';
    return 'Assigned';
  }
}
