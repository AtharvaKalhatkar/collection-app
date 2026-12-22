import '../models/payment_mode.dart';

/// Shared with ordinary collections so account choices cannot drift.
List<String> paymentBanksForFirm(String firm, PaymentMode mode) {
  final purva = firm == 'Purva Enterprises';
  return switch (mode) {
    PaymentMode.cash => const [],
    PaymentMode.upi =>
      purva ? const ['Union Bank'] : const ['CC Bank', 'Current Bank'],
    PaymentMode.netBanking =>
      purva ? const ['Union Bank', 'RSBL'] : const ['CC Bank', 'Current Bank'],
    PaymentMode.cheque =>
      purva ? const ['RSBL', 'Union Bank'] : const ['CC Bank', 'Current Bank'],
  };
}

String firmForPaymentBank(String bank) =>
    bank == 'CC Bank' || bank == 'Current Bank'
    ? 'Manas Sales'
    : 'Purva Enterprises';
