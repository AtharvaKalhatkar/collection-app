import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../models/order_model.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../services/r2_storage_service.dart';
import '../utils/image_compress_helper.dart';
import '../utils/pack_hierarchy_helper.dart';
import '../utils/theme.dart';
import 'clean_ui.dart';
import 'tally_creation_chrome.dart';

/// Tally Prime Silver `Stock Item Creation` / `Stock Item Alteration (Secondary)` screen.
///
/// Mirrors Tally's 2-column Stock Item layout (Name / alias, Under Group, Category / Subcategory,
/// Units & Alternate units conversion `where : 1 CV = N PCS`, Additional Details,
/// Right Statutory Details with HSN/SAC & GST Rate Details, and Bottom Opening Balance Strip).
class AddProductDialog extends StatefulWidget {
  final String? initialFirm;
  final String? initialCompany;
  final String? initialCategory;
  final String? initialSubcategory;
  final CatalogProduct? existingProduct;
  final String? focusedVariantLabel;
  final bool enableSchemeAndStock;

  const AddProductDialog({
    super.key,
    this.initialFirm,
    this.initialCompany,
    this.initialCategory,
    this.initialSubcategory,
    this.existingProduct,
    this.focusedVariantLabel,
    this.enableSchemeAndStock = false,
  });

  /// Reusable searchable SKU + pack variant picker for selecting what free gift
  /// product is given on a cross-product scheme (e.g. Buy 25 Bulbs -> Get 2 Soap FREE).
  static Future<({String productId, String? variantLabel, String displayName})?>
  pickFreeProductDialog(BuildContext context, {required String firm}) {
    final allProducts = OrderCatalogService.getProducts(firm: firm);
    final entries =
        <
          ({
            String productId,
            String? variantLabel,
            String displayName,
            String sub,
          })
        >[];
    for (final p in allProducts) {
      if (p.hasVariants) {
        for (final v in p.variants) {
          entries.add((
            productId: p.id,
            variantLabel: v.label,
            displayName: p.tallyDisplayName(v),
            sub: '${p.company} • ${v.label}',
          ));
        }
      } else {
        entries.add((
          productId: p.id,
          variantLabel: null,
          displayName: p.tallyDisplayName(),
          sub: '${p.company} • ${p.packing}',
        ));
      }
    }
    String q = '';
    return showDialog<
      ({String productId, String? variantLabel, String displayName})
    >(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final cleanQ = q.trim().toLowerCase();
          final filtered = cleanQ.isEmpty
              ? entries.take(60).toList()
              : entries
                    .where(
                      (e) =>
                          e.displayName.toLowerCase().contains(cleanQ) ||
                          e.sub.toLowerCase().contains(cleanQ),
                    )
                    .take(60)
                    .toList();
          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            title: Text(
              'Select Free Gift Product ($firm)',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
            content: SizedBox(
              width: 440,
              height: 380,
              child: Column(
                children: [
                  TextField(
                    autofocus: true,
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search, size: 18),
                      hintText: 'Search product or pack...',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (v) => setDlgState(() => q = v),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: filtered.isEmpty
                        ? const Center(
                            child: Text(
                              'No matching products found.',
                              style: TextStyle(fontSize: 12),
                            ),
                          )
                        : ListView.separated(
                            itemCount: filtered.length,
                            separatorBuilder: (_, _) =>
                                const Divider(height: 1),
                            itemBuilder: (_, idx) {
                              final item = filtered[idx];
                              return ListTile(
                                dense: true,
                                title: Text(
                                  item.displayName,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                subtitle: Text(
                                  item.sub,
                                  style: const TextStyle(fontSize: 11),
                                ),
                                onTap: () => Navigator.of(dlgCtx).pop((
                                  productId: item.productId,
                                  variantLabel: item.variantLabel,
                                  displayName: item.displayName,
                                )),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dlgCtx).pop(),
                child: const Text('Cancel'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  State<AddProductDialog> createState() => _AddProductDialogState();
}

class _AddProductDialogState extends State<AddProductDialog> {
  final _formKey = GlobalKey<FormState>();

  late String _firm;
  String? _selectedCompany;
  String? _selectedCategory;
  String? _selectedSubcategory;
  String _selectedUnit = 'Pcs';
  String _alternateUnit = 'CV';

  final _productNameController = TextEditingController();
  final _aliasController = TextEditingController();
  final _newCompanyController = TextEditingController();
  final _newCategoryController = TextEditingController();
  final _newSubcategoryController = TextEditingController();
  final _unitsPerCaseController = TextEditingController(text: '24');
  final _pcsPerPattiController = TextEditingController();
  final _outerUnitsController = TextEditingController();
  final _jarUnitsController = TextEditingController();
  final _photoUrlController = TextEditingController();
  final _schemeController = TextEditingController();
  final _marginController = TextEditingController();
  final _stockController = TextEditingController(text: '0');
  final _purchaseRateController = TextEditingController();
  final _openingValueController = TextEditingController();
  final _saleRateController = TextEditingController();
  final _mrpController = TextEditingController();
  final _hsnController = TextEditingController();
  final _hsnDescController = TextEditingController();
  final _reportingUomController = TextEditingController(text: 'PCS');
  final _rateOfDutyController = TextEditingController();

  double _gstPercent = 0.0;
  bool _gstApplicable = true;
  String _hsnSource = 'Specify Details Here';
  String _gstRateSource = 'Specify Details Here';
  String _taxabilityType = 'Taxable';
  String _typeOfSupply = 'Goods';

  bool _isNewCompany = false;
  bool _isNewCategory = false;
  bool _isNewSubcategory = false;
  bool _showUrlField = false;
  bool _manualPhotoOverride = false;
  bool _hasPattiUnit = false;
  bool _hasOuterUnit = false;
  bool _hasJarUnit = false;
  bool _isSaving = false;
  String? _photoBase64;
  List<ProductPackVariant> _variants = [];
  int _selectedVariantIndex = 0;
  bool _isSingleVariantFocus = false;
  String? _focusedOriginalName;
  String _initialNameText = '';
  double _initialVariantGst = 0.0;
  bool _initialGstApplicable = true;
  String _initialVariantHsn = '';
  String? _freeProductId;
  String? _freeVariantLabel;
  String? _freeProductName;
  late final String _draftId = 'cust-${DateTime.now().millisecondsSinceEpoch}';

  String _activeSelector = 'company';

  final _nameFocus = FocusNode();
  final _aliasFocus = FocusNode();
  final _companyFocus = FocusNode();
  final _newCompanyFocus = FocusNode();
  final _categoryFocus = FocusNode();
  final _newCategoryFocus = FocusNode();
  final _subcategoryFocus = FocusNode();
  final _newSubcategoryFocus = FocusNode();
  final _unitFocus = FocusNode();
  final _altUnitFocus = FocusNode();
  final _upcFocus = FocusNode();
  final _mrpFocus = FocusNode();
  final _saleRateFocus = FocusNode();
  final _schemeFocus = FocusNode();
  final _marginFocus = FocusNode();
  final _photoUrlFocus = FocusNode();
  final _gstAvailFocus = FocusNode();
  final _hsnSourceFocus = FocusNode();
  final _hsnFocus = FocusNode();
  final _hsnDescFocus = FocusNode();
  final _gstSourceFocus = FocusNode();
  final _taxabilityFocus = FocusNode();
  final _gstRateFocus = FocusNode();
  final _supplyTypeFocus = FocusNode();
  final _reportingUomFocus = FocusNode();
  final _rateOfDutyFocus = FocusNode();
  final _stockFocus = FocusNode();
  final _purRateFocus = FocusNode();
  final _openingValFocus = FocusNode();
  final _acceptFocus = FocusNode();

  bool get _isEditing => widget.existingProduct != null;
  bool get _showSchemeAndStock => _isEditing || widget.enableSchemeAndStock;
  bool get _isWideViewport =>
      MediaQuery.of(context).size.width >=
      TallyPrimeCreationShell.wideBreakpoint + 24;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingProduct;
    if (existing != null) {
      _firm = existing.firm;
      _productNameController.text = existing.name;
      _aliasController.text = existing.code ?? '';
      _unitsPerCaseController.text = '${existing.unitsPerCase}';
      final isolateVariants = existing.variants.length > 1;
      final initPatti = !isolateVariants ? existing.pcsPerPatti : 0;
      final initOuterPcs = !isolateVariants
          ? PackHierarchyHelper.effectivePcsPerOuter(
              pcsPerPatti: existing.pcsPerPatti,
              pattiPerOuter: existing.pattiPerOuter,
              pcsPerOuter: existing.pcsPerOuter,
            )
          : 0;
      final initJar = !isolateVariants ? existing.pcsPerJar : 0;
      _hasPattiUnit = initPatti > 0;
      _hasOuterUnit = initOuterPcs > 0;
      _hasJarUnit = initJar > 0;
      _pcsPerPattiController.text = initPatti > 0 ? '$initPatti' : '';
      _outerUnitsController.text = initOuterPcs > 0 ? '$initOuterPcs' : '';
      _jarUnitsController.text = initJar > 0 ? '$initJar' : '';
      _selectedUnit =
          OrderCatalogService.availableUnits.contains(existing.defaultUnit)
          ? existing.defaultUnit
          : 'Pcs';
      _alternateUnit = existing.alternateUnit.isNotEmpty
          ? existing.alternateUnit
          : 'CV';
      _photoBase64 = existing.photoBase64;
      if (existing.photoUrl != null && existing.photoUrl!.isNotEmpty) {
        _photoUrlController.text = existing.photoUrl!;
        _showUrlField =
            !existing.photoUrl!.startsWith('asset:') &&
            !existing.photoUrl!.contains('/storage/v1/object/') &&
            !R2StorageService.isR2Url(existing.photoUrl);
      }
      _schemeController.text = existing.scheme;
      _marginController.text = existing.margin;
      _stockController.text = existing.stock > 0
          ? existing.formattedStock
          : '0';
      if (existing.purchaseRate > 0) {
        _purchaseRateController.text = existing.purchaseRate.toStringAsFixed(2);
      }
      if (existing.rate > 0) {
        _saleRateController.text = existing.rate.toStringAsFixed(2);
      }
      if (existing.mrp > 0) {
        _mrpController.text = existing.mrp.toStringAsFixed(2);
      }
      _hsnController.text = existing.hsnCode;
      _hsnDescController.text = existing.hsnDescription;
      _gstPercent = existing.gstPercent;
      _gstApplicable = existing.gstApplicable;
      _hsnSource = existing.hsnSource;
      _gstRateSource = existing.gstRateSource;
      _taxabilityType = existing.taxabilityType;
      _typeOfSupply = existing.typeOfSupply;
      _reportingUomController.text = existing.reportingUom.isNotEmpty
          ? existing.reportingUom
          : _selectedUnit.toUpperCase();
      _rateOfDutyController.text = existing.rateOfDuty;
      _initialVariantGst = existing.gstPercent;
      _initialGstApplicable = existing.gstApplicable;
      _initialVariantHsn = existing.hsnCode;
      if (existing.variants.isNotEmpty) {
        _variants = List<ProductPackVariant>.from(existing.variants);
        var startIdx = 0;
        final focusRaw = widget.focusedVariantLabel?.trim().toLowerCase() ?? '';
        if (focusRaw.isNotEmpty) {
          final matchIdx = _variants.indexWhere(
            (v) => v.label.trim().toLowerCase() == focusRaw,
          );
          if (matchIdx >= 0) {
            startIdx = matchIdx;
            if (_variants.length > 1) {
              _isSingleVariantFocus = true;
            }
          }
        }
        _selectedVariantIndex = startIdx;
        final startVar = _variants[startIdx];
        _loadVariantIntoForm(startVar, existing);
        if (_isSingleVariantFocus) {
          _focusedOriginalName = existing.tallyDisplayName(startVar);
          _productNameController.text = _focusedOriginalName!;
        }
      } else {
        _freeProductId = existing.freeProductId;
        _freeVariantLabel = existing.freeVariantLabel;
        _freeProductName = existing.freeProductName;
      }
      _syncOpeningValue();
      _initFromExisting(existing);
    } else {
      _firm = widget.initialFirm ?? OrderCatalogService.purva;
      _initCompanyAndCategory();
    }
    _initialNameText = _productNameController.text.trim();
  }

  void _loadVariantIntoForm(ProductPackVariant v, CatalogProduct parent) {
    _unitsPerCaseController.text =
        '${v.unitsPerCase > 0 ? v.unitsPerCase : parent.unitsPerCase}';
    final isolateVariants =
        _variants.length > 1 || parent.variants.length > 1;
    final effPatti = isolateVariants
        ? v.pcsPerPatti
        : (v.pcsPerPatti > 0 ? v.pcsPerPatti : parent.pcsPerPatti);
    final effPattiPerOuter = isolateVariants
        ? v.pattiPerOuter
        : (v.pattiPerOuter > 0 ? v.pattiPerOuter : parent.pattiPerOuter);
    final effPcsPerOuter = isolateVariants
        ? v.pcsPerOuter
        : (v.pcsPerOuter > 0 ? v.pcsPerOuter : parent.pcsPerOuter);
    final resolvedOuterPcs = PackHierarchyHelper.effectivePcsPerOuter(
      pcsPerPatti: effPatti,
      pattiPerOuter: effPattiPerOuter,
      pcsPerOuter: effPcsPerOuter,
    );
    final effJar = isolateVariants
        ? v.pcsPerJar
        : (v.pcsPerJar > 0 ? v.pcsPerJar : parent.pcsPerJar);
    _hasPattiUnit = effPatti > 0;
    _hasOuterUnit = resolvedOuterPcs > 0;
    _hasJarUnit = effJar > 0;
    _pcsPerPattiController.text = effPatti > 0 ? '$effPatti' : '';
    _outerUnitsController.text = resolvedOuterPcs > 0 ? '$resolvedOuterPcs' : '';
    _jarUnitsController.text = effJar > 0 ? '$effJar' : '';
    _schemeController.text = isolateVariants
        ? v.scheme
        : (v.scheme.isNotEmpty ? v.scheme : parent.scheme);
    _marginController.text = isolateVariants
        ? v.margin
        : (v.margin.isNotEmpty ? v.margin : parent.margin);
    if (v.freeProductId != null && v.freeProductId!.isNotEmpty) {
      _freeProductId = v.freeProductId;
      _freeVariantLabel = v.freeVariantLabel;
      _freeProductName = v.freeProductName;
    } else if (!isolateVariants && v.scheme.isEmpty) {
      _freeProductId = parent.freeProductId;
      _freeVariantLabel = parent.freeVariantLabel;
      _freeProductName = parent.freeProductName;
    } else {
      _freeProductId = null;
      _freeVariantLabel = null;
      _freeProductName = null;
    }
    _stockController.text = v.stock == v.stock.roundToDouble()
        ? '${v.stock.toInt()}'
        : v.stock.toStringAsFixed(2);
    final isolateParentPrices = parent.hasMultiVariants;
    _purchaseRateController.text = v.purchaseRate > 0
        ? v.purchaseRate.toStringAsFixed(2)
        : (!isolateParentPrices && parent.purchaseRate > 0
              ? parent.purchaseRate.toStringAsFixed(2)
              : '');
    _saleRateController.text = v.rate > 0
        ? v.rate.toStringAsFixed(2)
        : (!isolateParentPrices && parent.rate > 0
              ? parent.rate.toStringAsFixed(2)
              : '');
    _mrpController.text = v.mrp > 0
        ? v.mrp.toStringAsFixed(2)
        : (!isolateParentPrices && parent.mrp > 0
              ? parent.mrp.toStringAsFixed(2)
              : '');
    _gstPercent = v.gstPercent > 0 ? v.gstPercent : parent.gstPercent;
    _hsnController.text = v.hsnCode.isNotEmpty ? v.hsnCode : parent.hsnCode;
    _initialVariantGst = _gstPercent;
    _initialVariantHsn = _hsnController.text.trim();
    _syncOpeningValue();
  }

  void _commitCurrentVariantToList() {
    if (_variants.isEmpty ||
        _selectedVariantIndex < 0 ||
        _selectedVariantIndex >= _variants.length) {
      return;
    }
    final cur = _variants[_selectedVariantIndex];
    final parsedUpc =
        int.tryParse(_unitsPerCaseController.text.trim()) ?? cur.unitsPerCase;
    final parsedPattiPcs = _hasPattiUnit
        ? (int.tryParse(_pcsPerPattiController.text.trim()) ?? 0).clamp(
            0,
            99999,
          )
        : 0;
    final parsedOuterPcs = _hasOuterUnit
        ? (int.tryParse(_outerUnitsController.text.trim()) ?? 0).clamp(
            0,
            99999,
          )
        : 0;
    final parsedJarPcs = _hasJarUnit
        ? (int.tryParse(_jarUnitsController.text.trim()) ?? 0).clamp(
            0,
            99999,
          )
        : 0;
    final resolvedPattiPerOuter = 0;
    final resolvedPcsPerOuter = parsedOuterPcs;
    final parsedSale =
        double.tryParse(_saleRateController.text.trim()) ?? cur.rate;
    final parsedPur =
        double.tryParse(_purchaseRateController.text.trim()) ??
        cur.purchaseRate;
    final parsedMrp = double.tryParse(_mrpController.text.trim()) ?? cur.mrp;
    final parsedStock =
        double.tryParse(_stockController.text.trim()) ?? cur.stock;
    final resolvedGst = _showSchemeAndStock
        ? ((_gstApplicable && _taxabilityType == 'Taxable') ? _gstPercent : 0.0)
        : cur.gstPercent;
    _variants[_selectedVariantIndex] = cur.copyWith(
      unitsPerCase: parsedUpc > 0 ? parsedUpc : cur.unitsPerCase,
      pcsPerPatti: parsedPattiPcs < 0 ? 0 : parsedPattiPcs,
      pattiPerOuter: resolvedPattiPerOuter,
      pcsPerOuter: resolvedPcsPerOuter,
      pcsPerJar: parsedJarPcs < 0 ? 0 : parsedJarPcs,
      rate: _showSchemeAndStock
          ? (parsedSale < 0 ? 0.0 : parsedSale)
          : cur.rate,
      purchaseRate: _showSchemeAndStock
          ? (parsedPur < 0 ? 0.0 : parsedPur)
          : cur.purchaseRate,
      mrp: _showSchemeAndStock ? (parsedMrp < 0 ? 0.0 : parsedMrp) : cur.mrp,
      gstPercent: resolvedGst,
      hsnCode: _showSchemeAndStock ? _hsnController.text.trim() : cur.hsnCode,
      stock: _showSchemeAndStock
          ? (parsedStock < 0 ? 0.0 : parsedStock)
          : cur.stock,
      scheme: _showSchemeAndStock ? _schemeController.text.trim() : cur.scheme,
      margin: _showSchemeAndStock ? _marginController.text.trim() : cur.margin,
      freeProductId: _freeProductId,
      freeVariantLabel: _freeVariantLabel,
      freeProductName: _freeProductName,
      clearFreeProduct: _freeProductId == null || _freeProductId!.isEmpty,
    );
  }

  void _switchVariantIndex(int nextIdx) {
    final parent = widget.existingProduct;
    if (parent == null ||
        nextIdx < 0 ||
        nextIdx >= _variants.length ||
        nextIdx == _selectedVariantIndex) {
      return;
    }
    setState(() {
      _commitCurrentVariantToList();
      _selectedVariantIndex = nextIdx;
      _loadVariantIntoForm(_variants[nextIdx], parent);
    });
  }

  void _initFromExisting(CatalogProduct existing) {
    final companies = OrderCatalogService.getCompanies(_firm);
    final compMatch = companies
        .where((c) => c.toLowerCase() == existing.company.trim().toLowerCase())
        .firstOrNull;
    if (compMatch != null) {
      _selectedCompany = compMatch;
      _isNewCompany = false;
    } else if (existing.company.trim().toLowerCase() == 'primary') {
      _selectedCompany = null;
      _isNewCompany = false;
    } else {
      _isNewCompany = true;
      _newCompanyController.text = existing.company;
    }

    final categories = (!_isNewCompany && _selectedCompany != null)
        ? OrderCatalogService.getCategories(_firm, _selectedCompany!)
        : OrderCatalogService.getCategories(_firm);
    final catMatch = categories
        .where((c) => c.toLowerCase() == existing.category.trim().toLowerCase())
        .firstOrNull;
    if (catMatch != null) {
      _selectedCategory = catMatch;
      _isNewCategory = false;
    } else {
      _isNewCategory = true;
      _newCategoryController.text = existing.category;
    }

    final subs = OrderCatalogService.getSubcategories(
      _firm,
      _isNewCompany ? null : _selectedCompany,
      _isNewCategory ? null : _selectedCategory,
    );
    final subMatch = subs
        .where(
          (s) => s.toLowerCase() == existing.subcategory.trim().toLowerCase(),
        )
        .firstOrNull;
    if (subMatch != null) {
      _selectedSubcategory = subMatch;
      _isNewSubcategory = false;
    } else {
      _isNewSubcategory = true;
      _newSubcategoryController.text = existing.subcategory;
    }
  }

  void _initCompanyAndCategory() {
    final companies = OrderCatalogService.getCompanies(_firm);
    if (widget.initialCompany != null &&
        companies.contains(widget.initialCompany)) {
      _selectedCompany = widget.initialCompany;
    } else if (companies.isNotEmpty) {
      _selectedCompany = companies.first;
    } else {
      _selectedCompany = null;
    }
    _isNewCompany = false;
    _newCompanyController.clear();
    _updateCategories();
  }

  void _updateCategories() {
    if (_selectedCompany != null && !_isNewCompany) {
      final categories = OrderCatalogService.getCategories(
        _firm,
        _selectedCompany!,
      );
      if (widget.initialCategory != null &&
          categories.contains(widget.initialCategory)) {
        _selectedCategory = widget.initialCategory;
        _isNewCategory = false;
      } else if (categories.isNotEmpty) {
        _selectedCategory = categories.first;
        _isNewCategory = false;
      } else {
        _selectedCategory = null;
        _isNewCategory = true;
      }
    } else {
      _selectedCategory = null;
      _isNewCategory = true;
    }
    _updateSubcategories();
  }

  void _updateSubcategories() {
    final comp = _isNewCompany ? null : _selectedCompany;
    final cat = _isNewCategory ? null : _selectedCategory;
    final subcategories = OrderCatalogService.getSubcategories(
      _firm,
      comp,
      cat,
    );
    if (widget.initialSubcategory != null &&
        subcategories.contains(widget.initialSubcategory)) {
      _selectedSubcategory = widget.initialSubcategory;
      _isNewSubcategory = false;
    } else if (subcategories.isNotEmpty) {
      _selectedSubcategory = subcategories.first;
      _isNewSubcategory = false;
    } else {
      _selectedSubcategory = null;
      _isNewSubcategory = true;
    }
  }

  @override
  void dispose() {
    _productNameController.dispose();
    _aliasController.dispose();
    _newCompanyController.dispose();
    _newCategoryController.dispose();
    _newSubcategoryController.dispose();
    _unitsPerCaseController.dispose();
    _pcsPerPattiController.dispose();
    _outerUnitsController.dispose();
    _jarUnitsController.dispose();
    _photoUrlController.dispose();
    _schemeController.dispose();
    _marginController.dispose();
    _stockController.dispose();
    _purchaseRateController.dispose();
    _openingValueController.dispose();
    _saleRateController.dispose();
    _mrpController.dispose();
    _hsnController.dispose();
    _hsnDescController.dispose();
    _reportingUomController.dispose();
    _rateOfDutyController.dispose();
    _nameFocus.dispose();
    _aliasFocus.dispose();
    _companyFocus.dispose();
    _newCompanyFocus.dispose();
    _categoryFocus.dispose();
    _newCategoryFocus.dispose();
    _subcategoryFocus.dispose();
    _newSubcategoryFocus.dispose();
    _unitFocus.dispose();
    _altUnitFocus.dispose();
    _upcFocus.dispose();
    _mrpFocus.dispose();
    _saleRateFocus.dispose();
    _schemeFocus.dispose();
    _marginFocus.dispose();
    _photoUrlFocus.dispose();
    _gstAvailFocus.dispose();
    _hsnSourceFocus.dispose();
    _hsnFocus.dispose();
    _hsnDescFocus.dispose();
    _gstSourceFocus.dispose();
    _taxabilityFocus.dispose();
    _gstRateFocus.dispose();
    _supplyTypeFocus.dispose();
    _reportingUomFocus.dispose();
    _rateOfDutyFocus.dispose();
    _stockFocus.dispose();
    _purRateFocus.dispose();
    _openingValFocus.dispose();
    _acceptFocus.dispose();
    super.dispose();
  }

  List<FocusNode> _orderedFocusNodes() => [
    _nameFocus,
    _aliasFocus,
    _companyFocus,
    if (_isNewCompany) _newCompanyFocus,
    _categoryFocus,
    if (_isNewCategory) _newCategoryFocus,
    _subcategoryFocus,
    if (_isNewSubcategory) _newSubcategoryFocus,
    _unitFocus,
    _altUnitFocus,
    if (_alternateUnit != 'Not Applicable') _upcFocus,
    if (_showSchemeAndStock) ...[
      _mrpFocus,
      _saleRateFocus,
      _schemeFocus,
      _marginFocus,
    ],
    if (_showUrlField) _photoUrlFocus,
    if (_showSchemeAndStock) ...[
      _gstAvailFocus,
      if (_gstApplicable) ...[
        _hsnSourceFocus,
        _hsnFocus,
        _hsnDescFocus,
        _gstSourceFocus,
        _taxabilityFocus,
        _gstRateFocus,
      ],
      _supplyTypeFocus,
      _reportingUomFocus,
      _rateOfDutyFocus,
      _stockFocus,
      _purRateFocus,
      _openingValFocus,
    ],
    _acceptFocus,
  ];

  void _focusNext(FocusNode current) {
    final order = _orderedFocusNodes();
    final idx = order.indexOf(current);
    if (idx >= 0 && idx + 1 < order.length) {
      order[idx + 1].requestFocus();
    }
  }

  void _focusPrev(FocusNode current) {
    final order = _orderedFocusNodes();
    final idx = order.indexOf(current);
    if (idx > 0) {
      order[idx - 1].requestFocus();
    }
  }

  void _stepSelector(String selectorKey, int delta) {
    if (_activeSelector != selectorKey) {
      setState(() => _activeSelector = selectorKey);
    }
    final spec = _buildSelectionSpec();
    if (spec.options.isEmpty) return;
    var currentIdx = spec.options.indexWhere(
      (o) =>
          o.effectiveValue == spec.selectedValue ||
          o.label == spec.selectedValue,
    );
    if (currentIdx < 0) {
      currentIdx = delta > 0 ? 0 : spec.options.length - 1;
    } else {
      currentIdx = (currentIdx + delta).clamp(0, spec.options.length - 1);
    }
    spec.onSelected(spec.options[currentIdx].effectiveValue);
  }

  String _currentCompanyName() {
    if (_isNewCompany) return _newCompanyController.text.trim();
    return _selectedCompany ?? 'Primary';
  }

  String _currentCategoryName() {
    if (_isNewCategory) return _newCategoryController.text.trim();
    return _selectedCategory ?? '';
  }

  void _syncOpeningValue() {
    final qty = double.tryParse(_stockController.text.trim()) ?? 0.0;
    final rate = double.tryParse(_purchaseRateController.text.trim()) ?? 0.0;
    if (qty > 0 && rate > 0) {
      _openingValueController.text = (qty * rate).toStringAsFixed(2);
    } else if (qty <= 0 || rate <= 0) {
      if (_openingValueController.text.isNotEmpty) {
        _openingValueController.clear();
      }
    }
  }

  void _onOpeningValueEdited(String raw) {
    final qty = double.tryParse(_stockController.text.trim()) ?? 0.0;
    final val = double.tryParse(raw.trim()) ?? 0.0;
    if (qty > 0 && val >= 0) {
      _purchaseRateController.text = (val / qty).toStringAsFixed(2);
    }
  }

  void _toggleFirm() {
    setState(() {
      _firm = _firm == OrderCatalogService.purva
          ? OrderCatalogService.manas
          : OrderCatalogService.purva;
      _initCompanyAndCategory();
    });
    _refreshAutoImage();
  }

  void _refreshAutoImage({bool force = false}) {
    if (_manualPhotoOverride && !force) return;
    if (_isSingleVariantFocus && !force) return;
    final name = _productNameController.text.trim();
    if (name.isEmpty) {
      if (_photoBase64 == null &&
          _photoUrlController.text.startsWith('auto:')) {
        _photoUrlController.clear();
      }
      return;
    }
    if (_isEditing &&
        ((_photoBase64 != null && _photoBase64!.isNotEmpty) ||
            _photoUrlController.text.trim().isNotEmpty)) {
      return;
    }
    final suggested = OrderCatalogService.suggestAutoPhotoUrl(
      name,
      company: _currentCompanyName(),
      category: _currentCategoryName(),
    );
    _photoBase64 = null;
    _photoUrlController.text = suggested;
  }

  Future<void> _pickFromDevice(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final XFile? picked = await picker.pickImage(
        source: source,
        maxWidth: 720,
        maxHeight: 720,
        imageQuality: 80,
      );
      if (picked != null && mounted) {
        final bytes = await picked.readAsBytes();
        final compressed = ImageCompressHelper.compressProductPhotoBase64(
          bytes,
        );
        setState(() {
          _manualPhotoOverride = true;
          _photoUrlController.clear();
          _photoBase64 = compressed;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not select photo: $e'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  TallySelectionListSpec _buildSelectionSpec() {
    switch (_activeSelector) {
      case 'category':
        final cats = (!_isNewCompany && _selectedCompany != null)
            ? OrderCatalogService.getCategories(_firm, _selectedCompany!)
            : OrderCatalogService.getCategories(_firm);
        return TallySelectionListSpec(
          title: 'List of Categories',
          selectedValue: _isNewCategory ? '__new__' : (_selectedCategory ?? ''),
          createLabel: 'Create',
          filterHint: 'Filter category...',
          onCreateNew: () => setState(() {
            _isNewCategory = true;
            _selectedCategory = null;
          }),
          options: [for (final c in cats) TallySelectionOption(label: c)],
          onSelected: (val) => setState(() {
            _isNewCategory = false;
            _selectedCategory = val;
            _newCategoryController.clear();
            _updateSubcategories();
          }),
        );
      case 'subcategory':
        final subs = OrderCatalogService.getSubcategories(
          _firm,
          _isNewCompany ? null : _selectedCompany,
          _isNewCategory ? null : _selectedCategory,
        );
        return TallySelectionListSpec(
          title: 'List of Subcategories',
          selectedValue: _isNewSubcategory
              ? '__new__'
              : (_selectedSubcategory ?? ''),
          createLabel: 'Create',
          filterHint: 'Filter...',
          onCreateNew: () => setState(() {
            _isNewSubcategory = true;
            _selectedSubcategory = null;
          }),
          options: [for (final s in subs) TallySelectionOption(label: s)],
          onSelected: (val) => setState(() {
            _isNewSubcategory = false;
            _selectedSubcategory = val;
            _newSubcategoryController.clear();
          }),
        );
      case 'unit':
        return TallySelectionListSpec(
          title: 'Units',
          selectedValue: _selectedUnit,
          options: [
            for (final u in OrderCatalogService.availableUnits)
              TallySelectionOption(label: u.toUpperCase(), value: u),
          ],
          onSelected: (val) => setState(() {
            _selectedUnit = val;
            if (_reportingUomController.text.trim().isEmpty ||
                _reportingUomController.text.trim().toUpperCase() == 'PCS' ||
                _reportingUomController.text.trim().toUpperCase() == 'BOX' ||
                _reportingUomController.text.trim().toUpperCase() == 'OUTER' ||
                _reportingUomController.text.trim().toUpperCase() == 'NODES') {
              _reportingUomController.text = val.toUpperCase();
            }
          }),
        );
      case 'altUnit':
        const altUnits = ['CV', 'Box', 'Outer', 'Not Applicable'];
        return TallySelectionListSpec(
          title: 'Alternate Units',
          selectedValue: _alternateUnit,
          options: [for (final a in altUnits) TallySelectionOption(label: a)],
          onSelected: (val) => setState(() => _alternateUnit = val),
        );
      case 'gstAvail':
        return TallySelectionListSpec(
          title: 'GST Applicability',
          selectedValue: _gstApplicable ? 'Applicable' : 'Not Applicable',
          options: const [
            TallySelectionOption(label: 'Applicable', isPrimaryMarker: true),
            TallySelectionOption(label: 'Not Applicable'),
          ],
          onSelected: (val) => setState(() {
            _gstApplicable = val == 'Applicable';
            if (!_gstApplicable) _gstPercent = 0.0;
          }),
        );
      case 'hsnSource':
        return TallySelectionListSpec(
          title: 'HSN/SAC Details',
          selectedValue: _hsnSource,
          options: const [
            TallySelectionOption(label: 'As per Company/Stock Group'),
            TallySelectionOption(label: 'Specify Details Here'),
            TallySelectionOption(label: 'Use GST Classification'),
          ],
          onSelected: (val) => setState(() => _hsnSource = val),
        );
      case 'gstSource':
        return TallySelectionListSpec(
          title: 'GST Rate Details',
          selectedValue: _gstRateSource,
          options: const [
            TallySelectionOption(label: 'As per Company/Stock Group'),
            TallySelectionOption(label: 'Specify Details Here'),
            TallySelectionOption(label: 'Use GST Slab'),
          ],
          onSelected: (val) => setState(() => _gstRateSource = val),
        );
      case 'taxability':
        return TallySelectionListSpec(
          title: 'Taxability Type',
          selectedValue: _taxabilityType,
          options: const [
            TallySelectionOption(label: 'Taxable'),
            TallySelectionOption(label: 'Exempt'),
            TallySelectionOption(label: 'Nil Rated'),
            TallySelectionOption(label: 'Non-GST'),
          ],
          onSelected: (val) => setState(() {
            _taxabilityType = val;
            if (val != 'Taxable') _gstPercent = 0.0;
          }),
        );
      case 'gstRate':
        return TallySelectionListSpec(
          title: 'GST Slabs',
          selectedValue: _gstPercent == _gstPercent.roundToDouble()
              ? '${_gstPercent.toInt()}'
              : _gstPercent.toString(),
          options: const [
            TallySelectionOption(label: '0 %', value: '0'),
            TallySelectionOption(label: '5 %', value: '5'),
            TallySelectionOption(label: '12 %', value: '12'),
            TallySelectionOption(label: '18 %', value: '18'),
            TallySelectionOption(label: '28 %', value: '28'),
          ],
          onSelected: (val) => setState(() {
            _gstPercent = double.tryParse(val) ?? 0.0;
            if (_gstPercent > 0.0001 && _taxabilityType != 'Taxable') {
              _taxabilityType = 'Taxable';
            }
          }),
        );
      case 'supplyType':
        return TallySelectionListSpec(
          title: 'Type of Supply',
          selectedValue: _typeOfSupply,
          options: const [
            TallySelectionOption(label: 'Goods'),
            TallySelectionOption(label: 'Services'),
          ],
          onSelected: (val) => setState(() => _typeOfSupply = val),
        );
      case 'company':
      default:
        final companies = OrderCatalogService.getCompanies(_firm);
        return TallySelectionListSpec(
          title: 'List of Groups',
          selectedValue: _isNewCompany
              ? '__new__'
              : (_selectedCompany ?? '__primary__'),
          createLabel: 'Create',
          filterHint: 'Filter company...',
          onCreateNew: () => setState(() {
            _isNewCompany = true;
            _selectedCompany = null;
            _updateCategories();
          }),
          options: [
            const TallySelectionOption(
              label: 'Primary',
              value: '__primary__',
              isPrimaryMarker: true,
            ),
            for (final c in companies) TallySelectionOption(label: c),
          ],
          onSelected: (val) {
            setState(() {
              _isNewCompany = false;
              _newCompanyController.clear();
              _selectedCompany = val == '__primary__' ? null : val;
              _updateCategories();
            });
            _refreshAutoImage(force: false);
          },
        );
    }
  }

  Future<void> _activateSelector(
    String selectorKey, {
    bool openMobileSheet = true,
    FocusNode? focusNode,
  }) async {
    focusNode?.requestFocus();
    if (_activeSelector != selectorKey) {
      setState(() => _activeSelector = selectorKey);
    }
    if (openMobileSheet && !_isWideViewport) {
      final spec = _buildSelectionSpec();
      final chosen = await showTallyMobileSelectionModal(context, spec);
      if (chosen != null && mounted) {
        spec.onSelected(chosen);
      }
    }
  }

  Future<void> _deleteProduct() async {
    final existing = widget.existingProduct;
    if (existing == null) return;
    final focusedVar = _isSingleVariantFocus && _variants.isNotEmpty
        ? _variants[_selectedVariantIndex]
        : null;
    final deleteTitle = focusedVar != null
        ? existing.tallyDisplayName(focusedVar)
        : existing.name;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Stock Item?'),
        content: Text('Remove "$deleteTitle" from $_firm catalog?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('No'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Yes, Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _isSaving = true);
    var popped = false;
    try {
      final provider = Provider.of<CollectionProvider>(context, listen: false);
      await provider.deleteProductOrVariant(
        product: existing,
        variant: focusedVar,
      );
      if (mounted) {
        popped = true;
        Navigator.of(context).pop(existing);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Item "$deleteTitle" deleted from catalog.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.balanceDueColor,
            content: Text('Could not delete "$deleteTitle": $e'),
          ),
        );
      }
    } finally {
      if (mounted && !popped) setState(() => _isSaving = false);
    }
  }

  Future<void> _onSave() async {
    if (_isSaving) return;
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);
    var popped = false;
    try {
      final companyRaw = _isNewCompany
          ? _newCompanyController.text.trim()
          : (_selectedCompany ?? 'Primary');
      final company = companyRaw.isNotEmpty ? companyRaw : 'Primary';

      final catRaw = _isNewCategory
          ? _newCategoryController.text.trim()
          : (_selectedCategory ?? _newCategoryController.text.trim());
      final category = catRaw.isNotEmpty ? catRaw : 'General';

      final rawSub = _isNewSubcategory
          ? _newSubcategoryController.text.trim()
          : (_selectedSubcategory ?? _newSubcategoryController.text.trim());
      final subcategory = rawSub.isNotEmpty ? rawSub : 'General';

      final name = _productNameController.text.trim();
      final parsedUpc = int.tryParse(_unitsPerCaseController.text.trim()) ?? 24;
      final unitsPerCase = parsedUpc > 0 ? parsedUpc : 24;
      final parsedPattiPcs = _hasPattiUnit
          ? (int.tryParse(_pcsPerPattiController.text.trim()) ?? 0).clamp(
              0,
              99999,
            )
          : 0;
      final parsedOuterPcs = _hasOuterUnit
          ? (int.tryParse(_outerUnitsController.text.trim()) ?? 0).clamp(
              0,
              99999,
            )
          : 0;
      final parsedJarPcs = _hasJarUnit
          ? (int.tryParse(_jarUnitsController.text.trim()) ?? 0).clamp(
              0,
              99999,
            )
          : 0;
      final resolvedPattiPerOuter = 0;
      final resolvedPcsPerOuter = parsedOuterPcs;
      final photoUrl = _photoUrlController.text.trim().isNotEmpty
          ? _photoUrlController.text.trim()
          : null;
      final existing = widget.existingProduct;
      if (_variants.isNotEmpty) {
        _commitCurrentVariantToList();
      }
      final parsedStock =
          double.tryParse(_stockController.text.trim()) ??
          (existing?.stock ?? 0.0);
      final stock = parsedStock < 0 ? 0.0 : parsedStock;
      final scheme = _showSchemeAndStock
          ? _schemeController.text.trim()
          : (existing?.scheme ?? '');
      final margin = _showSchemeAndStock
          ? _marginController.text.trim()
          : (existing?.margin ?? '');
      final parsedPurchaseRate = _showSchemeAndStock
          ? (double.tryParse(_purchaseRateController.text.trim()) ??
                (existing?.purchaseRate ?? 0.0))
          : (existing?.purchaseRate ?? 0.0);
      final parsedSaleRate = _showSchemeAndStock
          ? (double.tryParse(_saleRateController.text.trim()) ??
                (existing?.rate ?? 0.0))
          : (existing?.rate ?? 0.0);
      final parsedMrp = _showSchemeAndStock
          ? (double.tryParse(_mrpController.text.trim()) ??
                (existing?.mrp ?? 0.0))
          : (existing?.mrp ?? 0.0);
      final resolvedGst = _showSchemeAndStock
          ? ((_gstApplicable && _taxabilityType == 'Taxable')
                ? _gstPercent
                : 0.0)
          : (existing?.gstPercent ?? 0.0);
      final aliasText = _aliasController.text.trim();
      final hsnEdited = _hsnController.text.trim();
      final forceNonTaxableZeroGst =
          _showSchemeAndStock && (!_gstApplicable || _taxabilityType != 'Taxable');
      final gstModifiedForAll =
          _showSchemeAndStock &&
          (forceNonTaxableZeroGst ||
              (resolvedGst - _initialVariantGst).abs() > 0.001 ||
              _gstApplicable != _initialGstApplicable);
      final hsnModifiedForAll =
          _showSchemeAndStock &&
          hsnEdited.isNotEmpty &&
          hsnEdited != _initialVariantHsn;

      final List<ProductPackVariant> resolvedVariants = _variants.isNotEmpty
          ? (_isSingleVariantFocus || _variants.length > 1
                ? List<ProductPackVariant>.from(_variants)
                : _variants
                      .map(
                        (v) => v.copyWith(
                          gstPercent: gstModifiedForAll
                              ? (forceNonTaxableZeroGst ? 0.0 : resolvedGst)
                              : v.gstPercent,
                          hsnCode: hsnModifiedForAll ? hsnEdited : v.hsnCode,
                        ),
                      )
                      .toList())
          : const <ProductPackVariant>[];

      final provider = Provider.of<CollectionProvider>(context, listen: false);

      if (_isSingleVariantFocus && existing != null) {
        final originalVariant = existing.variants[_selectedVariantIndex];
        final committedVariant = resolvedVariants[_selectedVariantIndex];
        final expectedFocusedName =
            _focusedOriginalName ?? existing.tallyDisplayName(originalVariant);
        String normalizeAutoPhoto(String? u) {
          final raw = u?.trim() ?? '';
          return raw.startsWith('auto:') ? '' : raw;
        }
        final productLevelChanged =
            name != expectedFocusedName ||
            company != existing.company ||
            category != existing.category ||
            subcategory != existing.subcategory ||
            normalizeAutoPhoto(photoUrl) !=
                normalizeAutoPhoto(existing.photoUrl) ||
            (_photoBase64 ?? '') != (existing.photoBase64 ?? '') ||
            _alternateUnit != existing.alternateUnit ||
            aliasText != (existing.code ?? '');

        if (productLevelChanged) {
          final focusedNameEdited = name != expectedFocusedName;
          final standalone = CatalogProduct(
            id: _draftId,
            name: name,
            category: category,
            subcategory: subcategory,
            company: company,
            firm: _firm,
            packing: focusedNameEdited
                ? _selectedUnit
                : (committedVariant.label.isNotEmpty
                      ? committedVariant.label
                      : _selectedUnit),
            rate: committedVariant.rate,
            purchaseRate: committedVariant.purchaseRate,
            mrp: committedVariant.mrp,
            gstPercent: _gstApplicable ? committedVariant.gstPercent : 0.0,
            hsnCode: committedVariant.hsnCode,
            defaultUnit: _selectedUnit,
            code: aliasText.isNotEmpty ? aliasText : null,
            unitsPerCase: committedVariant.unitsPerCase > 0
                ? committedVariant.unitsPerCase
                : unitsPerCase,
            pcsPerPatti: committedVariant.pcsPerPatti,
            pattiPerOuter: committedVariant.pattiPerOuter,
            pcsPerOuter: committedVariant.pcsPerOuter,
            pcsPerJar: committedVariant.pcsPerJar,
            weightKg: existing.weightKg,
            photoUrl: photoUrl,
            photoBase64: _photoBase64,
            availability: committedVariant.stock > 0
                ? 'In Stock'
                : 'Out of Stock',
            stock: committedVariant.stock,
            scheme: committedVariant.scheme,
            freeProductId: committedVariant.freeProductId,
            freeVariantLabel: committedVariant.freeVariantLabel,
            freeProductName: committedVariant.freeProductName,
            margin: committedVariant.margin,
            variants: const <ProductPackVariant>[],
            alternateUnit: _alternateUnit,
            gstApplicable: _gstApplicable,
            hsnSource: _hsnSource,
            hsnDescription: _hsnDescController.text.trim(),
            gstRateSource: _gstRateSource,
            taxabilityType: _taxabilityType,
            typeOfSupply: _typeOfSupply,
            reportingUom: _reportingUomController.text.trim(),
            rateOfDuty: _rateOfDutyController.text.trim(),
            maintainInBatches: false,
            orderGroup:
                existing.orderGroup ??
                OrderCatalogService.manasFamilyKeyFor(existing),
            customNameLock: focusedNameEdited || existing.customNameLock,
          );
          await provider.detachVariantAsStandalone(
            parent: existing,
            oldVariant: originalVariant,
            standaloneProduct: standalone,
          );
          if (mounted) {
            popped = true;
            Navigator.of(context).pop(standalone);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Row(
                  children: [
                    const Icon(
                      Icons.check_circle_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text('Stock Item "$name" saved separately!'),
                    ),
                  ],
                ),
                backgroundColor: AppTheme.success,
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
          return;
        }
      }

      final ProductPackVariant? primaryVar = resolvedVariants.isNotEmpty
          ? resolvedVariants.first
          : null;
      final double resolvedTotalStock = resolvedVariants.isNotEmpty
          ? resolvedVariants.fold<double>(0.0, (s, v) => s + v.stock)
          : (_showSchemeAndStock ? stock : (existing?.stock ?? 0.0));

      final bool nameEdited =
          _isEditing && !_isSingleVariantFocus && name != _initialNameText;
      final bool lockCustomName =
          nameEdited ||
          (!_isSingleVariantFocus && (existing?.customNameLock ?? false));

      final newProduct = CatalogProduct(
        hiddenFromBilling: existing?.hiddenFromBilling ?? false,
        id: existing?.id ?? _draftId,
        name: (_isSingleVariantFocus && existing != null) ? existing.name : name,
        category: category,
        subcategory: subcategory,
        company: company,
        firm: _firm,
        packing: (lockCustomName && resolvedVariants.length <= 1)
            ? _selectedUnit
            : (primaryVar != null ? primaryVar.label : _selectedUnit),
        rate: primaryVar != null
            ? primaryVar.rate
            : (parsedSaleRate < 0 ? 0.0 : parsedSaleRate),
        purchaseRate: primaryVar != null
            ? primaryVar.purchaseRate
            : (parsedPurchaseRate < 0 ? 0.0 : parsedPurchaseRate),
        mrp: primaryVar != null
            ? primaryVar.mrp
            : (parsedMrp < 0 ? 0.0 : parsedMrp),
        gstPercent: primaryVar != null
            ? ((_gstApplicable && _taxabilityType == 'Taxable')
                  ? primaryVar.gstPercent
                  : 0.0)
            : resolvedGst,
        hsnCode: primaryVar != null
            ? primaryVar.hsnCode
            : (_showSchemeAndStock
                  ? _hsnController.text.trim()
                  : (existing?.hsnCode ?? '')),
        defaultUnit: _selectedUnit,
        code: aliasText.isNotEmpty ? aliasText : existing?.code,
        unitsPerCase: primaryVar != null && primaryVar.unitsPerCase > 0
            ? primaryVar.unitsPerCase
            : unitsPerCase,
        pcsPerPatti: _variants.length > 1
            ? 0
            : (primaryVar != null ? primaryVar.pcsPerPatti : parsedPattiPcs),
        pattiPerOuter: _variants.length > 1
            ? 0
            : (primaryVar != null
                  ? primaryVar.pattiPerOuter
                  : resolvedPattiPerOuter),
        pcsPerOuter: _variants.length > 1
            ? 0
            : (primaryVar != null
                  ? primaryVar.pcsPerOuter
                  : resolvedPcsPerOuter),
        pcsPerJar: _variants.length > 1
            ? 0
            : (primaryVar != null ? primaryVar.pcsPerJar : parsedJarPcs),
        weightKg: existing?.weightKg ?? 0.0,
        photoUrl: photoUrl,
        photoBase64: _photoBase64,
        availability: resolvedTotalStock > 0
            ? 'In Stock'
            : (existing?.availability ?? 'Out of Stock'),
        stock: primaryVar != null && _variants.length > 1
            ? resolvedTotalStock
            : (primaryVar != null ? primaryVar.stock : resolvedTotalStock),
        scheme: _variants.length > 1
            ? ''
            : (primaryVar != null ? primaryVar.scheme : scheme),
        freeProductId: _variants.length > 1
            ? null
            : (primaryVar != null ? primaryVar.freeProductId : _freeProductId),
        freeVariantLabel: _variants.length > 1
            ? null
            : (primaryVar != null
                  ? primaryVar.freeVariantLabel
                  : _freeVariantLabel),
        freeProductName: _variants.length > 1
            ? null
            : (primaryVar != null
                  ? primaryVar.freeProductName
                  : _freeProductName),
        margin: _variants.length > 1
            ? ''
            : (primaryVar != null ? primaryVar.margin : margin),
        variants: resolvedVariants,
        alternateUnit: _alternateUnit,
        gstApplicable: _gstApplicable,
        hsnSource: _hsnSource,
        hsnDescription: _hsnDescController.text.trim(),
        gstRateSource: _gstRateSource,
        taxabilityType: _taxabilityType,
        typeOfSupply: _typeOfSupply,
        reportingUom: _reportingUomController.text.trim(),
        rateOfDuty: _rateOfDutyController.text.trim(),
        maintainInBatches: existing?.maintainInBatches ?? false,
        batches: existing?.batches ?? const <ProductBatch>[],
        inventoryMutation: existing?.inventoryMutation ?? const {},
        sortOrder: existing?.sortOrder,
        orderGroup: existing?.orderGroup,
        customNameLock: lockCustomName,
      );

      final cloudSynced = await provider.addCustomProduct(newProduct);

      if (mounted) {
        popped = true;
        Navigator.of(context).pop(newProduct);
        final snackLabel =
            (_isSingleVariantFocus && _focusedOriginalName != null)
            ? _focusedOriginalName!
            : name;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                Icon(
                  cloudSynced
                      ? Icons.check_circle_rounded
                      : Icons.cloud_upload_outlined,
                  color: Colors.white,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    cloudSynced
                        ? (_isEditing
                              ? 'Stock Item "$snackLabel" altered!'
                              : 'Stock Item "$snackLabel" created!')
                        : 'Saved "$snackLabel" locally — cloud sync pending retry.',
                  ),
                ),
              ],
            ),
            backgroundColor: cloudSynced
                ? AppTheme.success
                : const Color(0xFFD97706),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.balanceDueColor,
            content: Text('Could not save item: $e'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted && !popped) {
        setState(() => _isSaving = false);
      }
    }
  }

  Widget _buildTopHeaderFields() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TallyFieldRow(
          label: 'Name',
          labelWidth: 86,
          valueWidget: TallyInlineTextField(
            fieldKey: const ValueKey('add_prod_name_field'),
            controller: _productNameController,
            focusNode: _nameFocus,
            autofocus: !_isEditing,
            hintText: 'e.g. REFRESHING BABY SOAP 125G Rs.100 CL60',
            textCapitalization: TextCapitalization.characters,
            onChanged: (_) => _refreshAutoImage(force: false),
            onNextFocus: () => _focusNext(_nameFocus),
            onPreviousFocus: () => _focusPrev(_nameFocus),
            validator: (v) {
              if (v == null || v.trim().isEmpty) {
                return 'Stock Item Name is required';
              }
              return null;
            },
          ),
        ),
        TallyFieldRow(
          label: '(alias)',
          labelWidth: 86,
          italicSubLabel: true,
          valueWidget: TallyInlineTextField(
            fieldKey: const ValueKey('add_prod_alias_field'),
            controller: _aliasController,
            focusNode: _aliasFocus,
            hintText: 'Optional SKU code / barcode',
            onNextFocus: () => _focusNext(_aliasFocus),
            onPreviousFocus: () => _focusPrev(_aliasFocus),
          ),
        ),
      ],
    );
  }

  Widget _buildPhotoSection() {
    final hasPhoto =
        _photoBase64 != null || _photoUrlController.text.trim().isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const TallySectionTitle('Product Photo'),
        ExcludeFocus(
          child: Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _MiniTallyChip(
                chipKey: const ValueKey('add_prod_gallery_btn'),
                icon: Icons.photo_library_outlined,
                label: 'Gallery',
                onTap: () => _pickFromDevice(ImageSource.gallery),
              ),
              _MiniTallyChip(
                chipKey: const ValueKey('add_prod_url_btn'),
                icon: Icons.link_rounded,
                label: 'URL',
                onTap: () => setState(() => _showUrlField = !_showUrlField),
              ),
            ],
          ),
        ),
        if (_showUrlField) ...[
          const SizedBox(height: 5),
          TallyFieldRow(
            label: 'Photo URL',
            labelWidth: 94,
            valueWidget: TallyInlineTextField(
              controller: _photoUrlController,
              focusNode: _photoUrlFocus,
              hintText: 'https://...',
              onChanged: (_) => setState(() {
                _manualPhotoOverride = true;
                _photoBase64 = null;
              }),
              onNextFocus: () => _focusNext(_photoUrlFocus),
              onPreviousFocus: () => _focusPrev(_photoUrlFocus),
            ),
          ),
        ],
        if (hasPhoto) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: TallyPalette.borderSlate),
                ),
                child: CatalogProductImage(
                  photoBase64: _photoBase64,
                  photoUrl: _photoUrlController.text.trim(),
                  fit: BoxFit.contain,
                  iconSize: 24,
                  cacheWidth: 180,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _photoBase64 != null
                          ? 'Photo attached (Compressed)'
                          : 'Auto Catalog Photo',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10.5,
                        color: TallyPalette.textMuted,
                      ),
                    ),
                    const SizedBox(height: 2),
                    ExcludeFocus(
                      child: InkWell(
                        onTap: () => setState(() {
                          _manualPhotoOverride = true;
                          _photoBase64 = null;
                          _photoUrlController.clear();
                        }),
                        child: Text(
                          'Clear Photo',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.red.shade700,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildAltUnitRow({
    required String prefixLabel,
    required Key fieldKey,
    required Key removeKey,
    required TextEditingController controller,
    required VoidCallback onRemove,
  }) {
    return TallyFieldRow(
      label: 'where',
      labelWidth: 120,
      italicSubLabel: true,
      valueWidget: Row(
        children: [
          Text(
            prefixLabel,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: TallyPalette.textDark,
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: TallyInlineTextField(
              fieldKey: fieldKey,
              controller: controller,
              hintText: 'pcs',
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(width: 4),
          Text(
            _selectedUnit.toUpperCase(),
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: TallyPalette.textDark,
            ),
          ),
          ExcludeFocus(
            child: InkWell(
              key: removeKey,
              onTap: onRemove,
              child: const Padding(
                padding: EdgeInsets.only(left: 4),
                child: Icon(
                  Icons.close_rounded,
                  size: 14,
                  color: TallyPalette.textMuted,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLeftColumn() {
    final compLabel = _isNewCompany
        ? '+ New Company'
        : (_selectedCompany ?? 'Primary');
    final catLabel = _isNewCategory
        ? '+ New Category'
        : (_selectedCategory ?? 'General');
    final subLabel = _isNewSubcategory
        ? '+ New Subcategory'
        : (_selectedSubcategory ?? 'General');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TallyFieldRow(
          label: 'Under',
          labelWidth: 120,
          valueWidget: TallySelectorBox(
            boxKey: const ValueKey('add_prod_company_selector'),
            focusNode: _companyFocus,
            value: compLabel,
            showPrimaryDiamond: !_isNewCompany && _selectedCompany == null,
            isFocused: _activeSelector == 'company',
            onFocusGained: () =>
                _activateSelector('company', openMobileSheet: false),
            onArrowStep: (d) => _stepSelector('company', d),
            onNextFocus: () => _focusNext(_companyFocus),
            onPreviousFocus: () => _focusPrev(_companyFocus),
            onTap: () => _activateSelector('company', focusNode: _companyFocus),
          ),
        ),
        if (_isNewCompany)
          TallyFieldRow(
            label: 'New Company',
            labelWidth: 120,
            italicSubLabel: true,
            valueWidget: TallyInlineTextField(
              fieldKey: const ValueKey('add_prod_new_company_field'),
              controller: _newCompanyController,
              focusNode: _newCompanyFocus,
              hintText: 'Enter Company / Group name',
              onNextFocus: () => _focusNext(_newCompanyFocus),
              onPreviousFocus: () => _focusPrev(_newCompanyFocus),
              validator: (v) {
                if (_isNewCompany && (v == null || v.trim().isEmpty)) {
                  return 'Company name required';
                }
                return null;
              },
            ),
          ),
        TallyFieldRow(
          label: 'Category',
          labelWidth: 120,
          valueWidget: TallySelectorBox(
            boxKey: const ValueKey('add_prod_category_selector'),
            focusNode: _categoryFocus,
            value: catLabel,
            isFocused: _activeSelector == 'category',
            onFocusGained: () =>
                _activateSelector('category', openMobileSheet: false),
            onArrowStep: (d) => _stepSelector('category', d),
            onNextFocus: () => _focusNext(_categoryFocus),
            onPreviousFocus: () => _focusPrev(_categoryFocus),
            onTap: () =>
                _activateSelector('category', focusNode: _categoryFocus),
          ),
        ),
        if (_isNewCategory)
          TallyFieldRow(
            label: 'New Category',
            labelWidth: 120,
            italicSubLabel: true,
            valueWidget: TallyInlineTextField(
              controller: _newCategoryController,
              focusNode: _newCategoryFocus,
              hintText: 'Enter Category',
              onNextFocus: () => _focusNext(_newCategoryFocus),
              onPreviousFocus: () => _focusPrev(_newCategoryFocus),
            ),
          ),
        TallyFieldRow(
          label: 'Subcategory',
          labelWidth: 120,
          valueWidget: TallySelectorBox(
            boxKey: const ValueKey('add_prod_subcategory_selector'),
            focusNode: _subcategoryFocus,
            value: subLabel,
            isFocused: _activeSelector == 'subcategory',
            onFocusGained: () =>
                _activateSelector('subcategory', openMobileSheet: false),
            onArrowStep: (d) => _stepSelector('subcategory', d),
            onNextFocus: () => _focusNext(_subcategoryFocus),
            onPreviousFocus: () => _focusPrev(_subcategoryFocus),
            onTap: () =>
                _activateSelector('subcategory', focusNode: _subcategoryFocus),
          ),
        ),
        if (_isNewSubcategory)
          TallyFieldRow(
            label: 'New Subcategory',
            labelWidth: 120,
            italicSubLabel: true,
            valueWidget: TallyInlineTextField(
              controller: _newSubcategoryController,
              focusNode: _newSubcategoryFocus,
              hintText: 'Enter Subcategory',
              onNextFocus: () => _focusNext(_newSubcategoryFocus),
              onPreviousFocus: () => _focusPrev(_newSubcategoryFocus),
            ),
          ),
        TallyFieldRow(
          label: 'Units',
          labelWidth: 120,
          valueWidget: TallySelectorBox(
            boxKey: const ValueKey('add_prod_unit_selector'),
            focusNode: _unitFocus,
            value: _selectedUnit.toUpperCase(),
            isFocused: _activeSelector == 'unit',
            onFocusGained: () =>
                _activateSelector('unit', openMobileSheet: false),
            onArrowStep: (d) => _stepSelector('unit', d),
            onNextFocus: () => _focusNext(_unitFocus),
            onPreviousFocus: () => _focusPrev(_unitFocus),
            onTap: () => _activateSelector('unit', focusNode: _unitFocus),
          ),
        ),
        TallyFieldRow(
          label: 'Alternate units',
          labelWidth: 120,
          valueWidget: TallySelectorBox(
            boxKey: const ValueKey('add_prod_alt_unit_selector'),
            focusNode: _altUnitFocus,
            value: _alternateUnit,
            isFocused: _activeSelector == 'altUnit',
            onFocusGained: () =>
                _activateSelector('altUnit', openMobileSheet: false),
            onArrowStep: (d) => _stepSelector('altUnit', d),
            onNextFocus: () => _focusNext(_altUnitFocus),
            onPreviousFocus: () => _focusPrev(_altUnitFocus),
            onTap: () => _activateSelector('altUnit', focusNode: _altUnitFocus),
          ),
        ),
        if (_alternateUnit != 'Not Applicable')
          TallyFieldRow(
            label: 'where',
            labelWidth: 120,
            italicSubLabel: true,
            valueWidget: Row(
              children: [
                Flexible(
                  child: Text(
                    '1 $_alternateUnit =',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: TallyPalette.textDark,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                SizedBox(
                  width: 48,
                  child: TallyInlineTextField(
                    fieldKey: const ValueKey('add_prod_upc_field'),
                    controller: _unitsPerCaseController,
                    focusNode: _upcFocus,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (_) => setState(() {}),
                    onNextFocus: () => _focusNext(_upcFocus),
                    onPreviousFocus: () => _focusPrev(_upcFocus),
                  ),
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    _selectedUnit.toUpperCase(),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: TallyPalette.textDark,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (_hasPattiUnit)
          _buildAltUnitRow(
            prefixLabel: '1 Patti =',
            fieldKey: const ValueKey('add_prod_patti_pcs_field'),
            removeKey: const ValueKey('add_prod_remove_patti_btn'),
            controller: _pcsPerPattiController,
            onRemove: () => setState(() {
              _hasPattiUnit = false;
              _pcsPerPattiController.clear();
            }),
          ),
        if (_hasOuterUnit)
          _buildAltUnitRow(
            prefixLabel: '1 Outer =',
            fieldKey: const ValueKey('add_prod_outer_units_field'),
            removeKey: const ValueKey('add_prod_remove_outer_btn'),
            controller: _outerUnitsController,
            onRemove: () => setState(() {
              _hasOuterUnit = false;
              _outerUnitsController.clear();
            }),
          ),
        if (_hasJarUnit)
          _buildAltUnitRow(
            prefixLabel: '1 Jar =',
            fieldKey: const ValueKey('add_prod_jar_units_field'),
            removeKey: const ValueKey('add_prod_remove_jar_btn'),
            controller: _jarUnitsController,
            onRemove: () => setState(() {
              _hasJarUnit = false;
              _jarUnitsController.clear();
            }),
          ),
        if (!_hasPattiUnit || !_hasOuterUnit || !_hasJarUnit)
          TallyFieldRow(
            label: 'Add Alt. Unit',
            labelWidth: 120,
            italicSubLabel: true,
            valueWidget: ExcludeFocus(
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  if (!_hasPattiUnit)
                    _MiniTallyChip(
                      chipKey: const ValueKey('add_prod_enable_patti_btn'),
                      icon: Icons.add_rounded,
                      label: 'Patti',
                      onTap: () => setState(() => _hasPattiUnit = true),
                    ),
                  if (!_hasOuterUnit)
                    _MiniTallyChip(
                      chipKey: const ValueKey('add_prod_enable_outer_btn'),
                      icon: Icons.add_rounded,
                      label: 'Outer',
                      onTap: () => setState(() => _hasOuterUnit = true),
                    ),
                  if (!_hasJarUnit)
                    _MiniTallyChip(
                      chipKey: const ValueKey('add_prod_enable_jar_btn'),
                      icon: Icons.add_rounded,
                      label: 'Jar',
                      onTap: () => setState(() => _hasJarUnit = true),
                    ),
                ],
              ),
            ),
          ),
        const TallySectionTitle('Additional Details'),
        if (_showSchemeAndStock) ...[
          if (_variants.length > 1 && !_isSingleVariantFocus)
            TallyFieldRow(
              label: 'Pack Variant',
              labelWidth: 120,
              valueWidget: ExcludeFocus(
                child: DropdownButtonFormField<int>(
                  key: const ValueKey('add_prod_variant_selector'),
                  initialValue: _selectedVariantIndex,
                  isExpanded: true,
                  isDense: true,
                  decoration: const InputDecoration(
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                    border: OutlineInputBorder(),
                    fillColor: Colors.white,
                    filled: true,
                  ),
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: TallyPalette.textDark,
                  ),
                  items: [
                    for (int idx = 0; idx < _variants.length; idx++)
                      DropdownMenuItem<int>(
                        value: idx,
                        child: Text(
                          '${_variants[idx].label} (${_variants[idx].unitsPerCase}/CS)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (idx) {
                    if (idx != null) _switchVariantIndex(idx);
                  },
                ),
              ),
            ),
          TallyFieldRow(
            label: 'MRP (₹)',
            labelWidth: 120,
            valueWidget: TallyInlineTextField(
              fieldKey: const ValueKey('add_prod_mrp'),
              controller: _mrpController,
              focusNode: _mrpFocus,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              hintText: '0.00',
              onNextFocus: () => _focusNext(_mrpFocus),
              onPreviousFocus: () => _focusPrev(_mrpFocus),
            ),
          ),
          TallyFieldRow(
            label: 'Sale Rate (₹)',
            labelWidth: 120,
            valueWidget: TallyInlineTextField(
              fieldKey: const ValueKey('add_prod_sale_rate'),
              controller: _saleRateController,
              focusNode: _saleRateFocus,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              hintText: '0.00',
              onNextFocus: () => _focusNext(_saleRateFocus),
              onPreviousFocus: () => _focusPrev(_saleRateFocus),
            ),
          ),
          TallyFieldRow(
            label: 'Scheme / Margin',
            labelWidth: 120,
            valueWidget: Row(
              children: [
                Expanded(
                  child: TallyInlineTextField(
                    fieldKey: const ValueKey('add_prod_scheme'),
                    controller: _schemeController,
                    focusNode: _schemeFocus,
                    hintText: 'Scheme (e.g. 25 + 2 free)',
                    onNextFocus: () => _focusNext(_schemeFocus),
                    onPreviousFocus: () => _focusPrev(_schemeFocus),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: TallyInlineTextField(
                    controller: _marginController,
                    focusNode: _marginFocus,
                    hintText: 'Margin %',
                    onNextFocus: () => _focusNext(_marginFocus),
                    onPreviousFocus: () => _focusPrev(_marginFocus),
                  ),
                ),
              ],
            ),
          ),
          TallyFieldRow(
            label: 'Free Gift Item',
            labelWidth: 120,
            valueWidget: ExcludeFocus(
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: _freeProductId != null
                            ? const Color(0xFFFEF3C7)
                            : Colors.white,
                        border: Border.all(
                          color: _freeProductId != null
                              ? const Color(0xFFF59E0B)
                              : TallyPalette.borderSlate,
                        ),
                      ),
                      child: Text(
                        _freeProductId != null &&
                                (_freeProductName ?? '').isNotEmpty
                            ? _freeProductName!
                            : 'Same Item (Default)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: _freeProductId != null
                              ? FontWeight.w800
                              : FontWeight.w500,
                          color: _freeProductId != null
                              ? const Color(0xFFB45309)
                              : TallyPalette.textMuted,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  _MiniTallyChip(
                    chipKey: const ValueKey('add_prod_pick_free_item_btn'),
                    icon: Icons.card_giftcard_outlined,
                    label: _freeProductId == null ? 'Other SKU' : 'Change',
                    onTap: () async {
                      final picked =
                          await AddProductDialog.pickFreeProductDialog(
                            context,
                            firm: _firm,
                          );
                      if (picked != null && mounted) {
                        setState(() {
                          _freeProductId = picked.productId;
                          _freeVariantLabel = picked.variantLabel;
                          _freeProductName = picked.displayName;
                        });
                      }
                    },
                  ),
                  if (_freeProductId != null) ...[
                    const SizedBox(width: 3),
                    InkWell(
                      key: const ValueKey('add_prod_clear_free_item_btn'),
                      onTap: () => setState(() {
                        _freeProductId = null;
                        _freeVariantLabel = null;
                        _freeProductName = null;
                      }),
                      child: const Icon(
                        Icons.close,
                        size: 16,
                        color: TallyPalette.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
        _buildPhotoSection(),
      ],
    );
  }

  Widget _buildRightColumn() {
    if (!_showSchemeAndStock) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          const TallySectionTitle(
            'Item Catalog Info',
            padding: EdgeInsets.only(bottom: 4),
          ),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: TallyPalette.fKeyPanelBg,
              border: Border.all(color: TallyPalette.borderSlate),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Catalog Quick-Entry Mode',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: TallyPalette.navyHeader,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Active Firm: $_firm\n'
                  'Statutory GST, HSN/SAC, Purchase Rate, Sale Rate, and Opening Stock '
                  'can be configured from Office ERP Billing / Stock Item Alteration.',
                  style: const TextStyle(
                    fontSize: 11,
                    color: TallyPalette.textMuted,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    final gstLabel = _gstPercent == _gstPercent.roundToDouble()
        ? '${_gstPercent.toInt()} %'
        : '${_gstPercent.toStringAsFixed(1)} %';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const TallySectionTitle(
          'Statutory Details',
          padding: EdgeInsets.only(bottom: 4),
        ),
        TallyFieldRow(
          label: 'GST applicability',
          labelWidth: 138,
          valueWidget: TallySelectorBox(
            focusNode: _gstAvailFocus,
            value: _gstApplicable ? 'Applicable' : 'Not Applicable',
            showPrimaryDiamond: _gstApplicable,
            isFocused: _activeSelector == 'gstAvail',
            onFocusGained: () =>
                _activateSelector('gstAvail', openMobileSheet: false),
            onArrowStep: (d) => _stepSelector('gstAvail', d),
            onNextFocus: () => _focusNext(_gstAvailFocus),
            onPreviousFocus: () => _focusPrev(_gstAvailFocus),
            onTap: () =>
                _activateSelector('gstAvail', focusNode: _gstAvailFocus),
          ),
        ),
        if (_gstApplicable) ...[
          const TallySectionTitle('HSN/SAC & Related Details'),
          TallyFieldRow(
            label: 'HSN/SAC Details',
            labelWidth: 138,
            valueWidget: TallySelectorBox(
              focusNode: _hsnSourceFocus,
              value: _hsnSource,
              isFocused: _activeSelector == 'hsnSource',
              onFocusGained: () =>
                  _activateSelector('hsnSource', openMobileSheet: false),
              onArrowStep: (d) => _stepSelector('hsnSource', d),
              onNextFocus: () => _focusNext(_hsnSourceFocus),
              onPreviousFocus: () => _focusPrev(_hsnSourceFocus),
              onTap: () =>
                  _activateSelector('hsnSource', focusNode: _hsnSourceFocus),
            ),
          ),
          TallyFieldRow(
            label: 'HSN/SAC',
            labelWidth: 138,
            valueWidget: TallyInlineTextField(
              fieldKey: const ValueKey('add_prod_hsn_field'),
              controller: _hsnController,
              focusNode: _hsnFocus,
              keyboardType: TextInputType.number,
              hintText: 'e.g. 34011110',
              onNextFocus: () => _focusNext(_hsnFocus),
              onPreviousFocus: () => _focusPrev(_hsnFocus),
            ),
          ),
          TallyFieldRow(
            label: 'Description',
            labelWidth: 138,
            valueWidget: TallyInlineTextField(
              controller: _hsnDescController,
              focusNode: _hsnDescFocus,
              hintText: 'Optional HSN description',
              onNextFocus: () => _focusNext(_hsnDescFocus),
              onPreviousFocus: () => _focusPrev(_hsnDescFocus),
            ),
          ),
          const TallySectionTitle('GST Rate & Related Details'),
          TallyFieldRow(
            label: 'GST Rate Details',
            labelWidth: 138,
            valueWidget: TallySelectorBox(
              focusNode: _gstSourceFocus,
              value: _gstRateSource,
              isFocused: _activeSelector == 'gstSource',
              onFocusGained: () =>
                  _activateSelector('gstSource', openMobileSheet: false),
              onArrowStep: (d) => _stepSelector('gstSource', d),
              onNextFocus: () => _focusNext(_gstSourceFocus),
              onPreviousFocus: () => _focusPrev(_gstSourceFocus),
              onTap: () =>
                  _activateSelector('gstSource', focusNode: _gstSourceFocus),
            ),
          ),
          TallyFieldRow(
            label: 'Taxability Type',
            labelWidth: 138,
            valueWidget: TallySelectorBox(
              boxKey: const ValueKey('add_prod_taxability_selector'),
              focusNode: _taxabilityFocus,
              value: _taxabilityType,
              isFocused: _activeSelector == 'taxability',
              onFocusGained: () =>
                  _activateSelector('taxability', openMobileSheet: false),
              onArrowStep: (d) => _stepSelector('taxability', d),
              onNextFocus: () => _focusNext(_taxabilityFocus),
              onPreviousFocus: () => _focusPrev(_taxabilityFocus),
              onTap: () =>
                  _activateSelector('taxability', focusNode: _taxabilityFocus),
            ),
          ),
          TallyFieldRow(
            label: 'GST Rate',
            labelWidth: 138,
            valueWidget: TallySelectorBox(
              boxKey: const ValueKey('add_prod_gst_selector'),
              focusNode: _gstRateFocus,
              value: gstLabel,
              isFocused: _activeSelector == 'gstRate',
              onFocusGained: () =>
                  _activateSelector('gstRate', openMobileSheet: false),
              onArrowStep: (d) => _stepSelector('gstRate', d),
              onNextFocus: () => _focusNext(_gstRateFocus),
              onPreviousFocus: () => _focusPrev(_gstRateFocus),
              onTap: () =>
                  _activateSelector('gstRate', focusNode: _gstRateFocus),
            ),
          ),
        ],
        const SizedBox(height: 6),
        TallyFieldRow(
          label: 'Type of Supply',
          labelWidth: 138,
          valueWidget: TallySelectorBox(
            focusNode: _supplyTypeFocus,
            value: _typeOfSupply,
            isFocused: _activeSelector == 'supplyType',
            onFocusGained: () =>
                _activateSelector('supplyType', openMobileSheet: false),
            onArrowStep: (d) => _stepSelector('supplyType', d),
            onNextFocus: () => _focusNext(_supplyTypeFocus),
            onPreviousFocus: () => _focusPrev(_supplyTypeFocus),
            onTap: () =>
                _activateSelector('supplyType', focusNode: _supplyTypeFocus),
          ),
        ),
        TallyFieldRow(
          label: 'Reporting UOM (UQC)',
          labelWidth: 138,
          valueWidget: TallyInlineTextField(
            controller: _reportingUomController,
            focusNode: _reportingUomFocus,
            textCapitalization: TextCapitalization.characters,
            hintText: 'PCS',
            onNextFocus: () => _focusNext(_reportingUomFocus),
            onPreviousFocus: () => _focusPrev(_reportingUomFocus),
          ),
        ),
        TallyFieldRow(
          label: 'Rate of Duty (eg 5)',
          labelWidth: 138,
          valueWidget: TallyInlineTextField(
            controller: _rateOfDutyController,
            focusNode: _rateOfDutyFocus,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onNextFocus: () => _focusNext(_rateOfDutyFocus),
            onPreviousFocus: () => _focusPrev(_rateOfDutyFocus),
          ),
        ),
      ],
    );
  }

  Widget _buildOpeningBalanceStrip() {
    final qty = double.tryParse(_stockController.text.trim()) ?? 0.0;
    final upc = int.tryParse(_unitsPerCaseController.text.trim()) ?? 24;
    String altText = '';
    if (_alternateUnit != 'Not Applicable' && upc > 0 && qty > 0) {
      final alt = qty / upc;
      final formatted = (alt - alt.roundToDouble()).abs() < 0.005
          ? '${alt.round()}'
          : alt.toStringAsFixed(2);
      altText = '($formatted $_alternateUnit)';
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 460;
        final unitTag = _selectedUnit.toUpperCase();
        final fieldsRow = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Text(
                    'Quantity',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: TallyPalette.textMuted,
                    ),
                  ),
                  const SizedBox(height: 2),
                  TallyInlineTextField(
                    fieldKey: const ValueKey('add_prod_stock_field'),
                    controller: _stockController,
                    focusNode: _stockFocus,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    suffixText: unitTag,
                    onChanged: (_) => setState(_syncOpeningValue),
                    onNextFocus: () => _focusNext(_stockFocus),
                    onPreviousFocus: () => _focusPrev(_stockFocus),
                  ),
                  if (altText.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        altText,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: TallyPalette.navyHeader,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Text(
                    'Cost / Pur. Rate',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: TallyPalette.textMuted,
                    ),
                  ),
                  const SizedBox(height: 2),
                  TallyInlineTextField(
                    fieldKey: const ValueKey('add_prod_pur_rate'),
                    controller: _purchaseRateController,
                    focusNode: _purRateFocus,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    suffixText: unitTag,
                    hintText: '0.00',
                    onChanged: (_) => setState(_syncOpeningValue),
                    onNextFocus: () => _focusNext(_purRateFocus),
                    onPreviousFocus: () => _focusPrev(_purRateFocus),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Text(
                    'Value',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: TallyPalette.textMuted,
                    ),
                  ),
                  const SizedBox(height: 2),
                  TallyInlineTextField(
                    fieldKey: const ValueKey('add_prod_opening_val'),
                    controller: _openingValueController,
                    focusNode: _openingValFocus,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    hintText: '0.00',
                    onChanged: (v) => setState(() => _onOpeningValueEdited(v)),
                    onNextFocus: () => _focusNext(_openingValFocus),
                    onPreviousFocus: () => _focusPrev(_openingValFocus),
                  ),
                ],
              ),
            ),
          ],
        );

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: TallyPalette.borderSlate),
          ),
          child: compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(bottom: 4),
                      child: Text(
                        'Opening Balance',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: TallyPalette.textDark,
                        ),
                      ),
                    ),
                    fieldsRow,
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Expanded(
                      flex: 3,
                      child: Padding(
                        padding: EdgeInsets.only(top: 18),
                        child: Text(
                          'Opening Balance',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: TallyPalette.textDark,
                          ),
                        ),
                      ),
                    ),
                    Expanded(flex: 9, child: fieldsRow),
                  ],
                ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final selectionSpec = _buildSelectionSpec();
    final sideActions = <TallyFKeyAction>[
      TallyFKeyAction(keyCode: 'F3', label: 'Company', onPressed: _toggleFirm),
      TallyFKeyAction(
        keyCode: 'F4',
        label: 'Groups',
        highlighted: _activeSelector == 'company',
        onPressed: () => _activateSelector('company', focusNode: _companyFocus),
      ),
      TallyFKeyAction(
        keyCode: 'F5',
        label: 'Categories',
        highlighted: _activeSelector == 'category',
        onPressed: () =>
            _activateSelector('category', focusNode: _categoryFocus),
      ),
      TallyFKeyAction(
        keyCode: 'F6',
        label: 'Units',
        highlighted: _activeSelector == 'unit',
        onPressed: () => _activateSelector('unit', focusNode: _unitFocus),
      ),
      if (_showSchemeAndStock)
        TallyFKeyAction(
          keyCode: 'B',
          label: 'GST Slab',
          highlighted: _activeSelector == 'gstRate',
          onPressed: () =>
              _activateSelector('gstRate', focusNode: _gstRateFocus),
        ),
    ];

    return Dialog(
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080, maxHeight: 720),
        child: Form(
          key: _formKey,
          child: TallyPrimeCreationShell(
            title: _isEditing
                ? 'Stock Item Alteration (Secondary)'
                : 'Stock Item Creation',
            firmLabel: '${_firm.toUpperCase()}  - (from 1-Apr-25)',
            firmToggleKey: const ValueKey('add_prod_firm_toggle'),
            onToggleFirm: _toggleFirm,
            onQuit: () => Navigator.of(context).pop(),
            onAccept: _onSave,
            onDelete: _isEditing ? _deleteProduct : null,
            acceptButtonKey: const ValueKey('add_prod_save_btn'),
            deleteButtonKey: const ValueKey('add_prod_delete_btn'),
            acceptFocusNode: _acceptFocus,
            acceptLabel: 'A: Accept',
            isSaving: _isSaving,
            selectionPanel: selectionSpec,
            sideActions: sideActions,
            topHeaderFields: _buildTopHeaderFields(),
            leftColumn: _buildLeftColumn(),
            rightColumn: _buildRightColumn(),
            bottomStrip: _showSchemeAndStock
                ? _buildOpeningBalanceStrip()
                : null,
          ),
        ),
      ),
    );
  }
}

class _MiniTallyChip extends StatelessWidget {
  final Key? chipKey;
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  const _MiniTallyChip({
    this.chipKey,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: chipKey,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        decoration: BoxDecoration(
          color: TallyPalette.fKeyPanelBg,
          border: Border.all(color: const Color(0xFF93C5FD)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: TallyPalette.navyHeader),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: TallyPalette.navyHeader,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
