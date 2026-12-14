import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/widgets.dart' as pw;

/// Rendered high-DPI raster snippet for complex Indic/Devanagari strings so
/// `package:pdf` (which lacks OpenType Indic shaping and misplaces pre-base
/// matras like `ि` e.g. rendering `विसावा` as `वसिावा`) prints identically to Flutter UI.
class ShapedPdfTextImage {
  final pw.MemoryImage image;
  final double widthPt;
  final double heightPt;

  const ShapedPdfTextImage({
    required this.image,
    required this.widthPt,
    required this.heightPt,
  });
}

class PdfDevanagariTextRenderer {
  static const String _fontFamily = 'NotoSansDevanagariPdf';
  static bool _fontLoaded = false;

  static final RegExp _devanagariRegex = RegExp(r'[\u0900-\u097F]');

  static bool containsDevanagari(String text) =>
      _devanagariRegex.hasMatch(text);

  static String cacheKey(
    String text, {
    required double fontSize,
    required FontWeight fontWeight,
    required double maxWidthPt,
  }) =>
      '$text|${fontSize.toStringAsFixed(2)}|${fontWeight.value}|${maxWidthPt.toStringAsFixed(1)}';

  static Future<void> _ensureFontLoaded() async {
    if (_fontLoaded) return;
    try {
      final data = await rootBundle.load('assets/fonts/NotoSansDevanagari.ttf');
      final loader = FontLoader(_fontFamily);
      loader.addFont(Future.value(data));
      await loader.load();
      _fontLoaded = true;
    } catch (_) {
      // Fallback to system Indic font when asset loading is stubbed in minimal tests.
    }
  }

  static bool _isInsideFakeAsyncWidgetTest() {
    final binding = WidgetsBinding.instance;
    if (!binding.runtimeType.toString().contains(
      'AutomatedTestWidgetsFlutterBinding',
    )) {
      return false;
    }
    try {
      return (binding as dynamic).inTest == true;
    } catch (_) {
      return false;
    }
  }

  /// Pre-renders all Devanagari text snippets into high-resolution transparent
  /// PNG images using Flutter's HarfBuzz text shaper before synchronous PDF
  /// widget construction.
  static Future<Map<String, ShapedPdfTextImage>> prerenderAll(
    Iterable<
      ({
        String text,
        double fontSize,
        FontWeight fontWeight,
        Color color,
        double maxWidthPt,
      })
    >
    specs,
  ) async {
    final result = <String, ShapedPdfTextImage>{};
    if (_isInsideFakeAsyncWidgetTest()) {
      // Headless widget tests run inside FakeAsync where native Skia toImage()
      // callbacks cannot flush frames; unit tests and production Web/Android run normally.
      return result;
    }
    final toRender =
        specs.where((s) => s.text.trim().isNotEmpty && containsDevanagari(s.text)).toList();
    if (toRender.isEmpty) return result;

    await _ensureFontLoaded();

    const double scale = 6.0;
    for (final spec in toRender) {
      final trimmed = spec.text.trim();
      final key = cacheKey(
        trimmed,
        fontSize: spec.fontSize,
        fontWeight: spec.fontWeight,
        maxWidthPt: spec.maxWidthPt,
      );
      if (result.containsKey(key)) continue;

      final painter = TextPainter(
        text: TextSpan(
          text: trimmed,
          style: TextStyle(
            fontFamily: _fontLoaded ? _fontFamily : null,
            fontFamilyFallback: const ['Noto Sans Devanagari', 'Roboto'],
            fontSize: spec.fontSize * scale,
            fontWeight: spec.fontWeight,
            color: spec.color,
            height: 1.3,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
        textScaler: TextScaler.noScaling,
      )..layout(maxWidth: math.max(20.0, spec.maxWidthPt) * scale);

      const double padY = 3.0;
      const double padX = 2.0;
      final pxW = (painter.width + padX * 2).ceil().clamp(1, 4096);
      final pxH = (painter.height + padY * 2).ceil().clamp(1, 4096);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      painter.paint(canvas, const Offset(padX, padY));
      final picture = recorder.endRecording();
      try {
        final image = await picture.toImage(pxW, pxH).timeout(
          const Duration(seconds: 2),
        );
        try {
          final byteData = await image
              .toByteData(format: ui.ImageByteFormat.png)
              .timeout(const Duration(seconds: 2));
          if (byteData != null) {
            result[key] = ShapedPdfTextImage(
              image: pw.MemoryImage(byteData.buffer.asUint8List()),
              widthPt: pxW / scale,
              heightPt: pxH / scale,
            );
          }
        } finally {
          image.dispose();
        }
      } catch (_) {
        // Safe fallback to plain pw.Text if offscreen PNG rasterization isn't supported.
      } finally {
        picture.dispose();
        painter.dispose();
      }
    }
    return result;
  }

  static pw.Widget buildPdfText(
    String text, {
    required pw.TextStyle style,
    required Map<String, ShapedPdfTextImage> shapedImages,
    double maxWidthPt = 195.0,
    FontWeight? flutterWeight,
  }) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return pw.SizedBox.shrink();
    final fontSize = style.fontSize ?? 5.5;
    final weight = flutterWeight ??
        (style.fontWeight == pw.FontWeight.bold
            ? FontWeight.w700
            : FontWeight.w400);
    final key = cacheKey(
      trimmed,
      fontSize: fontSize,
      fontWeight: weight,
      maxWidthPt: maxWidthPt,
    );
    final shaped = shapedImages[key];
    if (shaped != null) {
      return pw.Align(
        alignment: pw.Alignment.centerLeft,
        child: pw.Image(
          shaped.image,
          width: shaped.widthPt,
          height: shaped.heightPt,
          fit: pw.BoxFit.contain,
        ),
      );
    }
    return pw.Text(trimmed, style: style);
  }
}
