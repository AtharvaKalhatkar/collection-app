import '../utils/firm_details.dart';

/// Which part of the date appears in the invoice number: 2512 / 25 / 25-26.
enum InvoicePeriodToken { yearMonth, year, financialYear, none }

/// Prefix, period and running number of a bill series, the way Tally lets a
/// company configure its voucher numbering.
class InvoiceSeriesConfig {
  final String prefix;
  final String separator;
  final InvoicePeriodToken periodToken;
  final int nextNumber;
  final int numberPadding;

  /// Restart numbering when a new period starts (Tally's default for a
  /// monthly series). Off means one continuous run across periods.
  final bool restartEachPeriod;

  const InvoiceSeriesConfig({
    this.prefix = 'PE',
    this.separator = '-',
    this.periodToken = InvoicePeriodToken.yearMonth,
    this.nextNumber = 1,
    this.numberPadding = 3,
    this.restartEachPeriod = true,
  });

  factory InvoiceSeriesConfig.defaultsFor(String firmKey) =>
      InvoiceSeriesConfig(
        prefix: firmKey.toLowerCase().contains('manas') ? 'MS' : 'PE',
      );

  static ({String prefix, String digits, int number}) _parseInvoiceNumber(
    String raw,
  ) {
    final value = raw.trim();
    final match = RegExp(r'^(.*[^0-9])?([0-9]+)$').firstMatch(value);
    if (match == null ||
        value.length > 40 ||
        RegExp(r'\s').hasMatch(value) ||
        match.group(2)!.length > 12) {
      throw const FormatException(
        'Enter the full bill number ending in digits, e.g. P262707133.',
      );
    }
    final digits = match.group(2)!;
    return (
      prefix: match.group(1) ?? '',
      digits: digits,
      number: int.parse(digits),
    );
  }

  /// Configures the series so the very next saved bill starts from [nextBillNumber].
  factory InvoiceSeriesConfig.startingFrom(String nextBillNumber) {
    final parsed = _parseInvoiceNumber(nextBillNumber);
    return InvoiceSeriesConfig(
      prefix: parsed.prefix,
      separator: '',
      periodToken: InvoicePeriodToken.none,
      nextNumber: parsed.number,
      numberPadding: parsed.digits.length,
      restartEachPeriod: false,
    );
  }

  /// Continue the exact numbering used before migrating to this ERP. Keep the
  /// supplied text and zero padding; do not infer or reset a financial year.
  factory InvoiceSeriesConfig.continueAfter(String lastInvoice) {
    final parsed = _parseInvoiceNumber(lastInvoice);
    return InvoiceSeriesConfig(
      prefix: parsed.prefix,
      separator: '',
      periodToken: InvoicePeriodToken.none,
      nextNumber: parsed.number + 1,
      numberPadding: parsed.digits.length,
      restartEachPeriod: false,
    );
  }

  static int _pow10(int exponent) {
    var result = 1;
    for (var i = 0; i < exponent; i++) {
      result *= 10;
    }
    return result;
  }

  /// Extract only this series' counter, never a date or another series' number.
  /// A date restricts matching to that period; otherwise accept any period.
  int? numberFrom(String invoice, {DateTime? date}) {
    final periodPattern = date != null
        ? RegExp.escape(periodLabel(date))
        : switch (periodToken) {
            InvoicePeriodToken.yearMonth => r'\d{4}',
            InvoicePeriodToken.year => r'\d{2}',
            InvoicePeriodToken.financialYear => r'\d{2}-\d{2}',
            InvoicePeriodToken.none => '',
          };
    final stem = [
      RegExp.escape(prefix.trim()),
      periodPattern,
    ].where((part) => part.isNotEmpty).join(RegExp.escape(separator));
    final boundary = stem.isEmpty ? '' : RegExp.escape(separator);
    final match = RegExp(
      '^$stem$boundary([0-9]+)\$',
      caseSensitive: false,
    ).firstMatch(invoice.trim());
    if (match == null) return null;
    final rawDigits = match.group(1)!;
    final parsed = int.tryParse(rawDigits);
    if (parsed == null || !_matchesDigitWidth(rawDigits, parsed)) {
      return null;
    }
    return parsed;
  }

  bool _matchesDigitWidth(String rawDigits, int parsed) {
    final pad = numberPadding < 1 ? 1 : numberPadding;
    if (rawDigits.length == pad) return true;

    // Unpadded series (padding == 1): accept any non-zero-padded counter.
    if (pad == 1) return !rawDigits.startsWith('0');

    // Legacy shorter numbers (e.g. P6940 on a 9-digit series) or extra leading
    // zeros belong to a different series format.
    if (rawDigits.length < pad || rawDigits.startsWith('0')) return false;

    final minNext = nextNumber <= 0 ? 1 : nextNumber;
    final nextWidth = minNext.toString().length;
    if (rawDigits.length == nextWidth) return true;
    if (pad > 14) return false;

    // Allow natural sequential rollover (e.g. M999 -> M1000 with padding 3),
    // while ignoring typo outliers like 10-digit P2262706939 on a 9-digit
    // P262707122 series.
    final threshold = _pow10(pad);
    final nearRollover = minNext >= threshold - (threshold ~/ 10);
    return nearRollover &&
        rawDigits.length == pad + 1 &&
        parsed >= threshold &&
        parsed < threshold * 2;
  }

  String periodLabel(DateTime date) {
    final yy = (date.year % 100).toString().padLeft(2, '0');
    switch (periodToken) {
      case InvoicePeriodToken.yearMonth:
        return '$yy${date.month.toString().padLeft(2, '0')}';
      case InvoicePeriodToken.year:
        return yy;
      case InvoicePeriodToken.financialYear:
        final startYear = date.month >= 4 ? date.year : date.year - 1;
        final from = (startYear % 100).toString().padLeft(2, '0');
        final to = ((startYear + 1) % 100).toString().padLeft(2, '0');
        return '$from-$to';
      case InvoicePeriodToken.none:
        return '';
    }
  }

  String format(DateTime date, int number) {
    final padded = number.toString().padLeft(numberPadding, '0');
    final parts = <String>[
      prefix.trim(),
      periodLabel(date),
      padded,
    ].where((p) => p.isNotEmpty);
    return parts.join(separator);
  }

  String preview([DateTime? date]) =>
      format(date ?? DateTime.now(), nextNumber);

  InvoiceSeriesConfig copyWith({
    String? prefix,
    String? separator,
    InvoicePeriodToken? periodToken,
    int? nextNumber,
    int? numberPadding,
    bool? restartEachPeriod,
  }) {
    return InvoiceSeriesConfig(
      prefix: prefix ?? this.prefix,
      separator: separator ?? this.separator,
      periodToken: periodToken ?? this.periodToken,
      nextNumber: nextNumber ?? this.nextNumber,
      numberPadding: numberPadding ?? this.numberPadding,
      restartEachPeriod: restartEachPeriod ?? this.restartEachPeriod,
    );
  }

  Map<String, dynamic> toJson() => {
    'prefix': prefix,
    'separator': separator,
    'periodToken': periodToken.name,
    'nextNumber': nextNumber,
    'numberPadding': numberPadding,
    'restartEachPeriod': restartEachPeriod,
  };

  factory InvoiceSeriesConfig.fromJson(Map<String, dynamic> json) {
    final tokenName = json['periodToken']?.toString() ?? '';
    return InvoiceSeriesConfig(
      prefix: json['prefix']?.toString() ?? 'PE',
      separator: json['separator']?.toString() ?? '-',
      periodToken: InvoicePeriodToken.values.firstWhere(
        (t) => t.name == tokenName,
        orElse: () => InvoicePeriodToken.yearMonth,
      ),
      nextNumber: (json['nextNumber'] as num?)?.toInt() ?? 1,
      numberPadding: (json['numberPadding'] as num?)?.toInt() ?? 3,
      restartEachPeriod: json['restartEachPeriod'] as bool? ?? true,
    );
  }
}

/// Everything printed in the letterhead of one firm's bill. Empty fields fall
/// back to the built-in firm details.
class FirmBillProfile {
  final String id;
  final String invoiceTitle;
  final String address;
  final String gstin;
  final List<String> fssaiNumbers;
  final String email;
  final String mobile;
  final String stateName;
  final String stateCode;
  final String bankName;
  final String branch;
  final String accountNumber;
  final String accountType;
  final String ifscCode;
  final String upiId;

  const FirmBillProfile({
    required this.id,
    required this.invoiceTitle,
    required this.address,
    required this.gstin,
    required this.fssaiNumbers,
    required this.email,
    required this.mobile,
    required this.stateName,
    required this.stateCode,
    required this.bankName,
    required this.branch,
    required this.accountNumber,
    required this.accountType,
    required this.ifscCode,
    required this.upiId,
  });

  factory FirmBillProfile.fromBase(String id, FirmBankInfo base) =>
      FirmBillProfile(
        id: id,
        invoiceTitle: base.displayInvoiceTitle,
        address: base.address,
        gstin: base.gstin,
        fssaiNumbers: List<String>.from(base.fssaiNumbers),
        email: base.email,
        mobile: base.mobileNumber,
        stateName: base.stateName,
        stateCode: base.stateCode,
        bankName: base.bankName,
        branch: base.branch,
        accountNumber: base.accountNumber,
        accountType: base.accountType,
        ifscCode: base.ifscCode,
        upiId: base.upiId,
      );

  bool get isDefaultForBase {
    final base = FirmDetailsHelper.baseFor(id);
    if (base == null) return false;
    final original = FirmBillProfile.fromBase(id, base);
    return toJson().toString() == original.toJson().toString();
  }

  FirmBankInfo applyTo(FirmBankInfo base) {
    String pick(String value, String fallback) =>
        value.trim().isEmpty ? fallback : value.trim();
    return FirmBankInfo(
      firmName: base.firmName,
      shortName: base.shortName,
      bankName: pick(bankName, base.bankName),
      branch: pick(branch, base.branch),
      accountNumber: pick(accountNumber, base.accountNumber),
      accountType: pick(accountType, base.accountType),
      ifscCode: pick(ifscCode, base.ifscCode),
      upiId: pick(upiId, base.upiId),
      mobileNumber: pick(mobile, base.mobileNumber),
      companies: base.companies,
      primaryColor: base.primaryColor,
      lightColor: base.lightColor,
      invoiceTitleName: pick(invoiceTitle, base.displayInvoiceTitle),
      address: pick(address, base.address),
      fssaiNumbers: fssaiNumbers.isEmpty ? base.fssaiNumbers : fssaiNumbers,
      gstin: pick(gstin, base.gstin),
      email: pick(email, base.email),
      stateName: pick(stateName, base.stateName),
      stateCode: pick(stateCode, base.stateCode),
    );
  }

  FirmBillProfile copyWith({
    String? invoiceTitle,
    String? address,
    String? gstin,
    List<String>? fssaiNumbers,
    String? email,
    String? mobile,
    String? stateName,
    String? stateCode,
    String? bankName,
    String? branch,
    String? accountNumber,
    String? accountType,
    String? ifscCode,
    String? upiId,
  }) {
    return FirmBillProfile(
      id: id,
      invoiceTitle: invoiceTitle ?? this.invoiceTitle,
      address: address ?? this.address,
      gstin: gstin ?? this.gstin,
      fssaiNumbers: fssaiNumbers ?? this.fssaiNumbers,
      email: email ?? this.email,
      mobile: mobile ?? this.mobile,
      stateName: stateName ?? this.stateName,
      stateCode: stateCode ?? this.stateCode,
      bankName: bankName ?? this.bankName,
      branch: branch ?? this.branch,
      accountNumber: accountNumber ?? this.accountNumber,
      accountType: accountType ?? this.accountType,
      ifscCode: ifscCode ?? this.ifscCode,
      upiId: upiId ?? this.upiId,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'invoiceTitle': invoiceTitle,
    'address': address,
    'gstin': gstin,
    'fssaiNumbers': fssaiNumbers,
    'email': email,
    'mobile': mobile,
    'stateName': stateName,
    'stateCode': stateCode,
    'bankName': bankName,
    'branch': branch,
    'accountNumber': accountNumber,
    'accountType': accountType,
    'ifscCode': ifscCode,
    'upiId': upiId,
  };

  factory FirmBillProfile.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString() ?? 'purva';
    final base = FirmDetailsHelper.baseFor(id);
    final fallback = base == null ? null : FirmBillProfile.fromBase(id, base);
    String read(String key) {
      final raw = json[key]?.toString() ?? '';
      return raw.trim().isNotEmpty
          ? raw
          : (fallback?.toJson()[key]?.toString() ?? '');
    }
    final fssaiRaw = json['fssaiNumbers'];
    var resolvedMobile = read('mobile').trim();
    if (RegExp(r'^(\+91[\s-]?)?93098[\s-]?62465$').hasMatch(resolvedMobile)) {
      resolvedMobile = '+91 84596 71694';
    }
    return FirmBillProfile(
      id: id,
      invoiceTitle: read('invoiceTitle'),
      address: read('address'),
      gstin: read('gstin'),
      fssaiNumbers: fssaiRaw is List
          ? fssaiRaw.map((e) => e.toString()).toList()
          : (fallback?.fssaiNumbers ?? const <String>[]),
      email: read('email'),
      mobile: resolvedMobile,
      stateName: read('stateName'),
      stateCode: read('stateCode'),
      bankName: read('bankName'),
      branch: read('branch'),
      accountNumber: read('accountNumber'),
      accountType: read('accountType'),
      ifscCode: read('ifscCode'),
      upiId: read('upiId'),
    );
  }
}

/// What the printed bill carries besides the firm letterhead.
class ErpPrintSettings {
  final String invoiceHeading;
  final bool showTerms;
  final String defaultTerms;
  final bool showDeclaration;
  final String declarationText;
  final bool showSignature;
  final String signatureLabel;
  final bool showFooter;
  final String footerText;

  const ErpPrintSettings({
    this.invoiceHeading = 'TAX INVOICE',
    this.showTerms = true,
    this.defaultTerms = '',
    this.showDeclaration = true,
    this.declarationText =
        'We declare that this invoice shows the actual price of the goods described and that all particulars are true and correct.',
    this.showSignature = true,
    this.signatureLabel = 'Authorised Signatory',
    this.showFooter = true,
    this.footerText = 'This is a Computer Generated Invoice',
  });

  ErpPrintSettings copyWith({
    String? invoiceHeading,
    bool? showTerms,
    String? defaultTerms,
    bool? showDeclaration,
    String? declarationText,
    bool? showSignature,
    String? signatureLabel,
    bool? showFooter,
    String? footerText,
  }) {
    return ErpPrintSettings(
      invoiceHeading: invoiceHeading ?? this.invoiceHeading,
      showTerms: showTerms ?? this.showTerms,
      defaultTerms: defaultTerms ?? this.defaultTerms,
      showDeclaration: showDeclaration ?? this.showDeclaration,
      declarationText: declarationText ?? this.declarationText,
      showSignature: showSignature ?? this.showSignature,
      signatureLabel: signatureLabel ?? this.signatureLabel,
      showFooter: showFooter ?? this.showFooter,
      footerText: footerText ?? this.footerText,
    );
  }

  Map<String, dynamic> toJson() => {
    'invoiceHeading': invoiceHeading,
    'showTerms': showTerms,
    'defaultTerms': defaultTerms,
    'showDeclaration': showDeclaration,
    'declarationText': declarationText,
    'showSignature': showSignature,
    'signatureLabel': signatureLabel,
    'showFooter': showFooter,
    'footerText': footerText,
  };

  factory ErpPrintSettings.fromJson(Map<String, dynamic> json) {
    const d = ErpPrintSettings();
    return ErpPrintSettings(
      invoiceHeading: json['invoiceHeading']?.toString() ?? d.invoiceHeading,
      showTerms: json['showTerms'] as bool? ?? d.showTerms,
      defaultTerms: json['defaultTerms']?.toString() ?? d.defaultTerms,
      showDeclaration: json['showDeclaration'] as bool? ?? d.showDeclaration,
      declarationText: json['declarationText']?.toString() ?? d.declarationText,
      showSignature: json['showSignature'] as bool? ?? d.showSignature,
      signatureLabel: json['signatureLabel']?.toString() ?? d.signatureLabel,
      showFooter: json['showFooter'] as bool? ?? d.showFooter,
      footerText: json['footerText']?.toString() ?? d.footerText,
    );
  }
}

/// Settings for the Tally-style Delivery Load Sheet PDF (orientation,
/// multi-column layout, readable text size, and combining Outlets on page 1).
class ErpLoadSheetSettings {
  final bool landscape;
  final int columnsPerPage;
  final bool combineOutletsInSecondColumn;
  final double fontSize;
  final int rowsPerColumn;
  final bool showCartoonFormula;
  final bool includeItemSheetByDefault;
  final bool includeBillingSheetByDefault;

  const ErpLoadSheetSettings({
    this.landscape = true,
    this.columnsPerPage = 2,
    this.combineOutletsInSecondColumn = true,
    this.fontSize = 10.5,
    this.rowsPerColumn = 36,
    this.showCartoonFormula = true,
    this.includeItemSheetByDefault = true,
    this.includeBillingSheetByDefault = true,
  });

  ErpLoadSheetSettings copyWith({
    bool? landscape,
    int? columnsPerPage,
    bool? combineOutletsInSecondColumn,
    double? fontSize,
    int? rowsPerColumn,
    bool? showCartoonFormula,
    bool? includeItemSheetByDefault,
    bool? includeBillingSheetByDefault,
  }) {
    return ErpLoadSheetSettings(
      landscape: landscape ?? this.landscape,
      columnsPerPage: (columnsPerPage ?? this.columnsPerPage).clamp(1, 2),
      combineOutletsInSecondColumn:
          combineOutletsInSecondColumn ?? this.combineOutletsInSecondColumn,
      fontSize: (fontSize ?? this.fontSize).clamp(7.5, 13.0).toDouble(),
      rowsPerColumn: (rowsPerColumn ?? this.rowsPerColumn).clamp(10, 48),
      showCartoonFormula: showCartoonFormula ?? this.showCartoonFormula,
      includeItemSheetByDefault:
          includeItemSheetByDefault ?? this.includeItemSheetByDefault,
      includeBillingSheetByDefault:
          includeBillingSheetByDefault ?? this.includeBillingSheetByDefault,
    );
  }

  Map<String, dynamic> toJson() => {
    'loadSheetVersion': 4,
    'landscape': landscape,
    'columnsPerPage': columnsPerPage,
    'combineOutletsInSecondColumn': combineOutletsInSecondColumn,
    'fontSize': fontSize,
    'rowsPerColumn': rowsPerColumn,
    'showCartoonFormula': showCartoonFormula,
    'includeItemSheetByDefault': includeItemSheetByDefault,
    'includeBillingSheetByDefault': includeBillingSheetByDefault,
  };

  factory ErpLoadSheetSettings.fromJson(Map<String, dynamic> json) {
    const d = ErpLoadSheetSettings();
    // Upgrade only the print layout; keep item/outlet inclusion and other
    // saved preferences intact. Version 4 also fills the spare item column
    // with the billing list; later explicit preferences remain configurable.
    final version = (json['loadSheetVersion'] as num?)?.toInt() ?? 0;
    final upgradeLayout = version < 3;
    return ErpLoadSheetSettings(
      landscape: upgradeLayout ? true : json['landscape'] as bool? ?? d.landscape,
      columnsPerPage: upgradeLayout ? 2 :
          ((json['columnsPerPage'] as num?)?.toInt() ?? d.columnsPerPage).clamp(
            1,
            2,
          ),
      combineOutletsInSecondColumn: version < 4 ? true :
          json['combineOutletsInSecondColumn'] as bool? ??
          d.combineOutletsInSecondColumn,
      fontSize: ((json['fontSize'] as num?)?.toDouble() ?? d.fontSize)
          .clamp(upgradeLayout ? 10.5 : 7.5, 13.0)
          .toDouble(),
      rowsPerColumn:
          ((json['rowsPerColumn'] as num?)?.toInt() ?? d.rowsPerColumn).clamp(
            10,
            48,
          ),
      showCartoonFormula:
          json['showCartoonFormula'] as bool? ?? d.showCartoonFormula,
      includeItemSheetByDefault:
          json['includeItemSheetByDefault'] as bool? ??
          d.includeItemSheetByDefault,
      includeBillingSheetByDefault:
          json['includeBillingSheetByDefault'] as bool? ??
          d.includeBillingSheetByDefault,
    );
  }
}

/// The whole company configuration reachable from ERP > Settings.
class ErpSettings {
  final Map<String, FirmBillProfile> firmProfiles;
  final Map<String, InvoiceSeriesConfig> salesSeries;
  final ErpPrintSettings print;
  final ErpLoadSheetSettings loadSheet;
  final Map<String, String> minWorkingDates;

  const ErpSettings({
    required this.firmProfiles,
    required this.salesSeries,
    required this.print,
    this.loadSheet = const ErpLoadSheetSettings(),
    this.minWorkingDates = const {},
  });

  static ErpSettings get defaults => ErpSettings(
    firmProfiles: {
      for (final id in FirmDetailsHelper.profileIds)
        if (FirmDetailsHelper.baseFor(id) != null)
          id: FirmBillProfile.fromBase(id, FirmDetailsHelper.baseFor(id)!),
    },
    salesSeries: {
      'purva': InvoiceSeriesConfig.defaultsFor('purva'),
      'manas': InvoiceSeriesConfig.defaultsFor('manas'),
    },
    print: const ErpPrintSettings(),
    loadSheet: const ErpLoadSheetSettings(),
    minWorkingDates: const {},
  );

  static DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  static String formatIsoDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  static DateTime? parseIsoDate(String? raw) {
    final s = raw?.trim() ?? '';
    if (s.isEmpty) return null;
    final parts = s.split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    if (m < 1 || m > 12 || d < 1 || d > 31) return null;
    final parsed = DateTime(y, m, d);
    if (parsed.year != y || parsed.month != m || parsed.day != d) return null;
    return parsed;
  }

  FirmBillProfile profileFor(String id) =>
      firmProfiles[id] ??
      FirmBillProfile.fromBase(
        id,
        FirmDetailsHelper.baseFor(id) ?? FirmDetailsHelper.purva,
      );

  String seriesKeyForFirm(String firmName) =>
      firmName.toLowerCase().contains('manas') ? 'manas' : 'purva';

  InvoiceSeriesConfig seriesFor(String firmName) =>
      salesSeries[seriesKeyForFirm(firmName)] ??
      InvoiceSeriesConfig.defaultsFor(seriesKeyForFirm(firmName));

  DateTime? minWorkingDateForFirm(String firmName) =>
      parseIsoDate(minWorkingDates[seriesKeyForFirm(firmName)]);

  ErpSettings withMinWorkingDate(String firmName, DateTime date) {
    final key = seriesKeyForFirm(firmName);
    final candidate = dateOnly(date);
    final existing = minWorkingDateForFirm(firmName);
    final effective =
        (existing != null && existing.isAfter(candidate)) ? existing : candidate;
    return copyWith(
      minWorkingDates: {
        ...minWorkingDates,
        key: formatIsoDate(effective),
      },
    );
  }

  /// Combines this settings instance with [other], preserving non-empty
  /// GSTIN, FSSAI, address, contact, and bank fields from [other] whenever
  /// this instance is missing them (preventing desktop updates/resets from
  /// wiping cloud company details).
  ErpSettings mergePreservingNonEmpty(ErpSettings other) {
    String pickStr(String preferred, String backup) =>
        preferred.trim().isNotEmpty ? preferred : backup;
    final nextProfiles = <String, FirmBillProfile>{};
    final allIds = <String>{
      ...other.firmProfiles.keys,
      ...firmProfiles.keys,
    };
    for (final id in allIds) {
      final a = firmProfiles[id];
      final b = other.firmProfiles[id];
      if (a == null && b != null) {
        nextProfiles[id] = b;
      } else if (a != null && b == null) {
        nextProfiles[id] = a;
      } else if (a != null && b != null) {
        nextProfiles[id] = FirmBillProfile(
          id: id,
          invoiceTitle: pickStr(a.invoiceTitle, b.invoiceTitle),
          address: pickStr(a.address, b.address),
          gstin: pickStr(a.gstin, b.gstin),
          fssaiNumbers:
              a.fssaiNumbers.isNotEmpty ? a.fssaiNumbers : b.fssaiNumbers,
          email: pickStr(a.email, b.email),
          mobile: pickStr(a.mobile, b.mobile),
          stateName: pickStr(a.stateName, b.stateName),
          stateCode: pickStr(a.stateCode, b.stateCode),
          bankName: pickStr(a.bankName, b.bankName),
          branch: pickStr(a.branch, b.branch),
          accountNumber: pickStr(a.accountNumber, b.accountNumber),
          accountType: pickStr(a.accountType, b.accountType),
          ifscCode: pickStr(a.ifscCode, b.ifscCode),
          upiId: pickStr(a.upiId, b.upiId),
        );
      }
    }
    return copyWith(firmProfiles: nextProfiles);
  }

  ErpSettings copyWith({
    Map<String, FirmBillProfile>? firmProfiles,
    Map<String, InvoiceSeriesConfig>? salesSeries,
    ErpPrintSettings? print,
    ErpLoadSheetSettings? loadSheet,
    Map<String, String>? minWorkingDates,
  }) {
    return ErpSettings(
      firmProfiles: firmProfiles ?? this.firmProfiles,
      salesSeries: salesSeries ?? this.salesSeries,
      print: print ?? this.print,
      loadSheet: loadSheet ?? this.loadSheet,
      minWorkingDates: minWorkingDates ?? this.minWorkingDates,
    );
  }

  Map<String, dynamic> toJson() => {
    'version': 1,
    'firmProfiles': firmProfiles.map((k, v) => MapEntry(k, v.toJson())),
    'salesSeries': salesSeries.map((k, v) => MapEntry(k, v.toJson())),
    'print': print.toJson(),
    'loadSheet': loadSheet.toJson(),
    if (minWorkingDates.isNotEmpty) 'minWorkingDates': minWorkingDates,
  };

  factory ErpSettings.fromJson(Map<String, dynamic> json) {
    final base = ErpSettings.defaults;
    final profilesJson = json['firmProfiles'];
    final seriesJson = json['salesSeries'];
    final printJson = json['print'];
    final loadSheetJson = json['loadSheet'];
    final minDatesJson = json['minWorkingDates'];
    return ErpSettings(
      firmProfiles: {
        ...base.firmProfiles,
        if (profilesJson is Map)
          for (final entry in profilesJson.entries)
            entry.key.toString(): FirmBillProfile.fromJson(
              Map<String, dynamic>.from(entry.value as Map),
            ),
      },
      salesSeries: {
        ...base.salesSeries,
        if (seriesJson is Map)
          for (final entry in seriesJson.entries)
            entry.key.toString(): InvoiceSeriesConfig.fromJson(
              Map<String, dynamic>.from(entry.value as Map),
            ),
      },
      print: printJson is Map
          ? ErpPrintSettings.fromJson(Map<String, dynamic>.from(printJson))
          : base.print,
      loadSheet: loadSheetJson is Map
          ? ErpLoadSheetSettings.fromJson(
              Map<String, dynamic>.from(loadSheetJson),
            )
          : base.loadSheet,
      minWorkingDates: {
        if (minDatesJson is Map)
          for (final entry in minDatesJson.entries)
            if (parseIsoDate(entry.value?.toString()) != null)
              entry.key.toString(): formatIsoDate(
                parseIsoDate(entry.value?.toString())!,
              ),
      },
    );
  }
}
