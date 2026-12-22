import 'dart:typed_data';
import 'image_share_stub.dart' if (dart.library.html) 'image_share_web.dart';

class ImageShareHelper {
  /// Shares the image using native system share sheet (WhatsApp, Telegram, etc.)
  /// or downloads to device if system share sheet is unavailable.
  static Future<void> shareOrDownloadImage(
    Uint8List imageBytes, {
    String filename = 'bill_photo.jpg',
    String title = 'Bill Photo',
  }) async {
    await shareOrDownloadImageImpl(imageBytes, filename: filename, title: title);
  }

  /// Shares a PDF file using the native system / Web Share sheet (WhatsApp,
  /// Gmail, etc.) or downloads it when Web Share files API is unavailable.
  static Future<void> shareOrDownloadPdf(
    Uint8List pdfBytes, {
    required String filename,
    String title = 'Load Sheet PDF',
  }) async {
    await shareOrDownloadPdfImpl(pdfBytes, filename: filename, title: title);
  }
}
