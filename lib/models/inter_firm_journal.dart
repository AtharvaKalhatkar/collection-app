/// A paired journal, attached to the original receipt for atomic persistence.
/// Bill allocations carry this id; no extra physical collection is created.
class InterFirmJournal {
  final String id;
  final String number;
  final String targetFirm;
  final DateTime date;
  final double amount;
  final String narration;
  final String createdBy;

  const InterFirmJournal({
    required this.id,
    required this.number,
    required this.targetFirm,
    required this.date,
    required this.amount,
    required this.narration,
    required this.createdBy,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'number': number,
    'targetFirm': targetFirm,
    'date': date.toIso8601String(),
    'amount': amount,
    'narration': narration,
    'createdBy': createdBy,
  };

  factory InterFirmJournal.fromJson(Map<String, dynamic> j) => InterFirmJournal(
    id: j['id'] as String,
    number: j['number'] as String,
    targetFirm: j['targetFirm'] as String,
    date: DateTime.parse(j['date'] as String),
    amount: (j['amount'] as num).toDouble(),
    narration: j['narration'] as String,
    createdBy: j['createdBy'] as String,
  );
}
