import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/services/tally_integration_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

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

  group('sendSalesBillsToLocalTally', () {
    final sampleBill = SalesBillModel(
      id: 'sb_local_1',
      billNumber: 'PE-2612-009',
      firm: 'Purva Enterprises',
      routeId: 'r1',
      routeName: 'Chakan',
      shopId: 's1',
      shopName: 'A T A Kirana',
      billDate: DateTime(2026, 12, 17),
      items: const [
        ErpBillLineItem(
          productId: 'p1',
          productName: 'Navratna Cool Hair Oil',
          unit: 'Pcs',
          unitsPerCase: 24,
          cases: 1,
          rate: 10.0,
          gstPercent: 5.0,
        ),
      ],
      subtotal: 240.0,
      totalGst: 12.0,
      grandTotal: 252.0,
      pendingBillId: 'pb_local_1',
    );

    test('posts directly to http://127.0.0.1:9000 on native desktop', () async {
      Uri? capturedUri;
      String? capturedBody;
      final client = MockClient((request) async {
        capturedUri = request.url;
        capturedBody = request.body;
        return http.Response(
          '<ENVELOPE><BODY><DATA><CREATED>1</CREATED><ALTERED>0</ALTERED>'
          '<IGNORED>0</IGNORED><ERRORS>0</ERRORS></DATA></BODY></ENVELOPE>',
          200,
        );
      });

      final res = await TallyIntegrationService.sendSalesBillsToLocalTally(
        bills: [sampleBill],
        companyName: 'Purva Enterprises',
        isWebOverride: false,
        isDesktopOverride: true,
        client: client,
      );

      expect(capturedUri.toString(), 'http://127.0.0.1:9000/');
      expect(capturedBody, contains('<VOUCHERTYPENAME>Sales</VOUCHERTYPENAME>'));
      expect(res.created, 1);
      expect(res.errors, 0);
    });

    test('posts to /api/tally/import when running on local localhost:5050 web bridge', () async {
      Uri? capturedUri;
      final client = MockClient((request) async {
        capturedUri = request.url;
        return http.Response(
          '<ENVELOPE><BODY><DATA><CREATED>1</CREATED><ALTERED>0</ALTERED>'
          '<IGNORED>0</IGNORED><ERRORS>0</ERRORS></DATA></BODY></ENVELOPE>',
          200,
        );
      });

      final res = await TallyIntegrationService.sendSalesBillsToLocalTally(
        bills: [sampleBill],
        companyName: 'Purva Enterprises',
        isWebOverride: true,
        appUriOverride: Uri.parse('http://localhost:5050/'),
        client: client,
      );

      expect(capturedUri.toString(), 'http://localhost:5050/api/tally/import');
      expect(res.created, 1);
    });
  });
}
