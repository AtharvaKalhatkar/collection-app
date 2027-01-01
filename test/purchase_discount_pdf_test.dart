import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:daily_collection_app/services/sales_invoice_pdf_service.dart';
import 'purchase_calculation_test.dart' show discountedBill;
void main(){TestWidgetsFlutterBinding.ensureInitialized();test('purchase PDF and combined PDF show additional discount separately',() async {
 final outputs=[await SalesInvoicePdfService.generatePurchaseVoucherPdfBytes(discountedBill()),await SalesInvoicePdfService.generateCombinedPurchaseVouchersPdfBytes([discountedBill()])];
 final dir=await Directory.systemTemp.createTemp('purchase-pdf-');try{for(var i=0;i<outputs.length;i++){expect(outputs[i].length,greaterThan(500));if(Platform.isLinux){final f=File('${dir.path}/purchase-$i.pdf');await f.writeAsBytes(outputs[i]);final r=await Process.run('pdftotext',[f.path,'-']);expect(r.exitCode,0);expect(r.stdout,contains('Additional discount'));expect(r.stdout,contains('12.25'));expect(r.stdout,contains('1,050.00'));}}}finally{await dir.delete(recursive:true);}
});}
