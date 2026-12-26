import 'package:flutter_test/flutter_test.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/debit_credit_note.dart';
import 'package:daily_collection_app/services/erp_accounting_report_service.dart';
import 'automatic_inter_firm_accounting_test.dart' as f;

void main() {
 test('sales GST, round off and credit note post correctly without duplicating pending invoice', () {
  final pending=f.bill('P',f.purva,1180);
  final sale=f.sale(pending).copyWith(subtotal:1000.01,totalGst:180.00,grandTotal:1180.00,roundOff:-0.01);
  final note=DebitCreditNoteModel(id:'cn',noteNumber:'CN-1',type:'credit',firm:f.purva,
    partyId:'v',partyName:'V Mart',partyType:'customer',referenceBillNumber:'P',noteDate:f.paymentDate,
    items:[],subtotal:100,totalGst:18,grandTotal:118);
  final books=ErpAccountingReportService.build(sales:[sale],purchases:[],receipts:[],pending:[pending],masters:[],shops:[],notes:[note,note.copyWith(id:'void',cancelledAt:f.paymentDate)]);
  expect(books.issues,isEmpty);expect(books.vouchers.length,2);expect(books.vouchers.every((v)=>v.isBalanced),true);
  final balances=books.balances(f.purva);
  expect(balances.singleWhere((b)=>b.name=='V Mart').closingPaise,106200);
  expect(balances.singleWhere((b)=>b.name=='Sales').closingPaise,-90001);
  expect(balances.singleWhere((b)=>b.name=='Output CGST').closingPaise,-8100);
  expect(balances.singleWhere((b)=>b.name=='Round Off').closingPaise,1);
  expect(balances.fold<int>(0,(s,b)=>s+b.closingPaise),0);
 });
 test('purchase tax and supplier debit note remain exclusively in Manas', () {
  final purchase=PurchaseBillModel(id:'buy',billNumber:'BUY1',firm:f.manas,supplierName:'Supplier',purchaseDate:f.paymentDate,items:[],subtotal:1000,totalGst:180,grandTotal:1180);
  final note=DebitCreditNoteModel(id:'dn',noteNumber:'DN1',type:'debit',firm:f.manas,partyId:'',partyName:'Supplier',partyType:'supplier',noteDate:f.paymentDate,items:[],subtotal:200,totalGst:36,grandTotal:236);
  final books=ErpAccountingReportService.build(sales:[],purchases:[purchase],receipts:[],pending:[],masters:[],shops:[],notes:[note]);
  expect(books.balances(f.purva),isEmpty);
  final balances=books.balances(f.manas);
  expect(balances.singleWhere((b)=>b.name=='Supplier').closingPaise,-94400);
  expect(balances.singleWhere((b)=>b.name=='Purchases').closingPaise,80000);
  expect(balances.singleWhere((b)=>b.name=='Input CGST').closingPaise,7200);
  expect(balances.fold<int>(0,(s,b)=>s+b.closingPaise),0);
 });
 test('ledger openings are carried forward and overlapping imported bill openings are flagged', () {
  final books=ErpAccountingReportService.build(sales:[],purchases:[],receipts:[],pending:[f.bill('P',f.purva,2000)],shops:[],masters:[
    TallyLedgerModel(id:'bank',name:'Union Bank',firm:f.purva,groupName:'Bank Accounts',openingBalance:5000),
    TallyLedgerModel(id:'party',name:'V Mart',firm:f.purva,linkedShopId:'v',openingBalance:2000),
  ]);
  final balances=books.balances(f.purva,from:f.paymentDate);
  expect(balances.singleWhere((b)=>b.name=='Union Bank').openingPaise,500000);
  expect(balances.singleWhere((b)=>b.name=='V Mart').openingPaise,200000);
  expect(books.issues.single,contains('overlaps imported bills'));
 });
}
