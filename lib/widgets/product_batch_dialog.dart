import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/order_model.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../utils/confirm_delete_helper.dart';
import '../utils/theme.dart';

/// Shared Batch & Rate Manager dialog for products whose Purchase / Sale rate
/// keeps changing across arrivals (e.g., ₹9.00, ₹9.30, ₹7.00 batches of the same SKU).
class ProductBatchManagerDialog extends StatefulWidget {
  final CatalogProduct product;

  const ProductBatchManagerDialog({
    super.key,
    required this.product,
  });

  static Future<CatalogProduct?> show(
    BuildContext context, {
    required CatalogProduct product,
  }) =>
      showDialog<CatalogProduct>(
        context: context,
        builder: (_) => ProductBatchManagerDialog(product: product),
      );

  @override
  State<ProductBatchManagerDialog> createState() =>
      _ProductBatchManagerDialogState();
}

class _ProductBatchManagerDialogState extends State<ProductBatchManagerDialog> {
  late final TextEditingController _batchNoCtrl;
  late final TextEditingController _purRateCtrl;
  late final TextEditingController _saleRateCtrl;
  late final TextEditingController _mrpCtrl;
  late final TextEditingController _csCtrl;
  late final TextEditingController _utCtrl;
  late final TextEditingController _supplierCtrl;

  String? _editingBatchId;
  bool _manualBatchNo = false;
  bool _saving = false;
  late double _gstPercent;

  @override
  void initState() {
    super.initState();
    _gstPercent = widget.product.gstPercent;
    _batchNoCtrl = TextEditingController();
    _purRateCtrl = TextEditingController(
      text: widget.product.purchaseRate > 0
          ? widget.product.purchaseRate.toStringAsFixed(2)
          : '',
    );
    _saleRateCtrl = TextEditingController(
      text: widget.product.rate > 0 ? widget.product.rate.toStringAsFixed(2) : '',
    );
    _mrpCtrl = TextEditingController(
      text: widget.product.mrp > 0 ? widget.product.mrp.toStringAsFixed(2) : '',
    );
    _csCtrl = TextEditingController(text: '1');
    _utCtrl = TextEditingController(text: '0');
    _supplierCtrl = TextEditingController();
    _regenerateAutoBatchNo();
  }

  @override
  void dispose() {
    _batchNoCtrl.dispose();
    _purRateCtrl.dispose();
    _saleRateCtrl.dispose();
    _mrpCtrl.dispose();
    _csCtrl.dispose();
    _utCtrl.dispose();
    _supplierCtrl.dispose();
    super.dispose();
  }

  CatalogProduct get _liveProduct =>
      OrderCatalogService.findProductById(widget.product.id) ?? widget.product;

  void _regenerateAutoBatchNo() {
    if (_manualBatchNo) return;
    final pRate = double.tryParse(_purRateCtrl.text.trim()) ?? 0.0;
    final sRate = double.tryParse(_saleRateCtrl.text.trim()) ?? 0.0;
    final existing = _liveProduct.batches.where((b) => b.id != _editingBatchId);
    _batchNoCtrl.text = ProductBatch.generateBatchNo(
      purchaseRate: pRate,
      saleRate: sRate,
      existingBatches: existing,
    );
  }

  void _startEditBatch(ProductBatch batch) {
    final upc = _liveProduct.unitsPerCase > 0 ? _liveProduct.unitsPerCase : 1;
    final totalUt = batch.stock.round();
    final cs = upc > 1 ? totalUt ~/ upc : 0;
    final ut = upc > 1 ? totalUt % upc : totalUt;
    setState(() {
      _editingBatchId = batch.id;
      _manualBatchNo = true;
      _batchNoCtrl.text = batch.batchNo;
      _purRateCtrl.text =
          batch.purchaseRate > 0 ? batch.purchaseRate.toStringAsFixed(2) : '';
      _saleRateCtrl.text =
          batch.saleRate > 0 ? batch.saleRate.toStringAsFixed(2) : '';
      _mrpCtrl.text = batch.mrp > 0 ? batch.mrp.toStringAsFixed(2) : '';
      _csCtrl.text = '$cs';
      _utCtrl.text = '$ut';
      _supplierCtrl.text = batch.supplierName ?? '';
      _gstPercent = batch.gstPercent;
    });
  }

  void _resetNewForm() {
    setState(() {
      _editingBatchId = null;
      _manualBatchNo = false;
      _purRateCtrl.clear();
      _saleRateCtrl.clear();
      _mrpCtrl.text = _liveProduct.mrp > 0 ? _liveProduct.mrp.toStringAsFixed(2) : '';
      _csCtrl.text = '1';
      _utCtrl.text = '0';
      _supplierCtrl.clear();
      _gstPercent = _liveProduct.gstPercent;
      _regenerateAutoBatchNo();
    });
  }

  Future<void> _saveBatch() async {
    if (_saving) return;
    final pRate = double.tryParse(_purRateCtrl.text.trim()) ?? 0.0;
    final sRate = double.tryParse(_saleRateCtrl.text.trim()) ?? 0.0;
    final mrp = double.tryParse(_mrpCtrl.text.trim()) ?? _liveProduct.mrp;
    final cs = int.tryParse(_csCtrl.text.trim()) ?? 0;
    final ut = int.tryParse(_utCtrl.text.trim()) ?? 0;
    final upc = _liveProduct.unitsPerCase > 0 ? _liveProduct.unitsPerCase : 1;
    final totalUnits = ((cs * upc) + ut).clamp(0, 10000000).toDouble();

    if (pRate <= 0 && sRate <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter Purchase Rate or Sale Rate for this batch.'),
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final provider = context.read<CollectionProvider>();
      final batch = ProductBatch(
        id: _editingBatchId ?? 'b_${_liveProduct.id}_${DateTime.now().microsecondsSinceEpoch}',
        batchNo: _batchNoCtrl.text.trim(),
        purchaseRate: pRate,
        saleRate: sRate > 0 ? sRate : pRate,
        mrp: mrp,
        gstPercent: _gstPercent,
        stock: totalUnits,
        supplierName: _supplierCtrl.text.trim().isEmpty
            ? null
            : _supplierCtrl.text.trim(),
        receivedDate: DateTime.now(),
      );
      await provider.upsertProductBatch(
        productId: _liveProduct.id,
        batch: batch,
      );
      _resetNewForm();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final prod =
        OrderCatalogService.findProductById(widget.product.id) ?? widget.product;
    final batches = prod.batches;
    final upc = prod.unitsPerCase > 0 ? prod.unitsPerCase : 1;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEEF2FF),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.layers_rounded,
                      color: Color(0xFF4338CA),
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          prod.tallyDisplayName(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          '${prod.company} • Total Stock: ${prod.formattedStock} ${prod.defaultUnit} (1 CS = $upc ${prod.defaultUnit})',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppTheme.textSecondary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context, prod),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              if (batches.isEmpty && prod.stock > 0.001)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFFCD34D)),
                  ),
                  child: Text(
                    'Current unbatched stock (${prod.formattedStock} ${prod.defaultUnit} @ Pur ₹${prod.purchaseRate.toStringAsFixed(2)} / Sale ₹${prod.rate.toStringAsFixed(2)}) will automatically be kept safely as Batch 1 when you add a new batch.',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: Color(0xFF92400E),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),

              // Active Batches List
              const Text(
                'Active Rate Batches',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 190),
                child: batches.isEmpty
                    ? Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppTheme.border),
                        ),
                        child: const Text(
                          'No separate price batches yet. Add a batch below whenever rate changes (e.g. ₹9.00, ₹9.30, ₹7.00).',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        itemCount: batches.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (_, idx) {
                          final b = batches[idx];
                          final hasStk = b.stock > 0;
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: _editingBatchId == b.id
                                  ? const Color(0xFFEEF2FF)
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: _editingBatchId == b.id
                                    ? const Color(0xFF6366F1)
                                    : AppTheme.border,
                              ),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0F766E),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    b.batchNo,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Pur ₹${b.purchaseRate.toStringAsFixed(2)} • Sale ₹${b.saleRate.toStringAsFixed(2)}${b.mrp > 0 ? " • MRP ₹${b.mrp.toStringAsFixed(2)}" : ""}',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Text(
                                        '${DateFormat('dd MMM yyyy').format(b.receivedDate)}${b.supplierName != null ? " • ${b.supplierName}" : ""}',
                                        style: const TextStyle(
                                          fontSize: 10.5,
                                          color: AppTheme.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: hasStk
                                        ? const Color(0xFFDCFCE7)
                                        : const Color(0xFFFEE2E2),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '${b.formattedStock} ${prod.defaultUnit}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: hasStk
                                          ? const Color(0xFF15803D)
                                          : const Color(0xFFB91C1C),
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Edit Batch',
                                  icon: const Icon(Icons.edit_outlined, size: 17),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => _startEditBatch(b),
                                ),
                                IconButton(
                                  key: ValueKey('delete_batch_${b.id}'),
                                  tooltip: 'Delete Batch',
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    size: 17,
                                    color: AppTheme.balanceDueColor,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () async {
                                    final ok = await confirmDeleteAction(
                                      context,
                                      title: 'Delete Batch?',
                                      message:
                                          'Permanently delete batch "${b.batchNo}" from "${prod.name}"?',
                                      confirmLabel: 'Delete Batch',
                                    );
                                    if (!ok || !context.mounted) return;
                                    await provider.deleteProductBatch(
                                      productId: prod.id,
                                      batchId: b.id,
                                    );
                                    if (_editingBatchId == b.id) {
                                      _resetNewForm();
                                    }
                                  },
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),

              const SizedBox(height: 12),
              const Divider(height: 1),
              const SizedBox(height: 10),

              // Add / Edit Batch Form
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            _editingBatchId != null
                                ? 'Edit Selected Batch'
                                : '+ Add New Rate Batch',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF1E3A8A),
                            ),
                          ),
                          if (_editingBatchId != null)
                            TextButton(
                              onPressed: _resetNewForm,
                              child: const Text('Switch to New Batch'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const ValueKey('batch_pur_rate_field'),
                              controller: _purRateCtrl,
                              keyboardType: const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              onChanged: (_) => setState(_regenerateAutoBatchNo),
                              decoration: const InputDecoration(
                                labelText: 'Purchase Rate ₹',
                                hintText: 'e.g. 9.30',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              key: const ValueKey('batch_sale_rate_field'),
                              controller: _saleRateCtrl,
                              keyboardType: const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              onChanged: (_) => setState(_regenerateAutoBatchNo),
                              decoration: const InputDecoration(
                                labelText: 'Sale Rate ₹',
                                hintText: 'e.g. 9.50',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              key: const ValueKey('batch_mrp_field'),
                              controller: _mrpCtrl,
                              keyboardType: const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              decoration: const InputDecoration(
                                labelText: 'MRP ₹',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: TextField(
                              key: const ValueKey('batch_no_field'),
                              controller: _batchNoCtrl,
                              onChanged: (_) => _manualBatchNo = true,
                              decoration: InputDecoration(
                                labelText: 'Batch No (Auto price-tagged)',
                                isDense: true,
                                border: const OutlineInputBorder(),
                                suffixIcon: IconButton(
                                  tooltip: 'Auto-generate from rate',
                                  icon: const Icon(Icons.autorenew_rounded, size: 17),
                                  onPressed: () => setState(() {
                                    _manualBatchNo = false;
                                    _regenerateAutoBatchNo();
                                  }),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              key: const ValueKey('batch_cs_field'),
                              controller: _csCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Cases (CS)',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              key: const ValueKey('batch_ut_field'),
                              controller: _utCtrl,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: 'Loose (${prod.defaultUnit})',
                                isDense: true,
                                border: const OutlineInputBorder(),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: TextField(
                              controller: _supplierCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Supplier / Party Note (Opt)',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: DropdownButtonFormField<double>(
                              initialValue: [0.0, 5.0, 12.0, 18.0, 28.0]
                                      .contains(_gstPercent)
                                  ? _gstPercent
                                  : 0.0,
                              isDense: true,
                              decoration: const InputDecoration(
                                labelText: 'GST %',
                                border: OutlineInputBorder(),
                              ),
                              items: const [0.0, 5.0, 12.0, 18.0, 28.0]
                                  .map(
                                    (g) => DropdownMenuItem(
                                      value: g,
                                      child: Text('${g.toInt()}%'),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (g) =>
                                  setState(() => _gstPercent = g ?? 0.0),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, prod),
                    child: const Text('Done'),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    key: const ValueKey('batch_save_btn'),
                    onPressed: _saving ? null : _saveBatch,
                    icon: const Icon(Icons.layers_outlined, size: 17),
                    label: Text(
                      _editingBatchId != null ? 'Update Batch' : 'Save New Batch',
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF0F766E),
                    ),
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
