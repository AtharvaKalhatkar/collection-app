import 'dart:convert';
import 'package:flutter/services.dart';

class OcrExtractedText {
  final String fullText;
  final String headerText;
  final String footerText;

  const OcrExtractedText({
    required this.fullText,
    this.headerText = '',
    this.footerText = '',
  });

  bool get isEmpty =>
      fullText.trim().isEmpty &&
      headerText.trim().isEmpty &&
      footerText.trim().isEmpty;
}

class OcrBridge {
  static Future<String?> extractFuelTextFromBase64(String base64Image) async {
    try {
      return await const MethodChannel('com.purva.daily_collection/fuel_ocr')
          .invokeMethod<String>('readText', {
            'bytes': base64Decode(base64Image),
          })
          .timeout(const Duration(seconds: 8));
    } on MissingPluginException {
      return null; // Non-Android platforms use cloud recognition when configured.
    } on PlatformException {
      return null;
    }
  }

  static Future<OcrExtractedText?> extractTextFromBase64(
    String base64Image,
  ) async {
    return null;
  }

  static Future<OcrExtractedText?> extractPurchaseBillText({
    required Uint8List bytes,
    required String mimeType,
    void Function(double progress, String status)? onProgress,
  }) async {
    return null;
  }
}
