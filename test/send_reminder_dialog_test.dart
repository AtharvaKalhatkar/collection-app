import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:daily_collection_app/screens/send_reminder_dialog.dart';
import 'package:daily_collection_app/utils/firm_details.dart';

void main() {
  testWidgets('Purva reminder includes a bill-specific UPI payment link', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SendReminderDialog(
            shopName: 'Sample Outlet',
            mobileNumber: '9876543210',
            businessName: 'Purva Enterprises',
            salesmanName: 'Sales Rep',
            balanceAmount: 1250.5,
            billNumber: 'PE-001',
            billTotal: 1500,
          ),
        ),
      ),
    );

    var message = tester
        .widget<TextField>(find.byType(TextField))
        .controller!
        .text;
    var link = RegExp(r'upi://pay\?[^\s]+').firstMatch(message)!.group(0)!;
    var payment = Uri.parse(link);
    expect(payment.queryParameters['pa'], FirmDetailsHelper.purva.upiId);
    expect(payment.queryParameters['pn'], 'PURVA ENTERPRISES');
    expect(payment.queryParameters['am'], '1250.50');
    expect(payment.queryParameters['cu'], 'INR');
    expect(payment.queryParameters['tn'], 'Bill PE-001');

    await tester.tap(find.text('Detailed Bill'));
    await tester.pumpAndSettle();
    message = tester.widget<TextField>(find.byType(TextField)).controller!.text;
    link = RegExp(r'upi://pay\?[^\s]+').firstMatch(message)!.group(0)!;
    payment = Uri.parse(link);
    expect(payment.queryParameters['pa'], FirmDetailsHelper.purva.upiId);
    expect(payment.queryParameters['am'], '1250.50');
  });

  testWidgets('Manas reminder uses the Manas UPI account and due amount', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SendReminderDialog(
            shopName: 'Sample Outlet',
            mobileNumber: '9876543210',
            businessName: 'Manas Sales',
            salesmanName: 'Sales Rep',
            balanceAmount: 750,
          ),
        ),
      ),
    );

    final message = tester
        .widget<TextField>(find.byType(TextField))
        .controller!
        .text;
    final link = RegExp(r'upi://pay\?[^\s]+').firstMatch(message)!.group(0)!;
    final payment = Uri.parse(link);
    expect(payment.queryParameters['pa'], FirmDetailsHelper.manas.upiId);
    expect(payment.queryParameters['pn'], 'MANAS SALES');
    expect(payment.queryParameters['am'], '750.00');
    expect(payment.queryParameters['tn'], 'Outstanding payment');
  });
}
