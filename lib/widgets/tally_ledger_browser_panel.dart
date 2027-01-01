import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/erp_billing_models.dart';
import '../models/shop_model.dart';
import '../providers/collection_provider.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/theme.dart';
import 'add_party_dialog.dart';
import 'tally_creation_chrome.dart';

class _ResolvedLedgerEntry {
  final String title;
  final String alias;
  final String firm;
  final String groupName;
  final String parentGroup;
  final String subtitle;
  final String gstin;
  final String mobile;
  final double openingBalance;
  final String drCr;
  final TallyLedgerModel? ledger;
  final ShopModel? shop;
  final PurchasePartyModel? supplier;

  const _ResolvedLedgerEntry({
    required this.title,
    required this.alias,
    required this.firm,
    required this.groupName,
    required this.parentGroup,
    required this.subtitle,
    required this.gstin,
    required this.mobile,
    required this.openingBalance,
    required this.drCr,
    this.ledger,
    this.shop,
    this.supplier,
  });
}

/// Interactive Tally Ledgers & Accounting Groups directory inside ERP Master Hub.
///
/// Unifies explicit [TallyLedgerModel] records (all 34 Tally Groups), Sales Outlets
/// (`Sundry Debtors`), and Purchase Suppliers (`Sundry Creditors`) into one searchable
/// Tally-styled master register with one-tap `Ledger Creation` & `Ledger Alteration`.
class TallyLedgerBrowserPanel extends StatefulWidget {
  final ValueNotifier<String>? firmNotifier;

  const TallyLedgerBrowserPanel({super.key, this.firmNotifier});

  @override
  State<TallyLedgerBrowserPanel> createState() =>
      _TallyLedgerBrowserPanelState();
}

class _TallyLedgerBrowserPanelState extends State<TallyLedgerBrowserPanel> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  String _firmFilter = 'All';
  String _groupFilter = 'All Groups';
  String _routeFilter = 'All Routes';

  @override
  void initState() {
    super.initState();
    widget.firmNotifier?.addListener(_onExternalFirmChanged);
  }

  @override
  void didUpdateWidget(covariant TallyLedgerBrowserPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.firmNotifier != widget.firmNotifier) {
      oldWidget.firmNotifier?.removeListener(_onExternalFirmChanged);
      widget.firmNotifier?.addListener(_onExternalFirmChanged);
    }
  }

  void _onExternalFirmChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.firmNotifier?.removeListener(_onExternalFirmChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  List<_ResolvedLedgerEntry> _buildEntries(CollectionProvider provider) {
    final entries = <_ResolvedLedgerEntry>[];
    final linkedShopIds = <String>{};
    final linkedSupplierIds = <String>{};

    for (final l in provider.tallyLedgers) {
      if (l.linkedShopId != null) linkedShopIds.add(l.linkedShopId!);
      if (l.linkedPurchasePartyId != null) {
        linkedSupplierIds.add(l.linkedPurchasePartyId!);
      }
      final parts = <String>[];
      if (l.routeName != null && l.routeName!.isNotEmpty) {
        parts.add('Route: ${provider.formatBillingDisplay(l.routeName!)}');
      }
      if (l.state.isNotEmpty) parts.add(l.state);
      if (l.panNo.isNotEmpty) parts.add('PAN: ${l.panNo}');
      entries.add(
        _ResolvedLedgerEntry(
          title: provider.formatBillingDisplay(l.name),
          alias: provider.formatBillingDisplay(l.alias),
          firm: l.firm,
          groupName: l.groupName,
          parentGroup: TallyLedgerGroups.parentOf(l.groupName),
          subtitle: parts.join(' • '),
          gstin: l.gstin,
          mobile: l.mobileNumber,
          openingBalance: l.openingBalance,
          drCr: l.openingBalanceDrCr,
          ledger: l,
        ),
      );
    }

    for (final shop in provider.allShops) {
      if (linkedShopIds.contains(shop.id)) continue;
      final parts = <String>[
        'Route: ${provider.formatBillingDisplay(shop.routeName)}',
        if (shop.panNo.trim().isNotEmpty) 'PAN: ${shop.panNo.trim()}',
      ];
      entries.add(
        _ResolvedLedgerEntry(
          title: provider.formatBillingDisplay(shop.name),
          alias: '',
          firm: 'Purva Enterprises / Shared Outlets',
          groupName: TallyLedgerGroups.sundryDebtors,
          parentGroup: TallyLedgerGroups.parentOf(
            TallyLedgerGroups.sundryDebtors,
          ),
          subtitle: parts.join(' • '),
          gstin: shop.isGstRegistered ? shop.gstin : '',
          mobile: shop.mobileNumber,
          openingBalance: 0,
          drCr: 'Dr',
          shop: shop,
        ),
      );
    }

    for (final p in provider.purchaseParties) {
      if (linkedSupplierIds.contains(p.id)) continue;
      entries.add(
        _ResolvedLedgerEntry(
          title: provider.formatBillingDisplay(p.name),
          alias: '',
          firm: p.firm,
          groupName: TallyLedgerGroups.sundryCreditors,
          parentGroup: TallyLedgerGroups.parentOf(
            TallyLedgerGroups.sundryCreditors,
          ),
          subtitle: provider.formatBillingDisplay(p.address),
          gstin: p.gstin,
          mobile: p.mobileNumber,
          openingBalance: 0,
          drCr: 'Cr',
          supplier: p,
        ),
      );
    }

    entries.sort((a, b) {
      final g = a.groupName.compareTo(b.groupName);
      if (g != 0) return g;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
    return entries;
  }

  Future<void> _openCreateLedger() async {
    await AddPartyDialog.show(
      context,
      initialFirm:
          widget.firmNotifier?.value ??
          (_firmFilter == 'All' ? 'Purva Enterprises' : _firmFilter),
      allowTypeSwitch: true,
      initialGroupName:
          _groupFilter == 'All Groups' ? null : _groupFilter,
    );
  }

  Future<void> _openAlter(_ResolvedLedgerEntry entry) async {
    await AddPartyDialog.show(
      context,
      initialFirm: entry.firm.contains('Manas')
          ? 'Manas Sales'
          : 'Purva Enterprises',
      allowTypeSwitch: true,
      initialGroupName: entry.groupName,
      existingLedger: entry.ledger,
      existingShop: entry.shop,
      existingSupplier: entry.supplier,
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final allEntries = _buildEntries(provider);

    final activeGroups = <String>{
      'All Groups',
      'Other Groups',
      TallyLedgerGroups.sundryDebtors,
      TallyLedgerGroups.sundryCreditors,
      for (final e in allEntries) e.groupName,
    }.toList();
    final routeNames = <String>{
      for (final route in provider.routes)
        if (route.name.trim().isNotEmpty) route.name,
      for (final e in allEntries)
        if ((e.shop?.routeName ?? e.ledger?.routeName ?? '').trim().isNotEmpty)
          (e.shop?.routeName ?? e.ledger?.routeName)!,
    }.toList()
      ..sort(
        (a, b) => provider
            .formatBillingDisplay(a)
            .toLowerCase()
            .compareTo(provider.formatBillingDisplay(b).toLowerCase()),
      );
    final routeOptions = ['All Routes', ...routeNames];
    final activeRouteFilter = routeOptions.contains(_routeFilter)
        ? _routeFilter
        : 'All Routes';

    final search = MarathiSearchHelper.prepareQuery(_query);
    final filtered = allEntries.where((e) {
      final activeFirm = widget.firmNotifier?.value ?? _firmFilter;
      if (activeFirm != 'All' &&
          !e.firm.toLowerCase().contains(activeFirm.toLowerCase()) &&
          !e.firm.contains('Shared')) {
        return false;
      }
      if (_groupFilter == 'Other Groups') {
        if (e.groupName == TallyLedgerGroups.sundryDebtors ||
            e.groupName == TallyLedgerGroups.sundryCreditors) {
          return false;
        }
      } else if (_groupFilter != 'All Groups' &&
          e.groupName != _groupFilter) {
        return false;
      }
      if (activeRouteFilter != 'All Routes') {
        final entryRoute = e.shop?.routeName ?? e.ledger?.routeName ?? '';
        if (entryRoute != activeRouteFilter) return false;
      }
      if (!search.isEmpty) {
        final rawNames = [
          e.title,
          e.alias,
          e.groupName,
          e.gstin,
          e.mobile,
          e.subtitle,
          e.shop?.name ?? '',
          e.shop?.routeName ?? '',
          e.ledger?.name ?? '',
          e.ledger?.routeName ?? '',
          e.supplier?.name ?? '',
        ];
        if (!search.matchesFields(rawNames)) {
          return false;
        }
      }
      return true;
    }).toList();

    final debtorsCount = allEntries
        .where((e) => e.groupName == TallyLedgerGroups.sundryDebtors)
        .length;
    final creditorsCount = allEntries
        .where((e) => e.groupName == TallyLedgerGroups.sundryCreditors)
        .length;
    final otherCount = allEntries.length - debtorsCount - creditorsCount;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: TallyPalette.fKeyPanelBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: TallyPalette.borderSlate),
          ),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 240,
                child: TextField(
                  key: const ValueKey('ledger_browser_search_field'),
                  controller: _searchCtrl,
                  decoration: const InputDecoration(
                    isDense: true,
                    filled: true,
                    fillColor: Colors.white,
                    prefixIcon: Icon(Icons.search_rounded, size: 18),
                    hintText: 'Search Ledger, GSTIN, Group...',
                    border: OutlineInputBorder(),
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
              ),
              if (widget.firmNotifier == null)
                DropdownButton<String>(
                  value: _firmFilter,
                  items: const [
                    DropdownMenuItem(value: 'All', child: Text('All Firms')),
                    DropdownMenuItem(
                      value: 'Purva Enterprises',
                      child: Text('Purva Enterprises'),
                    ),
                    DropdownMenuItem(
                      value: 'Manas Sales',
                      child: Text('Manas Sales'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _firmFilter = v);
                  },
                ),
              DropdownButton<String>(
                value: activeGroups.contains(_groupFilter)
                    ? _groupFilter
                    : 'All Groups',
                items: activeGroups
                    .map((g) => DropdownMenuItem(value: g, child: Text(g)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _groupFilter = v);
                },
              ),
              DropdownButton<String>(
                key: const ValueKey('ledger_browser_route_filter'),
                value: activeRouteFilter,
                items: routeOptions
                    .map(
                      (route) => DropdownMenuItem(
                        value: route,
                        child: Text(
                          route == 'All Routes'
                              ? route
                              : provider.formatBillingDisplay(route),
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _routeFilter = v);
                },
              ),
              FilledButton.icon(
                key: const ValueKey('ledger_browser_create_btn'),
                style: FilledButton.styleFrom(
                  backgroundColor: TallyPalette.navyHeader,
                ),
                onPressed: _openCreateLedger,
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('Create Ledger'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            _LedgerSummaryBadge(
              label: 'Sundry Debtors (Outlets)',
              count: debtorsCount,
              color: Colors.teal.shade700,
              selected: _groupFilter == TallyLedgerGroups.sundryDebtors,
              onTap: () => setState(
                () => _groupFilter =
                    _groupFilter == TallyLedgerGroups.sundryDebtors
                    ? 'All Groups'
                    : TallyLedgerGroups.sundryDebtors,
              ),
            ),
            _LedgerSummaryBadge(
              label: 'Sundry Creditors (Suppliers)',
              count: creditorsCount,
              color: Colors.indigo.shade700,
              selected: _groupFilter == TallyLedgerGroups.sundryCreditors,
              onTap: () => setState(
                () => _groupFilter =
                    _groupFilter == TallyLedgerGroups.sundryCreditors
                    ? 'All Groups'
                    : TallyLedgerGroups.sundryCreditors,
              ),
            ),
            _LedgerSummaryBadge(
              label: 'Other Groups',
              count: otherCount,
              color: TallyPalette.navyHeader,
              selected: _groupFilter == 'Other Groups',
              onTap: () => setState(
                () => _groupFilter = _groupFilter == 'Other Groups'
                    ? 'All Groups'
                    : 'Other Groups',
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Text(
                    'No ledgers match your filter.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                )
              : Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: TallyPalette.borderSlate),
                  ),
                  child: ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (ctx, idx) {
                      final entry = filtered[idx];
                      final isDebtor =
                          entry.groupName == TallyLedgerGroups.sundryDebtors;
                      final isCreditor =
                          entry.groupName == TallyLedgerGroups.sundryCreditors;
                      final badgeColor = isDebtor
                          ? Colors.teal.shade700
                          : isCreditor
                              ? Colors.indigo.shade700
                              : TallyPalette.navyHeader;

                      return InkWell(
                        onTap: () => _openAlter(entry),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                flex: 4,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            entry.title,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w800,
                                              color: TallyPalette.textDark,
                                            ),
                                          ),
                                        ),
                                        if (entry.alias.isNotEmpty) ...[
                                          const SizedBox(width: 6),
                                          Text(
                                            '(${entry.alias})',
                                            style: const TextStyle(
                                              fontSize: 11,
                                              fontStyle: FontStyle.italic,
                                              color: TallyPalette.textMuted,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    if (entry.subtitle.isNotEmpty ||
                                        entry.mobile.isNotEmpty ||
                                        entry.gstin.isNotEmpty)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 2),
                                        child: Text(
                                          [
                                            if (entry.subtitle.isNotEmpty)
                                              entry.subtitle,
                                            if (entry.gstin.isNotEmpty)
                                              'GSTIN: ${entry.gstin}',
                                            if (entry.mobile.isNotEmpty)
                                              'Mob: ${entry.mobile}',
                                          ].join(' • '),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: TallyPalette.textMuted,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                flex: 2,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: badgeColor.withValues(alpha: 0.1),
                                    border: Border.all(
                                      color: badgeColor.withValues(alpha: 0.35),
                                    ),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    '${entry.groupName} (${entry.parentGroup})',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: badgeColor,
                                    ),
                                  ),
                                ),
                              ),
                              if (entry.openingBalance != 0) ...[
                                const SizedBox(width: 10),
                                Text(
                                  '₹${entry.openingBalance.toStringAsFixed(0)} ${entry.drCr}',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                    color: TallyPalette.textDark,
                                  ),
                                ),
                              ],
                              const SizedBox(width: 8),
                              OutlinedButton(
                                onPressed: () => _openAlter(entry),
                                style: OutlinedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                ),
                                child: const Text(
                                  'Alter',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}

class _LedgerSummaryBadge extends StatelessWidget {
  final String label;
  final int count;
  final Color color;
  final bool selected;
  final VoidCallback? onTap;

  const _LedgerSummaryBadge({
    required this.label,
    required this.count,
    required this.color,
    this.selected = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final badge = AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: selected ? 0.18 : 0.08),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: color.withValues(alpha: selected ? 0.75 : 0.25),
          width: selected ? 1.4 : 1,
        ),
      ),
      child: Text(
        '$label: $count',
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
    if (onTap == null) return badge;
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: badge,
    );
  }
}
