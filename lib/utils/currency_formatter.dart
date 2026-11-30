import 'package:intl/intl.dart';

class CurrencyFormatter {
  static final NumberFormat _inFormat = NumberFormat.currency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 0,
  );

  static final NumberFormat _inDecimalFormat = NumberFormat.currency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 2,
  );

  static String format(double amount, {bool showDecimals = false}) {
    if (showDecimals && amount % 1 != 0) {
      return _inDecimalFormat.format(amount);
    }
    return _inFormat.format(amount);
  }

  static String formatCompact(double amount) {
    if (amount >= 10000000) {
      return '₹${(amount / 10000000).toStringAsFixed(2)} Cr';
    } else if (amount >= 100000) {
      return '₹${(amount / 100000).toStringAsFixed(2)} Lakh';
    } else if (amount >= 1000) {
      return '₹${(amount / 1000).toStringAsFixed(1)}k';
    }
    return '₹${amount.toStringAsFixed(0)}';
  }

  /// Formats an amount in standard Indian Tally voucher wording (e.g.
  /// `"INR One Lakh Twenty Three Thousand Four Hundred Fifty Six Only"`).
  static String toIndianWords(double amount) {
    if (!amount.isFinite) return 'INR Zero Only';
    final isNegative = amount < 0;
    final absVal = amount.abs();
    final totalPaise = (absVal * 100).round();
    final rupees = totalPaise ~/ 100;
    final paise = totalPaise % 100;

    final rupeeWords = rupees == 0 ? 'Zero' : _convertIntegerToIndianWords(rupees);
    final prefix = isNegative ? 'Minus ' : '';
    if (paise > 0) {
      final paiseWords = _convertIntegerToIndianWords(paise);
      return '${prefix}INR $rupeeWords and $paiseWords Paise Only';
    }
    return '${prefix}INR $rupeeWords Only';
  }

  static const List<String> _ones = [
    '',
    'One',
    'Two',
    'Three',
    'Four',
    'Five',
    'Six',
    'Seven',
    'Eight',
    'Nine',
    'Ten',
    'Eleven',
    'Twelve',
    'Thirteen',
    'Fourteen',
    'Fifteen',
    'Sixteen',
    'Seventeen',
    'Eighteen',
    'Nineteen',
  ];

  static const List<String> _tens = [
    '',
    '',
    'Twenty',
    'Thirty',
    'Forty',
    'Fifty',
    'Sixty',
    'Seventy',
    'Eighty',
    'Ninety',
  ];

  static String _twoDigits(int n) {
    if (n <= 0) return '';
    if (n < 20) return _ones[n];
    final t = _tens[n ~/ 10];
    final o = _ones[n % 10];
    return o.isEmpty ? t : '$t $o';
  }

  static String _threeDigits(int n) {
    if (n <= 0) return '';
    final hundreds = n ~/ 100;
    final rem = n % 100;
    final parts = <String>[
      if (hundreds > 0) '${_ones[hundreds]} Hundred',
      if (rem > 0) _twoDigits(rem),
    ];
    return parts.join(' ');
  }

  static String _convertIntegerToIndianWords(int n) {
    if (n == 0) return 'Zero';
    final parts = <String>[];
    final crores = n ~/ 10000000;
    final afterCrores = n % 10000000;
    final lakhs = afterCrores ~/ 100000;
    final afterLakhs = afterCrores % 100000;
    final thousands = afterLakhs ~/ 1000;
    final rest = afterLakhs % 1000;

    if (crores > 0) {
      parts.add('${_convertIntegerToIndianWords(crores)} Crore');
    }
    if (lakhs > 0) {
      parts.add('${_twoDigits(lakhs)} Lakh');
    }
    if (thousands > 0) {
      parts.add('${_twoDigits(thousands)} Thousand');
    }
    if (rest > 0) {
      parts.add(_threeDigits(rest));
    }
    return parts.join(' ');
  }
}
