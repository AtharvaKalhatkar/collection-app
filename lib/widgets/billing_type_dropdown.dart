import 'package:flutter/material.dart';
import '../models/billing_type.dart';
export '../models/billing_type.dart';

class BillingTypeDropdown extends StatelessWidget {
  final BillingType? value;
  final ValueChanged<BillingType?>? onChanged;
  final bool allowAll;

  const BillingTypeDropdown({super.key, required this.value,
    required this.onChanged, this.allowAll = false});

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<String>(
    key: ValueKey('billing_type_${value?.name ?? "all"}'),
    initialValue: value?.name ?? 'all',
    isExpanded: true,
    style: const TextStyle(fontSize: 12, color: Color(0xFF0F172A)),
    decoration: const InputDecoration(labelText: 'Billing type', isDense: true,
      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      border: OutlineInputBorder()),
    items: [
      if (allowAll) const DropdownMenuItem(value: 'all', child: Text('All billing types')),
      for (final type in BillingType.values)
        DropdownMenuItem(value: type.name, child: Text(type.label)),
    ],
    onChanged: onChanged == null ? null : (v) => onChanged!(v == 'all' ? null : BillingType.fromJson(v)),
  );
}
