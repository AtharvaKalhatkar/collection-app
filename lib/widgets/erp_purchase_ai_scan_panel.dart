import 'dart:async';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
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
import '../utils/rate_precision.dart';
import '../utils/theme.dart';
import 'add_product_dialog.dart';
import 'add_party_dialog.dart';
import '../services/document_scanner.dart';
import '../services/purchase_supplier_resolver.dart';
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
  bool resolvedFromSavedChoice;
  CatalogProduct? resolvedProduct;
  ProductPackVariant? resolvedVariant;

  final TextEditingController csCtrl;
  final TextEditingController utCtrl;
  final TextEditingController pRateCtrl;
  final TextEditingController discCtrl;
  final TextEditingController mrpCtrl;
  final TextEditingController saleRateCtrl;
  final int _fallbackUpc;
  double gstPercent;

  _AiReviewRow({
    required this.source,
    required this.originalStatus,
    this.included = true,
    required this.userConfirmed,
    this.resolvedFromSavedChoice = false,
    this.resolvedProduct,
    this.resolvedVariant,
    required int cases,
    required int units,
    int fallbackUpc = 24,
    required double purchaseRate,
    double discountPercent = 0.0,
    required double mrp,
    required double saleRate,
    required this.gstPercent,
  })  : _fallbackUpc = fallbackUpc > 0 ? fallbackUpc : 24,
        csCtrl = TextEditingController(text: '$cases'),
        utCtrl = TextEditingController(text: '$units'),
        pRateCtrl = TextEditingController(
          text: purchaseRate > 0 ? RatePrecision.format(purchaseRate) : '',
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
          text: saleRate > 0 ? RatePrecision.format(saleRate) : '',
        );

  bool _disposed = false;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    csCtrl.dispose();
    utCtrl.dispose();
    pRateCtrl.dispose();
    discCtrl.dispose();
    mrpCtrl.dispose();
    saleRateCtrl.dispose();
  }

  int get unitsPerCase {
    final upc = resolvedVariant?.unitsPerCase ?? resolvedProduct?.unitsPerCase;
    if (upc != null && upc > 0) return upc;
    return _fallbackUpc;
  }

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
    return resolvedProduct!.tallyDisplayName(resolvedVariant);
  }

  void applyCatalogSelection(
    CatalogProduct prod,
    ProductPackVariant? variant,
  ) {
    final prevTotal = source.totalUnits > 0 ? source.totalUnits : totalUnits;
    final effVar = variant ?? (prod.hasVariants ? prod.variants.first : null);
    final effective = effVar != null ? prod.resolveVariant(effVar) : prod;
    resolvedProduct = prod;
    resolvedVariant = effVar;
    userConfirmed = true;
    final upc = effective.unitsPerCase > 0 ? effective.unitsPerCase : 24;
    // Always preserve extracted total physical units when mapping to a SKU with
    // a different pack size so totalUnits is never accidentally inflated.
    if (prevTotal > 0 && ((cases * upc) + looseUnits) != prevTotal) {
      csCtrl.text = upc > 1 ? '${prevTotal ~/ upc}' : '0';
      utCtrl.text = upc > 1 ? '${prevTotal % upc}' : '$prevTotal';
    }
    if ((double.tryParse(mrpCtrl.text.trim()) ?? 0) <= 0 &&
        effective.mrp > 0) {
      mrpCtrl.text = effective.mrp.toStringAsFixed(2);
    }
    if ((double.tryParse(saleRateCtrl.text.trim()) ?? 0) <= 0 &&
        effective.rate > 0) {
      saleRateCtrl.text = RatePrecision.format(effective.rate);
    }
    if (gstPercent <= 0 && effective.gstPercent > 0) {
      gstPercent = effective.gstPercent;
    }
  }

  ErpBillLineItem? toLineItem() {
    final prod = resolvedProduct;
    if (prod == null || totalUnits <= 0) return null;
    final effVar =
        resolvedVariant ?? (prod.hasVariants ? prod.variants.first : null);
    final effective = effVar != null ? prod.resolveVariant(effVar) : prod;
    return ErpBillLineItem(
      productId: prod.id,
      productName: prod.name,
      variantLabel: effVar?.label,
      company: prod.company,
      category: prod.category,
      subcategory: prod.subcategory,
      packing: effVar?.label ?? prod.packing,
      unit: effective.defaultUnit,
      unitsPerCase: effective.unitsPerCase,
      cases: cases,
      units: looseUnits,
      mrp: double.tryParse(mrpCtrl.text.trim()) ?? effective.mrp,
      rate: grossRate,
      discountPercent: discountPercent,
      gstPercent: gstPercent,
      hsnCode: effective.hsnCode,
    );
  }
}

/// Interactive AI Purchase Bill Scanner & Review Panel (`Upload Photo / PDF` ->
/// Auto-match high-confidence items -> Flag confusing/ambiguous SKUs for user action ->
/// Final verify & Process into F9 Purchase Bill).
class ErpPurchaseAiScanPanel extends StatefulWidget {
  final String defaultFirm;
  final ValueNotifier<String>? firmNotifier;
  final AiLoadIntoManualCallback onLoadIntoManual;
  final VoidCallback onSavedToRegister;

  @visibleForTesting
  static Future<({Uint8List bytes, String fileName, String mimeType})?>
      Function()? testFilePickerOverride;

  @visibleForTesting
  static Future<ScannedDocument?> Function()? testScannerOverride;

  @visibleForTesting
  static Future<List<AiBillInputFile>?> Function()?
      testMultiFilePickerOverride;

  const ErpPurchaseAiScanPanel({
    super.key,
    required this.defaultFirm,
    this.firmNotifier,
    required this.onLoadIntoManual,
    required this.onSavedToRegister,
  });

  @override
  State<ErpPurchaseAiScanPanel> createState() =>
      _ErpPurchaseAiScanPanelState();
}

class _ErpPurchaseAiScanPanelState extends State<ErpPurchaseAiScanPanel>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  late String _firm;
  final TextEditingController _billNoCtrl = TextEditingController();
  final FocusNode _billNoFocus = FocusNode();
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
  double _scanProgress = 0.0;
  int _scanEpoch = 0;
  bool _saving = false;
  bool _missingApiKey = false;
  String? _statusMessage;
  String? _detectedFormatBanner;
  String? _errorMessage;
  String? _scannedBuyerFirm;
  bool _hardwareScanning = false;
  String? _pickedFileName;
  final List<AiBillInputFile> _selectedFiles = [];
  int _activePreviewIndex = 0;
  double _printedGrandTotal = 0.0;
  int _reviewFilterIndex = 0; // 0 = All, 1 = Action Needed, 2 = Verified
  final List<_AiReviewRow> _rows = [];

  @override
  void initState() {
    super.initState();
    _firm = widget.firmNotifier?.value ?? widget.defaultFirm;
    widget.firmNotifier?.addListener(_onExternalFirmChanged);
    unawaited(PurchaseBillAiService.loadSavedItemChoices());
  }

  @override
  void didUpdateWidget(covariant ErpPurchaseAiScanPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.firmNotifier != widget.firmNotifier) {
      oldWidget.firmNotifier?.removeListener(_onExternalFirmChanged);
      widget.firmNotifier?.addListener(_onExternalFirmChanged);
      final nextFirm = widget.firmNotifier?.value;
      if (nextFirm != null && nextFirm != _firm) {
        setState(() => _firm = nextFirm);
      }
    }
  }

  void _setActiveFirm(String nextFirm, {bool notifyHub = true}) {
    final norm = CollectionProvider.normalizeFirmName(nextFirm);
    final resolvedFirm = norm.isNotEmpty ? norm : nextFirm;
    final previousFirm = _firm;
    var clearStaleSupplier = false;
    final typedSupplier = _supplierCtrl.text.trim().toLowerCase();
    if (typedSupplier.isNotEmpty && previousFirm != resolvedFirm) {
      final provider = context.read<CollectionProvider>();
      final existsInNext = provider
          .allKnownPurchasePartiesForFirm(resolvedFirm)
          .any((p) => p.name.trim().toLowerCase() == typedSupplier);
      final existsInPrev = provider
          .allKnownPurchasePartiesForFirm(previousFirm)
          .any((p) => p.name.trim().toLowerCase() == typedSupplier);
      clearStaleSupplier = existsInPrev && !existsInNext;
    }
    if (_firm == resolvedFirm && !clearStaleSupplier) return;
    setState(() {
      _firm = resolvedFirm;
      if (clearStaleSupplier) {
        _supplierCtrl.clear();
        _gstinCtrl.clear();
      }
    });
    if (notifyHub && widget.firmNotifier?.value != resolvedFirm) {
      widget.firmNotifier?.value = resolvedFirm;
    }
  }

  void _onExternalFirmChanged() {
    final nextFirm = widget.firmNotifier?.value;
    if (!mounted || nextFirm == null) return;
    _setActiveFirm(nextFirm, notifyHub: false);
  }

  @override
  void dispose() {
    widget.firmNotifier?.removeListener(_onExternalFirmChanged);
    _billNoCtrl.dispose();
    _billNoFocus.dispose();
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
    _scannedBuyerFirm = null;
    _selectedFiles.clear();
    _activePreviewIndex = 0;
    _printedGrandTotal = 0.0;
    _statusMessage = null;
    _detectedFormatBanner = null;
    _errorMessage = null;
    _scanProgress = 0.0;
    setState(() {});
  }

  String _summarizeSelectedFiles(List<AiBillInputFile> files) {
    if (files.isEmpty) return '';
    if (files.length == 1) return files.first.fileName;
    final first = files.first.fileName;
    return '${files.length} files ($first +${files.length - 1})';
  }

  Future<void> _scanFromDevice() async {
    setState(() => _hardwareScanning = true);
    try {
      final file = await (ErpPurchaseAiScanPanel.testScannerOverride ?? scanDocument)();
      if (!mounted || file == null) return;
      final use = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Review scanned bill'),
        content: SizedBox(width: 700, height: MediaQuery.sizeOf(ctx).height * .65,
          child: InteractiveViewer(child: Image.memory(file.bytes, fit: BoxFit.contain))),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Discard')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Read this bill'))],
      ));
      if (!mounted || use != true) return;
      setState(() { _selectedFiles..clear()..add(file); _activePreviewIndex = 0; });
      await _scanSelectedFiles();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _hardwareScanning = false);
    }
  }

  Future<void> _pickAndScanBill({bool append = false}) async {
    if (_scanning) return;
    final pickedList = <AiBillInputFile>[];

    if (ErpPurchaseAiScanPanel.testMultiFilePickerOverride != null) {
      final res =
          await ErpPurchaseAiScanPanel.testMultiFilePickerOverride!.call();
      if (res == null || res.isEmpty) return;
      pickedList.addAll(res);
    } else if (ErpPurchaseAiScanPanel.testFilePickerOverride != null) {
      final picked = await ErpPurchaseAiScanPanel.testFilePickerOverride!.call();
      if (picked == null) return;
      pickedList.add(picked);
    } else {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp', 'pdf'],
      );
      if (files.isEmpty) return;
      for (final file in files) {
        final rawBytes = await file.xFile.readAsBytes();
        if (rawBytes.isEmpty) continue;
        pickedList.add((
          bytes: rawBytes,
          fileName: file.name,
          mimeType: PurchaseBillAiService.mimeTypeForExtension(
            file.extension ?? 'jpg',
          ),
        ));
      }
      if (pickedList.isEmpty) return;
    }

    if (!mounted) return;
    setState(() {
      if (!append) {
        _selectedFiles.clear();
        _activePreviewIndex = 0;
      }
      _selectedFiles.addAll(pickedList);
    });
    await _scanSelectedFiles();
  }

  void _cancelScan() {
    if (!_scanning) return;
    setState(() {
      _scanEpoch++;
      _scanning = false;
      _scanProgress = 0.0;
      _statusMessage = 'Scan cancelled — tap Upload or Add Photos to try again.';
    });
  }

  Future<void> _scanSelectedFiles() async {
    if (_scanning || _selectedFiles.isEmpty) return;
    final epoch = ++_scanEpoch;
    final summary = _summarizeSelectedFiles(_selectedFiles);
    setState(() {
      _scanning = true;
      _scanProgress = 0.04;
      _missingApiKey = false;
      _errorMessage = null;
      _pickedFileName = summary;
      _statusMessage = _selectedFiles.length > 1
          ? 'Preparing ${_selectedFiles.length} bill pages for Vision AI...'
          : 'Preparing ${_selectedFiles.first.fileName} for Vision AI...';
    });

    try {
      await PurchaseBillAiService.loadSavedItemChoices();
      final aiResult =
          await PurchaseBillAiService.extractAndMatchPurchaseBillFiles(
        files: List<AiBillInputFile>.from(_selectedFiles),
        preferredFirm: _firm,
        formatProfile: _selectedFormat,
        customFormatHint: _formatHintCtrl.text.trim(),
        onProgress: (progress, msg) {
          if (!mounted || epoch != _scanEpoch) return;
          setState(() {
            _scanProgress = progress.clamp(0.0, 1.0);
            _statusMessage = msg;
          });
        },
      );

      if (!mounted || epoch != _scanEpoch) return;

      if (!aiResult.success) {
        setState(() {
          _scanning = false;
          _scanProgress = 0.0;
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

      _scannedBuyerFirm = aiResult.firmHint;
      final knownSuppliers = context
          .read<CollectionProvider>()
          .allKnownPurchasePartiesForFirm(_firm);
      PurchasePartyModel? matchedSupplier;
      try {
        matchedSupplier = PurchaseBillAiService.matchSupplierParty(
          supplierName: aiResult.supplierName, supplierGstin: aiResult.supplierGstin,
          knownSuppliers: knownSuppliers);
      } on StateError catch (e) {
        _errorMessage = e.message;
      }

      _billNoCtrl.text = (aiResult.billNumber ?? '').trim();
      _invoiceDate = aiResult.billDate;
      _dateCtrl.text = aiResult.billDate != null
          ? TallyIntegrationService.formatDisplayDate(aiResult.billDate!)
          : '';
      _supplierCtrl.text =
          matchedSupplier?.name ?? (aiResult.supplierName ?? '');
      _gstinCtrl.text =
          aiResult.supplierGstin ?? (matchedSupplier?.gstin ?? '');
      _printedGrandTotal = aiResult.printedGrandTotal;

      _reviewFilterIndex = 0;
      for (final item in aiResult.items) {
        final savedPick = PurchaseBillAiService.lookupSavedItemChoice(
          rawName: item.rawName,
          firm: _firm,
        );
        final bool isSavedMatch = savedPick != null;
        final isClear =
            isSavedMatch ||
            (item.status == AiPurchaseMatchStatus.matched &&
                item.bestMatch != null);
        final matchedProd = savedPick?.product ??
            (item.status == AiPurchaseMatchStatus.matched
                ? item.bestMatch?.product
                : null);
        final matchedVar = savedPick?.variant ??
            (item.status == AiPurchaseMatchStatus.matched
                ? item.bestMatch?.variant
                : null);
        final effective = matchedProd != null
            ? (matchedVar != null
                ? matchedProd.resolveVariant(matchedVar)
                : matchedProd)
            : null;
        final fallbackUpc = (item.cases > 0 &&
                item.totalUnits > item.cases &&
                item.totalUnits % item.cases == 0 &&
                (item.totalUnits ~/ item.cases) >= 6)
            ? (item.totalUnits ~/ item.cases)
            : 24;
        final rowUpc = effective != null && effective.unitsPerCase > 0
            ? effective.unitsPerCase
            : fallbackUpc;
        var initCs = item.cases;
        var initUt = item.looseUnits;
        if (item.totalUnits > 0 &&
            (initCs * rowUpc + initUt) != item.totalUnits) {
          initCs = rowUpc > 1 ? (item.totalUnits ~/ rowUpc) : 0;
          initUt = rowUpc > 1 ? (item.totalUnits % rowUpc) : item.totalUnits;
        }

        _rows.add(
          _AiReviewRow(
            source: item,
            originalStatus:
                isSavedMatch ? AiPurchaseMatchStatus.matched : item.status,
            included: true,
            userConfirmed: isClear,
            resolvedFromSavedChoice:
                isSavedMatch || item.bestMatch?.reason == 'Saved choice',
            resolvedProduct: matchedProd,
            resolvedVariant: matchedVar,
            cases: initCs,
            units: initUt,
            fallbackUpc: fallbackUpc,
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
        _scanProgress = 1.0;
        _detectedFormatBanner =
            bannerParts.isEmpty ? null : bannerParts.join(' • ');
        _statusMessage =
            'AI read ${_rows.length} items (100%): ${aiResult.matchedCount} Auto-Matched • ${aiResult.confusingCount + aiResult.unmatchedCount} Need Your Action';
      });
    } catch (e) {
      if (!mounted || epoch != _scanEpoch) return;
      setState(() {
        _scanning = false;
        _scanProgress = 0.0;
        _errorMessage = 'AI scan failed: $e';
        _statusMessage = null;
      });
    }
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

  void _showAttachedPagesDialog() {
    final imageFiles = _selectedFiles
        .where((f) => f.mimeType.startsWith('image/'))
        .toList();
    showDialog<void>(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (stCtx, setDlg) => AlertDialog(
          title: Text(
            'Attached Bill Pages (${_selectedFiles.length})',
          ),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (imageFiles.isNotEmpty)
                    SizedBox(
                      height: 360,
                      child: Image.memory(
                        _selectedFiles[_activePreviewIndex
                                .clamp(0, _selectedFiles.length - 1)]
                            .bytes,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => const Center(
                          child: Icon(Icons.broken_image_outlined, size: 48),
                        ),
                      ),
                    ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (int i = 0; i < _selectedFiles.length; i++)
                        InputChip(
                          selected: i == _activePreviewIndex,
                          label: Text(
                            'Page ${i + 1}: ${_selectedFiles[i].fileName}',
                            style: const TextStyle(fontSize: 11),
                          ),
                          onPressed: () =>
                              setDlg(() => _activePreviewIndex = i),
                          onDeleted: _selectedFiles.length > 1
                              ? () {
                                  setState(() {
                                    _selectedFiles.removeAt(i);
                                    if (_activePreviewIndex >=
                                        _selectedFiles.length) {
                                      _activePreviewIndex =
                                          _selectedFiles.length - 1;
                                    }
                                    _pickedFileName = _summarizeSelectedFiles(
                                      _selectedFiles,
                                    );
                                  });
                                  setDlg(() {});
                                }
                              : null,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dlgCtx),
              child: const Text('Close'),
            ),
            if (!_scanning)
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.pop(dlgCtx);
                  _pickAndScanBill(append: true);
                },
                icon: const Icon(Icons.add_photo_alternate_outlined, size: 16),
                label: const Text('+ Add Photos'),
              ),
            FilledButton.icon(
              onPressed: _scanning
                  ? null
                  : () {
                      Navigator.pop(dlgCtx);
                      _scanSelectedFiles();
                    },
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Rescan Pages'),
            ),
          ],
        ),
      ),
    );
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
      _selectCatalogForRow(row, picked.product, picked.variant);
    }
  }

  void _selectCatalogForRow(
    _AiReviewRow row,
    CatalogProduct product,
    ProductPackVariant? variant,
  ) {
    setState(() {
      row.applyCatalogSelection(product, variant);
    });
    unawaited(
      PurchaseBillAiService.saveItemChoice(
        rawName: row.source.rawName,
        firm: _firm,
        product: product,
        variant: variant,
      ),
    );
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
      _selectCatalogForRow(row, created, null);
    }
  }

  void _removeReviewRow(_AiReviewRow row) {
    setState(() {
      _rows.remove(row);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => row.dispose());
  }

  String? get _buyerFirmWarning {
    final detected = CollectionProvider.normalizeFirmName(_scannedBuyerFirm ?? '');
    if (detected.isEmpty || detected == CollectionProvider.normalizeFirmName(_firm)) return null;
    return 'This bill appears to be for $detected, but $_firm is selected. Check the buyer on the bill and select the correct firm before saving.';
  }

  bool _validateBeforeProceeding() {
    final warning = _buyerFirmWarning;
    if (warning != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(warning)));
      return false;
    }
    if (_supplierCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter or select the supplier name first.')));
      _supplierFocus.requestFocus();
      return false;
    }
    try {
      final provider = context.read<CollectionProvider>();
      final match = PurchaseSupplierResolver.resolve(name: _supplierCtrl.text,
        gstin: _gstinCtrl.text, parties: provider.allKnownPurchasePartiesForFirm(_firm));
      if (match == null) {
        final elsewhere = provider.allKnownPurchaseParties.where((p) =>
          CollectionProvider.normalizeFirmName(p.firm) != CollectionProvider.normalizeFirmName(_firm) &&
          (PurchaseSupplierResolver.nameKey(p.name) == PurchaseSupplierResolver.nameKey(_supplierCtrl.text) ||
           (_gstinCtrl.text.trim().isNotEmpty && PurchaseSupplierResolver.gstKey(p.gstin) == PurchaseSupplierResolver.gstKey(_gstinCtrl.text))));
        if (elsewhere.isNotEmpty) {
          throw StateError('This supplier is registered in ${elsewhere.first.firm}, not $_firm. Check the bill’s buyer. If this supplier also sells to $_firm, use New supplier to create it in that firm first.');
        }
      } else {
        _supplierCtrl.text = match.name;
        if (_gstinCtrl.text.trim().isEmpty) _gstinCtrl.text = match.gstin;
      }
    } on StateError catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      return false;
    }

    if (_billNoCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter Purchase Invoice No first before proceeding.'),
        ),
      );
      _billNoFocus.requestFocus();
      return false;
    }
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
    final provider = context.read<CollectionProvider>();
    if (provider.isDateBeforeFirmLock(_firm, _invoiceDate!)) {
      final minD = provider.minWorkingDateForFirm(_firm)!;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.balanceDueColor,
          content: Text(
            'Date cannot be earlier than ${TallyIntegrationService.formatDisplayDate(minD)} for $_firm.',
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
      final exactSub = double.parse(subtotal.toStringAsFixed(2));
      final exactGst = double.parse(gst.toStringAsFixed(2));
      final roundOff = double.parse((grand - (exactSub + exactGst)).toStringAsFixed(2));
      final saved = await provider.savePurchaseBill(
        PurchaseBillModel(
          id: 'pb_ai_${const Uuid().v4()}',
          billNumber: _billNoCtrl.text.trim(),
          firm: _firm,
          supplierName: _supplierCtrl.text.trim().isEmpty
              ? 'Supplier Purchase'
              : _supplierCtrl.text.trim(),
          supplierGst: _gstinCtrl.text.trim().toUpperCase(),
          purchaseDate: _invoiceDate!,
          items: items,
          subtotal: exactSub,
          totalGst: exactGst,
          roundOff: roundOff,
          grandTotal: grand,
          notes: 'Scanned via AI Bill Scan (${_pickedFileName ?? "bill"})',
          createdBy: auth.currentUser?.plainName ?? 'Office Staff',
          stockPosted: true,
        ),
        saleRateOverridesByItemKey: saleOverrides,
        mrpOverridesByItemKey: mrpOverrides,
      );

      if (!mounted) return;
      await provider.lockFirmForwardDateIfNeeded(_firm, saved.purchaseDate);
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
    super.build(context);
    final knownSuppliers = context
        .watch<CollectionProvider>()
        .allKnownPurchasePartiesForFirm(_firm);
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
                  onPressed: _scanning || _hardwareScanning || _saving ? null : () => _pickAndScanBill(),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF1E3A8A),
                  ),
                  icon: _scanning
                      ? SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            value: _scanProgress > 0.04 ? _scanProgress : null,
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.auto_awesome_rounded, size: 17),
                  label: Text(
                    _scanning
                        ? 'Scanning AI ${(_scanProgress * 100).round().clamp(0, 100)}%...'
                        : (_rows.isEmpty
                            ? 'Upload Bill Photos / PDFs'
                            : 'Scan Another Bill'),
                  ),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('purchase_hardware_scan_btn'),
                  onPressed: _scanning || _hardwareScanning || _saving ? null : _scanFromDevice,
                  icon: const Icon(Icons.scanner_outlined, size: 17),
                  label: Text(_hardwareScanning ? 'Waiting for scanner...' : 'Scan with scanner'),
                ),
                if (_scanning)
                  OutlinedButton.icon(
                    key: const ValueKey('purchase_ai_cancel_btn'),
                    onPressed: _cancelScan,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.error,
                      side: const BorderSide(color: AppTheme.error),
                    ),
                    icon: const Icon(Icons.stop_circle_outlined, size: 16),
                    label: const Text('Cancel'),
                  ),
                if (_selectedFiles.isNotEmpty)
                  OutlinedButton.icon(
                    key: const ValueKey('purchase_ai_add_more_btn'),
                    onPressed: _scanning
                        ? null
                        : () => _pickAndScanBill(append: true),
                    icon: const Icon(
                      Icons.add_photo_alternate_outlined,
                      size: 16,
                    ),
                    label: const Text('+ Add Photos'),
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
                  ActionChip(
                    key: const ValueKey('purchase_ai_files_chip'),
                    onPressed:
                        _selectedFiles.isNotEmpty ? _showAttachedPagesDialog : null,
                    avatar: Icon(
                      _selectedFiles.length > 1
                          ? Icons.photo_library_outlined
                          : (_selectedFiles.isNotEmpty &&
                                  _selectedFiles.first.mimeType.contains('pdf')
                              ? Icons.picture_as_pdf_outlined
                              : Icons.image_outlined),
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
                  if (_detectedFormatBanner != null)
                    Tooltip(
                      message: _detectedFormatBanner!,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(_detectedFormatBanner!),
                              duration: const Duration(seconds: 4),
                            ),
                          );
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEFF6FF),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: const Color(0xFFBFDBFE),
                            ),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.info_outline_rounded,
                                size: 14,
                                color: Color(0xFF1E3A8A),
                              ),
                              SizedBox(width: 4),
                              Text(
                                'Format Info',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF1E3A8A),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),

          if (_buyerFirmWarning != null)
            Container(key: const ValueKey('purchase_wrong_firm_warning'),
              padding: const EdgeInsets.all(12), color: const Color(0xFFFFF3CD),
              child: Text(_buyerFirmWarning!)),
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

          if (_scanning && _statusMessage != null && _errorMessage == null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              color: const Color(0xFFEFF6FF),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Container(
                        key: const ValueKey('purchase_ocr_progress_pct'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E3A8A),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '${(_scanProgress * 100).round().clamp(0, 100)}%',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w900,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _statusMessage!,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF1E3A8A),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      key: const ValueKey('purchase_ocr_progress_bar'),
                      value: _scanProgress.clamp(0.0, 1.0),
                      minHeight: 5,
                      backgroundColor: const Color(0xFFDBEAFE),
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        Color(0xFF1E3A8A),
                      ),
                    ),
                  ),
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
                            '1. Select 1 or multiple supplier bill photos (multi-page bills) or a PDF.\n'
                            '2. Clear catalog SKUs auto-fill rates, Disc% & GST.\n'
                            '3. Items needing review give clean one-tap SKU suggestions.\n'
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
                : LayoutBuilder(
                    builder: (ctx, box) {
                      final pinHeader = box.maxHeight >= 340;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (pinHeader)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                              child: _buildInvoiceHeaderStrip(knownSuppliers),
                            ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                            child: _buildReviewFilterBar(actionRows, readyRows),
                          ),
                          Expanded(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (!pinHeader) ...[
                                    _buildInvoiceHeaderStrip(knownSuppliers),
                                    const SizedBox(height: 10),
                                  ],
                                  if (_reviewFilterIndex != 2 &&
                                      actionRows.isNotEmpty) ...[
                                    for (final row in actionRows)
                                      _buildActionItemCard(row),
                                    const SizedBox(height: 6),
                                  ],
                                  if (_reviewFilterIndex != 1)
                                    _buildVerifiedTableCard(
                                      readyRows,
                                      actionCount: actionRows.length,
                                    ),
                                  if (_reviewFilterIndex == 1 &&
                                      actionRows.isEmpty)
                                    Container(
                                      padding: const EdgeInsets.all(20),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFF0FDF4),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: const Color(0xFFBBF7D0),
                                        ),
                                      ),
                                      child: const Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            Icons.check_circle_rounded,
                                            color: Color(0xFF15803D),
                                            size: 18,
                                          ),
                                          SizedBox(width: 8),
                                          Text(
                                            'All items mapped! Ready to Verify & Process Bill.',
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF166534),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      );
                    },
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

  Widget _buildInvoiceHeaderStrip(List<PurchasePartyModel> knownSuppliers) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
          if (_selectedFiles.any((f) => f.mimeType.startsWith('image/')))
            InkWell(
              onTap: _showAttachedPagesDialog,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (int i = 0; i < _selectedFiles.length && i < 3; i++)
                    if (_selectedFiles[i].mimeType.startsWith('image/'))
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Stack(
                          alignment: Alignment.bottomRight,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: Image.memory(
                                _selectedFiles[i].bytes,
                                width: 40,
                                height: 40,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => Container(
                                  width: 40,
                                  height: 40,
                                  color: const Color(0xFFE2E8F0),
                                  alignment: Alignment.center,
                                  child: Text(
                                    'P${i + 1}',
                                    style: const TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (_selectedFiles.length > 1)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 3,
                                  vertical: 1,
                                ),
                                color: Colors.black54,
                                child: Text(
                                  'P${i + 1}',
                                  style: const TextStyle(
                                    fontSize: 8.5,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                  if (_selectedFiles.length > 3)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE0E7FF),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '+${_selectedFiles.length - 3}',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1E3A8A),
                        ),
                      ),
                    ),
                ],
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
                  child: Text('Purva Enterprises', style: TextStyle(fontSize: 12)),
                ),
                DropdownMenuItem(
                  value: 'Manas Sales',
                  child: Text('Manas Sales', style: TextStyle(fontSize: 12)),
                ),
              ],
              onChanged: (v) {
                final next = v ?? OrderCatalogService.purva;
                _setActiveFirm(next);
              },
            ),
          ),
          SizedBox(
            width: 140,
            child: TextField(
              key: const ValueKey('ai_pur_bill_no'),
              controller: _billNoCtrl,
              focusNode: _billNoFocus,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              decoration: const InputDecoration(
                labelText: 'Invoice No *',
                hintText: 'Enter Inv No',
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
                  _invoiceDate ??
                  context.read<CollectionProvider>().effectiveVoucherDateForFirm(
                    _firm,
                  ),
              minDate: context.read<CollectionProvider>().minWorkingDateForFirm(
                _firm,
              ),
              onDateChanged: (d) => setState(() => _invoiceDate = d),
              onDateCommitted: (d) => unawaited(
                context.read<CollectionProvider>().lockFirmForwardDateIfNeeded(
                  _firm,
                  d,
                ),
              ),
              onSubmittedFocus: () => _supplierFocus.requestFocus(),
            ),
          ),
          SizedBox(
            width: 215,
            child: TallyAutoDropdownAutocomplete<PurchasePartyModel>(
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
                    .where((p) => p.name.toLowerCase().contains(query))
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
          TextButton.icon(
            key: const ValueKey('purchase_ai_new_supplier'),
            icon: const Icon(Icons.person_add_alt_1, size: 16),
            label: const Text('New supplier'),
            onPressed: _saving ? null : () async {
              final result = await AddPartyDialog.show(context,
                initialType: PartyCreationType.purchaseSupplier,
                initialFirm: _firm, allowTypeSwitch: false);
              if (!mounted || result?.supplier == null) return;
              setState(() { _supplierCtrl.text = result!.supplier!.name;
                _gstinCtrl.text = result.supplier!.gstin; });
            },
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
                      child: Text(l, style: const TextStyle(fontSize: 11.5)),
                    ),
                  )
                  .toList(),
              onChanged: (val) {
                if (val == null) return;
                setState(() {
                  _purchaseLedger = val;
                  final fixed = TallyLedgerCatalog.fixedGstForLedger(val);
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
    );
  }

  Widget _buildReviewFilterBar(
    List<_AiReviewRow> actionRows,
    List<_AiReviewRow> readyRows,
  ) {
    final quickResolvable = actionRows
        .where((r) => r.included && r.source.candidates.isNotEmpty)
        .toList();

    Widget tabPill(int index, String label, Color activeColor) {
      final selected = _reviewFilterIndex == index;
      return InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => setState(() => _reviewFilterIndex = index),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? activeColor : Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected ? activeColor : const Color(0xFFCBD5E1),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              color: selected ? Colors.white : const Color(0xFF334155),
            ),
          ),
        ),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 6,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            tabPill(0, 'All Items (${_rows.length})', const Color(0xFF1E3A8A)),
            tabPill(
              1,
              'Action Needed (${actionRows.length})',
              actionRows.isEmpty
                  ? const Color(0xFF0F766E)
                  : const Color(0xFFB45309),
            ),
            tabPill(2, 'Verified (${readyRows.length})', const Color(0xFF15803D)),
          ],
        ),
        if (quickResolvable.isNotEmpty)
          FilledButton.tonalIcon(
            key: const ValueKey('ai_purchase_accept_all_btn'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFCCFBF1),
              foregroundColor: const Color(0xFF0F766E),
              visualDensity: VisualDensity.compact,
            ),
            onPressed: () {
              setState(() {
                for (final r in quickResolvable) {
                  final top = r.source.candidates.first;
                  r.applyCatalogSelection(top.product, top.variant);
                  unawaited(
                    PurchaseBillAiService.saveItemChoice(
                      rawName: r.source.rawName,
                      firm: _firm,
                      product: top.product,
                      variant: top.variant,
                    ),
                  );
                }
              });
            },
            icon: const Icon(Icons.done_all_rounded, size: 15),
            label: Text(
              'Accept ${quickResolvable.length} Top Suggestions',
              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
            ),
          ),
      ],
    );
  }

  Widget _buildVerifiedTableCard(
    List<_AiReviewRow> readyRows, {
    required int actionCount,
  }) {
    return Container(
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
                size: 17,
              ),
              const SizedBox(width: 6),
              Text(
                'Verified Items (${readyRows.length})',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                actionCount > 0
                    ? '• Edit CS / UT / Rate / Disc% directly below'
                    : '• Ready to Verify & Process Bill',
                style: const TextStyle(
                  fontSize: 11,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (readyRows.isEmpty)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'Select a suggested SKU on the items above and they will appear here ready for processing.',
                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
              ),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                headingRowHeight: 34,
                dataRowMinHeight: 46,
                dataRowMaxHeight: 62,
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
                  DataColumn(label: Text('Del')),
                ],
                rows: readyRows.map((row) {
                  return DataRow(
                    cells: [
                      DataCell(
                        Checkbox(
                          value: row.included,
                          visualDensity: VisualDensity.compact,
                          onChanged: (v) =>
                              setState(() => row.included = v ?? true),
                        ),
                      ),
                      DataCell(
                        SizedBox(
                          width: 230,
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      row.displayResolvedName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 12,
                                      ),
                                    ),
                                    Text(
                                      row.resolvedFromSavedChoice
                                          ? 'Bill: ${row.source.rawName} • Saved'
                                          : 'Bill: ${row.source.rawName}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: row.resolvedFromSavedChoice
                                            ? const Color(0xFF0F766E)
                                            : AppTheme.textSecondary,
                                        fontWeight: row.resolvedFromSavedChoice
                                            ? FontWeight.w700
                                            : FontWeight.normal,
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
                                visualDensity: VisualDensity.compact,
                                onPressed: () => _pickCatalogSkuForRow(row),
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
                        _compactNumInput(row.pRateCtrl, 64, decimal: true),
                      ),
                      DataCell(
                        _compactNumInput(row.discCtrl, 52, decimal: true),
                      ),
                      DataCell(
                        _compactNumInput(row.mrpCtrl, 60, decimal: true),
                      ),
                      DataCell(
                        _compactNumInput(row.saleRateCtrl, 64, decimal: true),
                      ),
                      DataCell(
                        DropdownButton<double>(
                          value: const [0.0, 5.0, 12.0, 18.0, 28.0]
                                  .contains(row.gstPercent)
                              ? row.gstPercent
                              : 0.0,
                          isDense: true,
                          underline: const SizedBox.shrink(),
                          items: const [0.0, 5.0, 12.0, 18.0, 28.0]
                              .map(
                                (g) => DropdownMenuItem(
                                  value: g,
                                  child: Text(
                                    '${g.toInt()}%',
                                    style: const TextStyle(fontSize: 11.5),
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (g) =>
                              setState(() => row.gstPercent = g ?? 0.0),
                        ),
                      ),
                      DataCell(
                        Text(
                          CurrencyFormatter.format(row.lineTotal),
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      DataCell(
                        IconButton(
                          key: ValueKey('ai_row_delete_${row.source.id}'),
                          tooltip: 'Delete item',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                            color: Color(0xFFDC2626),
                          ),
                          onPressed: () => _removeReviewRow(row),
                        ),
                      ),
                    ],
                  );
                }).toList(),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildActionItemCard(_AiReviewRow row) {
    final s = row.source;
    final inlineCands = s.candidates.take(4).toList();
    final extraCands = s.candidates.skip(4).toList();

    Widget metaChip(String text, {bool bold = false}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: const Color(0xFF334155),
            ),
          ),
        );

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 4, color: const Color(0xFFF59E0B)),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Checkbox(
                          value: row.included,
                          visualDensity: VisualDensity.compact,
                          onChanged: (v) =>
                              setState(() => row.included = v ?? true),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.rawName,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                              const SizedBox(height: 3),
                              Wrap(
                                spacing: 5,
                                runSpacing: 4,
                                children: [
                                  metaChip(
                                    '${row.cases} CS + ${row.looseUnits} UT (${row.totalUnits} UT)',
                                  ),
                                  metaChip(
                                    '₹${row.purchaseRate.toStringAsFixed(2)}/UT',
                                  ),
                                  if (s.discountPercent > 0)
                                    metaChip(
                                      '-${s.discountPercent.toStringAsFixed(s.discountPercent == s.discountPercent.roundToDouble() ? 0 : 1)}%',
                                    ),
                                  if (s.mrp > 0)
                                    metaChip('MRP ₹${s.mrp.toStringAsFixed(0)}'),
                                  metaChip('GST ${row.gstPercent.toInt()}%'),
                                  metaChip(
                                    CurrencyFormatter.format(row.lineTotal),
                                    bold: true,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: () => _pickCatalogSkuForRow(row),
                          icon: const Icon(Icons.search_rounded, size: 14),
                          label: const Text('Pick SKU'),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            textStyle: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        OutlinedButton.icon(
                          onPressed: () => _createNewSkuForRow(row),
                          icon: const Icon(Icons.add_rounded, size: 14),
                          label: const Text('+ New SKU'),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            textStyle: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          key: ValueKey('ai_row_delete_${row.source.id}'),
                          tooltip: 'Delete item',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                            color: Color(0xFFDC2626),
                          ),
                          onPressed: () => _removeReviewRow(row),
                        ),
                      ],
                    ),
                    if (inlineCands.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Text(
                            'Suggested:',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF475569),
                            ),
                          ),
                          for (final cand in inlineCands)
                            ActionChip(
                              backgroundColor: const Color(0xFFF0FDFA),
                              side: const BorderSide(color: Color(0xFF99F6E4)),
                              visualDensity: VisualDensity.compact,
                              avatar: const Icon(
                                Icons.check_circle_outline_rounded,
                                size: 14,
                                color: Color(0xFF0F766E),
                              ),
                              label: Text(
                                'Use: ${cand.displayName} (${(cand.score * 100).round()}%)',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF0F766E),
                                ),
                              ),
                              onPressed: () => _selectCatalogForRow(
                                row,
                                cand.product,
                                cand.variant,
                              ),
                            ),
                          if (extraCands.isNotEmpty)
                            PopupMenuButton<AiSkuMatchCandidate>(
                              tooltip: 'More catalog suggestions',
                              onSelected: (cand) => _selectCatalogForRow(
                                row,
                                cand.product,
                                cand.variant,
                              ),
                              itemBuilder: (_) => extraCands
                                  .map(
                                    (c) => PopupMenuItem<AiSkuMatchCandidate>(
                                      value: c,
                                      child: Text(
                                        '${c.displayName} (${(c.score * 100).round()}%)',
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                    ),
                                  )
                                  .toList(),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF8FAFC),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: const Color(0xFFCBD5E1),
                                  ),
                                ),
                                child: Text(
                                  '+${extraCands.length} more ▾',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF334155),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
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
