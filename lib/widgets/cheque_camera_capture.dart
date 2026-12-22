import 'package:flutter/material.dart';

import 'in_app_bill_camera_screen.dart';

/// Capture one cheque. Callers may also allow the existing file picker.
Future<String?> captureChequePhoto(BuildContext context, {bool cameraOnly = true}) async {
  final photos = await Navigator.of(context).push<List<String>>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) =>
          InAppBillCameraScreen(cameraOnly: cameraOnly, singlePhoto: true),
    ),
  );
  return photos == null || photos.isEmpty ? null : photos.first;
}
