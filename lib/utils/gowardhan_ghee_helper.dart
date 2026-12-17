import 'rate_precision.dart';

/// Special KG-to-bottles conversion and reverse MRP Margin pricing helpers
/// exclusively for Gowardhan Pure Cow Ghee SKUs during order booking & billing.
class GowardhanGheeHelper {
  const GowardhanGheeHelper._();

  /// Standard outlet ₹/KG margin presets for Gowardhan Ghee.
  static const List<double> standardMarginsPerKg = <double>[
    90.0,
    95.0,
    100.0,
    110.0,
  ];

  static final RegExp _gheeWordRe = RegExp(r'\bghee\b', caseSensitive: false);
  static final RegExp _gowBrandRe = RegExp(
    r'\b(?:gowardhan|govardhan|gow)\b',
    caseSensitive: false,
  );
  static final RegExp _packMeasureRe = RegExp(
    r'(\d+(?:\.\d+)?)\s*(KG|LTR|L|GMS?|GR|GM|G|ML)\b',
    caseSensitive: false,
  );

  /// Returns `true` only for Gowardhan Ghee products (excludes Dabur Ghee and
  /// non-Ghee Gowardhan products such as cheese, paneer, chikki, or sweets).
  static bool isGowardhanGhee({
    required String productName,
    String company = '',
    String productId = '',
    String? variantLabel,
  }) {
    final nameCombined = '${productName.trim()} ${variantLabel?.trim() ?? ''}';
    if (!_gheeWordRe.hasMatch(nameCombined)) return false;

    if (_gowBrandRe.hasMatch(company) || _gowBrandRe.hasMatch(nameCombined)) {
      return true;
    }
    final idLower = productId.trim().toLowerCase();
    return idLower.contains('gowardhan') ||
        idLower.contains('govardhan') ||
        idLower.contains('_gow_');
  }

  /// Extracts pack size in millilitres / grams from variant/name/packing
  /// (e.g. `100ML -> 100`, `1L / 1000ML / 1KG -> 1000`, `500ML -> 500`).
  static double packMlOrGrams({
    required String productName,
    String? packing,
    String? variantLabel,
  }) {
    for (final source in <String?>[variantLabel, productName, packing]) {
      final raw = source?.trim() ?? '';
      if (raw.isEmpty) continue;
      final match = _packMeasureRe.firstMatch(raw);
      if (match == null) continue;
      final val = double.tryParse(match.group(1) ?? '');
      if (val == null || val <= 0) continue;
      final unit = (match.group(2) ?? '').toUpperCase();
      if (unit == 'KG' || unit == 'L' || unit == 'LTR') {
        return val * 1000.0;
      }
      return val;
    }
    return 0.0;
  }

  /// Number of bottles/packs per 1 KG (1000 ml / g), e.g.:
  /// - `100ML` -> `10`
  /// - `200ML` -> `5`
  /// - `500ML` -> `2`
  /// - `1000ML` / `1L` -> `1`
  /// - `20ML` -> `50`
  static double unitsPerKg({
    required String productName,
    String? packing,
    String? variantLabel,
  }) {
    final ml = packMlOrGrams(
      productName: productName,
      packing: packing,
      variantLabel: variantLabel,
    );
    if (ml <= 0) return 0.0;
    return 1000.0 / ml;
  }

  /// Equivalent KG weight of 1 Case (`unitsPerCase / unitsPerKg`).
  static double caseWeightKg({
    required String productName,
    required int unitsPerCase,
    String? packing,
    String? variantLabel,
  }) {
    final upk = unitsPerKg(
      productName: productName,
      packing: packing,
      variantLabel: variantLabel,
    );
    if (upk <= 0 || unitsPerCase <= 0) return 0.0;
    return unitsPerCase / upk;
  }

  /// Converts ordered total units into equivalent KG.
  static double kgFromUnits({
    required int totalUnits,
    required double unitsPerKg,
  }) {
    if (totalUnits <= 0 || unitsPerKg <= 0) return 0.0;
    return ((totalUnits / unitsPerKg) * 1000.0).round() / 1000.0;
  }

  /// Converts a KG quantity into rounded whole bottles and normalized CS + UT.
  static ({int cases, int units, int totalUnits}) unitsFromKg({
    required double kg,
    required double unitsPerKg,
    required int unitsPerCase,
  }) {
    if (kg <= 0 || unitsPerKg <= 0 || !kg.isFinite) {
      return (cases: 0, units: 0, totalUnits: 0);
    }
    final rawTotal = (kg * unitsPerKg).round().clamp(0, 9999999);
    final upc = unitsPerCase > 0 ? unitsPerCase : 1;
    if (upc > 1) {
      return (
        cases: rawTotal ~/ upc,
        units: rawTotal % upc,
        totalUnits: rawTotal,
      );
    }
    return (cases: rawTotal, units: 0, totalUnits: rawTotal);
  }

  /// Reverse-calculates bill Rate & Discount % from outlet ₹/KG margin off MRP:
  ///   `targetBottleWithGst = mrp - (marginPerKg / unitsPerKg)`
  /// When `targetBottleWithGst <= catalogSaleRateWithGst`, keeps [catalogRate]
  /// untouched and computes exact `discountPercent` off `catalogSaleRateWithGst`.
  /// Otherwise keeps `discountPercent = 0` and computes adjusted taxable [rate].
  static ({
    double rate,
    double discountPercent,
    double netBottleWithGst,
    double netPerKgWithGst,
  }) reverseFromMarginPerKg({
    required double mrp,
    required double catalogRate,
    required double gstPercent,
    required double unitsPerKg,
    required double marginPerKg,
  }) {
    if (mrp <= 0 ||
        unitsPerKg <= 0 ||
        marginPerKg <= 0 ||
        !marginPerKg.isFinite) {
      final baseWithGst = netBottleRateWithGst(
        taxableRate: catalogRate,
        gstPercent: gstPercent,
      );
      return (
        rate: catalogRate,
        discountPercent: 0.0,
        netBottleWithGst: baseWithGst,
        netPerKgWithGst: unitsPerKg > 0 ? baseWithGst * unitsPerKg : 0.0,
      );
    }

    final safeGst = gstPercent.clamp(0.0, 100.0);
    final marginPerBottle = marginPerKg / unitsPerKg;
    final targetNetWithGst =
        (mrp - marginPerBottle).clamp(0.01, mrp).toDouble();
    final catalogWithGst = netBottleRateWithGst(
      taxableRate: catalogRate,
      gstPercent: safeGst,
    );

    late final double resolvedRate;
    late final double resolvedDiscPct;
    if (catalogRate > 0 &&
        catalogWithGst > 0 &&
        targetNetWithGst <= catalogWithGst) {
      resolvedRate = catalogRate;
      resolvedDiscPct = RatePrecision.round(
        ((catalogWithGst - targetNetWithGst) / catalogWithGst) * 100.0,
      ).clamp(0.0, 100.0).toDouble();
    } else {
      resolvedDiscPct = 0.0;
      resolvedRate = RatePrecision.round(
        safeGst > 0
            ? targetNetWithGst / (1.0 + (safeGst / 100.0))
            : targetNetWithGst,
      );
    }

    return (
      rate: resolvedRate,
      discountPercent: resolvedDiscPct,
      netBottleWithGst: targetNetWithGst,
      netPerKgWithGst: targetNetWithGst * unitsPerKg,
    );
  }

  static double netBottleRateWithGst({
    required double taxableRate,
    required double gstPercent,
  }) {
    if (taxableRate <= 0) return 0.0;
    return taxableRate * (1.0 + (gstPercent.clamp(0.0, 100.0) / 100.0));
  }

  static String formatKg(double kg) {
    if (kg <= 0 || !kg.isFinite) return '';
    final r = (kg * 1000.0).round() / 1000.0;
    if ((r - r.roundToDouble()).abs() < 0.0005) {
      return '${r.round()}';
    }
    return double.parse(r.toStringAsFixed(3)).toString();
  }

  static String formatUnitsPerKg(double upk) {
    if (upk <= 0 || !upk.isFinite) return '';
    final r = (upk * 100.0).round() / 100.0;
    if ((r - r.roundToDouble()).abs() < 0.005) {
      return '${r.round()}';
    }
    return double.parse(r.toStringAsFixed(2)).toString();
  }
}
