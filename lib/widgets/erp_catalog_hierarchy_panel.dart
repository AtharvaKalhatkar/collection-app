import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/order_model.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/theme.dart';
import 'add_product_dialog.dart';
import 'clean_ui.dart';

/// Dedicated Catalog & Stock Hierarchy Explorer allowing Office Staff and Super
/// Admin to browse, add, rename/edit, and delete Companies -> Order Product
/// Groups / Products, and drag-and-drop products into salesman Order Booking
/// dropdown groups with full cloud sync (no Category/Subcategory filtering).
class ErpCatalogHierarchyPanel extends StatefulWidget {
  final ValueNotifier<String>? firmNotifier;

  const ErpCatalogHierarchyPanel({super.key, this.firmNotifier});

  @override
  State<ErpCatalogHierarchyPanel> createState() =>
      _ErpCatalogHierarchyPanelState();
}

class _GroupBucket {
  final String normKey;
  final String title;
  final List<CatalogProduct> skus;
  final bool isCustom;
  final bool isPendingEmpty;

  const _GroupBucket({
    required this.normKey,
    required this.title,
    required this.skus,
    this.isCustom = false,
    this.isPendingEmpty = false,
  });

  int get skuCount => skus.fold<int>(
        0,
        (sum, p) => sum + (p.hasMultiVariants ? p.variants.length : 1),
      );
}

class _DraggedCatalogItem {
  final CatalogProduct product;
  final ProductPackVariant? variant;
  final String? groupNormKey;

  const _DraggedCatalogItem({
    required this.product,
    this.variant,
    this.groupNormKey,
  });

  String get displayTitle =>
      variant != null ? product.tallyDisplayName(variant) : product.name;

  String? get effectiveGroupTitle =>
      OrderCatalogService.effectiveOrderGroupTitle(product);

  String? get resolvedGroupNormKey {
    if (groupNormKey != null && groupNormKey!.isNotEmpty) return groupNormKey;
    final t = effectiveGroupTitle?.trim();
    return (t == null || t.isEmpty) ? null : t.toUpperCase();
  }

  bool matchesProductOrVariant(CatalogProduct p, ProductPackVariant? v) {
    if (product.id != p.id) return false;
    if (variant == null && v == null) return true;
    return variant?.label == v?.label;
  }
}

class _GroupRowEntry {
  final CatalogProduct product;
  final ProductPackVariant? variant;
  final int rank;
  final bool isSingleMultiVariantProduct;

  const _GroupRowEntry({
    required this.product,
    this.variant,
    required this.rank,
    this.isSingleMultiVariantProduct = false,
  });
}

class _ErpCatalogHierarchyPanelState extends State<ErpCatalogHierarchyPanel> {
  String _firm = 'All';
  String? _selectedCompany;
  String? _selectedGroupKey;

  final TextEditingController _productSearchCtrl = TextEditingController();
  String _productQuery = '';

  // Tracks collapsed group normKeys; empty = groups expanded by default.
  final Set<String> _collapsedGroupKeys = {};
  bool _ungroupedCollapsed = false;
  bool _allCollapsedMode = false;

  // Newly created empty group names scoped by Firm|Company.
  final Map<String, List<String>> _pendingEmptyGroupsByScope = {};
  final ValueNotifier<_DraggedCatalogItem?> _draggingNotifier = ValueNotifier(
    null,
  );
  final ScrollController _groupsScrollCtrl = ScrollController();
  final ScrollController _productsScrollCtrl = ScrollController();
  Timer? _autoScrollTimer;
  ScrollController? _autoScrollController;
  double _autoScrollDelta = 0.0;

  bool get _isDesktopPointer =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.linux ||
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.macOS;

  String get _effectiveActiveFirm => widget.firmNotifier?.value ?? _firm;

  String? get _effectiveFirm =>
      _effectiveActiveFirm == 'All' ? null : _effectiveActiveFirm;

  String get _currentScopeKey =>
      '${_effectiveFirm ?? "All"}|${_selectedCompany ?? ""}';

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
    _stopAutoScroll();
    _groupsScrollCtrl.dispose();
    _productsScrollCtrl.dispose();
    _draggingNotifier.dispose();
    widget.firmNotifier?.removeListener(_onExternalFirmChanged);
    _productSearchCtrl.dispose();
    super.dispose();
  }

  void _stopAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
    _autoScrollController = null;
    _autoScrollDelta = 0.0;
  }

  void _handleDragPointerMove(
    ScrollController controller,
    BuildContext regionCtx,
    Offset globalPosition,
  ) {
    if (_draggingNotifier.value == null || !controller.hasClients) {
      _stopAutoScroll();
      return;
    }
    final ro = regionCtx.findRenderObject();
    if (ro is! RenderBox || !ro.hasSize) return;
    final local = ro.globalToLocal(globalPosition);
    if (local.dx < 0 ||
        local.dx > ro.size.width ||
        local.dy < 0 ||
        local.dy > ro.size.height) {
      if (_autoScrollController == controller) _stopAutoScroll();
      return;
    }
    const edgeThreshold = 52.0;
    double delta = 0.0;
    if (local.dy < edgeThreshold) {
      final ratio = (edgeThreshold - local.dy) / edgeThreshold;
      delta = -6.0 - (14.0 * ratio);
    } else if (local.dy > ro.size.height - edgeThreshold) {
      final ratio =
          (local.dy - (ro.size.height - edgeThreshold)) / edgeThreshold;
      delta = 6.0 + (14.0 * ratio);
    }
    if (delta == 0.0) {
      if (_autoScrollController == controller) _stopAutoScroll();
      return;
    }
    _autoScrollController = controller;
    _autoScrollDelta = delta;
    _autoScrollTimer ??= Timer.periodic(const Duration(milliseconds: 20), (_) {
      final ctrl = _autoScrollController;
      if (!mounted ||
          ctrl == null ||
          !ctrl.hasClients ||
          _draggingNotifier.value == null) {
        _stopAutoScroll();
        return;
      }
      final max = ctrl.position.maxScrollExtent;
      final next = (ctrl.offset + _autoScrollDelta).clamp(0.0, max);
      if ((next - ctrl.offset).abs() >= 0.5) {
        ctrl.jumpTo(next);
      }
    });
  }

  void _onExternalFirmChanged() {
    if (!mounted) return;
    setState(() {
      _selectedCompany = null;
      _selectedGroupKey = null;
      _collapsedGroupKeys.clear();
      _allCollapsedMode = false;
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
        title: Text(
          title,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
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
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.balanceDueColor,
            ),
            onPressed: () => Navigator.pop(dlgCtx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  void _addPendingEmptyGroup(String groupName) {
    final trimmed = groupName.trim();
    if (trimmed.isEmpty) return;
    final scope = _currentScopeKey;
    final list = _pendingEmptyGroupsByScope.putIfAbsent(scope, () => []);
    if (!list.any((g) => g.toLowerCase() == trimmed.toLowerCase())) {
      list.insert(0, trimmed);
    }
    _collapsedGroupKeys.remove(trimmed.toUpperCase());
  }

  void _removePendingEmptyGroup(String groupName) {
    final norm = groupName.trim().toUpperCase();
    _pendingEmptyGroupsByScope[_currentScopeKey]?.removeWhere(
      (g) => g.trim().toUpperCase() == norm,
    );
  }

  bool _hasExplicitCustomGroup(OrderProductGroup g) => g.skus.any((p) {
        final og = p.orderGroup?.trim() ?? '';
        return og.isNotEmpty &&
            og != OrderCatalogService.ungroupedOrderGroupMarker;
      });

  ({List<_GroupBucket> groups, List<CatalogProduct> ungrouped})
      _buildGroupViewData(
        List<CatalogProduct> products, {
        bool ignoreSearch = false,
      }) {
    final q = ignoreSearch ? '' : _productQuery.trim().toLowerCase();
    final filtered = q.isEmpty
        ? products
        : products.where((p) {
            final grp = OrderCatalogService.effectiveOrderGroupTitle(p) ?? '';
            if (grp.toLowerCase().contains(q)) return true;
            final corpus = OrderCatalogService.buildSearchCorpus(p);
            final tokens = OrderCatalogService.tokenizeProductQuery(q);
            return tokens.isNotEmpty &&
                tokens.every(
                  (t) => OrderCatalogService.tokenMatchesCorpus(corpus, t),
                );
          }).toList();

    final orderGroups = OrderCatalogService.groupProductsForOrderBooking(
      filtered,
    );
    final groups = <_GroupBucket>[];
    final ungrouped = <CatalogProduct>[];
    final seenNormKeys = <String>{};

    for (final og in orderGroups) {
      final isExplicitCustom = _hasExplicitCustomGroup(og);
      final hasMultiPackProduct = og.skus.any((p) => p.hasMultiVariants);
      final isExplicitUngrouped =
          og.skus.length == 1 &&
          (og.skus.first.orderGroup ?? '').trim() ==
              OrderCatalogService.ungroupedOrderGroupMarker;
      if (!isExplicitUngrouped &&
          (og.skus.length > 1 || isExplicitCustom || hasMultiPackProduct)) {
        final normKey = og.title.trim().toUpperCase();
        seenNormKeys.add(normKey);
        groups.add(
          _GroupBucket(
            normKey: normKey,
            title: og.title,
            skus: og.skus,
            isCustom: isExplicitCustom,
          ),
        );
      } else {
        ungrouped.addAll(og.skus);
      }
    }

    // Remove pending empty groups that are now populated, prepend still-empty ones.
    final pending = _pendingEmptyGroupsByScope[_currentScopeKey];
    if (pending != null) {
      pending.removeWhere((g) => seenNormKeys.contains(g.trim().toUpperCase()));
      for (final emptyName in pending.reversed) {
        if (q.isNotEmpty && !emptyName.toLowerCase().contains(q)) continue;
        groups.insert(
          0,
          _GroupBucket(
            normKey: emptyName.trim().toUpperCase(),
            title: emptyName,
            skus: const [],
            isCustom: true,
            isPendingEmpty: true,
          ),
        );
      }
    }

    return (groups: groups, ungrouped: ungrouped);
  }

  CatalogProduct _buildDetachedStandalone({
    required CatalogProduct parent,
    required ProductPackVariant variant,
    required String orderGroup,
    required int seedIndex,
  }) {
    final resolved = parent.resolveVariant(variant);
    final skuTitle = parent.tallyDisplayName(variant);
    return CatalogProduct(
      id:
          '${parent.id}__v_${DateTime.now().microsecondsSinceEpoch}_$seedIndex',
      name: skuTitle,
      category: parent.category,
      subcategory: parent.subcategory,
      company: parent.company,
      firm: parent.firm,
      packing: variant.label.isNotEmpty ? variant.label : parent.defaultUnit,
      rate: resolved.rate,
      purchaseRate: resolved.purchaseRate,
      mrp: resolved.mrp,
      gstPercent: resolved.gstPercent,
      hsnCode: resolved.hsnCode,
      defaultUnit: parent.defaultUnit,
      code: parent.code,
      unitsPerCase: resolved.unitsPerCase,
      pcsPerPatti: resolved.pcsPerPatti,
      pattiPerOuter: resolved.pattiPerOuter,
      pcsPerOuter: resolved.pcsPerOuter,
      pcsPerJar: resolved.pcsPerJar,
      weightKg: parent.weightKg,
      photoUrl: parent.photoUrl,
      photoBase64: parent.photoBase64,
      availability: resolved.stock > 0 ? 'In Stock' : 'Out of Stock',
      stock: resolved.stock,
      scheme: resolved.scheme,
      freeProductId: resolved.freeProductId,
      freeVariantLabel: resolved.freeVariantLabel,
      freeProductName: resolved.freeProductName,
      margin: resolved.margin,
      variants: const <ProductPackVariant>[],
      alternateUnit: parent.alternateUnit,
      gstApplicable: parent.gstApplicable,
      hsnSource: parent.hsnSource,
      hsnDescription: parent.hsnDescription,
      gstRateSource: parent.gstRateSource,
      taxabilityType: parent.taxabilityType,
      typeOfSupply: parent.typeOfSupply,
      reportingUom: parent.reportingUom,
      rateOfDuty: parent.rateOfDuty,
      maintainInBatches: false,
      orderGroup: orderGroup,
    );
  }

  Future<List<CatalogProduct>> _assignDraggedItemsToGroup(
    CollectionProvider provider,
    List<_DraggedCatalogItem> entries,
    String? targetGroupName, {
    bool showFeedback = true,
  }) async {
    if (entries.isEmpty) return const [];
    final cleanTarget = targetGroupName?.trim();
    final effectiveGroup =
        (cleanTarget == null || cleanTarget.isEmpty)
        ? OrderCatalogService.ungroupedOrderGroupMarker
        : cleanTarget;

    final wholeProducts = <CatalogProduct>[];
    final movedIds = <String>[];
    var seed = 0;
    for (final entry in entries) {
      if (entry.product.hasMultiVariants && entry.variant != null) {
        final standalone = _buildDetachedStandalone(
          parent: entry.product,
          variant: entry.variant!,
          orderGroup: effectiveGroup,
          seedIndex: seed++,
        );
        movedIds.add(standalone.id);
        await provider.detachVariantAsStandalone(
          parent: entry.product,
          oldVariant: entry.variant!,
          standaloneProduct: standalone,
        );
      } else {
        wholeProducts.add(entry.product);
        movedIds.add(entry.product.id);
      }
    }

    if (wholeProducts.isNotEmpty) {
      await provider.assignProductsToOrderGroup(
        products: wholeProducts,
        targetGroupName: cleanTarget,
      );
    }

    if (cleanTarget != null && cleanTarget.isNotEmpty) {
      setState(() {
        _removePendingEmptyGroup(cleanTarget);
        _collapsedGroupKeys.remove(cleanTarget.toUpperCase());
      });
    } else {
      setState(() {
        _ungroupedCollapsed = false;
      });
    }
    if (mounted && showFeedback) {
      final label = entries.length == 1
          ? '"${entries.first.displayTitle}"'
          : '${entries.length} item(s)';
      final msg = (cleanTarget == null || cleanTarget.isEmpty)
          ? 'Moved $label to Individual / Ungrouped.'
          : 'Moved $label into group "$cleanTarget".';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          duration: const Duration(seconds: 2),
        ),
      );
    }
    return [
      for (final id in movedIds)
        if (OrderCatalogService.findProductById(id) != null)
          OrderCatalogService.findProductById(id)!,
    ];
  }

  Future<void> _moveProductToGroup(
    CollectionProvider provider,
    _DraggedCatalogItem entry,
    String? targetGroupName, {
    _GroupBucket? targetGroup,
    _GroupRowEntry? insertAtTarget,
  }) async {
    final moved = await _assignDraggedItemsToGroup(
      provider,
      [entry],
      targetGroupName,
    );
    if (moved.isEmpty) return;
    if (targetGroup != null &&
        insertAtTarget != null &&
        targetGroup.skus.any((s) => s.sortOrder != null) &&
        targetGroupName != null &&
        targetGroupName.trim().isNotEmpty) {
      final latestMoved = moved.first;
      final list = List<CatalogProduct>.from(
        targetGroup.skus.where((s) => s.id != latestMoved.id),
      );
      final targetIdx = list.indexWhere((s) => s.id == insertAtTarget.product.id);
      if (targetIdx != -1) {
        list.insert(targetIdx, latestMoved);
        await provider.reorderOrderGroupProducts(orderedProducts: list);
      }
    }
  }

  List<_GroupRowEntry> _buildEntriesForGroup(_GroupBucket group) {
    final entries = <_GroupRowEntry>[];
    final singleMultiVar =
        group.skus.length == 1 && group.skus.first.hasMultiVariants;
    var rank = 1;
    for (final p in group.skus) {
      if (p.hasVariants && p.variants.length > 1) {
        final sorted = ProductPackVariant.sortMrpWise(p.variants);
        for (final v in sorted) {
          entries.add(
            _GroupRowEntry(
              product: p,
              variant: v,
              rank: rank++,
              isSingleMultiVariantProduct: singleMultiVar,
            ),
          );
        }
      } else {
        entries.add(
          _GroupRowEntry(
            product: p,
            rank: rank++,
            isSingleMultiVariantProduct: false,
          ),
        );
      }
    }
    return entries;
  }

  Future<void> _reorderWithinGroup(
    CollectionProvider provider,
    _GroupBucket group,
    _DraggedCatalogItem dragged,
    _GroupRowEntry targetEntry,
  ) async {
    if (dragged.matchesProductOrVariant(
      targetEntry.product,
      targetEntry.variant,
    )) {
      return;
    }

    // Case 1: Reordering pack variants inside a single multi-variant product.
    if (dragged.product.id == targetEntry.product.id &&
        dragged.variant != null &&
        targetEntry.variant != null) {
      final p =
          OrderCatalogService.findProductById(dragged.product.id) ??
          dragged.product;
      final sorted = List<ProductPackVariant>.from(
        ProductPackVariant.sortMrpWise(p.variants),
      );
      final fromIdx = sorted.indexWhere(
        (v) => v.label.trim().toLowerCase() == dragged.variant!.label.trim().toLowerCase(),
      );
      final toIdx = sorted.indexWhere(
        (v) =>
            v.label.trim().toLowerCase() ==
            targetEntry.variant!.label.trim().toLowerCase(),
      );
      if (fromIdx == -1 || toIdx == -1 || fromIdx == toIdx) return;
      final moved = sorted.removeAt(fromIdx);
      sorted.insert(toIdx, moved);
      await provider.reorderMultiVariantProductVariants(
        product: p,
        orderedVariants: sorted,
      );
      return;
    }

    // Case 2: Reordering SKUs across products within the group.
    if (dragged.product.id != targetEntry.product.id) {
      final skus = List<CatalogProduct>.from(group.skus);
      final fromIdx = skus.indexWhere((s) => s.id == dragged.product.id);
      final toIdx = skus.indexWhere((s) => s.id == targetEntry.product.id);
      if (fromIdx == -1 || toIdx == -1 || fromIdx == toIdx) return;
      final moved = skus.removeAt(fromIdx);
      skus.insert(toIdx, moved);
      await provider.reorderOrderGroupProducts(orderedProducts: skus);
    }
  }

  Future<void> _setExactRankInGroup(
    CollectionProvider provider,
    _GroupBucket group,
    List<_GroupRowEntry> entries,
    _GroupRowEntry entry,
    int targetRankOneBased,
  ) async {
    if (entries.length <= 1) return;
    final clampedRank = targetRankOneBased.clamp(1, entries.length);
    if (entry.isSingleMultiVariantProduct && entry.variant != null) {
      final p =
          OrderCatalogService.findProductById(entry.product.id) ??
          entry.product;
      final sorted = List<ProductPackVariant>.from(
        ProductPackVariant.sortMrpWise(p.variants),
      );
      final fromIdx = sorted.indexWhere(
        (v) => v.label.trim().toLowerCase() == entry.variant!.label.trim().toLowerCase(),
      );
      final toIdx = clampedRank - 1;
      if (fromIdx == -1 || fromIdx == toIdx) return;
      final moved = sorted.removeAt(fromIdx);
      sorted.insert(toIdx, moved);
      await provider.reorderMultiVariantProductVariants(
        product: p,
        orderedVariants: sorted,
      );
      return;
    }

    final skus = List<CatalogProduct>.from(group.skus);
    final fromIdx = skus.indexWhere((s) => s.id == entry.product.id);
    if (fromIdx == -1) return;
    final targetEntry = entries[clampedRank - 1];
    final toIdx = skus
        .indexWhere((s) => s.id == targetEntry.product.id)
        .clamp(0, skus.length - 1);
    if (fromIdx == toIdx) return;
    final moved = skus.removeAt(fromIdx);
    skus.insert(toIdx, moved);
    await provider.reorderOrderGroupProducts(orderedProducts: skus);
  }

  Future<void> _openSetRankDialog(
    CollectionProvider provider,
    _GroupBucket group,
    List<_GroupRowEntry> entries,
    _GroupRowEntry entry,
  ) async {
    if (entries.length <= 1) return;
    final ctrl = TextEditingController(text: '${entry.rank}');
    final itemTitle = entry.variant != null
        ? entry.product.tallyDisplayName(entry.variant)
        : entry.product.name;

    final chosen = await showDialog<int>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: Text(
          'Set Rank in "${group.title}"',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
        content: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                itemTitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF1E3A8A),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: ctrl,
                autofocus: true,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Rank (1 to ${entries.length})',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onSubmitted: (v) {
                  final n = int.tryParse(v.trim());
                  if (n != null) Navigator.pop(dlgCtx, n);
                },
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    onPressed: entry.rank <= 1
                        ? null
                        : () => Navigator.pop(dlgCtx, 1),
                    icon: const Icon(Icons.vertical_align_top, size: 15),
                    label: const Text('Top (#1)'),
                  ),
                  OutlinedButton.icon(
                    onPressed: entry.rank <= 1
                        ? null
                        : () => Navigator.pop(dlgCtx, entry.rank - 1),
                    icon: const Icon(Icons.arrow_upward, size: 15),
                    label: const Text('Up'),
                  ),
                  OutlinedButton.icon(
                    onPressed: entry.rank >= entries.length
                        ? null
                        : () => Navigator.pop(dlgCtx, entry.rank + 1),
                    icon: const Icon(Icons.arrow_downward, size: 15),
                    label: const Text('Down'),
                  ),
                  OutlinedButton.icon(
                    onPressed: entry.rank >= entries.length
                        ? null
                        : () => Navigator.pop(dlgCtx, entries.length),
                    icon: const Icon(Icons.vertical_align_bottom, size: 15),
                    label: Text('Bottom (#${entries.length})'),
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final n = int.tryParse(ctrl.text.trim());
              if (n != null) Navigator.pop(dlgCtx, n);
            },
            child: const Text('Apply Rank'),
          ),
        ],
      ),
    );
    if (chosen != null) {
      await _setExactRankInGroup(provider, group, entries, entry, chosen);
    }
  }

  Future<void> _createNewGroupWithProducts(
    CollectionProvider provider,
    List<_DraggedCatalogItem> items, {
    String suggestedName = '',
  }) async {
    if (items.isEmpty) return;
    final name = await _promptTextDialog(
      title: 'Create Product Dropdown Group',
      label: 'Group Name (e.g. HARPIC PWR ORIGINAL)',
      initialValue: suggestedName,
      confirmLabel: 'Create Group',
    );
    if (name == null || name.trim().isEmpty) return;
    await _assignDraggedItemsToGroup(
      provider,
      items,
      name.trim(),
      showFeedback: false,
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Added ${items.length} item(s) to group "${name.trim()}".',
          ),
        ),
      );
    }
  }

  Future<void> _renameGroup(
    CollectionProvider provider,
    _GroupBucket group,
  ) async {
    final nextName = await _promptTextDialog(
      title: 'Rename Group',
      label: 'Group Name',
      initialValue: group.title,
      confirmLabel: 'Rename',
    );
    if (nextName == null ||
        nextName.trim().isEmpty ||
        nextName.trim() == group.title.trim()) {
      return;
    }
    final cleanNext = nextName.trim();
    if (group.isPendingEmpty) {
      setState(() {
        _removePendingEmptyGroup(group.title);
        _addPendingEmptyGroup(cleanNext);
        if (_selectedGroupKey == group.normKey) {
          _selectedGroupKey = cleanNext.toUpperCase();
        }
      });
      return;
    }
    await provider.assignProductsToOrderGroup(
      products: group.skus,
      targetGroupName: cleanNext,
    );
    setState(() {
      _collapsedGroupKeys.remove(group.normKey);
      _collapsedGroupKeys.remove(cleanNext.toUpperCase());
      if (_selectedGroupKey == group.normKey) {
        _selectedGroupKey = cleanNext.toUpperCase();
      }
    });
  }

  Future<void> _dissolveGroup(
    CollectionProvider provider,
    _GroupBucket group,
  ) async {
    if (group.isPendingEmpty) {
      setState(() {
        _removePendingEmptyGroup(group.title);
        if (_selectedGroupKey == group.normKey) _selectedGroupKey = null;
      });
      return;
    }
    await provider.assignProductsToOrderGroup(
      products: group.skus,
      targetGroupName: null,
    );
    setState(() {
      if (_selectedGroupKey == group.normKey) _selectedGroupKey = null;
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Ungrouped ${group.skus.length} item(s) from "${group.title}".',
          ),
        ),
      );
    }
  }

  Future<void> _openMoveProductDialog(
    CollectionProvider provider,
    _DraggedCatalogItem entry,
    List<_GroupBucket> groups,
  ) async {
    final currentGroup = entry.effectiveGroupTitle ?? '';
    final choice = await showDialog<String>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: Text(
          'Move "${entry.displayTitle}"',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
        content: SizedBox(
          width: 380,
          height: 320,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                dense: true,
                leading: const Icon(Icons.add_box_outlined, color: AppTheme.primary),
                title: const Text(
                  '+ Create New Group...',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                onTap: () => Navigator.pop(dlgCtx, '__CREATE_NEW__'),
              ),
              if (currentGroup.isNotEmpty)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.link_off_rounded, color: Colors.deepOrange),
                  title: const Text(
                    'Ungroup (Standalone Product)',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  onTap: () => Navigator.pop(dlgCtx, '__UNGROUP__'),
                ),
              const Divider(height: 8),
              Expanded(
                child: groups.isEmpty
                    ? const Center(
                        child: Text(
                          'No groups yet. Tap "+ Create New Group..." above.',
                          style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                        ),
                      )
                    : ListView.builder(
                        itemCount: groups.length,
                        itemBuilder: (_, i) {
                          final g = groups[i];
                          final isHere =
                              g.normKey == currentGroup.trim().toUpperCase();
                          return ListTile(
                            dense: true,
                            selected: isHere,
                            leading: Icon(
                              Icons.layers_rounded,
                              size: 18,
                              color: isHere ? AppTheme.primary : Colors.blueGrey,
                            ),
                            title: Text(
                              g.title,
                              style: TextStyle(
                                fontWeight: isHere
                                    ? FontWeight.w800
                                    : FontWeight.w600,
                                fontSize: 12.5,
                              ),
                            ),
                            trailing: Text(
                              '${g.skuCount} SKUs',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFF64748B),
                              ),
                            ),
                            onTap: isHere
                                ? null
                                : () => Navigator.pop(dlgCtx, g.title),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (choice == null) return;
    if (choice == '__CREATE_NEW__') {
      await _createNewGroupWithProducts(
        provider,
        [entry],
        suggestedName:
            OrderCatalogService.manasFamilyKeyFor(entry.product),
      );
      return;
    }
    if (choice == '__UNGROUP__') {
      await _moveProductToGroup(provider, entry, null);
      return;
    }
    await _moveProductToGroup(provider, entry, choice);
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final companies = OrderCatalogService.getCompanies(_effectiveFirm);
    if (_selectedCompany == null || !companies.contains(_selectedCompany)) {
      _selectedCompany = companies.isNotEmpty ? companies.first : null;
      _selectedGroupKey = null;
    }

    final products = (_selectedCompany == null)
        ? const <CatalogProduct>[]
        : OrderCatalogService.getProducts(
            firm: _effectiveFirm,
            company: _selectedCompany,
          );
    final sidebarGroupData = _buildGroupViewData(products, ignoreSearch: true);
    final allCompanyGroups = sidebarGroupData.groups;
    if (_selectedGroupKey != null &&
        !allCompanyGroups.any((g) => g.normKey == _selectedGroupKey)) {
      _selectedGroupKey = null;
    }

    final groupedData = _buildGroupViewData(products);
    final groups = _selectedGroupKey == null
        ? groupedData.groups
        : groupedData.groups
              .where((g) => g.normKey == _selectedGroupKey)
              .toList();
    final ungrouped = _selectedGroupKey == null
        ? groupedData.ungrouped
        : const <CatalogProduct>[];
    final displayedProductCount = _selectedGroupKey == null
        ? products.fold<int>(
            0,
            (s, p) => s + (p.hasMultiVariants ? p.variants.length : 1),
          )
        : groups.fold<int>(0, (s, g) => s + g.skuCount);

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
              const Icon(
                Icons.account_tree_outlined,
                size: 17,
                color: AppTheme.primary,
              ),
              const Text(
                'Company -> Order Product Groups (Rename & Drag-and-Drop)',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
              ),
              if (widget.firmNotifier == null) ...[
                const SizedBox(width: 8),
                ...[
                  'All',
                  OrderCatalogService.purva,
                  OrderCatalogService.manas,
                ].map(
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
                      _selectedGroupKey = null;
                      _collapsedGroupKeys.clear();
                      _allCollapsedMode = false;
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
              final companiesColumn = _TaxonomyColumn(
                title: '1. Companies (${companies.length})',
                addKey: const ValueKey('hierarchy_add_company_btn'),
                addLabel: '+ Company',
                items: companies,
                selected: _selectedCompany,
                onSelect: (val) => setState(() {
                  _selectedCompany = val;
                  _selectedGroupKey = null;
                  _collapsedGroupKeys.clear();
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
                    setState(() {
                      _selectedCompany = name;
                      _selectedGroupKey = null;
                    });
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
                    setState(() {
                      _selectedCompany = null;
                      _selectedGroupKey = null;
                    });
                  }
                },
              );

              final totalSkuCount = products.fold<int>(
                0,
                (s, p) => s + (p.hasMultiVariants ? p.variants.length : 1),
              );

              final groupsSidebar = _buildGroupsSidebarColumn(
                provider: provider,
                groups: allCompanyGroups,
                totalProducts: totalSkuCount,
              );

              final productsPane = _buildGroupedProductsPane(
                provider: provider,
                totalProducts: displayedProductCount,
                groups: groups,
                ungrouped: ungrouped,
                allGroups: allCompanyGroups,
              );

              if (isWide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 2, child: companiesColumn),
                    const SizedBox(width: 8),
                    Expanded(flex: 3, child: groupsSidebar),
                    const SizedBox(width: 8),
                    Expanded(flex: 5, child: productsPane),
                  ],
                );
              }

              return ListView(
                children: [
                  SizedBox(height: 200, child: companiesColumn),
                  const SizedBox(height: 8),
                  SizedBox(height: 220, child: groupsSidebar),
                  const SizedBox(height: 8),
                  SizedBox(height: 460, child: productsPane),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildGroupsSidebarColumn({
    required CollectionProvider provider,
    required List<_GroupBucket> groups,
    required int totalProducts,
  }) {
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
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(11)),
              border: Border(bottom: BorderSide(color: AppTheme.border)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '2. Groups (${groups.length})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 12.5,
                    ),
                  ),
                ),
                TextButton(
                  key: const ValueKey('hierarchy_sidebar_add_group_btn'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: _selectedCompany == null
                      ? null
                      : () async {
                          final name = await _promptTextDialog(
                            title: 'Add Product Dropdown Group',
                            label: 'Group Name (e.g. HARPIC ORIGINAL)',
                            confirmLabel: 'Create Group',
                          );
                          if (name != null) {
                            setState(() {
                              _addPendingEmptyGroup(name);
                              _selectedGroupKey = name.trim().toUpperCase();
                            });
                          }
                        },
                  child: const Text(
                    '+ Group',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Builder(
              builder: (sidebarCtx) => Listener(
                onPointerMove: (e) => _handleDragPointerMove(
                  _groupsScrollCtrl,
                  sidebarCtx,
                  e.position,
                ),
                onPointerUp: (_) => _stopAutoScroll(),
                onPointerCancel: (_) => _stopAutoScroll(),
                child: ListView(
                  controller: _groupsScrollCtrl,
                  cacheExtent: 3000,
                  padding: const EdgeInsets.all(6),
                  children: [
                    InkWell(
                      key: const ValueKey('hierarchy_group_filter_all'),
                      onTap: () => setState(() => _selectedGroupKey = null),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 4),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: _selectedGroupKey == null
                              ? AppTheme.primary.withValues(alpha: 0.1)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: _selectedGroupKey == null
                                ? AppTheme.primary
                                : AppTheme.border,
                            width: _selectedGroupKey == null ? 1.4 : 0.8,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.all_inclusive_rounded,
                              size: 14,
                              color: _selectedGroupKey == null
                                  ? AppTheme.primary
                                  : const Color(0xFF64748B),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'All Groups ($totalProducts)',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: _selectedGroupKey == null
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                  color: const Color(0xFF0F172A),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (groups.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(14),
                        child: Text(
                          'No dropdown groups yet for this company.\nClick "+ Group" or drag a product to create one.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ),
                    for (final g in groups)
                      DragTarget<_DraggedCatalogItem>(
                        key: ValueKey(
                          'hierarchy_sidebar_group_drop_${g.normKey}',
                        ),
                        onWillAcceptWithDetails: (details) =>
                            details.data.resolvedGroupNormKey != g.normKey,
                        onAcceptWithDetails: (details) =>
                            _moveProductToGroup(provider, details.data, g.title),
                        builder: (_, candidateData, _) {
                      final isHovered = candidateData.isNotEmpty;
                      final isSelected = _selectedGroupKey == g.normKey;
                      return InkWell(
                        key: ValueKey('hierarchy_sidebar_group_${g.normKey}'),
                        onTap: () => setState(() {
                          _selectedGroupKey = isSelected ? null : g.normKey;
                          _collapsedGroupKeys.remove(g.normKey);
                        }),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 4),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: isHovered
                                ? const Color(0xFFDBEAFE)
                                : (isSelected
                                      ? AppTheme.primary.withValues(alpha: 0.1)
                                      : Colors.transparent),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isHovered || isSelected
                                  ? AppTheme.primary
                                  : AppTheme.border,
                              width: isHovered || isSelected ? 1.4 : 0.8,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                isHovered
                                    ? Icons.move_to_inbox_rounded
                                    : Icons.layers_outlined,
                                size: 14,
                                color: isHovered
                                    ? const Color(0xFF1D4ED8)
                                    : AppTheme.primary,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  isHovered
                                      ? 'Drop -> ${g.title}'
                                      : g.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.8,
                                    fontWeight: isHovered || isSelected
                                        ? FontWeight.w800
                                        : FontWeight.w600,
                                    color: isHovered
                                        ? const Color(0xFF1D4ED8)
                                        : const Color(0xFF0F172A),
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEFF6FF),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '${g.skuCount}',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF1D4ED8),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 2),
                              Tooltip(
                                message: 'Rename Group',
                                child: InkWell(
                                  key: ValueKey(
                                    'hierarchy_sidebar_rename_group_${g.normKey}',
                                  ),
                                  onTap: () => _renameGroup(provider, g),
                                  borderRadius: BorderRadius.circular(4),
                                  child: const Padding(
                                    padding: EdgeInsets.all(3),
                                    child: Icon(
                                      Icons.edit_outlined,
                                      size: 14,
                                      color: Color(0xFF334155),
                                    ),
                                  ),
                                ),
                              ),
                              Tooltip(
                                message: 'Ungroup items (keeps products)',
                                child: InkWell(
                                  onTap: () => _dissolveGroup(provider, g),
                                  borderRadius: BorderRadius.circular(4),
                                  child: const Padding(
                                    padding: EdgeInsets.all(3),
                                    child: Icon(
                                      Icons.link_off_rounded,
                                      size: 14,
                                      color: AppTheme.balanceDueColor,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    ),
  );
  }

  Widget _buildGroupedProductsPane({
    required CollectionProvider provider,
    required int totalProducts,
    required List<_GroupBucket> groups,
    required List<CatalogProduct> ungrouped,
    required List<_GroupBucket> allGroups,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Pane Header + Actions
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(11)),
              border: Border(bottom: BorderSide(color: AppTheme.border)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '3. Products ($totalProducts)  •  ${groups.length} Groups',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 12.5,
                    ),
                  ),
                ),
                if (groups.isNotEmpty)
                  Tooltip(
                    message: _allCollapsedMode
                        ? 'Expand All Groups'
                        : 'Collapse All Groups (Easier Drag & Drop)',
                    child: TextButton.icon(
                      key: const ValueKey('hierarchy_toggle_collapse_all_btn'),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                      ),
                      icon: Icon(
                        _allCollapsedMode
                            ? Icons.unfold_more_rounded
                            : Icons.unfold_less_rounded,
                        size: 16,
                      ),
                      label: Text(
                        _allCollapsedMode ? 'Expand' : 'Collapse',
                        style: const TextStyle(fontSize: 11),
                      ),
                      onPressed: () {
                        setState(() {
                          _allCollapsedMode = !_allCollapsedMode;
                          if (_allCollapsedMode) {
                            _collapsedGroupKeys.addAll(
                              groups.map((g) => g.normKey),
                            );
                          } else {
                            _collapsedGroupKeys.clear();
                          }
                        });
                      },
                    ),
                  ),
                const SizedBox(width: 4),
                OutlinedButton.icon(
                  key: const ValueKey('hierarchy_add_group_btn'),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                  ),
                  icon: const Icon(Icons.create_new_folder_outlined, size: 14),
                  label: const Text('+ Group', style: TextStyle(fontSize: 11)),
                  onPressed: _selectedCompany == null
                      ? null
                      : () async {
                          final name = await _promptTextDialog(
                            title: 'Add Product Dropdown Group',
                            label: 'Group Name (e.g. HARPIC ORIGINAL)',
                            confirmLabel: 'Create Group',
                          );
                          if (name != null) {
                            setState(() => _addPendingEmptyGroup(name));
                          }
                        },
                ),
                const SizedBox(width: 6),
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
                        initialFirm:
                            _effectiveFirm ?? OrderCatalogService.purva,
                        initialCompany: _selectedCompany,
                        enableSchemeAndStock: true,
                      ),
                    );
                    if (mounted) setState(() {});
                  },
                ),
              ],
            ),
          ),

          // Fixed-Height Search & Drag-to-New-Group Bar (no layout jump on drag!)
          Container(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
            decoration: const BoxDecoration(
              color: Color(0xFFFAFAFC),
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 32,
                    child: TextField(
                      key: const ValueKey('hierarchy_product_search'),
                      controller: _productSearchCtrl,
                      onChanged: (v) => setState(() {
                        _productQuery = v;
                        if (v.trim().isNotEmpty) {
                          _collapsedGroupKeys.clear();
                          _allCollapsedMode = false;
                        }
                      }),
                      style: const TextStyle(fontSize: 12),
                      decoration: InputDecoration(
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        prefixIcon: const Icon(Icons.search, size: 16),
                        prefixIconConstraints: const BoxConstraints(
                          minWidth: 30,
                          minHeight: 30,
                        ),
                        suffixIcon: _productQuery.isEmpty
                            ? null
                            : IconButton(
                                padding: EdgeInsets.zero,
                                icon: const Icon(Icons.close, size: 15),
                                onPressed: () => setState(() {
                                  _productSearchCtrl.clear();
                                  _productQuery = '';
                                }),
                              ),
                        hintText: 'Filter group or product name (e.g. hrp)...',
                        hintStyle: const TextStyle(fontSize: 11.5),
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(7),
                          borderSide: const BorderSide(
                            color: Color(0xFFCBD5E1),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                DragTarget<_DraggedCatalogItem>(
                  key: const ValueKey('hierarchy_drop_new_group_zone'),
                  onWillAcceptWithDetails: (_) => true,
                  onAcceptWithDetails: (d) => _createNewGroupWithProducts(
                    provider,
                    [d.data],
                    suggestedName: OrderCatalogService.manasFamilyKeyFor(
                      d.data.product,
                    ),
                  ),
                  builder: (_, candidateData, _) {
                    final hovered = candidateData.isNotEmpty;
                    return ValueListenableBuilder<_DraggedCatalogItem?>(
                      valueListenable: _draggingNotifier,
                      builder: (_, activeDrag, _) {
                        final dragging = activeDrag != null;
                        return AnimatedContainer(
                          duration: const Duration(milliseconds: 120),
                          height: 32,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: hovered
                                ? const Color(0xFFDBEAFE)
                                : (dragging
                                      ? const Color(0xFFEFF6FF)
                                      : Colors.white),
                            borderRadius: BorderRadius.circular(7),
                            border: Border.all(
                              color: hovered
                                  ? AppTheme.primary
                                  : (dragging
                                        ? const Color(0xFF60A5FA)
                                        : const Color(0xFFCBD5E1)),
                              width: hovered ? 1.8 : 1.0,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.add_circle_outline_rounded,
                                size: 15,
                                color: hovered || dragging
                                    ? AppTheme.primary
                                    : const Color(0xFF64748B),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                hovered
                                    ? 'Drop to New Group!'
                                    : 'Drop here -> New Group',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: hovered || dragging
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                  color: hovered || dragging
                                      ? AppTheme.primary
                                      : const Color(0xFF475569),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                ),
              ],
            ),
          ),

          // Group-Wise Body + Ungrouped Drop Zone
          Expanded(
            child: (groups.isEmpty && ungrouped.isEmpty)
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        _productQuery.trim().isNotEmpty
                            ? 'No groups or products matched "${_productQuery.trim()}".'
                            : 'No products under ${_selectedCompany ?? "-"}.\nClick + Product to add.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Color(0xFF64748B),
                          fontSize: 12,
                        ),
                      ),
                    ),
                  )
                : Builder(
                    builder: (listRegionCtx) {
                      final showUngrouped = _selectedGroupKey == null;
                      final totalSections =
                          groups.length + (showUngrouped ? 1 : 0);
                      return Listener(
                        onPointerMove: (e) => _handleDragPointerMove(
                          _productsScrollCtrl,
                          listRegionCtx,
                          e.position,
                        ),
                        onPointerUp: (_) => _stopAutoScroll(),
                        onPointerCancel: (_) => _stopAutoScroll(),
                        child: ListView.builder(
                          key: const ValueKey('hierarchy_products_listview'),
                          controller: _productsScrollCtrl,
                          cacheExtent: 3000,
                          padding: const EdgeInsets.all(8),
                          itemCount: totalSections,
                          itemBuilder: (_, idx) {
                            if (idx < groups.length) {
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: _buildGroupDropCard(
                                  provider: provider,
                                  group: groups[idx],
                                  allGroups: allGroups,
                                ),
                              );
                            }
                            return _buildUngroupedDropSection(
                              provider: provider,
                              ungrouped: ungrouped,
                              allGroups: allGroups,
                            );
                          },
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildGroupDropCard({
    required CollectionProvider provider,
    required _GroupBucket group,
    required List<_GroupBucket> allGroups,
  }) {
    final isCollapsed = _collapsedGroupKeys.contains(group.normKey);
    final groupEntries = _buildEntriesForGroup(group);

    return DragTarget<_DraggedCatalogItem>(
      key: ValueKey('hierarchy_group_drop_${group.normKey}'),
      onWillAcceptWithDetails: (details) =>
          details.data.resolvedGroupNormKey != group.normKey,
      onAcceptWithDetails: (details) =>
          _moveProductToGroup(provider, details.data, group.title),
      builder: (ctx, candidateData, _) {
        final isHovered = candidateData.isNotEmpty;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            color: isHovered ? const Color(0xFFEFF6FF) : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isHovered
                  ? AppTheme.primary
                  : (group.isPendingEmpty
                        ? const Color(0xFF93C5FD)
                        : const Color(0xFFCBD5E1)),
              width: isHovered ? 2.0 : 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Group Header Bar
              InkWell(
                key: ValueKey('hierarchy_group_header_${group.normKey}'),
                onTap: () => setState(() {
                  if (isCollapsed) {
                    _collapsedGroupKeys.remove(group.normKey);
                  } else {
                    _collapsedGroupKeys.add(group.normKey);
                  }
                }),
                borderRadius: BorderRadius.vertical(
                  top: const Radius.circular(9),
                  bottom: isCollapsed
                      ? const Radius.circular(9)
                      : Radius.zero,
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: isHovered
                        ? const Color(0xFFDBEAFE)
                        : const Color(0xFFEEF2FF),
                    borderRadius: BorderRadius.vertical(
                      top: const Radius.circular(9),
                      bottom: isCollapsed
                          ? const Radius.circular(9)
                          : Radius.zero,
                    ),
                    border: isCollapsed
                        ? null
                        : const Border(
                            bottom: BorderSide(color: Color(0xFFCBD5E1)),
                          ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        isCollapsed
                            ? Icons.chevron_right_rounded
                            : Icons.expand_more_rounded,
                        size: 18,
                        color: AppTheme.primary,
                      ),
                      const SizedBox(width: 4),
                      const Icon(
                        Icons.layers_rounded,
                        size: 16,
                        color: AppTheme.primary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          isHovered
                              ? 'Drop to add to "${group.title}"'
                              : group.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF1E3A8A),
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFBFDBFE)),
                        ),
                        child: Text(
                          '${group.skuCount} SKU${group.skuCount == 1 ? '' : 's'}',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF1D4ED8),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Tooltip(
                        message: 'Rename Group',
                        child: InkWell(
                          onTap: () => _renameGroup(provider, group),
                          borderRadius: BorderRadius.circular(4),
                          child: const Padding(
                            padding: EdgeInsets.all(4),
                            child: Icon(
                              Icons.edit_outlined,
                              size: 15,
                              color: Color(0xFF334155),
                            ),
                          ),
                        ),
                      ),
                      Tooltip(
                        message: 'Ungroup all items',
                        child: InkWell(
                          onTap: () => _dissolveGroup(provider, group),
                          borderRadius: BorderRadius.circular(4),
                          child: const Padding(
                            padding: EdgeInsets.all(4),
                            child: Icon(
                              Icons.link_off_rounded,
                              size: 15,
                              color: AppTheme.balanceDueColor,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              if (!isCollapsed)
                group.skus.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 14,
                        ),
                        child: Text(
                          'Drag any product here to include it in "${group.title}" dropdown.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: Color(0xFF64748B),
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      )
                    : Padding(
                        padding: const EdgeInsets.all(6),
                        child: Column(
                          children: [
                            for (int i = 0; i < groupEntries.length; i++) ...[
                              if (i > 0) const SizedBox(height: 5),
                              _buildGroupEntryRow(
                                provider: provider,
                                group: group,
                                groupEntries: groupEntries,
                                entry: groupEntries[i],
                                allGroups: allGroups,
                              ),
                            ],
                          ],
                        ),
                      ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildUngroupedDropSection({
    required CollectionProvider provider,
    required List<CatalogProduct> ungrouped,
    required List<_GroupBucket> allGroups,
  }) {
    final isCollapsed =
        _ungroupedCollapsed &&
        _productQuery.trim().isEmpty &&
        _draggingNotifier.value == null;
    final ungroupedSkuCount = ungrouped.fold<int>(
      0,
      (s, p) => s + (p.hasMultiVariants ? p.variants.length : 1),
    );

    return DragTarget<_DraggedCatalogItem>(
      key: const ValueKey('hierarchy_ungrouped_drop'),
      onWillAcceptWithDetails: (details) =>
          details.data.resolvedGroupNormKey != null,
      onAcceptWithDetails: (details) =>
          _moveProductToGroup(provider, details.data, null),
      builder: (_, candidateData, _) {
        final isHovered = candidateData.isNotEmpty;
        return Container(
          decoration: BoxDecoration(
            color: isHovered ? const Color(0xFFFFFBEB) : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isHovered
                  ? const Color(0xFFD97706)
                  : const Color(0xFFCBD5E1),
              width: isHovered ? 2.0 : 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                onTap: () =>
                    setState(() => _ungroupedCollapsed = !_ungroupedCollapsed),
                borderRadius: BorderRadius.vertical(
                  top: const Radius.circular(9),
                  bottom: isCollapsed
                      ? const Radius.circular(9)
                      : Radius.zero,
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: isHovered
                        ? const Color(0xFFFEF3C7)
                        : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.vertical(
                      top: const Radius.circular(9),
                      bottom: isCollapsed
                          ? const Radius.circular(9)
                          : Radius.zero,
                    ),
                    border: isCollapsed
                        ? null
                        : const Border(
                            bottom: BorderSide(color: Color(0xFFCBD5E1)),
                          ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        isCollapsed
                            ? Icons.chevron_right_rounded
                            : Icons.expand_more_rounded,
                        size: 18,
                        color: const Color(0xFF475569),
                      ),
                      const SizedBox(width: 4),
                      const Icon(
                        Icons.inventory_2_outlined,
                        size: 15,
                        color: Color(0xFF475569),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          isHovered
                              ? 'Drop here to Ungroup (Make Standalone)'
                              : 'Individual / Single Products ($ungroupedSkuCount)',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF334155),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (!isCollapsed)
                ungrouped.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 12,
                        ),
                        child: Text(
                          'Drag a product here to remove it from its group.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: Color(0xFF64748B),
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      )
                    : Padding(
                        padding: const EdgeInsets.all(6),
                        child: Column(
                          children: [
                            for (int i = 0; i < ungrouped.length; i++) ...[
                              if (i > 0) const SizedBox(height: 5),
                              DragTarget<_DraggedCatalogItem>(
                                onWillAcceptWithDetails: (d) =>
                                    !d.data.product.hasMultiVariants &&
                                    !ungrouped[i].hasMultiVariants &&
                                    d.data.product.id != ungrouped[i].id,
                                onAcceptWithDetails: (d) =>
                                    _createNewGroupWithProducts(
                                  provider,
                                  [
                                    _DraggedCatalogItem(product: ungrouped[i]),
                                    d.data,
                                  ],
                                  suggestedName:
                                      OrderCatalogService.manasFamilyKeyFor(
                                    ungrouped[i],
                                  ),
                                ),
                                builder: (_, singleHover, _) => Container(
                                  decoration: singleHover.isNotEmpty
                                      ? BoxDecoration(
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          border: Border.all(
                                            color: AppTheme.primary,
                                            width: 1.8,
                                          ),
                                        )
                                      : null,
                                  child: _buildDraggableProductTile(
                                    provider: provider,
                                    product: ungrouped[i],
                                    allGroups: allGroups,
                                    showMoveIcon: true,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildDragFeedback(_DraggedCatalogItem item) {
    return IgnorePointer(
      child: Transform.translate(
        offset: const Offset(12, 12),
        child: Material(
          elevation: 8,
          borderRadius: BorderRadius.circular(8),
          color: Colors.transparent,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.primary, width: 1.5),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.drag_indicator_rounded,
                    size: 15,
                    color: AppTheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      item.displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF1E3A8A),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _startDragging(_DraggedCatalogItem item) {
    _draggingNotifier.value = item;
  }

  void _endDragging() {
    _stopAutoScroll();
    _draggingNotifier.value = null;
  }

  Widget _buildUniformDraggableRow({
    required CollectionProvider provider,
    required Key dragKey,
    required Key moveKey,
    required _DraggedCatalogItem dragItem,
    required List<_GroupBucket> allGroups,
    required String title,
    required String subtitle,
    required bool showMoveIcon,
    required VoidCallback onEdit,
    required VoidCallback onDelete,
    int? rank,
    Key? rankKey,
    VoidCallback? onRankTap,
  }) {
    final p = dragItem.product;

    final gripHandle = Tooltip(
      message: 'Drag to move or reorder',
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: Draggable<_DraggedCatalogItem>(
          data: dragItem,
          dragAnchorStrategy: pointerDragAnchorStrategy,
          onDragStarted: () => _startDragging(dragItem),
          onDragEnd: (_) => _endDragging(),
          onDraggableCanceled: (_, _) => _endDragging(),
          feedback: _buildDragFeedback(dragItem),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFE2E8F0).withValues(alpha: 0.75),
              borderRadius: BorderRadius.circular(6),
            ),
            child: const Icon(
              Icons.drag_indicator_rounded,
              size: 18,
              color: Color(0xFF475569),
            ),
          ),
        ),
      ),
    );

    final rankBadge = rank == null
        ? null
        : Tooltip(
            message: 'Click to set Rank #$rank in group',
            child: InkWell(
              key: rankKey,
              onTap: onRankTap,
              borderRadius: BorderRadius.circular(6),
              child: Container(
                margin: const EdgeInsets.only(left: 5),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: rank == 1
                      ? const Color(0xFFDBEAFE)
                      : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: rank == 1
                        ? const Color(0xFF60A5FA)
                        : const Color(0xFFCBD5E1),
                  ),
                ),
                child: Text(
                  '#$rank',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: rank == 1
                        ? const Color(0xFF1D4ED8)
                        : const Color(0xFF334155),
                  ),
                ),
              ),
            ),
          );

    final dragInfoContent = Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            width: 36,
            height: 36,
            child: CatalogProductImage(
              photoBase64: p.photoBase64,
              photoUrl: p.photoUrl,
              iconSize: 18,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                ),
              ),
              Text(
                subtitle,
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
      ],
    );

    final Widget draggableBody = _isDesktopPointer
        ? MouseRegion(
            cursor: SystemMouseCursors.grab,
            child: Draggable<_DraggedCatalogItem>(
              key: dragKey,
              data: dragItem,
              dragAnchorStrategy: pointerDragAnchorStrategy,
              onDragStarted: () => _startDragging(dragItem),
              onDragEnd: (_) => _endDragging(),
              onDraggableCanceled: (_, _) => _endDragging(),
              feedback: _buildDragFeedback(dragItem),
              child: dragInfoContent,
            ),
          )
        : LongPressDraggable<_DraggedCatalogItem>(
            key: dragKey,
            delay: const Duration(milliseconds: 90),
            data: dragItem,
            dragAnchorStrategy: pointerDragAnchorStrategy,
            onDragStarted: () => _startDragging(dragItem),
            onDragEnd: (_) => _endDragging(),
            onDraggableCanceled: (_, _) => _endDragging(),
            feedback: _buildDragFeedback(dragItem),
            child: dragInfoContent,
          );

    return ValueListenableBuilder<_DraggedCatalogItem?>(
      valueListenable: _draggingNotifier,
      builder: (_, activeDrag, child) {
        final isBeingDragged =
            activeDrag?.matchesProductOrVariant(p, dragItem.variant) ?? false;
        return Opacity(opacity: isBeingDragged ? 0.35 : 1.0, child: child);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppTheme.border),
        ),
        child: Row(
          children: [
            gripHandle,
            ?rankBadge,
            const SizedBox(width: 6),
            Expanded(child: draggableBody),
            if (showMoveIcon)
              IconButton(
                key: moveKey,
                tooltip: 'Move to Group',
                icon: const Icon(
                  Icons.drive_file_move_outline,
                  size: 16,
                  color: Color(0xFF0F766E),
                ),
                visualDensity: VisualDensity.compact,
                onPressed: () =>
                    _openMoveProductDialog(provider, dragItem, allGroups),
              ),
            IconButton(
              tooltip: 'Edit Product',
              icon: const Icon(
                Icons.edit_outlined,
                size: 16,
                color: Color(0xFF1D4ED8),
              ),
              visualDensity: VisualDensity.compact,
              onPressed: onEdit,
            ),
            IconButton(
              tooltip: 'Delete Product',
              icon: const Icon(
                Icons.delete_outline,
                size: 16,
                color: AppTheme.balanceDueColor,
              ),
              visualDensity: VisualDensity.compact,
              onPressed: onDelete,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGroupEntryRow({
    required CollectionProvider provider,
    required _GroupBucket group,
    required List<_GroupRowEntry> groupEntries,
    required _GroupRowEntry entry,
    required List<_GroupBucket> allGroups,
  }) {
    final p = entry.product;
    final v = entry.variant;
    final isMultiVar = p.hasVariants && p.variants.length > 1 && v != null;
    final varIdx = isMultiVar
        ? p.variants.indexWhere(
            (x) => x.label.trim().toLowerCase() == v.label.trim().toLowerCase(),
          )
        : -1;
    final suffix = isMultiVar && varIdx >= 0 ? '__$varIdx' : '';

    final String titleText;
    final String subtitleText;
    if (isMultiVar) {
      final resolved = p.resolveVariant(v);
      titleText = p.tallyDisplayName(v);
      final liveStk = OrderCatalogService.getLiveStock(
        p.id,
        variantLabel: v.label,
      );
      final stkLabel = liveStk == liveStk.roundToDouble()
          ? '${liveStk.toInt()}'
          : liveStk.toStringAsFixed(2);
      final mrpPart = resolved.mrp > 0
          ? 'MRP ${CurrencyFormatter.format(resolved.mrp)} • '
          : '';
      subtitleText =
          '${resolved.defaultUnit} (${resolved.unitsPerCase}/CS) • ${mrpPart}Stk $stkLabel • Sale ${CurrencyFormatter.format(resolved.rate)}';
    } else {
      final liveStk = p.hasVariants
          ? p.variants.fold<double>(
              0.0,
              (s, x) =>
                  s +
                  OrderCatalogService.getLiveStock(p.id, variantLabel: x.label),
            )
          : OrderCatalogService.getLiveStock(p.id);
      final stkLabel = liveStk == liveStk.roundToDouble()
          ? '${liveStk.toInt()}'
          : liveStk.toStringAsFixed(2);
      final mrpPart = p.mrp > 0 ? 'MRP ${CurrencyFormatter.format(p.mrp)} • ' : '';
      titleText = p.name;
      subtitleText =
          '${p.defaultUnit} (${p.unitsPerCase}/CS) • ${mrpPart}Stk $stkLabel • Sale ${CurrencyFormatter.format(p.rate)}';
    }

    final dragItem = _DraggedCatalogItem(
      product: p,
      variant: v,
      groupNormKey: group.normKey,
    );

    final row = _buildUniformDraggableRow(
      provider: provider,
      dragKey: ValueKey('hierarchy_product_drag_${p.id}$suffix'),
      moveKey: ValueKey('hierarchy_move_product_${p.id}$suffix'),
      dragItem: dragItem,
      allGroups: allGroups,
      title: titleText,
      subtitle: subtitleText,
      showMoveIcon: true,
      rank: groupEntries.length > 1 ? entry.rank : null,
      rankKey: ValueKey('hierarchy_rank_badge_${p.id}$suffix'),
      onRankTap: groupEntries.length > 1
          ? () => _openSetRankDialog(provider, group, groupEntries, entry)
          : null,
      onEdit: () async {
        await showDialog<CatalogProduct>(
          context: context,
          builder: (_) => AddProductDialog(
            existingProduct: p,
            focusedVariantLabel: v?.label,
            enableSchemeAndStock: true,
          ),
        );
        if (mounted) setState(() {});
      },
      onDelete: () async {
        final ok = await _confirmDeleteDialog(
          'Delete Product?',
          'Remove "$titleText" from catalog?',
        );
        if (ok) {
          try {
            if (isMultiVar) {
              await provider.deleteProductOrVariant(product: p, variant: v);
            } else {
              await provider.deleteCustomProduct(p.id);
            }
          } catch (e) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  backgroundColor: AppTheme.balanceDueColor,
                  content: Text('Could not delete "$titleText": $e'),
                ),
              );
            }
          }
        }
      },
    );

    return DragTarget<_DraggedCatalogItem>(
      key: ValueKey('hierarchy_rank_drop_${p.id}$suffix'),
      onWillAcceptWithDetails: (details) =>
          !details.data.matchesProductOrVariant(p, v),
      onAcceptWithDetails: (details) {
        if (details.data.resolvedGroupNormKey == group.normKey) {
          _reorderWithinGroup(provider, group, details.data, entry);
        } else {
          _moveProductToGroup(
            provider,
            details.data,
            group.title,
            targetGroup: group,
            insertAtTarget: entry,
          );
        }
      },
      builder: (_, candidateData, _) {
        final hovered = candidateData.isNotEmpty;
        if (!hovered) return row;
        final isSameGroup =
            candidateData.first?.resolvedGroupNormKey == group.normKey;
        final hasCustomRank = group.skus.any((s) => s.sortOrder != null);
        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border(
              top: const BorderSide(color: AppTheme.primary, width: 3),
              bottom: const BorderSide(color: AppTheme.primary, width: 1),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                color: const Color(0xFFDBEAFE),
                child: Text(
                  isSameGroup
                      ? 'Drop to set Rank #${entry.rank}'
                      : (hasCustomRank
                            ? 'Drop to add to "${group.title}" at #${entry.rank}'
                            : 'Drop to add to "${group.title}"'),
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF1D4ED8),
                  ),
                ),
              ),
              row,
            ],
          ),
        );
      },
    );
  }

  Widget _buildDraggableProductTile({
    required CollectionProvider provider,
    required CatalogProduct product,
    required List<_GroupBucket> allGroups,
    bool showMoveIcon = true,
  }) {
    final p = product;
    if (p.hasVariants && p.variants.length > 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (int vi = 0; vi < p.variants.length; vi++) ...[
            if (vi > 0) const SizedBox(height: 5),
            Builder(
              builder: (ctx) {
                final v = p.variants[vi];
                final resolved = p.resolveVariant(v);
                final skuTitle = p.tallyDisplayName(v);
                final liveStk = OrderCatalogService.getLiveStock(
                  p.id,
                  variantLabel: v.label,
                );
                final stkLabel = liveStk == liveStk.roundToDouble()
                    ? '${liveStk.toInt()}'
                    : liveStk.toStringAsFixed(2);
                final mrpPart = resolved.mrp > 0
                    ? 'MRP ${CurrencyFormatter.format(resolved.mrp)} • '
                    : '';
                final subtitleText =
                    '${resolved.defaultUnit} (${resolved.unitsPerCase}/CS) • ${mrpPart}Stk $stkLabel • Sale ${CurrencyFormatter.format(resolved.rate)}';
                return _buildUniformDraggableRow(
                  provider: provider,
                  dragKey: ValueKey('hierarchy_product_drag_${p.id}__$vi'),
                  moveKey: ValueKey('hierarchy_move_product_${p.id}__$vi'),
                  dragItem: _DraggedCatalogItem(product: p, variant: v),
                  allGroups: allGroups,
                  title: skuTitle,
                  subtitle: subtitleText,
                  showMoveIcon: showMoveIcon,
                  onEdit: () async {
                    await showDialog<CatalogProduct>(
                      context: context,
                      builder: (_) => AddProductDialog(
                        existingProduct: p,
                        focusedVariantLabel: v.label,
                        enableSchemeAndStock: true,
                      ),
                    );
                    if (mounted) setState(() {});
                  },
                  onDelete: () async {
                    final ok = await _confirmDeleteDialog(
                      'Delete Product?',
                      'Remove "$skuTitle" from catalog?',
                    );
                    if (ok) {
                      try {
                        await provider.deleteProductOrVariant(
                          product: p,
                          variant: v,
                        );
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              backgroundColor: AppTheme.balanceDueColor,
                              content: Text(
                                'Could not delete "$skuTitle": $e',
                              ),
                            ),
                          );
                        }
                      }
                    }
                  },
                );
              },
            ),
          ],
        ],
      );
    }
    final liveStk = p.hasVariants
        ? p.variants.fold<double>(
            0.0,
            (s, v) =>
                s +
                OrderCatalogService.getLiveStock(
                  p.id,
                  variantLabel: v.label,
                ),
          )
        : OrderCatalogService.getLiveStock(p.id);
    final stkLabel = liveStk == liveStk.roundToDouble()
        ? '${liveStk.toInt()}'
        : liveStk.toStringAsFixed(2);
    final mrpPart = p.mrp > 0 ? 'MRP ${CurrencyFormatter.format(p.mrp)} • ' : '';
    final packPart = (p.hasVariants && p.variants.length > 1)
        ? '${p.variants.length} Packs • '
        : '';
    final subtitleText =
        '$packPart${p.defaultUnit} (${p.unitsPerCase}/CS) • ${mrpPart}Stk $stkLabel • Sale ${CurrencyFormatter.format(p.rate)}';

    return _buildUniformDraggableRow(
      provider: provider,
      dragKey: ValueKey('hierarchy_product_drag_${p.id}'),
      moveKey: ValueKey('hierarchy_move_product_${p.id}'),
      dragItem: _DraggedCatalogItem(product: p),
      allGroups: allGroups,
      title: p.name,
      subtitle: subtitleText,
      showMoveIcon: showMoveIcon,
      onEdit: () async {
        await showDialog<CatalogProduct>(
          context: context,
          builder: (_) => AddProductDialog(
            existingProduct: p,
            enableSchemeAndStock: true,
          ),
        );
        if (mounted) setState(() {});
      },
      onDelete: () async {
        final ok = await _confirmDeleteDialog(
          'Delete Product?',
          'Remove "${p.name}" from catalog?',
        );
        if (ok) {
          try {
            await provider.deleteCustomProduct(p.id);
          } catch (e) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  backgroundColor: AppTheme.balanceDueColor,
                  content: Text('Could not delete "${p.name}": $e'),
                ),
              );
            }
          }
        }
      },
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
