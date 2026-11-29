import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/theme.dart';
import 'add_product_dialog.dart';
import 'clean_ui.dart';

class ErpPurchaseBillPanel extends StatefulWidget {
  const ErpPurchaseBillPanel({super.key});

  @override
  State<ErpPurchaseBillPanel> createState() => _ErpPurchaseBillPanelState();
}

class _ErpPurchaseBillPanelState extends State<ErpPurchaseBillPanel> {
  final _billNoCtrl = TextEditingController();
  final _supplierCtrl = TextEditingController();
  final _supplierPhoneCtrl = TextEditingController();
  final _supplierGstCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _productSearchCtrl = TextEditingController();

  String _firm = OrderCatalogService.purva;
  DateTime _purchaseDate = DateTime.now();
  String _searchQuery = '';
  bool _saving = false;
  final List<_PurchaseDraftRow> _rows = [];

  @override
  void initState() {
    super.initState();
    _billNoCtrl.text = 'PUR-${DateFormat('yyMMdd-HHmm').format(DateTime.now())}';
  }

  @override
  void dispose() {
    _billNoCtrl.dispose();
    _supplierCtrl.dispose();
    _supplierPhoneCtrl.dispose();
    _supplierGstCtrl.dispose();
    _notesCtrl.dispose();
    _productSearchCtrl.dispose();
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  void _addProductToDraft(CatalogProduct base, [ProductPackVariant? variant]) {
    final chosen = base.hasVariants ? (variant ?? base.variants.first) : null;
    final resolved = base.resolveVariant(chosen);
    final key = OrderItem.cartKeyFor(base.id, chosen?.label);
    final existingIdx = _rows.indexWhere((r) => r.itemKey == key);
    if (existingIdx != -1) {
      setState(() {
        final curCases = int.tryParse(_rows[existingIdx].csCtrl.text) ?? 0;
        _rows[existingIdx].csCtrl.text = '${curCases + 1}';
      });
      return;
    }

    setState(() {
      _rows.add(_PurchaseDraftRow(
        productId: base.id,
        productName: base.name,
        variantLabel: chosen?.label,
        availableVariants: base.variants,
        company: base.company,
        category: base.category,
        subcategory: base.subcategory,
        packing: resolved.packing,
        unit: resolved.defaultUnit,
        unitsPerCase: resolved.unitsPerCase > 0 ? resolved.unitsPerCase : 24,
        purchaseRate: resolved.purchaseRate > 0 ? resolved.purchaseRate : 0.0,
        saleRate: resolved.rate > 0 ? resolved.rate : 0.0,
        mrp: resolved.mrp > 0 ? resolved.mrp : 0.0,
        gstPercent: resolved.gstPercent,
        initialCases: 1,
      ));
    });
  }

  Future<void> _savePurchaseBill() async {
    if (_rows.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add at least one item to save Purchase Bill.')),
      );
      return;
    }
    final supplier = _supplierCtrl.text.trim().isEmpty
        ? 'Company Direct Supplier'
        : _supplierCtrl.text.trim();
    final billNo = _billNoCtrl.text.trim().isEmpty
        ? 'PUR-${DateFormat('yyMMdd-HHmm').format(DateTime.now())}'
        : _billNoCtrl.text.trim();

    final items = <ErpBillLineItem>[];
    final saleRateOverrides = <String, double>{};
    final mrpOverrides = <String, double>{};

    for (final row in _rows) {
      final line = row.toLineItem();
      if (line.totalUnits <= 0) continue;
      items.add(line);
      final sRate = double.tryParse(row.sRateCtrl.text.trim()) ?? 0.0;
      final mrpVal = double.tryParse(row.mrpCtrl.text.trim()) ?? 0.0;
      if (sRate > 0) saleRateOverrides[line.itemKey] = sRate;
      if (mrpVal > 0) mrpOverrides[line.itemKey] = mrpVal;
    }

    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter Cases or Units (> 0) for at least one item.')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final subtotal = items.fold<double>(0.0, (s, i) => s + i.taxableAmount);
      final totalGst = items.fold<double>(0.0, (s, i) => s + i.gstAmount);
      final exactTotal = subtotal + totalGst;
      final roundedTotal = exactTotal.roundToDouble();
      final roundOff = roundedTotal - exactTotal;

      final auth = context.read<AuthProvider>();
      final provider = context.read<CollectionProvider>();
      final draft = PurchaseBillModel(
        id: 'pbill_${const Uuid().v4()}',
        billNumber: billNo,
        firm: _firm,
        supplierName: supplier,
        supplierGst: _supplierGstCtrl.text.trim(),
        supplierPhone: _supplierPhoneCtrl.text.trim(),
        purchaseDate: _purchaseDate,
        items: items,
        subtotal: subtotal,
        totalGst: totalGst,
        roundOff: roundOff,
        grandTotal: roundedTotal,
        notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
        createdBy: auth.currentUser?.plainName ?? 'Office Staff',
        stockPosted: true,
      );

      await provider.savePurchaseBill(
        draft,
        saleRateOverridesByItemKey: saleRateOverrides,
        mrpOverridesByItemKey: mrpOverrides,
      );

      if (!mounted) return;
      for (final r in _rows) {
        r.dispose();
      }
      setState(() {
        _rows.clear();
        _supplierCtrl.clear();
        _supplierPhoneCtrl.clear();
        _supplierGstCtrl.clear();
        _notesCtrl.clear();
        _billNoCtrl.text = 'PUR-${DateFormat('yyMMdd-HHmm').format(DateTime.now())}';
        _saving = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Purchase Bill #$billNo saved • +${draft.totalUnits} units added to stock!',
          ),
          backgroundColor: const Color(0xFF15803D),
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error saving purchase bill: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final catalogItems = OrderCatalogService.getProducts(
      firm: _firm,
      query: _searchQuery,
    );
    final quickPickItems = catalogItems.take(18).toList();

    final subtotal = _rows.fold<double>(0.0, (s, r) => s + r.taxableAmount);
    final gstSum = _rows.fold<double>(0.0, (s, r) => s + r.gstAmount);
    final totalAmt = (subtotal + gstSum).roundToDouble();
    final totalUnits = _rows.fold<int>(0, (s, r) => s + r.totalUnits);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 980;
        final historyList = _buildPurchaseHistory(provider);
        final editorCard = _buildEditorCard(
          quickPickItems: quickPickItems,
          subtotal: subtotal,
          gstSum: gstSum,
          totalAmt: totalAmt,
          totalUnits: totalUnits,
        );

        if (isWide) {
          return Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 7, child: editorCard),
                const SizedBox(width: 14),
                Expanded(flex: 4, child: historyList),
              ],
            ),
          );
        }

        return SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              editorCard,
              const SizedBox(height: 14),
              historyList,
            ],
          ),
        );
      },
    );
  }

  Widget _buildEditorCard({
    required List<CatalogProduct> quickPickItems,
    required double subtotal,
    required double gstSum,
    required double totalAmt,
    required int totalUnits,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.add_shopping_cart_rounded, color: AppTheme.purvaPrimary),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'New Purchase Bill (Stock Inward & Rates)',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
              TextButton.icon(
                onPressed: () async {
                  await showDialog(
                    context: context,
                    builder: (_) => const AddProductDialog(),
                  );
                  if (mounted) setState(() {});
                },
                icon: const Icon(Icons.add_box_outlined, size: 18),
                label: const Text('New Product'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 205,
                child: DropdownButtonFormField<String>(
                  initialValue: _firm,
                  isExpanded: true,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'Firm',
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                  ),
                  items: const [
                    DropdownMenuItem(value: OrderCatalogService.purva, child: Text('Purva Enterprises', overflow: TextOverflow.ellipsis)),
                    DropdownMenuItem(value: OrderCatalogService.manas, child: Text('Manas Sales', overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _firm = v);
                  },
                ),
              ),
              SizedBox(
                width: 185,
                child: TextField(
                  controller: _billNoCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Purchase Invoice No',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              SizedBox(
                width: 220,
                child: TextField(
                  controller: _supplierCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Supplier / Company Name',
                    hintText: 'e.g. Dabur India / Wipro',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              SizedBox(
                width: 155,
                child: InkWell(
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: _purchaseDate,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2035),
                    );
                    if (picked != null) setState(() => _purchaseDate = picked);
                  },
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: 'Bill Date',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    child: Text(DateFormat('dd MMM yyyy').format(_purchaseDate)),
                  ),
                ),
              ),
              SizedBox(
                width: 160,
                child: TextField(
                  controller: _supplierGstCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Supplier GSTIN (Opt)',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _productSearchCtrl,
            decoration: InputDecoration(
              hintText: 'Search SKU or Dabur item (e.g. dabur amla, santoor, fena) to add to Purchase...',
              prefixIcon: const Icon(Icons.search, size: 19),
              suffixIcon: _searchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, size: 18),
                      onPressed: () {
                        _productSearchCtrl.clear();
                        setState(() => _searchQuery = '');
                      },
                    )
                  : null,
              filled: true,
              fillColor: const Color(0xFFF8FAFC),
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onChanged: (v) => setState(() => _searchQuery = v),
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: quickPickItems.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(8.0),
                    child: Text('No products match search query.'),
                  )
                : Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: quickPickItems.map((p) {
                      final stockTag = p.hasVariants
                          ? p.variants.fold<double>(0.0, (s, v) => s + v.stock).toInt()
                          : p.stock.toInt();
                      return ActionChip(
                        avatar: SizedBox(
                          width: 22,
                          height: 22,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: CatalogProductImage(
                              photoBase64: p.photoBase64,
                              photoUrl: p.photoUrl,
                              cacheWidth: 64,
                              iconSize: 16,
                            ),
                          ),
                        ),
                        label: Text(
                          '${p.name} (Stk: $stockTag)',
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                        ),
                        onPressed: () => _addProductToDraft(p),
                      );
                    }).toList(),
                  ),
          ),
          const SizedBox(height: 12),
          if (_rows.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: const Column(
                children: [
                  Icon(Icons.inventory_2_outlined, size: 36, color: Color(0xFF94A3B8)),
                  SizedBox(height: 6),
                  Text(
                    'Click any product chip above to add line items, enter Cases/Units, Purchase Rate, Sale Rate & GST%',
                    style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            )
          else ...[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columnSpacing: 12,
                headingRowHeight: 38,
                dataRowMinHeight: 48,
                dataRowMaxHeight: 58,
                headingRowColor: WidgetStateProperty.all(const Color(0xFFF1F5F9)),
                columns: const [
                  DataColumn(label: Text('Product & Pack', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                  DataColumn(label: Text('CS', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                  DataColumn(label: Text('UT', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                  DataColumn(label: Text('Tot UT', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                  DataColumn(label: Text('P.Rate', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                  DataColumn(label: Text('MRP', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                  DataColumn(label: Text('Sale Rate', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                  DataColumn(label: Text('GST%', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                  DataColumn(label: Text('Line Total', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                  DataColumn(label: Text('', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                ],
                rows: [
                  for (int idx = 0; idx < _rows.length; idx++)
                    _buildPurchaseDataRow(idx, _rows[idx]),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF0FDF4),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFBBF7D0)),
              ),
              child: Wrap(
                spacing: 16,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Total Stock In: +$totalUnits Units (${_rows.length} lines)',
                    style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF166534)),
                  ),
                  Text(
                    'Taxable: ${CurrencyFormatter.format(subtotal)}  •  GST: ${CurrencyFormatter.format(gstSum)}  •  Grand Total: ${CurrencyFormatter.format(totalAmt)}',
                    style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14, color: Color(0xFF14532D)),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF15803D),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                    ),
                    onPressed: _saving ? null : _savePurchaseBill,
                    icon: const Icon(Icons.save_rounded, size: 18),
                    label: Text(
                      _saving ? 'Saving...' : 'Save Purchase Bill & Stock In',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  DataRow _buildPurchaseDataRow(int index, _PurchaseDraftRow row) {
    return DataRow(
      cells: [
        DataCell(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 170,
                child: Text(
                  row.productName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                ),
              ),
              if (row.availableVariants.isNotEmpty) ...[
                const SizedBox(width: 6),
                DropdownButton<String>(
                  value: row.variantLabel ?? row.availableVariants.first.label,
                  isDense: true,
                  items: row.availableVariants
                      .map((v) => DropdownMenuItem(
                            value: v.label,
                            child: Text('${v.label} (${v.unitsPerCase}U)', style: const TextStyle(fontSize: 11)),
                          ))
                      .toList(),
                  onChanged: (val) {
                    if (val == null) return;
                    final v = row.availableVariants.firstWhere((e) => e.label == val);
                    setState(() {
                      row.variantLabel = v.label;
                      row.unitsPerCase = v.unitsPerCase > 0 ? v.unitsPerCase : 24;
                      row.packing = v.label;
                      if (v.purchaseRate > 0) row.pRateCtrl.text = v.purchaseRate.toStringAsFixed(2);
                      if (v.rate > 0) row.sRateCtrl.text = v.rate.toStringAsFixed(2);
                      if (v.mrp > 0) row.mrpCtrl.text = v.mrp.toStringAsFixed(2);
                      if (v.gstPercent > 0) row.gstPercent = v.gstPercent;
                    });
                  },
                ),
              ],
            ],
          ),
        ),
        DataCell(_numField(row.csCtrl, width: 52)),
        DataCell(_numField(row.utCtrl, width: 52)),
        DataCell(Text('${row.totalUnits}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12))),
        DataCell(_numField(row.pRateCtrl, width: 68, decimal: true)),
        DataCell(_numField(row.mrpCtrl, width: 62, decimal: true)),
        DataCell(_numField(row.sRateCtrl, width: 68, decimal: true)),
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

  Widget _numField(TextEditingController ctrl, {double width = 60, bool decimal = false}) {
    return SizedBox(
      width: width,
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

  Widget _buildPurchaseHistory(CollectionProvider provider) {
    final list = provider.purchaseBills;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.history_rounded, color: AppTheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Purchase Register (${list.length})',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (list.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text(
                  'No purchase bills recorded yet.\nSave your first Purchase Bill to post stock!',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                ),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: list.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (ctx, i) {
                final b = list[i];
                return Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${b.supplierName} • #${b.billNumber}',
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            CurrencyFormatter.format(b.grandTotal),
                            style: const TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF15803D)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${b.firm} • ${DateFormat('dd MMM yyyy').format(b.purchaseDate)} • +${b.totalUnits} UT (${b.items.length} SKUs)',
                              style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569)),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Delete & Reverse Stock',
                            icon: const Icon(Icons.delete_outline, size: 17, color: Colors.red),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            onPressed: () => provider.deletePurchaseBill(b.id, reverseStock: true),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _PurchaseDraftRow {
  final String productId;
  final String productName;
  String? variantLabel;
  final List<ProductPackVariant> availableVariants;
  final String company;
  final String category;
  final String subcategory;
  String packing;
  final String unit;
  int unitsPerCase;
  double gstPercent;

  final TextEditingController csCtrl;
  final TextEditingController utCtrl;
  final TextEditingController pRateCtrl;
  final TextEditingController mrpCtrl;
  final TextEditingController sRateCtrl;

  _PurchaseDraftRow({
    required this.productId,
    required this.productName,
    this.variantLabel,
    this.availableVariants = const [],
    required this.company,
    required this.category,
    required this.subcategory,
    required this.packing,
    required this.unit,
    required this.unitsPerCase,
    required double purchaseRate,
    required double saleRate,
    required double mrp,
    required this.gstPercent,
    int initialCases = 1,
  })  : csCtrl = TextEditingController(text: '$initialCases'),
        utCtrl = TextEditingController(text: '0'),
        pRateCtrl = TextEditingController(text: purchaseRate > 0 ? purchaseRate.toStringAsFixed(2) : ''),
        mrpCtrl = TextEditingController(text: mrp > 0 ? mrp.toStringAsFixed(2) : ''),
        sRateCtrl = TextEditingController(text: saleRate > 0 ? saleRate.toStringAsFixed(2) : '');

  String get itemKey => OrderItem.cartKeyFor(productId, variantLabel);
  int get cases => int.tryParse(csCtrl.text.trim()) ?? 0;
  int get units => int.tryParse(utCtrl.text.trim()) ?? 0;
  int get totalUnits => (cases * (unitsPerCase > 0 ? unitsPerCase : 1)) + units;
  double get pRate => double.tryParse(pRateCtrl.text.trim()) ?? 0.0;
  double get mrp => double.tryParse(mrpCtrl.text.trim()) ?? 0.0;
  double get taxableAmount => totalUnits * pRate;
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
        rate: pRate,
        gstPercent: gstPercent,
      );

  void dispose() {
    csCtrl.dispose();
    utCtrl.dispose();
    pRateCtrl.dispose();
    mrpCtrl.dispose();
    sRateCtrl.dispose();
  }
}
