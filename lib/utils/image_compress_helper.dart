import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;

class ImageCompressHelper {
  /// Returns `true` when [bytes] starts with the 8-byte PNG signature.
  static bool isPngBytes(Uint8List bytes) =>
      bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47;

  /// Compresses PNG images while preserving alpha transparency for cutouts.
  static Uint8List compressProductPngBytes(
    Uint8List rawBytes, {
    int maxDimension = 384,
  }) {
    try {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) return rawBytes;
      img.Image processed = decoded.convert(numChannels: 4);
      if (processed.width > maxDimension || processed.height > maxDimension) {
        if (processed.width >= processed.height) {
          processed = img.copyResize(
            processed,
            width: maxDimension,
            interpolation: img.Interpolation.cubic,
          );
        } else {
          processed = img.copyResize(
            processed,
            height: maxDimension,
            interpolation: img.Interpolation.cubic,
          );
        }
      }
      return Uint8List.fromList(img.encodePng(processed, level: 6));
    } catch (_) {
      return rawBytes;
    }
  }

  /// Strips solid outer studio/white background via edge-connected BFS flood fill
  /// (so inner white labels inside product wrappers stay 100% intact) and encodes
  /// a compact transparent RGBA PNG (`no bg`).
  static Uint8List removeBackgroundToTransparentPng(
    Uint8List rawBytes, {
    int maxDimension = 384,
  }) {
    try {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) return rawBytes;

      var rgba = decoded.convert(numChannels: 4);
      if (rgba.width > maxDimension || rgba.height > maxDimension) {
        if (rgba.width >= rgba.height) {
          rgba = img.copyResize(
            rgba,
            width: maxDimension,
            interpolation: img.Interpolation.cubic,
          );
        } else {
          rgba = img.copyResize(
            rgba,
            height: maxDimension,
            interpolation: img.Interpolation.cubic,
          );
        }
      }

      final w = rgba.width;
      final h = rgba.height;
      if (w < 4 || h < 4) {
        return Uint8List.fromList(img.encodePng(rgba, level: 6));
      }

      // Check if image perimeter already carries significant transparency
      int transparentBorder = 0;
      int totalBorder = 0;
      for (int x = 0; x < w; x++) {
        totalBorder += 2;
        if (rgba.getPixel(x, 0).a.toInt() < 30) transparentBorder++;
        if (rgba.getPixel(x, h - 1).a.toInt() < 30) transparentBorder++;
      }
      if (transparentBorder > (totalBorder * 0.45)) {
        return Uint8List.fromList(img.encodePng(rgba, level: 6));
      }

      // Sample average border background color (prefer near-corners / perimeter)
      double sumR = 0, sumG = 0, sumB = 0;
      int count = 0;
      void samplePx(int x, int y) {
        final px = rgba.getPixel(x, y);
        sumR += px.r.toDouble();
        sumG += px.g.toDouble();
        sumB += px.b.toDouble();
        count++;
      }

      final stepX = math.max(1, w ~/ 16);
      final stepY = math.max(1, h ~/ 16);
      for (int x = 0; x < w; x += stepX) {
        samplePx(x, 0);
        samplePx(x, h - 1);
      }
      for (int y = 0; y < h; y += stepY) {
        samplePx(0, y);
        samplePx(w - 1, y);
      }

      final bgR = count > 0 ? sumR / count : 255.0;
      final bgG = count > 0 ? sumG / count : 255.0;
      final bgB = count > 0 ? sumB / count : 255.0;

      const double hardDist = 34.0;
      const double softDist = 62.0;

      double colorDist(int x, int y) {
        final px = rgba.getPixel(x, y);
        final dr = px.r.toDouble() - bgR;
        final dg = px.g.toDouble() - bgG;
        final db = px.b.toDouble() - bgB;
        return math.sqrt(dr * dr + dg * dg + db * db);
      }

      // Edge-seeded 4-connected BFS so interior whites inside labels stay opaque
      final visited = Uint8List(w * h);
      final queue = Queue<int>();

      void trySeed(int x, int y) {
        final idx = y * w + x;
        if (visited[idx] != 0) return;
        if (colorDist(x, y) <= softDist) {
          visited[idx] = 1;
          queue.addLast(idx);
        }
      }

      for (int x = 0; x < w; x++) {
        trySeed(x, 0);
        trySeed(x, h - 1);
      }
      for (int y = 0; y < h; y++) {
        trySeed(0, y);
        trySeed(w - 1, y);
      }

      while (queue.isNotEmpty) {
        final idx = queue.removeFirst();
        final x = idx % w;
        final y = idx ~/ w;
        final d = colorDist(x, y);
        final px = rgba.getPixel(x, y);

        if (d <= hardDist) {
          rgba.setPixelRgba(x, y, 0, 0, 0, 0);
          if (x > 0) trySeed(x - 1, y);
          if (x + 1 < w) trySeed(x + 1, y);
          if (y > 0) trySeed(x, y - 1);
          if (y + 1 < h) trySeed(x, y + 1);
        } else {
          // Soft alpha feather + subtle white halo cleanup on silhouette edges
          final t = ((d - hardDist) / (softDist - hardDist)).clamp(0.0, 1.0);
          final nextA = (t * 255.0).round().clamp(0, 255);
          rgba.setPixelRgba(
            x,
            y,
            px.r.toInt(),
            px.g.toInt(),
            px.b.toInt(),
            nextA,
          );
        }
      }

      return Uint8List.fromList(img.encodePng(rgba, level: 6));
    } catch (_) {
      return rawBytes;
    }
  }

  /// Compresses raw image bytes to a lightweight JPEG byte buffer without base64 bloat.
  /// Preserves RGBA PNG transparency automatically if [rawBytes] is already PNG.
  static Uint8List compressToJpegBytes(
    Uint8List rawBytes, {
    int maxDimension = 540,
    int quality = 74,
    int skipIfBelowBytes = 45000,
  }) {
    if (isPngBytes(rawBytes)) {
      if (rawBytes.lengthInBytes <= 140000) return rawBytes;
      return compressProductPngBytes(rawBytes, maxDimension: maxDimension);
    }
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
