import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/order_model.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';

String _resolveOrderShopAddress(
  BuildContext context,
  List<SalesOrderModel> orders, {
  String? explicitAddress,
}) {
  final direct = (explicitAddress ?? '').trim();
  if (direct.isNotEmpty) return direct;
  for (final ord in orders) {
    if (ord.shopAddress.trim().isNotEmpty) return ord.shopAddress.trim();
  }
  try {
    final shops = Provider.of<CollectionProvider>(
      context,
      listen: false,
    ).allShops;
    final first = orders.first;
    final targetId = first.shopId.trim().toLowerCase();
    final targetName = first.shopName.trim().toLowerCase();
    for (final s in shops) {
      if (targetId.isNotEmpty && s.id.trim().toLowerCase() == targetId) {
        if (s.address.trim().isNotEmpty) return s.address.trim();
      }
    }
    for (final s in shops) {
      if (targetName.isNotEmpty && s.name.trim().toLowerCase() == targetName) {
        if (s.address.trim().isNotEmpty) return s.address.trim();
      }
    }
  } catch (_) {}
  return '';
}

String _stripFirmOrderSuffix(String rawOrderNo) {
  final s = rawOrderNo.trim();
  for (final suffix in const ['-P', '-M', '-p', '-m']) {
    if (s.endsWith(suffix)) {
      return s.substring(0, s.length - suffix.length);
    }
  }
  return s;
}

/// Launches WhatsApp with one combined clean plain-text summary for [order]
/// plus any matching same-day paired firm order for the same outlet (e.g.
/// Purva Enterprises first and Manas Sales second), showing only quantities and
/// any salesman-given schemes/rates without noisy catalog prices.
Future<void> shareOrderCleanOnWhatsApp(
  BuildContext context,
  SalesOrderModel order,
) async {
  List<SalesOrderModel> orders = <SalesOrderModel>[order];
  if (!order.isNoOrder && !order.isCancelled) {
    try {
      final allOrders = Provider.of<CollectionProvider>(
        context,
        listen: false,
      ).salesOrders;
      final baseNo = _stripFirmOrderSuffix(order.orderNumber);
      final seenFirms = <String>{order.firm};
      final paired = <SalesOrderModel>[];

      for (final o in allOrders) {
        if (o.id == order.id || o.isNoOrder || o.isCancelled) continue;
        if (o.shopId != order.shopId) continue;
        if (o.orderDate.year != order.orderDate.year ||
            o.orderDate.month != order.orderDate.month ||
            o.orderDate.day != order.orderDate.day) {
          continue;
        }
        final sameSplitNo =
            baseNo.isNotEmpty && _stripFirmOrderSuffix(o.orderNumber) == baseNo;
        if (sameSplitNo || !seenFirms.contains(o.firm)) {
          seenFirms.add(o.firm);
          paired.add(o);
        }
      }
      if (paired.isNotEmpty) {
        orders = <SalesOrderModel>[order, ...paired];
      }
    } catch (_) {}
  }
  await shareOrdersPlainTextOnWhatsApp(
    context,
    orders,
    shopAddress: order.shopAddress,
  );
}

/// Launches WhatsApp with a plain-text summary of [order] (Outlet name, Route,
/// Address, Date, and ordered items — with Purva first and Manas second if
/// any) so the salesman can forward it to any contact, with clipboard fallback.
Future<void> shareOrderPlainTextOnWhatsApp(
  BuildContext context,
  SalesOrderModel order, {
  String? shopAddress,
}) => shareOrdersPlainTextOnWhatsApp(
  context,
  <SalesOrderModel>[order],
  shopAddress: shopAddress,
);

/// Launches WhatsApp with one combined plain-text summary for [orders] (e.g.
/// split Purva Enterprises & Manas Sales orders booked for the same outlet),
/// keeping Outlet, Route, Address, and Date once at top with Purva first and
/// Manas second.
Future<void> shareOrdersPlainTextOnWhatsApp(
  BuildContext context,
  List<SalesOrderModel> orders, {
  String? shopAddress,
}) async {
  if (orders.isEmpty) return;
  final resolvedAddress = _resolveOrderShopAddress(
    context,
    orders,
    explicitAddress: shopAddress,
  );
  final text = SalesOrderModel.formatPlainShareTextForOrders(
    orders,
    shopAddress: resolvedAddress,
    resolveCatalogFirm: (item) =>
        OrderCatalogService.findProductById(item.productId)?.firm,
  );
  final whatsappUrl = Uri.parse(
    'https://api.whatsapp.com/send?text=${Uri.encodeComponent(text)}',
  );

  bool launched = false;
  try {
    launched = await launchUrl(
      whatsappUrl,
      mode: LaunchMode.externalApplication,
    );
  } catch (_) {
    launched = false;
  }

  if (!launched) {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Order text copied to clipboard! Paste in WhatsApp.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }
}
