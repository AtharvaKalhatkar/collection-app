import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'billing_type_dropdown.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../models/erp_billing_models.dart';
import '../models/erp_settings_model.dart';
import '../models/order_model.dart';
import '../models/shop_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../services/sales_invoice_pdf_service.dart';
import '../services/tally_integration_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/rate_precision.dart';
import '../utils/theme.dart';
import 'add_party_dialog.dart';
import 'previous_discount_button.dart';
import 'add_product_dialog.dart';
import 'tally_creation_chrome.dart';
import 'tally_voucher_widgets.dart';
import 'desktop_keyboard_workspace.dart';

/// Shared professional Sales Invoice builder used both in full-screen Manual Sales
/// tab and in Order-to-Bill modal conversion.
class ErpSalesInvoiceBuilder extends StatefulWidget {
  final SalesOrderModel? sourceOrder;
  final SalesBillModel? existingBill;
  final Map<String, int>? initialAllocatedUnits;
  final ValueChanged<SalesBillModel>? onBillSaved;
  final VoidCallback? onClose;
  final ValueNotifier<int>? focusTriggerNotifier;
  final ValueNotifier<String>? firmNotifier;
  final bool isExpandedBilling;
  final VoidCallback? onToggleExpandBilling;

  const ErpSalesInvoiceBuilder({
    super.key,
    this.sourceOrder,
    this.existingBill,
    this.initialAllocatedUnits,
    this.onBillSaved,
    this.onClose,
    this.focusTriggerNotifier,
    this.firmNotifier,
    this.isExpandedBilling = false,
    this.onToggleExpandBilling,
  });

  @override
  State<ErpSalesInvoiceBuilder> createState() => _ErpSalesInvoiceBuilderState();
}

class _ErpSalesInvoiceBuilderState extends State<ErpSalesInvoiceBuilder>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  final TextEditingController _billNoCtrl = TextEditingController();
  final TextEditingController _billDateCtrl = TextEditingController();
  final TextEditingController _notesCtrl = TextEditingController();
  final TextEditingController _shopSearchCtrl = TextEditingController();
  final FocusNode _firmFocus = FocusNode();
  final FocusNode _billNoFocus = FocusNode();
  final FocusNode _billDateFocus = FocusNode();
  final FocusNode _ledgerFocus = FocusNode();
  final FocusNode _salesmanFocus = FocusNode();
  String _salesmanName = '';
  String _newBillId = 'sb_${const Uuid().v4()}';
  final FocusNode _routeFocus = FocusNode();
  final FocusNode _shopSearchFocus = FocusNode();
  final FocusNode _itemSearchFocus = FocusNode();
  final FocusNode _notesFocus = FocusNode();

  late String _firm;
  DateTime _billDate = DateTime.now();
  String? _selectedRouteId;
  ShopModel? _selectedShop;
  bool _saving = false;
  bool _closing = false;
  bool _acceptDialogOpen = false;
  bool _autoPrintPdf = false;
  bool _billNoManuallyEdited = false;
  InvoiceSeriesConfig? _observedInvoiceSeries;
  bool _rateIncludesGst = false;
  bool _onlyShowIncludedInGrid = true;
  bool _externalFocusHandled = false;
  String _sideContext = 'items';
  String _salesLedger = TallyLedgerCatalog.autoLedger;
  BillingType _billingType = BillingType.withGst;
  final List<_SalesDraftRow> _rows = [];
  final Set<String> _dismissedComboChildKeys = {};

  Iterable<_SalesDraftRow> get _includedRows => _rows.where((r) => r.included);

  @override
  void initState() {
    super.initState();
    final provider = context.read<CollectionProvider>();
    final order = widget.sourceOrder;
    final existing = widget.existingBill;
    final previousSalesman =
        existing?.salesmanName ?? order?.salesmanName ?? '';
    final staff = context.read<AuthProvider>().users;
    final isBillingLogin = staff.any(
      (u) => u.plainName == previousSalesman && !u.isSalesman && !u.isOrder,
    );
    _salesmanName = isBillingLogin || previousSalesman == 'Office Staff'
        ? ''
        : previousSalesman;
    _billingType = existing?.billingType ?? BillingType.withGst;
    _firm =
        existing?.firm ??
        order?.firm ??
        widget.firmNotifier?.value ??
        OrderCatalogService.purva;
    widget.firmNotifier?.addListener(_onExternalFirmChanged);
    if (existing != null) {
      _billNoCtrl.text = existing.billNumber;
      _billNoManuallyEdited = true;
      _billDate = existing.billDate;
      _selectedRouteId = existing.routeId.isNotEmpty ? existing.routeId : null;
      _selectedShop = provider.getShopById(existing.shopId);
      _notesCtrl.text = existing.notes ?? '';
      final remainingAuto = <String, int>{};
      for (final paid in existing.items.where((item) => !item.isSchemeFree)) {
        final exp = FreeQuantityScheme.expandLineItem(paid);
        for (final part in exp.skip(1)) {
          if (part.isSchemeFree) {
            final k = '${part.itemKey}::${part.totalUnits}::${part.schemeOffer}';
            remainingAuto[k] = (remainingAuto[k] ?? 0) + 1;
          }
        }
      }
      for (final it in existing.items) {
        if (it.isSchemeFree) {
          final isCombo = it.schemeOffer.startsWith('COMBO FREE');
          final k = '${it.itemKey}::${it.totalUnits}::${it.schemeOffer}';
          if ((remainingAuto[k] ?? 0) > 0 && !isCombo) {
            remainingAuto[k] = remainingAuto[k]! - 1;
            continue;
          }
          String? parentKey;
          if (isCombo) {
            for (final prev in _rows.reversed) {
              if (!prev.isAutoChild &&
                  OrderCatalogService.findComboRulesFor(
                    firm: _firm,
                    parentProductId: prev.productId,
                    parentVariantLabel: prev.variantLabel,
                  ).any((r) => r.children.any((c) => c.childProductId == it.productId))) {
                parentKey = prev.itemKey;
                break;
              }
            }
          }
          _rows.add(
            _SalesDraftRow.fromLineItem(
              it,
              applyCatalogSchemeWhenMissing: false,
              isAutoChild: isCombo,
              comboParentRowKey: parentKey,
              isComboFree: isCombo,
            ),
          );
          continue;
        }
        _rows.add(
          _SalesDraftRow.fromLineItem(it, applyCatalogSchemeWhenMissing: false),
        );
      }
    } else if (order != null) {
      _billDate = provider.effectiveVoucherDateForFirm(_firm);
      _billNoCtrl.text = provider.generateNextSalesInvoiceNumber(_firm);
      _selectedShop = provider.getShopById(order.shopId);
      _selectedRouteId = order.routeId;
      _notesCtrl.text = order.notes ?? '';
      final items = provider.buildBillItemsFromOrder(
        order,
        allocatedUnitsByItemKey: widget.initialAllocatedUnits,
        removeZeros: false,
      );
      final orderDiscByItemKey = {
        for (final oi in order.items) oi.cartKey: oi.discountPercent,
      };
      for (final it in items) {
        final row = _SalesDraftRow.fromLineItem(it);
        row.userOverrodeDisc =
            (orderDiscByItemKey[OrderItem.cartKeyFor(
                  it.productId,
                  it.variantLabel,
                )] ??
                0.0) >
            0.0001;
        _rows.add(row);
      }
    } else {
      _billDate = provider.effectiveVoucherDateForFirm(_firm);
      _billNoCtrl.text = provider.generateNextSalesInvoiceNumber(_firm);
      final initialCustomers = provider.allBillingCustomers;
      if (initialCustomers.isNotEmpty) {
        _selectedShop = initialCustomers.first;
        _shopSearchCtrl.text = provider.formatBillingDisplay(
          _selectedShop!.name,
        );
      }
    }
    _billDateCtrl.text = TallyIntegrationService.formatDisplayDate(_billDate);
    widget.focusTriggerNotifier?.addListener(_onFocusTriggered);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _externalFocusHandled) return;
      if (widget.sourceOrder == null && widget.existingBill == null) {
        _focusAndSelect(_routeFocus);
      } else {
        _focusAndSelect(_itemSearchFocus);
      }
    });
  }

  DateTime? _effectiveMinBillDate(CollectionProvider provider) {
    final existing = widget.existingBill;
    if (existing != null) {
      final firmMin = provider.minWorkingDateForFirm(_firm);
      if (firmMin == null) return null;
      final orig = ErpSettings.dateOnly(existing.billDate);
      return orig.isBefore(firmMin) ? orig : firmMin;
    }
    return provider.effectiveMinSalesBillDateForFirm(_firm);
  }

  void _switchFirmState(CollectionProvider provider, String nextFirm) {
    if (widget.existingBill != null || _saving) return;
    _firm = nextFirm;
    widget.firmNotifier?.value = nextFirm;
    if (!_billNoManuallyEdited) {
      _billNoCtrl.text = provider.generateNextSalesInvoiceNumber(_firm);
    }
    if (widget.existingBill == null) {
      _billDate = provider.effectiveVoucherDateForFirm(_firm);
      _billDateCtrl.text = TallyIntegrationService.formatDisplayDate(_billDate);
    }
  }

  void _onExternalFirmChanged() {
    final nextFirm = widget.firmNotifier?.value;
    if (!mounted ||
        nextFirm == null ||
        widget.sourceOrder != null ||
        widget.existingBill != null ||
        _firm == nextFirm) {
      return;
    }
    final provider = context.read<CollectionProvider>();
    setState(() => _switchFirmState(provider, nextFirm));
  }

  @override
  void didUpdateWidget(covariant ErpSalesInvoiceBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.firmNotifier != widget.firmNotifier) {
      oldWidget.firmNotifier?.removeListener(_onExternalFirmChanged);
      widget.firmNotifier?.addListener(_onExternalFirmChanged);
      _onExternalFirmChanged();
    }
  }

  void _onFocusTriggered() {
    if (!mounted) return;
    _externalFocusHandled = true;
    if (widget.sourceOrder == null &&
        widget.existingBill == null &&
        _rows.isEmpty) {
      _focusAndSelect(_routeFocus);
    } else {
      _focusAndSelect(_itemSearchFocus);
    }
  }

  @override
  void dispose() {
    widget.firmNotifier?.removeListener(_onExternalFirmChanged);
    widget.focusTriggerNotifier?.removeListener(_onFocusTriggered);
    _billNoCtrl.dispose();
    _billDateCtrl.dispose();
    _notesCtrl.dispose();
    _shopSearchCtrl.dispose();
    _firmFocus.dispose();
    _salesmanFocus.dispose();
    _billNoFocus.dispose();
    _billDateFocus.dispose();
    _ledgerFocus.dispose();
    _routeFocus.dispose();
    _shopSearchFocus.dispose();
    _itemSearchFocus.dispose();
    _notesFocus.dispose();
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  void _setSideContext(String ctx) {
    if (_sideContext != ctx && mounted) {
      setState(() => _sideContext = ctx);
    }
  }

  Future<void> _openCreateOutletDialog(CollectionProvider provider) async {
    final res = await AddPartyDialog.show(
      context,
      initialType: PartyCreationType.salesOutlet,
      initialFirm: _firm,
      allowTypeSwitch: false,
      initialRouteId: _selectedRouteId,
    );
    if (!mounted) return;
    if (res?.shop != null) {
      setState(() {
        _selectedRouteId = res!.shop!.routeId;
        _selectedShop = res.shop;
        _shopSearchCtrl.text = provider.formatBillingDisplay(res.shop!.name);
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusAndSelect(_itemSearchFocus);
    });
  }

  Future<void> _openCreateStockDialog() async {
    final created = await showDialog<CatalogProduct>(
      context: context,
      builder: (_) =>
          AddProductDialog(initialFirm: _firm, enableSchemeAndStock: true),
    );
    if (!mounted) return;
    if (created != null) {
      _addCatalogItem(created, null);
    } else {
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusAndSelect(_itemSearchFocus);
      });
    }
  }

  void _applySalesLedgerGst(String val) {
    _salesLedger = val;
    final fixedGst = TallyLedgerCatalog.fixedGstForLedger(val);
    if (fixedGst != null) {
      for (final r in _rows) {
        if (!r.included) continue;
        final oldGst = r.gstPercent;
        if (_rateIncludesGst && r.rate > 0) {
          final taxable = oldGst > 0 ? r.rate / (1.0 + oldGst / 100.0) : r.rate;
          final nextIncl = fixedGst > 0
              ? taxable * (1.0 + fixedGst / 100.0)
              : taxable;
          r.rateCtrl.text = RatePrecision.format(nextIncl);
        }
        r.gstPercent = fixedGst;
      }
    }
  }

  Future<void> _openAltSStockListDialog() async {
    final picked = await TallyStockListDialog.show(
      context,
      preferredFirm: _firm,
      isSales: true,
    );
    if (!mounted) return;
    if (picked != null) {
      _addCatalogItem(picked.product, picked.variant);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusAndSelect(_itemSearchFocus);
      });
    }
  }

  TallySelectionListSpec? _buildSalesSelectionSpec(
    CollectionProvider provider,
    List<dynamic> routes,
    List<ShopModel> dropdownShops,
  ) {
    switch (_sideContext) {
      case 'firm':
        return TallySelectionListSpec(
          title: 'List of Companies',
          selectedValue: _firm,
          options: const [
            TallySelectionOption(label: 'Purva Enterprises'),
            TallySelectionOption(label: 'Manas Sales'),
          ],
          onSelected: (val) {
            if (widget.sourceOrder != null) return;
            setState(() => _switchFirmState(provider, val));
            _focusAndSelect(_billNoFocus, _billNoCtrl);
          },
        );
      case 'ledger':
        return TallySelectionListSpec(
          title: 'List of Tax Ledgers',
          selectedValue: _salesLedger,
          options: [
            for (final l in TallyLedgerCatalog.salesLedgers)
              TallySelectionOption(label: l),
          ],
          onSelected: (val) {
            setState(() => _applySalesLedgerGst(val));
            _focusAndSelect(
              widget.sourceOrder == null ? _routeFocus : _itemSearchFocus,
            );
          },
        );
      case 'route':
        return TallySelectionListSpec(
          title: 'List of Routes',
          selectedValue: _selectedRouteId ?? '__all__',
          filterHint: 'Filter route...',
          options: [
            const TallySelectionOption(
              label: 'All Routes',
              value: '__all__',
              isPrimaryMarker: true,
            ),
            for (final r in routes)
              TallySelectionOption(
                label: provider.formatBillingDisplay(r.name as String),
                value: r.id as String,
              ),
          ],
          onSelected: (val) {
            final nextId = val == '__all__' ? null : val;
            setState(() {
              _selectedRouteId = nextId;
              final matching = provider.allBillingCustomers.where(
                (s) => nextId == null || s.routeId == nextId,
              );
              if (matching.isNotEmpty) {
                _selectedShop = matching.first;
                _shopSearchCtrl.text = provider.formatBillingDisplay(
                  _selectedShop!.name,
                );
              }
            });
            _focusAndSelect(_shopSearchFocus, _shopSearchCtrl);
          },
        );
      case 'party':
        return TallySelectionListSpec(
          title: 'List of Ledger Accounts',
          selectedValue: _selectedShop?.id ?? '',
          createLabel: 'Create',
          filterHint: 'Filter outlet...',
          onCreateNew: widget.sourceOrder == null
              ? () => _openCreateOutletDialog(provider)
              : null,
          options: [
            for (final s in dropdownShops)
              TallySelectionOption(
                label: provider.formatBillingDisplay(s.name),
                value: s.id,
                subtitle:
                    '${provider.formatBillingDisplay(s.shortAddress)} • ₹${provider.getTotalBalanceForShop(s.id).toStringAsFixed(0)} Dr',
              ),
          ],
          onSelected: (id) {
            final hit = dropdownShops.where((s) => s.id == id).firstOrNull;
            if (hit == null) return;
            setState(() {
              _selectedShop = hit;
              _shopSearchCtrl.text = provider.formatOutletDisplay(hit.name);
            });
            _focusAndSelect(_itemSearchFocus);
          },
        );
      case 'items':
      default:
        return null;
    }
  }

  List<TallyFKeyAction> _buildSalesFKeyActions(
    CollectionProvider provider,
    bool isWide,
  ) => [
    TallyFKeyAction(
      keyCode: 'F2',
      label: 'Date',
      highlighted: _sideContext == 'date',
      onPressed: () => _focusAndSelect(_billDateFocus, _billDateCtrl),
    ),
    if (widget.sourceOrder == null)
      TallyFKeyAction(
        keyCode: 'F3',
        label: 'Company',
        highlighted: _sideContext == 'firm',
        onPressed: () {
          final nextFirm = _firm == OrderCatalogService.purva
              ? OrderCatalogService.manas
              : OrderCatalogService.purva;
          setState(() => _switchFirmState(provider, nextFirm));
        },
      ),
    TallyFKeyAction(
      keyCode: 'F4',
      label: 'Bill No',
      onPressed: () => _focusAndSelect(_billNoFocus, _billNoCtrl),
    ),
    if (widget.sourceOrder == null)
      TallyFKeyAction(
        keyCode: 'F5',
        label: 'Party A/c',
        highlighted: _sideContext == 'party',
        onPressed: () => _focusAndSelect(_shopSearchFocus, _shopSearchCtrl),
      ),
    TallyFKeyAction(
      keyCode: 'F6',
      label: 'Add Item',
      highlighted: _sideContext == 'items',
      onPressed: () => _focusAndSelect(_itemSearchFocus),
    ),
    TallyFKeyAction(
      keyCode: 'Alt+S',
      label: 'Stock List',
      onPressed: _openAltSStockListDialog,
    ),
    TallyFKeyAction(
      keyCode: 'Alt+G',
      label: _rateIncludesGst ? 'Incl. GST' : 'Excl. GST',
      highlighted: _rateIncludesGst,
      onPressed: _toggleRateIncludesGst,
    ),
    TallyFKeyAction(
      keyCode: 'Alt+P',
      label: 'New Party',
      enabled: widget.sourceOrder == null && widget.existingBill == null && !_saving,
      onPressed: () => _openCreateOutletDialog(provider),
    ),
    TallyFKeyAction(
      keyCode: 'Alt+I',
      label: 'New Item',
      onPressed: _openCreateStockDialog,
    ),
    TallyFKeyAction(
      keyCode: 'Ctrl+P',
      label: 'Preview',
      enabled: _includedRows.isNotEmpty,
      onPressed: _previewCurrentBill,
    ),
  ];

  void _toggleRateIncludesGst() {
    setState(() {
      final nextIncl = !_rateIncludesGst;
      for (final r in _rows) {
        if (r.gstPercent > 0 && r.rate > 0) {
          final factor = 1.0 + (r.gstPercent / 100.0);
          final converted = nextIncl ? r.rate * factor : r.rate / factor;
          r.rateCtrl.text = RatePrecision.format(converted);
        }
      }
      _rateIncludesGst = nextIncl;
    });
  }

  void _focusAndSelect(FocusNode target, [TextEditingController? ctrl]) {
    target.requestFocus();
    if (ctrl != null && ctrl.text.isNotEmpty) {
      ctrl.selection = TextSelection(
        baseOffset: 0,
        extentOffset: ctrl.text.length,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !target.hasFocus) return;
        ctrl.selection = TextSelection(
          baseOffset: 0,
          extentOffset: ctrl.text.length,
        );
      });
    }
  }

  void _resetForNextManualBill(CollectionProvider provider) {
    for (final r in _rows) {
      r.dispose();
    }
    _rows.clear();
    _newBillId = 'sb_${const Uuid().v4()}';
    _notesCtrl.clear();
    _billNoManuallyEdited = false;
    _billNoCtrl.text = provider.generateNextSalesInvoiceNumber(_firm);
    _billDate = provider.effectiveVoucherDateForFirm(_firm);
    _billDateCtrl.text = TallyIntegrationService.formatDisplayDate(_billDate);
    _selectedShop = null;
    _shopSearchCtrl.clear();
    setState(() {});
    _focusAndSelect(_routeFocus);
  }

  SalesBillModel? _buildPreviewDraft(
    CollectionProvider provider,
    AuthProvider auth,
  ) {
    final shop = _selectedShop;
    final srcOrder = widget.sourceOrder;
    final existing = widget.existingBill;
    final validItems = _toBillItems(_includedRows);
    if (validItems.isEmpty) return null;
    final subtotal = validItems.fold<double>(
      0.0,
      (s, i) => s + i.taxableAmount,
    );
    final totalGst = validItems.fold<double>(0.0, (s, i) => s + i.gstAmount);
    final exact = subtotal + totalGst;
    final rounded = exact.roundToDouble();
    final salesmanName = _salesmanName;
    final salesmanPhone = _resolveSalesmanPhone(auth, salesmanName);
    return SalesBillModel(
      billingType: _billingType,
      buyerGstin: _billingType == BillingType.withGst && shop != null
          ? (() {
              final ledgerGst =
                  provider.findLedgerForShop(shop, firm: _firm)?.gstin.trim() ??
                  '';
              if (ledgerGst.isNotEmpty) return ledgerGst;
              if (shop.isGstRegistered && shop.gstin.trim().isNotEmpty) {
                return shop.gstin.trim();
              }
              return existing?.buyerGstin ?? '';
            })()
          : '',
      id: existing?.id ?? 'preview_sb',
      billNumber: _billNoCtrl.text.trim().isEmpty
          ? (existing?.billNumber ??
                provider.generateNextSalesInvoiceNumber(_firm))
          : _billNoCtrl.text.trim(),
      firm: _firm,
      orderId: srcOrder?.id ?? existing?.orderId,
      orderNumber: srcOrder?.orderNumber ?? existing?.orderNumber,
      routeId: shop?.routeId ?? srcOrder?.routeId ?? existing?.routeId ?? '',
      routeName:
          shop?.routeName ?? srcOrder?.routeName ?? existing?.routeName ?? '',
      shopId: shop?.id ?? srcOrder?.shopId ?? existing?.shopId ?? '',
      shopName:
          shop?.name ??
          srcOrder?.shopName ??
          existing?.shopName ??
          'Walk-in Party',
      shopMobile:
          shop?.mobileNumber ??
          srcOrder?.shopMobile ??
          existing?.shopMobile ??
          '',
      shopAddress: shop?.address ?? existing?.shopAddress ?? '',
      salesmanName: salesmanName,
      salesmanPhone: salesmanPhone,
      billDate: _billDate,
      items: validItems,
      subtotal: subtotal,
      totalGst: totalGst,
      roundOff: rounded - exact,
      grandTotal: rounded,
      pendingBillId: existing?.pendingBillId ?? 'pb_preview',
      notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
      createdBy: auth.currentUser?.plainName ?? 'Office Staff',
    );
  }

  String _resolveSalesmanPhone(AuthProvider auth, String salesmanName) {
    final normalizedName = salesmanName.trim().toLowerCase();
    if (normalizedName.isEmpty) return '';
    for (final user in auth.users) {
      if (user.plainName.trim().toLowerCase() == normalizedName ||
          user.name.trim().toLowerCase() == normalizedName) {
        return user.phone;
      }
    }
    final currentUser = auth.currentUser;
    if (currentUser != null &&
        (currentUser.plainName.trim().toLowerCase() == normalizedName ||
            currentUser.name.trim().toLowerCase() == normalizedName)) {
      return currentUser.phone;
    }
    return '';
  }

  Future<void> _previewCurrentBill() async {
    final provider = context.read<CollectionProvider>();
    final auth = context.read<AuthProvider>();
    final draft = _buildPreviewDraft(provider, auth);
    if (draft == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Add at least 1 item to preview Tax Invoice.'),
        ),
      );
      return;
    }
    await SalesInvoicePdfService.showSalesInvoicePreviewDialog(context, draft);
  }

  void _syncComboChildrenForParent(_SalesDraftRow parentRow) {
    if (parentRow.isAutoChild) return;
    final parentKey = parentRow.parentRowKey;
    final parentProduct = OrderCatalogService.findProductById(parentRow.productId);
    final parentResolved = parentProduct?.resolveVariant(
      parentProduct.variantByLabel(parentRow.variantLabel),
    );
    final rules = OrderCatalogService.findComboRulesFor(
      firm: _firm,
      parentProductId: parentRow.productId,
      parentVariantLabel: parentRow.variantLabel,
    );

    final desired =
        <
          String,
          ({
            ParentChildComboChild child,
            CatalogProduct? childProduct,
            ProductPackVariant? childVariant,
            int totalUnits,
            int cases,
            int units,
            int unitsPerCase,
          })
        >{};

    if (parentRow.included && parentRow.totalUnits > 0) {
      for (final rule in rules) {
        final grants = rule.computeGrants(
          parentTotalUnits: parentRow.totalUnits,
          parentUnitsPerCase: parentRow.unitsPerCase,
          parentCases: parentRow.cases,
          parentLooseUnits: parentRow.units,
          parentPcsPerPatti: parentResolved?.pcsPerPatti ?? 0,
          lookupProduct: OrderCatalogService.findProductById,
        );
        for (final g in grants) {
          final childBaseKey = OrderItem.cartKeyFor(
            g.child.childProductId,
            g.childVariant?.label ?? g.child.childVariantLabel,
          );
          final dismissKey = '$parentKey::$childBaseKey';
          if (_dismissedComboChildKeys.contains(dismissKey)) continue;
          final existing = desired[childBaseKey];
          if (existing == null) {
            desired[childBaseKey] = g;
          } else {
            final sum = existing.totalUnits + g.totalUnits;
            final upc = existing.unitsPerCase > 0 ? existing.unitsPerCase : 1;
            desired[childBaseKey] = (
              child: existing.child,
              childProduct: existing.childProduct,
              childVariant: existing.childVariant,
              totalUnits: sum,
              cases: upc > 1 ? sum ~/ upc : 0,
              units: upc > 1 ? sum % upc : sum,
              unitsPerCase: upc,
            );
          }
        }
      }
    }

    // Remove auto-children linked to this parent that are no longer triggered
    final toRemove = _rows
        .where(
          (r) =>
              r.isAutoChild &&
              r.comboParentRowKey == parentKey &&
              !desired.containsKey(r.itemKey),
        )
        .toList();
    for (final rem in toRemove) {
      rem.dispose();
      _rows.remove(rem);
    }

    int insertOffset = 1;
    final parentIndex = _rows.indexOf(parentRow);
    if (parentIndex == -1) return;

    for (final entry in desired.entries) {
      final g = entry.value;
      final existingIdx = _rows.indexWhere(
        (r) =>
            r.isAutoChild &&
            r.comboParentRowKey == parentKey &&
            r.itemKey == entry.key,
      );
      if (existingIdx != -1) {
        final target = _rows[existingIdx];
        target.csCtrl.text = '${g.cases}';
        target.utCtrl.text = '${g.units}';
        insertOffset++;
        continue;
      }

      final prod = g.childProduct;
      final resolved = prod?.resolveVariant(g.childVariant);
      final coScheme = resolved != null
          ? OrderCatalogService.resolveEffectiveSchemePercent(
              firm: _firm,
              company: resolved.company,
              productId: resolved.id,
              variantLabel: g.childVariant?.label ?? g.child.childVariantLabel,
              cases: g.cases,
              units: g.units,
              unitsPerCase: g.unitsPerCase,
            )
          : 0.0;
      final childRate = g.child.isFree
          ? 0.0
          : (resolved != null
                ? (_rateIncludesGst && resolved.gstPercent > 0
                      ? resolved.saleRateWithGst
                      : resolved.rate)
                : 0.0);
      final childGst = g.child.isFree ? 0.0 : (resolved?.gstPercent ?? 0.0);

      final childRow = _SalesDraftRow(
        productId: prod?.id ?? g.child.childProductId,
        productName: prod?.name ?? g.child.childProductName,
        variantLabel: g.childVariant?.label ?? g.child.childVariantLabel,
        company: prod?.company ?? '',
        category: prod?.category ?? 'General',
        subcategory: prod?.subcategory ?? 'General',
        packing: resolved?.packing ?? g.child.childVariantLabel ?? '',
        unit: resolved?.defaultUnit ?? 'Pcs',
        unitsPerCase: g.unitsPerCase,
        cases: g.cases,
        units: g.units,
        mrp: resolved?.mrp ?? 0.0,
        rate: childRate,
        originalTaxableRate: resolved?.rate ?? 0.0,
        gstPercent: childGst,
        discountPercent: g.child.isFree ? 0.0 : coScheme,
        hsnCode: resolved?.hsnCode ?? '',
        schemeOffer: g.child.isFree
            ? 'COMBO FREE (${parentRow.productName})'
            : '',
        isAutoChild: true,
        comboParentRowKey: parentKey,
        comboParentLabel: parentRow.displayName,
        isComboFree: g.child.isFree,
      );
      final safePos = (parentIndex + insertOffset).clamp(0, _rows.length);
      _rows.insert(safePos, childRow);
      insertOffset++;
    }
  }

  List<ErpBillLineItem> _toBillItems(Iterable<_SalesDraftRow> rows) {
    final items = <ErpBillLineItem>[];
    for (final row in rows) {
      if (!row.included || row.totalUnits <= 0) continue;
      final paidItem = row.toLineItem(rateIncludesGst: _rateIncludesGst);
      items.addAll(FreeQuantityScheme.expandLineItem(paidItem));
    }
    return items;
  }

  double _effectiveAvailableStockFor({
    required String productId,
    String? variantLabel,
    String? batchId,
    String? batchNo,
    required String itemKey,
  }) {
    // Availability for billing is what is physically on the shelf. Another
    // open order's soft reservation must not block an invoice for stock that
    // exists; that reservation is released when its own order is billed.
    final live = OrderCatalogService.getLiveStock(
      productId,
      variantLabel: variantLabel,
      batchId: batchId,
      batchNo: batchNo,
      excludingOrderId: widget.sourceOrder?.id,
      includeOrderReservations: false,
    );
    final existingQty = widget.existingBill == null
        ? 0
        : widget.existingBill!.items
              .where((it) => it.itemKey == itemKey)
              .fold<int>(0, (s, it) => s + it.totalUnits);
    return live + existingQty;
  }

  int _allocatedStockUnitsInRows(
    String itemKey, {
    _SalesDraftRow? excludingRow,
  }) {
    var total = 0;
    for (final row in _rows) {
      if (identical(row, excludingRow) || !row.included) continue;
      if (row.itemKey == itemKey) {
        total += row.stockUnits;
      } else if (!row.isSameItemFree &&
          row.freeUnits > 0 &&
          row.freeProductId != null &&
          OrderItem.cartKeyFor(row.freeProductId!, row.freeVariantLabel) ==
              itemKey) {
        total += row.freeUnits;
      }
    }
    return total;
  }

  double _remainingAvailableStockFor({
    required String productId,
    String? variantLabel,
    String? batchId,
    String? batchNo,
    required String itemKey,
    _SalesDraftRow? excludingRow,
  }) {
    final totalAvail = _effectiveAvailableStockFor(
      productId: productId,
      variantLabel: variantLabel,
      batchId: batchId,
      batchNo: batchNo,
      itemKey: itemKey,
    );
    final usedOther = _allocatedStockUnitsInRows(
      itemKey,
      excludingRow: excludingRow,
    );
    return (totalAvail - usedOther).clamp(0.0, totalAvail);
  }

  List<_SalesDraftRow> _findInsufficientStockRows(List<_SalesDraftRow> rows) {
    final neededByKey = <String, int>{};
    for (final r in rows) {
      if (!r.included || r.totalUnits <= 0) continue;
      neededByKey[r.itemKey] = (neededByKey[r.itemKey] ?? 0) + r.stockUnits;
      if (!r.isSameItemFree && r.freeUnits > 0 && r.freeProductId != null) {
        final freeKey = OrderItem.cartKeyFor(
          r.freeProductId!,
          r.freeVariantLabel,
        );
        neededByKey[freeKey] = (neededByKey[freeKey] ?? 0) + r.freeUnits;
      }
    }
    return rows.where((r) {
      if (!r.included || r.totalUnits <= 0) return false;
      final avail = _effectiveAvailableStockFor(
        productId: r.productId,
        variantLabel: r.variantLabel,
        batchId: r.batchId,
        batchNo: r.batchNo,
        itemKey: r.itemKey,
      );
      if ((neededByKey[r.itemKey] ?? r.stockUnits) > avail + 0.0001) {
        return true;
      }
      if (!r.isSameItemFree && r.freeUnits > 0 && r.freeProductId != null) {
        final freeKey = OrderItem.cartKeyFor(
          r.freeProductId!,
          r.freeVariantLabel,
        );
        final freeAvail = _effectiveAvailableStockFor(
          productId: r.freeProductId!,
          variantLabel: r.freeVariantLabel,
          itemKey: freeKey,
        );
        if ((neededByKey[freeKey] ?? r.freeUnits) > freeAvail + 0.0001) {
          return true;
        }
      }
      return false;
    }).toList();
  }

  String _stockShortageMessage(List<_SalesDraftRow> rows) {
    final neededByKey = <String, int>{};
    for (final r in _includedRows) {
      if (r.totalUnits <= 0) continue;
      neededByKey[r.itemKey] = (neededByKey[r.itemKey] ?? 0) + r.stockUnits;
    }
    return rows
        .map((row) {
          final available = _effectiveAvailableStockFor(
            productId: row.productId,
            variantLabel: row.variantLabel,
            batchId: row.batchId,
            batchNo: row.batchNo,
            itemKey: row.itemKey,
          );
          final needed = neededByKey[row.itemKey] ?? row.stockUnits;
          if (needed > available + 0.0001) {
            if (available <= 0.0001) {
              return '${row.displayName} Out of Stock (0 UT)';
            }
            final schemeDetail = row.isSameItemFree && row.freeUnits > 0
                ? ' (${row.totalUnits} billed + ${row.freeUnits} free)'
                : '';
            return '${row.displayName}$schemeDetail needs $needed UT; ${available.floor()} UT available';
          }
          final freeAvail = _effectiveAvailableStockFor(
            productId: row.freeProductId ?? row.productId,
            variantLabel: row.freeVariantLabel,
            itemKey: OrderItem.cartKeyFor(
              row.freeProductId ?? row.productId,
              row.freeVariantLabel,
            ),
          );
          return 'Free item ${row.freeProductName ?? "Scheme gift"} needs ${row.freeUnits} UT; ${freeAvail.floor()} UT available';
        })
        .join('; ');
  }

  Future<void> _promptAcceptVoucher() async {
    final activeRows = _includedRows.toList();
    if (_saving || _acceptDialogOpen || activeRows.isEmpty) return;
    final insufficientRows = _findInsufficientStockRows(activeRows);
    if (insufficientRows.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.balanceDueColor,
          content: Text(
            'Insufficient stock: ${_stockShortageMessage(insufficientRows)}.',
          ),
        ),
      );
      return;
    }
    _acceptDialogOpen = true;
    final subtotal = activeRows.fold<double>(
      0.0,
      (s, r) => s + r.taxableAmountFor(_rateIncludesGst),
    );
    final totalGst = activeRows.fold<double>(
      0.0,
      (s, r) => s + r.gstAmountFor(_rateIncludesGst),
    );
    final roundedGrand = (subtotal + totalGst).roundToDouble();
    final String? action;
    try {
      action = await TallyAcceptVoucherDialog.show(
        context,
        title: 'Accept Sales Voucher?',
        message:
            'Invoice #${_billNoCtrl.text.trim()} • ${CurrencyFormatter.format(roundedGrand)} (${activeRows.length} items)\nPress Enter to Save now, or Preview first.',
      );
    } finally {
      _acceptDialogOpen = false;
    }
    if (!mounted) return;
    if (action == 'preview') {
      await _previewCurrentBill();
      if (mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _focusAndSelect(_itemSearchFocus);
        });
      }
    } else if (action == 'save' || action == 'save_print') {
      await _saveBill(printAfterSave: action == 'save_print');
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusAndSelect(_itemSearchFocus);
      });
    }
  }

  void _removeZeroStockRows() {
    setState(() {
      final kept = <_SalesDraftRow>[];
      for (final r in _rows) {
        final stock = _effectiveAvailableStockFor(
          productId: r.productId,
          variantLabel: r.variantLabel,
          batchId: r.batchId,
          batchNo: r.batchNo,
          itemKey: r.itemKey,
        );
        if (stock <= 0.0001) {
          r.dispose();
        } else {
          kept.add(r);
        }
      }
      _rows
        ..clear()
        ..addAll(kept);
    });
  }

  double Function({
    String? variantLabel,
    String? batchId,
    String? batchNo,
  })
  _buildLiveStockResolver(
    CatalogProduct prod, {
    _SalesDraftRow? excludingRow,
    String? sameVariantLabel,
    String? overrideScheme,
    String? overrideFreeId,
    String? overrideFreeVar,
  }) {
    return ({variantLabel, batchId, batchNo}) {
      final vRes = prod.resolveVariant(prod.variantByLabel(variantLabel));
      final matchesOverride =
          sameVariantLabel != null &&
          variantLabel?.trim() == sameVariantLabel.trim();
      final schemeTxt = matchesOverride
          ? (overrideScheme ?? vRes.scheme)
          : vRes.scheme;
      final freeId = matchesOverride ? overrideFreeId : vRes.freeProductId;
      final freeVar = matchesOverride
          ? overrideFreeVar
          : vRes.freeVariantLabel;
      return FreeQuantityScheme.maxPaidUnitsForStock(
        schemeTxt,
        _remainingAvailableStockFor(
          productId: prod.id,
          variantLabel: variantLabel,
          batchId: batchId,
          batchNo: batchNo,
          itemKey: OrderItem.cartKeyFor(prod.id, variantLabel, batchNo),
          excludingRow: excludingRow,
        ),
        sameItemFree: !FreeQuantityScheme.isCrossProductScheme(
          paidProductId: prod.id,
          paidVariantLabel: variantLabel,
          freeProductId: freeId,
          freeVariantLabel: freeVar,
        ),
      ).toDouble();
    };
  }

  _SalesDraftRow _buildSalesRowFromAllocation({
    required CatalogProduct base,
    required TallyItemAllocationResult alloc,
    bool included = true,
  }) {
    final finalVar = alloc.variant;
    final finalVarRes = base.resolveVariant(finalVar);
    final finalBatch = alloc.batch;
    final finalRes = finalBatch != null
        ? finalVarRes.resolveBatch(finalBatch)
        : finalVarRes;
    final row = _SalesDraftRow(
      productId: base.id,
      productName: base.name,
      variantLabel: finalVar?.label,
      company: base.company,
      category: base.category,
      subcategory: base.subcategory,
      packing: finalRes.packing,
      unit: finalRes.defaultUnit,
      unitsPerCase: finalRes.unitsPerCase > 0 ? finalRes.unitsPerCase : 24,
      cases: alloc.cases,
      units: alloc.units,
      mrp: finalRes.mrp,
      rate: alloc.rate,
      originalTaxableRate: finalRes.rate,
      discountPercent: alloc.discountPercent,
      gstPercent: alloc.gstPercent,
      hsnCode: finalRes.hsnCode.isNotEmpty
          ? finalRes.hsnCode
          : (base.code ?? ''),
      batchId: finalBatch?.id,
      batchNo: finalBatch?.batchNo,
      schemeOffer: finalRes.scheme,
      freeProductId: finalRes.freeProductId,
      freeVariantLabel: finalRes.freeVariantLabel,
      freeProductName: finalRes.freeProductName,
    );
    row.included = included;
    row.userOverrodeDisc = alloc.discountManuallyEdited;
    return row;
  }

  Future<void> _addCatalogItem(
    CatalogProduct base,
    ProductPackVariant? chosenVariant, [
    ProductBatch? chosenBatch,
  ]) async {
    final chosen =
        chosenVariant ?? (base.hasVariants ? base.variants.first : null);
    final variantResolved = base.resolveVariant(chosen);
    final batch =
        chosenBatch ??
        variantResolved.activeBatchForSale(variantLabel: chosen?.label);
    final resolved = batch != null
        ? variantResolved.resolveBatch(batch)
        : variantResolved;
    final effectiveStock = _effectiveAvailableStockFor(
      productId: base.id,
      variantLabel: chosen?.label,
      batchId: batch?.id,
      batchNo: batch?.batchNo,
      itemKey: OrderItem.cartKeyFor(base.id, chosen?.label, batch?.batchNo),
    );
    final remainingStock = _remainingAvailableStockFor(
      productId: base.id,
      variantLabel: chosen?.label,
      batchId: batch?.id,
      batchNo: batch?.batchNo,
      itemKey: OrderItem.cartKeyFor(base.id, chosen?.label, batch?.batchNo),
    );
    final maxPaidUnits = FreeQuantityScheme.maxPaidUnitsForStock(
      resolved.scheme,
      remainingStock,
      sameItemFree: !FreeQuantityScheme.isCrossProductScheme(
        paidProductId: base.id,
        paidVariantLabel: chosen?.label,
        freeProductId: resolved.freeProductId,
        freeVariantLabel: resolved.freeVariantLabel,
      ),
    );
    if (remainingStock <= 0.0001 || maxPaidUnits <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.balanceDueColor,
          content: Text(
            effectiveStock <= 0.0001
                ? 'Cannot bill ${base.name}: Live Stock is 0 ${resolved.defaultUnit}. Enter Purchase Inward first.'
                : 'Cannot add another ${base.name}: all ${effectiveStock.floor()} ${resolved.defaultUnit} already allocated in bill.',
          ),
        ),
      );
      _focusAndSelect(_itemSearchFocus);
      return;
    }

    final fixedGst = TallyLedgerCatalog.fixedGstForLedger(_salesLedger);
    final defaultCompanyScheme =
        OrderCatalogService.resolveEffectiveSchemePercent(
          firm: _firm,
          company: resolved.company,
          productId: base.id,
          variantLabel: chosen?.label,
          cases: 0,
          units: 0,
          unitsPerCase: resolved.unitsPerCase,
        );
    final alloc = await TallyItemAllocationDialog.show(
      context,
      product: base,
      initialVariant: chosen,
      initialBatch: batch,
      isSales: true,
      rateIncludesGst: _rateIncludesGst,
      initialCases: null,
      initialUnits: 0,
      initialRate: null,
      initialDiscountPercent: defaultCompanyScheme,
      initialGstPercent: null,
      fixedLedgerGst: fixedGst,
      isEditingRow: false,
      initialDiscountManuallyEdited: false,
      liveStockResolver: _buildLiveStockResolver(base),
    );
    if (!mounted) return;
    if (alloc == null) {
      _focusAndSelect(_itemSearchFocus);
      return;
    }

    setState(() {
      final newRow = _buildSalesRowFromAllocation(base: base, alloc: alloc);
      _rows.add(newRow);
      _syncComboChildrenForParent(newRow);
    });
    _focusAndSelect(_itemSearchFocus);
  }

  Future<void> _changeOrEditRowProduct(_SalesDraftRow r) async {
    if (_saving) return;
    if (r.isAutoChild) {
      await _editSalesRowViaPopup(r);
      return;
    }
    final picked = await TallyStockListDialog.show(
      context,
      preferredFirm: _firm,
      isSales: true,
    );
    if (!mounted) return;
    if (picked == null) {
      _focusAndSelect(_itemSearchFocus);
      return;
    }
    final sameSku =
        picked.product.id == r.productId &&
        (picked.variant?.label.trim() ?? '') == (r.variantLabel?.trim() ?? '');
    if (sameSku) {
      await _editSalesRowViaPopup(r);
      return;
    }

    final base = picked.product;
    final chosen =
        picked.variant ?? (base.hasVariants ? base.variants.first : null);
    final variantResolved = base.resolveVariant(chosen);
    final batch = variantResolved.activeBatchForSale(
      variantLabel: chosen?.label,
    );
    final resolved = batch != null
        ? variantResolved.resolveBatch(batch)
        : variantResolved;
    final fixedGst = TallyLedgerCatalog.fixedGstForLedger(_salesLedger);
    final defaultCompanyScheme =
        OrderCatalogService.resolveEffectiveSchemePercent(
          firm: _firm,
          company: resolved.company,
          productId: base.id,
          variantLabel: chosen?.label,
          cases: 0,
          units: 0,
          unitsPerCase: resolved.unitsPerCase,
        );

    final alloc = await TallyItemAllocationDialog.show(
      context,
      product: base,
      initialVariant: chosen,
      initialBatch: batch,
      isSales: true,
      rateIncludesGst: _rateIncludesGst,
      initialCases: null,
      initialUnits: 0,
      initialRate: null,
      initialDiscountPercent: defaultCompanyScheme,
      initialGstPercent: null,
      fixedLedgerGst: fixedGst,
      isEditingRow: false,
      initialDiscountManuallyEdited: false,
      liveStockResolver: _buildLiveStockResolver(base, excludingRow: r),
    );
    if (!mounted) return;
    if (alloc == null) {
      _focusAndSelect(_itemSearchFocus);
      return;
    }

    setState(() {
      final oldParentKey = r.parentRowKey;
      final idx = _rows.indexOf(r);
      final replacement = _buildSalesRowFromAllocation(
        base: base,
        alloc: alloc,
        included: r.included,
      );
      if (idx != -1) {
        _rows[idx] = replacement;
      } else {
        _rows.add(replacement);
      }
      final staleChildren = _rows
          .where((c) => c.isAutoChild && c.comboParentRowKey == oldParentKey)
          .toList();
      for (final c in staleChildren) {
        c.dispose();
        _rows.remove(c);
      }
      r.dispose();
      _syncComboChildrenForParent(replacement);
    });
    _focusAndSelect(_itemSearchFocus);
  }

  Future<void> _editSalesRowViaPopup(_SalesDraftRow r) async {
    final prod = OrderCatalogService.findProductById(r.productId);
    if (prod == null) return;
    final initialVar = prod.variantByLabel(r.variantLabel);
    final initialBatch = prod.batchByNoOrId(r.batchNo, batchId: r.batchId);
    final alloc = await TallyItemAllocationDialog.show(
      context,
      product: prod,
      initialVariant: initialVar,
      initialBatch: initialBatch,
      isSales: true,
      rateIncludesGst: _rateIncludesGst,
      initialCases: r.cases,
      initialUnits: r.units,
      initialRate: r.rate,
      initialDiscountPercent: r.disc,
      initialGstPercent: r.gstPercent,
      fixedLedgerGst: TallyLedgerCatalog.fixedGstForLedger(_salesLedger),
      isEditingRow: true,
      initialDiscountManuallyEdited: r.userOverrodeDisc,
      liveStockResolver: _buildLiveStockResolver(
        prod,
        excludingRow: r,
        sameVariantLabel: r.variantLabel,
        overrideScheme: r.schemeOffer,
        overrideFreeId: r.freeProductId,
        overrideFreeVar: r.freeVariantLabel,
      ),
    );
    if (!mounted || alloc == null) {
      if (mounted) _focusAndSelect(_itemSearchFocus);
      return;
    }
    setState(() {
      r.csCtrl.text = '${alloc.cases}';
      r.utCtrl.text = '${alloc.units}';
      r.rateCtrl.text = RatePrecision.format(alloc.rate);
      r.discCtrl.text = alloc.discountPercent == 0
          ? '0'
          : alloc.discountPercent.toStringAsFixed(2);
      r.userOverrodeDisc = alloc.discountManuallyEdited;
      r.gstPercent = alloc.gstPercent;
      r.batchId = alloc.batch?.id;
      r.batchNo = alloc.batch?.batchNo;
      _syncComboChildrenForParent(r);
    });
    _focusAndSelect(_itemSearchFocus);
  }

  void _refreshAutoSchemeForRow(_SalesDraftRow r) {
    if (r.isComboFree || r.userOverrodeDisc) return;
    final pct = OrderCatalogService.resolveEffectiveSchemePercent(
      firm: _firm,
      company: r.company,
      productId: r.productId,
      variantLabel: r.variantLabel,
      cases: r.cases,
      units: r.units,
      unitsPerCase: r.unitsPerCase,
    );
    r.discCtrl.text = pct > 0 ? _SalesDraftRow.formatEditableDisc(pct) : '0';
  }

  Future<void> _saveBill({bool? printAfterSave}) async {
    if (_saving) return;
    final provider = context.read<CollectionProvider>();
    final rawDateText = _billDateCtrl.text.trim();
    if (rawDateText.isNotEmpty) {
      final parsedDate = TallyDateParser.parse(rawDateText);
      if (parsedDate == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: AppTheme.balanceDueColor,
            content: Text('Enter a valid Bill Date first.'),
          ),
        );
        _focusAndSelect(_billDateFocus, _billDateCtrl);
        return;
      }
      final minAllowed = _effectiveMinBillDate(provider);
      if (minAllowed != null &&
          ErpSettings.dateOnly(parsedDate).isBefore(minAllowed)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.balanceDueColor,
            content: Text(
              'Date cannot be earlier than ${TallyIntegrationService.formatDisplayDate(minAllowed)} for $_firm (previous date billing is not allowed).',
            ),
          ),
        );
        _focusAndSelect(_billDateFocus, _billDateCtrl);
        return;
      }
      _billDate = parsedDate;
    }
    final minBillDate = _effectiveMinBillDate(provider);
    if (minBillDate != null &&
        ErpSettings.dateOnly(_billDate).isBefore(minBillDate)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.balanceDueColor,
          content: Text(
            'Date cannot be earlier than ${TallyIntegrationService.formatDisplayDate(minBillDate)} for $_firm.',
          ),
        ),
      );
      _focusAndSelect(_billDateFocus, _billDateCtrl);
      return;
    }
    final shop = _selectedShop;
    if (shop == null && widget.sourceOrder == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select an Outlet / Party to bill.'),
        ),
      );
      _focusAndSelect(_shopSearchFocus);
      return;
    }
    final validItems = _toBillItems(_includedRows);
    if (validItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Add at least 1 item with Cases or Units > 0.'),
        ),
      );
      return;
    }
    final insufficientRows = _findInsufficientStockRows(_includedRows.toList());
    if (insufficientRows.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.balanceDueColor,
          content: Text(
            'Cannot save Sales Bill with insufficient stock: ${_stockShortageMessage(insufficientRows)}.',
          ),
        ),
      );
      return;
    }

    final zeroRateCount = validItems
        .where((i) => !i.isSchemeFree && i.rate <= 0.0001)
        .length;
    final previewSub = validItems.fold<double>(
      0.0,
      (s, i) => s + i.taxableAmount,
    );
    final previewGst = validItems.fold<double>(0.0, (s, i) => s + i.gstAmount);
    final previewRounded = (previewSub + previewGst).roundToDouble();
    if (previewRounded <= 0.001 || zeroRateCount > 0) {
      final proceedZero = await showDialog<bool>(
        context: context,
        builder: (dlgCtx) => AlertDialog(
          title: Text(
            previewRounded <= 0.001
                ? 'Bill Total is ₹0 — Confirm?'
                : 'Some Items Have ₹0 Sale Rate',
          ),
          content: Text(
            previewRounded <= 0.001
                ? 'All items currently have ₹0 Sale Rate, so this invoice total is ₹0. Did you forget to enter Sale Rate ₹, or do you want to save a ₹0 invoice?'
                : '$zeroRateCount item(s) have ₹0 Sale Rate. Enter their Sale Rate ₹ or confirm to save.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dlgCtx, false),
              child: const Text('Enter Rate ₹'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dlgCtx, true),
              child: Text(
                previewRounded <= 0.001 ? 'Save ₹0 Bill' : 'Save Anyway',
              ),
            ),
          ],
        ),
      );
      if (proceedZero != true || !mounted) return;
    }

    setState(() => _saving = true);
    try {
      final provider = context.read<CollectionProvider>();
      final auth = context.read<AuthProvider>();
      final createdBy = auth.currentUser?.plainName ?? 'Office Staff';
      final subtotal = validItems.fold<double>(
        0.0,
        (s, i) => s + i.taxableAmount,
      );
      final totalGst = validItems.fold<double>(0.0, (s, i) => s + i.gstAmount);
      final exact = subtotal + totalGst;
      final rounded = exact.roundToDouble();
      final roundOff = rounded - exact;

      SalesBillModel result;
      if (widget.existingBill != null) {
        final existing = widget.existingBill!;
        final s = shop;
        final draftUpdate = SalesBillModel(
          billingType: _billingType,
          buyerGstin: _billingType == BillingType.withGst && s != null
              ? (() {
                  final ledgerGst =
                      provider.findLedgerForShop(s, firm: _firm)?.gstin.trim() ??
                      '';
                  if (ledgerGst.isNotEmpty) return ledgerGst;
                  if (s.isGstRegistered && s.gstin.trim().isNotEmpty) {
                    return s.gstin.trim();
                  }
                  return existing.buyerGstin;
                })()
              : '',
          id: existing.id,
          billNumber: _billNoCtrl.text.trim().isEmpty
              ? existing.billNumber
              : _billNoCtrl.text.trim(),
          firm: _firm,
          orderId: existing.orderId,
          orderNumber: existing.orderNumber,
          routeId: s?.routeId ?? existing.routeId,
          routeName: s?.routeName ?? existing.routeName,
          shopId: s?.id ?? existing.shopId,
          shopName: s?.name ?? existing.shopName,
          shopMobile: s?.mobileNumber ?? existing.shopMobile,
          shopAddress: s?.address ?? existing.shopAddress,
          salesmanName: _salesmanName,salesmanPhone
              : _resolveSalesmanPhone(auth, _salesmanName),
          billDate: _billDate,
          items: validItems,
          subtotal: subtotal,
          totalGst: totalGst,
          roundOff: roundOff,
          grandTotal: rounded,
          pendingBillId: existing.pendingBillId,
          status: existing.status,
          notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
          createdBy: createdBy,
          createdAt: existing.createdAt,
        );
        result = await provider.updateSalesBill(
          existingBill: existing,
          updatedDraft: draftUpdate,
        );
      } else if (widget.sourceOrder != null) {
        result = await provider.convertOrderToBill(
          billingType: _billingType,
          order: widget.sourceOrder!,
          salesmanName: _salesmanName,
          salesmanPhone: _resolveSalesmanPhone(auth, _salesmanName),
          items: validItems,
          invoiceNumber: _billNoCtrl.text.trim(),
          billDate: _billDate,
          roundOff: roundOff,
          notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
          createdBy: createdBy,
        );
      } else {
        final s = shop!;
        result = await provider.createSalesBill(
          SalesBillModel(
            billingType: _billingType,
            id: _newBillId,
            billNumber: _billNoCtrl.text.trim().isEmpty
                ? provider.generateNextSalesInvoiceNumber(_firm)
                : _billNoCtrl.text.trim(),
            firm: _firm,
            routeId: s.routeId,
            routeName: s.routeName,
            shopId: s.id,
            shopName: s.name,
            shopMobile: s.mobileNumber,
            shopAddress: s.address,
            salesmanName: _salesmanName,
            salesmanPhone: _resolveSalesmanPhone( auth, _salesmanName),
            billDate: _billDate,
            items: validItems,
            subtotal: subtotal,
            totalGst: totalGst,
            roundOff: roundOff,
            grandTotal: rounded,
            pendingBillId: 'pb_sb_${const Uuid().v4()}',
            notes: _notesCtrl.text.trim().isEmpty
                ? null
                : _notesCtrl.text.trim(),
            createdBy: createdBy,
          ),
        );
      }

      if (!mounted) return;
      if (widget.existingBill == null) {
        await provider.lockFirmForwardDateIfNeeded(_firm, result.billDate);
      }
      if (!mounted) return;
      setState(() => _saving = false);
      if (printAfterSave == true || _autoPrintPdf) {
        await SalesInvoicePdfService.printOrDownloadSalesInvoice(
          context,
          result,
        );
      }
      if (mounted) {
        if (widget.onBillSaved != null) {
          widget.onBillSaved!(result);
        }
        if (widget.sourceOrder == null &&
            widget.existingBill == null &&
            widget.onBillSaved == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppTheme.success,
              content: Text(
                'Bill #${result.billNumber} saved (${result.totalUnits} UT)',
              ),
            ),
          );
          _resetForNextManualBill(provider);
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.balanceDueColor,
            content: Text('Error saving Sales Bill: $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _reserveBlankInvoice() async {
    if (_saving) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reserve a blank invoice?'),
        content: const Text(
          'This reserves the next invoice number only. No products, stock or payment will be recorded. You can fill it later from the sales register. Any items on this form will not be saved.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Back'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reserve number'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _saving) return;
    setState(() => _saving = true);
    final provider = context.read<CollectionProvider>();
    try {
      final result = await provider.createSalesBill(
        SalesBillModel(
          id: _newBillId,
          billNumber: _billNoCtrl.text,
          firm: _firm,
          routeId: '',
          routeName: '',
          shopId: '',
          shopName: 'Blank invoice',
          shopMobile: '',
          billDate: provider.effectiveVoucherDateForFirm(_firm),
          items: const [],
          subtotal: 0,
          totalGst: 0,
          grandTotal: 0,
          pendingBillId: '',
          status: 'Reserved',
          salesmanName: '',
          createdBy:
              context.read<AuthProvider>().currentUser?.plainName ??
              'Office Staff',
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Invoice ${result.billNumber} reserved. Open it in the register to fill it later.',
          ),
        ),
      );
      if (widget.onBillSaved != null) {
        widget.onBillSaved!(result);
      } else {
        _resetForNextManualBill(provider);
      }
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not reserve invoice: $e')),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _requestClose() async {
    if (_saving || _closing || widget.onClose == null) return;
    _closing = true;
    try {
      final hasDraft = _rows.isNotEmpty || _notesCtrl.text.trim().isNotEmpty ||
          _billNoManuallyEdited;
      if (hasDraft && !await confirmKeyboardDiscard(context)) return;
      if (mounted) widget.onClose?.call();
    } finally {
      _closing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final provider = context.watch<CollectionProvider>();
    final invoiceSeries = provider.erpSettings.seriesFor(_firm);
    if (!identical(_observedInvoiceSeries, invoiceSeries)) {
      _observedInvoiceSeries = invoiceSeries;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _saving || _billNoManuallyEdited ||
            widget.existingBill != null) {
          return;
        }
        _billNoCtrl.text = provider.generateNextSalesInvoiceNumber(_firm);
      });
    }
    final routes = provider.allRoutes;
    final allCustomers = provider.allBillingCustomers;
    final routeShops = allCustomers.where((s) {
      if (_selectedRouteId != null && s.routeId != _selectedRouteId) {
        return false;
      }
      return true;
    }).toList();

    final dropdownShops = List<ShopModel>.from(routeShops);
    if (_selectedShop != null &&
        _selectedRouteId == null &&
        !dropdownShops.any((s) => s.id == _selectedShop!.id)) {
      dropdownShops.insert(0, _selectedShop!);
    }
    if (widget.existingBill == null &&
        (_selectedShop == null ||
            !dropdownShops.any((s) => s.id == _selectedShop!.id)) &&
        dropdownShops.isNotEmpty) {
      _selectedShop = dropdownShops.first;
      if (_shopSearchCtrl.text.trim().isEmpty) {
        _shopSearchCtrl.text = provider.formatBillingDisplay(
          _selectedShop!.name,
        );
      }
    }

    return CallbackShortcuts(
      bindings: {
        if (widget.onClose != null)
          const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): _requestClose,
        const SingleActivator(LogicalKeyboardKey.keyS, alt: true):
            _openAltSStockListDialog,
        if (widget.sourceOrder == null)
          const SingleActivator(LogicalKeyboardKey.keyP, alt: true): () =>
              _openCreateOutletDialog(provider),
        const SingleActivator(LogicalKeyboardKey.keyI, alt: true):
            _openCreateStockDialog,
        const SingleActivator(LogicalKeyboardKey.keyG, alt: true):
            _toggleRateIncludesGst,
        const SingleActivator(LogicalKeyboardKey.f2): () {
          _focusAndSelect(_billDateFocus, _billDateCtrl);
        },
        const SingleActivator(LogicalKeyboardKey.f4): () {
          _focusAndSelect(_billNoFocus, _billNoCtrl);
        },
        if (widget.sourceOrder == null)
          const SingleActivator(LogicalKeyboardKey.f5): () {
            _focusAndSelect(_shopSearchFocus, _shopSearchCtrl);
          },
        const SingleActivator(LogicalKeyboardKey.f6): () {
          _focusAndSelect(_itemSearchFocus);
        },
        if (widget.sourceOrder == null)
          const SingleActivator(LogicalKeyboardKey.f3): () {
            setState(() {
              _firm = _firm == OrderCatalogService.purva
                  ? OrderCatalogService.manas
                  : OrderCatalogService.purva;
              widget.firmNotifier?.value = _firm;
              if (!_billNoManuallyEdited) {
                _billNoCtrl.text = provider.generateNextSalesInvoiceNumber(
                  _firm,
                );
              }
            });
          },
        if (widget.sourceOrder == null)
          const SingleActivator(LogicalKeyboardKey.f11): () {
            setState(() {
              _firm = _firm == OrderCatalogService.purva
                  ? OrderCatalogService.manas
                  : OrderCatalogService.purva;
              widget.firmNotifier?.value = _firm;
              if (!_billNoManuallyEdited) {
                _billNoCtrl.text = provider.generateNextSalesInvoiceNumber(
                  _firm,
                );
              }
            });
          },
        const SingleActivator(LogicalKeyboardKey.keyA, control: true): () {
          if (!_saving) {
            if (_rows.isEmpty) {
              _saveBill();
            } else {
              _promptAcceptVoucher();
            }
          }
        },
        const SingleActivator(LogicalKeyboardKey.keyA, alt: true): () {
          if (!_saving) {
            if (_rows.isEmpty) {
              _saveBill();
            } else {
              _promptAcceptVoucher();
            }
          }
        },
        const SingleActivator(LogicalKeyboardKey.keyP, control: true): () {
          if (!_saving) _previewCurrentBill();
        },
        const SingleActivator(LogicalKeyboardKey.keyP, meta: true): () {
          if (!_saving) _previewCurrentBill();
        },
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {
          if (!_saving) _saveBill();
        },
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () {
          if (!_saving) _saveBill();
        },
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () {
          if (!_saving) _saveBill();
        },
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): () {
          if (!_saving) _saveBill();
        },
      },
      child: FocusScope(
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 820;
            final showDockedTallyPanels = constraints.maxWidth >= 1020;
            final sideSpec = showDockedTallyPanels
                ? _buildSalesSelectionSpec(provider, routes, dropdownShops)
                : null;
            if (isWide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _buildInvoicePane(
                      context,
                      provider,
                      routes,
                      dropdownShops,
                      isWide: true,
                    ),
                  ),
                  if (showDockedTallyPanels) ...[
                    if (sideSpec != null)
                      TallySelectionSidePane(
                        width: constraints.maxWidth >= 1360 ? 190 : 168,
                        spec: sideSpec,
                      ),
                    TallyFKeyRailPane(
                      width: constraints.maxWidth >= 1360 ? 94 : 82,
                      sideActions: _buildSalesFKeyActions(provider, isWide),
                    ),
                  ],
                ],
              );
            }

            return _buildInvoicePane(
              context,
              provider,
              routes,
              dropdownShops,
              isWide: false,
            );
          },
        ),
      ),
    );
  }

  Widget _buildInvoicePane(
    BuildContext context,
    CollectionProvider provider,
    List<dynamic> routes,
    List<ShopModel> dropdownShops, {
    bool isWide = true,
  }) {
    final activeRows = _includedRows.toList();
    final zeroStockCount = activeRows.where((r) {
      final stock = OrderCatalogService.getLiveStock(
        r.productId,
        variantLabel: r.variantLabel,
        batchId: r.batchId,
        batchNo: r.batchNo,
        excludingOrderId: widget.sourceOrder?.id,
      );
      return stock <= 0.0001;
    }).length;
    final zeroRateCount = activeRows
        .where((r) => r.rate <= 0.0001 && r.totalUnits > 0)
        .length;

    final subtotal = activeRows.fold<double>(
      0.0,
      (s, r) => s + r.taxableAmountFor(_rateIncludesGst),
    );
    final totalGst = activeRows.fold<double>(
      0.0,
      (s, r) => s + r.gstAmountFor(_rateIncludesGst),
    );
    final exactTotal = subtotal + totalGst;
    final roundedGrand = exactTotal.roundToDouble();
    final activeShopId = _selectedShop?.id ?? widget.sourceOrder?.shopId;
    final partyBal = activeShopId != null
        ? provider.getTotalBalanceForShop(activeShopId)
        : 0.0;

    final billCompanies =
        _rows
            .map((r) => r.company.trim().isEmpty ? 'Other' : r.company.trim())
            .toSet()
            .toList()
          ..sort();
    final displayedRows = _onlyShowIncludedInGrid
        ? _rows.where((r) => r.included).toList()
        : _rows;

    return Container(
      decoration: BoxDecoration(
        color: TallyPalette.paperBg,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: const Color(0xFF94A3B8)),
      ),
      child: LayoutBuilder(
        builder: (context, sheetConstraints) {
          final isCompactHeight =
              sheetConstraints.maxHeight.isFinite &&
              sheetConstraints.maxHeight < 360;
          Widget gridSlot(Widget child) => isCompactHeight
              ? SizedBox(height: _rows.isEmpty ? 120 : 190, child: child)
              : Expanded(child: child);

          final sheetColumn = Column(
            mainAxisSize: isCompactHeight ? MainAxisSize.min : MainAxisSize.max,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Accounting F8: SALES Voucher Header Ribbon
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: const BoxDecoration(
                  color: Color(0xFF0F766E),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(2)),
                ),
                child: LayoutBuilder(
                  builder: (context, ribbonBox) {
                    final tightRibbon = ribbonBox.maxWidth < 720;
                    final dayLabel = TallyDateParser.weekdayName(_billDate);
                    final dateStamp = tightRibbon
                        ? TallyDateParser.formatDisplay(_billDate)
                        : '${TallyDateParser.formatDisplay(_billDate)} • $dayLabel';
                    return Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFACC15),
                            borderRadius: BorderRadius.circular(2),
                          ),
                          child: Text(
                            widget.existingBill != null
                                ? 'F8 : SALES EDIT'
                                : 'F8 : SALES',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            widget.existingBill != null
                                ? 'Edit Sales Bill #${widget.existingBill!.billNumber}'
                                : (widget.sourceOrder != null
                                      ? 'Convert Order #${widget.sourceOrder!.orderNumber} to Tax Invoice'
                                      : 'New Direct Sales Bill (Tax Invoice)'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 12.5,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        const Tooltip(
                          message:
                              'Keyboard: Enter/↑↓/←→ navigate cells • F2=Date • F3/F11=Firm • F4=Bill No • F5=Party • F6=Item • Alt+D=Delete Row • Empty Enter/Ctrl+S=Accept',
                          child: Icon(
                            Icons.keyboard_outlined,
                            size: 16,
                            color: Color(0xFF99F6E4),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          dateStamp,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFCCFBF1),
                          ),
                        ),
                        if (provider.minWorkingDateForFirm(_firm) != null) ...[
                          const SizedBox(width: 5),
                          Tooltip(
                            message:
                                'Date locked ≥ ${TallyIntegrationService.formatDisplayDate(provider.minWorkingDateForFirm(_firm)!)} for $_firm',
                            child: Container(
                              key: const ValueKey('sales_date_lock_badge'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFDE68A),
                                borderRadius: BorderRadius.circular(3),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.lock_outline,
                                    size: 10,
                                    color: Color(0xFF78350F),
                                  ),
                                  const SizedBox(width: 2),
                                  Text(
                                    '≥ ${TallyIntegrationService.formatDisplayDate(provider.minWorkingDateForFirm(_firm)!)}',
                                    style: const TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF78350F),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        if (zeroStockCount > 0) ...[
                          const SizedBox(width: 6),
                          OutlinedButton.icon(
                            onPressed: _removeZeroStockRows,
                            icon: const Icon(
                              Icons.cleaning_services_outlined,
                              size: 12,
                            ),
                            label: Text(
                              'Remove Zeros ($zeroStockCount)',
                              style: const TextStyle(fontSize: 10.5),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Color(0xFF5EEAD4)),
                              visualDensity: VisualDensity.compact,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              minimumSize: Size.zero,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 4,
                              ),
                            ),
                          ),
                        ],
                        if (widget.onToggleExpandBilling != null) ...[
                          const SizedBox(width: 6),
                          OutlinedButton.icon(
                            key: const ValueKey('sales_expand_billing_btn'),
                            onPressed: widget.onToggleExpandBilling,
                            icon: Icon(
                              widget.isExpandedBilling
                                  ? Icons.fullscreen_exit_rounded
                                  : Icons.fullscreen_rounded,
                              size: 13,
                            ),
                            label: Text(
                              widget.isExpandedBilling
                                  ? 'Exit Full (F12)'
                                  : 'Expand (F12)',
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Color(0xFF5EEAD4)),
                              visualDensity: VisualDensity.compact,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              minimumSize: Size.zero,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 3,
                              ),
                            ),
                          ),
                        ],
                        if (widget.onClose != null) ...[
                          const SizedBox(width: 4),
                          IconButton(
                            icon: const Icon(
                              Icons.close,
                              size: 18,
                              color: Colors.white,
                            ),
                            onPressed: _saving ? null : _requestClose,
                            constraints: const BoxConstraints(
                              minWidth: 32,
                              minHeight: 32,
                            ),
                            padding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),

              // Accounting Voucher Metadata & Party A/c Header Block
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: const BoxDecoration(
                  color: Color(0xFFF1F5F9),
                  border: Border(bottom: BorderSide(color: Color(0xFF94A3B8))),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LayoutBuilder(
                      builder: (context, metaBox) {
                        // Keep space for the party search alongside all metadata
                        // fields, including the billing-type selector.
                        final singleRow = metaBox.maxWidth >= 1580;
                        final provider = context.read<CollectionProvider>();
                        final minBillDate = _effectiveMinBillDate(provider);
                        final firmField = SizedBox(
                          width: 112,
                          child: TallyKeyboardDropdown<String>(
                            fieldKey: ValueKey('sales_firm_$_firm'),
                            focusNode: _firmFocus,
                            value: _firm,
                            items: const ['Purva Enterprises', 'Manas Sales'],
                            labelText: 'Billing Firm',
                            itemLabel: (v) => v,
                            enabled: widget.sourceOrder == null,
                            compactAccountingStyle: true,
                            onFocusGained: () => _setSideContext('firm'),
                            onChanged: (v) =>
                                setState(() => _switchFirmState(provider, v)),
                            onAdvanceFocus: () =>
                                _focusAndSelect(_billNoFocus, _billNoCtrl),
                          ),
                        );
                        final billNoField = SizedBox(
                          width: 110,
                          child: TallyHeaderTextField(
                            controller: _billNoCtrl,
                            readOnly: true,
                            focusNode: _billNoFocus,
                            sharpAccountingStyle: true,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                            onFocusGained: () => _setSideContext('items'),
                            onAdvanceFocus: () =>
                                _focusAndSelect(_billDateFocus, _billDateCtrl),
                            onPreviousFocus: () => _focusAndSelect(_firmFocus),
                            decoration: _fieldDecoration('Bill No · Auto'),
                          ),
                        );
                        final billDateField = SizedBox(
                          width: 116,
                          child: TallyKeyboardDateField(
                            fieldKey: const ValueKey(
                              'sales_invoice_date_field',
                            ),
                            controller: _billDateCtrl,
                            focusNode: _billDateFocus,
                            labelText: 'Bill Date',
                            hintText: 'DD-MM-YYYY',
                            allowEmpty: false,
                            sharpAccountingStyle: true,
                            pickerInitialDate: _billDate,
                            minDate: minBillDate,
                            onFocusGained: () => _setSideContext('date'),
                            onDateChanged: (d) {
                              if (d != null) setState(() => _billDate = d);
                            },
                            onDateCommitted: (d) {
                              if (widget.existingBill == null) {
                                unawaited(
                                  provider.lockFirmForwardDateIfNeeded(
                                    _firm,
                                    d,
                                  ),
                                );
                              }
                            },
                            onSubmittedFocus: () =>
                                _focusAndSelect(_ledgerFocus),
                            onPreviousFocus: () =>
                                _focusAndSelect(_billNoFocus, _billNoCtrl),
                          ),
                        );
                        final billingTypeField = SizedBox(
                          width: 132,
                          child: BillingTypeDropdown(
                            key: const ValueKey('manual_billing_type'),
                            value: _billingType,
                            onChanged: _saving ? null : (type) => setState(() => _billingType = type!),
                          ),
                        );
                        final salesLedgerField = SizedBox(
                          width: 110,
                          child: TallyKeyboardDropdown<String>(
                            fieldKey: ValueKey('sales_ledger_$_salesLedger'),
                            focusNode: _ledgerFocus,
                            value: _salesLedger,
                            items: TallyLedgerCatalog.salesLedgers,
                            labelText: 'Sales Ledger',
                            itemLabel: (v) => v,
                            compactAccountingStyle: true,
                            onFocusGained: () => _setSideContext('ledger'),
                            onChanged: (val) =>
                                setState(() => _applySalesLedgerGst(val)),
                            onAdvanceFocus: () => _focusAndSelect(
                              _salesmanFocus,
                            ),
                            onPreviousFocus: () =>
                                _focusAndSelect(_billDateFocus, _billDateCtrl),
                          ),
                        );
                        final salesmen = <String>{
                          '',
                          ...context
                              .watch<AuthProvider>()
                              .users
                              .where(
                                (u) =>
                                    u.isActive && (u.isSalesman || u.isOrder),
                              )
                              .map((u) => u.plainName),
                          if (_salesmanName.isNotEmpty) _salesmanName,
                        }.toList();
                        final salesmanField = SizedBox(
                          width: 140,
                          child: TallyKeyboardDropdown<String>(
                            fieldKey: const ValueKey('sales_invoice_salesman'),
                            focusNode: _salesmanFocus,
                            value: _salesmanName,
                            items: salesmen,
                            labelText: 'Salesman',
                            itemLabel: (v) => v.isEmpty ? 'Not selected' : v,
                            enabled: !_saving,
                            compactAccountingStyle: true,
                            onChanged: (v) => setState(() => _salesmanName = v),
                            onAdvanceFocus: () => _focusAndSelect(_routeFocus),
                            onPreviousFocus: () =>
                                _focusAndSelect(_ledgerFocus),
                          ),
                        );
                        final rateModeChip = Tooltip(
                          message:
                              'Excl. GST = Taxable Base Rate (+CGST/SGST added on top)\nIncl. GST = MRP/Customer Rate (Taxable Rate auto back-calculated)',
                          child: FilterChip(
                            key: const ValueKey('sales_rate_mode_chip'),
                            label: Text(
                              _rateIncludesGst
                                  ? 'Rate: Incl. GST'
                                  : 'Rate: Excl. GST',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: _rateIncludesGst
                                    ? Colors.white
                                    : const Color(0xFF0F766E),
                              ),
                            ),
                            selected: _rateIncludesGst,
                            selectedColor: const Color(0xFF0F766E),
                            backgroundColor: const Color(0xFFF0FDFA),
                            side: const BorderSide(color: Color(0xFF5EEAD4)),
                            showCheckmark: false,
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            labelPadding: const EdgeInsets.symmetric(
                              horizontal: 3,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 3,
                              vertical: 0,
                            ),
                            onSelected: (nextIncl) {
                              setState(() {
                                for (final r in _rows) {
                                  if (r.gstPercent > 0 && r.rate > 0) {
                                    final factor = 1.0 + (r.gstPercent / 100.0);
                                    final converted = nextIncl
                                        ? r.rate * factor
                                        : r.rate / factor;
                                    r.rateCtrl.text = RatePrecision.format(
                                      converted,
                                    );
                                  }
                                }
                                _rateIncludesGst = nextIncl;
                              });
                            },
                          ),
                        );
                        final routeField = widget.sourceOrder == null
                            ? SizedBox(
                                width: 84,
                                child: TallyKeyboardDropdown<String?>(
                                  fieldKey: ValueKey(
                                    'sales_route_${_selectedRouteId ?? "all"}',
                                  ),
                                  focusNode: _routeFocus,
                                  value: _selectedRouteId,
                                  compactAccountingStyle: true,
                                  showPopupOnFocus: true,
                                  popupWidth: 220,
                                  onFocusGained: () => _setSideContext('route'),
                                  items: <String?>[
                                    null,
                                    for (final r in routes) r.id as String,
                                  ],
                                  labelText: 'Route / Beat',
                                  itemLabel: (val) {
                                    if (val == null) return 'All Routes';
                                    for (final r in routes) {
                                      if (r.id == val) {
                                        return provider.formatBillingDisplay(
                                          r.name as String,
                                        );
                                      }
                                    }
                                    return 'All Routes';
                                  },
                                  onChanged: (val) {
                                    setState(() {
                                      _selectedRouteId = val;
                                      final matching = provider
                                          .allBillingCustomers
                                          .where(
                                            (s) =>
                                                val == null || s.routeId == val,
                                          );
                                      if (matching.isNotEmpty) {
                                        _selectedShop = matching.first;
                                        _shopSearchCtrl.text = provider
                                            .formatOutletDisplay(
                                              _selectedShop!.name,
                                            );
                                      }
                                    });
                                  },
                                  onAdvanceFocus: () => _focusAndSelect(
                                    _shopSearchFocus,
                                    _shopSearchCtrl,
                                  ),
                                  onPreviousFocus: () =>
                                      _focusAndSelect(_ledgerFocus),
                                ),
                              )
                            : null;
                        final partyAutocomplete =
                            TallyAutoDropdownAutocomplete<ShopModel>(
                              fieldKey: const ValueKey(
                                'sales_party_autocomplete',
                              ),
                              controller: _shopSearchCtrl,
                              focusNode: _shopSearchFocus,
                              labelText: 'Party A/c Name (Enter)',
                              hintText: 'Select store & press Enter...',
                              dropdownWidth: 320,
                              sharpAccountingStyle: true,
                              onFocusGained: () => _setSideContext('party'),
                              onPreviousFocus: () =>
                                  _focusAndSelect(_routeFocus),
                              displayStringForOption: (s) =>
                                  provider.formatBillingDisplay(s.name),
                              optionsBuilder: (q) => _searchBillingCustomers(
                                provider,
                                dropdownShops,
                                q,
                              ),
                              onSelected: (shop) {
                                setState(() {
                                  _selectedShop = shop;
                                  _shopSearchCtrl.text = provider
                                      .formatBillingDisplay(shop.name);
                                });
                              },
                              onCleared: () {
                                setState(() => _selectedShop = null);
                              },
                              onAdvanceFocus: () =>
                                  _focusAndSelect(_itemSearchFocus),
                              itemBuilder: (ctx, s, highlighted) {
                                final bal = provider.getTotalBalanceForShop(
                                  s.id,
                                );
                                return Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 7,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              provider.formatBillingDisplay(
                                                s.name,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            Text(
                                              '${provider.formatBillingDisplay(s.shortAddress)}${s.mobileNumber.isNotEmpty ? " • ${s.mobileNumber}" : ""}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 10.5,
                                                color: Color(0xFF64748B),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Text(
                                        '₹${bal.toStringAsFixed(0)} Dr',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: bal > 0
                                              ? const Color(0xFFB91C1C)
                                              : const Color(0xFF15803D),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            );
                        final addOutletBtn = Tooltip(
                          message: 'Add Sales Party / Outlet',
                          child: OutlinedButton.icon(
                            key: const ValueKey('sales_add_outlet_btn'),
                            onPressed: () async {
                              final res = await AddPartyDialog.show(
                                context,
                                initialType: PartyCreationType.salesOutlet,
                                initialFirm: _firm,
                                allowTypeSwitch: false,
                                initialRouteId: _selectedRouteId,
                              );
                              if (res?.shop != null && mounted) {
                                setState(() {
                                  _selectedRouteId = res!.shop!.routeId;
                                  _selectedShop = res.shop;
                                  _shopSearchCtrl.text = provider
                                      .formatOutletDisplay(res.shop!.name);
                                });
                                _focusAndSelect(_itemSearchFocus);
                              }
                            },
                            icon: const Icon(
                              Icons.person_add_alt_1_outlined,
                              size: 13,
                            ),
                            label: const Text(
                              '+ Outlet',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF0F766E),
                              side: const BorderSide(color: Color(0xFF5EEAD4)),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 5,
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                        );
                        final orderPartyBadge = widget.sourceOrder != null
                            ? InputDecorator(
                                decoration: _fieldDecoration('Party A/c Name'),
                                child: Text(
                                  '${provider.formatBillingDisplay(widget.sourceOrder!.shopName)} (${provider.formatBillingDisplay(widget.sourceOrder!.routeName)})',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 11.5,
                                  ),
                                ),
                              )
                            : const SizedBox.shrink();
                        final previousDiscount = PreviousDiscountButton(
                          bills: provider.salesBills,
                          shopId: _selectedShop?.id ?? widget.sourceOrder?.shopId,
                          firm: _firm, billingType: _billingType,
                          billDate: _billDate, excludeId: widget.existingBill?.id,
                        );
                        final curBalPill = Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: partyBal > 0
                                ? const Color(0xFFFEF2F2)
                                : const Color(0xFFECFDF5),
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(
                              color: partyBal > 0
                                  ? const Color(0xFFFCA5A5)
                                  : const Color(0xFF6EE7B7),
                            ),
                          ),
                          child: Text(
                            'Cur Bal: ${CurrencyFormatter.format(partyBal)} Dr',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: partyBal > 0
                                  ? const Color(0xFFB91C1C)
                                  : const Color(0xFF047857),
                            ),
                          ),
                        );

                        if (singleRow) {
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              firmField,
                              const SizedBox(width: 3),
                              billNoField,
                              const SizedBox(width: 3),
                              billDateField,
                              const SizedBox(width: 3),
                              salesLedgerField,
                              const SizedBox(width: 3),
                              billingTypeField,
                              const SizedBox(width: 3),
                              salesmanField,
                              const SizedBox(width: 3),
                              rateModeChip,
                              const SizedBox(width: 3),
                              if (widget.sourceOrder == null) ...[
                                routeField!,
                                const SizedBox(width: 3),
                                Expanded(child: partyAutocomplete),
                                const SizedBox(width: 3),
                                addOutletBtn,
                              ] else
                                Expanded(child: orderPartyBadge),
                              const SizedBox(width: 3),
                              previousDiscount,
                            curBalPill,
                            ],
                          );
                        }

                        return Wrap(
                          spacing: 5,
                          runSpacing: 5,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            firmField,
                            billNoField,
                            billDateField,
                            salesLedgerField,
                            billingTypeField,
                            salesmanField,
                            rateModeChip,
                            if (widget.sourceOrder == null) ...[
                              routeField!,
                              SizedBox(width: 215, child: partyAutocomplete),
                              addOutletBtn,
                            ] else
                              orderPartyBadge,
                            previousDiscount,
                            curBalPill,
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 4),
                    TallyStockItemAutocompleteBar(
                      isSales: true,
                      preferredFirm: _firm,
                      focusNode: _itemSearchFocus,
                      refocusOnSelect: false,
                      onFocusGained: () => _setSideContext('items'),
                      onPreviousFocus: () {
                        if (_rows.isNotEmpty) {
                          _focusAndSelect(
                            _rows.last.csFocus,
                            _rows.last.csCtrl,
                          );
                        } else if (widget.sourceOrder == null) {
                          _focusAndSelect(_shopSearchFocus, _shopSearchCtrl);
                        }
                      },
                      onItemSelected: _addCatalogItem,
                      onEmptyEnter: _rows.isEmpty ? null : _promptAcceptVoucher,
                      addNewItemKey: const ValueKey('sales_add_item_btn'),
                      onAddNewItem: _openCreateStockDialog,
                      onOpenStockList: _openAltSStockListDialog,
                    ),
                    if (zeroRateCount > 0)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFFBEB),
                            borderRadius: BorderRadius.circular(7),
                            border: Border.all(color: const Color(0xFFFDE68A)),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.info_outline,
                                size: 14,
                                color: Color(0xFFD97706),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '$zeroRateCount item(s) have ₹0 Sale Rate — type Sale Rate ₹ in the table below (₹0 bills also dispatch normally to Drivers).',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFF92400E),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),

              if (_rows.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: const BoxDecoration(
                    color: Color(0xFFF8FAFC),
                    border: Border(
                      bottom: BorderSide(color: Color(0xFFE2E8F0)),
                    ),
                  ),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text(
                        'Companies in Bill:',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF334155),
                        ),
                      ),
                      FilterChip(
                        key: const ValueKey('sales_bill_company_tick_all'),
                        label: Text(
                          'All (${activeRows.length}/${_rows.length})',
                          style: const TextStyle(fontSize: 11),
                        ),
                        selected: activeRows.length == _rows.length,
                        showCheckmark: true,
                        visualDensity: VisualDensity.compact,
                        onSelected: (v) => setState(() {
                          for (final r in _rows) {
                            r.included = v;
                          }
                        }),
                      ),
                      for (final comp in billCompanies)
                        Builder(
                          builder: (_) {
                            final compRows = _rows.where(
                              (r) =>
                                  (r.company.trim().isEmpty
                                      ? 'Other'
                                      : r.company.trim()) ==
                                  comp,
                            );
                            final incCount = compRows
                                .where((r) => r.included)
                                .length;
                            final allCompIncluded = incCount == compRows.length;
                            return FilterChip(
                              key: ValueKey('sales_bill_company_tick_$comp'),
                              label: Text(
                                '$comp ($incCount/${compRows.length})',
                                style: const TextStyle(fontSize: 11),
                              ),
                              selected: allCompIncluded,
                              showCheckmark: true,
                              visualDensity: VisualDensity.compact,
                              onSelected: (checked) => setState(() {
                                for (final r in compRows) {
                                  r.included = checked;
                                }
                              }),
                            );
                          },
                        ),
                      if (activeRows.length < _rows.length)
                        ChoiceChip(
                          label: Text(
                            _onlyShowIncludedInGrid
                                ? 'Show Excluded (${_rows.length - activeRows.length})'
                                : 'Only Ticked Visible',
                            style: const TextStyle(fontSize: 10.5),
                          ),
                          selected: !_onlyShowIncludedInGrid,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) => setState(
                            () => _onlyShowIncludedInGrid =
                                !_onlyShowIncludedInGrid,
                          ),
                        ),
                    ],
                  ),
                ),

              // Invoice Lines Grid
              gridSlot(
                displayedRows.isEmpty
                    ? Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.add_shopping_cart_rounded,
                                size: 32,
                                color: Color(0xFF94A3B8),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _rows.isEmpty
                                    ? 'No items added'
                                    : 'No ticked products selected for this bill',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                _rows.isEmpty
                                    ? 'Search SKU above or click + Add'
                                    : 'Tick a company box above to include its products',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : LayoutBuilder(
                        builder: (context, tableBox) {
                          final itemColWidth = math
                              .max(360.0, tableBox.maxWidth - 690.0)
                              .clamp(360.0, 560.0);
                          return SingleChildScrollView(
                            padding: const EdgeInsets.all(6),
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: DataTable(
                                headingRowHeight: 28,
                                dataRowMinHeight: 42,
                                dataRowMaxHeight: 96,
                                columnSpacing: 8,
                                horizontalMargin: 6,
                            border: TableBorder.all(
                              color: const Color(0xFFCBD5E1),
                              width: 0.7,
                            ),
                            headingRowColor: WidgetStateProperty.all(
                              TallyPalette.listPanelBg,
                            ),
                            columns: const [
                              DataColumn(
                                label: Text(
                                  'Use',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              DataColumn(
                                label: Text(
                                  '#',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              DataColumn(
                                label: Text(
                                  'Name of Item / Particulars',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              DataColumn(
                                label: Text(
                                  'Live Stk',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              DataColumn(
                                label: Text(
                                  'CS',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              DataColumn(
                                label: Text(
                                  'UT',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              DataColumn(
                                label: Text(
                                  'Tot UT',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              DataColumn(
                                label: Text(
                                  'Rate ₹',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              DataColumn(
                                label: Text(
                                  'per',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              DataColumn(
                                label: Text(
                                  'Disc%',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              DataColumn(
                                label: Text(
                                  'GST%',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              DataColumn(
                                label: Text(
                                  'Amount ₹',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              DataColumn(
                                label: Text('', style: TextStyle(fontSize: 11),),
                              ),
                            ],
                            rows: List.generate(displayedRows.length, (i) {
                              final r = displayedRows[i];
                              final origIdx = _rows.indexOf(r);
                              final prevRow = i > 0
                                  ? displayedRows[i - 1]
                                  : null;
                              final nextRow = i + 1 < displayedRows.length
                                  ? displayedRows[i + 1]
                                  : null;
                              void deleteThisRow() {
                                setState(() {
                                  if (r.isAutoChild &&
                                      r.comboParentRowKey != null) {
                                    _dismissedComboChildKeys.add(
                                      '${r.comboParentRowKey}::${r.itemKey}',
                                    );
                                  } else if (!r.isAutoChild) {
                                    final parentK = r.parentRowKey;
                                    final orphanChildren = _rows
                                        .where(
                                          (c) =>
                                              c.isAutoChild &&
                                              c.comboParentRowKey == parentK,
                                        )
                                        .toList();
                                    for (final c in orphanChildren) {
                                      c.dispose();
                                      _rows.remove(c);
                                    }
                                    _dismissedComboChildKeys.removeWhere(
                                      (k) => k.startsWith('$parentK::'),
                                    );
                                  }
                                  r.dispose();
                                  _rows.remove(r);
                                });
                                if (_rows.isEmpty) {
                                  _focusAndSelect(_itemSearchFocus);
                                } else {
                                  final nextIdx = i.clamp(0, _rows.length - 1,);
                                  _focusAndSelect(
                                    _rows[nextIdx].csFocus,
                                    _rows[nextIdx].csCtrl,
                                  );
                                }
                              }

                              final prod = OrderCatalogService.findProductById(
                                r.productId,
                              );
                              final rowBatches =
                                  prod?.batchesForVariant(r.variantLabel) ??
                                  const <ProductBatch>[];
                              final stk = _effectiveAvailableStockFor(
                                productId: r.productId,
                                variantLabel: r.variantLabel,
                                batchId: r.batchId,
                                batchNo: r.batchNo,
                                itemKey: r.itemKey,
                              );
                              final combinedUsed = r.included
                                  ? _allocatedStockUnitsInRows(r.itemKey)
                                  : r.stockUnits;
                              final isOver = combinedUsed > stk;
                              return DataRow(
                                cells: [
                                  DataCell(
                                    Checkbox(
                                      key: ValueKey(
                                        'sales_row_include_checkbox_$origIdx',
                                      ),
                                      value: r.included,
                                      visualDensity: VisualDensity.compact,
                                      onChanged: (v) => setState(() {
                                        r.included = v ?? true;
                                        _syncComboChildrenForParent(r);
                                      }),
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      '${i + 1}',
                                      style: const TextStyle(fontSize: 11.5,),
                                    ),
                                  ),
                                  DataCell(
                                    InkWell(
                                      key: ValueKey(
                                        'sales_row_item_tap_$origIdx',
                                      ),
                                      onTap: () => _changeOrEditRowProduct(r),
                                      child: SizedBox(
                                        width: itemColWidth,
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              r.displayName,
                                              maxLines: 2,
                                              softWrap: true,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                                fontSize: 12,
                                              ),
                                            ),
                                            Text(
                                              r.isAutoChild
                                                  ? '${r.company} • ${r.unitsPerCase} UT/CS (Tap edit)'
                                                  : '${r.company} • ${r.unitsPerCase} UT/CS (Tap change / edit)',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 10,
                                                color: AppTheme.textSecondary,
                                              ),
                                            ),
                                            if (r.isAutoChild)
                                              Text(
                                                'AUTO CHILD${r.comboParentLabel != null ? " (w/ ${r.comboParentLabel})" : ""}${r.isComboFree ? " • FREE" : ""}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w800,
                                                  color: r.isComboFree
                                                      ? const Color(0xFF15803D,)
                                                      : const Color(0xFF1D4ED8,),
                                                ),
                                              )
                                            else if (r.freeUnits > 0)
                                              Text(
                                                r.isSameItemFree
                                                    ? '${r.freeUnits} FREE • Scheme ${r.schemeOffer}'
                                                    : '${r.freeUnits} FREE (${r.freeProductName ?? "Gift"}) • Scheme ${r.schemeOffer}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w700,
                                                  color:
                                                      AppTheme.balanceDueColor,
                                                ),
                                              ),
                                            if (rowBatches.isNotEmpty)
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                  top: 2,
                                                ),
                                                child: Container(
                                                  height: 22,
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 5,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: const Color(
                                                      0xFFEEF2FF,
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          5,
                                                        ),
                                                    border: Border.all(
                                                      color: const Color(
                                                        0xFFC7D2FE,
                                                      ),
                                                    ),
                                                  ),
                                                  child: DropdownButtonHideUnderline(
                                                    child: DropdownButton<String>(
                                                      key: ValueKey(
                                                        'sales_row_batch_$origIdx',
                                                      ),
                                                      value:
                                                          rowBatches.any(
                                                            (b) =>
                                                                b.id ==
                                                                r.batchId,
                                                          )
                                                          ? r.batchId
                                                          : rowBatches.first.id,
                                                      isExpanded: true,
                                                      isDense: true,
                                                      style: const TextStyle(
                                                        fontSize: 10,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        color: Color(
                                                          0xFF3730A3,
                                                        ),
                                                      ),
                                                      items: rowBatches
                                                          .map(
                                                            (
                                                              b,
                                                            ) => DropdownMenuItem(
                                                              value: b.id,
                                                              child: Text(
                                                                '${b.batchNo} • ₹${b.effectiveRate.toStringAsFixed(2)} (${b.formattedStock} UT)',
                                                                maxLines: 1,
                                                                overflow:
                                                                    TextOverflow
                                                                        .ellipsis,
                                                                style:
                                                                    const TextStyle(
                                                                      fontSize:
                                                                          10,
                                                                    ),
                                                              ),
                                                            ),
                                                          )
                                                          .toList(),
                                                      onChanged: (bid) {
                                                        if (bid == null) return;
                                                        final picked =
                                                            rowBatches
                                                                .where(
                                                                  (b) =>
                                                                      b.id ==
                                                                      bid,
                                                                )
                                                                .firstOrNull;
                                                        if (picked == null)
                                                          return;
                                                        setState(() {
                                                          r.batchId = picked.id;
                                                          r.batchNo =
                                                              picked.batchNo;
                                                          if (picked.mrp > 0)
                                                            r.mrp = picked.mrp;
                                                          if (picked
                                                                  .gstPercent >
                                                              0) {
                                                            r.gstPercent =
                                                                picked
                                                                    .gstPercent;
                                                          }
                                                          final baseSale =
                                                              picked.saleRate >
                                                                  0
                                                              ? picked.saleRate
                                                              : picked
                                                                    .purchaseRate;
                                                          if (baseSale > 0) {
                                                            final nextRate =
                                                                _rateIncludesGst &&
                                                                    r.gstPercent >
                                                                        0
                                                                ? baseSale *
                                                                      (1 +
                                                                          r.gstPercent /
                                                                              100.0)
                                                                : baseSale;
                                                            r
                                                                .rateCtrl
                                                                .text = RatePrecision.format(
                                                              nextRate,
                                                            );
                                                          }
                                                        });
                                                      },
                                                    ),
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  DataCell(
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: stk <= 0
                                            ? const Color(0xFFFEE2E2)
                                            : isOver
                                            ? const Color(0xFFFEF3C7)
                                            : const Color(0xFFDCFCE7),
                                        borderRadius: BorderRadius.circular(5,),
                                      ),
                                      child: Text(
                                        '${stk.toInt()} UT',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                          color: stk <= 0
                                              ? AppTheme.balanceDueColor
                                              : isOver
                                              ? const Color(0xFFB45309)
                                              : const Color(0xFF15803D),
                                        ),
                                      ),
                                    ),
                                  ),
                                  DataCell(
                                    TallyGridNumField(
                                      controller: r.csCtrl,
                                      width: 48,
                                      focusNode: r.csFocus,
                                      onChanged: () => setState(() {
                                        _refreshAutoSchemeForRow(r);
                                        _syncComboChildrenForParent(r);
                                      }),
                                      onFocusGained: () =>
                                          _setSideContext('items'),
                                      onAdvance: () =>
                                          _focusAndSelect(r.utFocus, r.utCtrl,),
                                      onPrevious: () =>
                                          _focusAndSelect(_itemSearchFocus),
                                      onMoveUp: prevRow != null
                                          ? () => _focusAndSelect(
                                              prevRow.csFocus,
                                              prevRow.csCtrl,
                                            )
                                          : () => _focusAndSelect(
                                              _itemSearchFocus,
                                            ),
                                      onMoveDown: nextRow != null
                                          ? () => _focusAndSelect(
                                              nextRow.csFocus,
                                              nextRow.csCtrl,
                                            )
                                          : () => _focusAndSelect(
                                              _itemSearchFocus,
                                            ),
                                      onDeleteRow: deleteThisRow,
                                    ),
                                  ),
                                  DataCell(
                                    TallyGridNumField(
                                      controller: r.utCtrl,
                                      width: 48,
                                      focusNode: r.utFocus,
                                      onChanged: () => setState(() {
                                        _refreshAutoSchemeForRow(r);
                                        _syncComboChildrenForParent(r);
                                      }),
                                      onFocusGained: () =>
                                          _setSideContext('items'),
                                      onAdvance: () => _focusAndSelect(
                                        r.rateFocus,
                                        r.rateCtrl,
                                      ),
                                      onPrevious: () =>
                                          _focusAndSelect(r.csFocus, r.csCtrl,),
                                      onMoveUp: prevRow != null
                                          ? () => _focusAndSelect(
                                              prevRow.utFocus,
                                              prevRow.utCtrl,
                                            )
                                          : null,
                                      onMoveDown: nextRow != null
                                          ? () => _focusAndSelect(
                                              nextRow.utFocus,
                                              nextRow.utCtrl,
                                            )
                                          : () => _focusAndSelect(
                                              _itemSearchFocus,
                                            ),
                                      onDeleteRow: deleteThisRow,
                                    ),
                                  ),
                                  DataCell(
                                    Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: [
                                        Text(
                                          '${r.totalUnits}',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 12,
                                            color: isOver
                                                ? AppTheme.chequeColor
                                                : AppTheme.textPrimary,
                                          ),
                                        ),
                                        if (r.isComboFree && r.totalUnits > 0)
                                          const Text(
                                            'FREE',
                                            style: TextStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w900,
                                              color: Color(0xFF15803D),
                                            ),
                                          )
                                        else if (r.freeUnits > 0)
                                          Text(
                                            '+${r.freeUnits} FREE',
                                            style: const TextStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w900,
                                              color: Color(0xFF15803D),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  DataCell(
                                    TallyGridNumField(
                                      key: ValueKey(
                                        _rows.indexWhere(
                                                  (x) => x.itemKey == r.itemKey,
                                                ) ==
                                                origIdx
                                            ? 'sales_item_rate_${r.itemKey}'
                                            : 'sales_item_rate_${r.itemKey}#$origIdx',
                                      ),
                                      controller: r.rateCtrl,
                                      width: 64,
                                      decimal: true,
                                      warnZero: r.rate <= 0,
                                      focusNode: r.rateFocus,
                                      onChanged: () => setState(() {}),
                                      onFocusGained: () =>
                                          _setSideContext('items'),
                                      onAdvance: () => _focusAndSelect(
                                        r.discFocus,
                                        r.discCtrl,
                                      ),
                                      onPrevious: () =>
                                          _focusAndSelect(r.utFocus, r.utCtrl,),
                                      onMoveUp: prevRow != null
                                          ? () => _focusAndSelect(
                                              prevRow.rateFocus,
                                              prevRow.rateCtrl,
                                            )
                                          : null,
                                      onMoveDown: nextRow != null
                                          ? () => _focusAndSelect(
                                              nextRow.rateFocus,
                                              nextRow.rateCtrl,
                                            )
                                          : () => _focusAndSelect(
                                              _itemSearchFocus,
                                            ),
                                      onDeleteRow: deleteThisRow,
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      r.unit.toUpperCase(),
                                      style: const TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF475569),
                                      ),
                                    ),
                                  ),
                                  DataCell(
                                    TallyGridNumField(
                                      controller: r.discCtrl,
                                      width: 48,
                                      decimal: true,
                                      focusNode: r.discFocus,
                                      nextAction: TextInputAction.done,
                                      onChanged: () => setState(() {
                                        r.userOverrodeDisc = true;
                                      }),
                                      onFocusGained: () =>
                                          _setSideContext('items'),
                                      onAdvance: () =>
                                          _focusAndSelect(_itemSearchFocus),
                                      onPrevious: () => _focusAndSelect(
                                        r.rateFocus,
                                        r.rateCtrl,
                                      ),
                                      onMoveUp: prevRow != null
                                          ? () => _focusAndSelect(
                                              prevRow.discFocus,
                                              prevRow.discCtrl,
                                            )
                                          : null,
                                      onMoveDown: nextRow != null
                                          ? () => _focusAndSelect(
                                              nextRow.discFocus,
                                              nextRow.discCtrl,
                                            )
                                          : () => _focusAndSelect(
                                              _itemSearchFocus,
                                            ),
                                      onDeleteRow: deleteThisRow,
                                    ),
                                  ),
                                  DataCell(
                                    Builder(
                                      builder: (_) {
                                        final gstItems = (<double>{
                                          0.0,
                                          5.0,
                                          12.0,
                                          18.0,
                                          28.0,
                                          if (r.gstPercent >= 0) r.gstPercent,
                                        }.toList()..sort());
                                        return TallyGridDropdownField<double>(
                                          focusNode: r.gstFocus,
                                          value: r.gstPercent,
                                          items: gstItems,
                                          itemLabel: (g) => g % 1 == 0
                                              ? '${g.toInt()}%'
                                              : '${g.toStringAsFixed(1)}%',
                                          width: 54,
                                          onChanged: (g) =>
                                              setState(() => r.gstPercent = g,),
                                          onPrevious: () => _focusAndSelect(
                                            r.discFocus,
                                            r.discCtrl,
                                          ),
                                          onAdvance: () =>
                                              _focusAndSelect(_itemSearchFocus,),
                                        );
                                      },
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      CurrencyFormatter.format(
                                        r.lineTotalFor(_rateIncludesGst),
                                      ),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                  DataCell(
                                    IconButton(
                                      icon: const Icon(
                                        Icons.delete_outline,
                                        color: AppTheme.balanceDueColor,
                                        size: 17,
                                      ),
                                      onPressed: deleteThisRow,
                                    ),
                                  ),
                                ],
                              );
                            }),
                          ),
                        ),
                      );
                        },
                      ),
              ),

              // Narration Strip (Classic Voucher Bottom Field)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: const BoxDecoration(
                  color: Color(0xFFFAFAFC),
                  border: Border(top: BorderSide(color: Color(0xFFCBD5E1))),
                ),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 64,
                      child: Text(
                        'Narration :',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF334155),
                        ),
                      ),
                    ),
                    Expanded(
                      child: SizedBox(
                        height: 24,
                        child: TallyHeaderTextField(
                          fieldKey: const ValueKey('sales_narration_field'),
                          controller: _notesCtrl,
                          focusNode: _notesFocus,
                          sharpAccountingStyle: true,
                          style: const TextStyle(fontSize: 11.5),
                          onAdvanceFocus: _promptAcceptVoucher,
                          onPreviousFocus: () =>
                              _focusAndSelect(_itemSearchFocus),
                          decoration: const InputDecoration(
                            isDense: true,
                            hintText:
                                'Optional voucher remarks / driver note (Enter = Accept)...',
                            hintStyle: TextStyle(
                              fontSize: 10.5,
                              color: Color(0xFF94A3B8),
                            ),
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 4,
                            ),
                            filled: true,
                            fillColor: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Invoice Ledger Summary Footer & INR Words
              TallyLedgerSummaryFooter(
                isSales: true,
                subtotal: subtotal,
                totalGst: totalGst,
                roundOff: roundedGrand - exactTotal,
                grandTotal: roundedGrand,
                totalCases: activeRows.fold<int>(0, (s, r) => s + r.cases),
                totalLooseUnits: activeRows.fold<int>(0, (s, r) => s + r.units),
                totalUnits: activeRows.fold<int>(
                  0,
                  (s, r) => s + (r.isComboFree ? 0 : r.totalUnits),
                ),
                totalFreeUnits: activeRows.fold<int>(
                  0,
                  (s, r) => s + r.freeUnits + (r.isComboFree ? r.totalUnits : 0),
                ),
                leadingActions: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('sales_builder_preview_btn'),
                      onPressed: activeRows.isEmpty
                          ? null
                          : _previewCurrentBill,
                      icon: const Icon(Icons.visibility_outlined, size: 14),
                      label: const Text(
                        'Preview',
                        style: TextStyle(fontSize: 11),
                      ),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    if (widget.existingBill == null &&
                        widget.sourceOrder == null)
                      TextButton(
                        key: const ValueKey('reserve_blank_invoice'),
                        onPressed: _saving ? null : _reserveBlankInvoice,
                        child: const Text(
                          'Blank invoice',
                          style: TextStyle(fontSize: 11),),
                    ),
                    Checkbox(
                      value: _autoPrintPdf,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onChanged: (v) =>
                          setState(() => _autoPrintPdf = v ?? false),
                    ),
                    const Text(
                      'Auto Print',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                primaryAction: FilledButton.icon(
                  key: const ValueKey('save_sales_bill_button'),
                  onPressed: _saving ? null : _saveBill,
                  icon: _saving
                      ? const SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.check_circle_outline, size: 16),
                  label: Text(widget.existingBill != null ? 'Update' : 'Save'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                  ),
                ),
              ),
            ],
          );

          return isCompactHeight
              ? SingleChildScrollView(child: sheetColumn)
              : sheetColumn;
        },
      ),
    );
  }

  List<ShopModel> _searchBillingCustomers(
    CollectionProvider provider,
    List<ShopModel> candidates,
    String rawQuery,
  ) {
    final query = MarathiSearchHelper.prepareQuery(rawQuery);
    if (query.isEmpty) return candidates.take(60).toList();

    final scored = <({ShopModel shop, int rank, String label})>[];
    for (final s in candidates) {
      final rank = query.rankFields([s.name, provider.englishNameOverrideFor(s.name),
          provider.ledgerAliasForShop(s), s.mobileNumber]) ??
          (query.matchesFields([s.name, s.routeName, s.address, s.mobileNumber,
              provider.englishNameOverrideFor(s.name), provider.ledgerAliasForShop(s)]) ? 3 : null);
      if (rank != null) {
        scored.add((shop: s, rank: rank,
            label: provider.formatBillingDisplay(s.name).toLowerCase()));
      }
    }

    scored.sort((a, b) {
      final r = a.rank.compareTo(b.rank);
      if (r != 0) return r;
      return a.label.compareTo(b.label);
    });
    return scored.take(60).map((e) => e.shop).toList();
  }

  InputDecoration _fieldDecoration(String label) => InputDecoration(
    labelText: label,
    labelStyle: const TextStyle(fontSize: 10.5),
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
    filled: true,
    fillColor: Colors.white,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(2)),
  );
}

class _SalesDraftRow {
  static int _nextUid = 0;
  final String rowUid;
  final String productId;
  final String productName;
  final String? variantLabel;
  final String company;
  final String category;
  final String subcategory;
  final String packing;
  final String unit;
  final int unitsPerCase;
  double mrp;
  final String hsnCode;
  double gstPercent;
  String? batchId;
  String? batchNo;
  String schemeOffer;
  String? freeProductId;
  String? freeVariantLabel;
  String? freeProductName;
  bool isAutoChild;
  String? comboParentRowKey;
  String? comboParentLabel;
  bool isComboFree;
  bool included = true;
  bool userOverrodeDisc = false;
  final double originalTaxableRate;

  final TextEditingController csCtrl;
  final TextEditingController utCtrl;
  final TextEditingController rateCtrl;
  final TextEditingController discCtrl;
  final FocusNode csFocus = FocusNode();
  final FocusNode utFocus = FocusNode();
  final FocusNode rateFocus = FocusNode();
  final FocusNode discFocus = FocusNode();
  final FocusNode gstFocus = FocusNode();

  _SalesDraftRow({
    required this.productId,
    required this.productName,
    this.variantLabel,
    required this.company,
    required this.category,
    required this.subcategory,
    required this.packing,
    required this.unit,
    required this.unitsPerCase,
    required int cases,
    required int units,
    required this.mrp,
    required double rate,
    double? originalTaxableRate,
    required this.gstPercent,
    double discountPercent = 0.0,
    this.hsnCode = '',
    this.batchId,
    this.batchNo,
    this.schemeOffer = '',
    this.freeProductId,
    this.freeVariantLabel,
    this.freeProductName,
    this.isAutoChild = false,
    this.comboParentRowKey,
    this.comboParentLabel,
    this.isComboFree = false,
  }) : rowUid = 'srow_${++_nextUid}',
       originalTaxableRate = originalTaxableRate ?? rate,
       csCtrl = TextEditingController(text: '$cases'),
       utCtrl = TextEditingController(text: '$units'),
       rateCtrl = TextEditingController(
         text: rate > 0 ? RatePrecision.format(rate) : '0',
       ),
       discCtrl = TextEditingController(
         text: discountPercent > 0 ? formatEditableDisc(discountPercent) : '0',
       );

  static String formatEditableDisc(double pct) {
    final rounded2 = (pct * 100).round() / 100.0;
    if ((rounded2 - rounded2.roundToDouble()).abs() < 0.005) {
      return '${rounded2.round()}';
    }
    return double.parse(rounded2.toStringAsFixed(2)).toString();
  }

  factory _SalesDraftRow.fromLineItem(
    ErpBillLineItem it, {
    bool applyCatalogSchemeWhenMissing = true,
    bool isAutoChild = false,
    String? comboParentRowKey,
    String? comboParentLabel,
    bool? isComboFree,
  }) {
    final comboFree = isComboFree ?? it.isSchemeFree;
    final product = OrderCatalogService.findProductById(it.productId);
    final resolvedCatalog = product?.resolveVariant(
      product.variantByLabel(it.variantLabel),
    );
    final productScheme =
        (comboFree || !applyCatalogSchemeWhenMissing || resolvedCatalog == null)
        ? ''
        : resolvedCatalog.scheme;
    final hasExplicitScheme = it.schemeOffer.isNotEmpty;
    final useCatalogFree =
        !comboFree &&
        applyCatalogSchemeWhenMissing &&
        !hasExplicitScheme &&
        resolvedCatalog != null;
    return _SalesDraftRow(
      productId: it.productId,
      productName: it.productName,
      variantLabel: it.variantLabel,
      company: it.company,
      category: it.category,
      subcategory: it.subcategory,
      packing: it.packing,
      unit: it.unit,
      unitsPerCase: it.unitsPerCase,
      cases: it.cases,
      units: it.units,
      mrp: it.mrp,
      rate: comboFree ? 0.0 : it.rate,
      gstPercent: comboFree ? 0.0 : it.gstPercent,
      discountPercent: comboFree ? 0.0 : it.discountPercent,
      hsnCode: it.hsnCode,
      batchId: it.batchId,
      batchNo: it.batchNo,
      schemeOffer: hasExplicitScheme ? it.schemeOffer : productScheme,
      freeProductId: hasExplicitScheme
          ? it.freeProductId
          : (useCatalogFree ? resolvedCatalog.freeProductId : null),
      freeVariantLabel: hasExplicitScheme
          ? it.freeVariantLabel
          : (useCatalogFree ? resolvedCatalog.freeVariantLabel : null),
      freeProductName: hasExplicitScheme
          ? it.freeProductName
          : (useCatalogFree ? resolvedCatalog.freeProductName : null),
      isAutoChild: isAutoChild,
      comboParentRowKey: comboParentRowKey,
      comboParentLabel: comboParentLabel,
      isComboFree: comboFree,
    );
  }

  String get itemKey => OrderItem.cartKeyFor(productId, variantLabel, batchNo);
  String get parentRowKey => '$itemKey::$rowUid';
  String get displayName => ErpBillLineItem.formatTallyStockItemName(
    productId: productId,
    productName: productName,
    variantLabel: variantLabel,
    packing: packing,
    mrp: mrp,
    unitsPerCase: unitsPerCase,
  );

  int get cases => int.tryParse(csCtrl.text.trim()) ?? 0;
  int get units => int.tryParse(utCtrl.text.trim()) ?? 0;
  int get totalUnits => (cases * (unitsPerCase > 0 ? unitsPerCase : 1)) + units;
  int get freeUnits => isComboFree
      ? 0
      : FreeQuantityScheme.freeUnitsFor(schemeOffer, totalUnits);
  bool get isSameItemFree => !FreeQuantityScheme.isCrossProductScheme(
    paidProductId: productId,
    paidVariantLabel: variantLabel,
    freeProductId: freeProductId,
    freeVariantLabel: freeVariantLabel,
  );
  int get stockUnits => isSameItemFree ? (totalUnits + freeUnits) : totalUnits;
  double get rate => double.tryParse(rateCtrl.text.trim()) ?? 0.0;
  double get disc =>
      (double.tryParse(discCtrl.text.trim()) ?? 0.0).clamp(0.0, 100.0);

  double taxableUnitRate(bool rateIncludesGst) {
    if (rateIncludesGst && gstPercent > 0) {
      return RatePrecision.round(rate / (1.0 + (gstPercent / 100.0)));
    }
    return rate;
  }

  double taxableAmountFor(bool rateIncludesGst) =>
      (totalUnits * taxableUnitRate(rateIncludesGst)) * (1 - disc / 100.0);

  double gstAmountFor(bool rateIncludesGst) =>
      taxableAmountFor(rateIncludesGst) * (gstPercent / 100.0);

  double lineTotalFor(bool rateIncludesGst) =>
      taxableAmountFor(rateIncludesGst) + gstAmountFor(rateIncludesGst);

  double get taxableAmount => taxableAmountFor(false);
  double get gstAmount => gstAmountFor(false);
  double get lineTotal => lineTotalFor(false);

  ErpBillLineItem toLineItem({bool rateIncludesGst = false}) => ErpBillLineItem(
    productId: productId,
    productName: productName,
    variantLabel: variantLabel,
    company: company,
    category: category,
    subcategory: subcategory,
    packing: packing,
    unit: unit,
    unitsPerCase: unitsPerCase,
    cases: cases,
    units: units,
    mrp: mrp,
    rate: isComboFree ? 0.0 : taxableUnitRate(rateIncludesGst),
    discountPercent: isComboFree ? 0.0 : disc,
    gstPercent: isComboFree ? 0.0 : gstPercent,
    hsnCode: hsnCode,
    batchId: batchId,
    batchNo: batchNo,
    schemeOffer: isComboFree ? 'COMBO FREE' : schemeOffer,
    freeProductId: isComboFree ? null : freeProductId,
    freeVariantLabel: isComboFree ? null : freeVariantLabel,
    freeProductName: isComboFree ? null : freeProductName,
    isSchemeFree: isComboFree,
  );

  void dispose() {
    csCtrl.dispose();
    utCtrl.dispose();
    rateCtrl.dispose();
    discCtrl.dispose();
    csFocus.dispose();
    utFocus.dispose();
    rateFocus.dispose();
    discFocus.dispose();
    gstFocus.dispose();
  }
}
