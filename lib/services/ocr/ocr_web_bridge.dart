// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:js' as js;
import 'dart:typed_data';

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
  static Future<String?> extractFuelTextFromBase64(String base64Image) {
    final completer = Completer<String?>();
    try {
      if (!js.context.hasProperty('extractFuelTextFromBase64'))
        return Future.value(null);
      js.context.callMethod('extractFuelTextFromBase64', [
        base64Image,
        (dynamic text) {
          if (!completer.isCompleted) completer.complete(text?.toString());
        },
      ]);
    } catch (_) {
      completer.complete(null);
    }
    return completer.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () => null,
    );
  }

  static Future<OcrExtractedText?> extractTextFromBase64(String base64Image) {
    final completer = Completer<OcrExtractedText?>();

    try {
      if (!js.context.hasProperty('extractBillTextFromBase64')) {
        completer.complete(null);
        return completer.future;
      }

      js.context.callMethod('extractBillTextFromBase64', [
        base64Image,
        (dynamic responseJsonStr) {
          try {
            if (responseJsonStr != null) {
              final Map<String, dynamic> data =
                  jsonDecode(responseJsonStr.toString())
                      as Map<String, dynamic>;
              final full = data['text']?.toString() ?? '';
              final header = data['headerText']?.toString() ?? '';
              final footer = data['footerText']?.toString() ?? '';

              if (full.isNotEmpty || header.isNotEmpty || footer.isNotEmpty) {
                completer.complete(
                  OcrExtractedText(
                    fullText: full,
                    headerText: header,
                    footerText: footer,
                  ),
                );
                return;
              }
            }
          } catch (_) {}
          completer.complete(null);
        },
      ]);
    } catch (e) {
      completer.complete(null);
    }

    return completer.future.timeout(
      const Duration(seconds: 40),
      onTimeout: () => null,
    );
  }

  /// Extracts row-aligned text from a Purchase Bill photo or PDF (via native PDF.js text or Tesseract OCR).
  static Future<OcrExtractedText?> extractPurchaseBillText({
    required Uint8List bytes,
    required String mimeType,
    void Function(double progress, String status)? onProgress,
  }) {
    final completer = Completer<OcrExtractedText?>();
    try {
      if (!js.context.hasProperty('extractPurchaseBillOcrFromBase64')) {
        completer.complete(null);
        return completer.future;
      }
      final b64 = base64Encode(bytes);
      js.context.callMethod('extractPurchaseBillOcrFromBase64', [
        b64,
        mimeType,
        (dynamic responseJsonStr) {
          try {
            if (responseJsonStr != null) {
              final Map<String, dynamic> data =
                  jsonDecode(responseJsonStr.toString())
                      as Map<String, dynamic>;
              final full = data['text']?.toString() ?? '';
              if (full.trim().isNotEmpty) {
                final lines = full.split('\n');
                final hdrCount = (lines.length * 0.35).ceil().clamp(
                  1,
                  lines.length,
                );
                final ftrSkip = (lines.length * 0.65).floor().clamp(
                  0,
                  lines.length,
                );
                completer.complete(
                  OcrExtractedText(
                    fullText: full,
                    headerText: lines.take(hdrCount).join('\n'),
                    footerText: lines.skip(ftrSkip).join('\n'),
                  ),
                );
                return;
              }
            }
          } catch (_) {}
          completer.complete(null);
        },
        (dynamic progVal, dynamic labelVal) {
          if (onProgress == null) return;
          final p =
              (progVal is num
                      ? progVal.toDouble()
                      : double.tryParse('$progVal') ?? 0.0)
                  .clamp(0.0, 1.0);
          final msg = labelVal?.toString().trim() ?? 'Scanning...';
          onProgress(p, msg);
        },
      ]);
    } catch (_) {
      completer.complete(null);
    }

    return completer.future.timeout(
      const Duration(seconds: 75),
      onTimeout: () => null,
    );
  }
}
