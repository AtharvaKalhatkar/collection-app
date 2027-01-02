import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../services/purchase_item_mapping_store.dart';
import '../utils/currency_formatter.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/rate_precision.dart';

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

  static int _optionsCacheRevision = -1;
  static final Map<String, List<TallyStockItemOption>> _optionsCache = {};

  const TallyStockItemOption({required this.product, this.variant});

  String get displayName => product.tallyDisplayName(variant);

  String get searchIndex => [
    product.name,
    variant?.label ?? '',
    displayName,
    product.company,
    product.category,
    product.subcategory,
    product.code ?? '',
  ].join(' ').toLowerCase();

  double get liveStock => OrderCatalogService.getLiveStock(
    product.id,
    variantLabel: variant?.label,
  );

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

  double get mrp =>
      (variant != null && variant!.mrp > 0) ? variant!.mrp : product.mrp;

  static int searchRelevanceScore(
    TallyStockItemOption opt,
    String queryLower, {
    Set<String>? customIds,
  }) {
    final nameLower = opt.product.name.trim().toLowerCase();
    final tallyLower = opt.displayName.trim().toLowerCase();
    final isCustom = customIds != null && customIds.contains(opt.product.id);
    if (nameLower == queryLower || tallyLower == queryLower) return 0;
    if (nameLower.startsWith(queryLower) || tallyLower.startsWith(queryLower)) {
      return isCustom ? 1 : 2;
    }
    if (nameLower.contains(' $queryLower') ||
        tallyLower.contains(' $queryLower')) {
      return isCustom ? 3 : 4;
    }
    if (nameLower.contains(queryLower) || tallyLower.contains(queryLower)) {
      return isCustom ? 5 : 6;
    }
    return isCustom ? 7 : 8;
  }

  /// Smart multi-token filter and relevance ranking shared across Tally
  /// autocomplete bars and the Alt+S stock list dialog.
  static List<TallyStockItemOption> filterAndSort({
    required List<TallyStockItemOption> options,
    required String rawQuery,
    String? preferredFirm,
    bool strictFirm = true,
    bool includeStockStatusTags = false,
  }) {
    final firmLower =
        (preferredFirm != null &&
            preferredFirm.trim().isNotEmpty &&
            preferredFirm.trim() != 'All')
        ? preferredFirm.trim().toLowerCase()
        : null;
    final scopedOptions = (strictFirm && firmLower != null)
        ? options
              .where((o) => o.product.firm.trim().toLowerCase() == firmLower)
              .toList()
        : options;

    final q = rawQuery.trim().toLowerCase();
    if (q.isEmpty) return List<TallyStockItemOption>.from(scopedOptions);

    final exactSavedChoice = PurchaseItemMappingStore.lookup(
      rawName: rawQuery,
      firm: preferredFirm,
    );
    final savedHitKey = exactSavedChoice != null
        ? OrderItem.cartKeyFor(
            exactSavedChoice.product.id,
            exactSavedChoice.variant?.label,
          )
        : null;

    final tokens = OrderCatalogService.tokenizeProductQuery(rawQuery);
    if (tokens.isEmpty) {
      return scopedOptions
          .where((o) => MarathiSearchHelper.matches(o.displayName, rawQuery))
          .toList();
    }

    final customIds = OrderCatalogService.customProducts
        .map((p) => p.id)
        .toSet();

    final numPattern = RegExp(r'^\d+(?:\.\d+)?$');
    final queryNumbers = tokens.where(numPattern.hasMatch).toList();
    final queryHasSecondaryHint = tokens.any(
      (t) =>
          t == 'jasmin' ||
          t == 'jasmine' ||
          t == 'jaz' ||
          t == 'neem' ||
          t == '#2' ||
          t == '#3' ||
          t == '2' ||
          t == '3',
    );
    int computeScore(
      TallyStockItemOption opt,
      ({String spaced, String compact, String coreText}) corpus,
      bool usedMarathiFallback,
    ) {
      var score = searchRelevanceScore(opt, q, customIds: customIds) * 100;
      if (savedHitKey != null &&
          OrderItem.cartKeyFor(opt.product.id, opt.variant?.label) ==
              savedHitKey) {
        score -= 800;
      }

      if (queryNumbers.isNotEmpty) {
        final optMrp = opt.mrp;
        final mrpInt = optMrp > 0 ? optMrp.round().toString() : '';
        final mrpExact = optMrp > 0
            ? (optMrp == optMrp.roundToDouble()
                  ? mrpInt
                  : optMrp.toStringAsFixed(2))
            : '';
        if (queryNumbers.any((n) => n == mrpInt || n == mrpExact)) {
          score -= 350;
        }
      }

      var coreHits = 0;
      final coreCorpus = (
        spaced: corpus.coreText,
        compact: corpus.coreText.replaceAll(RegExp(r'[^a-z0-9]'), ''),
        coreText: corpus.coreText,
      );
      for (final token in tokens) {
        if (OrderCatalogService.tokenMatchesCorpus(coreCorpus, token)) {
          coreHits++;
        }
      }
      score -= coreHits * 250;
      for (final token in tokens) {
        final aliases = OrderCatalogService.productSearchAliasesForToken(token);
        if (aliases.length < 2) continue;
        if (aliases.any(
          (alias) => alias.contains(' ') && corpus.coreText.contains(alias),
        )) {
          score -= 90;
        } else if (aliases.any(
          (alias) => opt.product.name.toLowerCase().contains(alias),
        )) {
          score -= 25;
        }
      }

      if (!queryHasSecondaryHint) {
        final vLower = (opt.variant?.label ?? '').toLowerCase();
        if (vLower.contains('#2') ||
            vLower.contains('#3') ||
            vLower.contains('jasmin') ||
            vLower.contains('jasmine') ||
            vLower.contains('neem')) {
          score += 60;
        }
      }

      if (usedMarathiFallback) {
        score += 40;
      }

      if (firmLower != null &&
          opt.product.firm.trim().toLowerCase() != firmLower) {
        score += 10;
      }
      return score;
    }

    final strictMatches = <({TallyStockItemOption opt, int score})>[];
    final partialMatches =
        <({TallyStockItemOption opt, int matchedCount, int score})>[];

    for (final opt in scopedOptions) {
      var corpus = OrderCatalogService.buildSearchCorpus(
        opt.product,
        variant: opt.variant,
      );
      final savedAliases = PurchaseItemMappingStore.aliasesForProduct(
        opt.product.id,
        variantLabel: opt.variant?.label,
        firm: preferredFirm,
      );
      if (savedAliases.isNotEmpty) {
        final joinedAliases = savedAliases.join(' ').toLowerCase();
        final compactAliases = joinedAliases.replaceAll(
          RegExp(r'[^a-z0-9]'),
          '',
        );
        corpus = (
          spaced: '${corpus.spaced} $joinedAliases',
          compact: '${corpus.compact}$compactAliases',
          coreText: '${corpus.coreText} $joinedAliases',
        );
      }
      if (includeStockStatusTags) {
        final stk = opt.liveStock;
        final stkTag = stk <= 0.0001 ? 'out of stock zero 0' : 'in stock';
        corpus = (
          spaced: '${corpus.spaced} $stkTag',
          compact: corpus.compact,
          coreText: corpus.coreText,
        );
      }

      var matchedCount = 0;
      var usedMarathi = false;
      for (final t in tokens) {
        if (OrderCatalogService.tokenMatchesCorpus(corpus, t)) {
          matchedCount++;
        } else if (!RegExp(r'\d').hasMatch(t) &&
            MarathiSearchHelper.matches(opt.displayName, t)) {
          matchedCount++;
          usedMarathi = true;
        }
      }

      if (matchedCount == tokens.length) {
        strictMatches.add((
          opt: opt,
          score: computeScore(opt, corpus, usedMarathi),
        ));
      } else if (tokens.length >= 2 &&
          matchedCount >= tokens.length - 1 &&
          matchedCount >= 2) {
        partialMatches.add((
          opt: opt,
          matchedCount: matchedCount,
          score: computeScore(opt, corpus, usedMarathi),
        ));
      }
    }

    if (strictMatches.isNotEmpty) {
      strictMatches.sort((a, b) {
        final cmp = a.score.compareTo(b.score);
        if (cmp != 0) return cmp;
        return a.opt.displayName.compareTo(b.opt.displayName);
      });
      return strictMatches.map((e) => e.opt).toList();
    }

    if (partialMatches.isNotEmpty) {
      partialMatches.sort((a, b) {
        final hitCmp = b.matchedCount.compareTo(a.matchedCount);
        if (hitCmp != 0) return hitCmp;
        final cmp = a.score.compareTo(b.score);
        if (cmp != 0) return cmp;
        return a.opt.displayName.compareTo(b.opt.displayName);
      });
      return partialMatches.map((e) => e.opt).toList();
    }

    return const [];
  }

  static List<TallyStockItemOption> buildOptions({
    String? preferredFirm,
    bool strictFirm = true,
    bool forSales = false,
  }) {
    final catalogRevision = OrderCatalogService.catalogRevision;
    if (_optionsCacheRevision != catalogRevision) {
      _optionsCache.clear();
      _optionsCacheRevision = catalogRevision;
    }

    final firmKey = preferredFirm?.trim().toLowerCase() ?? '';
    final normalizedFirm = (firmKey == 'all') ? '' : firmKey;
    final restrictToFirm = strictFirm && normalizedFirm.isNotEmpty;
    final scopeKey = restrictToFirm
        ? 'strict:$normalizedFirm'
        : 'all:$normalizedFirm';
    final cacheKey = '$scopeKey:sales=$forSales';
    return _optionsCache.putIfAbsent(cacheKey, () {
      final out = <TallyStockItemOption>[];
      for (final product in OrderCatalogService.allProducts) {
        if (forSales && product.hiddenFromBilling) continue;
        if (restrictToFirm &&
            product.firm.trim().toLowerCase() != normalizedFirm) {
          continue;
        }
        if (product.hasVariants) {
          for (final v in product.variants) {
            out.add(TallyStockItemOption(product: product, variant: v));
          }
        } else {
          out.add(TallyStockItemOption(product: product));
        }
      }
      if (!restrictToFirm && normalizedFirm.isNotEmpty) {
        out.sort((a, b) {
          final aMatch = a.product.firm.trim().toLowerCase() == normalizedFirm
              ? 0
              : 1;
          final bMatch = b.product.firm.trim().toLowerCase() == normalizedFirm
              ? 0
              : 1;
          if (aMatch != bMatch) return aMatch.compareTo(bMatch);
          return a.displayName.compareTo(b.displayName);
        });
      } else {
        out.sort((a, b) => a.displayName.compareTo(b.displayName));
      }
      return List<TallyStockItemOption>.unmodifiable(out);
    });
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
              color: isActive
                  ? const Color(0xFF5EEAD4)
                  : const Color(0xFF334155),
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
  final bool strictFirm;
  final void Function(CatalogProduct product, ProductPackVariant? variant)
  onItemSelected;
  final FocusNode? focusNode;
  final bool refocusOnSelect;
  final bool showCatalogPane;
  final VoidCallback? onToggleCatalogPane;
  final VoidCallback? onAddNewItem;
  final Key? addNewItemKey;
  final VoidCallback? onEmptyEnter;
  final VoidCallback? onFocusGained;
  final VoidCallback? onPreviousFocus;
  final VoidCallback? onOpenStockList;
  final void Function(String rawQuery)? onMapBillName;
  final String accentLabel;

  const TallyStockItemAutocompleteBar({
    super.key,
    required this.isSales,
    required this.preferredFirm,
    this.strictFirm = true,
    required this.onItemSelected,
    this.focusNode,
    this.refocusOnSelect = true,
    this.showCatalogPane = true,
    this.onToggleCatalogPane,
    this.onAddNewItem,
    this.addNewItemKey,
    this.onEmptyEnter,
    this.onFocusGained,
    this.onPreviousFocus,
    this.onOpenStockList,
    this.onMapBillName,
    this.accentLabel = 'Name of Item (Type & Enter)',
  });

  @override
  State<TallyStockItemAutocompleteBar> createState() =>
      _TallyStockItemAutocompleteBarState();
}

class _TallyStockItemAutocompleteBarState
    extends State<TallyStockItemAutocompleteBar> {
  final TextEditingController _controller = TextEditingController();
  final LayerLink _layerLink = LayerLink();
  final OverlayPortalController _overlayCtrl = OverlayPortalController();
  final ScrollController _listScrollCtrl = ScrollController();
  FocusNode? _ownedFocusNode;
  int _highlightedIndex = 0;
  bool _allowEmptyPopup = false;
  bool _ignoreNextBlurHide = false;
  bool _handledEnterKey = false;
  bool _submittingEmpty = false;
  bool _hasFocus = false;

  FocusNode get _effectiveFocus =>
      widget.focusNode ?? (_ownedFocusNode ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _hasFocus = _effectiveFocus.hasFocus;
    _effectiveFocus.addListener(_onFocusChanged);
    _controller.addListener(_onTextChanged);
  }

  @override
  void didUpdateWidget(covariant TallyStockItemAutocompleteBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      (oldWidget.focusNode ?? _ownedFocusNode)?.removeListener(_onFocusChanged);
      _hasFocus = _effectiveFocus.hasFocus;
      _effectiveFocus.addListener(_onFocusChanged);
    }
    if (oldWidget.preferredFirm.trim().toLowerCase() !=
            widget.preferredFirm.trim().toLowerCase() ||
        oldWidget.strictFirm != widget.strictFirm) {
      _highlightedIndex = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_overlayCtrl.isShowing &&
            _controller.text.trim().isEmpty &&
            !_allowEmptyPopup) {
          _overlayCtrl.hide();
        }
        setState(() {});
      });
    }
  }

  void _onFocusChanged() {
    final next = _effectiveFocus.hasFocus;
    if (next != _hasFocus && mounted) {
      setState(() => _hasFocus = next);
    }
    if (next) {
      widget.onFocusGained?.call();
      return;
    }
    // Hide popup on true blur unless pointer clicked inside the overlay list.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_effectiveFocus.hasFocus && !_ignoreNextBlurHide) {
        _allowEmptyPopup = false;
        if (_overlayCtrl.isShowing) {
          _overlayCtrl.hide();
        }
      }
      _ignoreNextBlurHide = false;
    });
  }

  void _onTextChanged() {
    if (!mounted) return;
    final hasQuery = _controller.text.trim().isNotEmpty;
    if (hasQuery && _effectiveFocus.hasFocus) {
      _allowEmptyPopup = false;
      _highlightedIndex = 0;
      if (!_overlayCtrl.isShowing) {
        _overlayCtrl.show();
      }
    } else if (!hasQuery && !_allowEmptyPopup && _overlayCtrl.isShowing) {
      _overlayCtrl.hide();
    }
    setState(() {});
  }

  List<TallyStockItemOption> _matchingOptions(String rawText) {
    final q = rawText.trim().toLowerCase();
    if (q.isEmpty && !_allowEmptyPopup) {
      return const [];
    }
    final all = TallyStockItemOption.buildOptions(
      preferredFirm: widget.preferredFirm,
      strictFirm: widget.strictFirm,
      forSales: widget.isSales,
    );
    if (q.isEmpty) return all.take(25).toList();
    return TallyStockItemOption.filterAndSort(
      options: all,
      rawQuery: rawText,
      preferredFirm: widget.preferredFirm,
      strictFirm: widget.strictFirm,
    ).take(35).toList();
  }

  void _scrollHighlightedIntoView() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_listScrollCtrl.hasClients) return;
      const estimatedItemHeight = 50.0;
      final target = _highlightedIndex * estimatedItemHeight;
      final minVis = _listScrollCtrl.offset;
      final maxVis = minVis + _listScrollCtrl.position.viewportDimension;
      if (target < minVis) {
        _listScrollCtrl.jumpTo(
          target.clamp(0.0, _listScrollCtrl.position.maxScrollExtent),
        );
      } else if (target + estimatedItemHeight > maxVis) {
        final next =
            (target +
                    estimatedItemHeight -
                    _listScrollCtrl.position.viewportDimension)
                .clamp(0.0, _listScrollCtrl.position.maxScrollExtent);
        _listScrollCtrl.jumpTo(next);
      }
    });
  }

  void _openPopup({bool allowEmpty = true}) {
    if (allowEmpty) _allowEmptyPopup = true;
    _highlightedIndex = 0;
    if (!_overlayCtrl.isShowing) {
      _overlayCtrl.show();
    }
    if (mounted) setState(() {});
  }

  void _closePopup({bool clearText = false}) {
    _allowEmptyPopup = false;
    if (_overlayCtrl.isShowing) {
      _overlayCtrl.hide();
    }
    if (clearText) {
      _controller.clear();
    }
    if (mounted) setState(() {});
  }

  void _commitSelection(TallyStockItemOption option) {
    _ignoreNextBlurHide = false;
    _allowEmptyPopup = false;
    if (_overlayCtrl.isShowing) {
      _overlayCtrl.hide();
    }
    _controller.clear();
    _highlightedIndex = 0;
    widget.onItemSelected(option.product, option.variant);
    if (widget.refocusOnSelect) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _effectiveFocus.requestFocus();
      });
    }
  }

  void _submitCurrent() {
    final matches = _matchingOptions(_controller.text);
    // When dropdown list is open (including ArrowDown/tap browse) OR text was typed,
    // Enter ALWAYS picks the highlighted option rather than submitting an empty voucher!
    if ((_overlayCtrl.isShowing || _controller.text.trim().isNotEmpty) &&
        matches.isNotEmpty) {
      final safeIdx = _highlightedIndex.clamp(0, matches.length - 1);
      _commitSelection(matches[safeIdx]);
      return;
    }
    if (_controller.text.trim().isEmpty) {
      if (_submittingEmpty) return;
      _submittingEmpty = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _submittingEmpty = false;
      });
      widget.onEmptyEnter?.call();
    }
  }

  @override
  void dispose() {
    _effectiveFocus.removeListener(_onFocusChanged);
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    _listScrollCtrl.dispose();
    _ownedFocusNode?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.isSales
        ? const Color(0xFF0F766E)
        : const Color(0xFF1D4ED8);

    return LayoutBuilder(
      builder: (context, barBox) {
        final compactBar = barBox.maxWidth < 680;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: BoxDecoration(
            color: _hasFocus
                ? const Color(0xFFFEF3C7)
                : const Color(0xFFFEFCE8),
            borderRadius: BorderRadius.circular(2),
            border: Border.all(
              color: _hasFocus
                  ? const Color(0xFFB45309)
                  : const Color(0xFFFDE047),
              width: _hasFocus ? 1.4 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: compactBar ? 5 : 7,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.keyboard_return,
                      size: 13,
                      color: Colors.white,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      compactBar
                          ? (widget.isSales ? 'F8' : 'F9')
                          : (widget.isSales
                                ? 'F8 Item Entry'
                                : 'F9 Item Entry'),
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(width: compactBar ? 6 : 8),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final screenW = MediaQuery.sizeOf(context).width;
                    final boxWidth = constraints.maxWidth
                        .clamp(240.0, 620.0)
                        .clamp(220.0, (screenW - 24).clamp(220.0, 620.0));
                    return OverlayPortal(
                      controller: _overlayCtrl,
                      overlayChildBuilder: (overlayCtx) {
                        final list = _matchingOptions(_controller.text);
                        final rawTrimmed = _controller.text.trim();
                        final canMapAlias =
                            widget.onMapBillName != null &&
                            rawTrimmed.length >= 2;
                        if (list.isEmpty && !canMapAlias) {
                          return const SizedBox.shrink();
                        }
                        final safeIdx = list.isEmpty
                            ? 0
                            : _highlightedIndex.clamp(0, list.length - 1);
                        double shiftX = 0;
                        final targetBox =
                            context.findRenderObject() as RenderBox?;
                        final overlayBox =
                            Overlay.maybeOf(context)?.context.findRenderObject()
                                as RenderBox?;
                        if (targetBox != null && targetBox.hasSize) {
                          final origin = targetBox.localToGlobal(
                            Offset.zero,
                            ancestor: overlayBox,
                          );
                          final overflow =
                              (origin.dx + boxWidth) - (screenW - 12);
                          if (overflow > 0) {
                            shiftX = -overflow.clamp(0.0, origin.dx - 8);
                          }
                        }
                        return Align(
                          alignment: Alignment.topLeft,
                          child: CompositedTransformFollower(
                            link: _layerLink,
                            showWhenUnlinked: false,
                            targetAnchor: Alignment.bottomLeft,
                            followerAnchor: Alignment.topLeft,
                            offset: Offset(shiftX, 3),
                            child: TextFieldTapRegion(
                              child: Listener(
                                onPointerDown: (_) =>
                                    _ignoreNextBlurHide = true,
                                child: Material(
                                  elevation: 8,
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    width: boxWidth,
                                    constraints: const BoxConstraints(
                                      maxHeight: 260,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: const Color(0xFFB45309),
                                        width: 1.3,
                                      ),
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 5,
                                          ),
                                          decoration: const BoxDecoration(
                                            color: Color(0xFF0F172A),
                                            borderRadius: BorderRadius.vertical(
                                              top: Radius.circular(6),
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              const Expanded(
                                                flex: 4,
                                                child: Text(
                                                  'Matching Stock Items (↑↓ • Enter)',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w700,
                                                    color: Color(0xFFFACC15),
                                                  ),
                                                ),
                                              ),
                                              if (boxWidth >= 260) ...[
                                                const SizedBox(
                                                  width: 78,
                                                  child: Text(
                                                    'Closing Stk',
                                                    textAlign: TextAlign.right,
                                                    style: TextStyle(
                                                      fontSize: 10.5,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: Colors.white70,
                                                    ),
                                                  ),
                                                ),
                                                SizedBox(
                                                  width: 74,
                                                  child: Text(
                                                    widget.isSales
                                                        ? 'Sale Rate'
                                                        : 'Pur Rate',
                                                    textAlign: TextAlign.right,
                                                    style: const TextStyle(
                                                      fontSize: 10.5,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: Colors.white70,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                        if (list.isNotEmpty)
                                          Flexible(
                                            child: ListView.separated(
                                              controller: _listScrollCtrl,
                                              padding: EdgeInsets.zero,
                                              shrinkWrap: true,
                                              itemCount: list.length,
                                              separatorBuilder: (_, _) =>
                                                  const Divider(
                                                    height: 1,
                                                    color: Color(0xFFE2E8F0),
                                                  ),
                                              itemBuilder: (context, idx) {
                                                final opt = list[idx];
                                                final isHighlighted =
                                                    safeIdx == idx;
                                                final stk = opt.liveStock;
                                                final rate = widget.isSales
                                                    ? opt.saleRate
                                                    : opt.purchaseRate;
                                                final matchedAliases =
                                                    PurchaseItemMappingStore
                                                        .aliasesForProduct(
                                                          opt.product.id,
                                                          variantLabel:
                                                              opt.variant?.label,
                                                          firm: widget
                                                              .preferredFirm,
                                                        );
                                                return InkWell(
                                                  onTap: () =>
                                                      _commitSelection(opt),
                                                  child: Container(
                                                    color: isHighlighted
                                                        ? const Color(
                                                            0xFFF6CF7D,
                                                          )
                                                        : Colors.white,
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 10,
                                                          vertical: 7,
                                                        ),
                                                    child: Row(
                                                      children: [
                                                        Expanded(
                                                          flex: 4,
                                                          child: Column(
                                                            crossAxisAlignment:
                                                                CrossAxisAlignment
                                                                    .start,
                                                            mainAxisSize:
                                                                MainAxisSize
                                                                    .min,
                                                            children: [
                                                              Text(
                                                                opt.displayName,
                                                                maxLines: 1,
                                                                overflow:
                                                                    TextOverflow
                                                                        .ellipsis,
                                                                style: const TextStyle(
                                                                  fontSize: 12,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w700,
                                                                  color: Color(
                                                                    0xFF0F172A,
                                                                  ),
                                                                ),
                                                              ),
                                                              Text(
                                                                '${opt.product.company} • ${opt.product.category}${opt.mrp > 0 ? " • MRP ₹${opt.mrp.toStringAsFixed(0)}" : ""} • GST ${opt.gstPercent.toStringAsFixed(0)}%${opt.product.hsnCode.isNotEmpty ? " • HSN ${opt.product.hsnCode}" : ""}${matchedAliases.isNotEmpty ? " • Bill: ${matchedAliases.first}" : ""}',
                                                                maxLines: 1,
                                                                overflow:
                                                                    TextOverflow
                                                                        .ellipsis,
                                                                style: const TextStyle(
                                                                  fontSize:
                                                                      10.5,
                                                                  color: Color(
                                                                    0xFF64748B,
                                                                  ),
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                        ),
                                                        if (boxWidth >= 260) ...[
                                                          SizedBox(
                                                            width: 78,
                                                            child: Text(
                                                              widget.isSales &&
                                                                      stk <=
                                                                          0.0001
                                                                  ? 'OUT (0 ${opt.unit})'
                                                                  : '${stk.toInt()} ${opt.unit}',
                                                              textAlign:
                                                                  TextAlign
                                                                      .right,
                                                              style: TextStyle(
                                                                fontSize: 11.5,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w700,
                                                                color: stk > 0
                                                                    ? const Color(
                                                                        0xFF15803D,
                                                                      )
                                                                    : const Color(
                                                                        0xFFDC2626,
                                                                      ),
                                                              ),
                                                            ),
                                                          ),
                                                          SizedBox(
                                                            width: 74,
                                                            child: Text(
                                                              '₹${rate.toStringAsFixed(2)}',
                                                              textAlign:
                                                                  TextAlign
                                                                      .right,
                                                              style: const TextStyle(
                                                                fontSize: 11.5,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w700,
                                                                color: Color(
                                                                  0xFF0F172A,
                                                                ),
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      ],
                                                    ),
                                                  ),
                                                );
                                              },
                                            ),
                                          ),
                                        if (canMapAlias)
                                          InkWell(
                                            key: const ValueKey(
                                              'tally_map_bill_name_btn',
                                            ),
                                            onTap: () {
                                              final raw = rawTrimmed;
                                              _closePopup(clearText: true);
                                              widget.onMapBillName?.call(raw);
                                            },
                                            child: Container(
                                              width: double.infinity,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 10,
                                                    vertical: 8,
                                                  ),
                                              decoration: const BoxDecoration(
                                                color: Color(0xFFF0FDFA),
                                                border: Border(
                                                  top: BorderSide(
                                                    color: Color(0xFF99F6E4),
                                                  ),
                                                ),
                                                borderRadius:
                                                    BorderRadius.vertical(
                                                      bottom: Radius.circular(
                                                        7,
                                                      ),
                                                    ),
                                              ),
                                              child: Row(
                                                children: [
                                                  const Icon(
                                                    Icons.link_rounded,
                                                    size: 15,
                                                    color: Color(0xFF0F766E),
                                                  ),
                                                  const SizedBox(width: 6),
                                                  Expanded(
                                                    child: Text(
                                                      'Map & Save Bill Name "$rawTrimmed" -> System SKU',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        fontSize: 11.5,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: Color(
                                                          0xFF0F766E,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                      child: CompositedTransformTarget(
                        link: _layerLink,
                        child: Focus(
                          skipTraversal: true,
                          onKeyEvent: (_, event) {
                            if (event is! KeyDownEvent &&
                                event is! KeyRepeatEvent) {
                              return KeyEventResult.ignored;
                            }
                            final k = event.logicalKey;
                            if (k == LogicalKeyboardKey.enter ||
                                k == LogicalKeyboardKey.numpadEnter) {
                              if (event is KeyRepeatEvent) {
                                return KeyEventResult.handled;
                              }
                              _handledEnterKey = true;
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                _handledEnterKey = false;
                              });
                              _submitCurrent();
                              return KeyEventResult.handled;
                            }
                            if (k == LogicalKeyboardKey.arrowDown) {
                              if (!_overlayCtrl.isShowing) {
                                _openPopup(allowEmpty: true);
                              } else {
                                final opts = _matchingOptions(_controller.text);
                                if (opts.isNotEmpty) {
                                  setState(() {
                                    _highlightedIndex =
                                        (_highlightedIndex + 1) % opts.length;
                                  });
                                  _scrollHighlightedIntoView();
                                }
                              }
                              return KeyEventResult.handled;
                            }
                            if (k == LogicalKeyboardKey.arrowUp) {
                              if (_overlayCtrl.isShowing) {
                                final opts = _matchingOptions(_controller.text);
                                if (opts.isNotEmpty) {
                                  setState(() {
                                    _highlightedIndex =
                                        (_highlightedIndex - 1 + opts.length) %
                                        opts.length;
                                  });
                                  _scrollHighlightedIntoView();
                                }
                                return KeyEventResult.handled;
                              }
                              if (_controller.text.trim().isEmpty &&
                                  widget.onPreviousFocus != null) {
                                widget.onPreviousFocus!.call();
                                return KeyEventResult.handled;
                              }
                              return KeyEventResult.ignored;
                            }
                            if (k == LogicalKeyboardKey.escape &&
                                (_overlayCtrl.isShowing ||
                                    _allowEmptyPopup ||
                                    _controller.text.isNotEmpty)) {
                              _closePopup(clearText: true);
                              return KeyEventResult.handled;
                            }
                            return KeyEventResult.ignored;
                          },
                          child: TextField(
                            key: ValueKey(
                              widget.isSales
                                  ? 'tally_sales_item_search'
                                  : 'tally_purchase_item_search',
                            ),
                            controller: _controller,
                            focusNode: _effectiveFocus,
                            textInputAction: TextInputAction.done,
                            onTap: () {
                              if (!_overlayCtrl.isShowing) {
                                _openPopup(allowEmpty: true);
                              }
                            },
                            onSubmitted: (_) {
                              if (_handledEnterKey) return;
                              _submitCurrent();
                            },
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F172A),
                            ),
                            decoration: InputDecoration(
                              isDense: true,
                              filled: true,
                              fillColor: _hasFocus
                                  ? const Color(0xFFF6CF7D)
                                  : Colors.white,
                              hintText:
                                  '${widget.accentLabel} — empty Enter accepts bill...',
                              hintStyle: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFF64748B),
                              ),
                              prefixIconConstraints: const BoxConstraints(
                                minWidth: 28,
                                minHeight: 24,
                              ),
                              prefixIcon: const Icon(
                                Icons.inventory_2_outlined,
                                size: 15,
                                color: Color(0xFF475569),
                              ),
                              suffixIconConstraints: const BoxConstraints(
                                minWidth: 26,
                                minHeight: 24,
                              ),
                              suffixIcon: _controller.text.isNotEmpty
                                  ? IconButton(
                                      padding: EdgeInsets.zero,
                                      icon: const Icon(Icons.clear, size: 14),
                                      onPressed: () {
                                        _closePopup(clearText: true);
                                      },
                                    )
                                  : null,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 5,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(2),
                                borderSide: BorderSide(
                                  color: _hasFocus
                                      ? const Color(0xFFB45309)
                                      : const Color(0xFFCBD5E1),
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(2),
                                borderSide: BorderSide(
                                  color: _hasFocus
                                      ? const Color(0xFFB45309)
                                      : const Color(0xFFCBD5E1),
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(2),
                                borderSide: const BorderSide(
                                  color: Color(0xFFB45309),
                                  width: 1.4,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              if (widget.onAddNewItem != null) ...[
                SizedBox(width: compactBar ? 5 : 8),
                Tooltip(
                  message: 'Add Dedicated New Item / SKU to Catalog',
                  child: FilledButton.tonalIcon(
                    key: widget.addNewItemKey,
                    onPressed: widget.onAddNewItem,
                    icon: const Icon(Icons.add_box_outlined, size: 15),
                    label: Text(
                      compactBar ? '+ Item' : '+ Add Item',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: accent.withValues(alpha: 0.12),
                      foregroundColor: accent,
                      padding: EdgeInsets.symmetric(
                        horizontal: compactBar ? 7 : 10,
                        vertical: 7,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ),
              ],
              if (widget.onOpenStockList != null) ...[
                SizedBox(width: compactBar ? 5 : 8),
                Tooltip(
                  message: 'Open Complete Stock List (Alt+S)',
                  child: OutlinedButton.icon(
                    key: ValueKey(
                      widget.isSales
                          ? 'sales_alt_s_stock_btn'
                          : 'purchase_alt_s_stock_btn',
                    ),
                    onPressed: widget.onOpenStockList,
                    icon: const Icon(Icons.inventory_2_outlined, size: 15),
                    label: Text(
                      compactBar ? 'Alt+S' : 'Alt+S Stock',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF0F172A),
                      side: const BorderSide(color: Color(0xFF94A3B8)),
                      padding: EdgeInsets.symmetric(
                        horizontal: compactBar ? 7 : 10,
                        vertical: 7,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ),
              ],
              if (widget.onToggleCatalogPane != null) ...[
                SizedBox(width: compactBar ? 5 : 8),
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
                      compactBar
                          ? 'F12'
                          : (widget.showCatalogPane
                                ? 'Hide Catalog'
                                : 'F12 Catalog'),
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF0F172A),
                      side: const BorderSide(color: Color(0xFF94A3B8)),
                      padding: EdgeInsets.symmetric(
                        horizontal: compactBar ? 7 : 10,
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
      },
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
  final int totalFreeUnits;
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
    this.totalFreeUnits = 0,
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
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFFCBD5E1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              // Accounting Tax Ledger Chips
              Wrap(
                spacing: 6,
                runSpacing: 3,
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
                      value:
                          '${roundOff >= 0 ? '+' : ''}${roundOff.toStringAsFixed(2)}',
                    ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFECFDF5),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: const Color(0xFF6EE7B7)),
                    ),
                    child: Text(
                      totalFreeUnits > 0
                          ? 'Qty: $totalCases CS + $totalLooseUnits UT ($totalUnits + $totalFreeUnits Free = ${totalUnits + totalFreeUnits} UT)'
                          : 'Qty: $totalCases CS + $totalLooseUnits UT ($totalUnits UT)',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF065F46),
                      ),
                    ),
                  ),
                ],
              ),
              // Bill Total + Save Action
              Wrap(
                spacing: 8,
                runSpacing: 4,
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
                          fontSize: 9.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF475569),
                        ),
                      ),
                      Text(
                        CurrencyFormatter.format(grandTotal),
                        style: const TextStyle(
                          fontSize: 15,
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
          const SizedBox(height: 3),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: const Color(0xFFFEFCE8),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: const Color(0xFFFDE68A)),
            ),
            child: Row(
              children: [
                const Text(
                  'Amount in Words: ',
                  style: TextStyle(
                    fontSize: 10,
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
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                const Text(
                  'Ctrl+S Save',
                  style: TextStyle(
                    fontSize: 9.5,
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
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: RichText(
        text: TextSpan(
          style: const TextStyle(fontSize: 10.5, color: Color(0xFF334155)),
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

/// Full keyboard-controlled voucher accept/save dialog (`Back (Esc)` /
/// `Preview` / `Yes, Save (Enter)`), supporting Left/Right/Up/Down/Tab,
/// Enter/Space, Y (Save), P/Ctrl+P (Preview), and Esc/N (Back).
class TallyAcceptVoucherDialog extends StatefulWidget {
  final String title;
  final String message;

  const TallyAcceptVoucherDialog({
    super.key,
    required this.title,
    required this.message,
  });

  static Future<String?> show(
    BuildContext context, {
    required String title,
    required String message,
  }) {
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => TallyAcceptVoucherDialog(title: title, message: message),
    );
  }

  @override
  State<TallyAcceptVoucherDialog> createState() =>
      _TallyAcceptVoucherDialogState();
}

class _TallyAcceptVoucherDialogState extends State<TallyAcceptVoucherDialog> {
  final FocusNode _dialogFocus = FocusNode();
  int _selectedIdx = 2; // 0 = cancel, 1 = preview, 2 = save, 3 = save_print

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _dialogFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _dialogFocus.dispose();
    super.dispose();
  }

  String _actionForIndex(int idx) =>
      const ['cancel', 'preview', 'save', 'save_print'][idx];

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _dialogFocus,
      autofocus: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowUp) {
          setState(() => _selectedIdx = (_selectedIdx - 1).clamp(0, 3));
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowRight ||
            key == LogicalKeyboardKey.arrowDown) {
          setState(() => _selectedIdx = (_selectedIdx + 1).clamp(0, 3));
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.tab) {
          final back = HardwareKeyboard.instance.isShiftPressed;
          setState(() {
            _selectedIdx = back
                ? (_selectedIdx + 3) % 4
                : (_selectedIdx + 1) % 4;
          });
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyY ||
            (key == LogicalKeyboardKey.keyS &&
                !HardwareKeyboard.instance.isControlPressed)) {
          Navigator.of(context).pop('save');
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyP) {
          Navigator.of(context).pop('preview');
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyN ||
            key == LogicalKeyboardKey.escape) {
          Navigator.of(context).pop('cancel');
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter ||
            key == LogicalKeyboardKey.space) {
          Navigator.of(context).pop(_actionForIndex(_selectedIdx));
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Row(
          children: [
            const Icon(Icons.task_alt_rounded, color: Color(0xFF0F766E)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                widget.title,
                style: const TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.message,
              style: const TextStyle(fontSize: 13.5, height: 1.4),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFFF0FDFA),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF99F6E4)),
              ),
              child: const Text(
                '← / → Save or Save & Print   •   Enter Confirm   •   P Preview   •   Esc Back',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0F766E),
                ),
              ),
            ),
          ],
        ),
        actions: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              OutlinedButton(
                key: const ValueKey('accept_voucher_cancel_btn'),
                style: OutlinedButton.styleFrom(
                  backgroundColor: _selectedIdx == 0
                      ? const Color(0xFF0F172A)
                      : Colors.white,
                  foregroundColor: _selectedIdx == 0
                      ? Colors.white
                      : const Color(0xFF334155),
                  side: BorderSide(
                    color: _selectedIdx == 0
                        ? const Color(0xFFB45309)
                        : const Color(0xFFCBD5E1),
                    width: _selectedIdx == 0 ? 2.5 : 1,
                  ),
                ),
                onPressed: () => Navigator.of(context).pop('cancel'),
                child: const Text('Back (Esc)'),
              ),
              OutlinedButton.icon(
                key: const ValueKey('accept_voucher_preview_btn'),
                style: OutlinedButton.styleFrom(
                  backgroundColor: _selectedIdx == 1
                      ? const Color(0xFFFEF3C7)
                      : Colors.white,
                  foregroundColor: _selectedIdx == 1
                      ? const Color(0xFF92400E)
                      : const Color(0xFF0F172A),
                  side: BorderSide(
                    color: _selectedIdx == 1
                        ? const Color(0xFFB45309)
                        : const Color(0xFFCBD5E1),
                    width: _selectedIdx == 1 ? 2.5 : 1,
                  ),
                ),
                onPressed: () => Navigator.of(context).pop('preview'),
                icon: const Icon(Icons.visibility_outlined, size: 16),
                label: const Text('Preview'),
              ),
              FilledButton(
                key: const ValueKey('accept_voucher_save_btn'),
                style: FilledButton.styleFrom(
                  backgroundColor: _selectedIdx == 2
                      ? const Color(0xFF0F766E)
                      : const Color(0xFF64748B),
                  foregroundColor: Colors.white,
                  side: BorderSide(
                    color: _selectedIdx == 2
                        ? const Color(0xFFFACC15)
                        : Colors.transparent,
                    width: 2.5,
                  ),
                ),
                onPressed: () => Navigator.of(context).pop('save'),
                child: const Text('Yes, Save (Enter)'),
              ),
              FilledButton.icon(
                key: const ValueKey('accept_voucher_save_print_btn'),
                style: FilledButton.styleFrom(
                  backgroundColor: _selectedIdx == 3
                      ? const Color(0xFF1D4ED8)
                      : const Color(0xFF475569),
                  foregroundColor: Colors.white,
                  side: BorderSide(
                    color: _selectedIdx == 3
                        ? const Color(0xFFFACC15)
                        : Colors.transparent,
                    width: 2.5,
                  ),
                ),
                onPressed: () => Navigator.of(context).pop('save_print'),
                icon: const Icon(Icons.print_rounded, size: 16),
                label: const Text('Save & Print'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TallyAdvanceFocusIntent extends Intent {
  const _TallyAdvanceFocusIntent();
}

/// Keyboard-native dropdown for Tally/Marg voucher headers.
///
/// Unlike Flutter's [DropdownButtonFormField] (which consumes `Enter` internally
/// and ignores `ArrowUp`/`ArrowDown` while closed), this control cycles options
/// via `ArrowUp`/`ArrowDown`, opens the popup menu on `Space`/`Alt+ArrowDown` or
/// click, and confirms + advances focus to the next field on `Enter`.
class TallyKeyboardDropdown<T> extends StatefulWidget {
  final Key? fieldKey;
  final FocusNode focusNode;
  final T value;
  final List<T> items;
  final String labelText;
  final String Function(T item) itemLabel;
  final ValueChanged<T>? onChanged;
  final VoidCallback? onAdvanceFocus;
  final VoidCallback? onPreviousFocus;
  final VoidCallback? onFocusGained;
  final bool compactAccountingStyle;
  final bool enabled;
  final bool showPopupOnFocus;
  final double popupWidth;

  const TallyKeyboardDropdown({
    super.key,
    this.fieldKey,
    required this.focusNode,
    required this.value,
    required this.items,
    required this.labelText,
    required this.itemLabel,
    this.onChanged,
    this.onAdvanceFocus,
    this.onPreviousFocus,
    this.onFocusGained,
    this.compactAccountingStyle = false,
    this.enabled = true,
    this.showPopupOnFocus = false,
    this.popupWidth = 220,
  });

  @override
  State<TallyKeyboardDropdown<T>> createState() =>
      _TallyKeyboardDropdownState<T>();
}

class _TallyKeyboardDropdownState<T> extends State<TallyKeyboardDropdown<T>> {
  final LayerLink _layerLink = LayerLink();
  final OverlayPortalController _overlayCtrl = OverlayPortalController();
  bool _hasFocus = false;
  bool _menuOpen = false;

  @override
  void initState() {
    super.initState();
    _hasFocus = widget.focusNode.hasFocus;
    widget.focusNode.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(covariant TallyKeyboardDropdown<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onFocusChange);
      _hasFocus = widget.focusNode.hasFocus;
      widget.focusNode.addListener(_onFocusChange);
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocusChange);
    super.dispose();
  }

  void _onFocusChange() {
    final next = widget.focusNode.hasFocus;
    if (next != _hasFocus && mounted) {
      setState(() => _hasFocus = next);
    }
    if (next) {
      widget.onFocusGained?.call();
      if (widget.showPopupOnFocus &&
          widget.enabled &&
          !_menuOpen &&
          widget.items.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && widget.focusNode.hasFocus && !_overlayCtrl.isShowing) {
            _overlayCtrl.show();
          }
        });
      }
    } else if (_overlayCtrl.isShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !widget.focusNode.hasFocus && _overlayCtrl.isShowing) {
          _overlayCtrl.hide();
        }
      });
    }
  }

  void _stepOption(int delta) {
    if (!widget.enabled || widget.onChanged == null || widget.items.isEmpty) {
      return;
    }
    var idx = widget.items.indexOf(widget.value);
    if (idx < 0) idx = 0;
    final nextIdx = (idx + delta).clamp(0, widget.items.length - 1);
    if (nextIdx != idx) {
      widget.onChanged!(widget.items[nextIdx]);
    }
  }

  Future<void> _openMenu() async {
    if (!widget.enabled || widget.onChanged == null || widget.items.isEmpty) {
      return;
    }
    final box = context.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;

    final topLeft = box.localToGlobal(
      Offset(0, box.size.height),
      ancestor: overlay,
    );
    final bottomRight = box.localToGlobal(
      Offset(box.size.width, box.size.height),
      ancestor: overlay,
    );
    final position = RelativeRect.fromRect(
      Rect.fromPoints(topLeft, bottomRight),
      Offset.zero & overlay.size,
    );

    _menuOpen = true;
    try {
      final pickedIdx = await showMenu<int>(
      context: context,
      position: position,
      color: Colors.white,
      elevation: 6,
      items: [
        for (int i = 0; i < widget.items.length; i++)
          PopupMenuItem<int>(
            value: i,
            height: 34,
            child: Row(
              children: [
                if (widget.items[i] == widget.value)
                  const Padding(
                    padding: EdgeInsets.only(right: 6),
                    child: Icon(
                      Icons.check,
                      size: 14,
                      color: Color(0xFFB45309),
                    ),
                  )
                else
                  const SizedBox(width: 20),
                Expanded(
                  child: Text(
                    widget.itemLabel(widget.items[i]),
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: widget.items[i] == widget.value
                          ? FontWeight.w800
                          : FontWeight.w600,
                      color: const Color(0xFF0F172A),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    if (!mounted || pickedIdx == null) return;
    widget.onChanged!(widget.items[pickedIdx]);
    widget.onAdvanceFocus?.call();
    } finally {
      _menuOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeBorderColor = _hasFocus
        ? const Color(0xFFB45309)
        : const Color(0xFFCBD5E1);
    final radius = widget.compactAccountingStyle ? 2.0 : 8.0;
    final focusBg = widget.compactAccountingStyle
        ? const Color(0xFFF6CF7D)
        : const Color(0xFFFEF3C7);
    return OverlayPortal(
      controller: _overlayCtrl,
      overlayChildBuilder: (_) => Align(
        alignment: Alignment.topLeft,
        child: CompositedTransformFollower(
          link: _layerLink,
          showWhenUnlinked: false,
          targetAnchor: Alignment.bottomLeft,
          followerAnchor: Alignment.topLeft,
          offset: const Offset(0, 3),
          child: TextFieldTapRegion(
            child: Material(
              elevation: 8,
              borderRadius: BorderRadius.circular(6),
              child: Container(
                width: widget.popupWidth,
                constraints: const BoxConstraints(maxHeight: 240),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: const Color(0xFFB45309),
                    width: 1.4,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 5,
                      ),
                      decoration: const BoxDecoration(
                        color: Color(0xFF0F172A),
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(4),
                        ),
                      ),
                      child: Text(
                        '${widget.labelText} (↑↓ Select • Enter Next)',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFFFACC15),
                        ),
                      ),
                    ),
                    Flexible(
                      child: ListView.separated(
                        padding: EdgeInsets.zero,
                        shrinkWrap: true,
                        itemCount: widget.items.length,
                        separatorBuilder: (_, _) =>
                            const Divider(height: 1, color: Color(0xFFE2E8F0)),
                        itemBuilder: (_, idx) {
                          final opt = widget.items[idx];
                          final selected = opt == widget.value;
                          return InkWell(
                            onTap: () {
                              widget.onChanged?.call(opt);
                              if (_overlayCtrl.isShowing) _overlayCtrl.hide();
                              widget.onAdvanceFocus?.call();
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 7,
                              ),
                              color: selected
                                  ? const Color(0xFFF6CF7D)
                                  : Colors.white,
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      widget.itemLabel(opt),
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: selected
                                            ? FontWeight.w800
                                            : FontWeight.w600,
                                        color: const Color(0xFF0F172A),
                                      ),
                                    ),
                                  ),
                                  if (selected)
                                    const Icon(
                                      Icons.keyboard_return,
                                      size: 13,
                                      color: Color(0xFFB45309),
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
          ),
        ),
      ),
      child: CompositedTransformTarget(
        link: _layerLink,
        child: Focus(
          focusNode: widget.focusNode,
          onKeyEvent: (_, event) {
            if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
              return KeyEventResult.ignored;
            }
            final key = event.logicalKey;
            if (key == LogicalKeyboardKey.escape && _overlayCtrl.isShowing) {
              _overlayCtrl.hide();
              return KeyEventResult.handled;
            }
            if (key == LogicalKeyboardKey.enter ||
                key == LogicalKeyboardKey.numpadEnter) {
              if (_overlayCtrl.isShowing) _overlayCtrl.hide();
              widget.onAdvanceFocus?.call();
              return KeyEventResult.handled;
            }
            if (key == LogicalKeyboardKey.arrowDown) {
              if (HardwareKeyboard.instance.isAltPressed) {
                _openMenu();
              } else {
                _stepOption(1);
              }
              return KeyEventResult.handled;
            }
            if (key == LogicalKeyboardKey.arrowUp) {
              _stepOption(-1);
              return KeyEventResult.handled;
            }
            if (key == LogicalKeyboardKey.space) {
              _openMenu();
              return KeyEventResult.handled;
            }
            if (key == LogicalKeyboardKey.arrowLeft &&
                widget.onPreviousFocus != null) {
              if (_overlayCtrl.isShowing) _overlayCtrl.hide();
              widget.onPreviousFocus!.call();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: InkWell(
            key: widget.fieldKey,
            canRequestFocus: false,
            borderRadius: BorderRadius.circular(radius),
            onTap: () {
              if (_overlayCtrl.isShowing) _overlayCtrl.hide();
              _openMenu();
              if (!kIsWeb) {
                widget.focusNode.requestFocus();
              }
            },
            child: InputDecorator(
              isFocused: _hasFocus,
              decoration: InputDecoration(
                labelText: widget.labelText,
                labelStyle: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: _hasFocus
                      ? const Color(0xFFB45309)
                      : const Color(0xFF475569),
                ),
                isDense: true,
                filled: true,
                fillColor: widget.enabled
                    ? (_hasFocus ? focusBg : Colors.white)
                    : const Color(0xFFF1F5F9),
                contentPadding: EdgeInsets.symmetric(
                  horizontal: widget.compactAccountingStyle ? 7 : 10,
                  vertical: widget.compactAccountingStyle ? 6 : 8,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(radius),
                  borderSide: BorderSide(color: activeBorderColor),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(radius),
                  borderSide: BorderSide(
                    color: activeBorderColor,
                    width: _hasFocus ? 1.8 : 1.0,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(radius),
                  borderSide: const BorderSide(
                    color: Color(0xFFB45309),
                    width: 1.8,
                  ),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.itemLabel(widget.value),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: widget.compactAccountingStyle ? 11 : 11.5,
                        fontWeight: FontWeight.w700,
                        color: widget.enabled
                            ? const Color(0xFF0F172A)
                            : const Color(0xFF64748B),
                      ),
                    ),
                  ),
                  Icon(
                    Icons.arrow_drop_down_rounded,
                    size: widget.compactAccountingStyle ? 16 : 18,
                    color: _hasFocus
                        ? const Color(0xFFB45309)
                        : const Color(0xFF64748B),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Single-line keyboard-first header TextField for voucher metadata (`Invoice No`,
/// `GSTIN`, etc.) where physical `Enter`, `NumpadEnter`, or `ArrowDown` moves to
/// [onAdvanceFocus] synchronously across Web/Desktop/Mobile keyboards, and
/// `ArrowUp` returns to [onPreviousFocus].
class TallyHeaderTextField extends StatefulWidget {
  final Key? fieldKey;
  final TextEditingController controller;
  final FocusNode focusNode;
  final InputDecoration decoration;
  final TextStyle? style;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onAdvanceFocus;
  final VoidCallback? onPreviousFocus;
  final VoidCallback? onFocusGained;
  final bool sharpAccountingStyle;
  final bool readOnly;

  const TallyHeaderTextField({
    super.key,
    this.fieldKey,
    required this.controller,
    required this.focusNode,
    required this.decoration,
    this.style,
    this.onChanged,
    this.onAdvanceFocus,
    this.onPreviousFocus,
    this.onFocusGained,
    this.sharpAccountingStyle = false,
    this.readOnly = false,
  });

  @override
  State<TallyHeaderTextField> createState() => _TallyHeaderTextFieldState();
}

class _TallyHeaderTextFieldState extends State<TallyHeaderTextField> {
  bool _hasFocus = false;

  @override
  void initState() {
    super.initState();
    _hasFocus = widget.focusNode.hasFocus;
    widget.focusNode.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(covariant TallyHeaderTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onFocusChange);
      _hasFocus = widget.focusNode.hasFocus;
      widget.focusNode.addListener(_onFocusChange);
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocusChange);
    super.dispose();
  }

  void _onFocusChange() {
    final next = widget.focusNode.hasFocus;
    if (next != _hasFocus && mounted) {
      setState(() => _hasFocus = next);
    }
    if (next) widget.onFocusGained?.call();
  }

  @override
  Widget build(BuildContext context) {
    final effectiveDecoration = widget.sharpAccountingStyle
        ? widget.decoration.copyWith(
            fillColor: _hasFocus ? const Color(0xFFF6CF7D) : Colors.white,
            border: const OutlineInputBorder(borderRadius: BorderRadius.zero),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.zero,
              borderSide: BorderSide(
                color: _hasFocus
                    ? const Color(0xFFB45309)
                    : const Color(0xFFCBD5E1),
              ),
            ),
            focusedBorder: const OutlineInputBorder(
              borderRadius: BorderRadius.zero,
              borderSide: BorderSide(color: Color(0xFFB45309), width: 1.5),
            ),
          )
        : widget.decoration;

    return Focus(
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final k = event.logicalKey;
        if ((k == LogicalKeyboardKey.enter ||
                k == LogicalKeyboardKey.numpadEnter) &&
            event is KeyDownEvent &&
            widget.onAdvanceFocus != null) {
          widget.onAdvanceFocus!();
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.arrowDown &&
            widget.onAdvanceFocus != null) {
          widget.onAdvanceFocus!();
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.arrowUp && widget.onPreviousFocus != null) {
          widget.onPreviousFocus!();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: TextField(
        key: widget.fieldKey,
        controller: widget.controller,
        readOnly: widget.readOnly,
        focusNode: widget.focusNode,
        textInputAction: TextInputAction.next,
        onSubmitted: (_) => widget.onAdvanceFocus?.call(),
        onChanged: widget.onChanged,
        style:
            widget.style ??
            const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
        decoration: effectiveDecoration,
      ),
    );
  }
}

/// Intercepts Enter / NumpadEnter on non-text header controls (Dropdowns, Date
/// pickers) while closed and moves keyboard focus to [nextFocus], just like
/// Tally/Marg field progression.
class TallyHeaderEnterScope extends StatelessWidget {
  final FocusNode nextFocus;
  final Widget child;

  const TallyHeaderEnterScope({
    super.key,
    required this.nextFocus,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.enter): _TallyAdvanceFocusIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter):
            _TallyAdvanceFocusIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _TallyAdvanceFocusIntent: CallbackAction<_TallyAdvanceFocusIntent>(
            onInvoke: (_) {
              nextFocus.requestFocus();
              return null;
            },
          ),
        },
        child: child,
      ),
    );
  }
}

/// Parses keyboard-entered dates across standard Indian / Tally formats:
/// `06-12-2026`, `6/12/26`, `06.12.2026`, `06-Dec-2026`, `06122026`, `061226`, `06-12`, or `today`.
class TallyDateParser {
  TallyDateParser._();

  static const List<String> _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  static String formatDisplay(DateTime date) {
    final dd = date.day.toString().padLeft(2, '0');
    final mmm = _months[(date.month - 1).clamp(0, 11)];
    return '$dd-$mmm-${date.year}';
  }

  static const List<String> _weekdays = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  static String weekdayName(DateTime date) =>
      _weekdays[(date.weekday - 1).clamp(0, 6)];

  static DateTime? _strictDate(int year, int month, int day) {
    if (year < 2000 || year > 2099 || month < 1 || month > 12 || day < 1) {
      return null;
    }
    final dt = DateTime(year, month, day);
    if (dt.year != year || dt.month != month || dt.day != day) return null;
    return dt;
  }

  static int _expandYear(int rawYear) =>
      rawYear < 100 ? (2000 + rawYear) : rawYear;

  static int? _monthFromToken(String tok) {
    final numVal = int.tryParse(tok);
    if (numVal != null) return (numVal >= 1 && numVal <= 12) ? numVal : null;
    final lower = tok.toLowerCase();
    for (int i = 0; i < _months.length; i++) {
      if (_months[i].toLowerCase() == lower ||
          (lower.length >= 3 &&
              _months[i].toLowerCase().startsWith(lower.substring(0, 3)))) {
        return i + 1;
      }
    }
    return null;
  }

  static DateTime? parse(String raw, {DateTime? referenceNow}) {
    final s = raw.trim();
    if (s.isEmpty) return null;
    final now = referenceNow ?? DateTime.now();
    final lower = s.toLowerCase();
    if (lower == 't' || lower == 'today') {
      return DateTime(now.year, now.month, now.day);
    }

    // Pure digits: ddmmyyyy (8), ddmmyy (6), or ddmm (4)
    if (RegExp(r'^\d+$').hasMatch(s)) {
      if (s.length == 8) {
        final d = int.parse(s.substring(0, 2));
        final m = int.parse(s.substring(2, 4));
        final y = int.parse(s.substring(4, 8));
        return _strictDate(y, m, d);
      }
      if (s.length == 6) {
        final d = int.parse(s.substring(0, 2));
        final m = int.parse(s.substring(2, 4));
        final y = _expandYear(int.parse(s.substring(4, 6)));
        return _strictDate(y, m, d);
      }
      if (s.length == 4) {
        final d = int.parse(s.substring(0, 2));
        final m = int.parse(s.substring(2, 4));
        return _strictDate(now.year, m, d);
      }
      return null;
    }

    // Separated: dd-mm-yyyy / dd/mm/yy / dd-MMM-yyyy / d mmm
    final parts = s
        .split(RegExp(r'[\s\-/\.]+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.length == 2 || parts.length == 3) {
      final d = int.tryParse(parts[0]);
      final m = _monthFromToken(parts[1]);
      final y = parts.length == 3
          ? _expandYear(int.tryParse(parts[2]) ?? -1)
          : now.year;
      if (d == null || m == null) return null;
      return _strictDate(y, m, d);
    }
    return null;
  }
}

/// Tally keyboard-first Date input field: supports typing `06-12-2026`,
/// `061226`, `6-Dec`, etc. with `Enter` to commit & jump to next field plus
/// an optional calendar button for pointer users.
class TallyKeyboardDateField extends StatefulWidget {
  final Key? fieldKey;
  final TextEditingController controller;
  final FocusNode focusNode;
  final String labelText;
  final String hintText;
  final bool allowEmpty;
  final DateTime? pickerInitialDate;
  final DateTime? minDate;
  final DateTime? maxDate;
  final ValueChanged<DateTime?> onDateChanged;
  final ValueChanged<DateTime>? onDateCommitted;
  final VoidCallback? onSubmittedFocus;
  final VoidCallback? onPreviousFocus;
  final VoidCallback? onFocusGained;
  final bool sharpAccountingStyle;

  const TallyKeyboardDateField({
    super.key,
    this.fieldKey,
    required this.controller,
    required this.focusNode,
    required this.labelText,
    this.hintText = 'DD-MM-YYYY',
    this.allowEmpty = true,
    this.pickerInitialDate,
    this.minDate,
    this.maxDate,
    required this.onDateChanged,
    this.onDateCommitted,
    this.onSubmittedFocus,
    this.onPreviousFocus,
    this.onFocusGained,
    this.sharpAccountingStyle = false,
  });

  @override
  State<TallyKeyboardDateField> createState() => _TallyKeyboardDateFieldState();
}

class _TallyDateAutoFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final newText = newValue.text;
    final oldText = oldValue.text;
    final isReplacingSelection =
        !oldValue.selection.isCollapsed && newText.isNotEmpty;
    if (!isReplacingSelection && newText.length <= oldText.length) {
      return newValue;
    }
    if (RegExp(r'[a-zA-Z]').hasMatch(newText) ||
        (newText.contains('-') && newText.length >= 6)) {
      return newValue;
    }
    if (newValue.selection.baseOffset != newText.length) {
      return newValue;
    }

    String out = newText.replaceAll(RegExp(r'[^0-9/]'), '');
    if (out.isEmpty) return newValue;

    if (!out.contains('/')) {
      if (out.length == 1) {
        final d = int.tryParse(out) ?? 0;
        if (d >= 4 && d <= 9) {
          out = '0$d/';
        }
      } else if (out.length == 2) {
        final d = int.tryParse(out) ?? 0;
        if (d >= 1 && d <= 31) {
          out = '${out.padLeft(2, '0')}/';
        }
      }
    } else {
      final parts = out.split('/');
      if (parts.length == 2) {
        final dayPart =
            parts[0].length == 1 && (int.tryParse(parts[0]) ?? 0) >= 1
            ? parts[0].padLeft(2, '0')
            : parts[0];
        final monPart = parts[1];
        out = '$dayPart/$monPart';
        if (monPart.length == 1) {
          final m = int.tryParse(monPart) ?? 0;
          if (m >= 2 && m <= 9) {
            out = '$dayPart/0$m/';
          }
        } else if (monPart.length == 2) {
          final m = int.tryParse(monPart) ?? 0;
          if (m >= 1 && m <= 12) {
            out = '$dayPart/${monPart.padLeft(2, '0')}/';
          }
        }
      } else if (parts.length >= 3) {
        final dayPart = parts[0].padLeft(2, '0');
        final monPart =
            parts[1].length == 1 && (int.tryParse(parts[1]) ?? 0) >= 1
            ? parts[1].padLeft(2, '0')
            : parts[1];
        final yearPart = parts[2];
        out = '$dayPart/$monPart/$yearPart';

        final completeTwoDigitYear =
            yearPart.length == 2 && yearPart != '19' && yearPart != '20';
        final completeFourDigitYear = yearPart.length == 4;
        if (completeTwoDigitYear || completeFourDigitYear) {
          final parsed = TallyDateParser.parse(out);
          if (parsed != null) {
            final formatted = TallyDateParser.formatDisplay(parsed);
            return TextEditingValue(
              text: formatted,
              selection: TextSelection.collapsed(offset: formatted.length),
            );
          }
        }
      }
    }

    return TextEditingValue(
      text: out,
      selection: TextSelection.collapsed(offset: out.length),
    );
  }
}

class _TallyKeyboardDateFieldState extends State<TallyKeyboardDateField> {
  final FocusNode _calendarSkipFocus = FocusNode(skipTraversal: true);
  String? _errorText;
  bool _hasFocus = false;
  bool _handledEnterKey = false;

  @override
  void initState() {
    super.initState();
    _hasFocus = widget.focusNode.hasFocus;
    widget.focusNode.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(covariant TallyKeyboardDateField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onFocusChange);
      widget.focusNode.addListener(_onFocusChange);
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocusChange);
    _calendarSkipFocus.dispose();
    super.dispose();
  }

  DateTime? get _effectiveMinDate {
    final m = widget.minDate;
    return m == null ? null : DateTime(m.year, m.month, m.day);
  }

  DateTime get _effectiveFirstPickerDate => _effectiveMinDate ?? DateTime(2020);

  DateTime get _effectiveLastPickerDate {
    final l = widget.maxDate ?? DateTime(2035);
    final first = _effectiveFirstPickerDate;
    return l.isBefore(first) ? first : l;
  }

  bool _isBeforeMin(DateTime d) {
    final minD = _effectiveMinDate;
    if (minD == null) return false;
    return DateTime(d.year, d.month, d.day).isBefore(minD);
  }

  String _lockedMessage() =>
      'Min ${TallyDateParser.formatDisplay(_effectiveMinDate!)}';

  void _onFocusChange() {
    final next = widget.focusNode.hasFocus;
    if (next != _hasFocus && mounted) {
      setState(() => _hasFocus = next);
    }
    if (next) {
      widget.onFocusGained?.call();
      if (widget.controller.text.isNotEmpty) {
        widget.controller.selection = TextSelection(
          baseOffset: 0,
          extentOffset: widget.controller.text.length,
        );
      }
      return;
    }
    // On blur, normalize formatted text if valid and permitted by minDate
    final raw = widget.controller.text.trim();
    if (raw.isEmpty) {
      if (_errorText != null) setState(() => _errorText = null);
      return;
    }
    final parsed = TallyDateParser.parse(raw);
    if (parsed != null) {
      if (_isBeforeMin(parsed)) {
        if (mounted) {
          setState(() => _errorText = _lockedMessage());
        }
        return;
      }
      final formatted = TallyDateParser.formatDisplay(parsed);
      if (widget.controller.text != formatted) {
        widget.controller.text = formatted;
      }
      widget.onDateChanged(parsed);
      widget.onDateCommitted?.call(parsed);
      if (_errorText != null) setState(() => _errorText = null);
    }
  }

  void _handleSubmit() {
    final raw = widget.controller.text.trim();
    if (raw.isEmpty) {
      if (!widget.allowEmpty) {
        setState(() => _errorText = 'Enter Date');
        widget.focusNode.requestFocus();
        return;
      }
      setState(() => _errorText = null);
      widget.onDateChanged(null);
      widget.onSubmittedFocus?.call();
      return;
    }
    final parsed = TallyDateParser.parse(raw);
    if (parsed == null) {
      setState(() => _errorText = 'Invalid Date');
      widget.focusNode.requestFocus();
      return;
    }
    if (_isBeforeMin(parsed)) {
      setState(() => _errorText = _lockedMessage());
      widget.focusNode.requestFocus();
      return;
    }
    widget.controller.text = TallyDateParser.formatDisplay(parsed);
    setState(() => _errorText = null);
    widget.onDateChanged(parsed);
    widget.onDateCommitted?.call(parsed);
    widget.onSubmittedFocus?.call();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final k = event.logicalKey;
        if ((k == LogicalKeyboardKey.enter ||
                k == LogicalKeyboardKey.numpadEnter) &&
            event is KeyDownEvent) {
          _handledEnterKey = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _handledEnterKey = false;
          });
          _handleSubmit();
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.arrowDown) {
          _handleSubmit();
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.arrowUp && widget.onPreviousFocus != null) {
          widget.onPreviousFocus!.call();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: TextField(
        key: widget.fieldKey,
        controller: widget.controller,
        focusNode: widget.focusNode,
        keyboardType: TextInputType.datetime,
        textInputAction: TextInputAction.next,
        inputFormatters: [_TallyDateAutoFormatter()],
        style: TextStyle(
          fontSize: widget.sharpAccountingStyle ? 11.5 : 12,
          fontWeight: FontWeight.w700,
        ),
        onChanged: (raw) {
          final t = raw.trim();
          if (t.isEmpty) {
            if (_errorText != null) setState(() => _errorText = null);
            widget.onDateChanged(null);
            return;
          }
          final parsed = TallyDateParser.parse(t);
          if (parsed != null) {
            if (_isBeforeMin(parsed)) {
              setState(() => _errorText = _lockedMessage());
              return;
            }
            if (_errorText != null) setState(() => _errorText = null);
            widget.onDateChanged(parsed);
          }
        },
        onSubmitted: (_) {
          if (_handledEnterKey) return;
          _handleSubmit();
        },
        decoration: InputDecoration(
          labelText: widget.labelText,
          hintText: widget.hintText,
          errorText: _errorText,
          labelStyle: TextStyle(
            fontSize: widget.sharpAccountingStyle ? 10.5 : 11,
          ),
          hintStyle: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
          isDense: true,
          contentPadding: widget.sharpAccountingStyle
              ? const EdgeInsets.fromLTRB(7, 7, 1, 7)
              : const EdgeInsets.fromLTRB(10, 9, 4, 9),
          filled: true,
          fillColor: widget.sharpAccountingStyle && _hasFocus
              ? const Color(0xFFF6CF7D)
              : Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(
              widget.sharpAccountingStyle ? 2.0 : 8.0,
            ),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(
              widget.sharpAccountingStyle ? 2.0 : 8.0,
            ),
            borderSide: BorderSide(
              color: _hasFocus
                  ? const Color(0xFFB45309)
                  : const Color(0xFFCBD5E1),
            ),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(
              widget.sharpAccountingStyle ? 2.0 : 8.0,
            ),
            borderSide: const BorderSide(color: Color(0xFFB45309), width: 1.5),
          ),
          suffixIconConstraints: BoxConstraints(
            minWidth: widget.sharpAccountingStyle ? 22 : 28,
            minHeight: widget.sharpAccountingStyle ? 22 : 28,
          ),
          suffixIcon: IconButton(
            focusNode: _calendarSkipFocus,
            iconSize: widget.sharpAccountingStyle ? 14 : 15,
            padding: EdgeInsets.zero,
            tooltip: 'Pick from Calendar',
            icon: const Icon(
              Icons.calendar_today_outlined,
              color: Color(0xFF475569),
            ),
            onPressed: () async {
              final rawInit =
                  TallyDateParser.parse(widget.controller.text) ??
                  widget.pickerInitialDate ??
                  DateTime.now();
              final first = _effectiveFirstPickerDate;
              final last = _effectiveLastPickerDate;
              var init = DateTime(rawInit.year, rawInit.month, rawInit.day);
              if (init.isBefore(first)) init = first;
              if (init.isAfter(last)) init = last;
              final picked = await showDatePicker(
                context: context,
                initialDate: init,
                firstDate: first,
                lastDate: last,
              );
              if (picked != null && mounted) {
                widget.controller.text = TallyDateParser.formatDisplay(picked);
                setState(() => _errorText = null);
                widget.onDateChanged(picked);
                widget.onDateCommitted?.call(picked);
                widget.onSubmittedFocus?.call();
              }
            },
          ),
        ),
      ),
    );
  }
}

/// Tally-style Party / Store selector whose dropdown list opens automatically on
/// focus, supports arrow-key navigation & typing filter, and advances focus to
/// the next box on Enter.
class TallyAutoDropdownAutocomplete<T extends Object> extends StatefulWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final String labelText;
  final String hintText;
  final List<T> Function(String query) optionsBuilder;
  final String Function(T option) displayStringForOption;
  final Widget Function(BuildContext context, T option, bool isHighlighted)
  itemBuilder;
  final ValueChanged<T> onSelected;
  final VoidCallback? onAdvanceFocus;
  final VoidCallback? onPreviousFocus;
  final VoidCallback? onFocusGained;
  final VoidCallback? onCleared;
  final Key? fieldKey;
  final double dropdownWidth;
  final double dropdownMaxHeight;
  final bool sharpAccountingStyle;

  const TallyAutoDropdownAutocomplete({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.labelText,
    this.hintText = 'Type to search or press ↑↓...',
    required this.optionsBuilder,
    required this.displayStringForOption,
    required this.itemBuilder,
    required this.onSelected,
    this.onAdvanceFocus,
    this.onPreviousFocus,
    this.onFocusGained,
    this.onCleared,
    this.fieldKey,
    this.dropdownWidth = 340,
    this.dropdownMaxHeight = 250,
    this.sharpAccountingStyle = false,
  });

  @override
  State<TallyAutoDropdownAutocomplete<T>> createState() =>
      _TallyAutoDropdownAutocompleteState<T>();
}

class _TallyAutoDropdownAutocompleteState<T extends Object>
    extends State<TallyAutoDropdownAutocomplete<T>> {
  String? _cachedOptionsQuery;
  List<T>? _cachedOptions;
  final LayerLink _layerLink = LayerLink();
  final OverlayPortalController _overlayCtrl = OverlayPortalController();
  final ScrollController _scrollCtrl = ScrollController();
  int _highlightedIndex = 0;
  bool _showAllUntilEdited = false;
  bool _ignoreNextBlurHide = false;
  bool _handledEnterKey = false;
  bool _hasFocus = false;

  @override
  void initState() {
    super.initState();
    _hasFocus = widget.focusNode.hasFocus;
    widget.focusNode.addListener(_onFocusChanged);
    widget.controller.addListener(_onTextChanged);
  }

  @override
  void didUpdateWidget(covariant TallyAutoDropdownAutocomplete<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Parent/provider changes may contain renamed products or updated stock.
    _cachedOptions = null;
    _cachedOptionsQuery = null;
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onFocusChanged);
      widget.focusNode.addListener(_onFocusChanged);
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onTextChanged);
      widget.controller.addListener(_onTextChanged);
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocusChanged);
    widget.controller.removeListener(_onTextChanged);
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollHighlightedIntoView() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollCtrl.hasClients) return;
      const estimatedRowHeight = 48.0;
      final target = _highlightedIndex * estimatedRowHeight;
      final minVis = _scrollCtrl.offset;
      final maxVis = minVis + _scrollCtrl.position.viewportDimension;
      if (target < minVis) {
        _scrollCtrl.jumpTo(
          target.clamp(0.0, _scrollCtrl.position.maxScrollExtent),
        );
      } else if (target + estimatedRowHeight > maxVis) {
        final next =
            (target +
                    estimatedRowHeight -
                    _scrollCtrl.position.viewportDimension)
                .clamp(0.0, _scrollCtrl.position.maxScrollExtent);
        _scrollCtrl.jumpTo(next);
      }
    });
  }

  List<T> _currentOptions() {
    final q = _showAllUntilEdited ? '' : widget.controller.text.trim();
    if (_cachedOptions == null || _cachedOptionsQuery != q) {
      _cachedOptions = widget.optionsBuilder(q);
      _cachedOptionsQuery = q;
    }
    final opts = _cachedOptions!;
    if (_highlightedIndex >= opts.length) {
      _highlightedIndex = opts.isEmpty ? 0 : opts.length - 1;
    }
    return opts;
  }

  void _onFocusChanged() {
    final next = widget.focusNode.hasFocus;
    if (next != _hasFocus && mounted) {
      setState(() => _hasFocus = next);
    }
    if (next) {
      widget.onFocusGained?.call();
      _showAllUntilEdited = true;
      final current = widget.controller.text.trim();
      final opts = widget.optionsBuilder('');
      final idx = current.isEmpty
          ? 0
          : opts.indexWhere(
              (o) =>
                  widget.displayStringForOption(o).toLowerCase() ==
                  current.toLowerCase(),
            );
      _highlightedIndex = idx >= 0 ? idx : 0;
      if (widget.controller.text.isNotEmpty) {
        widget.controller.selection = TextSelection(
          baseOffset: 0,
          extentOffset: widget.controller.text.length,
        );
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.focusNode.hasFocus) return;
        if (!_overlayCtrl.isShowing) {
          _overlayCtrl.show();
        }
        setState(() {});
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (!widget.focusNode.hasFocus && !_ignoreNextBlurHide) {
          if (_overlayCtrl.isShowing) {
            _overlayCtrl.hide();
          }
        }
        _ignoreNextBlurHide = false;
      });
    }
  }

  void _onTextChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _pickOption(T option) {
    _ignoreNextBlurHide = false;
    final display = widget.displayStringForOption(option);
    widget.controller.text = display;
    widget.controller.selection = TextSelection.collapsed(
      offset: display.length,
    );
    _showAllUntilEdited = false;
    if (_overlayCtrl.isShowing) {
      _overlayCtrl.hide();
    }
    widget.onSelected(option);
    widget.onAdvanceFocus?.call();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final opts = _currentOptions();
    if (key == LogicalKeyboardKey.arrowDown) {
      if (!_overlayCtrl.isShowing) _overlayCtrl.show();
      if (opts.isNotEmpty) {
        setState(() {
          _highlightedIndex = (_highlightedIndex + 1) % opts.length;
        });
        _scrollHighlightedIntoView();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (!_overlayCtrl.isShowing) _overlayCtrl.show();
      if (opts.isNotEmpty) {
        setState(() {
          _highlightedIndex =
              (_highlightedIndex - 1 + opts.length) % opts.length;
        });
        _scrollHighlightedIntoView();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (_overlayCtrl.isShowing) {
        _overlayCtrl.hide();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowLeft &&
        !_overlayCtrl.isShowing &&
        widget.onPreviousFocus != null) {
      widget.onPreviousFocus!.call();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyRepeatEvent) return KeyEventResult.handled;
      _handledEnterKey = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _handledEnterKey = false;
      });
      if (opts.isNotEmpty) {
        final safeIdx = _highlightedIndex.clamp(0, opts.length - 1);
        _pickOption(opts[safeIdx]);
      } else {
        if (_overlayCtrl.isShowing) _overlayCtrl.hide();
        widget.onAdvanceFocus?.call();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return OverlayPortal(
      controller: _overlayCtrl,
      overlayChildBuilder: (overlayCtx) {
        final opts = _currentOptions();
        final screenW = MediaQuery.sizeOf(context).width;
        final safeWidth = widget.dropdownWidth.clamp(
          220.0,
          (screenW - 24).clamp(220.0, widget.dropdownWidth),
        );
        double shiftX = 0;
        final targetBox = context.findRenderObject() as RenderBox?;
        final overlayBox =
            Overlay.maybeOf(context)?.context.findRenderObject() as RenderBox?;
        if (targetBox != null && targetBox.hasSize) {
          final origin = targetBox.localToGlobal(
            Offset.zero,
            ancestor: overlayBox,
          );
          final overflow = (origin.dx + safeWidth) - (screenW - 12);
          if (overflow > 0) {
            shiftX = -overflow.clamp(0.0, origin.dx - 8);
          }
        }
        return Align(
          alignment: Alignment.topLeft,
          child: CompositedTransformFollower(
            link: _layerLink,
            showWhenUnlinked: false,
            targetAnchor: Alignment.bottomLeft,
            followerAnchor: Alignment.topLeft,
            offset: Offset(shiftX, 3),
            child: TextFieldTapRegion(
              child: Listener(
                onPointerDown: (_) => _ignoreNextBlurHide = true,
                child: Material(
                  elevation: 8,
                  borderRadius: BorderRadius.circular(10),
                  color: Colors.white,
                  child: SizedBox(
                    width: safeWidth,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: widget.dropdownMaxHeight,
                      ),
                      child: opts.isEmpty
                          ? const Padding(
                              padding: EdgeInsets.all(12),
                              child: Text(
                                'No matching record found',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                            )
                          : ListView.separated(
                              controller: _scrollCtrl,
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              shrinkWrap: true,
                              itemCount: opts.length,
                              separatorBuilder: (_, _) => const Divider(
                                height: 1,
                                color: Color(0xFFF1F5F9),
                              ),
                              itemBuilder: (ctx, idx) {
                                final opt = opts[idx];
                                final highlighted = idx == _highlightedIndex;
                                return InkWell(
                                  onTap: () => _pickOption(opt),
                                  child: Container(
                                    color: highlighted
                                        ? const Color(0xFFF6CF7D)
                                        : Colors.white,
                                    child: widget.itemBuilder(
                                      ctx,
                                      opt,
                                      highlighted,
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      child: CompositedTransformTarget(
        link: _layerLink,
        child: Focus(
          onKeyEvent: _handleKeyEvent,
          child: TextField(
            key: widget.fieldKey,
            controller: widget.controller,
            focusNode: widget.focusNode,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) {
              if (_handledEnterKey) return;
              final opts = _currentOptions();
              if (opts.isNotEmpty) {
                final safeIdx = _highlightedIndex.clamp(0, opts.length - 1);
                _pickOption(opts[safeIdx]);
              } else {
                if (_overlayCtrl.isShowing) _overlayCtrl.hide();
                widget.onAdvanceFocus?.call();
              }
            },
            onTap: () {
              if (!_overlayCtrl.isShowing) {
                _showAllUntilEdited = true;
                _overlayCtrl.show();
                setState(() {});
              }
            },
            onChanged: (_) {
              _showAllUntilEdited = false;
              _highlightedIndex = 0;
              if (!_overlayCtrl.isShowing && widget.focusNode.hasFocus) {
                _overlayCtrl.show();
              }
              setState(() {});
            },
            style: TextStyle(
              fontSize: widget.sharpAccountingStyle ? 12 : 12.5,
              fontWeight: FontWeight.w700,
            ),
            decoration: InputDecoration(
              labelText: widget.labelText,
              hintText: widget.hintText,
              labelStyle: widget.sharpAccountingStyle
                  ? const TextStyle(fontSize: 10.5)
                  : null,
              isDense: true,
              prefixIconConstraints: widget.sharpAccountingStyle
                  ? const BoxConstraints(minWidth: 26, minHeight: 22)
                  : null,
              prefixIcon: Icon(
                Icons.storefront_outlined,
                size: widget.sharpAccountingStyle ? 15 : 16,
              ),
              suffixIconConstraints: widget.sharpAccountingStyle
                  ? const BoxConstraints(minWidth: 24, minHeight: 22)
                  : null,
              suffixIcon: widget.controller.text.isNotEmpty
                  ? IconButton(
                      padding: EdgeInsets.zero,
                      icon: const Icon(Icons.clear, size: 14),
                      tooltip: 'Clear & Show All',
                      onPressed: () {
                        widget.controller.clear();
                        _showAllUntilEdited = true;
                        _highlightedIndex = 0;
                        widget.onCleared?.call();
                        widget.focusNode.requestFocus();
                        if (!_overlayCtrl.isShowing) _overlayCtrl.show();
                        setState(() {});
                      },
                    )
                  : Icon(
                      Icons.arrow_drop_down,
                      size: widget.sharpAccountingStyle ? 16 : 18,
                    ),
              filled: true,
              fillColor: widget.sharpAccountingStyle && _hasFocus
                  ? const Color(0xFFF6CF7D)
                  : Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(
                  widget.sharpAccountingStyle ? 2.0 : 8.0,
                ),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(
                  widget.sharpAccountingStyle ? 2.0 : 8.0,
                ),
                borderSide: BorderSide(
                  color: _hasFocus
                      ? const Color(0xFFB45309)
                      : const Color(0xFFCBD5E1),
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(
                  widget.sharpAccountingStyle ? 2.0 : 8.0,
                ),
                borderSide: const BorderSide(
                  color: Color(0xFFB45309),
                  width: 1.5,
                ),
              ),
              contentPadding: widget.sharpAccountingStyle
                  ? const EdgeInsets.symmetric(horizontal: 7, vertical: 6)
                  : const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            ),
          ),
        ),
      ),
    );
  }
}

/// Arrow-key operated post-save confirmation asking whether to print the saved
/// voucher immediately (`Yes`) or move straight into the next fresh bill (`No`).
class TallyPostSavePrintDialog extends StatefulWidget {
  final String title;
  final String message;
  final String yesLabel;
  final String noLabel;

  const TallyPostSavePrintDialog({
    super.key,
    required this.title,
    required this.message,
    this.yesLabel = 'Yes (Print)',
    this.noLabel = 'No (New Bill)',
  });

  static Future<bool> show(
    BuildContext context, {
    required String title,
    required String message,
    String yesLabel = 'Yes (Print)',
    String noLabel = 'No (New Bill)',
  }) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => TallyPostSavePrintDialog(
        title: title,
        message: message,
        yesLabel: yesLabel,
        noLabel: noLabel,
      ),
    );
    return result ?? false;
  }

  @override
  State<TallyPostSavePrintDialog> createState() =>
      _TallyPostSavePrintDialogState();
}

class _TallyPostSavePrintDialogState extends State<TallyPostSavePrintDialog> {
  bool _yesSelected = true;

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowUp) {
          setState(() => _yesSelected = true);
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowRight ||
            key == LogicalKeyboardKey.arrowDown ||
            key == LogicalKeyboardKey.tab) {
          setState(
            () => _yesSelected = key == LogicalKeyboardKey.tab
                ? !_yesSelected
                : false,
          );
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyY) {
          Navigator.of(context).pop(true);
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyN ||
            key == LogicalKeyboardKey.escape) {
          Navigator.of(context).pop(false);
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter ||
            key == LogicalKeyboardKey.space) {
          Navigator.of(context).pop(_yesSelected);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Row(
          children: [
            const Icon(Icons.print_rounded, color: Color(0xFF0F766E)),
            const SizedBox(width: 8),
            Text(
              widget.title,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.message,
              style: const TextStyle(fontSize: 13.5, height: 1.4),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFFF0FDFA),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF99F6E4)),
              ),
              child: const Text(
                '← / → Choose   •   Enter Confirm   •   Esc New Bill',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0F766E),
                ),
              ),
            ),
          ],
        ),
        actions: [
          OutlinedButton(
            key: const ValueKey('post_save_print_no_btn'),
            style: OutlinedButton.styleFrom(
              backgroundColor: !_yesSelected
                  ? const Color(0xFF0F172A)
                  : Colors.white,
              foregroundColor: !_yesSelected
                  ? Colors.white
                  : const Color(0xFF334155),
              side: BorderSide(
                color: !_yesSelected
                    ? const Color(0xFF0F172A)
                    : const Color(0xFFCBD5E1),
                width: !_yesSelected ? 2 : 1,
              ),
            ),
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(widget.noLabel),
          ),
          ElevatedButton.icon(
            key: const ValueKey('post_save_print_yes_btn'),
            style: ElevatedButton.styleFrom(
              backgroundColor: _yesSelected
                  ? const Color(0xFF0F766E)
                  : const Color(0xFF94A3B8),
              foregroundColor: Colors.white,
              side: BorderSide(
                color: _yesSelected
                    ? const Color(0xFF042F2E)
                    : Colors.transparent,
                width: 2,
              ),
            ),
            icon: const Icon(Icons.print_outlined, size: 17),
            onPressed: () => Navigator.of(context).pop(true),
            label: Text(widget.yesLabel),
          ),
        ],
      ),
    );
  }
}

/// Shared register top bar providing `Select All (x/y)` and compact `Download`,
/// `Print`, and `Delete` batch actions for Sales and Purchase registers.
class TallyRegisterBatchBar extends StatelessWidget {
  final int totalCount;
  final int selectedCount;
  final Key? selectAllKey;
  final Key? downloadKey;
  final Key? printKey;
  final Key? deleteKey;
  final ValueChanged<bool> onToggleAll;
  final VoidCallback onDownload;
  final VoidCallback onPrint;
  final VoidCallback onDelete;

  const TallyRegisterBatchBar({
    super.key,
    required this.totalCount,
    required this.selectedCount,
    this.selectAllKey,
    this.downloadKey,
    this.printKey,
    this.deleteKey,
    required this.onToggleAll,
    required this.onDownload,
    required this.onPrint,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final allSelected = totalCount > 0 && selectedCount == totalCount;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: selectedCount > 0
            ? const Color(0xFFECFDF5)
            : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: selectedCount > 0
              ? const Color(0xFF10B981)
              : const Color(0xFFE2E8F0),
        ),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          InkWell(
            onTap: totalCount == 0 ? null : () => onToggleAll(!allSelected),
            borderRadius: BorderRadius.circular(6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Checkbox(
                  key: selectAllKey,
                  value: allSelected,
                  tristate: selectedCount > 0 && selectedCount < totalCount,
                  visualDensity: VisualDensity.compact,
                  onChanged: totalCount == 0
                      ? null
                      : (v) => onToggleAll(v ?? !allSelected),
                ),
                Text(
                  'Select All ($selectedCount/$totalCount)',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ],
            ),
          ),
          if (selectedCount > 0) ...[
            OutlinedButton.icon(
              key: downloadKey,
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
              ),
              icon: const Icon(Icons.download_outlined, size: 16),
              onPressed: onDownload,
              label: Text('Download ($selectedCount)'),
            ),
            OutlinedButton.icon(
              key: printKey,
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
              ),
              icon: const Icon(Icons.print_outlined, size: 16),
              onPressed: onPrint,
              label: Text('Print ($selectedCount)'),
            ),
            ElevatedButton.icon(
              key: deleteKey,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFDC2626),
                foregroundColor: Colors.white,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
              ),
              icon: const Icon(Icons.delete_outline, size: 16),
              onPressed: onDelete,
              label: Text('Delete ($selectedCount)'),
            ),
          ],
        ],
      ),
    );
  }
}

/// Keyboard-driven numeric cell input for Accounting Voucher rows (`CS`, `UT`,
/// `Rate`, `Disc%`, `MRP`, `Sale Rate`):
/// - Highlights gold (`#F6CF7D`) on focus & auto-selects existing text.
/// - `Enter` / `NumpadEnter` moves to [onAdvance].
/// - `ArrowLeft` / `ArrowRight` navigate horizontally when at text boundaries
///   or fully selected; `ArrowUp` / `ArrowDown` navigate vertically across rows!
/// - `Alt+D` triggers [onDeleteRow].
class TallyGridNumField extends StatefulWidget {
  final Key? fieldKey;
  final TextEditingController controller;
  final FocusNode focusNode;
  final double width;
  final bool decimal;
  final bool readOnly;
  final bool warnZero;
  final TextInputAction nextAction;
  final VoidCallback? onChanged;
  final VoidCallback? onAdvance;
  final VoidCallback? onPrevious;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback? onDeleteRow;
  final VoidCallback? onFocusGained;

  const TallyGridNumField({
    super.key,
    this.fieldKey,
    required this.controller,
    required this.focusNode,
    required this.width,
    this.decimal = false,
    this.readOnly = false,
    this.warnZero = false,
    this.nextAction = TextInputAction.next,
    this.onChanged,
    this.onAdvance,
    this.onPrevious,
    this.onMoveUp,
    this.onMoveDown,
    this.onDeleteRow,
    this.onFocusGained,
  });

  @override
  State<TallyGridNumField> createState() => _TallyGridNumFieldState();
}

class _TallyGridNumFieldState extends State<TallyGridNumField> {
  bool _hasFocus = false;

  @override
  void initState() {
    super.initState();
    _hasFocus = widget.focusNode.hasFocus;
    widget.focusNode.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(covariant TallyGridNumField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onFocusChange);
      _hasFocus = widget.focusNode.hasFocus;
      widget.focusNode.addListener(_onFocusChange);
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocusChange);
    super.dispose();
  }

  void _onFocusChange() {
    final next = widget.focusNode.hasFocus;
    if (next != _hasFocus && mounted) {
      setState(() => _hasFocus = next);
    }
    if (next) {
      widget.onFocusGained?.call();
      if (widget.controller.text.isNotEmpty) {
        widget.controller.selection = TextSelection(
          baseOffset: 0,
          extentOffset: widget.controller.text.length,
        );
      }
    }
  }

  bool get _isAllSelectedOrEmpty {
    final len = widget.controller.text.length;
    if (len == 0) return true;
    final sel = widget.controller.selection;
    return sel.isValid && sel.start == 0 && sel.end == len;
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.width,
      height: 31,
      child: Focus(
        skipTraversal: true,
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          final k = event.logicalKey;
          if ((k == LogicalKeyboardKey.enter ||
                  k == LogicalKeyboardKey.numpadEnter) &&
              event is KeyDownEvent &&
              widget.onAdvance != null) {
            widget.onAdvance!();
            return KeyEventResult.handled;
          }
          if (k == LogicalKeyboardKey.arrowUp && widget.onMoveUp != null) {
            widget.onMoveUp!();
            return KeyEventResult.handled;
          }
          if (k == LogicalKeyboardKey.arrowDown && widget.onMoveDown != null) {
            widget.onMoveDown!();
            return KeyEventResult.handled;
          }
          if (k == LogicalKeyboardKey.arrowRight && widget.onAdvance != null) {
            final sel = widget.controller.selection;
            final atEnd =
                sel.isValid && sel.baseOffset == widget.controller.text.length;
            if (_isAllSelectedOrEmpty || atEnd) {
              widget.onAdvance!();
              return KeyEventResult.handled;
            }
          }
          if (k == LogicalKeyboardKey.arrowLeft && widget.onPrevious != null) {
            final sel = widget.controller.selection;
            final atStart =
                sel.isValid && sel.baseOffset == 0 && sel.isCollapsed;
            if (_isAllSelectedOrEmpty || atStart) {
              widget.onPrevious!();
              return KeyEventResult.handled;
            }
          }
          if (k == LogicalKeyboardKey.keyD &&
              HardwareKeyboard.instance.isAltPressed &&
              widget.onDeleteRow != null) {
            widget.onDeleteRow!();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: TextField(
          key: widget.fieldKey,
          readOnly: widget.readOnly,
          controller: widget.controller,
          focusNode: widget.focusNode,
          textInputAction: widget.nextAction,
          keyboardType: TextInputType.numberWithOptions(
            decimal: widget.decimal,
          ),
          onChanged: (_) => widget.onChanged?.call(),
          onSubmitted: (_) => widget.onAdvance?.call(),
          textAlign: TextAlign.right,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            color: widget.warnZero ? const Color(0xFFB45309) : Colors.black,
          ),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: _hasFocus
                ? const Color(0xFFF6CF7D)
                : (widget.warnZero ? const Color(0xFFFFFBEB) : Colors.white),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 5,
              vertical: 6,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(2),
              borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(2),
              borderSide: BorderSide(
                color: _hasFocus
                    ? const Color(0xFFB45309)
                    : const Color(0xFFCBD5E1),
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(2),
              borderSide: const BorderSide(
                color: Color(0xFFB45309),
                width: 1.4,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Keyboard-focusable GST% / selector cell inside Voucher line item grids:
/// `ArrowUp`/`ArrowDown` cycles values directly, `Space` opens dropdown menu,
/// `Enter`/`ArrowRight` advances, `ArrowLeft` goes back.
class TallyGridDropdownField<T> extends StatefulWidget {
  final Key? fieldKey;
  final FocusNode focusNode;
  final T value;
  final List<T> items;
  final String Function(T item) itemLabel;
  final ValueChanged<T> onChanged;
  final VoidCallback? onAdvance;
  final VoidCallback? onPrevious;
  final double width;

  const TallyGridDropdownField({
    super.key,
    this.fieldKey,
    required this.focusNode,
    required this.value,
    required this.items,
    required this.itemLabel,
    required this.onChanged,
    this.onAdvance,
    this.onPrevious,
    this.width = 56,
  });

  @override
  State<TallyGridDropdownField<T>> createState() =>
      _TallyGridDropdownFieldState<T>();
}

class _TallyGridDropdownFieldState<T> extends State<TallyGridDropdownField<T>> {
  bool _hasFocus = false;

  @override
  void initState() {
    super.initState();
    _hasFocus = widget.focusNode.hasFocus;
    widget.focusNode.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(covariant TallyGridDropdownField<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onFocusChange);
      _hasFocus = widget.focusNode.hasFocus;
      widget.focusNode.addListener(_onFocusChange);
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocusChange);
    super.dispose();
  }

  void _onFocusChange() {
    final next = widget.focusNode.hasFocus;
    if (next != _hasFocus && mounted) {
      setState(() => _hasFocus = next);
    }
  }

  void _step(int delta) {
    if (widget.items.isEmpty) return;
    var idx = widget.items.indexOf(widget.value);
    if (idx < 0) idx = 0;
    final nextIdx = (idx + delta).clamp(0, widget.items.length - 1);
    if (nextIdx != idx) {
      widget.onChanged(widget.items[nextIdx]);
    }
  }

  Future<void> _openMenu() async {
    if (widget.items.isEmpty) return;
    final box = context.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final pos = RelativeRect.fromRect(
      Rect.fromPoints(
        box.localToGlobal(Offset(0, box.size.height), ancestor: overlay),
        box.localToGlobal(
          Offset(box.size.width, box.size.height),
          ancestor: overlay,
        ),
      ),
      Offset.zero & overlay.size,
    );
    final idx = await showMenu<int>(
      context: context,
      position: pos,
      items: [
        for (int i = 0; i < widget.items.length; i++)
          PopupMenuItem<int>(
            value: i,
            height: 30,
            child: Text(
              widget.itemLabel(widget.items[i]),
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: widget.items[i] == widget.value
                    ? FontWeight.w800
                    : FontWeight.w500,
              ),
            ),
          ),
      ],
    );
    if (!mounted || idx == null) return;
    widget.onChanged(widget.items[idx]);
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: widget.focusNode,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final k = event.logicalKey;
        if (k == LogicalKeyboardKey.arrowDown) {
          _step(1);
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.arrowUp) {
          _step(-1);
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.space) {
          _openMenu();
          return KeyEventResult.handled;
        }
        if ((k == LogicalKeyboardKey.enter ||
                k == LogicalKeyboardKey.numpadEnter ||
                k == LogicalKeyboardKey.arrowRight) &&
            widget.onAdvance != null) {
          widget.onAdvance!();
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.arrowLeft && widget.onPrevious != null) {
          widget.onPrevious!();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: InkWell(
        key: widget.fieldKey,
        canRequestFocus: false,
        onTap: () {
          widget.focusNode.requestFocus();
          _openMenu();
        },
        child: Container(
          width: widget.width,
          height: 31,
          padding: const EdgeInsets.symmetric(horizontal: 5),
          decoration: BoxDecoration(
            color: _hasFocus ? const Color(0xFFF6CF7D) : Colors.white,
            borderRadius: BorderRadius.circular(2),
            border: Border.all(
              color: _hasFocus
                  ? const Color(0xFFB45309)
                  : const Color(0xFFCBD5E1),
              width: _hasFocus ? 1.4 : 1.0,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  widget.itemLabel(widget.value),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.black,
                  ),
                ),
              ),
              const Icon(Icons.arrow_drop_down, size: 15),
            ],
          ),
        ),
      ),
    );
  }
}

/// Keyboard-driven Complete Stock List dialog (`Alt+S`): single search bar +
/// complete inventory list where Out-of-Stock items are highlighted in RED.
class TallyStockListDialog extends StatefulWidget {
  final String? preferredFirm;
  final bool strictFirm;
  final bool isSales;
  final bool pickMode;

  const TallyStockListDialog({
    super.key,
    this.preferredFirm,
    this.strictFirm = true,
    this.isSales = true,
    this.pickMode = true,
  });

  static Future<TallyStockItemOption?> show(
    BuildContext context, {
    String? preferredFirm,
    bool strictFirm = true,
    bool isSales = true,
    bool pickMode = true,
  }) => showDialog<TallyStockItemOption>(
    context: context,
    builder: (_) => TallyStockListDialog(
      preferredFirm: preferredFirm,
      strictFirm: strictFirm,
      isSales: isSales,
      pickMode: pickMode,
    ),
  );

  @override
  State<TallyStockListDialog> createState() => _TallyStockListDialogState();
}

class _TallyStockListDialogState extends State<TallyStockListDialog> {
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final ScrollController _scrollCtrl = ScrollController();
  String _query = '';
  int _selectedIdx = 0;
  String? _blockedNotice;

  void _handleStockPick(TallyStockItemOption opt) {
    if (widget.isSales && widget.pickMode && opt.liveStock <= 0.0001) {
      setState(() {
        _blockedNotice =
            '${opt.displayName} is Out of Stock (0 ${opt.unit}) — record Purchase Inward first.';
      });
      return;
    }
    Navigator.of(context).pop(opt);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _ensureSelectedVisible(int index) {
    if (!_scrollCtrl.hasClients) return;
    final targetOffset = (index * 54.0).clamp(
      0.0,
      _scrollCtrl.position.maxScrollExtent,
    );
    _scrollCtrl.jumpTo(targetOffset);
  }

  @override
  Widget build(BuildContext context) {
    context.watch<CollectionProvider>();
    final allOptions = TallyStockItemOption.buildOptions(
      preferredFirm: widget.preferredFirm,
      strictFirm: widget.strictFirm,
      forSales: widget.isSales && widget.pickMode,
    );
    final filtered = TallyStockItemOption.filterAndSort(
      options: allOptions,
      rawQuery: _query,
      preferredFirm: widget.preferredFirm,
      strictFirm: widget.strictFirm,
      includeStockStatusTags: true,
    );

    final outOfStockCount = allOptions
        .where((o) => o.liveStock <= 0.0001)
        .length;
    final inStockCount = allOptions.length - outOfStockCount;
    final clampedIdx = filtered.isEmpty
        ? 0
        : _selectedIdx.clamp(0, filtered.length - 1);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Container(
          width: 780,
          height: MediaQuery.sizeOf(context).height * 0.80,
          constraints: const BoxConstraints(maxHeight: 680, maxWidth: 840),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: const BoxDecoration(
                  color: Color(0xFF0F172A),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
                ),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFACC15),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text(
                            'Alt+S',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Text(
                          'Complete Stock List',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (widget.strictFirm &&
                            (widget.preferredFirm ?? '').trim().isNotEmpty &&
                            widget.preferredFirm!.trim() != 'All')
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFDBEAFE),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              widget.preferredFirm!.trim(),
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF1E3A8A),
                              ),
                            ),
                          ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFDCFCE7),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'In Stock: $inStockCount',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF15803D),
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEE2E2),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'Out of Stock: $outOfStockCount',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFFDC2626),
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close (Esc)',
                          icon: const Icon(
                            Icons.close,
                            color: Colors.white70,
                            size: 18,
                          ),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              // Single Search Bar
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                child: Focus(
                  skipTraversal: true,
                  onKeyEvent: (_, event) {
                    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                      return KeyEventResult.ignored;
                    }
                    if (filtered.isEmpty) return KeyEventResult.ignored;
                    final k = event.logicalKey;
                    if (k == LogicalKeyboardKey.arrowDown) {
                      final next = (clampedIdx + 1) % filtered.length;
                      setState(() => _selectedIdx = next);
                      _ensureSelectedVisible(next);
                      return KeyEventResult.handled;
                    }
                    if (k == LogicalKeyboardKey.arrowUp) {
                      final prev =
                          (clampedIdx - 1 + filtered.length) % filtered.length;
                      setState(() => _selectedIdx = prev);
                      _ensureSelectedVisible(prev);
                      return KeyEventResult.handled;
                    }
                    if ((k == LogicalKeyboardKey.enter ||
                            k == LogicalKeyboardKey.numpadEnter) &&
                        widget.pickMode) {
                      _handleStockPick(filtered[clampedIdx]);
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: TextField(
                    key: const ValueKey('alt_s_stock_search_field'),
                    controller: _searchCtrl,
                    focusNode: _searchFocus,
                    autofocus: true,
                    onChanged: (v) => setState(() {
                      _query = v;
                      _selectedIdx = 0;
                      _blockedNotice = null;
                    }),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: const Color(0xFFF8FAFC),
                      prefixIcon: const Icon(Icons.search, size: 18),
                      hintText:
                          'Search stock by item, brand, pack, MRP or "out"...',
                      suffixIcon: _query.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 16),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() {
                                  _query = '';
                                  _selectedIdx = 0;
                                });
                                _searchFocus.requestFocus();
                              },
                            )
                          : null,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ),
              ),

              // Table Header
              if (_blockedNotice != null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 7,
                  ),
                  color: const Color(0xFFFEE2E2),
                  child: Text(
                    _blockedNotice!,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFFB91C1C),
                    ),
                  ),
                ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
                color: const Color(0xFFF1F5F9),
                child: Row(
                  children: [
                    const Expanded(
                      flex: 5,
                      child: Text(
                        'Item / Pack Variant',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF334155),
                        ),
                      ),
                    ),
                    const SizedBox(
                      width: 70,
                      child: Text(
                        'MRP',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF334155),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 82,
                      child: Text(
                        widget.isSales ? 'Sale Rate' : 'Pur Rate',
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF334155),
                        ),
                      ),
                    ),
                    const SizedBox(
                      width: 138,
                      child: Text(
                        'Live Stock',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF334155),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),

              // Complete List
              Expanded(
                child: filtered.isEmpty
                    ? const Center(
                        child: Text(
                          'No matching stock items.',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      )
                    : ListView.separated(
                        controller: _scrollCtrl,
                        padding: const EdgeInsets.all(8),
                        itemCount: filtered.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 4),
                        itemBuilder: (context, idx) {
                          final opt = filtered[idx];
                          final stk = opt.liveStock;
                          final isOut = stk <= 0.0001;
                          final isSelected = idx == clampedIdx;
                          final resolved = opt.variant != null
                              ? opt.product.resolveVariant(opt.variant)
                              : opt.product;
                          final rate = widget.isSales
                              ? opt.saleRate
                              : opt.purchaseRate;
                          final stkStr = stk == stk.roundToDouble()
                              ? '${stk.toInt()}'
                              : stk.toStringAsFixed(1);

                          return InkWell(
                            key: ValueKey(
                              'alt_s_stock_row_${opt.product.id}_${opt.variant?.label ?? ""}',
                            ),
                            onTap: () {
                              if (widget.pickMode) {
                                _handleStockPick(opt);
                              } else {
                                setState(() => _selectedIdx = idx);
                              }
                            },
                            borderRadius: BorderRadius.circular(7),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: isOut
                                    ? (isSelected
                                          ? const Color(0xFFFEE2E2)
                                          : const Color(0xFFFEF2F2))
                                    : (isSelected
                                          ? const Color(0xFFFEF9C3)
                                          : Colors.white),
                                borderRadius: BorderRadius.circular(7),
                                border: Border.all(
                                  color: isOut
                                      ? (isSelected
                                            ? const Color(0xFFDC2626)
                                            : const Color(0xFFFCA5A5))
                                      : (isSelected
                                            ? const Color(0xFFF59E0B)
                                            : const Color(0xFFE2E8F0)),
                                  width: isSelected ? 1.4 : 0.9,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    flex: 5,
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          opt.displayName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: isOut
                                                ? const Color(0xFF991B1B)
                                                : const Color(0xFF0F172A),
                                          ),
                                        ),
                                        Text(
                                          '${opt.product.company} • ${opt.product.firm} • ${resolved.unitsPerCase}/CS • GST ${opt.gstPercent % 1 == 0 ? "${opt.gstPercent.toInt()}%" : "${opt.gstPercent.toStringAsFixed(1)}%"}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            color: isOut
                                                ? const Color(0xFFB91C1C)
                                                : const Color(0xFF64748B),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  SizedBox(
                                    width: 70,
                                    child: Text(
                                      resolved.mrp > 0
                                          ? CurrencyFormatter.format(
                                              resolved.mrp,
                                            )
                                          : '-',
                                      textAlign: TextAlign.right,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF475569),
                                      ),
                                    ),
                                  ),
                                  SizedBox(
                                    width: 82,
                                    child: Text(
                                      CurrencyFormatter.format(rate),
                                      textAlign: TextAlign.right,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    width: 130,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    alignment: Alignment.centerRight,
                                    decoration: BoxDecoration(
                                      color: isOut
                                          ? const Color(0xFFFEE2E2)
                                          : const Color(0xFFDCFCE7),
                                      borderRadius: BorderRadius.circular(5),
                                      border: Border.all(
                                        color: isOut
                                            ? const Color(0xFFEF4444)
                                            : const Color(0xFF86EFAC),
                                      ),
                                    ),
                                    child: Text(
                                      isOut
                                          ? 'OUT OF STOCK (0)'
                                          : '$stkStr ${opt.unit}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w900,
                                        color: isOut
                                            ? const Color(0xFFDC2626)
                                            : const Color(0xFF15803D),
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

              // Footer hint
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: const BoxDecoration(
                  color: Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.vertical(
                    bottom: Radius.circular(12),
                  ),
                  border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      widget.pickMode
                          ? '↑↓ Select • Enter/Click Add to Bill • Esc Close'
                          : 'Showing ${filtered.length} items • Red = Out of Stock',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF475569),
                      ),
                    ),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Close (Esc)'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Option descriptor for keyboard-operated Gateway / Module Menu Choosers
/// (e.g. `New Bill` vs `Register` across Sales, Purchase, and Receipt).
class TallyVoucherModeOption {
  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color accentColor;
  final String badge;

  const TallyVoucherModeOption({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accentColor,
    required this.badge,
  });
}

/// Compact Tally/Marg Gateway Sub-Menu operated strictly with Arrow keys + Enter.
class TallyVoucherModeMenuDialog extends StatefulWidget {
  final String title;
  final String badgeLabel;
  final List<TallyVoucherModeOption> options;
  final int initialIndex;

  const TallyVoucherModeMenuDialog({
    super.key,
    required this.title,
    required this.badgeLabel,
    required this.options,
    this.initialIndex = 0,
  });

  static Future<String?> show(
    BuildContext context, {
    required String title,
    required String badgeLabel,
    required List<TallyVoucherModeOption> options,
    int initialIndex = 0,
  }) {
    return showDialog<String>(
      context: context,
      builder: (_) => TallyVoucherModeMenuDialog(
        title: title,
        badgeLabel: badgeLabel,
        options: options,
        initialIndex: initialIndex,
      ),
    );
  }

  @override
  State<TallyVoucherModeMenuDialog> createState() =>
      _TallyVoucherModeMenuDialogState();
}

class _TallyVoucherModeMenuDialogState
    extends State<TallyVoucherModeMenuDialog> {
  final FocusNode _menuFocus = FocusNode();
  late int _selectedIdx = widget.options.isEmpty
      ? 0
      : widget.initialIndex.clamp(0, widget.options.length - 1);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _menuFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _menuFocus.dispose();
    super.dispose();
  }

  void _confirmSelected() {
    if (widget.options.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    Navigator.of(context).pop(widget.options[_selectedIdx].id);
  }

  @override
  Widget build(BuildContext context) {
    final digitKeys = <LogicalKeyboardKey, int>{
      LogicalKeyboardKey.digit1: 0,
      LogicalKeyboardKey.digit2: 1,
      LogicalKeyboardKey.digit3: 2,
      LogicalKeyboardKey.digit4: 3,
      LogicalKeyboardKey.digit5: 4,
    };

    return Focus(
      focusNode: _menuFocus,
      autofocus: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final k = event.logicalKey;
        if (k == LogicalKeyboardKey.escape) {
          Navigator.of(context).pop();
          return KeyEventResult.handled;
        }
        if (widget.options.isEmpty) return KeyEventResult.ignored;
        if (k == LogicalKeyboardKey.arrowDown ||
            k == LogicalKeyboardKey.arrowRight) {
          setState(
            () => _selectedIdx = (_selectedIdx + 1) % widget.options.length,
          );
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.arrowUp ||
            k == LogicalKeyboardKey.arrowLeft) {
          setState(
            () => _selectedIdx =
                (_selectedIdx - 1 + widget.options.length) %
                widget.options.length,
          );
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.tab) {
          final back = HardwareKeyboard.instance.isShiftPressed;
          setState(() {
            _selectedIdx = back
                ? (_selectedIdx - 1 + widget.options.length) %
                      widget.options.length
                : (_selectedIdx + 1) % widget.options.length;
          });
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.enter ||
            k == LogicalKeyboardKey.numpadEnter ||
            k == LogicalKeyboardKey.space) {
          _confirmSelected();
          return KeyEventResult.handled;
        }
        final shortcutIdx = digitKeys[k];
        if (shortcutIdx != null && shortcutIdx < widget.options.length) {
          Navigator.of(context).pop(widget.options[shortcutIdx].id);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Container(
          width: 410,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFF0F172A), width: 1.5),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: const BoxDecoration(
                  color: Color(0xFF0F172A),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFACC15),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        widget.badgeLabel,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.title,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.close,
                        color: Colors.white70,
                        size: 18,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: List.generate(widget.options.length, (i) {
                    final opt = widget.options[i];
                    final selected = i == _selectedIdx;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: InkWell(
                        key: ValueKey('mode_menu_option_${opt.id}'),
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => Navigator.of(context).pop(opt.id),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: selected
                                ? const Color(0xFFF6CF7D)
                                : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: selected
                                  ? const Color(0xFFB45309)
                                  : const Color(0xFFE2E8F0),
                              width: selected ? 2.0 : 1.0,
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(7),
                                decoration: BoxDecoration(
                                  color: opt.accentColor.withValues(
                                    alpha: 0.14,
                                  ),
                                  borderRadius: BorderRadius.circular(7),
                                ),
                                child: Icon(
                                  opt.icon,
                                  size: 18,
                                  color: opt.accentColor,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${i + 1}. ${opt.title}',
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                    Text(
                                      opt.subtitle,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: Color(0xFF475569),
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
                                  color: selected
                                      ? const Color(0xFF0F172A)
                                      : Colors.white,
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(
                                    color: const Color(0xFFCBD5E1),
                                  ),
                                ),
                                child: Text(
                                  selected ? 'Enter ↵' : opt.badge,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    color: selected
                                        ? const Color(0xFFFACC15)
                                        : const Color(0xFF64748B),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: const BoxDecoration(
                  color: Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.vertical(
                    bottom: Radius.circular(11),
                  ),
                  border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                ),
                child: const Text(
                  '↑ / ↓ Choose   •   Enter Open   •   1-9 Quick Pick   •   Esc Close',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF475569),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Output from Tally/Marg Style Item Allocation Pop-up (`CS`, `UT`, `Rate`,
/// `Disc%`, `GST%`, `Variant`, `Batch`, plus Purchase `Free`/`MRP`/`Sale Rate`).
class TallyItemAllocationResult {
  final ProductPackVariant? variant;
  final ProductBatch? batch;
  final int cases;
  final int units;
  final int freeUnits;
  final double rate;
  final double discountPercent;
  final double mrp;
  final double saleRate;
  final double gstPercent;
  final bool discountManuallyEdited;

  const TallyItemAllocationResult({
    this.variant,
    this.batch,
    required this.cases,
    required this.units,
    this.freeUnits = 0,
    required this.rate,
    this.discountPercent = 0.0,
    this.mrp = 0.0,
    this.saleRate = 0.0,
    required this.gstPercent,
    this.discountManuallyEdited = false,
  });
}

/// Tally / Marg style line-item Allocation Pop-up window:
/// Every numeric box advances cleanly on Enter (`CS -> UT -> Rate -> Disc% -> Add`)
/// and returns focus right back to Item Search for rapid multi-item entry.
class TallyItemAllocationDialog extends StatefulWidget {
  final CatalogProduct product;
  final ProductPackVariant? initialVariant;
  final ProductBatch? initialBatch;
  final bool isSales;
  final bool rateIncludesGst;
  final int? initialCases;
  final int initialUnits;
  final int initialFreeUnits;
  final double? initialRate;
  final double initialDiscountPercent;
  final double? initialMrp;
  final double? initialSaleRate;
  final double? initialGstPercent;
  final double? fixedLedgerGst;
  final bool isEditingRow;
  final bool initialDiscountManuallyEdited;
  final double Function({
    String? variantLabel,
    String? batchId,
    String? batchNo,
  })?
  liveStockResolver;

  const TallyItemAllocationDialog({
    super.key,
    required this.product,
    this.initialVariant,
    this.initialBatch,
    required this.isSales,
    this.rateIncludesGst = false,
    this.initialCases,
    this.initialUnits = 0,
    this.initialFreeUnits = 0,
    this.initialRate,
    this.initialDiscountPercent = 0.0,
    this.initialMrp,
    this.initialSaleRate,
    this.initialGstPercent,
    this.fixedLedgerGst,
    this.isEditingRow = false,
    this.initialDiscountManuallyEdited = false,
    this.liveStockResolver,
  });

  static Future<TallyItemAllocationResult?> show(
    BuildContext context, {
    required CatalogProduct product,
    ProductPackVariant? initialVariant,
    ProductBatch? initialBatch,
    required bool isSales,
    bool rateIncludesGst = false,
    int? initialCases,
    int initialUnits = 0,
    int initialFreeUnits = 0,
    double? initialRate,
    double initialDiscountPercent = 0.0,
    double? initialMrp,
    double? initialSaleRate,
    double? initialGstPercent,
    double? fixedLedgerGst,
    bool isEditingRow = false,
    bool initialDiscountManuallyEdited = false,
    double Function({String? variantLabel, String? batchId, String? batchNo})?
    liveStockResolver,
  }) {
    return showDialog<TallyItemAllocationResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => TallyItemAllocationDialog(
        product: product,
        initialVariant: initialVariant,
        initialBatch: initialBatch,
        isSales: isSales,
        rateIncludesGst: rateIncludesGst,
        initialCases: initialCases,
        initialUnits: initialUnits,
        initialFreeUnits: initialFreeUnits,
        initialRate: initialRate,
        initialDiscountPercent: initialDiscountPercent,
        initialMrp: initialMrp,
        initialSaleRate: initialSaleRate,
        initialGstPercent: initialGstPercent,
        fixedLedgerGst: fixedLedgerGst,
        isEditingRow: isEditingRow,
        initialDiscountManuallyEdited: initialDiscountManuallyEdited,
        liveStockResolver: liveStockResolver,
      ),
    );
  }

  @override
  State<TallyItemAllocationDialog> createState() =>
      _TallyItemAllocationDialogState();
}

class _TallyItemAllocationDialogState extends State<TallyItemAllocationDialog> {
  ProductPackVariant? _variant;
  ProductBatch? _batch;
  late double _gstPercent;
  String? _errorText;
  late bool _discManuallyEdited;

  late final TextEditingController _csCtrl;
  late final TextEditingController _utCtrl;
  late final TextEditingController _freeCtrl;
  late final TextEditingController _rateCtrl;
  late final TextEditingController _discCtrl;
  late final TextEditingController _mrpCtrl;
  late final TextEditingController _saleRateCtrl;

  final FocusNode _variantFocus = FocusNode();
  final FocusNode _batchFocus = FocusNode();
  final FocusNode _csFocus = FocusNode();
  final FocusNode _utFocus = FocusNode();
  final FocusNode _freeFocus = FocusNode();
  final FocusNode _rateFocus = FocusNode();
  final FocusNode _discFocus = FocusNode();
  final FocusNode _mrpFocus = FocusNode();
  final FocusNode _saleRateFocus = FocusNode();
  final FocusNode _gstFocus = FocusNode();

  CatalogProduct get _resolved {
    final vRes = widget.product.resolveVariant(_variant);
    return _batch != null ? vRes.resolveBatch(_batch!) : vRes;
  }

  List<ProductBatch> get _batches =>
      widget.product.batchesForVariant(_variant?.label);

  int get _unitsPerCase =>
      _resolved.unitsPerCase > 0 ? _resolved.unitsPerCase : 24;

  double get _liveStock {
    if (widget.liveStockResolver != null) {
      return widget.liveStockResolver!(
        variantLabel: _variant?.label,
        batchId: _batch?.id,
        batchNo: _batch?.batchNo,
      );
    }
    return OrderCatalogService.getLiveStock(
      widget.product.id,
      variantLabel: _variant?.label,
      batchId: _batch?.id,
      batchNo: _batch?.batchNo,
    );
  }

  @override
  void initState() {
    super.initState();
    _variant =
        widget.initialVariant ??
        (widget.product.hasVariants ? widget.product.variants.first : null);
    final vRes = widget.product.resolveVariant(_variant);
    _batch =
        widget.initialBatch ??
        (widget.isSales
            ? vRes.activeBatchForSale(variantLabel: _variant?.label)
            : null);
    final r = _resolved;
    _gstPercent =
        widget.initialGstPercent ?? widget.fixedLedgerGst ?? r.gstPercent;
    final defaultRate =
        widget.initialRate ??
        (widget.isSales
            ? (widget.rateIncludesGst && _gstPercent > 0
                  ? r.rate * (1 + _gstPercent / 100.0)
                  : r.rate)
            : r.purchaseRate);

    final String csInitialText = widget.initialCases != null
        ? '${widget.initialCases}'
        : (widget.isSales ? '' : '1');
    _discManuallyEdited = widget.initialDiscountManuallyEdited;
    _csCtrl = TextEditingController(text: csInitialText);
    _utCtrl = TextEditingController(text: '${widget.initialUnits}');
    _freeCtrl = TextEditingController(text: '${widget.initialFreeUnits}');
    _rateCtrl = TextEditingController(text: RatePrecision.format(defaultRate));
    _discCtrl = TextEditingController(
      text: widget.initialDiscountPercent == 0
          ? '0'
          : widget.initialDiscountPercent.toStringAsFixed(2),
    );
    _syncAutoProductSchemeDisc();
    _mrpCtrl = TextEditingController(
      text: (widget.initialMrp ?? r.mrp).toStringAsFixed(2),
    );
    _saleRateCtrl = TextEditingController(
      text: (widget.initialSaleRate ?? r.rate).toStringAsFixed(2),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusField(_csFocus, _csCtrl);
    });
  }

  @override
  void dispose() {
    _csCtrl.dispose();
    _utCtrl.dispose();
    _freeCtrl.dispose();
    _rateCtrl.dispose();
    _discCtrl.dispose();
    _mrpCtrl.dispose();
    _saleRateCtrl.dispose();
    _variantFocus.dispose();
    _batchFocus.dispose();
    _csFocus.dispose();
    _utFocus.dispose();
    _freeFocus.dispose();
    _rateFocus.dispose();
    _discFocus.dispose();
    _mrpFocus.dispose();
    _saleRateFocus.dispose();
    _gstFocus.dispose();
    super.dispose();
  }

  void _focusField(FocusNode node, [TextEditingController? ctrl]) {
    node.requestFocus();
    if (ctrl != null && ctrl.text.isNotEmpty) {
      ctrl.selection = TextSelection(
        baseOffset: 0,
        extentOffset: ctrl.text.length,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !node.hasFocus) return;
        ctrl.selection = TextSelection(
          baseOffset: 0,
          extentOffset: ctrl.text.length,
        );
      });
    }
  }

  void _syncAutoProductSchemeDisc() {
    if (!widget.isSales || _discManuallyEdited) return;
    final rule = OrderCatalogService.getProductSchemeRule(
      firm: widget.product.firm,
      productId: widget.product.id,
      variantLabel: _variant?.label,
    );
    if (rule == null) return;
    final cs = (int.tryParse(_csCtrl.text.trim()) ?? 0).clamp(0, 99999);
    final ut = (int.tryParse(_utCtrl.text.trim()) ?? 0).clamp(0, 999999);
    final effPct = rule.effectivePercentFor(
      cases: cs,
      units: ut,
      unitsPerCase: _unitsPerCase,
    );
    _discCtrl.text = effPct == 0 ? '0' : effPct.toStringAsFixed(2);
  }

  void _syncRatesFromVariantOrBatch() {
    final r = _resolved;
    _gstPercent = widget.fixedLedgerGst ?? r.gstPercent;
    final nextRate = widget.isSales
        ? (widget.rateIncludesGst && _gstPercent > 0
              ? r.rate * (1 + _gstPercent / 100.0)
              : r.rate)
        : r.purchaseRate;
    _rateCtrl.text = RatePrecision.format(nextRate);
    _mrpCtrl.text = r.mrp.toStringAsFixed(2);
    _saleRateCtrl.text = RatePrecision.format(r.rate);
    _syncAutoProductSchemeDisc();
    _errorText = null;
  }

  void _submit() {
    final cs = (int.tryParse(_csCtrl.text.trim()) ?? 0).clamp(0, 99999);
    final ut = (int.tryParse(_utCtrl.text.trim()) ?? 0).clamp(0, 999999);
    final freeUt = (int.tryParse(_freeCtrl.text.trim()) ?? 0).clamp(0, 999999);
    final totalBillUnits = (cs * _unitsPerCase) + ut;
    if (totalBillUnits <= 0 && (widget.isSales || freeUt <= 0)) {
      setState(() => _errorText = 'Enter Cases or Units (> 0).');
      _focusField(_csFocus, _csCtrl);
      return;
    }
    if (widget.isSales && _liveStock <= 0.0001) {
      setState(
        () => _errorText =
            'Out of Stock (0 ${_resolved.defaultUnit}) — record Purchase Inward first.',
      );
      return;
    }
    final rate = (double.tryParse(_rateCtrl.text.trim()) ?? 0.0).clamp(
      0.0,
      9999999.0,
    );
    final disc = (double.tryParse(_discCtrl.text.trim()) ?? 0.0).clamp(
      0.0,
      100.0,
    );
    final mrp = (double.tryParse(_mrpCtrl.text.trim()) ?? _resolved.mrp).clamp(
      0.0,
      9999999.0,
    );
    final sRate = (double.tryParse(_saleRateCtrl.text.trim()) ?? _resolved.rate)
        .clamp(0.0, 9999999.0);

    Navigator.of(context).pop(
      TallyItemAllocationResult(
        variant: _variant,
        batch: _batch,
        cases: cs,
        units: ut,
        freeUnits: freeUt,
        rate: rate,
        discountPercent: disc,
        mrp: mrp,
        saleRate: sRate,
        gstPercent: _gstPercent,
        discountManuallyEdited: _discManuallyEdited,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = (int.tryParse(_csCtrl.text.trim()) ?? 0).clamp(0, 99999);
    final ut = (int.tryParse(_utCtrl.text.trim()) ?? 0).clamp(0, 999999);
    final freeUt = (int.tryParse(_freeCtrl.text.trim()) ?? 0).clamp(0, 999999);
    final totalBillUnits = (cs * _unitsPerCase) + ut;
    final int schemeFreeUnits = widget.isSales
        ? FreeQuantityScheme.freeUnitsFor(_resolved.scheme, totalBillUnits)
        : 0;
    final int footerFreeUnits = widget.isSales ? schemeFreeUnits : freeUt;
    final bool isCrossSchemeGift = FreeQuantityScheme.isCrossProductScheme(
      paidProductId: widget.product.id,
      paidVariantLabel: _variant?.label,
      freeProductId: _resolved.freeProductId,
      freeVariantLabel: _resolved.freeVariantLabel,
    );
    final rawRate = double.tryParse(_rateCtrl.text.trim()) ?? 0.0;
    final disc = (double.tryParse(_discCtrl.text.trim()) ?? 0.0).clamp(
      0.0,
      100.0,
    );
    final netRate = rawRate * (1.0 - disc / 100.0);
    final baseUnitRate =
        (widget.isSales && widget.rateIncludesGst && _gstPercent > 0)
        ? netRate / (1.0 + _gstPercent / 100.0)
        : netRate;
    final taxable = totalBillUnits * baseUnitRate;
    final gstAmt = taxable * (_gstPercent / 100.0);
    final lineTotal = taxable + gstAmt;
    final stk = _liveStock;
    final stkOut = widget.isSales && stk <= 0.0001;
    final batches = _batches;
    final gstItems = <double>{0, 5, 12, 18, 28, _gstPercent}.toList()..sort();

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _submit,
      },
      child: Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        child: Container(
          width: widget.isSales ? 540 : 650,
          decoration: BoxDecoration(
            color: const Color(0xFFFDFBF0),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF0F172A), width: 1.5),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: widget.isSales
                      ? const Color(0xFF0F766E)
                      : const Color(0xFF1D4B8F),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(8),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFACC15),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        widget.isEditingRow
                            ? 'EDIT ITEM'
                            : (widget.isSales ? 'SALES ITEM' : 'PURCHASE ITEM'),
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.product.tallyDisplayName(_variant),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: stkOut
                            ? const Color(0xFFFEE2E2)
                            : const Color(0xFFDCFCE7),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        'Live Stk: ${stk.toInt()} ${_resolved.defaultUnit}',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w900,
                          color: stkOut
                              ? const Color(0xFFDC2626)
                              : const Color(0xFF15803D),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      icon: const Icon(
                        Icons.close,
                        color: Colors.white70,
                        size: 18,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.product.variants.length > 1 ||
                        batches.isNotEmpty) ...[
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (widget.product.variants.length > 1)
                            SizedBox(
                              width: 220,
                              child: TallyKeyboardDropdown<ProductPackVariant>(
                                fieldKey: const ValueKey(
                                  'alloc_variant_dropdown',
                                ),
                                focusNode: _variantFocus,
                                value:
                                    _variant ?? widget.product.variants.first,
                                items: widget.product.variants,
                                labelText: 'Pack Variant',
                                compactAccountingStyle: true,
                                itemLabel: (v) =>
                                    widget.product.tallyDisplayName(v),
                                onChanged: (v) {
                                  setState(() {
                                    _variant = v;
                                    final vRes = widget.product.resolveVariant(
                                      v,
                                    );
                                    _batch = widget.isSales
                                        ? vRes.activeBatchForSale(
                                            variantLabel: v.label,
                                          )
                                        : null;
                                    _syncRatesFromVariantOrBatch();
                                  });
                                },
                                onAdvanceFocus: () =>
                                    _focusField(_csFocus, _csCtrl),
                              ),
                            ),
                          if (widget.isSales && batches.isNotEmpty)
                            SizedBox(
                              width: 245,
                              child: TallyKeyboardDropdown<ProductBatch>(
                                fieldKey: const ValueKey(
                                  'alloc_batch_dropdown',
                                ),
                                focusNode: _batchFocus,
                                value:
                                    _batch != null &&
                                        batches.any((b) => b.id == _batch!.id)
                                    ? batches.firstWhere(
                                        (b) => b.id == _batch!.id,
                                      )
                                    : batches.first,
                                items: batches,
                                labelText: 'Batch / Rate Lot',
                                compactAccountingStyle: true,
                                itemLabel: (b) =>
                                    '${b.batchNo} • ${b.formattedStock} UT @ ₹${b.effectiveRate.toStringAsFixed(2)}',
                                onChanged: (b) {
                                  setState(() {
                                    _batch = b;
                                    _syncRatesFromVariantOrBatch();
                                  });
                                },
                                onAdvanceFocus: () =>
                                    _focusField(_csFocus, _csCtrl),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                    ],
                    Text(
                      '${widget.product.company} • Pack: $_unitsPerCase ${_resolved.defaultUnit}/CS • MRP ₹${_resolved.mrp.toStringAsFixed(0)}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF475569),
                      ),
                    ),
                    if (widget.isSales) ...[
                      Builder(
                        builder: (_) {
                          final productSchemeRule =
                              OrderCatalogService.getProductSchemeRule(
                                firm: widget.product.firm,
                                productId: widget.product.id,
                                variantLabel: _variant?.label,
                              );
                          if (productSchemeRule == null) {
                            return const SizedBox.shrink();
                          }
                          final pctStr = productSchemeRule.percent % 1 == 0
                              ? '${productSchemeRule.percent.toInt()}%'
                              : '${productSchemeRule.percent}%';
                          return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFEF3C7),
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(
                                  color: const Color(0xFFF59E0B),
                                ),
                              ),
                              child: Text(
                                productSchemeRule.isCaseOnly
                                    ? 'Design Scheme: $pctStr on Full Cases (CV only — loose PCS get 0%)'
                                    : 'Design Scheme: $pctStr on all PCS / Cases',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFFB45309),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                    if (widget.isSales && _resolved.scheme.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: schemeFreeUnits > 0
                              ? const Color(0xFFDCFCE7)
                              : const Color(0xFFFEF3C7),
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(
                            color: schemeFreeUnits > 0
                                ? const Color(0xFF86EFAC)
                                : const Color(0xFFFDE68A),
                          ),
                        ),
                        child: Text(
                          schemeFreeUnits > 0
                              ? (isCrossSchemeGift
                                    ? 'Scheme ${_resolved.scheme}: +$schemeFreeUnits FREE (${_resolved.freeProductName ?? "Gift"})'
                                    : 'Scheme ${_resolved.scheme}: +$schemeFreeUnits ${_resolved.defaultUnit} FREE (Total Stock: ${totalBillUnits + schemeFreeUnits})')
                              : 'Scheme Active: ${_resolved.scheme}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: schemeFreeUnits > 0
                                ? const Color(0xFF15803D)
                                : const Color(0xFFB45309),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.end,
                      children: [
                        _allocNumBox(
                          key: const ValueKey('alloc_cs_field'),
                          label: 'Cases (CS)',
                          controller: _csCtrl,
                          focusNode: _csFocus,
                          width: 82,
                          onAdvance: () => _focusField(_utFocus, _utCtrl),
                          onPrevious: widget.product.variants.length > 1
                              ? () => _focusField(_variantFocus)
                              : null,
                        ),
                        _allocNumBox(
                          key: const ValueKey('alloc_ut_field'),
                          label: 'Loose (UT)',
                          controller: _utCtrl,
                          focusNode: _utFocus,
                          width: 82,
                          onAdvance: () => _focusField(
                            widget.isSales ? _rateFocus : _freeFocus,
                            widget.isSales ? _rateCtrl : _freeCtrl,
                          ),
                          onPrevious: () => _focusField(_csFocus, _csCtrl),
                        ),
                        if (!widget.isSales)
                          _allocNumBox(
                            key: const ValueKey('alloc_free_field'),
                            label: 'Free UT',
                            controller: _freeCtrl,
                            focusNode: _freeFocus,
                            width: 76,
                            onAdvance: () => _focusField(_rateFocus, _rateCtrl),
                            onPrevious: () => _focusField(_utFocus, _utCtrl),
                          ),
                        _allocNumBox(
                          key: const ValueKey('alloc_rate_field'),
                          label: widget.isSales
                              ? (widget.rateIncludesGst
                                    ? 'Rate ₹ (Incl)'
                                    : 'Rate ₹ (Excl)')
                              : 'Pur Rate ₹',
                          controller: _rateCtrl,
                          focusNode: _rateFocus,
                          width: 102,
                          decimal: true,
                          onAdvance: () => _focusField(_discFocus, _discCtrl),
                          onPrevious: () => _focusField(
                            widget.isSales ? _utFocus : _freeFocus,
                            widget.isSales ? _utCtrl : _freeCtrl,
                          ),
                        ),
                        _allocNumBox(
                          key: const ValueKey('alloc_disc_field'),
                          label: 'Disc %',
                          controller: _discCtrl,
                          focusNode: _discFocus,
                          width: 74,
                          decimal: true,
                          onAdvance: () {
                            if (widget.isSales) {
                              _submit();
                            } else {
                              _focusField(_mrpFocus, _mrpCtrl);
                            }
                          },
                          onPrevious: () => _focusField(_rateFocus, _rateCtrl),
                        ),
                        if (!widget.isSales) ...[
                          _allocNumBox(
                            key: const ValueKey('alloc_mrp_field'),
                            label: 'System MRP ₹',
                            readOnly: true,
                            controller: _mrpCtrl,
                            focusNode: _mrpFocus,
                            width: 82,
                            decimal: true,
                            onAdvance: () =>
                                _focusField(_saleRateFocus, _saleRateCtrl),
                            onPrevious: () =>
                                _focusField(_discFocus, _discCtrl),
                          ),
                          _allocNumBox(
                            key: const ValueKey('alloc_salerate_field'),
                            label: 'Sale Rate 🔒',
                            readOnly: true,
                            controller: _saleRateCtrl,
                            focusNode: _saleRateFocus,
                            width: 92,
                            decimal: true,
                            onAdvance: _submit,
                            onPrevious: () => _focusField(_mrpFocus, _mrpCtrl),
                          ),
                        ],
                        SizedBox(
                          width: 82,
                          child: TallyKeyboardDropdown<double>(
                            focusNode: _gstFocus,
                            value: _gstPercent,
                            items: gstItems,
                            labelText: 'GST %',
                            compactAccountingStyle: true,
                            itemLabel: (g) => g % 1 == 0
                                ? '${g.toInt()}%'
                                : '${g.toStringAsFixed(1)}%',
                            onChanged: (g) => setState(() => _gstPercent = g),
                            onPreviousFocus: () =>
                                _focusField(_discFocus, _discCtrl),
                            onAdvanceFocus: _submit,
                          ),
                        ),
                      ],
                    ),
                    if (_errorText != null) ...[
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEE2E2),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFFFCA5A5)),
                        ),
                        child: Text(
                          _errorText!,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFB91C1C),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: const BoxDecoration(
                  color: Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.vertical(
                    bottom: Radius.circular(9),
                  ),
                  border: Border(top: BorderSide(color: Color(0xFFCBD5E1))),
                ),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Qty: $totalBillUnits ${_resolved.defaultUnit}${footerFreeUnits > 0 ? " + $footerFreeUnits Free" : ""} • GST ${_gstPercent.toStringAsFixed(0)}% • Net: ${CurrencyFormatter.format(lineTotal)}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        OutlinedButton(
                          key: const ValueKey('alloc_cancel_btn'),
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('Esc Cancel'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          key: const ValueKey('alloc_confirm_btn'),
                          style: FilledButton.styleFrom(
                            backgroundColor: widget.isSales
                                ? const Color(0xFF0F766E)
                                : const Color(0xFF1D4ED8),
                          ),
                          onPressed: _submit,
                          icon: const Icon(Icons.keyboard_return, size: 15),
                          label: Text(
                            widget.isEditingRow
                                ? 'Update Row (Enter)'
                                : 'Add Item (Enter)',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _allocNumBox({
    required Key key,
    required String label,
    required TextEditingController controller,
    required FocusNode focusNode,
    required double width,
    bool decimal = false,
    bool readOnly = false,
    required VoidCallback onAdvance,
    VoidCallback? onPrevious,
  }) {
    return SizedBox(
      width: width,
      child: Focus(
        skipTraversal: true,
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          final k = event.logicalKey;
          if (k == LogicalKeyboardKey.enter ||
              k == LogicalKeyboardKey.numpadEnter) {
            onAdvance();
            return KeyEventResult.handled;
          }
          if ((k == LogicalKeyboardKey.arrowLeft ||
                  k == LogicalKeyboardKey.arrowUp) &&
              onPrevious != null) {
            final sel = controller.selection;
            final atStartOrAll =
                controller.text.isEmpty ||
                (sel.isValid &&
                    ((sel.start == 0 && sel.end == controller.text.length) ||
                        (sel.baseOffset == 0 && sel.isCollapsed)));
            if (k == LogicalKeyboardKey.arrowUp || atStartOrAll) {
              onPrevious();
              return KeyEventResult.handled;
            }
          }
          if (k == LogicalKeyboardKey.arrowRight) {
            final sel = controller.selection;
            final atEndOrAll =
                controller.text.isEmpty ||
                (sel.isValid &&
                    ((sel.start == 0 && sel.end == controller.text.length) ||
                        sel.baseOffset == controller.text.length));
            if (atEndOrAll) {
              onAdvance();
              return KeyEventResult.handled;
            }
          }
          return KeyEventResult.ignored;
        },
        child: TextField(
          key: key,
          readOnly: readOnly,
          controller: controller,
          focusNode: focusNode,
          keyboardType: TextInputType.numberWithOptions(decimal: decimal),
          textAlign: TextAlign.right,
          onChanged: (_) => setState(() {
            _errorText = null;
            if (controller == _discCtrl) {
              _discManuallyEdited = true;
            } else if (controller == _csCtrl || controller == _utCtrl) {
              _syncAutoProductSchemeDisc();
            }
          }),
          onSubmitted: (_) => onAdvance(),
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
          decoration: InputDecoration(
            labelText: label,
            labelStyle: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
            ),
            isDense: true,
            filled: true,
            fillColor: focusNode.hasFocus
                ? const Color(0xFFF6CF7D)
                : Colors.white,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 9,
            ),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(4)),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(4),
              borderSide: const BorderSide(
                color: Color(0xFFB45309),
                width: 1.8,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
