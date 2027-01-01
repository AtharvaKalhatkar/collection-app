import 'package:flutter/material.dart';

import '../models/order_model.dart';
import 'tally_voucher_widgets.dart';

typedef LoadSheetProductChoice = ({
  CatalogProduct product,
  ProductPackVariant? variant,
});

class LoadSheetProductPicker extends StatefulWidget {
  final String firm;
  final String currentName;
  final int outletCount;
  final String? Function(LoadSheetProductChoice choice) validate;

  const LoadSheetProductPicker({
    super.key,
    required this.firm,
    required this.currentName,
    required this.outletCount,
    required this.validate,
  });

  @override
  State<LoadSheetProductPicker> createState() => _LoadSheetProductPickerState();
}

class _LoadSheetProductPickerState extends State<LoadSheetProductPicker> {
  LoadSheetProductChoice? _choice;
  String? _error;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Replace product'),
    content: SizedBox(
      width: 720,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.currentName),
            const SizedBox(height: 8),
            Text(
              '${widget.outletCount} selected order(s) / bill(s). Quantity in units stays the same. '
              'The new product’s rate, tax and scheme apply; old product offers are removed.',
            ),
            const SizedBox(height: 16),
            TallyStockItemAutocompleteBar(
              isSales: true,
              preferredFirm: widget.firm,
              strictFirm: true,
              refocusOnSelect: false,
              showCatalogPane: false,
              accentLabel: 'Search replacement product',
              onItemSelected: (product, variant) => setState(() {
                _choice = (product: product, variant: variant);
                _error = widget.validate(_choice!);
              }),
            ),
            if (_choice case final choice?) ...[
              const SizedBox(height: 16),
              Text(
                'Replace with: ${choice.product.tallyDisplayName(choice.variant)}',
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: Colors.red)),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('load_sheet_confirm_replace'),
        onPressed: _choice == null || _error != null
            ? null
            : () {
                final error = widget.validate(_choice!);
                if (error != null) {
                  setState(() => _error = error);
                  return;
                }
                Navigator.pop(context, _choice);
              },
        child: const Text('Replace product'),
      ),
    ],
  );
}
