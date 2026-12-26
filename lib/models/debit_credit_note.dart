import 'dart:convert';

import '../models/erp_billing_models.dart';
import 'billing_type.dart';

/// A Debit Note (purchase return / we return goods to supplier) or Credit Note
/// (sales return / customer returns goods to us).
///
/// Stock effect:
///   Credit Note  -> goods come BACK to us  -> stock INCREASES
///   Debit Note   -> goods go OUT to supplier -> stock DECREASES
class DebitCreditNoteModel {
  final String id;
  final String noteNumber;
  final String type; // 'credit' | 'debit'
  final String firm; // 'Purva Enterprises' | 'Manas Sales'
  final String partyId; // shop id (credit) or '' (debit free-text supplier)
  final String partyName;
  final String partyType; // 'customer' | 'supplier'
  final BillingType billingType;
  final String? referencePendingBillId; // original sales/purchase bill id (with-ref)
  final String? referenceBillNumber; // display of the referenced bill
  final DateTime noteDate;
  final List<ErpBillLineItem> items;
  final double subtotal;
  final double totalGst;
  final double roundOff;
  final double grandTotal;
  final String? notes;
  final String? returnReason;
  final String? ledger;
  final String createdBy;
  final bool stockPosted;
  final DateTime? cancelledAt;
  final DateTime createdAt;

  DebitCreditNoteModel({
    required this.id,
    required this.noteNumber,
    required this.type,
    required this.firm,
    required this.partyId,
    required this.partyName,
    required this.partyType,
    this.billingType = BillingType.withGst,
    this.referencePendingBillId,
    this.referenceBillNumber,
    required this.noteDate,
    required this.items,
    required this.subtotal,
    required this.totalGst,
    this.roundOff = 0.0,
    required this.grandTotal,
    this.notes,
    this.returnReason,
    this.ledger,
    this.createdBy = 'Office Staff',
    this.stockPosted = true,
    this.cancelledAt,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  int get totalUnits => items.fold(0, (s, i) => s + i.totalUnits);

  bool get isCredit => type == 'credit';
  bool get isDebit => type == 'debit';
  bool get isCancelled => cancelledAt != null;

  /// Stock delta per variant: positive = stock increases (credit/goods in),
  /// negative = stock decreases (debit/goods out).
  Map<String, int> get variantStockDelta {
    final delta = <String, int>{};
    for (final it in items) {
      if (it.isSchemeFree) continue;
      final key = it.itemKey;
      delta[key] = (delta[key] ?? 0) +
          (isCredit ? it.totalUnits : -it.totalUnits);
    }
    return delta;
  }

  DebitCreditNoteModel copyWith({
    String? id,
    String? noteNumber,
    String? type,
    String? firm,
    String? partyId,
    String? partyName,
    String? partyType,
    BillingType? billingType,
    String? referencePendingBillId,
    String? referenceBillNumber,
    DateTime? noteDate,
    List<ErpBillLineItem>? items,
    double? subtotal,
    double? totalGst,
    double? roundOff,
    double? grandTotal,
    String? notes,
    String? returnReason,
    String? ledger,
    String? createdBy,
    bool? stockPosted,
    DateTime? cancelledAt,
    DateTime? createdAt,
  }) =>
      DebitCreditNoteModel(
        id: id ?? this.id,
        noteNumber: noteNumber ?? this.noteNumber,
        type: type ?? this.type,
        firm: firm ?? this.firm,
        partyId: partyId ?? this.partyId,
        partyName: partyName ?? this.partyName,
        partyType: partyType ?? this.partyType,
        billingType: billingType ?? this.billingType,
        referencePendingBillId:
            referencePendingBillId ?? this.referencePendingBillId,
        referenceBillNumber: referenceBillNumber ?? this.referenceBillNumber,
        noteDate: noteDate ?? this.noteDate,
        items: items ?? this.items,
        subtotal: subtotal ?? this.subtotal,
        totalGst: totalGst ?? this.totalGst,
        roundOff: roundOff ?? this.roundOff,
        grandTotal: grandTotal ?? this.grandTotal,
        notes: notes ?? this.notes,
        returnReason: returnReason ?? this.returnReason,
        ledger: ledger ?? this.ledger,
        createdBy: createdBy ?? this.createdBy,
        stockPosted: stockPosted ?? this.stockPosted,
        cancelledAt: cancelledAt ?? this.cancelledAt,
        createdAt: createdAt ?? this.createdAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'noteNumber': noteNumber,
        'type': type,
        'firm': firm,
        'partyId': partyId,
        'partyName': partyName,
        'partyType': partyType,
        'billingType': billingType.name,
        'referencePendingBillId': referencePendingBillId,
        'referenceBillNumber': referenceBillNumber,
        'noteDate': noteDate.toIso8601String(),
        'items': items.map((e) => e.toJson()).toList(),
        'subtotal': subtotal,
        'totalGst': totalGst,
        'roundOff': roundOff,
        'grandTotal': grandTotal,
        'notes': notes,
        'returnReason': returnReason,
        'ledger': ledger,
        'createdBy': createdBy,
        'stockPosted': stockPosted,
        'cancelledAt': cancelledAt?.toIso8601String(),
        'createdAt': createdAt.toIso8601String(),
      };

  factory DebitCreditNoteModel.fromJson(Map<String, dynamic> json) =>
      DebitCreditNoteModel(
        id: json['id'] as String,
        noteNumber: json['noteNumber'] as String? ?? '',
        type: json['type'] as String? ?? 'credit',
        firm: json['firm'] as String? ?? 'Purva Enterprises',
        partyId: json['partyId'] as String? ?? '',
        partyName: json['partyName'] as String? ?? '',
        partyType: json['partyType'] as String? ?? 'customer',
        billingType: BillingType.fromJson(json['billingType']),
        referencePendingBillId: json['referencePendingBillId'] as String?,
        referenceBillNumber: json['referenceBillNumber'] as String?,
        noteDate: DateTime.tryParse(
                json['noteDate'] as String? ?? '') ??
            DateTime.now(),
        items: (json['items'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => ErpBillLineItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        subtotal: (json['subtotal'] as num?)?.toDouble() ?? 0.0,
        totalGst: (json['totalGst'] as num?)?.toDouble() ?? 0.0,
        roundOff: (json['roundOff'] as num?)?.toDouble() ?? 0.0,
        grandTotal: (json['grandTotal'] as num?)?.toDouble() ?? 0.0,
        notes: json['notes'] as String?,
        returnReason: json['returnReason'] as String?,
        ledger: json['ledger'] as String?,
        createdBy: json['createdBy'] as String? ?? 'Office Staff',
        stockPosted: json['stockPosted'] as bool? ?? true,
        cancelledAt: json['cancelledAt'] != null
            ? DateTime.tryParse(json['cancelledAt'] as String)
            : null,
        createdAt: DateTime.tryParse(
                json['createdAt'] as String? ?? '') ??
            DateTime.now(),
      );

  Map<String, dynamic> toSupabaseRow() => {
        'id': '${type == 'credit' ? 'cnote_' : 'dnote_'}$id',
        'name': partyName,
        'role': '${type}_note',
        'phone': noteNumber,
        'password': jsonEncode(toJson()),
        'isActive': true,
        'createdAt': noteDate.toIso8601String(),
      };
}
