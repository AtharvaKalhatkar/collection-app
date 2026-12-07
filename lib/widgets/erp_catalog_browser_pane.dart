import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/order_model.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/theme.dart';
import 'clean_ui.dart';

/// Shared Billing/Purchase Product Catalog Browser with:
/// Firm -> Company -> Category -> Subcategory filters, search box,
/// inline Pack Variant dropdown, live stock pill, and 1-click "+ Add".
class ErpCatalogBrowserPane extends StatefulWidget {
  final String? defaultFirm;
  final bool isSalesMode;
  final VoidCallback? onAddNewProduct;
  final void Function(CatalogProduct product, ProductPackVariant? variant) onAddItem;
  final void Function(
    CatalogProduct product,
    ProductPackVariant? variant,
    ProductBatch? batch,
  )? onAddBatchItem;

  const ErpCatalogBrowserPane({
    super.key,
    this.defaultFirm,
    this.isSalesMode = false,
    this.onAddNewProduct,
    required this.onAddItem,
    this.onAddBatchItem,
  });

  @override
  State<ErpCatalogBrowserPane> createState() => _ErpCatalogBrowserPaneState();
}

class _ErpCatalogBrowserPaneState extends State<ErpCatalogBrowserPane> {
  final TextEditingController _searchController = TextEditingController();
  String _selectedFirm = 'All';
  String _selectedCompany = 'All Companies';
  String _selectedCategory = 'All Category';
  String _selectedSubcategory = 'All Subcategory';
  String _query = '';
  final Set<String> _tickedCompanies = {};

  // Remembers selected pack variant label per product.id
  final Map<String, String> _selectedVariants = {};
  final Map<String, String> _selectedBatches = {};

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String? get _effectiveFirm => _selectedFirm == 'All' ? null : _selectedFirm;
  String? get _effectiveCompany =>
      _selectedCompany == 'All Companies' ? null : _selectedCompany;
  String? get _effectiveCategory =>
      _selectedCategory == 'All Category' ? null : _selectedCategory;
  String? get _effectiveSubcategory =>
      _selectedSubcategory == 'All Subcategory' ? null : _selectedSubcategory;

  void _resetFilters() {
    setState(() {
      _selectedFirm = 'All';
      _selectedCompany = 'All Companies';
      _selectedCategory = 'All Category';
      _selectedSubcategory = 'All Subcategory';
      _query = '';
      _tickedCompanies.clear();
      _searchController.clear();
    });
  }

  bool get _hasActiveFilters =>
      _selectedFirm != 'All' ||
      _selectedCompany != 'All Companies' ||
      _selectedCategory != 'All Category' ||
      _selectedSubcategory != 'All Subcategory' ||
      _tickedCompanies.isNotEmpty ||
      _query.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    // Watch CollectionProvider so items/stock/rates added from Super Admin
    // or synced via Supabase Realtime immediately appear here.
    context.watch<CollectionProvider>();
    final companies = ['All Companies', ...OrderCatalogService.getCompanies(_effectiveFirm)];
    if (!companies.contains(_selectedCompany)) {
      _selectedCompany = 'All Companies';
    }

    final categories = [
      'All Category',
      ...OrderCatalogService.getCategories(_effectiveFirm, _effectiveCompany),
    ];
    if (!categories.contains(_selectedCategory)) {
      _selectedCategory = 'All Category';
    }

    final subcategories = [
      'All Subcategory',
      ...OrderCatalogService.getSubcategories(
        _effectiveFirm,
        _effectiveCompany,
        _effectiveCategory,
      ),
    ];
    if (!subcategories.contains(_selectedSubcategory)) {
      _selectedSubcategory = 'All Subcategory';
    }

    final allCompanyNames = OrderCatalogService.getCompanies(_effectiveFirm);
    _tickedCompanies.removeWhere((c) => !allCompanyNames.contains(c));

    final rawBase = OrderCatalogService.getProducts(
      firm: _effectiveFirm,
      company: _effectiveCompany,
      category: _effectiveCategory,
      subcategory: _effectiveSubcategory,
      query: _query,
    );
    final rawProducts = _tickedCompanies.isEmpty
        ? rawBase
        : rawBase.where((p) => _tickedCompanies.contains(p.company)).toList();

    bool hasAnyLiveStock(CatalogProduct p) => p.hasVariants
        ? p.variants.any(
            (v) =>
                OrderCatalogService.getLiveStock(p.id, variantLabel: v.label) >
                0,
          )
        : OrderCatalogService.getLiveStock(p.id) > 0;

    final products = widget.isSalesMode
        ? [
            ...rawProducts.where(hasAnyLiveStock),
            ...rawProducts.where((p) => !hasAnyLiveStock(p)),
          ]
        : rawProducts;

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header & Filter Controls
          Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(11)),
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LayoutBuilder(
                  builder: (context, hdrBox) {
                    final tightHeader = hdrBox.maxWidth < 270;
                    return Row(
                      children: [
                        const Icon(
                          Icons.inventory_2_outlined,
                          size: 15,
                          color: AppTheme.primary,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            'Product Catalog (${products.length})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: tightHeader ? 11.5 : 12.5,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                        if (_hasActiveFilters)
                          TextButton.icon(
                            onPressed: _resetFilters,
                            icon: const Icon(Icons.clear_all_rounded, size: 13),
                            label: Text(
                              'Reset',
                              style: TextStyle(
                                fontSize: tightHeader ? 10.5 : 11.5,
                              ),
                            ),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              minimumSize: Size.zero,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 3,
                              ),
                            ),
                          ),
                        if (widget.onAddNewProduct != null)
                          OutlinedButton.icon(
                            onPressed: widget.onAddNewProduct,
                            icon: const Icon(Icons.add_box_outlined, size: 13),
                            label: Text(
                              tightHeader ? 'SKU' : 'New SKU',
                              style: TextStyle(
                                fontSize: tightHeader ? 10.5 : 11.5,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              minimumSize: Size.zero,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 3,
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const ValueKey('erp_catalog_search_input'),
                  controller: _searchController,
                  onChanged: (v) => setState(() => _query = v),
                  style: const TextStyle(fontSize: 12.5),
                  decoration: InputDecoration(
                    hintText: 'Search product name, brand, category, pack...',
                    hintStyle: const TextStyle(fontSize: 12),
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close, size: 16),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                          ),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final halfWidth = (constraints.maxWidth - 8) / 2;
                    return Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        SizedBox(
                          width: halfWidth,
                          child: _CompactFilterDropdown(
                            key: const ValueKey('erp_catalog_firm_filter'),
                            label: 'Firm Catalog',
                            value: _selectedFirm,
                            items: const ['All', 'Purva Enterprises', 'Manas Sales'],
                            itemLabelBuilder: (v) => v == 'All' ? 'All Firms' : v,
                            onChanged: (v) => setState(() {
                              _selectedFirm = v ?? 'All';
                              _selectedCompany = 'All Companies';
                              _selectedCategory = 'All Category';
                              _selectedSubcategory = 'All Subcategory';
                            }),
                          ),
                        ),
                        SizedBox(
                          width: halfWidth,
                          child: _CompactFilterDropdown(
                            key: const ValueKey('erp_catalog_company_filter'),
                            label: 'Company',
                            value: _selectedCompany,
                            items: companies,
                            onChanged: (v) => setState(() {
                              _selectedCompany = v ?? 'All Companies';
                              _selectedCategory = 'All Category';
                              _selectedSubcategory = 'All Subcategory';
                            }),
                          ),
                        ),
                        SizedBox(
                          width: halfWidth,
                          child: _CompactFilterDropdown(
                            key: const ValueKey('erp_catalog_category_filter'),
                            label: 'Category',
                            value: _selectedCategory,
                            items: categories,
                            onChanged: (v) => setState(() {
                              _selectedCategory = v ?? 'All Category';
                              _selectedSubcategory = 'All Subcategory';
                            }),
                          ),
                        ),
                        SizedBox(
                          width: halfWidth,
                          child: _CompactFilterDropdown(
                            key: const ValueKey('erp_catalog_subcategory_filter'),
                            label: 'Subcategory',
                            value: _selectedSubcategory,
                            items: subcategories,
                            onChanged: (v) => setState(() {
                              _selectedSubcategory = v ?? 'All Subcategory';
                            }),
                          ),
                        ),
                      ],
                    );
                  },
                ),
                if (allCompanyNames.length > 1) ...[
                  const SizedBox(height: 6),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        FilterChip(
                          label: const Text('All Companies', style: TextStyle(fontSize: 10.5)),
                          selected: _tickedCompanies.isEmpty,
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          onSelected: (_) => setState(() {
                            _tickedCompanies.clear();
                            _selectedCompany = 'All Companies';
                          }),
                        ),
                        const SizedBox(width: 4),
                        ...allCompanyNames.map((comp) {
                          final checked = _tickedCompanies.contains(comp);
                          return Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: FilterChip(
                              key: ValueKey('catalog_company_tick_$comp'),
                              label: Text(comp, style: const TextStyle(fontSize: 10.5)),
                              selected: checked,
                              showCheckmark: true,
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              onSelected: (v) => setState(() {
                                _selectedCompany = 'All Companies';
                                if (v) {
                                  _tickedCompanies.add(comp);
                                } else {
                                  _tickedCompanies.remove(comp);
                                }
                              }),
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),

          // Scrollable Product Rows
          Expanded(
            child: products.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.search_off_rounded, size: 32, color: Color(0xFF94A3B8)),
                          const SizedBox(height: 8),
                          const Text(
                            'No matching products found.',
                            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                          ),
                          const SizedBox(height: 4),
                          TextButton(
                            onPressed: _resetFilters,
                            child: const Text('Show All Catalog Products'),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(8),
                    itemCount: products.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (context, index) {
                      final product = products[index];
                      final hasVariants = product.hasVariants;
                      final sortedVariants = hasVariants
                          ? ProductPackVariant.sortMrpWise(product.variants)
                          : const <ProductPackVariant>[];
                      final selectedLabel = hasVariants
                          ? (_selectedVariants[product.id] ?? sortedVariants.first.label)
                          : null;
                      final selectedVariant = hasVariants
                          ? (sortedVariants
                                  .where((v) =>
                                      v.label.trim().toLowerCase() ==
                                      (selectedLabel ?? '').trim().toLowerCase())
                                  .firstOrNull ??
                              sortedVariants.first)
                          : null;
                      final availBatches =
                          product.batchesForVariant(selectedVariant?.label);
                      final selBatchId = _selectedBatches[product.id];
                      final selectedBatch = availBatches.isEmpty
                          ? null
                          : (availBatches
                                  .where((b) => b.id == selBatchId)
                                  .firstOrNull ??
                              product.activeBatchForSale(
                                variantLabel: selectedVariant?.label,
                              ) ??
                              availBatches.first);
                      final liveStock = OrderCatalogService.getLiveStock(
                        product.id,
                        variantLabel: selectedVariant?.label,
                        batchId: selectedBatch?.id,
                        batchNo: selectedBatch?.batchNo,
                      );
                      final variantResolved =
                          hasVariants ? product.resolveVariant(selectedVariant) : product;
                      final resolved = selectedBatch != null
                          ? variantResolved.resolveBatch(selectedBatch)
                          : variantResolved;
                      final displayRate = widget.isSalesMode
                          ? resolved.rate
                          : (resolved.purchaseRate > 0 ? resolved.purchaseRate : resolved.rate);

                      return Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: liveStock > 0
                                ? const Color(0xFFE2E8F0)
                                : const Color(0xFFF1F5F9),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(7),
                              child: Container(
                                width: 40,
                                height: 40,
                                color: const Color(0xFFF1F5F9),
                                child: CatalogProductImage(
                                  photoBase64: product.photoBase64,
                                  photoUrl: product.photoUrl,
                                  iconSize: 20,
                                  cacheWidth: 96,
                                ),
                              ),
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    product.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12.5,
                                      color: AppTheme.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${product.company} • ${product.category} › ${product.subcategory}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      if (hasVariants && selectedVariant != null)
                                        ConstrainedBox(
                                          constraints: const BoxConstraints(maxWidth: 168),
                                          child: Container(
                                            height: 24,
                                            padding: const EdgeInsets.symmetric(horizontal: 6),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFF8FAFC),
                                              borderRadius: BorderRadius.circular(6),
                                              border: Border.all(color: const Color(0xFFCBD5E1)),
                                            ),
                                            child: DropdownButtonHideUnderline(
                                              child: DropdownButton<String>(
                                                value: selectedVariant.label,
                                                isExpanded: true,
                                                isDense: true,
                                                style: const TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: Color(0xFF0F172A),
                                                ),
                                                items: sortedVariants
                                                    .map(
                                                      (v) => DropdownMenuItem(
                                                        value: v.label,
                                                        child: Text(
                                                          '${v.dropdownDisplayLabel(includeCaseTag: false, includeMargin: false)} (Stk: ${OrderCatalogService.getLiveStock(product.id, variantLabel: v.label).toInt()})',
                                                          maxLines: 1,
                                                          overflow: TextOverflow.ellipsis,
                                                          style: const TextStyle(fontSize: 10.5),
                                                        ),
                                                      ),
                                                    )
                                                    .toList(),
                                                onChanged: (val) {
                                                  if (val == null) return;
                                                  setState(() {
                                                    _selectedVariants[product.id] = val;
                                                  });
                                                },
                                              ),
                                            ),
                                          ),
                                        )
                                      else if (product.packing.isNotEmpty)
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFF1F5F9),
                                            borderRadius: BorderRadius.circular(5),
                                          ),
                                          child: Text(
                                            product.packing,
                                            style: const TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w600,
                                              color: Color(0xFF475569),
                                            ),
                                          ),
                                        ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: liveStock > 0
                                              ? const Color(0xFFDCFCE7)
                                              : const Color(0xFFFEF3C7),
                                          borderRadius: BorderRadius.circular(5),
                                        ),
                                        child: Text(
                                          'Stk: ${liveStock.toInt()} UT',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w800,
                                            color: liveStock > 0
                                                ? const Color(0xFF15803D)
                                                : const Color(0xFFB45309),
                                          ),
                                        ),
                                      ),
                                      Text(
                                        widget.isSalesMode
                                            ? 'Sale: ${CurrencyFormatter.format(displayRate)}'
                                            : 'Pur: ${CurrencyFormatter.format(displayRate)}',
                                        style: const TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF334155),
                                        ),
                                      ),
                                      if (availBatches.isNotEmpty &&
                                          selectedBatch != null)
                                        ConstrainedBox(
                                          constraints: const BoxConstraints(maxWidth: 165),
                                          child: Container(
                                            height: 24,
                                            padding: const EdgeInsets.symmetric(horizontal: 6),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFEEF2FF),
                                              borderRadius: BorderRadius.circular(6),
                                              border: Border.all(
                                                color: const Color(0xFFC7D2FE),
                                              ),
                                            ),
                                            child: DropdownButtonHideUnderline(
                                              child: DropdownButton<String>(
                                                value: selectedBatch.id,
                                                isExpanded: true,
                                                isDense: true,
                                                style: const TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w700,
                                                  color: Color(0xFF3730A3),
                                                ),
                                                items: availBatches
                                                    .map(
                                                      (b) => DropdownMenuItem(
                                                        value: b.id,
                                                        child: Text(
                                                          '${b.batchNo} • ${b.formattedStock} UT',
                                                          maxLines: 1,
                                                          overflow: TextOverflow.ellipsis,
                                                          style: const TextStyle(fontSize: 10),
                                                        ),
                                                      ),
                                                    )
                                                    .toList(),
                                                onChanged: (bid) {
                                                  if (bid == null) return;
                                                  setState(() => _selectedBatches[product.id] = bid);
                                                },
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.icon(
                              onPressed: () {
                                if (widget.onAddBatchItem != null) {
                                  widget.onAddBatchItem!(
                                    product,
                                    selectedVariant,
                                    selectedBatch,
                                  );
                                } else {
                                  widget.onAddItem(product, selectedVariant);
                                }
                              },
                              icon: const Icon(Icons.add_rounded, size: 15),
                              label: const Text('Add', style: TextStyle(fontSize: 11.5)),
                              style: FilledButton.styleFrom(
                                backgroundColor: widget.isSalesMode
                                    ? AppTheme.primary
                                    : const Color(0xFF0F766E),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                minimumSize: const Size(64, 34),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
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
  }
}

class _CompactFilterDropdown extends StatelessWidget {
  final String label;
  final String value;
  final List<String> items;
  final String Function(String)? itemLabelBuilder;
  final ValueChanged<String?> onChanged;

  const _CompactFilterDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    this.itemLabelBuilder,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final safeValue = items.contains(value) ? value : items.first;
    return DropdownButtonFormField<String>(
      key: ValueKey('erp_dd_${label}_${safeValue}_${items.length}'),
      initialValue: safeValue,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(fontSize: 11),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
        filled: true,
        fillColor: const Color(0xFFF8FAFC),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
        ),
      ),
      style: const TextStyle(fontSize: 11.5, color: Color(0xFF0F172A), fontWeight: FontWeight.w600),
      items: items
          .map(
            (e) => DropdownMenuItem(
              value: e,
              child: Text(
                itemLabelBuilder != null ? itemLabelBuilder!(e) : e,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5),
              ),
            ),
          )
          .toList(),
      onChanged: onChanged,
    );
  }
}
