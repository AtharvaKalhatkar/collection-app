import 'dart:convert';
import 'billing_type.dart';
export 'billing_type.dart';
import 'bill_payment_allocation.dart';
import 'inter_firm_journal.dart';
export 'inter_firm_journal.dart';
export 'bill_payment_allocation.dart';
import 'package:intl/intl.dart';

export 'payment_mode.dart';
import 'payment_mode.dart';

class CollectionModel {
  final BillingType billingType;
  static const String _cashCounterCloudPrefix = '__CASH_COUNTER_V1__:';

  final String id;
  final String businessName; // 'Purva Enterprises' or 'Manas Sales'
  final String shopId;
  final String shopName;
  final String routeId;
  final String routeName;
  final String billNumber;
  final double billAmount;
  final double receivedAmount;
  final double discountAmount;
  final double advanceCredited;
  final List<BillPaymentAllocation> billAllocations;
  final List<InterFirmJournal> interFirmJournals;

  /// Marked receipts use the explicit receiving company and bank for accounting.
  final bool isAccountingReceipt;

  /// One physical cash receipt, apportioned to each bill's firm in the books.
  /// Explicitly persisted so historical receipts are never reinterpreted.
  final bool isConsolidatedCash;
  bool get hasInterFirmJournals => interFirmJournals.isNotEmpty;
  final String receiptStatus;
  final DateTime? chequeClearedAt;

  double get collectedAmount => isBounced ? 0 : receivedAmount;
  bool get isBounced => receiptStatus == 'bounced';
  bool get isAwaitingClearance => receiptStatus == 'awaiting_clearance';
  bool get hasBillAllocations => billAllocations.isNotEmpty;

  /// Portion of this receipt credited directly toward settling invoice(s)
  /// (physical cash/UPI applied to bill + discount allowed, excluding carry-forward advance).
  double get billAppliedCashAmount {
    if (isBounced) return 0.0;
    final net = receivedAmount - advanceCredited;
    return net > 0 ? net : 0.0;
  }

  /// Effective reduction on the invoice balance (cash applied + discount).
  double get billSettledAmount =>
      isBounced ? 0.0 : billAppliedCashAmount + discountAmount;

  /// Ledger projections only; the receipt register retains this one record.
  Iterable<CollectionModel> get billEntries sync* {
    if (billAllocations.isEmpty) {
      if (isAccountingReceipt && billNumber.isEmpty) return;
      yield this;
      return;
    }
    for (final allocation in billAllocations) {
      final journal = interFirmJournals
          .where((j) => j.id == allocation.journalId)
          .firstOrNull;
      yield copyWith(
        billingType: allocation.billingType,
        businessName: allocation.businessName ?? businessName,
        billNumber: allocation.billNumber,
        billAmount: allocation.billAmount,
        collectedAmount: allocation.amount,
        discountAmount: allocation.discountAmount,
        advanceCredited: 0.0,
        balanceRemaining: allocation.balanceRemaining,
        billDate: allocation.billDate,
        collectedAt: journal?.date,
        billAllocations: const [],
        clearCashDenominations: true,
        clearCashReturnedDenominations: true,
      );
    }
  }

  /// A read-only report view of this receipt for a single firm. Never persist
  /// this projection: its id still opens the complete original receipt.
  CollectionModel? forBusiness(String? firm) {
    if (firm == null || firm.trim().isEmpty || firm.toLowerCase() == 'all')
      return this;
    // Accounting statements count actual receipts in the receiving firm.
    // Other-firm settlements appear in the journal register and billEntries.
    if (isAccountingReceipt) return businessName == firm ? this : null;
    if (!hasBillAllocations) return businessName == firm ? this : null;
    final matching = billAllocations
        .where((a) => (a.businessName ?? businessName) == firm)
        .toList();
    if (matching.isEmpty) return null;
    if (matching.length == billAllocations.length && businessName == firm)
      return this;
    return copyWith(
      businessName: firm,
      billNumber: matching.map((a) => a.billNumber).join(', '),
      billAmount: matching.fold<double>(0, (s, a) => s + a.billAmount),
      collectedAmount: matching.fold<double>(0, (s, a) => s + a.amount),
      discountAmount: matching.fold<double>(0, (s, a) => s + a.discountAmount),
      advanceCredited: 0.0,
      balanceRemaining: matching.fold<double>(
        0,
        (s, a) => s + a.balanceRemaining,
      ),
      billAllocations: matching,
      clearCashDenominations: true,
      clearCashReturnedDenominations: true,
    );
  }

  CollectionModel? forBillingType(BillingType? type) {
    if (type == null) return this;
    if (!hasBillAllocations) return billingType == type ? this : null;
    final matching = billAllocations
        .where((a) => a.billingType == type)
        .toList();
    if (matching.isEmpty) return null;
    if (matching.length == billAllocations.length && billingType == type)
      return this;
    final advance = billingType == type ? advanceCredited : 0.0;
    return copyWith(
      billingType: type,
      billNumber: matching.map((a) => a.billNumber).join(', '),
      billAmount: matching.fold<double>(0, (s, a) => s + a.billAmount),
      collectedAmount: matching.fold<double>(advance, (s, a) => s + a.amount),
      discountAmount: matching.fold<double>(0, (s, a) => s + a.discountAmount),
      advanceCredited: advance,
      balanceRemaining: matching.fold<double>(
        0,
        (s, a) => s + a.balanceRemaining,
      ),
      billAllocations: matching,
      clearCashDenominations: true,
      clearCashReturnedDenominations: true,
    );
  }

  String get billingTypeLabel =>
      billAllocations.map((a) => a.billingType).toSet().length > 1
      ? 'Mixed billing types'
      : (billAllocations.firstOrNull?.billingType ?? billingType).label;

  final double? balanceRemaining;
  final PaymentMode paymentMode;
  final String? photoBase64;
  final List<String> photosBase64;
  final String? photoPath;
  final String? photoUrl;
  final String? chequeNumber;
  final String? bankName;
  final String? referenceNumber;
  final String? remarks;
  final Map<int, int>? cashDenominations;
  final Map<int, int>? cashReturnedDenominations;
  final String salesmanName;
  final String collectorId;
  final String vehicleNo;
  final DateTime collectedAt;
  final DateTime billDate;

  /// Reports use the recorded calendar day, also shown on the receipt. Legacy
  /// cloud rows may carry a UTC suffix although clients saved wall-clock dates
  /// without an offset. Comparing those instants with local midnight can hide
  /// a receipt on the very date printed in its details. Do not shift history.
  bool isCollectedInDateRange(DateTime start, DateTime end) {
    int dayKey(DateTime date) =>
        date.year * 10000 + date.month * 100 + date.day;
    final day = dayKey(collectedAt);
    return day >= dayKey(start) && day <= dayKey(end);
  }

  CollectionModel({
    this.billingType = BillingType.withGst,
    required this.id,
    required this.businessName,
    required this.shopId,
    required this.shopName,
    required this.routeId,
    required this.routeName,
    required this.billNumber,
    required this.billAmount,
    required double collectedAmount,
    this.discountAmount = 0.0,
    this.advanceCredited = 0.0,
    List<BillPaymentAllocation> billAllocations = const [],
    List<InterFirmJournal> interFirmJournals = const [],
    this.isAccountingReceipt = false,
    this.isConsolidatedCash = false,
    this.receiptStatus = 'received',
    this.chequeClearedAt,
    this.balanceRemaining,
    required this.paymentMode,
    String? photoBase64,
    List<String>? photosBase64,
    this.photoPath,
    this.photoUrl,
    this.chequeNumber,
    this.bankName,
    this.referenceNumber,
    this.remarks,
    Map<int, int>? cashDenominations,
    Map<int, int>? cashReturnedDenominations,
    this.salesmanName = 'Akash',
    this.collectorId = '',
    this.vehicleNo = '',
    DateTime? collectedAt,
    DateTime? billDate,
  }) : receivedAmount = collectedAmount,
       billAllocations = List.unmodifiable(billAllocations),
       interFirmJournals = List.unmodifiable(interFirmJournals),
       cashDenominations = _normalizeCashDenominations(cashDenominations),
       cashReturnedDenominations = _normalizeCashDenominations(
         cashReturnedDenominations,
       ),
       photosBase64 = (photosBase64 != null && photosBase64.isNotEmpty)
           ? List.unmodifiable(photosBase64)
           : (photoBase64 != null && photoBase64.isNotEmpty
                 ? List.unmodifiable([photoBase64])
                 : const []),
       photoBase64 = (photosBase64 != null && photosBase64.isNotEmpty)
           ? photosBase64.first
           : photoBase64,
       collectedAt = collectedAt ?? DateTime.now(),
       billDate = billDate ?? (collectedAt ?? DateTime.now());

  // Alias for backward compatibility
  double get amount => collectedAmount;

  double get balanceAmount =>
      balanceRemaining ??
      ((billAmount - collectedAmount) > 0
          ? (billAmount - collectedAmount)
          : 0.0);

  bool get isPartial => balanceAmount > 0;

  List<String> get allPhotos => photosBase64.isNotEmpty
      ? photosBase64
      : (photoBase64 != null && photoBase64!.isNotEmpty
            ? [photoBase64!]
            : const []);

  /// Ordered photo sources (inline base64 or cloud storage URL) for viewers.
  List<String> get allPhotoSources {
    if (allPhotos.isNotEmpty) return allPhotos;
    final url = photoUrl?.trim() ?? '';
    if (url.isNotEmpty) return [url];
    return const [];
  }

  bool get hasPhoto =>
      allPhotos.isNotEmpty || (photoUrl != null && photoUrl!.trim().isNotEmpty);

  /// Split-payment receipts keep the cheque date in the existing remarks
  /// column so this remains compatible with deployments whose collections
  /// table predates a dedicated cheque-date column.
  DateTime? get chequeDate {
    final text = remarks ?? '';
    final match = RegExp(
      r'Cheque Date:\s*([^|]+)',
      caseSensitive: false,
    ).firstMatch(text);
    if (match == null) return null;
    try {
      return DateFormat(
        'dd MMM yyyy',
        'en_US',
      ).parseStrict(match.group(1)!.trim());
    } catch (_) {
      return null;
    }
  }

  int get photosCount => allPhotoSources.length;

  /// Gross notes/coins handed over by the customer before returning change.
  int get cashReceivedTotal =>
      cashDenominations?.entries.fold<int>(
        0,
        (total, entry) => total + entry.key * entry.value,
      ) ??
      0;

  /// Notes/coins returned to the customer as change.
  int get cashReturnedTotal =>
      cashReturnedDenominations?.entries.fold<int>(
        0,
        (total, entry) => total + entry.key * entry.value,
      ) ??
      0;

  /// Net cash retained (`cashReceivedTotal - cashReturnedTotal`).
  int get cashCountedTotal => cashReceivedTotal - cashReturnedTotal;

  static Map<int, int>? _normalizeCashDenominations(
    Map<int, int>? denominations,
  ) {
    if (denominations == null) return null;
    final normalized = <int, int>{
      for (final entry in denominations.entries)
        if (entry.key > 0 && entry.value > 0) entry.key: entry.value,
    };
    return normalized.isEmpty ? null : Map.unmodifiable(normalized);
  }

  Map<String, dynamic> toJson() {
    return {
      'billingType': billingType.name,
      'id': id,
      'businessName': businessName,
      'shopId': shopId,
      'shopName': shopName,
      'routeId': routeId,
      'routeName': routeName,
      'billNumber': billNumber,
      'billAmount': billAmount,
      'collectedAmount': receivedAmount,
      if (discountAmount > 0.0001) 'discountAmount': discountAmount,
      if (advanceCredited > 0.0001) 'advanceCredited': advanceCredited,
      'billAllocations': billAllocations.map((a) => a.toJson()).toList(),
      'interFirmJournals': interFirmJournals.map((j) => j.toJson()).toList(),
      'isAccountingReceipt': isAccountingReceipt,
      'isConsolidatedCash': isConsolidatedCash,
      'receiptStatus': receiptStatus,
      if (chequeClearedAt != null)
        'chequeClearedAt': chequeClearedAt!.toIso8601String(),
      'balanceRemaining': balanceRemaining,
      'amount': collectedAmount,
      'paymentMode': paymentMode.name,
      'photoBase64':
          null, // Avoid duplicating large base64 strings (allPhotos holds canonical list)
      'photosBase64': allPhotos,
      'photoPath': photoPath,
      'photoUrl': photoUrl,
      'chequeNumber': chequeNumber,
      'bankName': bankName,
      'referenceNumber': referenceNumber,
      'remarks': remarks,
      'cashDenominations': cashDenominations?.map(
        (denomination, count) => MapEntry(denomination.toString(), count),
      ),
      if (cashReturnedDenominations != null)
        'cashReturnedDenominations': cashReturnedDenominations!.map(
          (denomination, count) => MapEntry(denomination.toString(), count),
        ),
      'salesmanName': salesmanName,
      'collectorId': collectorId,
      'vehicleNo': vehicleNo,
      'collectedAt': collectedAt.toIso8601String(),
      'billDate': billDate.toIso8601String(),
    };
  }

  Map<String, dynamic> toSupabaseJson() {
    final json = toJson()
      ..remove('billingType')
      ..remove('cashDenominations')
      ..remove('cashReturnedDenominations')
      ..remove('billAllocations')
      ..remove('receiptStatus')
      ..remove('discountAmount')
      ..remove('advanceCredited');
    json.remove('collectorId');
    json.remove('vehicleNo');
    json.remove('interFirmJournals');
    json.remove('isAccountingReceipt');
    json.remove('isConsolidatedCash');
    json.remove('chequeClearedAt');
    if (vehicleNo.isNotEmpty || collectorId.isNotEmpty || chequeClearedAt != null ||
        isConsolidatedCash ||
        isAccountingReceipt ||
        hasInterFirmJournals ||
        billingType != BillingType.withGst ||
        hasBillAllocations ||
        receiptStatus != 'received' ||
        cashReturnedDenominations != null ||
        discountAmount > 0.0001 ||
        advanceCredited > 0.0001) {
      final metadata = {
        'collectorId': collectorId,
        'vehicleNo': vehicleNo,
        'billingType': billingType.name,
        'remarks': remarks,
        'cashDenominations': cashDenominations?.map(
          (k, v) => MapEntry('$k', v),
        ),
        if (cashReturnedDenominations != null)
          'cashReturnedDenominations': cashReturnedDenominations!.map(
            (k, v) => MapEntry('$k', v),
          ),
        'billAllocations': billAllocations.map((a) => a.toJson()).toList(),
        'interFirmJournals': interFirmJournals.map((j) => j.toJson()).toList(),
        'isAccountingReceipt': isAccountingReceipt,
        'isConsolidatedCash': isConsolidatedCash,
        'receiptStatus': receiptStatus,
        if (chequeClearedAt != null)
          'chequeClearedAt': chequeClearedAt!.toIso8601String(),
        'receivedAmount': receivedAmount,
        if (discountAmount > 0.0001) 'discountAmount': discountAmount,
        if (advanceCredited > 0.0001) 'advanceCredited': advanceCredited,
      };
      // Older clients do not understand the metadata envelope. They must still
      // see zero collected money for a bounced cheque.
      json['collectedAmount'] = collectedAmount;
      json['remarks'] =
          '__PAYMENT_V2__:${base64Url.encode(utf8.encode(jsonEncode(metadata)))}';
      return json;
    }
    final denominations = cashDenominations;
    if (denominations != null) {
      final payload = jsonEncode({
        'remarks': remarks,
        'cashDenominations': denominations.map(
          (denomination, count) => MapEntry(denomination.toString(), count),
        ),
      });
      json['remarks'] =
          '$_cashCounterCloudPrefix${base64Url.encode(utf8.encode(payload))}';
    }
    return json;
  }

  factory CollectionModel.fromJson(Map<String, dynamic> json) {
    final collected = (json['collectedAmount'] ?? json['amount'] ?? 0.0) as num;
    final bill = (json['billAmount'] ?? collected) as num;
    var rawRemarks = json['remarks'] as String?;
    Map<String, dynamic>? metadata;
    if (rawRemarks != null && rawRemarks.startsWith('__PAYMENT_V2__:')) {
      // Invalid payment metadata must not silently turn into an unrelated bill.
      metadata =
          jsonDecode(
                utf8.decode(
                  base64Url.decode(
                    rawRemarks.substring('__PAYMENT_V2__:'.length),
                  ),
                ),
              )
              as Map<String, dynamic>;
      rawRemarks = metadata['remarks'] as String?;
    }
    final rawAllocations =
        (metadata?['billAllocations'] ?? json['billAllocations']) as List?;
    final cloudCashCounter = _decodeCloudCashCounter(rawRemarks);

    final collDate = json['collectedAt'] != null
        ? DateTime.tryParse(json['collectedAt'] as String) ?? DateTime.now()
        : DateTime.now();

    final bDate = json['billDate'] != null
        ? DateTime.tryParse(json['billDate'] as String) ?? collDate
        : collDate;

    final rawPhotos = json['photosBase64'] as List<dynamic>?;
    final parsedPhotos = rawPhotos
        ?.map((e) => e.toString())
        .where((s) => s.isNotEmpty)
        .toList();
    final singlePhoto = json['photoBase64'] as String?;

    return CollectionModel(
      collectorId: (metadata?['collectorId'] ?? json['collectorId']) as String? ?? '',
      vehicleNo: (metadata?['vehicleNo'] ?? json['vehicleNo']) as String? ?? '',
      chequeClearedAt: DateTime.tryParse(
        (metadata?['chequeClearedAt'] ?? json['chequeClearedAt'])?.toString() ??
            '',
      ),
      isConsolidatedCash:
          (metadata?['isConsolidatedCash'] ?? json['isConsolidatedCash']) ==
          true,
      isAccountingReceipt:
          (metadata?['isAccountingReceipt'] ?? json['isAccountingReceipt']) ==
          true,
      interFirmJournals:
          ((metadata?['interFirmJournals'] ?? json['interFirmJournals'])
                      as List? ??
                  const [])
              .map(
                (j) => InterFirmJournal.fromJson(
                  Map<String, dynamic>.from(j as Map),
                ),
              )
              .toList(),
      billingType: BillingType.fromJson(
        metadata?['billingType'] ?? json['billingType'],
      ),
      id: json['id'] as String,
      businessName: json['businessName'] as String? ?? 'Purva Enterprises',
      shopId: json['shopId'] as String,
      shopName: json['shopName'] as String,
      routeId: json['routeId'] as String? ?? '',
      routeName: json['routeName'] as String? ?? '',
      billNumber: json['billNumber'] as String? ?? '',
      billAmount: bill.toDouble(),
      collectedAmount:
          (metadata?['receivedAmount'] as num?)?.toDouble() ??
          collected.toDouble(),
      discountAmount:
          ((metadata?['discountAmount'] ?? json['discountAmount']) as num?)
              ?.toDouble() ??
          0.0,
      advanceCredited:
          ((metadata?['advanceCredited'] ?? json['advanceCredited']) as num?)
              ?.toDouble() ??
          0.0,
      billAllocations:
          rawAllocations
              ?.map(
                (a) => BillPaymentAllocation.fromJson(
                  Map<String, dynamic>.from(a as Map),
                ),
              )
              .toList() ??
          const [],
      receiptStatus:
          (metadata?['receiptStatus'] ?? json['receiptStatus']) as String? ??
          'received',
      balanceRemaining: (json['balanceRemaining'] as num?)?.toDouble(),
      paymentMode: PaymentMode.fromString(
        json['paymentMode'] as String? ?? 'cash',
      ),
      photoBase64: singlePhoto,
      photosBase64: parsedPhotos,
      photoPath: json['photoPath'] as String?,
      photoUrl: json['photoUrl'] as String?,
      chequeNumber: json['chequeNumber'] as String?,
      bankName: json['bankName'] as String?,
      referenceNumber: json['referenceNumber'] as String?,
      remarks: cloudCashCounter != null ? cloudCashCounter.remarks : rawRemarks,
      cashDenominations:
          _parseCashDenominations(
            metadata?['cashDenominations'] ?? json['cashDenominations'],
          ) ??
          cloudCashCounter?.cashDenominations,
      cashReturnedDenominations:
          _parseCashDenominations(
            metadata?['cashReturnedDenominations'] ??
                json['cashReturnedDenominations'],
          ) ??
          cloudCashCounter?.cashReturnedDenominations,
      salesmanName: json['salesmanName'] as String? ?? 'Akash',
      collectedAt: collDate,
      billDate: bDate,
    );
  }

  static Map<int, int>? _parseCashDenominations(dynamic value) {
    if (value is! Map) return null;
    final denominations = <int, int>{};
    for (final entry in value.entries) {
      final denomination = int.tryParse(entry.key.toString());
      final rawCount = entry.value;
      if (denomination == null || denomination <= 0 || rawCount is! num) {
        continue;
      }
      final count = rawCount.toInt();
      if (count > 0 && rawCount == count) denominations[denomination] = count;
    }
    return _normalizeCashDenominations(denominations);
  }

  static ({
    String? remarks,
    Map<int, int> cashDenominations,
    Map<int, int>? cashReturnedDenominations,
  })?
  _decodeCloudCashCounter(String? value) {
    if (value == null || !value.startsWith(_cashCounterCloudPrefix)) {
      return null;
    }
    try {
      final encoded = value.substring(_cashCounterCloudPrefix.length);
      final payload = jsonDecode(utf8.decode(base64Url.decode(encoded)));
      if (payload is! Map) return null;
      final denominations = _parseCashDenominations(
        payload['cashDenominations'],
      );
      final returned = _parseCashDenominations(
        payload['cashReturnedDenominations'],
      );
      final remarks = payload['remarks'];
      if (denominations == null || (remarks != null && remarks is! String)) {
        return null;
      }
      return (
        remarks: remarks as String?,
        cashDenominations: denominations,
        cashReturnedDenominations: returned,
      );
    } on FormatException {
      return null;
    }
  }

  CollectionModel copyWith({
    BillingType? billingType,
    String? id,
    String? businessName,
    String? shopId,
    String? shopName,
    String? routeId,
    String? routeName,
    String? billNumber,
    double? billAmount,
    double? collectedAmount,
    double? discountAmount,
    double? advanceCredited,
    List<BillPaymentAllocation>? billAllocations,
    List<InterFirmJournal>? interFirmJournals,
    bool? isAccountingReceipt,
    bool? isConsolidatedCash,
    String? receiptStatus,
    DateTime? chequeClearedAt,
    double? balanceRemaining,
    PaymentMode? paymentMode,
    String? photoBase64,
    List<String>? photosBase64,
    bool clearPhoto = false,
    String? photoPath,
    String? photoUrl,
    String? chequeNumber,
    String? bankName,
    String? referenceNumber,
    String? remarks,
    Map<int, int>? cashDenominations,
    bool clearCashDenominations = false,
    Map<int, int>? cashReturnedDenominations,
    bool clearCashReturnedDenominations = false,
    String? salesmanName,
    String? collectorId,
    String? vehicleNo,
    DateTime? collectedAt,
    DateTime? billDate,
  }) {
    final newPhotos = clearPhoto
        ? const <String>[]
        : (photosBase64 ??
              (photoBase64 != null ? [photoBase64] : this.photosBase64));

    return CollectionModel(
      billingType: billingType ?? this.billingType,
      id: id ?? this.id,
      businessName: businessName ?? this.businessName,
      shopId: shopId ?? this.shopId,
      shopName: shopName ?? this.shopName,
      routeId: routeId ?? this.routeId,
      routeName: routeName ?? this.routeName,
      billNumber: billNumber ?? this.billNumber,
      billAmount: billAmount ?? this.billAmount,
      collectedAmount: collectedAmount ?? receivedAmount,
      discountAmount: discountAmount ?? this.discountAmount,
      advanceCredited: advanceCredited ?? this.advanceCredited,
      billAllocations: billAllocations ?? this.billAllocations,
      interFirmJournals: interFirmJournals ?? this.interFirmJournals,
      isAccountingReceipt: isAccountingReceipt ?? this.isAccountingReceipt,
      isConsolidatedCash: isConsolidatedCash ?? this.isConsolidatedCash,
      receiptStatus: receiptStatus ?? this.receiptStatus,
      chequeClearedAt: chequeClearedAt ?? this.chequeClearedAt,
      balanceRemaining: balanceRemaining ?? this.balanceRemaining,
      paymentMode: paymentMode ?? this.paymentMode,
      photoBase64: clearPhoto
          ? null
          : (newPhotos.isNotEmpty
                ? newPhotos.first
                : (photoBase64 ?? this.photoBase64)),
      photosBase64: newPhotos,
      photoPath: clearPhoto ? null : (photoPath ?? this.photoPath),
      photoUrl: clearPhoto ? null : (photoUrl ?? this.photoUrl),
      chequeNumber: chequeNumber ?? this.chequeNumber,
      bankName: bankName ?? this.bankName,
      referenceNumber: referenceNumber ?? this.referenceNumber,
      remarks: remarks ?? this.remarks,
      cashDenominations: clearCashDenominations
          ? null
          : (cashDenominations ?? this.cashDenominations),
      cashReturnedDenominations: clearCashReturnedDenominations
          ? null
          : (cashReturnedDenominations ?? this.cashReturnedDenominations),
      salesmanName: salesmanName ?? this.salesmanName,
      collectorId: collectorId ?? this.collectorId,
      vehicleNo: vehicleNo ?? this.vehicleNo,
      collectedAt: collectedAt ?? this.collectedAt,
      billDate: billDate ?? this.billDate,
    );
  }
}

extension CollectionBusinessViews on Iterable<CollectionModel> {
  Iterable<CollectionModel> forBusiness(String? firm) sync* {
    for (final receipt in this) {
      final view = receipt.forBusiness(firm);
      if (view != null) yield view;
    }
  }
}
