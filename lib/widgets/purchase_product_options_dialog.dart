import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/order_model.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';

/// Only opened by an explicit user action; never populated from AI suggestions.
class PurchaseProductOptionsDialog extends StatefulWidget {
  final CatalogProduct product;
  final String? variantLabel;
  final bool newVersion;
  const PurchaseProductOptionsDialog({
    super.key,
    required this.product,
    this.variantLabel,
    this.newVersion = false,
  });

  @override
  State<PurchaseProductOptionsDialog> createState() =>
      _PurchaseProductOptionsDialogState();
}

class _PurchaseProductOptionsDialogState
    extends State<PurchaseProductOptionsDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name, _mrp, _sale, _cl, _packing;
  bool _hideOld = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final p = widget.product;
    final v = p.variants
        .where((v) => v.label == widget.variantLabel)
        .firstOrNull;
    final r = p.resolveVariant(v);
    _name = TextEditingController(
      text: v != null && p.hasVariants ? p.tallyDisplayName(v) : p.name,
    );
    _mrp = TextEditingController(text: '${r.mrp}');
    _sale = TextEditingController(text: '${r.rate}');
    _cl = TextEditingController(text: '${r.unitsPerCase}');
    _packing = TextEditingController(
      text: (v != null && v.label.trim().isNotEmpty) ? v.label : p.packing,
    );
  }

  @override
  void dispose() {
    for (final c in [_name, _mrp, _sale, _cl, _packing]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final saved = await context
          .read<CollectionProvider>()
          .savePurchaseProductDetails(
            productId: widget.product.id,
            variantLabel: widget.variantLabel,
            name: _name.text,
            mrp: double.parse(_mrp.text),
            saleRate: double.parse(_sale.text),
            unitsPerCase: int.parse(_cl.text),
            packing: _packing.text,
            newVersion: widget.newVersion,
            hideOldFromBilling: widget.newVersion && _hideOld,
          );
      if (mounted) Navigator.pop(context, saved);
    } catch (e) {
      if (mounted)
        setState(() {
          _saving = false;
          _error = e is StateError
              ? e.message.toString()
              : 'Could not save product. $e';
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final stock = OrderCatalogService.getLiveStock(
      widget.product.id,
      variantLabel: widget.variantLabel,
    );
    Widget field(
      String key,
      String label,
      TextEditingController controller, {
      bool number = false,
      bool integer = false,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        key: ValueKey(key),
        controller: controller,
        enabled: !_saving,
        keyboardType: number
            ? TextInputType.numberWithOptions(decimal: !integer)
            : TextInputType.text,
        textInputAction: TextInputAction.next,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
        validator: (s) {
          if (key == 'purchase_master_name' && (s ?? '').trim().isEmpty)
            return 'Enter product name';
          if (number) {
            final n = double.tryParse(s ?? '');
            if (n == null ||
                !n.isFinite ||
                n < 0 ||
                (integer && (int.tryParse(s ?? '') == null || n < 1)))
              return 'Enter a valid ${integer ? 'whole number above zero' : 'price'}';
          }
          return null;
        },
      ),
    );
    return AlertDialog(
      title: Text(
        widget.newVersion
            ? 'New MRP / pack — keep old stock'
            : 'Edit product details',
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Current stock: $stock PCS • MRP ₹${widget.product.resolveVariant(widget.product.variants.where((v) => v.label == widget.variantLabel).firstOrNull).mrp}',
                ),
                const SizedBox(height: 8),
                Text(
                  widget.newVersion
                      ? 'Creates a separate product with zero stock. This purchase adds stock when you save the bill. Old stock and old bills stay with the old product.'
                      : 'Manual changes update the product for future use. Old invoices stay unchanged. If MRP or case packing changes while old stock remains, use New MRP / pack.',
                ),
                const SizedBox(height: 16),
                field('purchase_master_name', 'Product name', _name),
                Row(
                  children: [
                    Expanded(
                      child: field(
                        'purchase_master_mrp',
                        'MRP ₹',
                        _mrp,
                        number: true,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: field(
                        'purchase_master_sale',
                        'Sale rate / PCS ₹',
                        _sale,
                        number: true,
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(
                      child: field(
                        'purchase_master_cl',
                        'CL / Pieces per case',
                        _cl,
                        number: true,
                        integer: true,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: field(
                        'purchase_master_packing',
                        'Packing description',
                        _packing,
                      ),
                    ),
                  ],
                ),
                if (widget.newVersion)
                  CheckboxListTile(
                    key: const ValueKey('purchase_hide_old'),
                    contentPadding: EdgeInsets.zero,
                    value: _hideOld,
                    onChanged: _saving
                        ? null
                        : (v) => setState(() => _hideOld = v ?? false),
                    title: const Text('Hide old product from new billing'),
                    subtitle: const Text(
                      'Keeps it in stock and purchase lists. You can show it again. Nothing is deleted, even at zero stock.',
                    ),
                  ),
                const Text(
                  'MRP and sale rate are separate manual values. AI does not change them. Saving here updates the product even if you later cancel the purchase bill.',
                  style: TextStyle(fontSize: 12),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      _error!,
                      style: const TextStyle(color: Colors.red),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('purchase_master_save'),
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save product & use in purchase'),
        ),
      ],
    );
  }
}
