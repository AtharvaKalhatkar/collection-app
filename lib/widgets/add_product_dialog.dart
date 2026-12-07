import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../models/order_model.dart';
import '../providers/collection_provider.dart';
import '../services/ai_product_image_service.dart';
import '../services/bill_ocr_service.dart';
import '../services/order_catalog_service.dart';
import '../utils/image_compress_helper.dart';
import '../utils/theme.dart';
import 'clean_ui.dart';
import 'product_batch_dialog.dart';
import 'tally_creation_chrome.dart';

/// Tally Prime Silver `Stock Item Creation` / `Stock Item Alteration (Secondary)` screen.
///
/// Mirrors Tally's 2-column Stock Item layout (Name / alias, Under Group, Category / Subcategory,
/// Units & Alternate units conversion `where : 1 CV = N PCS`, Additional Details `Maintain in batches`,
/// Right Statutory Details with HSN/SAC & GST Rate Details, and Bottom Opening Balance Strip).
class AddProductDialog extends StatefulWidget {
  final String? initialFirm;
  final String? initialCompany;
  final String? initialCategory;
  final String? initialSubcategory;
  final CatalogProduct? existingProduct;
  final bool enableSchemeAndStock;

  const AddProductDialog({
    super.key,
    this.initialFirm,
    this.initialCompany,
    this.initialCategory,
    this.initialSubcategory,
    this.existingProduct,
    this.enableSchemeAndStock = false,
  });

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
  bool _maintainInBatches = false;

  bool _isNewCompany = false;
  bool _isNewCategory = false;
  bool _isNewSubcategory = false;
  bool _showUrlField = false;
  bool _manualPhotoOverride = false;
  bool _isSaving = false;
  bool _generatingAiImage = false;
  bool _aiMissingKey = false;
  String? _aiImageStatusNote;
  String? _photoBase64;
  Timer? _aiDebounceTimer;
  List<ProductBatch> _batches = const [];
  late final String _draftId = 'cust-${DateTime.now().millisecondsSinceEpoch}';

  String _activeSelector = 'company';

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
        _showUrlField = !existing.photoUrl!.startsWith('asset:') &&
            !existing.photoUrl!.contains('/storage/v1/object/');
      }
      _schemeController.text = existing.scheme;
      _marginController.text = existing.margin;
      _stockController.text =
          existing.stock > 0 ? existing.formattedStock : '0';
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
      _batches = List<ProductBatch>.from(existing.batches);
      _maintainInBatches =
          existing.maintainInBatches || existing.batches.isNotEmpty;
      _syncOpeningValue();
      _initFromExisting(existing);
    } else {
      _firm = widget.initialFirm ?? OrderCatalogService.purva;
      _initCompanyAndCategory();
    }
  }

  void _initFromExisting(CatalogProduct existing) {
    final companies = OrderCatalogService.getCompanies(_firm);
    final compMatch = companies
        .where(
          (c) => c.toLowerCase() == existing.company.trim().toLowerCase(),
        )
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
        .where(
          (c) => c.toLowerCase() == existing.category.trim().toLowerCase(),
        )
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
      final categories =
          OrderCatalogService.getCategories(_firm, _selectedCompany!);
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
    final subcategories =
        OrderCatalogService.getSubcategories(_firm, comp, cat);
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
    _aiDebounceTimer?.cancel();
    _productNameController.dispose();
    _aliasController.dispose();
    _newCompanyController.dispose();
    _newCategoryController.dispose();
    _newSubcategoryController.dispose();
    _unitsPerCaseController.dispose();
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
    super.dispose();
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
    _refreshAutoImage(force: false);
  }

  void _refreshAutoImage({bool force = false}) {
    if (_manualPhotoOverride && !force) return;
    _aiDebounceTimer?.cancel();
    final name = _productNameController.text.trim();
    if (name.isEmpty) {
      if (_photoBase64 == null &&
          _photoUrlController.text.startsWith('auto:')) {
        _photoUrlController.clear();
      }
      _aiImageStatusNote = null;
      _aiMissingKey = false;
      return;
    }
    final suggested = OrderCatalogService.suggestAutoPhotoUrl(
      name,
      company: _currentCompanyName(),
      category: _currentCategoryName(),
    );
    if (force) {
      _generateAiCutout(fallbackUrl: suggested, preferExternalPhoto: true);
      return;
    }
    // Preserve saved product image while editing existing SKU unless user taps AI Cutout.
    if (_isEditing &&
        ((_photoBase64 != null && _photoBase64!.isNotEmpty) ||
            _photoUrlController.text.trim().isNotEmpty)) {
      return;
    }
    _photoBase64 = null;
    _photoUrlController.text = suggested;
    if (!suggested.startsWith('asset:') && !_isEditing) {
      _aiDebounceTimer = Timer(const Duration(milliseconds: 900), () async {
        if (!mounted || _manualPhotoOverride) return;
        final hasAiReady = AiProductImageService.testGenerator != null ||
            ((await BillOcrService.getApiKey())?.trim().isNotEmpty ?? false);
        if (hasAiReady && mounted && !_manualPhotoOverride) {
          await _generateAiCutout(
            fallbackUrl: suggested,
            preferExternalPhoto: false,
          );
        }
      });
    }
  }

  Future<void> _generateAiCutout({
    String? fallbackUrl,
    bool preferExternalPhoto = false,
  }) async {
    final name = _productNameController.text.trim();
    if (name.isEmpty || _generatingAiImage) return;
    final comp = _currentCompanyName();
    final cat = _currentCategoryName();
    setState(() {
      _generatingAiImage = true;
      _aiMissingKey = false;
      _aiImageStatusNote = null;
    });

    final res = await AiProductImageService.generateTransparentCutout(
      productName: name,
      company: comp,
      category: cat,
      preferExternalPhoto: preferExternalPhoto,
    );
    if (!mounted) return;

    if (res.success && res.base64Png != null && res.base64Png!.isNotEmpty) {
      setState(() {
        _generatingAiImage = false;
        _aiMissingKey = res.missingApiKey;
        _photoBase64 = res.base64Png;
        _photoUrlController.clear();
        _aiImageStatusNote =
            res.statusNote ?? 'AI studio cutout generated (no background).';
      });
    } else {
      final fb = fallbackUrl ??
          OrderCatalogService.suggestAutoPhotoUrl(
            name,
            company: comp,
            category: cat,
          );
      setState(() {
        _generatingAiImage = false;
        _aiMissingKey = res.missingApiKey;
        if (_photoBase64 == null &&
            _photoUrlController.text.trim().isEmpty) {
          _photoUrlController.text = fb;
        }
        _aiImageStatusNote = res.missingApiKey
            ? 'Set Gemini API Key for live AI cutout (no bg).'
            : (res.errorMessage ?? 'AI image failed; fallback badge shown.');
      });
    }
  }

  Future<void> _showQuickGeminiKeyDialog() async {
    final existingKey = await BillOcrService.getApiKey() ?? '';
    final ctrl = TextEditingController(text: existingKey);
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('Gemini AI Key (Product Images & OCR)'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            labelText: 'Gemini API Key',
            hintText: 'AIzaSy...',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              final cloud = await BillOcrService.syncFromCloud();
              if (cloud != null && cloud.isNotEmpty) ctrl.text = cloud;
            },
            child: const Text('Pull Cloud Key'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              await BillOcrService.saveApiKey(ctrl.text.trim());
              if (dlgCtx.mounted) Navigator.pop(dlgCtx, true);
            },
            child: const Text('Save Key'),
          ),
        ],
      ),
    );
    if (saved == true && mounted) {
      await _generateAiCutout();
    }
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
        final compressed = ImageCompressHelper.compressProductPhotoBase64(bytes);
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
          options: [
            for (final c in cats) TallySelectionOption(label: c),
          ],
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
          selectedValue:
              _isNewSubcategory ? '__new__' : (_selectedSubcategory ?? ''),
          createLabel: 'Create',
          filterHint: 'Filter...',
          onCreateNew: () => setState(() {
            _isNewSubcategory = true;
            _selectedSubcategory = null;
          }),
          options: [
            for (final s in subs) TallySelectionOption(label: s),
          ],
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
          options: [
            for (final a in altUnits) TallySelectionOption(label: a),
          ],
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

  Future<void> _activateSelector(String selectorKey) async {
    setState(() => _activeSelector = selectorKey);
    if (!_isWideViewport) {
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Stock Item?'),
        content: Text('Remove "${existing.name}" from $_firm catalog?'),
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
    try {
      final provider = Provider.of<CollectionProvider>(context, listen: false);
      await provider.deleteCustomProduct(existing.id);
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _isSaving = false);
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
      final photoUrl = _photoUrlController.text.trim().isNotEmpty
          ? _photoUrlController.text.trim()
          : null;
      final existing = widget.existingProduct;
      final parsedStock =
          double.tryParse(_stockController.text.trim()) ?? (existing?.stock ?? 0.0);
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
          ? (_gstApplicable ? _gstPercent : 0.0)
          : (existing?.gstPercent ?? 0.0);
      final aliasText = _aliasController.text.trim();

      final newProduct = CatalogProduct(
        id: existing?.id ?? _draftId,
        name: name,
        category: category,
        subcategory: subcategory,
        company: company,
        firm: _firm,
        packing: _selectedUnit,
        rate: parsedSaleRate < 0 ? 0.0 : parsedSaleRate,
        purchaseRate: parsedPurchaseRate < 0 ? 0.0 : parsedPurchaseRate,
        mrp: parsedMrp < 0 ? 0.0 : parsedMrp,
        gstPercent: resolvedGst,
        hsnCode: _showSchemeAndStock
            ? _hsnController.text.trim()
            : (existing?.hsnCode ?? ''),
        defaultUnit: _selectedUnit,
        code: aliasText.isNotEmpty ? aliasText : existing?.code,
        unitsPerCase: unitsPerCase,
        weightKg: existing?.weightKg ?? 0.0,
        photoUrl: photoUrl,
        photoBase64: _photoBase64,
        availability:
            stock > 0 ? 'In Stock' : (existing?.availability ?? 'In Stock'),
        stock: _showSchemeAndStock ? stock : (existing?.stock ?? 0.0),
        scheme: scheme,
        margin: margin,
        variants: existing?.variants ?? const [],
        batches: _batches,
        alternateUnit: _alternateUnit,
        gstApplicable: _gstApplicable,
        hsnSource: _hsnSource,
        hsnDescription: _hsnDescController.text.trim(),
        gstRateSource: _gstRateSource,
        taxabilityType: _taxabilityType,
        typeOfSupply: _typeOfSupply,
        reportingUom: _reportingUomController.text.trim(),
        rateOfDuty: _rateOfDutyController.text.trim(),
        maintainInBatches: _maintainInBatches,
      );

      final provider = Provider.of<CollectionProvider>(context, listen: false);
      await provider.addCustomProduct(newProduct);

      if (mounted) {
        popped = true;
        Navigator.of(context).pop(newProduct);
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
                  child: Text(
                    _isEditing
                        ? 'Stock Item "$name" altered!'
                        : 'Stock Item "$name" created!',
                  ),
                ),
              ],
            ),
            backgroundColor: AppTheme.success,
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
            autofocus: !_isEditing,
            hintText: 'e.g. REFRESHING BABY SOAP 125G Rs.100 CL60',
            textCapitalization: TextCapitalization.characters,
            onChanged: (_) => _refreshAutoImage(force: false),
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
            hintText: 'Optional SKU code / barcode',
          ),
        ),
      ],
    );
  }

  Widget _buildPhotoSection() {
    final Uint8List? previewBytes = _photoBase64 != null
        ? ImageCompressHelper.safeBase64Decode(_photoBase64)
        : null;
    final hasPhoto =
        _photoBase64 != null || _photoUrlController.text.trim().isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const TallySectionTitle('Product Photo & AI Cutout'),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _MiniTallyChip(
              chipKey: const ValueKey('add_prod_auto_image_btn'),
              icon: Icons.auto_awesome_rounded,
              label: _generatingAiImage ? 'Generating...' : 'AI Cutout (No BG)',
              onTap: _generatingAiImage
                  ? null
                  : () => _refreshAutoImage(force: true),
            ),
            _MiniTallyChip(
              icon: Icons.photo_library_outlined,
              label: 'Gallery',
              onTap: () => _pickFromDevice(ImageSource.gallery),
            ),
            _MiniTallyChip(
              icon: Icons.link_rounded,
              label: 'URL',
              onTap: () => setState(() => _showUrlField = !_showUrlField),
            ),
            _MiniTallyChip(
              chipKey: const ValueKey('add_prod_set_gemini_key_btn'),
              icon: Icons.vpn_key_outlined,
              label: 'AI Key',
              highlight: _aiMissingKey,
              onTap: _showQuickGeminiKeyDialog,
            ),
            if (!_generatingAiImage && previewBytes != null)
              _MiniTallyChip(
                chipKey: const ValueKey('add_prod_strip_bg_btn'),
                icon: Icons.layers_clear_outlined,
                label: 'Remove BG',
                onTap: () {
                  final cutout =
                      ImageCompressHelper.removeBackgroundToTransparentPng(
                    previewBytes,
                  );
                  setState(() {
                    _photoBase64 =
                        ImageCompressHelper.compressProductPhotoBase64(cutout);
                    _aiImageStatusNote =
                        'Background removed into transparent PNG.';
                  });
                },
              ),
          ],
        ),
        if (_showUrlField) ...[
          const SizedBox(height: 5),
          TallyFieldRow(
            label: 'Photo URL',
            labelWidth: 94,
            valueWidget: TallyInlineTextField(
              controller: _photoUrlController,
              hintText: 'https://...',
              onChanged: (_) => setState(() {
                _manualPhotoOverride = true;
                _photoBase64 = null;
              }),
            ),
          ),
        ],
        if (hasPhoto || _generatingAiImage) ...[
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
                child: _generatingAiImage
                    ? const Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : CatalogProductImage(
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
                      _aiImageStatusNote ??
                          (_photoBase64 != null
                              ? 'Photo attached (PNG/Compressed)'
                              : 'Auto Catalog Photo'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10.5,
                        color: TallyPalette.textMuted,
                      ),
                    ),
                    const SizedBox(height: 2),
                    InkWell(
                      onTap: () => setState(() {
                        _manualPhotoOverride = true;
                        _photoBase64 = null;
                        _photoUrlController.clear();
                        _aiImageStatusNote = null;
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
                  ],
                ),
              ),
            ],
          ),
        ],
      ],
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
            value: compLabel,
            showPrimaryDiamond: !_isNewCompany && _selectedCompany == null,
            isFocused: _activeSelector == 'company',
            onTap: () => _activateSelector('company'),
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
              hintText: 'Enter Company / Group name',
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
            value: catLabel,
            isFocused: _activeSelector == 'category',
            onTap: () => _activateSelector('category'),
          ),
        ),
        if (_isNewCategory)
          TallyFieldRow(
            label: 'New Category',
            labelWidth: 120,
            italicSubLabel: true,
            valueWidget: TallyInlineTextField(
              controller: _newCategoryController,
              hintText: 'Enter Category',
            ),
          ),
        TallyFieldRow(
          label: 'Subcategory',
          labelWidth: 120,
          valueWidget: TallySelectorBox(
            boxKey: const ValueKey('add_prod_subcategory_selector'),
            value: subLabel,
            isFocused: _activeSelector == 'subcategory',
            onTap: () => _activateSelector('subcategory'),
          ),
        ),
        if (_isNewSubcategory)
          TallyFieldRow(
            label: 'New Subcategory',
            labelWidth: 120,
            italicSubLabel: true,
            valueWidget: TallyInlineTextField(
              controller: _newSubcategoryController,
              hintText: 'Enter Subcategory',
            ),
          ),
        TallyFieldRow(
          label: 'Units',
          labelWidth: 120,
          valueWidget: TallySelectorBox(
            boxKey: const ValueKey('add_prod_unit_selector'),
            value: _selectedUnit.toUpperCase(),
            isFocused: _activeSelector == 'unit',
            onTap: () => _activateSelector('unit'),
          ),
        ),
        TallyFieldRow(
          label: 'Alternate units',
          labelWidth: 120,
          valueWidget: TallySelectorBox(
            boxKey: const ValueKey('add_prod_alt_unit_selector'),
            value: _alternateUnit,
            isFocused: _activeSelector == 'altUnit',
            onTap: () => _activateSelector('altUnit'),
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
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (_) => setState(() {}),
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
        const TallySectionTitle('Additional Details'),
        TallyFieldRow(
          label: 'Maintain in batches',
          labelWidth: 120,
          valueWidget: Row(
            children: [
              Expanded(
                child: TallySelectorBox(
                  boxKey: const ValueKey('add_prod_batches_toggle'),
                  value: _maintainInBatches ? 'Yes' : 'No',
                  isFocused: false,
                  onTap: () =>
                      setState(() => _maintainInBatches = !_maintainInBatches),
                ),
              ),
              if (_isEditing || (_showSchemeAndStock && _maintainInBatches))
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: InkWell(
                    key: const ValueKey('add_prod_manage_batches_btn'),
                    onTap: () async {
                      final base = widget.existingProduct ??
                          CatalogProduct(
                            id: _draftId,
                            name: _productNameController.text.trim(),
                            category: _currentCategoryName(),
                            company: _currentCompanyName(),
                            firm: _firm,
                            packing: _selectedUnit,
                            rate: double.tryParse(
                                  _saleRateController.text.trim(),
                                ) ??
                                0.0,
                            batches: _batches,
                          );
                      final updated = await ProductBatchManagerDialog.show(
                        context,
                        product: base.copyWith(batches: _batches),
                      );
                      if (updated != null && mounted) {
                        setState(() {
                          _batches = List<ProductBatch>.from(updated.batches);
                          _stockController.text = updated.formattedStock;
                          if (updated.purchaseRate > 0) {
                            _purchaseRateController.text =
                                updated.purchaseRate.toStringAsFixed(2);
                          }
                          if (updated.rate > 0) {
                            _saleRateController.text =
                                updated.rate.toStringAsFixed(2);
                          }
                          _syncOpeningValue();
                        });
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: TallyPalette.fKeyPanelBg,
                        border: Border.all(color: const Color(0xFF93C5FD)),
                      ),
                      child: Text(
                        'Batches (${_batches.length})',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: TallyPalette.navyHeader,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (_showSchemeAndStock) ...[
          TallyFieldRow(
            label: 'MRP (₹)',
            labelWidth: 120,
            valueWidget: TallyInlineTextField(
              fieldKey: const ValueKey('add_prod_mrp'),
              controller: _mrpController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              hintText: '0.00',
            ),
          ),
          TallyFieldRow(
            label: 'Sale Rate (₹)',
            labelWidth: 120,
            valueWidget: TallyInlineTextField(
              fieldKey: const ValueKey('add_prod_sale_rate'),
              controller: _saleRateController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              hintText: '0.00',
            ),
          ),
          TallyFieldRow(
            label: 'Scheme / Margin',
            labelWidth: 120,
            valueWidget: Row(
              children: [
                Expanded(
                  child: TallyInlineTextField(
                    controller: _schemeController,
                    hintText: 'Scheme (e.g. 5%)',
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: TallyInlineTextField(
                    controller: _marginController,
                    hintText: 'Margin %',
                  ),
                ),
              ],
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
            value: _gstApplicable ? 'Applicable' : 'Not Applicable',
            showPrimaryDiamond: _gstApplicable,
            isFocused: _activeSelector == 'gstAvail',
            onTap: () => _activateSelector('gstAvail'),
          ),
        ),
        if (_gstApplicable) ...[
          const TallySectionTitle('HSN/SAC & Related Details'),
          TallyFieldRow(
            label: 'HSN/SAC Details',
            labelWidth: 138,
            valueWidget: TallySelectorBox(
              value: _hsnSource,
              isFocused: _activeSelector == 'hsnSource',
              onTap: () => _activateSelector('hsnSource'),
            ),
          ),
          TallyFieldRow(
            label: 'HSN/SAC',
            labelWidth: 138,
            valueWidget: TallyInlineTextField(
              fieldKey: const ValueKey('add_prod_hsn_field'),
              controller: _hsnController,
              keyboardType: TextInputType.number,
              hintText: 'e.g. 34011110',
            ),
          ),
          TallyFieldRow(
            label: 'Description',
            labelWidth: 138,
            valueWidget: TallyInlineTextField(
              controller: _hsnDescController,
              hintText: 'Optional HSN description',
            ),
          ),
          const TallySectionTitle('GST Rate & Related Details'),
          TallyFieldRow(
            label: 'GST Rate Details',
            labelWidth: 138,
            valueWidget: TallySelectorBox(
              value: _gstRateSource,
              isFocused: _activeSelector == 'gstSource',
              onTap: () => _activateSelector('gstSource'),
            ),
          ),
          TallyFieldRow(
            label: 'Taxability Type',
            labelWidth: 138,
            valueWidget: TallySelectorBox(
              value: _taxabilityType,
              isFocused: _activeSelector == 'taxability',
              onTap: () => _activateSelector('taxability'),
            ),
          ),
          TallyFieldRow(
            label: 'GST Rate',
            labelWidth: 138,
            valueWidget: TallySelectorBox(
              boxKey: const ValueKey('add_prod_gst_selector'),
              value: gstLabel,
              isFocused: _activeSelector == 'gstRate',
              onTap: () => _activateSelector('gstRate'),
            ),
          ),
        ],
        const SizedBox(height: 6),
        TallyFieldRow(
          label: 'Type of Supply',
          labelWidth: 138,
          valueWidget: TallySelectorBox(
            value: _typeOfSupply,
            isFocused: _activeSelector == 'supplyType',
            onTap: () => _activateSelector('supplyType'),
          ),
        ),
        TallyFieldRow(
          label: 'Reporting UOM (UQC)',
          labelWidth: 138,
          valueWidget: TallyInlineTextField(
            controller: _reportingUomController,
            textCapitalization: TextCapitalization.characters,
            hintText: 'PCS',
          ),
        ),
        TallyFieldRow(
          label: 'Rate of Duty (eg 5)',
          labelWidth: 138,
          valueWidget: TallyInlineTextField(
            controller: _rateOfDutyController,
            keyboardType:
                const TextInputType.numberWithOptions(decimal: true),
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
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    suffixText: unitTag,
                    onChanged: (_) => setState(_syncOpeningValue),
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
                    'Rate per',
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
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    suffixText: unitTag,
                    hintText: '0.00',
                    onChanged: (_) => setState(_syncOpeningValue),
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
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    hintText: '0.00',
                    onChanged: (v) => setState(() => _onOpeningValueEdited(v)),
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
      TallyFKeyAction(
        keyCode: 'F3',
        label: 'Company',
        onPressed: _toggleFirm,
      ),
      TallyFKeyAction(
        keyCode: 'F4',
        label: 'Groups',
        highlighted: _activeSelector == 'company',
        onPressed: () => _activateSelector('company'),
      ),
      TallyFKeyAction(
        keyCode: 'F5',
        label: 'Categories',
        highlighted: _activeSelector == 'category',
        onPressed: () => _activateSelector('category'),
      ),
      TallyFKeyAction(
        keyCode: 'F6',
        label: 'Units',
        highlighted: _activeSelector == 'unit',
        onPressed: () => _activateSelector('unit'),
      ),
      if (_showSchemeAndStock)
        TallyFKeyAction(
          keyCode: 'B',
          label: 'GST Slab',
          highlighted: _activeSelector == 'gstRate',
          onPressed: () => _activateSelector('gstRate'),
        ),
      TallyFKeyAction(
        keyCode: 'I',
        label: 'AI Photo',
        onPressed: _generatingAiImage
            ? null
            : () => _refreshAutoImage(force: true),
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
            acceptLabel: 'A: Accept',
            isSaving: _isSaving,
            selectionPanel: selectionSpec,
            sideActions: sideActions,
            topHeaderFields: _buildTopHeaderFields(),
            leftColumn: _buildLeftColumn(),
            rightColumn: _buildRightColumn(),
            bottomStrip:
                _showSchemeAndStock ? _buildOpeningBalanceStrip() : null,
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
  final bool highlight;

  const _MiniTallyChip({
    this.chipKey,
    required this.icon,
    required this.label,
    required this.onTap,
    this.highlight = false,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: chipKey,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        decoration: BoxDecoration(
          color: highlight ? TallyPalette.focusGoldSoft : TallyPalette.fKeyPanelBg,
          border: Border.all(
            color: highlight
                ? const Color(0xFFD97706)
                : const Color(0xFF93C5FD),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: TallyPalette.navyHeader),
            const SizedBox(width: 4),
            Text(
              label,
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: TallyPalette.navyHeader,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
