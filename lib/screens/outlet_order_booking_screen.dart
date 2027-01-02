import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../models/shop_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/location_tracking_service.dart';
import '../services/order_catalog_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/gowardhan_ghee_helper.dart';
import '../utils/order_share_helper.dart';
import '../utils/pack_hierarchy_helper.dart';
import '../utils/rate_precision.dart';
import '../utils/shop_proximity_helper.dart';
import '../utils/theme.dart';
import '../widgets/add_product_dialog.dart';
import '../widgets/clean_ui.dart';
import '../widgets/outlet_activity_log_section.dart';

const Color _bookingBlue = Color(0xFF15429E);

// Keep entry controllers alive until the sheet's closing animation has finished.
class _OrderProductDetailContent extends StatefulWidget {
  final List<TextEditingController> controllers;
  final Widget child;
  const _OrderProductDetailContent({
    required this.controllers,
    required this.child,
  });

  @override
  State<_OrderProductDetailContent> createState() =>
      _OrderProductDetailContentState();
}

class _OrderProductDetailContentState
    extends State<_OrderProductDetailContent> {
  @override
  void dispose() {
    for (final controller in widget.controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class OutletOrderBookingScreen extends StatefulWidget {
  final ShopModel shop;
  final DateTime selectedDate;
  final SalesOrderModel? existingOrder;

  const OutletOrderBookingScreen({
    super.key,
    required this.shop,
    required this.selectedDate,
    this.existingOrder,
  });

  @override
  State<OutletOrderBookingScreen> createState() =>
      _OutletOrderBookingScreenState();
}

sealed class _OrderCatalogRowEntry {
  const _OrderCatalogRowEntry();
}

class _CompanyHeaderRowEntry extends _OrderCatalogRowEntry {
  final String company;
  final String? firm;
  final List<OrderProductGroup> groups;
  final bool isExpanded;
  final int orderedQty;
  final double orderedTotal;

  const _CompanyHeaderRowEntry({
    required this.company,
    required this.firm,
    required this.groups,
    required this.isExpanded,
    required this.orderedQty,
    required this.orderedTotal,
  });
}

class _ProductGroupPairRowEntry extends _OrderCatalogRowEntry {
  final List<OrderProductGroup> companyGroups;
  final int leftIndex;
  final int? rightIndex;

  const _ProductGroupPairRowEntry({
    required this.companyGroups,
    required this.leftIndex,
    required this.rightIndex,
  });
}

class _OutletOrderBookingScreenState extends State<OutletOrderBookingScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  String _selectedFirm = OrderCatalogService.purva;
  String _selectedCompany = 'All Companies';
  String _searchQuery = '';
  final Set<String> _expandedCompanies = {};
  final ScrollController _catalogScrollController = ScrollController();
  final Map<String, GlobalKey> _companyHeaderKeys = {};
  List<String> _visibleCompanyOrder = const [];

  // CartKey (productId or productId__variant) -> OrderItem
  final Map<String, OrderItem> _cart = {};
  final Map<String, double> _schemeByKey = {};
  final Map<String, double> _schemeCaseAmtByKey = {};
  final Set<String> _schemeAmtModeKeys = {};
  final Set<String> _userOverrodeSchemeKeys = {};
  final Set<String> _dismissedComboChildKeys = {};
  final Map<String, double> _marginByKey = {};
  final Map<String, String> _selectedVariantLabelByProduct = {};
  final Map<String, String> _selectedSkuIdByGroup = {};
  final Map<String, TextEditingController> _csControllers = {};
  final Map<String, TextEditingController> _tierQtyControllers = {};
  final Map<String, String> _selectedOrderUnitByKey = {};
  final Map<String, Map<String, int>> _lockedTiersByKey = {};
  final Map<String, TextEditingController> _utControllers = {};
  final Map<String, TextEditingController> _schemeControllers = {};
  final Map<String, TextEditingController> _kgControllers = {};
  final Map<String, TextEditingController> _marginControllers = {};

  final TextEditingController _notesController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  SalesOrderModel? _activeEditingOrder;
  final Map<String, SalesOrderModel> _editingOrdersByFirm = {};
  String? _selectedNoOrderReason;
  bool _isSubmitting = false;

  String? _cachedGroupsSignature;
  List<String> _cachedOrderedCompanyNames = const [];
  Map<String, List<OrderProductGroup>> _cachedGroupsByCompany = const {};
  Map<String, String?> _cachedCompanyFirms = const {};

  static String _formatNumInput(double val) {
    if (val <= 0) return '';
    final rounded2 = (val * 100).round() / 100.0;
    if ((rounded2 - rounded2.roundToDouble()).abs() < 0.005) {
      return '${rounded2.round()}';
    }
    return double.parse(rounded2.toStringAsFixed(2)).toString();
  }

  static String _formatPercentLabel(double pct) =>
      pct <= 0 ? '0%' : OrderItem.formatDiscountPercent(pct);

  static String _formatRupeeCompact(double amt) {
    if (amt <= 0) return '₹0';
    final rounded2 = (amt * 100).round() / 100.0;
    if ((rounded2 - rounded2.roundToDouble()).abs() < 0.005) {
      return '₹${rounded2.round()}';
    }
    return '₹${double.parse(rounded2.toStringAsFixed(2))}';
  }

  static double _parsePercentInput(String raw) =>
      (double.tryParse(raw.trim()) ?? 0.0).clamp(0.0, 100.0).toDouble();

  static double _parseCaseAmountInput(String raw) =>
      (double.tryParse(raw.trim()) ?? 0.0).clamp(0.0, 999999.0).toDouble();

  static double _parseMarginInput(String raw) =>
      (double.tryParse(raw.trim()) ?? 0.0).clamp(0.0, 99999.0).toDouble();

  static double _parseKgInput(String raw) =>
      (double.tryParse(raw.trim()) ?? 0.0).clamp(0.0, 99999.0).toDouble();

  static bool _isGowardhanGheeProduct(
    CatalogProduct prod, {
    String? variantLabel,
  }) => GowardhanGheeHelper.isGowardhanGhee(
    productName: prod.name,
    company: prod.company,
    productId: prod.id,
    variantLabel: variantLabel,
  );

  static double _gheeUnitsPerKgFor(
    CatalogProduct prod, {
    String? variantLabel,
  }) => GowardhanGheeHelper.unitsPerKg(
    productName: prod.name,
    packing: prod.packing,
    variantLabel: variantLabel,
  );

  static double _caseSaleValueFor(CatalogProduct effective) {
    final effectiveRate = effective.rate > 0
        ? effective.rate
        : effective.purchaseRate;
    if (effectiveRate <= 0) return 0.0;
    final upc = effective.unitsPerCase > 0 ? effective.unitsPerCase : 1;
    final saleRateWithGst =
        effectiveRate *
        (1.0 + (effective.gstPercent.clamp(0.0, 100.0) / 100.0));
    return saleRateWithGst * upc;
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.existingOrder?.isNoOrder == true ? 2 : 0,
    );
    _tabController.addListener(_onTabChanged);
    _activeEditingOrder = widget.existingOrder;
    if (widget.existingOrder != null) {
      _editingOrdersByFirm[widget.existingOrder!.firm] = widget.existingOrder!;
    }
    _selectedFirm = widget.existingOrder?.firm ?? OrderCatalogService.purva;
    _initCatalogHierarchy();

    if (widget.existingOrder != null) {
      for (final item in widget.existingOrder!.items) {
        final norm = OrderItem.normalizeCaseAndUnits(
          cases: item.cases,
          units: item.units,
          unitsPerCase: item.unitsPerCase,
          preserveLooseUnits: OrderCatalogService.hasQuantityScopedCombo(
            firm: _selectedFirm, productId: item.productId, variantLabel: item.variantLabel,
          ),
        );
        final cartItem = OrderItem(
          productId: item.productId,
          productName: item.productName,
          company: item.company,
          category: item.category,
          subcategory: item.subcategory,
          packing: item.packing,
          rate: item.rate,
          gstPercent: item.gstPercent,
          discountPercent: item.discountPercent,
          backendSchemePercent: item.backendSchemePercent,
          schemePerCase: item.schemePerCase,
          gheeMarginPerKg: item.gheeMarginPerKg,
          quantity: norm.totalUnits,
          unit: item.unit,
          cases: norm.cases,
          units: norm.units,
          unitsPerCase: item.unitsPerCase,
          pcsPerPatti: item.pcsPerPatti,
          pattiPerOuter: item.pattiPerOuter,
          pcsPerOuter: item.pcsPerOuter,
          pcsPerJar: item.pcsPerJar,
          weightKg: item.weightKg,
          photoUrl: item.photoUrl,
          photoBase64: item.photoBase64,
          variantLabel: item.variantLabel,
          isFreeGift: item.isFreeGift,
          comboParentKey: item.comboParentKey,
        );
        _cart[cartItem.cartKey] = cartItem;
        if (!item.isFreeGift) {
          if (item.schemePerCase > 0) {
            _schemeAmtModeKeys.add(cartItem.cartKey);
            _schemeCaseAmtByKey[cartItem.cartKey] = item.schemePerCase;
            _userOverrodeSchemeKeys.add(cartItem.cartKey);
          }
          if (item.discountPercent > 0) {
            _schemeByKey[cartItem.cartKey] = item.discountPercent;
            _userOverrodeSchemeKeys.add(cartItem.cartKey);
          }
        }
        if (item.gheeMarginPerKg > 0) {
          _marginByKey[cartItem.cartKey] = item.gheeMarginPerKg;
        }
        if (cartItem.hasMultiTierPacking &&
            !GowardhanGheeHelper.isGowardhanGhee(
              productName: cartItem.productName,
              company: cartItem.company,
              productId: cartItem.productId,
              variantLabel: cartItem.variantLabel,
            )) {
          _seedTierUiState(
            cartItem.cartKey,
            cartItem.totalUnits,
            unitsPerCase: cartItem.unitsPerCase,
            pcsPerPatti: cartItem.pcsPerPatti,
            pattiPerOuter: cartItem.pattiPerOuter,
            pcsPerOuter: cartItem.pcsPerOuter,
            pcsPerJar: cartItem.pcsPerJar,
            setQtyControllerText: false,
          );
        }
        if (item.variantLabel != null && item.variantLabel!.isNotEmpty) {
          _selectedVariantLabelByProduct.putIfAbsent(
            item.productId,
            () => item.variantLabel!,
          );
        }
        final compKey = item.company.trim().toLowerCase();
        if (compKey.isNotEmpty) {
          _expandedCompanies
            ..clear()
            ..add(compKey);
        }
      }
      if (widget.existingOrder!.notes != null) {
        _notesController.text = widget.existingOrder!.notes!;
      }
      if (widget.existingOrder!.noOrderReason != null &&
          SalesOrderModel.kNoOrderReasons.contains(
            widget.existingOrder!.noOrderReason,
          )) {
        _selectedNoOrderReason = widget.existingOrder!.noOrderReason;
      }
    }

    // Sync latest operational stock/catalog rates/GST/schemes if stale (>20s),
    // refresh live GPS for On-Location verification, & record store visit
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      LocationTrackingService().ensureFreshPosition();
      runAfterRouteTransition(context, () {
        if (!mounted) return;
        context.read<CollectionProvider>().syncLightweightOperationalIfStale(
          minAge: const Duration(seconds: 20),
          notify: false,
        );
      });
      final user = context.read<AuthProvider>().currentUser;
      if (user != null && !user.isSuperAdmin && !user.isOffice) {
        LocationTrackingService().recordCustomEvent(
          user: user,
          eventType: 'storeVisit',
          details: 'Visited ${widget.shop.name}',
          latitude: widget.shop.latitude,
          longitude: widget.shop.longitude,
          landmark: widget.shop.name,
          shopName: widget.shop.name,
          routeName: widget.shop.routeName,
        );
      }
    });
  }

  ProductPackVariant? _activeVariantFor(CatalogProduct product) {
    if (!product.hasVariants) return null;
    final sorted = ProductPackVariant.sortMrpWise(product.variants);
    final chosen = _selectedVariantLabelByProduct[product.id];
    if (chosen != null && chosen.trim().isNotEmpty) {
      final norm = chosen.trim().toLowerCase();
      for (final v in sorted) {
        if (v.label.trim().toLowerCase() == norm) return v;
      }
    }
    final searchTokens = OrderCatalogService.tokenizeProductQuery(_searchQuery);
    if (searchTokens.isNotEmpty) {
      for (final variant in sorted) {
        final corpus = OrderCatalogService.buildSearchCorpus(
          product,
          variant: variant,
        );
        if (searchTokens.every(
          (token) => OrderCatalogService.tokenMatchesCorpus(corpus, token),
        )) {
          return variant;
        }
      }
    }
    for (final v in sorted) {
      if (OrderCatalogService.activeForceSaleRuleFor(
            firm: product.firm,
            productId: product.id,
            variantLabel: v.label,
          ) !=
          null) {
        return v;
      }
    }
    return sorted.first;
  }

  Widget _buildForceSaleNewBadge({Key? key}) {
    return Container(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: const Color(0xFFDC2626),
        borderRadius: BorderRadius.circular(4),
      ),
      child: const Text(
        'NEW',
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.4,
          color: Colors.white,
        ),
      ),
    );
  }

  CatalogProduct _activeSkuForGroup(OrderProductGroup group) {
    if (!group.hasGroupedSkus) return group.primarySku;
    final chosenId = _selectedSkuIdByGroup[group.groupKey];
    if (chosenId != null) {
      for (final sku in group.skus) {
        if (sku.id == chosenId) return sku;
      }
    }
    final searchTokens = OrderCatalogService.tokenizeProductQuery(_searchQuery);
    if (searchTokens.isNotEmpty) {
      for (final sku in group.skus) {
        final corpus = OrderCatalogService.buildSearchCorpus(sku);
        if (searchTokens.every(
          (token) => OrderCatalogService.tokenMatchesCorpus(corpus, token),
        )) {
          return sku;
        }
      }
    }
    for (final sku in group.skus) {
      if (sku.hasMultiVariants
          ? _cart.values.any((it) => it.productId == sku.id)
          : _cart.containsKey(
              OrderItem.cartKeyFor(
                sku.id,
                sku.hasVariants ? _activeVariantFor(sku)?.label : null,
              ),
            )) {
        return sku;
      }
    }
    return group.primarySku;
  }

  String _bookingName(CatalogProduct product, ProductPackVariant? variant) =>
      product.hasVariants
      ? product.tallyDisplayName(variant ?? product.variants.first)
      : product.name;

  static String _formatCartQtyCompact(OrderItem item) {
    if (item.hasMultiTierPacking && item.tierBreakdownLabel.isNotEmpty) {
      return item.tierBreakdownLabel;
    }
    final parts = <String>[
      if (item.cases > 0) '${item.cases} CS',
      if (item.units > 0) '${item.units} UT',
    ];
    if (parts.isEmpty && item.totalUnits > 0) {
      return '${item.totalUnits} UT';
    }
    return parts.join(' ');
  }

  ({
    bool isGroupedManas,
    bool hasGroupedMultiVariants,
    List<
      ({
        String value,
        String label,
        CatalogProduct resolvedProduct,
        String? variantLabel,
        OrderItem? cartItem,
      })
    >
    options,
    String selectedValue,
  })?
  _packSelectorData({
    required OrderProductGroup group,
    required CatalogProduct baseProduct,
    required ProductPackVariant? activeVariant,
  }) {
    final bool isGroupedManas = group.hasGroupedSkus;
    if (!isGroupedManas &&
        (!baseProduct.hasVariants || activeVariant == null)) {
      return null;
    }

    final bool hasGroupedMultiVariants =
        isGroupedManas && group.skus.any((s) => s.hasMultiVariants);
    final List<
      ({
        String value,
        String label,
        CatalogProduct resolvedProduct,
        String? variantLabel,
        OrderItem? cartItem,
      })
    >
    options;
    if (hasGroupedMultiVariants) {
      final rawOptions = [
        for (final sku in group.skus)
          if (sku.hasMultiVariants)
            for (final v in ProductPackVariant.sortMrpWise(sku.variants))
              (
                value: '${sku.id}\u0001${v.label}',
                label: sku.tallyDisplayName(v),
                resolvedProduct: sku.resolveVariant(v),
                variantLabel: v.label,
                cartItem: _cart[OrderItem.cartKeyFor(sku.id, v.label)],
              )
          else
            () {
              final av = sku.hasVariants ? _activeVariantFor(sku) : null;
              return (
                value: sku.id,
                label: _bookingName(sku, av),
                resolvedProduct: sku.resolveVariant(av),
                variantLabel: av?.label,
                cartItem: _cart[OrderItem.cartKeyFor(sku.id, av?.label)],
              );
            }(),
      ];
      if (!group.skus.any((s) => s.sortOrder != null)) {
        rawOptions.sort(
          (a, b) => OrderCatalogService.compareSerialProducts(
            a.resolvedProduct,
            b.resolvedProduct,
          ),
        );
      }
      options = rawOptions;
    } else if (isGroupedManas) {
      options = group.skus
          .map((sku) {
            final av = sku.hasVariants ? _activeVariantFor(sku) : null;
            return (
              value: sku.id,
              label: _bookingName(sku, av),
              resolvedProduct: sku.resolveVariant(av),
              variantLabel: av?.label,
              cartItem: _cart[OrderItem.cartKeyFor(sku.id, av?.label)],
            );
          })
          .toList(growable: false);
    } else {
      options = ProductPackVariant.sortMrpWise(baseProduct.variants)
          .map(
            (v) => (
              value: v.label,
              label: _bookingName(baseProduct, v),
              resolvedProduct: baseProduct.resolveVariant(v),
              variantLabel: v.label,
              cartItem: _cart[OrderItem.cartKeyFor(baseProduct.id, v.label)],
            ),
          )
          .toList(growable: false);
    }

    final sortedOptions = List.of(options);
    if (sortedOptions.length > 1) {
      final forceFirst = <
          ({
            String value,
            String label,
            CatalogProduct resolvedProduct,
            String? variantLabel,
            OrderItem? cartItem,
          })>[];
      final regularRest = <
          ({
            String value,
            String label,
            CatalogProduct resolvedProduct,
            String? variantLabel,
            OrderItem? cartItem,
          })>[];
      for (final opt in sortedOptions) {
        final isForce = OrderCatalogService.activeForceSaleRuleFor(
              firm: opt.resolvedProduct.firm,
              productId: opt.resolvedProduct.id,
              variantLabel: opt.variantLabel,
            ) !=
            null;
        if (isForce) {
          forceFirst.add(opt);
        } else {
          regularRest.add(opt);
        }
      }
      if (forceFirst.isNotEmpty) {
        sortedOptions
          ..clear()
          ..addAll(forceFirst)
          ..addAll(regularRest);
      }
    }

    final String selectedValue = hasGroupedMultiVariants
        ? (baseProduct.hasMultiVariants && activeVariant != null
              ? '${baseProduct.id}\u0001${activeVariant.label}'
              : baseProduct.id)
        : (isGroupedManas ? baseProduct.id : activeVariant!.label);

    return (
      isGroupedManas: isGroupedManas,
      hasGroupedMultiVariants: hasGroupedMultiVariants,
      options: sortedOptions,
      selectedValue: selectedValue,
    );
  }

  void _applyPackSelection({
    required OrderProductGroup group,
    required CatalogProduct baseProduct,
    required String val,
    VoidCallback? onAfterSelect,
  }) {
    final bool isGroupedManas = group.hasGroupedSkus;
    final bool hasGroupedMultiVariants =
        isGroupedManas && group.skus.any((s) => s.hasMultiVariants);
    setState(() {
      final String nextKey;
      final CatalogProduct selectedSku;
      if (hasGroupedMultiVariants) {
        if (val.contains('\u0001')) {
          final sepIdx = val.indexOf('\u0001');
          final skuId = val.substring(0, sepIdx);
          final variantLabel = val.substring(sepIdx + 1);
          _selectedSkuIdByGroup[group.groupKey] = skuId;
          _selectedVariantLabelByProduct[skuId] = variantLabel;
          final chosenSku = group.skus.firstWhere(
            (s) => s.id == skuId,
            orElse: () => baseProduct,
          );
          selectedSku = chosenSku.resolveVariant(
            chosenSku.variantByLabel(variantLabel),
          );
          nextKey = OrderItem.cartKeyFor(skuId, variantLabel);
        } else {
          _selectedSkuIdByGroup[group.groupKey] = val;
          final chosenSku = group.skus.firstWhere(
            (s) => s.id == val,
            orElse: () => baseProduct,
          );
          final chosenVariant = _activeVariantFor(chosenSku);
          selectedSku = chosenSku.resolveVariant(chosenVariant);
          nextKey = OrderItem.cartKeyFor(val, chosenVariant?.label);
        }
      } else if (isGroupedManas) {
        _selectedSkuIdByGroup[group.groupKey] = val;
        final chosenSku = group.skus.firstWhere(
          (s) => s.id == val,
          orElse: () => baseProduct,
        );
        final chosenVariant = _activeVariantFor(chosenSku);
        selectedSku = chosenSku.resolveVariant(chosenVariant);
        nextKey = OrderItem.cartKeyFor(val, chosenVariant?.label);
      } else {
        _selectedVariantLabelByProduct[baseProduct.id] = val;
        nextKey = OrderItem.cartKeyFor(baseProduct.id, val);
        selectedSku = baseProduct.resolveVariant(
          baseProduct.variantByLabel(val),
        );
      }
      final existing = _cart[nextKey];
      final upk = _isGowardhanGheeProduct(selectedSku)
          ? _gheeUnitsPerKgFor(selectedSku)
          : 0.0;
      final nextKg = (upk > 0 && (existing?.totalUnits ?? 0) > 0)
          ? GowardhanGheeHelper.kgFromUnits(
              totalUnits: existing!.totalUnits,
              unitsPerKg: upk,
            )
          : 0.0;
      final isMultiTierNext = upk <= 0 && selectedSku.hasMultiTierPacking;
      if (isMultiTierNext) {
        _seedTierUiState(
          nextKey,
          existing?.totalUnits ?? 0,
          unitsPerCase: selectedSku.unitsPerCase,
          pcsPerPatti: selectedSku.pcsPerPatti,
          pattiPerOuter: selectedSku.pattiPerOuter,
          pcsPerOuter: selectedSku.pcsPerOuter,
          pcsPerJar: selectedSku.pcsPerJar,
        );
      }
      _syncControllersForProduct(
        nextKey,
        existing?.cases ?? 0,
        existing?.units ?? 0,
        discountPercent:
            existing?.discountPercent ??
            _defaultSchemePctFor(selectedSku, nextKey),
        schemePerCase:
            existing?.schemePerCase ?? _schemeCaseAmtByKey[nextKey] ?? 0.0,
        marginPercent: existing?.gheeMarginPerKg ?? _marginByKey[nextKey] ?? 0.0,
        kg: nextKg,
        syncSchemeText: true,
        syncMarginText: true,
        syncKgText: true,
      );
    });
    onAfterSelect?.call();
  }

  Widget _buildPackSelectorDropdown({
    required BuildContext context,
    required OrderProductGroup group,
    required CatalogProduct baseProduct,
    required ProductPackVariant? activeVariant,
    required bool isModal,
    required bool hasQtyInCurrentPack,
    VoidCallback? onAfterSelect,
  }) {
    final packData = _packSelectorData(
      group: group,
      baseProduct: baseProduct,
      activeVariant: activeVariant,
    );
    if (packData == null) {
      return const SizedBox.shrink();
    }
    final options = packData.options;
    final selectedValue = packData.selectedValue;

    return Container(
      height: isModal ? 42 : 36,
      padding: EdgeInsets.symmetric(horizontal: isModal ? 10 : 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(isModal ? 9 : 7),
        border: Border.all(
          color: (!isModal && hasQtyInCurrentPack)
              ? _bookingBlue.withValues(alpha: 0.65)
              : const Color(0xFFCBD5E1),
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          key: isModal
              ? const ValueKey('modal_pack_dropdown')
              : ValueKey('order_pack_dropdown_${baseProduct.id}'),
          value: selectedValue,
          isDense: !isModal,
          isExpanded: true,
          itemHeight: kMinInteractiveDimension,
          onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
          menuWidth: isModal
              ? null
              : (MediaQuery.sizeOf(context).width - 24)
                    .clamp(280.0, 560.0)
                    .toDouble(),
          icon: Icon(
            Icons.keyboard_arrow_down_rounded,
            size: isModal ? 20 : 18,
            color: _bookingBlue,
          ),
          selectedItemBuilder: isModal
              ? null
              : (context) => options
                    .map(
                      (opt) => Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          opt.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF1E293B),
                          ),
                        ),
                      ),
                    )
                    .toList(growable: false),
          items: options
              .map(
                (opt) => DropdownMenuItem<String>(
                  value: opt.value,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          opt.label,
                          maxLines: isModal ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: isModal ? 12.5 : 12,
                            fontWeight: opt.cartItem != null
                                ? FontWeight.w800
                                : (isModal ? FontWeight.w700 : FontWeight.w600),
                            color: opt.cartItem != null
                                ? const Color(0xFF15803D)
                                : const Color(0xFF0F172A),
                          ),
                        ),
                      ),
                      if (opt.cartItem != null)
                        Text(
                          isModal
                              ? '  ✓'
                              : '${opt.cartItem!.cases}C ${opt.cartItem!.units}U',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF15803D),
                          ),
                        ),
                    ],
                  ),
                ),
              )
              .toList(growable: false),
          onChanged: (val) {
            if (val == null) return;
            _applyPackSelection(
              group: group,
              baseProduct: baseProduct,
              val: val,
              onAfterSelect: onAfterSelect,
            );
          },
        ),
      ),
    );
  }

  Widget _buildModalCompletePackList({
    required BuildContext context,
    required OrderProductGroup group,
    required CatalogProduct baseProduct,
    required List<
      ({
        String value,
        String label,
        CatalogProduct resolvedProduct,
        String? variantLabel,
        OrderItem? cartItem,
      })
    >
    options,
    required VoidCallback onSelectPack,
  }) {
    return ListView.separated(
      shrinkWrap: true,
      padding: const EdgeInsets.only(top: 10, bottom: 8),
      itemCount: options.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (ctx, idx) {
        final opt = options[idx];
        final prod = opt.resolvedProduct;
        final item = opt.cartItem;
        final hasOrder = item != null && item.totalUnits > 0;
        final stock = OrderCatalogService.getLiveStock(
          prod.id,
          variantLabel: opt.variantLabel,
        );
        final stockLabel = stock == stock.roundToDouble()
            ? '${stock.toInt()}'
            : stock.toStringAsFixed(2);
        return Material(
          key: ValueKey('modal_pack_item_${opt.value}'),
          color: hasOrder ? const Color(0xFFF0FDF4) : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: hasOrder
                  ? const Color(0xFF86EFAC)
                  : const Color(0xFFE2E8F0),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _applyPackSelection(
              group: group,
              baseProduct: baseProduct,
              val: opt.value,
              onAfterSelect: onSelectPack,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              child: Row(
                children: [
                  SizedBox(
                    width: 40,
                    height: 40,
                    child: _buildProductImage(
                      prod,
                      iconSize: 22,
                      fit: BoxFit.contain,
                      cacheWidth: 120,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                opt.label,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                            ),
                            if (OrderCatalogService.activeForceSaleRuleFor(
                                  firm: prod.firm,
                                  productId: prod.id,
                                  variantLabel: opt.variantLabel,
                                ) !=
                                null) ...[
                              const SizedBox(width: 6),
                              _buildForceSaleNewBadge(
                                key: ValueKey(
                                  'modal_force_sale_tag_${opt.value}',
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'MRP ${_formatRupeeCompact(prod.mrp)} · Sale ₹${prod.saleRateWithGst.toStringAsFixed(2)} · Stk $stockLabel',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: stock > 0
                                ? const Color(0xFF64748B)
                                : const Color(0xFFB91C1C),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (hasOrder)
                    Container(
                      key: ValueKey('modal_pack_qty_${opt.value}'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFDCFCE7),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF86EFAC)),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            _formatCartQtyCompact(item),
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF15803D),
                            ),
                          ),
                          if (item.total > 0)
                            Text(
                              CurrencyFormatter.format(item.total),
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF0F766E),
                              ),
                            ),
                        ],
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Text(
                        '+ Qty',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: _bookingBlue,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _onTabChanged() {
    if (mounted) setState(() {});
  }

  void _initCatalogHierarchy() {
    final companies = OrderCatalogService.getCompanies();
    if (!companies.contains(_selectedCompany)) {
      _selectedCompany = 'All Companies';
    }
  }

  TextEditingController _getCsController(String productId, int val) {
    final existing = _csControllers[productId];
    if (existing != null) return existing;
    final ctrl = TextEditingController(text: val > 0 ? '$val' : '');
    _csControllers[productId] = ctrl;
    return ctrl;
  }

  List<({String code, String label, String shortLabel, int pcsPerUnit})>
  _orderUnitOptionsFor(CatalogProduct product) {
    final outerPcs = product.effectivePcsPerOuter;
    final jarPcs = product.pcsPerJar;
    final pattiPcs = product.pcsPerPatti;
    final unitUpper = product.defaultUnit.trim().isEmpty
        ? 'PCS'
        : product.defaultUnit.trim().toUpperCase();
    return [
      if (outerPcs > 0)
        (
          code: 'OT',
          label: 'Outer ($outerPcs PCS)',
          shortLabel: 'Ot',
          pcsPerUnit: outerPcs,
        ),
      if (jarPcs > 0)
        (
          code: 'JR',
          label: 'Jar ($jarPcs PCS)',
          shortLabel: 'Jr',
          pcsPerUnit: jarPcs,
        ),
      if (pattiPcs > 0)
        (
          code: 'PT',
          label: 'Patti ($pattiPcs PCS)',
          shortLabel: 'Pt',
          pcsPerUnit: pattiPcs,
        ),
      (
        code: 'UT',
        label: '$unitUpper (1 PCS)',
        shortLabel: unitUpper,
        pcsPerUnit: 1,
      ),
    ];
  }

  String _defaultOrderUnitCode({
    required int pcsPerPatti,
    int pcsPerJar = 0,
    required int pcsPerOuter,
  }) {
    if (pcsPerPatti > 0) return 'PT';
    if (pcsPerJar > 0) return 'JR';
    if (pcsPerOuter > 0) return 'OT';
    return 'UT';
  }

  int? _scopedEnteredCases(OrderItem? item) {
    if (item == null) return null;
    return OrderCatalogService.hasQuantityScopedCombo(
      firm: _selectedFirm, productId: item.productId, variantLabel: item.variantLabel,
    ) ? item.cases : null;
  }

  void _seedTierUiState(
    String cartKey,
    int totalUnits, {
    required int unitsPerCase,
    required int pcsPerPatti,
    required int pattiPerOuter,
    required int pcsPerOuter,
    int pcsPerJar = 0,
    bool setQtyControllerText = true,
  }) {
    final effOuter = PackHierarchyHelper.effectivePcsPerOuter(
      pcsPerPatti: pcsPerPatti,
      pattiPerOuter: pattiPerOuter,
      pcsPerOuter: pcsPerOuter,
    );
    if (totalUnits <= 0) {
      _lockedTiersByKey.remove(cartKey);
      _selectedOrderUnitByKey[cartKey] ??= _defaultOrderUnitCode(
        pcsPerPatti: pcsPerPatti,
        pcsPerJar: pcsPerJar,
        pcsPerOuter: effOuter,
      );
      if (setQtyControllerText) {
        _setControllerText(_tierQtyControllers[cartKey], '');
      }
      return;
    }
    final d = PackHierarchyHelper.decomposeTotalUnits(
      totalUnits: totalUnits,
      unitsPerCase: unitsPerCase,
      enteredCases: _scopedEnteredCases(_cart[cartKey]),
      pcsPerPatti: pcsPerPatti,
      pattiPerOuter: pattiPerOuter,
      pcsPerOuter: pcsPerOuter,
      pcsPerJar: pcsPerJar,
    );
    final entries = <({String code, int qty})>[
      if (d.outers > 0) (code: 'OT', qty: d.outers),
      if (d.jars > 0) (code: 'JR', qty: d.jars),
      if (d.pattis > 0) (code: 'PT', qty: d.pattis),
      if (d.units > 0) (code: 'UT', qty: d.units),
    ];
    if (entries.isEmpty) {
      _lockedTiersByKey.remove(cartKey);
      _selectedOrderUnitByKey[cartKey] = _defaultOrderUnitCode(
        pcsPerPatti: pcsPerPatti,
        pcsPerJar: pcsPerJar,
        pcsPerOuter: effOuter,
      );
      if (setQtyControllerText) {
        _setControllerText(_tierQtyControllers[cartKey], '');
      }
      return;
    }
    final locked = <String, int>{};
    for (int i = 0; i < entries.length - 1; i++) {
      locked[entries[i].code] = entries[i].qty;
    }
    if (locked.isEmpty) {
      _lockedTiersByKey.remove(cartKey);
    } else {
      _lockedTiersByKey[cartKey] = locked;
    }
    _selectedOrderUnitByKey[cartKey] = entries.last.code;
    if (setQtyControllerText) {
      _setControllerText(_tierQtyControllers[cartKey], '${entries.last.qty}');
    }
  }

  TextEditingController _getTierQtyController(
    String cartKey,
    CatalogProduct product,
    int totalUnits,
  ) {
    final existing = _tierQtyControllers[cartKey];
    if (existing != null) return existing;
    if (!_selectedOrderUnitByKey.containsKey(cartKey)) {
      _seedTierUiState(
        cartKey,
        totalUnits,
        unitsPerCase: product.unitsPerCase,
        pcsPerPatti: product.pcsPerPatti,
        pattiPerOuter: product.pattiPerOuter,
        pcsPerOuter: product.pcsPerOuter,
        pcsPerJar: product.pcsPerJar,
        setQtyControllerText: false,
      );
    }
    String initText = '';
    if (totalUnits > 0) {
      final d = PackHierarchyHelper.decomposeTotalUnits(
        totalUnits: totalUnits,
        unitsPerCase: product.unitsPerCase,
        enteredCases: _scopedEnteredCases(_cart[cartKey]),
        pcsPerPatti: product.pcsPerPatti,
        pattiPerOuter: product.pattiPerOuter,
        pcsPerOuter: product.pcsPerOuter,
        pcsPerJar: product.pcsPerJar,
      );
      final code =
          _selectedOrderUnitByKey[cartKey] ??
          _defaultOrderUnitCode(
            pcsPerPatti: product.pcsPerPatti,
            pcsPerJar: product.pcsPerJar,
            pcsPerOuter: product.effectivePcsPerOuter,
          );
      final val = switch (code) {
        'CS' => d.cases,
        'OT' => d.outers,
        'JR' => d.jars,
        'PT' => d.pattis,
        _ => d.units,
      };
      if (val > 0) initText = '$val';
    }
    final ctrl = TextEditingController(text: initText);
    _tierQtyControllers[cartKey] = ctrl;
    return ctrl;
  }

  TextEditingController _getUtController(String productId, int val) {
    final existing = _utControllers[productId];
    if (existing != null) return existing;
    final ctrl = TextEditingController(text: val > 0 ? '$val' : '');
    _utControllers[productId] = ctrl;
    return ctrl;
  }

  static void _setControllerText(TextEditingController? ctrl, String next) {
    if (ctrl == null || ctrl.text == next) return;
    ctrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
  }

  double _defaultSchemePctFor(CatalogProduct effective, String cartKey) {
    if (_userOverrodeSchemeKeys.contains(cartKey)) {
      return _schemeByKey[cartKey] ?? 0.0;
    }
    if (_schemeAmtModeKeys.contains(cartKey)) return 0.0;
    // Company Default Scheme % and per-product Design Scheme % (PCS/CV) stay
    // hidden from Salesman Order Booking and calculate automatically in the ERP backend.
    return _schemeByKey[cartKey] ?? 0.0;
  }

  TextEditingController _getSchemeController(String cartKey, double pct) {
    final existing = _schemeControllers[cartKey];
    if (existing != null) {
      if (!_userOverrodeSchemeKeys.contains(cartKey) &&
          !_schemeAmtModeKeys.contains(cartKey)) {
        final expected = _formatNumInput(pct);
        if (existing.text != expected) {
          existing.text = expected;
        }
      }
      return existing;
    }
    final val = _schemeAmtModeKeys.contains(cartKey)
        ? (_schemeCaseAmtByKey[cartKey] ?? 0.0)
        : pct;
    final ctrl = TextEditingController(text: _formatNumInput(val));
    _schemeControllers[cartKey] = ctrl;
    return ctrl;
  }

  TextEditingController _getKgController(String cartKey, double kgVal) {
    final existing = _kgControllers[cartKey];
    if (existing != null) return existing;
    final ctrl = TextEditingController(
      text: GowardhanGheeHelper.formatKg(kgVal),
    );
    _kgControllers[cartKey] = ctrl;
    return ctrl;
  }

  TextEditingController _getMarginController(String cartKey, double marginPct) {
    final existing = _marginControllers[cartKey];
    if (existing != null) return existing;
    final ctrl = TextEditingController(text: _formatNumInput(marginPct));
    _marginControllers[cartKey] = ctrl;
    return ctrl;
  }

  void _syncControllersForProduct(
    String productId,
    int cases,
    int units, {
    double? discountPercent,
    double? schemePerCase,
    double? marginPercent,
    double? kg,
    bool syncSchemeText = false,
    bool syncMarginText = false,
    bool syncKgText = false,
  }) {
    _setControllerText(_csControllers[productId], cases > 0 ? '$cases' : '');
    _setControllerText(_utControllers[productId], units > 0 ? '$units' : '');
    if (syncSchemeText) {
      final schCtrl = _schemeControllers[productId];
      final val = _schemeAmtModeKeys.contains(productId)
          ? (schemePerCase ?? _schemeCaseAmtByKey[productId] ?? 0.0)
          : (discountPercent ?? _schemeByKey[productId] ?? 0.0);
      _setControllerText(schCtrl, _formatNumInput(val));
    }
    if (syncMarginText) {
      final marginCtrl = _marginControllers[productId];
      final mVal = marginPercent ?? _marginByKey[productId] ?? 0.0;
      _setControllerText(marginCtrl, _formatNumInput(mVal));
    }
    if (syncKgText) {
      final kgCtrl = _kgControllers[productId];
      _setControllerText(kgCtrl, GowardhanGheeHelper.formatKg(kg ?? 0.0));
    }
  }

  void _setSchemeMode(
    CatalogProduct baseProduct,
    ProductPackVariant? variant, {
    required bool useCaseAmount,
    VoidCallback? onModeChanged,
  }) {
    final effective = baseProduct.resolveVariant(variant);
    final cartKey = OrderItem.cartKeyFor(baseProduct.id, variant?.label);
    final caseSaleVal = _caseSaleValueFor(effective);

    if (useCaseAmount) {
      if (caseSaleVal <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Sale Rate is ₹0 for this item — enter Scheme in % instead.',
            ),
            behavior: SnackBarBehavior.floating,
            duration: Duration(seconds: 2),
          ),
        );
        return;
      }
      if (_schemeAmtModeKeys.contains(cartKey)) {
        onModeChanged?.call();
        return;
      }
      final curPct =
          _schemeByKey[cartKey] ?? _cart[cartKey]?.discountPercent ?? 0.0;
      final nextAmt = curPct > 0
          ? double.parse(
              OrderItem.caseSchemeFromDiscountPercent(
                discountPercent: curPct,
                rate: effective.rate > 0
                    ? effective.rate
                    : effective.purchaseRate,
                gstPercent: effective.gstPercent,
                unitsPerCase: effective.unitsPerCase,
              ).toStringAsFixed(2),
            )
          : (_schemeCaseAmtByKey[cartKey] ?? 0.0);
      setState(() {
        _schemeAmtModeKeys.add(cartKey);
        if (nextAmt > 0) {
          _schemeCaseAmtByKey[cartKey] = nextAmt;
        } else {
          _schemeCaseAmtByKey.remove(cartKey);
        }
        final existing = _cart[cartKey];
        if (existing != null) {
          _cart[cartKey] = existing.copyWith(schemePerCase: nextAmt);
        }
        _syncControllersForProduct(
          cartKey,
          existing?.cases ?? 0,
          existing?.units ?? 0,
          schemePerCase: nextAmt,
          syncSchemeText: true,
        );
      });
      onModeChanged?.call();
      return;
    }

    if (!_schemeAmtModeKeys.contains(cartKey)) {
      onModeChanged?.call();
      return;
    }
    final curAmt =
        _schemeCaseAmtByKey[cartKey] ?? _cart[cartKey]?.schemePerCase ?? 0.0;
    final nextPct = (curAmt > 0 && caseSaleVal > 0)
        ? OrderItem.discountPercentForCaseScheme(
            schemePerCase: curAmt,
            rate: effective.rate > 0 ? effective.rate : effective.purchaseRate,
            gstPercent: effective.gstPercent,
            unitsPerCase: effective.unitsPerCase,
          )
        : (_schemeByKey[cartKey] ?? _cart[cartKey]?.discountPercent ?? 0.0);
    setState(() {
      _schemeAmtModeKeys.remove(cartKey);
      _schemeCaseAmtByKey.remove(cartKey);
      if (nextPct > 0) {
        _schemeByKey[cartKey] = nextPct;
      } else {
        _schemeByKey.remove(cartKey);
      }
      final existing = _cart[cartKey];
      if (existing != null) {
        _cart[cartKey] = existing.copyWith(
          discountPercent: nextPct,
          schemePerCase: 0.0,
        );
      }
      _syncControllersForProduct(
        cartKey,
        existing?.cases ?? 0,
        existing?.units ?? 0,
        discountPercent: nextPct,
        syncSchemeText: true,
      );
    });
    onModeChanged?.call();
  }

  /// Compact single-symbol toggle badge placed *inside* the Scheme TextField.
  /// Displays `%` when percentage discount mode is active, or `₹` when fixed
  /// case-rate mode is active; tapping switches directly to the other mode.
  Widget _buildSchemeModeToggle(
    String cartKey, {
    required bool isCaseAmtMode,
    required ValueChanged<bool> onSelectMode,
    String keyPrefix = 'order_scheme_mode',
    double height = 38.0,
  }) {
    final targetCaseAmt = !isCaseAmtMode;
    final keySuffix = targetCaseAmt ? 'amt' : 'pct';
    final double badgeH = (height - 6).clamp(30.0, 32.0);
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Tooltip(
        message: isCaseAmtMode
            ? 'Switch Scheme to % discount'
            : 'Switch Scheme to ₹ per case',
        child: SizedBox(
          width: 44,
          height: badgeH,
          child: Material(
            color: isCaseAmtMode
                ? const Color(0xFFB45309)
                : const Color(0xFFD97706),
            borderRadius: BorderRadius.circular(6),
            child: InkWell(
              key: ValueKey('${keyPrefix}_${keySuffix}_$cartKey'),
              onTap: () => onSelectMode(targetCaseAmt),
              borderRadius: BorderRadius.circular(6),
              child: Center(
                child: Text(
                  isCaseAmtMode ? '₹' : '%',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    _notesController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _catalogScrollController.dispose();
    for (final c in _csControllers.values) {
      c.dispose();
    }
    for (final c in _tierQtyControllers.values) {
      c.dispose();
    }
    for (final c in _utControllers.values) {
      c.dispose();
    }
    for (final c in _schemeControllers.values) {
      c.dispose();
    }
    for (final c in _kgControllers.values) {
      c.dispose();
    }
    for (final c in _marginControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  int get _totalCases => _cart.values.fold(0, (sum, i) => sum + i.cases);
  int get _totalUnits => _cart.values.fold(0, (sum, i) => sum + i.units);
  int get _totalAllUnits =>
      _cart.values.fold(0, (sum, i) => sum + i.totalUnits);
  double get _totalKg =>
      _cart.values.fold(0.0, (sum, i) => sum + i.totalWeightKg);
  double get _totalAmount =>
      _cart.values.fold(0.0, (sum, i) => sum + i.subtotal);

  void _updateCartItem(
    CatalogProduct product, {
    ProductPackVariant? variant,
    int? cases,
    int? units,
    int? totalUnitsOverride,
    double? kg,
    double? discountPercent,
    double? schemePerCase,
    double? marginPercent,
    bool syncInputs = false,
    bool syncSchemeText = false,
    bool syncKgText = true,
    bool syncMarginText = false,
  }) {
    setState(() {
      final activeVariant = variant ?? _activeVariantFor(product);
      final effective = product.resolveVariant(activeVariant);
      final cartKey = OrderItem.cartKeyFor(product.id, activeVariant?.label);
      final itemName = _bookingName(product, activeVariant);

      final isGhee = _isGowardhanGheeProduct(
        effective,
        variantLabel: activeVariant?.label,
      );
      final unitsPerKg = isGhee
          ? _gheeUnitsPerKgFor(effective, variantLabel: activeVariant?.label)
          : 0.0;
      final isMultiTier = !isGhee && effective.hasMultiTierPacking;

      final existing = _cart[cartKey];
      late final int rawCases;
      late final int rawUnits;
      final preserveSplit = OrderCatalogService.hasQuantityScopedCombo(
        firm: effective.firm, productId: product.id, variantLabel: activeVariant?.label,
      );
      if (kg != null && unitsPerKg > 0) {
        final conv = GowardhanGheeHelper.unitsFromKg(
          kg: kg,
          unitsPerKg: unitsPerKg,
          unitsPerCase: effective.unitsPerCase,
        );
        rawCases = conv.cases;
        rawUnits = conv.units;
      } else if (totalUnitsOverride != null) {
        final tot = totalUnitsOverride < 0 ? 0 : totalUnitsOverride;
        final upc = effective.unitsPerCase > 0 ? effective.unitsPerCase : 1;
        rawCases = preserveSplit
            ? (int.tryParse(_csControllers[cartKey]?.text ?? '') ?? 0).clamp(0, tot ~/ upc)
            : (upc > 1 ? tot ~/ upc : 0);
        rawUnits = tot - rawCases * upc;
      } else {
        rawCases = cases ?? existing?.cases ?? 0;
        rawUnits = units ?? existing?.units ?? 0;
      }
      final norm = OrderItem.normalizeCaseAndUnits(
        cases: rawCases,
        units: rawUnits,
        unitsPerCase: effective.unitsPerCase,
        preserveLooseUnits: preserveSplit,
      );

      final double resolvedMargin;
      if (isGhee && marginPercent != null) {
        resolvedMargin = marginPercent.clamp(0.0, 99999.0).toDouble();
        if (resolvedMargin > 0) {
          _marginByKey[cartKey] = resolvedMargin;
        } else {
          _marginByKey.remove(cartKey);
        }
      } else if (isGhee) {
        resolvedMargin =
            _marginByKey[cartKey] ?? existing?.gheeMarginPerKg ?? 0.0;
      } else {
        resolvedMargin = 0.0;
      }

      final catalogOrderRate = effective.rate > 0
          ? effective.rate
          : effective.purchaseRate;
      final gheeRev =
          (isGhee && resolvedMargin > 0 && effective.mrp > 0 && unitsPerKg > 0)
          ? GowardhanGheeHelper.reverseFromMarginPerKg(
              mrp: effective.mrp,
              catalogRate: catalogOrderRate,
              gstPercent: effective.gstPercent,
              unitsPerKg: unitsPerKg,
              marginPerKg: resolvedMargin,
            )
          : null;
      final double effectiveOrderRate = gheeRev != null
          ? (gheeRev.rate > 0 ? gheeRev.rate : catalogOrderRate)
          : catalogOrderRate;

      late final double resolvedScheme;
      late final double resolvedCaseAmt;
      if (gheeRev != null) {
        resolvedCaseAmt = 0.0;
        _schemeCaseAmtByKey.remove(cartKey);
        _schemeAmtModeKeys.remove(cartKey);
        resolvedScheme = gheeRev.discountPercent;
      } else if (isGhee && marginPercent != null && resolvedMargin <= 0) {
        resolvedCaseAmt = 0.0;
        _schemeCaseAmtByKey.remove(cartKey);
        _schemeAmtModeKeys.remove(cartKey);
        resolvedScheme = 0.0;
      } else if (schemePerCase != null) {
        _userOverrodeSchemeKeys.add(cartKey);
        resolvedCaseAmt = schemePerCase < 0 ? 0.0 : schemePerCase;
        if (resolvedCaseAmt > 0) {
          _schemeCaseAmtByKey[cartKey] = resolvedCaseAmt;
        } else {
          _schemeCaseAmtByKey.remove(cartKey);
        }
        resolvedScheme = OrderItem.discountPercentForCaseScheme(
          schemePerCase: resolvedCaseAmt,
          rate: effectiveOrderRate,
          gstPercent: effective.gstPercent,
          unitsPerCase: effective.unitsPerCase,
        );
      } else if (discountPercent != null) {
        _userOverrodeSchemeKeys.add(cartKey);
        resolvedScheme = discountPercent.clamp(0.0, 100.0).toDouble();
        resolvedCaseAmt = 0.0;
        _schemeCaseAmtByKey.remove(cartKey);
      } else if (_schemeAmtModeKeys.contains(cartKey)) {
        resolvedCaseAmt =
            _schemeCaseAmtByKey[cartKey] ?? existing?.schemePerCase ?? 0.0;
        resolvedScheme = resolvedCaseAmt > 0
            ? OrderItem.discountPercentForCaseScheme(
                schemePerCase: resolvedCaseAmt,
                rate: effectiveOrderRate,
                gstPercent: effective.gstPercent,
                unitsPerCase: effective.unitsPerCase,
              )
            : (_schemeByKey[cartKey] ?? existing?.discountPercent ?? 0.0);
      } else {
        resolvedCaseAmt = 0.0;
        resolvedScheme = _defaultSchemePctFor(effective, cartKey);
      }

      if (resolvedScheme > 0 &&
          (_userOverrodeSchemeKeys.contains(cartKey) ||
              _schemeAmtModeKeys.contains(cartKey) ||
              gheeRev != null)) {
        _schemeByKey[cartKey] = resolvedScheme;
      } else {
        _schemeByKey.remove(cartKey);
      }

      final resolvedWeightKg = (isGhee && unitsPerKg > 0)
          ? GowardhanGheeHelper.caseWeightKg(
              productName: effective.name,
              unitsPerCase: effective.unitsPerCase,
              packing: activeVariant?.label ?? effective.packing,
              variantLabel: activeVariant?.label,
            )
          : effective.weightKg;

      if (norm.cases <= 0 && norm.units <= 0) {
        _cart.remove(cartKey);
        _syncComboChildrenForParentCart(
          parentProduct: product,
          parentVariant: activeVariant,
          parentEffective: effective,
          parentCartKey: cartKey,
          parentTotalUnits: 0,
        );
      } else {
        final resolvedBackendScheme =
            (gheeRev != null ||
                _userOverrodeSchemeKeys.contains(cartKey) ||
                _schemeAmtModeKeys.contains(cartKey) ||
                resolvedScheme > 0.0001)
            ? 0.0
            : OrderCatalogService.resolveEffectiveSchemePercent(
                firm: effective.firm,
                company: effective.company,
                productId: product.id,
                variantLabel: activeVariant?.label,
                cases: norm.cases,
                units: norm.units,
                unitsPerCase: effective.unitsPerCase,
              );
        _cart[cartKey] = OrderItem(
          productId: product.id,
          productName: itemName,
          company: effective.company,
          category: effective.category,
          subcategory: effective.subcategory,
          packing: activeVariant?.label ?? effective.packing,
          rate: effectiveOrderRate,
          gstPercent: effective.gstPercent,
          discountPercent: resolvedScheme,
          backendSchemePercent: resolvedBackendScheme,
          schemePerCase: resolvedCaseAmt,
          gheeMarginPerKg: resolvedMargin,
          quantity: norm.totalUnits,
          unit: effective.defaultUnit,
          cases: norm.cases,
          units: norm.units,
          unitsPerCase: effective.unitsPerCase,
          pcsPerPatti: effective.pcsPerPatti,
          pattiPerOuter: effective.pattiPerOuter,
          pcsPerOuter: effective.effectivePcsPerOuter,
          pcsPerJar: effective.pcsPerJar,
          weightKg: resolvedWeightKg,
          photoUrl: effective.photoUrl,
          photoBase64: effective.photoBase64,
          variantLabel: activeVariant?.label,
        );
        _syncComboChildrenForParentCart(
          parentProduct: product,
          parentVariant: activeVariant,
          parentEffective: effective,
          parentCartKey: cartKey,
          parentTotalUnits: norm.totalUnits,
        );
      }
      final derivedKg = (isGhee && unitsPerKg > 0 && norm.totalUnits > 0)
          ? GowardhanGheeHelper.kgFromUnits(
              totalUnits: norm.totalUnits,
              unitsPerKg: unitsPerKg,
            )
          : 0.0;
      final bool autoSyncScheme =
          !_userOverrodeSchemeKeys.contains(cartKey) &&
          !_schemeAmtModeKeys.contains(cartKey);
      if (syncInputs ||
          syncSchemeText ||
          autoSyncScheme ||
          syncMarginText ||
          syncKgText ||
          kg != null ||
          (!isMultiTier &&
              (norm.cases != rawCases || norm.units != rawUnits))) {
        _syncControllersForProduct(
          cartKey,
          norm.cases,
          norm.units,
          discountPercent: resolvedScheme,
          schemePerCase: resolvedCaseAmt,
          marginPercent: resolvedMargin,
          kg: derivedKg,
          syncSchemeText: syncSchemeText || autoSyncScheme,
          syncMarginText: syncMarginText,
          syncKgText: syncKgText && kg == null,
        );
      }
    });
  }

  void _syncComboChildrenForParentCart({
    required CatalogProduct parentProduct,
    required ProductPackVariant? parentVariant,
    required CatalogProduct parentEffective,
    required String parentCartKey,
    required int parentTotalUnits,
  }) {
    final existingChildren = _cart.values
        .where((it) => it.comboParentKey == parentCartKey)
        .toList();
    if (parentTotalUnits <= 0) {
      for (final c in existingChildren) {
        _cart.remove(c.cartKey);
      }
      _dismissedComboChildKeys.removeWhere(
        (k) => k.startsWith('$parentCartKey::'),
      );
      return;
    }

    final rules = OrderCatalogService.findComboRulesFor(
      firm: parentEffective.firm,
      parentProductId: parentProduct.id,
      parentVariantLabel: parentVariant?.label,
    );
    final desiredByBaseKey =
        <
          String,
          ({
            ParentChildComboChild child,
            CatalogProduct? childProduct,
            ProductPackVariant? childVariant,
            int totalUnits,
            int cases,
            int units,
            int unitsPerCase,
          })
        >{};

    for (final rule in rules) {
      final grants = rule.computeGrants(
        parentTotalUnits: parentTotalUnits,
        parentUnitsPerCase: parentEffective.unitsPerCase,
        parentCases: _cart[parentCartKey]?.cases ?? 0,
        parentLooseUnits: _cart[parentCartKey]?.units ?? 0,
        parentPcsPerPatti: parentEffective.pcsPerPatti,
        lookupProduct: OrderCatalogService.findProductById,
      );
      for (final g in grants) {
        final childBaseKey = OrderItem.cartKeyFor(
          g.child.childProductId,
          g.childVariant?.label ?? g.child.childVariantLabel,
        );
        if (_dismissedComboChildKeys.contains(
          '$parentCartKey::$childBaseKey',
        )) {
          continue;
        }
        final prev = desiredByBaseKey[childBaseKey];
        if (prev == null) {
          desiredByBaseKey[childBaseKey] = g;
        } else {
          final sum = prev.totalUnits + g.totalUnits;
          final upc = prev.unitsPerCase > 0 ? prev.unitsPerCase : 1;
          desiredByBaseKey[childBaseKey] = (
            child: prev.child,
            childProduct: prev.childProduct,
            childVariant: prev.childVariant,
            totalUnits: sum,
            cases: upc > 1 ? sum ~/ upc : 0,
            units: upc > 1 ? sum % upc : sum,
            unitsPerCase: upc,
          );
        }
      }
    }

    final desiredCartKeys = <String>{};
    for (final entry in desiredByBaseKey.entries) {
      final g = entry.value;
      final prod = g.childProduct;
      final resolved = prod?.resolveVariant(g.childVariant);
      final variantLabel = g.childVariant?.label ?? g.child.childVariantLabel;
      final childCartKey = OrderItem.cartKeyFor(
        prod?.id ?? g.child.childProductId,
        variantLabel,
        null,
        parentCartKey,
      );
      desiredCartKeys.add(childCartKey);
      final childName = prod != null
          ? (variantLabel != null && variantLabel.isNotEmpty
                ? '${prod.name} ($variantLabel)'
                : prod.name)
          : g.child.childProductName;
      final childRate = g.child.isFree
          ? 0.0
          : (resolved != null
                ? (resolved.rate > 0 ? resolved.rate : resolved.purchaseRate)
                : 0.0);
      final childGst = g.child.isFree ? 0.0 : (resolved?.gstPercent ?? 0.0);
      const childSchemePct = 0.0;
      final childBackendSchemePct = (g.child.isFree || resolved == null)
          ? 0.0
          : OrderCatalogService.resolveEffectiveSchemePercent(
              firm: resolved.firm,
              company: resolved.company,
              productId: resolved.id,
              variantLabel: variantLabel,
              cases: g.cases,
              units: g.units,
              unitsPerCase: g.unitsPerCase,
            );
      _cart[childCartKey] = OrderItem(
        productId: prod?.id ?? g.child.childProductId,
        productName: childName,
        company: resolved?.company ?? parentEffective.company,
        category: resolved?.category ?? 'General',
        subcategory: resolved?.subcategory ?? 'General',
        packing: resolved?.packing ?? variantLabel ?? '',
        rate: childRate,
        gstPercent: childGst,
        discountPercent: childSchemePct,
        backendSchemePercent: childBackendSchemePct,
        quantity: g.totalUnits,
        unit: resolved?.defaultUnit ?? 'Pcs',
        cases: g.cases,
        units: g.units,
        unitsPerCase: g.unitsPerCase,
        pcsPerPatti: resolved?.pcsPerPatti ?? 0,
        pattiPerOuter: resolved?.pattiPerOuter ?? 0,
        pcsPerOuter: resolved?.effectivePcsPerOuter ?? 0,
        pcsPerJar: resolved?.pcsPerJar ?? 0,
        weightKg: resolved?.weightKg ?? 0.0,
        photoUrl: resolved?.photoUrl,
        photoBase64: resolved?.photoBase64,
        variantLabel: variantLabel,
        isFreeGift: g.child.isFree,
        comboParentKey: parentCartKey,
      );
    }

    for (final oldChild in existingChildren) {
      if (!desiredCartKeys.contains(oldChild.cartKey)) {
        _cart.remove(oldChild.cartKey);
      }
    }
  }

  Future<void> _openAddProduct() async {
    final cur = context.read<AuthProvider>().currentUser;
    final canManageStock =
        cur?.isSuperAdmin == true || cur?.canAccessBillingErp == true;
    final allCompanies = OrderCatalogService.getCompanies();
    String? activeInitialCompany;
    if (_expandedCompanies.length == 1) {
      final onlyKey = _expandedCompanies.first;
      for (final c in allCompanies) {
        if (c.trim().toLowerCase() == onlyKey) {
          activeInitialCompany = c;
          break;
        }
      }
    }
    final added = await showDialog<CatalogProduct>(
      context: context,
      builder: (_) => AddProductDialog(
        initialFirm: _selectedFirm,
        initialCompany: activeInitialCompany,
        enableSchemeAndStock: canManageStock,
      ),
    );
    if (added != null) {
      setState(() {
        _selectedFirm = added.firm;
        _selectedCompany = added.company;
        final compKey = added.company.trim().toLowerCase();
        if (compKey.isNotEmpty) {
          _expandedCompanies
            ..clear()
            ..add(compKey);
        }
      });
    }
  }

  /// Shared MRP / Sale Rate / Net Rate / Active Scheme / Live Stock pills
  /// for Order cards & detail modal (omits GST%, Margin & Unit Price on Order screen).
  Widget _buildOrderPriceBadges(
    CatalogProduct prod, {
    bool dense = true,
    double activeSchemePct = 0.0,
    double activeSchemePerCase = 0.0,
    bool isCaseAmtMode = false,
    double activeMarginPct = 0.0,
    String? variantLabelOverride,
  }) {
    final variantLabel =
        variantLabelOverride ?? (prod.hasVariants ? prod.packing : null);
    final isGhee = _isGowardhanGheeProduct(prod, variantLabel: variantLabel);
    final isMultiTier = !isGhee && prod.hasMultiTierPacking;
    final gheeUpk = isGhee
        ? _gheeUnitsPerKgFor(prod, variantLabel: variantLabel)
        : 0.0;
    final catalogRate = prod.rate > 0 ? prod.rate : prod.purchaseRate;
    final hasGheeMargin =
        isGhee && activeMarginPct > 0 && prod.mrp > 0 && gheeUpk > 0;
    final gheeRev = hasGheeMargin
        ? GowardhanGheeHelper.reverseFromMarginPerKg(
            mrp: prod.mrp,
            catalogRate: catalogRate,
            gstPercent: prod.gstPercent,
            unitsPerKg: gheeUpk,
            marginPerKg: activeMarginPct,
          )
        : (
            rate: 0.0,
            discountPercent: 0.0,
            netBottleWithGst: 0.0,
            netPerKgWithGst: 0.0,
          );
    final baseStock = OrderCatalogService.getBaseStock(
      prod.id,
      variantLabel: variantLabel,
    );
    final liveStock = OrderCatalogService.getLiveStock(
      prod.id,
      variantLabel: variantLabel,
    );
    final displaySaleRate = prod.saleRateWithGst;
    final caseSaleVal = _caseSaleValueFor(prod);
    final effectiveDiscountPct = isCaseAmtMode && activeSchemePerCase > 0
        ? OrderItem.discountPercentForCaseScheme(
            schemePerCase: activeSchemePerCase,
            rate: prod.rate > 0 ? prod.rate : prod.purchaseRate,
            gstPercent: prod.gstPercent,
            unitsPerCase: prod.unitsPerCase,
          )
        : activeSchemePct.clamp(0.0, 100.0).toDouble();
    final effectiveCaseRate = activeSchemePerCase > 0
        ? activeSchemePerCase
        : caseSaleVal * (1.0 - (effectiveDiscountPct / 100.0));
    final netRate = prod.unitsPerCase > 0
        ? effectiveCaseRate / prod.unitsPerCase
        : displaySaleRate * (1.0 - (effectiveDiscountPct / 100.0));
    final showNetRate =
        !hasGheeMargin &&
        displaySaleRate > 0 &&
        effectiveDiscountPct > 0 &&
        netRate < displaySaleRate - 0.005;
    final showLiveScheme =
        !isGhee &&
        (activeSchemePct > 0 || (isCaseAmtMode && activeSchemePerCase > 0));
    final showStock =
        baseStock > 0 ||
        liveStock > 0 ||
        prod.stock > 0 ||
        prod.hasBatches ||
        prod.availability == 'Out of Stock' ||
        OrderCatalogService.customProducts.any((c) => c.id == prod.id);
    final hasAny =
        prod.mrp > 0 ||
        displaySaleRate > 0 ||
        hasGheeMargin ||
        gheeUpk > 0 ||
        isMultiTier ||
        prod.scheme.trim().isNotEmpty ||
        showLiveScheme ||
        showStock;
    if (!hasAny) return const SizedBox.shrink();

    final padH = dense ? 7.0 : 10.0;
    final padV = dense ? 2.0 : 4.0;
    final radius = dense ? 4.0 : 6.0;
    final fontSize = dense ? 11.0 : 12.0;
    final smallFont = dense ? 10.0 : 11.5;
    final stockStr = liveStock == liveStock.roundToDouble()
        ? '${liveStock.toInt()}'
        : liveStock.toStringAsFixed(2);

    String? liveSchemeLabel;
    if (showLiveScheme) {
      final effCaseAmt = activeSchemePerCase > 0
          ? activeSchemePerCase
          : (caseSaleVal > 0
                ? caseSaleVal * (1.0 - (activeSchemePct / 100.0))
                : 0.0);
      if (isCaseAmtMode && effCaseAmt > 0) {
        liveSchemeLabel = activeSchemePct > 0
            ? 'Case ${_formatRupeeCompact(effCaseAmt)}/CS • Disc ${_formatPercentLabel(activeSchemePct)}'
            : 'Case ${_formatRupeeCompact(effCaseAmt)}/CS • 0% Disc';
      } else if (activeSchemePct > 0) {
        liveSchemeLabel = effCaseAmt > 0
            ? 'Scheme: ${_formatPercentLabel(activeSchemePct)} (${_formatRupeeCompact(effCaseAmt)}/CS)'
            : 'Scheme: ${_formatPercentLabel(activeSchemePct)}';
      }
    }

    return Wrap(
      spacing: dense ? 6 : 8,
      runSpacing: dense ? 4 : 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (prod.mrp > 0)
          Container(
            padding: EdgeInsets.symmetric(horizontal: padH, vertical: padV),
            decoration: BoxDecoration(
              color: const Color(0xFFE0F2FE),
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: const Color(0xFF7DD3FC)),
            ),
            child: Text(
              'MRP ₹${prod.mrp == prod.mrp.roundToDouble() ? '${prod.mrp.toInt()}' : prod.mrp.toStringAsFixed(2)}',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: fontSize,
                color: const Color(0xFF0369A1),
              ),
            ),
          ),
        if (!hasGheeMargin && displaySaleRate > 0)
          Container(
            padding: EdgeInsets.symmetric(horizontal: padH, vertical: padV),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF7ED),
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: const Color(0xFFFDBA74)),
            ),
            child: Text(
              'Sale Rate ${displaySaleRate.toStringAsFixed(2)}',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: fontSize,
                color: const Color(0xFFC2410C),
              ),
            ),
          ),
        if (hasGheeMargin && gheeRev.netBottleWithGst > 0) ...[
          Container(
            padding: EdgeInsets.symmetric(horizontal: padH, vertical: padV),
            decoration: BoxDecoration(
              color: const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: const Color(0xFF86EFAC)),
            ),
            child: Text(
              'Net ₹${gheeRev.netBottleWithGst.toStringAsFixed(2)}/btl (${_formatRupeeCompact(gheeRev.netPerKgWithGst)}/KG)',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: fontSize,
                color: const Color(0xFF15803D),
              ),
            ),
          ),
          Container(
            padding: EdgeInsets.symmetric(
              horizontal: dense ? 6 : 9,
              vertical: padV,
            ),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF3C7),
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: const Color(0xFFFCD34D)),
            ),
            child: Text(
              gheeRev.discountPercent > 0
                  ? 'Margin ₹${_formatNumInput(activeMarginPct)}/kg • Disc ${_formatPercentLabel(gheeRev.discountPercent)}'
                  : 'Margin ₹${_formatNumInput(activeMarginPct)}/kg • Ex-GST ₹${RatePrecision.format(gheeRev.rate)}',
              style: TextStyle(
                fontSize: smallFont,
                fontWeight: FontWeight.w800,
                color: const Color(0xFFB45309),
              ),
            ),
          ),
        ],
        if (isMultiTier)
          Container(
            padding: EdgeInsets.symmetric(horizontal: padH, vertical: padV),
            decoration: BoxDecoration(
              color: const Color(0xFFEEF2FF),
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: const Color(0xFFC7D2FE)),
            ),
            child: Text(
              [
                if (prod.pcsPerPatti > 0) '1 Pt=${prod.pcsPerPatti} PCS',
                if (prod.pcsPerJar > 0) '1 Jr=${prod.pcsPerJar} PCS',
                if (prod.effectivePcsPerOuter > 0)
                  '1 Ot=${prod.effectivePcsPerOuter} PCS',
              ].join(' • '),
              style: TextStyle(
                fontSize: smallFont,
                fontWeight: FontWeight.w700,
                color: const Color(0xFF3730A3),
              ),
            ),
          ),
        if (isGhee && gheeUpk > 0 && !hasGheeMargin)
          Container(
            padding: EdgeInsets.symmetric(horizontal: padH, vertical: padV),
            decoration: BoxDecoration(
              color: const Color(0xFFF0FDFA),
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: const Color(0xFF99F6E4)),
            ),
            child: Text(
              '1 KG = ${GowardhanGheeHelper.formatUnitsPerKg(gheeUpk)} ${prod.defaultUnit}',
              style: TextStyle(
                fontSize: smallFont,
                fontWeight: FontWeight.w700,
                color: const Color(0xFF0F766E),
              ),
            ),
          ),
        if (showNetRate)
          Container(
            padding: EdgeInsets.symmetric(horizontal: padH, vertical: padV),
            decoration: BoxDecoration(
              color: const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: const Color(0xFF86EFAC)),
            ),
            child: Text(
              'Net Rate ${netRate.toStringAsFixed(2)}',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: fontSize,
                color: const Color(0xFF15803D),
              ),
            ),
          ),
        if (liveSchemeLabel != null)
          Container(
            padding: EdgeInsets.symmetric(
              horizontal: dense ? 6 : 9,
              vertical: padV,
            ),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF3C7),
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: const Color(0xFFFCD34D)),
            ),
            child: Text(
              liveSchemeLabel,
              style: TextStyle(
                fontSize: smallFont,
                fontWeight: FontWeight.w800,
                color: const Color(0xFFB45309),
              ),
            ),
          )
        else if (prod.scheme.trim().isNotEmpty)
          Container(
            padding: EdgeInsets.symmetric(
              horizontal: dense ? 6 : 9,
              vertical: padV,
            ),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF3C7),
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: const Color(0xFFFCD34D)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.local_offer_rounded,
                  size: dense ? 10.5 : 13,
                  color: const Color(0xFFB45309),
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    'Scheme: ${prod.schemeDisplayLabel}',
                    maxLines: dense ? 2 : null,
                    overflow: dense
                        ? TextOverflow.ellipsis
                        : TextOverflow.visible,
                    style: TextStyle(
                      fontSize: smallFont,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFFB45309),
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (showStock)
          Container(
            padding: EdgeInsets.symmetric(
              horizontal: dense ? 6 : 9,
              vertical: padV,
            ),
            decoration: BoxDecoration(
              color: liveStock > 0
                  ? const Color(0xFFDCFCE7)
                  : const Color(0xFFFEE2E2),
              borderRadius: BorderRadius.circular(radius),
            ),
            child: Text(
              dense
                  ? 'Stock: $stockStr'
                  : 'Stock: $stockStr ${prod.defaultUnit}',
              style: TextStyle(
                fontSize: smallFont,
                fontWeight: FontWeight.w700,
                color: liveStock > 0
                    ? const Color(0xFF15803D)
                    : const Color(0xFFB91C1C),
              ),
            ),
          ),
      ],
    );
  }

  void _toggleCompanyExpanded(String company) {
    _searchFocusNode.unfocus();
    final compKey = company.trim().toLowerCase();
    final wasExpanded = _expandedCompanies.contains(compKey);
    final prevExpandedKey = _expandedCompanies.isEmpty
        ? null
        : _expandedCompanies.first;
    final prevIdx = prevExpandedKey == null
        ? -1
        : _visibleCompanyOrder.indexOf(prevExpandedKey);
    final targetIdx = _visibleCompanyOrder.indexOf(compKey);

    setState(() {
      if (wasExpanded) {
        _expandedCompanies.remove(compKey);
      } else {
        _expandedCompanies
          ..clear()
          ..add(compKey);
      }
    });

    if (!wasExpanded &&
        prevIdx != -1 &&
        targetIdx != -1 &&
        prevIdx < targetIdx &&
        _catalogScrollController.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_catalogScrollController.hasClients) return;
        final pos = _catalogScrollController.position;
        final estimatedOffset = (8.0 + targetIdx * 68.0 - 8.0)
            .clamp(0.0, pos.maxScrollExtent)
            .toDouble();
        _catalogScrollController.jumpTo(estimatedOffset);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final ctx = _companyHeaderKeys[compKey]?.currentContext;
          if (ctx != null) {
            Scrollable.ensureVisible(
              ctx,
              alignment: 0.0,
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOut,
            );
          }
        });
      });
    }
  }

  Widget _buildCompanyAccordionHeader(_CompanyHeaderRowEntry entry) {
    final isManas =
        entry.firm?.toLowerCase() == OrderCatalogService.manas.toLowerCase();
    final accentColor = isManas ? const Color(0xFF0F766E) : _bookingBlue;
    final words = entry.company
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    final initials = words.length >= 2
        ? '${words[0][0]}${words[1][0]}'.toUpperCase()
        : (entry.company.trim().length >= 2
              ? entry.company.trim().substring(0, 2).toUpperCase()
              : entry.company.trim().toUpperCase());

    return Material(
      key: ValueKey('order_company_header_${entry.company}'),
      color: entry.isExpanded
          ? accentColor.withValues(alpha: 0.06)
          : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: entry.isExpanded
              ? accentColor.withValues(alpha: 0.55)
              : const Color(0xFFCBD5E1),
          width: entry.isExpanded ? 1.3 : 1.0,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _toggleCompanyExpanded(entry.company),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: entry.isExpanded
                      ? accentColor
                      : accentColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  initials,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: entry.isExpanded ? Colors.white : accentColor,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      entry.company,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Wrap(
                      spacing: 8,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '${entry.groups.length} ${entry.groups.length == 1 ? 'group' : 'groups'}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF64748B),
                          ),
                        ),
                        if (entry.groups.any(
                          OrderCatalogService.isForceSaleActiveForGroup,
                        ))
                          _buildForceSaleNewBadge(
                            key: ValueKey(
                              'order_company_force_sale_tag_${entry.company}',
                            ),
                          ),
                        if (entry.orderedQty > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFDCFCE7),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '✓ ${entry.orderedQty} UT · ${CurrencyFormatter.format(entry.orderedTotal)}',
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF15803D),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                entry.isExpanded
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                size: 22,
                color: entry.isExpanded ? accentColor : const Color(0xFF64748B),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCompactGroupCard(List<OrderProductGroup> groups, int index) {
    final group = groups[index];
    final base = _activeSkuForGroup(group);
    final variant = _activeVariantFor(base);
    final product = base.resolveVariant(variant);
    final skuIds = group.skus.map((s) => s.id).toSet();
    final selected = _cart.values
        .where((item) => skuIds.contains(item.productId) && !item.isFreeGift)
        .toList();
    final hasQuantity = selected.isNotEmpty;
    final stock = OrderCatalogService.getLiveStock(
      product.id,
      variantLabel: variant?.label,
    );
    final stockLabel = stock == stock.roundToDouble()
        ? '${stock.toInt()}'
        : stock.toStringAsFixed(2);
    final quantity = selected.fold<int>(
      0,
      (sum, item) => sum + item.totalUnits,
    );
    final total = selected.fold<double>(0, (sum, item) => sum + item.total);
    final packCount = group.skus.fold<int>(
      0,
      (sum, sku) => sum + max(1, sku.variants.length),
    );
    return Material(
      key: ValueKey('order_compact_product_${group.groupKey}'),
      color: hasQuantity ? const Color(0xFFF0FDF4) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: hasQuantity
              ? const Color(0xFF86EFAC)
              : const Color(0xFFE2E8F0),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          _searchFocusNode.unfocus();
          _showProductDetailSheet(groups, index);
        },
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: packCount > 1
                                ? const Color(0xFFEFF6FF)
                                : const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            packCount > 1
                                ? '$packCount packs'
                                : '${product.unitsPerCase} UT/CS',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: packCount > 1
                                  ? _bookingBlue
                                  : const Color(0xFF475569),
                            ),
                          ),
                        ),
                      ),
                      if (OrderCatalogService.isForceSaleActiveForGroup(
                        group,
                      )) ...[
                        const SizedBox(width: 4),
                        _buildForceSaleNewBadge(
                          key: ValueKey(
                            'order_force_sale_tag_${group.groupKey}',
                          ),
                        ),
                      ],
                      const Spacer(),
                      Icon(
                        hasQuantity
                            ? Icons.edit_outlined
                            : Icons.chevron_right_rounded,
                        size: 16,
                        color: _bookingBlue,
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Center(
                    child: SizedBox(
                      height: 48,
                      child: _buildProductImage(product, fit: BoxFit.contain),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    group.hasCustomOrderGroup
                        ? group.title
                        : _bookingName(base, variant),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: group.hasCustomOrderGroup ? 12.5 : 12,
                      height: 1.2,
                      fontWeight: group.hasCustomOrderGroup
                          ? FontWeight.w800
                          : FontWeight.w700,
                      color: const Color(0xFF0F172A),
                    ),
                  ),
                  if (group.hasCustomOrderGroup &&
                      _searchQuery.trim().isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      _bookingName(base, variant),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 1,
                    children: [
                      Text(
                        'MRP ${_formatRupeeCompact(product.mrp)}',
                        style: const TextStyle(
                          fontSize: 10,
                          color: Color(0xFF64748B),
                        ),
                      ),
                      Text(
                        'Sale ₹${product.saleRateWithGst.toStringAsFixed(2)}',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFC2410C),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Stock $stockLabel',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: stock > 0
                          ? const Color(0xFF15803D)
                          : const Color(0xFFB91C1C),
                    ),
                  ),
                  if (hasQuantity) ...[
                    const SizedBox(height: 5),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFDCFCE7),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '✓ $quantity UT',
                              key: ValueKey(
                                'order_compact_quantity_${group.groupKey}',
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF15803D),
                              ),
                            ),
                          ),
                          Text(
                            CurrencyFormatter.format(total),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F766E),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Product entry with intentional navigation and live cart updates.
  void _showProductDetailSheet(
    List<OrderProductGroup> groupList,
    int initialIndex,
  ) {
    int currentIndex = initialIndex;
    final currentGroup = groupList[currentIndex];
    final currentProd = _activeSkuForGroup(currentGroup);
    final initVariant = _activeVariantFor(currentProd);
    final initKey = OrderItem.cartKeyFor(currentProd.id, initVariant?.label);
    final initProdResolved = currentProd.resolveVariant(initVariant);
    final initIsGhee = _isGowardhanGheeProduct(
      initProdResolved,
      variantLabel: initVariant?.label,
    );
    final initIsMultiTier = !initIsGhee && initProdResolved.hasMultiTierPacking;
    if (initIsMultiTier && !_selectedOrderUnitByKey.containsKey(initKey)) {
      _seedTierUiState(
        initKey,
        _cart[initKey]?.totalUnits ?? 0,
        unitsPerCase: initProdResolved.unitsPerCase,
        pcsPerPatti: initProdResolved.pcsPerPatti,
        pattiPerOuter: initProdResolved.pattiPerOuter,
        pcsPerOuter: initProdResolved.pcsPerOuter,
        pcsPerJar: initProdResolved.pcsPerJar,
        setQtyControllerText: false,
      );
    }
    final csModalCtrl = TextEditingController(
      text: (_cart[initKey]?.cases ?? 0) > 0 ? '${_cart[initKey]!.cases}' : '',
    );
    final utModalCtrl = TextEditingController(
      text: (_cart[initKey]?.units ?? 0) > 0 ? '${_cart[initKey]!.units}' : '',
    );
    final tierQtyModalCtrl = TextEditingController(
      text: initIsMultiTier
          ? (_getTierQtyController(
              initKey,
              initProdResolved,
              _cart[initKey]?.totalUnits ?? 0,
            ).text)
          : '',
    );
    final initScheme =
        _cart[initKey]?.discountPercent ??
        _defaultSchemePctFor(initProdResolved, initKey);
    final initIsAmtMode = _schemeAmtModeKeys.contains(initKey);
    final schemeModalCtrl = TextEditingController(
      text: _formatNumInput(
        initIsAmtMode
            ? (_schemeCaseAmtByKey[initKey] ??
                  _cart[initKey]?.schemePerCase ??
                  0.0)
            : initScheme,
      ),
    );

    final initMargin =
        _cart[initKey]?.gheeMarginPerKg ?? _marginByKey[initKey] ?? 0.0;
    final initUpk = initIsGhee
        ? _gheeUnitsPerKgFor(initProdResolved, variantLabel: initVariant?.label)
        : 0.0;
    final initKg = initUpk > 0 && (_cart[initKey]?.totalUnits ?? 0) > 0
        ? GowardhanGheeHelper.kgFromUnits(
            totalUnits: _cart[initKey]!.totalUnits,
            unitsPerKg: initUpk,
          )
        : 0.0;
    final kgModalCtrl = TextEditingController(
      text: GowardhanGheeHelper.formatKg(initKg),
    );
    final marginModalCtrl = TextEditingController(
      text: _formatNumInput(initMargin),
    );

    void loadGroup(OrderProductGroup g) {
      final p = _activeSkuForGroup(g);
      final av = _activeVariantFor(p);
      final eff = p.resolveVariant(av);
      final k = OrderItem.cartKeyFor(p.id, av?.label);
      final existing = _cart[k];
      final upk = _isGowardhanGheeProduct(eff, variantLabel: av?.label)
          ? _gheeUnitsPerKgFor(eff, variantLabel: av?.label)
          : 0.0;
      final isMulti = upk <= 0 && eff.hasMultiTierPacking;
      csModalCtrl.text = (existing?.cases ?? 0) > 0 ? '${existing!.cases}' : '';
      utModalCtrl.text = (existing?.units ?? 0) > 0 ? '${existing!.units}' : '';
      if (isMulti) {
        if (!_selectedOrderUnitByKey.containsKey(k)) {
          _seedTierUiState(
            k,
            existing?.totalUnits ?? 0,
            unitsPerCase: eff.unitsPerCase,
            pcsPerPatti: eff.pcsPerPatti,
            pattiPerOuter: eff.pattiPerOuter,
            pcsPerOuter: eff.pcsPerOuter,
            pcsPerJar: eff.pcsPerJar,
            setQtyControllerText: false,
          );
        }
        tierQtyModalCtrl.text = _getTierQtyController(
          k,
          eff,
          existing?.totalUnits ?? 0,
        ).text;
      } else {
        tierQtyModalCtrl.text = '';
      }
      final isAmt = _schemeAmtModeKeys.contains(k);
      schemeModalCtrl.text = _formatNumInput(
        isAmt
            ? (_schemeCaseAmtByKey[k] ?? existing?.schemePerCase ?? 0.0)
            : (existing?.discountPercent ?? _defaultSchemePctFor(eff, k)),
      );
      marginModalCtrl.text = _formatNumInput(
        existing?.gheeMarginPerKg ?? _marginByKey[k] ?? 0.0,
      );
      kgModalCtrl.text = (upk > 0 && (existing?.totalUnits ?? 0) > 0)
          ? GowardhanGheeHelper.formatKg(
              GowardhanGheeHelper.kgFromUnits(
                totalUnits: existing!.totalUnits,
                unitsPerKg: upk,
              ),
            )
          : '';
    }

    bool isMultiPackGroup(OrderProductGroup g) {
      final sku = _activeSkuForGroup(g);
      final av = _activeVariantFor(sku);
      final data = _packSelectorData(
        group: g,
        baseProduct: sku,
        activeVariant: av,
      );
      return data != null && data.options.length > 1;
    }

    bool showingPackList = isMultiPackGroup(currentGroup);
    double swipeDistance = 0;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _OrderProductDetailContent(
        controllers: [
          csModalCtrl,
          tierQtyModalCtrl,
          utModalCtrl,
          schemeModalCtrl,
          kgModalCtrl,
          marginModalCtrl,
        ],
        child: StatefulBuilder(
          builder: (dlgCtx, setModalState) {
            final currentGroup = groupList[currentIndex];
            final baseProd = _activeSkuForGroup(currentGroup);
            final activeVariant = _activeVariantFor(baseProd);
            final prod = baseProd.resolveVariant(activeVariant);
            final modalCartKey = OrderItem.cartKeyFor(
              baseProd.id,
              activeVariant?.label,
            );
            final packData = _packSelectorData(
              group: currentGroup,
              baseProduct: baseProd,
              activeVariant: activeVariant,
            );
            final hasMultiplePacks =
                packData != null && packData.options.length > 1;
            final showListNow = showingPackList && hasMultiplePacks;
            void moveProduct(int direction) {
              final next = currentIndex + direction;
              if (next < 0 || next >= groupList.length) return;
              FocusScope.of(dlgCtx).unfocus();
              setModalState(() {
                currentIndex = next;
                loadGroup(groupList[currentIndex]);
                showingPackList = isMultiPackGroup(groupList[currentIndex]);
              });
            }

            final groupOrderedCount = hasMultiplePacks
                ? packData.options
                      .where((o) => (o.cartItem?.totalUnits ?? 0) > 0)
                      .length
                : 0;
            final groupOrderedTotal = hasMultiplePacks
                ? packData.options.fold<double>(
                    0.0,
                    (sum, o) => sum + (o.cartItem?.total ?? 0.0),
                  )
                : 0.0;

            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(dlgCtx).viewInsets.bottom,
              ),
              child: Container(
                key: const ValueKey('order_product_detail'),
                constraints: BoxConstraints(
                  maxHeight: max(
                    180,
                    MediaQuery.sizeOf(dlgCtx).height -
                        MediaQuery.viewInsetsOf(dlgCtx).bottom -
                        MediaQuery.paddingOf(dlgCtx).top -
                        16,
                  ),
                ),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                ),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Header with prev arrow, product/group name, next arrow, close
                    Row(
                      children: [
                        IconButton(
                          key: const ValueKey('order_detail_previous'),
                          tooltip: 'Previous product',
                          onPressed: currentIndex > 0
                              ? () => moveProduct(-1)
                              : null,
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                showListNow || currentGroup.hasCustomOrderGroup
                                    ? currentGroup.title
                                    : _bookingName(baseProd, activeVariant),
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14.5,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                              if (!showListNow &&
                                  (hasMultiplePacks ||
                                      (currentGroup.hasCustomOrderGroup &&
                                          !currentGroup.hasGroupedSkus)))
                                Text(
                                  currentGroup.title,
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF475569),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        IconButton(
                          key: const ValueKey('order_detail_next'),
                          tooltip: 'Next product',
                          onPressed: currentIndex < groupList.length - 1
                              ? () => moveProduct(1)
                              : null,
                          icon: const Icon(Icons.chevron_right_rounded),
                        ),
                        IconButton(
                          key: const ValueKey('order_detail_close'),
                          tooltip: 'Close product',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                    Text(
                      showListNow
                          ? '${currentIndex + 1} of ${groupList.length} · ${packData.options.length} packs — tap item to enter qty'
                          : '${currentIndex + 1} of ${groupList.length} · Swipe photo to browse',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF64748B),
                      ),
                    ),
                    if (showListNow) ...[
                      const SizedBox(height: 6),
                      const Divider(height: 1),
                      Flexible(
                        child: _buildModalCompletePackList(
                          context: dlgCtx,
                          group: currentGroup,
                          baseProduct: baseProd,
                          options: packData.options,
                          onSelectPack: () {
                            setModalState(() {
                              loadGroup(currentGroup);
                              showingPackList = false;
                            });
                          },
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        key: const ValueKey('order_detail_total'),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF0FDF4),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '$groupOrderedCount of ${packData.options.length} packs ordered',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12.5,
                                ),
                              ),
                            ),
                            Text(
                              'Total ₹${groupOrderedTotal.toStringAsFixed(2)}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF15803D),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      ElevatedButton(
                        key: const ValueKey('order_detail_done'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _bookingBlue,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text(
                          'Done',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ] else
                      Flexible(
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (hasMultiplePacks) ...[
                                const SizedBox(height: 6),
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: InkWell(
                                    key: const ValueKey(
                                      'modal_back_to_pack_list',
                                    ),
                                    onTap: () {
                                      FocusScope.of(dlgCtx).unfocus();
                                      setModalState(() {
                                        showingPackList = true;
                                      });
                                    },
                                    borderRadius: BorderRadius.circular(8),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFEFF6FF),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: const Color(0xFFBFDBFE),
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.arrow_back_rounded,
                                            size: 15,
                                            color: _bookingBlue,
                                          ),
                                          const SizedBox(width: 5),
                                          Text(
                                            'All ${packData.options.length} Packs',
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                              color: _bookingBlue,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 8),

                              // Swiping is restricted to the photo, away from entry fields.
                              GestureDetector(
                                key: const ValueKey('order_detail_swipe_area'),
                                behavior: HitTestBehavior.opaque,
                                onHorizontalDragStart: (_) => swipeDistance = 0,
                                onHorizontalDragUpdate: (details) =>
                                    swipeDistance += details.delta.dx,
                                onHorizontalDragEnd: (_) {
                                  if (swipeDistance.abs() >= 56) {
                                    moveProduct(swipeDistance < 0 ? 1 : -1);
                                  }
                                  swipeDistance = 0;
                                },
                                onHorizontalDragCancel: () => swipeDistance = 0,
                                child: Container(
                                  height: MediaQuery.viewInsetsOf(dlgCtx).bottom > 0
                                      ? 88
                                      : 160,
                                  width: double.infinity,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: Colors.grey.shade200,
                                    ),
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: _buildProductImage(
                                      prod,
                                      iconSize: 72,
                                      fit: BoxFit.contain,
                                      cacheWidth: null,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),

                              // Optional MRP, Sale Rate, Net Rate, Active Scheme / Margin & Stock
                      _buildOrderPriceBadges(
                        prod,
                        dense: false,
                        activeSchemePct:
                            _cart[modalCartKey]?.discountPercent ??
                            _defaultSchemePctFor(prod, modalCartKey),
                        activeSchemePerCase:
                            _cart[modalCartKey]?.schemePerCase ??
                            _schemeCaseAmtByKey[modalCartKey] ??
                            0.0,
                        isCaseAmtMode: _schemeAmtModeKeys.contains(
                          modalCartKey,
                        ),
                        activeMarginPct:
                            _cart[modalCartKey]?.gheeMarginPerKg ??
                            _marginByKey[modalCartKey] ??
                            0.0,
                        variantLabelOverride: activeVariant?.label,
                      ),
                      const SizedBox(height: 14),

                      // Finger-friendly Qty Inputs (Unit Dropdown when Patti/Outer configured, else CS | UT)
                      if (!_isGowardhanGheeProduct(
                            prod,
                            variantLabel: activeVariant?.label,
                          ) &&
                          prod.hasMultiTierPacking)
                        _buildMultiTierOrderInputs(
                          keyPrefix: 'modal',
                          cartKey: modalCartKey,
                          product: prod,
                          csCtrl: _getCsController(
                            modalCartKey,
                            _cart[modalCartKey]?.cases ?? 0,
                          ),
                          qtyCtrl: tierQtyModalCtrl,
                          onTotalUnitsChanged: (nextTotalUnits) {
                            final isAmt = _schemeAmtModeKeys.contains(
                              modalCartKey,
                            );
                            final manualOverride = _userOverrodeSchemeKeys
                                .contains(modalCartKey);
                            setModalState(() {
                              _setControllerText(
                                _getTierQtyController(
                                  modalCartKey,
                                  prod,
                                  nextTotalUnits,
                                ),
                                tierQtyModalCtrl.text,
                              );
                              _updateCartItem(
                                baseProd,
                                variant: activeVariant,
                                totalUnitsOverride: nextTotalUnits,
                                discountPercent: !isAmt && manualOverride
                                    ? _parsePercentInput(schemeModalCtrl.text)
                                    : null,
                                schemePerCase: isAmt
                                    ? _parseCaseAmountInput(
                                        schemeModalCtrl.text,
                                      )
                                    : null,
                                syncInputs: true,
                              );
                            });
                            if (!isAmt && !manualOverride) {
                              final updated = _cart[modalCartKey];
                              _setControllerText(
                                schemeModalCtrl,
                                _formatNumInput(
                                  updated?.discountPercent ??
                                      _defaultSchemePctFor(prod, modalCartKey),
                                ),
                              );
                            }
                          },
                        )
                      else
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'CS (${prod.unitsPerCase} UT)',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: Color(0xFF64748B),
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  TextField(
                                    key: ValueKey(
                                      'modal_cs_input_$modalCartKey',
                                    ),
                                    controller: csModalCtrl,
                                    keyboardType: TextInputType.number,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.digitsOnly,
                                    ],
                                    decoration: InputDecoration(
                                      hintText: '0',
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 10,
                                          ),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                    ),
                                    onChanged: (val) {
                                      final newCs =
                                          (int.tryParse(val.trim()) ?? 0).clamp(
                                            0,
                                            99999,
                                          );
                                      final curUt =
                                          int.tryParse(
                                            utModalCtrl.text.trim(),
                                          ) ??
                                          0;
                                      final modalIsGhee =
                                          _isGowardhanGheeProduct(
                                            prod,
                                            variantLabel: activeVariant?.label,
                                          );
                                      final isAmt = _schemeAmtModeKeys.contains(
                                        modalCartKey,
                                      );
                                      final manualOverride =
                                          _userOverrodeSchemeKeys.contains(
                                            modalCartKey,
                                          );
                                      setModalState(() {
                                        _updateCartItem(
                                          baseProd,
                                          variant: activeVariant,
                                          cases: newCs,
                                          units: curUt,
                                          discountPercent:
                                              !isAmt && manualOverride
                                              ? _parsePercentInput(
                                                  schemeModalCtrl.text,
                                                )
                                              : null,
                                          schemePerCase: isAmt
                                              ? _parseCaseAmountInput(
                                                  schemeModalCtrl.text,
                                                )
                                              : null,
                                          syncInputs: true,
                                        );
                                      });
                                      final updated = _cart[modalCartKey];
                                      if (!isAmt && !manualOverride) {
                                        _setControllerText(
                                          schemeModalCtrl,
                                          _formatNumInput(
                                            updated?.discountPercent ??
                                                _defaultSchemePctFor(
                                                  prod,
                                                  modalCartKey,
                                                ),
                                          ),
                                        );
                                      }
                                      final normCsStr =
                                          (updated?.cases ?? 0) > 0
                                          ? '${updated!.cases}'
                                          : '';
                                      final normUtStr =
                                          (updated?.units ?? 0) > 0
                                          ? '${updated!.units}'
                                          : '';
                                      _setControllerText(
                                        csModalCtrl,
                                        normCsStr,
                                      );
                                      _setControllerText(
                                        utModalCtrl,
                                        normUtStr,
                                      );
                                      final modalUpk = modalIsGhee
                                          ? _gheeUnitsPerKgFor(
                                              prod,
                                              variantLabel:
                                                  activeVariant?.label,
                                            )
                                          : 0.0;
                                      if (modalUpk > 0) {
                                        final kgStr =
                                            GowardhanGheeHelper.formatKg(
                                              GowardhanGheeHelper.kgFromUnits(
                                                totalUnits:
                                                    updated?.totalUnits ?? 0,
                                                unitsPerKg: modalUpk,
                                              ),
                                            );
                                        _setControllerText(kgModalCtrl, kgStr);
                                      }
                                    },
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'UT (1 ${prod.defaultUnit})',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: Color(0xFF64748B),
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  TextField(
                                    key: ValueKey(
                                      'modal_ut_input_$modalCartKey',
                                    ),
                                    controller: utModalCtrl,
                                    keyboardType: TextInputType.number,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.digitsOnly,
                                    ],
                                    decoration: InputDecoration(
                                      hintText: '0',
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 10,
                                          ),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                    ),
                                    onChanged: (val) {
                                      final newUt =
                                          (int.tryParse(val.trim()) ?? 0).clamp(
                                            0,
                                            99999,
                                          );
                                      final curCs =
                                          int.tryParse(
                                            csModalCtrl.text.trim(),
                                          ) ??
                                          0;
                                      final modalIsGhee =
                                          _isGowardhanGheeProduct(
                                            prod,
                                            variantLabel: activeVariant?.label,
                                          );
                                      final isAmt = _schemeAmtModeKeys.contains(
                                        modalCartKey,
                                      );
                                      final manualOverride =
                                          _userOverrodeSchemeKeys.contains(
                                            modalCartKey,
                                          );
                                      setModalState(() {
                                        _updateCartItem(
                                          baseProd,
                                          variant: activeVariant,
                                          cases: curCs,
                                          units: newUt,
                                          discountPercent:
                                              !isAmt && manualOverride
                                              ? _parsePercentInput(
                                                  schemeModalCtrl.text,
                                                )
                                              : null,
                                          schemePerCase: isAmt
                                              ? _parseCaseAmountInput(
                                                  schemeModalCtrl.text,
                                                )
                                              : null,
                                          syncInputs: true,
                                        );
                                      });
                                      final updated = _cart[modalCartKey];
                                      if (!isAmt && !manualOverride) {
                                        _setControllerText(
                                          schemeModalCtrl,
                                          _formatNumInput(
                                            updated?.discountPercent ??
                                                _defaultSchemePctFor(
                                                  prod,
                                                  modalCartKey,
                                                ),
                                          ),
                                        );
                                      }
                                      final normCsStr =
                                          (updated?.cases ?? 0) > 0
                                          ? '${updated!.cases}'
                                          : '';
                                      final normUtStr =
                                          (updated?.units ?? 0) > 0
                                          ? '${updated!.units}'
                                          : '';
                                      _setControllerText(
                                        csModalCtrl,
                                        normCsStr,
                                      );
                                      _setControllerText(
                                        utModalCtrl,
                                        normUtStr,
                                      );
                                      final modalUpk = modalIsGhee
                                          ? _gheeUnitsPerKgFor(
                                              prod,
                                              variantLabel:
                                                  activeVariant?.label,
                                            )
                                          : 0.0;
                                      if (modalUpk > 0) {
                                        final kgStr =
                                            GowardhanGheeHelper.formatKg(
                                              GowardhanGheeHelper.kgFromUnits(
                                                totalUnits:
                                                    updated?.totalUnits ?? 0,
                                                unitsPerKg: modalUpk,
                                              ),
                                            );
                                        _setControllerText(kgModalCtrl, kgStr);
                                      }
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      const SizedBox(height: 10),
                      if (_isGowardhanGheeProduct(
                        prod,
                        variantLabel: activeVariant?.label,
                      ))
                        _buildGheeKgMarginRow(
                          keyPrefix: 'modal',
                          cartKey: modalCartKey,
                          product: prod,
                          baseProduct: baseProd,
                          activeVariant: activeVariant,
                          kgCtrl: kgModalCtrl,
                          marginCtrl: marginModalCtrl,
                          unitsPerKg: _gheeUnitsPerKgFor(
                            prod,
                            variantLabel: activeVariant?.label,
                          ),
                          casesVal: _cart[modalCartKey]?.cases ?? 0,
                          unitsVal: _cart[modalCartKey]?.units ?? 0,
                          marginVal:
                              _cart[modalCartKey]?.gheeMarginPerKg ??
                              _marginByKey[modalCartKey] ??
                              0.0,
                          onAfterChange: () {
                            setModalState(() {});
                            final updated = _cart[modalCartKey];
                            _setControllerText(
                              csModalCtrl,
                              (updated?.cases ?? 0) > 0
                                  ? '${updated!.cases}'
                                  : '',
                            );
                            _setControllerText(
                              utModalCtrl,
                              (updated?.units ?? 0) > 0
                                  ? '${updated!.units}'
                                  : '',
                            );
                          },
                        )
                      else
                        Center(
                          child: SizedBox(
                            width: 156,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                const Text(
                                  'Scheme',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFF64748B),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                SizedBox(
                                  height: 40,
                                  child: TextField(
                                    key: ValueKey(
                                      'modal_scheme_input_$modalCartKey',
                                    ),
                                    controller: schemeModalCtrl,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    inputFormatters: [
                                      FilteringTextInputFormatter.allow(
                                        RegExp(r'^\d*\.?\d{0,2}'),
                                      ),
                                    ],
                                    decoration: InputDecoration(
                                      hintText: '0',
                                      contentPadding: const EdgeInsets.only(
                                        left: 10,
                                        right: 4,
                                        top: 8,
                                        bottom: 8,
                                      ),
                                      suffixIconConstraints:
                                          const BoxConstraints.tightFor(
                                            width: 48,
                                            height: 32,
                                          ),
                                      suffixIcon: _buildSchemeModeToggle(
                                        modalCartKey,
                                        isCaseAmtMode: _schemeAmtModeKeys
                                            .contains(modalCartKey),
                                        keyPrefix: 'modal_scheme_mode',
                                        height: 40,
                                        onSelectMode: (useAmt) =>
                                            _setSchemeMode(
                                              baseProd,
                                              activeVariant,
                                              useCaseAmount: useAmt,
                                              onModeChanged: () {
                                                setModalState(() {
                                                  loadGroup(currentGroup);
                                                });
                                              },
                                            ),
                                      ),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                    ),
                                    onChanged: (val) {
                                      final isAmt = _schemeAmtModeKeys.contains(
                                        modalCartKey,
                                      );
                                      setModalState(() {
                                        _updateCartItem(
                                          baseProd,
                                          variant: activeVariant,
                                          discountPercent: isAmt
                                              ? null
                                              : _parsePercentInput(val),
                                          schemePerCase: isAmt
                                              ? _parseCaseAmountInput(val)
                                              : null,
                                          syncSchemeText: true,
                                        );
                                      });
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      const SizedBox(height: 16),
                      if (FreeQuantityScheme.freeUnitsFor(
                            prod.scheme,
                            _cart[modalCartKey]?.totalUnits ?? 0,
                          ) >
                          0)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            '+${FreeQuantityScheme.freeUnitsFor(prod.scheme, _cart[modalCartKey]?.totalUnits ?? 0)} ${prod.defaultUnit} FREE (${prod.scheme})',
                            style: const TextStyle(
                              color: Color(0xFF15803D),
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      for (final child in _cart.values.where(
                        (item) => item.comboParentKey == modalCartKey,
                      ))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            'Combo: +${child.totalUnits} ${child.displayName}${child.isFreeGift ? ' (Free)' : ''}',
                            style: const TextStyle(
                              color: Color(0xFF15803D),
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      Container(
                        key: const ValueKey('order_detail_total'),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF0FDF4),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${_cart[modalCartKey]?.cases ?? 0} CS · ${_cart[modalCartKey]?.units ?? 0} UT',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Text(
                              'Total ₹${(_cart[modalCartKey]?.total ?? 0).toStringAsFixed(2)}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF15803D),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      ElevatedButton(
                        key: const ValueKey('order_detail_done'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _bookingBlue,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onPressed: () {
                          FocusScope.of(dlgCtx).unfocus();
                          if (hasMultiplePacks) {
                            setModalState(() {
                              showingPackList = true;
                            });
                          } else {
                            Navigator.pop(ctx);
                          }
                        },
                        child: const Text(
                          'Done',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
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
    );
  }

  Widget _buildProductImage(
    CatalogProduct product, {
    double iconSize = 26,
    BoxFit fit = BoxFit.cover,
    int? cacheWidth = 180,
  }) => CatalogProductImage(
    photoBase64: product.photoBase64,
    photoUrl: product.photoUrl,
    iconSize: iconSize,
    fit: fit,
    cacheWidth: cacheWidth,
  );

  Future<
    ({
      bool? onLocation,
      double? distanceMeters,
      double? latitude,
      double? longitude,
    })
  >
  _captureVisitGps() async {
    var pos = LocationTrackingService().currentLivePosition;
    if (pos == null) {
      await LocationTrackingService().ensureFreshPosition();
      pos = LocationTrackingService().currentLivePosition;
    }
    if (pos == null) {
      return (
        onLocation: null,
        distanceMeters: null,
        latitude: null,
        longitude: null,
      );
    }
    final dist = ShopProximityHelper.distanceMeters(
      shop: widget.shop,
      currentPosition: pos,
    );
    final onLoc = dist != null
        ? ShopProximityHelper.isWithinRadius(dist)
        : null;
    return (
      onLocation: onLoc,
      distanceMeters: dist,
      latitude: pos.latitude,
      longitude: pos.longitude,
    );
  }

  Future<String?> _openNoOrderReasonSheet() async {
    String? tempSelected = _selectedNoOrderReason;
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Reason for Not Ordering',
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 20),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.pop(sheetCtx),
                    ),
                  ],
                ),
                const Divider(height: 12),
                for (final reason in SalesOrderModel.kNoOrderReasons)
                  InkWell(
                    key: ValueKey('no_order_reason_option_$reason'),
                    borderRadius: BorderRadius.circular(10),
                    onTap: () {
                      setSheetState(() => tempSelected = reason);
                      Navigator.pop(sheetCtx, reason);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 11,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            tempSelected == reason
                                ? Icons.radio_button_checked
                                : Icons.radio_button_off,
                            size: 22,
                            color: tempSelected == reason
                                ? _bookingBlue
                                : const Color(0xFF94A3B8),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Text(
                              reason,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: tempSelected == reason
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: const Color(0xFF0F172A),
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
    );
  }

  Future<void> _submitNoOrder() async {
    if (_isSubmitting) return;
    var reason = _selectedNoOrderReason?.trim();
    if (reason == null || reason.isEmpty) {
      reason = await _openNoOrderReasonSheet();
      if (!mounted || reason == null || reason.isEmpty) return;
      setState(() => _selectedNoOrderReason = reason);
    }

    setState(() => _isSubmitting = true);
    try {
      final auth = context.read<AuthProvider>();
      final provider = context.read<CollectionProvider>();
      final user = auth.currentUser;
      final salesmanName = user != null ? user.plainName : 'Staff';
      final gps = await _captureVisitGps();

      final existing = _activeEditingOrder;
      final hadPreviousOrders = _editingOrdersByFirm.isNotEmpty;
      final isEditing = existing != null;
      final orderNum = isEditing
          ? existing.orderNumber
          : 'NOORD-${DateFormat('yyMMdd').format(widget.selectedDate)}-${1000 + Random().nextInt(9000)}';
      final orderId = isEditing
          ? existing.id
          : 'noord-${DateTime.now().millisecondsSinceEpoch}';

      final noOrderRecord = SalesOrderModel(
        id: orderId,
        orderNumber: orderNum,
        firm: _selectedFirm,
        routeId: widget.shop.routeId,
        routeName: widget.shop.routeName,
        shopId: widget.shop.id,
        shopName: widget.shop.name,
        shopAddress: widget.shop.address,
        shopMobile: widget.shop.mobileNumber,
        salesmanName: isEditing ? existing.salesmanName : salesmanName,
        salesmanPhone: isEditing
            ? (existing.salesmanPhone.isNotEmpty
                  ? existing.salesmanPhone
                  : (user?.phone ?? ''))
            : (user?.phone ?? ''),
        orderDate: isEditing ? existing.orderDate : widget.selectedDate,
        items: const [],
        totalAmount: 0.0,
        totalQuantity: 0,
        notes: _notesController.text.trim().isNotEmpty
            ? _notesController.text.trim()
            : null,
        status: 'No Order',
        noOrderReason: reason,
        visitedOnLocation: gps.onLocation,
        visitDistanceMeters: gps.distanceMeters,
        visitLatitude: gps.latitude,
        visitLongitude: gps.longitude,
      );

      final savedOrders = await provider.saveBookingOrdersByFirm(
        noOrderRecord,
        existingOrdersByFirm: hadPreviousOrders
            ? Map<String, SalesOrderModel>.of(_editingOrdersByFirm)
            : null,
      );

      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _editingOrdersByFirm
          ..clear()
          ..addEntries(savedOrders.map((o) => MapEntry(o.firm, o)));
        _activeEditingOrder = savedOrders.first;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved No Order ($reason) for ${widget.shop.name}'),
          backgroundColor: const Color(0xFFB45309),
          behavior: SnackBarBehavior.floating,
        ),
      );
      if (Navigator.canPop(context)) {
        Navigator.pop(context, true);
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _submitOrder() async {
    if (_isSubmitting) return;
    if (_cart.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Cart is empty. Add at least 1 product or select a No Order reason.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      final auth = context.read<AuthProvider>();
      final provider = context.read<CollectionProvider>();
      final user = auth.currentUser;
      final salesmanName = user != null ? user.plainName : 'Staff';
      final gps = await _captureVisitGps();

      final existing = _activeEditingOrder;
      final hadPreviousOrders = _editingOrdersByFirm.isNotEmpty;
      final isEditing = existing != null;
      final orderNum = isEditing
          ? existing.orderNumber
          : 'ORD-${DateFormat('yyMMdd').format(widget.selectedDate)}-${1000 + Random().nextInt(9000)}';
      final orderId = isEditing
          ? existing.id
          : 'ord-${DateTime.now().millisecondsSinceEpoch}';

      final rawOrder = SalesOrderModel(
        id: orderId,
        orderNumber: orderNum,
        firm: _selectedFirm,
        routeId: widget.shop.routeId,
        routeName: widget.shop.routeName,
        shopId: widget.shop.id,
        shopName: widget.shop.name,
        shopAddress: widget.shop.address,
        shopMobile: widget.shop.mobileNumber,
        salesmanName: isEditing ? existing.salesmanName : salesmanName,
        salesmanPhone: isEditing
            ? (existing.salesmanPhone.isNotEmpty
                  ? existing.salesmanPhone
                  : (user?.plainName.trim().toLowerCase() ==
                            existing.salesmanName.trim().toLowerCase()
                        ? user?.phone ?? ''
                        : ''))
            : (user?.phone ?? ''),
        orderDate: isEditing ? existing.orderDate : widget.selectedDate,
        items: _cart.values.toList(),
        totalAmount: _totalAmount,
        totalQuantity: _totalAllUnits,
        notes: _notesController.text.trim().isNotEmpty
            ? _notesController.text.trim()
            : null,
        status: isEditing && !existing.isNoOrder ? existing.status : 'Booked',
        visitedOnLocation: gps.onLocation ?? existing?.visitedOnLocation,
        visitDistanceMeters:
            gps.distanceMeters ?? existing?.visitDistanceMeters,
        visitLatitude: gps.latitude ?? existing?.visitLatitude,
        visitLongitude: gps.longitude ?? existing?.visitLongitude,
      );

      final savedOrders = await provider.saveBookingOrdersByFirm(
        rawOrder,
        existingOrdersByFirm: hadPreviousOrders
            ? Map<String, SalesOrderModel>.of(_editingOrdersByFirm)
            : null,
      );

      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _editingOrdersByFirm
          ..clear()
          ..addEntries(savedOrders.map((o) => MapEntry(o.firm, o)));
        _activeEditingOrder = savedOrders.first;
      });

      final isSplitMultiFirm = savedOrders.length > 1;
      await showDialog(
        context: context,
        barrierDismissible: false,
        builder: (dialogCtx) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Row(
            children: [
              const Icon(
                Icons.check_circle_rounded,
                color: Color(0xFF16A34A),
                size: 28,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  isEditing ? 'Order Updated!' : 'Order Booked!',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                  ),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!isSplitMultiFirm)
                Text(
                  'Order #${savedOrders.single.orderNumber}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                )
              else ...[
                const Text(
                  'Split by Firm for Billing ERP:',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13.5,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 6),
                for (final firmOrd in savedOrders)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '• ${firmOrd.firm == OrderCatalogService.purva ? "Purva" : "Manas"}: #${firmOrd.orderNumber} (${firmOrd.items.length} items)',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                        color: Color(0xFF1E3A8A),
                      ),
                    ),
                  ),
              ],
              const SizedBox(height: 6),
              Text(
                'Outlet: ${provider.formatBillingDisplay(widget.shop.name)}',
                style: const TextStyle(
                  fontSize: 13.5,
                  color: Color(0xFF334155),
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          actions: [
            OutlinedButton.icon(
              key: const ValueKey('share_saved_order_whatsapp_btn'),
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF15803D),
                side: const BorderSide(color: Color(0xFF25D366)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              icon: const Icon(Icons.share_rounded, size: 17),
              label: const Text('Share Order'),
              onPressed: () {
                final shareDate = savedOrders.first.orderDate;
                final sameDayShopOrders = savedOrders.every((o) => o.isNoOrder)
                    ? savedOrders
                    : provider.salesOrders
                          .where(
                            (o) =>
                                o.shopId == widget.shop.id &&
                                !o.isCancelled &&
                                !o.isNoOrder &&
                                o.orderDate.year == shareDate.year &&
                                o.orderDate.month == shareDate.month &&
                                o.orderDate.day == shareDate.day,
                          )
                          .toList();
                shareOrdersPlainTextOnWhatsApp(
                  context,
                  sameDayShopOrders.length > savedOrders.length
                      ? sameDayShopOrders
                      : savedOrders,
                  shopAddress: widget.shop.address,
                );
              },
            ),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onPressed: () {
                Navigator.pop(dialogCtx);
                if (mounted && _tabController.index != 0) {
                  _tabController.animateTo(0);
                }
              },
              child: const Text('Edit'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _bookingBlue,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onPressed: () {
                Navigator.pop(dialogCtx);
                if (Navigator.canPop(context)) {
                  Navigator.pop(context, true);
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: _bookingBlue,
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white, size: 22),
        actionsIconTheme: const IconThemeData(color: Colors.white, size: 22),
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              provider.formatOutletDisplay(widget.shop.name).toUpperCase(),
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 15,
                color: Colors.white,
              ),
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              provider.formatOutletDisplay(widget.shop.routeName).toUpperCase(),
              style: TextStyle(
                fontSize: 11,
                color: Colors.white.withValues(alpha: 0.85),
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          const Padding(
            padding: EdgeInsets.only(right: 4),
            child: Center(child: OutletLanguageToggleButton(compact: true)),
          ),
          if (_tabController.index == 0)
            IconButton(
              icon: const Icon(Icons.search_rounded),
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              padding: const EdgeInsets.all(4),
              visualDensity: VisualDensity.compact,
              tooltip: 'Search SKU',
              onPressed: () {
                _searchFocusNode.requestFocus();
              },
            ),
          if (context.watch<AuthProvider>().currentUser?.canAccessBillingErp ==
              true)
            IconButton(
              icon: const Icon(Icons.add_box_outlined),
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              padding: const EdgeInsets.all(4),
              visualDensity: VisualDensity.compact,
              tooltip: 'Add Product to Catalog',
              onPressed: _openAddProduct,
            ),
          IconButton(
            icon: const Icon(Icons.sync_rounded),
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            padding: const EdgeInsets.all(4),
            visualDensity: VisualDensity.compact,
            tooltip: 'Sync Catalog',
            onPressed: () => provider.syncAllWithCloud(notify: true),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(44),
          child: Container(
            color: Colors.white,
            child: TabBar(
              controller: _tabController,
              indicatorColor: _bookingBlue,
              indicatorWeight: 2.5,
              labelColor: _bookingBlue,
              unselectedLabelColor: const Color(0xFF64748B),
              labelStyle: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
              labelPadding: const EdgeInsets.symmetric(horizontal: 6),
              tabs: [
                const Tab(text: 'Order'),
                const Tab(text: 'Outlet Info'),
                Tab(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Submit Order'),
                        if (_cart.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: const BoxDecoration(
                              color: AppTheme.balanceDueColor,
                              shape: BoxShape.circle,
                            ),
                            child: Text(
                              '${_cart.length}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      body: ResponsiveContent(
        maxWidth: 860,
        child: TabBarView(
          controller: _tabController,
          children: [
            RepaintBoundary(child: _buildOrderTab()),
            RepaintBoundary(child: _buildOutletInfoTab()),
            RepaintBoundary(child: _buildSubmitOrderTab()),
          ],
        ),
      ),
      bottomNavigationBar: _tabController.index == 0
          ? Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              decoration: BoxDecoration(
                color: Colors.white,
                border: const Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 8,
                    offset: const Offset(0, -2),
                  ),
                ],
              ),
              child: SafeArea(
                top: false,
                child: Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: InkWell(
                        onTap: () => _tabController.animateTo(2),
                        borderRadius: BorderRadius.circular(8),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                RichText(
                                  text: TextSpan(
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: Color(0xFF64748B),
                                    ),
                                    children: [
                                      const TextSpan(text: 'CS: '),
                                      TextSpan(
                                        text: '$_totalCases',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF0F172A),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 12),
                                RichText(
                                  text: TextSpan(
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: Color(0xFF64748B),
                                    ),
                                    children: [
                                      const TextSpan(text: 'UT: '),
                                      TextSpan(
                                        text: '$_totalUnits',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF0F172A),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      flex: 7,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF0FDF4),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: const Color(0xFF86EFAC),
                                ),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  const Text(
                                    'TOTAL',
                                    style: TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF15803D),
                                    ),
                                  ),
                                  Text(
                                    _totalAmount > 0
                                        ? CurrencyFormatter.format(_totalAmount)
                                        : '${_cart.length} lines',
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w900,
                                      color: Color(0xFF166534),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Tooltip(
                              message: 'Review & Submit Order',
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF16A34A),
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                onPressed: () => _tabController.animateTo(2),
                                icon: const Icon(
                                  Icons.shopping_cart_outlined,
                                  size: 18,
                                  color: Colors.white,
                                ),
                                label: Text(
                                  _cart.isEmpty
                                      ? 'No Order / Cart'
                                      : 'Review (${_cart.length})',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13,
                                    color: Colors.white,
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
            )
          : null,
    );
  }

  Widget _buildOrderTab() {
    final trimmedQuery = _searchQuery.trim();
    final bool isSearching = trimmedQuery.isNotEmpty;
    final provider = context.watch<CollectionProvider>();
    final orderHeat = provider.liveProductOrderHeat;
    final catalogSig =
        '$trimmedQuery|${provider.salesOrders.length}|${provider.customProducts.length}|${provider.forceSaleRules.length}|${provider.productSchemeRules.length}';
    if (_cachedGroupsSignature != catalogSig) {
      final matchingProducts = OrderCatalogService.getProducts(
        query: _searchQuery,
        forBilling: true,
      );
      final Map<String, List<CatalogProduct>> productsByCompanyNorm = {};
      final Map<String, String> companyDisplayNameByNorm = {};
      for (final p in matchingProducts) {
        final comp = p.company.trim();
        if (comp.isEmpty) continue;
        final norm = comp.toLowerCase();
        productsByCompanyNorm
            .putIfAbsent(norm, () => <CatalogProduct>[])
            .add(p);
        companyDisplayNameByNorm.putIfAbsent(norm, () => comp);
      }

      final List<String> orderedCompanyNames = [];
      final Set<String> seenCompanyNorms = {};
      for (final company in OrderCatalogService.getCompanies()) {
        final trimmed = company.trim();
        final norm = trimmed.toLowerCase();
        if (trimmed.isEmpty || !seenCompanyNorms.add(norm)) continue;
        orderedCompanyNames.add(trimmed);
      }
      for (final entry in companyDisplayNameByNorm.entries) {
        if (seenCompanyNorms.add(entry.key)) {
          orderedCompanyNames.add(entry.value);
        }
      }

      final groupsByComp = <String, List<OrderProductGroup>>{};
      final firmByComp = <String, String?>{};
      for (final company in orderedCompanyNames) {
        final compNorm = company.trim().toLowerCase();
        final compProducts =
            productsByCompanyNorm[compNorm] ?? const <CatalogProduct>[];
        final compGroups = OrderCatalogService.groupProductsForOrderBooking(
          compProducts,
          orderCountsByProductId: orderHeat.orderCounts,
          unitsSoldByProductId: orderHeat.unitsSold,
        );
        if (compGroups.isEmpty) continue;
        groupsByComp[compNorm] = compGroups;
        firmByComp[compNorm] = compProducts.isNotEmpty
            ? compProducts.first.firm
            : null;
      }

      _cachedGroupsSignature = catalogSig;
      _cachedOrderedCompanyNames = orderedCompanyNames
          .where((c) => groupsByComp.containsKey(c.trim().toLowerCase()))
          .toList(growable: false);
      _cachedGroupsByCompany = groupsByComp;
      _cachedCompanyFirms = firmByComp;
    }

    final double screenWidth = MediaQuery.sizeOf(context).width;
    final bool isCompactScreen = screenWidth < 700;
    final bool useTwoColumnPairs = isCompactScreen || screenWidth >= 1024;
    final List<_OrderCatalogRowEntry> entries = [];

    for (final company in _cachedOrderedCompanyNames) {
      final compNorm = company.trim().toLowerCase();
      final compGroups = _cachedGroupsByCompany[compNorm] ?? const [];
      if (compGroups.isEmpty) continue;

      final Set<String> skuIds = {
        for (final g in compGroups)
          for (final sku in g.skus) sku.id,
      };
      int orderedQty = 0;
      double orderedTotal = 0.0;
      for (final item in _cart.values) {
        if (!item.isFreeGift && skuIds.contains(item.productId)) {
          orderedQty += item.totalUnits;
          orderedTotal += item.total;
        }
      }

      final bool isExpanded =
          isSearching || _expandedCompanies.contains(compNorm);
      entries.add(
        _CompanyHeaderRowEntry(
          company: company,
          firm: _cachedCompanyFirms[compNorm],
          groups: compGroups,
          isExpanded: isExpanded,
          orderedQty: orderedQty,
          orderedTotal: orderedTotal,
        ),
      );
      if (isExpanded) {
        if (useTwoColumnPairs) {
          for (int i = 0; i < compGroups.length; i += 2) {
            entries.add(
              _ProductGroupPairRowEntry(
                companyGroups: compGroups,
                leftIndex: i,
                rightIndex: i + 1 < compGroups.length ? i + 1 : null,
              ),
            );
          }
        } else {
          for (int i = 0; i < compGroups.length; i++) {
            entries.add(
              _ProductGroupPairRowEntry(
                companyGroups: compGroups,
                leftIndex: i,
                rightIndex: null,
              ),
            );
          }
        }
      }
    }

    _visibleCompanyOrder = entries
        .whereType<_CompanyHeaderRowEntry>()
        .map((e) => e.company.trim().toLowerCase())
        .toList(growable: false);

    final shopHistory = provider.getPreviousOrdersForShop(
      widget.shop.id,
      limit: 10,
    );

    return Column(
      children: [
        if (_activeEditingOrder != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            color: const Color(0xFFEFF6FF),
            child: Row(
              children: [
                const Icon(
                  Icons.edit_note_rounded,
                  size: 17,
                  color: _bookingBlue,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Editing Order: ${_activeEditingOrder!.orderNumber}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: _bookingBlue,
                    ),
                  ),
                ),
                Text(
                  DateFormat('dd MMM').format(_activeEditingOrder!.orderDate),
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF475569),
                  ),
                ),
              ],
            ),
          ),

        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
          ),
          child: Container(
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: _searchQuery.isNotEmpty
                    ? _bookingBlue.withValues(alpha: 0.6)
                    : const Color(0xFFE2E8F0),
              ),
            ),
            child: TextField(
              key: const ValueKey('order_catalog_search_input'),
              controller: _searchController,
              focusNode: _searchFocusNode,
              decoration: InputDecoration(
                hintText: 'Search SKU / Product name...',
                hintStyle: const TextStyle(
                  fontSize: 12.5,
                  color: Color(0xFF94A3B8),
                ),
                prefixIcon: const Icon(
                  Icons.search,
                  size: 18,
                  color: Color(0xFF64748B),
                ),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 16),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
              ),
              onChanged: (val) => setState(() => _searchQuery = val),
            ),
          ),
        ),

        // Companies & Product Groups List
        Expanded(
          child: entries.isEmpty
              ? Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.inventory_2_outlined,
                          size: 56,
                          color: Color(0xFFCBD5E1),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          isSearching
                              ? 'No products found for "$trimmedQuery"'
                              : 'No products found in catalog',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF475569),
                          ),
                        ),
                        if (context
                                .watch<AuthProvider>()
                                .currentUser
                                ?.canAccessBillingErp ==
                            true) ...[
                          const SizedBox(height: 6),
                          const Text(
                            'Tap below to add products with category, unit & case details.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: Color(0xFF94A3B8),
                            ),
                          ),
                          const SizedBox(height: 16),
                          ElevatedButton.icon(
                            onPressed: _openAddProduct,
                            icon: const Icon(
                              Icons.add,
                              size: 18,
                              color: Colors.white,
                            ),
                            label: const Text(
                              'Add Product to Catalog',
                              style: TextStyle(color: Colors.white),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _bookingBlue,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  controller: _catalogScrollController,
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 20),
                  itemCount: entries.length,
                  itemBuilder: (ctx, index) {
                    final entry = entries[index];
                    switch (entry) {
                      case _CompanyHeaderRowEntry():
                        final compKey = entry.company.trim().toLowerCase();
                        return Padding(
                          key: _companyHeaderKeys.putIfAbsent(
                            compKey,
                            GlobalKey.new,
                          ),
                          padding: EdgeInsets.only(
                            top: index > 0 ? 8 : 0,
                            bottom: 2,
                          ),
                          child: _buildCompanyAccordionHeader(entry),
                        );
                      case _ProductGroupPairRowEntry():
                        if (isCompactScreen) {
                          return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: _buildCompactGroupCard(
                                    entry.companyGroups,
                                    entry.leftIndex,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: entry.rightIndex != null
                                      ? _buildCompactGroupCard(
                                          entry.companyGroups,
                                          entry.rightIndex!,
                                        )
                                      : const SizedBox.shrink(),
                                ),
                              ],
                            ),
                          );
                        }
                        if (entry.rightIndex != null) {
                          return Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: _buildDesktopProductCard(
                                    entry.companyGroups,
                                    entry.leftIndex,
                                    shopHistory,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: _buildDesktopProductCard(
                                    entry.companyGroups,
                                    entry.rightIndex!,
                                    shopHistory,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }
                        return Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: _buildDesktopProductCard(
                            entry.companyGroups,
                            entry.leftIndex,
                            shopHistory,
                          ),
                        );
                    }
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildDesktopProductCard(
    List<OrderProductGroup> productGroups,
    int index,
    List<SalesOrderModel> shopHistory,
  ) {
                    final group = productGroups[index];
                    final baseProduct = _activeSkuForGroup(group);
                    final activeVariant = _activeVariantFor(baseProduct);
                    final product = baseProduct.resolveVariant(activeVariant);
                    final cartKey = OrderItem.cartKeyFor(
                      baseProduct.id,
                      activeVariant?.label,
                    );
                    final cartItem = _cart[cartKey];
                    final casesVal = cartItem?.cases ?? 0;
                    final unitsVal = cartItem?.units ?? 0;
                    final schemeVal =
                        cartItem?.discountPercent ??
                        _defaultSchemePctFor(product, cartKey);
                    final isSchemeAmtMode = _schemeAmtModeKeys.contains(
                      cartKey,
                    );
                    final schemeCaseAmtVal =
                        cartItem?.schemePerCase ??
                        _schemeCaseAmtByKey[cartKey] ??
                        0.0;

                    final isGhee = _isGowardhanGheeProduct(
                      product,
                      variantLabel: activeVariant?.label,
                    );
                    final isMultiTier = !isGhee && product.hasMultiTierPacking;
                    final csCtrl = _getCsController(cartKey, casesVal);
                    final utCtrl = _getUtController(cartKey, unitsVal);
                    final tierQtyCtrl = isMultiTier
                        ? _getTierQtyController(
                            cartKey,
                            product,
                            cartItem?.totalUnits ?? 0,
                          )
                        : null;
                    final schemeCtrl = _getSchemeController(cartKey, schemeVal);
                    final gheeUnitsPerKg = isGhee
                        ? _gheeUnitsPerKgFor(
                            product,
                            variantLabel: activeVariant?.label,
                          )
                        : 0.0;
                    final marginVal =
                        cartItem?.gheeMarginPerKg ??
                        _marginByKey[cartKey] ??
                        0.0;
                    final kgVal =
                        (isGhee &&
                            gheeUnitsPerKg > 0 &&
                            (cartItem?.totalUnits ?? 0) > 0)
                        ? GowardhanGheeHelper.kgFromUnits(
                            totalUnits: cartItem!.totalUnits,
                            unitsPerKg: gheeUnitsPerKg,
                          )
                        : 0.0;
                    final kgCtrl = isGhee
                        ? _getKgController(cartKey, kgVal)
                        : null;
                    final marginCtrl = isGhee
                        ? _getMarginController(cartKey, marginVal)
                        : null;

                    final otherPackItems = group.hasGroupedSkus
                        ? [
                            for (final it in _cart.values)
                              if (group.skus.any((s) => s.id == it.productId) &&
                                  it.cartKey != cartKey)
                                it,
                          ]
                        : (baseProduct.hasVariants
                              ? _cart.values
                                    .where(
                                      (it) =>
                                          it.productId == baseProduct.id &&
                                          it.variantLabel !=
                                              activeVariant?.label,
                                    )
                                    .toList()
                              : const <OrderItem>[]);
                    final totalCartPacksForProduct = group.hasGroupedSkus
                        ? _cart.values
                              .where(
                                (it) =>
                                    group.skus.any((s) => s.id == it.productId),
                              )
                              .length
                        : (baseProduct.hasVariants
                              ? _cart.values
                                    .where(
                                      (it) => it.productId == baseProduct.id,
                                    )
                                    .length
                              : (cartItem != null ? 1 : 0));

                    // Check last order for this SKU in shop history
                    int lastOrderCases = 0;
                    int lastOrderUnits = 0;
                    for (final ord in shopHistory) {
                      for (final it in ord.items) {
                        final sameVariant =
                            activeVariant == null ||
                            it.variantLabel == null ||
                            it.variantLabel == activeVariant.label;
                        if ((it.productId == baseProduct.id && sameVariant) ||
                            it.productName.toLowerCase() ==
                                product.name.toLowerCase()) {
                          lastOrderCases = it.cases;
                          lastOrderUnits = it.units;
                          break;
                        }
                      }
                      if (lastOrderCases > 0 || lastOrderUnits > 0) break;
                    }

                    final hasQty = totalCartPacksForProduct > 0;

                    return Container(
                      padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: hasQty
                              ? _bookingBlue
                              : const Color(0xFFE2E8F0),
                          width: hasQty ? 1.5 : 1.0,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (lastOrderCases > 0 || lastOrderUnits > 0)
                            Align(
                              alignment: Alignment.topRight,
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 2),
                                child: Text(
                                  'LO: ${lastOrderCases > 0 ? "$lastOrderCases CS" : ""}${lastOrderUnits > 0 ? " $lastOrderUnits UT" : ""}',
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF475569),
                                  ),
                                ),
                              ),
                            ),

                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Left Thumbnail (Tap -> Product Detail Modal)
                              InkWell(
                                onTap: () => _showProductDetailSheet(
                                  productGroups,
                                  index,
                                ),
                                borderRadius: BorderRadius.circular(8),
                                child: Container(
                                  width: 66,
                                  height: 66,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: Colors.grey.shade200,
                                    ),
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: _buildProductImage(
                                      product,
                                      iconSize: 28,
                                      fit: BoxFit.contain,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),

                              // Right: Name, Smart Pack Variant Dropdown, Badges & CS/UT Inputs
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    InkWell(
                                      onTap: () => _showProductDetailSheet(
                                        productGroups,
                                        index,
                                      ),
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Expanded(
                                            child: Text(
                                              group.hasCustomOrderGroup
                                                  ? group.title
                                                  : _bookingName(
                                                      baseProduct,
                                                      activeVariant,
                                                    ),
                                              key: ValueKey(
                                                'order_card_title_$index',
                                              ),
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w800,
                                                fontSize: 13.5,
                                                color: Color(0xFF0F172A),
                                              ),
                                            ),
                                          ),
                                          if (OrderCatalogService
                                              .isForceSaleActiveForGroup(
                                                group,
                                              )) ...[
                                            const SizedBox(width: 6),
                                            _buildForceSaleNewBadge(
                                              key: ValueKey(
                                                'order_desktop_force_sale_tag_${group.groupKey}',
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    if (group.hasCustomOrderGroup) ...[
                                      const SizedBox(height: 3),
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 2,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 1.5,
                                            ),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFE0F2FE),
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                              border: Border.all(
                                                color: const Color(0xFF7DD3FC),
                                              ),
                                            ),
                                            child: Text(
                                              group.hasGroupedSkus
                                                  ? 'Group • ${group.skus.length} Items'
                                                  : 'Group',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w800,
                                                color: Color(0xFF0369A1),
                                              ),
                                            ),
                                          ),
                                          if (!group.hasGroupedSkus)
                                            Text(
                                              _bookingName(
                                                baseProduct,
                                                activeVariant,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                                color: Color(0xFF475569),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ],
                                    if (group.hasGroupedSkus ||
                                        (baseProduct.hasVariants &&
                                            activeVariant != null)) ...[
                                      const SizedBox(height: 5),
                                      _buildPackSelectorDropdown(
                                        context: context,
                                        group: group,
                                        baseProduct: baseProduct,
                                        activeVariant: activeVariant,
                                        isModal: false,
                                        hasQtyInCurrentPack:
                                            casesVal > 0 || unitsVal > 0,
                                      ),
                                    ],
                                    const SizedBox(height: 5),

                                    _buildOrderPriceBadges(
                                      product,
                                      dense: true,
                                      activeSchemePct: schemeVal,
                                      activeSchemePerCase: schemeCaseAmtVal,
                                      isCaseAmtMode: isSchemeAmtMode,
                                      activeMarginPct: marginVal,
                                      variantLabelOverride:
                                          activeVariant?.label,
                                    ),
                                    Builder(
                                      builder: (_) {
                                        final paidTotal =
                                            cartItem?.totalUnits ?? 0;
                                        final schemeFreeUnits =
                                            FreeQuantityScheme.freeUnitsFor(
                                              product.scheme,
                                              paidTotal,
                                            );
                                        final comboChildren = _cart.values
                                            .where(
                                              (c) =>
                                                  c.comboParentKey == cartKey,
                                            )
                                            .toList();
                                        if (schemeFreeUnits <= 0 &&
                                            comboChildren.isEmpty) {
                                          return const SizedBox.shrink();
                                        }
                                        return Padding(
                                          padding: const EdgeInsets.only(
                                            top: 4,
                                          ),
                                          child: Wrap(
                                            spacing: 6,
                                            runSpacing: 4,
                                            children: [
                                              if (schemeFreeUnits > 0)
                                                Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 7,
                                                        vertical: 2,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: const Color(
                                                      0xFFDCFCE7,
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          5,
                                                        ),
                                                    border: Border.all(
                                                      color: const Color(
                                                        0xFF86EFAC,
                                                      ),
                                                    ),
                                                  ),
                                                  child: Text(
                                                    '+$schemeFreeUnits ${product.defaultUnit} FREE (${product.scheme})',
                                                    style: const TextStyle(
                                                      fontSize: 10.5,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color: Color(0xFF15803D),
                                                    ),
                                                  ),
                                                ),
                                              for (final child in comboChildren)
                                                Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 7,
                                                        vertical: 2,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: child.isFreeGift
                                                        ? const Color(
                                                            0xFFECFDF5,
                                                          )
                                                        : const Color(
                                                            0xFFEFF6FF,
                                                          ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          5,
                                                        ),
                                                    border: Border.all(
                                                      color: child.isFreeGift
                                                          ? const Color(
                                                              0xFF6EE7B7,
                                                            )
                                                          : const Color(
                                                              0xFFBFDBFE,
                                                            ),
                                                    ),
                                                  ),
                                                  child: Text(
                                                    'Combo: +${child.totalUnits} ${child.unit} ${child.displayName}${child.isFreeGift ? " (FREE)" : ""}',
                                                    style: TextStyle(
                                                      fontSize: 10.5,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color: child.isFreeGift
                                                          ? const Color(
                                                              0xFF065F46,
                                                            )
                                                          : const Color(
                                                              0xFF1D4ED8,
                                                            ),
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        );
                                      },
                                    ),
                                    const SizedBox(height: 8),

                                    // Direct Numeric Input Boxes: Unit Dropdown (for Patti/Outer) or CS | UT + Scheme / Ghee
                                    LayoutBuilder(
                                      builder: (context, inputBox) {
                                        final csInput = _buildCompactOrderInput(
                                          key: ValueKey(
                                            'order_cs_input_$cartKey',
                                          ),
                                          label:
                                              'CS (${product.unitsPerCase} UT)',
                                          controller: csCtrl,
                                          isActive: casesVal > 0,
                                          onChanged: (val) {
                                            final parsedCs =
                                                (int.tryParse(val.trim()) ?? 0)
                                                    .clamp(0, 99999);
                                            _updateCartItem(
                                              baseProduct,
                                              variant: activeVariant,
                                              cases: parsedCs,
                                            );
                                          },
                                        );
                                        final utInput = _buildCompactOrderInput(
                                          key: ValueKey(
                                            'order_ut_input_$cartKey',
                                          ),
                                          label:
                                              'UT (1 ${product.defaultUnit})',
                                          controller: utCtrl,
                                          isActive: unitsVal > 0,
                                          onChanged: (val) {
                                            final parsedUt =
                                                (int.tryParse(val.trim()) ?? 0)
                                                    .clamp(0, 99999);
                                            _updateCartItem(
                                              baseProduct,
                                              variant: activeVariant,
                                              units: parsedUt,
                                            );
                                          },
                                        );
                                        final schemeToggle =
                                            _buildSchemeModeToggle(
                                              cartKey,
                                              isCaseAmtMode: isSchemeAmtMode,
                                              height: 38,
                                              onSelectMode: (useAmt) =>
                                                  _setSchemeMode(
                                                    baseProduct,
                                                    activeVariant,
                                                    useCaseAmount: useAmt,
                                                  ),
                                            );
                                        final schemeField = SizedBox(
                                          height: 38,
                                          child: TextField(
                                            key: ValueKey(
                                              'order_scheme_input_$cartKey',
                                            ),
                                            controller: schemeCtrl,
                                            keyboardType:
                                                const TextInputType.numberWithOptions(
                                                  decimal: true,
                                                ),
                                            inputFormatters: [
                                              FilteringTextInputFormatter.allow(
                                                RegExp(r'^\d*\.?\d{0,2}'),
                                              ),
                                            ],
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 13,
                                              color: Color(0xFF0F172A),
                                            ),
                                            decoration: InputDecoration(
                                              contentPadding:
                                                  const EdgeInsets.only(
                                                    left: 10,
                                                    right: 4,
                                                    top: 8,
                                                    bottom: 8,
                                                  ),
                                              hintText:
                                                  isSchemeAmtMode &&
                                                      _caseSaleValueFor(
                                                            product,
                                                          ) >
                                                          0
                                                  ? '${_caseSaleValueFor(product).round()}'
                                                  : '0',
                                              hintStyle: const TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w500,
                                                color: Color(0xFF94A3B8),
                                              ),
                                              suffixIconConstraints:
                                                  const BoxConstraints.tightFor(
                                                    width: 48,
                                                    height: 32,
                                                  ),
                                              suffixIcon: schemeToggle,
                                              filled: true,
                                              fillColor:
                                                  (schemeVal > 0 ||
                                                      (isSchemeAmtMode &&
                                                          schemeCaseAmtVal > 0))
                                                  ? const Color(0xFFFEF3C7)
                                                  : Colors.white,
                                              border: OutlineInputBorder(
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                                borderSide: const BorderSide(
                                                  color: Color(0xFFCBD5E1),
                                                ),
                                              ),
                                              enabledBorder: OutlineInputBorder(
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                                borderSide: BorderSide(
                                                  color:
                                                      (schemeVal > 0 ||
                                                          (isSchemeAmtMode &&
                                                              schemeCaseAmtVal >
                                                                  0))
                                                      ? const Color(0xFFD97706)
                                                      : const Color(0xFFCBD5E1),
                                                  width:
                                                      (schemeVal > 0 ||
                                                          (isSchemeAmtMode &&
                                                              schemeCaseAmtVal >
                                                                  0))
                                                      ? 1.4
                                                      : 1.0,
                                                ),
                                              ),
                                              focusedBorder: OutlineInputBorder(
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                                borderSide: const BorderSide(
                                                  color: Color(0xFFD97706),
                                                  width: 1.6,
                                                ),
                                              ),
                                            ),
                                            onChanged: (val) {
                                              if (isSchemeAmtMode) {
                                                final parsedAmt =
                                                    _parseCaseAmountInput(val);
                                                _updateCartItem(
                                                  baseProduct,
                                                  variant: activeVariant,
                                                  schemePerCase: parsedAmt,
                                                );
                                              } else {
                                                final parsedSch =
                                                    _parsePercentInput(val);
                                                _updateCartItem(
                                                  baseProduct,
                                                  variant: activeVariant,
                                                  discountPercent: parsedSch,
                                                );
                                              }
                                            },
                                          ),
                                        );

                                        return Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            if (isMultiTier &&
                                                tierQtyCtrl != null)
                                              _buildMultiTierOrderInputs(
                                                keyPrefix: 'order',
                                                cartKey: cartKey,
                                                product: product,
                                                csCtrl: csCtrl,
                                                qtyCtrl: tierQtyCtrl,
                                                onTotalUnitsChanged:
                                                    (nextTotalUnits) {
                                                      _updateCartItem(
                                                        baseProduct,
                                                        variant: activeVariant,
                                                        totalUnitsOverride:
                                                            nextTotalUnits,
                                                        syncInputs: true,
                                                      );
                                                    },
                                              )
                                            else
                                              Row(
                                                children: [
                                                  csInput,
                                                  const SizedBox(width: 8),
                                                  utInput,
                                                ],
                                              ),
                                            const SizedBox(height: 8),
                                            if (isGhee &&
                                                kgCtrl != null &&
                                                marginCtrl != null)
                                              _buildGheeKgMarginRow(
                                                keyPrefix: 'order',
                                                cartKey: cartKey,
                                                product: product,
                                                baseProduct: baseProduct,
                                                activeVariant: activeVariant,
                                                kgCtrl: kgCtrl,
                                                marginCtrl: marginCtrl,
                                                unitsPerKg: gheeUnitsPerKg,
                                                casesVal: casesVal,
                                                unitsVal: unitsVal,
                                                marginVal: marginVal,
                                              )
                                            else
                                              Center(
                                                child: SizedBox(
                                                  width: 158,
                                                  child: Column(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .center,
                                                    children: [
                                                      const Text(
                                                        'Scheme',
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: TextStyle(
                                                          fontSize: 10.5,
                                                          color: Color(
                                                            0xFF64748B,
                                                          ),
                                                          fontWeight:
                                                              FontWeight.w600,
                                                        ),
                                                      ),
                                                      const SizedBox(height: 3),
                                                      schemeField,
                                                    ],
                                                  ),
                                                ),
                                              ),
                                          ],
                                        );
                                      },
                                    ),
                                    if (cartItem != null &&
                                        cartItem.totalUnits > 0)
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            top: 6,
                                          ),
                                          child: Text(
                                            CurrencyFormatter.format(
                                              cartItem.total,
                                            ),
                                            key: ValueKey(
                                              'order_card_amount_$cartKey',
                                            ),
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF0F766E),
                                            ),
                                          ),
                                        ),
                                      ),
                                    if (otherPackItems.isNotEmpty) ...[
                                      const SizedBox(height: 6),
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 4,
                                        children: otherPackItems.map((it) {
                                          final lbl = group.hasGroupedSkus
                                              ? it.displayName
                                              : (it.variantLabel ?? it.packing);
                                          final qtyStr = [
                                            if (it.cases > 0) '${it.cases} CS',
                                            if (it.units > 0) '${it.units} UT',
                                          ].join(' ');
                                          return InkWell(
                                            onTap: () {
                                              if (group.hasGroupedSkus) {
                                                setState(() {
                                                  _selectedSkuIdByGroup[group
                                                          .groupKey] =
                                                      it.productId;
                                                  final nextKey =
                                                      OrderItem.cartKeyFor(
                                                        it.productId,
                                                        null,
                                                      );
                                                  final existing =
                                                      _cart[nextKey];
                                                  final nextSku = group.skus
                                                      .firstWhere(
                                                        (s) =>
                                                            s.id ==
                                                            it.productId,
                                                        orElse: () =>
                                                            baseProduct,
                                                      );
                                                  final upk =
                                                      _isGowardhanGheeProduct(
                                                        nextSku,
                                                      )
                                                      ? _gheeUnitsPerKgFor(
                                                          nextSku,
                                                        )
                                                      : 0.0;
                                                  final nextKg =
                                                      (upk > 0 &&
                                                          (existing?.totalUnits ??
                                                                  0) >
                                                              0)
                                                      ? GowardhanGheeHelper.kgFromUnits(
                                                          totalUnits: existing!
                                                              .totalUnits,
                                                          unitsPerKg: upk,
                                                        )
                                                      : 0.0;
                                                  final isMultiNext =
                                                      upk <= 0 &&
                                                      nextSku
                                                          .hasMultiTierPacking;
                                                  if (isMultiNext) {
                                                    _seedTierUiState(
                                                      nextKey,
                                                      existing?.totalUnits ?? 0,
                                                      unitsPerCase:
                                                          nextSku.unitsPerCase,
                                                      pcsPerPatti:
                                                          nextSku.pcsPerPatti,
                                                      pattiPerOuter:
                                                          nextSku.pattiPerOuter,
                                                      pcsPerOuter:
                                                          nextSku.pcsPerOuter,
                                                      pcsPerJar:
                                                          nextSku.pcsPerJar,
                                                    );
                                                  }
                                                  _syncControllersForProduct(
                                                    nextKey,
                                                    existing?.cases ?? 0,
                                                    existing?.units ?? 0,
                                                    discountPercent:
                                                        existing
                                                            ?.discountPercent ??
                                                        _schemeByKey[nextKey] ??
                                                        0.0,
                                                    schemePerCase:
                                                        existing
                                                            ?.schemePerCase ??
                                                        _schemeCaseAmtByKey[nextKey] ??
                                                        0.0,
                                                    marginPercent:
                                                        existing
                                                            ?.gheeMarginPerKg ??
                                                        _marginByKey[nextKey] ??
                                                        0.0,
                                                    kg: nextKg,
                                                    syncSchemeText: true,
                                                    syncMarginText: true,
                                                    syncKgText: true,
                                                  );
                                                });
                                              } else if (it.variantLabel !=
                                                  null) {
                                                setState(() {
                                                  _selectedVariantLabelByProduct[baseProduct
                                                          .id] =
                                                      it.variantLabel!;
                                                });
                                              }
                                            },
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 7,
                                                    vertical: 2,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFF0FDF4),
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                                border: Border.all(
                                                  color: const Color(
                                                    0xFFBBF7D0,
                                                  ),
                                                ),
                                              ),
                                              child: Text(
                                                '✓ $lbl: $qtyStr',
                                                style: const TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: Color(0xFF15803D),
                                                ),
                                              ),
                                            ),
                                          );
                                        }).toList(),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
  }

  Widget _buildGheeKgMarginRow({
    required String keyPrefix,
    required String cartKey,
    required CatalogProduct product,
    required CatalogProduct baseProduct,
    required ProductPackVariant? activeVariant,
    required TextEditingController kgCtrl,
    required TextEditingController marginCtrl,
    required double unitsPerKg,
    required int casesVal,
    required int unitsVal,
    required double marginVal,
    VoidCallback? onAfterChange,
  }) {
    final upkStr = GowardhanGheeHelper.formatUnitsPerKg(unitsPerKg);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            _buildCompactOrderInput(
              key: ValueKey('${keyPrefix}_kg_input_$cartKey'),
              label: upkStr.isNotEmpty ? 'KG ($upkStr UT/kg)' : 'KG',
              controller: kgCtrl,
              decimal: true,
              maxDecimals: 3,
              hintText: '0',
              suffixText: 'kg',
              isActive: casesVal > 0 || unitsVal > 0,
              activeFillColor: const Color(0xFFF0FDFA),
              activeBorderColor: const Color(0xFF0F766E),
              onChanged: (val) {
                final parsedKg = _parseKgInput(val);
                _updateCartItem(
                  baseProduct,
                  variant: activeVariant,
                  kg: parsedKg,
                  syncKgText: false,
                );
                onAfterChange?.call();
              },
            ),
            const SizedBox(width: 8),
            _buildCompactOrderInput(
              key: ValueKey('${keyPrefix}_margin_input_$cartKey'),
              label: 'Margin (₹/kg)',
              controller: marginCtrl,
              decimal: true,
              maxDecimals: 2,
              hintText: '100',
              prefixText: '₹',
              suffixText: '/kg',
              isActive: marginVal > 0,
              activeFillColor: const Color(0xFFFEF3C7),
              activeBorderColor: const Color(0xFFB45309),
              onChanged: (val) {
                final parsedMargin = _parseMarginInput(val);
                _updateCartItem(
                  baseProduct,
                  variant: activeVariant,
                  marginPercent: parsedMargin,
                  syncKgText: false,
                  syncMarginText: false,
                );
                onAfterChange?.call();
              },
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 5,
          runSpacing: 5,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text(
              'Std ₹/kg:',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: Color(0xFF64748B),
              ),
            ),
            for (final preset in GowardhanGheeHelper.standardMarginsPerKg)
              InkWell(
                key: ValueKey(
                  '${keyPrefix}_ghee_margin_chip_${preset.round()}_$cartKey',
                ),
                borderRadius: BorderRadius.circular(6),
                onTap: () {
                  final isSelected = (marginVal - preset).abs() < 0.01;
                  final nextVal = isSelected ? 0.0 : preset;
                  final nextText = _formatNumInput(nextVal);
                  _setControllerText(marginCtrl, nextText);
                  _updateCartItem(
                    baseProduct,
                    variant: activeVariant,
                    marginPercent: nextVal,
                    syncKgText: false,
                    syncMarginText: true,
                  );
                  onAfterChange?.call();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3.5,
                  ),
                  decoration: BoxDecoration(
                    color: (marginVal - preset).abs() < 0.01
                        ? const Color(0xFFFEF3C7)
                        : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: (marginVal - preset).abs() < 0.01
                          ? const Color(0xFFB45309)
                          : const Color(0xFFCBD5E1),
                      width: (marginVal - preset).abs() < 0.01 ? 1.4 : 1.0,
                    ),
                  ),
                  child: Text(
                    '₹${preset.round()}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: (marginVal - preset).abs() < 0.01
                          ? const Color(0xFFB45309)
                          : const Color(0xFF334155),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildMultiTierOrderInputs({
    required String keyPrefix,
    required String cartKey,
    required CatalogProduct product,
    required TextEditingController csCtrl,
    required TextEditingController qtyCtrl,
    required ValueChanged<int> onTotalUnitsChanged,
  }) {
    final options = _orderUnitOptionsFor(product);
    final defaultCode = _defaultOrderUnitCode(
      pcsPerPatti: product.pcsPerPatti,
      pcsPerJar: product.pcsPerJar,
      pcsPerOuter: product.effectivePcsPerOuter,
    );
    final rawCode = _selectedOrderUnitByKey[cartKey] ?? defaultCode;
    final activeOpt = options.firstWhere(
      (o) => o.code == rawCode,
      orElse: () => options.firstWhere(
        (o) => o.code == defaultCode,
        orElse: () => options.last,
      ),
    );
    final curCases = (int.tryParse(csCtrl.text.trim()) ?? 0).clamp(0, 99999);
    final curQty = (int.tryParse(qtyCtrl.text.trim()) ?? 0).clamp(0, 99999);
    final locked = _lockedTiersByKey[cartKey] ?? const <String, int>{};

    int totalUnitsFor(
      String code,
      int qty,
      Map<String, int> extraLocked,
      int cases,
    ) {
      var sum = cases * product.unitsPerCase;
      for (final opt in options) {
        final count = opt.code == code ? qty : (extraLocked[opt.code] ?? 0);
        if (count > 0) sum += count * opt.pcsPerUnit;
      }
      return sum;
    }

    final totalUnits = totalUnitsFor(activeOpt.code, curQty, locked, curCases);
    final breakdown = totalUnits > 0
        ? PackHierarchyHelper.formatBreakdown(
            totalUnits: totalUnits,
            unitsPerCase: product.unitsPerCase,
            enteredCases: OrderCatalogService.hasQuantityScopedCombo(
              firm: product.firm, productId: product.id,
              variantLabel: _activeVariantFor(product)?.label,
            ) ? curCases : null,
            pcsPerPatti: product.pcsPerPatti,
            pattiPerOuter: product.pattiPerOuter,
            pcsPerOuter: product.pcsPerOuter,
            pcsPerJar: product.pcsPerJar,
          )
        : '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              flex: 2,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'CS',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: Color(0xFF64748B),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  SizedBox(
                    height: 38,
                    child: TextField(
                      key: ValueKey('${keyPrefix}_tier_cs_input_$cartKey'),
                      controller: csCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: InputDecoration(
                        hintText: '0',
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        filled: true,
                        fillColor: curCases > 0
                            ? const Color(0xFFF0FDFA)
                            : Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: const BorderSide(
                            color: Color(0xFFCBD5E1),
                          ),
                        ),
                      ),
                      onChanged: (val) {
                        final nextCases = (int.tryParse(val.trim()) ?? 0).clamp(
                          0,
                          99999,
                        );
                        onTotalUnitsChanged(
                          totalUnitsFor(
                            activeOpt.code,
                            curQty,
                            locked,
                            nextCases,
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Qty',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: Color(0xFF64748B),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  SizedBox(
                    height: 38,
                    child: TextField(
                      key: ValueKey('${keyPrefix}_tier_qty_input_$cartKey'),
                      controller: qtyCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                        color: Color(0xFF0F172A),
                      ),
                      decoration: InputDecoration(
                        hintText: '0',
                        hintStyle: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF94A3B8),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        filled: true,
                        fillColor: curQty > 0
                            ? const Color(0xFFF0FDFA)
                            : Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: const BorderSide(
                            color: Color(0xFFCBD5E1),
                          ),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(
                            color: curQty > 0
                                ? const Color(0xFF0F766E)
                                : const Color(0xFFCBD5E1),
                            width: curQty > 0 ? 1.4 : 1.0,
                          ),
                        ),
                      ),
                      onChanged: (val) {
                        final nextQty = (int.tryParse(val.trim()) ?? 0).clamp(
                          0,
                          99999,
                        );
                        _selectedOrderUnitByKey[cartKey] = activeOpt.code;
                        onTotalUnitsChanged(
                          totalUnitsFor(
                            activeOpt.code,
                            nextQty,
                            locked,
                            curCases,
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Order Unit',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: Color(0xFF64748B),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  SizedBox(
                    height: 38,
                    child: DropdownButtonFormField<String>(
                      key: ValueKey(
                        '${keyPrefix}_tier_unit_dropdown_${cartKey}_${activeOpt.code}',
                      ),
                      initialValue: activeOpt.code,
                      isDense: true,
                      isExpanded: true,
                      itemHeight: kMinInteractiveDimension,
                      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
                      decoration: InputDecoration(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 8,
                        ),
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: const BorderSide(
                            color: Color(0xFFCBD5E1),
                          ),
                        ),
                      ),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A),
                      ),
                      items: [
                        for (final opt in options)
                          DropdownMenuItem<String>(
                            value: opt.code,
                            child: Text(
                              opt.label,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (nextCode) {
                        if (nextCode == null || nextCode == activeOpt.code) {
                          return;
                        }
                        final updatedLocked = Map<String, int>.from(locked);
                        final pulledFromLocked = updatedLocked.remove(nextCode);
                        int nextQty = curQty;
                        if (curQty == 0 &&
                            pulledFromLocked != null &&
                            pulledFromLocked > 0) {
                          nextQty = pulledFromLocked;
                          _setControllerText(qtyCtrl, '$pulledFromLocked');
                        }
                        if (updatedLocked.isEmpty) {
                          _lockedTiersByKey.remove(cartKey);
                        } else {
                          _lockedTiersByKey[cartKey] = updatedLocked;
                        }
                        _selectedOrderUnitByKey[cartKey] = nextCode;
                        onTotalUnitsChanged(
                          totalUnitsFor(
                            nextCode,
                            nextQty,
                            updatedLocked,
                            curCases,
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            if (curQty > 0 && options.length > 1) ...[
              const SizedBox(width: 6),
              Tooltip(
                message: 'Add another unit (e.g. Outer + Patti)',
                child: InkWell(
                  key: ValueKey('${keyPrefix}_tier_add_btn_$cartKey'),
                  borderRadius: BorderRadius.circular(8),
                  onTap: () {
                    final updatedLocked = Map<String, int>.from(locked);
                    updatedLocked[activeOpt.code] =
                        (updatedLocked[activeOpt.code] ?? 0) + curQty;
                    _lockedTiersByKey[cartKey] = updatedLocked;
                    final idx = options.indexWhere(
                      (o) => o.code == activeOpt.code,
                    );
                    final nextOpt = options[(idx + 1) % options.length];
                    _selectedOrderUnitByKey[cartKey] = nextOpt.code;
                    _setControllerText(qtyCtrl, '');
                    onTotalUnitsChanged(
                      totalUnitsFor(nextOpt.code, 0, updatedLocked, curCases),
                    );
                  },
                  child: Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEEF2FF),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF4F46E5)),
                    ),
                    child: const Icon(
                      Icons.add_rounded,
                      size: 18,
                      color: Color(0xFF3730A3),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        if (locked.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final opt in options)
                if ((locked[opt.code] ?? 0) > 0)
                  InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () {
                      final updatedLocked = Map<String, int>.from(locked)
                        ..remove(opt.code);
                      if (updatedLocked.isEmpty) {
                        _lockedTiersByKey.remove(cartKey);
                      } else {
                        _lockedTiersByKey[cartKey] = updatedLocked;
                      }
                      onTotalUnitsChanged(
                        totalUnitsFor(
                          activeOpt.code,
                          curQty,
                          updatedLocked,
                          curCases,
                        ),
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEEF2FF),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFFC7D2FE)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${locked[opt.code]} ${opt.shortLabel} (${locked[opt.code]! * opt.pcsPerUnit} PCS)',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF3730A3),
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(
                            Icons.close_rounded,
                            size: 12,
                            color: Color(0xFF4338CA),
                          ),
                        ],
                      ),
                    ),
                  ),
            ],
          ),
        ],
        if (totalUnits > 0) ...[
          const SizedBox(height: 5),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFFF0FDFA),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: const Color(0xFF99F6E4)),
            ),
            child: Text(
              breakdown.isNotEmpty
                  ? '= $totalUnits ${product.defaultUnit} ($breakdown)'
                  : '= $totalUnits ${product.defaultUnit}',
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: Color(0xFF0F766E),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildCompactOrderInput({
    Key? key,
    required String label,
    Widget? labelWidget,
    required TextEditingController controller,
    required bool isActive,
    required ValueChanged<String> onChanged,
    bool decimal = false,
    int maxDecimals = 2,
    String? hintText,
    String? prefixText,
    String? suffixText,
    Color activeFillColor = const Color(0xFFEFF6FF),
    Color activeBorderColor = _bookingBlue,
  }) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          labelWidget ??
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 10.5,
                  color: Color(0xFF64748B),
                  fontWeight: FontWeight.w600,
                ),
              ),
          const SizedBox(height: 3),
          SizedBox(
            height: 38,
            child: TextField(
              key: key,
              controller: controller,
              keyboardType: TextInputType.numberWithOptions(decimal: decimal),
              inputFormatters: [
                decimal
                    ? FilteringTextInputFormatter.allow(
                        RegExp('^\\d*\\.?\\d{0,$maxDecimals}'),
                      )
                    : FilteringTextInputFormatter.digitsOnly,
              ],
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 13,
                color: Color(0xFF0F172A),
              ),
              decoration: InputDecoration(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 7,
                  vertical: 8,
                ),
                hintText: hintText,
                hintStyle: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF94A3B8),
                ),
                prefixText: prefixText,
                prefixStyle: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF475569),
                ),
                suffixText: suffixText,
                suffixStyle: TextStyle(
                  fontSize: suffixText != null && suffixText.length > 1
                      ? 9.5
                      : 11,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF64748B),
                ),
                filled: true,
                fillColor: isActive ? activeFillColor : Colors.white,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(
                    color: isActive
                        ? activeBorderColor
                        : const Color(0xFFCBD5E1),
                    width: isActive ? 1.4 : 1.0,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: activeBorderColor, width: 1.6),
                ),
              ),
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOutletInfoTab() {
    final provider = context.watch<CollectionProvider>();
    final pendingDue = provider.getTotalBalanceForShop(widget.shop.id);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.shop.name.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Owner: ${widget.shop.ownerName ?? 'Not set'}',
                  style: const TextStyle(
                    color: Color(0xFF64748B),
                    fontSize: 13,
                  ),
                ),
                Text(
                  'Address: ${widget.shop.address}',
                  style: const TextStyle(
                    color: Color(0xFF64748B),
                    fontSize: 13,
                  ),
                ),
                Text(
                  'Mobile: ${widget.shop.mobileNumber}',
                  style: const TextStyle(
                    color: Color(0xFF64748B),
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: pendingDue > 0
                        ? const Color(0xFFFEF2F2)
                        : AppTheme.manasLight,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: pendingDue > 0
                          ? AppTheme.balanceDueColor.withValues(alpha: 0.3)
                          : AppTheme.manasBorder,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.account_balance_wallet_outlined,
                        size: 15,
                        color: pendingDue > 0
                            ? AppTheme.balanceDueColor
                            : AppTheme.manasPrimary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Pending Due: ${CurrencyFormatter.format(pendingDue)}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: pendingDue > 0
                              ? AppTheme.balanceDueColor
                              : AppTheme.manasPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.phone_rounded, size: 16),
                        label: const Text('Call'),
                        onPressed: widget.shop.mobileNumber.isNotEmpty
                            ? () => launchUrl(
                                Uri.parse('tel:${widget.shop.mobileNumber}'),
                              )
                            : null,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(
                          Icons.chat_outlined,
                          size: 16,
                          color: Color(0xFF16A34A),
                        ),
                        label: const Text(
                          'WhatsApp',
                          style: TextStyle(color: Color(0xFF16A34A)),
                        ),
                        onPressed: widget.shop.mobileNumber.isNotEmpty
                            ? () {
                                final clean = widget.shop.mobileNumber
                                    .replaceAll(RegExp(r'[^0-9]'), '');
                                final phone = clean.length == 10
                                    ? '91$clean'
                                    : clean;
                                launchUrl(
                                  Uri.parse('https://wa.me/$phone'),
                                  mode: LaunchMode.externalApplication,
                                );
                              }
                            : null,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.navigation_rounded, size: 16),
                        label: const Text('Map'),
                        onPressed: widget.shop.mapsUrl != null
                            ? () => launchUrl(
                                Uri.parse(widget.shop.mapsUrl!),
                                mode: LaunchMode.externalApplication,
                              )
                            : null,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          OutletActivityLogSection(
            shopId: widget.shop.id,
            repeatActionLabel: 'Repeat',
            onRepeatOrder: (ord) {
              setState(() {
                _selectedFirm = ord.firm;
                for (final item in ord.items) {
                  final compKey = item.company.trim().toLowerCase();
                  if (compKey.isNotEmpty) {
                    _expandedCompanies
                      ..clear()
                      ..add(compKey);
                  }
                  _cart[item.cartKey] = item.copyWith();
                  if (item.schemePerCase > 0) {
                    _schemeAmtModeKeys.add(item.cartKey);
                    _schemeCaseAmtByKey[item.cartKey] = item.schemePerCase;
                  } else {
                    _schemeAmtModeKeys.remove(item.cartKey);
                    _schemeCaseAmtByKey.remove(item.cartKey);
                  }
                  if (item.discountPercent > 0) {
                    _schemeByKey[item.cartKey] = item.discountPercent;
                  }
                  if (item.variantLabel != null &&
                      item.variantLabel!.isNotEmpty) {
                    _selectedVariantLabelByProduct[item.productId] =
                        item.variantLabel!;
                  }
                  _syncControllersForProduct(
                    item.cartKey,
                    item.cases,
                    item.units,
                    discountPercent: item.discountPercent,
                    schemePerCase: item.schemePerCase,
                    syncSchemeText: true,
                  );
                }
                _tabController.animateTo(2);
              });
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    'Loaded ${ord.items.length} item(s) from #${ord.orderNumber}',
                  ),
                  duration: const Duration(seconds: 2),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildOnLocationStatusCard(CollectionProvider provider) {
    final shopCoords = ShopProximityHelper.resolveShopCoordinates(widget.shop);
    return ValueListenableBuilder<({double latitude, double longitude})?>(
      valueListenable: LocationTrackingService().livePositionNotifier,
      builder: (context, livePos, _) {
        final dist = ShopProximityHelper.distanceMeters(
          shop: widget.shop,
          currentPosition: livePos,
        );
        final bool isOnLocation =
            dist != null && ShopProximityHelper.isWithinRadius(dist);
        final String statusSubtitle;
        final Color statusColor;
        if (shopCoords == null) {
          statusSubtitle = 'Store GPS not saved yet';
          statusColor = const Color(0xFF64748B);
        } else if (dist == null) {
          statusSubtitle = 'Fetching your GPS location...';
          statusColor = const Color(0xFFD97706);
        } else if (isOnLocation) {
          statusSubtitle =
              'Verified at store (${ShopProximityHelper.formatDistanceLabel(dist)})';
          statusColor = const Color(0xFF15803D);
        } else {
          final distLabel = dist < 1000
              ? '${dist.round()} m away'
              : '${(dist / 1000).toStringAsFixed(1)} km away';
          statusSubtitle = 'Not at store • $distLabel (outside 75 m)';
          statusColor = const Color(0xFFDC2626);
        }

        return Container(
          key: const ValueKey('order_on_location_status_card'),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: isOnLocation
                  ? const [Color(0xFFECFDF5), Color(0xFFF0FDF4)]
                  : const [Color(0xFFF8FAFC), Color(0xFFFFFFFF)],
            ),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isOnLocation
                  ? const Color(0xFF86EFAC)
                  : const Color(0xFFE2E8F0),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Location Check',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      statusSubtitle,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: statusColor,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                'On Location',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: statusColor,
                ),
              ),
              const SizedBox(width: 8),
              Switch(
                key: const ValueKey('on_location_auto_switch'),
                value: isOnLocation,
                onChanged: null,
                activeThumbColor: Colors.white,
                activeTrackColor: const Color(0xFF15803D),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Tabular Submit Order Tab + Empty-Cart "No Order / Reason" Flow
  Widget _buildSubmitOrderTab() {
    final provider = context.read<CollectionProvider>();
    if (_cart.isEmpty) {
      return Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEFCE8),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFDE68A)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Outlet details',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF92400E),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          provider
                              .formatOutletDisplay(widget.shop.name)
                              .toUpperCase(),
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.shop.routeName,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF475569),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  _buildOnLocationStatusCard(provider),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEFCE8),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Text(
                            'Reason for Not Ordering',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        InkWell(
                          key: const ValueKey('select_no_order_reason_btn'),
                          borderRadius: BorderRadius.circular(10),
                          onTap: () async {
                            final picked = await _openNoOrderReasonSheet();
                            if (picked != null && mounted) {
                              setState(() => _selectedNoOrderReason = picked);
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 13,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: const Color(0xFFCBD5E1),
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _selectedNoOrderReason ?? 'Select Reason',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: _selectedNoOrderReason != null
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: _selectedNoOrderReason != null
                                          ? const Color(0xFF0F172A)
                                          : const Color(0xFF94A3B8),
                                    ),
                                  ),
                                ),
                                const Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  color: Color(0xFF64748B),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _notesController,
                          decoration: InputDecoration(
                            hintText: 'Optional visit remark...',
                            hintStyle: const TextStyle(fontSize: 12),
                            filled: true,
                            fillColor: const Color(0xFFF8FAFC),
                            isDense: true,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: () => _tabController.animateTo(0),
                          icon: const Icon(Icons.add_shopping_cart, size: 16),
                          label: const Text('Add Products Instead'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            decoration: BoxDecoration(
              color: Colors.white,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 10,
                  offset: const Offset(0, -3),
                ),
              ],
            ),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'TOTAL AMOUNT: 0.00',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF16A34A),
                      ),
                    ),
                  ),
                  ElevatedButton(
                    key: const ValueKey('no_order_submit_btn'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _bookingBlue,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 26,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: _isSubmitting ? null : _submitNoOrder,
                    child: _isSubmitting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            _selectedNoOrderReason != null
                                ? 'Save No Order'
                                : 'Next',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14.5,
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    final hasAmount = _totalAmount > 0;
    final hasKg = _totalKg > 0;

    return Column(
      children: [
        // Scrollable Status, Summary Strip, Tabular Items & Notes (Zero vertical overflow on 320px/short screens)
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.all(10),
            itemCount: _cart.values.length + 3,
            separatorBuilder: (context, index) => const SizedBox(height: 8),
            itemBuilder: (ctx, index) {
              if (index == 0) {
                return _buildOnLocationStatusCard(provider);
              }
              if (index == 1) {
                return Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEFCE8),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                  ),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 14,
                    runSpacing: 8,
                    children: [
                      if (hasAmount)
                        _buildSummaryPill(
                          'Amount',
                          _totalAmount.toStringAsFixed(2),
                        ),
                      _buildSummaryPill('Lines', '${_cart.length}'),
                      _buildSummaryPill('Case/Bags', '$_totalCases'),
                      _buildSummaryPill('Unit', '$_totalUnits'),
                      if (hasKg)
                        _buildSummaryPill('Kg', _totalKg.toStringAsFixed(2))
                      else
                        _buildSummaryPill('Total Pcs', '$_totalAllUnits'),
                    ],
                  ),
                );
              }
              if (index == _cart.values.length + 2) {
                return Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: TextField(
                    controller: _notesController,
                    decoration: InputDecoration(
                      hintText: 'Order notes / remarks (Optional)...',
                      hintStyle: const TextStyle(fontSize: 12),
                      filled: true,
                      fillColor: Colors.white,
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                );
              }
              final item = _cart.values.elementAt(index - 2);
              final itemHasRate = item.rate > 0;

              return InkWell(
                onTap: () => _showOrderItemEditDialog(item),
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(12, 10, 8, 12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Bold Product Name + Red Trash Icon
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.displayName,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13.5,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                if (item.comboParentKey != null &&
                                    item.comboParentKey!.isNotEmpty)
                                  Container(
                                    margin: const EdgeInsets.only(top: 3),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: item.isFreeGift
                                          ? const Color(0xFFDCFCE7)
                                          : const Color(0xFFEFF6FF),
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      item.isFreeGift
                                          ? 'Auto Combo Child • FREE (Tap trash to remove)'
                                          : 'Auto Combo Child (Tap trash to remove)',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w800,
                                        color: item.isFreeGift
                                            ? const Color(0xFF15803D)
                                            : const Color(0xFF1D4ED8),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.edit_outlined,
                              size: 18,
                              color: _bookingBlue,
                            ),
                            tooltip: 'Edit CS / UT',
                            padding: const EdgeInsets.all(4),
                            constraints: const BoxConstraints(),
                            onPressed: () => _showOrderItemEditDialog(item),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            key: ValueKey('cart_remove_${item.cartKey}'),
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 20,
                              color: Color(0xFFDC2626),
                            ),
                            tooltip: 'Remove item',
                            padding: const EdgeInsets.all(4),
                            constraints: const BoxConstraints(),
                            onPressed: () {
                              setState(() {
                                if (item.comboParentKey != null &&
                                    item.comboParentKey!.isNotEmpty) {
                                  _dismissedComboChildKeys.add(
                                    '${item.comboParentKey}::${item.baseCartKey}',
                                  );
                                } else {
                                  final childKeys = _cart.values
                                      .where(
                                        (c) => c.comboParentKey == item.cartKey,
                                      )
                                      .map((c) => c.cartKey)
                                      .toList();
                                  for (final ck in childKeys) {
                                    _cart.remove(ck);
                                  }
                                  _dismissedComboChildKeys.removeWhere(
                                    (k) => k.startsWith('${item.cartKey}::'),
                                  );
                                  _userOverrodeSchemeKeys.remove(item.cartKey);
                                }
                                _cart.remove(item.cartKey);
                                _schemeByKey.remove(item.cartKey);
                                _schemeCaseAmtByKey.remove(item.cartKey);
                                _marginByKey.remove(item.cartKey);
                                _lockedTiersByKey.remove(item.cartKey);
                                _setControllerText(
                                  _tierQtyControllers[item.cartKey],
                                  '',
                                );
                                _syncControllersForProduct(
                                  item.cartKey,
                                  0,
                                  0,
                                  discountPercent: 0.0,
                                  schemePerCase: 0.0,
                                  marginPercent: 0.0,
                                  kg: 0.0,
                                  syncSchemeText: true,
                                  syncMarginText: true,
                                  syncKgText: true,
                                );
                              });
                            },
                          ),
                        ],
                      ),
                      if (item.hasMultiTierPacking &&
                          item.tierBreakdownLabel.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEEF2FF),
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(color: const Color(0xFFC7D2FE)),
                          ),
                          child: Text(
                            'Pack: ${item.tierBreakdownLabel} (= ${item.totalUnits} ${item.unit})',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF3730A3),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),

                      // Clean Aligned Table Grid
                      Row(
                        children: [
                          if (itemHasRate)
                            Expanded(
                              flex: 3,
                              child: _buildTableCell(
                                'Sale Rate',
                                (item.saleRateWithGst > 0
                                        ? item.saleRateWithGst
                                        : item.rate)
                                    .toStringAsFixed(2),
                                align: TextAlign.left,
                              ),
                            )
                          else
                            Expanded(
                              flex: 3,
                              child: _buildTableCell(
                                'Pack / Unit',
                                '1 CS = ${item.unitsPerCase} ${item.unit}',
                                align: TextAlign.left,
                              ),
                            ),
                          Expanded(
                            flex: 2,
                            child: _buildTableCell(
                              'CS',
                              '${item.cases}',
                              align: TextAlign.center,
                              isBoldVal: true,
                            ),
                          ),
                          Expanded(
                            flex: 2,
                            child: _buildTableCell(
                              'UT',
                              '${item.units}',
                              align: TextAlign.center,
                              isBoldVal: true,
                            ),
                          ),
                          if (item.gheeMarginPerKg > 0)
                            Expanded(
                              flex: 2,
                              child: _buildTableCell(
                                'Margin',
                                '₹${_formatNumInput(item.gheeMarginPerKg)}/kg',
                                align: TextAlign.center,
                                isBoldVal: true,
                              ),
                            ),
                          if (item.discountPercent > 0)
                            Expanded(
                              flex: 2,
                              child: _buildTableCell(
                                item.gheeMarginPerKg > 0 ? 'Disc' : 'Scheme',
                                _formatPercentLabel(item.discountPercent),
                                align: TextAlign.center,
                                isBoldVal: true,
                              ),
                            ),
                          if (item.orderedKg > 0)
                            Expanded(
                              flex: 2,
                              child: _buildTableCell(
                                'Kg',
                                item.orderedKg.toStringAsFixed(2),
                                align: TextAlign.right,
                              ),
                            )
                          else
                            Expanded(
                              flex: 2,
                              child: _buildTableCell(
                                'Total',
                                '${item.totalUnits}',
                                align: TextAlign.right,
                              ),
                            ),
                          if (item.subtotal > 0)
                            Expanded(
                              flex: 3,
                              child: _buildTableCell(
                                'Amount',
                                item.subtotal.toStringAsFixed(2),
                                align: TextAlign.right,
                                isBoldVal: true,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),

        // Compact Bottom Total & Submit Footer (Zero vertical overflow even on 320px/keyboard screens)
        Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          decoration: BoxDecoration(
            color: Colors.white,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.08),
                blurRadius: 10,
                offset: const Offset(0, -3),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _totalAmount > 0 ? 'TOTAL AMOUNT:' : 'TOTAL ORDER:',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF16A34A),
                        ),
                      ),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _totalAmount > 0
                              ? CurrencyFormatter.format(_totalAmount)
                              : '$_totalCases CS, $_totalUnits UT',
                          style: const TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF16A34A),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _bookingBlue,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: _isSubmitting ? null : _submitOrder,
                  child: _isSubmitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'Submit Order',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14.5,
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTableCell(
    String header,
    String value, {
    TextAlign align = TextAlign.left,
    bool isBoldVal = false,
  }) {
    final crossAlign = align == TextAlign.right
        ? CrossAxisAlignment.end
        : (align == TextAlign.center
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start);
    return Column(
      crossAxisAlignment: crossAlign,
      children: [
        Text(
          header,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 10.5,
            color: Color(0xFF64748B),
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: isBoldVal ? FontWeight.w800 : FontWeight.w600,
              color: const Color(0xFF0F172A),
            ),
          ),
        ),
      ],
    );
  }

  void _showOrderItemEditDialog(OrderItem item) {
    final isGhee = item.isGowardhanGhee;
    final isMultiTier = !isGhee && item.hasMultiTierPacking;
    final initDecomp = isMultiTier && item.totalUnits > 0
        ? PackHierarchyHelper.decomposeTotalUnits(
            totalUnits: item.totalUnits,
            unitsPerCase: item.unitsPerCase,
            enteredCases: _scopedEnteredCases(item),
            pcsPerPatti: item.pcsPerPatti,
            pattiPerOuter: item.pattiPerOuter,
            pcsPerOuter: item.pcsPerOuter,
            pcsPerJar: item.pcsPerJar,
          )
        : (cases: item.cases, outers: 0, jars: 0, pattis: 0, units: item.units);
    final csCtrl = TextEditingController(text: '${initDecomp.cases}');
    final outerCtrl = TextEditingController(
      text: initDecomp.outers > 0 ? '${initDecomp.outers}' : '',
    );
    final jarCtrl = TextEditingController(
      text: initDecomp.jars > 0 ? '${initDecomp.jars}' : '',
    );
    final pattiCtrl = TextEditingController(
      text: initDecomp.pattis > 0 ? '${initDecomp.pattis}' : '',
    );
    final utCtrl = TextEditingController(text: '${initDecomp.units}');
    final gheeUpk = item.gheeUnitsPerKg;
    final gheeLivePricing = isGhee
        ? OrderCatalogService.getLivePricing(
            item.productId,
            variantLabel: item.variantLabel,
          )
        : null;
    final gheeCatalogProd = isGhee
        ? OrderCatalogService.findProductById(item.productId)
        : null;
    final double resolvedMrp = (gheeLivePricing?.mrp ?? 0.0) > 0
        ? gheeLivePricing!.mrp
        : (gheeCatalogProd?.mrp ?? 0.0);
    final double fallbackCatalogRate = (gheeLivePricing?.rate ?? 0.0) > 0
        ? gheeLivePricing!.rate
        : ((gheeCatalogProd?.rate ?? 0.0) > 0
              ? gheeCatalogProd!.rate
              : item.rate);
    final kgCtrl = TextEditingController(
      text: (isGhee && gheeUpk > 0 && item.totalUnits > 0)
          ? GowardhanGheeHelper.formatKg(
              GowardhanGheeHelper.kgFromUnits(
                totalUnits: item.totalUnits,
                unitsPerKg: gheeUpk,
              ),
            )
          : '',
    );
    final marginCtrl = TextEditingController(
      text: _formatNumInput(item.gheeMarginPerKg),
    );
    bool editCaseAmt =
        !isGhee &&
        (_schemeAmtModeKeys.contains(item.cartKey) || item.schemePerCase > 0);
    final double initCaseAmt = item.schemePerCase > 0
        ? item.schemePerCase
        : (_schemeCaseAmtByKey[item.cartKey] ??
              OrderItem.caseSchemeFromDiscountPercent(
                discountPercent: item.discountPercent,
                rate: item.rate,
                gstPercent: item.gstPercent,
                unitsPerCase: item.unitsPerCase,
              ));
    final schemeCtrl = TextEditingController(
      text: _formatNumInput(editCaseAmt ? initCaseAmt : item.discountPercent),
    );
    final double itemCaseSaleVal =
        (item.saleRateWithGst > 0 ? item.saleRateWithGst : item.rate) *
        (item.unitsPerCase > 0 ? item.unitsPerCase : 1);

    showDialog<void>(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (stCtx, setDlgState) {
          final parsedEditMargin = isGhee
              ? _parseMarginInput(marginCtrl.text)
              : 0.0;
          final gheeEditRev =
              (isGhee && parsedEditMargin > 0 && resolvedMrp > 0 && gheeUpk > 0)
              ? GowardhanGheeHelper.reverseFromMarginPerKg(
                  mrp: resolvedMrp,
                  catalogRate: fallbackCatalogRate,
                  gstPercent: item.gstPercent,
                  unitsPerKg: gheeUpk,
                  marginPerKg: parsedEditMargin,
                )
              : null;
          final effectiveEditRate = gheeEditRev != null
              ? gheeEditRev.rate
              : (isGhee ? fallbackCatalogRate : item.rate);
          final effectiveEditNetWithGst = gheeEditRev != null
              ? gheeEditRev.netBottleWithGst
              : (effectiveEditRate > 0
                    ? effectiveEditRate *
                          (1.0 + (item.gstPercent.clamp(0.0, 100.0) / 100.0))
                    : 0.0);
          final editCases = (int.tryParse(csCtrl.text.trim()) ?? 0).clamp(
            0,
            99999,
          );
          final editOuters = (int.tryParse(outerCtrl.text.trim()) ?? 0).clamp(
            0,
            99999,
          );
          final editJars = (int.tryParse(jarCtrl.text.trim()) ?? 0).clamp(
            0,
            99999,
          );
          final editPattis = (int.tryParse(pattiCtrl.text.trim()) ?? 0).clamp(
            0,
            99999,
          );
          final editLooseUnits = (int.tryParse(utCtrl.text.trim()) ?? 0).clamp(
            0,
            99999,
          );
          final editTotalUnits = isMultiTier
              ? PackHierarchyHelper.totalUnitsFromTiers(
                  cases: editCases,
                  outers: editOuters,
                  jars: editJars,
                  pattis: editPattis,
                  units: editLooseUnits,
                  unitsPerCase: item.unitsPerCase,
                  pcsPerPatti: item.pcsPerPatti,
                  pattiPerOuter: item.pattiPerOuter,
                  pcsPerOuter: item.pcsPerOuter,
                  pcsPerJar: item.pcsPerJar,
                )
              : ((editCases * (item.unitsPerCase > 0 ? item.unitsPerCase : 1)) +
                    editLooseUnits);
          final editBreakdown = isMultiTier && editTotalUnits > 0
              ? PackHierarchyHelper.formatBreakdown(
                  totalUnits: editTotalUnits,
                  unitsPerCase: item.unitsPerCase,
                  pcsPerPatti: item.pcsPerPatti,
                  pattiPerOuter: item.pattiPerOuter,
                  pcsPerOuter: item.pcsPerOuter,
                  pcsPerJar: item.pcsPerJar,
                )
              : '';
          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            title: Text(
              item.displayName,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    gheeEditRev != null
                        ? 'Net ₹${gheeEditRev.netBottleWithGst.toStringAsFixed(2)}/${item.unit} • Disc ${_formatPercentLabel(gheeEditRev.discountPercent)}'
                        : (effectiveEditRate > 0
                              ? 'Net Rate ₹${(effectiveEditNetWithGst > 0 ? effectiveEditNetWithGst : effectiveEditRate).toStringAsFixed(2)}/${item.unit}  •  1 CS = ${item.unitsPerCase} UT'
                              : '1 CS = ${item.unitsPerCase} ${item.unit}'),
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: csCtrl,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          decoration: const InputDecoration(
                            labelText: 'Cases (CS)',
                          ),
                          onChanged: isGhee && gheeUpk > 0
                              ? (_) {
                                  final c =
                                      int.tryParse(csCtrl.text.trim()) ?? 0;
                                  final u =
                                      int.tryParse(utCtrl.text.trim()) ?? 0;
                                  final tot = (c * item.unitsPerCase) + u;
                                  kgCtrl.text = GowardhanGheeHelper.formatKg(
                                    GowardhanGheeHelper.kgFromUnits(
                                      totalUnits: tot,
                                      unitsPerKg: gheeUpk,
                                    ),
                                  );
                                }
                              : (isMultiTier
                                    ? (_) => setDlgState(() {})
                                    : null),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: utCtrl,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          decoration: const InputDecoration(
                            labelText: 'Units (UT)',
                          ),
                          onChanged: isGhee && gheeUpk > 0
                              ? (_) {
                                  final c =
                                      int.tryParse(csCtrl.text.trim()) ?? 0;
                                  final u =
                                      int.tryParse(utCtrl.text.trim()) ?? 0;
                                  final tot = (c * item.unitsPerCase) + u;
                                  kgCtrl.text = GowardhanGheeHelper.formatKg(
                                    GowardhanGheeHelper.kgFromUnits(
                                      totalUnits: tot,
                                      unitsPerKg: gheeUpk,
                                    ),
                                  );
                                }
                              : (isMultiTier
                                    ? (_) => setDlgState(() {})
                                    : null),
                        ),
                      ),
                    ],
                  ),
                  if (isMultiTier) ...[
                    const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (item.effectivePcsPerOuter > 0)
                          Expanded(
                            child: TextField(
                              controller: outerCtrl,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              decoration: InputDecoration(
                                labelText:
                                    'Outer (${item.effectivePcsPerOuter} UT)',
                              ),
                              onChanged: (_) => setDlgState(() {}),
                            ),
                          ),
                        if (item.effectivePcsPerOuter > 0 && item.pcsPerJar > 0)
                          const SizedBox(width: 8),
                        if (item.pcsPerJar > 0)
                          Expanded(
                            child: TextField(
                              controller: jarCtrl,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              decoration: InputDecoration(
                                labelText: 'Jar (${item.pcsPerJar} UT)',
                              ),
                              onChanged: (_) => setDlgState(() {}),
                            ),
                          ),
                        if ((item.effectivePcsPerOuter > 0 ||
                                item.pcsPerJar > 0) &&
                            item.pcsPerPatti > 0)
                          const SizedBox(width: 8),
                        if (item.pcsPerPatti > 0)
                          Expanded(
                            child: TextField(
                              controller: pattiCtrl,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              decoration: InputDecoration(
                                labelText: 'Patti (${item.pcsPerPatti} UT)',
                              ),
                              onChanged: (_) => setDlgState(() {}),
                            ),
                          ),
                      ],
                    ),
                    if (editTotalUnits > 0) ...[
                      const SizedBox(height: 6),
                      Text(
                        editBreakdown.isNotEmpty
                            ? '= $editTotalUnits ${item.unit} ($editBreakdown)'
                            : '= $editTotalUnits ${item.unit}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F766E),
                        ),
                      ),
                    ],
                  ],
                  const SizedBox(height: 10),
                  if (isGhee) ...[
                    Row(
                      children: [
                        if (gheeUpk > 0)
                          Expanded(
                            child: TextField(
                              controller: kgCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              inputFormatters: [
                                FilteringTextInputFormatter.allow(
                                  RegExp(r'^\d*\.?\d{0,3}'),
                                ),
                              ],
                              decoration: InputDecoration(
                                labelText:
                                    'KG (${GowardhanGheeHelper.formatUnitsPerKg(gheeUpk)} UT/kg)',
                                suffixText: 'kg',
                              ),
                              onChanged: (v) {
                                final conv = GowardhanGheeHelper.unitsFromKg(
                                  kg: _parseKgInput(v),
                                  unitsPerKg: gheeUpk,
                                  unitsPerCase: item.unitsPerCase,
                                );
                                csCtrl.text = '${conv.cases}';
                                utCtrl.text = '${conv.units}';
                              },
                            ),
                          ),
                        if (gheeUpk > 0) const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: marginCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                RegExp(r'^\d*\.?\d{0,2}'),
                              ),
                            ],
                            decoration: const InputDecoration(
                              labelText: 'Margin (₹/kg)',
                              prefixText: '₹',
                              suffixText: '/kg',
                            ),
                            onChanged: (_) => setDlgState(() {}),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text(
                          'Std ₹/kg:',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF64748B),
                          ),
                        ),
                        for (final preset
                            in GowardhanGheeHelper.standardMarginsPerKg)
                          InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: () {
                              final active =
                                  (parsedEditMargin - preset).abs() < 0.01;
                              final nextVal = active ? 0.0 : preset;
                              setDlgState(() {
                                marginCtrl.text = _formatNumInput(nextVal);
                              });
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: (parsedEditMargin - preset).abs() < 0.01
                                    ? const Color(0xFFFEF3C7)
                                    : const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color:
                                      (parsedEditMargin - preset).abs() < 0.01
                                      ? const Color(0xFFB45309)
                                      : const Color(0xFFCBD5E1),
                                ),
                              ),
                              child: Text(
                                '₹${preset.round()}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color:
                                      (parsedEditMargin - preset).abs() < 0.01
                                      ? const Color(0xFFB45309)
                                      : const Color(0xFF334155),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ] else
                    Center(
                      child: SizedBox(
                        width: 156,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            const Text(
                              'Scheme',
                              style: TextStyle(
                                fontSize: 11,
                                color: AppTheme.textSecondary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            SizedBox(
                              height: 40,
                              child: TextField(
                                controller: schemeCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                inputFormatters: [
                                  FilteringTextInputFormatter.allow(
                                    RegExp(r'^\d*\.?\d{0,2}'),
                                  ),
                                ],
                                decoration: InputDecoration(
                                  hintText: editCaseAmt && itemCaseSaleVal > 0
                                      ? '${itemCaseSaleVal.round()}'
                                      : '0',
                                  isDense: true,
                                  contentPadding: const EdgeInsets.only(
                                    left: 10,
                                    right: 4,
                                    top: 8,
                                    bottom: 8,
                                  ),
                                  suffixIconConstraints:
                                      const BoxConstraints.tightFor(
                                        width: 48,
                                        height: 32,
                                      ),
                                  suffixIcon: _buildSchemeModeToggle(
                                    item.cartKey,
                                    isCaseAmtMode: editCaseAmt,
                                    keyPrefix: 'edit_scheme_mode',
                                    height: 40,
                                    onSelectMode: (useAmt) {
                                      if (useAmt == editCaseAmt) return;
                                      if (useAmt && itemCaseSaleVal <= 0) {
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                              'Sale Rate is ₹0 — enter Scheme % instead.',
                                            ),
                                            behavior: SnackBarBehavior.floating,
                                            duration: Duration(seconds: 2),
                                          ),
                                        );
                                        return;
                                      }
                                      setDlgState(() {
                                        if (useAmt) {
                                          final pct = _parsePercentInput(
                                            schemeCtrl.text,
                                          );
                                          final amt = pct > 0
                                              ? double.parse(
                                                  OrderItem.caseSchemeFromDiscountPercent(
                                                    discountPercent: pct,
                                                    rate: item.rate,
                                                    gstPercent: item.gstPercent,
                                                    unitsPerCase:
                                                        item.unitsPerCase,
                                                  ).toStringAsFixed(2),
                                                )
                                              : 0.0;
                                          editCaseAmt = true;
                                          schemeCtrl.text = _formatNumInput(
                                            amt,
                                          );
                                        } else {
                                          final amt = _parseCaseAmountInput(
                                            schemeCtrl.text,
                                          );
                                          final pct =
                                              OrderItem.discountPercentForCaseScheme(
                                                schemePerCase: amt,
                                                rate: item.rate,
                                                gstPercent: item.gstPercent,
                                                unitsPerCase: item.unitsPerCase,
                                              );
                                          editCaseAmt = false;
                                          schemeCtrl.text = _formatNumInput(
                                            pct,
                                          );
                                        }
                                      });
                                    },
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
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.pop(dlgCtx);
                  setState(() {
                    _cart.remove(item.cartKey);
                    _schemeByKey.remove(item.cartKey);
                    _schemeCaseAmtByKey.remove(item.cartKey);
                    _marginByKey.remove(item.cartKey);
                    _lockedTiersByKey.remove(item.cartKey);
                    _setControllerText(_tierQtyControllers[item.cartKey], '');
                    _syncControllersForProduct(
                      item.cartKey,
                      0,
                      0,
                      discountPercent: 0.0,
                      schemePerCase: 0.0,
                      marginPercent: 0.0,
                      kg: 0.0,
                      syncSchemeText: true,
                      syncMarginText: true,
                      syncKgText: true,
                    );
                  });
                },
                child: const Text(
                  'Remove',
                  style: TextStyle(color: AppTheme.balanceDueColor),
                ),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: _bookingBlue,
                  foregroundColor: Colors.white,
                ),
                onPressed: () {
                  final newCs = (int.tryParse(csCtrl.text.trim()) ?? 0).clamp(
                    0,
                    99999,
                  );
                  final newOuters = (int.tryParse(outerCtrl.text.trim()) ?? 0)
                      .clamp(0, 99999);
                  final newJars = (int.tryParse(jarCtrl.text.trim()) ?? 0)
                      .clamp(0, 99999);
                  final newPattis = (int.tryParse(pattiCtrl.text.trim()) ?? 0)
                      .clamp(0, 99999);
                  final newUt = (int.tryParse(utCtrl.text.trim()) ?? 0).clamp(
                    0,
                    99999,
                  );
                  final double newMargin = isGhee
                      ? _parseMarginInput(marginCtrl.text)
                      : 0.0;
                  final newGheeRev =
                      (isGhee &&
                          newMargin > 0 &&
                          resolvedMrp > 0 &&
                          gheeUpk > 0)
                      ? GowardhanGheeHelper.reverseFromMarginPerKg(
                          mrp: resolvedMrp,
                          catalogRate: fallbackCatalogRate,
                          gstPercent: item.gstPercent,
                          unitsPerKg: gheeUpk,
                          marginPerKg: newMargin,
                        )
                      : null;
                  final double newRate = isGhee
                      ? (newGheeRev?.rate ?? fallbackCatalogRate)
                      : item.rate;
                  final double newCaseAmt = !isGhee && editCaseAmt
                      ? _parseCaseAmountInput(schemeCtrl.text)
                      : 0.0;
                  final double newSch = isGhee
                      ? (newGheeRev?.discountPercent ?? 0.0)
                      : (editCaseAmt
                            ? OrderItem.discountPercentForCaseScheme(
                                schemePerCase: newCaseAmt,
                                rate: item.rate,
                                gstPercent: item.gstPercent,
                                unitsPerCase: item.unitsPerCase,
                              )
                            : _parsePercentInput(schemeCtrl.text));
                  final int rawNormCs;
                  final int rawNormUt;
                  final preserveSplit = OrderCatalogService.hasQuantityScopedCombo(
                    firm: _selectedFirm, productId: item.productId, variantLabel: item.variantLabel,
                  );
                  if (isMultiTier) {
                    final tot = PackHierarchyHelper.totalUnitsFromTiers(
                      cases: newCs,
                      outers: newOuters,
                      jars: newJars,
                      pattis: newPattis,
                      units: newUt,
                      unitsPerCase: item.unitsPerCase,
                      pcsPerPatti: item.pcsPerPatti,
                      pattiPerOuter: item.pattiPerOuter,
                      pcsPerOuter: item.pcsPerOuter,
                      pcsPerJar: item.pcsPerJar,
                    );
                    final upc = item.unitsPerCase > 0 ? item.unitsPerCase : 1;
                    rawNormCs = preserveSplit ? newCs : tot ~/ upc;
                    rawNormUt = tot - rawNormCs * upc;
                  } else {
                    rawNormCs = newCs;
                    rawNormUt = newUt;
                  }
                  final norm = OrderItem.normalizeCaseAndUnits(
                    cases: rawNormCs,
                    units: rawNormUt,
                    unitsPerCase: item.unitsPerCase,
                    preserveLooseUnits: preserveSplit,
                  );
                  final updatedKg = (isGhee && gheeUpk > 0)
                      ? GowardhanGheeHelper.kgFromUnits(
                          totalUnits: norm.totalUnits,
                          unitsPerKg: gheeUpk,
                        )
                      : 0.0;
                  final saveDecomp = isMultiTier
                      ? PackHierarchyHelper.decomposeTotalUnits(
                          totalUnits: norm.totalUnits,
                          unitsPerCase: item.unitsPerCase,
                          enteredCases: preserveSplit ? norm.cases : null,
                          pcsPerPatti: item.pcsPerPatti,
                          pattiPerOuter: item.pattiPerOuter,
                          pcsPerOuter: item.pcsPerOuter,
                          pcsPerJar: item.pcsPerJar,
                        )
                      : (
                          cases: norm.cases,
                          outers: 0,
                          jars: 0,
                          pattis: 0,
                          units: norm.units,
                        );
                  Navigator.pop(dlgCtx);
                  setState(() {
                    if (isGhee) {
                      if (newMargin > 0) {
                        _marginByKey[item.cartKey] = newMargin;
                      } else {
                        _marginByKey.remove(item.cartKey);
                      }
                    }
                    if (editCaseAmt && !isGhee) {
                      _schemeAmtModeKeys.add(item.cartKey);
                      if (newCaseAmt > 0) {
                        _schemeCaseAmtByKey[item.cartKey] = newCaseAmt;
                      } else {
                        _schemeCaseAmtByKey.remove(item.cartKey);
                      }
                    } else {
                      _schemeAmtModeKeys.remove(item.cartKey);
                      _schemeCaseAmtByKey.remove(item.cartKey);
                    }
                    if (newSch > 0) {
                      _schemeByKey[item.cartKey] = newSch;
                    } else {
                      _schemeByKey.remove(item.cartKey);
                    }
                    if (norm.cases == 0 && norm.units == 0) {
                      _cart.remove(item.cartKey);
                    } else {
                      final editProd = OrderCatalogService.findProductById(
                        item.productId,
                      );
                      final double editBackendSchemePct =
                          (newSch > 0 || isGhee || newCaseAmt > 0)
                          ? 0.0
                          : OrderCatalogService.resolveEffectiveSchemePercent(
                              firm: editProd?.firm ?? _selectedFirm,
                              company: item.company.isNotEmpty
                                  ? item.company
                                  : (editProd?.company ?? ''),
                              productId: item.productId,
                              variantLabel: item.variantLabel,
                              cases: norm.cases,
                              units: norm.units,
                              unitsPerCase: item.unitsPerCase,
                            );
                      _cart[item.cartKey] = item.copyWith(
                        rate: newRate > 0 ? newRate : item.rate,
                        cases: norm.cases,
                        units: norm.units,
                        quantity: norm.totalUnits,
                        discountPercent: newSch,
                        backendSchemePercent: editBackendSchemePct,
                        schemePerCase: newCaseAmt,
                        gheeMarginPerKg: newMargin,
                      );
                      final comboProduct = OrderCatalogService.findProductById(item.productId);
                      if (comboProduct != null) {
                        final variant = comboProduct.variantByLabel(item.variantLabel);
                        _syncComboChildrenForParentCart(
                          parentProduct: comboProduct,
                          parentVariant: variant,
                          parentEffective: comboProduct.resolveVariant(variant),
                          parentCartKey: item.cartKey,
                          parentTotalUnits: norm.totalUnits,
                        );
                      }
                    }
                    if (isMultiTier) {
                      _seedTierUiState(
                        item.cartKey,
                        norm.totalUnits,
                        unitsPerCase: item.unitsPerCase,
                        pcsPerPatti: item.pcsPerPatti,
                        pattiPerOuter: item.pattiPerOuter,
                        pcsPerOuter: item.pcsPerOuter,
                        pcsPerJar: item.pcsPerJar,
                      );
                    }
                    _syncControllersForProduct(
                      item.cartKey,
                      saveDecomp.cases,
                      saveDecomp.units,
                      discountPercent: newSch,
                      schemePerCase: newCaseAmt,
                      marginPercent: newMargin,
                      kg: updatedKg,
                      syncSchemeText: true,
                      syncMarginText: true,
                      syncKgText: true,
                    );
                  });
                },
                child: const Text('Update'),
              ),
            ],
          );
        },
      ),
    ).then((_) {
      csCtrl.dispose();
      outerCtrl.dispose();
      jarCtrl.dispose();
      pattiCtrl.dispose();
      utCtrl.dispose();
      schemeCtrl.dispose();
      kgCtrl.dispose();
      marginCtrl.dispose();
    });
  }

  Widget _buildSummaryPill(String label, String value) {
    return Column(
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            color: Color(0xFF475569),
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: const TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 13.5,
            color: Color(0xFF0F172A),
          ),
        ),
      ],
    );
  }
}
