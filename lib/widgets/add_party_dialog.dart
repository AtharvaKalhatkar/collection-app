import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/erp_billing_models.dart';
import '../models/route_model.dart';
import '../models/shop_model.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../utils/theme.dart';

enum PartyCreationType { salesOutlet, purchaseSupplier }

class AddPartyResult {
  final ShopModel? shop;
  final PurchasePartyModel? supplier;

  const AddPartyResult({this.shop, this.supplier});
}

/// Shared Tally Party Master creation dialog supporting BOTH:
/// 1. Sales Party / Outlet (`Sundry Debtors` -> creates a `ShopModel` on a Route)
/// 2. Purchase Party / Supplier (`Sundry Creditors` -> saves `PurchasePartyModel` master)
class AddPartyDialog extends StatefulWidget {
  final PartyCreationType initialType;
  final String initialFirm;
  final bool allowTypeSwitch;
  final String? initialRouteId;

  const AddPartyDialog({
    super.key,
    this.initialType = PartyCreationType.salesOutlet,
    this.initialFirm = OrderCatalogService.purva,
    this.allowTypeSwitch = true,
    this.initialRouteId,
  });

  static Future<AddPartyResult?> show(
    BuildContext context, {
    PartyCreationType initialType = PartyCreationType.salesOutlet,
    String initialFirm = OrderCatalogService.purva,
    bool allowTypeSwitch = true,
    String? initialRouteId,
  }) {
    return showDialog<AddPartyResult>(
      context: context,
      builder: (_) => AddPartyDialog(
        initialType: initialType,
        initialFirm: initialFirm,
        allowTypeSwitch: allowTypeSwitch,
        initialRouteId: initialRouteId,
      ),
    );
  }

  @override
  State<AddPartyDialog> createState() => _AddPartyDialogState();
}

class _AddPartyDialogState extends State<AddPartyDialog> {
  final _formKey = GlobalKey<FormState>();
  late PartyCreationType _type;
  late String _firm;

  // Outlet fields
  String? _selectedRouteId;
  bool _createNewRoute = false;
  final _newRouteCtrl = TextEditingController();
  final _ownerCtrl = TextEditingController();

  // Shared / Supplier fields
  final _nameCtrl = TextEditingController();
  final _mobileCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _gstinCtrl = TextEditingController();

  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _type = widget.initialType;
    _firm = widget.initialFirm;
    final routes = context.read<CollectionProvider>().allRoutes;
    if (widget.initialRouteId != null &&
        routes.any((r) => r.id == widget.initialRouteId)) {
      _selectedRouteId = widget.initialRouteId;
    } else if (routes.isNotEmpty) {
      _selectedRouteId = routes.first.id;
    } else {
      _createNewRoute = true;
    }
  }

  @override
  void dispose() {
    _newRouteCtrl.dispose();
    _ownerCtrl.dispose();
    _nameCtrl.dispose();
    _mobileCtrl.dispose();
    _addressCtrl.dispose();
    _gstinCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!_formKey.currentState!.validate()) return;

    setState(() => _saving = true);
    try {
      final provider = context.read<CollectionProvider>();
      if (_type == PartyCreationType.salesOutlet) {
        RouteModel? route;
        if (_createNewRoute || provider.allRoutes.isEmpty) {
          route = await provider.addRoute(name: _newRouteCtrl.text.trim());
        } else {
          route = provider.allRoutes.firstWhere(
            (r) => r.id == _selectedRouteId,
            orElse: () => provider.allRoutes.first,
          );
        }
        final createdShop = await provider.addShop(
          name: _nameCtrl.text.trim(),
          routeId: route.id,
          routeName: route.name,
          mobileNumber: _mobileCtrl.text.trim(),
          address: _addressCtrl.text.trim(),
          ownerName: _ownerCtrl.text.trim().isEmpty
              ? null
              : _ownerCtrl.text.trim(),
        );
        if (!mounted) return;
        Navigator.of(context).pop(AddPartyResult(shop: createdShop));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.success,
            content: Text(
              'Outlet "${createdShop.name}" added under ${createdShop.routeName}!',
            ),
          ),
        );
      } else {
        final createdSupplier = await provider.addPurchaseParty(
          name: _nameCtrl.text.trim(),
          firm: _firm,
          gstin: _gstinCtrl.text.trim().toUpperCase(),
          mobileNumber: _mobileCtrl.text.trim(),
          address: _addressCtrl.text.trim(),
        );
        if (!mounted) return;
        Navigator.of(context).pop(AddPartyResult(supplier: createdSupplier));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF1E3A8A),
            content: Text(
              'Purchase Party "${createdSupplier.name}" saved!',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final routes = provider.allRoutes;
    final isSales = _type == PartyCreationType.salesOutlet;
    final headerColor =
        isSales ? const Color(0xFF0F766E) : const Color(0xFF1E3A8A);

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: headerColor.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        isSales
                            ? Icons.storefront_rounded
                            : Icons.local_shipping_outlined,
                        color: headerColor,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isSales
                                ? 'Add Sales Party / Outlet'
                                : 'Add Purchase Party / Supplier',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          Text(
                            isSales
                                ? 'Under Group: Sundry Debtors (Billed & Collected)'
                                : 'Under Group: Sundry Creditors (Purchase Inward)',
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed:
                          _saving ? null : () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (widget.allowTypeSwitch) ...[
                  SegmentedButton<PartyCreationType>(
                    segments: const [
                      ButtonSegment(
                        value: PartyCreationType.salesOutlet,
                        icon: Icon(Icons.storefront_outlined, size: 16),
                        label: Text('Outlet (Sales Party)'),
                      ),
                      ButtonSegment(
                        value: PartyCreationType.purchaseSupplier,
                        icon: Icon(Icons.business_outlined, size: 16),
                        label: Text('Purchase Party'),
                      ),
                    ],
                    selected: {_type},
                    onSelectionChanged: (sel) {
                      setState(() => _type = sel.first);
                    },
                  ),
                  const SizedBox(height: 14),
                ],
                if (!isSales) ...[
                  DropdownButtonFormField<String>(
                    key: ValueKey('add_pp_firm_$_firm'),
                    initialValue: _firm,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Primary Firm',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: OrderCatalogService.purva,
                        child: Text(OrderCatalogService.purva),
                      ),
                      DropdownMenuItem(
                        value: OrderCatalogService.manas,
                        child: Text(OrderCatalogService.manas),
                      ),
                    ],
                    onChanged: (v) =>
                        setState(() => _firm = v ?? OrderCatalogService.purva),
                  ),
                  const SizedBox(height: 10),
                ] else ...[
                  if (routes.isNotEmpty && !_createNewRoute)
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            key: ValueKey('add_party_route_$_selectedRouteId'),
                            initialValue: routes.any((r) => r.id == _selectedRouteId)
                                ? _selectedRouteId
                                : routes.first.id,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Route / Beat',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                            items: routes
                                .map(
                                  (r) => DropdownMenuItem(
                                    value: r.id,
                                    child: Text(
                                      r.name,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) =>
                                setState(() => _selectedRouteId = v),
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton.icon(
                          onPressed: () =>
                              setState(() => _createNewRoute = true),
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('New Route'),
                        ),
                      ],
                    )
                  else
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            key: const ValueKey('add_party_new_route_field'),
                            controller: _newRouteCtrl,
                            decoration: const InputDecoration(
                              labelText: 'New Route / Beat Name *',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                            validator: (v) {
                              if (!isSales) return null;
                              if ((_createNewRoute || routes.isEmpty) &&
                                  (v == null || v.trim().isEmpty)) {
                                return 'Enter route name';
                              }
                              return null;
                            },
                          ),
                        ),
                        if (routes.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          TextButton(
                            onPressed: () =>
                                setState(() => _createNewRoute = false),
                            child: const Text('Existing'),
                          ),
                        ],
                      ],
                    ),
                  const SizedBox(height: 10),
                ],
                TextFormField(
                  key: const ValueKey('add_party_name_field'),
                  controller: _nameCtrl,
                  autofocus: true,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: isSales
                        ? 'Outlet / Party Name *'
                        : 'Supplier / Company Name *',
                    hintText: isSales
                        ? 'e.g. Rahul Provision Stores'
                        : 'e.g. Dabur India Ltd / Balaji Agency',
                    isDense: true,
                    border: const OutlineInputBorder(),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? 'Please enter party name'
                      : null,
                ),
                const SizedBox(height: 10),
                if (!isSales) ...[
                  TextFormField(
                    key: const ValueKey('add_party_gstin_field'),
                    controller: _gstinCtrl,
                    textInputAction: TextInputAction.next,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'Supplier GSTIN (Optional)',
                      hintText: 'e.g. 27ABCDE1234F1Z5',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                ] else ...[
                  TextFormField(
                    controller: _ownerCtrl,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Owner / Contact Person (Optional)',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                TextFormField(
                  key: const ValueKey('add_party_mobile_field'),
                  controller: _mobileCtrl,
                  textInputAction: TextInputAction.next,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'Mobile Number (Optional)',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextFormField(
                  key: const ValueKey('add_party_address_field'),
                  controller: _addressCtrl,
                  textInputAction: TextInputAction.done,
                  onFieldSubmitted: (_) => _save(),
                  decoration: const InputDecoration(
                    labelText: 'Address / Area (Optional)',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed:
                            _saving ? null : () => Navigator.of(context).pop(),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: FilledButton.icon(
                        key: const ValueKey('add_party_save_btn'),
                        onPressed: _saving ? null : _save,
                        icon: _saving
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.check_circle_outline, size: 17),
                        label: Text(
                          isSales ? 'Save Sales Outlet' : 'Save Purchase Party',
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: headerColor,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
