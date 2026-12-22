import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../models/pending_bill_model.dart';
import '../models/route_model.dart';
import '../models/shop_model.dart';
import '../providers/collection_provider.dart';
import '../utils/theme.dart';
import '../utils/confirm_delete_helper.dart';
import '../utils/currency_formatter.dart';
import '../widgets/fullscreen_image_viewer.dart';
import '../utils/image_compress_helper.dart';
import 'add_shop_screen.dart';
import 'pending_bills_list_screen.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/quick_alert.dart';
import '../widgets/in_app_bill_camera_screen.dart';
import '../services/bill_ocr_service.dart';
import '../services/party_name_matcher.dart';

class AddPendingBillScreen extends StatefulWidget {
  final String? initialRouteId;
  final String? initialShopId;
  final DateTime? initialInvoiceDate;
  final String? initialBusiness;
  final PendingBillModel? existingBill;
  final Future<BillOcrResult> Function(
    String base64Image,
    List<ShopModel> candidateShops,
  )? ocrExtractorOverride;
  final Future<List<String>?> Function()? cameraPickerOverride;
  final Future<String?> Function()? galleryPickerOverride;

  const AddPendingBillScreen({
    super.key,
    this.initialRouteId,
    this.initialShopId,
    this.initialInvoiceDate,
    this.initialBusiness,
    this.existingBill,
    this.ocrExtractorOverride,
    this.cameraPickerOverride,
    this.galleryPickerOverride,
  });

  @override
  State<AddPendingBillScreen> createState() => _AddPendingBillScreenState();
}

class _AddPendingBillScreenState extends State<AddPendingBillScreen> {
  final _formKey = GlobalKey<FormState>();
  final _uuid = const Uuid();

  // Static in-memory retention across screen navigations (ONLY Route and Shop - NO Dates!)
  static String? lastUsedRouteId;
  static String? lastUsedShopId;

  String _selectedBusiness = 'Purva Enterprises';
  String? _selectedRouteId;
  String? _selectedShopId;

  // Invoice Date & Delivery Date (NO DEFAULT - Must be freshly selected per bill)
  DateTime? _invoiceDate;
  DateTime? _deliveryDate;

  final _billNoController = TextEditingController();
  final _billAmountController = TextEditingController();
  final _chittiAmountController = TextEditingController();

  double? _parseOptionalAmount(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 0.0;
    final parsed = double.tryParse(trimmed);
    if (parsed == null || !parsed.isFinite || parsed < 0) return null;
    return parsed;
  }

  double get _billAmountValue => _parseOptionalAmount(_billAmountController.text) ?? 0.0;
  double get _chittiAmountValue => _parseOptionalAmount(_chittiAmountController.text) ?? 0.0;
  double get _computedTotalAmount =>
      ((_billAmountValue + _chittiAmountValue) * 100).round() / 100.0;

  final List<String> _photosBase64 = [];
  // Tracks whether each entry in _photosBase64 is a Chitti (true) or Bill (false) photo.
  final List<bool> _photoIsChitti = [];
  final Map<String, Uint8List> _photoBytesCache = {};
  bool _isSaving = false;

  // OCR Extraction state
  bool _isExtracting = false;
  String? _ocrStatusText;
  String? _extractedPartyRawName;
  bool _chittiAttachedWithoutAi = false;
  bool _hasExtractedFirstBill = false;
  ShopMatchResult? _matchedShopResult;

  bool get _isEditing => widget.existingBill != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingBill;
    if (existing != null) {
      _selectedBusiness = existing.businessName;
      _selectedRouteId = existing.routeId.isNotEmpty ? existing.routeId : null;
      _selectedShopId = existing.shopId.isNotEmpty ? existing.shopId : null;
      _invoiceDate = existing.invoiceDate;
      _deliveryDate = existing.deliveryDate;
      _billNoController.text = existing.billNumber;
      _billAmountController.text =
          existing.totalAmount == existing.totalAmount.roundToDouble()
              ? existing.totalAmount.toInt().toString()
              : existing.totalAmount.toStringAsFixed(2);
      final existingPhotos = existing.allPhotos;
      _photosBase64.addAll(existingPhotos);
      for (int i = 0; i < existingPhotos.length; i++) {
        _photoIsChitti.add(i > 0);
      }
    } else {
      _selectedBusiness = widget.initialBusiness ?? 'Purva Enterprises';
      _selectedRouteId = widget.initialRouteId ?? lastUsedRouteId;
      _selectedShopId = widget.initialShopId ?? lastUsedShopId;
      _invoiceDate = widget.initialInvoiceDate;
      _deliveryDate = null;
      _loadPersistedDefaults();
    }
    BillOcrService.syncFromCloud().catchError((_) => null);
  }

  Future<void> _loadPersistedDefaults() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedRoute = prefs.getString('last_pending_bill_route_id');
      final savedShop = prefs.getString('last_pending_bill_shop_id');

      if (mounted) {
        setState(() {
          if (_selectedRouteId == null && savedRoute != null && savedRoute.isNotEmpty) {
            _selectedRouteId = savedRoute;
            lastUsedRouteId = savedRoute;
          }
          if (_selectedShopId == null && savedShop != null && savedShop.isNotEmpty) {
            _selectedShopId = savedShop;
            lastUsedShopId = savedShop;
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _persistDefaults(String routeId, String shopId) async {
    lastUsedRouteId = routeId;
    lastUsedShopId = shopId;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('last_pending_bill_route_id', routeId);
      await prefs.setString('last_pending_bill_shop_id', shopId);
    } catch (_) {}
  }

  @override
  void dispose() {
    _billNoController.dispose();
    _billAmountController.dispose();
    _chittiAmountController.dispose();
    super.dispose();
  }

  Future<void> _pickInvoiceDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _invoiceDate ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      helpText: 'SELECT INVOICE DATE',
    );
    if (picked != null) {
      setState(() => _invoiceDate = picked);
    }
  }

  Future<void> _pickDeliveryDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _deliveryDate ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      helpText: 'SELECT DELIVERY DATE',
    );
    if (picked != null) {
      setState(() => _deliveryDate = picked);
    }
  }

  Future<void> _extractDetailsFromPhoto(String base64Photo) async {
    setState(() {
      _isExtracting = true;
      _ocrStatusText = 'Extracting bill details...';
    });

    try {
      final provider = context.read<CollectionProvider>();
      final candidateShops = (_selectedRouteId != null && _selectedRouteId!.isNotEmpty)
          ? provider.getShopsForRoute(_selectedRouteId!)
          : provider.shops;

      final result = widget.ocrExtractorOverride != null
          ? await widget.ocrExtractorOverride!(base64Photo, candidateShops)
          : await BillOcrService.processBillImage(
              base64Image: base64Photo,
              candidateShops: candidateShops,
            );

      if (mounted) {
        setState(() {
          _isExtracting = false;
          _ocrStatusText = null;

          if (result.success) {
            // Bill Number
            if (result.billNumber != null && result.billNumber!.isNotEmpty) {
              _billNoController.text = result.billNumber!;
            }

            // Dates: Invoice Date & Delivery Date
            if (result.billDate != null) {
              _invoiceDate = result.billDate;
              _deliveryDate ??= result.billDate;
            }

            // Amount
            if (result.amount != null && result.amount! > 0) {
              _billAmountController.text = result.amount!.toStringAsFixed(0);
            }

            // Extracted English Party Name
            if (result.extractedPartyName != null && result.extractedPartyName!.isNotEmpty) {
              _extractedPartyRawName = result.extractedPartyName;
            }

            // Matched Marathi Shop from selected route
            if (result.matchedShop != null) {
              _selectedShopId = result.matchedShop!.id;
              _matchedShopResult = ShopMatchResult(
                shop: result.matchedShop!,
                score: result.matchScore,
                matchedExplanation: result.matchExplanation ?? '',
              );
              if (_selectedRouteId == null || _selectedRouteId!.isEmpty) {
                _selectedRouteId = result.matchedShop!.routeId;
              }
            }
          }
        });

        if (result.hasAnyExtractedField) {
          QuickAlert.success(context, 'Details extracted from bill. Please verify.');
        } else if (result.errorMessage != null) {
          QuickAlert.info(context, result.errorMessage!);
        }
      }
    } catch (e) {
      debugPrint('Extraction error: $e');
      if (mounted) {
        setState(() {
          _isExtracting = false;
          _ocrStatusText = null;
        });
      }
    }
  }

  Future<void> _attachPickedPhotos(
    List<String> newPhotos, {
    required bool isChitti,
  }) async {
    final clean = newPhotos.where((p) => p.trim().isNotEmpty).toList();
    if (clean.isEmpty || !mounted) return;
    final hadBillPhoto = _photoIsChitti.any((c) => !c);
    // Run AI text extraction ONLY for the very first Bill photo when creating a new bill.
    // Extra Bill photos, all Chitti photos, and Edit-mode attachments save as-is without AI.
    final shouldExtractAi =
        !isChitti && !hadBillPhoto && !_hasExtractedFirstBill && !_isEditing;

    setState(() {
      _photosBase64.addAll(clean);
      _photoIsChitti.addAll(List<bool>.filled(clean.length, isChitti));
      if (shouldExtractAi) {
        _hasExtractedFirstBill = true;
      }
      if (isChitti || hadBillPhoto || _isEditing) {
        _chittiAttachedWithoutAi = true;
      }
    });

    if (shouldExtractAi) {
      await _extractDetailsFromPhoto(clean.first);
    }
  }

  Future<void> _captureBillPhoto({required bool isChitti}) async {
    try {
      final dynamic result = widget.cameraPickerOverride != null
          ? await widget.cameraPickerOverride!()
          : await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const InAppBillCameraScreen(),
                fullscreenDialog: true,
              ),
            );

      if (result != null && mounted) {
        final newPhotos = <String>[
          if (result is List<String>) ...result else if (result is String) result,
        ];
        await _attachPickedPhotos(newPhotos, isChitti: isChitti);
      }
    } catch (e) {
      debugPrint('Error capturing bill photo: $e');
      if (mounted) {
        QuickAlert.error(context, 'Could not open camera: $e');
      }
    }
  }

  Widget _buildCameraPhotoButtons() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ElevatedButton.icon(
          key: const Key('upload_bill_photo_btn'),
          icon: const Icon(Icons.camera_alt_rounded, size: 18),
          label: const Text(
            'Upload Bill',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF0F172A),
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          onPressed: () => _captureBillPhoto(isChitti: false),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const Key('upload_chitti_photo_btn'),
          icon: const Icon(Icons.camera_alt_outlined, size: 18),
          label: const Text(
            'Upload Chitti',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
          ),
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFF1E3A8A),
            side: const BorderSide(color: Color(0xFF93C5FD), width: 1.2),
            backgroundColor: const Color(0xFFEFF6FF),
            padding: const EdgeInsets.symmetric(vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          onPressed: () => _captureBillPhoto(isChitti: true),
        ),
      ],
    );
  }

  String _photoLabelAt(int idx) {
    final isChitti = idx < _photoIsChitti.length ? _photoIsChitti[idx] : idx > 0;
    int count = 0;
    for (int i = 0; i <= idx && i < _photosBase64.length; i++) {
      final entryIsChitti = i < _photoIsChitti.length ? _photoIsChitti[i] : i > 0;
      if (entryIsChitti == isChitti) count++;
    }
    return isChitti ? 'Chitti ($count)' : 'Bill ($count)';
  }

  bool _isChittiPhotoAt(int idx) =>
      idx < _photoIsChitti.length ? _photoIsChitti[idx] : idx > 0;

  int get _firstBillPhotoIndex {
    for (int i = 0; i < _photosBase64.length; i++) {
      if (!_isChittiPhotoAt(i)) return i;
    }
    return -1;
  }

  Future<void> _showOcrSettingsDialog() async {
    final existingKey = await BillOcrService.getApiKey() ?? '';
    final controller = TextEditingController(text: existingKey);
    bool obscure = true;

    if (!mounted) return;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: const [
                        Icon(Icons.auto_awesome, color: AppTheme.primary, size: 20),
                        SizedBox(width: 8),
                        Text(
                          'Bill Scanner & AI Setup',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                        ),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 20),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Fast on-device scanner runs automatically without internet.\nOptionally add a Google Gemini API Key for instant 1-second cloud AI extraction.',
                  style: TextStyle(fontSize: 12.5, color: Colors.grey.shade700, height: 1.4),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: controller,
                  obscureText: obscure,
                  decoration: InputDecoration(
                    labelText: 'Gemini API Key (Optional)',
                    hintText: 'AIzaSy...',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: Icon(obscure ? Icons.visibility_off : Icons.visibility, size: 18),
                          onPressed: () => setModalState(() => obscure = !obscure),
                        ),
                        if (controller.text.isNotEmpty)
                          IconButton(
                            icon: const Icon(Icons.clear, size: 18),
                            onPressed: () => setModalState(() => controller.clear()),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    if (existingKey.isNotEmpty) ...[
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () async {
                            final ok = await confirmDeleteAction(
                              ctx,
                              title: 'Clear Gemini API Key?',
                              message:
                                  'Remove saved Gemini Vision API key and switch back to the on-device scanner?',
                              confirmLabel: 'Clear Key',
                            );
                            if (!ok) return;
                            await BillOcrService.saveApiKey('');
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (mounted) {
                              QuickAlert.info(context, 'AI Key removed. Fast on-device scanner active.');
                            }
                          },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.error,
                            side: const BorderSide(color: AppTheme.error),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          child: const Text('Clear Key'),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      flex: 2,
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.save, size: 18),
                        label: const Text('Save & Apply', style: TextStyle(fontWeight: FontWeight.bold)),
                        onPressed: () async {
                          final key = controller.text.trim();
                          await BillOcrService.saveApiKey(key);
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) {
                            if (key.isNotEmpty) {
                              QuickAlert.success(context, 'AI Key saved! Scans will use Google Gemini Vision.');
                            } else {
                              QuickAlert.info(context, 'Using fast on-device scanner.');
                            }
                          }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0F172A),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Searchable Outlet Picker Dialog / BottomSheet
  void _openSearchableShopPicker(List<ShopModel> shops) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        String query = '';
        return StatefulBuilder(
          builder: (context, setModalState) {
            final filtered = shops.where((s) {
              if (query.isEmpty) return true;
              final q = query.toLowerCase();
              return MarathiSearchHelper.matches(s.name, q) ||
                  s.mobileNumber.contains(q) ||
                  MarathiSearchHelper.matches(s.address, q);
            }).toList();

            return Padding(
              padding: EdgeInsets.only(
                top: 16,
                left: 16,
                right: 16,
                bottom: MediaQuery.of(context).viewInsets.bottom + 16,
              ),
              child: SizedBox(
                height: MediaQuery.of(context).size.height * 0.65,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Select Outlet / Shop',
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      autofocus: true,
                      decoration: InputDecoration(
                        hintText: 'Search outlet by name, phone...',
                        prefixIcon: const Icon(Icons.search, size: 20),
                        isDense: true,
                        filled: true,
                        fillColor: Colors.grey.shade100,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: Colors.grey.shade300),
                        ),
                      ),
                      onChanged: (val) {
                        setModalState(() => query = val);
                      },
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.storefront_outlined, size: 40, color: Colors.blueGrey.shade300),
                                  const SizedBox(height: 8),
                                  Text(
                                    query.isEmpty
                                        ? 'No stores in this beat'
                                        : 'No stores match "$query"',
                                    style: TextStyle(color: Colors.blueGrey.shade600),
                                  ),
                                  const SizedBox(height: 10),
                                  ElevatedButton.icon(
                                    icon: const Icon(Icons.add, size: 16),
                                    label: const Text('Add New Store'),
                                    style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primary),
                                    onPressed: () {
                                      Navigator.pop(ctx);
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => AddShopScreen(initialRouteId: _selectedRouteId),
                                        ),
                                      );
                                    },
                                  ),
                                ],
                              ),
                            )
                          : ListView.separated(
                              itemCount: filtered.length,
                              separatorBuilder: (_, _) => const Divider(height: 1),
                              itemBuilder: (context, idx) {
                                final s = filtered[idx];
                                final isSelected = s.id == _selectedShopId;
                                return ListTile(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  leading: CircleAvatar(
                                    backgroundColor: isSelected ? AppTheme.primary : Colors.grey.shade200,
                                    foregroundColor: isSelected ? Colors.white : Colors.blueGrey.shade800,
                                    child: Text(s.name.isNotEmpty ? s.name[0].toUpperCase() : 'S'),
                                  ),
                                  title: Text(
                                    s.name,
                                    style: TextStyle(
                                      fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                                      color: isSelected ? AppTheme.primary : const Color(0xFF0F172A),
                                    ),
                                  ),
                                  subtitle: Text(
                                    '${s.mobileNumber} • ${s.address}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade600),
                                  ),
                                  trailing: isSelected
                                      ? const Icon(Icons.check_circle, color: AppTheme.primary)
                                      : null,
                                  onTap: () {
                                    setState(() {
                                      _selectedShopId = s.id;
                                    });
                                    if (_selectedRouteId != null) {
                                      _persistDefaults(_selectedRouteId!, s.id);
                                    }
                                    Navigator.pop(ctx);
                                  },
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _savePendingBill() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    if (_selectedRouteId == null || _selectedRouteId!.isEmpty) {
      QuickAlert.error(context, 'Please select a route beat');
      return;
    }

    if (_selectedShopId == null || _selectedShopId!.isEmpty) {
      QuickAlert.error(context, 'Please select an outlet / shop');
      return;
    }

    if (_invoiceDate == null) {
      QuickAlert.error(context, 'Please select Invoice Date');
      return;
    }

    if (_deliveryDate == null) {
      QuickAlert.error(context, 'Please select Delivery Date');
      return;
    }

    final billNo = _billNoController.text.trim();
    final billAmount = _parseOptionalAmount(_billAmountController.text);
    final chittiAmount = _parseOptionalAmount(_chittiAmountController.text);
    if (billAmount == null) {
      QuickAlert.error(context, 'Please enter a valid bill amount');
      return;
    }
    if (chittiAmount == null) {
      QuickAlert.error(context, 'Please enter a valid chitti amount');
      return;
    }
    final amount = ((billAmount + chittiAmount) * 100).round() / 100.0;
    if (amount <= 0) {
      QuickAlert.error(context, 'Please enter a valid bill or chitti amount');
      return;
    }

    setState(() => _isSaving = true);

    try {
      final provider = context.read<CollectionProvider>();
      final shop = provider.getShopById(_selectedShopId!);
      final route = provider.routes.firstWhere(
        (r) => r.id == _selectedRouteId,
        orElse: () => RouteModel(id: _selectedRouteId ?? 'general', name: 'General Route'),
      );

      if (_isEditing) {
        final existing = widget.existingBill!;
        final nextStatus = existing.status == 'awaiting_delivery'
            ? 'awaiting_delivery'
            : (amount > 0 && (amount - existing.collectedAmount) <= 0.50
                  ? 'paid'
                  : (existing.collectedAmount > 0 ? 'partial' : 'pending'));
        final updatedBill = existing.copyWith(
          businessName: _selectedBusiness,
          routeId: route.id,
          routeName: route.name,
          shopId: shop?.id ?? _selectedShopId!,
          shopName: shop?.name ?? existing.shopName,
          invoiceDate: _invoiceDate!,
          deliveryDate: _deliveryDate!,
          billNumber: billNo,
          totalAmount: amount,
          photosBase64: List<String>.from(_photosBase64),
          clearPhoto: _photosBase64.isEmpty,
          status: nextStatus,
        );
        await provider.updatePendingBill(updatedBill);

        if (mounted) {
          final formattedTotal = CurrencyFormatter.format(amount, showDecimals: true);
          if (provider.isBillPendingCloudSync(updatedBill.id)) {
            QuickAlert.info(
              context,
              'Bill No: $billNo ($formattedTotal) updated locally — waiting to sync to cloud/Driver.',
            );
          } else {
            QuickAlert.success(context, 'Bill No: $billNo ($formattedTotal) updated!');
          }
          Navigator.pop(context, updatedBill);
        }
      } else {
        final newPendingBill = PendingBillModel(
          id: _uuid.v4(),
          businessName: _selectedBusiness,
          routeId: route.id,
          routeName: route.name,
          shopId: shop?.id ?? _selectedShopId!,
          shopName: shop?.name ?? 'Unknown Outlet',
          invoiceDate: _invoiceDate!,
          deliveryDate: _deliveryDate!,
          billNumber: billNo,
          totalAmount: amount,
          collectedAmount: 0.0,
          photoBase64: _photosBase64.isNotEmpty ? _photosBase64.first : null,
          photosBase64: _photosBase64,
          status: 'pending',
          createdAt: DateTime.now(),
        );

        await provider.addPendingBill(newPendingBill);
        _persistDefaults(route.id, shop?.id ?? _selectedShopId!);

        if (mounted) {
          final formattedTotal = CurrencyFormatter.format(amount, showDecimals: true);
          final chittiNote = chittiAmount > 0
              ? ' (incl. Chitti ${CurrencyFormatter.format(chittiAmount, showDecimals: true)})'
              : '';
          if (provider.isBillPendingCloudSync(newPendingBill.id)) {
            QuickAlert.info(
              context,
              'Bill No: $billNo ($formattedTotal$chittiNote) saved locally — waiting to sync to cloud/Driver.',
            );
          } else {
            QuickAlert.success(context, 'Bill No: $billNo ($formattedTotal$chittiNote) saved!');
          }
          Navigator.pop(context, newPendingBill);
        }
      }
    } catch (e) {
      if (mounted) {
        QuickAlert.error(context, 'Error saving pending bill: $e');
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final routes = provider.routes;

    // Set initial route if none selected
    if (_selectedRouteId == null && routes.isNotEmpty) {
      if (lastUsedRouteId != null && routes.any((r) => r.id == lastUsedRouteId)) {
        _selectedRouteId = lastUsedRouteId;
      } else {
        _selectedRouteId = routes.first.id;
      }
    }

    final shopsInRoute = provider.getShopsForRoute(_selectedRouteId ?? '');
    if (!_isEditing && _selectedShopId == null && lastUsedShopId != null) {
      if (shopsInRoute.any((s) => s.id == lastUsedShopId)) {
        _selectedShopId = lastUsedShopId;
      }
    }
    if (_selectedShopId != null && !shopsInRoute.any((s) => s.id == _selectedShopId)) {
      _selectedShopId = null;
    }

    final selectedShop = _selectedShopId != null ? provider.getShopById(_selectedShopId!) : null;

    final isPurva = _selectedBusiness == 'Purva Enterprises';
    final firmPrimaryColor = isPurva ? AppTheme.purvaPrimary : AppTheme.manasPrimary;

    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditing ? 'Edit Pending Bill' : 'Add Bill'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.receipt_long_outlined),
            tooltip: 'View Pending Bills',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const PendingBillsListScreen()),
              );
            },
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // FIRM SELECTOR
              const Text(
                'FIRM',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  color: Colors.blueGrey,
                ),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: () {
                          setState(() {
                            _selectedBusiness = 'Purva Enterprises';
                            if (_selectedRouteId == null && lastUsedRouteId != null) {
                              _selectedRouteId = lastUsedRouteId;
                            }
                            if (!_isEditing && _selectedShopId == null && lastUsedShopId != null) {
                              _selectedShopId = lastUsedShopId;
                            }
                          });
                        },
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            color: isPurva ? AppTheme.purvaPrimary : Colors.transparent,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Center(
                            child: Text(
                              'Purva Enterprises',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: isPurva ? Colors.white : AppTheme.purvaText,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: InkWell(
                        onTap: () {
                          setState(() {
                            _selectedBusiness = 'Manas Sales';
                            if (_selectedRouteId == null && lastUsedRouteId != null) {
                              _selectedRouteId = lastUsedRouteId;
                            }
                            if (!_isEditing && _selectedShopId == null && lastUsedShopId != null) {
                              _selectedShopId = lastUsedShopId;
                            }
                          });
                        },
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            color: !isPurva ? AppTheme.manasPrimary : Colors.transparent,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Center(
                            child: Text(
                              'Manas Sales',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: !isPurva ? Colors.white : AppTheme.manasText,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // ROUTE SELECTOR
              const Text(
                'ROUTE',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  color: Colors.blueGrey,
                ),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.border),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    isExpanded: true,
                    value: routes.any((r) => r.id == _selectedRouteId) ? _selectedRouteId : null,
                    hint: const Text('Choose Beat Route'),
                    items: routes.map((r) {
                      final count = provider.getShopsForRoute(r.id).length;
                      return DropdownMenuItem<String>(
                        value: r.id,
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                r.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '$count stores',
                              style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade600),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                    onChanged: (val) {
                      setState(() {
                        _selectedRouteId = val;
                        _selectedShopId = null; // reset outlet on route change
                        if (val != null) {
                          lastUsedRouteId = val;
                          lastUsedShopId = null;
                        }
                      });
                    },
                  ),
                ),
              ),
              const SizedBox(height: 18),

              // BILL PHOTO (CAPTURE & AUTO EXTRACT)
              Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            'BILL PHOTO (${_photosBase64.length})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.5,
                              color: Colors.blueGrey,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        InkWell(
                          onTap: _showOcrSettingsDialog,
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppTheme.primary.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: AppTheme.primary.withValues(alpha: 0.2)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: const [
                                Icon(Icons.auto_awesome, size: 12, color: AppTheme.primary),
                                SizedBox(width: 3),
                                Text(
                                  'AI Setup',
                                  style: TextStyle(fontSize: 10.5, color: AppTheme.primary, fontWeight: FontWeight.bold),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_photosBase64.isNotEmpty)
                    TextButton.icon(
                      icon: const Icon(Icons.delete_sweep_outlined, size: 16, color: AppTheme.error),
                      label: const Text('Clear', style: TextStyle(color: AppTheme.error, fontSize: 12)),
                      onPressed: () => setState(() {
                        _photosBase64.clear();
                        _photoIsChitti.clear();
                        _hasExtractedFirstBill = false;
                        _extractedPartyRawName = null;
                        _matchedShopResult = null;
                        _chittiAttachedWithoutAi = false;
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 8),

              if (_photosBase64.isEmpty) ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildCameraPhotoButtons(),
                      const SizedBox(height: 8),
                      Text(
                        'Camera only • AI scans 1st bill photo only (Chitti skips AI)',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 11, color: Colors.blueGrey.shade600),
                      ),
                    ],
                  ),
                ),
              ] else ...[
                // Photo Preview & Extraction Status
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Extraction in progress indicator
                      if (_isExtracting) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          margin: const EdgeInsets.only(bottom: 10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEFF6FF),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFF3B82F6).withValues(alpha: 0.3)),
                          ),
                          child: Row(
                            children: [
                              const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF2563EB)),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _ocrStatusText ?? 'Extracting bill number, date, amount & party name...',
                                  style: const TextStyle(fontSize: 12, color: Color(0xFF1D4ED8), fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ] else if (_extractedPartyRawName != null || _billNoController.text.isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          margin: const EdgeInsets.only(bottom: 10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFECFDF5),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.3)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.check_circle, size: 16, color: Color(0xFF059669)),
                              const SizedBox(width: 8),
                              const Expanded(
                                child: Text(
                                  'Bill details extracted.',
                                  style: TextStyle(fontSize: 12, color: Color(0xFF065F46), fontWeight: FontWeight.w600),
                                ),
                              ),
                              if (_firstBillPhotoIndex >= 0)
                                TextButton(
                                  style: TextButton.styleFrom(
                                    padding: EdgeInsets.zero,
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: () {
                                    final idx = _firstBillPhotoIndex;
                                    if (idx >= 0 && idx < _photosBase64.length) {
                                      _extractDetailsFromPhoto(_photosBase64[idx]);
                                    }
                                  },
                                  child: const Text(
                                    'Re-scan',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF059669)),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],

                      // Multi-photo horizontal thumbnail strip
                      SizedBox(
                        height: 100,
                        child: ListView.builder(
                          scrollDirection: Axis.horizontal,
                          itemCount: _photosBase64.length,
                          itemBuilder: (ctx, idx) {
                            final photo = _photosBase64[idx];
                            final bytes = _photoBytesCache.putIfAbsent(
                              photo,
                              () => ImageCompressHelper.safeBase64Decode(photo) ?? Uint8List(0),
                            );
                            return Container(
                              width: 85,
                              margin: const EdgeInsets.only(right: 10),
                              child: Stack(
                                children: [
                                  InkWell(
                                    onTap: () {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => FullScreenImageViewer(
                                            imagesBase64: _photosBase64,
                                            initialIndex: idx,
                                            title: 'Bill Photo Preview',
                                            subtitle: 'Photo ${idx + 1} of ${_photosBase64.length}',
                                          ),
                                        ),
                                      );
                                    },
                                    borderRadius: BorderRadius.circular(8),
                                    child: Container(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: Colors.grey.shade300),
                                      ),
                                      clipBehavior: Clip.antiAlias,
                                      child: Column(
                                        children: [
                                          Expanded(
                                            child: Builder(
                                              builder: (_) {
                                                final src = photo.trim();
                                                if (src.startsWith('http://') ||
                                                    src.startsWith('https://')) {
                                                  return Image.network(
                                                    src,
                                                    width: 85,
                                                    fit: BoxFit.cover,
                                                    errorBuilder: (_, _, _) => Container(
                                                      color: Colors.grey.shade200,
                                                      child: const Icon(Icons.broken_image, size: 24),
                                                    ),
                                                  );
                                                }
                                                if (src.startsWith('asset:')) {
                                                  return Image.asset(
                                                    src.substring('asset:'.length),
                                                    width: 85,
                                                    fit: BoxFit.cover,
                                                    errorBuilder: (_, _, _) => Container(
                                                      color: Colors.grey.shade200,
                                                      child: const Icon(Icons.broken_image, size: 24),
                                                    ),
                                                  );
                                                }
                                                return bytes.isNotEmpty
                                                    ? Image.memory(
                                                        bytes,
                                                        width: 85,
                                                        fit: BoxFit.cover,
                                                      )
                                                    : Container(
                                                        color: Colors.grey.shade200,
                                                        child: const Icon(Icons.broken_image, size: 24),
                                                      );
                                              },
                                            ),
                                          ),
                                          Container(
                                            width: double.infinity,
                                            padding: const EdgeInsets.symmetric(vertical: 2),
                                            color: _isChittiPhotoAt(idx)
                                                ? const Color(0xFF1E3A8A)
                                                : const Color(0xFF0F172A),
                                            alignment: Alignment.center,
                                            child: Text(
                                              _photoLabelAt(idx),
                                              style: const TextStyle(
                                                fontSize: 9.5,
                                                color: Colors.white,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    top: 2,
                                    right: 2,
                                    child: GestureDetector(
                                      onTap: () {
                                        setState(() {
                                          _photosBase64.removeAt(idx);
                                          if (idx < _photoIsChitti.length) {
                                            _photoIsChitti.removeAt(idx);
                                          }
                                          if (!_photoIsChitti.any((c) => !c)) {
                                            _hasExtractedFirstBill = false;
                                          }
                                        });
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.all(3),
                                        decoration: const BoxDecoration(
                                          color: Colors.red,
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(
                                          Icons.close,
                                          size: 12,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 10),
                      _buildCameraPhotoButtons(),
                      const SizedBox(height: 6),
                      if (_chittiAttachedWithoutAi)
                        Container(
                          key: const Key('chitti_attached_notice'),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          margin: const EdgeInsets.only(bottom: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEFF6FF),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFFBFDBFE)),
                          ),
                          child: const Row(
                            children: [
                              Icon(Icons.check_circle_outline, size: 13, color: Color(0xFF1D4ED8)),
                              SizedBox(width: 5),
                              Expanded(
                                child: Text(
                                  'Extra bill / Chitti photo saved as-is (AI skipped).',
                                  style: TextStyle(fontSize: 10.5, color: Color(0xFF1E40AF), fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ),
                        ),
                      Text(
                        'Camera only • AI scans 1st bill photo only (Chitti skips AI)',
                        style: TextStyle(fontSize: 10.5, color: Colors.blueGrey.shade600),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 18),

              // OUTLET NAME
              const Text(
                'OUTLET NAME',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  color: Colors.blueGrey,
                ),
              ),
              const SizedBox(height: 8),

              // Outlet selector tile
              InkWell(
                onTap: () => _openSearchableShopPicker(shopsInRoute),
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: selectedShop != null ? firmPrimaryColor : AppTheme.border,
                      width: selectedShop != null ? 1.5 : 1.0,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: firmPrimaryColor.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Center(
                              child: Icon(Icons.storefront, color: firmPrimaryColor, size: 20),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: selectedShop != null
                                ? Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        selectedShop.name,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                          color: Color(0xFF0F172A),
                                        ),
                                      ),
                                      Text(
                                        '${selectedShop.mobileNumber} • ${selectedShop.address}',
                                        style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade600),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  )
                                : Text(
                                    'Select outlet',
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: Colors.blueGrey.shade400,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                          ),
                          const Icon(Icons.arrow_drop_down, color: Colors.blueGrey),
                        ],
                      ),
                      // If party was extracted from bill, show the source info
                      if (_extractedPartyRawName != null && _extractedPartyRawName!.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.amber.shade50,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: Colors.amber.shade300),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.auto_awesome, size: 12, color: Color(0xFFB45309)),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  _matchedShopResult != null && _matchedShopResult!.matchedExplanation.isNotEmpty
                                      ? 'Matched: "$_extractedPartyRawName" (${_matchedShopResult!.matchedExplanation})'
                                      : 'Matched from bill text: "$_extractedPartyRawName"',
                                  style: const TextStyle(fontSize: 11, color: Color(0xFF92400E), fontWeight: FontWeight.w600),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),

              // BILL NUMBER
              const Text(
                'BILL NUMBER',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  color: Colors.blueGrey,
                ),
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _billNoController,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  hintText: isPurva ? 'e.g. PE-5042' : 'e.g. MS-3021',
                  prefixIcon: const Icon(Icons.receipt_outlined, size: 20),
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
                validator: (val) {
                  if (val == null || val.trim().isEmpty) {
                    return 'Please enter bill / invoice number';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 18),

              // BILL DATES
              const Text(
                'BILL DATES',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  color: Colors.blueGrey,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  // Invoice Date
                  Expanded(
                    child: InkWell(
                      onTap: _pickInvoiceDate,
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _invoiceDate != null ? AppTheme.primary : AppTheme.error,
                            width: _invoiceDate != null ? 1.0 : 1.2,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: const [
                                Icon(Icons.calendar_today_outlined, size: 14, color: AppTheme.primary),
                                SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    'Invoice Date *',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.blueGrey),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _invoiceDate != null
                                  ? DateFormat('dd MMM yyyy').format(_invoiceDate!)
                                  : 'Select Date',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: _invoiceDate != null ? const Color(0xFF0F172A) : AppTheme.error,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),

                  // Delivery Date
                  Expanded(
                    child: InkWell(
                      onTap: _pickDeliveryDate,
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _deliveryDate != null ? AppTheme.secondary : AppTheme.error,
                            width: _deliveryDate != null ? 1.0 : 1.2,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: const [
                                Icon(Icons.local_shipping_outlined, size: 14, color: AppTheme.secondary),
                                SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    'Delivery Date *',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.blueGrey),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _deliveryDate != null
                                  ? DateFormat('dd MMM yyyy').format(_deliveryDate!)
                                  : 'Select Date',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: _deliveryDate != null ? const Color(0xFF0F172A) : AppTheme.error,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              // BILL AMOUNT (Main Invoice)
              const Text(
                'BILL AMOUNT (₹)',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  color: Colors.blueGrey,
                ),
              ),
              const SizedBox(height: 8),
              _buildAmountInputField(
                fieldKey: const Key('add_bill_amount_field'),
                controller: _billAmountController,
                accentColor: firmPrimaryColor,
                validator: (val) {
                  if (val != null && val.trim().isNotEmpty) {
                    if (_parseOptionalAmount(val) == null) {
                      return 'Please enter a valid bill amount';
                    }
                  }
                  if (_computedTotalAmount <= 0) {
                    return 'Please enter bill amount or chitti amount';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 18),

              // CHITTI AMOUNT (Rough Bill - added automatically to Total)
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    'CHITTI AMOUNT (₹)',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.5,
                      color: Colors.blueGrey,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.amber.shade50,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Colors.amber.shade300),
                    ),
                    child: const Text(
                      'Optional',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFB45309),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _buildAmountInputField(
                fieldKey: const Key('add_bill_chitti_field'),
                controller: _chittiAmountController,
                accentColor: const Color(0xFFB45309),
                validator: (val) {
                  if (val != null && val.trim().isNotEmpty && _parseOptionalAmount(val) == null) {
                    return 'Please enter a valid chitti amount';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 18),

              // TOTAL BILL AMOUNT (Bill Amount + Chitti Amount)
              Container(
                key: const Key('add_bill_total_display'),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                decoration: BoxDecoration(
                  color: firmPrimaryColor.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: firmPrimaryColor.withValues(alpha: 0.35),
                    width: 1.2,
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Total Bill',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF334155),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _chittiAmountValue > 0
                                ? 'Bill ${CurrencyFormatter.format(_billAmountValue, showDecimals: true)} + Chitti ${CurrencyFormatter.format(_chittiAmountValue, showDecimals: true)}'
                                : 'Bill + Chitti',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: _chittiAmountValue > 0
                                  ? firmPrimaryColor
                                  : Colors.blueGrey.shade600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                          CurrencyFormatter.format(_computedTotalAmount, showDecimals: true),
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            color: firmPrimaryColor,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
      bottomNavigationBar: Container(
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
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: ElevatedButton.icon(
              icon: _isSaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2,
                      ),
                    )
                  : const Icon(Icons.check_circle_outline, size: 20),
              label: Text(
                _isSaving
                    ? 'Saving...'
                    : (_isEditing
                          ? 'Update Pending Bill'
                          : 'Save Pending Bill'),
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 15,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: firmPrimaryColor,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                elevation: 2,
              ),
              onPressed: _isSaving ? null : _savePendingBill,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAmountInputField({
    required Key fieldKey,
    required TextEditingController controller,
    required Color accentColor,
    required String? Function(String?) validator,
  }) {
    return TextFormField(
      key: fieldKey,
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      style: const TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w800,
        color: Color(0xFF0F172A),
      ),
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        prefixText: '₹ ',
        prefixStyle: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w800,
          color: accentColor,
        ),
        hintText: '0.00',
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      ),
      validator: validator,
    );
  }
}
