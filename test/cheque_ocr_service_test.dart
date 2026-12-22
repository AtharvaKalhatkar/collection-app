import 'package:flutter_test/flutter_test.dart';
import 'package:daily_collection_app/services/cheque_ocr_service.dart';

void main() {
  test(
    'browser OCR parses labelled cheque fields and preserves leading zeros',
    () {
      final result = ChequeOcrService.parseTextForTest(
        'HDFC BANK\nCheque No: 001234\nDate: 21/12/2026\nRs. 1,250.50',
      );
      expect(result.chequeNumber, '001234');
      expect(result.bankName, 'HDFC BANK');
      expect(result.chequeDate, DateTime(2026, 12, 21));
      expect(result.amount, 1250.50);
    },
  );
  test(
    'invalid date and account number are not accepted as cheque details',
    () {
      final result = ChequeOcrService.parseTextForTest(
        'Account 1234567890\nDate: 31/02/2026',
      );
      expect(result.chequeNumber, isNull);
      expect(result.chequeDate, isNull);
      expect(result.amount, isNull);
    },
  );
}
