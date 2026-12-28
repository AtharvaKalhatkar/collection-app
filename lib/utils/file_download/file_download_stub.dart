import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:printing/printing.dart';

Future<void> downloadFileImpl({
  required List<int> bytes,
  required String fileName,
  required String mimeType,
}) async {
  final data = Uint8List.fromList(bytes);
  if (mimeType == 'application/zip' || mimeType == 'application/json') {
    final saved = await FilePicker.saveFile(
      fileName: fileName,
      bytes: data,
      mimeType: mimeType,
      dialogTitle: 'Save $fileName',
    );
    if (saved == null) throw StateError('Backup file was not saved.');
    return;
  }
  final isDesktop =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS);

  if (isDesktop) {
    try {
      await FilePicker.saveFile(
        fileName: fileName,
        bytes: data,
        mimeType: mimeType,
        dialogTitle: 'Save $fileName',
      );
      return;
    } on UnimplementedError {
      // Fall back to share/print handler if saveFile is unsupported.
    } catch (_) {
      return;
    }
  }

  try {
    await Printing.sharePdf(bytes: data, filename: fileName);
  } catch (_) {
    // Graceful fallback if share cannot be invoked
  }
}
