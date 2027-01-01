import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/services/previous_discount_service.dart';
import 'package:daily_collection_app/widgets/previous_discount_button.dart';

SalesBillModel bill(
  String id,
  int day, {
  double discount = 10,
  String firm = 'Purva Enterprises',
  String shop = 's',
  String status = 'Billed',
  BillingType type = BillingType.withGst,
}) => SalesBillModel(
  id: id,
  billNumber: id,
  firm: firm,
  shopId: shop,
  shopName: 'Outlet',
  routeId: 'r',
  routeName: 'Route',
  billDate: DateTime(2026, 12, day),
  billingType: type,
  status: status,
  pendingBillId: id,
  items: [
    ErpBillLineItem(
      productId: 'p',
      productName: 'Product',
      company: 'Brand',
      hsnCode: '',
      unit: 'PCS',
      unitsPerCase: 1,
      cases: 0,
      units: 2,
      mrp: 100,
      rate: 100,
      gstPercent: 0,
      discountPercent: discount,
    ),
  ],
  subtotal: 180,
  totalGst: 0,
  grandTotal: 180,
);
void main() {
  test(
    'last invoice scopes customer/firm/type and excludes void, current and future',
    () {
      final last = bill('P2', 2, discount: 0);
      expect(
        previousDiscountBill(
          [
            bill('P1', 1),
            last,
            bill('P3', 3, firm: 'Manas Sales'),
            bill('P4', 4, shop: 'other'),
            bill('P5', 5, status: 'Cancelled'),
            bill('P6', 6, type: BillingType.withoutGst),
            bill('current', 7),
            bill('future', 9),
          ],
          shopId: 's',
          firm: 'Purva Enterprises',
          billingType: BillingType.withGst,
          billDate: DateTime(2026, 12, 7),
          excludeId: 'current',
        ),
        same(last),
      );
    },
  );
  testWidgets(
    'previous discount is read only and shows item percent and amount',
    (tester) async {
      final previous = bill('P1', 1);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PreviousDiscountButton(
              bills: [previous],
              shopId: 's',
              firm: 'Purva Enterprises',
              billingType: BillingType.withGst,
              billDate: DateTime(2027, 1, 1),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Prev disc'));
      await tester.pumpAndSettle();
      expect(find.text('Previous discount'), findsOneWidget);
      expect(find.text('Product'), findsOneWidget);
      expect(find.textContaining('10.00%'), findsOneWidget);
      expect(find.textContaining('Total item discount:'), findsOneWidget);
      expect(find.textContaining('₹20'), findsWidgets);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(previous.items.single.discountPercent, 10);
      expect(tester.takeException(), isNull);
    },
  );
}
