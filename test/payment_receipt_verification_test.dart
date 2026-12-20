import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_collection_app/models/payment_mode.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/r2_storage_service.dart';
import 'package:daily_collection_app/services/whatsapp_cloud_service.dart';
import 'package:daily_collection_app/utils/currency_formatter.dart';
import 'package:daily_collection_app/widgets/whatsapp_official_setup_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('2-Factor Payment Verification Receipt Tests', () {
    test('generates accurate customer confirmation message for partial payment', () {
      const customerName = 'Mahalaxmi Kirana Stores';
      const firmName = 'Purva Enterprises';
      const billNo = 'PE-5042';
      const billTotal = 5000.0;
      const amountCollected = 4000.0;
      const balanceRemaining = 1000.0;
      const paymentMode = PaymentMode.cash;
      const salesmanName = 'Akash';

      final message = '''*Payment Receipt (PARTIAL PAYMENT)*
Dear $customerName,
Payment received with thanks:
• Bill No: $billNo
• Bill Amount: ${CurrencyFormatter.format(billTotal)}
• Received: ${CurrencyFormatter.format(amountCollected)} (${paymentMode.label})
• Balance Remaining: ${CurrencyFormatter.format(balanceRemaining)}
• Collected By: $salesmanName
• Date: 22/10/2026, 03:30 PM

Thank you!
-$firmName''';

      expect(message, contains('Bill No: PE-5042'));
      expect(message, contains('Bill Amount: ₹5,000'));
      expect(message, contains('Received: ₹4,000 (Cash)'));
      expect(message, contains('Balance Remaining: ₹1,000'));
      expect(message, contains('Collected By: Akash'));
      expect(message, contains('PARTIAL PAYMENT'));
    });

    test('generates accurate customer confirmation message for full payment', () {
      const customerName = 'Shree Ganesh Traders';
      const firmName = 'Manas Sales';
      const billNo = 'MS-891';
      const billTotal = 3500.0;
      const amountCollected = 3500.0;
      const balanceRemaining = 0.0;
      const paymentMode = PaymentMode.upi;
      const salesmanName = 'Akash';

      final message = '''*Payment Receipt (FULLY PAID)*
Dear $customerName,
Payment received with thanks:
• Bill No: $billNo
• Bill Amount: ${CurrencyFormatter.format(billTotal)}
• Received: ${CurrencyFormatter.format(amountCollected)} (${paymentMode.label})
• Balance Remaining: ${CurrencyFormatter.format(balanceRemaining)}
• Collected By: $salesmanName

Thank you!
-$firmName''';

      expect(message, contains('Bill No: MS-891'));
      expect(message, contains('Received: ₹3,500 (UPI)'));
      expect(message, contains('Balance Remaining: ₹0'));
      expect(message, contains('FULLY PAID'));
    });
  });

  group('Official Meta WhatsApp Cloud API Integration', () {
    setUp(() {
      WhatsAppCloudService.instance.resetForTest();
      SharedPreferences.setMockInitialValues({
        'forced_clean_transactions_v5': true,
      });
    });

    tearDown(() => WhatsAppCloudService.instance.resetForTest());

    test('normalizes Indian phones cleanly across formats and multi-number strings', () {
      expect(
        WhatsAppCloudService.normalizeIndianPhone('9822001122'),
        equals('919822001122'),
      );
      expect(
        WhatsAppCloudService.normalizeIndianPhone('098220 01122'),
        equals('919822001122'),
      );
      expect(
        WhatsAppCloudService.normalizeIndianPhone('+91-98220-01122, 9822003344'),
        equals('919822001122'),
      );
      expect(WhatsAppCloudService.normalizeIndianPhone('12345'), isNull);
      expect(WhatsAppCloudService.normalizeIndianPhone(''), isNull);
    });

    test('sends official Utility template via Cloudflare Worker proxy & deduplicates', () async {
      final capturedRequests = <Map<String, dynamic>>[];
      WhatsAppCloudService.instance.testHttpClient = MockClient((req) async {
        expect(
          req.url.toString(),
          equals('${R2StorageService.workerBaseUrl}/whatsapp/receipt'),
        );
        expect(
          req.headers['x-purva-key'],
          equals(R2StorageService.uploadSecret),
        );
        capturedRequests.add(jsonDecode(req.body) as Map<String, dynamic>);
        return http.Response(
          jsonEncode({'ok': true, 'messageId': 'wamid.test.1'}),
          200,
        );
      });

      const cfg = WhatsAppOfficialConfig(
        enabled: true,
        useWorkerProxy: true,
        templateName: 'purva_payment_receipt',
        templateLang: 'en',
      );

      final res1 = await WhatsAppCloudService.instance.sendPaymentReceipt(
        customerMobile: '9822001234',
        customerName: 'Shree Sai Medical',
        firmName: 'Purva Enterprises',
        billNo: 'PE-101',
        amountCollected: 200,
        balanceRemaining: 202,
        paymentMode: PaymentMode.upi,
        salesmanName: 'Akash',
        collectionDate: DateTime(2026, 12, 20, 15, 30),
        dedupeKey: 'col_dedupe_1',
        configOverride: cfg,
      );
      expect(res1.sent, isTrue);
      expect(res1.messageId, equals('wamid.test.1'));
      expect(capturedRequests.length, equals(1));
      expect(capturedRequests.first['to'], equals('919822001234'));
      expect(capturedRequests.first['templateName'], equals('purva_payment_receipt'));
      expect((capturedRequests.first['parameters'] as List).length, equals(7));

      // Second attempt with same dedupeKey skips without hitting HTTP again
      final res2 = await WhatsAppCloudService.instance.sendPaymentReceipt(
        customerMobile: '9822001234',
        customerName: 'Shree Sai Medical',
        firmName: 'Purva Enterprises',
        billNo: 'PE-101',
        amountCollected: 200,
        balanceRemaining: 202,
        paymentMode: PaymentMode.upi,
        salesmanName: 'Akash',
        collectionDate: DateTime(2026, 12, 20, 15, 30),
        dedupeKey: 'col_dedupe_1',
        configOverride: cfg,
      );
      expect(res2.messageId, equals('wamid.test.1'));
      expect(capturedRequests.length, equals(1));
    });

    test('CollectionProvider auto-triggers official WhatsApp on recording payment when enabled', () async {
      final sentPayloads = <Map<String, dynamic>>[];
      WhatsAppCloudService.instance.testHttpClient = MockClient((req) async {
        sentPayloads.add(jsonDecode(req.body) as Map<String, dynamic>);
        return http.Response(
          jsonEncode({'messages': [{'id': 'wamid.direct.99'}]}),
          200,
        );
      });

      await WhatsAppCloudService.instance.saveConfig(
        const WhatsAppOfficialConfig(
          enabled: true,
          useWorkerProxy: false,
          phoneNumberId: '100200300',
          accessToken: 'EAA_TEST_TOKEN',
          templateName: 'purva_payment_receipt',
          templateLang: 'en',
        ),
        syncCloud: false,
      );

      final provider = CollectionProvider();
      await provider.initialize();
      addTearDown(provider.dispose);
      final r = await provider.addRoute(name: 'Chakan');
      final s = await provider.addShop(
        name: 'Om Sai Mart',
        routeId: r.id,
        routeName: r.name,
        mobileNumber: '9822009988',
        address: 'Main',
      );
      final bill = PendingBillModel(
        id: 'pb_wa_1',
        businessName: 'Purva Enterprises',
        routeId: r.id,
        routeName: r.name,
        shopId: s.id,
        shopName: s.name,
        invoiceDate: DateTime(2026, 12, 20),
        deliveryDate: DateTime(2026, 12, 20),
        billNumber: 'WA-1',
        totalAmount: 1000,
      );
      await provider.addPendingBill(bill);

      await provider.recordCollectionForPendingBill(
        pendingBill: bill,
        collectedAmount: 400,
        paymentMode: PaymentMode.upi,
        collectionDate: DateTime(2026, 12, 20, 15, 45),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(sentPayloads.length, equals(1));
      expect(sentPayloads.first['to'], equals('919822009988'));
      expect(sentPayloads.first['type'], equals('template'));
      expect(
        sentPayloads.first['template']['name'],
        equals('purva_payment_receipt'),
      );
    });

    testWidgets('WhatsAppOfficialSetupDialog saves config cleanly & supports Test Send', (tester) async {
      await WhatsAppCloudService.instance.saveConfig(
        const WhatsAppOfficialConfig(enabled: false, useWorkerProxy: true),
        syncCloud: false,
      );
      WhatsAppCloudService.instance.testHttpClient = MockClient((req) async {
        return http.Response(
          jsonEncode({'ok': true, 'messageId': 'wamid.ui.test'}),
          200,
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  key: const Key('open_wa_setup_btn'),
                  onPressed: () => WhatsAppOfficialSetupDialog.show(ctx),
                  child: const Text('Setup WhatsApp'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open_wa_setup_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Official WhatsApp Cloud API'), findsOneWidget);
      final testPhoneField = find.byKey(const ValueKey('wa_test_phone_input'));
      final sendTestBtn = find.byKey(const ValueKey('wa_send_test_btn'));
      await tester.ensureVisible(testPhoneField);
      await tester.enterText(testPhoneField, '9822001234');
      await tester.ensureVisible(sendTestBtn);
      await tester.pumpAndSettle();
      await tester.tap(sendTestBtn);
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Sent official WhatsApp test message to +919822001234'),
        findsOneWidget,
      );

      // Toggle Enable switch ON and Save & Sync
      await tester.ensureVisible(find.text('Auto-Send Receipt After Payment'));
      await tester.tap(find.text('Auto-Send Receipt After Payment'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('wa_save_config_btn')));
      await tester.pumpAndSettle();
      final savedCfg = await WhatsAppCloudService.instance.loadConfig(syncCloud: false);
      expect(savedCfg.enabled, isTrue);
    });
  });
}
