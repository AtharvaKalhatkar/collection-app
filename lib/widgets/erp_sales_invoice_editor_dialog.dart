import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../models/shop_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../services/sales_invoice_pdf_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/theme.dart';

class ErpSalesInvoiceEditorDialog extends StatefulWidget {
  final SalesOrderModel? sourceOrder;
  final Map<String, int>? initialAllocatedUnits;

  const ErpSalesInvoiceEditorDialog({
    super.key,
    this.sourceOrder,
    this.initialAllocatedUnits,
  });

  static Future<SalesBillModel?> show(
    BuildContext context, {
    SalesOrderModel? sourceOrder,
    Map<String, int>? initialAllocatedUnits,
  }) {
    return showDialog<SalesBillModel>(
      context: context,
      builder: (_) => ErpSalesInvoiceEditorDialog(
        sourceOrder: sourceOrder,
        initialAllocatedUnits: initialAllocatedUnits,
      ),
    );
  }

  @override
  State<ErpSalesInvoiceEditorDialog> createState() =>
      _ErpSalesInvoiceEditorDialogState();
}

class _ErpSalesInvoiceEditorDialogState
    extends State<ErpSalesInvoiceEditorDialog> {
  final _billNoCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _addSearchCtrl = TextEditingController();

  late String _firm;
  DateTime _billDate = DateTime.now();
  ShopModel? _selectedShop;
  bool _saving = false;
  bool _autoPrintPdf = false;
  String _addQuery = '';
  final List<_SalesDraftRow> _rows = [];

  @override
  void initState() {
    super.initState();
    final provider = context.read<CollectionProvider>();
    final order = widget.sourceOrder;
    _firm = order?.firm ?? OrderCatalogService.purva;
    _billNoCtrl.text = provider.generateNextSalesInvoiceNumber(_firm);
    if (order != null) {
      _selectedShop = provider.getShopById(order.shopId);
      _notesCtrl.text = order.notes ?? '';
      final items = provider.buildBillItemsFromOrder(
        order,
        allocatedUnitsByItemKey: widget.initialAllocatedUnits,
        removeZeros: false,
      );
      for (final it in items) {
        _rows.add(_SalesDraftRow.fromLineItem(it));
      }
    } else if (provider.allShops.isNotEmpty) {
      _selectedShop = provider.allShops.first;
    }
  }

  @override
  void dispose() {
    _billNoCtrl.dispose();
    _notesCtrl.dispose();
    _addSearchCtrl.dispose();
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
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

  void _addProductRow(CatalogProduct base) {
    final chosen = base.hasVariants ? base.variants.first : null;
    final resolved = base.resolveVariant(chosen);
    final key = OrderItem.cartKeyFor(base.id, chosen?.label);
    final idx = _rows.indexWhere((r) => r.itemKey == key);
    if (idx != -1) {
      setState(() {
        final cur = int.tryParse(_rows[idx].csCtrl.text) ?? 0;
        _rows[idx].csCtrl.text = '${cur + 1}';
      });
      return;
    }
    setState(() {
      _rows.add(_SalesDraftRow(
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
        rate: resolved.rate,
        gstPercent: resolved.gstPercent,
      ));
    });
  }

  Future<void> _saveBill() async {
    final shop = _selectedShop;
    if (shop == null && widget.sourceOrder == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select an Outlet to bill.')),
      );
      return;
    }
    final validItems = _rows
        .map((r) => r.toLineItem())
        .where((i) => i.totalUnits > 0)
        .toList();
    if (validItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Invoice has zero billable items.')),
      );
      return;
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
      if (widget.sourceOrder != null) {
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
      if (mounted) Navigator.pop(context, result);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error saving Sales Bill: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final shops = provider.allShops;
    final zeroCount = _rows.where((r) {
      final stock = OrderCatalogService.getLiveStock(
        r.productId,
        variantLabel: r.variantLabel,
      );
      return stock <= 0.0001;
    }).length;

    final subtotal = _rows.fold<double>(0.0, (s, r) => s + r.taxableAmount);
    final gst = _rows.fold<double>(0.0, (s, r) => s + r.gstAmount);
    final grand = (subtotal + gst).roundToDouble();
    final quickProducts = widget.sourceOrder == null
        ? OrderCatalogService.getProducts(firm: _firm, query: _addQuery).take(12).toList()
        : const <CatalogProduct>[];

    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1060, maxHeight: 760),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.receipt_long_rounded, color: AppTheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.sourceOrder != null
                          ? 'Convert Order #${widget.sourceOrder!.orderNumber} → Sales Bill'
                          : 'Create New Sales Bill (Direct Invoice)',
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                    ),
                  ),
                  if (zeroCount > 0)
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFDC2626),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: _removeZeroStockRows,
                      icon: const Icon(Icons.cleaning_services_rounded, size: 16),
                      label: Text('Remove Zeros ($zeroCount)'),
                    ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 205,
                    child: DropdownButtonFormField<String>(
                      initialValue: _firm,
                      isExpanded: true,
                      isDense: true,
                      decoration: const InputDecoration(labelText: 'Firm', border: OutlineInputBorder()),
                      items: const [
                        DropdownMenuItem(value: OrderCatalogService.purva, child: Text('Purva Enterprises', overflow: TextOverflow.ellipsis)),
                        DropdownMenuItem(value: OrderCatalogService.manas, child: Text('Manas Sales', overflow: TextOverflow.ellipsis)),
                      ],
                      onChanged: widget.sourceOrder != null
                          ? null
                          : (v) {
                              if (v != null) {
                                setState(() {
                                  _firm = v;
                                  _billNoCtrl.text = provider.generateNextSalesInvoiceNumber(_firm);
                                });
                              }
                            },
                    ),
                  ),
                  SizedBox(
                    width: 170,
                    child: TextField(
                      controller: _billNoCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Invoice No',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  if (widget.sourceOrder != null)
                    Chip(
                      avatar: const Icon(Icons.storefront, size: 16),
                      label: Text('${widget.sourceOrder!.shopName} (${widget.sourceOrder!.routeName})'),
                    )
                  else
                    SizedBox(
                      width: 280,
                      child: DropdownButtonFormField<String>(
                        initialValue: _selectedShop?.id,
                        isExpanded: true,
                        isDense: true,
                        decoration: const InputDecoration(labelText: 'Outlet / Customer', border: OutlineInputBorder()),
                        items: shops
                            .map((s) => DropdownMenuItem(
                                  value: s.id,
                                  child: Text('${s.name} (${s.routeName})', overflow: TextOverflow.ellipsis),
                                ))
                            .toList(),
                        onChanged: (id) {
                          if (id == null) return;
                          setState(() => _selectedShop = provider.getShopById(id));
                        },
                      ),
                    ),
                  SizedBox(
                    width: 150,
                    child: InkWell(
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: _billDate,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2035),
                        );
                        if (picked != null) setState(() => _billDate = picked);
                      },
                      child: InputDecorator(
                        decoration: const InputDecoration(
                          labelText: 'Bill Date',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        child: Text(DateFormat('dd MMM yyyy').format(_billDate)),
                      ),
                    ),
                  ),
                ],
              ),
              if (widget.sourceOrder == null) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: _addSearchCtrl,
                  decoration: const InputDecoration(
                    hintText: 'Search catalog to add items...',
                    prefixIcon: Icon(Icons.search, size: 18),
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (v) => setState(() => _addQuery = v),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: quickProducts
                      .map((p) => ActionChip(
                            label: Text(p.name, style: const TextStyle(fontSize: 11.5)),
                            onPressed: () => _addProductRow(p),
                          ))
                      .toList(),
                ),
              ],
              const SizedBox(height: 10),
              Expanded(
                child: _rows.isEmpty
                    ? const Center(child: Text('No items on this bill.'))
                    : SingleChildScrollView(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            columnSpacing: 12,
                            headingRowHeight: 36,
                            dataRowMinHeight: 46,
                            dataRowMaxHeight: 56,
                            headingRowColor: WidgetStateProperty.all(const Color(0xFFF1F5F9)),
                            columns: const [
                              DataColumn(label: Text('Item / Variant', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                              DataColumn(label: Text('Live Stk', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                              DataColumn(label: Text('CS', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                              DataColumn(label: Text('UT', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                              DataColumn(label: Text('Tot UT', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                              DataColumn(label: Text('Sale Rate', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                              DataColumn(label: Text('Disc%', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                              DataColumn(label: Text('GST%', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                              DataColumn(label: Text('Amount', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                              DataColumn(label: Text('', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                            ],
                            rows: [
                              for (int i = 0; i < _rows.length; i++)
                                _buildSalesRow(i, _rows[i]),
                            ],
                          ),
                        ),
                      ),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Wrap(
                  spacing: 14,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Checkbox(
                          value: _autoPrintPdf,
                          onChanged: (v) => setState(() => _autoPrintPdf = v ?? false),
                        ),
                        const Text('Print GST Invoice PDF immediately', style: TextStyle(fontSize: 12.5)),
                      ],
                    ),
                    Text(
                      'Taxable: ${CurrencyFormatter.format(subtotal)}  •  GST: ${CurrencyFormatter.format(gst)}  •  Bill Total: ${CurrencyFormatter.format(grand)}',
                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                      ),
                      onPressed: _saving ? null : _saveBill,
                      icon: const Icon(Icons.check_circle_outline, size: 18),
                      label: Text(_saving ? 'Generating...' : 'Generate Sales Bill & Deduct Stock'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  DataRow _buildSalesRow(int index, _SalesDraftRow row) {
    final stock = OrderCatalogService.getLiveStock(
      row.productId,
      variantLabel: row.variantLabel,
    );
    final isZero = stock <= 0.0001;
    final isShort = stock > 0 && row.totalUnits > stock;

    return DataRow(
      color: isZero
          ? WidgetStateProperty.all(const Color(0xFFFEF2F2))
          : (isShort ? WidgetStateProperty.all(const Color(0xFFFFFBEB)) : null),
      cells: [
        DataCell(
          SizedBox(
            width: 190,
            child: Text(row.displayName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
          ),
        ),
        DataCell(
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: isZero
                  ? const Color(0xFFFEE2E2)
                  : (isShort ? const Color(0xFFFEF3C7) : const Color(0xFFDCFCE7)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              '${stock.toInt()} UT',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: isZero
                    ? const Color(0xFFB91C1C)
                    : (isShort ? const Color(0xFFB45309) : const Color(0xFF15803D)),
              ),
            ),
          ),
        ),
        DataCell(_miniNum(row.csCtrl, 52)),
        DataCell(_miniNum(row.utCtrl, 52)),
        DataCell(Text('${row.totalUnits}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
        DataCell(_miniNum(row.rateCtrl, 68, decimal: true)),
        DataCell(_miniNum(row.discCtrl, 52, decimal: true)),
        DataCell(
          DropdownButton<double>(
            value: const [0.0, 5.0, 12.0, 18.0, 28.0].contains(row.gstPercent)
                ? row.gstPercent
                : 0.0,
            isDense: true,
            items: const [0.0, 5.0, 12.0, 18.0, 28.0]
                .map((g) => DropdownMenuItem(value: g, child: Text('${g.toInt()}%', style: const TextStyle(fontSize: 11.5))))
                .toList(),
            onChanged: (v) {
              if (v != null) setState(() => row.gstPercent = v);
            },
          ),
        ),
        DataCell(Text(CurrencyFormatter.format(row.lineTotal), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12))),
        DataCell(
          IconButton(
            icon: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
            onPressed: () {
              setState(() {
                _rows[index].dispose();
                _rows.removeAt(index);
              });
            },
          ),
        ),
      ],
    );
  }

  Widget _miniNum(TextEditingController ctrl, double w, {bool decimal = false}) => SizedBox(
        width: w,
        child: TextField(
          controller: ctrl,
          keyboardType: TextInputType.numberWithOptions(decimal: decimal),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          decoration: const InputDecoration(
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 7),
            border: OutlineInputBorder(),
          ),
          onChanged: (_) => setState(() {}),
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
  double gstPercent;

  final TextEditingController csCtrl;
  final TextEditingController utCtrl;
  final TextEditingController rateCtrl;
  final TextEditingController discCtrl;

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
  })  : csCtrl = TextEditingController(text: '$cases'),
        utCtrl = TextEditingController(text: '$units'),
        rateCtrl = TextEditingController(text: rate > 0 ? rate.toStringAsFixed(2) : '0'),
        discCtrl = TextEditingController(text: discountPercent > 0 ? discountPercent.toStringAsFixed(1) : '0');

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
      );

  String get itemKey => OrderItem.cartKeyFor(productId, variantLabel);
  String get displayName =>
      (variantLabel != null && variantLabel!.trim().isNotEmpty && !productName.contains('(${variantLabel!.trim()})'))
          ? '$productName ($variantLabel)'
          : productName;

  int get cases => int.tryParse(csCtrl.text.trim()) ?? 0;
  int get units => int.tryParse(utCtrl.text.trim()) ?? 0;
  int get totalUnits => (cases * (unitsPerCase > 0 ? unitsPerCase : 1)) + units;
  double get rate => double.tryParse(rateCtrl.text.trim()) ?? 0.0;
  double get disc => (double.tryParse(discCtrl.text.trim()) ?? 0.0).clamp(0.0, 100.0);
  double get taxableAmount => (totalUnits * rate) * (1 - disc / 100.0);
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
        rate: rate,
        discountPercent: disc,
        gstPercent: gstPercent,
      );

  void dispose() {
    csCtrl.dispose();
    utCtrl.dispose();
    rateCtrl.dispose();
    discCtrl.dispose();
  }
}
