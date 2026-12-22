import 'package:daily_collection_app/models/payment_mode.dart';
import 'package:daily_collection_app/widgets/cheque_photo_button.dart';
import 'package:daily_collection_app/widgets/in_app_bill_camera_screen.dart';
import 'package:daily_collection_app/widgets/split_payment_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('collection camera is camera-only and cancellation clears busy', (
    tester,
  ) async {
    final busy = <bool>[];
    var scanned = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChequePhotoButton(
            onScanned: (_, _) => scanned = true,
            onBusyChanged: busy.add,
          ),
        ),
      ),
    );
    expect(find.text('Capture cheque photo'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('collection_cheque_scan_button')),
    );
    // The native camera request remains pending until capture/cancellation.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final camera = tester.widget<InAppBillCameraScreen>(
      find.byType(InAppBillCameraScreen),
    );
    expect(camera.cameraOnly, isTrue);
    expect(camera.singlePhoto, isTrue);
    expect(find.text('Choose Photo from Gallery'), findsNothing);
    expect(busy, [true]);
    Navigator.of(tester.element(find.byType(InAppBillCameraScreen))).pop();
    await tester.pumpAndSettle();
    expect(busy, [true, false]);
    expect(scanned, isFalse);
    expect(find.text('Capture cheque photo'), findsOneWidget);
  });

  testWidgets('shared driver and ERP cheque form opens camera, not gallery', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SplitPaymentEntryForm(
              billTotal: 100,
              balanceDue: 100,
              firmName: 'Purva Enterprises',
              initialAmount: 100,
              initialMode: PaymentMode.cheque,
              onSubmit: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final scan = find.byKey(const ValueKey('split_cheque_scan_button'));
    await tester.ensureVisible(scan);
    await tester.tap(scan);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final camera = tester.widget<InAppBillCameraScreen>(
      find.byType(InAppBillCameraScreen),
    );
    expect(camera.cameraOnly, isTrue);
    expect(camera.singlePhoto, isTrue);
    expect(find.text('Choose Photo from Gallery'), findsNothing);
    Navigator.of(tester.element(find.byType(InAppBillCameraScreen))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Capture cheque photo'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(scan).onPressed, isNotNull);
  });
}
