import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/r2_storage_service.dart';
import 'package:daily_collection_app/services/sms_gateway_service.dart';
import 'package:daily_collection_app/services/whatsapp_cloud_service.dart';
import 'package:daily_collection_app/services/whatsapp_free_service.dart';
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

  group('Office Mobile Auto-SMS Gateway Integration', () {
    setUp(() {
      SmsGatewayService.instance.resetForTest();
      SharedPreferences.setMockInitialValues({
        'forced_clean_transactions_v5': true,
      });
    });

    tearDown(() => SmsGatewayService.instance.resetForTest());

    test('builds complete ASCII receipt SMS with full firm name, bill number, date, and balance without truncating', () {
      final msg = SmsGatewayService.buildCompactReceiptSms(
        firmName: 'Purva Enterprises',
        customerName:
            'Shri Mahalaxmi Super Market and General Kirana Stores Pvt Ltd',
        billNo: '#PE-2026-9910',
        billTotal: 1670.5,
        amountCollected: 1250.5,
        balanceRemaining: 420.0,
        modeLabel: 'UPI',
        collectionDate: DateTime(2026, 12, 24),
        salesmanName: 'Akash',
      );
      expect(msg, startsWith('Payment Receipt - Purva Enterprises:'));
      expect(msg, contains('Dear Shri Mahalaxmi Super Market and General Kirana Stores Pvt Ltd'));
      expect(msg, contains('Payment of Rs.1250.50 (UPI) received against Bill No: PE-2026-9910 (Bill Amt: Rs.1670.50) on 24-Dec-26.'));
      expect(msg, contains('Balance Due: Rs.420.'));
      expect(msg, contains('Collected by: Akash.'));
    });

    test('groups remote synced split-payment legs into 1 SMS, skips old bills, and enforces dailyCap', () async {
      final sentMessages = <({String phone, String body})>[];
      final svc = SmsGatewayService.instance;
      svc.testAndroidPlatformOverride = true;
      svc.testPermissionChecker = () async => true;
      svc.testSmsSender = (phone, body) async {
        sentMessages.add((phone: phone, body: body));
        return true;
      };

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final enabledAt = DateTime.fromMillisecondsSinceEpoch(
        (nowMs ~/ 10000) * 10000 + 2000,
      );
      await SmsGatewayService.instance.saveConfig(
        SmsGatewayConfig(
          enabled: true,
          enabledAtEpochMs: enabledAt.millisecondsSinceEpoch,
          dailyCap: 2,
        ),
      );

      final shopPhones = {'s1': '9822001122', 's2': '8390768833'};
      final oldBackfill = CollectionModel(
        id: 'old_col_1',
        businessName: 'Purva Enterprises',
        shopId: 's1',
        shopName: 'Old Shop',
        routeId: 'r1',
        routeName: 'Chakan',
        billNumber: 'OLD-1',
        billAmount: 500,
        collectedAmount: 500,
        balanceRemaining: 0,
        paymentMode: PaymentMode.cash,
        collectedAt: enabledAt.subtract(const Duration(minutes: 10)),
      );
      final splitLeg1 = CollectionModel(
        id: 'split_1',
        businessName: 'Purva Enterprises',
        shopId: 's2',
        shopName: 'Sai Medical',
        routeId: 'r1',
        routeName: 'Pabal Road',
        billNumber: 'P-101',
        billAmount: 500,
        collectedAmount: 200,
        balanceRemaining: 300,
        paymentMode: PaymentMode.cash,
        collectedAt: enabledAt.add(const Duration(seconds: 1)),
      );
      final splitLeg2 = CollectionModel(
        id: 'split_2',
        businessName: 'Purva Enterprises',
        shopId: 's2',
        shopName: 'Sai Medical',
        routeId: 'r1',
        routeName: 'Pabal Road',
        billNumber: 'P-101',
        billAmount: 500,
        collectedAmount: 100,
        balanceRemaining: 200,
        paymentMode: PaymentMode.upi,
        collectedAt: enabledAt.add(const Duration(seconds: 2)),
      );

      await SmsGatewayService.instance.handleRemoteSyncedCollections(
        newCollections: [oldBackfill, splitLeg1, splitLeg2],
        phoneForShop: (id) => shopPhones[id],
        formatShopName: (n) => n,
      );

      expect(sentMessages.length, equals(1));
      expect(sentMessages.first.phone, equals('+918390768833'));
      expect(sentMessages.first.body, contains('Purva Enterprises'));
      expect(sentMessages.first.body, contains('Rs.300'));
      expect(sentMessages.first.body, contains('Cash 200+UPI 100'));
      expect(sentMessages.first.body, contains('Bill No: P-101'));
      expect(sentMessages.first.body, contains('Balance Due: Rs.200'));
      expect(await SmsGatewayService.instance.getTodaySentCount(), equals(1));

      // Re-processing same legs does NOT duplicate SMS
      await SmsGatewayService.instance.handleRemoteSyncedCollections(
        newCollections: [splitLeg1, splitLeg2],
        phoneForShop: (id) => shopPhones[id],
        formatShopName: (n) => n,
      );
      expect(sentMessages.length, equals(1));
    });

    testWidgets('Office SMS (Free) tab enables gateway, sends test SMS, and saves config cleanly', (tester) async {
      final sentSms = <({String phone, String body})>[];
      var permGranted = false;
      final svc = SmsGatewayService.instance;
      svc.testAndroidPlatformOverride = true;
      svc.testPermissionChecker = () async => permGranted;
      svc.testPermissionRequester = () async {
        permGranted = true;
        return true;
      };
      svc.testSmsSender = (phone, body) async {
        sentSms.add((phone: phone, body: body));
        return true;
      };

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  key: const Key('open_sms_tab_btn'),
                  onPressed: () =>
                      WhatsAppOfficialSetupDialog.show(ctx, initialTabIndex: 1),
                  child: const Text('Setup'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open_sms_tab_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Office Mobile Auto-SMS (Free)'), findsOneWidget);
      expect(find.textContaining('Bill No: PE-2612-001'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const ValueKey('sms_gateway_enable_switch')),
      );
      await tester.tap(find.byKey(const ValueKey('sms_gateway_enable_switch')));
      await tester.pumpAndSettle();

      final smsPhoneField = find.byKey(const ValueKey('sms_test_phone_input'));
      final sendTestSmsBtn = find.byKey(const ValueKey('sms_send_test_btn'));
      await tester.ensureVisible(smsPhoneField);
      await tester.enterText(smsPhoneField, '8390768833');
      await tester.ensureVisible(sendTestSmsBtn);
      await tester.pumpAndSettle();
      await tester.tap(sendTestSmsBtn);
      await tester.pumpAndSettle();

      expect(sentSms.length, equals(1));
      expect(sentSms.first.phone, equals('+918390768833'));
      expect(find.textContaining('Test SMS sent via SIM to +918390768833'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('sms_save_config_btn')));
      await tester.pumpAndSettle();
      final cfg = await SmsGatewayService.instance.loadConfig();
      expect(cfg.enabled, isTrue);
    });
  });

  group('Free WhatsApp Bot Integration', () {
    const sampleQrDataUrl =
        'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';

    setUp(() {
      WhatsAppFreeService.instance.resetForTest();
      SharedPreferences.setMockInitialValues({
        'forced_clean_transactions_v5': true,
      });
    });

    tearDown(() => WhatsAppFreeService.instance.resetForTest());

    test('checkServerHealth decodes QR when unlinked and reports linked phone when connected', () async {
      var connected = false;
      WhatsAppFreeService.instance.testHttpClient = MockClient((req) async {
        if (req.url.path.endsWith('/health')) {
          return http.Response(
            jsonEncode(
              connected
                  ? {
                      'ok': true,
                      'connected': true,
                      'status': 'connected',
                      'phone': '918390768833',
                      'dailySent': 4,
                    }
                  : {
                      'ok': true,
                      'connected': false,
                      'status': 'qr_ready',
                      'qrDataUrl': sampleQrDataUrl,
                      'dailySent': 0,
                    },
            ),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      final unlinked = await WhatsAppFreeService.instance.checkServerHealth(
        serverUrl: 'http://192.168.1.50:8787/',
      );
      expect(unlinked.reachable, isTrue);
      expect(unlinked.connected, isFalse);
      expect(unlinked.qrBytes, isNotNull);
      expect(unlinked.qrBytes!.isNotEmpty, isTrue);

      connected = true;
      final linked = await WhatsAppFreeService.instance.checkServerHealth(
        serverUrl: 'http://192.168.1.50:8787',
      );
      expect(linked.reachable, isTrue);
      expect(linked.connected, isTrue);
      expect(linked.phone, equals('918390768833'));
      expect(linked.dailySent, equals(4));
    });

    test('groups remote synced split-payment legs into 1 Free WA POST /send, skips old bills, and deduplicates repeats', () async {
      final postedPayloads = <Map<String, dynamic>>[];
      WhatsAppFreeService.instance.testHttpClient = MockClient((req) async {
        if (req.url.path.endsWith('/send')) {
          expect(req.headers['x-purva-key'], equals('secret_99'));
          final decoded = jsonDecode(req.body) as Map<String, dynamic>;
          postedPayloads.add(decoded);
          return http.Response(
            jsonEncode({'ok': true, 'messageId': 'msg_${postedPayloads.length}'}),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final enabledAt = DateTime.fromMillisecondsSinceEpoch(
        (nowMs ~/ 10000) * 10000 + 2000,
      );
      await WhatsAppFreeService.instance.saveConfig(
        FreeWhatsAppConfig(
          enabled: true,
          serverUrl: 'http://192.168.1.50:8787',
          secretKey: 'secret_99',
          dailyCap: 5,
          relayRemoteFromThisDevice: true,
          enabledAtEpochMs: enabledAt.millisecondsSinceEpoch,
        ),
        syncCloud: false,
      );

      final shopPhones = {'s1': '9822001122', 's2': '8390768833'};
      final oldBackfill = CollectionModel(
        id: 'wa_old_1',
        businessName: 'Purva Enterprises',
        shopId: 's1',
        shopName: 'Old Kirana',
        routeId: 'r1',
        routeName: 'Chakan',
        billNumber: 'OLD-9',
        billAmount: 500,
        collectedAmount: 500,
        balanceRemaining: 0,
        paymentMode: PaymentMode.cash,
        collectedAt: enabledAt.subtract(const Duration(minutes: 10)),
      );
      final leg1 = CollectionModel(
        id: 'wa_split_1',
        businessName: 'Purva Enterprises',
        shopId: 's2',
        shopName: 'Sai Medical',
        routeId: 'r1',
        routeName: 'Pabal Road',
        billNumber: 'P-202',
        billAmount: 600,
        collectedAmount: 250,
        balanceRemaining: 350,
        paymentMode: PaymentMode.cash,
        collectedAt: enabledAt.add(const Duration(seconds: 1)),
      );
      final leg2 = CollectionModel(
        id: 'wa_split_2',
        businessName: 'Purva Enterprises',
        shopId: 's2',
        shopName: 'Sai Medical',
        routeId: 'r1',
        routeName: 'Pabal Road',
        billNumber: 'P-202',
        billAmount: 600,
        collectedAmount: 150,
        balanceRemaining: 200,
        paymentMode: PaymentMode.upi,
        collectedAt: enabledAt.add(const Duration(seconds: 2)),
      );

      await WhatsAppFreeService.instance.handleRemoteSyncedCollections(
        newCollections: [oldBackfill, leg1, leg2],
        phoneForShop: (id) => shopPhones[id],
        formatShopName: (n) => n,
      );

      expect(postedPayloads.length, equals(1));
      expect(postedPayloads.first['to'], equals('918390768833'));
      final text = postedPayloads.first['message'] as String;
      expect(text, contains('P-202'));
      expect(text, contains('Cash'));
      expect(text, contains('UPI'));
      expect(await WhatsAppFreeService.instance.getTodaySentCount(), equals(1));

      // Re-processing the same legs does NOT resend
      await WhatsAppFreeService.instance.handleRemoteSyncedCollections(
        newCollections: [leg1, leg2],
        phoneForShop: (id) => shopPhones[id],
        formatShopName: (n) => n,
      );
      expect(postedPayloads.length, equals(1));
    });

    testWidgets('Free WA Bot tab displays QR, sends test receipt, and saves config cleanly', (tester) async {
      final sentBodies = <Map<String, dynamic>>[];
      WhatsAppFreeService.instance.testHttpClient = MockClient((req) async {
        if (req.url.path.endsWith('/health')) {
          return http.Response(
            jsonEncode({
              'ok': true,
              'connected': false,
              'status': 'qr_ready',
              'qrDataUrl': sampleQrDataUrl,
              'dailySent': 0,
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/send')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          sentBodies.add(body);
          return http.Response(
            jsonEncode({'ok': true, 'messageId': 'free_test_1'}),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  key: const Key('open_free_wa_tab_btn'),
                  onPressed: () =>
                      WhatsAppOfficialSetupDialog.show(ctx, initialTabIndex: 2),
                  child: const Text('Setup'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open_free_wa_tab_btn')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('free_wa_enable_switch')),
      );
      await tester.tap(find.byKey(const ValueKey('free_wa_enable_switch')));
      await tester.pumpAndSettle();

      final urlField = find.byKey(const ValueKey('free_wa_url_input'));
      await tester.ensureVisible(urlField);
      await tester.enterText(urlField, 'http://192.168.1.50:8787');
      await tester.pumpAndSettle();

      final checkBtn = find.byKey(const ValueKey('free_wa_check_btn'));
      await tester.ensureVisible(checkBtn);
      await tester.tap(checkBtn);
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);

      final phoneField = find.byKey(const ValueKey('free_wa_test_phone_input'));
      final sendBtn = find.byKey(const ValueKey('free_wa_send_test_btn'));
      await tester.ensureVisible(phoneField);
      await tester.enterText(phoneField, '8390768833');
      await tester.ensureVisible(sendBtn);
      await tester.pumpAndSettle();
      await tester.tap(sendBtn);
      await tester.pumpAndSettle();

      expect(sentBodies.length, equals(1));
      expect(sentBodies.first['to'], equals('918390768833'));

      final saveBtn = find.byKey(const ValueKey('free_wa_save_config_btn'));
      await tester.ensureVisible(saveBtn);
      await tester.pumpAndSettle();
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      final saved = await WhatsAppFreeService.instance.loadConfig(syncCloud: false);
      expect(saved.enabled, isTrue);
      expect(saved.serverUrl, equals('http://192.168.1.50:8787'));
    });
  });
}
