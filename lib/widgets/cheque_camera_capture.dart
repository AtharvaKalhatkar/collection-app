import 'package:flutter/material.dart';

import 'in_app_bill_camera_screen.dart';

/// Capture one cheque using the live camera, never the gallery/file picker.
Future<String?> captureChequePhoto(BuildContext context) async {
  final photos = await Navigator.of(context).push<List<String>>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) =>
          const InAppBillCameraScreen(cameraOnly: true, singlePhoto: true),
    ),
  );
  return photos == null || photos.isEmpty ? null : photos.first;
}
