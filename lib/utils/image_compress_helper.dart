import 'dart:convert';
import 'dart:typed_data';
import 'package:image/image.dart' as img;

class ImageCompressHelper {
  /// Compresses raw image bytes to a lightweight JPEG byte buffer without base64 bloat.
  /// Used for product catalog photos (~20-45 KB) and cloud bucket uploads.
  static Uint8List compressToJpegBytes(
    Uint8List rawBytes, {
    int maxDimension = 540,
    int quality = 74,
    int skipIfBelowBytes = 45000,
  }) {
    if (rawBytes.lengthInBytes <= skipIfBelowBytes) {
      return rawBytes;
    }

    try {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) {
        return rawBytes;
      }

      img.Image processed = decoded;
      if (processed.width > maxDimension || processed.height > maxDimension) {
        if (processed.width >= processed.height) {
          processed = img.copyResize(
            processed,
            width: maxDimension,
            interpolation: img.Interpolation.average,
          );
        } else {
          processed = img.copyResize(
            processed,
            height: maxDimension,
            interpolation: img.Interpolation.average,
          );
        }
      }

      return Uint8List.fromList(img.encodeJpg(processed, quality: quality));
    } catch (_) {
      return rawBytes;
    }
  }

  /// Product photo optimization preset (~20-45 KB JPEG at 540px) so 700+ products
  /// load fast on mobile connections and stay tiny in Supabase Storage (~30 MB total).
  static Uint8List compressProductPhotoBytes(Uint8List rawBytes) =>
      compressToJpegBytes(
        rawBytes,
        maxDimension: 540,
        quality: 74,
        skipIfBelowBytes: 45000,
      );

  static String compressProductPhotoBase64(Uint8List rawBytes) =>
      base64Encode(compressProductPhotoBytes(rawBytes));

  /// Compresses raw image bytes to an HD crystal-clear JPEG base64 string.
  /// Keeps invoice/bill text sharp while shrinking photos so storage never bloats.
  static String compressToBase64(
    Uint8List rawBytes, {
    int maxDimension = 1400,
    int quality = 76,
    int skipIfBelowBytes = 90000,
  }) {
    if (rawBytes.lengthInBytes <= skipIfBelowBytes) {
      return base64Encode(rawBytes);
    }

    final jpgBytes = compressToJpegBytes(
      rawBytes,
      maxDimension: maxDimension,
      quality: quality,
      skipIfBelowBytes: skipIfBelowBytes,
    );
    return base64Encode(jpgBytes);
  }

  static final Map<int, Uint8List> _decodeCache = <int, Uint8List>{};

  /// Safely decodes base64 strings, stripping any data URI prefix or whitespace.
  /// Uses an in-memory cache to prevent re-decoding heavy image bytes during scroll frames.
  /// Returns null if string is empty, a URL/asset ref, or invalid.
  static Uint8List? safeBase64Decode(String? input) {
    if (input == null) return null;
    final trimmed = input.trim();
    if (trimmed.isEmpty ||
        trimmed.startsWith('http://') ||
        trimmed.startsWith('https://') ||
        trimmed.startsWith('asset:')) {
      return null;
    }

    final key = trimmed.hashCode;
    final cached = _decodeCache[key];
    if (cached != null) return cached;

    try {
      String clean = trimmed;
      if (clean.contains('base64,')) {
        clean = clean.split('base64,').last;
      }
      clean = clean.replaceAll('\n', '').replaceAll('\r', '').replaceAll(' ', '');
      final decoded = base64Decode(clean);
      if (_decodeCache.length >= 200) {
        _decodeCache.clear();
      }
      _decodeCache[key] = decoded;
      return decoded;
    } catch (_) {
      return null;
    }
  }
}
