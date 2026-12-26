import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../models/erp_billing_models.dart';
import '../models/route_model.dart';
import '../models/shop_model.dart';
import '../providers/collection_provider.dart';
import '../services/gst_ocr_service.dart';
import '../services/location_service.dart';
import '../services/name_transliteration_service.dart';
import '../services/store_photo_ocr_service.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/theme.dart';
import '../widgets/in_app_bill_camera_screen.dart';
import '../widgets/store_photo_thumbnail.dart';
import 'add_route_dialog.dart';

class AddShopScreen extends StatefulWidget {
  final String? initialRouteId;
  final ShopModel? existingShop;
  final bool allowDeleteShop;

  @visibleForTesting
  final Future<String?> Function()? testPhotoCapturer;

  @visibleForTesting
  final Future<String?> Function()? testStorePhotoCapturer;

  const AddShopScreen({
    super.key,
    this.initialRouteId,
    this.existingShop,
    this.allowDeleteShop = true,
    this.testPhotoCapturer,
    this.testStorePhotoCapturer,
  });

  @override
  State<AddShopScreen> createState() => _AddShopScreenState();
}

class _AddShopScreenState extends State<AddShopScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _englishNameController = TextEditingController();
  final _mobileController = TextEditingController();
  final _addressController = TextEditingController();
  final _locationUrlController = TextEditingController();
  final _gstinController = TextEditingController();
  final _panController = TextEditingController();
  final ImagePicker _picker = ImagePicker();

  double? _detectedLatitude;
  double? _detectedLongitude;
  bool _isFetchingLocation = false;

  String? _selectedRouteId;
  bool _isSaving = false;
  bool _englishNameInitialized = false;

  // Bidirectional English <-> Marathi auto-conversion state
  bool _isSyncingNames = false;
  bool _autoFilledMarathi = false;
  bool _autoFilledEnglish = false;
  bool _isRefiningTransliteration = false;
  Timer? _aiTranslitDebounce;

  // Store signboard photo OCR state
  bool _isExtractingStorePhoto = false;
  String? _storePhotoBase64;
  String? _storePhotoStatusMessage;
  bool _storePhotoStatusIsError = false;

  // GST registration & photo OCR state
  bool _isGstRegistered = false;
  bool _isExtractingGst = false;
  String? _gstPhotoBase64;
  String? _gstStatusMessage;
  bool _gstStatusIsError = false;
  String? _detectedGstState;
  bool _isValidGstin = false;

  @override
  void initState() {
    super.initState();
    if (widget.existingShop != null) {
      final s = widget.existingShop!;
      _nameController.text = s.name;
      _mobileController.text = s.mobileNumber;
      _addressController.text = s.address;
      _locationUrlController.text = s.locationUrl ?? (s.mapsUrl ?? '');
      _detectedLatitude = s.latitude;
      _detectedLongitude = s.longitude;
      _selectedRouteId = s.routeId;
      if (s.hasStorePhoto) {
        _storePhotoBase64 = s.storePhoto;
        _storePhotoStatusMessage = 'Saved store photo • Tap photo to view';
      }
      _isGstRegistered = s.isGstRegistered || s.gstin.trim().isNotEmpty;
      if (_isGstRegistered) {
        _gstinController.text = s.gstin.trim().toUpperCase();
        _panController.text = s.panNo.trim().toUpperCase();
        _refreshGstMetaFromController(overwritePan: false);
      }
    } else {
      _selectedRouteId = widget.initialRouteId;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_englishNameInitialized || widget.existingShop == null) return;
    final shop = widget.existingShop!;
    final provider = context.read<CollectionProvider>();
    _isSyncingNames = true;
    final existingOverride = provider.englishNameOverrideFor(shop.name);
    if (existingOverride.isNotEmpty) {
      _englishNameController.text = existingOverride;
    } else if (MarathiSearchHelper.hasDevanagari(shop.name)) {
      _englishNameController.text = NameTransliterationService.toEnglishInstant(
        shop.name,
      );
      _autoFilledEnglish = true;
    } else {
      _englishNameController.text = shop.name;
    }
    if (_isGstRegistered && _gstinController.text.trim().isEmpty) {
      final ledger = provider.findLedgerForShop(shop);
      if (ledger != null && ledger.gstin.trim().isNotEmpty) {
        _gstinController.text = ledger.gstin.trim().toUpperCase();
        if (_panController.text.trim().isEmpty &&
            ledger.panNo.trim().isNotEmpty) {
          _panController.text = ledger.panNo.trim().toUpperCase();
        }
        _refreshGstMetaFromController(overwritePan: false);
      }
    }
    _isSyncingNames = false;
    _englishNameInitialized = true;
  }

  @override
  void dispose() {
    _aiTranslitDebounce?.cancel();
    _nameController.dispose();
    _englishNameController.dispose();
    _mobileController.dispose();
    _addressController.dispose();
    _locationUrlController.dispose();
    _gstinController.dispose();
    _panController.dispose();
    super.dispose();
  }

  void _onMarathiNameChanged(String value) {
    if (_isSyncingNames) return;
    _aiTranslitDebounce?.cancel();
    _autoFilledMarathi = false;

    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      if (_autoFilledEnglish) {
        _isSyncingNames = true;
        _englishNameController.clear();
        _isSyncingNames = false;
        _autoFilledEnglish = false;
      }
      if (mounted) setState(() => _isRefiningTransliteration = false);
      return;
    }

    if (MarathiSearchHelper.hasDevanagari(trimmed)) {
      if (_englishNameController.text.trim().isEmpty || _autoFilledEnglish) {
        final instantEn = NameTransliterationService.toEnglishInstant(trimmed);
        _isSyncingNames = true;
        _englishNameController.text = instantEn;
        _isSyncingNames = false;
        _autoFilledEnglish = true;
        _scheduleAiTransliteration(
          sourceText: trimmed,
          toMarathi: false,
          expectedAutoTarget: instantEn,
        );
      }
    }
    if (mounted) setState(() {});
  }

  void _onEnglishNameChanged(String value) {
    if (_isSyncingNames) return;
    _aiTranslitDebounce?.cancel();
    _autoFilledEnglish = false;

    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      if (_autoFilledMarathi) {
        _isSyncingNames = true;
        _nameController.clear();
        _isSyncingNames = false;
        _autoFilledMarathi = false;
      }
      if (mounted) setState(() => _isRefiningTransliteration = false);
      return;
    }

    if (_nameController.text.trim().isEmpty || _autoFilledMarathi) {
      final instantMr = NameTransliterationService.toMarathiInstant(trimmed);
      _isSyncingNames = true;
      _nameController.text = instantMr;
      _isSyncingNames = false;
      _autoFilledMarathi = true;
      _scheduleAiTransliteration(
        sourceText: trimmed,
        toMarathi: true,
        expectedAutoTarget: instantMr,
      );
    }
    if (mounted) setState(() {});
  }

  void _scheduleAiTransliteration({
    required String sourceText,
    required bool toMarathi,
    required String expectedAutoTarget,
  }) {
    _aiTranslitDebounce?.cancel();
    _aiTranslitDebounce = Timer(const Duration(milliseconds: 550), () async {
      if (!mounted) return;
      setState(() => _isRefiningTransliteration = true);
      final refined = await NameTransliterationService.refineWithAi(
        text: sourceText,
        toMarathi: toMarathi,
      );
      if (!mounted) return;
      setState(() => _isRefiningTransliteration = false);
      if (refined == null || refined.trim().isEmpty) return;

      if (toMarathi) {
        if (_englishNameController.text.trim() != sourceText) return;
        if (!_autoFilledMarathi ||
            _nameController.text.trim() != expectedAutoTarget) {
          return;
        }
        _isSyncingNames = true;
        _nameController.text = refined.trim();
        _isSyncingNames = false;
      } else {
        if (_nameController.text.trim() != sourceText) return;
        if (!_autoFilledEnglish ||
            _englishNameController.text.trim() != expectedAutoTarget) {
          return;
        }
        _isSyncingNames = true;
        _englishNameController.text = refined.trim();
        _isSyncingNames = false;
      }
    });
  }

  Future<void> _convertEnglishToMarathiExplicit() async {
    final en = _englishNameController.text.trim();
    if (en.isEmpty) return;
    _aiTranslitDebounce?.cancel();
    final instantMr = NameTransliterationService.toMarathiInstant(en);
    _isSyncingNames = true;
    _nameController.text = instantMr;
    _isSyncingNames = false;
    _autoFilledMarathi = true;
    setState(() => _isRefiningTransliteration = true);
    final aiMr = await NameTransliterationService.refineWithAi(
      text: en,
      toMarathi: true,
    );
    if (!mounted) return;
    setState(() => _isRefiningTransliteration = false);
    if (aiMr != null &&
        aiMr.trim().isNotEmpty &&
        _englishNameController.text.trim() == en &&
        _autoFilledMarathi) {
      _isSyncingNames = true;
      _nameController.text = aiMr.trim();
      _isSyncingNames = false;
    }
  }

  Future<void> _convertMarathiToEnglishExplicit() async {
    final mr = _nameController.text.trim();
    if (mr.isEmpty) return;
    _aiTranslitDebounce?.cancel();
    if (!MarathiSearchHelper.hasDevanagari(mr)) {
      // User typed English inside the Marathi box -> move English to English box
      // and place accurate Marathi into the Marathi box.
      final instantMr = NameTransliterationService.toMarathiInstant(mr);
      _isSyncingNames = true;
      _englishNameController.text = mr;
      _nameController.text = instantMr;
      _isSyncingNames = false;
      _autoFilledMarathi = true;
      _autoFilledEnglish = false;
      setState(() {});
      _scheduleAiTransliteration(
        sourceText: mr,
        toMarathi: true,
        expectedAutoTarget: instantMr,
      );
      return;
    }

    final instantEn = NameTransliterationService.toEnglishInstant(mr);
    _isSyncingNames = true;
    _englishNameController.text = instantEn;
    _isSyncingNames = false;
    _autoFilledEnglish = true;
    setState(() => _isRefiningTransliteration = true);
    final aiEn = await NameTransliterationService.refineWithAi(
      text: mr,
      toMarathi: false,
    );
    if (!mounted) return;
    setState(() => _isRefiningTransliteration = false);
    if (aiEn != null &&
        aiEn.trim().isNotEmpty &&
        _nameController.text.trim() == mr &&
        _autoFilledEnglish) {
      _isSyncingNames = true;
      _englishNameController.text = aiEn.trim();
      _isSyncingNames = false;
    }
  }

  void _refreshGstMetaFromController({bool overwritePan = true}) {
    final rawGst = _gstinController.text.trim().toUpperCase();
    final parsed = TallyGstUtils.parseGstin(rawGst);
    if (parsed.pan != null &&
        parsed.pan!.length == 10 &&
        (overwritePan || _panController.text.trim().isEmpty)) {
      _panController.text = parsed.pan!;
    }
    _detectedGstState = parsed.state;
    _isValidGstin = parsed.valid;
  }

  void _onGstinChanged(String value) {
    final upper = value.toUpperCase();
    if (upper != value) {
      final sel = _gstinController.selection;
      _gstinController.value = TextEditingValue(text: upper, selection: sel);
    }
    setState(() {
      _refreshGstMetaFromController(overwritePan: true);
    });
  }

  Future<String?> _captureOrPickPhoto({
    required bool fromGallery,
    Future<String?> Function()? testCapturer,
  }) async {
    if (testCapturer != null) {
      return testCapturer();
    }
    if (fromGallery) {
      final picked = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );
      if (picked == null) return null;
      final bytes = await picked.readAsBytes();
      return bytes.isEmpty ? null : base64Encode(bytes);
    }
    final photos = await Navigator.of(context).push<List<String>>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) =>
            const InAppBillCameraScreen(cameraOnly: false, singlePhoto: true),
      ),
    );
    if (photos != null && photos.isNotEmpty) {
      return photos.first;
    }
    return null;
  }

  Future<void> _captureStorePhoto({bool fromGallery = false}) async {
    if (_isExtractingStorePhoto || _isSaving) return;
    try {
      final b64 = await _captureOrPickPhoto(
        fromGallery: fromGallery,
        testCapturer: widget.testStorePhotoCapturer,
      );
      if (b64 == null || b64.trim().isEmpty || !mounted) return;
      await _processStorePhoto(b64);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _storePhotoStatusMessage = 'Could not select store photo: $e';
        _storePhotoStatusIsError = true;
      });
    }
  }

  Future<void> _processStorePhoto(String base64Image) async {
    _aiTranslitDebounce?.cancel();
    final originalMarathi = _nameController.text;
    final originalEnglish = _englishNameController.text;
    setState(() {
      _storePhotoBase64 = base64Image;
      _isExtractingStorePhoto = true;
      _storePhotoStatusMessage = 'Extracting store name from photo...';
      _storePhotoStatusIsError = false;
    });

    StorePhotoOcrResult result;
    try {
      result = await StorePhotoOcrService.extract(
        base64Image,
      ).timeout(const Duration(seconds: 30));
    } catch (_) {
      result = const StorePhotoOcrResult(
        success: false,
        errorMessage:
            'Photo attached. Could not read the name. Enter it manually and save the outlet.',
      );
    }
    if (!mounted) return;

    final nameWasEdited =
        _nameController.text != originalMarathi ||
        _englishNameController.text != originalEnglish;
    setState(() {
      _isExtractingStorePhoto = false;
      if (result.hasAnyName && nameWasEdited) {
        _storePhotoStatusIsError = false;
        _storePhotoStatusMessage =
            'Photo attached. Your edited store name has been kept.';
      } else if (result.hasAnyName) {
        final rawEn = result.storeNameEnglish?.trim() ?? '';
        final rawMr = result.storeNameMarathi?.trim() ?? '';
        final resolvedMr = rawMr.isNotEmpty
            ? rawMr
            : NameTransliterationService.toMarathiInstant(rawEn);
        final resolvedEn = rawEn.isNotEmpty
            ? rawEn
            : NameTransliterationService.toEnglishInstant(resolvedMr);

        _isSyncingNames = true;
        if (resolvedMr.isNotEmpty) _nameController.text = resolvedMr;
        if (resolvedEn.isNotEmpty) _englishNameController.text = resolvedEn;
        _isSyncingNames = false;
        _autoFilledMarathi = rawMr.isEmpty;
        _autoFilledEnglish = rawEn.isEmpty;
        _storePhotoStatusIsError = false;
        _storePhotoStatusMessage = 'Extracted: $resolvedMr ($resolvedEn)';
      } else {
        _storePhotoStatusIsError = true;
        _storePhotoStatusMessage =
            result.errorMessage ??
            'Could not extract store name from photo. Enter manually.';
      }
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.hasAnyName && !nameWasEdited
              ? 'Store name extracted! Verify and continue.'
              : (_storePhotoStatusMessage ??
                    'Could not extract store name from photo.'),
        ),
        backgroundColor: result.hasAnyName
            ? const Color(0xFF10B981)
            : AppTheme.balanceDueColor,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _captureGstPhoto({bool fromGallery = false}) async {
    if (_isExtractingGst) return;
    try {
      final b64 = await _captureOrPickPhoto(
        fromGallery: fromGallery,
        testCapturer: widget.testPhotoCapturer,
      );
      if (b64 == null || b64.trim().isEmpty || !mounted) return;
      await _processGstPhoto(b64);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _gstStatusMessage = 'Could not select photo: $e';
        _gstStatusIsError = true;
      });
    }
  }

  Future<void> _processGstPhoto(String base64Image) async {
    setState(() {
      _gstPhotoBase64 = base64Image;
      _isExtractingGst = true;
      _gstStatusMessage = 'Extracting GST No & PAN from photo...';
      _gstStatusIsError = false;
    });

    final result = await GstOcrService.extract(base64Image);
    if (!mounted) return;

    setState(() {
      _isExtractingGst = false;
      if (result.gstin != null && result.gstin!.isNotEmpty) {
        _gstinController.text = result.gstin!.toUpperCase();
        _refreshGstMetaFromController(overwritePan: true);
      }
      if (result.panNo != null && result.panNo!.isNotEmpty) {
        _panController.text = result.panNo!.toUpperCase();
      }
      if (result.hasAnyField) {
        _gstStatusIsError = false;
        final parts = <String>[
          if (result.gstin != null && result.gstin!.isNotEmpty)
            'GSTIN: ${result.gstin}',
          if (_panController.text.trim().isNotEmpty)
            'PAN: ${_panController.text.trim()}',
          ?_detectedGstState,
        ];
        _gstStatusMessage = 'Extracted ${parts.join(' • ')}';
      } else {
        _gstStatusIsError = true;
        _gstStatusMessage =
            result.errorMessage ??
            'Could not extract GST No from photo. Please check or enter manually.';
      }
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.hasAnyField
              ? 'GST & PAN extracted! Verify details and tap Save.'
              : (_gstStatusMessage ?? 'Could not read GST No from photo.'),
        ),
        backgroundColor: result.hasAnyField
            ? const Color(0xFF10B981)
            : AppTheme.balanceDueColor,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _fetchCurrentLocation() async {
    setState(() => _isFetchingLocation = true);
    final fix = await LocationService.getCurrentLocationWithStatus();
    setState(() => _isFetchingLocation = false);

    if (fix.hasLocation) {
      final lat = fix.latitude!;
      final lng = fix.longitude!;
      _detectedLatitude = lat;
      _detectedLongitude = lng;
      _locationUrlController.text = LocationService.buildMapsUrl(lat, lng);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(
                  Icons.check_circle_outline,
                  color: Colors.white,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Text(
                  'GPS Location captured (${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)})!',
                ),
              ],
            ),
            backgroundColor: const Color(0xFF10B981),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              fix.errorMessage ??
                  'Could not access current GPS location. You can paste a Google Maps link or add it later.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _deleteShop() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: AppTheme.balanceDueColor),
            SizedBox(width: 8),
            Text('Delete Store?'),
          ],
        ),
        content: Text(
          'Are you sure you want to delete "${widget.existingShop!.name}"?\nThis action cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.balanceDueColor,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Delete Store',
              style: TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      final provider = context.read<CollectionProvider>();
      await provider.deleteShop(widget.existingShop!.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Store "${widget.existingShop!.name}" deleted.'),
            backgroundColor: AppTheme.balanceDueColor,
          ),
        );
        Navigator.pop(context);
      }
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    if (_selectedRouteId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select or create a beat route first'),
        ),
      );
      return;
    }

    setState(() => _isSaving = true);
    final provider = context.read<CollectionProvider>();
    final route = provider.routes.firstWhere(
      (r) => r.id == _selectedRouteId,
      orElse: () => RouteModel(id: _selectedRouteId!, name: 'General'),
    );

    final locText = _locationUrlController.text.trim();
    final cleanGstin = _isGstRegistered
        ? _gstinController.text.trim().toUpperCase()
        : '';
    var cleanPan = _isGstRegistered
        ? _panController.text.trim().toUpperCase()
        : '';
    if (_isGstRegistered && cleanPan.isEmpty && cleanGstin.length >= 12) {
      cleanPan = cleanGstin.substring(2, 12);
    }

    if (widget.existingShop != null) {
      final updatedShop = widget.existingShop!.copyWith(
        name: _nameController.text.trim(),
        routeId: route.id,
        routeName: route.name,
        mobileNumber: _mobileController.text.trim(),
        address: _addressController.text.trim(),
        locationUrl: locText.isEmpty ? null : locText,
        latitude: _detectedLatitude,
        longitude: _detectedLongitude,
        isGstRegistered: _isGstRegistered,
        gstin: cleanGstin,
        panNo: cleanPan,
        storePhoto: _storePhotoBase64?.trim(),
        clearStorePhoto:
            _storePhotoBase64 == null || _storePhotoBase64!.trim().isEmpty,
      );
      await provider.updateShop(updatedShop);
      if (_englishNameController.text.trim().isNotEmpty &&
          _englishNameController.text.trim() != updatedShop.name) {
        await provider.saveEnglishNameOverride(
          sourceName: updatedShop.name,
          englishName: _englishNameController.text.trim(),
        );
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Store "${updatedShop.name}" updated successfully!'),
            backgroundColor: AppTheme.secondary,
          ),
        );
        Navigator.pop(context, updatedShop);
      }
    } else {
      final newShop = await provider.addShop(
        name: _nameController.text.trim(),
        routeId: route.id,
        routeName: route.name,
        mobileNumber: _mobileController.text.trim(),
        address: _addressController.text.trim(),
        locationUrl: locText.isEmpty ? null : locText,
        latitude: _detectedLatitude,
        longitude: _detectedLongitude,
        isGstRegistered: _isGstRegistered,
        gstin: cleanGstin,
        panNo: cleanPan,
        storePhoto: _storePhotoBase64?.trim(),
      );
      if (_englishNameController.text.trim().isNotEmpty &&
          _englishNameController.text.trim() != newShop.name) {
        await provider.saveEnglishNameOverride(
          sourceName: newShop.name,
          englishName: _englishNameController.text.trim(),
        );
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Store "${newShop.name}" added to ${route.name}!'),
            backgroundColor: AppTheme.secondary,
          ),
        );
        Navigator.pop(context, newShop);
      }
    }
  }

  Widget _buildGstRegistrationOption({
    required Key key,
    required String label,
    required String subtitle,
    required IconData icon,
    required bool selected,
    required Color activeColor,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
          decoration: BoxDecoration(
            color: selected
                ? activeColor.withValues(alpha: 0.1)
                : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? activeColor : AppTheme.border,
              width: selected ? 1.8 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Icon(
                selected ? Icons.radio_button_checked : Icons.radio_button_off,
                size: 18,
                color: selected ? activeColor : Colors.blueGrey.shade400,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Icon(
                          icon,
                          size: 14,
                          color: selected ? activeColor : Colors.blueGrey,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                              color: selected
                                  ? activeColor
                                  : const Color(0xFF0F172A),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: Colors.blueGrey.shade600,
                      ),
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

  Widget _buildPhotoExtractBox({
    required IconData titleIcon,
    required String title,
    required String subtitle,
    required String primaryButtonLabel,
    required Key primaryButtonKey,
    required Key galleryButtonKey,
    required bool isBusy,
    required String? photoBase64,
    required String? statusMessage,
    required bool statusIsError,
    required IconData fallbackThumbIcon,
    required VoidCallback onCapture,
    required VoidCallback onPickGallery,
    required VoidCallback onClear,
  }) {
    final hasPhotoSource = photoBase64 != null && photoBase64.trim().isNotEmpty;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF0F7FF),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFBFDBFE)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(titleIcon, size: 17, color: const Color(0xFF15429E)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
              if (photoBase64 != null)
                TextButton(
                  onPressed: isBusy ? null : onClear,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('Clear', style: TextStyle(fontSize: 11.5)),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: TextStyle(fontSize: 11.5, color: Colors.blueGrey.shade700),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: ElevatedButton.icon(
                  key: primaryButtonKey,
                  onPressed: isBusy ? null : onCapture,
                  icon: isBusy
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.camera_alt_outlined, size: 17),
                  label: Text(
                    isBusy ? 'Extracting...' : primaryButtonLabel,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF15429E),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: OutlinedButton.icon(
                  key: galleryButtonKey,
                  onPressed: isBusy ? null : onPickGallery,
                  icon: const Icon(Icons.photo_library_outlined, size: 16),
                  label: const Text(
                    'Gallery',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF15429E),
                    side: const BorderSide(color: Color(0xFF15429E)),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (hasPhotoSource) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                StorePhotoThumbnail(
                  photoSource: photoBase64,
                  width: 56,
                  height: 56,
                  viewerTitle: title,
                  viewerSubtitle: _nameController.text.trim().isNotEmpty
                      ? _nameController.text.trim()
                      : null,
                  fallback: Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: const Color(0xFFE2E8F0),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      fallbackThumbIcon,
                      color: const Color(0xFF15429E),
                      size: 24,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    statusMessage ?? 'Photo attached • Tap photo to view',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: statusIsError
                          ? AppTheme.balanceDueColor
                          : const Color(0xFF15803D),
                    ),
                  ),
                ),
              ],
            ),
          ] else if (statusMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              statusMessage,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: statusIsError
                    ? AppTheme.balanceDueColor
                    : const Color(0xFF15803D),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildGstSectionCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'GST REGISTRATION *',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 11,
                letterSpacing: 0.8,
                color: Colors.blueGrey,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                _buildGstRegistrationOption(
                  key: const ValueKey('shop_gst_unregistered_option'),
                  label: 'Unregistered',
                  subtitle: 'No GST number',
                  icon: Icons.store_outlined,
                  selected: !_isGstRegistered,
                  activeColor: const Color(0xFF475569),
                  onTap: () {
                    setState(() {
                      _isGstRegistered = false;
                    });
                  },
                ),
                const SizedBox(width: 10),
                _buildGstRegistrationOption(
                  key: const ValueKey('shop_gst_registered_option'),
                  label: 'Registered',
                  subtitle: 'Has GSTIN / PAN',
                  icon: Icons.verified_outlined,
                  selected: _isGstRegistered,
                  activeColor: const Color(0xFF15429E),
                  onTap: () {
                    setState(() {
                      _isGstRegistered = true;
                    });
                  },
                ),
              ],
            ),
            if (_isGstRegistered) ...[
              const SizedBox(height: 14),
              _buildPhotoExtractBox(
                titleIcon: Icons.document_scanner_outlined,
                title: 'Scan GST Certificate / Board Photo',
                subtitle:
                    'Click a photo of the GST number to automatically extract GSTIN & PAN.',
                primaryButtonLabel: 'Add GST Photo',
                primaryButtonKey: const ValueKey('shop_gst_photo_btn'),
                galleryButtonKey: const ValueKey('shop_gst_gallery_btn'),
                isBusy: _isExtractingGst,
                photoBase64: _gstPhotoBase64,
                statusMessage: _gstStatusMessage,
                statusIsError: _gstStatusIsError,
                fallbackThumbIcon: Icons.receipt_long_outlined,
                onCapture: () => _captureGstPhoto(),
                onPickGallery: () => _captureGstPhoto(fromGallery: true),
                onClear: () {
                  setState(() {
                    _gstPhotoBase64 = null;
                    _gstStatusMessage = null;
                  });
                },
              ),
              const SizedBox(height: 14),
              TextFormField(
                key: const ValueKey('shop_gstin_field'),
                controller: _gstinController,
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')),
                  LengthLimitingTextInputFormatter(15),
                ],
                decoration: InputDecoration(
                  labelText: 'GST Number (GSTIN) *',
                  hintText: 'e.g. 27AABCU9603R1ZM',
                  prefixIcon: const Icon(Icons.receipt_long_outlined, size: 20),
                  suffixIcon: _isValidGstin
                      ? const Icon(
                          Icons.verified,
                          color: Color(0xFF16A34A),
                          size: 20,
                        )
                      : null,
                ),
                onChanged: _onGstinChanged,
                validator: (val) {
                  if (!_isGstRegistered) return null;
                  final clean = (val ?? '').trim().toUpperCase();
                  if (clean.isEmpty) {
                    return 'Please enter GST No or extract from GST photo';
                  }
                  if (!TallyGstUtils.parseGstin(clean).valid) {
                    return 'Enter valid 15-char GSTIN (e.g. 27AABCU9603R1ZM)';
                  }
                  return null;
                },
              ),
              if (_detectedGstState != null) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(
                      _isValidGstin
                          ? Icons.check_circle_outline
                          : Icons.info_outline,
                      size: 14,
                      color: _isValidGstin
                          ? const Color(0xFF15803D)
                          : Colors.blueGrey,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      'State: $_detectedGstState${_isValidGstin ? ' • Valid GSTIN' : ''}',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: _isValidGstin
                            ? const Color(0xFF15803D)
                            : Colors.blueGrey.shade700,
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              TextFormField(
                key: const ValueKey('shop_pan_field'),
                controller: _panController,
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')),
                  LengthLimitingTextInputFormatter(10),
                ],
                decoration: const InputDecoration(
                  labelText: 'PAN Number (Auto from GSTIN)',
                  hintText: 'e.g. AABCU9603R',
                  helperText:
                      'Automatically extracted from GST No and saved with outlet',
                  prefixIcon: Icon(Icons.badge_outlined, size: 20),
                ),
                validator: (val) {
                  if (!_isGstRegistered) return null;
                  final clean = (val ?? '').trim().toUpperCase();
                  if (clean.isEmpty) return null;
                  if (!RegExp(r'^[A-Z]{5}[0-9]{4}[A-Z]$').hasMatch(clean)) {
                    return 'Enter valid 10-char PAN (e.g. AABCU9603R)';
                  }
                  return null;
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final routes = provider.routes;

    if (_selectedRouteId == null && routes.isNotEmpty) {
      _selectedRouteId = routes.first.id;
    }

    final isEdit = widget.existingShop != null;
    final showLatinConvertHint =
        _nameController.text.trim().isNotEmpty &&
        !MarathiSearchHelper.hasDevanagari(_nameController.text) &&
        _englishNameController.text.trim().isEmpty;

    return Scaffold(
      appBar: AppBar(
        title: Text(isEdit ? 'Edit Outlet' : 'Add Outlet'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'Back',
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          if (isEdit && widget.allowDeleteShop)
            IconButton(
              icon: const Icon(
                Icons.delete_outline,
                color: AppTheme.balanceDueColor,
              ),
              tooltip: 'Delete Store',
              onPressed: _isSaving ? null : _deleteShop,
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
              // Route Selection Card
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Expanded(
                            child: Text(
                              'ASSIGN TO SALES BEAT / ROUTE *',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 11,
                                letterSpacing: 0.8,
                                color: Colors.blueGrey,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          InkWell(
                            onTap: () async {
                              final newRoute = await showDialog<RouteModel>(
                                context: context,
                                builder: (ctx) => const AddRouteDialog(),
                              );
                              if (newRoute != null) {
                                setState(() {
                                  _selectedRouteId = newRoute.id;
                                });
                              }
                            },
                            child: Row(
                              children: const [
                                Icon(
                                  Icons.add,
                                  size: 14,
                                  color: AppTheme.secondary,
                                ),
                                SizedBox(width: 4),
                                Text(
                                  'New Beat',
                                  style: TextStyle(
                                    color: AppTheme.secondary,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (routes.isEmpty)
                        const Text(
                          'No routes created yet. Click "+ New Beat" to create one (e.g. Chakan).',
                          style: TextStyle(
                            color: AppTheme.balanceDueColor,
                            fontSize: 13,
                          ),
                        )
                      else
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          key: ValueKey(
                            routes.any((r) => r.id == _selectedRouteId)
                                ? _selectedRouteId
                                : 'none',
                          ),
                          initialValue:
                              routes.any((r) => r.id == _selectedRouteId)
                              ? _selectedRouteId
                              : null,
                          decoration: const InputDecoration(
                            prefixIcon: Icon(Icons.alt_route, size: 20),
                            labelText: 'Beat Route',
                          ),
                          items: routes.map((r) {
                            return DropdownMenuItem<String>(
                              value: r.id,
                              child: Text(
                                '${r.name} (${provider.getShopsForRoute(r.id).length} registered stores)',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            );
                          }).toList(),
                          onChanged: (val) {
                            setState(() {
                              _selectedRouteId = val;
                            });
                          },
                          validator: (val) =>
                              val == null ? 'Please select a beat' : null,
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // Shop Details Card
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'STORE / CUSTOMER PROFILE',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 11,
                              letterSpacing: 0.8,
                              color: Colors.blueGrey,
                            ),
                          ),
                          if (_isRefiningTransliteration)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: const [
                                SizedBox(
                                  width: 11,
                                  height: 11,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.8,
                                  ),
                                ),
                                SizedBox(width: 5),
                                Text(
                                  'Auto-converting...',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF15429E),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      _buildPhotoExtractBox(
                        titleIcon: Icons.store_mall_directory_outlined,
                        title: 'Scan Store / Signboard Photo',
                        subtitle:
                            'Take or upload a clear signboard photo. Review the detected name; the photo is saved with the outlet.',
                        primaryButtonLabel: 'Add Store Photo',
                        primaryButtonKey: const ValueKey(
                          'shop_store_photo_btn',
                        ),
                        galleryButtonKey: const ValueKey(
                          'shop_store_gallery_btn',
                        ),
                        isBusy: _isExtractingStorePhoto,
                        photoBase64: _storePhotoBase64,
                        statusMessage: _storePhotoStatusMessage,
                        statusIsError: _storePhotoStatusIsError,
                        fallbackThumbIcon: Icons.storefront_outlined,
                        onCapture: () => _captureStorePhoto(),
                        onPickGallery: () =>
                            _captureStorePhoto(fromGallery: true),
                        onClear: () {
                          setState(() {
                            _storePhotoBase64 = null;
                            _storePhotoStatusMessage = null;
                          });
                        },
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        key: const ValueKey('shop_marathi_name_field'),
                        controller: _nameController,
                        onChanged: _onMarathiNameChanged,
                        decoration: InputDecoration(
                          labelText: 'Store Name in Marathi *',
                          hintText: 'e.g. श्री साई किराणा स्टोअर्स',
                          helperText:
                              'Write in Marathi to auto-fill English below',
                          prefixIcon: const Icon(
                            Icons.storefront_outlined,
                            size: 20,
                          ),
                          suffixIcon: IconButton(
                            key: const ValueKey('shop_convert_mr_to_en_btn'),
                            tooltip: 'Convert Marathi to English',
                            icon: const Icon(Icons.translate, size: 18),
                            onPressed: _convertMarathiToEnglishExplicit,
                          ),
                        ),
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) {
                            return 'Please enter store name';
                          }
                          return null;
                        },
                      ),
                      if (showLatinConvertHint) ...[
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: ActionChip(
                            avatar: const Icon(Icons.auto_fix_high, size: 15),
                            label: Text(
                              'Convert to मराठी: ${NameTransliterationService.toMarathiInstant(_nameController.text)}',
                              style: const TextStyle(fontSize: 11.5),
                            ),
                            onPressed: _convertMarathiToEnglishExplicit,
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      TextFormField(
                        key: const ValueKey('shop_english_name_field'),
                        controller: _englishNameController,
                        textCapitalization: TextCapitalization.words,
                        onChanged: _onEnglishNameChanged,
                        decoration: InputDecoration(
                          labelText: 'Store Name in English',
                          hintText: 'e.g. Shree Sai Kirana Stores',
                          helperText:
                              'Write in English to automatically get correct Marathi above',
                          prefixIcon: const Icon(
                            Icons.translate_outlined,
                            size: 20,
                          ),
                          suffixIcon: IconButton(
                            key: const ValueKey('shop_convert_en_to_mr_btn'),
                            tooltip: 'Convert English to Marathi',
                            icon: const Icon(Icons.sync_alt, size: 18),
                            onPressed: _convertEnglishToMarathiExplicit,
                          ),
                        ),
                        validator: (value) {
                          if (MarathiSearchHelper.hasDevanagari(
                                _nameController.text,
                              ) &&
                              (value == null || value.trim().isEmpty)) {
                            return 'Enter the correct English spelling for this store';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        key: const ValueKey('shop_mobile_field'),
                        controller: _mobileController,
                        keyboardType: TextInputType.phone,
                        decoration: const InputDecoration(
                          labelText: 'Contact / Mobile Number *',
                          hintText: 'e.g. 9822012345',
                          prefixIcon: Icon(Icons.phone_outlined, size: 20),
                        ),
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) {
                            return 'Please enter contact number';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        key: const ValueKey('shop_address_field'),
                        controller: _addressController,
                        maxLines: 2,
                        decoration: const InputDecoration(
                          labelText: 'Store Address / Landmark *',
                          hintText: 'e.g. Shop No 12, Main Bazaar, Chakan',
                          prefixIcon: Icon(Icons.place_outlined, size: 20),
                        ),
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) {
                            return 'Please enter store address';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 16),

                      // Location Section (Optional)
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppTheme.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.location_on_outlined,
                                        size: 16,
                                        color: AppTheme.primary,
                                      ),
                                      const SizedBox(width: 6),
                                      const Expanded(
                                        child: Text(
                                          'STORE GPS / MAPS LOCATION',
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 11,
                                            letterSpacing: 0.5,
                                            color: Color(0xFF0F172A),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.blueGrey.shade100,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: const Text(
                                    'OPTIONAL',
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.blueGrey,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Location is optional. You can add stores from any location and update or share maps later.',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: Colors.blueGrey.shade700,
                              ),
                            ),
                            const SizedBox(height: 10),
                            TextFormField(
                              controller: _locationUrlController,
                              decoration: InputDecoration(
                                labelText:
                                    'Google Maps Link / Coords (Optional)',
                                hintText:
                                    'https://maps.google.com/?q=... or 18.75,73.85',
                                prefixIcon: const Icon(
                                  Icons.map_outlined,
                                  size: 20,
                                ),
                                suffixIcon:
                                    _locationUrlController.text.isNotEmpty
                                    ? IconButton(
                                        icon: const Icon(Icons.clear, size: 16),
                                        onPressed: () {
                                          setState(() {
                                            _locationUrlController.clear();
                                            _detectedLatitude = null;
                                            _detectedLongitude = null;
                                          });
                                        },
                                      )
                                    : null,
                              ),
                            ),
                            const SizedBox(height: 10),
                            OutlinedButton.icon(
                              onPressed: _isFetchingLocation
                                  ? null
                                  : _fetchCurrentLocation,
                              icon: _isFetchingLocation
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.my_location, size: 15),
                              label: Text(
                                _isFetchingLocation
                                    ? 'Detecting GPS...'
                                    : 'Use Current GPS Location',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(color: AppTheme.primary),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // GST Registration Card
              _buildGstSectionCard(),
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
              key: const ValueKey('shop_save_btn'),
              icon: _isSaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2,
                      ),
                    )
                  : const Icon(Icons.check_circle_outline, size: 18),
              label: Text(
                _isSaving
                    ? (widget.existingShop != null
                          ? 'Updating...'
                          : 'Registering...')
                    : (widget.existingShop != null
                          ? 'Update Store Details'
                          : 'Save Store Details'),
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 15,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: _isSaving || _isExtractingStorePhoto ? null : _submit,
            ),
          ),
        ),
      ),
    );
  }
}
