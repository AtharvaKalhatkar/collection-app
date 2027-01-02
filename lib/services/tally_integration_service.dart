import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:intl/intl.dart';
import 'package:excel/excel.dart' as xl;
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart' as xml;
import 'package:uuid/uuid.dart';

import '../models/collection_model.dart';
import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../models/pending_bill_model.dart';
import '../models/shop_model.dart';
import '../utils/rate_precision.dart';
import '../models/route_model.dart';
import 'order_catalog_service.dart';
import 'purchase_item_mapping_store.dart';
import 'receipt_accounting_service.dart';
import '../utils/file_download/file_download.dart';
import '../utils/marathi_search_helper.dart';

/// Result summary for Tally data import
class TallyImportResult {
  final List<PendingBillModel> importedBills;
  final List<ShopModel> newShops;
  final double totalAmount;
  final List<String> warnings;
  final bool success;
  final String message;

  const TallyImportResult({
    required this.importedBills,
    required this.newShops,
    required this.totalAmount,
    this.warnings = const [],
    required this.success,
    required this.message,
  });
}

/// Summary of parsing a multi-voucher Tally Purchase Excel workbook (e.g. Purchase-with-2026.xlsx).
class PurchaseExcelImportResult {
  final List<PurchaseBillModel> bills;
  final List<CatalogProduct> newProducts;
  final List<String> warnings;
  final bool success;
  final String message;
  final int totalRowsParsed;
  final int matchedExistingSkus;
  final int newCreatedSkus;
  final int totalUnits;
  final double totalValue;

  const PurchaseExcelImportResult({
    required this.bills,
    required this.newProducts,
    this.warnings = const [],
    required this.success,
    required this.message,
    this.totalRowsParsed = 0,
    this.matchedExistingSkus = 0,
    this.newCreatedSkus = 0,
    this.totalUnits = 0,
    this.totalValue = 0.0,
  });
}

/// Parsed stock row from Tally XML / Excel Stock Summary
class TallyStockItemRow {
  final String name;
  final double closingQty;
  final String unit;
  final String company;
  final String category;
  final String subcategory;
  final String scheme;
  final String firm;
  final int unitsPerCase;

  const TallyStockItemRow({
    required this.name,
    required this.closingQty,
    this.unit = 'Pcs',
    this.company = '',
    this.category = '',
    this.subcategory = '',
    this.scheme = '',
    this.firm = '',
    this.unitsPerCase = 24,
  });
}

/// Result summary for Tally Stock Summary import
class TallyStockImportResult {
  final List<TallyStockItemRow> items;
  final List<String> warnings;
  final bool success;
  final String message;

  const TallyStockImportResult({
    required this.items,
    this.warnings = const [],
    required this.success,
    required this.message,
  });
}

class TallySalesSendResult {
  final int created;
  final int altered;
  final int ignored;
  final int errors;
  final List<String> lineErrors;

  const TallySalesSendResult({
    required this.created,
    required this.altered,
    required this.ignored,
    required this.errors,
    required this.lineErrors,
  });
}

/// Service implementing standard Tally XML (Tally Prime / ERP 9) and Tally Prime Excel
/// specifications for seamless two-way integration.
class TallyIntegrationService {
  static const _uuid = Uuid();

  /// Escape XML special characters
  static String xmlEscape(String text) {
    return text
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }

  /// Format Date for Tally XML: YYYYMMDD
  static String formatTallyDate(DateTime date) {
    return DateFormat('yyyyMMdd').format(date);
  }

  /// Format Display Date for Tally: DD-MMM-YYYY
  static String formatDisplayDate(DateTime date) {
    return DateFormat('dd-MMM-yyyy').format(date);
  }

  // ===========================================================================
  // 1. EXPORT: Collections -> Tally XML (Receipt Vouchers)
  // ===========================================================================
  /// Generates Tally XML containing Receipt vouchers for field collections.
  /// Tally Structure:
  /// - Envelope / Header (Import Data)
  /// - Voucher Type: Receipt
  /// - Party Ledger (Sundry Debtors) -> Credit (Positive in Tally tag, deemed positive: No)
  /// - Cash / Bank Ledger -> Debit (Negative in Tally tag, deemed positive: Yes)
  /// - Bill Allocations against reference bill number
  static String generateReceiptsXml({
    required List<CollectionModel> collections,
    required String companyName,
    DateTime? fromDate,
    DateTime? toDate,
  }) {
    if (collections.any(
      (c) =>
          c.isAccountingReceipt ||
          c.hasInterFirmJournals ||
          c.isConsolidatedCash,
    )) {
      if (!['Purva Enterprises', 'Manas Sales'].contains(companyName)) {
        throw ArgumentError(
          'Export each company separately for inter-firm accounting.',
        );
      }
      final vouchers = collections
          .where(
            (c) =>
                c.isAccountingReceipt ||
                c.hasInterFirmJournals ||
                c.isConsolidatedCash,
          )
          .expand(
            (c) => ReceiptAccountingService.vouchers(
              c,
              partyName: _englishLedgerName,
            ),
          )
          .where(
            (v) =>
                v.firm == companyName &&
                _voucherInDates(v.date, fromDate, toDate),
          )
          .toList();
      final legacy = collections
          .where(
            (c) =>
                !c.isAccountingReceipt &&
                !c.hasInterFirmJournals &&
                !c.isConsolidatedCash &&
                _voucherInDates(c.collectedAt, fromDate, toDate),
          )
          .toList();
      final messages = legacy.isEmpty
          ? ''
          : xml.XmlDocument.parse(
                  generateReceiptsXml(
                    collections: legacy,
                    companyName: companyName,
                  ),
                )
                .findAllElements('TALLYMESSAGE')
                .map((e) => e.toXmlString())
                .join();
      return generateAccountingVouchersXml(
        vouchers: vouchers,
        companyName: companyName,
        additionalMessages: messages,
      );
    }
    final buffer = StringBuffer();
    buffer.writeln('<?xml version="1.0" encoding="utf-8"?>');
    buffer.writeln('<ENVELOPE>');
    buffer.writeln('  <HEADER>');
    buffer.writeln('    <TALLYREQUEST>Import Data</TALLYREQUEST>');
    buffer.writeln('  </HEADER>');
    buffer.writeln('  <BODY>');
    buffer.writeln('    <DATA>');

    final singleFirm =
        companyName == 'Purva Enterprises' || companyName == 'Manas Sales';
    for (final col in collections) {
      if (col.isBounced || col.collectedAmount <= 0) continue;
      if (singleFirm &&
          col.businessName.trim().isNotEmpty &&
          col.businessName != companyName) {
        continue;
      }
      if (!_voucherInDates(col.collectedAt, fromDate, toDate)) continue;
      final tallyDate = formatTallyDate(col.collectedAt);
      final voucherNo = xmlEscape(
        col.id.length > 16 ? col.id.substring(0, 16) : col.id,
      );
      final partyName = xmlEscape(
        '${_englishLedgerName(col.shopName)}${col.billingType == BillingType.withoutGst ? ' [Without GST]' : ''}',
      );
      final amount = col.collectedAmount;
      final amountStr = amount.toStringAsFixed(2);

      // Determine Bank / Cash ledger name
      String debitLedger;
      if (col.paymentMode == PaymentMode.cash) {
        debitLedger = 'Cash';
      } else if (col.bankName != null && col.bankName!.trim().isNotEmpty) {
        debitLedger = col.bankName!.trim();
      } else {
        debitLedger = col.businessName == 'Purva Enterprises'
            ? 'Union Bank'
            : 'CC Bank';
      }
      final cleanDebitLedger = xmlEscape(debitLedger);

      // Narration
      final narrationParts = <String>[
        'Collected by ${col.salesmanName}',
        'Mode: ${col.paymentMode.displayName}',
        'Bill: ${col.billNumber}',
      ];
      if (col.referenceNumber != null && col.referenceNumber!.isNotEmpty) {
        narrationParts.add('Ref: ${col.referenceNumber}');
      }
      if (col.chequeNumber != null && col.chequeNumber!.isNotEmpty) {
        narrationParts.add('Chq: ${col.chequeNumber}');
      }
      if (col.remarks != null && col.remarks!.isNotEmpty) {
        narrationParts.add('Remarks: ${col.remarks}');
      }
      final narration = xmlEscape(narrationParts.join(' | '));

      buffer.writeln('      <TALLYMESSAGE xmlns:UDF="TallyUDF">');
      buffer.writeln(
        '        <VOUCHER VCHTYPE="Receipt" ACTION="Create" OBJVIEW="Accounting Voucher View">',
      );
      buffer.writeln('          <DATE>$tallyDate</DATE>');
      buffer.writeln('          <EFFECTIVEDATE>$tallyDate</EFFECTIVEDATE>');
      buffer.writeln('          <VOUCHERTYPENAME>Receipt</VOUCHERTYPENAME>');
      buffer.writeln('          <VOUCHERNUMBER>$voucherNo</VOUCHERNUMBER>');
      buffer.writeln('          <PARTYLEDGERNAME>$partyName</PARTYLEDGERNAME>');
      buffer.writeln(
        '          <PERSISTEDVIEW>Accounting Voucher View</PERSISTEDVIEW>',
      );
      buffer.writeln('          <NARRATION>$narration</NARRATION>');

      // 1. Party Ledger Entry (CREDIT - Sundry Debtors)
      buffer.writeln('          <ALLLEDGERENTRIES.LIST>');
      buffer.writeln('            <LEDGERNAME>$partyName</LEDGERNAME>');
      buffer.writeln('            <ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE>');
      buffer.writeln('            <AMOUNT>$amountStr</AMOUNT>');
      for (final entry in col.billEntries) {
        final billNo = xmlEscape(entry.billNumber.trim());
        if (billNo.isEmpty) continue;
        buffer.writeln('            <BILLALLOCATIONS.LIST>');
        buffer.writeln('              <NAME>$billNo</NAME>');
        buffer.writeln('              <BILLTYPE>Agst Ref</BILLTYPE>');
        buffer.writeln(
          '              <AMOUNT>${entry.collectedAmount.toStringAsFixed(2)}</AMOUNT>',
        );
        buffer.writeln('            </BILLALLOCATIONS.LIST>');
      }
      buffer.writeln('          </ALLLEDGERENTRIES.LIST>');

      // 2. Bank / Cash Ledger Entry (DEBIT - Cash / Bank)
      buffer.writeln('          <ALLLEDGERENTRIES.LIST>');
      buffer.writeln('            <LEDGERNAME>$cleanDebitLedger</LEDGERNAME>');
      buffer.writeln('            <ISDEEMEDPOSITIVE>Yes</ISDEEMEDPOSITIVE>');
      buffer.writeln('            <AMOUNT>-$amountStr</AMOUNT>');
      buffer.writeln('          </ALLLEDGERENTRIES.LIST>');

      buffer.writeln('        </VOUCHER>');
      buffer.writeln('      </TALLYMESSAGE>');
    }

    buffer.writeln('    </DATA>');
    buffer.writeln('  </BODY>');
    buffer.writeln('</ENVELOPE>');
    return buffer.toString();
  }

  /// Download Collections as Tally XML
  static Future<void> exportCollectionsToTallyXml({
    required List<CollectionModel> collections,
    required String companyName,
    DateTime? fromDate,
    DateTime? toDate,
  }) async {
    final xmlContent = generateReceiptsXml(
      collections: collections,
      companyName: companyName,
      fromDate: fromDate,
      toDate: toDate,
    );
    final bytes = utf8.encode(xmlContent);
    final timestamp = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
    final cleanCompany = companyName.replaceAll(RegExp(r'\s+'), '_');
    final fileName = 'Receipts_${cleanCompany}_$timestamp.xml';

    await downloadFile(
      bytes: bytes,
      fileName: fileName,
      mimeType: 'application/xml',
    );
  }

  // ===========================================================================
  // 2. EXPORT: Booked Orders -> Tally XML (Sales Order Vouchers)
  // ===========================================================================
  static bool _voucherInDates(DateTime d, DateTime? from, DateTime? to) {
    int key(DateTime v) => v.year * 10000 + v.month * 100 + v.day;
    return (from == null || key(d) >= key(from)) &&
        (to == null || key(d) <= key(to));
  }

  static List<ReceiptAccountingVoucher> accountingVouchersForReceipt(
    CollectionModel receipt,
  ) =>
      ReceiptAccountingService.vouchers(receipt, partyName: _englishLedgerName);

  static String generateAccountingVouchersXml({
    required List<ReceiptAccountingVoucher> vouchers,
    required String companyName,
    String additionalMessages = '',
  }) {
    if (vouchers.any((v) => v.firm != companyName || !v.isBalanced)) {
      throw ArgumentError(
        'Export balanced vouchers for one company at a time.',
      );
    }
    final b = StringBuffer(
      '<?xml version="1.0" encoding="utf-8"?><ENVELOPE><HEADER><TALLYREQUEST>Import Data</TALLYREQUEST></HEADER><BODY><IMPORTDATA><REQUESTDESC><REPORTNAME>Vouchers</REPORTNAME><STATICVARIABLES><SVCURRENTCOMPANY>${xmlEscape(companyName)}</SVCURRENTCOMPANY></STATICVARIABLES></REQUESTDESC><REQUESTDATA>',
    );
    b.write(additionalMessages);
    for (final v in vouchers) {
      b.write(
        '<TALLYMESSAGE xmlns:UDF="TallyUDF"><VOUCHER VCHTYPE="${v.type}" ACTION="Create" OBJVIEW="Accounting Voucher View">',
      );
      b.write(
        '<DATE>${formatTallyDate(v.date)}</DATE><EFFECTIVEDATE>${formatTallyDate(v.date)}</EFFECTIVEDATE><VOUCHERTYPENAME>${v.type}</VOUCHERTYPENAME><VOUCHERNUMBER>${xmlEscape(v.number)}</VOUCHERNUMBER><PERSISTEDVIEW>Accounting Voucher View</PERSISTEDVIEW><NARRATION>${xmlEscape(v.narration)}</NARRATION>',
      );
      for (final e in v.entries) {
        final sign = e.isDebit ? '-' : '';
        b.write(
          '<ALLLEDGERENTRIES.LIST><LEDGERNAME>${xmlEscape(e.ledger)}</LEDGERNAME><ISDEEMEDPOSITIVE>${e.isDebit ? 'Yes' : 'No'}</ISDEEMEDPOSITIVE><AMOUNT>$sign${e.amount.toStringAsFixed(2)}</AMOUNT>',
        );
        for (final ref in e.references) {
          b.write(
            '<BILLALLOCATIONS.LIST><NAME>${xmlEscape(ref.name)}</NAME><BILLTYPE>${ref.type}</BILLTYPE><AMOUNT>$sign${ref.amount.toStringAsFixed(2)}</AMOUNT></BILLALLOCATIONS.LIST>',
          );
        }
        b.write('</ALLLEDGERENTRIES.LIST>');
      }
      b.write('</VOUCHER></TALLYMESSAGE>');
    }
    b.write('</REQUESTDATA></IMPORTDATA></BODY></ENVELOPE>');
    return b.toString();
  }

  static Future<void> exportAccountingVouchersToTallyXml({
    required List<ReceiptAccountingVoucher> vouchers,
    required String companyName,
  }) async {
    final content = generateAccountingVouchersXml(
      vouchers: vouchers,
      companyName: companyName,
    );
    await downloadFile(
      bytes: utf8.encode(content),
      fileName:
          'Receipt_Journal_${companyName.replaceAll(' ', '_')}_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.xml',
      mimeType: 'application/xml',
    );
  }

  /// Generates Tally XML containing Sales Order vouchers for field booked store orders.
  static String generateSalesOrdersXml({
    required List<SalesOrderModel> orders,
    required String companyName,
  }) {
    final buffer = StringBuffer();
    buffer.writeln('<?xml version="1.0" encoding="utf-8"?>');
    buffer.writeln('<ENVELOPE>');
    buffer.writeln('  <HEADER>');
    buffer.writeln('    <TALLYREQUEST>Import Data</TALLYREQUEST>');
    buffer.writeln('  </HEADER>');
    buffer.writeln('  <BODY>');
    buffer.writeln('    <DATA>');

    for (final ord in orders) {
      final tallyDate = formatTallyDate(ord.orderDate);
      final voucherNo = xmlEscape(ord.orderNumber);
      final partyName = xmlEscape(_englishLedgerName(ord.shopName));
      final totalStr = ord.totalAmount.toStringAsFixed(2);
      final narration = xmlEscape(
        'Booked by: ${MarathiSearchHelper.toEnglishDisplay(ord.salesmanName)} | Route: ${MarathiSearchHelper.toProperEnglishName(ord.routeName)}${ord.notes != null && ord.notes!.isNotEmpty ? " | Notes: ${MarathiSearchHelper.toEnglishDisplay(ord.notes!)}" : ""}',
      );

      buffer.writeln('      <TALLYMESSAGE xmlns:UDF="TallyUDF">');
      buffer.writeln(
        '        <VOUCHER VCHTYPE="Sales Order" ACTION="Create" OBJVIEW="Invoice Voucher View">',
      );
      buffer.writeln('          <DATE>$tallyDate</DATE>');
      buffer.writeln('          <EFFECTIVEDATE>$tallyDate</EFFECTIVEDATE>');
      buffer.writeln(
        '          <VOUCHERTYPENAME>Sales Order</VOUCHERTYPENAME>',
      );
      buffer.writeln('          <VOUCHERNUMBER>$voucherNo</VOUCHERNUMBER>');
      buffer.writeln('          <PARTYLEDGERNAME>$partyName</PARTYLEDGERNAME>');
      buffer.writeln(
        '          <PERSISTEDVIEW>Invoice Voucher View</PERSISTEDVIEW>',
      );
      buffer.writeln('          <NARRATION>$narration</NARRATION>');

      // Party Debit Entry
      buffer.writeln('          <ALLLEDGERENTRIES.LIST>');
      buffer.writeln('            <LEDGERNAME>$partyName</LEDGERNAME>');
      buffer.writeln('            <ISDEEMEDPOSITIVE>Yes</ISDEEMEDPOSITIVE>');
      buffer.writeln('            <AMOUNT>-$totalStr</AMOUNT>');
      buffer.writeln('          </ALLLEDGERENTRIES.LIST>');

      // Inventory entries
      for (final it in ord.items) {
        final itemName = xmlEscape(it.displayName.trim());
        final itemRate = it.rate.toStringAsFixed(2);
        final itemSubtotal = it.subtotal.toStringAsFixed(2);
        final qtyStr = it.cases > 0
            ? '${it.cases} Cs${it.units > 0 ? " ${it.units} Nos" : ""}'
            : '${it.units} Nos';

        final rateUnit = it.cases > 0 ? 'Cs' : xmlEscape(it.unit);
        buffer.writeln('          <ALLINVENTORYENTRIES.LIST>');
        buffer.writeln('            <STOCKITEMNAME>$itemName</STOCKITEMNAME>');
        buffer.writeln('            <ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE>');
        buffer.writeln('            <RATE>$itemRate/$rateUnit</RATE>');
        buffer.writeln('            <AMOUNT>$itemSubtotal</AMOUNT>');
        buffer.writeln('            <ACTUALQTY> $qtyStr</ACTUALQTY>');
        buffer.writeln('            <BILLEDQTY> $qtyStr</BILLEDQTY>');
        buffer.writeln('            <ACCOUNTINGALLOCATIONS.LIST>');
        buffer.writeln('              <LEDGERNAME>Sales Account</LEDGERNAME>');
        buffer.writeln('              <ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE>');
        buffer.writeln('              <AMOUNT>$itemSubtotal</AMOUNT>');
        buffer.writeln('            </ACCOUNTINGALLOCATIONS.LIST>');
        buffer.writeln('          </ALLINVENTORYENTRIES.LIST>');
      }

      buffer.writeln('        </VOUCHER>');
      buffer.writeln('      </TALLYMESSAGE>');
    }

    buffer.writeln('    </DATA>');
    buffer.writeln('  </BODY>');
    buffer.writeln('</ENVELOPE>');
    return buffer.toString();
  }

  /// Download Booked Orders as Tally XML
  static Future<void> exportSalesOrdersToTallyXml({
    required List<SalesOrderModel> orders,
    required String companyName,
  }) async {
    final xmlContent = generateSalesOrdersXml(
      orders: orders,
      companyName: companyName,
    );
    final bytes = utf8.encode(xmlContent);
    final timestamp = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
    final cleanCompany = companyName.replaceAll(RegExp(r'\s+'), '_');
    final fileName = 'SalesOrders_${cleanCompany}_$timestamp.xml';

    await downloadFile(
      bytes: bytes,
      fileName: fileName,
      mimeType: 'application/xml',
    );
  }

  // ===========================================================================
  // 3. EXPORT: Outlets / Shops -> Tally XML (Ledger Masters)
  // ===========================================================================
  /// Generates Tally XML for Outlets under 'Sundry Debtors' group with route & contact details.
  static String generateOutletsLedgerXml({required List<ShopModel> shops}) {
    final buffer = StringBuffer();
    buffer.writeln('<?xml version="1.0" encoding="utf-8"?>');
    buffer.writeln('<ENVELOPE>');
    buffer.writeln('  <HEADER>');
    buffer.writeln('    <TALLYREQUEST>Import Data</TALLYREQUEST>');
    buffer.writeln('  </HEADER>');
    buffer.writeln('  <BODY>');
    buffer.writeln('    <DATA>');

    for (final s in shops) {
      final name = xmlEscape(_englishLedgerName(s.name));
      final phone = xmlEscape(s.mobileNumber.trim());
      final addrEn = MarathiSearchHelper.toEnglishDisplay(s.address.trim());
      final routeEn = MarathiSearchHelper.toProperEnglishName(
        s.routeName.trim(),
      );
      final address = xmlEscape(
        '$addrEn${routeEn.isNotEmpty ? " [Route: $routeEn]" : ""}',
      );

      buffer.writeln('      <TALLYMESSAGE xmlns:UDF="TallyUDF">');
      buffer.writeln('        <LEDGER NAME="$name" ACTION="Create">');
      buffer.writeln('          <NAME>$name</NAME>');
      buffer.writeln('          <PARENT>Sundry Debtors</PARENT>');
      buffer.writeln('          <ISBILLWISEON>Yes</ISBILLWISEON>');
      buffer.writeln('          <AFFECTSSTOCK>No</AFFECTSSTOCK>');
      buffer.writeln('          <COUNTRYNAME>India</COUNTRYNAME>');
      buffer.writeln('          <STATENAME>Maharashtra</STATENAME>');
      if (phone.isNotEmpty) {
        buffer.writeln('          <LEDGERPHONE>$phone</LEDGERPHONE>');
      }
      if (address.isNotEmpty) {
        buffer.writeln('          <ADDRESS.LIST>');
        buffer.writeln('            <ADDRESS>$address</ADDRESS>');
        buffer.writeln('          </ADDRESS.LIST>');
      }
      buffer.writeln('        </LEDGER>');
      buffer.writeln('      </TALLYMESSAGE>');
    }

    buffer.writeln('    </DATA>');
    buffer.writeln('  </BODY>');
    buffer.writeln('</ENVELOPE>');
    return buffer.toString();
  }

  /// Download Outlets as Tally XML
  static Future<void> exportOutletsToTallyXml({
    required List<ShopModel> shops,
  }) async {
    final xmlContent = generateOutletsLedgerXml(shops: shops);
    final bytes = utf8.encode(xmlContent);
    final timestamp = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
    final fileName = 'Ledgers_SundryDebtors_$timestamp.xml';

    await downloadFile(
      bytes: bytes,
      fileName: fileName,
      mimeType: 'application/xml',
    );
  }

  // ===========================================================================
  // 4. EXPORT: Sales / Purchase / Receipt Vouchers -> Tally Excel Template
  // ===========================================================================
  // Matches Tally Prime's official "Accounting Voucher" Excel import
  // template (AccountingVouchers.xlsx): 14 fixed columns on a single
  // worksheet named "Accounting Voucher". Header texts are replicated
  // verbatim (including the trailing space in "Change Mode ") so Tally's
  // importer accepts the file as-is. Ledger/party names are always
  // exported in English (explicit English override, else transliteration)
  // because Tally ledger names are stored in English.
  static const List<String> _accountingVoucherHeaders = [
    'Voucher Date',
    'Voucher Type Name',
    'Voucher Number',
    'Buyer/Supplier - Address',
    'Buyer/Supplier - Pincode',
    'Ledger Name',
    'Ledger Amount',
    'Ledger Amount Dr/Cr',
    'Item Name',
    'Billed Quantity',
    'Item Rate',
    'Item Rate per',
    'Item Amount',
    'Change Mode ',
  ];

  /// Columns marked bold (mandatory) in Tally's sample template.
  static const Set<int> _accountingVoucherMandatoryCols = {0, 1, 5, 6};

  static bool _hasDevanagari(String text) =>
      RegExp(r'[\u0900-\u097F]').hasMatch(text);

  /// English-only party/ledger name for Tally exports: official English
  /// override when known, else phonetic transliteration. Never emits
  /// Marathi (Devanagari) text.
  static String _englishLedgerName(String name) {
    final trimmed = name.trim();
    final proper = MarathiSearchHelper.toProperEnglishName(trimmed);
    if (!_hasDevanagari(proper)) return proper;
    return MarathiSearchHelper.toEnglishDisplay(trimmed);
  }

  /// Builds a Tally "Accounting Voucher" template workbook (single sheet,
  /// 14 columns) containing the given Sales bills, Purchase bills and
  /// field Receipt collections. Row structure mirrors the XML voucher
  /// generators: party-ledger row first, then one row per inventory line
  /// (accounting allocation + item details), then CGST/SGST and round-off
  /// rows. Dates use dd-MMM-yyyy; header fields repeat on every row.
  static List<int> buildAccountingVoucherExcelBytes({
    List<SalesBillModel> salesBills = const [],
    List<PurchaseBillModel> purchaseBills = const [],
    List<CollectionModel> collections = const [],
    String? receiptCompanyName,
    DateTime? receiptFromDate,
    DateTime? receiptToDate,
    Map<String, String> partyNameOverridesByBillId = const {},
  }) {
    final excel = xl.Excel.createExcel();
    final sheet = excel['Accounting Voucher'];
    excel.setDefaultSheet('Accounting Voucher');

    final mandatoryStyle = xl.CellStyle(bold: true);
    for (var col = 0; col < _accountingVoucherHeaders.length; col++) {
      final cell = sheet.cell(
        xl.CellIndex.indexByColumnRow(columnIndex: col, rowIndex: 0),
      );
      cell.value = xl.TextCellValue(_accountingVoucherHeaders[col]);
      if (_accountingVoucherMandatoryCols.contains(col)) {
        cell.cellStyle = mandatoryStyle;
      }
    }

    double round2(double v) => double.parse(v.toStringAsFixed(2));

    var rowIndex = 1;
    void writeRow({
      required DateTime date,
      required String voucherType,
      required String voucherNumber,
      String address = '',
      String pincode = '',
      required String ledgerName,
      required double amount,
      required String drCr,
      String itemName = '',
      String billedQty = '',
      double? itemRate,
      String itemRatePer = '',
      double? itemAmount,
    }) {
      final values = <Object?>[
        formatDisplayDate(date),
        voucherType,
        voucherNumber,
        address,
        pincode,
        ledgerName,
        round2(amount),
        drCr,
        itemName,
        billedQty,
        itemRate == null ? null : double.parse(itemRate.toStringAsFixed(4)),
        itemRatePer,
        itemAmount == null ? null : round2(itemAmount),
        'Create',
      ];
      for (var col = 0; col < values.length; col++) {
        final value = values[col];
        if (value == null) continue;
        final cell = sheet.cell(
          xl.CellIndex.indexByColumnRow(columnIndex: col, rowIndex: rowIndex),
        );
        cell.value = value is num
            ? xl.DoubleCellValue(value.toDouble())
            : xl.TextCellValue(value.toString());
      }
      rowIndex++;
    }

    void writeGstRows({
      required DateTime date,
      required String voucherType,
      required String voucherNumber,
      required double totalGst,
      required bool isSales,
    }) {
      final double roundedGst = round2(totalGst);
      if (roundedGst <= 0) return;
      final double cgst = round2(roundedGst / 2.0);
      final double sgst = round2(roundedGst - cgst);
      final drCr = isSales ? 'Cr' : 'Dr';
      if (cgst.abs() > 0.005) {
        writeRow(
          date: date,
          voucherType: voucherType,
          voucherNumber: voucherNumber,
          ledgerName: 'CGST',
          amount: cgst.abs(),
          drCr: drCr,
        );
      }
      if (sgst.abs() > 0.005) {
        writeRow(
          date: date,
          voucherType: voucherType,
          voucherNumber: voucherNumber,
          ledgerName: 'SGST',
          amount: sgst.abs(),
          drCr: drCr,
        );
      }
    }

    void writeRoundOffRow({
      required DateTime date,
      required String voucherType,
      required String voucherNumber,
      required double roundOff,
      required bool isSales,
    }) {
      if (roundOff.abs() <= 0.005) return;
      // Sales: positive round-off is the balancing credit. Purchase: debit.
      final drCr = isSales
          ? (roundOff > 0 ? 'Cr' : 'Dr')
          : (roundOff > 0 ? 'Dr' : 'Cr');
      writeRow(
        date: date,
        voucherType: voucherType,
        voucherNumber: voucherNumber,
        ledgerName: 'ROUNDING OFF',
        amount: roundOff.abs(),
        drCr: drCr,
      );
    }

    void writeItemRows({
      required DateTime date,
      required String voucherType,
      required String voucherNumber,
      required List<ErpBillLineItem> items,
      required bool isSales,
    }) {
      for (final item in items) {
        // Single SALES/PURCHASE ledger in Tally; tax via CGST/SGST rows.
        final ledger = isSales ? 'SALES' : 'PURCHASE';
        final itemName = item.tallyBillDisplayName;
        // Keep Qty x Rate == Item Amount even when a line discount exists
        // (the template has no discount column).
        final effectiveRate = (item.discountPercent > 0 && item.totalUnits > 0)
            ? item.taxableAmount / item.totalUnits
            : item.rate;
        writeRow(
          date: date,
          voucherType: voucherType,
          voucherNumber: voucherNumber,
          ledgerName: ledger,
          amount: item.taxableAmount,
          drCr: isSales ? 'Cr' : 'Dr',
          itemName: itemName,
          billedQty: '${item.totalUnits} ${item.unit}',
          itemRate: effectiveRate,
          itemRatePer: item.unit,
          itemAmount: item.taxableAmount,
        );
      }
    }

    for (final bill in salesBills) {
      final st = bill.status.trim().toLowerCase();
      if (st == 'cancelled' || st == 'reserved') continue;
      final rawPartyOverride =
          partyNameOverridesByBillId[bill.id]?.trim() ?? '';
      final resolvedPartyLedger = rawPartyOverride.isNotEmpty
          ? rawPartyOverride
          : _englishLedgerName(bill.shopName);
      writeRow(
        date: bill.billDate,
        voucherType: 'Sales',
        voucherNumber: bill.billNumber,
        address: MarathiSearchHelper.toEnglishDisplay(bill.shopAddress.trim()),
        ledgerName: resolvedPartyLedger,
        amount: bill.grandTotal.abs(),
        drCr: 'Dr',
      );
      writeItemRows(
        date: bill.billDate,
        voucherType: 'Sales',
        voucherNumber: bill.billNumber,
        items: bill.items,
        isSales: true,
      );
      writeGstRows(
        date: bill.billDate,
        voucherType: 'Sales',
        voucherNumber: bill.billNumber,
        totalGst: bill.totalGst,
        isSales: true,
      );
      writeRoundOffRow(
        date: bill.billDate,
        voucherType: 'Sales',
        voucherNumber: bill.billNumber,
        roundOff: bill.roundOff,
        isSales: true,
      );
    }

    for (final bill in purchaseBills) {
      writeRow(
        date: bill.purchaseDate,
        voucherType: 'Purchase',
        voucherNumber: bill.billNumber,
        ledgerName: _englishLedgerName(bill.supplierName),
        amount: bill.grandTotal.abs(),
        drCr: 'Cr',
      );
      writeItemRows(
        date: bill.purchaseDate,
        voucherType: 'Purchase',
        voucherNumber: bill.billNumber,
        items: bill.items,
        isSales: false,
      );
      writeGstRows(
        date: bill.purchaseDate,
        voucherType: 'Purchase',
        voucherNumber: bill.billNumber,
        totalGst: bill.totalGst,
        isSales: false,
      );
      if (bill.additionalDiscount > 0) {
        writeRow(date: bill.purchaseDate, voucherType: 'Purchase',
          voucherNumber: bill.billNumber, ledgerName: 'Discount Received',
          amount: bill.additionalDiscount, drCr: 'Cr');
      }
      writeRoundOffRow(
        date: bill.purchaseDate,
        voucherType: 'Purchase',
        voucherNumber: bill.billNumber,
        roundOff: bill.roundOff,
        isSales: false,
      );
    }

    for (final c in collections) {
      if (c.isAccountingReceipt ||
          c.hasInterFirmJournals ||
          (c.isConsolidatedCash &&
              c.billAllocations.map((a) => a.businessName).toSet().length >
                  1)) {
        throw ArgumentError(
          'Use Tally XML for Receipt / On Account and Journal vouchers. The Excel template cannot preserve their bill-wise references.',
        );
      }
      if (c.isBounced) continue;
      String debitLedger;
      if (c.paymentMode == PaymentMode.cash) {
        debitLedger = 'Cash';
      } else if (c.bankName != null && c.bankName!.trim().isNotEmpty) {
        debitLedger = c.bankName!.trim();
      } else {
        debitLedger = c.businessName == 'Purva Enterprises'
            ? 'Union Bank'
            : 'CC Bank';
      }
      final voucherNo = c.id.length > 12 ? c.id.substring(0, 12) : c.id;
      writeRow(
        date: c.collectedAt,
        voucherType: 'Receipt',
        voucherNumber: voucherNo,
        ledgerName: debitLedger,
        amount: c.collectedAmount.abs(),
        drCr: 'Dr',
      );
      writeRow(
        date: c.collectedAt,
        voucherType: 'Receipt',
        voucherNumber: voucherNo,
        ledgerName:
            '${_englishLedgerName(c.shopName)}${c.billingType == BillingType.withoutGst ? ' [Without GST]' : ''}',
        amount: c.collectedAmount.abs(),
        drCr: 'Cr',
      );
    }

    return excel.save() ?? <int>[];
  }

  /// Downloads Receipt vouchers in Tally's Accounting Voucher Excel template.
  static Future<void> exportCollectionsToTallyExcel({
    required List<CollectionModel> collections,
    required String companyName,
    DateTime? fromDate,
    DateTime? toDate,
  }) async {
    final bytes = buildAccountingVoucherExcelBytes(
      collections: collections,
      receiptCompanyName: companyName,
      receiptFromDate: fromDate,
      receiptToDate: toDate,
    );
    final timestamp = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
    final cleanCompany = companyName.replaceAll(RegExp(r'\s+'), '_');
    await downloadFile(
      bytes: bytes,
      fileName: 'Accounting_Receipts_${cleanCompany}_$timestamp.xlsx',
      mimeType:
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    );
  }

  /// Downloads Sales bills in Tally's Accounting Voucher Excel template,
  /// ready to import via Gateway -> Import Data in Tally Prime.
  static Future<void> exportSalesBillsToTallyExcel({
    required List<SalesBillModel> bills,
    required String companyName,
    Map<String, String> partyNameOverridesByBillId = const {},
  }) async {
    final bytes = buildAccountingVoucherExcelBytes(
      salesBills: bills,
      partyNameOverridesByBillId: partyNameOverridesByBillId,
    );
    final timestamp = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
    final cleanCompany = companyName.replaceAll(RegExp(r'\s+'), '_');
    await downloadFile(
      bytes: bytes,
      fileName: 'Accounting_Sales_${cleanCompany}_$timestamp.xlsx',
      mimeType:
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    );
  }

  /// Downloads Purchase bills in Tally's Accounting Voucher Excel template,
  /// ready to import via Gateway -> Import Data in Tally Prime.
  static Future<void> exportPurchaseBillsToTallyExcel({
    required List<PurchaseBillModel> bills,
    required String companyName,
  }) async {
    final bytes = buildAccountingVoucherExcelBytes(purchaseBills: bills);
    final timestamp = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
    final cleanCompany = companyName.replaceAll(RegExp(r'\s+'), '_');
    await downloadFile(
      bytes: bytes,
      fileName: 'Accounting_Purchase_${cleanCompany}_$timestamp.xlsx',
      mimeType:
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    );
  }

  // ===========================================================================
  // 4B. EXPORT: Sales (F8) & Purchase (F9) Vouchers -> Tally Prime XML & Excel
  // ===========================================================================

  /// Returns canonical Tally GST ledger name matching Purchase-with-2026 slabs.
  static String ledgerNameForGst({
    required double gstPercent,
    required bool isSales,
  }) {
    final g = gstPercent.round();
    if (g <= 0) return isSales ? 'Sales GST Nil' : 'Purchase GST Nill';
    return isSales ? 'Sales GST $g%' : 'Purchases GST $g %';
  }

  static void _writeInventoryVoucherXml({
    required StringBuffer buffer,
    required bool isSales,
    required String billNumber,
    required DateTime billDate,
    required String partyName,
    required String firmName,
    required List<ErpBillLineItem> items,
    required double subtotal,
    required double totalGst,
    required double roundOff,
    required double grandTotal,
    required String narration,
    double additionalDiscount = 0,
    String? voucherGuid,
    Map<String, String> stockNameOverrides = const {},
  }) {
    final vchType = isSales ? 'Sales' : 'Purchase';
    final tallyDate = formatTallyDate(billDate);
    final escapedVchNo = xmlEscape(billNumber.trim());
    final escapedParty = xmlEscape(partyName.trim());
    final escapedNarration = xmlEscape(narration.trim());

    // Tally sign convention:
    // Sales   -> Party Debit (-), Sales Ledger Credit (+), GST Credit (+), Inventory OUT (No, +taxable)
    // Purchase -> Party Credit (+), Purchase Ledger Debit (-), GST Debit (-), Inventory IN (Yes, -taxable)
    // Use exact integer paise for every 2-decimal XML <AMOUNT> so multi-line
    // discount rounding never causes a ±0.01..0.05 Debit/Credit mismatch in Tally.
    final int partyPaise = (grandTotal * 100).round();
    final int gstPaise = (totalGst * 100).round();
    final int cgstPaise = gstPaise > 0 ? (gstPaise ~/ 2) : 0;
    final int sgstPaise = gstPaise > 0 ? (gstPaise - cgstPaise) : 0;
    final List<({ErpBillLineItem item, int paise})> itemAmounts = [
      for (final item in items)
        (item: item, paise: (item.taxableAmount * 100).round()),
    ];
    final int itemsPaiseTotal = itemAmounts.fold<int>(
      0,
      (sum, entry) => sum + entry.paise,
    );
    final discountPaise = isSales ? 0 : (additionalDiscount * 100).round();
    final int effectiveRoundOffPaise =
        partyPaise - (itemsPaiseTotal + cgstPaise + sgstPaise - discountPaise);

    String paiseStr(int signedPaise) => (signedPaise / 100.0).toStringAsFixed(2);
    String signedAcctPaise(int p) => paiseStr(isSales ? p : -p);

    final partyDeemedPos = isSales ? 'Yes' : 'No';
    final acctDeemedPos = isSales ? 'No' : 'Yes';
    final partyAmount = paiseStr(isSales ? -partyPaise : partyPaise);

    buffer.writeln('      <TALLYMESSAGE xmlns:UDF="TallyUDF">');
    buffer.writeln(
      '        <VOUCHER VCHTYPE="$vchType" ACTION="Create" OBJVIEW="Invoice Voucher View">',
    );
    buffer.writeln('          <DATE>$tallyDate</DATE>');
    if (voucherGuid != null) {
      buffer.writeln('          <GUID>${xmlEscape(voucherGuid)}</GUID>');
    }
    buffer.writeln('          <EFFECTIVEDATE>$tallyDate</EFFECTIVEDATE>');
    buffer.writeln('          <VOUCHERTYPENAME>$vchType</VOUCHERTYPENAME>');
    buffer.writeln('          <VOUCHERNUMBER>$escapedVchNo</VOUCHERNUMBER>');
    buffer.writeln('          <REFERENCE>$escapedVchNo</REFERENCE>');
    buffer.writeln('          <PARTYNAME>$escapedParty</PARTYNAME>');
    buffer.writeln(
      '          <PARTYLEDGERNAME>$escapedParty</PARTYLEDGERNAME>',
    );
    buffer.writeln(
      '          <PERSISTEDVIEW>Invoice Voucher View</PERSISTEDVIEW>',
    );
    buffer.writeln('          <ISINVOICE>Yes</ISINVOICE>');
    buffer.writeln('          <NARRATION>$escapedNarration</NARRATION>');

    // 1. Party Ledger (Sundry Debtors / Creditors) with Bill Allocation
    buffer.writeln('          <LEDGERENTRIES.LIST>');
    buffer.writeln('            <LEDGERNAME>$escapedParty</LEDGERNAME>');
    buffer.writeln(
      '            <ISDEEMEDPOSITIVE>$partyDeemedPos</ISDEEMEDPOSITIVE>',
    );
    buffer.writeln('            <ISPARTYLEDGER>Yes</ISPARTYLEDGER>');
    buffer.writeln('            <AMOUNT>$partyAmount</AMOUNT>');
    if (escapedVchNo.isNotEmpty) {
      buffer.writeln('            <BILLALLOCATIONS.LIST>');
      buffer.writeln('              <NAME>$escapedVchNo</NAME>');
      buffer.writeln('              <BILLTYPE>New Ref</BILLTYPE>');
      buffer.writeln('              <AMOUNT>$partyAmount</AMOUNT>');
      buffer.writeln('            </BILLALLOCATIONS.LIST>');
    }
    buffer.writeln('          </LEDGERENTRIES.LIST>');

    // 2. GST Duty Ledgers (CGST + SGST) with exact odd-paise split
    if (cgstPaise.abs() > 0) {
      const cgstName = 'CGST';
      buffer.writeln('          <LEDGERENTRIES.LIST>');
      buffer.writeln('            <LEDGERNAME>$cgstName</LEDGERNAME>');
      buffer.writeln(
        '            <ISDEEMEDPOSITIVE>$acctDeemedPos</ISDEEMEDPOSITIVE>',
      );
      buffer.writeln(
        '            <AMOUNT>${signedAcctPaise(cgstPaise)}</AMOUNT>',
      );
      buffer.writeln('          </LEDGERENTRIES.LIST>');
    }
    if (sgstPaise.abs() > 0) {
      const sgstName = 'SGST';
      buffer.writeln('          <LEDGERENTRIES.LIST>');
      buffer.writeln('            <LEDGERNAME>$sgstName</LEDGERNAME>');
      buffer.writeln(
        '            <ISDEEMEDPOSITIVE>$acctDeemedPos</ISDEEMEDPOSITIVE>',
      );
      buffer.writeln(
        '            <AMOUNT>${signedAcctPaise(sgstPaise)}</AMOUNT>',
      );
      buffer.writeln('          </LEDGERENTRIES.LIST>');
    }

    if (discountPaise > 0) {
      buffer.writeln("          <LEDGERENTRIES.LIST><LEDGERNAME>Discount Received</LEDGERNAME><ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE><AMOUNT>${paiseStr(discountPaise)}</AMOUNT></LEDGERENTRIES.LIST>");
    }

    // 3. Round Off ledger (absorbs any 2-decimal multi-line rounding residual)
    if (effectiveRoundOffPaise != 0) {
      final signedRoundPaise = isSales
          ? effectiveRoundOffPaise
          : -effectiveRoundOffPaise;
      final roundPos = signedRoundPaise < 0 ? 'Yes' : 'No';
      buffer.writeln('          <LEDGERENTRIES.LIST>');
      buffer.writeln('            <LEDGERNAME>ROUNDING OFF</LEDGERNAME>');
      buffer.writeln(
        '            <ISDEEMEDPOSITIVE>$roundPos</ISDEEMEDPOSITIVE>',
      );
      buffer.writeln(
        '            <AMOUNT>${paiseStr(signedRoundPaise)}</AMOUNT>',
      );
      buffer.writeln('          </LEDGERENTRIES.LIST>');
    }

    // 4. Inventory entries + mapped Sales/Purchase GST accounting allocations
    for (final entry in itemAmounts) {
      final item = entry.item;
      // Company Tally keeps a single SALES/PURCHASE ledger (exact Tally
      // names); tax is posted separately to CGST + SGST ledgers (above),
      // so item amounts must allocate to 'SALES' / 'PURCHASE'.
      final itemLedger = xmlEscape(isSales ? 'SALES' : 'PURCHASE');
      // Free quantities use the same stock master; "(FREE)" is a bill label,
      // not part of the product's name in Tally.
      final stockName = xmlEscape(stockNameOverrides[item.tallyBillDisplayName] ?? item.tallyBillDisplayName);
      final qtyStr = '${item.totalUnits} ${xmlEscape(item.unit)}';
      final taxableStr = signedAcctPaise(entry.paise);

      buffer.writeln('          <ALLINVENTORYENTRIES.LIST>');
      buffer.writeln('            <STOCKITEMNAME>$stockName</STOCKITEMNAME>');
      buffer.writeln(
        '            <ISDEEMEDPOSITIVE>$acctDeemedPos</ISDEEMEDPOSITIVE>',
      );
      buffer.writeln(
        '            <RATE>${RatePrecision.format(item.rate)}/${xmlEscape(item.unit)}</RATE>',
      );
      if (item.discountPercent > 0) {
        buffer.writeln(
          '            <DISCOUNT>${RatePrecision.format(item.discountPercent)}</DISCOUNT>',
        );
      }
      buffer.writeln('            <AMOUNT>$taxableStr</AMOUNT>');
      buffer.writeln('            <ACTUALQTY>$qtyStr</ACTUALQTY>');
      buffer.writeln('            <BILLEDQTY>$qtyStr</BILLEDQTY>');
      buffer.writeln('            <ACCOUNTINGALLOCATIONS.LIST>');
      buffer.writeln('              <LEDGERNAME>$itemLedger</LEDGERNAME>');
      buffer.writeln(
        '              <ISDEEMEDPOSITIVE>$acctDeemedPos</ISDEEMEDPOSITIVE>',
      );
      buffer.writeln('              <AMOUNT>$taxableStr</AMOUNT>');
      buffer.writeln('            </ACCOUNTINGALLOCATIONS.LIST>');
      buffer.writeln('          </ALLINVENTORYENTRIES.LIST>');
    }

    buffer.writeln('        </VOUCHER>');
    buffer.writeln('      </TALLYMESSAGE>');
  }

  /// Generates Tally Prime XML for Sales Tax Invoices (`VCHTYPE="Sales"`).
  static String generateSalesBillsXml({
    required List<SalesBillModel> bills,
    required String companyName,
    Map<String, String> partyNameOverridesByBillId = const {},
    Map<String, String> stockNameOverrides = const {},
    Map<String, String> voucherGuidOverridesByBillId = const {},
  }) {
    final buffer = StringBuffer();
    buffer.writeln('<?xml version="1.0" encoding="utf-8"?>');
    buffer.writeln('<ENVELOPE>');
    buffer.writeln('  <HEADER>');
    buffer.writeln('    <TALLYREQUEST>Import Data</TALLYREQUEST>');
    buffer.writeln('  </HEADER>');
    buffer.writeln('  <BODY>');
    buffer.writeln('    <IMPORTDATA>');
    buffer.writeln('      <REQUESTDESC>');
    buffer.writeln('        <REPORTNAME>Vouchers</REPORTNAME>');
    buffer.writeln('        <STATICVARIABLES>');
    buffer.writeln(
      '          <SVCURRENTCOMPANY>${xmlEscape(companyName.trim())}</SVCURRENTCOMPANY>',
    );
    buffer.writeln('        </STATICVARIABLES>');
    buffer.writeln('      </REQUESTDESC>');
    buffer.writeln('      <REQUESTDATA>');

    for (final bill in bills) {
      final st = bill.status.toLowerCase();
      if (st == 'reserved' || st == 'cancelled') continue;
      final narrationParts = <String>[
        'Firm: ${bill.firm}',
        'Route: ${MarathiSearchHelper.toProperEnglishName(bill.routeName)}',
        if (bill.orderNumber != null && bill.orderNumber!.isNotEmpty)
          'Order: ${bill.orderNumber}',
        if (bill.notes != null && bill.notes!.trim().isNotEmpty)
          MarathiSearchHelper.toEnglishDisplay(bill.notes!.trim()),
      ];
      if (voucherGuidOverridesByBillId.containsKey(bill.id)) {
        narrationParts.add('ERP bill: ${bill.id} | Force-send attempt: ${voucherGuidOverridesByBillId[bill.id]}');
      }
      final rawOverride = partyNameOverridesByBillId[bill.id]?.trim() ?? '';
      final resolvedParty = rawOverride.isNotEmpty
          ? rawOverride
          : _englishLedgerName(bill.shopName);
      _writeInventoryVoucherXml(
        buffer: buffer,
        isSales: true,
        billNumber: bill.billNumber,
        billDate: bill.billDate,
        partyName: resolvedParty,
        firmName: bill.firm,
        items: bill.items,
        subtotal: bill.subtotal,
        totalGst: bill.totalGst,
        roundOff: bill.roundOff,
        grandTotal: bill.grandTotal,
        narration: narrationParts.join(' | '),
        voucherGuid: voucherGuidOverridesByBillId[bill.id] ?? salesVoucherGuid(bill),
        stockNameOverrides: stockNameOverrides,
      );
    }

    buffer.writeln('      </REQUESTDATA>');
    buffer.writeln('    </IMPORTDATA>');
    buffer.writeln('  </BODY>');
    buffer.writeln('</ENVELOPE>');
    return buffer.toString();
  }

  static Future<void> exportSalesBillsToTallyXml({
    required List<SalesBillModel> bills,
    required String companyName,
    Map<String, String> partyNameOverridesByBillId = const {},
    Map<String, String> stockNameOverrides = const {},
  }) async {
    final xmlContent = generateSalesBillsXml(
      bills: bills,
      companyName: companyName,
      partyNameOverridesByBillId: partyNameOverridesByBillId,
      stockNameOverrides: stockNameOverrides,
    );
    final bytes = utf8.encode(xmlContent);
    final timestamp = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
    final cleanCompany = companyName.replaceAll(RegExp(r'\s+'), '_');
    await downloadFile(
      bytes: bytes,
      fileName: 'Accounting_Sales_${cleanCompany}_$timestamp.xml',
      mimeType: 'application/xml',
    );
  }

  static String salesVoucherGuid(SalesBillModel bill) => _uuid.v5(
    '6ba7b811-9dad-11d1-80b4-00c04fd430c8',
    'purva-erp/sales/${bill.firm}/${bill.id}',
  );

  static bool get canConnectToLocalTally => kIsWeb
      ? Uri.base.scheme == 'http' &&
            {'localhost', '127.0.0.1'}.contains(Uri.base.host) &&
            Uri.base.port == 5050
      : {
          TargetPlatform.windows,
          TargetPlatform.linux,
          TargetPlatform.macOS,
        }.contains(defaultTargetPlatform);

  /// Tally often omits a charset header; decode its XML bytes, not HTTP's
  /// Latin-1 default, so Marathi ledger names survive a round trip unchanged.
  static String decodeTallyXmlBytes(List<int> bytes) {
    if (bytes.length >= 2) {
      final little = bytes[0] == 255 && bytes[1] == 254;
      final big = bytes[0] == 254 && bytes[1] == 255;
      final littleWithoutBom = bytes[0] == 60 && bytes[1] == 0;
      final bigWithoutBom = bytes[0] == 0 && bytes[1] == 60;
      if (little || big || littleWithoutBom || bigWithoutBom) {
        if (bytes.length.isOdd) {
          throw const FormatException('Incomplete Tally XML.');
        }
        return String.fromCharCodes([
          for (var i = little || big ? 2 : 0; i + 1 < bytes.length; i += 2)
            little || littleWithoutBom
                ? bytes[i] | (bytes[i + 1] << 8)
                : (bytes[i] << 8) | bytes[i + 1],
        ]);
      }
    }
    return utf8.decode(bytes).replaceFirst(RegExp('^\uFEFF'), '');
  }

  static Future<TallySalesSendResult> sendSalesBillsToLocalTally({
    required List<SalesBillModel> bills,
    required String companyName,
    Map<String, String> partyNameOverridesByBillId = const {},
    bool? isWebOverride,
    bool? isDesktopOverride,
    Uri? appUriOverride,
    http.Client? client,
    String tallyHost = '127.0.0.1',
    int tallyPort = 9000,
  }) async => parseTallyImportResponse(
    await requestLocalTallyXml(
      xmlBody: generateSalesBillsXml(
        bills: bills,
        companyName: companyName,
        partyNameOverridesByBillId: partyNameOverridesByBillId,
      ),
      isWebOverride: isWebOverride,
      isDesktopOverride: isDesktopOverride,
      appUriOverride: appUriOverride,
      client: client,
      tallyHost: tallyHost,
      tallyPort: tallyPort,
    ),
  );

  /// Uses the same local-only transport for read-only matching and imports.
  static Future<String> requestLocalTallyXml({
    required String xmlBody,
    bool exportRequest = false,
    bool? isWebOverride,
    bool? isDesktopOverride,
    Uri? appUriOverride,
    http.Client? client,
    String tallyHost = '127.0.0.1',
    int tallyPort = 9000,
  }) async {
    final useWeb = isWebOverride ?? kIsWeb;
    final isDesktop =
        !useWeb &&
        (isDesktopOverride ??
            (defaultTargetPlatform == TargetPlatform.windows ||
                defaultTargetPlatform == TargetPlatform.linux ||
                defaultTargetPlatform == TargetPlatform.macOS));
    final ownClient = client == null;
    final httpClient = client ?? http.Client();

    try {
      if (isDesktop) {
        final tallyUri = Uri.http('$tallyHost:$tallyPort', '/');
        final http.Response response;
        try {
          response = await httpClient
              .post(
                tallyUri,
                headers: const {
                  'Content-Type': 'text/xml; charset=utf-8',
                  'Accept': 'text/xml',
                },
                body: xmlBody,
              )
              .timeout(const Duration(seconds: 20));
        } on TimeoutException {
          throw StateError(
            'Timed out waiting for TallyPrime at $tallyUri. '
            'Make sure TallyPrime is open on this laptop with XML/ODBC port $tallyPort enabled, or use Export XML (E).',
          );
        } catch (error) {
          throw StateError(
            'Could not reach TallyPrime at $tallyUri ($error). '
            'Check that TallyPrime is open on this laptop with port $tallyPort enabled, or use Export XML (E).',
          );
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw StateError(
            'TallyPrime returned HTTP ${response.statusCode}: ${response.body}',
          );
        }
        return decodeTallyXmlBytes(response.bodyBytes);
      }

      if (!useWeb) {
        throw StateError(
          'Direct Tally send works on the Purva Enterprises Windows Desktop app or via http://localhost:5050 on this laptop. On mobile, use Export XML (E).',
        );
      }

      final appUri = appUriOverride ?? Uri.base;
      if (appUri.scheme != 'http' ||
          !{'localhost', '127.0.0.1'}.contains(appUri.host) ||
          appUri.port != 5050) {
        throw StateError(
          'Open the web app at http://localhost:5050 to send vouchers directly, use the Purva Enterprises Windows Desktop app, or click Export XML (E).',
        );
      }

      final response = await httpClient
          .post(
            appUri.resolve(
              exportRequest ? '/api/tally/export' : '/api/tally/import',
            ),
            headers: const {
              'Content-Type': 'text/xml; charset=utf-8',
              'Accept': 'text/xml',
            },
            body: xmlBody,
          )
          .timeout(const Duration(seconds: 20));

      if (response.statusCode != 200) {
        var detail = 'Local Tally bridge returned HTTP ${response.statusCode}.';
        try {
          final payload = jsonDecode(response.body);
          if (payload is Map && payload['error'] is String) {
            detail = payload['error'] as String;
          }
        } on FormatException {
          // Keep the HTTP status when the local server does not return JSON.
        }
        throw StateError(detail);
      }

      return decodeTallyXmlBytes(response.bodyBytes);
    } finally {
      if (ownClient) {
        httpClient.close();
      }
    }
  }

  /// Parses Tally Prime's Import Data response. When Tally rejects the
  /// request without a CREATED/ALTERED/IGNORED/ERRORS summary (unknown
  /// party ledger, missing stock item, company mismatch, ...), its
  /// LINEERROR/ERROR messages are surfaced in the thrown
  /// [FormatException] so the real reason is visible.
  static TallySalesSendResult parseTallyImportResponse(String body) {
    xml.XmlDocument document;
    try {
      document = xml.XmlDocument.parse(body);
    } catch (_) {
      final trimmed = body.trim();
      final snippet = trimmed.length > 300
          ? trimmed.substring(0, 300)
          : trimmed;
      throw FormatException('Tally returned a non-XML response: $snippet');
    }

    int readCount(String name) {
      final elements = document.findAllElements(name);
      if (elements.isEmpty) return 0;
      final count = int.tryParse(elements.first.innerText.trim());
      if (count == null) {
        throw FormatException('Tally returned an invalid $name count.');
      }
      return count;
    }

    final lineErrors = document
        .findAllElements('LINEERROR')
        .map((element) => element.innerText.trim())
        .where((message) => message.isNotEmpty)
        .toList();

    const resultFields = ['CREATED', 'ALTERED', 'IGNORED', 'ERRORS'];
    final hasSummary = resultFields.any(
      (field) => document.findAllElements(field).isNotEmpty,
    );
    if (!hasSummary) {
      final details = <String>{
        ...lineErrors,
        for (final element in document.findAllElements('ERROR'))
          element.innerText.trim(),
      }.where((message) => message.isNotEmpty).toList();
      if (details.isNotEmpty) {
        throw FormatException(
          'Tally rejected the import: ${details.join(' | ')}',
        );
      }
      final trimmed = body.trim();
      final snippet = trimmed.length > 300
          ? trimmed.substring(0, 300)
          : trimmed;
      throw FormatException(
        'Tally returned no voucher import summary. Response: $snippet',
      );
    }

    return TallySalesSendResult(
      created: readCount('CREATED'),
      altered: readCount('ALTERED'),
      ignored: readCount('IGNORED'),
      errors: readCount('ERRORS'),
      lineErrors: lineErrors,
    );
  }

  static String purchaseVoucherGuid(PurchaseBillModel bill) => _uuid.v5(
    '6ba7b811-9dad-11d1-80b4-00c04fd430c8',
    'purva-erp/purchase/${bill.firm}/${bill.id}',
  );

  /// Generates Tally Prime XML for Purchase Invoices (`VCHTYPE="Purchase"`).
  static String generatePurchaseBillsXml({
    required List<PurchaseBillModel> bills,
    required String companyName,
    Map<String, String> partyNameOverridesByBillId = const {},
    Map<String, String> stockNameOverrides = const {},
  }) {
    final buffer = StringBuffer();
    buffer.writeln('<?xml version="1.0" encoding="utf-8"?>');
    buffer.writeln('<ENVELOPE>');
    buffer.writeln('  <HEADER>');
    buffer.writeln('    <TALLYREQUEST>Import Data</TALLYREQUEST>');
    buffer.writeln('  </HEADER>');
    buffer.writeln('  <BODY>');
    buffer.writeln('    <IMPORTDATA>');
    buffer.writeln('      <REQUESTDESC>');
    buffer.writeln('        <REPORTNAME>Vouchers</REPORTNAME>');
    buffer.writeln('        <STATICVARIABLES>');
    buffer.writeln(
      '          <SVCURRENTCOMPANY>${xmlEscape(companyName.trim())}</SVCURRENTCOMPANY>',
    );
    buffer.writeln('        </STATICVARIABLES>');
    buffer.writeln('      </REQUESTDESC>');
    buffer.writeln('      <REQUESTDATA>');

    for (final bill in bills) {
      final narrationParts = <String>[
        'Firm: ${bill.firm}',
        if (bill.supplierGst.isNotEmpty) 'GSTIN: ${bill.supplierGst}',
        if (bill.notes != null && bill.notes!.trim().isNotEmpty)
          bill.notes!.trim(),
      ];
      final rawOverride = partyNameOverridesByBillId[bill.id]?.trim() ?? '';
      final resolvedParty = rawOverride.isNotEmpty
          ? rawOverride
          : MarathiSearchHelper.toEnglishDisplay(bill.supplierName);
      _writeInventoryVoucherXml(
        buffer: buffer,
        isSales: false,
        billNumber: bill.billNumber,
        billDate: bill.purchaseDate,
        partyName: resolvedParty,
        firmName: bill.firm,
        items: bill.items,
        subtotal: bill.subtotal,
        totalGst: bill.totalGst,
        roundOff: bill.roundOff,
        grandTotal: bill.grandTotal,
        narration: narrationParts.join(' | '),
        additionalDiscount: bill.additionalDiscount,
        voucherGuid: purchaseVoucherGuid(bill),
        stockNameOverrides: stockNameOverrides,
      );
    }

    buffer.writeln('      </REQUESTDATA>');
    buffer.writeln('    </IMPORTDATA>');
    buffer.writeln('  </BODY>');
    buffer.writeln('</ENVELOPE>');
    return buffer.toString();
  }

  static Future<void> exportPurchaseBillsToTallyXml({
    required List<PurchaseBillModel> bills,
    required String companyName,
    Map<String, String> partyNameOverridesByBillId = const {},
    Map<String, String> stockNameOverrides = const {},
  }) async {
    final xmlContent = generatePurchaseBillsXml(
      bills: bills,
      companyName: companyName,
      partyNameOverridesByBillId: partyNameOverridesByBillId,
      stockNameOverrides: stockNameOverrides,
    );
    final bytes = utf8.encode(xmlContent);
    final timestamp = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
    final cleanCompany = companyName.replaceAll(RegExp(r'\s+'), '_');
    await downloadFile(
      bytes: bytes,
      fileName: 'Accounting_Purchase_${cleanCompany}_$timestamp.xml',
      mimeType: 'application/xml',
    );
  }

  /// Builds 12-column Tally-format Excel register bytes matching Purchase-with-2026.xlsx.
  static List<int> buildSalesAndPurchaseRegisterExcelBytes({
    List<SalesBillModel> salesBills = const [],
    List<PurchaseBillModel> purchaseBills = const [],
    String sheetTitle = 'Register',
  }) {
    final excel = xl.Excel.createExcel();
    final safeSheet = sheetTitle.length > 30
        ? sheetTitle.substring(0, 30)
        : sheetTitle;
    final sheet = excel[safeSheet];
    excel.setDefaultSheet(safeSheet);

    final headerStyle = xl.CellStyle(
      bold: true,
      fontColorHex: xl.ExcelColor.fromHexString('#FFFFFF'),
      backgroundColorHex: xl.ExcelColor.fromHexString('#0F172A'),
      horizontalAlign: xl.HorizontalAlign.Center,
      verticalAlign: xl.VerticalAlign.Center,
    );

    const headers = [
      'INVOICE DATE',
      'Voucher No',
      'PARTY A/C NAME',
      'LEDGER',
      'NAME OF ITEM',
      'QUANTITY',
      'RATE',
      'AMOUNT',
      'Discount %',
      'SGST',
      'CGST',
      'Total Amt',
    ];

    for (var col = 0; col < headers.length; col++) {
      final cell = sheet.cell(
        xl.CellIndex.indexByColumnRow(columnIndex: col, rowIndex: 0),
      );
      cell.value = xl.TextCellValue(headers[col]);
      cell.cellStyle = headerStyle;
    }

    var rowIndex = 1;
    void writeLineRow({
      required DateTime date,
      required String voucherNo,
      required String partyName,
      required String ledgerName,
      required ErpBillLineItem item,
    }) {
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIndex),
          )
          .value = xl.TextCellValue(
        formatDisplayDate(date),
      );
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIndex),
          )
          .value = xl.TextCellValue(
        voucherNo,
      );
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: rowIndex),
          )
          .value = xl.TextCellValue(
        partyName,
      );
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: rowIndex),
          )
          .value = xl.TextCellValue(
        ledgerName,
      );
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 4, rowIndex: rowIndex),
          )
          .value = xl.TextCellValue(
        item.displayName,
      );
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 5, rowIndex: rowIndex),
          )
          .value = xl.TextCellValue(
        '${item.totalUnits} ${item.unit}',
      );
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 6, rowIndex: rowIndex),
          )
          .value = xl.DoubleCellValue(
        double.parse(item.rate.toStringAsFixed(2)),
      );
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 7, rowIndex: rowIndex),
          )
          .value = xl.DoubleCellValue(
        double.parse(item.taxableAmount.toStringAsFixed(2)),
      );
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 8, rowIndex: rowIndex),
          )
          .value = xl.DoubleCellValue(
        double.parse(item.discountPercent.toStringAsFixed(2)),
      );
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 9, rowIndex: rowIndex),
          )
          .value = xl.DoubleCellValue(
        double.parse(item.sgstAmount.toStringAsFixed(2)),
      );
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 10, rowIndex: rowIndex),
          )
          .value = xl.DoubleCellValue(
        double.parse(item.cgstAmount.toStringAsFixed(2)),
      );
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 11, rowIndex: rowIndex),
          )
          .value = xl.DoubleCellValue(
        double.parse(item.lineTotal.toStringAsFixed(2)),
      );
      rowIndex++;
    }

    void writeRoundOffRow({
      required DateTime date,
      required String voucherNo,
      required String partyName,
      required double roundOff,
      String label = 'Round Off',
    }) {
      if (roundOff.abs() <= 0.005) return;
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIndex),
          )
          .value = xl.TextCellValue(
        formatDisplayDate(date),
      );
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIndex),
          )
          .value = xl.TextCellValue(
        voucherNo,
      );
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: rowIndex),
          )
          .value = xl.TextCellValue(
        partyName,
      );
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: rowIndex),
          )
          .value = xl.TextCellValue(
        label,
      );
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 4, rowIndex: rowIndex),
          )
          .value = xl.TextCellValue(
        label,
      );
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 11, rowIndex: rowIndex),
          )
          .value = xl.DoubleCellValue(
        double.parse(roundOff.toStringAsFixed(2)),
      );
      rowIndex++;
    }

    for (final bill in salesBills) {
      final st = bill.status.trim().toLowerCase();
      if (st == 'cancelled' || st == 'reserved') continue;
      for (final item in bill.items) {
        writeLineRow(
          date: bill.billDate,
          voucherNo: bill.billNumber,
          partyName: MarathiSearchHelper.toProperEnglishName(bill.shopName),
          ledgerName: ledgerNameForGst(
            gstPercent: item.gstPercent,
            isSales: true,
          ),
          item: item,
        );
      }
      writeRoundOffRow(
        date: bill.billDate,
        voucherNo: bill.billNumber,
        partyName: MarathiSearchHelper.toProperEnglishName(bill.shopName),
        roundOff: bill.roundOff,
      );
    }

    for (final bill in purchaseBills) {
      for (final item in bill.items) {
        writeLineRow(
          date: bill.purchaseDate,
          voucherNo: bill.billNumber,
          partyName: MarathiSearchHelper.toEnglishDisplay(bill.supplierName),
          ledgerName: ledgerNameForGst(
            gstPercent: item.gstPercent,
            isSales: false,
          ),
          item: item,
        );
      }
      writeRoundOffRow(date: bill.purchaseDate, voucherNo: bill.billNumber,
        partyName: MarathiSearchHelper.toEnglishDisplay(bill.supplierName),
        roundOff: -bill.additionalDiscount, label: 'Additional Discount');
      writeRoundOffRow(
        date: bill.purchaseDate,
        voucherNo: bill.billNumber,
        partyName: MarathiSearchHelper.toEnglishDisplay(bill.supplierName),
        roundOff: bill.roundOff,
      );
    }

    return excel.save() ?? <int>[];
  }

  static Future<void> exportSalesAndPurchaseRegisterExcel({
    List<SalesBillModel> salesBills = const [],
    List<PurchaseBillModel> purchaseBills = const [],
    required String fileNamePrefix,
    String sheetTitle = 'Register',
  }) async {
    final bytes = buildSalesAndPurchaseRegisterExcelBytes(
      salesBills: salesBills,
      purchaseBills: purchaseBills,
      sheetTitle: sheetTitle,
    );
    if (bytes.isEmpty) return;
    final timestamp = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
    await downloadFile(
      bytes: bytes,
      fileName: '${fileNamePrefix}_$timestamp.xlsx',
      mimeType:
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    );
  }

  // ===========================================================================
  // 5. IMPORT: Pending Bills from Tally XML
  // ===========================================================================
  /// Parses standard Tally XML (Bills Outstanding or Sales Vouchers) into PendingBillModel list.
  static TallyImportResult parsePendingBillsFromTallyXml({
    required String xmlContent,
    required List<RouteModel> existingRoutes,
    required List<ShopModel> existingShops,
    required String defaultFirm,
    String? fallbackRouteId,
  }) {
    final warnings = <String>[];
    final importedBills = <PendingBillModel>[];
    final newShops = <ShopModel>[];

    // Find default fallback route
    RouteModel defaultRoute = existingRoutes.isNotEmpty
        ? existingRoutes.first
        : RouteModel(id: 'r_general', name: 'General Route');
    if (fallbackRouteId != null && fallbackRouteId.isNotEmpty) {
      final found = existingRoutes
          .where((r) => r.id == fallbackRouteId)
          .firstOrNull;
      if (found != null) defaultRoute = found;
    }

    try {
      final document = xml.XmlDocument.parse(xmlContent);

      // 1. Look for <VOUCHER> tags (Sales Vouchers / Invoices exported from Tally)
      final vouchers = document.findAllElements('VOUCHER');
      if (vouchers.isNotEmpty) {
        for (final v in vouchers) {
          try {
            // Process Sales, Sales Order, or any bill voucher
            final dateStr = v.findElements('DATE').firstOrNull?.innerText ?? '';
            DateTime invoiceDate = DateTime.now();
            if (dateStr.length == 8) {
              final y = int.tryParse(dateStr.substring(0, 4)) ?? 2026;
              final m = int.tryParse(dateStr.substring(4, 6)) ?? 1;
              final d = int.tryParse(dateStr.substring(6, 8)) ?? 1;
              invoiceDate = DateTime(y, m, d);
            }

            final billNo =
                v.findElements('VOUCHERNUMBER').firstOrNull?.innerText ??
                v.findElements('REFERENCE').firstOrNull?.innerText ??
                'INV-${DateTime.now().millisecondsSinceEpoch}';

            final partyName =
                v.findElements('PARTYLEDGERNAME').firstOrNull?.innerText ??
                v.findElements('PARTYNAME').firstOrNull?.innerText ??
                '';

            if (partyName.trim().isEmpty) continue;

            // Extract total amount from ledger entries
            double totalAmount = 0.0;
            final ledgerEntries = v.findAllElements('ALLLEDGERENTRIES.LIST');
            for (final le in ledgerEntries) {
              final leParty =
                  le.findElements('LEDGERNAME').firstOrNull?.innerText ?? '';
              if (leParty.toLowerCase().trim() ==
                  partyName.toLowerCase().trim()) {
                final amtStr =
                    le.findElements('AMOUNT').firstOrNull?.innerText ?? '0';
                final amt =
                    double.tryParse(
                      amtStr.replaceAll(',', '').replaceAll('-', ''),
                    ) ??
                    0.0;
                if (amt > totalAmount) totalAmount = amt;
              }
            }

            if (totalAmount <= 0) {
              // Try inventory entries or voucher amount
              for (final inv in v.findAllElements('ALLINVENTORYENTRIES.LIST')) {
                final amtStr =
                    inv.findElements('AMOUNT').firstOrNull?.innerText ?? '0';
                final amt =
                    double.tryParse(
                      amtStr.replaceAll(',', '').replaceAll('-', ''),
                    ) ??
                    0.0;
                totalAmount += amt;
              }
            }

            if (totalAmount <= 0) continue;

            // Find or create shop
            final cleanShopName = partyName.trim();
            ShopModel? shop = existingShops
                .where(
                  (s) =>
                      s.name.toLowerCase().trim() ==
                      cleanShopName.toLowerCase(),
                )
                .firstOrNull;

            shop ??= newShops
                .where(
                  (s) =>
                      s.name.toLowerCase().trim() ==
                      cleanShopName.toLowerCase(),
                )
                .firstOrNull;

            if (shop == null) {
              shop = ShopModel(
                id: 'shop_tally_${_uuid.v4().substring(0, 8)}',
                name: cleanShopName,
                routeId: defaultRoute.id,
                routeName: defaultRoute.name,
                mobileNumber: '',
                address: defaultRoute.name,
              );
              newShops.add(shop);
            }

            final bill = PendingBillModel(
              id: 'pb_tally_${_uuid.v4()}',
              businessName: defaultFirm,
              routeId: shop.routeId,
              routeName: shop.routeName,
              shopId: shop.id,
              shopName: shop.name,
              invoiceDate: invoiceDate,
              deliveryDate: invoiceDate.add(const Duration(days: 1)),
              billNumber: billNo.trim(),
              totalAmount: totalAmount,
              collectedAmount: 0.0,
              status: 'pending',
            );
            importedBills.add(bill);
          } catch (e) {
            warnings.add('Error parsing voucher: $e');
          }
        }
      }

      // 2. Also check for <BILL> / <BILLOUTSTANDINGS> / <BILLALLOCATION> tags (Tally Outstandings Report XML)
      if (importedBills.isEmpty) {
        final billElements = document.findAllElements('BILL').isNotEmpty
            ? document.findAllElements('BILL')
            : document.findAllElements('BILLALLOCATION');

        for (final b in billElements) {
          try {
            final billNo =
                b.findElements('BILLNAME').firstOrNull?.innerText ??
                b.findElements('NAME').firstOrNull?.innerText ??
                b.findElements('BILLNO').firstOrNull?.innerText ??
                '';
            final partyName =
                b.findElements('PARTYNAME').firstOrNull?.innerText ??
                b.findElements('LEDGERNAME').firstOrNull?.innerText ??
                '';
            final amtStr =
                b.findElements('CLOSINGBALANCE').firstOrNull?.innerText ??
                b.findElements('AMOUNT').firstOrNull?.innerText ??
                b.findElements('OPENINGBALANCE').firstOrNull?.innerText ??
                '0';
            final totalAmount =
                double.tryParse(
                  amtStr.replaceAll(',', '').replaceAll('-', ''),
                ) ??
                0.0;

            if (billNo.isEmpty || partyName.isEmpty || totalAmount <= 0)
              continue;

            final dateStr =
                b.findElements('BILLDATE').firstOrNull?.innerText ??
                b.findElements('DATE').firstOrNull?.innerText ??
                '';
            DateTime invoiceDate = DateTime.now();
            if (dateStr.length == 8) {
              final y = int.tryParse(dateStr.substring(0, 4)) ?? 2026;
              final m = int.tryParse(dateStr.substring(4, 6)) ?? 1;
              final d = int.tryParse(dateStr.substring(6, 8)) ?? 1;
              invoiceDate = DateTime(y, m, d);
            }

            final cleanShopName = partyName.trim();
            ShopModel? shop = existingShops
                .where(
                  (s) =>
                      s.name.toLowerCase().trim() ==
                      cleanShopName.toLowerCase(),
                )
                .firstOrNull;

            shop ??= newShops
                .where(
                  (s) =>
                      s.name.toLowerCase().trim() ==
                      cleanShopName.toLowerCase(),
                )
                .firstOrNull;

            if (shop == null) {
              shop = ShopModel(
                id: 'shop_tally_${_uuid.v4().substring(0, 8)}',
                name: cleanShopName,
                routeId: defaultRoute.id,
                routeName: defaultRoute.name,
                mobileNumber: '',
                address: defaultRoute.name,
              );
              newShops.add(shop);
            }

            final pendingBill = PendingBillModel(
              id: 'pb_tally_${_uuid.v4()}',
              businessName: defaultFirm,
              routeId: shop.routeId,
              routeName: shop.routeName,
              shopId: shop.id,
              shopName: shop.name,
              invoiceDate: invoiceDate,
              deliveryDate: invoiceDate.add(const Duration(days: 1)),
              billNumber: billNo.trim(),
              totalAmount: totalAmount,
              collectedAmount: 0.0,
              status: 'pending',
            );
            importedBills.add(pendingBill);
          } catch (e) {
            warnings.add('Error parsing bill node: $e');
          }
        }
      }

      final totalSum = importedBills.fold(0.0, (sum, b) => sum + b.totalAmount);

      return TallyImportResult(
        importedBills: importedBills,
        newShops: newShops,
        totalAmount: totalSum,
        warnings: warnings,
        success: importedBills.isNotEmpty,
        message: importedBills.isNotEmpty
            ? 'Successfully parsed ${importedBills.length} pending bills from XML (₹${totalSum.toStringAsFixed(2)}).'
            : 'No valid bills found in the XML file. Ensure this is a Sales Register or Outstandings XML.',
      );
    } catch (e) {
      return TallyImportResult(
        importedBills: const [],
        newShops: const [],
        totalAmount: 0.0,
        warnings: [e.toString()],
        success: false,
        message: 'Failed to parse XML: $e',
      );
    }
  }

  // ===========================================================================
  // 6. IMPORT: Pending Bills from Tally Excel / Standard Excel
  // ===========================================================================
  /// Parses Excel file exported from Tally (Bills Outstanding, Sales Register, etc.)
  static TallyImportResult parsePendingBillsFromExcel({
    required List<int> bytes,
    required List<RouteModel> existingRoutes,
    required List<ShopModel> existingShops,
    required String defaultFirm,
    String? fallbackRouteId,
  }) {
    final warnings = <String>[];
    final importedBills = <PendingBillModel>[];
    final newShops = <ShopModel>[];

    RouteModel defaultRoute = existingRoutes.isNotEmpty
        ? existingRoutes.first
        : RouteModel(id: 'r_general', name: 'General Route');
    if (fallbackRouteId != null && fallbackRouteId.isNotEmpty) {
      final found = existingRoutes
          .where((r) => r.id == fallbackRouteId)
          .firstOrNull;
      if (found != null) defaultRoute = found;
    }

    try {
      final excel = xl.Excel.decodeBytes(bytes);
      final sheetName = excel.tables.keys.first;
      final table = excel.tables[sheetName];

      if (table == null || table.rows.isEmpty) {
        return const TallyImportResult(
          importedBills: [],
          newShops: [],
          totalAmount: 0.0,
          success: false,
          message: 'The selected Excel file is empty.',
        );
      }

      // Detect header row index
      int headerRowIdx = -1;
      int colDate = -1;
      int colBillNo = -1;
      int colParty = -1;
      int colAmount = -1;
      int colRoute = -1;

      for (int r = 0; r < table.rows.length && r < 15; r++) {
        final row = table.rows[r];
        for (int c = 0; c < row.length; c++) {
          final val = row[c]?.value?.toString().toLowerCase().trim() ?? '';
          if (val.contains('date') && colDate == -1) colDate = c;
          if ((val.contains('bill') ||
                  val.contains('ref') ||
                  val.contains('inv')) &&
              colBillNo == -1)
            colBillNo = c;
          if ((val.contains('party') ||
                  val.contains('particulars') ||
                  val.contains('customer') ||
                  val.contains('shop') ||
                  val.contains('ledger')) &&
              colParty == -1)
            colParty = c;
          if ((val.contains('amount') ||
                  val.contains('balance') ||
                  val.contains('pending') ||
                  val.contains('debit') ||
                  val.contains('total')) &&
              colAmount == -1)
            colAmount = c;
          if ((val.contains('route') ||
                  val.contains('area') ||
                  val.contains('beat')) &&
              colRoute == -1)
            colRoute = c;
        }

        // If we found at least party, amount and (billNo or date), this is our header
        if (colParty != -1 &&
            colAmount != -1 &&
            (colBillNo != -1 || colDate != -1)) {
          headerRowIdx = r;
          break;
        }
      }

      if (headerRowIdx == -1) {
        // Fallback default column indexes if no header names matched
        colDate = 0;
        colBillNo = 1;
        colParty = 2;
        colAmount = 3;
        headerRowIdx = 0;
      }

      for (int r = headerRowIdx + 1; r < table.rows.length; r++) {
        final row = table.rows[r];
        if (row.isEmpty) continue;

        final rawParty = colParty < row.length
            ? row[colParty]?.value?.toString().trim() ?? ''
            : '';
        if (rawParty.isEmpty || rawParty.toLowerCase().contains('total'))
          continue;

        // Extract amount
        final totalAmount = colAmount < row.length
            ? _cellDouble(row[colAmount])
            : 0.0;
        if (totalAmount <= 0) continue;

        // Extract bill number
        var billNo = colBillNo < row.length
            ? row[colBillNo]?.value?.toString().trim() ?? ''
            : '';
        if (billNo.isEmpty) {
          billNo = 'BILL-${DateTime.now().millisecondsSinceEpoch % 100000 + r}';
        }

        // Extract Date
        final invoiceDate = colDate < row.length
            ? _cellDate(row[colDate], DateTime.now())
            : DateTime.now();

        // Determine Route
        RouteModel chosenRoute = defaultRoute;
        if (colRoute != -1 && colRoute < row.length) {
          final routeNameFromRow =
              row[colRoute]?.value?.toString().trim() ?? '';
          if (routeNameFromRow.isNotEmpty) {
            final matched = existingRoutes
                .where(
                  (rt) =>
                      rt.name.toLowerCase().trim() ==
                      routeNameFromRow.toLowerCase(),
                )
                .firstOrNull;
            if (matched != null) chosenRoute = matched;
          }
        }

        // Find or create shop
        final cleanShopName = rawParty.trim();
        ShopModel? shop = existingShops
            .where(
              (s) => s.name.toLowerCase().trim() == cleanShopName.toLowerCase(),
            )
            .firstOrNull;

        shop ??= newShops
            .where(
              (s) => s.name.toLowerCase().trim() == cleanShopName.toLowerCase(),
            )
            .firstOrNull;

        if (shop == null) {
          shop = ShopModel(
            id: 'shop_tally_${_uuid.v4().substring(0, 8)}',
            name: cleanShopName,
            routeId: chosenRoute.id,
            routeName: chosenRoute.name,
            mobileNumber: '',
            address: chosenRoute.name,
          );
          newShops.add(shop);
        }

        final pendingBill = PendingBillModel(
          id: 'pb_tally_${_uuid.v4()}',
          businessName: defaultFirm,
          routeId: shop.routeId,
          routeName: shop.routeName,
          shopId: shop.id,
          shopName: shop.name,
          invoiceDate: invoiceDate,
          deliveryDate: invoiceDate.add(const Duration(days: 1)),
          billNumber: billNo.trim(),
          totalAmount: totalAmount,
          collectedAmount: 0.0,
          status: 'pending',
        );
        importedBills.add(pendingBill);
      }

      final totalSum = importedBills.fold(0.0, (sum, b) => sum + b.totalAmount);

      return TallyImportResult(
        importedBills: importedBills,
        newShops: newShops,
        totalAmount: totalSum,
        warnings: warnings,
        success: importedBills.isNotEmpty,
        message: importedBills.isNotEmpty
            ? 'Successfully imported ${importedBills.length} pending bills from Excel (₹${totalSum.toStringAsFixed(2)}).'
            : 'No valid rows found in the Excel file.',
      );
    } catch (e) {
      return TallyImportResult(
        importedBills: const [],
        newShops: const [],
        totalAmount: 0.0,
        warnings: [e.toString()],
        success: false,
        message: 'Failed to read Excel file: $e',
      );
    }
  }

  // ===========================================================================
  // 7. DOWNLOAD SAMPLE TALLY IMPORT TEMPLATES
  // ===========================================================================
  /// Download a sample Tally Excel file that users can fill and import directly
  static Future<void> downloadSamplePendingBillsExcel() async {
    final excel = xl.Excel.createExcel();
    final sheet = excel['Pending_Bills_Template'];
    excel.setDefaultSheet('Pending_Bills_Template');

    final headerStyle = xl.CellStyle(
      bold: true,
      fontColorHex: xl.ExcelColor.fromHexString('#FFFFFF'),
      backgroundColorHex: xl.ExcelColor.fromHexString('#1E3A8A'),
      horizontalAlign: xl.HorizontalAlign.Center,
      verticalAlign: xl.VerticalAlign.Center,
    );

    final headers = [
      'Date (DD-MM-YYYY)',
      'Bill / Ref Number',
      'Party Name / Shop Name',
      'Pending Amount (₹)',
      'Route Name (Optional)',
      'Firm Name (Purva Enterprises / Manas Sales)',
    ];

    for (int col = 0; col < headers.length; col++) {
      final cell = sheet.cell(
        xl.CellIndex.indexByColumnRow(columnIndex: col, rowIndex: 0),
      );
      cell.value = xl.TextCellValue(headers[col]);
      cell.cellStyle = headerStyle;
    }

    final sampleRows = [
      [
        '22-11-2026',
        'INV-1001',
        'G R Mart',
        4500.0,
        'Kharabwadi Mahalunge',
        'Purva Enterprises',
      ],
      [
        '22-11-2026',
        'INV-1002',
        'B G Mart',
        3200.0,
        'Kharabwadi Mahalunge',
        'Purva Enterprises',
      ],
      [
        '21-11-2026',
        'INV-1003',
        'Sai Krupa Super Market',
        5800.0,
        'Chakan Industrial',
        'Purva Enterprises',
      ],
      [
        '20-11-2026',
        'INV-1004',
        'Mahesh Traders',
        2750.0,
        'Talegaon Dabhade',
        'Manas Sales',
      ],
    ];

    for (int r = 0; r < sampleRows.length; r++) {
      final row = sampleRows[r];
      final rowIndex = r + 1;
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIndex),
          )
          .value = xl.TextCellValue(
        row[0] as String,
      );
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIndex),
          )
          .value = xl.TextCellValue(
        row[1] as String,
      );
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: rowIndex),
          )
          .value = xl.TextCellValue(
        row[2] as String,
      );
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: rowIndex),
          )
          .value = xl.DoubleCellValue(
        row[3] as double,
      );
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 4, rowIndex: rowIndex),
          )
          .value = xl.TextCellValue(
        row[4] as String,
      );
      sheet
          .cell(
            xl.CellIndex.indexByColumnRow(columnIndex: 5, rowIndex: rowIndex),
          )
          .value = xl.TextCellValue(
        row[5] as String,
      );
    }

    final bytes = excel.save();
    if (bytes != null) {
      await downloadFile(
        bytes: bytes,
        fileName: 'Pending_Bills_Sample_Template.xlsx',
        mimeType:
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      );
    }
  }

  /// Download a sample Tally XML file
  static Future<void> downloadSamplePendingBillsXml() async {
    final sampleXml = '''<?xml version="1.0" encoding="utf-8"?>
<ENVELOPE>
  <HEADER>
    <TALLYREQUEST>Import Data</TALLYREQUEST>
  </HEADER>
  <BODY>
    <DATA>
      <TALLYMESSAGE xmlns:UDF="TallyUDF">
        <VOUCHER VCHTYPE="Sales" ACTION="Create">
          <DATE>20261122</DATE>
          <VOUCHERTYPENAME>Sales</VOUCHERTYPENAME>
          <VOUCHERNUMBER>INV-1001</VOUCHERNUMBER>
          <PARTYLEDGERNAME>G R Mart</PARTYLEDGERNAME>
          <ALLLEDGERENTRIES.LIST>
            <LEDGERNAME>G R Mart</LEDGERNAME>
            <ISDEEMEDPOSITIVE>Yes</ISDEEMEDPOSITIVE>
            <AMOUNT>-4500.00</AMOUNT>
          </ALLLEDGERENTRIES.LIST>
          <ALLLEDGERENTRIES.LIST>
            <LEDGERNAME>Sales Account</LEDGERNAME>
            <ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE>
            <AMOUNT>4500.00</AMOUNT>
          </ALLLEDGERENTRIES.LIST>
        </VOUCHER>
      </TALLYMESSAGE>
      <TALLYMESSAGE xmlns:UDF="TallyUDF">
        <VOUCHER VCHTYPE="Sales" ACTION="Create">
          <DATE>20261122</DATE>
          <VOUCHERTYPENAME>Sales</VOUCHERTYPENAME>
          <VOUCHERNUMBER>INV-1002</VOUCHERNUMBER>
          <PARTYLEDGERNAME>B G Mart</PARTYLEDGERNAME>
          <ALLLEDGERENTRIES.LIST>
            <LEDGERNAME>B G Mart</LEDGERNAME>
            <ISDEEMEDPOSITIVE>Yes</ISDEEMEDPOSITIVE>
            <AMOUNT>-3200.00</AMOUNT>
          </ALLLEDGERENTRIES.LIST>
          <ALLLEDGERENTRIES.LIST>
            <LEDGERNAME>Sales Account</LEDGERNAME>
            <ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE>
            <AMOUNT>3200.00</AMOUNT>
          </ALLLEDGERENTRIES.LIST>
        </VOUCHER>
      </TALLYMESSAGE>
    </DATA>
  </BODY>
</ENVELOPE>''';

    final bytes = utf8.encode(sampleXml);
    await downloadFile(
      bytes: bytes,
      fileName: 'Sample_Sales_Bills.xml',
      mimeType: 'application/xml',
    );
  }

  // ===========================================================================
  // 8. IMPORT: Product Stock Summary from Tally XML & Excel
  // ===========================================================================

  static ({double qty, String unit}) _parseTallyQtyAndUnit(
    String raw, {
    String fallbackUnit = 'Pcs',
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return (qty: 0.0, unit: fallbackUnit);

    // Tally often formats closing qty as "120.00 Pcs", "(-)12 Box", or "45"
    final match = RegExp(
      r'(-?\d+(?:[.,]\d+)?)\s*([A-Za-z]+)?',
    ).firstMatch(trimmed.replaceAll(',', ''));
    if (match == null) return (qty: 0.0, unit: fallbackUnit);
    final qty = double.tryParse(match.group(1) ?? '0') ?? 0.0;
    final parsedUnit = (match.group(2) ?? '').trim();
    final unit = _normalizeUnitName(
      parsedUnit.isNotEmpty ? parsedUnit : fallbackUnit,
    );
    return (qty: qty < 0 ? 0.0 : qty, unit: unit);
  }

  static String _normalizeUnitName(String raw) {
    final u = raw.trim().toLowerCase();
    if (u.startsWith('box') || u.startsWith('bx')) return 'Box';
    if (u.startsWith('out')) return 'Outer';
    if (u.startsWith('nod')) return 'Nodes';
    return 'Pcs';
  }

  /// Parses Tally XML (`<STOCKITEM>` masters or Stock Summary `<DSPACCNAME>/<DSPSTKINFO>` display export)
  static TallyStockImportResult parseStockSummaryFromTallyXml({
    required String xmlContent,
    String defaultFirm = 'Purva Enterprises',
  }) {
    final rows = <TallyStockItemRow>[];
    final warnings = <String>[];
    final seenNames = <String>{};

    try {
      final document = xml.XmlDocument.parse(xmlContent);

      // 1. Master <STOCKITEM NAME="..."> format
      final stockItems = document.findAllElements('STOCKITEM');
      for (final item in stockItems) {
        var name = item.getAttribute('NAME')?.trim() ?? '';
        if (name.isEmpty) {
          name = item.findElements('NAME').firstOrNull?.innerText.trim() ?? '';
        }
        if (name.isEmpty) {
          name =
              item.findAllElements('NAME').firstOrNull?.innerText.trim() ?? '';
        }
        if (name.isEmpty) continue;

        final baseUnitRaw =
            item.findElements('BASEUNITS').firstOrNull?.innerText.trim() ?? '';
        final closingRaw =
            item.findElements('CLOSINGBALANCE').firstOrNull?.innerText ??
            item.findElements('CLOSINGSTOCK').firstOrNull?.innerText ??
            item.findElements('OPENINGBALANCE').firstOrNull?.innerText ??
            '0';
        final parsed = _parseTallyQtyAndUnit(
          closingRaw,
          fallbackUnit: baseUnitRaw.isNotEmpty ? baseUnitRaw : 'Pcs',
        );

        final category =
            item.findElements('CATEGORY').firstOrNull?.innerText.trim() ??
            item.findElements('PARENT').firstOrNull?.innerText.trim() ??
            '';
        final parent =
            item.findElements('PARENT').firstOrNull?.innerText.trim() ?? '';

        final norm = name.toLowerCase();
        if (seenNames.add(norm)) {
          rows.add(
            TallyStockItemRow(
              name: name,
              closingQty: parsed.qty,
              unit: parsed.unit,
              company: parent.isNotEmpty && parent.toLowerCase() != 'primary'
                  ? parent
                  : '',
              category:
                  category.isNotEmpty && category.toLowerCase() != 'primary'
                  ? category
                  : '',
              firm: defaultFirm,
            ),
          );
        }
      }

      // 2. Tally Stock Summary Report XML (<DSPACCNAME> followed by <DSPSTKINFO>)
      if (rows.isEmpty) {
        final accNames = document.findAllElements('DSPACCNAME').toList();
        for (final acc in accNames) {
          final name =
              acc
                  .findAllElements('DSPDISPNAME')
                  .firstOrNull
                  ?.innerText
                  .trim() ??
              '';
          if (name.isEmpty || name.toLowerCase().contains('grand total'))
            continue;

          xml.XmlElement? stkInfo;
          var sibling = acc.nextElementSibling;
          while (sibling != null) {
            if (sibling.name.local == 'DSPSTKINFO') {
              stkInfo = sibling;
              break;
            }
            if (sibling.name.local == 'DSPACCNAME') break;
            sibling = sibling.nextElementSibling;
          }
          stkInfo ??= acc.parent?.findElements('DSPSTKINFO').firstOrNull;
          if (stkInfo == null) continue;

          final qtyText =
              stkInfo.findAllElements('DSPCLQTY').firstOrNull?.innerText ?? '0';
          final parsed = _parseTallyQtyAndUnit(qtyText);

          final norm = name.toLowerCase();
          if (seenNames.add(norm)) {
            rows.add(
              TallyStockItemRow(
                name: name,
                closingQty: parsed.qty,
                unit: parsed.unit,
                firm: defaultFirm,
              ),
            );
          }
        }
      }

      return TallyStockImportResult(
        items: rows,
        warnings: warnings,
        success: rows.isNotEmpty,
        message: rows.isNotEmpty
            ? 'Parsed ${rows.length} stock items from XML.'
            : 'No Stock Items found in the XML file. Export Stock Summary or Stock Items Master XML from your accounting software.',
      );
    } catch (e) {
      return TallyStockImportResult(
        items: const [],
        warnings: [e.toString()],
        success: false,
        message: 'Failed to parse Stock XML: $e',
      );
    }
  }

  /// Parses Tally Stock Summary Excel (.xlsx / .xls) or tabular Stock sheet
  static TallyStockImportResult parseStockSummaryFromExcel({
    required List<int> bytes,
    String defaultFirm = 'Purva Enterprises',
  }) {
    final rows = <TallyStockItemRow>[];
    final warnings = <String>[];
    final seenNames = <String>{};

    try {
      final excel = xl.Excel.decodeBytes(bytes);
      if (excel.tables.isEmpty) {
        return const TallyStockImportResult(
          items: [],
          success: false,
          message: 'No sheets found in the Excel file.',
        );
      }

      xl.Sheet? targetSheet;
      for (final key in excel.tables.keys) {
        final s = excel.tables[key];
        if (s != null && s.rows.isNotEmpty) {
          targetSheet = s;
          break;
        }
      }
      if (targetSheet == null || targetSheet.rows.isEmpty) {
        return const TallyStockImportResult(
          items: [],
          success: false,
          message: 'The selected Excel file is empty.',
        );
      }

      int headerRowIdx = -1;
      int colItem = -1;
      int colQty = -1;
      int colUnit = -1;
      int colCompany = -1;
      int colCategory = -1;
      int colSubcategory = -1;
      int colScheme = -1;
      int colFirm = -1;
      int colUpc = -1;

      for (int r = 0; r < targetSheet.rows.length && r < 20; r++) {
        final row = targetSheet.rows[r];
        for (int c = 0; c < row.length; c++) {
          final val = row[c]?.value?.toString().toLowerCase().trim() ?? '';
          if (val.isEmpty) continue;
          if ((val.contains('particular') ||
                  val.contains('item') ||
                  val.contains('product') ||
                  val.contains('sku') ||
                  val == 'name') &&
              colItem == -1) {
            colItem = c;
          } else if ((val.contains('closing') ||
                  val.contains('stock') ||
                  val.contains('qty') ||
                  val.contains('quantity') ||
                  val.contains('balance')) &&
              !val.contains('value') &&
              !val.contains('amount') &&
              colQty == -1) {
            colQty = c;
          } else if ((val == 'unit' ||
                  val.contains('uom') ||
                  val.contains('packaging')) &&
              colUnit == -1) {
            colUnit = c;
          } else if ((val.contains('company') || val.contains('brand')) &&
              colCompany == -1) {
            colCompany = c;
          } else if (val.contains('sub') &&
              val.contains('cat') &&
              colSubcategory == -1) {
            colSubcategory = c;
          } else if ((val.contains('category') || val == 'group') &&
              colCategory == -1) {
            colCategory = c;
          } else if ((val.contains('scheme') ||
                  val.contains('offer') ||
                  val.contains('promo')) &&
              colScheme == -1) {
            colScheme = c;
          } else if (val.contains('firm') && colFirm == -1) {
            colFirm = c;
          } else if ((val.contains('case') || val.contains('upc')) &&
              colUpc == -1) {
            colUpc = c;
          }
        }
        if (colItem != -1 && colQty != -1) {
          headerRowIdx = r;
          break;
        }
      }

      if (headerRowIdx == -1) {
        headerRowIdx = 0;
        colItem = 0;
        colQty = 1;
      }

      for (int r = headerRowIdx + 1; r < targetSheet.rows.length; r++) {
        final row = targetSheet.rows[r];
        if (row.isEmpty) continue;
        final itemName = colItem < row.length
            ? row[colItem]?.value?.toString().trim() ?? ''
            : '';
        if (itemName.isEmpty ||
            itemName.toLowerCase().contains('grand total') ||
            itemName.toLowerCase() == 'total') {
          continue;
        }

        final rawQty = colQty < row.length
            ? row[colQty]?.value?.toString().trim() ?? '0'
            : '0';
        final rawUnit = colUnit != -1 && colUnit < row.length
            ? row[colUnit]?.value?.toString().trim() ?? 'Pcs'
            : 'Pcs';
        final parsed = _parseTallyQtyAndUnit(
          rawQty,
          fallbackUnit: rawUnit.isNotEmpty ? rawUnit : 'Pcs',
        );

        final company = colCompany != -1 && colCompany < row.length
            ? row[colCompany]?.value?.toString().trim() ?? ''
            : '';
        final category = colCategory != -1 && colCategory < row.length
            ? row[colCategory]?.value?.toString().trim() ?? ''
            : '';
        final subcategory = colSubcategory != -1 && colSubcategory < row.length
            ? row[colSubcategory]?.value?.toString().trim() ?? ''
            : '';
        final scheme = colScheme != -1 && colScheme < row.length
            ? row[colScheme]?.value?.toString().trim() ?? ''
            : '';
        final rowFirm = colFirm != -1 && colFirm < row.length
            ? row[colFirm]?.value?.toString().trim() ?? ''
            : '';
        final rawUpc = colUpc != -1 && colUpc < row.length
            ? row[colUpc]?.value?.toString().trim() ?? ''
            : '';
        final upc = (int.tryParse(rawUpc) ?? 24) > 0
            ? (int.tryParse(rawUpc) ?? 24)
            : 24;

        final norm = itemName.toLowerCase();
        if (seenNames.add(norm)) {
          rows.add(
            TallyStockItemRow(
              name: itemName,
              closingQty: parsed.qty,
              unit: parsed.unit,
              company: company,
              category: category,
              subcategory: subcategory,
              scheme: scheme,
              firm: rowFirm.isNotEmpty ? rowFirm : defaultFirm,
              unitsPerCase: upc,
            ),
          );
        }
      }

      return TallyStockImportResult(
        items: rows,
        warnings: warnings,
        success: rows.isNotEmpty,
        message: rows.isNotEmpty
            ? 'Parsed ${rows.length} stock items from Excel.'
            : 'No stock items found in Excel. Ensure "Particulars / Item Name" and "Closing Qty / Stock" columns are present.',
      );
    } catch (e) {
      return TallyStockImportResult(
        items: const [],
        warnings: [e.toString()],
        success: false,
        message: 'Failed to read Stock Excel: $e',
      );
    }
  }

  /// Download sample Tally Stock Summary Excel template
  static Future<void> downloadSampleStockExcel() async {
    final excel = xl.Excel.createExcel();
    final sheet = excel['Stock_Summary'];
    excel.setDefaultSheet('Stock_Summary');

    final headerStyle = xl.CellStyle(
      bold: true,
      fontColorHex: xl.ExcelColor.fromHexString('#FFFFFF'),
      backgroundColorHex: xl.ExcelColor.fromHexString('#1E3A8A'),
      horizontalAlign: xl.HorizontalAlign.Center,
    );

    final headers = [
      'Particulars (Product Name)',
      'Closing Stock Qty',
      'Unit',
      'Company',
      'Category',
      'Subcategory',
      'Units Per Case',
      'Scheme (Optional)',
      'Firm',
    ];

    for (int col = 0; col < headers.length; col++) {
      final cell = sheet.cell(
        xl.CellIndex.indexByColumnRow(columnIndex: col, rowIndex: 0),
      );
      cell.value = xl.TextCellValue(headers[col]);
      cell.cellStyle = headerStyle;
    }

    final samples = [
      [
        'Santoor Soap 100g',
        100,
        'Pcs',
        'Wipro',
        'Personal Care',
        'Soaps',
        24,
        '10+1 Free',
        'Purva Enterprises',
      ],
      [
        'Fena Detergent 1kg',
        100,
        'Pcs',
        'Fena',
        'Home Care',
        'Detergents & Wash',
        20,
        '2% Cash Disc',
        'Purva Enterprises',
      ],
      [
        'Dettol Original 75g',
        120,
        'Pcs',
        'Reckitt',
        'Personal Hygiene',
        'Bathing Soaps',
        36,
        '1 CS + 2 Pcs Free',
        'Manas Sales',
      ],
    ];

    for (int r = 0; r < samples.length; r++) {
      final row = samples[r];
      final idx = r + 1;
      sheet
          .cell(xl.CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: idx))
          .value = xl.TextCellValue(
        row[0] as String,
      );
      sheet
          .cell(xl.CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: idx))
          .value = xl.IntCellValue(
        row[1] as int,
      );
      sheet
          .cell(xl.CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: idx))
          .value = xl.TextCellValue(
        row[2] as String,
      );
      sheet
          .cell(xl.CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: idx))
          .value = xl.TextCellValue(
        row[3] as String,
      );
      sheet
          .cell(xl.CellIndex.indexByColumnRow(columnIndex: 4, rowIndex: idx))
          .value = xl.TextCellValue(
        row[4] as String,
      );
      sheet
          .cell(xl.CellIndex.indexByColumnRow(columnIndex: 5, rowIndex: idx))
          .value = xl.TextCellValue(
        row[5] as String,
      );
      sheet
          .cell(xl.CellIndex.indexByColumnRow(columnIndex: 6, rowIndex: idx))
          .value = xl.IntCellValue(
        row[6] as int,
      );
      sheet
          .cell(xl.CellIndex.indexByColumnRow(columnIndex: 7, rowIndex: idx))
          .value = xl.TextCellValue(
        row[7] as String,
      );
      sheet
          .cell(xl.CellIndex.indexByColumnRow(columnIndex: 8, rowIndex: idx))
          .value = xl.TextCellValue(
        row[8] as String,
      );
    }

    final bytes = excel.save();
    if (bytes != null) {
      await downloadFile(
        bytes: bytes,
        fileName: 'Stock_Summary_Template.xlsx',
        mimeType:
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      );
    }
  }

  static String _cellText(xl.Data? cell) {
    final val = cell?.value;
    if (val == null) return '';
    if (val is xl.TextCellValue) {
      return (val.value.text ?? '').trim();
    }
    return val.toString().trim();
  }

  static double _cellDouble(xl.Data? cell) {
    final val = cell?.value;
    if (val == null) return 0.0;
    if (val is xl.DoubleCellValue) return val.value;
    if (val is xl.IntCellValue) return val.value.toDouble();
    final raw = _cellText(cell)
        .replaceAll(RegExp(r'\b(rs|inr)\.?', caseSensitive: false), '')
        .replaceAll(',', '')
        .replaceAll('₹', '')
        .trim();
    final m = RegExp(r'-?\d+(?:\.\d+)?').firstMatch(raw);
    if (m == null) return 0.0;
    return double.tryParse(m.group(0)!) ?? 0.0;
  }

  static DateTime _cellDate(xl.Data? cell, DateTime fallback) {
    final val = cell?.value;
    if (val == null) return fallback;
    if (val is xl.DateCellValue) return val.asDateTimeLocal();
    if (val is xl.DateTimeCellValue) return val.asDateTimeLocal();
    if (val is xl.IntCellValue || val is xl.DoubleCellValue) {
      final serial = val is xl.IntCellValue
          ? val.value.toDouble()
          : (val as xl.DoubleCellValue).value;
      if (serial > 20000 && serial < 70000) {
        return DateTime(1899, 12, 30).add(Duration(days: serial.round()));
      }
    }
    final raw = _cellText(cell);
    if (raw.isEmpty) return fallback;
    final iso = DateTime.tryParse(raw);
    if (iso != null) return iso;
    final formats = [
      'dd-MM-yyyy',
      'dd/MM/yyyy',
      'dd-MMM-yyyy',
      'dd-MMM-yy',
      'yyyy-MM-dd',
      'MM/dd/yyyy',
    ];
    for (final fmt in formats) {
      try {
        return DateFormat(fmt).parseStrict(raw);
      } catch (_) {}
    }
    return fallback;
  }

  static double _snapGstSlab(double rawPct) {
    if (rawPct <= 0.1) return 0.0;
    const slabs = [0.0, 5.0, 12.0, 18.0, 28.0];
    double best = rawPct;
    double bestDiff = 999.0;
    for (final slab in slabs) {
      final diff = (rawPct - slab).abs();
      if (diff < bestDiff && diff <= 1.2) {
        bestDiff = diff;
        best = slab;
      }
    }
    return double.parse(best.toStringAsFixed(2));
  }

  static double _inferPurchaseGstPercent({
    required double taxable,
    required double taxRs,
    required String ledgerText,
  }) {
    if (taxable > 0.01 && taxRs > 0.001) {
      return _snapGstSlab((taxRs / taxable) * 100.0);
    }
    final lower = ledgerText.toLowerCase();
    if (lower.contains('nill') ||
        lower.contains('nil') ||
        lower.contains('exempt')) {
      return 0.0;
    }
    final pctMatch = RegExp(r'(\d+(?:\.\d+)?)\s*%').firstMatch(lower);
    if (pctMatch != null) {
      return double.tryParse(pctMatch.group(1)!) ?? 0.0;
    }
    return 0.0;
  }

  static String _slugifySku(String raw) {
    final norm = raw.trim().toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9]+'),
      '_',
    );
    return norm.replaceAll(RegExp(r'^_+|_+$'), '');
  }

  static ({String company, String category, String subcategory, String packing})
  _inferProductMetadata(String itemName, String supplierName) {
    final lowerItem = itemName.toLowerCase();
    final lowerSup = supplierName.toLowerCase();

    String company = 'General';
    if (lowerItem.contains('suhana') ||
        lowerSup.contains('suhana') ||
        lowerSup.contains('pravin')) {
      company = 'Suhana';
    } else if (lowerItem.contains('dabur') || lowerSup.contains('dabur')) {
      company = 'Dabur';
    } else if (lowerItem.contains('ambari')) {
      company = 'Ambari';
    } else if (lowerItem.contains('fena') || lowerSup.contains('fena')) {
      company = 'Fena';
    } else if (lowerItem.contains('santoor') || lowerItem.contains('wipro')) {
      company = 'Wipro';
    } else if (supplierName.trim().isNotEmpty) {
      company = supplierName.trim().split(RegExp(r'\s+')).first;
    }

    String category = 'FMCG';
    String subcategory = 'General';
    if (company == 'Suhana' ||
        company == 'Ambari' ||
        lowerItem.contains('masala') ||
        lowerItem.contains('powder')) {
      category = 'Spices & Masala';
      if (lowerItem.contains('hing')) {
        subcategory = 'Hing';
      } else if (lowerItem.contains('mirchi') ||
          lowerItem.contains('chilli') ||
          lowerItem.contains('haldi') ||
          lowerItem.contains('turmeric') ||
          lowerItem.contains('coriander') ||
          lowerItem.contains('dhana')) {
        subcategory = 'Spice Powders';
      } else if (lowerItem.contains('papad')) {
        subcategory = 'Papad & Snacks';
      } else {
        subcategory = 'Blended Spices';
      }
    } else if (lowerItem.contains('oil') ||
        lowerItem.contains('shampoo') ||
        lowerItem.contains('paste') ||
        lowerItem.contains('soap')) {
      category = 'Personal Care';
      if (lowerItem.contains('oil')) subcategory = 'Hair Oils';
      if (lowerItem.contains('soap')) subcategory = 'Soaps';
    }

    final packMatch = RegExp(
      r'(\d+(?:\.\d+)?\s*(?:kg|gm|g|ml|l|pcs|pc|pkts|pkt|rs)\b)',
      caseSensitive: false,
    ).allMatches(itemName).map((m) => m.group(1)!.trim()).join(' ');

    return (
      company: company,
      category: category,
      subcategory: subcategory,
      packing: packMatch.isNotEmpty ? packMatch : '1 Pcs',
    );
  }

  /// Parses multi-voucher Tally Purchase Excel sheets (like `Purchase-with-2026.xlsx`)
  /// into grouped [PurchaseBillModel] vouchers + any newly discovered [CatalogProduct] SKUs.
  static PurchaseExcelImportResult parsePurchaseBillsFromExcel({
    required List<int> bytes,
    String defaultFirm = 'Purva Enterprises',
    String createdBy = 'Office Staff',
  }) {
    try {
      final excel = xl.Excel.decodeBytes(bytes);
      if (excel.tables.isEmpty) {
        return const PurchaseExcelImportResult(
          bills: [],
          newProducts: [],
          success: false,
          message: 'No worksheets found inside the uploaded Excel file.',
        );
      }

      xl.Sheet? targetSheet;
      int headerRowIdx = -1;
      int colDate = -1;
      int colVoucher = -1;
      int colParty = -1;
      int colLedger = -1;
      int colItem = -1;
      int colQty = -1;
      int colRate = -1;
      int colAmount = -1;
      int colDisc = -1;
      int colSgst = -1;
      int colCgst = -1;
      int colTotal = -1;

      for (final entry in excel.tables.entries) {
        final table = entry.value;
        for (int r = 0; r < table.rows.length && r < 15; r++) {
          final row = table.rows[r];
          int d = -1,
              v = -1,
              p = -1,
              l = -1,
              it = -1,
              q = -1,
              rt = -1,
              am = -1,
              dc = -1,
              sg = -1,
              cg = -1,
              tot = -1;
          for (int c = 0; c < row.length; c++) {
            final h = _cellText(row[c]).toLowerCase();
            if (h.isEmpty) continue;
            if ((h.contains('invoice date') || h == 'date') && d == -1) d = c;
            if ((h.contains('voucher') ||
                    h.contains('bill no') ||
                    h.contains('inv no')) &&
                v == -1)
              v = c;
            if ((h.contains('party') ||
                    h.contains('supplier') ||
                    h.contains('vendor')) &&
                p == -1)
              p = c;
            if ((h.contains('ledger') || h.contains('gst slab')) && l == -1)
              l = c;
            if ((h.contains('name of item') ||
                    h.contains('item name') ||
                    h.contains('product') ||
                    h.contains('particulars')) &&
                it == -1)
              it = c;
            if ((h.contains('qty') || h.contains('quantity')) && q == -1) q = c;
            if ((h == 'rate' ||
                    h.contains('p.rate') ||
                    h.contains('purchase rate')) &&
                rt == -1)
              rt = c;
            if ((h == 'amount' || h.contains('taxable')) && am == -1) am = c;
            if (h.contains('disc') && dc == -1) dc = c;
            if (h.contains('sgst') && sg == -1) sg = c;
            if (h.contains('cgst') && cg == -1) cg = c;
            if ((h.contains('total amt') ||
                    h == 'total' ||
                    h.contains('grand total')) &&
                tot == -1)
              tot = c;
          }
          if (it != -1 && q != -1 && (v != -1 || p != -1)) {
            targetSheet = table;
            headerRowIdx = r;
            colDate = d;
            colVoucher = v;
            colParty = p;
            colLedger = l;
            colItem = it;
            colQty = q;
            colRate = rt;
            colAmount = am;
            colDisc = dc;
            colSgst = sg;
            colCgst = cg;
            colTotal = tot;
            break;
          }
        }
        if (targetSheet != null) break;
      }

      if (targetSheet == null) {
        return const PurchaseExcelImportResult(
          bills: [],
          newProducts: [],
          success: false,
          message:
              'Could not find Purchase columns ("Voucher No", "PARTY A/C NAME", "NAME OF ITEM", "QUANTITY", "RATE").',
        );
      }

      // Fast lookup map of existing catalog products by normalized name
      final existingCatalog = OrderCatalogService.getProducts();
      final Map<String, ({CatalogProduct product, String? variantLabel})>
      catalogLookup = {};
      for (final prod in existingCatalog) {
        catalogLookup[_slugifySku(prod.name)] = (
          product: prod,
          variantLabel: null,
        );
        for (final v in prod.variants) {
          catalogLookup[_slugifySku('${prod.name} ${v.label}')] = (
            product: prod,
            variantLabel: v.label,
          );
        }
      }

      final Map<String, CatalogProduct> discoveredNewProducts = {};
      final Map<String, List<ErpBillLineItem>> voucherItems = {};
      final Map<String, DateTime> voucherDates = {};
      final Map<String, String> voucherSuppliers = {};
      final Map<String, String> voucherRawLabels = {};
      final Map<String, double> voucherSubtotals = {};
      final Map<String, double> voucherGstTotals = {};
      final Map<String, double> voucherGrandTotals = {};
      final Set<String> voucherLedgers = {};
      final Set<String> matchedSkuSlugs = {};
      final List<String> warnings = [];

      int totalRowsParsed = 0;
      int totalUnitsParsed = 0;
      double totalValueParsed = 0.0;

      for (int r = headerRowIdx + 1; r < targetSheet.rows.length; r++) {
        final row = targetSheet.rows[r];
        if (row.isEmpty) continue;

        final itemName = colItem < row.length ? _cellText(row[colItem]) : '';
        if (itemName.isEmpty) continue;
        if (itemName.toLowerCase().contains('grand total')) continue;

        final qtyRaw = colQty < row.length ? _cellDouble(row[colQty]) : 0.0;
        final qty = qtyRaw.round();
        if (qty <= 0) {
          warnings.add('Row ${r + 1}: Skipped "$itemName" with 0 quantity.');
          continue;
        }

        final voucherNoRaw = colVoucher != -1 && colVoucher < row.length
            ? _cellText(row[colVoucher])
            : '';
        final voucherNo = voucherNoRaw.isNotEmpty
            ? voucherNoRaw
            : 'IMP-SHEET-1';
        final partyRaw = colParty != -1 && colParty < row.length
            ? _cellText(row[colParty])
            : '';
        final supplierName = partyRaw.isNotEmpty
            ? partyRaw
            : 'Purchase Supplier';
        final ledger = colLedger != -1 && colLedger < row.length
            ? _cellText(row[colLedger])
            : '';
        if (ledger.isNotEmpty) voucherLedgers.add(ledger);

        final invoiceDate = colDate != -1 && colDate < row.length
            ? _cellDate(row[colDate], DateTime.now())
            : DateTime.now();

        final rate = colRate != -1 && colRate < row.length
            ? _cellDouble(row[colRate])
            : 0.0;
        final discPct = colDisc != -1 && colDisc < row.length
            ? _cellDouble(row[colDisc])
            : 0.0;
        final sgst = colSgst != -1 && colSgst < row.length
            ? _cellDouble(row[colSgst])
            : 0.0;
        final cgst = colCgst != -1 && colCgst < row.length
            ? _cellDouble(row[colCgst])
            : 0.0;
        final amountCell = colAmount != -1 && colAmount < row.length
            ? _cellDouble(row[colAmount])
            : 0.0;
        final totalCell = colTotal != -1 && colTotal < row.length
            ? _cellDouble(row[colTotal])
            : 0.0;

        final bool rateProvided = rate > 0;
        final effectiveRate = rateProvided
            ? rate
            : (amountCell > 0 && qty > 0 ? amountCell / qty : 0.0);
        final appliedDiscPct = rateProvided ? discPct : 0.0;
        final taxable = amountCell > 0
            ? amountCell
            : (qty *
                  effectiveRate *
                  (1 - appliedDiscPct.clamp(0.0, 100.0) / 100.0));
        final rowGstRs = sgst + cgst;
        final gstPct = _inferPurchaseGstPercent(
          taxable: taxable,
          taxRs: rowGstRs,
          ledgerText: ledger,
        );
        final rowTotalAmt = totalCell > 0 ? totalCell : (taxable + rowGstRs);

        // Resolve or create SKU (checking exact catalog slug, then saved AI bill choices)
        final itemSlug = _slugifySku(itemName);
        final savedMapping = PurchaseItemMappingStore.lookup(
          rawName: itemName,
          firm: defaultFirm,
        );
        final existing = catalogLookup[itemSlug] ??
            (savedMapping != null
                ? (
                    product: savedMapping.product,
                    variantLabel: savedMapping.variant?.label,
                  )
                : null);
        String productId;
        String? variantLabel;
        String company;
        String category;
        String subcategory;
        String packing;
        int unitsPerCase;

        if (existing != null) {
          final prod = existing.product;
          productId = prod.id;
          variantLabel = existing.variantLabel;
          company = prod.company;
          category = prod.category;
          subcategory = prod.subcategory;
          packing = prod.packing;
          unitsPerCase = prod.unitsPerCase;
          matchedSkuSlugs.add(itemSlug);
        } else {
          final existingNew = discoveredNewProducts[itemSlug];
          if (existingNew != null) {
            productId = existingNew.id;
            variantLabel = null;
            company = existingNew.company;
            category = existingNew.category;
            subcategory = existingNew.subcategory;
            packing = existingNew.packing;
            unitsPerCase = existingNew.unitsPerCase;
          } else {
            final meta = _inferProductMetadata(itemName, supplierName);
            productId = 'custom_imp_$itemSlug';
            variantLabel = null;
            company = meta.company;
            category = meta.category;
            subcategory = meta.subcategory;
            packing = meta.packing;
            unitsPerCase = 1;
            discoveredNewProducts[itemSlug] = CatalogProduct(
              id: productId,
              name: itemName,
              company: company,
              category: category,
              subcategory: subcategory,
              firm: defaultFirm,
              packing: packing,
              mrp: 0.0,
              rate: 0.0,
              purchaseRate: effectiveRate > 0 ? effectiveRate : 0.0,
              gstPercent: gstPct,
              defaultUnit: 'Pcs',
              unitsPerCase: 1,
              availability: 'In Stock',
              stock: 0.0,
            );
          }
        }

        final vKey = '${_slugifySku(supplierName)}__${_slugifySku(voucherNo)}';
        voucherItems.putIfAbsent(vKey, () => []);
        voucherDates.putIfAbsent(vKey, () => invoiceDate);
        voucherSuppliers.putIfAbsent(vKey, () => supplierName);
        voucherRawLabels.putIfAbsent(vKey, () => voucherNo);

        voucherItems[vKey]!.add(
          ErpBillLineItem(
            productId: productId,
            productName: itemName,
            variantLabel: variantLabel,
            company: company,
            category: category,
            subcategory: subcategory,
            packing: packing,
            unit: 'Pcs',
            unitsPerCase: unitsPerCase,
            cases: 0,
            units: qty,
            mrp: 0.0,
            rate: effectiveRate,
            discountPercent: appliedDiscPct,
            gstPercent: gstPct,
          ),
        );

        voucherSubtotals[vKey] = (voucherSubtotals[vKey] ?? 0.0) + taxable;
        voucherGstTotals[vKey] = (voucherGstTotals[vKey] ?? 0.0) + rowGstRs;
        voucherGrandTotals[vKey] =
            (voucherGrandTotals[vKey] ?? 0.0) + rowTotalAmt;
        totalRowsParsed++;
        totalUnitsParsed += qty;
        totalValueParsed += rowTotalAmt;
      }

      if (voucherItems.isEmpty) {
        return PurchaseExcelImportResult(
          bills: const [],
          newProducts: const [],
          warnings: warnings,
          success: false,
          message:
              'No valid purchase rows with Quantity > 0 found in this Excel sheet.',
        );
      }

      final bills = <PurchaseBillModel>[];
      for (final entry in voucherItems.entries) {
        final vKey = entry.key;
        final items = entry.value;
        final sub = double.parse(
          (voucherSubtotals[vKey] ?? 0.0).toStringAsFixed(2),
        );
        final gst = double.parse(
          (voucherGstTotals[vKey] ?? 0.0).toStringAsFixed(2),
        );
        final grand = double.parse(
          (voucherGrandTotals[vKey] ?? 0.0).toStringAsFixed(2),
        );
        final roundOff = double.parse((grand - (sub + gst)).toStringAsFixed(2));
        final voucherNo = vKey.split('__').last.toUpperCase();
        final firmSlug = _slugifySku(defaultFirm);
        bills.add(
          PurchaseBillModel(
            id: 'imp_pb_${firmSlug}_$vKey',
            billNumber: voucherRawLabels[vKey] ?? voucherNo,
            firm: defaultFirm,
            supplierName: voucherSuppliers[vKey] ?? 'Supplier',
            purchaseDate: voucherDates[vKey] ?? DateTime.now(),
            items: items,
            subtotal: sub,
            totalGst: gst,
            roundOff: roundOff,
            grandTotal: grand,
            notes:
                'Imported from Purchase Excel (${voucherLedgers.isNotEmpty ? voucherLedgers.join(', ') : 'Excel'})',
            createdBy: createdBy,
            stockPosted: true,
          ),
        );
      }
      bills.sort((a, b) => b.purchaseDate.compareTo(a.purchaseDate));

      return PurchaseExcelImportResult(
        bills: bills,
        newProducts: discoveredNewProducts.values.toList(),
        warnings: warnings,
        success: true,
        totalRowsParsed: totalRowsParsed,
        matchedExistingSkus: matchedSkuSlugs.length,
        newCreatedSkus: discoveredNewProducts.length,
        totalUnits: totalUnitsParsed,
        totalValue: double.parse(totalValueParsed.toStringAsFixed(2)),
        message:
            'Parsed ${bills.length} vouchers ($totalRowsParsed item lines, $totalUnitsParsed UT, ₹${totalValueParsed.toStringAsFixed(0)}). ${discoveredNewProducts.length} new SKUs ready to add.',
      );
    } catch (e) {
      return PurchaseExcelImportResult(
        bills: const [],
        newProducts: const [],
        warnings: [e.toString()],
        success: false,
        message: 'Failed to parse Purchase Excel: $e',
      );
    }
  }
}
