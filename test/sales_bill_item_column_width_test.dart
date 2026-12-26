import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/utils/theme.dart';
import 'package:daily_collection_app/widgets/erp_sales_invoice_editor_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'ErpSalesInvoiceEditorDialog expands item name column wide and allows 2 lines for full product names',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'forced_clean_transactions_v5': true,
      });

      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final auth = AuthProvider();
      await auth.initialize();
      final provider = CollectionProvider();
      await provider.initialize();
      addTearDown(provider.dispose);

      const longItemName = 'T SOAP ORG 100GX4 B1G1 AGR RS.120 CL48 SPECIAL PACK';
      final bill = SalesBillModel(
        id: 'sb_wide_test',
        billNumber: 'PE-2612-022',
        firm: OrderCatalogService.purva,
        routeId: 'r1',
        routeName: 'Nanekarwadi',
        shopId: 's1',
        shopName: 'Hanuman Super Market',
        billDate: DateTime(2026, 12, 23),
        items: const [
          ErpBillLineItem(
            productId: 'custom_wide_test_sku',
            productName: longItemName,
            variantLabel: 'Rs.120',
            company: 'Wipro',
            unitsPerCase: 36,
            cases: 1,
            units: 0,
            rate: 128.71,
            gstPercent: 5.0,
          ),
        ],
        subtotal: 4633.56,
        totalGst: 231.68,
        grandTotal: 4865.0,
        pendingBillId: 'pb_wide_test',
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
            ChangeNotifierProvider<CollectionProvider>.value(value: provider),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: ErpSalesInvoiceEditorDialog(existingBill: bill),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final nameTextFinder = find.text(longItemName);
      expect(nameTextFinder, findsOneWidget);
      final nameTextWidget = tester.widget<Text>(nameTextFinder);
      expect(nameTextWidget.maxLines, equals(2));

      final sizedBoxFinder = find.ancestor(
        of: nameTextFinder,
        matching: find.byType(SizedBox),
      );
      final boxSizes = sizedBoxFinder
          .evaluate()
          .map((e) => tester.getSize(find.byWidget(e.widget)))
          .toList();
      final itemContainerWidth = boxSizes
          .map((s) => s.width)
          .reduce((a, b) => a < b ? a : b);
      expect(itemContainerWidth, greaterThanOrEqualTo(360.0));
      expect(tester.takeException(), isNull);
    },
  );
}
