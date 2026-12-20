import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/pending_bill_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../screens/add_pending_bill_screen.dart';
import '../utils/currency_formatter.dart';
import '../utils/image_compress_helper.dart';
import '../utils/quick_alert.dart';
import '../utils/theme.dart';
import 'clean_ui.dart';
import 'fullscreen_image_viewer.dart';
import 'in_app_bill_camera_screen.dart';

/// Fast, zero-OCR bottom sheet for attaching physical **Signed Bill** and
/// **Chitti** photos onto an already generated (e.g. ERP-billed) or delivered
/// [PendingBillModel] without overwriting bill numbers, dates, or amounts.
class PendingBillPhotoAttachSheet extends StatefulWidget {
  final PendingBillModel bill;
  final Future<List<String>?> Function()? cameraPickerOverride;

  const PendingBillPhotoAttachSheet({
    super.key,
    required this.bill,
    this.cameraPickerOverride,
  });

  static Future<PendingBillModel?> show(
    BuildContext context, {
    required PendingBillModel bill,
    Future<List<String>?> Function()? cameraPickerOverride,
  }) {
    return showModalBottomSheet<PendingBillModel>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PendingBillPhotoAttachSheet(
        bill: bill,
        cameraPickerOverride: cameraPickerOverride,
      ),
    );
  }

  @override
  State<PendingBillPhotoAttachSheet> createState() =>
      _PendingBillPhotoAttachSheetState();
}

class _PendingBillPhotoAttachSheetState
    extends State<PendingBillPhotoAttachSheet> {
  late final List<String> _photos;
  late final List<bool> _isChittiFlags;
  final Map<String, Uint8List> _bytesCache = {};
  bool _isSaving = false;
  bool _hasChanges = false;

  @override
  void initState() {
    super.initState();
    _photos = List<String>.from(widget.bill.allPhotos);
    _isChittiFlags = [
      for (int i = 0; i < _photos.length; i++) i > 0,
    ];
  }

  bool _isChittiAt(int idx) =>
      idx < _isChittiFlags.length ? _isChittiFlags[idx] : idx > 0;

  String _labelAt(int idx) {
    final isChitti = _isChittiAt(idx);
    var count = 0;
    for (int i = 0; i <= idx && i < _photos.length; i++) {
      if (_isChittiAt(i) == isChitti) count++;
    }
    return isChitti ? 'Chitti ($count)' : 'Signed Bill ($count)';
  }

  Future<void> _captureAndAppend({required bool isChitti}) async {
    if (_isSaving) return;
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
      if (!mounted || result == null) return;
      final incoming = <String>[
        if (result is List<String>) ...result else if (result is String) result,
      ].where((p) => p.trim().isNotEmpty).toList();
      if (incoming.isEmpty) return;

      setState(() {
        _photos.addAll(incoming);
        _isChittiFlags.addAll(List<bool>.filled(incoming.length, isChitti));
        _hasChanges = true;
      });
    } catch (e) {
      if (mounted) {
        QuickAlert.error(context, 'Could not capture photo: $e');
      }
    }
  }

  Future<void> _savePhotos() async {
    if (_isSaving) return;
    setState(() => _isSaving = true);
    try {
      final provider = context.read<CollectionProvider>();
      final latestBill = provider.getPendingBillById(widget.bill.id) ?? widget.bill;
      final updatedBill = latestBill.copyWith(
        photosBase64: List<String>.from(_photos),
        clearPhoto: _photos.isEmpty,
      );
      await provider.updatePendingBill(updatedBill);
      if (!mounted) return;
      if (provider.isBillPendingCloudSync(updatedBill.id)) {
        QuickAlert.info(
          context,
          '${_photos.length} photo(s) saved locally — will sync to cloud.',
        );
      } else {
        QuickAlert.success(
          context,
          _photos.isEmpty
              ? 'Photos cleared for Bill #${updatedBill.billNumber}'
              : 'Saved ${_photos.length} photo(s) for Bill #${updatedBill.billNumber}!',
        );
      }
      Navigator.pop(context, updatedBill);
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        QuickAlert.error(context, 'Could not save photos: $e');
      }
    }
  }

  Widget _buildThumb(String photo) {
    final src = photo.trim();
    if (src.startsWith('http://') ||
        src.startsWith('https://') ||
        src.startsWith('asset:')) {
      return CatalogProductImage(
        photoUrl: src,
        fit: BoxFit.cover,
        cacheWidth: 220,
      );
    }
    final bytes = _bytesCache.putIfAbsent(
      src,
      () => ImageCompressHelper.safeBase64Decode(src) ?? Uint8List(0),
    );
    if (bytes.isEmpty) {
      return Container(
        color: Colors.grey.shade200,
        child: const Icon(Icons.broken_image_outlined, size: 24),
      );
    }
    return Image.memory(bytes, fit: BoxFit.cover);
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final canEditNumbers =
        context.watch<AuthProvider>().currentUser?.canEditPendingBills ?? false;
    final screenH = MediaQuery.sizeOf(context).height;
    final dateStr = DateFormat('dd MMM yyyy').format(widget.bill.invoiceDate);

    return Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 540,
          maxHeight: screenH * 0.88,
        ),
        child: Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 10, 8),
                  child: Column(
                    children: [
                      Container(
                        width: 40,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade300,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEFF6FF),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.add_a_photo_rounded,
                              color: Color(0xFF1D4ED8),
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Signed Bill & Chitti Photos',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${provider.formatOutletDisplay(widget.bill.shopName)} • #${widget.bill.billNumber}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.blueGrey.shade700,
                                  ),
                                ),
                                Text(
                                  '$dateStr • Due ${CurrencyFormatter.format(widget.bill.balanceDue)} • No AI overwrite',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.blueGrey.shade500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Close',
                            icon: const Icon(Icons.close),
                            onPressed: () => Navigator.pop(context),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_photos.isNotEmpty) ...[
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'ATTACHED PHOTOS (${_photos.length})',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.4,
                                    color: Colors.blueGrey,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              const Flexible(
                                child: Text(
                                  'Tap to zoom / rotate',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.right,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          SizedBox(
                            height: 112,
                            child: ListView.builder(
                              scrollDirection: Axis.horizontal,
                              itemCount: _photos.length,
                              itemBuilder: (ctx, idx) {
                                final photo = _photos[idx];
                                return Container(
                                  width: 92,
                                  margin: const EdgeInsets.only(right: 10),
                                  child: Stack(
                                    children: [
                                      InkWell(
                                        borderRadius: BorderRadius.circular(8),
                                        onTap: () {
                                          Navigator.push(
                                            context,
                                            MaterialPageRoute(
                                              builder: (_) => FullScreenImageViewer(
                                                imagesBase64: _photos,
                                                initialIndex: idx,
                                                title:
                                                    'Bill #${widget.bill.billNumber} • ${provider.formatOutletDisplay(widget.bill.shopName)}',
                                                subtitle: _labelAt(idx),
                                              ),
                                            ),
                                          );
                                        },
                                        child: Container(
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(8),
                                            border: Border.all(
                                              color: Colors.grey.shade300,
                                            ),
                                          ),
                                          clipBehavior: Clip.antiAlias,
                                          child: Column(
                                            children: [
                                              Expanded(
                                                child: SizedBox(
                                                  width: 92,
                                                  child: _buildThumb(photo),
                                                ),
                                              ),
                                              Container(
                                                width: double.infinity,
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      vertical: 3,
                                                      horizontal: 4,
                                                    ),
                                                color: _isChittiAt(idx)
                                                    ? const Color(0xFF1E3A8A)
                                                    : const Color(0xFF0F766E),
                                                alignment: Alignment.center,
                                                child: Text(
                                                  _labelAt(idx),
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 9.5,
                                                    fontWeight: FontWeight.w700,
                                                    color: Colors.white,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      Positioned(
                                        top: 3,
                                        right: 3,
                                        child: GestureDetector(
                                          onTap: () => setState(() {
                                            _photos.removeAt(idx);
                                            if (idx < _isChittiFlags.length) {
                                              _isChittiFlags.removeAt(idx);
                                            }
                                            _hasChanges = true;
                                          }),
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
                          const SizedBox(height: 14),
                        ] else ...[
                          Container(
                            padding: const EdgeInsets.all(14),
                            margin: const EdgeInsets.only(bottom: 14),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: const Color(0xFFE2E8F0),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.photo_library_outlined,
                                  color: Colors.blueGrey.shade400,
                                  size: 22,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    'No photos attached yet. Capture the signed bill copy and/or handwritten chitti directly below.',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.blueGrey.shade700,
                                      height: 1.35,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        ElevatedButton.icon(
                          key: const Key('attach_sheet_signed_bill_btn'),
                          icon: const Icon(Icons.camera_alt_rounded, size: 18),
                          label: const Text(
                            'Upload Signed Bill Photo',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0F172A),
                            foregroundColor: Colors.white,
                            minimumSize: const Size.fromHeight(46),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onPressed: _isSaving
                              ? null
                              : () => _captureAndAppend(isChitti: false),
                        ),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          key: const Key('attach_sheet_chitti_btn'),
                          icon: const Icon(Icons.camera_alt_outlined, size: 18),
                          label: const Text(
                            'Upload Chitti Photo',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF1E3A8A),
                            side: const BorderSide(
                              color: Color(0xFF93C5FD),
                              width: 1.3,
                            ),
                            backgroundColor: const Color(0xFFEFF6FF),
                            minimumSize: const Size.fromHeight(46),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onPressed: _isSaving
                              ? null
                              : () => _captureAndAppend(isChitti: true),
                        ),
                        if (canEditNumbers) ...[
                          const SizedBox(height: 10),
                          TextButton.icon(
                            icon: const Icon(Icons.edit_note_rounded, size: 18),
                            label: const Text(
                              'Edit Bill No / Chitti ₹ Amount',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                            onPressed: () {
                              Navigator.pop(context);
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => AddPendingBillScreen(
                                    existingBill: widget.bill,
                                  ),
                                ),
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 46),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onPressed: _isSaving
                              ? null
                              : () => Navigator.pop(context),
                          child: const Text('Cancel'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: ElevatedButton.icon(
                          key: const Key('attach_sheet_save_btn'),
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
                          label: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              _isSaving
                                  ? 'Saving...'
                                  : (_hasChanges
                                        ? 'Save Photos (${_photos.length})'
                                        : 'Save Photos'),
                              maxLines: 1,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 14.5,
                              ),
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primary,
                            foregroundColor: Colors.white,
                            minimumSize: const Size(0, 46),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onPressed: (_isSaving || !_hasChanges)
                              ? null
                              : _savePhotos,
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
    );
  }
}
