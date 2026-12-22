import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/order_model.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../utils/theme.dart';
import 'add_product_dialog.dart';

/// Dedicated ERP `Stock & Catalog > Schemes & Combos` management screen:
/// 1. Company-level default Scheme % (entering e.g. 2% auto-applies 2% across
///    every SKU of that company in Order Booking and Sales Billing).
/// 2. Parent -> Child Combo Product rules (auto-adding configured child SKU(s)
///    in proportion to parent quantity in Salesman Order Booking, Sales Bills,
///    stock deduction, and Load Sheets, with per-bill/order removal).
class ErpSchemesCombosPanel extends StatefulWidget {
  final ValueNotifier<String>? firmNotifier;

  const ErpSchemesCombosPanel({super.key, this.firmNotifier});

  @override
  State<ErpSchemesCombosPanel> createState() => _ErpSchemesCombosPanelState();
}

class _ErpSchemesCombosPanelState extends State<ErpSchemesCombosPanel> {
  final Map<String, TextEditingController> _companyCtrls = {};
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  bool _savingCompany = false;

  String get _firm => widget.firmNotifier?.value ?? OrderCatalogService.purva;

  @override
  void initState() {
    super.initState();
    widget.firmNotifier?.addListener(_onFirmChanged);
  }

  @override
  void dispose() {
    widget.firmNotifier?.removeListener(_onFirmChanged);
    _searchCtrl.dispose();
    for (final c in _companyCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _onFirmChanged() {
    if (mounted) setState(() {});
  }

  TextEditingController _ctrlForCompany(String company, double currentVal) {
    final key = '${_firm.toLowerCase()}::${company.toLowerCase()}';
    final existing = _companyCtrls[key];
    if (existing != null) return existing;
    final initial = currentVal > 0
        ? (currentVal == currentVal.roundToDouble()
              ? '${currentVal.toInt()}'
              : currentVal.toStringAsFixed(2))
        : '';
    final ctrl = TextEditingController(text: initial);
    _companyCtrls[key] = ctrl;
    return ctrl;
  }

  Future<void> _saveCompanyScheme(
    CollectionProvider provider,
    String company,
    String rawText,
  ) async {
    final parsed =
        (double.tryParse(rawText.trim()) ?? 0.0).clamp(0.0, 100.0).toDouble();
    setState(() => _savingCompany = true);
    try {
      await provider.setCompanySchemePercent(
        firm: _firm,
        company: company,
        percent: parsed,
      );
      final key = '${_firm.toLowerCase()}::${company.toLowerCase()}';
      final nextText = parsed > 0
          ? (parsed == parsed.roundToDouble()
                ? '${parsed.toInt()}'
                : parsed.toStringAsFixed(2))
          : '';
      _companyCtrls[key]?.text = nextText;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF15803D),
            content: Text(
              parsed > 0
                  ? '$company default scheme set to ${parsed % 1 == 0 ? "${parsed.toInt()}%" : "$parsed%"} for all $_firm products.'
                  : '$company default scheme cleared.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _savingCompany = false);
    }
  }

  Future<void> _openComboRuleDialog(
    CollectionProvider provider, {
    ParentChildComboRule? existing,
  }) async {
    String? parentId = existing?.parentProductId;
    String? parentVariantLabel = existing?.parentVariantLabel;
    String parentName = existing?.parentProductName ?? '';
    final triggerQtyCtrl = TextEditingController(
      text: '${existing?.triggerQty ?? 1}',
    );
    String triggerUnit = existing?.triggerUnit ?? 'CS';

    final List<
      ({
        String? childId,
        String? childVariantLabel,
        String childName,
        TextEditingController qtyCtrl,
        String unit,
        bool isFree,
      })
    >
    childDrafts = [
      if (existing != null && existing.children.isNotEmpty)
        for (final c in existing.children)
          (
            childId: c.childProductId,
            childVariantLabel: c.childVariantLabel,
            childName: c.childProductName,
            qtyCtrl: TextEditingController(text: '${c.childQty}'),
            unit: c.childUnit,
            isFree: c.isFree,
          )
      else
        (
          childId: null,
          childVariantLabel: null,
          childName: '',
          qtyCtrl: TextEditingController(text: '1'),
          unit: 'PCS',
          isFree: true,
        ),
    ];

    final savedRule = await showDialog<ParentChildComboRule>(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final parentProd = parentId == null
              ? null
              : OrderCatalogService.findProductById(parentId!);
          final parentUpc =
              parentProd
                  ?.resolveVariant(parentProd.variantByLabel(parentVariantLabel))
                  .unitsPerCase ??
              24;
          final trigQty = (int.tryParse(triggerQtyCtrl.text.trim()) ?? 1)
              .clamp(1, 999999);
          final validChildrenPreview = childDrafts
              .where((c) => (c.childId ?? '').isNotEmpty)
              .map((c) {
                final cq = (int.tryParse(c.qtyCtrl.text.trim()) ?? 1)
                    .clamp(1, 999999);
                return '$cq ${c.unit} ${c.childName}${c.isFree ? " (FREE)" : ""}';
              })
              .join(' + ');

          return AlertDialog(
            title: Row(
              children: [
                const Icon(
                  Icons.account_tree_rounded,
                  color: Color(0xFF0F766E),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    existing == null
                        ? 'Add Parent -> Child Combo Rule'
                        : 'Edit Parent -> Child Combo Rule',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 620,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '1. Select Parent Product ($_firm)',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 6),
                    InkWell(
                      key: const ValueKey('combo_pick_parent_btn'),
                      onTap: () async {
                        final picked =
                            await AddProductDialog.pickFreeProductDialog(
                              ctx,
                              firm: _firm,
                            );
                        if (picked != null) {
                          setDlgState(() {
                            parentId = picked.productId;
                            parentVariantLabel = picked.variantLabel;
                            parentName = picked.displayName;
                          });
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: parentId != null
                              ? const Color(0xFFECFDF5)
                              : const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: parentId != null
                                ? const Color(0xFF10B981)
                                : const Color(0xFFCBD5E1),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.inventory_2_outlined,
                              size: 18,
                              color: Color(0xFF0F766E),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                parentName.isNotEmpty
                                    ? parentName
                                    : 'Tap to choose Parent Product...',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                  color: parentId != null
                                      ? const Color(0xFF065F46)
                                      : const Color(0xFF64748B),
                                ),
                              ),
                            ),
                            const Text(
                              'Pick SKU',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0F766E),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '2. On Selecting How Much Parent Quantity',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Text(
                          'For every  ',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        SizedBox(
                          width: 90,
                          child: TextField(
                            key: const ValueKey('combo_trigger_qty_field'),
                            controller: triggerQtyCtrl,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            onChanged: (_) => setDlgState(() {}),
                            decoration: const InputDecoration(
                              isDense: true,
                              border: OutlineInputBorder(),
                              labelText: 'Qty',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 110,
                          child: DropdownButtonFormField<String>(
                            key: const ValueKey('combo_trigger_unit_dropdown'),
                            initialValue: triggerUnit,
                            isDense: true,
                            decoration: const InputDecoration(
                              isDense: true,
                              border: OutlineInputBorder(),
                              labelText: 'Unit',
                            ),
                            items: const [
                              DropdownMenuItem(value: 'CS', child: Text('CS')),
                              DropdownMenuItem(
                                value: 'PCS',
                                child: Text('PCS'),
                              ),
                            ],
                            onChanged: (v) {
                              if (v != null) {
                                setDlgState(() => triggerUnit = v);
                              }
                            },
                          ),
                        ),
                        if (parentId != null) ...[
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              '(1 CS = $parentUpc PCS)',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFF64748B),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            '3. Child Product(s) Auto-Added in Order & Bill',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        TextButton.icon(
                          key: const ValueKey('combo_add_child_row_btn'),
                          onPressed: () {
                            setDlgState(() {
                              childDrafts.add((
                                childId: null,
                                childVariantLabel: null,
                                childName: '',
                                qtyCtrl: TextEditingController(text: '1'),
                                unit: 'PCS',
                                isFree: true,
                              ));
                            });
                          },
                          icon: const Icon(Icons.add_circle_outline, size: 16),
                          label: const Text('+ Add Child'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    for (int idx = 0; idx < childDrafts.length; idx++) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEFCE8),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFFDE68A)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: InkWell(
                                    key: ValueKey('combo_pick_child_btn_$idx'),
                                    onTap: () async {
                                      final picked =
                                          await AddProductDialog.pickFreeProductDialog(
                                            ctx,
                                            firm: _firm,
                                          );
                                      if (picked != null) {
                                        setDlgState(() {
                                          final old = childDrafts[idx];
                                          childDrafts[idx] = (
                                            childId: picked.productId,
                                            childVariantLabel:
                                                picked.variantLabel,
                                            childName: picked.displayName,
                                            qtyCtrl: old.qtyCtrl,
                                            unit: old.unit,
                                            isFree: old.isFree,
                                          );
                                        });
                                      }
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 8,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: const Color(0xFFD97706),
                                        ),
                                      ),
                                      child: Text(
                                        childDrafts[idx].childName.isNotEmpty
                                            ? childDrafts[idx].childName
                                            : 'Tap to pick Child Product...',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 12.5,
                                          color:
                                              childDrafts[idx].childId != null
                                              ? const Color(0xFF0F172A)
                                              : const Color(0xFF94A3B8),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                if (childDrafts.length > 1) ...[
                                  const SizedBox(width: 6),
                                  IconButton(
                                    tooltip: 'Remove child row',
                                    icon: const Icon(
                                      Icons.close,
                                      size: 18,
                                      color: Color(0xFFDC2626),
                                    ),
                                    onPressed: () {
                                      setDlgState(() {
                                        final rem = childDrafts.removeAt(idx);
                                        rem.qtyCtrl.dispose();
                                      });
                                    },
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                SizedBox(
                                  width: 82,
                                  child: TextField(
                                    key: ValueKey('combo_child_qty_$idx'),
                                    controller: childDrafts[idx].qtyCtrl,
                                    keyboardType: TextInputType.number,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.digitsOnly,
                                    ],
                                    onChanged: (_) => setDlgState(() {}),
                                    decoration: const InputDecoration(
                                      isDense: true,
                                      filled: true,
                                      fillColor: Colors.white,
                                      border: OutlineInputBorder(),
                                      labelText: 'Child Qty',
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: 96,
                                  child: DropdownButtonFormField<String>(
                                    initialValue: childDrafts[idx].unit,
                                    isDense: true,
                                    decoration: const InputDecoration(
                                      isDense: true,
                                      filled: true,
                                      fillColor: Colors.white,
                                      border: OutlineInputBorder(),
                                      labelText: 'Unit',
                                    ),
                                    items: const [
                                      DropdownMenuItem(
                                        value: 'PCS',
                                        child: Text('PCS'),
                                      ),
                                      DropdownMenuItem(
                                        value: 'CS',
                                        child: Text('CS'),
                                      ),
                                    ],
                                    onChanged: (v) {
                                      if (v != null) {
                                        setDlgState(() {
                                          final old = childDrafts[idx];
                                          childDrafts[idx] = (
                                            childId: old.childId,
                                            childVariantLabel:
                                                old.childVariantLabel,
                                            childName: old.childName,
                                            qtyCtrl: old.qtyCtrl,
                                            unit: v,
                                            isFree: old.isFree,
                                          );
                                        });
                                      }
                                    },
                                  ),
                                ),
                                FilterChip(
                                  label: Text(
                                    childDrafts[idx].isFree
                                        ? 'FREE (₹0)'
                                        : 'Sale Rate',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                      color: childDrafts[idx].isFree
                                          ? const Color(0xFF15803D)
                                          : const Color(0xFF1D4ED8),
                                    ),
                                  ),
                                  selected: childDrafts[idx].isFree,
                                  selectedColor: const Color(0xFFDCFCE7),
                                  onSelected: (freeSelected) {
                                    setDlgState(() {
                                      final old = childDrafts[idx];
                                      childDrafts[idx] = (
                                        childId: old.childId,
                                        childVariantLabel:
                                            old.childVariantLabel,
                                        childName: old.childName,
                                        qtyCtrl: old.qtyCtrl,
                                        unit: old.unit,
                                        isFree: freeSelected,
                                      );
                                    });
                                  },
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (parentName.isNotEmpty &&
                        validChildrenPreview.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFBFDBFE)),
                        ),
                        child: Text(
                          'Rule Preview: Selecting $trigQty $triggerUnit of "$parentName" auto-adds $validChildrenPreview in Salesman Order & Sales Bill (deletable per bill/order).',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF1E3A8A),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dlgCtx),
                child: const Text('Cancel'),
              ),
              FilledButton.icon(
                key: const ValueKey('combo_rule_save_btn'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF0F766E),
                ),
                onPressed: () {
                  final validChildren = <ParentChildComboChild>[];
                  for (final d in childDrafts) {
                    if ((d.childId ?? '').trim().isEmpty) continue;
                    final q = (int.tryParse(d.qtyCtrl.text.trim()) ?? 0).clamp(
                      1,
                      999999,
                    );
                    validChildren.add(
                      ParentChildComboChild(
                        childProductId: d.childId!.trim(),
                        childVariantLabel: d.childVariantLabel,
                        childProductName: d.childName,
                        childQty: q,
                        childUnit: d.unit,
                        isFree: d.isFree,
                      ),
                    );
                  }
                  if ((parentId ?? '').trim().isEmpty ||
                      validChildren.isEmpty) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      const SnackBar(
                        backgroundColor: AppTheme.balanceDueColor,
                        content: Text(
                          'Pick both a Parent product and at least 1 Child product.',
                        ),
                      ),
                    );
                    return;
                  }
                  final rule = ParentChildComboRule(
                    id:
                        existing?.id ??
                        'combo_${DateTime.now().millisecondsSinceEpoch}',
                    firm: _firm,
                    parentProductId: parentId!,
                    parentVariantLabel: parentVariantLabel,
                    parentProductName: parentName,
                    triggerQty: trigQty,
                    triggerUnit: triggerUnit,
                    enabled: existing?.enabled ?? true,
                    children: validChildren,
                  );
                  Navigator.pop(dlgCtx, rule);
                },
                icon: const Icon(Icons.save_rounded, size: 16),
                label: Text(existing == null ? 'Save Rule' : 'Update Rule'),
              ),
            ],
          );
        },
      ),
    );

    for (final d in childDrafts) {
      d.qtyCtrl.dispose();
    }
    triggerQtyCtrl.dispose();

    if (savedRule != null && mounted) {
      await provider.saveComboRule(savedRule);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF15803D),
            content: Text(
              'Saved Parent -> Child rule for "${savedRule.parentProductName}".',
            ),
          ),
        );
      }
    }
  }

  Future<void> _confirmDeleteRule(
    CollectionProvider provider,
    ParentChildComboRule rule,
  ) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('Delete Parent -> Child Rule?'),
        content: Text(
          'Remove auto-child combo rule for "${rule.parentProductName}"?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.balanceDueColor,
            ),
            onPressed: () => Navigator.pop(dlgCtx, true),
            child: const Text('Delete Rule'),
          ),
        ],
      ),
    );
    if (confirm == true) {
      await provider.deleteComboRule(rule.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final companies = OrderCatalogService.getCompanies(_firm);
    final rules = provider.comboRules.where((r) {
      if (r.firm.trim().toLowerCase() != _firm.trim().toLowerCase()) {
        return false;
      }
      if (_query.trim().isEmpty) return true;
      final q = _query.trim().toLowerCase();
      return r.parentProductName.toLowerCase().contains(q) ||
          r.children.any((c) => c.childProductName.toLowerCase().contains(q));
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Section 1: Company-Wide Default Scheme %
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.percent_rounded,
                    size: 18,
                    color: Color(0xFFB45309),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Company Default Scheme % ($_firm)',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                'Enter e.g. 2% for a company so every product under that company automatically gets 2% scheme by default in Salesman Orders & Sales Billing.',
                style: TextStyle(fontSize: 11.5, color: Color(0xFF475569)),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  for (final company in companies)
                    Builder(
                      builder: (_) {
                        final cur = provider.getCompanySchemePercent(
                          _firm,
                          company,
                        );
                        final ctrl = _ctrlForCompany(company, cur);
                        return Container(
                          width: 248,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: cur > 0
                                ? const Color(0xFFFEF3C7)
                                : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: cur > 0
                                  ? const Color(0xFFF59E0B)
                                  : const Color(0xFFCBD5E1),
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  company,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12.5,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              SizedBox(
                                width: 64,
                                height: 34,
                                child: TextField(
                                  key: ValueKey(
                                    'company_scheme_input_${company.toLowerCase()}',
                                  ),
                                  controller: ctrl,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  inputFormatters: [
                                    FilteringTextInputFormatter.allow(
                                      RegExp(r'^\d*\.?\d{0,2}'),
                                    ),
                                  ],
                                  onSubmitted: (v) => _saveCompanyScheme(
                                    provider,
                                    company,
                                    v,
                                  ),
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                  decoration: const InputDecoration(
                                    isDense: true,
                                    hintText: '0',
                                    suffixText: '%',
                                    filled: true,
                                    fillColor: Colors.white,
                                    contentPadding: EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 7,
                                    ),
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              SizedBox(
                                height: 34,
                                child: FilledButton(
                                  key: ValueKey(
                                    'company_scheme_save_${company.toLowerCase()}',
                                  ),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFF0F766E),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                  ),
                                  onPressed: _savingCompany
                                      ? null
                                      : () => _saveCompanyScheme(
                                          provider,
                                          company,
                                          ctrl.text,
                                        ),
                                  child: const Text(
                                    'Set',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Section 2: Parent -> Child Combo Rules Header
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.border),
          ),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.card_giftcard_rounded,
                    size: 18,
                    color: Color(0xFF0F766E),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Parent -> Child Combo Products ($_firm)',
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const Text(
                        'Auto-adds child SKU(s) proportionally when parent qty is billed/ordered (deletable per bill or order).',
                        style: TextStyle(
                          fontSize: 11,
                          color: Color(0xFF475569),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 220,
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (v) => setState(() => _query = v),
                      decoration: const InputDecoration(
                        hintText: 'Search parent or child...',
                        prefixIcon: Icon(Icons.search, size: 17),
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  FilledButton.icon(
                    key: const ValueKey('add_combo_rule_btn'),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF0F766E),
                    ),
                    onPressed: () => _openComboRuleDialog(provider),
                    icon: const Icon(Icons.add_circle_outline, size: 17),
                    label: const Text('Add Parent -> Child'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Section 3: Rules List
        Expanded(
          child: rules.isEmpty
              ? Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.border),
                  ),
                  child: const Center(
                    child: Text(
                      'No Parent -> Child combo rules yet.\nTap "+ Add Parent -> Child" to link a child product to any parent product.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ),
                )
              : ListView.separated(
                  itemCount: rules.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (ctx, idx) {
                    final r = rules[idx];
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: r.enabled
                              ? const Color(0xFF99F6E4)
                              : AppTheme.border,
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Switch(
                            value: r.enabled,
                            onChanged: (v) =>
                                provider.saveComboRule(r.copyWith(enabled: v)),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      r.parentProductName,
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFE0F2FE),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        'On ${r.triggerQty} ${r.triggerUnit}',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF0369A1),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    for (final c in r.children)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: c.isFree
                                              ? const Color(0xFFDCFCE7)
                                              : const Color(0xFFFEF3C7),
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(
                                            color: c.isFree
                                                ? const Color(0xFF86EFAC)
                                                : const Color(0xFFFDE68A),
                                          ),
                                        ),
                                        child: Text(
                                          '↳ +${c.childQty} ${c.childUnit} ${c.childProductName}${c.isFree ? " (FREE ₹0)" : " (Sale Rate)"}',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w800,
                                            color: c.isFree
                                                ? const Color(0xFF15803D)
                                                : const Color(0xFF92400E),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Edit rule',
                            icon: const Icon(
                              Icons.edit_outlined,
                              color: Color(0xFF1D4ED8),
                            ),
                            onPressed: () =>
                                _openComboRuleDialog(provider, existing: r),
                          ),
                          IconButton(
                            tooltip: 'Delete rule',
                            icon: const Icon(
                              Icons.delete_outline,
                              color: AppTheme.balanceDueColor,
                            ),
                            onPressed: () => _confirmDeleteRule(provider, r),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
