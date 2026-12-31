import 'dart:typed_data';

import 'package:excel/excel.dart' as xl;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../utils/marathi_search_helper.dart';
import 'order_catalog_service.dart';

enum SchemeSourceFilter {
  allCombined('All (Billing + Open Orders)'),
  billingOnly('Billing Only (Invoices)'),
  salesmanOnly('Salesman Orders Only');

  final String label;
  const SchemeSourceFilter(this.label);
}

class SchemeLineRecord {
  final String sourceChannel; // 'Billing' | 'Salesman Order'
  final String subSourceLabel;
  final String firm;
  final String voucherId;
  final String voucherNo;
  final DateTime date;
  final String shopId;
  final String shopName;
  final String routeName;
  final String salesmanName;
  final String supplierCompany;
  final String brand;
  final String productId;
  final String? variantLabel;
  final String productName;
  final String displayName;
  final int unitsPerCase;
  final int paidUnits;
  final int freeUnits;
  final double unitRate;
  final double gstPercent;
  final double discountPercent;
  final double grossAmount;
  final double discountSchemeAmount;
  final double freeGiftValue;
  final String schemeTag;

  const SchemeLineRecord({
    required this.sourceChannel,
    required this.subSourceLabel,
    required this.firm,
    required this.voucherId,
    required this.voucherNo,
    required this.date,
    required this.shopId,
    required this.shopName,
    required this.routeName,
    required this.salesmanName,
    required this.supplierCompany,
    required this.brand,
    required this.productId,
    this.variantLabel,
    required this.productName,
    required this.displayName,
    required this.unitsPerCase,
    required this.paidUnits,
    required this.freeUnits,
    required this.unitRate,
    required this.gstPercent,
    required this.discountPercent,
    required this.grossAmount,
    required this.discountSchemeAmount,
    required this.freeGiftValue,
    required this.schemeTag,
  });

  double get totalSchemeValue => discountSchemeAmount + freeGiftValue;

  /// Monetary amounts on [SchemeLineRecord] are computed on Sale Rate (Incl. GST),
  /// so [totalSchemeWithGst] aliases [totalSchemeValue] directly.
  double get totalSchemeWithGst => totalSchemeValue;

  double get effectiveSchemePercent {
    final base = grossAmount + freeGiftValue;
    if (base <= 0.0001) return 0.0;
    return (totalSchemeValue / base) * 100.0;
  }
}

class SchemeVoucherSummary {
  final String voucherId;
  final String voucherNo;
  final String sourceChannel;
  final String subSourceLabel;
  final String firm;
  final DateTime date;
  final String shopId;
  final String shopName;
  final String routeName;
  final String salesmanName;
  final List<String> companies;
  final List<String> brands;
  final int paidUnits;
  final int freeUnits;
  final double grossAmount;
  final double discountSchemeAmount;
  final double freeGiftValue;
  final double totalSchemeValue;
  final List<SchemeLineRecord> lines;

  const SchemeVoucherSummary({
    required this.voucherId,
    required this.voucherNo,
    required this.sourceChannel,
    required this.subSourceLabel,
    required this.firm,
    required this.date,
    required this.shopId,
    required this.shopName,
    required this.routeName,
    required this.salesmanName,
    required this.companies,
    required this.brands,
    required this.paidUnits,
    required this.freeUnits,
    required this.grossAmount,
    required this.discountSchemeAmount,
    required this.freeGiftValue,
    required this.totalSchemeValue,
    required this.lines,
  });

  double get effectiveSchemePercent {
    final base = grossAmount + freeGiftValue;
    if (base <= 0.0001) return 0.0;
    return (totalSchemeValue / base) * 100.0;
  }
}

class SchemeProductSummary {
  final String key;
  final String productId;
  final String? variantLabel;
  final String displayName;
  final String brand;
  final String supplierCompany;
  final int voucherCount;
  final int storeCount;
  final int paidUnits;
  final int freeUnits;
  final double unitRate;
  final double grossAmount;
  final double discountSchemeAmount;
  final double freeGiftValue;
  final double totalSchemeValue;
  final List<SchemeLineRecord> lines;

  const SchemeProductSummary({
    required this.key,
    required this.productId,
    this.variantLabel,
    required this.displayName,
    required this.brand,
    required this.supplierCompany,
    required this.voucherCount,
    required this.storeCount,
    required this.paidUnits,
    required this.freeUnits,
    required this.unitRate,
    required this.grossAmount,
    required this.discountSchemeAmount,
    required this.freeGiftValue,
    required this.totalSchemeValue,
    required this.lines,
  });

  double get effectiveSchemePercent {
    final base = grossAmount + freeGiftValue;
    if (base <= 0.0001) return 0.0;
    return (totalSchemeValue / base) * 100.0;
  }
}

class SchemeBrandSummary {
  final String key;
  final String brand;
  final String supplierCompany;
  final int voucherCount;
  final int storeCount;
  final int productCount;
  final int paidUnits;
  final int freeUnits;
  final double grossAmount;
  final double discountSchemeAmount;
  final double freeGiftValue;
  final double totalSchemeValue;
  final List<SchemeProductSummary> products;
  final List<SchemeLineRecord> lines;

  const SchemeBrandSummary({
    required this.key,
    required this.brand,
    required this.supplierCompany,
    required this.voucherCount,
    required this.storeCount,
    required this.productCount,
    required this.paidUnits,
    required this.freeUnits,
    required this.grossAmount,
    required this.discountSchemeAmount,
    required this.freeGiftValue,
    required this.totalSchemeValue,
    required this.products,
    required this.lines,
  });

  double get effectiveSchemePercent {
    final base = grossAmount + freeGiftValue;
    if (base <= 0.0001) return 0.0;
    return (totalSchemeValue / base) * 100.0;
  }
}

class SchemeCalculationResult {
  final String firmLabel;
  final String supplierCompanyLabel;
  final String salesmanLabel;
  final SchemeSourceFilter sourceFilter;
  final DateTime? fromDate;
  final DateTime? toDate;
  final List<String> availableSupplierCompanies;
  final List<String> availableSalesmen;
  final List<SchemeLineRecord> lines;
  final List<SchemeVoucherSummary> vouchers;
  final List<SchemeBrandSummary> brands;
  final List<SchemeProductSummary> products;
  final int totalVouchers;
  final int totalStores;
  final int totalPaidUnits;
  final int totalFreeUnits;
  final double totalGrossAmount;
  final double totalDiscountScheme;
  final double totalFreeGiftValue;
  final double totalBillingScheme;
  final double totalSalesmanScheme;

  const SchemeCalculationResult({
    required this.firmLabel,
    required this.supplierCompanyLabel,
    required this.salesmanLabel,
    required this.sourceFilter,
    required this.fromDate,
    required this.toDate,
    required this.availableSupplierCompanies,
    required this.availableSalesmen,
    required this.lines,
    required this.vouchers,
    required this.brands,
    required this.products,
    required this.totalVouchers,
    required this.totalStores,
    required this.totalPaidUnits,
    required this.totalFreeUnits,
    required this.totalGrossAmount,
    required this.totalDiscountScheme,
    required this.totalFreeGiftValue,
    required this.totalBillingScheme,
    required this.totalSalesmanScheme,
  });

  double get totalSchemeValue => totalDiscountScheme + totalFreeGiftValue;

  double get overallSchemePercent {
    final base = totalGrossAmount + totalFreeGiftValue;
    if (base <= 0.0001) return 0.0;
    return (totalSchemeValue / base) * 100.0;
  }
}

class SchemeCalculationService {
  static final List<({RegExp pattern, String brand})> _knownBrandPatterns = [
    (pattern: RegExp(r'\b(dettol|det+ol+|dtl)\b', caseSensitive: false), brand: 'Dettol'),
    (pattern: RegExp(r'\b(durex)\b', caseSensitive: false), brand: 'Durex'),
    (pattern: RegExp(r'\b(kohinoor)\b', caseSensitive: false), brand: 'Kohinoor'),
    (pattern: RegExp(r'\b(harpic|hrp)\b', caseSensitive: false), brand: 'Harpic'),
    (pattern: RegExp(r'\b(lizol|lysol|lys)\b', caseSensitive: false), brand: 'Lizol'),
    (pattern: RegExp(r'\b(mortein)\b', caseSensitive: false), brand: 'Mortein'),
    (pattern: RegExp(r'\b(colin|col trg|col ref)\b', caseSensitive: false), brand: 'Colin'),
    (pattern: RegExp(r'\b(veet)\b', caseSensitive: false), brand: 'Veet'),
    (pattern: RegExp(r'\b(cherry)\b', caseSensitive: false), brand: 'Cherry Blossom'),
    (pattern: RegExp(r'\b(airwick|awick|arw)\b', caseSensitive: false), brand: 'Airwick'),
    (pattern: RegExp(r'\b(vanish)\b', caseSensitive: false), brand: 'Vanish'),
    (pattern: RegExp(r'\b(finish)\b', caseSensitive: false), brand: 'Finish'),
    (pattern: RegExp(r'\b(santoor)\b', caseSensitive: false), brand: 'Santoor'),
    (pattern: RegExp(r'\b(chandrika)\b', caseSensitive: false), brand: 'Chandrika'),
    (pattern: RegExp(r'\b(glucovita|glucotest)\b', caseSensitive: false), brand: 'Glucovita'),
    (pattern: RegExp(r'\b(moov)\b', caseSensitive: false), brand: 'Moov'),
    (pattern: RegExp(r'\b(odonil)\b', caseSensitive: false), brand: 'Odonil'),
    (pattern: RegExp(r'\b(odomos)\b', caseSensitive: false), brand: 'Odomos'),
    (pattern: RegExp(r'\b(hajmola)\b', caseSensitive: false), brand: 'Hajmola'),
    (pattern: RegExp(r'\b(vatika)\b', caseSensitive: false), brand: 'Vatika'),
    (pattern: RegExp(r'\b(meswak)\b', caseSensitive: false), brand: 'Meswak'),
    (pattern: RegExp(r'\b(real)\b', caseSensitive: false), brand: 'Real'),
    (pattern: RegExp(r'\b(dabur|dabar)\b', caseSensitive: false), brand: 'Dabur'),
    (pattern: RegExp(r'\b(oreo)\b', caseSensitive: false), brand: 'Oreo'),
    (pattern: RegExp(r'\b(bournvita)\b', caseSensitive: false), brand: 'Bournvita'),
    (pattern: RegExp(r'\b(dairy milk|silk)\b', caseSensitive: false), brand: 'Dairy Milk'),
    (pattern: RegExp(r'\b(tang)\b', caseSensitive: false), brand: 'Tang'),
    (pattern: RegExp(r'\b(fena|nip)\b', caseSensitive: false), brand: 'Fena'),
    (pattern: RegExp(r'\b(gowardhan)\b', caseSensitive: false), brand: 'Gowardhan'),
    (pattern: RegExp(r'\b(avvatar)\b', caseSensitive: false), brand: 'Avvatar'),
    (pattern: RegExp(r'\b(go cheese|go )\b', caseSensitive: false), brand: 'Go'),
    (pattern: RegExp(r'\b(funfoods)\b', caseSensitive: false), brand: 'Funfoods'),
  ];

  /// Infers customer-recognizable brand name (e.g. `Dettol`, `Durex`, `Harpic`,
  /// `Santoor`) from SKU title, category, order group, and company.
  static String extractBrand({
    CatalogProduct? product,
    required String productName,
    String category = '',
    String subcategory = '',
    String company = '',
  }) {
    final probe = [
      productName,
      product?.name ?? '',
      product?.orderGroup ?? '',
      product?.category ?? category,
      product?.subcategory ?? subcategory,
    ].join(' ');
    for (final rule in _knownBrandPatterns) {
      if (rule.pattern.hasMatch(probe)) return rule.brand;
    }
    final cleanCat = (product?.category ?? category).trim();
    if (cleanCat.isNotEmpty &&
        cleanCat.toLowerCase() != 'general' &&
        cleanCat.toLowerCase() != 'all') {
      return cleanCat;
    }
    final cleanSub = (product?.subcategory ?? subcategory).trim();
    if (cleanSub.isNotEmpty && cleanSub.toLowerCase() != 'general') {
      return cleanSub;
    }
    final cleanComp = (product?.company ?? company).trim();
    if (cleanComp.isNotEmpty) return cleanComp;
    final words = productName
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty && !RegExp(r'^\d').hasMatch(w))
        .toList();
    return words.isNotEmpty ? words.first : 'Other';
  }

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  static bool _inRange(DateTime d, DateTime? fromDate, DateTime? toDate) {
    final dd = _day(d);
    if (fromDate != null && dd.isBefore(_day(fromDate))) return false;
    if (toDate != null && dd.isAfter(_day(toDate))) return false;
    return true;
  }

  static Map<String, CatalogProduct> _buildCatalogNameIndex() {
    final map = <String, CatalogProduct>{};
    for (final p in OrderCatalogService.allProducts) {
      final clean = p.name.trim().toLowerCase();
      if (clean.isNotEmpty) {
        map.putIfAbsent(clean, () => p);
      }
    }
    return map;
  }

  static CatalogProduct? _resolveCatalogProduct({
    required String productId,
    required String productName,
    required Map<String, CatalogProduct> byNameIndex,
  }) {
    final byId = OrderCatalogService.findProductById(productId);
    if (byId != null) return byId;
    final cleanName = productName.trim().toLowerCase();
    if (cleanName.isNotEmpty) {
      return byNameIndex[cleanName];
    }
    return null;
  }

  static ({Map<String, double> rates, Map<String, double> gsts})
  _indexVoucherPaidItems(
    Iterable<
      ({
        String productId,
        String? variantLabel,
        bool isFree,
        double rate,
        double gstPercent,
      })
    >
    items,
  ) {
    final rates = <String, double>{};
    final gsts = <String, double>{};
    for (final it in items) {
      if (it.isFree) continue;
      final cleanId = it.productId.trim();
      final exactKey =
          '$cleanId::${(it.variantLabel ?? '').trim().toLowerCase()}';
      final baseKey = '$cleanId::';
      if (it.rate > 0) {
        rates[exactKey] = it.rate;
        rates.putIfAbsent(baseKey, () => it.rate);
      }
      if (it.gstPercent > 0) {
        gsts[exactKey] = it.gstPercent;
        gsts.putIfAbsent(baseKey, () => it.gstPercent);
      }
    }
    return (rates: rates, gsts: gsts);
  }

  /// Resolves taxable Sale Rate per unit.
  /// When [preferExplicitOverCatalog] is false (free scheme items), sibling
  /// paid sale rate or catalog sale rate takes strict precedence over any
  /// explicit fallback / MRP so free units always value at Sale Rate.
  static double _resolveSaleRate({
    required String productId,
    String? variantLabel,
    required Map<String, double> sameVoucherPaidRates,
    double explicitSaleRate = 0.0,
    bool preferExplicitOverCatalog = true,
    double fallbackMrp = 0.0,
    CatalogProduct? catalogProduct,
  }) {
    if (preferExplicitOverCatalog && explicitSaleRate > 0) {
      return explicitSaleRate;
    }
    final cleanId = productId.trim();
    final vKey = (variantLabel ?? '').trim().toLowerCase();
    final fromSibling =
        sameVoucherPaidRates['$cleanId::$vKey'] ??
        sameVoucherPaidRates['$cleanId::'];
    if (fromSibling != null && fromSibling > 0) return fromSibling;
    final prod =
        catalogProduct ?? OrderCatalogService.findProductById(productId);
    final resolved = prod?.resolveVariant(prod.variantByLabel(variantLabel));
    if (resolved != null && resolved.rate > 0) return resolved.rate;
    if (explicitSaleRate > 0) return explicitSaleRate;
    if (resolved != null && resolved.mrp > 0) return resolved.mrp;
    return fallbackMrp > 0 ? fallbackMrp : 0.0;
  }

  static double _resolveGstPercent({
    required double explicitGst,
    required String productId,
    String? variantLabel,
    required Map<String, double> sameVoucherPaidGsts,
    CatalogProduct? catalogProduct,
  }) {
    if (explicitGst > 0) return explicitGst.clamp(0.0, 40.0).toDouble();
    final cleanId = productId.trim();
    final vKey = (variantLabel ?? '').trim().toLowerCase();
    final fromSibling =
        sameVoucherPaidGsts['$cleanId::$vKey'] ??
        sameVoucherPaidGsts['$cleanId::'];
    if (fromSibling != null && fromSibling > 0) {
      return fromSibling.clamp(0.0, 40.0).toDouble();
    }
    final prod =
        catalogProduct ?? OrderCatalogService.findProductById(productId);
    final catGst = prod?.gstPercent ?? 0.0;
    return catGst > 0 ? catGst.clamp(0.0, 40.0).toDouble() : 0.0;
  }

  static double _rateWithGst(double taxableRate, double gstPercent) {
    if (taxableRate <= 0) return 0.0;
    final clampedGst = gstPercent.clamp(0.0, 40.0);
    return taxableRate * (1.0 + (clampedGst / 100.0));
  }

  static SchemeCalculationResult calculate({
    required List<SalesBillModel> salesBills,
    required List<SalesOrderModel> salesOrders,
    String? firmFilter,
    String? supplierCompanyFilter,
    String? salesmanFilter,
    DateTime? fromDate,
    DateTime? toDate,
    SchemeSourceFilter sourceFilter = SchemeSourceFilter.allCombined,
    String query = '',
    String Function(String text)? displayFormatter,
  }) {
    final fmtText = displayFormatter ?? (String s) => s;
    final cleanFirm = (firmFilter ?? '').trim();
    final filterByFirm =
        cleanFirm.isNotEmpty && cleanFirm.toLowerCase() != 'all firms';
    final cleanCompany = (supplierCompanyFilter ?? '').trim();
    final filterByCompany =
        cleanCompany.isNotEmpty && cleanCompany.toLowerCase() != 'all companies';
    final cleanSalesman = (salesmanFilter ?? '').trim();
    final filterBySalesman =
        cleanSalesman.isNotEmpty && cleanSalesman.toLowerCase() != 'all salesmen';
    final search = MarathiSearchHelper.prepareQuery(query);

    final activeBills = salesBills
        .where((b) => b.status.trim().toLowerCase() != 'cancelled')
        .toList();
    final billedOrderIds = <String>{
      for (final b in activeBills)
        if ((b.orderId ?? '').trim().isNotEmpty) b.orderId!.trim(),
    };

    final catalogByName = _buildCatalogNameIndex();
    final candidateLines = <SchemeLineRecord>[];

    void addLineIfQualifies(SchemeLineRecord rec) {
      if (rec.discountSchemeAmount <= 0.005 && rec.freeUnits <= 0) return;
      candidateLines.add(rec);
    }

    // 1. Billing schemes (Direct manual bills + Order -> Bill conversions)
    if (sourceFilter != SchemeSourceFilter.salesmanOnly) {
      for (final bill in activeBills) {
        if (filterByFirm &&
            bill.firm.trim().toLowerCase() != cleanFirm.toLowerCase()) {
          continue;
        }
        if (!_inRange(bill.billDate, fromDate, toDate)) continue;

        final paidLookup = _indexVoucherPaidItems(
          bill.items.map(
            (it) => (
              productId: it.productId,
              variantLabel: it.variantLabel,
              isFree: it.isSchemeFree,
              rate: it.rate,
              gstPercent: it.gstPercent,
            ),
          ),
        );

        final salesman = bill.salesmanName.trim().isNotEmpty
            ? bill.salesmanName.trim()
            : (bill.createdBy.trim().isNotEmpty
                ? bill.createdBy.trim()
                : 'Office / Direct');
        final hasOrder = (bill.orderId ?? '').trim().isNotEmpty;
        final subSource = hasOrder
            ? 'Order -> Bill (${(bill.orderNumber ?? '').trim().isNotEmpty ? bill.orderNumber : 'Converted'})'
            : 'Direct Billing';

        for (final item in bill.items) {
          final prod = _resolveCatalogProduct(
            productId: item.productId,
            productName: item.productName,
            byNameIndex: catalogByName,
          );
          final supplierCo = item.company.trim().isNotEmpty
              ? item.company.trim()
              : (prod?.company.trim().isNotEmpty == true
                    ? prod!.company.trim()
                    : 'Other');
          final brand = extractBrand(
            product: prod,
            productName: item.productName,
            category: item.category,
            subcategory: item.subcategory,
            company: supplierCo,
          );
          final qty = item.totalUnits;
          if (qty <= 0) continue;

          if (item.isSchemeFree) {
            final taxableRate = _resolveSaleRate(
              productId: item.productId,
              variantLabel: item.variantLabel,
              sameVoucherPaidRates: paidLookup.rates,
              explicitSaleRate: item.rate,
              preferExplicitOverCatalog: false,
              fallbackMrp: item.mrp,
              catalogProduct: prod,
            );
            final gstPct = _resolveGstPercent(
              explicitGst: item.gstPercent,
              productId: item.productId,
              variantLabel: item.variantLabel,
              sameVoucherPaidGsts: paidLookup.gsts,
              catalogProduct: prod,
            );
            final unitRateWithGst = _rateWithGst(taxableRate, gstPct);
            final freeVal = qty * unitRateWithGst;
            final tag = item.schemeOffer.trim().isNotEmpty
                ? item.schemeOffer.trim()
                : 'Free Qty ($qty UT)';
            addLineIfQualifies(
              SchemeLineRecord(
                sourceChannel: 'Billing',
                subSourceLabel: subSource,
                firm: bill.firm,
                voucherId: bill.id,
                voucherNo: bill.billNumber,
                date: bill.billDate,
                shopId: bill.shopId,
                shopName: bill.shopName,
                routeName: bill.routeName,
                salesmanName: salesman,
                supplierCompany: supplierCo,
                brand: brand,
                productId: item.productId,
                variantLabel: item.variantLabel,
                productName: item.productName,
                displayName: item.tallyBillDisplayName,
                unitsPerCase: item.safeUnitsPerCase,
                paidUnits: 0,
                freeUnits: qty,
                unitRate: unitRateWithGst,
                gstPercent: gstPct,
                discountPercent: 0.0,
                grossAmount: 0.0,
                discountSchemeAmount: 0.0,
                freeGiftValue: freeVal,
                schemeTag: tag,
              ),
            );
            continue;
          }

          if (item.discountPercent > 0.0001) {
            final pct = item.discountPercent.clamp(0.0, 100.0).toDouble();
            final taxableRate = _resolveSaleRate(
              productId: item.productId,
              variantLabel: item.variantLabel,
              sameVoucherPaidRates: paidLookup.rates,
              explicitSaleRate: item.rate,
              catalogProduct: prod,
            );
            final gstPct = _resolveGstPercent(
              explicitGst: item.gstPercent,
              productId: item.productId,
              variantLabel: item.variantLabel,
              sameVoucherPaidGsts: paidLookup.gsts,
              catalogProduct: prod,
            );
            final unitRateWithGst = _rateWithGst(taxableRate, gstPct);
            final grossWithGst = qty * unitRateWithGst;
            final discVal = grossWithGst * (pct / 100.0);
            final tag = OrderItem.formatDiscountPercent(pct);
            addLineIfQualifies(
              SchemeLineRecord(
                sourceChannel: 'Billing',
                subSourceLabel: subSource,
                firm: bill.firm,
                voucherId: bill.id,
                voucherNo: bill.billNumber,
                date: bill.billDate,
                shopId: bill.shopId,
                shopName: bill.shopName,
                routeName: bill.routeName,
                salesmanName: salesman,
                supplierCompany: supplierCo,
                brand: brand,
                productId: item.productId,
                variantLabel: item.variantLabel,
                productName: item.productName,
                displayName: item.tallyBillDisplayName,
                unitsPerCase: item.safeUnitsPerCase,
                paidUnits: qty,
                freeUnits: 0,
                unitRate: unitRateWithGst,
                gstPercent: gstPct,
                discountPercent: pct,
                grossAmount: grossWithGst,
                discountSchemeAmount: discVal,
                freeGiftValue: 0.0,
                schemeTag: item.schemeOffer.trim().isNotEmpty
                    ? '$tag • ${item.schemeOffer.trim()}'
                    : '$tag Disc',
              ),
            );
          }
        }
      }
    }

    // 2. Salesman Order schemes
    if (sourceFilter != SchemeSourceFilter.billingOnly) {
      for (final ord in salesOrders) {
        final statusLower = ord.status.trim().toLowerCase();
        if (statusLower == 'cancelled' || statusLower == 'no order') continue;
        if (sourceFilter == SchemeSourceFilter.allCombined &&
            billedOrderIds.contains(ord.id)) {
          continue;
        }
        if (filterByFirm &&
            ord.firm.trim().toLowerCase() != cleanFirm.toLowerCase()) {
          continue;
        }
        if (!_inRange(ord.orderDate, fromDate, toDate)) continue;

        final paidLookup = _indexVoucherPaidItems(
          ord.items.map(
            (it) => (
              productId: it.productId,
              variantLabel: it.variantLabel,
              isFree: it.isFreeGift,
              rate: it.rate,
              gstPercent: it.gstPercent,
            ),
          ),
        );

        final salesman = ord.salesmanName.trim().isNotEmpty
            ? ord.salesmanName.trim()
            : 'Salesman';
        final subSource = 'Order (${ord.status})';

        for (final item in ord.items) {
          final prod = _resolveCatalogProduct(
            productId: item.productId,
            productName: item.productName,
            byNameIndex: catalogByName,
          );
          final supplierCo = item.company.trim().isNotEmpty
              ? item.company.trim()
              : (prod?.company.trim().isNotEmpty == true
                    ? prod!.company.trim()
                    : 'Other');
          final brand = extractBrand(
            product: prod,
            productName: item.productName,
            category: item.category,
            subcategory: item.subcategory,
            company: supplierCo,
          );
          final qty = item.totalUnits > 0 ? item.totalUnits : item.quantity;
          if (qty <= 0) continue;

          if (item.isFreeGift) {
            final taxableRate = _resolveSaleRate(
              productId: item.productId,
              variantLabel: item.variantLabel,
              sameVoucherPaidRates: paidLookup.rates,
              explicitSaleRate: item.rate,
              preferExplicitOverCatalog: false,
              catalogProduct: prod,
            );
            final gstPct = _resolveGstPercent(
              explicitGst: item.gstPercent,
              productId: item.productId,
              variantLabel: item.variantLabel,
              sameVoucherPaidGsts: paidLookup.gsts,
              catalogProduct: prod,
            );
            final unitRateWithGst = _rateWithGst(taxableRate, gstPct);
            addLineIfQualifies(
              SchemeLineRecord(
                sourceChannel: 'Salesman Order',
                subSourceLabel: subSource,
                firm: ord.firm,
                voucherId: ord.id,
                voucherNo: ord.orderNumber,
                date: ord.orderDate,
                shopId: ord.shopId,
                shopName: ord.shopName,
                routeName: ord.routeName,
                salesmanName: salesman,
                supplierCompany: supplierCo,
                brand: brand,
                productId: item.productId,
                variantLabel: item.variantLabel,
                productName: item.productName,
                displayName: item.displayName,
                unitsPerCase: item.unitsPerCase > 0 ? item.unitsPerCase : 1,
                paidUnits: 0,
                freeUnits: qty,
                unitRate: unitRateWithGst,
                gstPercent: gstPct,
                discountPercent: 0.0,
                grossAmount: 0.0,
                discountSchemeAmount: 0.0,
                freeGiftValue: qty * unitRateWithGst,
                schemeTag: 'Free Gift ($qty UT)',
              ),
            );
            continue;
          }

          final effPct = item.effectiveDiscountPercent;
          if (effPct > 0.0001) {
            final taxableRate = _resolveSaleRate(
              productId: item.productId,
              variantLabel: item.variantLabel,
              sameVoucherPaidRates: paidLookup.rates,
              explicitSaleRate: item.rate,
              catalogProduct: prod,
            );
            final gstPct = _resolveGstPercent(
              explicitGst: item.gstPercent,
              productId: item.productId,
              variantLabel: item.variantLabel,
              sameVoucherPaidGsts: paidLookup.gsts,
              catalogProduct: prod,
            );
            final unitRateWithGst = _rateWithGst(taxableRate, gstPct);
            final grossWithGst = qty * unitRateWithGst;
            final discVal = grossWithGst * (effPct / 100.0);
            addLineIfQualifies(
              SchemeLineRecord(
                sourceChannel: 'Salesman Order',
                subSourceLabel: subSource,
                firm: ord.firm,
                voucherId: ord.id,
                voucherNo: ord.orderNumber,
                date: ord.orderDate,
                shopId: ord.shopId,
                shopName: ord.shopName,
                routeName: ord.routeName,
                salesmanName: salesman,
                supplierCompany: supplierCo,
                brand: brand,
                productId: item.productId,
                variantLabel: item.variantLabel,
                productName: item.productName,
                displayName: item.displayName,
                unitsPerCase: item.unitsPerCase > 0 ? item.unitsPerCase : 1,
                paidUnits: qty,
                freeUnits: 0,
                unitRate: unitRateWithGst,
                gstPercent: gstPct,
                discountPercent: effPct,
                grossAmount: grossWithGst,
                discountSchemeAmount: discVal,
                freeGiftValue: 0.0,
                schemeTag: item.schemeShareSummary.isNotEmpty
                    ? item.schemeShareSummary
                    : '${OrderItem.formatDiscountPercent(effPct)} Disc',
              ),
            );
          }
        }
      }
    }

    // Collect filter dropdown options before applying company/salesman/search filters
    final availableCompanies = <String>{
      for (final l in candidateLines)
        if (l.supplierCompany.trim().isNotEmpty) l.supplierCompany.trim(),
      for (final p in OrderCatalogService.allProducts)
        if (!filterByFirm ||
            p.firm.trim().toLowerCase() == cleanFirm.toLowerCase())
          if (p.company.trim().isNotEmpty) p.company.trim(),
    }.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    final availableSalesmen = <String>{
      for (final l in candidateLines)
        if (l.salesmanName.trim().isNotEmpty) l.salesmanName.trim(),
    }.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    // Apply company, salesman & search filters
    final filteredLines = candidateLines.where((l) {
      if (filterByCompany &&
          l.supplierCompany.trim().toLowerCase() !=
              cleanCompany.toLowerCase()) {
        return false;
      }
      if (filterBySalesman &&
          l.salesmanName.trim().toLowerCase() != cleanSalesman.toLowerCase()) {
        return false;
      }
      if (!search.isEmpty) {
        return search.matchesFields([
          l.voucherNo,
          l.shopName,
          fmtText(l.shopName),
          l.routeName,
          fmtText(l.routeName),
          l.salesmanName,
          l.supplierCompany,
          l.brand,
          l.displayName,
          l.productName,
          l.schemeTag,
          l.subSourceLabel,
        ]);
      }
      return true;
    }).toList()
      ..sort((a, b) {
        final dCmp = b.date.compareTo(a.date);
        if (dCmp != 0) return dCmp;
        final vCmp = b.voucherNo.compareTo(a.voucherNo);
        if (vCmp != 0) return vCmp;
        return a.displayName.compareTo(b.displayName);
      });

    final vouchers = aggregateVouchers(filteredLines);
    final products = aggregateProducts(filteredLines);
    final brands = aggregateBrands(filteredLines);

    final storeIds = <String>{
      for (final l in filteredLines)
        l.shopId.isNotEmpty ? l.shopId : l.shopName,
    };

    int totalPaid = 0;
    int totalFree = 0;
    double totalGross = 0.0;
    double totalDisc = 0.0;
    double totalFreeVal = 0.0;
    double billingScheme = 0.0;
    double salesmanScheme = 0.0;
    for (final l in filteredLines) {
      totalPaid += l.paidUnits;
      totalFree += l.freeUnits;
      totalGross += l.grossAmount;
      totalDisc += l.discountSchemeAmount;
      totalFreeVal += l.freeGiftValue;
      if (l.sourceChannel == 'Billing') {
        billingScheme += l.totalSchemeValue;
      } else {
        salesmanScheme += l.totalSchemeValue;
      }
    }

    return SchemeCalculationResult(
      firmLabel: filterByFirm ? cleanFirm : 'All Firms',
      supplierCompanyLabel: filterByCompany ? cleanCompany : 'All Companies',
      salesmanLabel: filterBySalesman ? cleanSalesman : 'All Salesmen',
      sourceFilter: sourceFilter,
      fromDate: fromDate,
      toDate: toDate,
      availableSupplierCompanies: availableCompanies,
      availableSalesmen: availableSalesmen,
      lines: filteredLines,
      vouchers: vouchers,
      brands: brands,
      products: products,
      totalVouchers: vouchers.length,
      totalStores: storeIds.length,
      totalPaidUnits: totalPaid,
      totalFreeUnits: totalFree,
      totalGrossAmount: totalGross,
      totalDiscountScheme: totalDisc,
      totalFreeGiftValue: totalFreeVal,
      totalBillingScheme: billingScheme,
      totalSalesmanScheme: salesmanScheme,
    );
  }

  static List<SchemeVoucherSummary> aggregateVouchers(
    List<SchemeLineRecord> lines,
  ) {
    final grouped = <String, List<SchemeLineRecord>>{};
    for (final l in lines) {
      grouped.putIfAbsent('${l.sourceChannel}::${l.voucherId}', () => []).add(l);
    }
    final result = <SchemeVoucherSummary>[];
    for (final entry in grouped.entries) {
      final list = entry.value;
      final first = list.first;
      final companies = <String>{for (final l in list) l.supplierCompany}.toList()
        ..sort();
      final brands = <String>{for (final l in list) l.brand}.toList()..sort();
      result.add(
        SchemeVoucherSummary(
          voucherId: first.voucherId,
          voucherNo: first.voucherNo,
          sourceChannel: first.sourceChannel,
          subSourceLabel: first.subSourceLabel,
          firm: first.firm,
          date: first.date,
          shopId: first.shopId,
          shopName: first.shopName,
          routeName: first.routeName,
          salesmanName: first.salesmanName,
          companies: companies,
          brands: brands,
          paidUnits: list.fold(0, (s, l) => s + l.paidUnits),
          freeUnits: list.fold(0, (s, l) => s + l.freeUnits),
          grossAmount: list.fold(0.0, (s, l) => s + l.grossAmount),
          discountSchemeAmount: list.fold(
            0.0,
            (s, l) => s + l.discountSchemeAmount,
          ),
          freeGiftValue: list.fold(0.0, (s, l) => s + l.freeGiftValue),
          totalSchemeValue: list.fold(0.0, (s, l) => s + l.totalSchemeValue),
          lines: list,
        ),
      );
    }
    result.sort((a, b) {
      final dCmp = b.date.compareTo(a.date);
      if (dCmp != 0) return dCmp;
      return b.totalSchemeValue.compareTo(a.totalSchemeValue);
    });
    return result;
  }

  static List<SchemeProductSummary> aggregateProducts(
    List<SchemeLineRecord> lines,
  ) {
    final grouped = <String, List<SchemeLineRecord>>{};
    for (final l in lines) {
      final vKey = (l.variantLabel ?? '').trim().toLowerCase();
      grouped
          .putIfAbsent('${l.productId.trim().toLowerCase()}::$vKey', () => [])
          .add(l);
    }
    final result = <SchemeProductSummary>[];
    for (final entry in grouped.entries) {
      final list = entry.value;
      final first = list.first;
      final voucherKeys = <String>{
        for (final l in list) '${l.sourceChannel}::${l.voucherId}',
      };
      final storeKeys = <String>{
        for (final l in list) l.shopId.isNotEmpty ? l.shopId : l.shopName,
      };
      final paidRates = list.where((l) => l.unitRate > 0).toList();
      final avgRate = paidRates.isEmpty
          ? 0.0
          : paidRates.fold(0.0, (s, l) => s + l.unitRate) / paidRates.length;
      result.add(
        SchemeProductSummary(
          key: entry.key,
          productId: first.productId,
          variantLabel: first.variantLabel,
          displayName: first.displayName,
          brand: first.brand,
          supplierCompany: first.supplierCompany,
          voucherCount: voucherKeys.length,
          storeCount: storeKeys.length,
          paidUnits: list.fold(0, (s, l) => s + l.paidUnits),
          freeUnits: list.fold(0, (s, l) => s + l.freeUnits),
          unitRate: avgRate,
          grossAmount: list.fold(0.0, (s, l) => s + l.grossAmount),
          discountSchemeAmount: list.fold(
            0.0,
            (s, l) => s + l.discountSchemeAmount,
          ),
          freeGiftValue: list.fold(0.0, (s, l) => s + l.freeGiftValue),
          totalSchemeValue: list.fold(0.0, (s, l) => s + l.totalSchemeValue),
          lines: list,
        ),
      );
    }
    result.sort((a, b) {
      final cmp = b.totalSchemeValue.compareTo(a.totalSchemeValue);
      if (cmp != 0) return cmp;
      return a.displayName.compareTo(b.displayName);
    });
    return result;
  }

  static List<SchemeBrandSummary> aggregateBrands(
    List<SchemeLineRecord> lines,
  ) {
    final grouped = <String, List<SchemeLineRecord>>{};
    for (final l in lines) {
      final key =
          '${l.supplierCompany.trim().toLowerCase()}::${l.brand.trim().toLowerCase()}';
      grouped.putIfAbsent(key, () => []).add(l);
    }
    final result = <SchemeBrandSummary>[];
    for (final entry in grouped.entries) {
      final list = entry.value;
      final first = list.first;
      final voucherKeys = <String>{
        for (final l in list) '${l.sourceChannel}::${l.voucherId}',
      };
      final storeKeys = <String>{
        for (final l in list) l.shopId.isNotEmpty ? l.shopId : l.shopName,
      };
      final products = aggregateProducts(list);
      result.add(
        SchemeBrandSummary(
          key: entry.key,
          brand: first.brand,
          supplierCompany: first.supplierCompany,
          voucherCount: voucherKeys.length,
          storeCount: storeKeys.length,
          productCount: products.length,
          paidUnits: list.fold(0, (s, l) => s + l.paidUnits),
          freeUnits: list.fold(0, (s, l) => s + l.freeUnits),
          grossAmount: list.fold(0.0, (s, l) => s + l.grossAmount),
          discountSchemeAmount: list.fold(
            0.0,
            (s, l) => s + l.discountSchemeAmount,
          ),
          freeGiftValue: list.fold(0.0, (s, l) => s + l.freeGiftValue),
          totalSchemeValue: list.fold(0.0, (s, l) => s + l.totalSchemeValue),
          products: products,
          lines: list,
        ),
      );
    }
    result.sort((a, b) {
      final cmp = b.totalSchemeValue.compareTo(a.totalSchemeValue);
      if (cmp != 0) return cmp;
      return a.brand.compareTo(b.brand);
    });
    return result;
  }

  static String formatPeriodLabel(DateTime? fromDate, DateTime? toDate) {
    final df = DateFormat('dd-MMM-yyyy');
    if (fromDate == null && toDate == null) return 'All Dates';
    if (fromDate != null && toDate != null) {
      if (_day(fromDate) == _day(toDate)) return df.format(fromDate);
      return '${df.format(fromDate)} to ${df.format(toDate)}';
    }
    if (fromDate != null) return 'From ${df.format(fromDate)}';
    return 'Up to ${df.format(toDate!)}';
  }

  static String sanitizePdfText(String raw) =>
      raw.replaceAll('₹', 'Rs.').replaceAll('•', '-').replaceAll('→', '->');

  /// Generates a multi-sheet Excel (`.xlsx`) workbook covering Brand-wise,
  /// Product-wise, and Store/Voucher-wise Scheme Calculation.
  static Uint8List buildExcelBytes(
    SchemeCalculationResult result, {
    String? scopedTitle,
    List<SchemeBrandSummary>? brandsOverride,
    List<SchemeProductSummary>? productsOverride,
    List<SchemeLineRecord>? linesOverride,
    String Function(String text)? displayFormatter,
  }) {
    final fmtText = displayFormatter ?? (String s) => s;
    final excel = xl.Excel.createExcel();
    const summarySheetName = 'Brand-wise Summary';
    const productSheetName = 'Product-wise';
    const detailSheetName = 'Store & Bill Detail';

    final defaultSheet = excel.getDefaultSheet();
    if (defaultSheet != null && defaultSheet != summarySheetName) {
      excel.rename(defaultSheet, summarySheetName);
    }

    final summarySheet = excel[summarySheetName];
    final productSheet = excel[productSheetName];
    final detailSheet = excel[detailSheetName];
    excel.setDefaultSheet(summarySheetName);

    final boldStyle = xl.CellStyle(bold: true);
    final df = DateFormat('dd-MMM-yyyy');
    double round2(double v) => double.parse(v.toStringAsFixed(2));

    void writeRow(
      xl.Sheet sheet,
      int rowIndex,
      List<Object?> values, {
      bool isHeader = false,
    }) {
      for (int col = 0; col < values.length; col++) {
        final v = values[col];
        if (v == null) continue;
        final cell = sheet.cell(
          xl.CellIndex.indexByColumnRow(columnIndex: col, rowIndex: rowIndex),
        );
        if (v is int) {
          cell.value = xl.IntCellValue(v);
        } else if (v is num) {
          cell.value = xl.DoubleCellValue(round2(v.toDouble()));
        } else {
          cell.value = xl.TextCellValue(v.toString());
        }
        if (isHeader) cell.cellStyle = boldStyle;
      }
    }

    final brands = brandsOverride ?? result.brands;
    final products = productsOverride ?? result.products;
    final lines = linesOverride ?? result.lines;

    final effPaid = lines.fold(0, (s, l) => s + l.paidUnits);
    final effFree = lines.fold(0, (s, l) => s + l.freeUnits);
    final effGross = lines.fold(0.0, (s, l) => s + l.grossAmount);
    final effDisc = lines.fold(0.0, (s, l) => s + l.discountSchemeAmount);
    final effFreeVal = lines.fold(0.0, (s, l) => s + l.freeGiftValue);
    final effTotalScheme = effDisc + effFreeVal;

    // Sheet 1: Summary & Brand-wise
    int r1 = 0;
    writeRow(summarySheet, r1++, [
      scopedTitle ?? 'SCHEME CALCULATION REPORT',
    ], isHeader: true);
    writeRow(summarySheet, r1++, [
      'Firm:',
      result.firmLabel,
      'Supplier Company:',
      result.supplierCompanyLabel,
      'Period:',
      formatPeriodLabel(result.fromDate, result.toDate),
      'Source:',
      result.sourceFilter.label,
    ]);
    writeRow(summarySheet, r1++, [
      'Total Scheme (Rs.):',
      effTotalScheme,
      'Discount Scheme (Rs.):',
      effDisc,
      'Free Qty Value (Rs.):',
      effFreeVal,
      'Free Units:',
      effFree,
    ], isHeader: true);
    r1++;
    writeRow(summarySheet, r1++, [
      'Brand',
      'Supplier Company',
      'SKUs',
      'Bills / Orders',
      'Stores',
      'Paid Units',
      'Free Units',
      'Gross Sale (Rs.)',
      'Discount Scheme (Rs.)',
      'Free Gift Value (Rs.)',
      'Total Scheme (Rs.)',
      'Scheme %',
    ], isHeader: true);
    for (final b in brands) {
      writeRow(summarySheet, r1++, [
        b.brand,
        b.supplierCompany,
        b.productCount,
        b.voucherCount,
        b.storeCount,
        b.paidUnits,
        b.freeUnits,
        b.grossAmount,
        b.discountSchemeAmount,
        b.freeGiftValue,
        b.totalSchemeValue,
        b.effectiveSchemePercent,
      ]);
    }
    writeRow(summarySheet, r1, [
      'TOTAL',
      '',
      products.length,
      '',
      '',
      effPaid,
      effFree,
      effGross,
      effDisc,
      effFreeVal,
      effTotalScheme,
      effGross + effFreeVal > 0
          ? (effTotalScheme / (effGross + effFreeVal)) * 100.0
          : 0.0,
    ], isHeader: true);

    // Sheet 2: Product-wise
    int r2 = 0;
    writeRow(productSheet, r2++, [
      'Product / SKU',
      'Brand',
      'Supplier Company',
      'Bills / Orders',
      'Stores',
      'Paid Units',
      'Free Units',
      'Avg Rate Incl. GST (Rs.)',
      'Gross Incl. GST (Rs.)',
      'Discount Scheme (Rs.)',
      'Free Gift Value (Rs.)',
      'Total Scheme (Rs.)',
      'Scheme %',
    ], isHeader: true);
    for (final p in products) {
      writeRow(productSheet, r2++, [
        p.displayName,
        p.brand,
        p.supplierCompany,
        p.voucherCount,
        p.storeCount,
        p.paidUnits,
        p.freeUnits,
        p.unitRate,
        p.grossAmount,
        p.discountSchemeAmount,
        p.freeGiftValue,
        p.totalSchemeValue,
        p.effectiveSchemePercent,
      ]);
    }
    writeRow(productSheet, r2, [
      'TOTAL',
      '',
      '',
      '',
      '',
      effPaid,
      effFree,
      null,
      effGross,
      effDisc,
      effFreeVal,
      effTotalScheme,
      null,
    ], isHeader: true);

    // Sheet 3: Line-by-Line Store & Voucher Detail
    int r3 = 0;
    writeRow(detailSheet, r3++, [
      'Date',
      'Firm',
      'Source',
      'Sub-Source',
      'Bill / Order No',
      'Store / Party',
      'Route',
      'Salesman',
      'Supplier Company',
      'Brand',
      'Product / SKU',
      'Scheme Tag',
      'Paid Units',
      'Free Units',
      'Rate Incl. GST (Rs.)',
      'Gross Incl. GST (Rs.)',
      'Disc %',
      'Discount Scheme (Rs.)',
      'Free Gift Value (Rs.)',
      'Total Scheme (Rs.)',
    ], isHeader: true);
    for (final l in lines) {
      writeRow(detailSheet, r3++, [
        df.format(l.date),
        l.firm,
        l.sourceChannel,
        l.subSourceLabel,
        l.voucherNo,
        fmtText(l.shopName),
        fmtText(l.routeName),
        l.salesmanName,
        l.supplierCompany,
        l.brand,
        l.displayName,
        l.schemeTag,
        l.paidUnits,
        l.freeUnits,
        l.unitRate,
        l.grossAmount,
        l.discountPercent,
        l.discountSchemeAmount,
        l.freeGiftValue,
        l.totalSchemeValue,
      ]);
    }

    final encoded = excel.encode();
    return Uint8List.fromList(encoded ?? const <int>[]);
  }

  /// Generates a formatted A4 landscape PDF covering Brand-wise (`Dettol`,
  /// `Durex`, ...), Product-wise, and Store/Voucher Scheme Calculation tables.
  static Future<Uint8List> buildPdfBytes(
    SchemeCalculationResult result, {
    String? scopedTitle,
    List<SchemeBrandSummary>? brandsOverride,
    List<SchemeProductSummary>? productsOverride,
    List<SchemeLineRecord>? linesOverride,
    String Function(String text)? displayFormatter,
  }) async {
    final fmtText = displayFormatter ?? (String s) => s;
    final moneyFmt = NumberFormat('#,##0.00', 'en_IN');
    final df = DateFormat('dd-MMM-yyyy');
    String rs(double v) => 'Rs.${moneyFmt.format(v)}';

    final brands = brandsOverride ?? result.brands;
    final products = productsOverride ?? result.products;
    final lines = linesOverride ?? result.lines;

    final effPaid = lines.fold(0, (s, l) => s + l.paidUnits);
    final effFree = lines.fold(0, (s, l) => s + l.freeUnits);
    final effGross = lines.fold(0.0, (s, l) => s + l.grossAmount);
    final effDisc = lines.fold(0.0, (s, l) => s + l.discountSchemeAmount);
    final effFreeVal = lines.fold(0.0, (s, l) => s + l.freeGiftValue);
    final effTotalScheme = effDisc + effFreeVal;

    pw.Widget cell(
      String text, {
      bool bold = false,
      pw.TextAlign align = pw.TextAlign.left,
      PdfColor? color,
    }) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      child: pw.Text(
        sanitizePdfText(text),
        textAlign: align,
        style: pw.TextStyle(
          fontSize: 7.5,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
          color: color,
        ),
      ),
    );

    pw.Widget sectionTitle(String title) => pw.Padding(
      padding: const pw.EdgeInsets.only(top: 10, bottom: 4),
      child: pw.Text(
        sanitizePdfText(title),
        style: pw.TextStyle(
          fontSize: 10,
          fontWeight: pw.FontWeight.bold,
          color: PdfColors.blueGrey900,
        ),
      ),
    );

    final doc = pw.Document();
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(20),
        header: (ctx) => pw.Container(
          padding: const pw.EdgeInsets.only(bottom: 6),
          decoration: const pw.BoxDecoration(
            border: pw.Border(
              bottom: pw.BorderSide(color: PdfColors.blueGrey700, width: 1),
            ),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    sanitizePdfText(
                      scopedTitle ?? 'SCHEME CALCULATION REPORT',
                    ),
                    style: pw.TextStyle(
                      fontSize: 13,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.blueGrey900,
                    ),
                  ),
                  pw.Text(
                    sanitizePdfText(
                      'Firm: ${result.firmLabel} | Supplier Co: ${result.supplierCompanyLabel} | Period: ${formatPeriodLabel(result.fromDate, result.toDate)} | Source: ${result.sourceFilter.label} | Rate Basis: Sale Rate (Incl. GST)',
                    ),
                    style: const pw.TextStyle(
                      fontSize: 8,
                      color: PdfColors.blueGrey700,
                    ),
                  ),
                ],
              ),
              pw.Text(
                'Page ${ctx.pageNumber} / ${ctx.pagesCount}',
                style: const pw.TextStyle(fontSize: 8),
              ),
            ],
          ),
        ),
        build: (ctx) => [
          pw.Container(
            padding: const pw.EdgeInsets.all(8),
            decoration: pw.BoxDecoration(
              color: PdfColors.grey100,
              border: pw.Border.all(color: PdfColors.grey300),
              borderRadius: pw.BorderRadius.circular(4),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'Total Scheme: ${rs(effTotalScheme)}',
                  style: pw.TextStyle(
                    fontSize: 9.5,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.teal900,
                  ),
                ),
                pw.Text(
                  'Discount Scheme: ${rs(effDisc)}',
                  style: const pw.TextStyle(fontSize: 8.5),
                ),
                pw.Text(
                  'Free Value ($effFree UT): ${rs(effFreeVal)}',
                  style: const pw.TextStyle(fontSize: 8.5),
                ),
                pw.Text(
                  'Paid Sale: ${rs(effGross)} ($effPaid UT)',
                  style: const pw.TextStyle(fontSize: 8.5),
                ),
              ],
            ),
          ),

          if (brands.isNotEmpty) ...[
            sectionTitle('1. Brand-wise Scheme Breakdown (${brands.length})'),
            pw.Table(
              border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
              columnWidths: const {
                0: pw.FlexColumnWidth(2.2),
                1: pw.FlexColumnWidth(1.8),
                2: pw.FlexColumnWidth(0.9),
                3: pw.FlexColumnWidth(0.9),
                4: pw.FlexColumnWidth(1.0),
                5: pw.FlexColumnWidth(1.0),
                6: pw.FlexColumnWidth(1.5),
                7: pw.FlexColumnWidth(1.5),
                8: pw.FlexColumnWidth(1.5),
                9: pw.FlexColumnWidth(1.6),
                10: pw.FlexColumnWidth(0.9),
              },
              children: [
                pw.TableRow(
                  decoration: const pw.BoxDecoration(color: PdfColors.blueGrey800),
                  children: [
                    for (final h in [
                      'Brand',
                      'Company',
                      'SKUs',
                      'Bills',
                      'Paid UT',
                      'Free UT',
                      'Gross Sale',
                      'Disc Scheme',
                      'Free Value',
                      'Total Scheme',
                      'Sch %',
                    ])
                      cell(
                        h,
                        bold: true,
                        color: PdfColors.white,
                        align: h == 'Brand' || h == 'Company'
                            ? pw.TextAlign.left
                            : pw.TextAlign.right,
                      ),
                  ],
                ),
                for (final b in brands)
                  pw.TableRow(
                    children: [
                      cell(b.brand, bold: true),
                      cell(b.supplierCompany),
                      cell('${b.productCount}', align: pw.TextAlign.right),
                      cell('${b.voucherCount}', align: pw.TextAlign.right),
                      cell('${b.paidUnits}', align: pw.TextAlign.right),
                      cell('${b.freeUnits}', align: pw.TextAlign.right),
                      cell(rs(b.grossAmount), align: pw.TextAlign.right),
                      cell(rs(b.discountSchemeAmount), align: pw.TextAlign.right),
                      cell(rs(b.freeGiftValue), align: pw.TextAlign.right),
                      cell(rs(b.totalSchemeValue), bold: true, align: pw.TextAlign.right),
                      cell('${b.effectiveSchemePercent.toStringAsFixed(1)}%', align: pw.TextAlign.right),
                    ],
                  ),
              ],
            ),
          ],

          if (products.isNotEmpty) ...[
            sectionTitle('2. Product-wise Scheme Breakdown (${products.length})'),
            pw.Table(
              border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
              columnWidths: const {
                0: pw.FlexColumnWidth(3.2),
                1: pw.FlexColumnWidth(1.4),
                2: pw.FlexColumnWidth(1.4),
                3: pw.FlexColumnWidth(0.9),
                4: pw.FlexColumnWidth(0.9),
                5: pw.FlexColumnWidth(1.5),
                6: pw.FlexColumnWidth(1.4),
                7: pw.FlexColumnWidth(1.4),
                8: pw.FlexColumnWidth(1.5),
              },
              children: [
                pw.TableRow(
                  decoration: const pw.BoxDecoration(color: PdfColors.teal800),
                  children: [
                    for (final h in [
                      'Product',
                      'Brand',
                      'Company',
                      'Paid UT',
                      'Free UT',
                      'Gross Sale',
                      'Disc Scheme',
                      'Free Value',
                      'Total Scheme',
                    ])
                      cell(
                        h,
                        bold: true,
                        color: PdfColors.white,
                        align: h == 'Product' || h == 'Brand' || h == 'Company'
                            ? pw.TextAlign.left
                            : pw.TextAlign.right,
                      ),
                  ],
                ),
                for (final p in products)
                  pw.TableRow(
                    children: [
                      cell(p.displayName, bold: true),
                      cell(p.brand),
                      cell(p.supplierCompany),
                      cell('${p.paidUnits}', align: pw.TextAlign.right),
                      cell('${p.freeUnits}', align: pw.TextAlign.right),
                      cell(rs(p.grossAmount), align: pw.TextAlign.right),
                      cell(rs(p.discountSchemeAmount), align: pw.TextAlign.right),
                      cell(rs(p.freeGiftValue), align: pw.TextAlign.right),
                      cell(rs(p.totalSchemeValue), bold: true, align: pw.TextAlign.right),
                    ],
                  ),
              ],
            ),
          ],

          if (lines.isNotEmpty) ...[
            sectionTitle('3. Store, Salesman & Bill Detail (${lines.length} lines)'),
            pw.Table(
              border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
              columnWidths: const {
                0: pw.FlexColumnWidth(1.1),
                1: pw.FlexColumnWidth(1.3),
                2: pw.FlexColumnWidth(1.1),
                3: pw.FlexColumnWidth(2.1),
                4: pw.FlexColumnWidth(1.3),
                5: pw.FlexColumnWidth(1.1),
                6: pw.FlexColumnWidth(2.6),
                7: pw.FlexColumnWidth(1.2),
                8: pw.FlexColumnWidth(1.2),
                9: pw.FlexColumnWidth(1.2),
              },
              children: [
                pw.TableRow(
                  decoration: const pw.BoxDecoration(color: PdfColors.blueGrey700),
                  children: [
                    for (final h in [
                      'Date',
                      'Source',
                      'Ref No',
                      'Store',
                      'Salesman',
                      'Brand',
                      'Product',
                      'Disc Sch',
                      'Free Val',
                      'Total Sch',
                    ])
                      cell(
                        h,
                        bold: true,
                        color: PdfColors.white,
                        align: ['Disc Sch', 'Free Val', 'Total Sch'].contains(h)
                            ? pw.TextAlign.right
                            : pw.TextAlign.left,
                      ),
                  ],
                ),
                for (final l in lines)
                  pw.TableRow(
                    children: [
                      cell(df.format(l.date)),
                      cell(l.sourceChannel),
                      cell(l.voucherNo),
                      cell(fmtText(l.shopName)),
                      cell(l.salesmanName),
                      cell(l.brand),
                      cell('${l.displayName} (${l.schemeTag})'),
                      cell(rs(l.discountSchemeAmount), align: pw.TextAlign.right),
                      cell(rs(l.freeGiftValue), align: pw.TextAlign.right),
                      cell(rs(l.totalSchemeValue), bold: true, align: pw.TextAlign.right),
                    ],
                  ),
              ],
            ),
          ],
        ],
      ),
    );
    return doc.save();
  }
}
