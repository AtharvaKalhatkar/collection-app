import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/widgets/erp_purchase_bill_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'erp_receipt_collection_selection_test.dart' show TestReceiptAuth, admin;
import 'purchase_calculation_test.dart' show product;
class SavingProvider extends CollectionProvider {
  SavingProvider():super(autoInitialize:false);
  Future<PurchaseBillModel>? pending;
  @override Future<PurchaseBillModel> savePurchaseBill(PurchaseBillModel bill,{Map<String,double>? saleRateOverridesByItemKey,Map<String,double>? mrpOverridesByItemKey}) {
    return pending=super.savePurchaseBill(bill,saleRateOverridesByItemKey:saleRateOverridesByItemKey,mrpOverridesByItemKey:mrpOverridesByItemKey);
  }
}
void main(){testWidgets('manual editing preserves scan precision and additional discount without reposting quantity', (tester) async {
  SupabaseService.forceTestOffline=true;SharedPreferences.setMockInitialValues({'app_sample_data_initialized_v1':true,'forced_clean_transactions_v5':true});
  final provider=SavingProvider();await provider.initialize();provider.setCurrentUser(admin);final auth=TestReceiptAuth();final firm=ValueNotifier('Purva Enterprises');
  addTearDown((){provider.dispose();auth.dispose();firm.dispose();SupabaseService.forceTestOffline=null;OrderCatalogService.setCustomProducts([]);});
  await tester.runAsync(() => provider.addCustomProduct(product));
  const line=ErpBillLineItem(productId:'purchase_test',productName:'Purchase Test Soap',unitsPerCase:12,units:10,rate:100.12345678,discountPercent:12.34567891,gstPercent:18);
  final subtotal=double.parse(line.taxableAmount.toStringAsFixed(2));final gst=double.parse(line.gstAmount.toStringAsFixed(2));final grand=(subtotal+gst-12.25).roundToDouble();
  await tester.runAsync(() => provider.savePurchaseBill(PurchaseBillModel(id:'edit',billNumber:'EDIT-1',firm:firm.value,supplierName:'Supplier',purchaseDate:DateTime(2027,1,1),items:[line],subtotal:subtotal,totalGst:gst,additionalDiscount:12.25,roundOff:grand-(subtotal+gst-12.25),grandTotal:grand)));
  tester.view.physicalSize=const Size(1600,1000);tester.view.devicePixelRatio=1;addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MultiProvider(providers:[ChangeNotifierProvider<CollectionProvider>.value(value:provider),ChangeNotifierProvider<AuthProvider>.value(value:auth)],child:MaterialApp(home:Scaffold(body:ErpPurchaseBillPanel(firmNotifier:firm)))));await tester.pumpAndSettle();await tester.tap(find.text('Register (1)'));await tester.pumpAndSettle();await tester.tap(find.byKey(const ValueKey('edit_purchase_bill_edit')));await tester.pumpAndSettle();
  final discount=find.byKey(const ValueKey('purchase_additional_discount'));expect(tester.widget<TextField>(discount).controller!.text,'12.25');await tester.enterText(discount,'22.25');
  provider.pending=null;
  await tester.runAsync(() async{await tester.tap(find.byKey(const ValueKey('save_purchase_bill_button')));await provider.pending;});await tester.pumpAndSettle();
  final saved=provider.purchaseBills.single;expect(saved.additionalDiscount,22.25);expect(saved.items.single.rate,line.rate);expect(saved.items.single.discountPercent,line.discountPercent);expect(saved.grandTotal,grand-10);expect(OrderCatalogService.getLiveStock(product.id),10);expect(tester.takeException(),isNull);
});}
