import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/collection_model.dart';
import '../providers/collection_provider.dart';

class EditReceiptDateDialog extends StatefulWidget {
  final CollectionModel receipt;
  const EditReceiptDateDialog({super.key, required this.receipt});

  @override
  State<EditReceiptDateDialog> createState() => _EditReceiptDateDialogState();
}

class _EditReceiptDateDialogState extends State<EditReceiptDateDialog> {
  late DateTime _date = widget.receipt.collectedAt;
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await context.read<CollectionProvider>().updateReceiptPaymentDate(
        widget.receipt.id,
        _date,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e is StateError
              ? e.message
              : 'Could not save the date. Please try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: const Text('Edit Payment Date'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.receipt.shopName),
            const SizedBox(height: 12),
            const Text(
              'The payment and its automatic accounting entries will use this date. Amounts and bill allocations stay the same.',
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              key: const ValueKey('receipt_date_picker'),
              icon: const Icon(Icons.calendar_month),
              label: Text(DateFormat('dd MMM yyyy').format(_date)),
              onPressed: _saving
                  ? null
                  : () async {
                      final selected = await showDatePicker(
                        context: context,
                        initialDate: _date,
                        firstDate: DateTime(
                          _date.year < 2020 ? _date.year : 2020,
                        ),
                        lastDate: DateTime(
                          _date.year > DateTime.now().year + 2
                              ? _date.year
                              : DateTime.now().year + 2,
                          12,
                          31,
                        ),
                      );
                      if (selected != null && mounted) {
                        setState(() {
                          _date = selected;
                          _error = null;
                        });
                      }
                    },
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('save_receipt_date'),
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save Date'),
        ),
      ],
    ),
  );
}
