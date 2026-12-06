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

  /// Renders a crisp 280x280 RGBA transparent-background (`alpha == 0` outside)
  /// studio product packshot PNG tailored to the brand palette, packaging shape,
  /// title, and MRP/price badge. Used as a reliable studio cutout when live
  /// photo-generation APIs are paid-only or rate-limited.
  static Uint8List renderTransparentPackshotPng({
    required String productName,
    String company = '',
    String category = '',
    String? shape,
    String? primaryHex,
    String? secondaryHex,
    String? priceTag,
  }) {
    const int size = 280;
    final canvas = img.Image(width: size, height: size, numChannels: 4);
    final spec = _resolvePackshotSpec(
      productName: productName,
      company: company,
      category: category,
      shape: shape,
      primaryHex: primaryHex,
      secondaryHex: secondaryHex,
      priceTag: priceTag,
    );

    final primary = _rgba(spec.primaryRgb);
    final primaryDark = _rgba(_shadeRgb(spec.primaryRgb, 0.72));
    final primaryLight = _rgba(_tintRgb(spec.primaryRgb, 0.28));
    final secondary = _rgba(spec.secondaryRgb);
    final white = img.ColorRgba8(255, 255, 255, 255);
    final cream = img.ColorRgba8(248, 250, 252, 255);
    final inkDark = img.ColorRgba8(20, 24, 36, 255);

    switch (spec.shape) {
      case 'chocolate':
        // Horizontal chocolate wrapper with crimped side seals & glossy sheen
        _fillRoundedRect(
          canvas,
          x1: 22,
          y1: 72,
          x2: 258,
          y2: 208,
          color: primaryDark,
          radius: 10,
        );
        // Crimped teeth on left and right foil edges
        for (int y = 78; y <= 198; y += 14) {
          _fillRoundedRect(
            canvas,
            x1: 16,
            y1: y,
            x2: 26,
            y2: y + 8,
            color: secondary,
            radius: 2,
          );
          _fillRoundedRect(
            canvas,
            x1: 254,
            y1: y,
            x2: 264,
            y2: y + 8,
            color: secondary,
            radius: 2,
          );
        }
        _fillRoundedRect(
          canvas,
          x1: 30,
          y1: 76,
          x2: 250,
          y2: 202,
          color: primary,
          radius: 8,
        );
        // Glossy top studio highlight band
        _fillRoundedRect(
          canvas,
          x1: 34,
          y1: 80,
          x2: 246,
          y2: 102,
          color: primaryLight,
          radius: 5,
        );
        // Gold/accent diagonal band & central medallion
        _fillRoundedRect(
          canvas,
          x1: 34,
          y1: 120,
          x2: 246,
          y2: 170,
          color: cream,
          radius: 8,
        );
        _strokeRoundedRect(
          canvas,
          x1: 34,
          y1: 120,
          x2: 246,
          y2: 170,
          color: secondary,
          radius: 8,
          thickness: 3,
        );
        _fillRoundedRect(
          canvas,
          x1: 184,
          y1: 128,
          x2: 236,
          y2: 162,
          color: img.ColorRgba8(93, 48, 22, 255),
          radius: 5,
        );
        _strokeRoundedRect(
          canvas,
          x1: 188,
          y1: 132,
          x2: 210,
          y2: 158,
          color: img.ColorRgba8(130, 74, 42, 255),
          radius: 2,
          thickness: 1,
        );
        break;

      case 'bottle':
        // Flip cap + neck + rounded shoulder + tapered studio bottle
        _fillRoundedRect(
          canvas,
          x1: 114,
          y1: 18,
          x2: 166,
          y2: 46,
          color: secondary,
          radius: 6,
        );
        _fillRoundedRect(
          canvas,
          x1: 120,
          y1: 44,
          x2: 160,
          y2: 64,
          color: primaryDark,
          radius: 4,
        );
        _fillRoundedRect(
          canvas,
          x1: 78,
          y1: 60,
          x2: 202,
          y2: 256,
          color: primaryDark,
          radius: 34,
        );
        _fillRoundedRect(
          canvas,
          x1: 82,
          y1: 64,
          x2: 196,
          y2: 250,
          color: primary,
          radius: 30,
        );
        // Vertical studio light highlight
        _fillRoundedRect(
          canvas,
          x1: 90,
          y1: 76,
          x2: 106,
          y2: 238,
          color: primaryLight,
          radius: 8,
        );
        // Front label plate
        _fillRoundedRect(
          canvas,
          x1: 88,
          y1: 112,
          x2: 192,
          y2: 220,
          color: cream,
          radius: 10,
        );
        _strokeRoundedRect(
          canvas,
          x1: 88,
          y1: 112,
          x2: 192,
          y2: 220,
          color: secondary,
          radius: 10,
          thickness: 2,
        );
        break;

      case 'soap':
        // Smooth bevelled horizontal bath/detergent cake bar
        _fillRoundedRect(
          canvas,
          x1: 36,
          y1: 68,
          x2: 244,
          y2: 212,
          color: primaryDark,
          radius: 38,
        );
        _fillRoundedRect(
          canvas,
          x1: 42,
          y1: 72,
          x2: 238,
          y2: 204,
          color: primary,
          radius: 34,
        );
        _fillRoundedRect(
          canvas,
          x1: 52,
          y1: 82,
          x2: 228,
          y2: 192,
          color: primaryLight,
          radius: 26,
        );
        _fillRoundedRect(
          canvas,
          x1: 62,
          y1: 96,
          x2: 218,
          y2: 184,
          color: cream,
          radius: 18,
        );
        _strokeRoundedRect(
          canvas,
          x1: 62,
          y1: 96,
          x2: 218,
          y2: 184,
          color: secondary,
          radius: 18,
          thickness: 3,
        );
        break;

      case 'jar':
        // Wide ribbed lid + rounded container + wrap label
        _fillRoundedRect(
          canvas,
          x1: 70,
          y1: 44,
          x2: 210,
          y2: 78,
          color: secondary,
          radius: 8,
        );
        _fillRoundedRect(
          canvas,
          x1: 64,
          y1: 74,
          x2: 216,
          y2: 240,
          color: primaryDark,
          radius: 26,
        );
        _fillRoundedRect(
          canvas,
          x1: 68,
          y1: 78,
          x2: 210,
          y2: 234,
          color: primary,
          radius: 22,
        );
        _fillRoundedRect(
          canvas,
          x1: 76,
          y1: 112,
          x2: 204,
          y2: 206,
          color: cream,
          radius: 10,
        );
        _strokeRoundedRect(
          canvas,
          x1: 76,
          y1: 112,
          x2: 204,
          y2: 206,
          color: secondary,
          radius: 10,
          thickness: 2,
        );
        break;

      case 'pouch':
        // Stand-up retail pouch with sealed top gusset & accent swoosh
        _fillRoundedRect(
          canvas,
          x1: 58,
          y1: 28,
          x2: 222,
          y2: 250,
          color: primaryDark,
          radius: 16,
        );
        _fillRoundedRect(
          canvas,
          x1: 62,
          y1: 32,
          x2: 216,
          y2: 244,
          color: primary,
          radius: 14,
        );
        // Top zip/heat seal bar
        _fillRoundedRect(
          canvas,
          x1: 62,
          y1: 32,
          x2: 216,
          y2: 52,
          color: primaryLight,
          radius: 6,
        );
        _fillCircle(
          canvas,
          x: 140,
          y: 148,
          radius: 56,
          color: secondary,
        );
        _fillRoundedRect(
          canvas,
          x1: 72,
          y1: 106,
          x2: 208,
          y2: 196,
          color: cream,
          radius: 12,
        );
        break;

      default: // 'box'
        // 3D retail carton with header flap & front display panel
        _fillRoundedRect(
          canvas,
          x1: 52,
          y1: 34,
          x2: 228,
          y2: 246,
          color: primaryDark,
          radius: 14,
        );
        _fillRoundedRect(
          canvas,
          x1: 56,
          y1: 38,
          x2: 220,
          y2: 240,
          color: primary,
          radius: 12,
        );
        _fillRoundedRect(
          canvas,
          x1: 62,
          y1: 42,
          x2: 214,
          y2: 74,
          color: primaryLight,
          radius: 8,
        );
        _fillRoundedRect(
          canvas,
          x1: 66,
          y1: 96,
          x2: 210,
          y2: 208,
          color: cream,
          radius: 10,
        );
        _strokeRoundedRect(
          canvas,
          x1: 66,
          y1: 96,
          x2: 210,
          y2: 208,
          color: secondary,
          radius: 10,
          thickness: 2,
        );
        break;
    }

    // Top Brand Ribbon Pill
    if (spec.brandTag.isNotEmpty) {
      final tagWidth = (spec.brandTag.length * 10 + 28).clamp(76, 172);
      final left = (size - tagWidth) ~/ 2;
      final ribbonY = spec.shape == 'chocolate'
          ? 84
          : (spec.shape == 'soap' ? 78 : 50);
      _fillRoundedRect(
        canvas,
        x1: left,
        y1: ribbonY,
        x2: left + tagWidth,
        y2: ribbonY + 24,
        color: secondary,
        radius: 10,
      );
      img.drawString(
        canvas,
        spec.brandTag,
        font: img.arial14,
        x: null,
        y: ribbonY + 5,
        color: _isLightRgb(spec.secondaryRgb) ? inkDark : white,
      );
    }

    // Center Product Label (drawn inside cream card on all shapes)
    final titleY = spec.shape == 'chocolate' ? 128 : 132;
    img.drawString(
      canvas,
      spec.titleLine,
      font: img.arial24,
      x: null,
      y: titleY,
      color: inkDark,
    );
    if (spec.subLine.isNotEmpty) {
      img.drawString(
        canvas,
        spec.subLine,
        font: img.arial14,
        x: null,
        y: titleY + 30,
        color: primaryDark,
      );
    }

    // Optional Price / Variant Badge at bottom
    if (spec.priceBadge.isNotEmpty) {
      final badgeY = spec.shape == 'chocolate'
          ? 180
          : (spec.shape == 'soap' ? 186 : 214);
      _fillRoundedRect(
        canvas,
        x1: 96,
        y1: badgeY,
        x2: 184,
        y2: badgeY + 24,
        color: primaryDark,
        radius: 10,
      );
      _strokeRoundedRect(
        canvas,
        x1: 96,
        y1: badgeY,
        x2: 184,
        y2: badgeY + 24,
        color: secondary,
        radius: 10,
        thickness: 1,
      );
      img.drawString(
        canvas,
        spec.priceBadge,
        font: img.arial14,
        x: null,
        y: badgeY + 5,
        color: white,
      );
    }

    return Uint8List.fromList(img.encodePng(canvas, level: 6));
  }

  static bool _isInsideRoundedRect(
    int px,
    int py,
    int left,
    int top,
    int right,
    int bottom,
    int radius,
  ) {
    if (px < left || px > right || py < top || py > bottom) return false;
    final rad = radius.clamp(0, math.min((right - left) ~/ 2, (bottom - top) ~/ 2));
    if (rad <= 0) return true;
    final r2 = rad * rad;
    if (px < left + rad && py < top + rad) {
      final dx = (left + rad) - px;
      final dy = (top + rad) - py;
      return dx * dx + dy * dy <= r2;
    }
    if (px > right - rad && py < top + rad) {
      final dx = px - (right - rad);
      final dy = (top + rad) - py;
      return dx * dx + dy * dy <= r2;
    }
    if (px < left + rad && py > bottom - rad) {
      final dx = (left + rad) - px;
      final dy = py - (bottom - rad);
      return dx * dx + dy * dy <= r2;
    }
    if (px > right - rad && py > bottom - rad) {
      final dx = px - (right - rad);
      final dy = py - (bottom - rad);
      return dx * dx + dy * dy <= r2;
    }
    return true;
  }

  static void _fillRoundedRect(
    img.Image canvas, {
    required int x1,
    required int y1,
    required int x2,
    required int y2,
    required img.ColorRgba8 color,
    int radius = 0,
  }) {
    final left = math.min(x1, x2).clamp(0, canvas.width - 1);
    final top = math.min(y1, y2).clamp(0, canvas.height - 1);
    final right = math.max(x1, x2).clamp(0, canvas.width - 1);
    final bottom = math.max(y1, y2).clamp(0, canvas.height - 1);
    for (int py = top; py <= bottom; py++) {
      for (int px = left; px <= right; px++) {
        if (_isInsideRoundedRect(px, py, left, top, right, bottom, radius)) {
          canvas.getPixel(px, py).set(color);
        }
      }
    }
  }

  static void _strokeRoundedRect(
    img.Image canvas, {
    required int x1,
    required int y1,
    required int x2,
    required int y2,
    required img.ColorRgba8 color,
    int radius = 0,
    int thickness = 1,
  }) {
    final left = math.min(x1, x2).clamp(0, canvas.width - 1);
    final top = math.min(y1, y2).clamp(0, canvas.height - 1);
    final right = math.max(x1, x2).clamp(0, canvas.width - 1);
    final bottom = math.max(y1, y2).clamp(0, canvas.height - 1);
    final innerLeft = left + thickness;
    final innerTop = top + thickness;
    final innerRight = right - thickness;
    final innerBottom = bottom - thickness;
    final innerRadius = math.max(0, radius - thickness);

    for (int py = top; py <= bottom; py++) {
      for (int px = left; px <= right; px++) {
        if (!_isInsideRoundedRect(px, py, left, top, right, bottom, radius)) {
          continue;
        }
        if (innerLeft <= innerRight &&
            innerTop <= innerBottom &&
            _isInsideRoundedRect(
              px,
              py,
              innerLeft,
              innerTop,
              innerRight,
              innerBottom,
              innerRadius,
            )) {
          continue;
        }
        canvas.getPixel(px, py).set(color);
      }
    }
  }

  static void _fillCircle(
    img.Image canvas, {
    required int x,
    required int y,
    required int radius,
    required img.ColorRgba8 color,
  }) {
    final left = math.max(0, x - radius);
    final right = math.min(canvas.width - 1, x + radius);
    final top = math.max(0, y - radius);
    final bottom = math.min(canvas.height - 1, y + radius);
    final r2 = radius * radius;
    for (int py = top; py <= bottom; py++) {
      for (int px = left; px <= right; px++) {
        final dx = px - x;
        final dy = py - y;
        if (dx * dx + dy * dy <= r2) {
          canvas.getPixel(px, py).set(color);
        }
      }
    }
  }

  static img.ColorRgba8 _rgba(List<int> rgb) =>
      img.ColorRgba8(rgb[0], rgb[1], rgb[2], 255);

  static List<int> _shadeRgb(List<int> rgb, double factor) => [
    (rgb[0] * factor).round().clamp(0, 255),
    (rgb[1] * factor).round().clamp(0, 255),
    (rgb[2] * factor).round().clamp(0, 255),
  ];

  static List<int> _tintRgb(List<int> rgb, double amount) => [
    (rgb[0] + (255 - rgb[0]) * amount).round().clamp(0, 255),
    (rgb[1] + (255 - rgb[1]) * amount).round().clamp(0, 255),
    (rgb[2] + (255 - rgb[2]) * amount).round().clamp(0, 255),
  ];

  static bool _isLightRgb(List<int> rgb) =>
      (rgb[0] * 299 + rgb[1] * 587 + rgb[2] * 114) / 1000 > 155;

  static List<int>? _tryParseHex(String? hex) {
    if (hex == null) return null;
    final clean = hex.trim().replaceAll('#', '');
    if (clean.length != 6) return null;
    final v = int.tryParse(clean, radix: 16);
    if (v == null) return null;
    return [(v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF];
  }

  static _PackshotSpec _resolvePackshotSpec({
    required String productName,
    required String company,
    required String category,
    String? shape,
    String? primaryHex,
    String? secondaryHex,
    String? priceTag,
  }) {
    final combined = '$productName $company $category'.toLowerCase();

    // Brand-faithful default palettes
    List<int> pRgb = const [29, 78, 216];
    List<int> sRgb = const [245, 158, 11];
    String? inferredShape;

    if (combined.contains('cadbury') ||
        combined.contains('dairy milk') ||
        combined.contains('bournville') ||
        combined.contains('perk') ||
        combined.contains('5 star')) {
      pRgb = const [74, 20, 140]; // Iconic Cadbury Purple
      sRgb = const [245, 197, 66]; // Gold
      inferredShape = 'chocolate';
    } else if (combined.contains('dabur') ||
        combined.contains('amla') ||
        combined.contains('vatika') ||
        combined.contains('chyawanprash')) {
      pRgb = const [27, 94, 32];
      sRgb = const [255, 193, 7];
    } else if (combined.contains('santoor')) {
      pRgb = const [230, 81, 0];
      sRgb = const [255, 224, 178];
    } else if (combined.contains('dettol') || combined.contains('lizol')) {
      pRgb = const [0, 105, 92];
      sRgb = const [224, 242, 241];
    } else if (combined.contains('fena') ||
        combined.contains('surf') ||
        combined.contains('rin') ||
        combined.contains('ariel') ||
        combined.contains('tide') ||
        combined.contains('wheel')) {
      pRgb = const [21, 101, 192];
      sRgb = const [255, 214, 0];
    } else if (combined.contains('parle') ||
        combined.contains('maggi') ||
        combined.contains('amul') ||
        combined.contains('britannia') ||
        combined.contains('kitkat')) {
      pRgb = const [198, 40, 40];
      sRgb = const [255, 202, 40];
    } else if (combined.contains('colgate') ||
        combined.contains('lifebuoy') ||
        combined.contains('lux')) {
      pRgb = const [183, 28, 28];
      sRgb = const [241, 245, 249];
    } else if (combined.contains('dove') ||
        combined.contains('nivea') ||
        combined.contains('clinic')) {
      pRgb = const [15, 76, 129];
      sRgb = const [226, 232, 240];
    } else if (combined.contains('wipro') ||
        combined.contains('emami') ||
        combined.contains('imami')) {
      pRgb = const [13, 148, 136];
      sRgb = const [254, 240, 138];
    }

    pRgb = _tryParseHex(primaryHex) ?? pRgb;
    sRgb = _tryParseHex(secondaryHex) ?? sRgb;

    final resolvedShape = _resolveShape(
      explicitShape: shape,
      inferredShape: inferredShape,
      combined: combined,
    );

    final asciiName = productName
        .replaceAll(RegExp(r'[^\x20-\x7E]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final asciiCompany = company
        .replaceAll(RegExp(r'[^\x20-\x7E]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .toUpperCase();

    final mrpMatch = RegExp(
      r'(?:RS\.?|MRP|INR)\s*([0-9]+(?:\.[0-9]+)?)',
      caseSensitive: false,
    ).firstMatch(asciiName);
    final rawPrice = (priceTag != null && priceTag.trim().isNotEmpty)
        ? priceTag.trim()
        : (mrpMatch != null ? 'RS ${mrpMatch.group(1)}' : '');

    final cleanTitle = asciiName
        .replaceAll(
          RegExp(r'\b(?:RS\.?|MRP|INR)\s*[0-9]+(?:\.[0-9]+)?',
              caseSensitive: false),
          '',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final words = cleanTitle
        .split(' ')
        .where((w) => w.isNotEmpty)
        .toList();
    String line1 = words.isEmpty
        ? 'SKU'
        : words.first.toUpperCase();
    if (line1.length > 9) line1 = line1.substring(0, 9);
    String line2 = words.length > 1
        ? words.skip(1).join(' ').toUpperCase()
        : category
            .replaceAll(RegExp(r'[^\x20-\x7E]'), ' ')
            .trim()
            .toUpperCase();
    if (line2.length > 14) line2 = line2.substring(0, 14);

    final brandTag = asciiCompany.isNotEmpty && asciiCompany != 'GENERAL'
        ? (asciiCompany.length > 12
              ? asciiCompany.substring(0, 12)
              : asciiCompany)
        : (words.isNotEmpty ? line1 : 'PACK');

    return _PackshotSpec(
      shape: resolvedShape,
      primaryRgb: pRgb,
      secondaryRgb: sRgb,
      brandTag: brandTag,
      titleLine: line1,
      subLine: line2,
      priceBadge: rawPrice.length > 10 ? rawPrice.substring(0, 10) : rawPrice,
    );
  }

  static String _resolveShape({
    String? explicitShape,
    String? inferredShape,
    required String combined,
  }) {
    const allowed = {'chocolate', 'bottle', 'soap', 'jar', 'pouch', 'box'};
    final normExplicit = explicitShape?.trim().toLowerCase();
    if (normExplicit != null && allowed.contains(normExplicit)) {
      return normExplicit;
    }
    if (inferredShape != null && allowed.contains(inferredShape)) {
      return inferredShape;
    }
    if (combined.contains('choco') ||
        combined.contains('bar') ||
        combined.contains('wafer') ||
        combined.contains('biscuit')) {
      return 'chocolate';
    }
    if (combined.contains('oil') ||
        combined.contains('shampoo') ||
        combined.contains('ml') ||
        combined.contains('ltr') ||
        combined.contains('juice') ||
        combined.contains('syrup') ||
        combined.contains('liquid') ||
        combined.contains('bottle')) {
      return 'bottle';
    }
    if (combined.contains('soap') || combined.contains('cake')) {
      return 'soap';
    }
    if (combined.contains('cream') ||
        combined.contains('ghee') ||
        combined.contains('honey') ||
        combined.contains('jar') ||
        combined.contains('tub') ||
        combined.contains('balm')) {
      return 'jar';
    }
    if (combined.contains('powder') ||
        combined.contains('pouch') ||
        combined.contains('tea') ||
        combined.contains('coffee') ||
        combined.contains('detergent') ||
        combined.contains('chips') ||
        combined.contains('masala')) {
      return 'pouch';
    }
    return 'box';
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

class _PackshotSpec {
  final String shape;
  final List<int> primaryRgb;
  final List<int> secondaryRgb;
  final String brandTag;
  final String titleLine;
  final String subLine;
  final String priceBadge;

  const _PackshotSpec({
    required this.shape,
    required this.primaryRgb,
    required this.secondaryRgb,
    required this.brandTag,
    required this.titleLine,
    required this.subLine,
    required this.priceBadge,
  });
}
