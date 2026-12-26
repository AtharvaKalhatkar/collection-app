import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/screens/order_dashboard_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Salesman Scheme in Order Share Messages', () {
    test(
      'toPlainShareText & formatPlainShareTextForOrders include %, ₹/CS, Margin/kg, and Free tags while omitting tags on no-scheme items',
      () {
        final pctItem = OrderItem(
          productId: 'purva_wipro_santoor_soap',
          productName: 'SANTOOR SOAP 100G',
          company: 'Wipro',
          category: 'Personal Care',
          packing: '₹36',
          rate: 30.0,
          gstPercent: 18.0,
          discountPercent: 5.0,
          quantity: 48,
          cases: 2,
          units: 0,
          unitsPerCase: 24,
        );
        final caseSchemeItem = OrderItem(
          productId: 'purva_fena_soap',
          productName: 'FENA SOAP 210GM',
          company: 'Fena',
          category: 'Home Care',
          packing: '₹10',
          rate: 8.0,
          gstPercent: 5.0,
          schemePerCase: 420.0,
          discountPercent: 16.67,
          quantity: 60,
          cases: 1,
          units: 0,
          unitsPerCase: 60,
        );
        final freeGiftItem = OrderItem(
          productId: 'purva_combo_bowl',
          productName: 'PLASTIC BOWL GIFT',
          company: 'Fena',
          category: 'Gift',
          packing: 'Free',
          rate: 0.0,
          quantity: 2,
          cases: 0,
          units: 2,
          unitsPerCase: 100,
          isFreeGift: true,
        );
        final plainManasItem = OrderItem(
          productId: 'manas_dabur_amla',
          productName: 'DABUR AMLA HAIR OIL 45ML',
          company: 'Dabur',
          category: 'Hair Oil',
          packing: '₹20',
          rate: 16.5,
          quantity: 12,
          cases: 0,
          units: 12,
          unitsPerCase: 240,
        );
        final gheeMarginItem = OrderItem(
          productId: 'manas_gowardhan_ghee_500ml',
          productName: 'GOWARDHAN PURE GHEE 500ML',
          company: 'Gowardhan',
          category: 'Dairy',
          packing: '₹350',
          rate: 300.0,
          gstPercent: 12.0,
          gheeMarginPerKg: 100.0,
          discountPercent: 4.5,
          quantity: 20,
          cases: 1,
          units: 0,
          unitsPerCase: 20,
        );

        final purvaOrder = SalesOrderModel(
          id: 'ord_p1',
          orderNumber: 'ORD-261223-101-P',
          firm: 'Purva Enterprises',
          routeId: 'r_chakan',
          routeName: 'Chakan',
          shopId: 's_nilesh',
          shopName: 'Nilesh Super Market',
          shopAddress: 'Main Road, Chakan',
          shopMobile: '9822001122',
          salesmanName: 'Akash',
          orderDate: DateTime(2026, 12, 23, 12, 10),
          items: [pctItem, caseSchemeItem, freeGiftItem],
          totalAmount: 2000.0,
          totalQuantity: 110,
        );

        final manasOrder = SalesOrderModel(
          id: 'ord_m1',
          orderNumber: 'ORD-261223-101-M',
          firm: 'Manas Sales',
          routeId: 'r_chakan',
          routeName: 'Chakan',
          shopId: 's_nilesh',
          shopName: 'Nilesh Super Market',
          shopAddress: 'Main Road, Chakan',
          shopMobile: '9822001122',
          salesmanName: 'Akash',
          orderDate: DateTime(2026, 12, 23, 12, 10),
          items: [plainManasItem, gheeMarginItem],
          totalAmount: 6500.0,
          totalQuantity: 32,
        );

        final combined = SalesOrderModel.formatPlainShareTextForOrders(
          [manasOrder, purvaOrder],
        );

        expect(combined, contains('SANTOOR SOAP 100G'));
        expect(combined, contains('[Scheme: 5%]'));
        expect(combined, contains('[Scheme: ₹420/CS (16.67%)]'));
        expect(combined, contains('[Free]'));
        expect(combined, contains('[Margin ₹100/kg (4.5%)]'));
        expect(
          combined,
          contains('1. DABUR AMLA HAIR OIL 45ML Rs.20 CL240 - 12 UT\n'),
        );
        expect(
          combined.indexOf('Purva Enterprises Order:'),
          lessThan(combined.indexOf('Manas Sales Order:')),
        );
      },
    );

    test(
      'OrderDashboardScreen.formatOrderWhatsAppText includes salesman schemes per item',
      () {
        final order = SalesOrderModel(
          id: 'ord_dash_1',
          orderNumber: 'ORD-261223-202',
          firm: 'Purva Enterprises',
          routeId: 'r1',
          routeName: 'Manchar',
          shopId: 's1',
          shopName: 'Ambika Kirana',
          shopMobile: '9822001122',
          salesmanName: 'order1',
          orderDate: DateTime(2026, 12, 23),
          items: [
            OrderItem(
              productId: 'purva_wipro_1',
              productName: 'SANTOOR SOAP',
              company: 'Wipro',
              category: 'Soap',
              packing: '₹36',
              rate: 30.0,
              discountPercent: 7.5,
              quantity: 24,
              cases: 1,
              units: 0,
              unitsPerCase: 24,
            ),
            OrderItem(
              productId: 'purva_fena_1',
              productName: 'FENA DETERGENT',
              company: 'Fena',
              category: 'Home Care',
              packing: '₹10',
              rate: 8.5,
              schemePerCase: 450.0,
              quantity: 50,
              cases: 1,
              units: 0,
              unitsPerCase: 50,
            ),
          ],
          totalAmount: 1100.0,
          totalQuantity: 74,
        );

        final msg = OrderDashboardScreen.formatOrderWhatsAppText(order);
        expect(msg, contains('Outlet: Ambika Kirana'));
        expect(msg, contains('Purva Enterprises Order:'));
        expect(msg, contains('[Scheme: 7.5%]'));
        expect(msg, contains('[Scheme: ₹450/CS]'));
        // Never dump regular catalog rates, grand totals, dashed rules, or [General]
        expect(msg, isNot(contains('@ ₹')));
        expect(msg, isNot(contains('GRAND TOTAL')));
        expect(msg, isNot(contains('Total:')));
        expect(msg, isNot(contains('[General]')));
        expect(msg, isNot(contains('0 CS +')));
        expect(msg, isNot(contains('----')));
      },
    );
  });
}
