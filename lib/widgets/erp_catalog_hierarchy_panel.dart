import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/order_model.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/theme.dart';
import 'add_product_dialog.dart';
import 'clean_ui.dart';
import 'product_batch_dialog.dart';

/// Dedicated Catalog & Stock Hierarchy Explorer allowing Office Staff and Super
/// Admin to browse, add, rename/edit, and delete Companies -> Categories ->
/// Subcategories -> Products with full cross-login persistence & cloud sync.
class ErpCatalogHierarchyPanel extends StatefulWidget {
  final ValueNotifier<String>? firmNotifier;

  const ErpCatalogHierarchyPanel({super.key, this.firmNotifier});

  @override
  State<ErpCatalogHierarchyPanel> createState() =>
      _ErpCatalogHierarchyPanelState();
}

class _ErpCatalogHierarchyPanelState extends State<ErpCatalogHierarchyPanel> {
  String _firm = 'All';
  String? _selectedCompany;
  String? _selectedCategory;
  String? _selectedSubcategory;

  String get _effectiveActiveFirm => widget.firmNotifier?.value ?? _firm;

  String? get _effectiveFirm =>
      _effectiveActiveFirm == 'All' ? null : _effectiveActiveFirm;

  @override
  void initState() {
    super.initState();
    widget.firmNotifier?.addListener(_onExternalFirmChanged);
  }

  @override
  void didUpdateWidget(covariant ErpCatalogHierarchyPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.firmNotifier != widget.firmNotifier) {
      oldWidget.firmNotifier?.removeListener(_onExternalFirmChanged);
      widget.firmNotifier?.addListener(_onExternalFirmChanged);
    }
  }

  @override
  void dispose() {
    widget.firmNotifier?.removeListener(_onExternalFirmChanged);
    super.dispose();
  }

  void _onExternalFirmChanged() {
    if (!mounted) return;
    setState(() {
      _selectedCompany = null;
      _selectedCategory = null;
      _selectedSubcategory = null;
    });
  }

  Future<String?> _promptTextDialog({
    required String title,
    required String label,
    String initialValue = '',
    String confirmLabel = 'Save',
  }) {
    final ctrl = TextEditingController(text: initialValue);
    return showDialog<String>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          onSubmitted: (v) {
            if (v.trim().isNotEmpty) Navigator.pop(dlgCtx, v.trim());
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final t = ctrl.text.trim();
              if (t.isNotEmpty) Navigator.pop(dlgCtx, t);
            },
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
  }

  Future<bool> _confirmDeleteDialog(String title, String message) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.balanceDueColor),
            onPressed: () => Navigator.pop(dlgCtx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final companies = OrderCatalogService.getCompanies(_effectiveFirm);
    if (_selectedCompany == null || !companies.contains(_selectedCompany)) {
      _selectedCompany = companies.isNotEmpty ? companies.first : null;
    }

    final categories = _selectedCompany == null
        ? const <String>[]
        : OrderCatalogService.getCategories(_effectiveFirm, _selectedCompany);
    if (_selectedCategory == null || !categories.contains(_selectedCategory)) {
      _selectedCategory = categories.isNotEmpty ? categories.first : null;
    }

    final subcategories = (_selectedCompany == null || _selectedCategory == null)
        ? const <String>[]
        : OrderCatalogService.getSubcategories(
            _effectiveFirm,
            _selectedCompany,
            _selectedCategory,
          );
    if (_selectedSubcategory == null ||
        !subcategories.contains(_selectedSubcategory)) {
      _selectedSubcategory =
          subcategories.isNotEmpty ? subcategories.first : null;
    }

    final products = (_selectedCompany == null)
        ? const <CatalogProduct>[]
        : OrderCatalogService.getProducts(
            firm: _effectiveFirm,
            company: _selectedCompany,
            category: _selectedCategory,
            subcategory: _selectedSubcategory,
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Firm Scope Selector
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppTheme.border),
          ),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Icon(Icons.account_tree_outlined, size: 17, color: AppTheme.primary),
              const Text(
                'Company -> Category -> Subcategory -> Product Master',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
              ),
              if (widget.firmNotifier == null) ...[
                const SizedBox(width: 8),
                ...['All', OrderCatalogService.purva, OrderCatalogService.manas]
                    .map(
                      (f) => ChoiceChip(
                        label: Text(
                          f == 'All' ? 'All Firms' : f,
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        selected: _firm == f,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => setState(() {
                          _firm = f;
                          _selectedCompany = null;
                          _selectedCategory = null;
                          _selectedSubcategory = null;
                        }),
                      ),
                    ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isWide = constraints.maxWidth >= 900;
              final columns = [
                _TaxonomyColumn(
                  title: '1. Companies (${companies.length})',
                  addKey: const ValueKey('hierarchy_add_company_btn'),
                  addLabel: '+ Company',
                  items: companies,
                  selected: _selectedCompany,
                  onSelect: (val) => setState(() {
                    _selectedCompany = val;
                    _selectedCategory = null;
                    _selectedSubcategory = null;
                  }),
                  onAdd: () async {
                    final name = await _promptTextDialog(
                      title: 'Add New Company',
                      label: 'Company Name (e.g. Britannia)',
                      confirmLabel: 'Add Company',
                    );
                    if (name != null) {
                      await provider.addCatalogCompany(
                        name,
                        firm: _firm == 'All' ? null : _firm,
                      );
                      setState(() => _selectedCompany = name);
                    }
                  },
                  onEdit: (oldVal) async {
                    final next = await _promptTextDialog(
                      title: 'Rename Company',
                      label: 'Company Name',
                      initialValue: oldVal,
                    );
                    if (next != null && next != oldVal) {
                      await provider.renameCatalogCompany(
                        oldVal,
                        next,
                        firm: _firm == 'All' ? null : _firm,
                      );
                      setState(() => _selectedCompany = next);
                    }
                  },
                  onDelete: (val) async {
                    final ok = await _confirmDeleteDialog(
                      'Delete Company "$val"?',
                      'Removes "$val" and hides/deletes its products across the catalog.',
                    );
                    if (ok) {
                      await provider.deleteCatalogCompany(
                        val,
                        firm: _firm == 'All' ? null : _firm,
                      );
                      setState(() => _selectedCompany = null);
                    }
                  },
                ),
                _TaxonomyColumn(
                  title: '2. Categories (${categories.length})',
                  addKey: const ValueKey('hierarchy_add_category_btn'),
                  addLabel: '+ Category',
                  items: categories,
                  selected: _selectedCategory,
                  onSelect: (val) => setState(() {
                    _selectedCategory = val;
                    _selectedSubcategory = null;
                  }),
                  onAdd: _selectedCompany == null
                      ? null
                      : () async {
                          final name = await _promptTextDialog(
                            title: 'Add Category (${_selectedCompany!})',
                            label: 'Category Name (e.g. Biscuits)',
                            confirmLabel: 'Add Category',
                          );
                          if (name != null) {
                            await provider.addCatalogCategory(
                              name,
                              firm: _firm == 'All' ? null : _firm,
                              company: _selectedCompany,
                            );
                            setState(() => _selectedCategory = name);
                          }
                        },
                  onEdit: (oldVal) async {
                    final next = await _promptTextDialog(
                      title: 'Rename Category',
                      label: 'Category Name',
                      initialValue: oldVal,
                    );
                    if (next != null && next != oldVal && _selectedCompany != null) {
                      await provider.renameCatalogCategory(
                        _selectedCompany!,
                        oldVal,
                        next,
                        firm: _firm == 'All' ? null : _firm,
                      );
                      setState(() => _selectedCategory = next);
                    }
                  },
                  onDelete: (val) async {
                    if (_selectedCompany == null) return;
                    final ok = await _confirmDeleteDialog(
                      'Delete Category "$val"?',
                      'Deletes all products in ${_selectedCompany!} -> $val.',
                    );
                    if (ok) {
                      await provider.deleteCatalogCategory(
                        _selectedCompany!,
                        val,
                        firm: _firm == 'All' ? null : _firm,
                      );
                      setState(() => _selectedCategory = null);
                    }
                  },
                ),
                _TaxonomyColumn(
                  title: '3. Subcategories (${subcategories.length})',
                  addKey: const ValueKey('hierarchy_add_subcategory_btn'),
                  addLabel: '+ Subcat',
                  items: subcategories,
                  selected: _selectedSubcategory,
                  onSelect: (val) => setState(() => _selectedSubcategory = val),
                  onAdd: (_selectedCompany == null || _selectedCategory == null)
                      ? null
                      : () async {
                          final name = await _promptTextDialog(
                            title: 'Add Subcategory',
                            label: 'Subcategory Name (e.g. Cream)',
                            confirmLabel: 'Add Subcat',
                          );
                          if (name != null) {
                            await provider.addCatalogSubcategory(
                              name,
                              firm: _firm == 'All' ? null : _firm,
                              company: _selectedCompany,
                            );
                            setState(() => _selectedSubcategory = name);
                          }
                        },
                  onEdit: (oldVal) async {
                    final next = await _promptTextDialog(
                      title: 'Rename Subcategory',
                      label: 'Subcategory Name',
                      initialValue: oldVal,
                    );
                    if (next != null &&
                        next != oldVal &&
                        _selectedCompany != null &&
                        _selectedCategory != null) {
                      await provider.renameCatalogSubcategory(
                        _selectedCompany!,
                        _selectedCategory!,
                        oldVal,
                        next,
                        firm: _firm == 'All' ? null : _firm,
                      );
                      setState(() => _selectedSubcategory = next);
                    }
                  },
                  onDelete: (val) async {
                    if (_selectedCompany == null || _selectedCategory == null) return;
                    final ok = await _confirmDeleteDialog(
                      'Delete Subcategory "$val"?',
                      'Deletes products in ${_selectedCompany!} -> ${_selectedCategory!} -> $val.',
                    );
                    if (ok) {
                      await provider.deleteCatalogSubcategory(
                        _selectedCompany!,
                        _selectedCategory!,
                        val,
                        firm: _firm == 'All' ? null : _firm,
                      );
                      setState(() => _selectedSubcategory = null);
                    }
                  },
                ),
              ];

              final productsPane = Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: const BoxDecoration(
                        color: Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(11),
                        ),
                        border: Border(
                          bottom: BorderSide(color: AppTheme.border),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '4. Products (${products.length})',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                          FilledButton.icon(
                            key: const ValueKey('hierarchy_add_product_btn'),
                            style: FilledButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                            ),
                            icon: const Icon(Icons.add, size: 15),
                            label: const Text(
                              '+ Product',
                              style: TextStyle(fontSize: 11.5),
                            ),
                            onPressed: () async {
                              await showDialog<CatalogProduct>(
                                context: context,
                                builder: (_) => AddProductDialog(
                                  initialFirm: _effectiveFirm ??
                                      OrderCatalogService.purva,
                                  initialCompany: _selectedCompany,
                                  initialCategory: _selectedCategory,
                                  initialSubcategory: _selectedSubcategory,
                                  enableSchemeAndStock: true,
                                ),
                              );
                              if (mounted) setState(() {});
                            },
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: products.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Text(
                                  'No products under ${_selectedCompany ?? "-"} -> ${_selectedCategory ?? "-"} -> ${_selectedSubcategory ?? "-"}.\nClick + Product to add.',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Color(0xFF64748B),
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.all(8),
                              itemCount: products.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 6),
                              itemBuilder: (ctx, i) {
                                final p = products[i];
                                return Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: AppTheme.border),
                                  ),
                                  child: Row(
                                    children: [
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(6),
                                        child: SizedBox(
                                          width: 40,
                                          height: 40,
                                          child: CatalogProductImage(
                                            photoBase64: p.photoBase64,
                                            photoUrl: p.photoUrl,
                                            iconSize: 20,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              p.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                                fontSize: 12.5,
                                              ),
                                            ),
                                            Builder(
                                              builder: (_) {
                                                final liveStk = p.hasVariants
                                                    ? p.variants.fold<double>(
                                                        0.0,
                                                        (s, v) =>
                                                            s +
                                                            OrderCatalogService
                                                                .getLiveStock(
                                                              p.id,
                                                              variantLabel:
                                                                  v.label,
                                                            ),
                                                      )
                                                    : OrderCatalogService
                                                        .getLiveStock(p.id);
                                                final stkLabel = liveStk == liveStk.roundToDouble()
                                                    ? '${liveStk.toInt()}'
                                                    : liveStk.toStringAsFixed(2);
                                                return Text(
                                                  '${p.defaultUnit} (${p.unitsPerCase}/CS) • Stk $stkLabel • Sale ${CurrencyFormatter.format(p.rate)}${p.batches.isNotEmpty ? " • ${p.batches.length} Batches" : ""}',
                                                  style: const TextStyle(
                                                    fontSize: 10.5,
                                                    color: Color(0xFF64748B),
                                                  ),
                                                );
                                              },
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Manage Batches (${p.batches.length})',
                                        icon: const Icon(
                                          Icons.layers_outlined,
                                          size: 17,
                                          color: Color(0xFF0F766E),
                                        ),
                                        visualDensity: VisualDensity.compact,
                                        onPressed: () async {
                                          await ProductBatchManagerDialog.show(
                                            context,
                                            product: p,
                                          );
                                          if (mounted) setState(() {});
                                        },
                                      ),
                                      IconButton(
                                        tooltip: 'Edit Product',
                                        icon: const Icon(
                                          Icons.edit_outlined,
                                          size: 17,
                                          color: Color(0xFF1D4ED8),
                                        ),
                                        visualDensity: VisualDensity.compact,
                                        onPressed: () async {
                                          await showDialog<CatalogProduct>(
                                            context: context,
                                            builder: (_) => AddProductDialog(
                                              existingProduct: p,
                                              enableSchemeAndStock: true,
                                            ),
                                          );
                                          if (mounted) setState(() {});
                                        },
                                      ),
                                      IconButton(
                                        tooltip: 'Delete Product',
                                        icon: const Icon(
                                          Icons.delete_outline,
                                          size: 17,
                                          color: AppTheme.balanceDueColor,
                                        ),
                                        visualDensity: VisualDensity.compact,
                                        onPressed: () async {
                                          final ok = await _confirmDeleteDialog(
                                            'Delete Product?',
                                            'Remove "${p.name}" from catalog?',
                                          );
                                          if (ok) {
                                            await provider
                                                .deleteCustomProduct(p.id);
                                          }
                                        },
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

              if (isWide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (int i = 0; i < columns.length; i++) ...[
                      Expanded(flex: 2, child: columns[i]),
                      const SizedBox(width: 8),
                    ],
                    Expanded(flex: 3, child: productsPane),
                  ],
                );
              }

              return ListView(
                children: [
                  SizedBox(height: 210, child: columns[0]),
                  const SizedBox(height: 8),
                  SizedBox(height: 190, child: columns[1]),
                  const SizedBox(height: 8),
                  SizedBox(height: 190, child: columns[2]),
                  const SizedBox(height: 8),
                  SizedBox(height: 300, child: productsPane),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _TaxonomyColumn extends StatelessWidget {
  final String title;
  final Key addKey;
  final String addLabel;
  final List<String> items;
  final String? selected;
  final ValueChanged<String> onSelect;
  final VoidCallback? onAdd;
  final ValueChanged<String> onEdit;
  final ValueChanged<String> onDelete;

  const _TaxonomyColumn({
    required this.title,
    required this.addKey,
    required this.addLabel,
    required this.items,
    required this.selected,
    required this.onSelect,
    required this.onAdd,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(11)),
              border: Border(bottom: BorderSide(color: AppTheme.border)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 12,
                    ),
                  ),
                ),
                OutlinedButton(
                  key: addKey,
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 4,
                    ),
                  ),
                  onPressed: onAdd,
                  child: Text(addLabel, style: const TextStyle(fontSize: 11)),
                ),
              ],
            ),
          ),
          Expanded(
            child: items.isEmpty
                ? const Center(
                    child: Text(
                      'Empty',
                      style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(6),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 4),
                    itemBuilder: (ctx, i) {
                      final val = items[i];
                      final isSel = val == selected;
                      return InkWell(
                        onTap: () => onSelect(val),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: isSel
                                ? const Color(0xFFEFF6FF)
                                : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isSel
                                  ? AppTheme.primary
                                  : const Color(0xFFE2E8F0),
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  val,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: isSel
                                        ? FontWeight.w800
                                        : FontWeight.w600,
                                    color: isSel
                                        ? AppTheme.primary
                                        : const Color(0xFF0F172A),
                                  ),
                                ),
                              ),
                              InkWell(
                                onTap: () => onEdit(val),
                                child: const Padding(
                                  padding: EdgeInsets.all(3),
                                  child: Icon(
                                    Icons.edit_outlined,
                                    size: 14,
                                    color: Color(0xFF475569),
                                  ),
                                ),
                              ),
                              InkWell(
                                onTap: () => onDelete(val),
                                child: const Padding(
                                  padding: EdgeInsets.all(3),
                                  child: Icon(
                                    Icons.delete_outline,
                                    size: 14,
                                    color: AppTheme.balanceDueColor,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
