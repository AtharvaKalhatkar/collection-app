/// Unit rates carry more than 2 decimals on purpose.
///
/// A bill rate such as 127.5877 is a real derived value (carton rate divided by
/// units per case, or an inclusive rate backed out of GST). Rounding it to 2
/// decimals before the line amount is built moves the invoice total: 3888 UT at
/// 127.5877 is Rs.4,96,061 while 127.59 gives Rs.4,96,070. Rates therefore keep
/// 4 decimals; money (taxable value, GST, totals) is still rounded to 2.
class RatePrecision {
  const RatePrecision._();

  static const int decimals = 4;
  static const double _scale = 10000.0;

  static double round(double value) {
    if (!value.isFinite) return 0.0;
    return (value * _scale).roundToDouble() / _scale;
  }

  static double parse(
    String raw, {
    double fallback = 0.0,
    bool allowNegative = false,
  }) {
    final parsed = double.tryParse(raw.trim().replaceAll(',', ''));
    if (parsed == null || !parsed.isFinite) return fallback;
    final rounded = round(parsed);
    return (!allowNegative && rounded < 0) ? 0.0 : rounded;
  }

  /// Four decimals with trailing zeros trimmed, never fewer than two:
  /// 58.31 stays "58.31", 127.5 prints "127.50", 127.5877 prints "127.5877".
  static String format(double value) {
    if (!value.isFinite) return '0.00';
    var text = round(value).toStringAsFixed(decimals);
    text = text.replaceFirst(RegExp(r'0+$'), '');
    final dot = text.indexOf('.');
    if (dot < 0) return '${text}.00';
    final fraction = text.length - dot - 1;
    if (fraction < 2) text = text.padRight(dot + 3, '0');
    return text;
  }

  static String formatOrEmpty(double value) => value > 0 ? format(value) : '';
}
