import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../models/shop_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../services/sales_invoice_pdf_service.dart';
import '../services/tally_integration_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/theme.dart';
import 'add_party_dialog.dart';
import 'add_product_dialog.dart';
import 'erp_catalog_browser_pane.dart';
import 'tally_voucher_widgets.dart';

/// Shared professional Sales Invoice builder used both in full-screen Manual Sales
/// tab and in Order-to-Bill modal conversion.
class ErpSalesInvoiceBuilder extends StatefulWidget {
  final SalesOrderModel? sourceOrder;
  final SalesBillModel? existingBill;
  final Map<String, int>? initialAllocatedUnits;
  final ValueChanged<SalesBillModel>? onBillSaved;
  final VoidCallback? onClose;

  const ErpSalesInvoiceBuilder({
    super.key,
    this.sourceOrder,
    this.existingBill,
    this.initialAllocatedUnits,
    this.onBillSaved,
    this.onClose,
  });

  @override
  State<ErpSalesInvoiceBuilder> createState() => _ErpSalesInvoiceBuilderState();
}

class _ErpSalesInvoiceBuilderState extends State<ErpSalesInvoiceBuilder> {
  final TextEditingController _billNoCtrl = TextEditingController();
  final TextEditingController _notesCtrl = TextEditingController();
  final TextEditingController _shopSearchCtrl = TextEditingController();
  final FocusNode _billNoFocus = FocusNode();
  final FocusNode _shopSearchFocus = FocusNode();
  final FocusNode _itemSearchFocus = FocusNode();

  late String _firm;
  DateTime _billDate = DateTime.now();
  String? _selectedRouteId;
  ShopModel? _selectedShop;
  bool _saving = false;
  bool _autoPrintPdf = false;
  bool _billNoManuallyEdited = false;
  bool _mobileShowCatalog = false;
  bool _showDesktopCatalog = true;
  bool _rateIncludesGst = false;
  String _salesLedger = TallyLedgerCatalog.autoLedger;
  final List<_SalesDraftRow> _rows = [];

  @override
  void initState() {
    super.initState();
    final provider = context.read<CollectionProvider>();
    final order = widget.sourceOrder;
    final existing = widget.existingBill;
    _firm = existing?.firm ?? order?.firm ?? OrderCatalogService.purva;
    if (existing != null) {
      _billNoCtrl.text = existing.billNumber;
      _billNoManuallyEdited = true;
      _billDate = existing.billDate;
      _selectedRouteId = existing.routeId.isNotEmpty ? existing.routeId : null;
      _selectedShop = provider.getShopById(existing.shopId);
      _notesCtrl.text = existing.notes ?? '';
      for (final it in existing.items) {
        _rows.add(_SalesDraftRow.fromLineItem(it));
      }
    } else if (order != null) {
      _billNoCtrl.text = provider.generateNextSalesInvoiceNumber(_firm);
      _selectedShop = provider.getShopById(order.shopId);
      _selectedRouteId = order.routeId;
      _notesCtrl.text = order.notes ?? '';
      final items = provider.buildBillItemsFromOrder(
        order,
        allocatedUnitsByItemKey: widget.initialAllocatedUnits,
        removeZeros: false,
      );
      for (final it in items) {
        _rows.add(_SalesDraftRow.fromLineItem(it));
      }
    } else {
      _billNoCtrl.text = provider.generateNextSalesInvoiceNumber(_firm);
      if (provider.allShops.isNotEmpty) {
        _selectedShop = provider.allShops.first;
        _shopSearchCtrl.text = provider.formatOutletDisplay(_selectedShop!.name);
      }
    }
  }

  @override
  void dispose() {
    _billNoCtrl.dispose();
    _notesCtrl.dispose();
    _shopSearchCtrl.dispose();
    _billNoFocus.dispose();
    _shopSearchFocus.dispose();
    _itemSearchFocus.dispose();
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  void _focusAndSelect(FocusNode target, [TextEditingController? ctrl]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      target.requestFocus();
      if (ctrl != null && ctrl.text.isNotEmpty) {
        ctrl.selection = TextSelection(
          baseOffset: 0,
          extentOffset: ctrl.text.length,
        );
      }
    });
  }

  void _resetForNextManualBill(CollectionProvider provider) {
    for (final r in _rows) {
      r.dispose();
    }
    _rows.clear();
    _notesCtrl.clear();
    _billNoManuallyEdited = false;
    _billNoCtrl.text = provider.generateNextSalesInvoiceNumber(_firm);
    if (_selectedShop != null) {
      _shopSearchCtrl.text = provider.formatOutletDisplay(_selectedShop!.name);
    }
    setState(() {});
    _focusAndSelect(_shopSearchFocus, _shopSearchCtrl);
  }

  SalesBillModel? _buildPreviewDraft(
    CollectionProvider provider,
    AuthProvider auth,
  ) {
    final shop = _selectedShop;
    final srcOrder = widget.sourceOrder;
    final existing = widget.existingBill;
    final validItems = _rows
        .map((r) => r.toLineItem(rateIncludesGst: _rateIncludesGst))
        .where((i) => i.totalUnits > 0)
        .toList();
    if (validItems.isEmpty) return null;
    final subtotal = validItems.fold<double>(0.0, (s, i) => s + i.taxableAmount);
    final totalGst = validItems.fold<double>(0.0, (s, i) => s + i.gstAmount);
    final exact = subtotal + totalGst;
    final rounded = exact.roundToDouble();
    return SalesBillModel(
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
          shop?.name ?? srcOrder?.shopName ?? existing?.shopName ?? 'Walk-in Party',
      shopMobile: shop?.mobileNumber ??
          srcOrder?.shopMobile ??
          existing?.shopMobile ??
          '',
      shopAddress: shop?.address ?? existing?.shopAddress ?? '',
      salesmanName: srcOrder?.salesmanName ??
          auth.currentUser?.plainName ??
          'Office Staff',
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

  Future<void> _previewCurrentBill() async {
    final provider = context.read<CollectionProvider>();
    final auth = context.read<AuthProvider>();
    final draft = _buildPreviewDraft(provider, auth);
    if (draft == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add at least 1 item to preview Tax Invoice.')),
      );
      return;
    }
    await SalesInvoicePdfService.showSalesInvoicePreviewDialog(context, draft);
  }

  Future<void> _promptAcceptVoucher() async {
    if (_saving || _rows.isEmpty) return;
    final subtotal = _rows.fold<double>(
        0.0, (s, r) => s + r.taxableAmountFor(_rateIncludesGst));
    final totalGst =
        _rows.fold<double>(0.0, (s, r) => s + r.gstAmountFor(_rateIncludesGst));
    final roundedGrand = (subtotal + totalGst).roundToDouble();
    final action = await showDialog<String>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('Accept Sales Voucher?'),
        content: Text(
          'Invoice #${_billNoCtrl.text.trim()} • ${CurrencyFormatter.format(roundedGrand)} (${_rows.length} items)\nPress Enter to Save now, or Preview first.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx, 'cancel'),
            child: const Text('Back (Esc)'),
          ),
          OutlinedButton.icon(
            onPressed: () => Navigator.pop(dlgCtx, 'preview'),
            icon: const Icon(Icons.visibility_outlined, size: 16),
            label: const Text('Preview'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF0F766E)),
            autofocus: true,
            onPressed: () => Navigator.pop(dlgCtx, 'save'),
            child: const Text('Yes, Save (Enter)'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (action == 'preview') {
      await _previewCurrentBill();
    } else if (action == 'save') {
      await _saveBill();
    }
  }

  void _removeZeroStockRows() {
    setState(() {
      final kept = <_SalesDraftRow>[];
      for (final r in _rows) {
        final stock = OrderCatalogService.getLiveStock(
          r.productId,
          variantLabel: r.variantLabel,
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

  void _addCatalogItem(CatalogProduct base, ProductPackVariant? chosenVariant) {
    final chosen =
        chosenVariant ?? (base.hasVariants ? base.variants.first : null);
    final resolved = base.resolveVariant(chosen);
    final key = OrderItem.cartKeyFor(base.id, chosen?.label);
    final idx = _rows.indexWhere((r) => r.itemKey == key);
    if (idx != -1) {
      setState(() {
        final cur = int.tryParse(_rows[idx].csCtrl.text) ?? 0;
        _rows[idx].csCtrl.text = '${cur + 1}';
      });
      _focusAndSelect(_rows[idx].csFocus, _rows[idx].csCtrl);
      return;
    }
    final rowGst = TallyLedgerCatalog.fixedGstForLedger(_salesLedger) ??
        resolved.gstPercent;
    final initialRate = _rateIncludesGst && rowGst > 0
        ? resolved.rate * (1 + rowGst / 100.0)
        : resolved.rate;
    final newRow = _SalesDraftRow(
      productId: base.id,
      productName: base.name,
      variantLabel: chosen?.label,
      company: base.company,
      category: base.category,
      subcategory: base.subcategory,
      packing: resolved.packing,
      unit: resolved.defaultUnit,
      unitsPerCase: resolved.unitsPerCase > 0 ? resolved.unitsPerCase : 24,
      cases: 1,
      units: 0,
      mrp: resolved.mrp,
      rate: initialRate,
      gstPercent: rowGst,
      hsnCode: base.hsnCode.isNotEmpty ? base.hsnCode : (base.code ?? ''),
    );
    setState(() {
      _rows.add(newRow);
      _mobileShowCatalog = false;
    });
    _focusAndSelect(newRow.csFocus, newRow.csCtrl);
  }

  Future<void> _saveBill() async {
    final shop = _selectedShop;
    if (shop == null && widget.sourceOrder == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select an Outlet / Party to bill.')),
      );
      return;
    }
    final validItems = _rows
        .map((r) => r.toLineItem(rateIncludesGst: _rateIncludesGst))
        .where((i) => i.totalUnits > 0)
        .toList();
    if (validItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add at least 1 item with Cases or Units > 0.')),
      );
      return;
    }

    final zeroRateCount = validItems.where((i) => i.rate <= 0.0001).length;
    final previewSub = validItems.fold<double>(0.0, (s, i) => s + i.taxableAmount);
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
              child: Text(previewRounded <= 0.001 ? 'Save ₹0 Bill' : 'Save Anyway'),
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
      final subtotal = validItems.fold<double>(0.0, (s, i) => s + i.taxableAmount);
      final totalGst = validItems.fold<double>(0.0, (s, i) => s + i.gstAmount);
      final exact = subtotal + totalGst;
      final rounded = exact.roundToDouble();
      final roundOff = rounded - exact;

      SalesBillModel result;
      if (widget.existingBill != null) {
        final existing = widget.existingBill!;
        final s = shop;
        final draftUpdate = SalesBillModel(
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
          salesmanName: existing.salesmanName,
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
          order: widget.sourceOrder!,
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
            id: 'sb_${const Uuid().v4()}',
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
            salesmanName: createdBy,
            billDate: _billDate,
            items: validItems,
            subtotal: subtotal,
            totalGst: totalGst,
            roundOff: roundOff,
            grandTotal: rounded,
            pendingBillId: 'pb_sb_${const Uuid().v4()}',
            notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
            createdBy: createdBy,
          ),
        );
      }

      if (!mounted) return;
      if (_autoPrintPdf) {
        await SalesInvoicePdfService.printOrDownloadSalesInvoice(context, result);
      }
      if (mounted) {
        if (widget.onBillSaved != null) {
          widget.onBillSaved!(result);
        }
        if (widget.sourceOrder == null &&
            widget.existingBill == null &&
            widget.onClose == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppTheme.success,
              content: Text(
                'Sales Bill #${result.billNumber} generated (${result.totalUnits} UT) — ready in Delivery Dispatch!',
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

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final routes = provider.allRoutes;
    final routeShops = provider.allShops.where((s) {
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
    if ((_selectedShop == null || !dropdownShops.any((s) => s.id == _selectedShop!.id)) &&
        dropdownShops.isNotEmpty) {
      _selectedShop = dropdownShops.first;
      if (_shopSearchCtrl.text.trim().isEmpty) {
        _shopSearchCtrl.text = provider.formatOutletDisplay(_selectedShop!.name);
      }
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f12): () {
          setState(() => _showDesktopCatalog = !_showDesktopCatalog);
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
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 820;
          if (isWide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_showDesktopCatalog) ...[
                  SizedBox(
                    width: (constraints.maxWidth * 0.36).clamp(300.0, 400.0),
                    child: ErpCatalogBrowserPane(
                      defaultFirm: _firm,
                      isSalesMode: true,
                      onAddNewProduct: () async {
                        await showDialog<void>(
                          context: context,
                          builder: (_) => AddProductDialog(
                            initialFirm: _firm,
                            enableSchemeAndStock: true,
                          ),
                        );
                        if (mounted) setState(() {});
                      },
                      onAddItem: _addCatalogItem,
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: _buildInvoicePane(
                    context,
                    provider,
                    routes,
                    dropdownShops,
                    isWide: true,
                  ),
                ),
              ],
            );
          }

        return Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: () => setState(() => _mobileShowCatalog = true),
                    icon: const Icon(Icons.inventory_2_outlined, size: 16),
                    label: const Text('Catalog'),
                    style: FilledButton.styleFrom(
                      backgroundColor: _mobileShowCatalog
                          ? AppTheme.primaryLight
                          : const Color(0xFFF1F5F9),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: () => setState(() => _mobileShowCatalog = false),
                    icon: const Icon(Icons.receipt_long_rounded, size: 16),
                    label: Text('Invoice (${_rows.length})'),
                    style: FilledButton.styleFrom(
                      backgroundColor: !_mobileShowCatalog
                          ? AppTheme.primaryLight
                          : const Color(0xFFF1F5F9),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _mobileShowCatalog
                  ? ErpCatalogBrowserPane(
                      defaultFirm: _firm,
                      isSalesMode: true,
                      onAddNewProduct: () async {
                        await showDialog<void>(
                          context: context,
                          builder: (_) => AddProductDialog(
                            initialFirm: _firm,
                            enableSchemeAndStock: true,
                          ),
                        );
                        if (mounted) setState(() {});
                      },
                      onAddItem: _addCatalogItem,
                    )
                  : _buildInvoicePane(
                      context,
                      provider,
                      routes,
                      dropdownShops,
                      isWide: false,
                    ),
            ),
          ],
        );
        },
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
    final zeroStockCount = _rows.where((r) {
      final stock = OrderCatalogService.getLiveStock(
        r.productId,
        variantLabel: r.variantLabel,
      );
      return stock <= 0.0001;
    }).length;
    final zeroRateCount = _rows.where((r) => r.rate <= 0.0001 && r.totalUnits > 0).length;

    final subtotal = _rows.fold<double>(
        0.0, (s, r) => s + r.taxableAmountFor(_rateIncludesGst));
    final totalGst = _rows.fold<double>(
        0.0, (s, r) => s + r.gstAmountFor(_rateIncludesGst));
    final exactTotal = subtotal + totalGst;
    final roundedGrand = exactTotal.roundToDouble();
    final activeShopId = _selectedShop?.id ?? widget.sourceOrder?.shopId;
    final partyBal =
        activeShopId != null ? provider.getTotalBalanceForShop(activeShopId) : 0.0;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFCBD5E1)),
      ),
      child: LayoutBuilder(
        builder: (context, sheetConstraints) {
          final isCompactHeight = sheetConstraints.maxHeight.isFinite &&
              sheetConstraints.maxHeight < 560;
          Widget gridSlot(Widget child) => isCompactHeight
              ? SizedBox(height: _rows.isEmpty ? 120 : 210, child: child)
              : Expanded(child: child);

          final sheetColumn = Column(
            mainAxisSize:
                isCompactHeight ? MainAxisSize.min : MainAxisSize.max,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
          // Authentic Tally F8: SALES Voucher Header Ribbon
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: const BoxDecoration(
              color: Color(0xFF0F766E),
              borderRadius: BorderRadius.vertical(top: Radius.circular(11)),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFACC15),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    widget.existingBill != null ? 'F8 : SALES EDIT' : 'F8 : SALES',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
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
                      fontSize: 13,
                      color: Colors.white,
                    ),
                  ),
                ),
                Text(
                  TallyIntegrationService.formatDisplayDate(_billDate),
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFCCFBF1),
                  ),
                ),
                if (zeroStockCount > 0) ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: _removeZeroStockRows,
                    icon: const Icon(Icons.cleaning_services_outlined, size: 13),
                    label: Text(
                      'Remove Zeros ($zeroStockCount)',
                      style: const TextStyle(fontSize: 11),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Color(0xFF5EEAD4)),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ],
                if (widget.onClose != null) ...[
                  const SizedBox(width: 4),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18, color: Colors.white),
                    onPressed: widget.onClose,
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ],
            ),
          ),

          // Tally Voucher Metadata & Party Selection
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 155,
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('sales_firm_$_firm'),
                        initialValue: _firm,
                        isExpanded: true,
                        decoration: _fieldDecoration('Billing Firm'),
                        items: const [
                          DropdownMenuItem(
                            value: 'Purva Enterprises',
                            child: Text('Purva Enterprises', style: TextStyle(fontSize: 11.5)),
                          ),
                          DropdownMenuItem(
                            value: 'Manas Sales',
                            child: Text('Manas Sales', style: TextStyle(fontSize: 11.5)),
                          ),
                        ],
                        onChanged: widget.sourceOrder != null
                            ? null
                            : (v) {
                                if (v == null) return;
                                setState(() {
                                  _firm = v;
                                  if (!_billNoManuallyEdited) {
                                    _billNoCtrl.text =
                                        provider.generateNextSalesInvoiceNumber(_firm);
                                  }
                                });
                              },
                      ),
                    ),
                    SizedBox(
                      width: 130,
                      child: TextField(
                        controller: _billNoCtrl,
                        focusNode: _billNoFocus,
                        textInputAction: TextInputAction.next,
                        onSubmitted: (_) => _focusAndSelect(
                          widget.sourceOrder == null
                              ? _shopSearchFocus
                              : _itemSearchFocus,
                          widget.sourceOrder == null ? _shopSearchCtrl : null,
                        ),
                        onChanged: (_) => _billNoManuallyEdited = true,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                        decoration: _fieldDecoration('Voucher / Bill No'),
                      ),
                    ),
                    SizedBox(
                      width: 126,
                      child: InkWell(
                        onTap: () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: _billDate,
                            firstDate: DateTime(2023),
                            lastDate: DateTime(2030),
                          );
                          if (picked != null) setState(() => _billDate = picked);
                        },
                        child: InputDecorator(
                          decoration: _fieldDecoration('Bill Date'),
                          child: Text(
                            TallyIntegrationService.formatDisplayDate(_billDate),
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 165,
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('sales_ledger_$_salesLedger'),
                        initialValue: _salesLedger,
                        isExpanded: true,
                        decoration: _fieldDecoration('Sales Ledger'),
                        items: TallyLedgerCatalog.salesLedgers
                            .map(
                              (l) => DropdownMenuItem(
                                value: l,
                                child: Text(l, style: const TextStyle(fontSize: 11.5)),
                              ),
                            )
                            .toList(),
                        onChanged: (val) {
                          if (val == null) return;
                          setState(() {
                            _salesLedger = val;
                            final fixedGst = TallyLedgerCatalog.fixedGstForLedger(val);
                            if (fixedGst != null) {
                              for (final r in _rows) {
                                r.gstPercent = fixedGst;
                              }
                            }
                          });
                        },
                      ),
                    ),
                    Tooltip(
                      message:
                          'Excl. GST = Tally Taxable Base Rate (+CGST/SGST added on top)\nIncl. GST = MRP/Customer Rate (Taxable Rate auto back-calculated)',
                      child: FilterChip(
                        key: const ValueKey('sales_rate_mode_chip'),
                        avatar: Icon(
                          _rateIncludesGst
                              ? Icons.percent_rounded
                              : Icons.receipt_long_outlined,
                          size: 14,
                          color: _rateIncludesGst
                              ? Colors.white
                              : const Color(0xFF0F766E),
                        ),
                        label: Text(
                          _rateIncludesGst ? 'Rate: Incl. GST' : 'Rate: Excl. GST',
                          style: TextStyle(
                            fontSize: 11,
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
                        onSelected: (nextIncl) {
                          setState(() {
                            for (final r in _rows) {
                              if (r.gstPercent > 0 && r.rate > 0) {
                                final factor = 1.0 + (r.gstPercent / 100.0);
                                final converted = nextIncl
                                    ? r.rate * factor
                                    : r.rate / factor;
                                r.rateCtrl.text = converted.toStringAsFixed(2);
                              }
                            }
                            _rateIncludesGst = nextIncl;
                          });
                        },
                      ),
                    ),
                    if (widget.sourceOrder == null) ...[
                      SizedBox(
                        width: 140,
                        child: DropdownButtonFormField<String?>(
                          key: ValueKey('sales_route_${_selectedRouteId ?? "all"}'),
                          initialValue: _selectedRouteId,
                          isExpanded: true,
                          decoration: _fieldDecoration('Route / Beat'),
                          items: [
                            const DropdownMenuItem<String?>(
                              value: null,
                              child: Text('All Routes', style: TextStyle(fontSize: 11.5)),
                            ),
                            ...routes.map(
                              (r) => DropdownMenuItem<String?>(
                                value: r.id as String,
                                child: Text(
                                  r.name as String,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11.5),
                                ),
                              ),
                            ),
                          ],
                          onChanged: (val) {
                            setState(() {
                              _selectedRouteId = val;
                              final matching = provider.allShops.where(
                                (s) => val == null || s.routeId == val,
                              );
                              if (matching.isNotEmpty) {
                                _selectedShop = matching.first;
                                _shopSearchCtrl.text = provider.formatOutletDisplay(
                                  _selectedShop!.name,
                                );
                              }
                            });
                          },
                        ),
                      ),
                      SizedBox(
                        width: 265,
                        child: RawAutocomplete<ShopModel>(
                          textEditingController: _shopSearchCtrl,
                          focusNode: _shopSearchFocus,
                          displayStringForOption: (s) =>
                              provider.formatOutletDisplay(s.name),
                          optionsBuilder: (textValue) {
                            final q = textValue.text.trim();
                            if (q.isEmpty) return dropdownShops.take(30);
                            return dropdownShops.where((s) {
                              return MarathiSearchHelper.matches(s.name, q) ||
                                  provider
                                      .formatOutletDisplay(s.name)
                                      .toLowerCase()
                                      .contains(q.toLowerCase()) ||
                                  MarathiSearchHelper.matches(s.routeName, q) ||
                                  s.mobileNumber.contains(q);
                            }).take(30);
                          },
                          onSelected: (shop) {
                            setState(() {
                              _selectedShop = shop;
                              _shopSearchCtrl.text =
                                  provider.formatOutletDisplay(shop.name);
                            });
                            _focusAndSelect(_itemSearchFocus);
                          },
                          fieldViewBuilder: (
                            context,
                            textController,
                            focusNode,
                            onFieldSubmitted,
                          ) {
                            return TextField(
                              key: const ValueKey('sales_party_autocomplete'),
                              controller: textController,
                              focusNode: focusNode,
                              textInputAction: TextInputAction.next,
                              onSubmitted: (_) {
                                onFieldSubmitted();
                                final q = textController.text.trim();
                                final firstMatch = q.isEmpty
                                    ? dropdownShops.firstOrNull
                                    : dropdownShops.where((s) {
                                        return MarathiSearchHelper.matches(s.name, q) ||
                                            provider
                                                .formatOutletDisplay(s.name)
                                                .toLowerCase()
                                                .contains(q.toLowerCase());
                                      }).firstOrNull;
                                if (firstMatch != null) {
                                  setState(() {
                                    _selectedShop = firstMatch;
                                    textController.text =
                                        provider.formatOutletDisplay(firstMatch.name);
                                  });
                                }
                                _focusAndSelect(_itemSearchFocus);
                              },
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                              decoration: _fieldDecoration(
                                'Party A/c Name (Search & Enter)',
                              ).copyWith(
                                suffixIcon: textController.text.isNotEmpty
                                    ? IconButton(
                                        icon: const Icon(Icons.clear, size: 14),
                                        onPressed: () {
                                          textController.clear();
                                          focusNode.requestFocus();
                                        },
                                      )
                                    : null,
                              ),
                            );
                          },
                          optionsViewBuilder: (context, onSelected, options) {
                            final list = options.toList();
                            if (list.isEmpty) return const SizedBox.shrink();
                            return Align(
                              alignment: Alignment.topLeft,
                              child: Material(
                                elevation: 6,
                                borderRadius: BorderRadius.circular(8),
                                child: Container(
                                  width: 310,
                                  constraints: const BoxConstraints(maxHeight: 230),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: const Color(0xFF94A3B8),
                                    ),
                                  ),
                                  child: ListView.separated(
                                    padding: EdgeInsets.zero,
                                    shrinkWrap: true,
                                    itemCount: list.length,
                                    separatorBuilder: (_, _) =>
                                        const Divider(height: 1),
                                    itemBuilder: (context, idx) {
                                      final s = list[idx];
                                      final highlighted =
                                          AutocompleteHighlightedOption.of(
                                                context,
                                              ) ==
                                              idx;
                                      final bal =
                                          provider.getTotalBalanceForShop(s.id);
                                      return InkWell(
                                        onTap: () => onSelected(s),
                                        child: Container(
                                          color: highlighted
                                              ? const Color(0xFFCCFBF1)
                                              : null,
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
                                                      provider
                                                          .formatOutletDisplay(
                                                        s.name,
                                                      ),
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                      ),
                                                    ),
                                                    Text(
                                                      '${s.routeName}${s.mobileNumber.isNotEmpty ? " • ${s.mobileNumber}" : ""}',
                                                      style: const TextStyle(
                                                        fontSize: 10.5,
                                                        color:
                                                            Color(0xFF64748B),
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
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      Tooltip(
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
                          icon: const Icon(Icons.person_add_alt_1_outlined, size: 15),
                          label: const Text(
                            '+ Outlet',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF0F766E),
                            side: const BorderSide(color: Color(0xFF5EEAD4)),
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                      ),
                    ] else
                      InputDecorator(
                        decoration: _fieldDecoration('Party A/c Name'),
                        child: Text(
                          '${provider.formatOutletDisplay(widget.sourceOrder!.shopName)} (${widget.sourceOrder!.routeName})',
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                        ),
                      ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                      decoration: BoxDecoration(
                        color: partyBal > 0
                            ? const Color(0xFFFEF2F2)
                            : const Color(0xFFECFDF5),
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(
                          color: partyBal > 0
                              ? const Color(0xFFFCA5A5)
                              : const Color(0xFF6EE7B7),
                        ),
                      ),
                      child: Text(
                        'Cur Bal: ${CurrencyFormatter.format(partyBal)} Dr',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: partyBal > 0
                              ? const Color(0xFFB91C1C)
                              : const Color(0xFF047857),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TallyStockItemAutocompleteBar(
                  isSales: true,
                  preferredFirm: _firm,
                  focusNode: _itemSearchFocus,
                  refocusOnSelect: false,
                  onItemSelected: _addCatalogItem,
                  onEmptyEnter: _rows.isEmpty ? null : _promptAcceptVoucher,
                  showCatalogPane: _showDesktopCatalog,
                  addNewItemKey: const ValueKey('sales_add_item_btn'),
                  onAddNewItem: () async {
                    final created = await showDialog<CatalogProduct>(
                      context: context,
                      builder: (_) => AddProductDialog(
                        initialFirm: _firm,
                        enableSchemeAndStock: true,
                      ),
                    );
                    if (created != null && mounted) {
                      _addCatalogItem(created, null);
                    } else if (mounted) {
                      setState(() {});
                    }
                  },
                  onToggleCatalogPane: isWide
                      ? () => setState(
                            () => _showDesktopCatalog = !_showDesktopCatalog,
                          )
                      : null,
                ),
                if (zeroRateCount > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: const Color(0xFFFDE68A)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.info_outline, size: 14, color: Color(0xFFD97706)),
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

          // Invoice Lines Grid
          gridSlot(
            _rows.isEmpty
                ? const Center(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.all(14),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.add_shopping_cart_rounded, size: 32, color: Color(0xFF94A3B8)),
                          SizedBox(height: 6),
                          Text(
                            'No items added to Sales Invoice yet',
                            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                          ),
                          SizedBox(height: 3),
                          Text(
                            'Filter by Company, Category, Subcategory & Pack Size on the left and click "+ Add".',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  )
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(10),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        headingRowHeight: 36,
                        dataRowMinHeight: 46,
                        dataRowMaxHeight: 54,
                        columnSpacing: 11,
                        headingRowColor: WidgetStateProperty.all(const Color(0xFFF1F5F9)),
                        columns: const [
                          DataColumn(label: Text('#', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                          DataColumn(label: Text('Item & Pack', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                          DataColumn(label: Text('Live Stk', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                          DataColumn(label: Text('CS', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                          DataColumn(label: Text('UT', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                          DataColumn(label: Text('Tot UT', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                          DataColumn(label: Text('Sale Rate ₹', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                          DataColumn(label: Text('Disc%', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                          DataColumn(label: Text('GST%', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                          DataColumn(label: Text('Amount', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                          DataColumn(label: Text('', style: TextStyle(fontSize: 11.5))),
                        ],
                        rows: List.generate(_rows.length, (i) {
                          final r = _rows[i];
                          final stk = OrderCatalogService.getLiveStock(
                            r.productId,
                            variantLabel: r.variantLabel,
                          );
                          final isOver = r.totalUnits > stk;
                          return DataRow(
                            cells: [
                              DataCell(Text('${i + 1}', style: const TextStyle(fontSize: 11.5))),
                              DataCell(
                                SizedBox(
                                  width: 190,
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        r.displayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                                      ),
                                      Text(
                                        '${r.company} • ${r.unitsPerCase} UT/CS',
                                        style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              DataCell(
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: stk <= 0
                                        ? const Color(0xFFFEE2E2)
                                        : isOver
                                            ? const Color(0xFFFEF3C7)
                                            : const Color(0xFFDCFCE7),
                                    borderRadius: BorderRadius.circular(5),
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
                                _gridInput(
                                  r.csCtrl,
                                  52,
                                  focusNode: r.csFocus,
                                  onSubmitted: () => _focusAndSelect(r.utFocus, r.utCtrl),
                                ),
                              ),
                              DataCell(
                                _gridInput(
                                  r.utCtrl,
                                  52,
                                  focusNode: r.utFocus,
                                  onSubmitted: () => _focusAndSelect(r.rateFocus, r.rateCtrl),
                                ),
                              ),
                              DataCell(
                                Text(
                                  '${r.totalUnits}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12,
                                    color: isOver ? AppTheme.chequeColor : AppTheme.textPrimary,
                                  ),
                                ),
                              ),
                              DataCell(
                                _gridInput(
                                  r.rateCtrl,
                                  68,
                                  decimal: true,
                                  warnZero: r.rate <= 0,
                                  focusNode: r.rateFocus,
                                  onSubmitted: () => _focusAndSelect(r.discFocus, r.discCtrl),
                                ),
                              ),
                              DataCell(
                                _gridInput(
                                  r.discCtrl,
                                  52,
                                  decimal: true,
                                  focusNode: r.discFocus,
                                  nextAction: TextInputAction.done,
                                  onSubmitted: () => _focusAndSelect(_itemSearchFocus),
                                ),
                              ),
                              DataCell(
                                DropdownButton<double>(
                                  value: [0.0, 5.0, 12.0, 18.0, 28.0].contains(r.gstPercent)
                                      ? r.gstPercent
                                      : 0.0,
                                  underline: const SizedBox.shrink(),
                                  isDense: true,
                                  style: const TextStyle(fontSize: 11.5, color: Colors.black),
                                  items: const [0.0, 5.0, 12.0, 18.0, 28.0]
                                      .map((g) => DropdownMenuItem(value: g, child: Text('${g.toInt()}%')))
                                      .toList(),
                                  onChanged: (g) => setState(() => r.gstPercent = g ?? 0.0),
                                ),
                              ),
                              DataCell(
                                Text(
                                  CurrencyFormatter.format(
                                      r.lineTotalFor(_rateIncludesGst)),
                                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
                                ),
                              ),
                              DataCell(
                                IconButton(
                                  icon: const Icon(Icons.delete_outline, color: AppTheme.balanceDueColor, size: 17),
                                  onPressed: () {
                                    setState(() {
                                      r.dispose();
                                      _rows.removeAt(i);
                                    });
                                  },
                                ),
                              ),
                            ],
                          );
                        }),
                      ),
                    ),
                  ),
          ),

          // Tally Ledger Summary Footer & INR Words
          TallyLedgerSummaryFooter(
            isSales: true,
            subtotal: subtotal,
            totalGst: totalGst,
            roundOff: roundedGrand - exactTotal,
            grandTotal: roundedGrand,
            totalCases: _rows.fold<int>(0, (s, r) => s + r.cases),
            totalLooseUnits: _rows.fold<int>(0, (s, r) => s + r.units),
            totalUnits: _rows.fold<int>(0, (s, r) => s + r.totalUnits),
            leadingActions: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('sales_builder_preview_btn'),
                  onPressed: _rows.isEmpty ? null : _previewCurrentBill,
                  icon: const Icon(Icons.visibility_outlined, size: 15),
                  label: const Text('Preview', style: TextStyle(fontSize: 11.5)),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  ),
                ),
                const SizedBox(width: 6),
                Checkbox(
                  value: _autoPrintPdf,
                  onChanged: (v) => setState(() => _autoPrintPdf = v ?? false),
                ),
                const Text(
                  'Print GST 2-Up PDF',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                ),
              ],
            ),
            primaryAction: FilledButton.icon(
              key: const ValueKey('save_sales_bill_button'),
              onPressed: _saving ? null : _saveBill,
              icon: _saving
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.check_circle_outline, size: 17),
              label: Text(
                widget.existingBill != null
                    ? 'Update Sales Bill & Adjust Stock'
                    : 'Generate Sales Bill & Deduct Stock',
              ),
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.primary,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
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

  InputDecoration _fieldDecoration(String label) => InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(fontSize: 11),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
      );

  Widget _gridInput(
    TextEditingController ctrl,
    double width, {
    bool decimal = false,
    bool warnZero = false,
    FocusNode? focusNode,
    TextInputAction nextAction = TextInputAction.next,
    VoidCallback? onSubmitted,
  }) =>
      SizedBox(
        width: width,
        height: 34,
        child: TextField(
          controller: ctrl,
          focusNode: focusNode,
          textInputAction: nextAction,
          keyboardType: TextInputType.numberWithOptions(decimal: decimal),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => onSubmitted?.call(),
          textAlign: TextAlign.right,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: warnZero ? const Color(0xFFB45309) : Colors.black,
          ),
          decoration: InputDecoration(
            isDense: true,
            filled: warnZero,
            fillColor: warnZero ? const Color(0xFFFFFBEB) : null,
            contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
          ),
        ),
      );
}

class _SalesDraftRow {
  final String productId;
  final String productName;
  final String? variantLabel;
  final String company;
  final String category;
  final String subcategory;
  final String packing;
  final String unit;
  final int unitsPerCase;
  final double mrp;
  final String hsnCode;
  double gstPercent;

  final TextEditingController csCtrl;
  final TextEditingController utCtrl;
  final TextEditingController rateCtrl;
  final TextEditingController discCtrl;
  final FocusNode csFocus = FocusNode();
  final FocusNode utFocus = FocusNode();
  final FocusNode rateFocus = FocusNode();
  final FocusNode discFocus = FocusNode();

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
    required this.gstPercent,
    double discountPercent = 0.0,
    this.hsnCode = '',
  })  : csCtrl = TextEditingController(text: '$cases'),
        utCtrl = TextEditingController(text: '$units'),
        rateCtrl = TextEditingController(text: rate > 0 ? rate.toStringAsFixed(2) : '0'),
        discCtrl = TextEditingController(
          text: discountPercent > 0 ? discountPercent.toStringAsFixed(1) : '0',
        );

  factory _SalesDraftRow.fromLineItem(ErpBillLineItem it) => _SalesDraftRow(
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
        rate: it.rate,
        gstPercent: it.gstPercent,
        discountPercent: it.discountPercent,
        hsnCode: it.hsnCode,
      );

  String get itemKey => OrderItem.cartKeyFor(productId, variantLabel);
  String get displayName =>
      (variantLabel != null &&
              variantLabel!.trim().isNotEmpty &&
              !productName.contains('(${variantLabel!.trim()})'))
          ? '$productName ($variantLabel)'
          : productName;

  int get cases => int.tryParse(csCtrl.text.trim()) ?? 0;
  int get units => int.tryParse(utCtrl.text.trim()) ?? 0;
  int get totalUnits => (cases * (unitsPerCase > 0 ? unitsPerCase : 1)) + units;
  double get rate => double.tryParse(rateCtrl.text.trim()) ?? 0.0;
  double get disc => (double.tryParse(discCtrl.text.trim()) ?? 0.0).clamp(0.0, 100.0);

  double taxableUnitRate(bool rateIncludesGst) {
    if (rateIncludesGst && gstPercent > 0) {
      return rate / (1.0 + (gstPercent / 100.0));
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
        rate: taxableUnitRate(rateIncludesGst),
        discountPercent: disc,
        gstPercent: gstPercent,
        hsnCode: hsnCode,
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
  }
}
