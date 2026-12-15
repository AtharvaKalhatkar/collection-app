import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/order_model.dart';
import '../services/order_catalog_service.dart';

/// Launches WhatsApp with a plain-text summary of [order] (Outlet name, Route,
/// Date, and ordered items — with Purva and Manas separated cleanly when mixed)
/// so the salesman can forward it to any contact, with clipboard fallback.
Future<void> shareOrderPlainTextOnWhatsApp(
  BuildContext context,
  SalesOrderModel order,
) => shareOrdersPlainTextOnWhatsApp(context, <SalesOrderModel>[order]);

/// Launches WhatsApp with one combined plain-text summary for [orders] (e.g.
/// split Purva Enterprises & Manas Sales orders booked for the same outlet),
/// keeping Outlet, Route, and Date once at top with separated firm sections.
Future<void> shareOrdersPlainTextOnWhatsApp(
  BuildContext context,
  List<SalesOrderModel> orders,
) async {
  if (orders.isEmpty) return;
  final text = SalesOrderModel.formatPlainShareTextForOrders(
    orders,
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
