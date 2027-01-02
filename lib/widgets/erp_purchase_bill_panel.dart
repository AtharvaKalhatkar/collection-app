import '../services/purchase_price_guard.dart';
import 'purchase_price_alerts.dart';
import 'purchase_product_options_dialog.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../services/purchase_item_mapping_store.dart';
import '../services/sales_invoice_pdf_service.dart';
import '../services/tally_integration_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/rate_precision.dart';
import '../utils/theme.dart';
import 'add_party_dialog.dart';
import 'add_product_dialog.dart';
import 'erp_purchase_ai_scan_panel.dart';
import 'tally_creation_chrome.dart';
import 'tally_ledger_match_dialog.dart';
import 'tally_transfer_badge.dart';
import 'tally_voucher_widgets.dart';

enum _PurchaseMode { manual, importExcel, aiScan, register }

class ErpPurchaseBillPanel extends StatefulWidget {
  final ValueNotifier<PurchaseBillModel?>? editBillNotifier;
  final ValueNotifier<int>? focusTriggerNotifier;
  final ValueNotifier<String?>? modeTriggerNotifier;
  final ValueNotifier<String>? firmNotifier;
  final bool isExpandedBilling;
  final VoidCallback? onToggleExpandBilling;

  const ErpPurchaseBillPanel({
    super.key,
    this.editBillNotifier,
    this.focusTriggerNotifier,
    this.modeTriggerNotifier,
    this.firmNotifier,
    this.isExpandedBilling = false,
    this.onToggleExpandBilling,
  });

  @override
  State<ErpPurchaseBillPanel> createState() => _ErpPurchaseBillPanelState();
}

class _ErpPurchaseBillPanelState extends State<ErpPurchaseBillPanel>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  _PurchaseMode _mode = _PurchaseMode.manual;

  // Manual entry state
  String _firm = OrderCatalogService.purva;
  final FocusNode _firmFocus = FocusNode();
  final TextEditingController _billNoController = TextEditingController();
  final FocusNode _billNoFocus = FocusNode();
  final TextEditingController _dateController = TextEditingController();
  final FocusNode _dateFocus = FocusNode();
  final FocusNode _ledgerFocus = FocusNode();
  final TextEditingController _supplierController = TextEditingController();
  final FocusNode _supplierFocus = FocusNode();
  final TextEditingController _gstinController = TextEditingController();
  final FocusNode _gstinFocus = FocusNode();
  final FocusNode _itemSearchFocus = FocusNode();
  final FocusNode _notesFocus = FocusNode();
  final TextEditingController _additionalDiscountController =
      TextEditingController(text: '0');
  double get _additionalDiscount {
    final v =
        double.tryParse(
          _additionalDiscountController.text.replaceAll(',', '').trim(),
        ) ??
        0;
    return v.isFinite ? v : 0;
  }

  final TextEditingController _notesController = TextEditingController();
  DateTime?
  _purchaseDate; // Blank by default — operator enters Purchase Invoice Date manually
  final List<_PurchaseDraftRow> _lines = [];
  bool _saving = false;
  bool _acceptDialogOpen = false;
  String _sideContext = 'items';
  String _purchaseLedger = TallyLedgerCatalog.autoLedger;
  PurchaseBillModel? _editingBill;
  final Set<String> _selectedPurchaseRegIds = {};

  // Excel import state
  String _importFirm = OrderCatalogService.purva;
  double _importMarkupPct = 10.0;
  bool _isParsingExcel = false;
  bool _isPostingExcel = false;
  String? _importedFileName;
  PurchaseExcelImportResult? _excelResult;
  final Set<String> _selectedVoucherIds = {};

  // Register filter
  final TextEditingController _registerSearchCtrl = TextEditingController();
  String _registerSearch = '';
  bool _regAllDates = true;
  DateTime _regDate = DateTime.now();
  String _regFirm = 'ALL';
  String? _lastConsumedModeTrigger;

  @override
  void initState() {
    super.initState();
    final initialFirm = widget.firmNotifier?.value;
    if (initialFirm != null) {
      _firm = initialFirm;
      _importFirm = initialFirm;
    }
    // Leave Purchase Inv No blank by default so operator enters supplier's bill number.
    unawaited(PurchaseItemMappingStore.load());
    widget.editBillNotifier?.addListener(_onExternalEditRequested);
    widget.focusTriggerNotifier?.addListener(_onFocusTriggered);
    widget.modeTriggerNotifier?.addListener(_onExternalModeRequested);
    widget.firmNotifier?.addListener(_onExternalFirmChanged);
    final initialPending = widget.editBillNotifier?.value;
    if (initialPending != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _loadPurchaseForEdit(initialPending);
        widget.editBillNotifier?.value = null;
      });
    } else if (widget.modeTriggerNotifier?.value != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onExternalModeRequested();
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _mode == _PurchaseMode.manual) {
          _onFocusTriggered();
        }
      });
    }
  }

  void _onFocusTriggered() {
    if (!mounted) return;
    if (_mode != _PurchaseMode.manual) {
      setState(() => _mode = _PurchaseMode.manual);
    }
    if (_billNoController.text.trim().isEmpty) {
      _focusAndSelect(_billNoFocus, _billNoController);
    } else if (_purchaseDate == null) {
      _focusAndSelect(_dateFocus, _dateController);
    } else {
      _focusAndSelect(_itemSearchFocus);
    }
  }

  void _onExternalModeRequested() {
    final raw = widget.modeTriggerNotifier?.value;
    if (raw == null || !mounted || raw == _lastConsumedModeTrigger) return;
    _lastConsumedModeTrigger = raw;
    final modeId = raw.split('#').first;
    final nextMode = switch (modeId) {
      'register' => _PurchaseMode.register,
      'import' => _PurchaseMode.importExcel,
      'ai' => _PurchaseMode.aiScan,
      _ => _PurchaseMode.manual,
    };
    setState(() => _mode = nextMode);
    if (nextMode == _PurchaseMode.manual) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onFocusTriggered();
      });
    }
  }

  void _onExternalEditRequested() {
    final pending = widget.editBillNotifier?.value;
    if (pending != null && mounted) {
      _loadPurchaseForEdit(pending);
      widget.editBillNotifier?.value = null;
    }
  }

  void _setActiveFirm(String nextFirm, {bool notifyHub = true}) {
    final norm = CollectionProvider.normalizeFirmName(nextFirm);
    final resolvedFirm = norm.isNotEmpty ? norm : nextFirm;
    final previousFirm = _firm;
    var clearStaleSupplier = false;
    final typedSupplier = _supplierController.text.trim().toLowerCase();
    if (_editingBill == null &&
        typedSupplier.isNotEmpty &&
        previousFirm != resolvedFirm) {
      final provider = context.read<CollectionProvider>();
      final existsInNext = provider
          .allKnownPurchasePartiesForFirm(resolvedFirm)
          .any((p) => p.name.trim().toLowerCase() == typedSupplier);
      final existsInPrev = provider
          .allKnownPurchasePartiesForFirm(previousFirm)
          .any((p) => p.name.trim().toLowerCase() == typedSupplier);
      clearStaleSupplier = existsInPrev && !existsInNext;
    }
    if (_firm == resolvedFirm &&
        _importFirm == resolvedFirm &&
        _selectedPurchaseRegIds.isEmpty &&
        !clearStaleSupplier) {
      return;
    }
    setState(() {
      _firm = resolvedFirm;
      _importFirm = resolvedFirm;
      _selectedPurchaseRegIds.clear();
      if (clearStaleSupplier) {
        _supplierController.clear();
        _gstinController.clear();
      }
    });
    if (notifyHub && widget.firmNotifier?.value != resolvedFirm) {
      widget.firmNotifier?.value = resolvedFirm;
    }
  }

  void _onExternalFirmChanged() {
    final nextFirm = widget.firmNotifier?.value;
    if (!mounted || nextFirm == null) return;
    _setActiveFirm(nextFirm, notifyHub: false);
  }

  @override
  void didUpdateWidget(covariant ErpPurchaseBillPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.editBillNotifier != widget.editBillNotifier) {
      oldWidget.editBillNotifier?.removeListener(_onExternalEditRequested);
      widget.editBillNotifier?.addListener(_onExternalEditRequested);
    }
    if (oldWidget.focusTriggerNotifier != widget.focusTriggerNotifier) {
      oldWidget.focusTriggerNotifier?.removeListener(_onFocusTriggered);
      widget.focusTriggerNotifier?.addListener(_onFocusTriggered);
    }
    if (oldWidget.modeTriggerNotifier != widget.modeTriggerNotifier) {
      oldWidget.modeTriggerNotifier?.removeListener(_onExternalModeRequested);
      widget.modeTriggerNotifier?.addListener(_onExternalModeRequested);
    }
    if (oldWidget.firmNotifier != widget.firmNotifier) {
      oldWidget.firmNotifier?.removeListener(_onExternalFirmChanged);
      widget.firmNotifier?.addListener(_onExternalFirmChanged);
      final nextFirm = widget.firmNotifier?.value;
      if (nextFirm != null) {
        _setActiveFirm(nextFirm, notifyHub: false);
      }
    }
  }

  @override
  void dispose() {
    widget.editBillNotifier?.removeListener(_onExternalEditRequested);
    widget.focusTriggerNotifier?.removeListener(_onFocusTriggered);
    widget.modeTriggerNotifier?.removeListener(_onExternalModeRequested);
    widget.firmNotifier?.removeListener(_onExternalFirmChanged);
    _firmFocus.dispose();
    _billNoController.dispose();
    _billNoFocus.dispose();
    _dateController.dispose();
    _dateFocus.dispose();
    _ledgerFocus.dispose();
    _supplierController.dispose();
    _supplierFocus.dispose();
    _gstinController.dispose();
    _gstinFocus.dispose();
    _itemSearchFocus.dispose();
    _notesFocus.dispose();
    _notesController.dispose();
    _additionalDiscountController.dispose();
    _registerSearchCtrl.dispose();
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  void _setSideContext(String ctx) {
    if (_sideContext != ctx && mounted) {
      setState(() => _sideContext = ctx);
    }
  }

  Future<void> _openCreateSupplierDialog() async {
    final res = await AddPartyDialog.show(
      context,
      initialType: PartyCreationType.purchaseSupplier,
      initialFirm: _firm,
      allowTypeSwitch: false,
    );
    if (!mounted) return;
    final created = res?.supplier;
    if (created != null) {
      final createdFirm = CollectionProvider.normalizeFirmName(created.firm);
      if (createdFirm.isNotEmpty && createdFirm != _firm) {
        _setActiveFirm(createdFirm);
      }
      setState(() {
        _supplierController.text = created.name;
        if (created.gstin.isNotEmpty) {
          _gstinController.text = created.gstin;
        }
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
      _addCatalogItemToPurchase(created, null);
    } else {
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusAndSelect(_itemSearchFocus);
      });
    }
  }

  Future<void> _openAltSStockListDialog() async {
    final picked = await TallyStockListDialog.show(
      context,
      preferredFirm: _firm,
      isSales: false,
    );
    if (!mounted) return;
    if (picked != null) {
      _addCatalogItemToPurchase(picked.product, picked.variant);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusAndSelect(_itemSearchFocus);
      });
    }
  }

  TallySelectionListSpec? _buildPurchaseSelectionSpec(
    List<PurchasePartyModel> knownSuppliers,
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
            _setActiveFirm(val);
            _focusAndSelect(_billNoFocus, _billNoController);
          },
        );
      case 'ledger':
        return TallySelectionListSpec(
          title: 'List of Tax Ledgers',
          selectedValue: _purchaseLedger,
          options: [
            for (final l in TallyLedgerCatalog.purchaseLedgers)
              TallySelectionOption(label: l),
          ],
          onSelected: (val) {
            setState(() {
              _purchaseLedger = val;
              final fixedGst = TallyLedgerCatalog.fixedGstForLedger(val);
              if (fixedGst != null) {
                for (final l in _lines) {
                  l.gstPercent = fixedGst;
                }
              }
            });
            _focusAndSelect(_supplierFocus, _supplierController);
          },
        );
      case 'party':
        return TallySelectionListSpec(
          title: 'List of Ledger Accounts',
          selectedValue: _supplierController.text.trim(),
          createLabel: 'Create',
          filterHint: 'Filter supplier...',
          onCreateNew: _openCreateSupplierDialog,
          options: [
            for (final p in knownSuppliers)
              TallySelectionOption(
                label: context.read<CollectionProvider>().formatBillingDisplay(
                  p.name,
                ),
                value: p.name,
                subtitle: p.gstin.isNotEmpty ? p.gstin : p.firm,
              ),
          ],
          onSelected: (name) {
            final hit = knownSuppliers.where((p) => p.name == name).firstOrNull;
            setState(() {
              _supplierController.text = context
                  .read<CollectionProvider>()
                  .formatBillingDisplay(name);
              if (hit != null && hit.gstin.isNotEmpty) {
                _gstinController.text = hit.gstin;
              }
            });
            _focusAndSelect(_gstinFocus, _gstinController);
          },
        );
      case 'items':
      default:
        return null;
    }
  }

  List<TallyFKeyAction> _buildPurchaseFKeyActions(bool isWide) => [
    TallyFKeyAction(
      keyCode: 'F2',
      label: 'Date',
      highlighted: _sideContext == 'date',
      onPressed: () => _focusAndSelect(_dateFocus, _dateController),
    ),
    TallyFKeyAction(
      keyCode: 'F3',
      label: 'Company',
      highlighted: _sideContext == 'firm',
      onPressed: () {
        final nextFirm = _firm == OrderCatalogService.purva
            ? OrderCatalogService.manas
            : OrderCatalogService.purva;
        _setActiveFirm(nextFirm);
      },
    ),
    TallyFKeyAction(
      keyCode: 'F4',
      label: 'Inv No',
      onPressed: () => _focusAndSelect(_billNoFocus, _billNoController),
    ),
    TallyFKeyAction(
      keyCode: 'F5',
      label: 'Supplier',
      highlighted: _sideContext == 'party',
      onPressed: () => _focusAndSelect(_supplierFocus, _supplierController),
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
      keyCode: 'Alt+P',
      label: 'New Party',
      onPressed: _openCreateSupplierDialog,
    ),
    TallyFKeyAction(
      keyCode: 'Alt+I',
      label: 'New Item',
      onPressed: _openCreateStockDialog,
    ),
    TallyFKeyAction(
      keyCode: 'Ctrl+P',
      label: 'Preview',
      enabled: _lines.isNotEmpty,
      onPressed: _previewCurrentPurchaseBill,
    ),
  ];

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

  Future<void> _addCatalogItemToPurchase(
    CatalogProduct p,
    ProductPackVariant? v,
  ) async {
    final resolvedV = v ?? (p.hasVariants ? p.variants.first : null);
    final fixedGst = TallyLedgerCatalog.fixedGstForLedger(_purchaseLedger);
    final alloc = await TallyItemAllocationDialog.show(
      context,
      product: p,
      initialVariant: resolvedV,
      isSales: false,
      fixedLedgerGst: fixedGst,
    );
    if (!mounted) return;
    if (alloc == null) {
      _focusAndSelect(_itemSearchFocus);
      return;
    }

    final finalVar = alloc.variant ?? resolvedV;
    final varRes = p.resolveVariant(finalVar);
    final paidKey = OrderItem.cartKeyFor(p.id, finalVar?.label);
    final existingIdx = _lines.indexWhere(
      (l) => l.itemKey == paidKey && l.purchaseRate > 0.001,
    );

    setState(() {
      if (alloc.cases > 0 || alloc.units > 0) {
        final allocEditedMrp =
            varRes.mrp <= 0 || (alloc.mrp - varRes.mrp).abs() > 0.005;
        final allocEditedSaleRate =
            varRes.rate <= 0 || (alloc.saleRate - varRes.rate).abs() > 0.0001;
        if (existingIdx != -1) {
          final existing = _lines[existingIdx];
          final curCs = int.tryParse(existing.csCtrl.text) ?? 0;
          final curUt = int.tryParse(existing.utCtrl.text) ?? 0;
          existing.csCtrl.text = '${curCs + alloc.cases}';
          existing.utCtrl.text = '${curUt + alloc.units}';
          existing.setPurchaseRate(alloc.rate);
          existing.discCtrl.text = alloc.discountPercent == 0
              ? '0'
              : alloc.discountPercent.toStringAsFixed(2);
          if (allocEditedMrp) {
            existing.mrpCtrl.text = varRes.mrp.toStringAsFixed(2);
            existing.mrpEdited = true;
          }
          if (allocEditedSaleRate) {
            existing.saleRateCtrl.text = RatePrecision.format(varRes.rate);
            existing.saleRateEdited = true;
          }
          existing.gstPercent = alloc.gstPercent;
        } else {
          _lines.add(
            _PurchaseDraftRow(
              productId: p.id,
              productName: p.name,
              variantLabel: finalVar?.label,
              company: p.company,
              category: p.category,
              subcategory: p.subcategory,
              packing: finalVar?.label ?? p.packing,
              unit: varRes.defaultUnit,
              unitsPerCase: varRes.unitsPerCase > 0 ? varRes.unitsPerCase : 24,
              cases: alloc.cases,
              units: alloc.units,
              mrp: varRes.mrp,
              purchaseRate: alloc.rate,
              discountPercent: alloc.discountPercent,
              saleRate: varRes.rate,
              gstPercent: alloc.gstPercent,
              mrpEdited: allocEditedMrp,
              saleRateEdited: allocEditedSaleRate,
            ),
          );
        }
      }
      if (alloc.freeUnits > 0) {
        _lines.add(
          _PurchaseDraftRow(
            productId: p.id,
            productName: p.name,
            variantLabel: finalVar?.label,
            company: p.company,
            category: p.category,
            subcategory: p.subcategory,
            packing: finalVar?.label ?? p.packing,
            unit: varRes.defaultUnit,
            unitsPerCase: varRes.unitsPerCase > 0 ? varRes.unitsPerCase : 24,
            cases: 0,
            units: alloc.freeUnits,
            mrp: varRes.mrp,
            purchaseRate: 0.0,
            discountPercent: 0.0,
            saleRate: varRes.rate,
            gstPercent: alloc.gstPercent,
            batchNo: 'FREE',
          ),
        );
      }
      if (_supplierController.text.trim().isEmpty && p.company.isNotEmpty) {
        _supplierController.text = p.company;
      }
    });
    _focusAndSelect(_itemSearchFocus);
  }

  void _loadPurchaseForEdit(PurchaseBillModel pb) {
    for (final l in _lines) {
      l.dispose();
    }
    _lines.clear();
    for (final it in pb.items) {
      final pricing = OrderCatalogService.getLivePricing(
        it.productId,
        variantLabel: it.variantLabel,
        batchId: it.batchId,
        batchNo: it.batchNo,
      );
      _lines.add(
        _PurchaseDraftRow(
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
          mrp: pricing.mrp > 0 ? pricing.mrp : it.mrp,
          purchaseRate: it.rate,
          discountPercent: it.discountPercent,
          saleRate: pricing.rate,
          gstPercent: it.gstPercent,
          batchId: it.batchId,
          batchNo: it.batchNo,
        ),
      );
    }
    setState(() {
      _editingBill = pb;
      _firm = pb.firm;
      _importFirm = pb.firm;
      _billNoController.text = pb.billNumber;
      _supplierController.text = context
          .read<CollectionProvider>()
          .formatBillingDisplay(pb.supplierName);
      _gstinController.text = pb.supplierGst;
      _notesController.text = pb.notes ?? '';
      _additionalDiscountController.text = pb.additionalDiscount
          .toStringAsFixed(2);
      _purchaseDate = pb.purchaseDate;
      _dateController.text = TallyIntegrationService.formatDisplayDate(
        pb.purchaseDate,
      );
      _mode = _PurchaseMode.manual;
    });
    widget.firmNotifier?.value = pb.firm;
  }

  Future<void> _replacePurchaseProduct(_PurchaseDraftRow row) async {
    final picked = await showDialog<({CatalogProduct product, ProductPackVariant? variant})>(
      context: context,
      builder: (_) => _CatalogSkuPickerDialog(
        rawItemName: row.displayName,
        preferredFirm: _firm,
        strictFirm: true,
      ),
    );
    if (!mounted || picked == null || !_lines.contains(row)) return;
    if (picked.product.id == row.productId && picked.variant?.label == row.variantLabel) return;
    _usePurchaseProduct(row, picked.product, picked.variant);
  }

  void _usePurchaseProduct(_PurchaseDraftRow row, CatalogProduct product, ProductPackVariant? variant) {
    final resolved = product.resolveVariant(variant);
    final pack = resolved.unitsPerCase > 0 ? resolved.unitsPerCase : 1;
    final quantity = row.cases * pack + row.units;
    final recalculatedPurchaseRate =
        quantity > 0 ? row.grossAmount / quantity : row.purchaseRate;
    final replacement = _PurchaseDraftRow(
      productId: product.id,
      productName: product.name,
      variantLabel: variant?.label,
      company: product.company,
      category: product.category,
      subcategory: product.subcategory,
      packing: variant?.label ?? product.packing,
      unit: resolved.defaultUnit,
      unitsPerCase: pack,
      cases: row.cases,
      units: row.units,
      mrp: resolved.mrp,
      // Keep the bill's gross amount, discount and tax; never take the
      // replacement product's catalogue purchase or sale rate as bill cost.
      purchaseRate: recalculatedPurchaseRate,
      discountPercent: row.discountPercent,
      saleRate: resolved.rate,
      gstPercent: row.gstPercent,
    );
    replacement.ratePerCase = row.ratePerCase;
    replacement.setPurchaseRate(recalculatedPurchaseRate);
    setState(() => _lines[_lines.indexOf(row)] = replacement);
    WidgetsBinding.instance.addPostFrameCallback((_) => row.dispose());
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Product changed. Bill quantity, discount and amount kept; purchase rate recalculated for the selected pack.'),
    ));
  }

  Future<void> _purchaseProductAction(_PurchaseDraftRow row, String action) async {
    if (action == 'create') { await _openCreateStockDialog(); return; }
    final product = OrderCatalogService.findProductById(row.productId);
    if (product == null) return;
    if (action == 'visibility') {
      try {
        await context.read<CollectionProvider>().setProductBillingVisibility(product.id, hidden: !product.hiddenFromBilling);
        if (mounted) setState(() {});
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
      return;
    }
    final updated = await showDialog<CatalogProduct>(context: context, builder: (_) => PurchaseProductOptionsDialog(
      product: product, variantLabel: row.variantLabel, newVersion: action == 'new_version',
    ));
    if (!mounted || updated == null || !_lines.contains(row)) return;
    if (action == 'new_version') {
      _usePurchaseProduct(row, updated, null);
    } else {
      // Refresh every occurrence in the draft while keeping its bill values.
      for (final affected in _lines.where((r) => r.productId == product.id).toList()) {
        final variant = updated.variants.where((v) => v.label == affected.variantLabel).firstOrNull;
        _usePurchaseProduct(affected, updated, variant);
      }
    }
  }

  void _cancelPurchaseEdit() {
    for (final l in _lines) {
      l.dispose();
    }
    _lines.clear();
    _editingBill = null;
    _billNoController.clear();
    _supplierController.clear();
    _gstinController.clear();
    _notesController.clear();
    _additionalDiscountController.text = '0';
    _purchaseDate = null;
    _dateController.clear();
    setState(() {});
  }

  DateTime? _effectiveMinPurchaseDate(CollectionProvider provider) {
    final firmMin = provider.minWorkingDateForFirm(_firm);
    if (firmMin == null) return null;
    final editing = _editingBill;
    if (editing != null) {
      final orig = DateTime(
        editing.purchaseDate.year,
        editing.purchaseDate.month,
        editing.purchaseDate.day,
      );
      return orig.isBefore(firmMin) ? orig : firmMin;
    }
    return firmMin;
  }

  DateTime? _resolveEnteredPurchaseDate() {
    final raw = _dateController.text.trim();
    if (raw.isEmpty) return null;
    final parsed = TallyDateParser.parse(raw);
    if (parsed != null) {
      _purchaseDate = parsed;
    }
    return _purchaseDate;
  }

  double get _draftSubtotal =>
      _lines.fold<double>(0.0, (s, l) => s + l.taxableAmount);
  double get _draftGst => _lines.fold<double>(0.0, (s, l) => s + l.gstAmount);
  double get _draftGrandTotal =>
      _draftSubtotal + _draftGst - _additionalDiscount;

  PurchaseBillModel? _buildPurchasePreviewDraft(AuthProvider auth) {
    final resolvedDate = _resolveEnteredPurchaseDate();
    if (resolvedDate == null) return null;
    final validItems = _lines
        .map((l) => l.toLineItem())
        .where((i) => i.totalUnits > 0)
        .toList();
    if (validItems.isEmpty) return null;
    return PurchaseBillModel(
      id: _editingBill?.id ?? 'preview_pb',
      billNumber: _billNoController.text.trim().isEmpty
          ? 'PUR-DRAFT'
          : _billNoController.text.trim(),
      firm: _firm,
      supplierName: _supplierController.text.trim().isEmpty
          ? 'Supplier Purchase'
          : _supplierController.text.trim(),
      supplierGst: _gstinController.text.trim(),
      purchaseDate: resolvedDate,
      items: validItems,
      subtotal: double.parse(_draftSubtotal.toStringAsFixed(2)),
      totalGst: double.parse(_draftGst.toStringAsFixed(2)),
      additionalDiscount: _additionalDiscount,
      grandTotal: double.parse(_draftGrandTotal.toStringAsFixed(2)),
      notes: _notesController.text.trim().isEmpty
          ? null
          : _notesController.text.trim(),
      createdBy: auth.currentUser?.plainName ?? 'Office Staff',
      stockPosted: false,
    );
  }

  Future<void> _previewCurrentPurchaseBill() async {
    if (_resolveEnteredPurchaseDate() == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter Purchase Invoice Date first (e.g. 06-12-2026).'),
        ),
      );
      _focusAndSelect(_dateFocus, _dateController);
      return;
    }
    final auth = context.read<AuthProvider>();
    final draft = _buildPurchasePreviewDraft(auth);
    if (draft == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Add at least 1 item to preview Purchase Voucher.'),
        ),
      );
      return;
    }
    await SalesInvoicePdfService.showPurchaseVoucherPreviewDialog(
      context,
      draft,
    );
  }

  Future<void> _promptAcceptPurchaseVoucher() async {
    if (_saving || _acceptDialogOpen || _lines.isEmpty) return;
    if (_billNoController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter Purchase Inv No before saving.')),
      );
      _focusAndSelect(_billNoFocus, _billNoController);
      return;
    }
    if (_resolveEnteredPurchaseDate() == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Enter Purchase Invoice Date before saving (e.g. 06-12-2026).',
          ),
        ),
      );
      _focusAndSelect(_dateFocus, _dateController);
      return;
    }
    _acceptDialogOpen = true;
    final roundedGrand = _draftGrandTotal.roundToDouble();
    final String? action;
    try {
      action = await TallyAcceptVoucherDialog.show(
        context,
        title: 'Accept Purchase Voucher?',
        message:
            'Purchase #${_billNoController.text.trim()} • ${CurrencyFormatter.format(roundedGrand)} (${_lines.length} items)\nPress Enter to Save & Post Stock now.',
      );
    } finally {
      _acceptDialogOpen = false;
    }
    if (!mounted) return;
    if (action == 'preview') {
      await _previewCurrentPurchaseBill();
      if (mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _focusAndSelect(_itemSearchFocus);
        });
      }
    } else if (action == 'save' || action == 'save_print') {
      await _saveManualPurchaseBill(printAfterSave: action == 'save_print');
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusAndSelect(_itemSearchFocus);
      });
    }
  }

  Future<void> _saveManualPurchaseBill({bool printAfterSave = false}) async {
    final enteredBillNo = _billNoController.text.trim();
    if (enteredBillNo.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter Purchase Inv No first.')),
      );
      _focusAndSelect(_billNoFocus, _billNoController);
      return;
    }
    final resolvedDate = _resolveEnteredPurchaseDate();
    if (resolvedDate == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter Purchase Invoice Date first (e.g. 06-12-2026).'),
        ),
      );
      _focusAndSelect(_dateFocus, _dateController);
      return;
    }
    final provider = context.read<CollectionProvider>();
    final minAllowed = _effectiveMinPurchaseDate(provider);
    final dateOnlyResolved = DateTime(
      resolvedDate.year,
      resolvedDate.month,
      resolvedDate.day,
    );
    if (minAllowed != null && dateOnlyResolved.isBefore(minAllowed)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.balanceDueColor,
          content: Text(
            'Date cannot be earlier than ${TallyIntegrationService.formatDisplayDate(minAllowed)} for $_firm.',
          ),
        ),
      );
      _focusAndSelect(_dateFocus, _dateController);
      return;
    }
    if (_lines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Add at least 1 product from the catalog first.'),
        ),
      );
      return;
    }
    final rawItems = _lines
        .map((l) => l.toLineItem())
        .where((i) => i.totalUnits > 0)
        .toList();
    if (rawItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter Cases or Units (> 0) for items.')),
      );
      return;
    }

    final extra = double.tryParse(
      _additionalDiscountController.text.replaceAll(',', '').trim(),
    );
    if (extra == null ||
        !extra.isFinite ||
        extra < 0 ||
        extra > _draftSubtotal + _draftGst) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Additional discount must be between ₹0 and the bill total.',
          ),
        ),
      );
      return;
    }
    final Map<String, double> saleOverrides = {};
    final Map<String, double> mrpOverrides = {};
    final validItems = rawItems;
    final rateWarnings = PurchasePriceGuard.review(validItems);
    if (rateWarnings.isNotEmpty) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (dlgCtx) => AlertDialog(
          title: const Text('Check purchase prices'),
          content: Text(
            '${rateWarnings.join('\n')}\n\nMRP and sale rates will stay unchanged. Costs exclude GST and bill-level discount. Review these warnings before saving.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dlgCtx, false),
              child: const Text('Back & Fix'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dlgCtx, true),
              child: const Text('Save Anyway'),
            ),
          ],
        ),
      );
      if (proceed != true || !mounted) return;
    }

    setState(() => _saving = true);
    try {
      final provider = context.read<CollectionProvider>();
      final auth = context.read<AuthProvider>();

      final billNo = enteredBillNo;
      final supplier = _supplierController.text.trim().isEmpty
          ? 'Supplier Purchase'
          : _supplierController.text.trim();
      final wasEditing = _editingBill != null;

      final exactSub = double.parse(_draftSubtotal.toStringAsFixed(2));
      final exactGst = double.parse(_draftGst.toStringAsFixed(2));
      final exactGrand = exactSub + exactGst - _additionalDiscount;
      final roundedGrand = exactGrand.roundToDouble();
      final roundOff = double.parse(
        (roundedGrand - exactGrand).toStringAsFixed(2),
      );

      final saved = await provider.savePurchaseBill(
        PurchaseBillModel(
          id: _editingBill?.id ?? 'pb_${const Uuid().v4()}',
          billNumber: billNo,
          firm: _firm,
          supplierName: supplier,
          supplierGst: _gstinController.text.trim(),
          purchaseDate: resolvedDate,
          items: validItems,
          subtotal: exactSub,
          totalGst: exactGst,
          roundOff: roundOff,
          additionalDiscount: _additionalDiscount,
          grandTotal: roundedGrand,
          notes: _notesController.text.trim().isEmpty
              ? null
              : _notesController.text.trim(),
          createdBy:
              _editingBill?.createdBy ??
              auth.currentUser?.plainName ??
              'Office Staff',
          stockPosted: true,
          priceWarnings: {
            ...?_editingBill?.priceWarnings,
            ...rateWarnings,
          }.toList(),
          createdAt: _editingBill?.createdAt,
        ),
        saleRateOverridesByItemKey: saleOverrides,
        mrpOverridesByItemKey: mrpOverrides,
      );
      if (!wasEditing) {
        await provider.lockFirmForwardDateIfNeeded(_firm, saved.purchaseDate);
      }

      for (final l in _lines) {
        l.dispose();
      }
      _lines.clear();
      _editingBill = null;
      _billNoController.clear();
      _supplierController.clear();
      _gstinController.clear();
      _notesController.clear();
      _additionalDiscountController.text = '0';
      _purchaseDate = null;
      _dateController.clear();

      if (mounted) {
        setState(() => _saving = false);
        if (!wasEditing) {
          if (printAfterSave) {
            await SalesInvoicePdfService.printPurchaseVoucher(context, saved);
          }
          if (mounted) _focusAndSelect(_billNoFocus, _billNoController);
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppTheme.success,
              content: Text(
                wasEditing
                    ? 'Purchase ${saved.billNumber} updated (${saved.totalUnits} UT)!'
                    : 'Purchase ${saved.billNumber} saved (${saved.totalUnits} UT)!',
              ),
            ),
          );
          setState(() {
            if (wasEditing) _mode = _PurchaseMode.register;
          });
          if (!wasEditing) {
            _focusAndSelect(_billNoFocus, _billNoController);
          }
        }
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickAndParseExcel() async {
    final createdBy =
        context.read<AuthProvider>().currentUser?.plainName ?? 'Office Staff';
    setState(() => _isParsingExcel = true);
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx', 'xls'],
      );
      if (files.isEmpty) {
        setState(() => _isParsingExcel = false);
        return;
      }

      final file = files.first;
      final bytes = await file.xFile.readAsBytes();
      if (bytes.isEmpty) {
        throw Exception('Uploaded Excel file appears empty.');
      }

      await PurchaseItemMappingStore.load();
      final parsed = TallyIntegrationService.parsePurchaseBillsFromExcel(
        bytes: bytes,
        defaultFirm: _importFirm,
        createdBy: createdBy,
      );

      setState(() {
        _importedFileName = file.name;
        _excelResult = parsed;
        _selectedVoucherIds
          ..clear()
          ..addAll(parsed.bills.map((b) => b.id));
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.balanceDueColor,
            content: Text('Excel read error: $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isParsingExcel = false);
    }
  }

  Future<void> _postSelectedExcelVouchers() async {
    final result = _excelResult;
    if (result == null || !result.success) return;
    final selectedBills = result.bills
        .where((b) => _selectedVoucherIds.contains(b.id))
        .map((b) => b.copyWith(firm: _importFirm))
        .toList();
    if (selectedBills.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select at least 1 Purchase Voucher to post.'),
        ),
      );
      return;
    }

    setState(() => _isPostingExcel = true);
    try {
      final provider = context.read<CollectionProvider>();
      final updatedNewProducts = result.newProducts
          .map((p) => p.copyWith(firm: _importFirm))
          .toList();
      final saved = await provider.importPurchaseVouchersBatch(
        bills: selectedBills,
        newCatalogProducts: updatedNewProducts,
        defaultSaleMarkupPercent: _importMarkupPct,
      );
      final totalUnits = saved.fold<int>(0, (s, b) => s + b.totalUnits);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.success,
            content: Text(
              'Imported ${saved.length} Purchase Vouchers ($totalUnits UT stock in) & ${updatedNewProducts.length} SKUs!',
            ),
          ),
        );
        setState(() {
          _mode = _PurchaseMode.register;
          _excelResult = null;
          _importedFileName = null;
          _selectedVoucherIds.clear();
        });
      }
    } finally {
      if (mounted) setState(() => _isPostingExcel = false);
    }
  }

  Future<({CatalogProduct product, ProductPackVariant? variant})?>
  _pickCatalogSkuDialog(String rawItemName, {String? preferredFirm}) {
    return showDialog<({CatalogProduct product, ProductPackVariant? variant})>(
      context: context,
      builder: (_) => _CatalogSkuPickerDialog(
        rawItemName: rawItemName,
        preferredFirm: preferredFirm ?? _firm,
      ),
    );
  }

  Future<void> _mapManualBillNameToCatalog(String rawBillName) async {
    final picked = await _pickCatalogSkuDialog(
      rawBillName,
      preferredFirm: _firm,
    );
    if (picked == null || !mounted) return;
    await PurchaseItemMappingStore.save(
      rawName: rawBillName,
      firm: _firm,
      product: picked.product,
      variant: picked.variant,
    );
    _addCatalogItemToPurchase(picked.product, picked.variant);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.success,
          content: Text(
            'Saved: "$rawBillName" -> ${picked.product.tallyDisplayName(picked.variant)}',
          ),
        ),
      );
    }
  }

  Future<void> _mapExcelItemToCatalog(String rawExcelName) async {
    final result = _excelResult;
    if (result == null) return;
    final picked = await _pickCatalogSkuDialog(
      rawExcelName,
      preferredFirm: _importFirm,
    );
    if (picked == null || !mounted) return;
    await PurchaseItemMappingStore.save(
      rawName: rawExcelName,
      firm: _importFirm,
      product: picked.product,
      variant: picked.variant,
    );

    final eff = picked.variant != null
        ? picked.product.resolveVariant(picked.variant)
        : picked.product;
    final normTarget = PurchaseItemMappingStore.normalizeName(rawExcelName);
    final updatedBills = <PurchaseBillModel>[];
    final referencedCustomIds = <String>{};

    for (final b in result.bills) {
      final newItems = <ErpBillLineItem>[];
      for (final it in b.items) {
        if (PurchaseItemMappingStore.normalizeName(it.productName) ==
            normTarget) {
          newItems.add(
            ErpBillLineItem(
              productId: picked.product.id,
              productName: picked.product.name,
              variantLabel: picked.variant?.label,
              company: picked.product.company,
              category: picked.product.category,
              subcategory: picked.product.subcategory,
              packing: eff.packing,
              unit: eff.defaultUnit,
              unitsPerCase: eff.unitsPerCase,
              cases: it.cases,
              units: it.units,
              mrp: it.mrp > 0 ? it.mrp : eff.mrp,
              rate: it.rate,
              discountPercent: it.discountPercent,
              gstPercent: it.gstPercent,
            ),
          );
        } else {
          newItems.add(it);
          if (it.productId.startsWith('custom_imp_')) {
            referencedCustomIds.add(it.productId);
          }
        }
      }
      updatedBills.add(b.copyWith(items: newItems));
    }

    final remainingNewProducts = result.newProducts
        .where((p) => referencedCustomIds.contains(p.id))
        .toList();
    setState(() {
      _excelResult = PurchaseExcelImportResult(
        bills: updatedBills,
        newProducts: remainingNewProducts,
        warnings: result.warnings,
        success: result.success,
        message: result.message,
        totalRowsParsed: result.totalRowsParsed,
        matchedExistingSkus: result.matchedExistingSkus + 1,
        newCreatedSkus: remainingNewProducts.length,
        totalUnits: result.totalUnits,
        totalValue: result.totalValue,
      );
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.success,
          content: Text(
            'Mapped "$rawExcelName" -> ${picked.product.tallyDisplayName(picked.variant)} (saved for future imports!)',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final provider = context.watch<CollectionProvider>();

    return CallbackShortcuts(
      bindings: {
        if (_mode != _PurchaseMode.register)
          const SingleActivator(
            LogicalKeyboardKey.escape,
            includeRepeats: false,
          ): () {
            if (!_saving && !_isParsingExcel && !_isPostingExcel) {
              // Returning to the register retains the draft in this State.
              setState(() => _mode = _PurchaseMode.register);
            }
          },
        const SingleActivator(LogicalKeyboardKey.digit1, alt: true): () {
          setState(() => _mode = _PurchaseMode.manual);
          _onFocusTriggered();
        },
        const SingleActivator(LogicalKeyboardKey.digit2, alt: true): () =>
            setState(() => _mode = _PurchaseMode.importExcel),
        const SingleActivator(LogicalKeyboardKey.digit3, alt: true): () =>
            setState(() => _mode = _PurchaseMode.aiScan),
        const SingleActivator(LogicalKeyboardKey.digit4, alt: true): () =>
            setState(() => _mode = _PurchaseMode.register),
      },
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          4,
          widget.isExpandedBilling && _mode == _PurchaseMode.manual ? 2 : 3,
          4,
          3,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!(widget.isExpandedBilling &&
                _mode == _PurchaseMode.manual)) ...[
              Align(
                alignment: Alignment.centerRight,
                child: SegmentedButton<_PurchaseMode>(
                  key: const ValueKey('purchase_mode_selector'),
                  style: ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  segments: [
                    const ButtonSegment(
                      value: _PurchaseMode.manual,
                      icon: Icon(Icons.edit_note_rounded, size: 14),
                      label: Text(
                        'Manual Entry',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                    const ButtonSegment(
                      value: _PurchaseMode.importExcel,
                      icon: Icon(Icons.upload_file_rounded, size: 14),
                      label: Text(
                        'Import Excel',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                    const ButtonSegment(
                      value: _PurchaseMode.aiScan,
                      icon: Icon(Icons.auto_awesome_rounded, size: 14),
                      label: Text(
                        'AI Bill Scan',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                    ButtonSegment(
                      value: _PurchaseMode.register,
                      icon: const Icon(Icons.receipt_long_rounded, size: 14),
                      label: Text(
                        'Register (${widget.firmNotifier != null ? provider.purchaseBills.where((b) => b.firm == widget.firmNotifier!.value).length : provider.purchaseBills.length})',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (s) {
                    setState(() => _mode = s.first);
                    if (s.first == _PurchaseMode.manual) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) _onFocusTriggered();
                      });
                    }
                  },
                ),
              ),
              const SizedBox(height: 3),
            ],

            const PurchasePriceAlerts(),
            // Main Content Area — IndexedStack keeps Manual, Excel & AI Scan drafts alive across mode switches
            Expanded(
              child: IndexedStack(
                index: _mode.index,
                children: [
                  _buildManualPurchaseWorkspace(context),
                  _buildImportExcelWorkspace(context),
                  ErpPurchaseAiScanPanel(
                    defaultFirm: _firm,
                    firmNotifier: widget.firmNotifier,
                    onSavedToRegister: () =>
                        setState(() => _mode = _PurchaseMode.register),
                    onLoadIntoManual:
                        ({
                          required String firm,
                          required String billNumber,
                          DateTime? invoiceDate,
                          required String supplierName,
                          required String supplierGstin,
                          required String purchaseLedger,
                          required double additionalDiscount,
                          required List<ErpBillLineItem> items,
                          required Map<String, double> saleRateOverrides,
                          required Map<String, double> mrpOverrides,
                        }) {
                          for (final l in _lines) {
                            l.dispose();
                          }
                          _lines.clear();
                          for (final it in items) {
                            final pricing = OrderCatalogService.getLivePricing(
                              it.productId,
                              variantLabel: it.variantLabel,
                            );
                            _lines.add(
                              _PurchaseDraftRow(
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
                                mrp:
                                    mrpOverrides[it.itemKey] ??
                                    (pricing.mrp > 0 ? pricing.mrp : it.mrp),
                                purchaseRate: it.rate,
                                discountPercent: it.discountPercent,
                                saleRate:
                                    saleRateOverrides[it.itemKey] ??
                                    pricing.rate,
                                gstPercent: it.gstPercent,
                                mrpEdited: mrpOverrides.containsKey(it.itemKey),
                                saleRateEdited: saleRateOverrides.containsKey(
                                  it.itemKey,
                                ),
                              ),
                            );
                          }
                          setState(() {
                            _editingBill = null;
                            _additionalDiscountController.text =
                                additionalDiscount.toStringAsFixed(2);
                            _firm = firm;
                            _importFirm = firm;
                            if (billNumber.isNotEmpty) {
                              _billNoController.text = billNumber;
                            } else {
                              _billNoController.clear();
                            }
                            _purchaseDate = invoiceDate;
                            _dateController.text = invoiceDate != null
                                ? TallyIntegrationService.formatDisplayDate(
                                    invoiceDate,
                                  )
                                : '';
                            _supplierController.text = supplierName;
                            _gstinController.text = supplierGstin;
                            _purchaseLedger = purchaseLedger;
                            _mode = _PurchaseMode.manual;
                          });
                          widget.firmNotifier?.value = firm;
                          _focusAndSelect(_itemSearchFocus);
                        },
                  ),
                  _buildPurchaseRegister(context, provider),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildManualPurchaseWorkspace(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, alt: true):
            _openAltSStockListDialog,
        const SingleActivator(LogicalKeyboardKey.keyP, alt: true):
            _openCreateSupplierDialog,
        const SingleActivator(LogicalKeyboardKey.keyI, alt: true):
            _openCreateStockDialog,
        const SingleActivator(LogicalKeyboardKey.f11): () {
          final nextFirm = _firm == OrderCatalogService.purva
              ? OrderCatalogService.manas
              : OrderCatalogService.purva;
          _setActiveFirm(nextFirm);
        },
        const SingleActivator(LogicalKeyboardKey.f3): () {
          final nextFirm = _firm == OrderCatalogService.purva
              ? OrderCatalogService.manas
              : OrderCatalogService.purva;
          setState(() {
            _firm = nextFirm;
            _importFirm = nextFirm;
          });
          widget.firmNotifier?.value = nextFirm;
        },
        const SingleActivator(LogicalKeyboardKey.f2): () {
          _focusAndSelect(_dateFocus, _dateController);
        },
        const SingleActivator(LogicalKeyboardKey.f4): () {
          _focusAndSelect(_billNoFocus, _billNoController);
        },
        const SingleActivator(LogicalKeyboardKey.f5): () {
          _focusAndSelect(_supplierFocus, _supplierController);
        },
        const SingleActivator(LogicalKeyboardKey.f6): () {
          _focusAndSelect(_itemSearchFocus);
        },
        const SingleActivator(LogicalKeyboardKey.keyA, control: true): () {
          if (!_saving) {
            if (_lines.isEmpty) {
              _saveManualPurchaseBill();
            } else {
              _promptAcceptPurchaseVoucher();
            }
          }
        },
        const SingleActivator(LogicalKeyboardKey.keyA, alt: true): () {
          if (!_saving) {
            if (_lines.isEmpty) {
              _saveManualPurchaseBill();
            } else {
              _promptAcceptPurchaseVoucher();
            }
          }
        },
        const SingleActivator(LogicalKeyboardKey.keyP, control: true): () {
          if (!_saving) _previewCurrentPurchaseBill();
        },
        const SingleActivator(LogicalKeyboardKey.keyP, meta: true): () {
          if (!_saving) _previewCurrentPurchaseBill();
        },
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {
          if (!_saving) _saveManualPurchaseBill();
        },
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () {
          if (!_saving) _saveManualPurchaseBill();
        },
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () {
          if (!_saving) _saveManualPurchaseBill();
        },
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): () {
          if (!_saving) _saveManualPurchaseBill();
        },
      },
      child: FocusScope(
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 900;
            final showDockedTallyPanels = constraints.maxWidth >= 1020;
            final knownSuppliers = context
                .watch<CollectionProvider>()
                .allKnownPurchasePartiesForFirm(_firm);
            final sideSpec = showDockedTallyPanels
                ? _buildPurchaseSelectionSpec(knownSuppliers)
                : null;
            if (isWide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _buildManualInvoiceSheet(context, isWide: true),
                  ),
                  if (showDockedTallyPanels) ...[
                    if (sideSpec != null)
                      TallySelectionSidePane(
                        width: constraints.maxWidth >= 1360 ? 190 : 168,
                        spec: sideSpec,
                      ),
                    TallyFKeyRailPane(
                      width: constraints.maxWidth >= 1360 ? 94 : 82,
                      sideActions: _buildPurchaseFKeyActions(isWide),
                    ),
                  ],
                ],
              );
            }

            return _buildManualInvoiceSheet(context, isWide: false);
          },
        ),
      ),
    );
  }

  Widget _buildManualInvoiceSheet(BuildContext context, {bool isWide = true}) {
    final knownSuppliers = context
        .watch<CollectionProvider>()
        .allKnownPurchasePartiesForFirm(_firm);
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
              ? SizedBox(height: _lines.isEmpty ? 120 : 190, child: child)
              : Expanded(child: child);

          final sheetColumn = Column(
            mainAxisSize: isCompactHeight ? MainAxisSize.min : MainAxisSize.max,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Accounting F9: PURCHASE Voucher Header Ribbon
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: const BoxDecoration(
                  color: Color(0xFF1D4B8F),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(2)),
                ),
                child: Row(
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
                        _editingBill != null
                            ? 'F9 : PURCHASE EDIT'
                            : 'F9 : PURCHASE',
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
                        _editingBill != null
                            ? 'Editing Purchase #${_editingBill!.billNumber} (Net Stock Adjust)'
                            : 'Purchase Invoice Entry (Manual)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12.5,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Tooltip(
                      message:
                          'Keyboard: Enter/↑↓/←→ navigate cells • F2=Date • F3/F11=Firm • F4=Inv No • F5=Supplier • F6=Item • Alt+D=Delete Row • Empty Enter/Ctrl+S=Accept',
                      child: Icon(
                        Icons.keyboard_outlined,
                        size: 16,
                        color: Color(0xFFBAE6FD),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _purchaseDate != null
                          ? TallyDateParser.formatDisplay(_purchaseDate!)
                          : 'Enter Invoice Date',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFDBEAFE),
                      ),
                    ),
                    if (widget.onToggleExpandBilling != null) ...[
                      const SizedBox(width: 6),
                      OutlinedButton.icon(
                        key: const ValueKey('purchase_expand_billing_btn'),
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
                          side: const BorderSide(color: Color(0xFF93C5FD)),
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
                    if (_editingBill != null) ...[
                      const SizedBox(width: 6),
                      TextButton.icon(
                        onPressed: _cancelPurchaseEdit,
                        icon: const Icon(
                          Icons.close,
                          size: 13,
                          color: Colors.white,
                        ),
                        label: const Text(
                          'Cancel Edit',
                          style: TextStyle(fontSize: 10.5, color: Colors.white),
                        ),
                        style: TextButton.styleFrom(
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
                    if (_lines.isNotEmpty) ...[
                      const SizedBox(width: 4),
                      TextButton.icon(
                        onPressed: () {
                          for (final l in _lines) {
                            l.dispose();
                          }
                          setState(() => _lines.clear());
                        },
                        icon: const Icon(
                          Icons.delete_sweep_outlined,
                          size: 13,
                          color: Color(0xFFFEE2E2),
                        ),
                        label: const Text(
                          'Clear Lines',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: Color(0xFFFEE2E2),
                          ),
                        ),
                        style: TextButton.styleFrom(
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
                  ],
                ),
              ),

              // Purchase Accounting Voucher Header Metadata & Keyboard Item Entry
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
                        final singleRow = metaBox.maxWidth >= 870;
                        final firmField = SizedBox(
                          width: 118,
                          child: TallyKeyboardDropdown<String>(
                            fieldKey: ValueKey('pur_firm_$_firm'),
                            focusNode: _firmFocus,
                            value: _firm,
                            items: const ['Purva Enterprises', 'Manas Sales'],
                            labelText: 'Billing Firm',
                            itemLabel: (v) => v,
                            compactAccountingStyle: true,
                            onFocusGained: () => _setSideContext('firm'),
                            onChanged: _setActiveFirm,
                            onAdvanceFocus: () => _focusAndSelect(
                              _billNoFocus,
                              _billNoController,
                            ),
                          ),
                        );
                        final billNoField = SizedBox(
                          width: 112,
                          child: TallyHeaderTextField(
                            fieldKey: const ValueKey(
                              'purchase_invoice_no_field',
                            ),
                            controller: _billNoController,
                            focusNode: _billNoFocus,
                            sharpAccountingStyle: true,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                            onFocusGained: () => _setSideContext('items'),
                            decoration: _fieldDecoration(
                              'Purchase Inv No *',
                              hintText: 'Enter Inv No',
                            ),
                            onAdvanceFocus: () =>
                                _focusAndSelect(_dateFocus, _dateController),
                            onPreviousFocus: () => _focusAndSelect(_firmFocus),
                          ),
                        );
                        final provider = context.read<CollectionProvider>();
                        final dateField = SizedBox(
                          width: 120,
                          child: TallyKeyboardDateField(
                            fieldKey: const ValueKey(
                              'purchase_invoice_date_field',
                            ),
                            controller: _dateController,
                            focusNode: _dateFocus,
                            labelText: 'Invoice Date *',
                            hintText: 'DD-MM-YYYY',
                            allowEmpty: false,
                            sharpAccountingStyle: true,
                            pickerInitialDate:
                                _purchaseDate ??
                                provider.effectiveVoucherDateForFirm(_firm),
                            minDate: _effectiveMinPurchaseDate(provider),
                            onFocusGained: () => _setSideContext('date'),
                            onDateChanged: (d) =>
                                setState(() => _purchaseDate = d),
                            onDateCommitted: (d) {
                              if (_editingBill == null) {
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
                            onPreviousFocus: () => _focusAndSelect(
                              _billNoFocus,
                              _billNoController,
                            ),
                          ),
                        );
                        final ledgerField = SizedBox(
                          width: 120,
                          child: TallyKeyboardDropdown<String>(
                            fieldKey: ValueKey('pur_ledger_$_purchaseLedger'),
                            focusNode: _ledgerFocus,
                            value: _purchaseLedger,
                            items: TallyLedgerCatalog.purchaseLedgers,
                            labelText: 'Purchase Ledger',
                            itemLabel: (v) => v,
                            compactAccountingStyle: true,
                            onFocusGained: () => _setSideContext('ledger'),
                            onChanged: (val) {
                              setState(() {
                                _purchaseLedger = val;
                                final fixedGst =
                                    TallyLedgerCatalog.fixedGstForLedger(val);
                                if (fixedGst != null) {
                                  for (final l in _lines) {
                                    l.gstPercent = fixedGst;
                                  }
                                }
                              });
                            },
                            onAdvanceFocus: () => _focusAndSelect(
                              _supplierFocus,
                              _supplierController,
                            ),
                            onPreviousFocus: () =>
                                _focusAndSelect(_dateFocus, _dateController),
                          ),
                        );
                        final supplierField =
                            TallyAutoDropdownAutocomplete<PurchasePartyModel>(
                              fieldKey: const ValueKey(
                                'purchase_supplier_field',
                              ),
                              controller: _supplierController,
                              focusNode: _supplierFocus,
                              labelText: 'Party A/c / Supplier (Enter)',
                              hintText: 'Select supplier & press Enter...',
                              dropdownWidth: 280,
                              sharpAccountingStyle: true,
                              onFocusGained: () => _setSideContext('party'),
                              onPreviousFocus: () =>
                                  _focusAndSelect(_ledgerFocus),
                              displayStringForOption: (p) => p.name,
                              optionsBuilder: (q) {
                                final query = q.trim().toLowerCase();
                                if (query.isEmpty)
                                  return knownSuppliers.take(30).toList();
                                return knownSuppliers
                                    .where(
                                      (p) =>
                                          p.name.toLowerCase().contains(query),
                                    )
                                    .take(30)
                                    .toList();
                              },
                              onSelected: (party) {
                                _supplierController.text = party.name;
                                if (party.gstin.isNotEmpty) {
                                  _gstinController.text = party.gstin;
                                }
                                setState(() {});
                              },
                              onAdvanceFocus: () => _focusAndSelect(
                                _gstinFocus,
                                _gstinController,
                              ),
                              itemBuilder: (ctx, p, highlighted) => Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 7,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      p.name,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    if (p.gstin.isNotEmpty || p.firm.isNotEmpty)
                                      Text(
                                        [
                                          p.firm,
                                          if (p.gstin.isNotEmpty)
                                            'GSTIN: ${p.gstin}',
                                        ].join(' • '),
                                        style: const TextStyle(
                                          fontSize: 10.5,
                                          color: Color(0xFF64748B),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            );
                        final addPartyBtn = Tooltip(
                          message: 'Add Purchase Party / Supplier',
                          child: OutlinedButton.icon(
                            key: const ValueKey('purchase_add_supplier_btn'),
                            onPressed: _openCreateSupplierDialog,
                            icon: const Icon(
                              Icons.person_add_alt_1_outlined,
                              size: 14,
                            ),
                            label: const Text(
                              '+ Party',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF1D4ED8),
                              side: const BorderSide(color: Color(0xFF93C5FD)),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 6,
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                        );
                        final gstinField = SizedBox(
                          width: 118,
                          child: TallyHeaderTextField(
                            controller: _gstinController,
                            focusNode: _gstinFocus,
                            sharpAccountingStyle: true,
                            onFocusGained: () => _setSideContext('party'),
                            style: const TextStyle(fontSize: 11.5),
                            decoration: _fieldDecoration('Supplier GSTIN'),
                            onAdvanceFocus: () =>
                                _focusAndSelect(_itemSearchFocus),
                            onPreviousFocus: () => _focusAndSelect(
                              _supplierFocus,
                              _supplierController,
                            ),
                          ),
                        );

                        if (singleRow) {
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              firmField,
                              const SizedBox(width: 4),
                              billNoField,
                              const SizedBox(width: 4),
                              dateField,
                              const SizedBox(width: 4),
                              ledgerField,
                              const SizedBox(width: 4),
                              Expanded(child: supplierField),
                              const SizedBox(width: 4),
                              addPartyBtn,
                              const SizedBox(width: 4),
                              gstinField,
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
                            dateField,
                            ledgerField,
                            SizedBox(width: 210, child: supplierField),
                            addPartyBtn,
                            gstinField,
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 4),
                    TallyStockItemAutocompleteBar(
                      isSales: false,
                      preferredFirm: _firm,
                      focusNode: _itemSearchFocus,
                      refocusOnSelect: false,
                      onFocusGained: () => _setSideContext('items'),
                      onPreviousFocus: () {
                        if (_lines.isNotEmpty) {
                          _focusAndSelect(
                            _lines.last.csFocus,
                            _lines.last.csCtrl,
                          );
                        } else {
                          _focusAndSelect(_gstinFocus, _gstinController);
                        }
                      },
                      onItemSelected: _addCatalogItemToPurchase,
                      onEmptyEnter: _lines.isEmpty
                          ? null
                          : _promptAcceptPurchaseVoucher,
                      onMapBillName: _mapManualBillNameToCatalog,
                      addNewItemKey: const ValueKey('purchase_add_item_btn'),
                      onAddNewItem: _openCreateStockDialog,
                      onOpenStockList: _openAltSStockListDialog,
                    ),
                  ],
                ),
              ),

              // Invoice Lines Grid
              gridSlot(
                _lines.isEmpty
                    ? const Center(
                        child: SingleChildScrollView(
                          padding: EdgeInsets.all(14),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.playlist_add_rounded,
                                size: 32,
                                color: Color(0xFF94A3B8),
                              ),
                              SizedBox(height: 6),
                              Text(
                                'No items added',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              SizedBox(height: 3),
                              Text(
                                'Search SKU above or click + Add',
                                textAlign: TextAlign.center,
                                style: TextStyle(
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
                              .max(330.0, tableBox.maxWidth - 820.0)
                              .clamp(330.0, 520.0);
                          return SingleChildScrollView(
                            padding: const EdgeInsets.all(6),
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: DataTable(
                                headingRowHeight: 28,
                                dataRowMinHeight: 40,
                                dataRowMaxHeight: 80,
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
                                      'Cases',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  DataColumn(
                                    label: Text(
                                      'Loose UT',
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
                                      'Pur Rate ₹',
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
                                      'Disc %',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  DataColumn(
                                    label: Text(
                                      'System MRP 🔒',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  DataColumn(
                                    label: Text(
                                      'Sale Rate 🔒',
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
                                    label: Text(
                                      '',
                                      style: TextStyle(fontSize: 11),
                                    ),
                                  ),
                                ],
                                rows: List.generate(_lines.length, (idx) {
                                  final row = _lines[idx];
                                  final prevRow = idx > 0
                                      ? _lines[idx - 1]
                                      : null;
                                  final nextRow = idx + 1 < _lines.length
                                      ? _lines[idx + 1]
                                      : null;
                                  void deleteThisRow() {
                                    setState(() {
                                      row.dispose();
                                      _lines.removeAt(idx);
                                    });
                                    if (_lines.isEmpty) {
                                      _focusAndSelect(_itemSearchFocus);
                                    } else {
                                      final nextIdx = idx.clamp(
                                        0,
                                        _lines.length - 1,
                                      );
                                      _focusAndSelect(
                                        _lines[nextIdx].csFocus,
                                        _lines[nextIdx].csCtrl,
                                      );
                                    }
                                  }

                                  final prod =
                                      OrderCatalogService.findProductById(
                                        row.productId,
                                      );
                                  final sRateInput =
                                      double.tryParse(
                                        row.saleRateCtrl.text.trim(),
                                      ) ??
                                      0.0;
                                  final existingMatch = prod?.batches.where((
                                    b,
                                  ) {
                                    final sameVar =
                                        (b.variantLabel ?? '') ==
                                        (row.variantLabel ?? '');
                                    final netP = row.effectiveNetPurchaseRate;
                                    final sameP =
                                        netP <= 0 ||
                                        (b.purchaseRate - netP).abs() <= 0.005;
                                    final sameS =
                                        sRateInput <= 0 ||
                                        b.saleRate <= 0 ||
                                        (b.saleRate - sRateInput).abs() <=
                                            0.005;
                                    return sameVar && sameP && sameS;
                                  }).firstOrNull;
                                  final previewBatchLabel = row.batchNo != null
                                      ? 'Batch: ${row.batchNo}'
                                      : (existingMatch != null
                                            ? 'Match: ${existingMatch.batchNo}'
                                            : 'New: ${ProductBatch.generateBatchNo(purchaseRate: row.effectiveNetPurchaseRate, saleRate: sRateInput, existingBatches: prod?.batches ?? const [])}');
                                  final curStk =
                                      OrderCatalogService.getLiveStock(
                                        row.productId,
                                        variantLabel: row.variantLabel,
                                      );
                                  return DataRow(
                                    key: ObjectKey(row),
                                    cells: [
                                      DataCell(
                                        Text(
                                          '${idx + 1}',
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                          ),
                                        ),
                                      ),
                                      DataCell(
                                        SizedBox(
                                          key: ValueKey('purchase_product_$idx'),
                                          width: itemColWidth,
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Row(children: [Expanded(child: Text(
                                                row.displayName,
                                                maxLines: 2,
                                                softWrap: true,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 12,
                                                ),
                                              )), PopupMenuButton<String>(
                                                key: ValueKey('purchase_product_options_$idx'),
                                                tooltip: 'Product options: name, MRP, sale rate, CL',
                                                enabled: !_saving,
                                                icon: const Icon(Icons.more_vert, size: 18),
                                                padding: EdgeInsets.zero,
                                                constraints: const BoxConstraints(minWidth: 260),
                                                itemBuilder: (_) => [
                                                  const PopupMenuItem(value: 'edit', child: Text('Edit name, MRP, sale rate & CL')),
                                                  const PopupMenuItem(value: 'new_version', child: Text('New MRP / pack — keep old stock')),
                                                  PopupMenuItem(value: 'visibility', child: Text(prod?.hiddenFromBilling == true ? 'Show in billing again' : 'Hide from new billing')),
                                                  const PopupMenuItem(value: 'create', child: Text('Create new product')),
                                                ],
                                                onSelected: (action) => _purchaseProductAction(row, action),
                                              )]),
                                              Text(
                                                '${row.company} • ${row.unitsPerCase} UT/CS${prod?.hiddenFromBilling == true ? ' • Hidden from billing' : ''}',
                                                style: const TextStyle(
                                                  fontSize: 10,
                                                  color: AppTheme.textSecondary,
                                                ),
                                              ),
                                              Container(
                                                margin: const EdgeInsets.only(
                                                  top: 2,
                                                ),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 5,
                                                      vertical: 1,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: existingMatch != null
                                                      ? const Color(0xFFDCFCE7)
                                                      : const Color(0xFFEEF2FF),
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                ),
                                                child: Text(
                                                  previewBatchLabel,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 9.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: existingMatch != null
                                                        ? const Color(
                                                            0xFF15803D,
                                                          )
                                                        : const Color(
                                                            0xFF3730A3,
                                                          ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        showEditIcon: true,
                                        onTap: _saving ? null : () => _replacePurchaseProduct(row),
                                      ),
                                      DataCell(
                                        Text(
                                          '${curStk.toInt()} UT',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF0F766E),
                                          ),
                                        ),
                                      ),
                                      DataCell(
                                        TallyGridNumField(
                                          controller: row.csCtrl,
                                          width: 50,
                                          focusNode: row.csFocus,
                                          onChanged: () => setState(() {}),
                                          onFocusGained: () =>
                                              _setSideContext('items'),
                                          onAdvance: () => _focusAndSelect(
                                            row.utFocus,
                                            row.utCtrl,
                                          ),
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
                                          controller: row.utCtrl,
                                          width: 50,
                                          focusNode: row.utFocus,
                                          onChanged: () => setState(() {}),
                                          onFocusGained: () =>
                                              _setSideContext('items'),
                                          onAdvance: () => _focusAndSelect(
                                            row.pRateFocus,
                                            row.pRateCtrl,
                                          ),
                                          onPrevious: () => _focusAndSelect(
                                            row.csFocus,
                                            row.csCtrl,
                                          ),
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
                                        Text(
                                          '${row.totalUnits}',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ),
                                      DataCell(
                                        TallyGridNumField(
                                          key: ValueKey('purchase_rate_$idx'),
                                          controller: row.pRateCtrl,
                                          width: 64,
                                          decimal: true,
                                          warnZero: row.purchaseRate <= 0,
                                          focusNode: row.pRateFocus,
                                          onChanged: () => setState(() {}),
                                          onFocusGained: () =>
                                              _setSideContext('items'),
                                          onAdvance: () => row.rateUnitFocus.requestFocus(),
                                          onPrevious: () => _focusAndSelect(
                                            row.utFocus,
                                            row.utCtrl,
                                          ),
                                          onMoveUp: prevRow != null
                                              ? () => _focusAndSelect(
                                                  prevRow.pRateFocus,
                                                  prevRow.pRateCtrl,
                                                )
                                              : null,
                                          onMoveDown: nextRow != null
                                              ? () => _focusAndSelect(
                                                  nextRow.pRateFocus,
                                                  nextRow.pRateCtrl,
                                                )
                                              : () => _focusAndSelect(
                                                  _itemSearchFocus,
                                                ),
                                          onDeleteRow: deleteThisRow,
                                        ),
                                      ),
                                      DataCell(
                                        SizedBox(
                                          width: 92,
                                          child: DropdownButton<bool>(
                                            key: ValueKey('purchase_rate_basis_$idx'),
                                            focusNode: row.rateUnitFocus,
                                            value: row.ratePerCase,
                                            isExpanded: true,
                                            isDense: true,
                                            underline: const SizedBox.shrink(),
                                            style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                                            items: const [
                                              DropdownMenuItem(value: false, child: Text('PCS')),
                                              DropdownMenuItem(value: true, child: Text('Case / CV')),
                                            ],
                                            onChanged: _saving ? null : (value) {
                                              if (value == null) return;
                                              setState(() => row.setRatePerCase(value));
                                              _focusAndSelect(row.discFocus, row.discCtrl);
                                            },
                                          ),
                                        ),
                                      ),
                                      DataCell(
                                        TallyGridNumField(
                                          controller: row.discCtrl,
                                          width: 48,
                                          decimal: true,
                                          focusNode: row.discFocus,
                                          onChanged: () => setState(() {}),
                                          onFocusGained: () =>
                                              _setSideContext('items'),
                                          onAdvance: () => _focusAndSelect(
                                            row.mrpFocus,
                                            row.mrpCtrl,
                                          ),
                                          onPrevious: () => _focusAndSelect(
                                            row.pRateFocus,
                                            row.pRateCtrl,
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
                                        TallyGridNumField(
                                          fieldKey: ValueKey(
                                            'purchase_row_mrp_${row.itemKey}',
                                          ),
                                          readOnly: true,
                                          controller: row.mrpCtrl,
                                          width: 58,
                                          decimal: true,
                                          focusNode: row.mrpFocus,
                                          onChanged: () => setState(
                                            () => row.mrpEdited = true,
                                          ),
                                          onFocusGained: () =>
                                              _setSideContext('items'),
                                          onAdvance: () => _focusAndSelect(
                                            row.saleRateFocus,
                                            row.saleRateCtrl,
                                          ),
                                          onPrevious: () => _focusAndSelect(
                                            row.discFocus,
                                            row.discCtrl,
                                          ),
                                          onMoveUp: prevRow != null
                                              ? () => _focusAndSelect(
                                                  prevRow.mrpFocus,
                                                  prevRow.mrpCtrl,
                                                )
                                              : null,
                                          onMoveDown: nextRow != null
                                              ? () => _focusAndSelect(
                                                  nextRow.mrpFocus,
                                                  nextRow.mrpCtrl,
                                                )
                                              : () => _focusAndSelect(
                                                  _itemSearchFocus,
                                                ),
                                          onDeleteRow: deleteThisRow,
                                        ),
                                      ),
                                      DataCell(
                                        TallyGridNumField(
                                          fieldKey: ValueKey(
                                            'purchase_row_sale_rate_${row.itemKey}',
                                          ),
                                          readOnly: true,
                                          controller: row.saleRateCtrl,
                                          width: 64,
                                          decimal: true,
                                          focusNode: row.saleRateFocus,
                                          nextAction: TextInputAction.done,
                                          onChanged: () => setState(
                                            () => row.saleRateEdited = true,
                                          ),
                                          onFocusGained: () =>
                                              _setSideContext('items'),
                                          onAdvance: () =>
                                              _focusAndSelect(_itemSearchFocus),
                                          onPrevious: () => _focusAndSelect(
                                            row.mrpFocus,
                                            row.mrpCtrl,
                                          ),
                                          onMoveUp: prevRow != null
                                              ? () => _focusAndSelect(
                                                  prevRow.saleRateFocus,
                                                  prevRow.saleRateCtrl,
                                                )
                                              : null,
                                          onMoveDown: nextRow != null
                                              ? () => _focusAndSelect(
                                                  nextRow.saleRateFocus,
                                                  nextRow.saleRateCtrl,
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
                                              if (row.gstPercent >= 0)
                                                row.gstPercent,
                                            }.toList()..sort());
                                            return TallyGridDropdownField<
                                              double
                                            >(
                                              focusNode: row.gstFocus,
                                              value: row.gstPercent,
                                              items: gstItems,
                                              itemLabel: (g) => g % 1 == 0
                                                  ? '${g.toInt()}%'
                                                  : '${g.toStringAsFixed(1)}%',
                                              width: 54,
                                              onChanged: (g) => setState(
                                                () => row.gstPercent = g,
                                              ),
                                              onPrevious: () => _focusAndSelect(
                                                row.saleRateFocus,
                                                row.saleRateCtrl,
                                              ),
                                              onAdvance: () => _focusAndSelect(
                                                _itemSearchFocus,
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                                      DataCell(
                                        Text(
                                          CurrencyFormatter.format(
                                            row.lineTotal,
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

              // Narration Strip (Classic Purchase Voucher Bottom Field)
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
                          fieldKey: const ValueKey('purchase_narration_field'),
                          controller: _notesController,
                          focusNode: _notesFocus,
                          sharpAccountingStyle: true,
                          style: const TextStyle(fontSize: 11.5),
                          onAdvanceFocus: _promptAcceptPurchaseVoucher,
                          onPreviousFocus: () =>
                              _focusAndSelect(_itemSearchFocus),
                          decoration: const InputDecoration(
                            isDense: true,
                            hintText:
                                'Optional purchase voucher narration (Enter = Accept)...',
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

              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: SizedBox(
                    width: 240,
                    child: TextField(
                      key: const ValueKey('purchase_additional_discount'),
                      controller: _additionalDiscountController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Additional discount ₹',
                        helperText: 'Less from total, after GST',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ),
              ),
              // Voucher Ledger Summary Footer & INR Words
              Builder(
                builder: (context) {
                  final subtotal = _draftSubtotal;
                  final gst = _draftGst;
                  final exactTotal = _draftGrandTotal;
                  final roundedTotal = exactTotal.roundToDouble();
                  final totalCs = _lines.fold<int>(
                    0,
                    (s, r) => s + (int.tryParse(r.csCtrl.text) ?? 0),
                  );
                  final totalUt = _lines.fold<int>(
                    0,
                    (s, r) => s + (int.tryParse(r.utCtrl.text) ?? 0),
                  );
                  final sumUnits = _lines.fold<int>(
                    0,
                    (s, r) => s + r.totalUnits,
                  );
                  return TallyLedgerSummaryFooter(
                    isSales: false,
                    subtotal: subtotal,
                    totalGst: gst,
                    roundOff: roundedTotal - exactTotal,
                    grandTotal: roundedTotal,
                    totalCases: totalCs,
                    totalLooseUnits: totalUt,
                    totalUnits: sumUnits,
                    leadingActions: OutlinedButton.icon(
                      key: const ValueKey('purchase_builder_preview_btn'),
                      onPressed: _lines.isEmpty
                          ? null
                          : _previewCurrentPurchaseBill,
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
                    primaryAction: FilledButton.icon(
                      key: const ValueKey('save_purchase_bill_button'),
                      onPressed: _saving ? null : _saveManualPurchaseBill,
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
                      label: Text(_editingBill != null ? 'Update' : 'Save'),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF0F766E),
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ),
                    ),
                  );
                },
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

  Widget _buildImportExcelWorkspace(BuildContext context) {
    final result = _excelResult;
    final selectedBills = result == null
        ? const <PurchaseBillModel>[]
        : result.bills
              .where((b) => _selectedVoucherIds.contains(b.id))
              .toList();
    final selectedUnits = selectedBills.fold<int>(
      0,
      (s, b) => s + b.totalUnits,
    );
    final selectedTotal = selectedBills.fold<double>(
      0.0,
      (s, b) => s + b.grandTotal,
    );

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Import Controls Bar
          Container(
            padding: const EdgeInsets.all(14),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(11)),
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: Wrap(
              spacing: 12,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 195,
                  child: DropdownButtonFormField<String>(
                    key: ValueKey('pur_imp_firm_$_importFirm'),
                    initialValue: _importFirm,
                    isExpanded: true,
                    decoration: _fieldDecoration('Post Stock Under Firm'),
                    items: const [
                      DropdownMenuItem(
                        value: 'Purva Enterprises',
                        child: Text('Purva Enterprises'),
                      ),
                      DropdownMenuItem(
                        value: 'Manas Sales',
                        child: Text('Manas Sales'),
                      ),
                    ],
                    onChanged: (v) {
                      final next = v ?? OrderCatalogService.purva;
                      _setActiveFirm(next);
                    },
                  ),
                ),
                SizedBox(
                  width: 195,
                  child: DropdownButtonFormField<double>(
                    key: ValueKey('pur_imp_markup_$_importMarkupPct'),
                    initialValue: _importMarkupPct,
                    isExpanded: true,
                    decoration: _fieldDecoration('Default Initial Sale Markup'),
                    items: const [
                      DropdownMenuItem(
                        value: 0.0,
                        child: Text('0% (Keep Cost Rate)'),
                      ),
                      DropdownMenuItem(
                        value: 5.0,
                        child: Text('+5% over Pur Rate'),
                      ),
                      DropdownMenuItem(
                        value: 10.0,
                        child: Text('+10% over Pur Rate'),
                      ),
                      DropdownMenuItem(
                        value: 15.0,
                        child: Text('+15% over Pur Rate'),
                      ),
                      DropdownMenuItem(
                        value: 20.0,
                        child: Text('+20% over Pur Rate'),
                      ),
                    ],
                    onChanged: (v) =>
                        setState(() => _importMarkupPct = v ?? 10.0),
                  ),
                ),
                FilledButton.icon(
                  key: const ValueKey('pick_purchase_excel_button'),
                  onPressed: _isParsingExcel ? null : _pickAndParseExcel,
                  icon: _isParsingExcel
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.upload_file_rounded, size: 17),
                  label: Text(
                    _importedFileName == null
                        ? 'Upload Purchase Excel (.xlsx)'
                        : 'Change File ($_importedFileName)',
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),

          Expanded(
            child: result == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: const BoxDecoration(
                              color: Color(0xFFEEF2FF),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.table_chart_outlined,
                              size: 40,
                              color: AppTheme.primary,
                            ),
                          ),
                          const SizedBox(height: 14),
                          const Text(
                            'Bulk Import Purchase Register (.xlsx)',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Supports multi-voucher Sales/Purchase item exports like Purchase-with-2026.xlsx\nColumns detected automatically: INVOICE DATE, Voucher No, PARTY A/C NAME, PURCHASE LEDGER, NAME OF ITEM, QUANTITY, RATE, Discount %, SGST, CGST, Total Amt.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: AppTheme.textSecondary,
                              height: 1.45,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : !result.success
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        result.message,
                        style: const TextStyle(
                          color: AppTheme.balanceDueColor,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        color: const Color(0xFFF0FDF4),
                        child: Wrap(
                          spacing: 14,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _SummaryPill(
                              'Vouchers: ${result.bills.length}',
                              const Color(0xFF15803D),
                            ),
                            _SummaryPill(
                              'Rows: ${result.totalRowsParsed}',
                              const Color(0xFF0F766E),
                            ),
                            _SummaryPill(
                              'New SKUs to Add: ${result.newCreatedSkus}',
                              AppTheme.primary,
                            ),
                            _SummaryPill(
                              'Total UT: ${result.totalUnits}',
                              const Color(0xFF334155),
                            ),
                            _SummaryPill(
                              'Total Value: ${CurrencyFormatter.format(result.totalValue)}',
                              const Color(0xFF0F172A),
                            ),
                            TextButton(
                              onPressed: () => setState(() {
                                if (_selectedVoucherIds.length ==
                                    result.bills.length) {
                                  _selectedVoucherIds.clear();
                                } else {
                                  _selectedVoucherIds.addAll(
                                    result.bills.map((b) => b.id),
                                  );
                                }
                              }),
                              child: Text(
                                _selectedVoucherIds.length ==
                                        result.bills.length
                                    ? 'Deselect All'
                                    : 'Select All',
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: result.bills.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, idx) {
                            final b = result.bills[idx];
                            final checked = _selectedVoucherIds.contains(b.id);
                            return Material(
                              color: checked
                                  ? const Color(0xFFF8FAFC)
                                  : Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                                side: BorderSide(
                                  color: checked
                                      ? AppTheme.primary
                                      : const Color(0xFFE2E8F0),
                                ),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: ExpansionTile(
                                leading: Checkbox(
                                  value: checked,
                                  onChanged: (v) => setState(() {
                                    if (v == true) {
                                      _selectedVoucherIds.add(b.id);
                                    } else {
                                      _selectedVoucherIds.remove(b.id);
                                    }
                                  }),
                                ),
                                title: Text(
                                  'Voucher #${b.billNumber} • ${context.read<CollectionProvider>().formatBillingDisplay(b.supplierName)}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13,
                                  ),
                                ),
                                subtitle: Text(
                                  '${DateFormat('dd MMM yyyy').format(b.purchaseDate)} • ${b.items.length} lines • ${b.totalUnits} UT',
                                  style: const TextStyle(fontSize: 11.5),
                                ),
                                trailing: Text(
                                  CurrencyFormatter.format(b.grandTotal),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 13.5,
                                    color: Color(0xFF0F766E),
                                  ),
                                ),
                                children: [
                                  const Divider(height: 1),
                                  Padding(
                                    padding: const EdgeInsets.all(10),
                                    child: Column(
                                      children: [
                                        for (
                                          int itIdx = 0;
                                          itIdx < math.min(b.items.length, 40);
                                          itIdx++
                                        )
                                          Builder(
                                            builder: (ctx) {
                                              final it = b.items[itIdx];
                                              final isCustom = it.productId
                                                  .startsWith('custom_imp_');
                                              final isSavedAlias =
                                                  !isCustom &&
                                                  PurchaseItemMappingStore.aliasesForProduct(
                                                    it.productId,
                                                    variantLabel:
                                                        it.variantLabel,
                                                    firm: b.firm,
                                                  ).isNotEmpty;
                                              return Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      vertical: 3,
                                                    ),
                                                child: Row(
                                                  children: [
                                                    Expanded(
                                                      child: Text(
                                                        it.tallyBillDisplayName,
                                                        style: const TextStyle(
                                                          fontSize: 11.5,
                                                        ),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 6),
                                                    Text(
                                                      '${it.totalUnits} UT × ₹${it.rate.toStringAsFixed(2)} (GST ${it.gstPercent.toInt()}%)',
                                                      style: const TextStyle(
                                                        fontSize: 11.5,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                      ),
                                                    ),
                                                    const SizedBox(width: 6),
                                                    OutlinedButton.icon(
                                                      key: ValueKey(
                                                        'excel_map_sku_${b.id}_$itIdx',
                                                      ),
                                                      style: OutlinedButton.styleFrom(
                                                        visualDensity:
                                                            VisualDensity
                                                                .compact,
                                                        padding:
                                                            const EdgeInsets.symmetric(
                                                              horizontal: 8,
                                                              vertical: 2,
                                                            ),
                                                        side: BorderSide(
                                                          color: isCustom
                                                              ? const Color(
                                                                  0xFFD97706,
                                                                )
                                                              : const Color(
                                                                  0xFF0F766E,
                                                                ),
                                                        ),
                                                      ),
                                                      onPressed: () =>
                                                          _mapExcelItemToCatalog(
                                                            it.productName,
                                                          ),
                                                      icon: Icon(
                                                        isCustom
                                                            ? Icons.link_rounded
                                                            : Icons
                                                                  .swap_horiz_rounded,
                                                        size: 13,
                                                        color: isCustom
                                                            ? const Color(
                                                                0xFFD97706,
                                                              )
                                                            : const Color(
                                                                0xFF0F766E,
                                                              ),
                                                      ),
                                                      label: Text(
                                                        isCustom
                                                            ? 'Map SKU'
                                                            : (isSavedAlias
                                                                  ? 'Saved'
                                                                  : 'Change'),
                                                        style: TextStyle(
                                                          fontSize: 10.5,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          color: isCustom
                                                              ? const Color(
                                                                  0xFFB45309,
                                                                )
                                                              : const Color(
                                                                  0xFF0F766E,
                                                                ),
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              );
                                            },
                                          ),
                                        if (b.items.length > 40)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              top: 4,
                                            ),
                                            child: Text(
                                              '+ ${b.items.length - 40} more items in this voucher',
                                              style: const TextStyle(
                                                fontSize: 11,
                                                color: AppTheme.textSecondary,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: const BoxDecoration(
                          color: Color(0xFFF8FAFC),
                          border: Border(
                            top: BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Selected: ${selectedBills.length} Vouchers • $selectedUnits UT • ${CurrencyFormatter.format(selectedTotal)}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 12.5,
                              ),
                            ),
                            FilledButton.icon(
                              key: const ValueKey(
                                'post_imported_excel_vouchers_btn',
                              ),
                              onPressed: _isPostingExcel
                                  ? null
                                  : _postSelectedExcelVouchers,
                              icon: _isPostingExcel
                                  ? const SizedBox(
                                      width: 15,
                                      height: 15,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.inventory_rounded,
                                      size: 17,
                                    ),
                              label: Text(
                                'Post ${selectedBills.length} Vouchers & Add Stock',
                              ),
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFF0F766E),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 11,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  Widget _buildPurchaseRegister(
    BuildContext context,
    CollectionProvider provider,
  ) {
    final activeFirm = widget.firmNotifier?.value;
    final bills = provider.purchaseBills.where((b) {
      if (!_regAllDates && !_isSameDay(b.purchaseDate, _regDate)) {
        return false;
      }
      final effectiveFirm = activeFirm ?? _regFirm;
      if (effectiveFirm != 'ALL' && b.firm != effectiveFirm) {
        return false;
      }
      if (_registerSearch.trim().isEmpty) return true;
      final q = _registerSearch.toLowerCase().trim();
      return b.billNumber.toLowerCase().contains(q) ||
          b.supplierName.toLowerCase().contains(q) ||
          provider
              .formatBillingDisplay(b.supplierName)
              .toLowerCase()
              .contains(q) ||
          b.firm.toLowerCase().contains(q);
    }).toList();

    final totalUnits = bills.fold<int>(0, (s, b) => s + b.totalUnits);
    final totalAmount = bills.fold<double>(0.0, (s, b) => s + b.grandTotal);
    final selectedBills = bills
        .where((b) => _selectedPurchaseRegIds.contains(b.id))
        .toList();

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 260,
                  child: TextField(
                    controller: _registerSearchCtrl,
                    onChanged: (v) => setState(() => _registerSearch = v),
                    decoration: InputDecoration(
                      hintText: 'Search voucher no, supplier or firm...',
                      prefixIcon: const Icon(Icons.search, size: 18),
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ),
                ChoiceChip(
                  label: const Text(
                    'All Dates',
                    style: TextStyle(fontSize: 12),
                  ),
                  selected: _regAllDates,
                  onSelected: (v) => setState(() => _regAllDates = v),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.chevron_left, size: 19),
                      tooltip: 'Previous Date',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(() {
                        _regAllDates = false;
                        _regDate = _regDate.subtract(const Duration(days: 1));
                      }),
                    ),
                    InkWell(
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: _regDate,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2035),
                        );
                        if (picked != null) {
                          setState(() {
                            _regAllDates = false;
                            _regDate = picked;
                          });
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: _regAllDates
                              ? const Color(0xFFF1F5F9)
                              : const Color(0xFFCCFBF1),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFF99F6E4)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.calendar_today_outlined,
                              size: 14,
                              color: Color(0xFF0F766E),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              _regAllDates
                                  ? 'Pick Date'
                                  : DateFormat('dd MMM yyyy').format(_regDate),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.chevron_right, size: 19),
                      tooltip: 'Next Date',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(() {
                        _regAllDates = false;
                        _regDate = _regDate.add(const Duration(days: 1));
                      }),
                    ),
                  ],
                ),
                if (widget.firmNotifier == null)
                  Wrap(
                    spacing: 6,
                    children:
                        [
                              ('ALL', 'All Firms'),
                              (OrderCatalogService.purva, 'Purva'),
                              (OrderCatalogService.manas, 'Manas'),
                            ]
                            .map(
                              (f) => ChoiceChip(
                                label: Text(
                                  f.$2,
                                  style: const TextStyle(fontSize: 11.5),
                                ),
                                selected: _regFirm == f.$1,
                                onSelected: (_) =>
                                    setState(() => _regFirm = f.$1),
                              ),
                            )
                            .toList(),
                  ),
                Chip(
                  visualDensity: VisualDensity.compact,
                  backgroundColor: const Color(0xFFF0FDFA),
                  label: Text(
                    '${bills.length} Vouchers • $totalUnits UT • ${CurrencyFormatter.format(totalAmount)}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F766E),
                    ),
                  ),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('send_purchase_tally_btn'),
                  onPressed: bills.isEmpty
                      ? null
                      : () => _sendPurchaseToTally(
                          context,
                          selectedBills.isNotEmpty ? selectedBills : bills,
                        ),
                  icon: const Icon(Icons.sync_alt_rounded, size: 15),
                  label: const Text(
                    'Send to Tally',
                    style: TextStyle(fontSize: 11.5),
                  ),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: const Color(0xFF1D4ED8),
                    side: const BorderSide(color: Color(0xFF93C5FD)),
                  ),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('export_purchase_tally_xml_btn'),
                  onPressed: bills.isEmpty
                      ? null
                      : () async {
                          final firmLabel =
                              activeFirm ??
                              (_regFirm == 'ALL' ? 'Purva_Manas' : _regFirm);
                          await TallyIntegrationService.exportPurchaseBillsToTallyXml(
                            bills: bills,
                            companyName: firmLabel,
                          );
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Exported ${bills.length} Purchase vouchers to Accounting XML',
                              ),
                            ),
                          );
                        },
                  icon: const Icon(Icons.code_rounded, size: 15),
                  label: const Text(
                    'Export Accounting XML',
                    style: TextStyle(fontSize: 11.5),
                  ),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: const Color(0xFF1E3A8A),
                    side: const BorderSide(color: Color(0xFF93C5FD)),
                  ),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('export_purchase_excel_btn'),
                  onPressed: bills.isEmpty
                      ? null
                      : () async {
                          await TallyIntegrationService.exportPurchaseBillsToTallyExcel(
                            bills: bills,
                            companyName:
                                activeFirm ??
                                (_regFirm == 'ALL' ? 'Purva_Manas' : _regFirm),
                          );
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Exported ${bills.length} Purchase vouchers to Tally Excel (Accounting Voucher template)',
                              ),
                            ),
                          );
                        },
                  icon: const Icon(Icons.table_view_outlined, size: 15),
                  label: const Text(
                    'Export Excel',
                    style: TextStyle(fontSize: 11.5),
                  ),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: const Color(0xFF0F766E),
                    side: const BorderSide(color: Color(0xFF5EEAD4)),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (bills.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              child: TallyRegisterBatchBar(
                totalCount: bills.length,
                selectedCount: selectedBills.length,
                selectAllKey: const ValueKey(
                  'purchase_reg_select_all_checkbox',
                ),
                downloadKey: const ValueKey('purchase_reg_bulk_download_btn'),
                printKey: const ValueKey('purchase_reg_bulk_print_btn'),
                deleteKey: const ValueKey('purchase_reg_bulk_delete_btn'),
                onToggleAll: (selectAll) {
                  setState(() {
                    if (selectAll) {
                      _selectedPurchaseRegIds
                        ..clear()
                        ..addAll(bills.map((b) => b.id));
                    } else {
                      _selectedPurchaseRegIds.clear();
                    }
                  });
                },
                onDownload: () =>
                    SalesInvoicePdfService.downloadBatchPurchaseVouchers(
                      context,
                      selectedBills,
                    ),
                onPrint: () =>
                    SalesInvoicePdfService.printBatchPurchaseVouchers(
                      context,
                      selectedBills,
                    ),
                onDelete: () =>
                    _confirmBatchDelete(context, provider, selectedBills),
              ),
            ),
          Expanded(
            child: bills.isEmpty
                ? Center(
                    child: Text(
                      _regAllDates
                          ? 'No Purchase Bills recorded yet.\nUse Manual Entry or Import Excel to add stock.'
                          : 'No Purchase Bills found for ${DateFormat('dd MMM yyyy').format(_regDate)}.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: AppTheme.textSecondary,
                        fontSize: 13,
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: bills.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, idx) {
                      final pb = bills[idx];
                      final isSelected = _selectedPurchaseRegIds.contains(
                        pb.id,
                      );
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? const Color(0xFFECFDF5)
                              : const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isSelected
                                ? const Color(0xFF10B981)
                                : const Color(0xFFE2E8F0),
                          ),
                        ),
                        child: Row(
                          children: [
                            Checkbox(
                              key: ValueKey('purchase_reg_select_${pb.id}'),
                              value: isSelected,
                              visualDensity: VisualDensity.compact,
                              onChanged: (v) {
                                setState(() {
                                  if (v == true) {
                                    _selectedPurchaseRegIds.add(pb.id);
                                  } else {
                                    _selectedPurchaseRegIds.remove(pb.id);
                                  }
                                });
                              },
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${provider.formatBillingDisplay(pb.supplierName)} • #${pb.billNumber}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '${pb.firm} • ${DateFormat('dd MMM yyyy').format(pb.purchaseDate)} • ${pb.items.length} lines (${pb.totalUnits} UT)',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  CurrencyFormatter.format(pb.grandTotal),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 13.5,
                                    color: Color(0xFF0F766E),
                                  ),
                                ),
                                const Text(
                                  'Stock Posted',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: AppTheme.success,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                TallyTransferBadge.purchase(pb),
                              ],
                            ),
                            const SizedBox(width: 8),
                            Wrap(
                              spacing: 4,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                OutlinedButton.icon(
                                  key: ValueKey('send_purchase_bill_${pb.id}'),
                                  onPressed: () =>
                                      _sendPurchaseToTally(context, [pb]),
                                  icon: const Icon(
                                    Icons.sync_alt_rounded,
                                    size: 15,
                                  ),
                                  label: const Text(
                                    'Tally',
                                    style: TextStyle(fontSize: 11),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: const Color(0xFF1D4ED8),
                                    side: const BorderSide(
                                      color: Color(0xFF93C5FD),
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 5,
                                    ),
                                  ),
                                ),
                                OutlinedButton.icon(
                                  key: ValueKey(
                                    'preview_purchase_bill_${pb.id}',
                                  ),
                                  onPressed: () =>
                                      SalesInvoicePdfService.showPurchaseVoucherPreviewDialog(
                                        context,
                                        pb,
                                      ),
                                  icon: const Icon(
                                    Icons.visibility_outlined,
                                    size: 15,
                                  ),
                                  label: const Text(
                                    'Preview',
                                    style: TextStyle(fontSize: 11),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 5,
                                    ),
                                  ),
                                ),
                                OutlinedButton.icon(
                                  key: ValueKey('print_purchase_bill_${pb.id}'),
                                  onPressed: () =>
                                      SalesInvoicePdfService.printPurchaseVoucher(
                                        context,
                                        pb,
                                      ),
                                  icon: const Icon(
                                    Icons.print_outlined,
                                    size: 15,
                                  ),
                                  label: const Text(
                                    'Print',
                                    style: TextStyle(fontSize: 11),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: const Color(0xFF0F766E),
                                    side: const BorderSide(
                                      color: Color(0xFF5EEAD4),
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 5,
                                    ),
                                  ),
                                ),
                                OutlinedButton.icon(
                                  key: ValueKey('edit_purchase_bill_${pb.id}'),
                                  onPressed: () => _loadPurchaseForEdit(pb),
                                  icon: const Icon(
                                    Icons.edit_outlined,
                                    size: 15,
                                  ),
                                  label: const Text(
                                    'Edit',
                                    style: TextStyle(fontSize: 11),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppTheme.purvaPrimary,
                                    side: const BorderSide(
                                      color: Color(0xFF93C5FD),
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 5,
                                    ),
                                  ),
                                ),
                                OutlinedButton.icon(
                                  key: ValueKey(
                                    'delete_purchase_bill_${pb.id}',
                                  ),
                                  onPressed: () =>
                                      _confirmDelete(context, provider, pb),
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    size: 15,
                                  ),
                                  label: const Text(
                                    'Delete',
                                    style: TextStyle(fontSize: 11),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppTheme.balanceDueColor,
                                    side: const BorderSide(
                                      color: Color(0xFFFCA5A5),
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 5,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _sendPurchaseToTally(
    BuildContext context,
    List<PurchaseBillModel> targetBills,
  ) async {
    if (targetBills.isEmpty) return;
    final firms = {for (final b in targetBills) b.firm};
    String? chosenFirm;
    if (firms.length == 1) {
      chosenFirm = firms.first;
    } else {
      chosenFirm = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Choose ERP Firm for Tally'),
          content: const Text(
            'Purchase bills from different firms go to different Tally companies. Which firm do you want to send now?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            for (final f in firms)
              FilledButton(
                onPressed: () => Navigator.pop(ctx, f),
                child: Text(
                  '$f (${targetBills.where((b) => b.firm == f).length})',
                ),
              ),
          ],
        ),
      );
    }
    if (chosenFirm == null || !context.mounted) return;
    final scoped = targetBills.where((b) => b.firm == chosenFirm).toList();
    if (scoped.isEmpty) return;
    await TallyLedgerMatchDialog.showPurchase(
      context,
      bills: scoped,
      firm: chosenFirm,
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    CollectionProvider provider,
    PurchaseBillModel pb,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reverse & Delete Purchase Bill?'),
        content: Text(
          'This removes ${pb.billNumber} and deducts ${pb.totalUnits} UT back from live stock.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.balanceDueColor,
            ),
            child: const Text('Delete & Reverse Stock'),
          ),
        ],
      ),
    );
    if (confirm == true) {
      try {
        await provider.deletePurchaseBill(pb.id, reverseStock: true);
        if (mounted) {
          _selectedPurchaseRegIds.remove(pb.id);
          messenger.showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFF15803D),
              content: Text(
                'Purchase #${pb.billNumber} deleted, stock reversed & synced.',
              ),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          messenger.showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFF991B1B),
              content: Text('Could not delete #${pb.billNumber}: $e'),
            ),
          );
        }
      }
    }
  }

  Future<void> _confirmBatchDelete(
    BuildContext context,
    CollectionProvider provider,
    List<PurchaseBillModel> selected,
  ) async {
    if (selected.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    final totalUnits = selected.fold<int>(0, (s, b) => s + b.totalUnits);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${selected.length} Purchase Bills?'),
        content: Text(
          'Removes ${selected.length} selected purchase voucher(s) and deducts $totalUnits UT back from live stock.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.balanceDueColor,
            ),
            child: Text('Delete (${selected.length})'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      for (final pb in selected) {
        await provider.deletePurchaseBill(pb.id, reverseStock: true);
      }
      if (mounted) {
        setState(() => _selectedPurchaseRegIds.clear());
        messenger.showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF15803D),
            content: Text(
              'Deleted ${selected.length} Purchase voucher(s) & reversed stock.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF991B1B),
            content: Text('Could not delete selected purchases: $e'),
          ),
        );
      }
    }
  }

  InputDecoration _fieldDecoration(String label, {String? hintText}) =>
      InputDecoration(
        labelText: label,
        hintText: hintText,
        hintStyle: const TextStyle(fontSize: 10.5, color: Color(0xFF94A3B8)),
        labelStyle: const TextStyle(fontSize: 10.5),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(2)),
      );
}

class _SummaryPill extends StatelessWidget {
  final String text;
  final Color color;
  const _SummaryPill(this.text, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }
}

class _PurchaseDraftRow {
  bool ratePerCase = false;
  final String productId;
  final String productName;
  final String? variantLabel;
  final String company;
  final String category;
  final String subcategory;
  final String packing;
  final String unit;
  final int unitsPerCase;
  double gstPercent;
  final String? batchId;
  final String? batchNo;
  bool mrpEdited;
  bool saleRateEdited;

  final TextEditingController csCtrl;
  final TextEditingController utCtrl;
  final TextEditingController pRateCtrl;
  final TextEditingController discCtrl;
  final TextEditingController mrpCtrl;
  final TextEditingController saleRateCtrl;
  final FocusNode csFocus = FocusNode();
  final FocusNode utFocus = FocusNode();
  final FocusNode pRateFocus = FocusNode();
  final FocusNode rateUnitFocus = FocusNode();
  final FocusNode discFocus = FocusNode();
  final FocusNode mrpFocus = FocusNode();
  final FocusNode saleRateFocus = FocusNode();
  final FocusNode gstFocus = FocusNode();

  _PurchaseDraftRow({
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
    required double mrp,
    required double purchaseRate,
    double discountPercent = 0.0,
    required double saleRate,
    required this.gstPercent,
    this.batchId,
    this.batchNo,
    this.mrpEdited = false,
    this.saleRateEdited = false,
  }) : csCtrl = TextEditingController(text: '$cases'),
       utCtrl = TextEditingController(text: '$units'),
       pRateCtrl = TextEditingController(
         text: purchaseRate > 0 ? _precise(purchaseRate) : '0',
       ),
       discCtrl = TextEditingController(
         text: discountPercent > 0 ? _precise(discountPercent) : '0',
       ),
       mrpCtrl = TextEditingController(
         text: mrp > 0 ? mrp.toStringAsFixed(2) : '0',
       ),
       saleRateCtrl = TextEditingController(
         text: saleRate > 0 ? RatePrecision.format(saleRate) : '0',
       );

  static String _precise(double v) => v
      .toStringAsFixed(8)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');

  String get itemKey => OrderItem.cartKeyFor(productId, variantLabel, batchNo);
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
  double get purchaseRate => (double.tryParse(pRateCtrl.text.trim()) ?? 0.0) /
      (ratePerCase && unitsPerCase > 0 ? unitsPerCase : 1);
  void setPurchaseRate(double rate) {
    pRateCtrl.text = _precise(rate * (ratePerCase && unitsPerCase > 0 ? unitsPerCase : 1));
  }

  void setRatePerCase(bool value) {
    if (ratePerCase == value) return;
    final perPiece = purchaseRate;
    ratePerCase = value;
    setPurchaseRate(perPiece);
  }
  double get discountPercent =>
      (double.tryParse(discCtrl.text.trim()) ?? 0.0).clamp(0.0, 100.0);
  double get effectiveNetPurchaseRate => discountPercent > 0
      ? RatePrecision.round(purchaseRate * (1.0 - (discountPercent / 100.0)))
      : purchaseRate;
  double get mrp => double.tryParse(mrpCtrl.text.trim()) ?? 0.0;
  double get grossAmount => totalUnits * purchaseRate;
  double get discountAmount => grossAmount * (discountPercent / 100.0);
  double get taxableAmount => grossAmount - discountAmount;
  double get gstAmount => taxableAmount * (gstPercent / 100.0);
  double get lineTotal => taxableAmount + gstAmount;

  ErpBillLineItem toLineItem() => ErpBillLineItem(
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
    rate: purchaseRate,
    discountPercent: discountPercent,
    gstPercent: gstPercent,
    batchId: batchId,
    batchNo: batchNo,
  );

  void dispose() {
    csCtrl.dispose();
    utCtrl.dispose();
    pRateCtrl.dispose();
    discCtrl.dispose();
    mrpCtrl.dispose();
    saleRateCtrl.dispose();
    csFocus.dispose();
    utFocus.dispose();
    pRateFocus.dispose();
    rateUnitFocus.dispose();
    discFocus.dispose();
    mrpFocus.dispose();
    saleRateFocus.dispose();
    gstFocus.dispose();
  }
}

class _CatalogSkuPickerDialog extends StatefulWidget {
  final String rawItemName;
  final String preferredFirm;
  final bool strictFirm;

  const _CatalogSkuPickerDialog({
    required this.rawItemName,
    required this.preferredFirm,
    this.strictFirm = false,
  });

  @override
  State<_CatalogSkuPickerDialog> createState() =>
      _CatalogSkuPickerDialogState();
}

class _CatalogSkuPickerDialogState extends State<_CatalogSkuPickerDialog> {
  final TextEditingController _searchCtrl = TextEditingController();
  late final List<TallyStockItemOption> _allOpts;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _allOpts = TallyStockItemOption.buildOptions(
      preferredFirm: widget.preferredFirm,
      strictFirm: widget.strictFirm,
    );
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _query.trim().isEmpty
        ? _allOpts.take(35).toList()
        : TallyStockItemOption.filterAndSort(
            options: _allOpts,
            rawQuery: _query,
            preferredFirm: widget.preferredFirm,
            strictFirm: widget.strictFirm,
          ).take(35).toList();

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500, maxHeight: 460),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Map Bill Item "${widget.rawItemName}" to System SKU',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('map_bill_sku_search_field'),
                autofocus: true,
                controller: _searchCtrl,
                decoration: const InputDecoration(
                  isDense: true,
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search our system SKU name...',
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: filtered.isEmpty
                    ? const Center(
                        child: Text(
                          'No matching system SKU found.',
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                      )
                    : ListView.separated(
                        itemCount: filtered.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (_, idx) {
                          final opt = filtered[idx];
                          return ListTile(
                            dense: true,
                            title: Text(
                              opt.displayName,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: Text(
                              '${opt.product.company} • ${opt.product.firm} • MRP ₹${opt.mrp.toStringAsFixed(0)}',
                              style: const TextStyle(fontSize: 11),
                            ),
                            onTap: () => Navigator.pop(context, (
                              product: opt.product,
                              variant: opt.variant,
                            )),
                          );
                        },
                      ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
