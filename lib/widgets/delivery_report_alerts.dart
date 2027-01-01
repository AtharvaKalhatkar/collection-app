import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/cash_handover_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../utils/currency_formatter.dart';

/// Synced report inbox on the phone dashboard. Does not claim background push.
class DeliveryReportAlerts extends StatefulWidget {
  const DeliveryReportAlerts({super.key});
  @override
  State<DeliveryReportAlerts> createState() => _DeliveryReportAlertsState();
}

class _DeliveryReportAlertsState extends State<DeliveryReportAlerts> {
  final _seen = <String>{};
  Set<String>? _known;
  String? _userId;
  String _key(CashHandoverModel h) =>
      '${h.id}:${h.createdAt.toIso8601String()}';
  Future<void> _load(String id) async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted && _userId == id)
      setState(
        () => _seen.addAll(
          prefs.getStringList('delivery_reports_seen_$id') ?? [],
        ),
      );
  }

  Future<void> _read(CashHandoverModel h) async {
    setState(() => _seen.add(_key(h)));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('delivery_reports_seen_$_userId', _seen.toList());
    if (mounted)
      await showDialog<void>(
        context: context,
        builder: (_) => DeliveryReportDetails(report: h),
      );
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().currentUser;
    if (user?.isSuperAdmin != true) return const SizedBox.shrink();
    if (_userId != user!.id) {
      _userId = user.id;
      _known = null;
      _seen.clear();
      _load(user.id);
    }
    final reports =
        context
            .watch<CollectionProvider>()
            .cashHandovers
            .where((h) => h.deliveryBills.isNotEmpty)
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final keys = reports.map(_key).toSet();
    if (_known != null) {
      final fresh = reports
          .where((h) => !_known!.contains(_key(h)) && !_seen.contains(_key(h)))
          .toList();
      if (fresh.isNotEmpty) {
        final latest = fresh.first;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              context.read<AuthProvider>().currentUser?.id != _userId)
            return;
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(
              content: Text(
                '${latest.salesmanName} submitted the delivery report${latest.vehicleNo.isEmpty ? '' : ' • ${latest.vehicleNo}'}',
              ),
              action: SnackBarAction(
                label: 'View report',
                onPressed: () => _read(latest),
              ),
            ),
          );
        });
      }
    }
    _known = keys;
    final unread = reports.where((h) => !_seen.contains(_key(h))).length;
    return IconButton(
      key: const ValueKey('delivery_report_alerts'),
      tooltip: 'Delivery reports ($unread unread)',
      icon: Badge(
        isLabelVisible: unread > 0,
        label: Text('$unread'),
        child: const Icon(Icons.assignment_turned_in_outlined),
      ),
      onPressed: () => showDialog<void>(
        context: context,
        builder: (ctx) => Dialog.fullscreen(
          child: Scaffold(
            appBar: AppBar(
              title: const Text('Delivery reports'),
              leading: IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(ctx),
              ),
            ),
            body: reports.isEmpty
                ? const Center(
                    child: Text(
                      'New driver reports will appear here after syncing.',
                    ),
                  )
                : ListView.builder(
                    itemCount: reports.length,
                    itemBuilder: (_, i) {
                      final h = reports[i];
                      final delivered = h.deliveryBills
                          .where((b) => b['deliveryResult'] == 'Delivered')
                          .length;
                      final pending = h.deliveryBills
                          .where(
                            (b) => b['deliveryResult'] == 'Pending delivery',
                          )
                          .length;
                      return ListTile(
                        leading: const Icon(Icons.local_shipping_outlined),
                        title: Text(
                          '${h.salesmanName} submitted the delivery report',
                        ),
                        subtitle: Text(
                          '${h.vehicleNo.isEmpty ? 'Delivery run' : h.vehicleNo} • ${DateFormat('dd MMM, HH:mm').format(h.createdAt)}\n$delivered delivered • $pending pending • Cash ${CurrencyFormatter.format(h.totalCounted)}',
                        ),
                        isThreeLine: true,
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _read(h),
                      );
                    },
                  ),
          ),
        ),
      ),
    );
  }
}

class DeliveryReportDetails extends StatelessWidget {
  const DeliveryReportDetails({super.key, required this.report});
  final CashHandoverModel report;
  @override
  Widget build(BuildContext context) {
    final h = report;
    final totals = <String, double>{};
    for (final r in h.deliveryReceipts) {
      final mode = r['paymentMode']?.toString() ?? 'Other';
      totals[mode] =
          (totals[mode] ?? 0) + ((r['amount'] as num?)?.toDouble() ?? 0);
    }
    return Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Submitted delivery report'),
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.pop(context),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              '${h.salesmanName} • ${h.vehicleNo}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text(
              'Run: ${DateFormat('dd MMM yyyy').format(h.date)} • Submitted: ${DateFormat('dd MMM yyyy, HH:mm').format(h.createdAt)}',
            ),
            const SizedBox(height: 12),
            Text(
              'Expected cash: ${CurrencyFormatter.format(h.totalExpected)}\nSubmitted cash: ${CurrencyFormatter.format(h.totalCounted)}\nCash difference: ${CurrencyFormatter.format(h.variance)}',
            ),
            const Text(
              'Cash shortage responsibility is assigned separately during office cash verification.',
            ),
            const Divider(),
            Text(
              'Deliveries (${h.deliveryBills.length})',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Text(
              'Snapshot at submission. Reassigning a pending bill does not change this report.',
            ),
            for (final b in h.deliveryBills)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('#${b['billNumber']} • ${b['shopName']}'),
                subtitle: Text('${b['businessName']} • ${b['deliveryResult']}'),
                trailing: Text(
                  CurrencyFormatter.format(
                    (b['amount'] as num?)?.toDouble() ?? 0,
                  ),
                ),
              ),
            const Divider(),
            Text(
              'Collections by ${h.salesmanName}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            for (final t in totals.entries)
              Text('${t.key}: ${CurrencyFormatter.format(t.value)}'),
            for (final r in h.deliveryReceipts)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('#${r['billNumber']} • ${r['shopName']}'),
                subtitle: Text('${r['businessName']} • ${r['paymentMode']}'),
                trailing: Text(
                  CurrencyFormatter.format(
                    (r['amount'] as num?)?.toDouble() ?? 0,
                  ),
                ),
              ),
            if (h.deliveryReceipts.isEmpty)
              const Text(
                'No collections recorded by this person for this report.',
              ),
          ],
        ),
      ),
    );
  }
}
