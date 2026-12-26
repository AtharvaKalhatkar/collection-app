import 'package:flutter/material.dart';

import '../services/cheque_ocr_service.dart';
import 'cheque_camera_capture.dart';

class ChequePhotoButton extends StatefulWidget {
  final void Function(String photo, ChequeOcrResult result) onScanned;
  final ValueChanged<bool> onBusyChanged;
  final bool allowUpload;
  const ChequePhotoButton({
    super.key,
    required this.onScanned,
    required this.onBusyChanged,
    this.allowUpload = false,
  });

  @override
  State<ChequePhotoButton> createState() => _ChequePhotoButtonState();
}

class _ChequePhotoButtonState extends State<ChequePhotoButton> {
  bool _busy = false;

  Future<void> _scan() async {
    if (_busy) return;
    setState(() => _busy = true);
    widget.onBusyChanged(true);
    try {
      final photo = await captureChequePhoto(context, cameraOnly: !widget.allowUpload);
      if (photo == null || !mounted) return;
      final result = await ChequeOcrService.extract(photo);
      if (!mounted) return;
      widget.onScanned(photo, result);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.hasAnyField
                ? 'Cheque details filled. Check number, bank, date and amount before saving.'
                : 'Could not read the cheque. Photo attached; enter the details manually.',
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not read the photo. Try a clearer image or enter details manually.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        widget.onBusyChanged(false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    key: const ValueKey('collection_cheque_scan_button'),
    onPressed: _busy ? null : _scan,
    icon: _busy
        ? const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.camera_alt_outlined),
    label: Text(_busy ? 'Reading cheque…' : widget.allowUpload ? 'Capture / upload cheque' : 'Capture cheque photo'),
  );
}
