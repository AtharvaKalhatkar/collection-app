import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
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

  final _newCompanyController = TextEditingController();
  final _newCategoryController = TextEditingController();
  final _newSubcategoryController = TextEditingController();
  final _productNameController = TextEditingController();
  final _unitsPerCaseController = TextEditingController(text: '24');
  final _photoUrlController = TextEditingController();
  final _schemeController = TextEditingController();
  final _marginController = TextEditingController();
  final _stockController = TextEditingController(text: '0');
  final _purchaseRateController = TextEditingController();
  final _saleRateController = TextEditingController();
  final _mrpController = TextEditingController();
  final _hsnController = TextEditingController();
  double _gstPercent = 0.0;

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

  bool get _isEditing => widget.existingProduct != null;
  bool get _showSchemeAndStock => _isEditing || widget.enableSchemeAndStock;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingProduct;
    if (existing != null) {
      _firm = existing.firm;
      _productNameController.text = existing.name;
      _unitsPerCaseController.text = '${existing.unitsPerCase}';
      _selectedUnit = OrderCatalogService.availableUnits.contains(existing.defaultUnit)
          ? existing.defaultUnit
          : 'Pcs';
      _photoBase64 = existing.photoBase64;
      if (existing.photoUrl != null && existing.photoUrl!.isNotEmpty) {
        _photoUrlController.text = existing.photoUrl!;
        _showUrlField = !existing.photoUrl!.startsWith('asset:') &&
            !existing.photoUrl!.contains('/storage/v1/object/');
      }
      _schemeController.text = existing.scheme;
      _marginController.text = existing.margin;
      _stockController.text = existing.stock > 0 ? existing.formattedStock : '0';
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
      _gstPercent = existing.gstPercent;
      _batches = List<ProductBatch>.from(existing.batches);
      _initFromExisting(existing);
    } else {
      _firm = widget.initialFirm ?? OrderCatalogService.purva;
      _initCompanyAndCategory();
    }
  }

  void _initFromExisting(CatalogProduct existing) {
    final companies = OrderCatalogService.getCompanies(_firm);
    final compMatch = companies.where((c) => c.toLowerCase() == existing.company.trim().toLowerCase()).firstOrNull;
    if (compMatch != null) {
      _selectedCompany = compMatch;
      _isNewCompany = false;
    } else {
      _isNewCompany = true;
      _newCompanyController.text = existing.company;
    }

    final categories = (!_isNewCompany && _selectedCompany != null)
        ? OrderCatalogService.getCategories(_firm, _selectedCompany!)
        : OrderCatalogService.getCategories(_firm);
    final catMatch = categories.where((c) => c.toLowerCase() == existing.category.trim().toLowerCase()).firstOrNull;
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
    final subMatch = subs.where((s) => s.toLowerCase() == existing.subcategory.trim().toLowerCase()).firstOrNull;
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
    if (widget.initialCompany != null && companies.contains(widget.initialCompany)) {
      _selectedCompany = widget.initialCompany;
    } else if (companies.isNotEmpty) {
      _selectedCompany = companies.first;
    } else {
      _selectedCompany = null;
    }

    _updateCategories();
  }

  void _updateCategories() {
    if (_selectedCompany != null && !_isNewCompany) {
      final categories = OrderCatalogService.getCategories(_firm, _selectedCompany!);
      if (widget.initialCategory != null && categories.contains(widget.initialCategory)) {
        _selectedCategory = widget.initialCategory;
      } else if (categories.isNotEmpty) {
        _selectedCategory = categories.first;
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
    final subcategories = OrderCatalogService.getSubcategories(_firm, comp, cat);
    if (widget.initialSubcategory != null && subcategories.contains(widget.initialSubcategory)) {
      _selectedSubcategory = widget.initialSubcategory;
    } else if (subcategories.isNotEmpty) {
      _selectedSubcategory = subcategories.first;
    } else {
      _selectedSubcategory = null;
    }
  }

  @override
  void dispose() {
    _aiDebounceTimer?.cancel();
    _newCompanyController.dispose();
    _newCategoryController.dispose();
    _newSubcategoryController.dispose();
    _productNameController.dispose();
    _unitsPerCaseController.dispose();
    _photoUrlController.dispose();
    _schemeController.dispose();
    _marginController.dispose();
    _stockController.dispose();
    _purchaseRateController.dispose();
    _saleRateController.dispose();
    _mrpController.dispose();
    _hsnController.dispose();
    super.dispose();
  }

  String _currentCompanyName() => _isNewCompany
      ? _newCompanyController.text.trim()
      : (_selectedCompany ?? _newCompanyController.text.trim());

  String _currentCategoryName() => _isNewCategory
      ? _newCategoryController.text.trim()
      : (_selectedCategory ?? _newCategoryController.text.trim());

  void _refreshAutoImage({bool force = false}) {
    if (_manualPhotoOverride && !force) return;
    _aiDebounceTimer?.cancel();
    final name = _productNameController.text.trim();
    if (name.isEmpty) {
      if (_photoBase64 == null && _photoUrlController.text.startsWith('auto:')) {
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
    // Preserve saved product image while editing existing SKU unless user taps Auto Generate.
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
        if (_photoBase64 == null && _photoUrlController.text.trim().isEmpty) {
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

  Future<void> _onSave() async {
    if (_isSaving) return;
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);
    var popped = false;
    try {
      final company = _isNewCompany
          ? _newCompanyController.text.trim()
          : (_selectedCompany ?? _newCompanyController.text.trim());

      final category = _isNewCategory
          ? _newCategoryController.text.trim()
          : (_selectedCategory ?? _newCategoryController.text.trim());

      final rawSub = _isNewSubcategory
          ? _newSubcategoryController.text.trim()
          : (_selectedSubcategory ?? _newSubcategoryController.text.trim());
      final subcategory = rawSub.isNotEmpty ? rawSub : 'General';

      final name = _productNameController.text.trim();
      final parsedUpc = int.tryParse(_unitsPerCaseController.text.trim()) ?? 24;
      final unitsPerCase = parsedUpc > 0 ? parsedUpc : 24;
      final photoUrl = _photoUrlController.text.trim().isNotEmpty ? _photoUrlController.text.trim() : null;
      final existing = widget.existingProduct;
      final parsedStock = double.tryParse(_stockController.text.trim()) ?? (existing?.stock ?? 0.0);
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
      final resolvedGst =
          _showSchemeAndStock ? _gstPercent : (existing?.gstPercent ?? 0.0);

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
        code: existing?.code,
        unitsPerCase: unitsPerCase,
        weightKg: existing?.weightKg ?? 0.0,
        photoUrl: photoUrl,
        photoBase64: _photoBase64,
        availability: stock > 0 ? 'In Stock' : (existing?.availability ?? 'In Stock'),
        stock: _showSchemeAndStock ? stock : (existing?.stock ?? 0.0),
        scheme: scheme,
        margin: margin,
        variants: existing?.variants ?? const [],
        batches: _batches,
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
                const Icon(Icons.check_circle_rounded, color: Colors.white, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _isEditing
                        ? 'Product "$name" updated!'
                        : 'Product "$name" added to catalog!',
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

  @override
  Widget build(BuildContext context) {
    final existingCompanies = OrderCatalogService.getCompanies(_firm);
    final existingCategories = (_selectedCompany != null && !_isNewCompany)
        ? OrderCatalogService.getCategories(_firm, _selectedCompany!)
        : <String>[];
    final existingSubcategories = OrderCatalogService.getSubcategories(
      _firm,
      _isNewCompany ? null : _selectedCompany,
      _isNewCategory ? null : _selectedCategory,
    );

    final Uint8List? previewBytes = _photoBase64 != null
        ? ImageCompressHelper.safeBase64Decode(_photoBase64)
        : null;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Title Bar
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppTheme.primary.withValues(alpha: 0.1),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.add_shopping_cart_rounded, color: AppTheme.primary, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _isEditing ? 'Edit Product / SKU' : 'Add New Product / SKU',
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.textPrimary),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: AppTheme.textSecondary),
                      onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Divider(height: 1),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(top: 14, bottom: 8),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [

                  // 1. Select Firm
                  const Text('1. Distributing Firm', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppTheme.textSecondary)),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: () {
                            setState(() {
                              _firm = OrderCatalogService.purva;
                              _isNewCompany = false;
                              _isNewCategory = false;
                              _isNewSubcategory = false;
                              _initCompanyAndCategory();
                            });
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            decoration: BoxDecoration(
                              color: _firm == OrderCatalogService.purva ? AppTheme.purvaPrimary : Colors.grey.shade100,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: _firm == OrderCatalogService.purva ? AppTheme.purvaPrimary : AppTheme.border,
                              ),
                            ),
                            child: Center(
                              child: Text(
                                'PURVA ENTERPRISES',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                  color: _firm == OrderCatalogService.purva ? Colors.white : AppTheme.purvaText,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: InkWell(
                          onTap: () {
                            setState(() {
                              _firm = OrderCatalogService.manas;
                              _isNewCompany = false;
                              _isNewCategory = false;
                              _isNewSubcategory = false;
                              _initCompanyAndCategory();
                            });
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            decoration: BoxDecoration(
                              color: _firm == OrderCatalogService.manas ? AppTheme.manasPrimary : Colors.grey.shade100,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: _firm == OrderCatalogService.manas ? AppTheme.manasPrimary : AppTheme.border,
                              ),
                            ),
                            child: Center(
                              child: Text(
                                'MANAS SALES',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                  color: _firm == OrderCatalogService.manas ? Colors.white : AppTheme.manasText,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // 2. Company Selection
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(
                        child: Text(
                          '2. Company / Brand',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppTheme.textSecondary),
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () {
                          setState(() {
                            _isNewCompany = !_isNewCompany;
                            if (_isNewCompany) {
                              _isNewCategory = true;
                            } else {
                              _isNewCategory = false;
                              _updateCategories();
                            }
                          });
                        },
                        child: Text(
                          _isNewCompany ? 'Choose Existing' : '+ New Company',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.primary),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (_isNewCompany)
                    TextFormField(
                      controller: _newCompanyController,
                      decoration: InputDecoration(
                        hintText: 'Enter new Company name (e.g. Parle, Nestle)',
                        prefixIcon: const Icon(Icons.business_rounded, size: 20),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                      validator: (val) {
                        if (_isNewCompany && (val == null || val.trim().isEmpty)) {
                          return 'Please enter company name';
                        }
                        return null;
                      },
                    )
                  else
                    DropdownButtonFormField<String>(
                      key: ValueKey('add_prod_company_${_firm}_${existingCompanies.contains(_selectedCompany) ? _selectedCompany : "none"}'),
                      initialValue: existingCompanies.contains(_selectedCompany) ? _selectedCompany : null,
                      isExpanded: true,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.business_rounded, size: 20),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                      items: existingCompanies.map((c) => DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis))).toList(),
                      onChanged: (val) {
                        setState(() {
                          _selectedCompany = val;
                          _isNewCategory = false;
                          _isNewSubcategory = false;
                          _updateCategories();
                        });
                      },
                      validator: (val) {
                        if (!_isNewCompany && (val == null || val.isEmpty)) {
                          return 'Please select a company';
                        }
                        return null;
                      },
                    ),
                  const SizedBox(height: 14),

                  // 3. Category Selection
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(
                        child: Text(
                          '3. Category',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppTheme.textSecondary),
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () {
                          setState(() {
                            _isNewCategory = !_isNewCategory;
                            _updateSubcategories();
                          });
                        },
                        child: Text(
                          _isNewCategory ? 'Choose Existing' : '+ New Category',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.primary),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (_isNewCategory || existingCategories.isEmpty)
                    TextFormField(
                      controller: _newCategoryController,
                      decoration: InputDecoration(
                        hintText: 'Enter new Category (e.g. Soap, Detergent, Ghee)',
                        prefixIcon: const Icon(Icons.category_rounded, size: 20),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                      validator: (val) {
                        if ((_isNewCategory || existingCategories.isEmpty) && (val == null || val.trim().isEmpty)) {
                          return 'Please enter category name';
                        }
                        return null;
                      },
                    )
                  else
                    DropdownButtonFormField<String>(
                      key: ValueKey('add_prod_category_${_firm}_${_selectedCompany}_${existingCategories.contains(_selectedCategory) ? _selectedCategory : "none"}'),
                      initialValue: existingCategories.contains(_selectedCategory) ? _selectedCategory : null,
                      isExpanded: true,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.category_rounded, size: 20),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                      items: existingCategories.map((c) => DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis))).toList(),
                      onChanged: (val) => setState(() {
                        _selectedCategory = val;
                        _isNewSubcategory = false;
                        _updateSubcategories();
                      }),
                      validator: (val) {
                        if (!_isNewCategory && (val == null || val.isEmpty)) {
                          return 'Please select a category';
                        }
                        return null;
                      },
                    ),
                  const SizedBox(height: 14),

                  // 4. Subcategory Selection (+ New Subcategory toggle)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(
                        child: Text(
                          '4. Subcategory',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppTheme.textSecondary),
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () {
                          setState(() => _isNewSubcategory = !_isNewSubcategory);
                        },
                        child: Text(
                          _isNewSubcategory ? 'Choose Existing' : '+ New Subcategory',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.primary),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (_isNewSubcategory || existingSubcategories.isEmpty)
                    TextFormField(
                      controller: _newSubcategoryController,
                      decoration: InputDecoration(
                        hintText: 'e.g. NSB, NSP, or General',
                        prefixIcon: const Icon(Icons.subdirectory_arrow_right_rounded, size: 20),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                    )
                  else
                    DropdownButtonFormField<String>(
                      key: ValueKey('add_prod_sub_${_firm}_${_selectedCompany}_${_selectedCategory}_${existingSubcategories.contains(_selectedSubcategory) ? _selectedSubcategory : "none"}'),
                      initialValue: existingSubcategories.contains(_selectedSubcategory) ? _selectedSubcategory : null,
                      isExpanded: true,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.subdirectory_arrow_right_rounded, size: 20),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                      items: existingSubcategories.map((s) => DropdownMenuItem(value: s, child: Text(s, overflow: TextOverflow.ellipsis))).toList(),
                      onChanged: (val) => setState(() => _selectedSubcategory = val),
                    ),
                  const SizedBox(height: 14),

                  // 5. Product Name (include MRP/pack size directly in name if desired)
                  const Text('5. Product Name', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppTheme.textSecondary)),
                  const SizedBox(height: 6),
                  TextFormField(
                    key: const ValueKey('add_prod_name_field'),
                    controller: _productNameController,
                    onChanged: (_) => setState(() => _refreshAutoImage()),
                    decoration: InputDecoration(
                      hintText: 'e.g. Santoor White 100g (MRP 40)',
                      prefixIcon: const Icon(Icons.shopping_bag_outlined, size: 20),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                    validator: (val) {
                      if (val == null || val.trim().isEmpty) {
                        return 'Please enter product name';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 14),

                  // 6. Packaging Unit & Units Per Case (CS)
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('6. Packaging Unit', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppTheme.textSecondary)),
                            const SizedBox(height: 6),
                            DropdownButtonFormField<String>(
                              key: ValueKey('add_prod_unit_$_selectedUnit'),
                              initialValue: _selectedUnit,
                              decoration: InputDecoration(
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                              ),
                              items: OrderCatalogService.availableUnits
                                  .map((u) => DropdownMenuItem(value: u, child: Text(u, style: const TextStyle(fontWeight: FontWeight.w600))))
                                  .toList(),
                              onChanged: (val) {
                                if (val != null) setState(() => _selectedUnit = val);
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Units Per Case (CS)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppTheme.textSecondary)),
                            const SizedBox(height: 6),
                            TextFormField(
                              controller: _unitsPerCaseController,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                hintText: '24',
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // 7. Auto-Generated Product Image (Type product name -> auto image; Gallery / URL optional; No Camera)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(
                        child: Text(
                          '7. Product Image (Auto-Generated)',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppTheme.textSecondary),
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () => setState(() => _showUrlField = !_showUrlField),
                        child: Text(
                          _showUrlField ? 'Hide URL' : 'Use Image URL',
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.primary),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const ValueKey('add_prod_auto_image_btn'),
                          onPressed: (_productNameController.text.trim().isEmpty || _generatingAiImage)
                              ? null
                              : () {
                                  _manualPhotoOverride = false;
                                  _refreshAutoImage(force: true);
                                },
                          icon: _generatingAiImage
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.auto_awesome_rounded, size: 17),
                          label: Text(
                            _generatingAiImage ? 'Generating...' : 'Auto Generate',
                            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                          ),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _pickFromDevice(ImageSource.gallery),
                          icon: const Icon(Icons.photo_library_outlined, size: 17),
                          label: const Text('Gallery', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_showUrlField) ...[
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _photoUrlController,
                      decoration: InputDecoration(
                        hintText: 'https://... image link or direct photo URL',
                        prefixIcon: const Icon(Icons.link_rounded, size: 18),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                      onChanged: (_) => setState(() => _manualPhotoOverride = true),
                    ),
                  ],
                  if (_aiImageStatusNote != null) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Icon(
                          _aiMissingKey ? Icons.key_outlined : Icons.auto_awesome,
                          size: 13.5,
                          color: _aiMissingKey
                              ? const Color(0xFFD97706)
                              : const Color(0xFF0F766E),
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            _aiImageStatusNote!,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: _aiMissingKey
                                  ? const Color(0xFF92400E)
                                  : const Color(0xFF0F766E),
                            ),
                          ),
                        ),
                        if (_aiMissingKey)
                          TextButton(
                            key: const ValueKey('add_prod_set_gemini_key_btn'),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                            ),
                            onPressed: _showQuickGeminiKeyDialog,
                            child: const Text(
                              'Set Gemini Key',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
                            ),
                          ),
                      ],
                    ),
                  ],
                  if (previewBytes != null || _photoUrlController.text.trim().isNotEmpty || _generatingAiImage) ...[
                    const SizedBox(height: 8),
                    Container(
                      height: 104,
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.grey.shade300),
                      ),
                      child: Stack(
                        children: [
                          if (previewBytes != null)
                            Positioned.fill(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(7),
                                child: CustomPaint(
                                  painter: _TransparencyCheckerPainter(),
                                ),
                              ),
                            ),
                          Center(
                            child: _generatingAiImage
                                ? const Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      SizedBox(
                                        width: 24,
                                        height: 24,
                                        child: CircularProgressIndicator(strokeWidth: 2.5),
                                      ),
                                      SizedBox(height: 6),
                                      Text(
                                        'Generating AI Cutout (No BG)...',
                                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                                      ),
                                    ],
                                  )
                                : ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: SizedBox(
                                      width: 96,
                                      height: 96,
                                      child: CatalogProductImage(
                                        photoBase64: _photoBase64,
                                        photoUrl: _photoUrlController.text.trim(),
                                        fit: BoxFit.contain,
                                        iconSize: 32,
                                        cacheWidth: 260,
                                      ),
                                    ),
                                  ),
                          ),
                          if (!_generatingAiImage)
                            Positioned(
                              top: 4,
                              left: 6,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0F766E).withValues(alpha: 0.92),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  _photoBase64 != null && _photoBase64!.isNotEmpty
                                      ? (_manualPhotoOverride ? 'Gallery / No-BG Cutout' : 'AI Cutout (No BG)')
                                      : (_photoUrlController.text.startsWith('asset:')
                                          ? 'Matched Catalog'
                                          : (_photoUrlController.text.startsWith('auto:')
                                              ? 'Auto-Generated'
                                              : 'Custom Photo')),
                                  style: const TextStyle(fontSize: 9.5, color: Colors.white, fontWeight: FontWeight.w700),
                                ),
                              ),
                            ),
                          if (!_generatingAiImage && previewBytes != null)
                            Positioned(
                              bottom: 4,
                              left: 6,
                              child: InkWell(
                                key: const ValueKey('add_prod_strip_bg_btn'),
                                onTap: () {
                                  final cutout = ImageCompressHelper.removeBackgroundToTransparentPng(previewBytes);
                                  setState(() {
                                    _photoBase64 = ImageCompressHelper.compressProductPhotoBase64(cutout);
                                    _aiImageStatusNote = 'Background removed cleanly into transparent PNG!';
                                  });
                                },
                                borderRadius: BorderRadius.circular(5),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.7),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: const Text(
                                    'Remove BG',
                                    style: TextStyle(fontSize: 9.5, color: Colors.white, fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ),
                            ),
                          Positioned(
                            top: 4,
                            right: 4,
                            child: InkWell(
                              onTap: () {
                                setState(() {
                                  _manualPhotoOverride = true;
                                  _photoBase64 = null;
                                  _photoUrlController.clear();
                                });
                              },
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                padding: const EdgeInsets.all(4),
                                decoration: const BoxDecoration(
                                  color: Colors.black54,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(Icons.close, size: 14, color: Colors.white),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_showSchemeAndStock) ...[
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            '8. Rates, GST %, Scheme & Stock (ERP)',
                            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppTheme.textSecondary),
                          ),
                        ),
                        if (_isEditing)
                          OutlinedButton.icon(
                            key: const ValueKey('add_prod_manage_batches_btn'),
                            onPressed: () async {
                              final updated = await ProductBatchManagerDialog.show(
                                context,
                                product: widget.existingProduct!.copyWith(
                                  batches: _batches,
                                ),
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
                                });
                              }
                            },
                            icon: const Icon(Icons.layers_outlined, size: 14),
                            label: Text(
                              'Batches (${_batches.length})',
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
                            ),
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            key: const ValueKey('add_prod_pur_rate'),
                            controller: _purchaseRateController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(
                              labelText: 'Purchase Rate ₹',
                              isDense: true,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextFormField(
                            key: const ValueKey('add_prod_sale_rate'),
                            controller: _saleRateController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(
                              labelText: 'Sale Rate ₹',
                              isDense: true,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            key: const ValueKey('add_prod_mrp'),
                            controller: _mrpController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(
                              labelText: 'MRP ₹',
                              isDense: true,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: DropdownButtonFormField<double>(
                            key: ValueKey('add_prod_gst_$_gstPercent'),
                            initialValue: [0.0, 5.0, 12.0, 18.0, 28.0].contains(_gstPercent)
                                ? _gstPercent
                                : 0.0,
                            isDense: true,
                            decoration: InputDecoration(
                              labelText: 'GST %',
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                            ),
                            items: const [0.0, 5.0, 12.0, 18.0, 28.0]
                                .map((g) => DropdownMenuItem(value: g, child: Text('${g.toInt()}%')))
                                .toList(),
                            onChanged: (g) => setState(() => _gstPercent = g ?? 0.0),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _hsnController,
                      decoration: InputDecoration(
                        labelText: 'HSN / SAC Code (Optional)',
                        hintText: 'e.g. 18063200 / 33059011',
                        prefixIcon: const Icon(Icons.qr_code_2_outlined, size: 18),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _schemeController,
                      decoration: InputDecoration(
                        labelText: 'Active Scheme / Offer',
                        hintText: 'e.g. 10+1 Free, 2% Cash Disc, Rs.5 Off',
                        prefixIcon: const Icon(Icons.local_offer_outlined, size: 18),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _marginController,
                      decoration: InputDecoration(
                        labelText: 'Margin',
                        hintText: 'e.g. 12%, 15%, ₹20/CS',
                        prefixIcon: const Icon(Icons.percent_rounded, size: 18),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _stockController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: 'Stock Quantity ($_selectedUnit)',
                        hintText: '0 (or import via Tally Stock)',
                        prefixIcon: const Icon(Icons.inventory_2_outlined, size: 18),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                    ),
                  ],
                      ],
                    ),
                  ),
                ),
                const Divider(height: 1),
                const SizedBox(height: 14),

                // Action Buttons
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: ElevatedButton.icon(
                        onPressed: _isSaving ? null : _onSave,
                        icon: _isSaving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.check_circle_rounded, color: Colors.white, size: 20),
                        label: Text(
                          _isSaving
                              ? 'Saving...'
                              : (_isEditing ? 'Update Product' : 'Save Product'),
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.primary,
                          disabledBackgroundColor: AppTheme.primary.withValues(alpha: 0.7),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TransparencyCheckerPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    const double cell = 10;
    final light = Paint()..color = const Color(0xFFFFFFFF);
    final dark = Paint()..color = const Color(0xFFF1F5F9);
    for (double y = 0; y < size.height; y += cell) {
      for (double x = 0; x < size.width; x += cell) {
        final odd = ((x ~/ cell) + (y ~/ cell)).isOdd;
        canvas.drawRect(
          Rect.fromLTWH(x, y, cell, cell),
          odd ? dark : light,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
