import 'package:flutter/material.dart';

import '../models/route_model.dart';
import '../models/shop_model.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/theme.dart';

/// Shared route -> outlet checklist picker used by Super Admin to tick the
/// exact outlets visible to a [UserRole.location] login.
class LocationOutletPicker extends StatefulWidget {
  final List<RouteModel> routes;
  final List<ShopModel> allShops;
  final Set<String> selectedShopIds;
  final ValueChanged<Set<String>> onSelectionChanged;
  final String Function(String name)? formatRouteName;
  final String Function(String name)? formatOutletName;
  final double maxListHeight;

  const LocationOutletPicker({
    super.key,
    required this.routes,
    required this.allShops,
    required this.selectedShopIds,
    required this.onSelectionChanged,
    this.formatRouteName,
    this.formatOutletName,
    this.maxListHeight = 250,
  });

  @override
  State<LocationOutletPicker> createState() => _LocationOutletPickerState();
}

class _LocationOutletPickerState extends State<LocationOutletPicker> {
  static const String _viewSelectedKey = '__selected__';
  String? _selectedRouteId;
  String _shopQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _ensureValidRouteSelection();
  }

  @override
  void didUpdateWidget(covariant LocationOutletPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    _ensureValidRouteSelection();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _ensureValidRouteSelection() {
    if (widget.routes.isEmpty) {
      _selectedRouteId = null;
      return;
    }
    if (_selectedRouteId == _viewSelectedKey &&
        widget.selectedShopIds.isNotEmpty) {
      return;
    }
    if (_selectedRouteId != null &&
        widget.routes.any((r) => r.id == _selectedRouteId)) {
      return;
    }
    for (final s in widget.allShops) {
      if (widget.selectedShopIds.contains(s.id) &&
          widget.routes.any((r) => r.id == s.routeId)) {
        _selectedRouteId = s.routeId;
        return;
      }
    }
    _selectedRouteId = widget.routes.first.id;
  }

  String _routeLabel(RouteModel r) =>
      widget.formatRouteName?.call(r.name) ?? r.name;

  String _outletLabel(ShopModel s) =>
      widget.formatOutletName?.call(s.name) ?? s.name;

  void _toggleAllVisible(List<ShopModel> visible, bool select) {
    final next = Set<String>.from(widget.selectedShopIds);
    for (final s in visible) {
      if (select) {
        next.add(s.id);
      } else {
        next.remove(s.id);
      }
    }
    widget.onSelectionChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.routes.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppTheme.subtleSurface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppTheme.border),
        ),
        child: const Text(
          'No routes available yet. Create a route and outlets first.',
          style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
        ),
      );
    }

    final shopsInScope = _selectedRouteId == _viewSelectedKey
        ? widget.allShops
              .where((s) => widget.selectedShopIds.contains(s.id))
              .toList()
        : widget.allShops
              .where((s) => s.routeId == _selectedRouteId)
              .toList();

    final q = _shopQuery.trim().toLowerCase();
    final filteredShops = shopsInScope.where((s) {
      if (q.isEmpty) return true;
      return MarathiSearchHelper.matches(s.name, q) ||
          MarathiSearchHelper.matches(s.address, q) ||
          MarathiSearchHelper.matches(s.routeName, q) ||
          s.mobileNumber.toLowerCase().contains(q) ||
          s.name.toLowerCase().contains(q);
    }).toList()
      ..sort(
        (a, b) =>
            _outletLabel(a).toLowerCase().compareTo(_outletLabel(b).toLowerCase()),
      );

    final totalSelected = widget.selectedShopIds.length;
    final selectedInScope =
        shopsInScope.where((s) => widget.selectedShopIds.contains(s.id)).length;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Route Selector Dropdown
        DropdownButtonFormField<String>(
          key: ValueKey('loc_route_${_selectedRouteId ?? "none"}'),
          initialValue: _selectedRouteId,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: 'Select Route',
            prefixIcon: const Icon(
              Icons.alt_route_rounded,
              color: Color(0xFF0D9488),
              size: 19,
            ),
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
          items: [
            if (totalSelected > 0)
              DropdownMenuItem<String>(
                value: _viewSelectedKey,
                child: Text(
                  'All Ticked Outlets ($totalSelected selected)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0D9488),
                  ),
                ),
              ),
            ...widget.routes.map((r) {
              final inRoute =
                  widget.allShops.where((s) => s.routeId == r.id).toList();
              final tickedInRoute = inRoute
                  .where((s) => widget.selectedShopIds.contains(s.id))
                  .length;
              return DropdownMenuItem<String>(
                value: r.id,
                child: Text(
                  tickedInRoute > 0
                      ? '${_routeLabel(r)} ($tickedInRoute/${inRoute.length} ticked)'
                      : '${_routeLabel(r)} (${inRoute.length} outlets)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: tickedInRoute > 0
                        ? FontWeight.w700
                        : FontWeight.w600,
                  ),
                ),
              );
            }),
          ],
          onChanged: (val) {
            if (val != null) {
              setState(() => _selectedRouteId = val);
            }
          },
        ),
        const SizedBox(height: 10),

        // 2. Summary & Bulk Tick Actions
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                totalSelected == 0
                    ? 'Tick outlets to show in this Location login'
                    : '$totalSelected outlet(s) selected ($selectedInScope in view)',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: totalSelected == 0
                      ? AppTheme.textSecondary
                      : const Color(0xFF0F766E),
                ),
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  onPressed: filteredShops.isEmpty
                      ? null
                      : () => _toggleAllVisible(filteredShops, true),
                  child: const Text(
                    'Tick All',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  onPressed: filteredShops.isEmpty
                      ? null
                      : () => _toggleAllVisible(filteredShops, false),
                  child: const Text(
                    'Untick',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.balanceDueColor,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),

        // 3. Outlet Search Box
        TextField(
          controller: _searchCtrl,
          onChanged: (v) => setState(() => _shopQuery = v),
          decoration: InputDecoration(
            hintText: 'Search outlet, address or mobile...',
            prefixIcon: const Icon(Icons.search, size: 17),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 8,
            ),
            suffixIcon: _shopQuery.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear, size: 16),
                    onPressed: () {
                      _searchCtrl.clear();
                      setState(() => _shopQuery = '');
                    },
                  )
                : null,
          ),
        ),
        const SizedBox(height: 8),

        // 4. Outlets Checklist
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: widget.maxListHeight),
          child: filteredShops.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(
                    child: Text(
                      'No outlets found in this route.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ),
                )
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: filteredShops.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, idx) {
                    final shop = filteredShops[idx];
                    final isChecked = widget.selectedShopIds.contains(shop.id);
                    final hasGps = shop.hasLocation;
                    final mobile = shop.mobileNumber.trim();
                    final details = <String>[
                      if (_selectedRouteId == _viewSelectedKey &&
                          shop.routeName.trim().isNotEmpty)
                        shop.routeName.trim(),
                      if (mobile.isNotEmpty) mobile,
                      if (shop.address.trim().isNotEmpty) shop.address.trim(),
                      hasGps ? 'GPS Saved' : 'No GPS',
                    ].join(' • ');

                    return CheckboxListTile(
                      key: ValueKey('loc_outlet_check_${shop.id}'),
                      dense: true,
                      value: isChecked,
                      activeColor: const Color(0xFF0D9488),
                      contentPadding: EdgeInsets.zero,
                      title: Row(
                        children: [
                          Icon(
                            hasGps
                                ? Icons.location_on_rounded
                                : Icons.location_off_outlined,
                            size: 14,
                            color: hasGps
                                ? const Color(0xFF16A34A)
                                : const Color(0xFF94A3B8),
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              _outletLabel(shop),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: isChecked
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                                fontSize: 13,
                                color: isChecked
                                    ? const Color(0xFF0F766E)
                                    : AppTheme.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      subtitle: Text(
                        details,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      onChanged: (val) {
                        final next = Set<String>.from(widget.selectedShopIds);
                        if (val == true) {
                          next.add(shop.id);
                        } else {
                          next.remove(shop.id);
                        }
                        widget.onSelectionChanged(next);
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }
}
