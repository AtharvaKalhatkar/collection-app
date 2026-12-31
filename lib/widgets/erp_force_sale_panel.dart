import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/order_model.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/theme.dart';
import 'clean_ui.dart';

/// ERP `Stock & Catalog > Force Sale` management panel.
/// Lists all products in the active firm so staff can pick one or more
/// products, set an inclusive date interval (`startDate` -> `endDate`), and
/// save. While active, matching products float to the top of their company
/// with a `NEW` tag across both ERP and Order Booking logins.
class ErpForceSalePanel extends StatefulWidget {
  final ValueNotifier<String>? firmNotifier;

  const ErpForceSalePanel({super.key, this.firmNotifier});

  @override
  State<ErpForceSalePanel> createState() => _ErpForceSalePanelState();
}

class _ErpForceSalePanelState extends State<ErpForceSalePanel> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  String _companyFilter = 'All Companies';
  bool _onlyActiveFilter = false;
  DateTime _startDate = ForceSaleRule.dateOnly(DateTime.now());
  DateTime _endDate = ForceSaleRule.dateOnly(
    DateTime.now().add(const Duration(days: 7)),
  );
  final Set<String> _selectedRuleIds = {};
  bool _saving = false;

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
    super.dispose();
  }

  void _onFirmChanged() {
    if (!mounted) return;
    setState(() {
      _companyFilter = 'All Companies';
      _selectedRuleIds.clear();
    });
  }

  Future<void> _pickStartDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _startDate,
      firstDate: DateTime(2024, 1, 1),
      lastDate: DateTime(2032, 12, 31),
    );
    if (picked == null || !mounted) return;
    final clean = ForceSaleRule.dateOnly(picked);
    setState(() {
      _startDate = clean;
      if (_endDate.isBefore(_startDate)) {
        _endDate = _startDate;
      }
    });
  }

  Future<void> _pickEndDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _endDate.isBefore(_startDate) ? _startDate : _endDate,
      firstDate: _startDate,
      lastDate: DateTime(2032, 12, 31),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _endDate = ForceSaleRule.dateOnly(picked);
    });
  }

  void _applyPresetDays(int days) {
    setState(() {
      _endDate = ForceSaleRule.dateOnly(_startDate.add(Duration(days: days)));
    });
  }

  List<_ForceSaleCandidateRow> _buildCandidateRows(DateTime today) {
    final allProducts = OrderCatalogService.getProducts(
      firm: _firm,
      company: _companyFilter == 'All Companies' ? null : _companyFilter,
      query: _query,
    );
    final tokens = OrderCatalogService.tokenizeProductQuery(_query);
    bool matchesSearch(CatalogProduct prod, {ProductPackVariant? variant}) {
      if (tokens.isEmpty) return true;
      final corpus = OrderCatalogService.buildSearchCorpus(
        prod,
        variant: variant,
      );
      return tokens.every(
        (t) => OrderCatalogService.tokenMatchesCorpus(corpus, t),
      );
    }

    final out = <_ForceSaleCandidateRow>[];
    for (final p in allProducts) {
      if (p.hasMultiVariants) {
        for (final v in p.variants) {
          if (!matchesSearch(p, variant: v)) continue;
          final resolved = p.resolveVariant(v);
          final ruleId = ForceSaleRule.ruleKey(p.firm, p.id, v.label);
          final rule = OrderCatalogService.forceSaleRuleFor(
            firm: p.firm,
            productId: p.id,
            variantLabel: v.label,
          );
          if (_onlyActiveFilter && (rule == null || !rule.isActiveOn(today))) {
            continue;
          }
          out.add(
            _ForceSaleCandidateRow(
              ruleId: ruleId,
              product: p,
              variant: v,
              label: resolved.tallyDisplayName(v),
              stock: OrderCatalogService.getLiveStock(p.id, variantLabel: v.label),
              saleRate: resolved.saleRateWithGst,
              mrp: resolved.mrp,
              rule: rule,
            ),
          );
        }
      } else {
        if (!matchesSearch(p)) continue;
        final singleVar = p.hasVariants ? p.variants.first : null;
        final resolved = p.resolveVariant(singleVar);
        final ruleId = ForceSaleRule.ruleKey(p.firm, p.id, null);
        final rule = OrderCatalogService.forceSaleRuleFor(
          firm: p.firm,
          productId: p.id,
        );
        if (_onlyActiveFilter && (rule == null || !rule.isActiveOn(today))) {
          continue;
        }
        out.add(
          _ForceSaleCandidateRow(
            ruleId: ruleId,
            product: p,
            variant: null,
            label: resolved.name,
            stock: OrderCatalogService.getLiveStock(
              p.id,
              variantLabel: singleVar?.label,
            ),
            saleRate: resolved.saleRateWithGst,
            mrp: resolved.mrp,
            rule: rule,
          ),
        );
      }
    }

    int rank(_ForceSaleCandidateRow r) {
      if (r.rule != null && r.rule!.isActiveOn(today)) return 0;
      if (r.rule != null && r.rule!.isUpcomingOn(today)) return 1;
      if (r.rule != null) return 2;
      return 3;
    }

    out.sort((a, b) {
      final ra = rank(a);
      final rb = rank(b);
      if (ra != rb) return ra.compareTo(rb);
      final compCmp = a.product.company.toLowerCase().compareTo(
        b.product.company.toLowerCase(),
      );
      if (compCmp != 0) return compCmp;
      return a.label.toLowerCase().compareTo(b.label.toLowerCase());
    });
    return out;
  }

  Future<void> _saveSelected(
    CollectionProvider provider,
    List<_ForceSaleCandidateRow> allRowsForFirm,
  ) async {
    if (_selectedRuleIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select at least 1 product to set Force Sale period.'),
        ),
      );
      return;
    }
    final byId = {for (final r in allRowsForFirm) r.ruleId: r};
    final toSave = <ForceSaleRule>[];
    for (final id in _selectedRuleIds) {
      final row = byId[id];
      if (row == null) continue;
      toSave.add(
        ForceSaleRule(
          id: row.ruleId,
          firm: row.product.firm,
          company: row.product.company,
          productId: row.product.id,
          variantLabel: row.variant?.label,
          productName: row.label,
          startDate: _startDate,
          endDate: _endDate,
        ),
      );
    }
    if (toSave.isEmpty) return;
    setState(() => _saving = true);
    try {
      await provider.saveForceSaleRulesForProducts(toSave);
      if (!mounted) return;
      final dateFmt = DateFormat('dd MMM yyyy');
      setState(() => _selectedRuleIds.clear());
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF15803D),
          content: Text(
            'Saved Force Sale for ${toSave.length} product(s): ${dateFmt.format(_startDate)} – ${dateFmt.format(_endDate)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveSingleRow(
    CollectionProvider provider,
    _ForceSaleCandidateRow row,
  ) async {
    setState(() => _saving = true);
    try {
      await provider.saveForceSaleRule(
        ForceSaleRule(
          id: row.ruleId,
          firm: row.product.firm,
          company: row.product.company,
          productId: row.product.id,
          variantLabel: row.variant?.label,
          productName: row.label,
          startDate: _startDate,
          endDate: _endDate,
        ),
      );
      if (!mounted) return;
      final dateFmt = DateFormat('dd MMM yyyy');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF15803D),
          content: Text(
            'Force Sale saved for ${row.label} (${dateFmt.format(_startDate)} – ${dateFmt.format(_endDate)})',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final today = ForceSaleRule.dateOnly(DateTime.now());
    final dateFmt = DateFormat('dd MMM yyyy');
    final shortFmt = DateFormat('dd MMM');

    final companies = <String>[
      'All Companies',
      ...OrderCatalogService.getCompanies(_firm),
    ];
    if (!companies.contains(_companyFilter)) {
      _companyFilter = 'All Companies';
    }

    final firmRules = provider.forceSaleRules
        .where((r) => r.firm.trim().toLowerCase() == _firm.trim().toLowerCase())
        .toList();
    final activeCount = firmRules.where((r) => r.isActiveOn(today)).length;
    final upcomingCount = firmRules.where((r) => r.isUpcomingOn(today)).length;

    final visibleRows = _buildCandidateRows(today);
    final allSelectableForSave = _companyFilter == 'All Companies' &&
            _query.trim().isEmpty &&
            !_onlyActiveFilter
        ? visibleRows
        : OrderCatalogService.getProducts(firm: _firm)
              .expand(
                (p) => p.hasMultiVariants
                    ? p.variants.map(
                        (v) => _ForceSaleCandidateRow(
                          ruleId: ForceSaleRule.ruleKey(
                            p.firm,
                            p.id,
                            v.label,
                          ),
                          product: p,
                          variant: v,
                          label: p.resolveVariant(v).tallyDisplayName(v),
                          stock: OrderCatalogService.getLiveStock(
                            p.id,
                            variantLabel: v.label,
                          ),
                          saleRate: p.resolveVariant(v).saleRateWithGst,
                          mrp: p.resolveVariant(v).mrp,
                          rule: null,
                        ),
                      )
                    : [
                        _ForceSaleCandidateRow(
                          ruleId: ForceSaleRule.ruleKey(p.firm, p.id, null),
                          product: p,
                          variant: null,
                          label: p.resolveVariant(
                            p.hasVariants ? p.variants.first : null,
                          ).name,
                          stock: OrderCatalogService.getLiveStock(
                            p.id,
                            variantLabel: p.hasVariants
                                ? p.variants.first.label
                                : null,
                          ),
                          saleRate: p
                              .resolveVariant(
                                p.hasVariants ? p.variants.first : null,
                              )
                              .saleRateWithGst,
                          mrp: p
                              .resolveVariant(
                                p.hasVariants ? p.variants.first : null,
                              )
                              .mrp,
                          rule: null,
                        ),
                      ],
              )
              .toList();

    final dayCount = _endDate.difference(_startDate).inDays + 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top Force Sale Period & Save Bar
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
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Force Sale • $_firm',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const Text(
                        'Select product(s), choose the Force Sale period, and click Save — selected items show at the top of their company with a NEW tag across ERP & Order Login.',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 6,
                    children: [
                      Chip(
                        backgroundColor: const Color(0xFFFEE2E2),
                        label: Text(
                          'Active NEW: $activeCount',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFB91C1C),
                          ),
                        ),
                      ),
                      if (upcomingCount > 0)
                        Chip(
                          backgroundColor: const Color(0xFFFEF3C7),
                          label: Text(
                            'Upcoming: $upcomingCount',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFFB45309),
                            ),
                          ),
                        ),
                      Chip(
                        backgroundColor: const Color(0xFFEFF6FF),
                        label: Text(
                          'Selected: ${_selectedRuleIds.length}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF1E3A8A),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('force_sale_start_date_btn'),
                    onPressed: _saving ? null : _pickStartDate,
                    icon: const Icon(Icons.date_range_outlined, size: 16),
                    label: Text(
                      'From: ${dateFmt.format(_startDate)}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('force_sale_end_date_btn'),
                    onPressed: _saving ? null : _pickEndDate,
                    icon: const Icon(Icons.event_available_outlined, size: 16),
                    label: Text(
                      'To: ${dateFmt.format(_endDate)} ($dayCount ${dayCount == 1 ? 'day' : 'days'})',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  for (final preset in const [
                    (label: 'Today', days: 0),
                    (label: '7 Days', days: 7),
                    (label: '15 Days', days: 15),
                    (label: '30 Days', days: 30),
                  ])
                    ChoiceChip(
                      key: ValueKey('force_sale_preset_${preset.days}'),
                      label: Text(
                        preset.label,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      selected:
                          _endDate ==
                          ForceSaleRule.dateOnly(
                            _startDate.add(Duration(days: preset.days)),
                          ),
                      onSelected: _saving
                          ? null
                          : (_) => _applyPresetDays(preset.days),
                    ),
                  FilledButton.icon(
                    key: const ValueKey('force_sale_save_btn'),
                    onPressed: _saving
                        ? null
                        : () => _saveSelected(provider, allSelectableForSave),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF0F766E),
                    ),
                    icon: _saving
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.save_rounded, size: 16),
                    label: Text(
                      _selectedRuleIds.isEmpty
                          ? 'Save Force Sale'
                          : 'Save Force Sale (${_selectedRuleIds.length})',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 240,
                    child: TextField(
                      key: const ValueKey('force_sale_search_field'),
                      controller: _searchCtrl,
                      decoration: const InputDecoration(
                        hintText: 'Search all products...',
                        prefixIcon: Icon(Icons.search, size: 18),
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (v) => setState(() => _query = v),
                    ),
                  ),
                  SizedBox(
                    width: 180,
                    child: DropdownButtonFormField<String>(
                      key: ValueKey(
                        'force_sale_comp_${_companyFilter}_${companies.length}',
                      ),
                      initialValue: _companyFilter,
                      isExpanded: true,
                      isDense: true,
                      decoration: const InputDecoration(
                        labelText: 'Company',
                        border: OutlineInputBorder(),
                      ),
                      items: companies
                          .map(
                            (c) => DropdownMenuItem(
                              value: c,
                              child: Text(c, overflow: TextOverflow.ellipsis),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => setState(
                        () => _companyFilter = v ?? 'All Companies',
                      ),
                    ),
                  ),
                  FilterChip(
                    key: const ValueKey('force_sale_only_active_filter'),
                    label: const Text(
                      'Force Sale Only',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    selected: _onlyActiveFilter,
                    onSelected: (v) => setState(() => _onlyActiveFilter = v),
                  ),
                  if (visibleRows.isNotEmpty)
                    TextButton(
                      onPressed: () => setState(() {
                        final visibleIds = visibleRows.map((r) => r.ruleId);
                        if (visibleIds.every(_selectedRuleIds.contains)) {
                          _selectedRuleIds.removeAll(visibleIds);
                        } else {
                          _selectedRuleIds.addAll(visibleIds);
                        }
                      }),
                      child: Text(
                        visibleRows.every(
                              (r) => _selectedRuleIds.contains(r.ruleId),
                            )
                            ? 'Unselect Visible'
                            : 'Select Visible (${visibleRows.length})',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  if (_selectedRuleIds.isNotEmpty)
                    TextButton(
                      onPressed: () => setState(() => _selectedRuleIds.clear()),
                      child: const Text(
                        'Clear Selection',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: visibleRows.isEmpty
              ? Center(
                  child: Text(
                    _onlyActiveFilter
                        ? 'No active Force Sale products right now.'
                        : 'No products match the current search/company filter.',
                    style: const TextStyle(
                      fontSize: 13.5,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                )
              : ListView.separated(
                  itemCount: visibleRows.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (ctx, i) {
                    final row = visibleRows[i];
                    final rule = row.rule;
                    final isActive = rule != null && rule.isActiveOn(today);
                    final isUpcoming = rule != null && rule.isUpcomingOn(today);
                    final isExpired = rule != null && rule.isExpiredOn(today);
                    final selected = _selectedRuleIds.contains(row.ruleId);
                    return Material(
                      color: isActive
                          ? const Color(0xFFFFFBEB)
                          : (selected
                                ? const Color(0xFFF0FDF4)
                                : Colors.white),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(
                          color: isActive
                              ? const Color(0xFFF59E0B)
                              : (selected
                                    ? const Color(0xFF16A34A)
                                    : AppTheme.border),
                          width: isActive || selected ? 1.4 : 1.0,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => setState(() {
                          if (selected) {
                            _selectedRuleIds.remove(row.ruleId);
                          } else {
                            _selectedRuleIds.add(row.ruleId);
                          }
                        }),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          child: Row(
                            children: [
                              Checkbox(
                                key: ValueKey(
                                  'force_sale_checkbox_${row.ruleId}',
                                ),
                                value: selected,
                                onChanged: (v) => setState(() {
                                  if (v == true) {
                                    _selectedRuleIds.add(row.ruleId);
                                  } else {
                                    _selectedRuleIds.remove(row.ruleId);
                                  }
                                }),
                              ),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: SizedBox(
                                  width: 40,
                                  height: 40,
                                  child: CatalogProductImage(
                                    photoBase64: row.product.photoBase64,
                                    photoUrl: row.product.photoUrl,
                                    cacheWidth: 96,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 3,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          row.label,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 13,
                                            color: Color(0xFF0F172A),
                                          ),
                                        ),
                                        if (isActive)
                                          Container(
                                            key: ValueKey(
                                              'force_sale_new_tag_${row.ruleId}',
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 1.5,
                                            ),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFDC2626),
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: const Text(
                                              'NEW',
                                              style: TextStyle(
                                                fontSize: 9.5,
                                                fontWeight: FontWeight.w900,
                                                letterSpacing: 0.4,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ),
                                        if (rule != null)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 1.5,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isActive
                                                  ? const Color(0xFFDCFCE7)
                                                  : (isUpcoming
                                                        ? const Color(
                                                            0xFFFEF3C7,
                                                          )
                                                        : const Color(
                                                            0xFFF1F5F9,
                                                          )),
                                              borderRadius:
                                                  BorderRadius.circular(5),
                                            ),
                                            child: Text(
                                              '${shortFmt.format(rule.startDate)} – ${shortFmt.format(rule.endDate)}'
                                              '${isUpcoming ? ' (Upcoming)' : (isExpired ? ' (Expired)' : '')}',
                                              style: TextStyle(
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w700,
                                                color: isActive
                                                    ? const Color(0xFF15803D)
                                                    : (isUpcoming
                                                          ? const Color(
                                                              0xFFB45309,
                                                            )
                                                          : const Color(
                                                              0xFF64748B,
                                                            )),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${row.product.company} • ${row.product.category} • MRP ${CurrencyFormatter.format(row.mrp)} • Sale ₹${row.saleRate.toStringAsFixed(2)} • Stk ${row.stock.toInt()}',
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: Color(0xFF64748B),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              OutlinedButton(
                                key: ValueKey(
                                  'force_sale_quick_set_${row.ruleId}',
                                ),
                                onPressed: _saving
                                    ? null
                                    : () => _saveSingleRow(provider, row),
                                style: OutlinedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                ),
                                child: Text(
                                  rule == null ? 'Set Period' : 'Update Dates',
                                  style: const TextStyle(fontSize: 11.5),
                                ),
                              ),
                              if (rule != null) ...[
                                const SizedBox(width: 4),
                                IconButton(
                                  key: ValueKey(
                                    'force_sale_remove_${row.ruleId}',
                                  ),
                                  tooltip: 'Remove Force Sale',
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                    color: AppTheme.balanceDueColor,
                                  ),
                                  onPressed: _saving
                                      ? null
                                      : () => provider.removeForceSaleRule(
                                          rule.id,
                                        ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _ForceSaleCandidateRow {
  final String ruleId;
  final CatalogProduct product;
  final ProductPackVariant? variant;
  final String label;
  final double stock;
  final double saleRate;
  final double mrp;
  final ForceSaleRule? rule;

  const _ForceSaleCandidateRow({
    required this.ruleId,
    required this.product,
    required this.variant,
    required this.label,
    required this.stock,
    required this.saleRate,
    required this.mrp,
    required this.rule,
  });
}
