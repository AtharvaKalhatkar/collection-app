import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../models/erp_billing_models.dart';
import '../models/shop_model.dart';
import '../providers/collection_provider.dart';
import '../utils/marathi_search_helper.dart';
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
  final _englishNameCtrl = TextEditingController();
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
  final _newRouteEnglishCtrl = TextEditingController();

  final _nameFocus = FocusNode();
  final _englishNameFocus = FocusNode();
  final _aliasFocus = FocusNode();
  final _groupFocus = FocusNode();
  final _billByBillFocus = FocusNode();
  final _creditPeriodFocus = FocusNode();
  final _checkCreditFocus = FocusNode();
  final _routeFocus = FocusNode();
  final _newRouteFocus = FocusNode();
  final _newRouteEnglishFocus = FocusNode();
  final _mobileFocus = FocusNode();
  final _openingBalFocus = FocusNode();
  final _drCrFocus = FocusNode();
  final _mailingNameFocus = FocusNode();
  final _addressFocus = FocusNode();
  final _stateFocus = FocusNode();
  final _countryFocus = FocusNode();
  final _pincodeFocus = FocusNode();
  final _bankToggleFocus = FocusNode();
  final _bankNameFocus = FocusNode();
  final _bankAccFocus = FocusNode();
  final _bankIfscFocus = FocusNode();
  final _panFocus = FocusNode();
  final _regTypeFocus = FocusNode();
  final _gstinFocus = FocusNode();
  final _addlGstFocus = FocusNode();
  final _acceptFocus = FocusNode();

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
    final normInitialFirm = CollectionProvider.normalizeFirmName(widget.initialFirm);
    _firm = normInitialFirm.isNotEmpty ? normInitialFirm : 'Purva Enterprises';
    final provider = context.read<CollectionProvider>();

    _linkedLedger = widget.existingLedger;
    _linkedShop = widget.existingShop;
    _linkedSupplier = widget.existingSupplier;

    if (_linkedLedger == null && _linkedShop != null) {
      _linkedLedger = provider.tallyLedgerForShop(_linkedShop!.id);
    }
    if (_linkedLedger == null && _linkedSupplier != null) {
      _linkedLedger = provider.tallyLedgerForPurchaseParty(_linkedSupplier!.id);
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
    if (!_isAltering && _isBankGroup(_selectedGroup)) {
      _provideBankDetails = true;
    }

    if (_linkedLedger != null) {
      final l = _linkedLedger!;
      final normFirm = CollectionProvider.normalizeFirmName(l.firm);
      if (normFirm.isNotEmpty) _firm = normFirm;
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
      _regType = s.isGstRegistered ? 'Regular' : 'Unregistered/Consumer';
      _gstinCtrl.text = s.gstin;
      _panCtrl.text = s.panNo;
      final parsed = TallyGstUtils.parseGstin(s.gstin);
      if (parsed.state != null) _selectedState = parsed.state!;
      if (_panCtrl.text.isEmpty && parsed.pan != null) {
        _panCtrl.text = parsed.pan!;
      }
    } else if (_linkedSupplier != null) {
      final p = _linkedSupplier!;
      final normFirm = CollectionProvider.normalizeFirmName(p.firm);
      if (normFirm.isNotEmpty) _firm = normFirm;
      _nameCtrl.text = p.name;
      _mailingNameCtrl.text = p.name;
      _gstinCtrl.text = p.gstin;
      _mobileCtrl.text = p.mobileNumber;
      _addressCtrl.text = p.address;
      final parsed = TallyGstUtils.parseGstin(p.gstin);
      if (parsed.pan != null) _panCtrl.text = parsed.pan!;
      if (parsed.state != null) _selectedState = parsed.state!;
    }

    if (_linkedShop != null) {
      _englishNameCtrl.text = provider.englishNameOverrideFor(
        _linkedShop!.name,
      );
      if (_englishNameCtrl.text.isEmpty &&
          !MarathiSearchHelper.hasDevanagari(_linkedShop!.name)) {
        _englishNameCtrl.text = _linkedShop!.name;
      }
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
    _englishNameCtrl.dispose();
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
    _newRouteEnglishCtrl.dispose();
    for (final fn in [
      _nameFocus,
      _englishNameFocus,
      _aliasFocus,
      _groupFocus,
      _billByBillFocus,
      _creditPeriodFocus,
      _checkCreditFocus,
      _routeFocus,
      _newRouteFocus,
      _newRouteEnglishFocus,
      _mobileFocus,
      _openingBalFocus,
      _drCrFocus,
      _mailingNameFocus,
      _addressFocus,
      _stateFocus,
      _countryFocus,
      _pincodeFocus,
      _bankToggleFocus,
      _bankNameFocus,
      _bankAccFocus,
      _bankIfscFocus,
      _panFocus,
      _regTypeFocus,
      _gstinFocus,
      _addlGstFocus,
      _acceptFocus,
    ]) {
      fn.dispose();
    }
    super.dispose();
  }

  List<FocusNode> _orderedFocusNodes() => [
    _nameFocus,
    if (_selectedGroup == TallyLedgerGroups.sundryDebtors) _englishNameFocus,
    _aliasFocus,
    _groupFocus,
    if (TallyLedgerGroups.isPartyGroup(_selectedGroup)) ...[
      _billByBillFocus,
      _creditPeriodFocus,
      _checkCreditFocus,
    ],
    if (_selectedGroup == TallyLedgerGroups.sundryDebtors) ...[
      _routeFocus,
      if (_creatingNewRoute) ...[_newRouteFocus, _newRouteEnglishFocus],
    ],
    _mobileFocus,
    _openingBalFocus,
    _drCrFocus,
    _mailingNameFocus,
    _addressFocus,
    _stateFocus,
    _countryFocus,
    _pincodeFocus,
    _bankToggleFocus,
    if (_provideBankDetails) ...[_bankNameFocus, _bankAccFocus, _bankIfscFocus],
    _panFocus,
    _regTypeFocus,
    if (_regType != 'Unregistered/Consumer') _gstinFocus,
    _addlGstFocus,
    _acceptFocus,
  ];

  void _focusNext(FocusNode current) {
    final nodes = _orderedFocusNodes();
    final idx = nodes.indexOf(current);
    if (idx != -1 && idx + 1 < nodes.length) {
      nodes[idx + 1].requestFocus();
    }
  }

  void _focusPrev(FocusNode current) {
    final nodes = _orderedFocusNodes();
    final idx = nodes.indexOf(current);
    if (idx > 0) {
      nodes[idx - 1].requestFocus();
    }
  }

  void _stepSelector(
    String selectorKey,
    int delta,
    CollectionProvider provider,
  ) {
    setState(() => _activeSelector = selectorKey);
    final spec = _buildSelectionSpec(provider);
    if (spec.options.isEmpty) return;
    final currentIdx = spec.options.indexWhere(
      (o) =>
          o.effectiveValue.trim().toLowerCase() ==
              spec.selectedValue.trim().toLowerCase() ||
          o.label.trim().toLowerCase() ==
              spec.selectedValue.trim().toLowerCase(),
    );
    final start = currentIdx >= 0 ? currentIdx : 0;
    final nextIdx = (start + delta + spec.options.length) % spec.options.length;
    spec.onSelected(spec.options[nextIdx].effectiveValue);
  }

  bool get _isWideViewport =>
      MediaQuery.of(context).size.width >=
      TallyPrimeCreationShell.wideBreakpoint + 24;

  void _toggleFirm() {
    setState(() {
      _firm = _firm == 'Purva Enterprises'
          ? 'Manas Sales'
          : 'Purva Enterprises';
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

  static bool _isBankGroup(String group) =>
      group == 'Bank Accounts' ||
      group == 'Bank OCC A/c' ||
      group == 'Bank OD A/c';

  void _selectGroup(String group) {
    setState(() {
      _selectedGroup = group;
      if (!_drCrManuallyChosen) {
        _openingDrCr = TallyLedgerGroups.defaultDrCr(group);
      }
      if (_isBankGroup(group)) {
        _provideBankDetails = true;
      }
      if (group != TallyLedgerGroups.sundryDebtors) {
        _creatingNewRoute = false;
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
              TallySelectionOption(label: t, isPrimaryMarker: t == 'Unknown'),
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
                label: provider.formatBillingDisplay(r.name),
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
          options: [for (final g in groups) TallySelectionOption(label: g)],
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
            content: Text(
              'Please select a Beat / Route for this Sundry Debtor.',
            ),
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
      final openingBal = double.tryParse(_openingBalCtrl.text.trim()) ?? 0.0;

      ShopModel? savedShop;
      PurchasePartyModel? savedSupplier;
      String? resolvedRouteId = _selectedRouteId;
      String? resolvedRouteName;

      if (isDebtor) {
        if (_creatingNewRoute) {
          final createdRoute = await provider.addRoute(
            name: _newRouteCtrl.text.trim(),
          );
          await provider.saveEnglishNameOverride(
            sourceName: createdRoute.name,
            englishName: _newRouteEnglishCtrl.text.trim().isEmpty
                ? createdRoute.name
                : _newRouteEnglishCtrl.text.trim(),
          );
          resolvedRouteId = createdRoute.id;
          resolvedRouteName = createdRoute.name;
        } else {
          final match = provider.allRoutes
              .where((r) => r.id == resolvedRouteId)
              .toList();
          resolvedRouteName = match.isNotEmpty ? match.first.name : 'Default';
        }

        final isShopGstReg = _regType != 'Unregistered/Consumer' || cleanGstin.isNotEmpty;
        if (_linkedShop != null) {
          savedShop = await provider.updateShopDetails(
            _linkedShop!.id,
            name: cleanName,
            routeId: resolvedRouteId!,
            routeName: resolvedRouteName,
            mobileNumber: cleanMobile,
            address: cleanAddress,
            isGstRegistered: isShopGstReg,
            gstin: isShopGstReg ? cleanGstin : '',
            panNo: isShopGstReg ? cleanPan : '',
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
              isGstRegistered: isShopGstReg,
              gstin: isShopGstReg ? cleanGstin : '',
              panNo: isShopGstReg ? cleanPan : '',
            );
          }
        }
        if (_englishNameCtrl.text.trim().isNotEmpty &&
            _englishNameCtrl.text.trim() != savedShop!.name) {
          await provider.saveEnglishNameOverride(
            sourceName: savedShop.name,
            englishName: _englishNameCtrl.text.trim(),
          );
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
            focusNode: _nameFocus,
            autofocus: !_isAltering,
            hintText: 'Enter Ledger / Party Name',
            textCapitalization: TextCapitalization.words,
            onChanged: _onNameChanged,
            onNextFocus: () => _focusNext(_nameFocus),
            onPreviousFocus: () => _focusPrev(_nameFocus),
            validator: (v) {
              if (v == null || v.trim().isEmpty) {
                return 'Ledger Name is required';
              }
              if (_selectedGroup == TallyLedgerGroups.sundryDebtors &&
                  MarathiSearchHelper.hasDevanagari(v) &&
                  _englishNameCtrl.text.trim().isEmpty) {
                return 'Enter the correct English spelling for this outlet';
              }
              return null;
            },
          ),
        ),
        if (_selectedGroup == TallyLedgerGroups.sundryDebtors)
          TallyFieldRow(
            label: 'English Name',
            labelWidth: 86,
            italicSubLabel: true,
            valueWidget: TallyInlineTextField(
              fieldKey: const ValueKey('add_party_english_name_field'),
              controller: _englishNameCtrl,
              focusNode: _englishNameFocus,
              hintText: 'Enter the correct spelling',
              textCapitalization: TextCapitalization.words,
              onNextFocus: () => _focusNext(_englishNameFocus),
              onPreviousFocus: () => _focusPrev(_englishNameFocus),
            ),
          ),
        TallyFieldRow(
          label: '(alias)',
          labelWidth: 86,
          italicSubLabel: true,
          valueWidget: TallyInlineTextField(
            fieldKey: const ValueKey('add_party_alias_field'),
            controller: _aliasCtrl,
            focusNode: _aliasFocus,
            hintText: 'Optional short code / alias',
            onNextFocus: () => _focusNext(_aliasFocus),
            onPreviousFocus: () => _focusPrev(_aliasFocus),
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
      final hit = provider.allRoutes
          .where((r) => r.id == _selectedRouteId)
          .toList();
      if (hit.isNotEmpty) {
        routeDisplay = provider.formatBillingDisplay(hit.first.name);
      }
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
            focusNode: _groupFocus,
            value: _selectedGroup,
            isFocused: _activeSelector == 'group',
            onFocusGained: () => setState(() => _activeSelector = 'group'),
            onArrowStep: (d) => _stepSelector('group', d, provider),
            onNextFocus: () => _focusNext(_groupFocus),
            onPreviousFocus: () => _focusPrev(_groupFocus),
            onTap: () => _activateSelector('group', provider),
          ),
        ),
        if (!isDebtor) ...[
          const SizedBox(height: 6),
          TallyFieldRow(
            label: 'Company / Firm',
            labelWidth: 138,
            subHint: '(F3: Switch)',
            valueWidget: ExcludeFocus(
              child: Row(
                children: [
                  for (final firmOpt in const [
                    'Purva Enterprises',
                    'Manas Sales',
                  ]) ...[
                    Expanded(
                      child: InkWell(
                        key: ValueKey(
                          firmOpt == 'Purva Enterprises'
                              ? 'add_party_firm_purva_btn'
                              : 'add_party_firm_manas_btn',
                        ),
                        onTap: () => setState(() => _firm = firmOpt),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: _firm == firmOpt
                                ? TallyPalette.navyHeader
                                : Colors.white,
                            border: Border.all(
                              color: _firm == firmOpt
                                  ? TallyPalette.navyHeader
                                  : const Color(0xFF94A3B8),
                              width: _firm == firmOpt ? 1.5 : 1.0,
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                _firm == firmOpt
                                    ? Icons.radio_button_checked
                                    : Icons.radio_button_unchecked,
                                size: 13,
                                color: _firm == firmOpt
                                    ? Colors.white
                                    : TallyPalette.textMuted,
                              ),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  firmOpt,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: _firm == firmOpt
                                        ? Colors.white
                                        : TallyPalette.textDark,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (firmOpt == 'Purva Enterprises')
                      const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
          ),
        ],
        if (isParty) ...[
          const SizedBox(height: 6),
          TallyFieldRow(
            label: 'Maintain balances bill-by-bill',
            labelWidth: 138,
            valueWidget: TallySelectorBox(
              focusNode: _billByBillFocus,
              value: _maintainBillByBill ? 'Yes' : 'No',
              isFocused: false,
              onArrowStep: (_) =>
                  setState(() => _maintainBillByBill = !_maintainBillByBill),
              onSpaceOrToggle: () =>
                  setState(() => _maintainBillByBill = !_maintainBillByBill),
              onNextFocus: () => _focusNext(_billByBillFocus),
              onPreviousFocus: () => _focusPrev(_billByBillFocus),
              onTap: () =>
                  setState(() => _maintainBillByBill = !_maintainBillByBill),
            ),
          ),
          TallyFieldRow(
            label: 'Default credit period',
            labelWidth: 138,
            valueWidget: TallyInlineTextField(
              controller: _creditPeriodCtrl,
              focusNode: _creditPeriodFocus,
              hintText: 'e.g. 15 Days',
              onNextFocus: () => _focusNext(_creditPeriodFocus),
              onPreviousFocus: () => _focusPrev(_creditPeriodFocus),
            ),
          ),
          TallyFieldRow(
            label: 'Check for credit days during voucher entry',
            labelWidth: 138,
            valueWidget: TallySelectorBox(
              focusNode: _checkCreditFocus,
              value: _checkCreditDays ? 'Yes' : 'No',
              isFocused: false,
              onArrowStep: (_) =>
                  setState(() => _checkCreditDays = !_checkCreditDays),
              onSpaceOrToggle: () =>
                  setState(() => _checkCreditDays = !_checkCreditDays),
              onNextFocus: () => _focusNext(_checkCreditFocus),
              onPreviousFocus: () => _focusPrev(_checkCreditFocus),
              onTap: () => setState(() => _checkCreditDays = !_checkCreditDays),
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
              focusNode: _routeFocus,
              value: routeDisplay,
              isFocused: _activeSelector == 'route',
              onFocusGained: () => setState(() => _activeSelector = 'route'),
              onArrowStep: (d) => _stepSelector('route', d, provider),
              onNextFocus: () => _focusNext(_routeFocus),
              onPreviousFocus: () => _focusPrev(_routeFocus),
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
                focusNode: _newRouteFocus,
                autofocus: true,
                hintText: 'e.g. Market Yard Beat',
                textCapitalization: TextCapitalization.words,
                onNextFocus: () => _focusNext(_newRouteFocus),
                onPreviousFocus: () => _focusPrev(_newRouteFocus),
                validator: (v) {
                  if (_selectedGroup == TallyLedgerGroups.sundryDebtors &&
                      _creatingNewRoute &&
                      (v == null || v.trim().isEmpty)) {
                    return 'Route name required';
                  }
                  if (_creatingNewRoute &&
                      v != null &&
                      MarathiSearchHelper.hasDevanagari(v) &&
                      _newRouteEnglishCtrl.text.trim().isEmpty) {
                    return 'Enter the correct English spelling for this route';
                  }
                  return null;
                },
              ),
            ),
          if (_creatingNewRoute)
            TallyFieldRow(
              label: 'English Route',
              labelWidth: 138,
              italicSubLabel: true,
              valueWidget: TallyInlineTextField(
                fieldKey: const ValueKey('add_party_new_route_english_field'),
                controller: _newRouteEnglishCtrl,
                focusNode: _newRouteEnglishFocus,
                hintText: 'Correct English spelling',
                textCapitalization: TextCapitalization.words,
                onNextFocus: () => _focusNext(_newRouteEnglishFocus),
                onPreviousFocus: () => _focusPrev(_newRouteEnglishFocus),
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
            focusNode: _mobileFocus,
            keyboardType: TextInputType.phone,
            hintText: '10-digit WhatsApp / Call',
            onNextFocus: () => _focusNext(_mobileFocus),
            onPreviousFocus: () => _focusPrev(_mobileFocus),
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
                  focusNode: _openingBalFocus,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(
                      RegExp(r'^\d*\.?\d{0,2}'),
                    ),
                  ],
                  hintText: '0.00',
                  onNextFocus: () => _focusNext(_openingBalFocus),
                  onPreviousFocus: () => _focusPrev(_openingBalFocus),
                ),
              ),
              const SizedBox(width: 4),
              Focus(
                focusNode: _drCrFocus,
                onKeyEvent: (_, ev) {
                  if (ev is! KeyDownEvent) return KeyEventResult.ignored;
                  final k = ev.logicalKey;
                  if (k == LogicalKeyboardKey.arrowUp ||
                      k == LogicalKeyboardKey.arrowDown ||
                      k == LogicalKeyboardKey.space) {
                    setState(() {
                      _drCrManuallyChosen = true;
                      _openingDrCr = _openingDrCr == 'Dr' ? 'Cr' : 'Dr';
                    });
                    return KeyEventResult.handled;
                  }
                  if (k == LogicalKeyboardKey.keyD) {
                    setState(() {
                      _drCrManuallyChosen = true;
                      _openingDrCr = 'Dr';
                    });
                    _focusNext(_drCrFocus);
                    return KeyEventResult.handled;
                  }
                  if (k == LogicalKeyboardKey.keyC) {
                    setState(() {
                      _drCrManuallyChosen = true;
                      _openingDrCr = 'Cr';
                    });
                    _focusNext(_drCrFocus);
                    return KeyEventResult.handled;
                  }
                  if (k == LogicalKeyboardKey.enter ||
                      k == LogicalKeyboardKey.numpadEnter) {
                    _focusNext(_drCrFocus);
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: Builder(
                  builder: (ctx) {
                    final focused = Focus.of(ctx).hasFocus;
                    return InkWell(
                      onTap: () => setState(() {
                        _drCrManuallyChosen = true;
                        _openingDrCr = _openingDrCr == 'Dr' ? 'Cr' : 'Dr';
                      }),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: focused
                              ? TallyPalette.focusGold
                              : TallyPalette.focusGoldSoft,
                          border: Border.all(
                            color: const Color(0xFFD97706),
                            width: focused ? 1.5 : 1.0,
                          ),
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
                    );
                  },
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
        const TallySectionTitle(
          'Mailing Details',
          padding: EdgeInsets.only(bottom: 4),
        ),
        TallyFieldRow(
          label: 'Name',
          labelWidth: 134,
          valueWidget: TallyInlineTextField(
            fieldKey: const ValueKey('add_party_mailing_name_field'),
            controller: _mailingNameCtrl,
            focusNode: _mailingNameFocus,
            onChanged: (_) => _mailingNameManuallyEdited = true,
            onNextFocus: () => _focusNext(_mailingNameFocus),
            onPreviousFocus: () => _focusPrev(_mailingNameFocus),
          ),
        ),
        TallyFieldRow(
          label: 'Address',
          labelWidth: 134,
          valueWidget: TallyInlineTextField(
            fieldKey: const ValueKey('add_party_address_field'),
            controller: _addressCtrl,
            focusNode: _addressFocus,
            maxLines: 1,
            hintText: 'Shop / Street / Area',
            onNextFocus: () => _focusNext(_addressFocus),
            onPreviousFocus: () => _focusPrev(_addressFocus),
          ),
        ),
        TallyFieldRow(
          label: 'State',
          labelWidth: 134,
          valueWidget: TallySelectorBox(
            boxKey: const ValueKey('add_party_state_selector'),
            focusNode: _stateFocus,
            value: _selectedState,
            isFocused: _activeSelector == 'state',
            onFocusGained: () => setState(() => _activeSelector = 'state'),
            onArrowStep: (d) => _stepSelector('state', d, provider),
            onNextFocus: () => _focusNext(_stateFocus),
            onPreviousFocus: () => _focusPrev(_stateFocus),
            onTap: () => _activateSelector('state', provider),
          ),
        ),
        TallyFieldRow(
          label: 'Country',
          labelWidth: 134,
          valueWidget: TallyInlineTextField(
            fieldKey: const ValueKey('add_party_country_field'),
            controller: _countryCtrl,
            focusNode: _countryFocus,
            onNextFocus: () => _focusNext(_countryFocus),
            onPreviousFocus: () => _focusPrev(_countryFocus),
          ),
        ),
        TallyFieldRow(
          label: 'Pincode',
          labelWidth: 134,
          valueWidget: TallyInlineTextField(
            fieldKey: const ValueKey('add_party_pincode_field'),
            controller: _pincodeCtrl,
            focusNode: _pincodeFocus,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
            hintText: 'e.g. 416416',
            onNextFocus: () => _focusNext(_pincodeFocus),
            onPreviousFocus: () => _focusPrev(_pincodeFocus),
          ),
        ),
        const TallySectionTitle('Banking Details'),
        TallyFieldRow(
          label: 'Provide bank details',
          labelWidth: 134,
          valueWidget: TallySelectorBox(
            boxKey: const ValueKey('add_party_bank_toggle'),
            focusNode: _bankToggleFocus,
            value: _provideBankDetails ? 'Yes' : 'No',
            isFocused: false,
            onArrowStep: (_) =>
                setState(() => _provideBankDetails = !_provideBankDetails),
            onSpaceOrToggle: () =>
                setState(() => _provideBankDetails = !_provideBankDetails),
            onNextFocus: () => _focusNext(_bankToggleFocus),
            onPreviousFocus: () => _focusPrev(_bankToggleFocus),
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
              focusNode: _bankNameFocus,
              hintText: 'Bank / Branch',
              onNextFocus: () => _focusNext(_bankNameFocus),
              onPreviousFocus: () => _focusPrev(_bankNameFocus),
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
                    focusNode: _bankAccFocus,
                    hintText: 'Account No',
                    onNextFocus: () => _focusNext(_bankAccFocus),
                    onPreviousFocus: () => _focusPrev(_bankAccFocus),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  flex: 2,
                  child: TallyInlineTextField(
                    controller: _bankIfscCtrl,
                    focusNode: _bankIfscFocus,
                    textCapitalization: TextCapitalization.characters,
                    hintText: 'IFSC',
                    onNextFocus: () => _focusNext(_bankIfscFocus),
                    onPreviousFocus: () => _focusPrev(_bankIfscFocus),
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
            focusNode: _panFocus,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [LengthLimitingTextInputFormatter(10)],
            hintText: 'Auto from GSTIN',
            onNextFocus: () => _focusNext(_panFocus),
            onPreviousFocus: () => _focusPrev(_panFocus),
          ),
        ),
        TallyFieldRow(
          label: 'Registration type',
          labelWidth: 134,
          valueWidget: TallySelectorBox(
            boxKey: const ValueKey('add_party_reg_type_selector'),
            focusNode: _regTypeFocus,
            value: _regType,
            isFocused: _activeSelector == 'regType',
            onFocusGained: () => setState(() => _activeSelector = 'regType'),
            onArrowStep: (d) => _stepSelector('regType', d, provider),
            onNextFocus: () => _focusNext(_regTypeFocus),
            onPreviousFocus: () => _focusPrev(_regTypeFocus),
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
                    focusNode: _gstinFocus,
                    textCapitalization: TextCapitalization.characters,
                    inputFormatters: [LengthLimitingTextInputFormatter(15)],
                    hintText: 'e.g. 27BDSPJ7659L1Z3',
                    onChanged: _onGstinChanged,
                    onNextFocus: () => _focusNext(_gstinFocus),
                    onPreviousFocus: () => _focusPrev(_gstinFocus),
                  ),
                ),
                const SizedBox(width: 4),
                ExcludeFocus(
                  child: InkWell(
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
                ),
              ],
            ),
          ),
        TallyFieldRow(
          label: 'Set/Alter additional GST details',
          labelWidth: 134,
          valueWidget: TallySelectorBox(
            focusNode: _addlGstFocus,
            value: _setAlterAdditionalGst ? 'Yes' : 'No',
            isFocused: false,
            onArrowStep: (_) => setState(
              () => _setAlterAdditionalGst = !_setAlterAdditionalGst,
            ),
            onSpaceOrToggle: () => setState(
              () => _setAlterAdditionalGst = !_setAlterAdditionalGst,
            ),
            onNextFocus: () => _focusNext(_addlGstFocus),
            onPreviousFocus: () => _focusPrev(_addlGstFocus),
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
      TallyFKeyAction(keyCode: 'F3', label: 'Company', onPressed: _toggleFirm),
      TallyFKeyAction(
        keyCode: 'F4',
        label: 'Groups',
        highlighted: _activeSelector == 'group',
        onPressed: () {
          _groupFocus.requestFocus();
          _activateSelector('group', provider);
        },
      ),
      TallyFKeyAction(
        keyCode: 'F5',
        label: 'States',
        highlighted: _activeSelector == 'state',
        onPressed: () {
          _stateFocus.requestFocus();
          _activateSelector('state', provider);
        },
      ),
      TallyFKeyAction(
        keyCode: 'F6',
        label: 'Reg. Types',
        highlighted: _activeSelector == 'regType',
        onPressed: () {
          _regTypeFocus.requestFocus();
          _activateSelector('regType', provider);
        },
      ),
      if (_selectedGroup == TallyLedgerGroups.sundryDebtors)
        TallyFKeyAction(
          keyCode: 'F7',
          label: 'Routes',
          highlighted: _activeSelector == 'route',
          onPressed: () {
            _routeFocus.requestFocus();
            _activateSelector('route', provider);
          },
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
            acceptFocusNode: _acceptFocus,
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
