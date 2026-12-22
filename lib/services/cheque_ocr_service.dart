import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

import 'bill_ocr_service.dart';
import 'ocr/ocr_stub_bridge.dart'
    if (dart.library.html) 'ocr/ocr_web_bridge.dart';

/// Extracts the fields normally written on an Indian cheque.  OCR is only a
/// convenience: the returned values stay editable and must be reviewed before
/// the collection is saved.
class ChequeOcrResult {
  final bool success;
  final String? chequeNumber;
  final String? bankName;
  final DateTime? chequeDate;
  final double? amount;
  final String rawText;
  final String? errorMessage;
  final bool usedCloudAi;

  const ChequeOcrResult({
    required this.success,
    this.chequeNumber,
    this.bankName,
    this.chequeDate,
    this.amount,
    this.rawText = '',
    this.errorMessage,
    this.usedCloudAi = false,
  });

  bool get hasAnyField =>
      (chequeNumber?.trim().isNotEmpty ?? false) ||
      (bankName?.trim().isNotEmpty ?? false) ||
      chequeDate != null ||
      (amount != null && amount! > 0);
}

class ChequeOcrService {
  static Future<ChequeOcrResult> extract(String base64Image) async {
    final clean = base64Image.contains(',')
        ? base64Image.split('base64,').last
        : base64Image;
    if (clean.trim().isEmpty) {
      return const ChequeOcrResult(
        success: false,
        errorMessage: 'Cheque image is empty.',
      );
    }

    String? apiKey;
    try {
      apiKey = await BillOcrService.getApiKey();
    } catch (_) {
      // A key lookup failure must not prevent browser OCR or manual entry.
    }
    if (apiKey != null && apiKey.isNotEmpty) {
      final cloud = await _extractWithGemini(clean, apiKey);
      if (cloud != null && cloud.hasAnyField) return cloud;
    }

    try {
      final ocr = await OcrBridge.extractTextFromBase64(clean);
      if (ocr != null && !ocr.isEmpty) {
        return _parseText(ocr.fullText);
      }
    } catch (e) {
      debugPrint('Cheque OCR fallback failed: $e');
    }
    return const ChequeOcrResult(
      success: false,
      errorMessage:
          'Could not read the cheque. Enter the details manually and verify them.',
    );
  }

  static Future<ChequeOcrResult?> _extractWithGemini(
    String base64Image,
    String apiKey,
  ) async {
    const models = [
      'gemini-3.5-flash-lite',
      'gemini-3.6-flash',
      'gemini-flash-lite-latest',
      'gemini-flash-latest',
    ];
    for (final model in models) {
      try {
        final response = await http
            .post(
              Uri.parse(
                'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$apiKey',
              ),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'contents': [
                  {
                    'parts': [
                      {
                        'text':
                            '''Read this Indian bank cheque and return ONLY pure JSON:
{"cheque_number":"", "bank_name":"", "cheque_date":"YYYY-MM-DD", "amount":0}
Use null for a field that is not clearly visible. Do not guess. The amount is the numeric amount written on the cheque, not the account number.''',
                      },
                      {
                        'inline_data': {
                          'mime_type': 'image/jpeg',
                          'data': base64Image,
                        },
                      },
                    ],
                  },
                ],
                'generationConfig': {
                  'temperature': 0.0,
                  'responseMimeType': 'application/json',
                },
              }),
            )
            .timeout(const Duration(seconds: 12));
        if (response.statusCode != 200) continue;
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        final candidates = body['candidates'] as List<dynamic>?;
        final text = candidates?.isNotEmpty == true
            ? ((candidates!.first['content']?['parts'] as List<dynamic>?)
                      ?.first['text']
                  as String?)
            : null;
        if (text == null || text.trim().isEmpty) continue;
        var jsonText = text.trim();
        if (jsonText.startsWith('```')) {
          jsonText = jsonText
              .replaceFirst(RegExp(r'^```(?:json)?'), '')
              .replaceFirst(RegExp(r'```$'), '')
              .trim();
        }
        final parsed = jsonDecode(jsonText) as Map<String, dynamic>;
        return _fromJson(parsed, usedCloudAi: true, rawText: jsonText);
      } catch (e) {
        debugPrint('Cheque Gemini attempt failed ($model): $e');
      }
    }
    return null;
  }

  static ChequeOcrResult _fromJson(
    Map<String, dynamic> json, {
    bool usedCloudAi = false,
    String rawText = '',
  }) {
    final dateValue = json['cheque_date']?.toString().trim();
    final date = dateValue == null || dateValue.isEmpty || dateValue == 'null'
        ? null
        : _strictDate(dateValue, 'yyyy-MM-dd');
    final rawAmount = json['amount'];
    final amount = rawAmount is num
        ? rawAmount.toDouble()
        : double.tryParse(rawAmount?.toString().replaceAll(',', '') ?? '');
    return ChequeOcrResult(
      success: true,
      chequeNumber: _clean(json['cheque_number']),
      bankName: _clean(json['bank_name']),
      chequeDate: date,
      amount: amount != null && amount.isFinite && amount > 0 ? amount : null,
      rawText: rawText,
      usedCloudAi: usedCloudAi,
    );
  }

  static String? _clean(dynamic value) {
    final result = value?.toString().trim();
    return result == null || result.isEmpty || result.toLowerCase() == 'null'
        ? null
        : result;
  }

  static DateTime? _strictDate(String text, String pattern) {
    try {
      return DateFormat(pattern, 'en_US').parseStrict(text);
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  static ChequeOcrResult parseTextForTest(String text) => _parseText(text);

  static ChequeOcrResult _parseText(String text) {
    final number = RegExp(
      r'(?:cheque|chq|check)\s*(?:no|number)?\s*[:#-]?\s*([0-9]{4,12})',
      caseSensitive: false,
    ).firstMatch(text)?.group(1);
    final amountMatch = RegExp(
      r'(?:rs\.?|₹|amount|rupees?)\s*[:.]?\s*([0-9][0-9,]*(?:\.\d{1,2})?)',
      caseSensitive: false,
    ).firstMatch(text);
    final amount = double.tryParse(
      amountMatch?.group(1)?.replaceAll(',', '') ?? '',
    );
    final dateMatch = RegExp(
      r'\b(\d{1,2}[/-]\d{1,2}[/-]\d{2,4})\b',
    ).firstMatch(text)?.group(1);
    DateTime? date;
    if (dateMatch != null) {
      final p = dateMatch.split(RegExp(r'[/-]')).map(int.tryParse).toList();
      if (p.length == 3 && p.every((e) => e != null)) {
        final year = p[2]! < 100 ? 2000 + p[2]! : p[2]!;
        date = _strictDate(
          '${year.toString().padLeft(4, '0')}-${p[1]!.toString().padLeft(2, '0')}-${p[0]!.toString().padLeft(2, '0')}',
          'yyyy-MM-dd',
        );
      }
    }
    final bankLines = text
        .split('\n')
        .map((line) => line.trim())
        .where(
          (line) =>
              line.length <= 100 &&
              RegExp(
                r'\b(?:[A-Za-z]+\s+){0,5}bank(?:\s+of\s+[A-Za-z]+)?\b',
                caseSensitive: false,
              ).hasMatch(line) &&
              !RegExp(
                r'account|a/c|payable|branch|ifsc|\d',
                caseSensitive: false,
              ).hasMatch(line),
        );
    final bank = bankLines.isEmpty ? null : bankLines.first;
    return ChequeOcrResult(
      success: number != null || amount != null || date != null || bank != null,
      chequeNumber: number,
      bankName: bank,
      chequeDate: date,
      amount: amount,
      rawText: text,
    );
  }
}
