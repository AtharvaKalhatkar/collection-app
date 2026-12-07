import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/bill_ocr_service.dart';
import '../services/order_catalog_service.dart';
import '../services/purchase_bill_ai_service.dart';
import '../services/sales_invoice_pdf_service.dart';
import '../services/tally_integration_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/theme.dart';
import 'add_product_dialog.dart';
import 'tally_voucher_widgets.dart';

typedef AiLoadIntoManualCallback = void Function({
  required String firm,
  required String billNumber,
  DateTime? invoiceDate,
  required String supplierName,
  required String supplierGstin,
  required String purchaseLedger,
  required List<ErpBillLineItem> items,
  required Map<String, double> saleRateOverrides,
  required Map<String, double> mrpOverrides,
});

class _AiReviewRow {
  final AiExtractedPurchaseItem source;
  final AiPurchaseMatchStatus originalStatus;
  bool included;
  bool userConfirmed;
  CatalogProduct? resolvedProduct;
  ProductPackVariant? resolvedVariant;

  final TextEditingController csCtrl;
  final TextEditingController utCtrl;
  final TextEditingController pRateCtrl;
  final TextEditingController discCtrl;
  final TextEditingController mrpCtrl;
  final TextEditingController saleRateCtrl;
  double gstPercent;

  _AiReviewRow({
    required this.source,
    required this.originalStatus,
    this.included = true,
    required this.userConfirmed,
    this.resolvedProduct,
    this.resolvedVariant,
    required int cases,
    required int units,
    required double purchaseRate,
    double discountPercent = 0.0,
    required double mrp,
    required double saleRate,
    required this.gstPercent,
  })  : csCtrl = TextEditingController(text: '$cases'),
        utCtrl = TextEditingController(text: '$units'),
        pRateCtrl = TextEditingController(
          text: purchaseRate > 0 ? purchaseRate.toStringAsFixed(2) : '',
        ),
        discCtrl = TextEditingController(
          text: discountPercent > 0
              ? (discountPercent == discountPercent.roundToDouble()
                  ? discountPercent.toStringAsFixed(0)
                  : discountPercent.toStringAsFixed(2))
              : '0',
        ),
        mrpCtrl = TextEditingController(
          text: mrp > 0 ? mrp.toStringAsFixed(2) : '',
        ),
        saleRateCtrl = TextEditingController(
          text: saleRate > 0 ? saleRate.toStringAsFixed(2) : '',
        );

  void dispose() {
    csCtrl.dispose();
    utCtrl.dispose();
    pRateCtrl.dispose();
    discCtrl.dispose();
    mrpCtrl.dispose();
    saleRateCtrl.dispose();
  }

  int get unitsPerCase =>
      (resolvedVariant?.unitsPerCase ?? resolvedProduct?.unitsPerCase ?? 24) > 0
          ? (resolvedVariant?.unitsPerCase ??
              resolvedProduct?.unitsPerCase ??
              24)
          : 24;

  int get cases => int.tryParse(csCtrl.text.trim()) ?? 0;
  int get looseUnits => int.tryParse(utCtrl.text.trim()) ?? 0;
  int get totalUnits => (cases * unitsPerCase) + looseUnits;
  double get grossRate => double.tryParse(pRateCtrl.text.trim()) ?? 0.0;
  double get discountPercent =>
      (double.tryParse(discCtrl.text.trim()) ?? 0.0).clamp(0.0, 100.0);
  double get purchaseRate =>
      discountPercent > 0 ? grossRate * (1.0 - (discountPercent / 100.0)) : grossRate;
  double get grossAmount => totalUnits * grossRate;
  double get discountAmount => grossAmount * (discountPercent / 100.0);
  double get taxableAmount => grossAmount - discountAmount;
  double get gstAmount => taxableAmount * (gstPercent / 100.0);
  double get lineTotal => taxableAmount + gstAmount;

  bool get needsUserAction =>
      included &&
      (resolvedProduct == null ||
          (originalStatus != AiPurchaseMatchStatus.matched && !userConfirmed));

  String get displayResolvedName {
    if (resolvedProduct == null) return 'Not Mapped Yet';
    final label = resolvedVariant?.label.trim() ?? '';
    return label.isNotEmpty
        ? '${resolvedProduct!.name} ($label)'
        : resolvedProduct!.name;
  }

  void applyCatalogSelection(
    CatalogProduct prod,
    ProductPackVariant? variant,
  ) {
    final effective = variant != null ? prod.resolveVariant(variant) : prod;
    resolvedProduct = prod;
    resolvedVariant = variant;
    userConfirmed = true;
    final upc = effective.unitsPerCase > 0 ? effective.unitsPerCase : 24;
    // Re-split total units cleanly by matched SKU's actual unitsPerCase
    final currentTotal = source.totalUnits > 0 ? source.totalUnits : totalUnits;
    if (currentTotal >= upc && upc > 1 && source.cases == 0) {
      csCtrl.text = '${currentTotal ~/ upc}';
      utCtrl.text = '${currentTotal % upc}';
    }
    if ((double.tryParse(mrpCtrl.text.trim()) ?? 0) <= 0 &&
        effective.mrp > 0) {
      mrpCtrl.text = effective.mrp.toStringAsFixed(2);
    }
    if ((double.tryParse(saleRateCtrl.text.trim()) ?? 0) <= 0 &&
        effective.rate > 0) {
      saleRateCtrl.text = effective.rate.toStringAsFixed(2);
    }
    if (gstPercent <= 0 && effective.gstPercent > 0) {
      gstPercent = effective.gstPercent;
    }
  }

  ErpBillLineItem? toLineItem() {
    final prod = resolvedProduct;
    if (prod == null || totalUnits <= 0) return null;
    final effective =
        resolvedVariant != null ? prod.resolveVariant(resolvedVariant) : prod;
    return ErpBillLineItem(
      productId: prod.id,
      productName: prod.name,
      variantLabel: resolvedVariant?.label,
      company: prod.company,
      category: prod.category,
      subcategory: prod.subcategory,
      packing: resolvedVariant?.label ?? prod.packing,
      unit: effective.defaultUnit,
      unitsPerCase: effective.unitsPerCase,
      cases: cases,
      units: looseUnits,
      mrp: double.tryParse(mrpCtrl.text.trim()) ?? effective.mrp,
      rate: grossRate,
      discountPercent: discountPercent,
      gstPercent: gstPercent,
    );
  }
}

/// Interactive AI Purchase Bill Scanner & Review Panel (`Upload Photo / PDF` ->
/// Auto-match high-confidence items -> Flag confusing/ambiguous SKUs for user action ->
/// Final verify & Process into F9 Purchase Bill).
class ErpPurchaseAiScanPanel extends StatefulWidget {
  final String defaultFirm;
  final AiLoadIntoManualCallback onLoadIntoManual;
  final VoidCallback onSavedToRegister;

  @visibleForTesting
  static Future<({Uint8List bytes, String fileName, String mimeType})?>
      Function()? testFilePickerOverride;

  const ErpPurchaseAiScanPanel({
    super.key,
    required this.defaultFirm,
    required this.onLoadIntoManual,
    required this.onSavedToRegister,
  });

  @override
  State<ErpPurchaseAiScanPanel> createState() =>
      _ErpPurchaseAiScanPanelState();
}

class _ErpPurchaseAiScanPanelState extends State<ErpPurchaseAiScanPanel> {
  late String _firm;
  final TextEditingController _billNoCtrl = TextEditingController();
  final TextEditingController _dateCtrl = TextEditingController();
  final FocusNode _dateFocus = FocusNode();
  DateTime? _invoiceDate; // Populated only if extracted cleanly from uploaded bill

  final TextEditingController _supplierCtrl = TextEditingController();
  final FocusNode _supplierFocus = FocusNode();
  final TextEditingController _gstinCtrl = TextEditingController();
  final TextEditingController _formatHintCtrl = TextEditingController();
  AiCompanyBillFormat _selectedFormat = AiCompanyBillFormat.autoDetect;
  String _purchaseLedger = TallyLedgerCatalog.autoLedger;

  bool _scanning = false;
  bool _saving = false;
  bool _missingApiKey = false;
  String? _statusMessage;
  String? _detectedFormatBanner;
  String? _errorMessage;
  String? _pickedFileName;
  Uint8List? _previewImageBytes;
  String _pickedMimeType = 'image/jpeg';
  double _printedGrandTotal = 0.0;
  final List<_AiReviewRow> _rows = [];

  @override
  void initState() {
    super.initState();
    _firm = widget.defaultFirm;
  }

  @override
  void dispose() {
    _billNoCtrl.dispose();
    _dateCtrl.dispose();
    _dateFocus.dispose();
    _supplierCtrl.dispose();
    _supplierFocus.dispose();
    _gstinCtrl.dispose();
    _formatHintCtrl.dispose();
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  void _clearScannedDraft() {
    for (final r in _rows) {
      r.dispose();
    }
    _rows.clear();
    _billNoCtrl.clear();
    _dateCtrl.clear();
    _invoiceDate = null;
    _supplierCtrl.clear();
    _gstinCtrl.clear();
    _pickedFileName = null;
    _previewImageBytes = null;
    _printedGrandTotal = 0.0;
    _statusMessage = null;
    _detectedFormatBanner = null;
    _errorMessage = null;
    setState(() {});
  }

  Future<void> _showGeminiKeyDialog() async {
    final existing = await BillOcrService.getApiKey() ?? '';
    final ctrl = TextEditingController(text: existing);
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('Gemini AI Key (Purchase Bill Scanner)'),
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
      setState(() => _missingApiKey = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Gemini AI Key saved cleanly.')),
      );
    }
  }

  Future<void> _pickAndScanBill() async {
    if (_scanning) return;
    late final Uint8List scanBytes;
    late final String fileName;
    late final String mimeType;

    if (ErpPurchaseAiScanPanel.testFilePickerOverride != null) {
      final picked = await ErpPurchaseAiScanPanel.testFilePickerOverride!.call();
      if (picked == null) return;
      scanBytes = picked.bytes;
      fileName = picked.fileName;
      mimeType = picked.mimeType;
    } else {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp', 'pdf'],
      );
      if (files.isEmpty) return;
      final file = files.first;
      final rawBytes = await file.xFile.readAsBytes();
      if (rawBytes.isEmpty) return;
      scanBytes = rawBytes;
      fileName = file.name;
      mimeType = PurchaseBillAiService.mimeTypeForExtension(
        file.extension ?? 'jpg',
      );
    }

    if (!mounted) return;
    setState(() {
      _scanning = true;
      _missingApiKey = false;
      _errorMessage = null;
      _statusMessage = 'AI scanning $fileName...';
      _pickedFileName = fileName;
      _pickedMimeType = mimeType;
      _previewImageBytes = mimeType.startsWith('image/') ? scanBytes : null;
    });

    final aiResult = await PurchaseBillAiService.extractAndMatchPurchaseBill(
      bytes: scanBytes,
      fileName: fileName,
      mimeType: mimeType,
      preferredFirm: _firm,
      formatProfile: _selectedFormat,
      customFormatHint: _formatHintCtrl.text.trim(),
    );

    if (!mounted) return;
    final knownSuppliers =
        context.read<CollectionProvider>().allKnownPurchaseParties;

    if (!aiResult.success) {
      setState(() {
        _scanning = false;
        _missingApiKey = aiResult.missingApiKey;
        _errorMessage = aiResult.errorMessage ?? 'Could not scan bill.';
        _statusMessage = null;
      });
      return;
    }

    for (final r in _rows) {
      r.dispose();
    }
    _rows.clear();

    final matchedSupplier = PurchaseBillAiService.matchSupplierParty(
      supplierName: aiResult.supplierName,
      supplierGstin: aiResult.supplierGstin,
      knownSuppliers: knownSuppliers,
    );

    _firm = aiResult.firmHint ?? _firm;
    _billNoCtrl.text = aiResult.billNumber ??
        'PUR-${DateFormat('yyMMdd-HHmm').format(DateTime.now())}';
    _invoiceDate = aiResult.billDate;
    _dateCtrl.text = aiResult.billDate != null
        ? TallyIntegrationService.formatDisplayDate(aiResult.billDate!)
        : '';
    _supplierCtrl.text =
        matchedSupplier?.name ?? (aiResult.supplierName ?? '');
    _gstinCtrl.text =
        aiResult.supplierGstin ?? (matchedSupplier?.gstin ?? '');
    _printedGrandTotal = aiResult.printedGrandTotal;

    for (final item in aiResult.items) {
      final isClear = item.status == AiPurchaseMatchStatus.matched &&
          item.bestMatch != null;
      final matchedProd = isClear ? item.bestMatch!.product : null;
      final matchedVar = isClear ? item.bestMatch!.variant : null;
      final effective = matchedProd != null
          ? (matchedVar != null
              ? matchedProd.resolveVariant(matchedVar)
              : matchedProd)
          : null;

      _rows.add(
        _AiReviewRow(
          source: item,
          originalStatus: item.status,
          included: true,
          userConfirmed: isClear,
          resolvedProduct: matchedProd,
          resolvedVariant: matchedVar,
          cases: item.cases,
          units: item.looseUnits,
          purchaseRate: item.grossUnitRate > 0
              ? item.grossUnitRate
              : item.purchaseRate,
          discountPercent: item.discountPercent,
          mrp: item.mrp > 0 ? item.mrp : (effective?.mrp ?? 0.0),
          saleRate: item.suggestedSaleRate > 0
              ? item.suggestedSaleRate
              : (effective?.rate ?? 0.0),
          gstPercent:
              item.gstPercent > 0 ? item.gstPercent : (effective?.gstPercent ?? 0.0),
        ),
      );
    }

    final bannerParts = <String>[
      if (aiResult.detectedFormat.trim().isNotEmpty)
        'Format: ${aiResult.detectedFormat.trim()}',
      if (aiResult.extractionNotes.trim().isNotEmpty)
        aiResult.extractionNotes.trim(),
    ];

    setState(() {
      _scanning = false;
      _detectedFormatBanner =
          bannerParts.isEmpty ? null : bannerParts.join(' • ');
      _statusMessage =
          'AI read ${_rows.length} items: ${aiResult.matchedCount} Auto-Matched • ${aiResult.confusingCount + aiResult.unmatchedCount} Need Your Action';
    });
  }

  Future<void> _pickCatalogSkuForRow(_AiReviewRow row) async {
    final candidates = TallyStockItemOption.buildOptions(preferredFirm: _firm);
    final searchCtrl = TextEditingController(text: row.source.rawName);
    String query = row.source.rawName;
    final picked = await showDialog<TallyStockItemOption>(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (stCtx, setDlg) {
          final q = query.trim().toLowerCase();
          final words =
              q.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
          final matches = q.isEmpty
              ? candidates.take(40).toList()
              : candidates
                  .where((o) => words.every((w) => o.searchIndex.contains(w)))
                  .take(40)
                  .toList();
          final fallback = matches.isNotEmpty
              ? matches
              : (row.source.candidates
                  .map(
                    (c) => TallyStockItemOption(
                      product: c.product,
                      variant: c.variant,
                    ),
                  )
                  .toList());

          return AlertDialog(
            title: Text(
              'Map Bill Item: "${row.source.rawName}"',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
            content: SizedBox(
              width: 480,
              height: 400,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    autofocus: true,
                    controller: searchCtrl,
                    decoration: const InputDecoration(
                      isDense: true,
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Search catalog SKU, brand, pack...',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (v) => setDlg(() => query = v),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: fallback.isEmpty
                        ? Center(
                            child: TextButton.icon(
                              onPressed: () => Navigator.pop(dlgCtx),
                              icon: const Icon(Icons.close),
                              label: const Text(
                                'No exact SKU — close and tap + New SKU',
                              ),
                            ),
                          )
                        : ListView.separated(
                            itemCount: fallback.length,
                            separatorBuilder: (_, _) =>
                                const Divider(height: 1),
                            itemBuilder: (_, idx) {
                              final opt = fallback[idx];
                              return ListTile(
                                dense: true,
                                title: Text(
                                  opt.displayName,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                subtitle: Text(
                                  '${opt.product.company} • Pur ₹${opt.purchaseRate.toStringAsFixed(2)} • Sale ₹${opt.saleRate.toStringAsFixed(2)} • Stk ${opt.liveStock.toInt()}',
                                  style: const TextStyle(fontSize: 11),
                                ),
                                onTap: () => Navigator.pop(dlgCtx, opt),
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
          );
        },
      ),
    );
    searchCtrl.dispose();
    if (picked != null && mounted) {
      setState(() {
        row.applyCatalogSelection(picked.product, picked.variant);
      });
    }
  }

  Future<void> _createNewSkuForRow(_AiReviewRow row) async {
    final created = await showDialog<CatalogProduct>(
      context: context,
      builder: (_) => AddProductDialog(
        initialFirm: _firm,
        enableSchemeAndStock: true,
      ),
    );
    if (created != null && mounted) {
      setState(() {
        row.applyCatalogSelection(created, null);
      });
    }
  }

  bool _validateBeforeProceeding() {
    final parsed = TallyDateParser.parse(_dateCtrl.text);
    if (parsed != null) _invoiceDate = parsed;
    if (_invoiceDate == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Enter Purchase Invoice Date first (e.g. 06-12-2026) before proceeding.',
          ),
        ),
      );
      _dateFocus.requestFocus();
      return false;
    }

    final unresolved = _rows.where((r) => r.needsUserAction).toList();
    if (unresolved.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFB45309),
          content: Text(
            'Please resolve or uncheck ${unresolved.length} confusing item(s) before proceeding.',
          ),
        ),
      );
      return false;
    }

    final included = _rows.where((r) => r.included).toList();
    if (included.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Include at least 1 item to process Purchase Bill.'),
        ),
      );
      return false;
    }
    return true;
  }

  void _loadIntoManualVoucher() {
    if (!_validateBeforeProceeding()) return;
    final items = <ErpBillLineItem>[];
    final saleOverrides = <String, double>{};
    final mrpOverrides = <String, double>{};
    for (final r in _rows.where((r) => r.included)) {
      final line = r.toLineItem();
      if (line == null) continue;
      items.add(line);
      final sr = double.tryParse(r.saleRateCtrl.text.trim()) ?? 0.0;
      final mv = double.tryParse(r.mrpCtrl.text.trim()) ?? 0.0;
      if (sr > 0) saleOverrides[line.itemKey] = sr;
      if (mv > 0) mrpOverrides[line.itemKey] = mv;
    }
    widget.onLoadIntoManual(
      firm: _firm,
      billNumber: _billNoCtrl.text.trim(),
      invoiceDate: _invoiceDate,
      supplierName: _supplierCtrl.text.trim(),
      supplierGstin: _gstinCtrl.text.trim(),
      purchaseLedger: _purchaseLedger,
      items: items,
      saleRateOverrides: saleOverrides,
      mrpOverrides: mrpOverrides,
    );
  }

  Future<void> _processAndSaveAiBill() async {
    if (_saving || !_validateBeforeProceeding()) return;
    final included = _rows.where((r) => r.included).toList();
    final items = <ErpBillLineItem>[];
    final saleOverrides = <String, double>{};
    final mrpOverrides = <String, double>{};
    for (final r in included) {
      final line = r.toLineItem();
      if (line == null) continue;
      items.add(line);
      final sr = double.tryParse(r.saleRateCtrl.text.trim()) ?? 0.0;
      final mv = double.tryParse(r.mrpCtrl.text.trim()) ?? 0.0;
      if (sr > 0) saleOverrides[line.itemKey] = sr;
      if (mv > 0) mrpOverrides[line.itemKey] = mv;
    }
    if (items.isEmpty) return;

    final subtotal = items.fold<double>(0.0, (s, i) => s + i.taxableAmount);
    final gst = items.fold<double>(0.0, (s, i) => s + i.gstAmount);
    final grand = (subtotal + gst).roundToDouble();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('Confirm & Save AI Purchase Bill?'),
        content: Text(
          'Supplier: ${_supplierCtrl.text.trim().isEmpty ? "Supplier Purchase" : _supplierCtrl.text.trim()}\n'
          'Invoice #${_billNoCtrl.text.trim()} • Date: ${TallyIntegrationService.formatDisplayDate(_invoiceDate!)}\n'
          '${items.length} verified item(s) • Total ${CurrencyFormatter.format(grand)}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx, false),
            child: const Text('Back to Review'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0F766E),
            ),
            autofocus: true,
            onPressed: () => Navigator.pop(dlgCtx, true),
            child: const Text('Yes, Post Stock & Save'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _saving = true);
    try {
      final provider = context.read<CollectionProvider>();
      final auth = context.read<AuthProvider>();
      final saved = await provider.savePurchaseBill(
        PurchaseBillModel(
          id: 'pb_ai_${const Uuid().v4()}',
          billNumber: _billNoCtrl.text.trim().isEmpty
              ? 'PUR-${DateFormat('yyMMdd-HHmm').format(DateTime.now())}'
              : _billNoCtrl.text.trim(),
          firm: _firm,
          supplierName: _supplierCtrl.text.trim().isEmpty
              ? 'Supplier Purchase'
              : _supplierCtrl.text.trim(),
          supplierGst: _gstinCtrl.text.trim().toUpperCase(),
          purchaseDate: _invoiceDate!,
          items: items,
          subtotal: double.parse(subtotal.toStringAsFixed(2)),
          totalGst: double.parse(gst.toStringAsFixed(2)),
          grandTotal: grand,
          notes: 'Scanned via AI Bill Scan (${_pickedFileName ?? "bill"})',
          createdBy: auth.currentUser?.plainName ?? 'Office Staff',
          stockPosted: true,
        ),
        saleRateOverridesByItemKey: saleOverrides,
        mrpOverridesByItemKey: mrpOverrides,
      );

      if (!mounted) return;
      _clearScannedDraft();
      final shouldPrint = await TallyPostSavePrintDialog.show(
        context,
        title: 'Print Purchase Voucher?',
        message:
            'AI Purchase #${saved.billNumber} saved (${CurrencyFormatter.format(saved.grandTotal)}).\nDo you want to print the voucher?',
      );
      if (shouldPrint && mounted) {
        await SalesInvoicePdfService.printPurchaseVoucher(context, saved);
      }
      if (mounted) {
        widget.onSavedToRegister();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.success,
            content: Text(
              'AI Purchase #${saved.billNumber} posted to stock & ledger!',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final knownSuppliers =
        context.watch<CollectionProvider>().allKnownPurchaseParties;
    final actionRows = _rows.where((r) => r.needsUserAction).toList();
    final readyRows = _rows.where((r) => !r.needsUserAction).toList();
    final includedRows = _rows.where((r) => r.included).toList();

    final reviewSubtotal =
        includedRows.fold<double>(0.0, (s, r) => s + r.taxableAmount);
    final reviewGst =
        includedRows.fold<double>(0.0, (s, r) => s + r.gstAmount);
    final reviewGrand = reviewSubtotal + reviewGst;
    final totalDiff = _printedGrandTotal > 0
        ? (reviewGrand - _printedGrandTotal).abs()
        : 0.0;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFCBD5E1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top Upload & AI Control Strip
          Container(
            padding: const EdgeInsets.all(12),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(11)),
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  key: const ValueKey('purchase_ai_upload_btn'),
                  onPressed: _scanning ? null : _pickAndScanBill,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF1E3A8A),
                  ),
                  icon: _scanning
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.auto_awesome_rounded, size: 17),
                  label: Text(
                    _scanning
                        ? 'Scanning Bill with AI...'
                        : (_rows.isEmpty
                            ? 'Upload Purchase Bill (Photo / PDF)'
                            : 'Scan Another Bill'),
                  ),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('purchase_ai_key_btn'),
                  onPressed: _showGeminiKeyDialog,
                  icon: const Icon(Icons.vpn_key_outlined, size: 15),
                  label: const Text('AI Key'),
                ),
                SizedBox(
                  width: 235,
                  child: DropdownButtonFormField<AiCompanyBillFormat>(
                    key: ValueKey('ai_pur_format_${_selectedFormat.name}'),
                    initialValue: _selectedFormat,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Company Bill Format',
                      isDense: true,
                      filled: true,
                      fillColor: Colors.white,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      border: OutlineInputBorder(),
                    ),
                    items: AiCompanyBillFormat.values
                        .map(
                          (f) => DropdownMenuItem(
                            value: f,
                            child: Text(
                              f.label,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (f) {
                      if (f == null) return;
                      setState(() {
                        _selectedFormat = f;
                        if (_rows.isEmpty && f.firmHint != null) {
                          _firm = f.firmHint!;
                        }
                      });
                    },
                  ),
                ),
                SizedBox(
                  width: 215,
                  child: TextField(
                    key: const ValueKey('ai_pur_format_hint'),
                    controller: _formatHintCtrl,
                    style: const TextStyle(fontSize: 11.5),
                    decoration: const InputDecoration(
                      labelText: 'Format Hint (Optional)',
                      hintText: 'e.g. Rate per Case, +Free col',
                      isDense: true,
                      filled: true,
                      fillColor: Colors.white,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                if (_pickedFileName != null)
                  Chip(
                    avatar: Icon(
                      _pickedMimeType.contains('pdf')
                          ? Icons.picture_as_pdf_outlined
                          : Icons.image_outlined,
                      size: 16,
                    ),
                    label: Text(
                      _pickedFileName!,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                if (_rows.isNotEmpty) ...[
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0xFFDCFCE7),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      'Matched: ${readyRows.where((r) => r.included && r.resolvedProduct != null).length}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF15803D),
                      ),
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: actionRows.isEmpty
                          ? const Color(0xFFE0F2FE)
                          : const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      actionRows.isEmpty
                          ? 'All Items Verified'
                          : 'Confusing / Action Needed: ${actionRows.length}',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: actionRows.isEmpty
                            ? const Color(0xFF0369A1)
                            : const Color(0xFFB45309),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          if (_missingApiKey || _errorMessage != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              color: const Color(0xFFFEF2F2),
              child: Row(
                children: [
                  const Icon(
                    Icons.warning_amber_rounded,
                    color: Color(0xFFB91C1C),
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _errorMessage ??
                          'Configure your Gemini API Key to enable AI Bill Scan.',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF991B1B),
                      ),
                    ),
                  ),
                  if (_missingApiKey)
                    TextButton(
                      onPressed: _showGeminiKeyDialog,
                      child: const Text('Configure Key'),
                    ),
                ],
              ),
            ),

          if (_statusMessage != null && _errorMessage == null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              color: const Color(0xFFEFF6FF),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _statusMessage!,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF1E3A8A),
                    ),
                  ),
                  if (_detectedFormatBanner != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      _detectedFormatBanner!,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF0369A1),
                      ),
                    ),
                  ],
                ],
              ),
            ),

          Expanded(
            child: _rows.isEmpty
                ? Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: const BoxDecoration(
                              color: Color(0xFFEEF2FF),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.document_scanner_outlined,
                              size: 42,
                              color: Color(0xFF1E3A8A),
                            ),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'AI Smart Purchase Entry (Photo & PDF)',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '1. Upload supplier bill photo or tax invoice PDF.\n'
                            '2. Clear catalog SKUs auto-fill rates, GST & quantities.\n'
                            '3. Confusing items stay highlighted for your one-tap choice.\n'
                            '4. Check all details once, then proceed to save & post stock.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.5,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Editable Scanned Header Strip
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFCBD5E1)),
                          ),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (_previewImageBytes != null)
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: Image.memory(
                                    _previewImageBytes!,
                                    width: 48,
                                    height: 48,
                                    fit: BoxFit.cover,
                                  ),
                                ),
                              SizedBox(
                                width: 155,
                                child: DropdownButtonFormField<String>(
                                  initialValue: _firm,
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                    labelText: 'Billing Firm',
                                    isDense: true,
                                    filled: true,
                                    fillColor: Colors.white,
                                    border: OutlineInputBorder(),
                                  ),
                                  items: const [
                                    DropdownMenuItem(
                                      value: 'Purva Enterprises',
                                      child: Text(
                                        'Purva Enterprises',
                                        style: TextStyle(fontSize: 12),
                                      ),
                                    ),
                                    DropdownMenuItem(
                                      value: 'Manas Sales',
                                      child: Text(
                                        'Manas Sales',
                                        style: TextStyle(fontSize: 12),
                                      ),
                                    ),
                                  ],
                                  onChanged: (v) => setState(
                                    () => _firm = v ?? OrderCatalogService.purva,
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 140,
                                child: TextField(
                                  key: const ValueKey('ai_pur_bill_no'),
                                  controller: _billNoCtrl,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  decoration: const InputDecoration(
                                    labelText: 'Invoice No',
                                    isDense: true,
                                    filled: true,
                                    fillColor: Colors.white,
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 148,
                                child: TallyKeyboardDateField(
                                  fieldKey: const ValueKey('ai_pur_date_field'),
                                  controller: _dateCtrl,
                                  focusNode: _dateFocus,
                                  labelText: 'Invoice Date *',
                                  hintText: 'DD-MM-YYYY',
                                  allowEmpty: false,
                                  pickerInitialDate:
                                      _invoiceDate ?? DateTime.now(),
                                  onDateChanged: (d) =>
                                      setState(() => _invoiceDate = d),
                                  onSubmittedFocus: () =>
                                      _supplierFocus.requestFocus(),
                                ),
                              ),
                              SizedBox(
                                width: 215,
                                child: TallyAutoDropdownAutocomplete<
                                    PurchasePartyModel>(
                                  controller: _supplierCtrl,
                                  focusNode: _supplierFocus,
                                  labelText: 'Supplier Party',
                                  displayStringForOption: (p) => p.name,
                                  optionsBuilder: (q) {
                                    final query = q.trim().toLowerCase();
                                    if (query.isEmpty) {
                                      return knownSuppliers.take(25).toList();
                                    }
                                    return knownSuppliers
                                        .where(
                                          (p) => p.name
                                              .toLowerCase()
                                              .contains(query),
                                        )
                                        .take(25)
                                        .toList();
                                  },
                                  onSelected: (p) {
                                    _supplierCtrl.text = p.name;
                                    if (p.gstin.isNotEmpty) {
                                      _gstinCtrl.text = p.gstin;
                                    }
                                    setState(() {});
                                  },
                                  itemBuilder: (_, p, _) => Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    child: Text(
                                      p.name,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 150,
                                child: TextField(
                                  controller: _gstinCtrl,
                                  style: const TextStyle(fontSize: 12),
                                  decoration: const InputDecoration(
                                    labelText: 'Supplier GSTIN',
                                    isDense: true,
                                    filled: true,
                                    fillColor: Colors.white,
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 165,
                                child: DropdownButtonFormField<String>(
                                  initialValue: _purchaseLedger,
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                    labelText: 'Purchase Ledger',
                                    isDense: true,
                                    filled: true,
                                    fillColor: Colors.white,
                                    border: OutlineInputBorder(),
                                  ),
                                  items: TallyLedgerCatalog.purchaseLedgers
                                      .map(
                                        (l) => DropdownMenuItem(
                                          value: l,
                                          child: Text(
                                            l,
                                            style: const TextStyle(fontSize: 11.5),
                                          ),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: (val) {
                                    if (val == null) return;
                                    setState(() {
                                      _purchaseLedger = val;
                                      final fixed =
                                          TallyLedgerCatalog.fixedGstForLedger(
                                        val,
                                      );
                                      if (fixed != null) {
                                        for (final r in _rows) {
                                          r.gstPercent = fixed;
                                        }
                                      }
                                    });
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),

                        // SECTION 1: Confusing / Ambiguous / Unmatched items
                        if (actionRows.isNotEmpty) ...[
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFFBEB),
                              borderRadius: BorderRadius.circular(10),
                              border:
                                  Border.all(color: const Color(0xFFF59E0B)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.help_outline_rounded,
                                      color: Color(0xFFB45309),
                                      size: 18,
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        'Confusing / Action Needed (${actionRows.length}) — Pick the exact Catalog SKU, create a new one, or uncheck to skip',
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF92400E),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                for (final row in actionRows)
                                  _buildActionItemCard(row),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],

                        // SECTION 2: Auto-Matched & Verified Rows
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFCBD5E1)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  const Icon(
                                    Icons.verified_rounded,
                                    color: Color(0xFF15803D),
                                    size: 18,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    'Verified / Auto-Matched Items (${readyRows.length}) — Double-check rates & qty before processing',
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              if (readyRows.isEmpty)
                                const Padding(
                                  padding: EdgeInsets.all(12),
                                  child: Text(
                                    'Resolve confusing items above and they will appear here ready for processing.',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                )
                              else
                                SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: DataTable(
                                    headingRowHeight: 34,
                                    dataRowMinHeight: 48,
                                    dataRowMaxHeight: 68,
                                    columnSpacing: 12,
                                    headingRowColor: WidgetStateProperty.all(
                                      const Color(0xFFF1F5F9),
                                    ),
                                    columns: const [
                                      DataColumn(label: Text('Use')),
                                      DataColumn(label: Text('Bill Item -> Matched SKU')),
                                      DataColumn(label: Text('CS')),
                                      DataColumn(label: Text('UT')),
                                      DataColumn(label: Text('Tot UT')),
                                      DataColumn(label: Text('Pur Rate ₹')),
                                      DataColumn(label: Text('Disc %')),
                                      DataColumn(label: Text('MRP ₹')),
                                      DataColumn(label: Text('Sale Rate ₹')),
                                      DataColumn(label: Text('GST%')),
                                      DataColumn(label: Text('Total')),
                                    ],
                                    rows: readyRows.map((row) {
                                      return DataRow(
                                        cells: [
                                          DataCell(
                                            Checkbox(
                                              value: row.included,
                                              visualDensity:
                                                  VisualDensity.compact,
                                              onChanged: (v) => setState(
                                                () => row.included = v ?? true,
                                              ),
                                            ),
                                          ),
                                          DataCell(
                                            SizedBox(
                                              width: 230,
                                              child: Row(
                                                children: [
                                                  Expanded(
                                                    child: Column(
                                                      mainAxisAlignment:
                                                          MainAxisAlignment
                                                              .center,
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      children: [
                                                        Text(
                                                          row.displayResolvedName,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: const TextStyle(
                                                            fontWeight:
                                                                FontWeight.w800,
                                                            fontSize: 12,
                                                          ),
                                                        ),
                                                         Text(
                                                          row.source.conversionNote.isNotEmpty
                                                              ? '${row.source.rawName} • ${row.source.conversionNote}'
                                                              : 'Bill: "${row.source.rawName}"',
                                                          maxLines: 2,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style:
                                                              const TextStyle(
                                                            fontSize: 9.8,
                                                            color: AppTheme
                                                                .textSecondary,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                  IconButton(
                                                    tooltip: 'Change SKU',
                                                    icon: const Icon(
                                                      Icons.swap_horiz_rounded,
                                                      size: 16,
                                                    ),
                                                    visualDensity:
                                                        VisualDensity.compact,
                                                    onPressed: () =>
                                                        _pickCatalogSkuForRow(
                                                      row,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                          DataCell(_compactNumInput(row.csCtrl, 48)),
                                          DataCell(_compactNumInput(row.utCtrl, 48)),
                                          DataCell(
                                            Text(
                                              '${row.totalUnits}',
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w800,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ),
                                          DataCell(
                                            _compactNumInput(
                                              row.pRateCtrl,
                                              64,
                                              decimal: true,
                                            ),
                                          ),
                                          DataCell(
                                            _compactNumInput(
                                              row.discCtrl,
                                              52,
                                              decimal: true,
                                            ),
                                          ),
                                          DataCell(
                                            _compactNumInput(
                                              row.mrpCtrl,
                                              60,
                                              decimal: true,
                                            ),
                                          ),
                                          DataCell(
                                            _compactNumInput(
                                              row.saleRateCtrl,
                                              64,
                                              decimal: true,
                                            ),
                                          ),
                                          DataCell(
                                            DropdownButton<double>(
                                              value: const [
                                                0.0,
                                                5.0,
                                                12.0,
                                                18.0,
                                                28.0,
                                              ].contains(row.gstPercent)
                                                  ? row.gstPercent
                                                  : 0.0,
                                              isDense: true,
                                              underline:
                                                  const SizedBox.shrink(),
                                              items: const [
                                                0.0,
                                                5.0,
                                                12.0,
                                                18.0,
                                                28.0,
                                              ]
                                                  .map(
                                                    (g) => DropdownMenuItem(
                                                      value: g,
                                                      child: Text(
                                                        '${g.toInt()}%',
                                                        style: const TextStyle(
                                                          fontSize: 11.5,
                                                        ),
                                                      ),
                                                    ),
                                                  )
                                                  .toList(),
                                              onChanged: (g) => setState(
                                                () => row.gstPercent = g ?? 0.0,
                                              ),
                                            ),
                                          ),
                                          DataCell(
                                            Text(
                                              CurrencyFormatter.format(
                                                row.lineTotal,
                                              ),
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w800,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ),
                                        ],
                                      );
                                    }).toList(),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
          ),

          if (_rows.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: const BoxDecoration(
                color: Color(0xFFF8FAFC),
                borderRadius:
                    BorderRadius.vertical(bottom: Radius.circular(11)),
                border: Border(top: BorderSide(color: Color(0xFFCBD5E1))),
              ),
              child: Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    children: [
                      Text(
                        'Verified Total: ${CurrencyFormatter.format(reviewGrand.roundToDouble())}',
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      if (_printedGrandTotal > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: totalDiff <= 5
                                ? const Color(0xFFDCFCE7)
                                : const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'Bill Print: ${CurrencyFormatter.format(_printedGrandTotal)} (Diff: ${CurrencyFormatter.format(totalDiff)})',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: totalDiff <= 5
                                  ? const Color(0xFF15803D)
                                  : const Color(0xFFB45309),
                            ),
                          ),
                        ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      OutlinedButton.icon(
                        key: const ValueKey('ai_purchase_to_manual_btn'),
                        onPressed: _saving ? null : _loadIntoManualVoucher,
                        icon: const Icon(Icons.edit_note_rounded, size: 17),
                        label: const Text('Open in F9 Manual Entry'),
                      ),
                      FilledButton.icon(
                        key: const ValueKey('ai_purchase_save_btn'),
                        style: FilledButton.styleFrom(
                          backgroundColor: actionRows.isEmpty
                              ? const Color(0xFF0F766E)
                              : const Color(0xFF94A3B8),
                        ),
                        onPressed: _saving ? null : _processAndSaveAiBill,
                        icon: _saving
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.check_circle_outline, size: 17),
                        label: Text(
                          actionRows.isEmpty
                              ? 'Verify & Process Bill'
                              : 'Resolve ${actionRows.length} Confusing Item(s)',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildActionItemCard(_AiReviewRow row) {
    final s = row.source;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: const BorderSide(color: Color(0xFFFCD34D)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Checkbox(
                  value: row.included,
                  visualDensity: VisualDensity.compact,
                  onChanged: (v) => setState(() => row.included = v ?? true),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.rawName,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      Text(
                        '${row.totalUnits} UT (${row.cases} CS + ${row.looseUnits} UT'
                        '${s.freeUnits > 0 ? " incl. ${s.freeUnits} Free" : ""}'
                        ') • Pur Rate: ₹${row.purchaseRate.toStringAsFixed(2)}'
                        '${s.mrp > 0 ? " • MRP ₹${s.mrp.toStringAsFixed(0)}" : ""}'
                        '${s.hsnCode.isNotEmpty ? " • HSN ${s.hsnCode}" : ""}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      if (s.conversionNote.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            s.conversionNote,
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF0369A1),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => _pickCatalogSkuForRow(row),
                  icon: const Icon(Icons.search_rounded, size: 15),
                  label: const Text('Pick SKU'),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                const SizedBox(width: 6),
                OutlinedButton.icon(
                  onPressed: () => _createNewSkuForRow(row),
                  icon: const Icon(Icons.add_rounded, size: 15),
                  label: const Text('+ New SKU'),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
            if (s.candidates.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text(
                      'Suggested matches:',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFB45309),
                      ),
                    ),
                  ),
                  for (final cand in s.candidates.take(4))
                    ActionChip(
                      backgroundColor: const Color(0xFFFEF3C7),
                      side: const BorderSide(color: Color(0xFFF59E0B)),
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        'Use: ${cand.displayName} (${(cand.score * 100).round()}%)',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF78350F),
                        ),
                      ),
                      onPressed: () => setState(() {
                        row.applyCatalogSelection(cand.product, cand.variant);
                      }),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _compactNumInput(
    TextEditingController ctrl,
    double width, {
    bool decimal = false,
  }) {
    return SizedBox(
      width: width,
      height: 32,
      child: TextField(
        controller: ctrl,
        keyboardType: TextInputType.numberWithOptions(decimal: decimal),
        onChanged: (_) => setState(() {}),
        textAlign: TextAlign.right,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        decoration: const InputDecoration(
          isDense: true,
          contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          border: OutlineInputBorder(),
        ),
      ),
    );
  }
}
