import 'package:flutter/material.dart';
import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../services/order_catalog_service.dart';
import '../utils/currency_formatter.dart';

/// Shared Tally GST Ledger options for Sales (F8) and Purchase (F9) vouchers.
class TallyLedgerCatalog {
  TallyLedgerCatalog._();

  static const String autoLedger = 'Auto (Item-wise GST)';

  static const List<String> salesLedgers = [
    autoLedger,
    'Sales GST 5%',
    'Sales GST 12%',
    'Sales GST 18%',
    'Sales GST Nil',
  ];

  static const List<String> purchaseLedgers = [
    autoLedger,
    'Purchases GST 5 %',
    'Purchases GST 12 %',
    'Purchases GST 18 %',
    'Purchase GST Nill',
  ];

  /// Returns fixed GST % override when a specific GST ledger is picked,
  /// or `null` when [autoLedger] is active.
  static double? fixedGstForLedger(String ledger) {
    final norm = ledger.trim().toLowerCase();
    if (norm == autoLedger.toLowerCase()) return null;
    if (norm.contains('nil')) return 0.0;
    if (norm.contains('5')) return 5.0;
    if (norm.contains('12')) return 12.0;
    if (norm.contains('18')) return 18.0;
    if (norm.contains('28')) return 28.0;
    return null;
  }

  /// Applies a chosen Tally GST ledger to a list of bill lines.
  static List<ErpBillLineItem> applyLedgerToItems(
    List<ErpBillLineItem> items,
    String ledger,
  ) {
    final fixedGst = fixedGstForLedger(ledger);
    if (fixedGst == null) return items;
    return items.map((e) => e.copyWith(gstPercent: fixedGst)).toList();
  }
}

/// Flattened stock item + optional pack variant for Tally keyboard fast-entry.
class TallyStockItemOption {
  final CatalogProduct product;
  final ProductPackVariant? variant;

  const TallyStockItemOption({
    required this.product,
    this.variant,
  });

  String get displayName => variant != null && variant!.label.trim().isNotEmpty
      ? '${product.name} (${variant!.label.trim()})'
      : product.name;

  String get searchIndex => [
        product.name,
        variant?.label ?? '',
        product.company,
        product.category,
        product.subcategory,
        product.code ?? '',
      ].join(' ').toLowerCase();

  double get liveStock => variant?.stock ?? product.stock;

  double get saleRate =>
      (variant != null && variant!.rate > 0) ? variant!.rate : product.rate;

  double get purchaseRate => (variant != null && variant!.purchaseRate > 0)
      ? variant!.purchaseRate
      : product.purchaseRate;

  double get gstPercent => (variant != null && variant!.gstPercent > 0)
      ? variant!.gstPercent
      : product.gstPercent;

  String get unit => (variant != null && variant!.defaultUnit.trim().isNotEmpty)
      ? variant!.defaultUnit
      : product.defaultUnit;

  static List<TallyStockItemOption> buildOptions({String? preferredFirm}) {
    final out = <TallyStockItemOption>[];
    for (final product in OrderCatalogService.allProducts) {
      if (product.hasVariants) {
        for (final v in product.variants) {
          out.add(TallyStockItemOption(product: product, variant: v));
        }
      } else {
        out.add(TallyStockItemOption(product: product));
      }
    }
    if (preferredFirm != null &&
        preferredFirm.trim().isNotEmpty &&
        preferredFirm != 'All') {
      final firmLower = preferredFirm.trim().toLowerCase();
      out.sort((a, b) {
        final aMatch = a.product.firm.trim().toLowerCase() == firmLower ? 0 : 1;
        final bMatch = b.product.firm.trim().toLowerCase() == firmLower ? 0 : 1;
        if (aMatch != bMatch) return aMatch.compareTo(bMatch);
        return a.displayName.compareTo(b.displayName);
      });
    } else {
      out.sort((a, b) => a.displayName.compareTo(b.displayName));
    }
    return out;
  }
}

/// Clickable Tally Prime function-key pill (e.g. `F8 Sales`, `F9 Purchase`).
class TallyKeyHintPill extends StatelessWidget {
  final String keyLabel;
  final String actionLabel;
  final bool isActive;
  final VoidCallback? onTap;
  final Color activeColor;

  const TallyKeyHintPill({
    super.key,
    required this.keyLabel,
    required this.actionLabel,
    this.isActive = false,
    this.onTap,
    this.activeColor = const Color(0xFF0F766E),
  });

  @override
  Widget build(BuildContext context) {
    final bg = isActive ? activeColor : const Color(0xFF1E293B);
    final keyBg = isActive ? const Color(0xFFFACC15) : const Color(0xFF334155);
    final keyFg = isActive ? const Color(0xFF0F172A) : const Color(0xFFFACC15);

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: isActive ? const Color(0xFF5EEAD4) : const Color(0xFF334155),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: keyBg,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  keyLabel,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: keyFg,
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Text(
                actionLabel,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tally Prime inline `"Name of Stock Item"` keyboard Autocomplete entry bar.
class TallyStockItemAutocompleteBar extends StatefulWidget {
  final bool isSales;
  final String preferredFirm;
  final void Function(CatalogProduct product, ProductPackVariant? variant) onItemSelected;
  final FocusNode? focusNode;
  final bool refocusOnSelect;
  final bool showCatalogPane;
  final VoidCallback? onToggleCatalogPane;
  final VoidCallback? onAddNewItem;
  final Key? addNewItemKey;
  final VoidCallback? onEmptyEnter;
  final String accentLabel;

  const TallyStockItemAutocompleteBar({
    super.key,
    required this.isSales,
    required this.preferredFirm,
    required this.onItemSelected,
    this.focusNode,
    this.refocusOnSelect = true,
    this.showCatalogPane = true,
    this.onToggleCatalogPane,
    this.onAddNewItem,
    this.addNewItemKey,
    this.onEmptyEnter,
    this.accentLabel = 'Name of Item (Type & Enter)',
  });

  @override
  State<TallyStockItemAutocompleteBar> createState() =>
      _TallyStockItemAutocompleteBarState();
}

class _TallyStockItemAutocompleteBarState
    extends State<TallyStockItemAutocompleteBar> {
  final TextEditingController _controller = TextEditingController();
  FocusNode? _ownedFocusNode;
  bool _handledSubmitSelection = false;

  FocusNode get _effectiveFocus =>
      widget.focusNode ?? (_ownedFocusNode ??= FocusNode());

  Iterable<TallyStockItemOption> _matchingOptions(String rawText) {
    final q = rawText.trim().toLowerCase();
    final all = TallyStockItemOption.buildOptions(
      preferredFirm: widget.preferredFirm,
    );
    if (q.isEmpty) return all.take(20);
    final tokens = q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty);
    return all
        .where((opt) => tokens.every(opt.searchIndex.contains))
        .take(30);
  }

  void _commitSelection(TallyStockItemOption option) {
    widget.onItemSelected(option.product, option.variant);
    _controller.clear();
    if (widget.refocusOnSelect) {
      _effectiveFocus.requestFocus();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _ownedFocusNode?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.isSales
        ? const Color(0xFF0F766E)
        : const Color(0xFF1D4ED8);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFFEFCE8),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFFDE047)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: accent,
              borderRadius: BorderRadius.circular(5),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.keyboard_return, size: 13, color: Colors.white),
                const SizedBox(width: 4),
                Text(
                  widget.isSales ? 'F8 Item Entry' : 'F9 Item Entry',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) =>
                  RawAutocomplete<TallyStockItemOption>(
                textEditingController: _controller,
                focusNode: _effectiveFocus,
                displayStringForOption: (opt) => opt.displayName,
                optionsBuilder: (TextEditingValue textValue) =>
                    _matchingOptions(textValue.text),
                onSelected: (option) {
                  _handledSubmitSelection = true;
                  _commitSelection(option);
                },
                fieldViewBuilder: (
                  context,
                  textController,
                  focusNode,
                  onFieldSubmitted,
                ) {
                  return TextField(
                    key: ValueKey(
                      widget.isSales
                          ? 'tally_sales_item_search'
                          : 'tally_purchase_item_search',
                    ),
                    controller: textController,
                    focusNode: focusNode,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) {
                      if (textController.text.trim().isEmpty) {
                        widget.onEmptyEnter?.call();
                        return;
                      }
                      _handledSubmitSelection = false;
                      onFieldSubmitted();
                      if (!_handledSubmitSelection &&
                          textController.text.trim().isNotEmpty) {
                        final matches =
                            _matchingOptions(textController.text).toList();
                        if (matches.isNotEmpty) {
                          _commitSelection(matches.first);
                        }
                      }
                    },
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF0F172A),
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: Colors.white,
                      hintText: '${widget.accentLabel} — search SKU, pack, brand...',
                      hintStyle: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF64748B),
                      ),
                      prefixIcon: const Icon(
                        Icons.inventory_2_outlined,
                        size: 16,
                        color: Color(0xFF475569),
                      ),
                      suffixIcon: textController.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 15),
                              onPressed: () {
                                textController.clear();
                                setState(() {});
                              },
                            )
                          : null,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(6),
                        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(6),
                        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                      ),
                    ),
                  );
                },
                optionsViewBuilder: (context, onSelected, options) {
                  final list = options.toList();
                  if (list.isEmpty) return const SizedBox.shrink();
                  final boxWidth = constraints.maxWidth.clamp(280.0, 620.0);
                  return Align(
                    alignment: Alignment.topLeft,
                    child: Material(
                      elevation: 6,
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        width: boxWidth,
                        constraints: const BoxConstraints(maxHeight: 260),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFF94A3B8)),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              color: const Color(0xFF0F172A),
                              child: Row(
                                children: [
                                  const Expanded(
                                    flex: 4,
                                    child: Text(
                                      'List of Stock Items',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFFFACC15),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(
                                    width: 78,
                                    child: Text(
                                      'Closing Stk',
                                      textAlign: TextAlign.right,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white70,
                                      ),
                                    ),
                                  ),
                                  SizedBox(
                                    width: 74,
                                    child: Text(
                                      widget.isSales ? 'Sale Rate' : 'Pur Rate',
                                      textAlign: TextAlign.right,
                                      style: const TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white70,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Flexible(
                              child: ListView.separated(
                                padding: EdgeInsets.zero,
                                shrinkWrap: true,
                                itemCount: list.length,
                                separatorBuilder: (_, _) => const Divider(
                                  height: 1,
                                  color: Color(0xFFE2E8F0),
                                ),
                                itemBuilder: (context, idx) {
                                  final opt = list[idx];
                                  final isHighlighted =
                                      AutocompleteHighlightedOption.of(context) == idx;
                                  final stk = opt.liveStock;
                                  final rate = widget.isSales
                                      ? opt.saleRate
                                      : opt.purchaseRate;
                                  return InkWell(
                                    onTap: () => onSelected(opt),
                                    child: Container(
                                      color: isHighlighted
                                          ? const Color(0xFFDBEAFE)
                                          : null,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 7,
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            flex: 4,
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text(
                                                  opt.displayName,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w700,
                                                    color: Color(0xFF0F172A),
                                                  ),
                                                ),
                                                Text(
                                                  '${opt.product.company} • ${opt.product.category} • GST ${opt.gstPercent.toStringAsFixed(0)}%${opt.product.hsnCode.isNotEmpty ? " • HSN ${opt.product.hsnCode}" : ""}',
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 10.5,
                                                    color: Color(0xFF64748B),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          SizedBox(
                                            width: 78,
                                            child: Text(
                                              '${stk.toInt()} ${opt.unit}',
                                              textAlign: TextAlign.right,
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w700,
                                                color: stk > 0
                                                    ? const Color(0xFF15803D)
                                                    : const Color(0xFFDC2626),
                                              ),
                                            ),
                                          ),
                                          SizedBox(
                                            width: 74,
                                            child: Text(
                                              '₹${rate.toStringAsFixed(2)}',
                                              textAlign: TextAlign.right,
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w700,
                                                color: Color(0xFF0F172A),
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
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          if (widget.onAddNewItem != null) ...[
            const SizedBox(width: 8),
            Tooltip(
              message: 'Add Dedicated New Item / SKU to Catalog',
              child: FilledButton.tonalIcon(
                key: widget.addNewItemKey,
                onPressed: widget.onAddNewItem,
                icon: const Icon(Icons.add_box_outlined, size: 15),
                label: const Text(
                  '+ Add Item',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: accent.withValues(alpha: 0.12),
                  foregroundColor: accent,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
          ],
          if (widget.onToggleCatalogPane != null) ...[
            const SizedBox(width: 8),
            Tooltip(
              message: 'Show/Hide Left Catalog Browser',
              child: OutlinedButton.icon(
                onPressed: widget.onToggleCatalogPane,
                icon: Icon(
                  widget.showCatalogPane
                      ? Icons.chevron_left
                      : Icons.view_sidebar_outlined,
                  size: 16,
                ),
                label: Text(
                  widget.showCatalogPane ? 'Hide Catalog' : 'F12 Catalog',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF0F172A),
                  side: const BorderSide(color: Color(0xFF94A3B8)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Shared Tally Prime Invoice Ledger Summary (Taxable + CGST + SGST + Round Off + INR Words).
class TallyLedgerSummaryFooter extends StatelessWidget {
  final bool isSales;
  final double subtotal;
  final double totalGst;
  final double roundOff;
  final double grandTotal;
  final int totalCases;
  final int totalLooseUnits;
  final int totalUnits;
  final Widget? leadingActions;
  final Widget primaryAction;

  const TallyLedgerSummaryFooter({
    super.key,
    required this.isSales,
    required this.subtotal,
    required this.totalGst,
    required this.roundOff,
    required this.grandTotal,
    required this.totalCases,
    required this.totalLooseUnits,
    required this.totalUnits,
    this.leadingActions,
    required this.primaryAction,
  });

  @override
  Widget build(BuildContext context) {
    final cgst = totalGst / 2.0;
    final sgst = totalGst - cgst;
    final cgstLabel = isSales ? 'Output CGST' : 'Input CGST';
    final sgstLabel = isSales ? 'Output SGST' : 'Input SGST';
    final words = CurrencyFormatter.toIndianWords(grandTotal);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFCBD5E1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              // Accounting Tax Ledger Chips
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _LedgerChip(
                    label: 'Taxable',
                    value: CurrencyFormatter.format(subtotal),
                  ),
                  _LedgerChip(
                    label: cgstLabel,
                    value: CurrencyFormatter.format(cgst, showDecimals: true),
                  ),
                  _LedgerChip(
                    label: sgstLabel,
                    value: CurrencyFormatter.format(sgst, showDecimals: true),
                  ),
                  if (roundOff.abs() > 0.004)
                    _LedgerChip(
                      label: 'Round Off',
                      value: '${roundOff >= 0 ? '+' : ''}${roundOff.toStringAsFixed(2)}',
                    ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFFECFDF5),
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: const Color(0xFF6EE7B7)),
                    ),
                    child: Text(
                      'Qty: $totalCases CS + $totalLooseUnits UT ($totalUnits UT)',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF065F46),
                      ),
                    ),
                  ),
                ],
              ),
              // Bill Total + Save Action
              Wrap(
                spacing: 10,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ?leadingActions,
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Invoice Total (Dr/Cr Balanced)',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF475569),
                        ),
                      ),
                      Text(
                        CurrencyFormatter.format(grandTotal),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ],
                  ),
                  primaryAction,
                ],
              ),
            ],
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFFFEFCE8),
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: const Color(0xFFFDE68A)),
            ),
            child: Row(
              children: [
                const Text(
                  'Amount in Words: ',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF78350F),
                  ),
                ),
                Expanded(
                  child: Text(
                    words,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                const Text(
                  'Ctrl+S Save',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF64748B),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LedgerChip extends StatelessWidget {
  final String label;
  final String value;

  const _LedgerChip({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: RichText(
        text: TextSpan(
          style: const TextStyle(fontSize: 11, color: Color(0xFF334155)),
          children: [
            TextSpan(
              text: '$label: ',
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
            TextSpan(
              text: value,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
