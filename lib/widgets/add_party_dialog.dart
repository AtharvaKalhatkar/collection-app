import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../models/erp_billing_models.dart';
import '../models/shop_model.dart';
import '../providers/collection_provider.dart';
import 'tally_creation_chrome.dart';

enum PartyCreationType { salesOutlet, purchaseSupplier }

class AddPartyResult {
  final ShopModel? shop;
  final PurchasePartyModel? supplier;
  final TallyLedgerModel? ledger;

  const AddPartyResult({this.shop, this.supplier, this.ledger});
}

/// Tally Prime Silver `Ledger Creation (Secondary)` / `Ledger Alteration` screen.
///
/// Mirrors Tally's 2-column Ledger Creation layout (Name / alias, Under Group,
/// Bill-by-bill, Opening Balance + Dr/Cr, Mailing Details, Banking Details,
/// Tax Registration Details, GSTIN Fetch, and contextual Right Selection Panel).
class AddPartyDialog extends StatefulWidget {
  final PartyCreationType initialType;
  final String initialFirm;
  final bool allowTypeSwitch;
  final String? initialRouteId;
  final String? initialGroupName;
  final TallyLedgerModel? existingLedger;
  final ShopModel? existingShop;
  final PurchasePartyModel? existingSupplier;

  const AddPartyDialog({
    super.key,
    this.initialType = PartyCreationType.salesOutlet,
    this.initialFirm = 'Purva Enterprises',
    this.allowTypeSwitch = true,
    this.initialRouteId,
    this.initialGroupName,
    this.existingLedger,
    this.existingShop,
    this.existingSupplier,
  });

  static Future<AddPartyResult?> show(
    BuildContext context, {
    PartyCreationType initialType = PartyCreationType.salesOutlet,
    String initialFirm = 'Purva Enterprises',
    bool allowTypeSwitch = true,
    String? initialRouteId,
    String? initialGroupName,
    TallyLedgerModel? existingLedger,
    ShopModel? existingShop,
    PurchasePartyModel? existingSupplier,
  }) {
    return showDialog<AddPartyResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AddPartyDialog(
        initialType: initialType,
        initialFirm: initialFirm,
        allowTypeSwitch: allowTypeSwitch,
        initialRouteId: initialRouteId,
        initialGroupName: initialGroupName,
        existingLedger: existingLedger,
        existingShop: existingShop,
        existingSupplier: existingSupplier,
      ),
    );
  }

  @override
  State<AddPartyDialog> createState() => _AddPartyDialogState();
}

class _AddPartyDialogState extends State<AddPartyDialog> {
  final _formKey = GlobalKey<FormState>();

  final _nameCtrl = TextEditingController();
  final _aliasCtrl = TextEditingController();
  final _creditPeriodCtrl = TextEditingController();
  final _mobileCtrl = TextEditingController();
  final _openingBalCtrl = TextEditingController();

  final _mailingNameCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _countryCtrl = TextEditingController(text: 'India');
  final _pincodeCtrl = TextEditingController();

  final _bankNameCtrl = TextEditingController();
  final _bankAccCtrl = TextEditingController();
  final _bankIfscCtrl = TextEditingController();

  final _panCtrl = TextEditingController();
  final _gstinCtrl = TextEditingController();
  final _newRouteCtrl = TextEditingController();

  late String _firm;
  late String _selectedGroup;
  String? _selectedRouteId;
  String _selectedState = 'Maharashtra';
  String _regType = 'Regular';
  bool _maintainBillByBill = true;
  bool _checkCreditDays = false;
  bool _provideBankDetails = false;
  bool _setAlterAdditionalGst = false;
  String _openingDrCr = 'Dr';

  bool _creatingNewRoute = false;
  bool _mailingNameManuallyEdited = false;
  bool _stateManuallyChosen = false;
  bool _drCrManuallyChosen = false;
  bool _saving = false;
  String _activeSelector = 'group'; // 'group' | 'regType' | 'state' | 'route'
  String? _gstStatusNotice;

  TallyLedgerModel? _linkedLedger;
  ShopModel? _linkedShop;
  PurchasePartyModel? _linkedSupplier;

  bool get _isAltering =>
      widget.existingLedger != null ||
      widget.existingShop != null ||
      widget.existingSupplier != null;

  @override
  void initState() {
    super.initState();
    _firm = widget.initialFirm;
    final provider = context.read<CollectionProvider>();

    _linkedLedger = widget.existingLedger;
    _linkedShop = widget.existingShop;
    _linkedSupplier = widget.existingSupplier;

    if (_linkedLedger == null && _linkedShop != null) {
      _linkedLedger = provider.tallyLedgerForShop(_linkedShop!.id);
    }
    if (_linkedLedger == null && _linkedSupplier != null) {
      _linkedLedger =
          provider.tallyLedgerForPurchaseParty(_linkedSupplier!.id);
    }
    if (_linkedLedger != null) {
      if (_linkedShop == null && _linkedLedger!.linkedShopId != null) {
        for (final s in provider.allShops) {
          if (s.id == _linkedLedger!.linkedShopId) {
            _linkedShop = s;
            break;
          }
        }
      }
      if (_linkedSupplier == null &&
          _linkedLedger!.linkedPurchasePartyId != null) {
        for (final p in provider.purchaseParties) {
          if (p.id == _linkedLedger!.linkedPurchasePartyId) {
            _linkedSupplier = p;
            break;
          }
        }
      }
    }

    if (widget.initialGroupName != null &&
        widget.initialGroupName!.trim().isNotEmpty) {
      _selectedGroup = widget.initialGroupName!.trim();
    } else if (_linkedLedger != null) {
      _selectedGroup = _linkedLedger!.groupName;
    } else if (_linkedSupplier != null ||
        widget.initialType == PartyCreationType.purchaseSupplier) {
      _selectedGroup = TallyLedgerGroups.sundryCreditors;
    } else {
      _selectedGroup = TallyLedgerGroups.sundryDebtors;
    }

    _openingDrCr = TallyLedgerGroups.defaultDrCr(_selectedGroup);

    if (_linkedLedger != null) {
      final l = _linkedLedger!;
      _firm = l.firm;
      _nameCtrl.text = l.name;
      _aliasCtrl.text = l.alias;
      _mailingNameCtrl.text = l.mailingName;
      if (l.mailingName.trim().isNotEmpty && l.mailingName != l.name) {
        _mailingNameManuallyEdited = true;
      }
      _addressCtrl.text = l.address;
      _selectedState = l.state.isNotEmpty ? l.state : 'Maharashtra';
      _countryCtrl.text = l.country.isNotEmpty ? l.country : 'India';
      _pincodeCtrl.text = l.pincode;
      _mobileCtrl.text = l.mobileNumber;
      _panCtrl.text = l.panNo;
      _regType = l.gstRegistrationType;
      _gstinCtrl.text = l.gstin;
      _maintainBillByBill = l.maintainBillByBill;
      _creditPeriodCtrl.text = l.defaultCreditPeriod;
      _checkCreditDays = l.checkCreditDays;
      _provideBankDetails = l.provideBankDetails;
      _bankNameCtrl.text = l.bankName;
      _bankAccCtrl.text = l.bankAccountNo;
      _bankIfscCtrl.text = l.bankIfsc;
      _setAlterAdditionalGst = l.setAlterAdditionalGst;
      if (l.openingBalance != 0) {
        _openingBalCtrl.text = l.openingBalance.toStringAsFixed(2);
      }
      _openingDrCr = l.openingBalanceDrCr;
      _selectedRouteId = l.routeId ?? _linkedShop?.routeId;
      _drCrManuallyChosen = true;
      _stateManuallyChosen = true;
    } else if (_linkedShop != null) {
      final s = _linkedShop!;
      _nameCtrl.text = s.name;
      _mailingNameCtrl.text = s.name;
      _mobileCtrl.text = s.mobileNumber;
      _addressCtrl.text = s.address;
      _selectedRouteId = s.routeId;
    } else if (_linkedSupplier != null) {
      final p = _linkedSupplier!;
      _firm = p.firm;
      _nameCtrl.text = p.name;
      _mailingNameCtrl.text = p.name;
      _gstinCtrl.text = p.gstin;
      _mobileCtrl.text = p.mobileNumber;
      _addressCtrl.text = p.address;
      final parsed = TallyGstUtils.parseGstin(p.gstin);
      if (parsed.pan != null) _panCtrl.text = parsed.pan!;
      if (parsed.state != null) _selectedState = parsed.state!;
    }

    // Fallback initial route for Debtors
    final routes = provider.allRoutes;
    if (_selectedRouteId == null || _selectedRouteId!.isEmpty) {
      if (widget.initialRouteId != null &&
          routes.any((r) => r.id == widget.initialRouteId)) {
        _selectedRouteId = widget.initialRouteId;
      } else if (routes.isNotEmpty) {
        _selectedRouteId = routes.first.id;
      }
    }
    if (routes.isEmpty) {
      _creatingNewRoute = _selectedGroup == TallyLedgerGroups.sundryDebtors;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _aliasCtrl.dispose();
    _creditPeriodCtrl.dispose();
    _mobileCtrl.dispose();
    _openingBalCtrl.dispose();
    _mailingNameCtrl.dispose();
    _addressCtrl.dispose();
    _countryCtrl.dispose();
    _pincodeCtrl.dispose();
    _bankNameCtrl.dispose();
    _bankAccCtrl.dispose();
    _bankIfscCtrl.dispose();
    _panCtrl.dispose();
    _gstinCtrl.dispose();
    _newRouteCtrl.dispose();
    super.dispose();
  }

  bool get _isWideViewport =>
      MediaQuery.of(context).size.width >=
      TallyPrimeCreationShell.wideBreakpoint + 24;

  void _toggleFirm() {
    setState(() {
      _firm = _firm == 'Purva Enterprises' ? 'Manas Sales' : 'Purva Enterprises';
    });
  }

  void _onNameChanged(String value) {
    if (!_mailingNameManuallyEdited) {
      _mailingNameCtrl.text = value;
    }
  }

  void _onGstinChanged(String value) {
    final parsed = TallyGstUtils.parseGstin(value);
    if (parsed.pan != null && parsed.pan!.length == 10) {
      _panCtrl.text = parsed.pan!;
    }
    if (!_stateManuallyChosen && parsed.state != null) {
      setState(() => _selectedState = parsed.state!);
    }
  }

  void _fetchDetailsFromGstin() {
    final gst = _gstinCtrl.text.trim().toUpperCase();
    _gstinCtrl.text = gst;
    final parsed = TallyGstUtils.parseGstin(gst);
    if (parsed.state == null && parsed.pan == null) {
      setState(() {
        _gstStatusNotice =
            'Enter a 15-char GSTIN (e.g. 27BDSPJ7659L1Z3) to extract PAN & State.';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Enter at least 12 characters of GSTIN/UIN to fetch State & PAN.',
          ),
        ),
      );
      return;
    }
    setState(() {
      if (parsed.pan != null) _panCtrl.text = parsed.pan!;
      if (parsed.state != null) {
        _selectedState = parsed.state!;
        _stateManuallyChosen = false;
      }
      if (gst.length >= 12 && _regType == 'Unknown') {
        _regType = 'Regular';
      }
      _gstStatusNotice =
          'Fetched: PAN ${parsed.pan ?? '-'} • State ${parsed.state ?? '-'}'
          '${parsed.valid ? ' (Valid GSTIN)' : ''}';
    });
  }

  void _selectGroup(String group) {
    setState(() {
      _selectedGroup = group;
      if (!_drCrManuallyChosen) {
        _openingDrCr = TallyLedgerGroups.defaultDrCr(group);
      }
      if (group == TallyLedgerGroups.sundryDebtors &&
          _selectedRouteId == null) {
        final routes = context.read<CollectionProvider>().allRoutes;
        if (routes.isNotEmpty) {
          _selectedRouteId = routes.first.id;
        } else {
          _creatingNewRoute = true;
        }
      }
    });
  }

  TallySelectionListSpec _buildSelectionSpec(CollectionProvider provider) {
    switch (_activeSelector) {
      case 'regType':
        return TallySelectionListSpec(
          title: 'GST Registration Types',
          selectedValue: _regType,
          options: [
            for (final t in TallyLedgerGroups.gstRegistrationTypes)
              TallySelectionOption(
                label: t,
                isPrimaryMarker: t == 'Unknown',
              ),
          ],
          onSelected: (val) => setState(() => _regType = val),
        );
      case 'state':
        return TallySelectionListSpec(
          title: 'List of States',
          selectedValue: _selectedState,
          filterHint: 'Filter state...',
          options: [
            for (final s in TallyGstUtils.states)
              TallySelectionOption(label: s),
          ],
          onSelected: (val) => setState(() {
            _selectedState = val;
            _stateManuallyChosen = true;
          }),
        );
      case 'route':
        final routes = provider.allRoutes;
        return TallySelectionListSpec(
          title: 'List of Routes',
          selectedValue: _creatingNewRoute
              ? '__create_route__'
              : (_selectedRouteId ?? ''),
          createLabel: 'Create',
          onCreateNew: () => setState(() => _creatingNewRoute = true),
          options: [
            for (final r in routes)
              TallySelectionOption(
                label: r.name,
                value: r.id,
              ),
          ],
          onSelected: (val) => setState(() {
            _creatingNewRoute = false;
            _selectedRouteId = val;
          }),
        );
      case 'group':
      default:
        final List<String> groups = widget.allowTypeSwitch
            ? TallyLedgerGroups.standardGroups
            : [_selectedGroup];
        return TallySelectionListSpec(
          title: 'List of Groups',
          selectedValue: _selectedGroup,
          filterHint: 'Filter group...',
          options: [
            for (final g in groups) TallySelectionOption(label: g),
          ],
          onSelected: _selectGroup,
        );
    }
  }

  Future<void> _activateSelector(
    String selectorKey,
    CollectionProvider provider,
  ) async {
    setState(() => _activeSelector = selectorKey);
    if (!_isWideViewport) {
      final spec = _buildSelectionSpec(provider);
      final chosen = await showTallyMobileSelectionModal(context, spec);
      if (chosen != null && mounted) {
        spec.onSelected(chosen);
      }
    }
  }

  Future<void> _deleteLedger() async {
    final provider = context.read<CollectionProvider>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Ledger?'),
        content: Text(
          'Delete "${_nameCtrl.text.trim()}" from $_firm?\n'
          'Existing bills or historical collections will retain their saved snapshot.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('No'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Yes, Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _saving = true);
    try {
      if (_linkedLedger != null) {
        await provider.deleteTallyLedger(_linkedLedger!.id);
      }
      if (_linkedSupplier != null) {
        await provider.deletePurchaseParty(_linkedSupplier!.id);
      }
      if (_linkedShop != null) {
        await provider.deleteShop(_linkedShop!.id);
      }
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final cleanName = _nameCtrl.text.trim();
    if (cleanName.isEmpty) return;

    final provider = context.read<CollectionProvider>();
    final isDebtor = _selectedGroup == TallyLedgerGroups.sundryDebtors;
    final isCreditor = _selectedGroup == TallyLedgerGroups.sundryCreditors;

    if (isDebtor) {
      if (_creatingNewRoute && _newRouteCtrl.text.trim().isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please enter a route name for this Sundry Debtor.'),
          ),
        );
        return;
      }
      if (!_creatingNewRoute &&
          (_selectedRouteId == null || _selectedRouteId!.isEmpty)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please select a Beat / Route for this Sundry Debtor.'),
          ),
        );
        return;
      }
    }

    setState(() => _saving = true);
    try {
      final cleanMobile = _mobileCtrl.text.trim();
      final cleanAddress = _addressCtrl.text.trim();
      final cleanGstin = _gstinCtrl.text.trim().toUpperCase();
      final cleanPan = _panCtrl.text.trim().toUpperCase();
      final mailingName = _mailingNameCtrl.text.trim().isNotEmpty
          ? _mailingNameCtrl.text.trim()
          : cleanName;
      final openingBal =
          double.tryParse(_openingBalCtrl.text.trim()) ?? 0.0;

      ShopModel? savedShop;
      PurchasePartyModel? savedSupplier;
      String? resolvedRouteId = _selectedRouteId;
      String? resolvedRouteName;

      if (isDebtor) {
        if (_creatingNewRoute) {
          final createdRoute =
              await provider.addRoute(name: _newRouteCtrl.text.trim());
          resolvedRouteId = createdRoute.id;
          resolvedRouteName = createdRoute.name;
        } else {
          final match = provider.allRoutes
              .where((r) => r.id == resolvedRouteId)
              .toList();
          resolvedRouteName = match.isNotEmpty ? match.first.name : 'Default';
        }

        if (_linkedShop != null) {
          savedShop = await provider.updateShopDetails(
            _linkedShop!.id,
            name: cleanName,
            routeId: resolvedRouteId!,
            routeName: resolvedRouteName,
            mobileNumber: cleanMobile,
            address: cleanAddress,
          );
        } else {
          final dup = provider.allShops
              .where(
                (s) =>
                    s.name.trim().toLowerCase() == cleanName.toLowerCase() &&
                    s.routeId == resolvedRouteId,
              )
              .toList();
          if (dup.isNotEmpty) {
            savedShop = dup.first;
          } else {
            savedShop = await provider.addShop(
              name: cleanName,
              routeId: resolvedRouteId!,
              routeName: resolvedRouteName,
              mobileNumber: cleanMobile,
              address: cleanAddress,
            );
          }
        }
      } else if (isCreditor) {
        savedSupplier = await provider.addPurchaseParty(
          existingId: _linkedSupplier?.id,
          name: cleanName,
          firm: _firm,
          gstin: cleanGstin,
          mobileNumber: cleanMobile,
          address: cleanAddress,
        );
      }

      final ledgerDraft = TallyLedgerModel(
        id: _linkedLedger?.id ?? '',
        name: cleanName,
        alias: _aliasCtrl.text.trim(),
        firm: _firm,
        groupName: _selectedGroup,
        mailingName: mailingName,
        address: cleanAddress,
        state: _selectedState,
        country: _countryCtrl.text.trim().isNotEmpty
            ? _countryCtrl.text.trim()
            : 'India',
        pincode: _pincodeCtrl.text.trim(),
        mobileNumber: cleanMobile,
        panNo: cleanPan,
        gstRegistrationType: _regType,
        gstin: cleanGstin,
        maintainBillByBill: _maintainBillByBill,
        defaultCreditPeriod: _creditPeriodCtrl.text.trim(),
        checkCreditDays: _checkCreditDays,
        provideBankDetails: _provideBankDetails,
        bankName: _bankNameCtrl.text.trim(),
        bankAccountNo: _bankAccCtrl.text.trim(),
        bankIfsc: _bankIfscCtrl.text.trim().toUpperCase(),
        setAlterAdditionalGst: _setAlterAdditionalGst,
        openingBalance: openingBal,
        openingBalanceDrCr: _openingDrCr,
        linkedShopId: savedShop?.id ?? _linkedLedger?.linkedShopId,
        linkedPurchasePartyId:
            savedSupplier?.id ?? _linkedLedger?.linkedPurchasePartyId,
        routeId: resolvedRouteId,
        routeName: resolvedRouteName,
        createdAt: _linkedLedger?.createdAt,
      );

      final savedLedger = await provider.addTallyLedger(ledgerDraft);

      if (!mounted) return;
      Navigator.of(context).pop(
        AddPartyResult(
          shop: savedShop,
          supplier: savedSupplier,
          ledger: savedLedger,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to save ledger: $e'),
          backgroundColor: Colors.red.shade700,
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _buildTopHeaderFields() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TallyFieldRow(
          label: 'Name',
          labelWidth: 86,
          valueWidget: TallyInlineTextField(
            fieldKey: const ValueKey('add_party_name_field'),
            controller: _nameCtrl,
            autofocus: !_isAltering,
            hintText: 'Enter Ledger / Party Name',
            textCapitalization: TextCapitalization.words,
            onChanged: _onNameChanged,
            validator: (v) {
              if (v == null || v.trim().isEmpty) {
                return 'Ledger Name is required';
              }
              return null;
            },
          ),
        ),
        TallyFieldRow(
          label: '(alias)',
          labelWidth: 86,
          italicSubLabel: true,
          valueWidget: TallyInlineTextField(
            fieldKey: const ValueKey('add_party_alias_field'),
            controller: _aliasCtrl,
            hintText: 'Optional short code / alias',
          ),
        ),
      ],
    );
  }

  Widget _buildLeftColumn(CollectionProvider provider) {
    final isParty = TallyLedgerGroups.isPartyGroup(_selectedGroup);
    final isDebtor = _selectedGroup == TallyLedgerGroups.sundryDebtors;
    final parentHint = TallyLedgerGroups.parentOf(_selectedGroup);

    String routeDisplay = 'Select Route...';
    if (_creatingNewRoute) {
      routeDisplay = '+ New Route';
    } else if (_selectedRouteId != null) {
      final hit =
          provider.allRoutes.where((r) => r.id == _selectedRouteId).toList();
      if (hit.isNotEmpty) routeDisplay = hit.first.name;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TallyFieldRow(
          label: 'Under',
          labelWidth: 138,
          subHint: '($parentHint)',
          valueWidget: TallySelectorBox(
            boxKey: const ValueKey('add_party_group_selector'),
            value: _selectedGroup,
            isFocused: _activeSelector == 'group',
            onTap: () => _activateSelector('group', provider),
          ),
        ),
        if (isParty) ...[
          const SizedBox(height: 6),
          TallyFieldRow(
            label: 'Maintain balances bill-by-bill',
            labelWidth: 138,
            valueWidget: TallySelectorBox(
              value: _maintainBillByBill ? 'Yes' : 'No',
              isFocused: false,
              onTap: () =>
                  setState(() => _maintainBillByBill = !_maintainBillByBill),
            ),
          ),
          TallyFieldRow(
            label: 'Default credit period',
            labelWidth: 138,
            valueWidget: TallyInlineTextField(
              controller: _creditPeriodCtrl,
              hintText: 'e.g. 15 Days',
            ),
          ),
          TallyFieldRow(
            label: 'Check for credit days during voucher entry',
            labelWidth: 138,
            valueWidget: TallySelectorBox(
              value: _checkCreditDays ? 'Yes' : 'No',
              isFocused: false,
              onTap: () =>
                  setState(() => _checkCreditDays = !_checkCreditDays),
            ),
          ),
        ],
        if (isDebtor) ...[
          const SizedBox(height: 6),
          TallyFieldRow(
            label: 'Route / Beat',
            labelWidth: 138,
            valueWidget: TallySelectorBox(
              boxKey: const ValueKey('add_party_route_selector'),
              value: routeDisplay,
              isFocused: _activeSelector == 'route',
              onTap: () => _activateSelector('route', provider),
            ),
          ),
          if (_creatingNewRoute)
            TallyFieldRow(
              label: 'New Route Name',
              labelWidth: 138,
              italicSubLabel: true,
              valueWidget: TallyInlineTextField(
                fieldKey: const ValueKey('add_party_new_route_field'),
                controller: _newRouteCtrl,
                autofocus: true,
                hintText: 'e.g. Market Yard Beat',
                textCapitalization: TextCapitalization.words,
                validator: (v) {
                  if (_selectedGroup == TallyLedgerGroups.sundryDebtors &&
                      _creatingNewRoute &&
                      (v == null || v.trim().isEmpty)) {
                    return 'Route name required';
                  }
                  return null;
                },
              ),
            ),
        ],
        const SizedBox(height: 6),
        TallyFieldRow(
          label: 'Mobile No.',
          labelWidth: 138,
          valueWidget: TallyInlineTextField(
            fieldKey: const ValueKey('add_party_mobile_field'),
            controller: _mobileCtrl,
            keyboardType: TextInputType.phone,
            hintText: '10-digit WhatsApp / Call',
          ),
        ),
        const SizedBox(height: 10),
        TallyFieldRow(
          label: 'Opening Balance',
          labelWidth: 138,
          valueWidget: Row(
            children: [
              Expanded(
                child: TallyInlineTextField(
                  fieldKey: const ValueKey('add_party_opening_bal_field'),
                  controller: _openingBalCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
                  ],
                  hintText: '0.00',
                ),
              ),
              const SizedBox(width: 4),
              InkWell(
                onTap: () => setState(() {
                  _drCrManuallyChosen = true;
                  _openingDrCr = _openingDrCr == 'Dr' ? 'Cr' : 'Dr';
                }),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: BoxDecoration(
                    color: TallyPalette.focusGoldSoft,
                    border: Border.all(color: const Color(0xFFD97706)),
                  ),
                  child: Text(
                    _openingDrCr,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: TallyPalette.textDark,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRightColumn(CollectionProvider provider) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const TallySectionTitle('Mailing Details', padding: EdgeInsets.only(bottom: 4)),
        TallyFieldRow(
          label: 'Name',
          labelWidth: 134,
          valueWidget: TallyInlineTextField(
            fieldKey: const ValueKey('add_party_mailing_name_field'),
            controller: _mailingNameCtrl,
            onChanged: (_) => _mailingNameManuallyEdited = true,
          ),
        ),
        TallyFieldRow(
          label: 'Address',
          labelWidth: 134,
          valueWidget: TallyInlineTextField(
            fieldKey: const ValueKey('add_party_address_field'),
            controller: _addressCtrl,
            maxLines: 2,
            hintText: 'Shop / Street / Area',
          ),
        ),
        TallyFieldRow(
          label: 'State',
          labelWidth: 134,
          valueWidget: TallySelectorBox(
            boxKey: const ValueKey('add_party_state_selector'),
            value: _selectedState,
            isFocused: _activeSelector == 'state',
            onTap: () => _activateSelector('state', provider),
          ),
        ),
        TallyFieldRow(
          label: 'Country',
          labelWidth: 134,
          valueWidget: TallyInlineTextField(
            fieldKey: const ValueKey('add_party_country_field'),
            controller: _countryCtrl,
          ),
        ),
        TallyFieldRow(
          label: 'Pincode',
          labelWidth: 134,
          valueWidget: TallyInlineTextField(
            fieldKey: const ValueKey('add_party_pincode_field'),
            controller: _pincodeCtrl,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
            hintText: 'e.g. 416416',
          ),
        ),
        const TallySectionTitle('Banking Details'),
        TallyFieldRow(
          label: 'Provide bank details',
          labelWidth: 134,
          valueWidget: TallySelectorBox(
            boxKey: const ValueKey('add_party_bank_toggle'),
            value: _provideBankDetails ? 'Yes' : 'No',
            isFocused: false,
            onTap: () =>
                setState(() => _provideBankDetails = !_provideBankDetails),
          ),
        ),
        if (_provideBankDetails) ...[
          TallyFieldRow(
            label: 'Bank Name',
            labelWidth: 134,
            valueWidget: TallyInlineTextField(
              controller: _bankNameCtrl,
              hintText: 'Bank / Branch',
            ),
          ),
          TallyFieldRow(
            label: 'A/c No. / IFSC',
            labelWidth: 134,
            valueWidget: Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TallyInlineTextField(
                    controller: _bankAccCtrl,
                    hintText: 'Account No',
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  flex: 2,
                  child: TallyInlineTextField(
                    controller: _bankIfscCtrl,
                    textCapitalization: TextCapitalization.characters,
                    hintText: 'IFSC',
                  ),
                ),
              ],
            ),
          ),
        ],
        const TallySectionTitle('Tax Registration Details'),
        TallyFieldRow(
          label: 'PAN/IT No.',
          labelWidth: 134,
          valueWidget: TallyInlineTextField(
            fieldKey: const ValueKey('add_party_pan_field'),
            controller: _panCtrl,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [LengthLimitingTextInputFormatter(10)],
            hintText: 'Auto from GSTIN',
          ),
        ),
        TallyFieldRow(
          label: 'Registration type',
          labelWidth: 134,
          valueWidget: TallySelectorBox(
            boxKey: const ValueKey('add_party_reg_type_selector'),
            value: _regType,
            isFocused: _activeSelector == 'regType',
            onTap: () => _activateSelector('regType', provider),
          ),
        ),
        if (_regType != 'Unregistered/Consumer')
          TallyFieldRow(
            label: 'GSTIN/UIN',
            labelWidth: 134,
            valueWidget: Row(
              children: [
                Expanded(
                  child: TallyInlineTextField(
                    fieldKey: const ValueKey('add_party_gstin_field'),
                    controller: _gstinCtrl,
                    textCapitalization: TextCapitalization.characters,
                    inputFormatters: [LengthLimitingTextInputFormatter(15)],
                    hintText: 'e.g. 27BDSPJ7659L1Z3',
                    onChanged: _onGstinChanged,
                  ),
                ),
                const SizedBox(width: 4),
                InkWell(
                  key: const ValueKey('add_party_fetch_gstin_btn'),
                  onTap: _fetchDetailsFromGstin,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: TallyPalette.fKeyPanelBg,
                      border: Border.all(color: const Color(0xFF93C5FD)),
                    ),
                    child: const Text(
                      'L: Fetch',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: TallyPalette.navyHeader,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        TallyFieldRow(
          label: 'Set/Alter additional GST details',
          labelWidth: 134,
          valueWidget: TallySelectorBox(
            value: _setAlterAdditionalGst ? 'Yes' : 'No',
            isFocused: false,
            onTap: () => setState(
              () => _setAlterAdditionalGst = !_setAlterAdditionalGst,
            ),
          ),
        ),
        if (_gstStatusNotice != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                const Icon(
                  Icons.verified_outlined,
                  size: 13,
                  color: TallyPalette.navyHeader,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    _gstStatusNotice!,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: TallyPalette.navyHeader,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final selectionSpec = _buildSelectionSpec(provider);

    final sideActions = <TallyFKeyAction>[
      TallyFKeyAction(
        keyCode: 'F3',
        label: 'Company',
        onPressed: _toggleFirm,
      ),
      TallyFKeyAction(
        keyCode: 'F4',
        label: 'Groups',
        highlighted: _activeSelector == 'group',
        onPressed: () => _activateSelector('group', provider),
      ),
      TallyFKeyAction(
        keyCode: 'F5',
        label: 'States',
        highlighted: _activeSelector == 'state',
        onPressed: () => _activateSelector('state', provider),
      ),
      TallyFKeyAction(
        keyCode: 'F6',
        label: 'Reg. Types',
        highlighted: _activeSelector == 'regType',
        onPressed: () => _activateSelector('regType', provider),
      ),
      if (_selectedGroup == TallyLedgerGroups.sundryDebtors)
        TallyFKeyAction(
          keyCode: 'F7',
          label: 'Routes',
          highlighted: _activeSelector == 'route',
          onPressed: () => _activateSelector('route', provider),
        ),
      TallyFKeyAction(
        keyCode: 'I',
        label: 'More Details',
        highlighted: _provideBankDetails,
        onPressed: () =>
            setState(() => _provideBankDetails = !_provideBankDetails),
      ),
      TallyFKeyAction(
        keyCode: 'L',
        label: 'Fetch Details Using GSTIN/UIN',
        highlighted: _gstinCtrl.text.trim().length >= 12,
        onPressed: _fetchDetailsFromGstin,
      ),
    ];

    return Dialog(
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080, maxHeight: 720),
        child: Form(
          key: _formKey,
          child: TallyPrimeCreationShell(
            title: _isAltering
                ? 'Ledger Alteration'
                : 'Ledger Creation (Secondary)',
            firmLabel: '${_firm.toUpperCase()}  - (from 1-Apr-25)',
            firmToggleKey: const ValueKey('add_party_firm_toggle'),
            onToggleFirm: _toggleFirm,
            onQuit: () => Navigator.of(context).pop(),
            onAccept: _save,
            onDelete: _isAltering ? _deleteLedger : null,
            acceptButtonKey: const ValueKey('add_party_save_btn'),
            acceptLabel: 'A: Accept',
            isSaving: _saving,
            selectionPanel: selectionSpec,
            sideActions: sideActions,
            topHeaderFields: _buildTopHeaderFields(),
            leftColumn: _buildLeftColumn(provider),
            rightColumn: _buildRightColumn(provider),
          ),
        ),
      ),
    );
  }
}
