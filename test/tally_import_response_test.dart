import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/services/tally_integration_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseTallyImportResponse', () {
    test('parses summary counts and line errors', () {
      const body =
          '<ENVELOPE><HEADER><VERSION>1</VERSION></HEADER><BODY><DATA>'
          '<CREATED>2</CREATED><ALTERED>1</ALTERED><IGNORED>0</IGNORED>'
          '<ERRORS>1</ERRORS>'
          '<LINEERROR>Stock item X does not exist</LINEERROR>'
          '</DATA></BODY></ENVELOPE>';

      final result = TallyIntegrationService.parseTallyImportResponse(body);

      expect(result.created, 2);
      expect(result.altered, 1);
      expect(result.ignored, 0);
      expect(result.errors, 1);
      expect(result.lineErrors, ['Stock item X does not exist']);
    });

    test('surfaces LINEERROR details when Tally returns no summary', () {
      const body =
          '<ENVELOPE><HEADER><VERSION>1</VERSION></HEADER><BODY><DATA>'
          "<LINEERROR>Ledger 'A T A Kirana' does not exist</LINEERROR>"
          '</DATA></BODY></ENVELOPE>';

      expect(
        () => TallyIntegrationService.parseTallyImportResponse(body),
        throwsFormatException,
      );
      try {
        TallyIntegrationService.parseTallyImportResponse(body);
        fail('expected FormatException');
      } on FormatException catch (e) {
        expect(e.message, contains("Ledger 'A T A Kirana' does not exist"));
        expect(e.message, contains('Tally rejected the import'));
      }
    });

    test('surfaces ERROR element text when present', () {
      const body =
          '<ENVELOPE><BODY><DATA>'
          '<ERROR>Company Purva Enterprises is not loaded</ERROR>'
          '</DATA></BODY></ENVELOPE>';

      expect(
        () => TallyIntegrationService.parseTallyImportResponse(body),
        throwsFormatException,
      );
      try {
        TallyIntegrationService.parseTallyImportResponse(body);
        fail('expected FormatException');
      } on FormatException catch (e) {
        expect(e.message, contains('Company Purva Enterprises is not loaded'));
      }
    });

    test('shows raw snippet for non-XML responses', () {
      expect(
        () => TallyIntegrationService.parseTallyImportResponse('Bad Gateway'),
        throwsFormatException,
      );
      try {
        TallyIntegrationService.parseTallyImportResponse('Bad Gateway');
        fail('expected FormatException');
      } on FormatException catch (e) {
        expect(e.message, contains('Bad Gateway'));
      }
    });
  });

  test('sales bills XML never sends Marathi party ledger names', () {
    final bill = SalesBillModel(
      id: 'sb_1',
      billNumber: 'PE-2612-001',
      firm: 'Purva Enterprises',
      routeId: 'r1',
      routeName: 'चाकण',
      shopId: 's1',
      shopName: 'A T A किराणा',
      billDate: DateTime(2026, 12, 12),
      items: const [
        ErpBillLineItem(
          productId: 'p1',
          productName: 'Dabur Amla Hair Oil',
          unit: 'Pcs',
          unitsPerCase: 24,
          cases: 1,
          rate: 100.0,
          gstPercent: 18.0,
        ),
      ],
      subtotal: 2400.0,
      totalGst: 432.0,
      grandTotal: 2832.0,
      pendingBillId: 'pb_1',
    );

    final xml = TallyIntegrationService.generateSalesBillsXml(
      bills: [bill],
      companyName: 'Purva Enterprises',
    );

    expect(xml, isNot(contains('किराणा')));
    expect(xml, contains('<PARTYLEDGERNAME>A T A Kirana</PARTYLEDGERNAME>'));
  });

  test('receipts XML never sends Marathi party ledger names', () {
    final collection = CollectionModel(
      id: 'c1',
      businessName: 'Purva Enterprises',
      shopId: 's1',
      shopName: 'A T A किराणा',
      routeId: 'r1',
      routeName: 'चाकण',
      billNumber: 'PE-2612-001',
      billAmount: 2832.0,
      collectedAmount: 1000.0,
      paymentMode: PaymentMode.cash,
      collectedAt: DateTime(2026, 12, 12),
    );

    final xml = TallyIntegrationService.generateReceiptsXml(
      collections: [collection],
      companyName: 'Purva Enterprises',
    );

    expect(xml, isNot(contains('किराणा')));
    expect(xml, contains('<PARTYLEDGERNAME>A T A Kirana</PARTYLEDGERNAME>'));
  });
}
