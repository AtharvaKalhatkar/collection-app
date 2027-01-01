import 'dart:convert';

import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/services/tally_receipt_sync_service.dart';
import 'package:daily_collection_app/services/tally_transfer_status_service.dart';
import 'package:daily_collection_app/widgets/erp_receipt_register.dart';
import 'package:daily_collection_app/widgets/tally_transfer_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'tally_ledger_matching_test.dart' as sales;
import 'tally_receipt_sync_test.dart' as receipts;

const _green = Color(0xFF15803D);
const _amber = Color(0xFFB45309);
const _red = Color(0xFFB91C1C);

String _historyKey(String kind, String firm, String company) =>
    'app_tally_${kind}_v1:${jsonEncode([firm.toLowerCase(), company.toLowerCase()])}';

Future<void> _saveHistory({
  required String kind,
  required String firm,
  required String company,
  required Map<String, dynamic> entries,
}) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString('app_tally_company_v1:${firm.toLowerCase()}', company);
  await prefs.setString(_historyKey(kind, firm, company), jsonEncode(entries));
  TallyTransferStatusService.invalidate();
}

Map<String, Object?> _record(String status, String fingerprint) => {
  'status': status,
  'sourceFingerprint': fingerprint,
  'at': '2026-12-29T11:00:00',
};

CollectionModel _mixedReceipt() => receipts.receipt(
  'mixed',
  mode: PaymentMode.cash,
  amount: 3000,
  cashCombined: true,
  allocations: [
    receipts.allocation('P1', receipts.purva, 1000),
    receipts.allocation('M1', receipts.manas, 2000),
  ],
);

Future<void> _saveReceiptDraft(
  CollectionModel receipt,
  TallyReceiptDraft draft,
  String status,
) => _saveHistory(
  kind: 'receipt_history',
  firm: draft.voucher.firm,
  company: '${draft.voucher.firm} Books',
  entries: {
    draft.id: _record(
      status,
      TallyTransferStatusService.receiptFingerprint(receipt),
    ),
  },
);

Future<void> _showBadge(WidgetTester tester, Widget badge) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: Center(child: badge)),
    ),
  );
  await tester.pumpAndSettle();
}

void _expectLabel(WidgetTester tester, String label, Color color) {
  final finder = find.text(label);
  expect(finder, findsOneWidget);
  expect(tester.widget<Text>(finder).style?.color, color);
  expect(tester.takeException(), isNull);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TallyTransferStatusService.invalidate();
  });

  testWidgets(
    'purchase badge renders unsent and confirmed purchase without receipt',
    (tester) async {
      final bill = PurchaseBillModel(
        id: 'purchase-regression',
        billNumber: 'PUR-001',
        firm: 'Manas Sales',
        supplierName: 'Test Supplier',
        purchaseDate: DateTime(2027, 1, 1),
        items: const [],
        subtotal: 7328,
        totalGst: 0,
        grandTotal: 7328,
      );
      await _showBadge(tester, TallyTransferBadge.purchase(bill));
      _expectLabel(tester, 'Not sent to Tally', const Color(0xFF64748B));
      expect(
        find.byKey(const ValueKey('tally_transfer_purchase-regression')),
        findsOneWidget,
      );
      await _saveHistory(
        kind: 'purchase_send',
        firm: bill.firm,
        company: 'MANAS SALES',
        entries: {
          bill.id: _record(
            'sent',
            TallyTransferStatusService.purchaseFingerprint(bill),
          ),
        },
      );
      await tester.pumpAndSettle();
      _expectLabel(tester, 'Sent to Tally', _green);
    },
  );

  testWidgets('confirmed sales status reloads from durable history in green', (
    tester,
  ) async {
    final bill = sales.bill('sale');
    await _saveHistory(
      kind: 'sales_send',
      firm: bill.firm,
      company: sales.company,
      entries: {
        bill.id: _record(
          'sent',
          TallyTransferStatusService.salesFingerprint(bill),
        ),
      },
    );
    await _showBadge(tester, TallyTransferBadge.sales(bill));
    _expectLabel(tester, 'Sent to Tally', _green);

    // Closing/reopening the screen and discarding its cache retains success.
    await tester.pumpWidget(const SizedBox.shrink());
    TallyTransferStatusService.invalidate();
    await _showBadge(tester, TallyTransferBadge.sales(bill));
    _expectLabel(tester, 'Sent to Tally', _green);
  });

  testWidgets('edited invoice loses green confirmation until reviewed', (
    tester,
  ) async {
    final bill = sales.bill('edited');
    await _saveHistory(
      kind: 'sales_send',
      firm: bill.firm,
      company: sales.company,
      entries: {
        bill.id: _record(
          'sent',
          TallyTransferStatusService.salesFingerprint(bill),
        ),
      },
    );
    await _showBadge(
      tester,
      TallyTransferBadge.sales(bill.copyWith(grandTotal: 236)),
    );
    _expectLabel(tester, 'Changed · check Tally', _amber);
    expect(find.text('Sent to Tally'), findsNothing);
  });

  testWidgets(
    'changing target company does not reuse another company success',
    (tester) async {
      final bill = sales.bill('company');
      await _saveHistory(
        kind: 'sales_send',
        firm: bill.firm,
        company: sales.company,
        entries: {
          bill.id: _record(
            'sent',
            TallyTransferStatusService.salesFingerprint(bill),
          ),
        },
      );
      await _showBadge(tester, TallyTransferBadge.sales(bill));
      _expectLabel(tester, 'Sent to Tally', _green);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'app_tally_company_v1:${bill.firm.toLowerCase()}',
        'Separate company',
      );
      TallyTransferStatusService.invalidate();
      await tester.pumpAndSettle();
      _expectLabel(tester, 'Not sent to Tally', const Color(0xFF64748B));
    },
  );

  testWidgets(
    'mixed-firm receipt is amber until every firm confirms transfer',
    (tester) async {
      final receipt = _mixedReceipt();
      final drafts = TallyReceiptSyncService.drafts(receipt);
      expect(drafts.length, 2);
      await _saveReceiptDraft(receipt, drafts.first, 'sent');
      await _showBadge(tester, TallyTransferBadge.receipt(receipt));
      _expectLabel(tester, 'Partly sent to Tally (1/2)', _amber);

      // The existing widget must refresh when the second company's log changes.
      await _saveReceiptDraft(receipt, drafts.last, 'sent');
      await tester.pumpAndSettle();
      _expectLabel(tester, 'Sent to Tally', _green);
      expect(find.text('Partly sent to Tally (1/2)'), findsNothing);
    },
  );

  testWidgets('Tally rejection remains red rather than a successful transfer', (
    tester,
  ) async {
    final receipt = receipts.receipt('rejected');
    await _saveReceiptDraft(
      receipt,
      TallyReceiptSyncService.drafts(receipt).single,
      'failed',
    );
    await _showBadge(tester, TallyTransferBadge.receipt(receipt));
    _expectLabel(tester, 'Tally transfer failed', _red);
    expect(find.byIcon(Icons.check_circle), findsNothing);
  });

  for (final width in [390.0, 1200.0]) {
    testWidgets(
      'receipt register uses original mixed receipt at width $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 850);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final original = _mixedReceipt();
        final purvaDraft = TallyReceiptSyncService.drafts(
          original,
        ).singleWhere((draft) => draft.voucher.firm == receipts.purva);
        await _saveReceiptDraft(original, purvaDraft, 'sent');
        final projection = original.forBusiness(receipts.purva)!;
        expect(projection.billAllocations.length, 1);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ErpReceiptRegister(
                receipts: [projection],
                receiptOriginals: {original.id: original},
                selectedIds: const {},
                canSelect: true,
                busy: false,
                displayName: (value) => value,
                onSelectionChanged: (_) {},
                onSend: () {},
                onOpen: (_) {},
                onPrint: (_) {},
                onAllDates: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        _expectLabel(tester, 'Partly sent to Tally (1/2)', _amber);
        expect(find.text('Sent to Tally'), findsNothing);
        expect(
          tester.getRect(find.text('Partly sent to Tally (1/2)')).right,
          lessThanOrEqualTo(width),
        );
      },
    );
  }
}
