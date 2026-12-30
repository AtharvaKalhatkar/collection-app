import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:intl/intl.dart';
import 'package:excel/excel.dart' as xl;
import '../providers/collection_provider.dart';
import '../models/route_model.dart';
import '../models/shop_model.dart';
import '../utils/currency_formatter.dart';
import '../utils/theme.dart';
import '../utils/file_download/file_download.dart';
import 'add_route_dialog.dart';
import 'add_shop_screen.dart';
import 'make_collection_screen.dart';
import 'send_reminder_dialog.dart';
import 'package:flutter/services.dart';
import '../utils/firm_details.dart';
import '../services/location_service.dart';
import '../services/location_tracking_service.dart';
import '../utils/shop_proximity_helper.dart';
import '../utils/marathi_search_helper.dart';
import '../widgets/tally_sync_dialog.dart';
import '../widgets/clean_ui.dart';
import '../widgets/collection_outlet_map_card.dart';
import '../widgets/nearby_proximity_trigger.dart';
import '../widgets/store_photo_thumbnail.dart';
import '../providers/auth_provider.dart';

class RoutesShopsScreen extends StatefulWidget {
  final VoidCallback? onBackToOverview;

  const RoutesShopsScreen({super.key, this.onBackToOverview});

  @override
  State<RoutesShopsScreen> createState() => _RoutesShopsScreenState();
}

class _RoutesShopsScreenState extends State<RoutesShopsScreen> {
  String? _selectedRouteId;
  String? _selectedShopId;
  String _shopSearch = '';
  int _collectionViewTab = 0; // 0 = Outlets (Pending Due Only), 1 = Maps (Pending Only)

  Future<void> _syncOutlets(CollectionProvider provider) async {
    final ok = await provider.syncAllWithCloud(
      notify: true,
      syncShopsAndRoutes: true,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Synced ${provider.shops.length} outlets'
              : 'Offline — showing ${provider.shops.length} saved outlets',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        LocationTrackingService().ensureFreshPosition();
      }
    });
  }

  Future<void> _exportOutletsToExcel(CollectionProvider provider) async {
    try {
      final excel = xl.Excel.createExcel();
      final defaultSheet = excel.getDefaultSheet() ?? 'Sheet1';
      final outletSheet = excel['Outlets'];
      excel.setDefaultSheet('Outlets');
      if (defaultSheet != 'Outlets') {
        excel.delete(defaultSheet);
      }

      // Setup professional column widths for Outlets
      final outletColWidths = <int, double>{
        0: 8.0, // Sr No
        1: 34.0, // Outlet / Store Name
        2: 20.0, // Beat Route
        3: 16.0, // Mobile Number
        4: 32.0, // Address
        5: 22.0, // Owner / Contact Person
        6: 45.0, // Google Maps URL
        7: 14.0, // Latitude
        8: 14.0, // Longitude
        9: 18.0, // Registration Date
      };
      outletColWidths.forEach((col, w) => outletSheet.setColumnWidth(col, w));

      // Executive Header Style
      final headerStyle = xl.CellStyle(
        bold: true,
        fontColorHex: xl.ExcelColor.fromHexString('#FFFFFF'),
        backgroundColorHex: xl.ExcelColor.fromHexString('#1E293B'),
        horizontalAlign: xl.HorizontalAlign.Center,
        verticalAlign: xl.VerticalAlign.Center,
        topBorder: xl.Border(
          borderStyle: xl.BorderStyle.Thin,
          borderColorHex: xl.ExcelColor.fromHexString('#0F172A'),
        ),
        bottomBorder: xl.Border(
          borderStyle: xl.BorderStyle.Medium,
          borderColorHex: xl.ExcelColor.fromHexString('#0F172A'),
        ),
      );

      final thinBorder = xl.Border(
        borderStyle: xl.BorderStyle.Thin,
        borderColorHex: xl.ExcelColor.fromHexString('#E2E8F0'),
      );

      final outletHeaders = [
        'Sr No',
        'Outlet / Store Name',
        'Beat Route',
        'Mobile Number',
        'Address',
        'Owner / Contact Person',
        'Google Maps URL',
        'Latitude',
        'Longitude',
        'Registration Date',
      ];

      for (int c = 0; c < outletHeaders.length; c++) {
        final cell = outletSheet.cell(
          xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0),
        );
        cell.value = xl.TextCellValue(outletHeaders[c]);
        cell.cellStyle = headerStyle;
      }

      final shops = provider.shops;
      for (int i = 0; i < shops.length; i++) {
        final s = shops[i];
        final mapsUrl = s.mapsUrl ?? '';
        final isEven = (i % 2 == 0);
        final rowBg = isEven
            ? xl.ExcelColor.fromHexString('#FFFFFF')
            : xl.ExcelColor.fromHexString('#F8FAFC');

        final rowValues = <xl.CellValue>[
          xl.IntCellValue(i + 1),
          xl.TextCellValue(s.name),
          xl.TextCellValue(s.routeName),
          xl.TextCellValue(s.mobileNumber),
          xl.TextCellValue(s.address),
          xl.TextCellValue(s.ownerName ?? ''),
          xl.TextCellValue(mapsUrl),
          xl.TextCellValue(s.latitude?.toString() ?? ''),
          xl.TextCellValue(s.longitude?.toString() ?? ''),
          xl.TextCellValue(DateFormat('yyyy-MM-dd').format(s.createdAt)),
        ];

        for (int c = 0; c < rowValues.length; c++) {
          final cell = outletSheet.cell(
            xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: i + 1),
          );
          cell.value = rowValues[c];
          final isCenter = (c == 0 || c == 3 || c == 7 || c == 8 || c == 9);
          cell.cellStyle = xl.CellStyle(
            horizontalAlign: isCenter
                ? xl.HorizontalAlign.Center
                : xl.HorizontalAlign.Left,
            verticalAlign: xl.VerticalAlign.Center,
            backgroundColorHex: rowBg,
            bottomBorder: thinBorder,
          );
        }
      }

      final routeSheet = excel['Routes'];
      final routeColWidths = <int, double>{
        0: 8.0, // Sr No
        1: 24.0, // Route Name
        2: 36.0, // Description / Areas
        3: 14.0, // Priority
        4: 16.0, // Total Outlets
      };
      routeColWidths.forEach((col, w) => routeSheet.setColumnWidth(col, w));

      final routeHeaders = [
        'Sr No',
        'Route Name',
        'Description / Areas',
        'Priority',
        'Total Outlets',
      ];

      for (int c = 0; c < routeHeaders.length; c++) {
        final cell = routeSheet.cell(
          xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0),
        );
        cell.value = xl.TextCellValue(routeHeaders[c]);
        cell.cellStyle = headerStyle;
      }

      final routes = provider.routes;
      for (int i = 0; i < routes.length; i++) {
        final r = routes[i];
        final count = provider.getShopsForRoute(r.id).length;
        final isEven = (i % 2 == 0);
        final rowBg = isEven
            ? xl.ExcelColor.fromHexString('#FFFFFF')
            : xl.ExcelColor.fromHexString('#F8FAFC');

        final rowValues = <xl.CellValue>[
          xl.IntCellValue(i + 1),
          xl.TextCellValue(r.name),
          xl.TextCellValue(r.description ?? ''),
          xl.IntCellValue(r.priority),
          xl.IntCellValue(count),
        ];

        for (int c = 0; c < rowValues.length; c++) {
          final cell = routeSheet.cell(
            xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: i + 1),
          );
          cell.value = rowValues[c];
          final isCenter = (c == 0 || c == 3 || c == 4);
          cell.cellStyle = xl.CellStyle(
            horizontalAlign: isCenter
                ? xl.HorizontalAlign.Center
                : xl.HorizontalAlign.Left,
            verticalAlign: xl.VerticalAlign.Center,
            backgroundColorHex: rowBg,
            bottomBorder: thinBorder,
          );
        }
      }

      final bytes = excel.encode();
      if (bytes != null) {
        await downloadFile(
          bytes: bytes,
          fileName: 'Registered_Outlets_and_Routes.xlsx',
          mimeType:
              'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        );

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Row(
                children: [
                  Icon(
                    Icons.table_view_outlined,
                    color: Colors.white,
                    size: 20,
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Excel file "Registered_Outlets_and_Routes.xlsx" downloaded!',
                    ),
                  ),
                ],
              ),
              backgroundColor: Color(0xFF10B981),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to export Excel: $e'),
            backgroundColor: AppTheme.error,
          ),
        );
      }
    }
  }

  Future<void> _confirmAndDeleteShop(ShopModel shop) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Outlet?'),
        content: Text(
          'Are you sure you want to delete "${shop.name}"?\nThis cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await context.read<CollectionProvider>().deleteShop(shop.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Store "${shop.name}" deleted'),
            backgroundColor: AppTheme.error,
          ),
        );
      }
    }
  }

  Future<void> _showAddLocationDialog(
    BuildContext context,
    ShopModel shop,
  ) async {
    final locCtrl = TextEditingController(
      text: shop.locationUrl ?? (shop.mapsUrl ?? ''),
    );
    double? tempLat = shop.latitude;
    double? tempLng = shop.longitude;
    bool isDetecting = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            title: Row(
              children: [
                const Icon(
                  Icons.add_location_alt_outlined,
                  color: AppTheme.secondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    shop.hasLocation
                        ? 'Update Location: ${shop.name}'
                        : 'Set Location: ${shop.name}',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Add a Google Maps link or capture GPS coordinates so you can easily locate or share this store.',
                    style: TextStyle(fontSize: 12.5, color: Colors.blueGrey),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: locCtrl,
                    decoration: InputDecoration(
                      labelText: 'Google Maps Link / Coords',
                      hintText: 'https://maps.google.com/?q=... or 18.75,73.85',
                      prefixIcon: const Icon(Icons.link, size: 20),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: isDetecting
                        ? null
                        : () async {
                            setDialogState(() => isDetecting = true);
                            final fix =
                                await LocationService.getCurrentLocationWithStatus();
                            setDialogState(() => isDetecting = false);
                            if (fix.hasLocation) {
                              tempLat = fix.latitude;
                              tempLng = fix.longitude;
                              locCtrl.text = LocationService.buildMapsUrl(
                                fix.latitude!,
                                fix.longitude!,
                              );
                            } else {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      fix.errorMessage ??
                                          'Could not fetch GPS. Please enter maps link manually.',
                                    ),
                                    behavior: SnackBarBehavior.floating,
                                  ),
                                );
                              }
                            }
                          },
                    icon: isDetecting
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.my_location, size: 16),
                    label: Text(
                      isDetecting
                          ? 'Detecting GPS...'
                          : 'Use Current GPS Location',
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                ),
                onPressed: () async {
                  final text = locCtrl.text.trim();
                  await context.read<CollectionProvider>().updateShopLocation(
                    shop.id,
                    locationUrl: text.isNotEmpty ? text : null,
                    latitude: tempLat,
                    longitude: tempLng,
                  );
                  if (ctx.mounted) {
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Location saved for "${shop.name}"!'),
                        backgroundColor: const Color(0xFF10B981),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
                child: const Text(
                  'Save Location',
                  style: TextStyle(color: Colors.white),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _shareShopLocation(ShopModel shop) async {
    final url = shop.mapsUrl;
    if (url == null || url.isEmpty) {
      _showAddLocationDialog(context, shop);
      return;
    }

    final lines = <String>[
      shop.name,
      if (shop.address.trim().isNotEmpty) 'Address: ${shop.address.trim()}',
      if (shop.mobileNumber.trim().isNotEmpty)
        'Mobile: ${shop.mobileNumber.trim()}',
      'Google Maps: $url',
    ];
    final shareText = lines.join('\n');

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF10B981).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.location_on,
                    color: Color(0xFF10B981),
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        shop.name,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (shop.address.isNotEmpty) shop.address,
                          if (shop.mobileNumber.isNotEmpty) shop.mobileNumber,
                        ].join(' • '),
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.blueGrey.shade600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(ctx),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.border),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.map_outlined,
                    size: 18,
                    color: Colors.blueGrey,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      url,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.primary,
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            // Primary Share on WhatsApp button
            ElevatedButton.icon(
              onPressed: () async {
                Navigator.pop(ctx);
                final waUrl =
                    'https://api.whatsapp.com/send?text=${Uri.encodeComponent(shareText)}';
                await launchUrl(
                  Uri.parse(waUrl),
                  mode: LaunchMode.externalApplication,
                );
              },
              icon: const Icon(Icons.share, size: 18),
              label: const Text(
                'Share Location on WhatsApp',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF25D366),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      launchUrl(
                        Uri.parse(url),
                        mode: LaunchMode.externalApplication,
                      );
                    },
                    icon: const Icon(Icons.open_in_new, size: 16),
                    label: const Text('Open Maps'),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await Clipboard.setData(ClipboardData(text: url));
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Maps link copied to clipboard!'),
                            backgroundColor: Color(0xFF10B981),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.copy, size: 16),
                    label: const Text('Copy Link'),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 8),
            // Edit or Delete Location Options
            Row(
              children: [
                Expanded(
                  child: TextButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _showAddLocationDialog(context, shop);
                    },
                    icon: const Icon(
                      Icons.edit_location_alt_outlined,
                      size: 16,
                      color: AppTheme.primary,
                    ),
                    label: const Text(
                      'Edit Location',
                      style: TextStyle(
                        color: AppTheme.primary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: TextButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _confirmAndDeleteLocation(shop);
                    },
                    icon: const Icon(
                      Icons.delete_outline,
                      size: 16,
                      color: Colors.red,
                    ),
                    label: const Text(
                      'Delete Location',
                      style: TextStyle(
                        color: Colors.red,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmAndDeleteLocation(ShopModel shop) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Location?'),
        content: Text('Remove saved Google Maps location for "${shop.name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      await context.read<CollectionProvider>().deleteShopLocation(shop.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Location deleted for "${shop.name}"'),
          backgroundColor: Colors.red.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _openReorderDialog(BuildContext context, CollectionProvider provider) {
    final routes = provider.routes;
    if (routes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No routes available to reorder.')),
      );
      return;
    }

    String activeRouteId =
        (_selectedRouteId != null && _selectedRouteId != 'all')
        ? _selectedRouteId!
        : routes.first.id;

    List<ShopModel> routeShops = List<ShopModel>.from(
      provider.getShopsForRoute(activeRouteId),
    );

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) {
          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: AppTheme.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.low_priority_rounded,
                    color: AppTheme.primary,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                const Text(
                  'Reorder Outlets',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
                ),
              ],
            ),
            content: SizedBox(
              width: double.maxFinite,
              height: 480,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.grey.shade300),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: activeRouteId,
                        isExpanded: true,
                        items: routes
                            .map(
                              (r) => DropdownMenuItem(
                                value: r.id,
                                child: Text(
                                  r.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (newRId) {
                          if (newRId != null) {
                            setDlgState(() {
                              activeRouteId = newRId;
                              routeShops = List<ShopModel>.from(
                                provider.getShopsForRoute(activeRouteId),
                              );
                            });
                          }
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '${routeShops.length} Outlets • Drag handle to change sequence',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Colors.blueGrey.shade600,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: routeShops.isEmpty
                        ? const Center(child: Text('No outlets in this route.'))
                        : Theme(
                            data: Theme.of(
                              context,
                            ).copyWith(canvasColor: Colors.transparent),
                            child: ReorderableListView.builder(
                              itemCount: routeShops.length,
                              // ignore: deprecated_member_use
                              onReorder: (oldIndex, newIndex) {
                                setDlgState(() {
                                  if (newIndex > oldIndex) newIndex -= 1;
                                  final item = routeShops.removeAt(oldIndex);
                                  routeShops.insert(newIndex, item);
                                });
                              },
                              itemBuilder: (context, index) {
                                final s = routeShops[index];
                                return Card(
                                  key: ValueKey(s.id),
                                  margin: const EdgeInsets.symmetric(
                                    vertical: 3,
                                  ),
                                  elevation: 1,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                    side: BorderSide(
                                      color: Colors.grey.shade200,
                                    ),
                                  ),
                                  child: ListTile(
                                    dense: true,
                                    leading: CircleAvatar(
                                      radius: 13,
                                      backgroundColor: AppTheme.primary
                                          .withValues(alpha: 0.12),
                                      foregroundColor: AppTheme.primary,
                                      child: Text(
                                        '${index + 1}',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                    title: Text(
                                      s.name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    subtitle: s.address.isNotEmpty
                                        ? Text(
                                            s.address,
                                            style: const TextStyle(
                                              fontSize: 11,
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                          )
                                        : null,
                                    trailing: const Icon(
                                      Icons.drag_indicator,
                                      color: Colors.grey,
                                      size: 20,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                ),
                onPressed: () async {
                  final orderedIds = routeShops.map((s) => s.id).toList();
                  await provider.reorderShopsForRoute(
                    activeRouteId,
                    orderedIds,
                  );
                  if (ctx.mounted) {
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Outlet sequence saved successfully!'),
                        backgroundColor: Color(0xFF10B981),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
                child: const Text('Save Order'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final currentUser = context.watch<AuthProvider>().currentUser;
    final routes = provider.routes;

    final isAllRoutes =
        _selectedRouteId == null ||
        _selectedRouteId == 'all' ||
        !routes.any((r) => r.id == _selectedRouteId);

    final selectedRoute = isAllRoutes
        ? RouteModel(id: 'all', name: 'All Routes')
        : routes.firstWhere(
            (r) => r.id == _selectedRouteId,
            orElse: () => routes.isNotEmpty
                ? routes.first
                : RouteModel(id: '', name: 'No Beat Selected'),
          );

    final dueShopIds = <String>{
      for (final s in provider.getAllBillSummaries())
        if (s.balanceDue > 0) s.shopId,
    };
    final isCollectionUser = currentUser?.isCollection == true;
    final allVisibleOutlets = isCollectionUser
        ? provider.shops.where((s) => dueShopIds.contains(s.id)).toList()
        : provider.shops;
    final outletsInSelectedRoute = isAllRoutes
        ? allVisibleOutlets
        : allVisibleOutlets
              .where((s) => s.routeId == _selectedRouteId)
              .toList();

    final pendingShopCount = provider.shops
        .where((s) => dueShopIds.contains(s.id))
        .length;

    final searchText = _shopSearch.trim();
    final shopsInRoute = allVisibleOutlets.where((s) {
      if (!isAllRoutes) {
        if (s.routeId != _selectedRouteId) return false;
      }
      if (_selectedShopId != null && _selectedShopId!.isNotEmpty) {
        if (s.id != _selectedShopId) return false;
      }
      if (searchText.isNotEmpty) {
        final qLower = searchText.toLowerCase();
        return MarathiSearchHelper.matches(s.name, searchText) ||
            provider
                .formatOutletDisplay(s.name)
                .toLowerCase()
                .contains(qLower) ||
            MarathiSearchHelper.matches(s.address, searchText) ||
            (s.ownerName != null &&
                MarathiSearchHelper.matches(s.ownerName!, searchText)) ||
            s.mobileNumber.contains(searchText);
      }
      return true;
    }).toList();
    if (searchText.isNotEmpty && shopsInRoute.length > 1) {
      final pq = MarathiSearchHelper.prepareQuery(searchText);
      int rankShop(ShopModel s) {
        final display = provider.formatOutletDisplay(s.name);
        final nameRank = pq.rankFields([s.name, display]);
        if (nameRank != null) return nameRank;
        if (display.toLowerCase().contains(searchText.toLowerCase())) return 2;
        return 4;
      }

      shopsInRoute.sort((a, b) => rankShop(a).compareTo(rankShop(b)));
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Routes & Outlets'),
        leading: widget.onBackToOverview != null || Navigator.canPop(context)
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                tooltip: 'Back to Overview',
                onPressed: () {
                  if (Navigator.canPop(context)) {
                    Navigator.pop(context);
                  } else if (widget.onBackToOverview != null) {
                    widget.onBackToOverview!();
                  }
                },
              )
            : null,
        actions: [
          const Padding(
            padding: EdgeInsets.only(right: 4),
            child: Center(child: OutletLanguageToggleButton(compact: true)),
          ),
          IconButton(
            icon: const Icon(Icons.add_business_outlined, size: 20),
            tooltip: 'Add Outlet',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => AddShopScreen(
                    initialRouteId: isAllRoutes
                        ? (routes.isNotEmpty ? routes.first.id : null)
                        : _selectedRouteId,
                  ),
                ),
              );
            },
          ),
          if (MediaQuery.sizeOf(context).width >= 520) ...[
            IconButton(
              icon: const Icon(Icons.sync_rounded, size: 20),
              tooltip: 'Sync Outlets',
              onPressed: () => _syncOutlets(provider),
            ),
            IconButton(
              icon: const Icon(Icons.low_priority_rounded, size: 20),
              tooltip: 'Reorder Outlets',
              onPressed: () => _openReorderDialog(context, provider),
            ),
            IconButton(
              icon: const Icon(Icons.add_location_alt_outlined, size: 20),
              tooltip: 'Add Route',
              onPressed: () async {
                final newRoute = await showDialog<RouteModel>(
                  context: context,
                  builder: (ctx) => const AddRouteDialog(),
                );
                if (newRoute != null) {
                  setState(() {
                    _selectedRouteId = newRoute.id;
                    _selectedShopId = null;
                  });
                }
              },
            ),
            if (context.watch<AuthProvider>().currentUser?.canAccessTally ==
                true)
              IconButton(
                icon: const Icon(Icons.swap_horiz_rounded, size: 20),
                tooltip: 'Accounting Hub (Masters Sync)',
                onPressed: () =>
                    TallySyncDialog.show(context, initialTabIndex: 0),
              ),
            IconButton(
              icon: const Icon(Icons.table_view_outlined, size: 20),
              tooltip: 'Export Outlets to Excel',
              onPressed: () => _exportOutletsToExcel(provider),
            ),
          ] else
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert_rounded, size: 20),
              tooltip: 'Route Options',
              onSelected: (val) async {
                if (val == 'sync') {
                  await _syncOutlets(provider);
                } else if (val == 'reorder') {
                  _openReorderDialog(context, provider);
                } else if (val == 'add_route') {
                  final newRoute = await showDialog<RouteModel>(
                    context: context,
                    builder: (ctx) => const AddRouteDialog(),
                  );
                  if (newRoute != null && mounted) {
                    setState(() {
                      _selectedRouteId = newRoute.id;
                      _selectedShopId = null;
                    });
                  }
                } else if (val == 'tally') {
                  TallySyncDialog.show(context, initialTabIndex: 0);
                } else if (val == 'export') {
                  _exportOutletsToExcel(provider);
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'sync',
                  child: Text('Sync Outlets'),
                ),
                const PopupMenuItem(
                  value: 'add_route',
                  child: Text('Add Route'),
                ),
                const PopupMenuItem(
                  value: 'reorder',
                  child: Text('Reorder Outlets'),
                ),
                if (context.read<AuthProvider>().currentUser?.canAccessTally ==
                    true)
                  const PopupMenuItem(
                    value: 'tally',
                    child: Text('Accounting Hub (Masters Sync)'),
                  ),
                const PopupMenuItem(
                  value: 'export',
                  child: Text('Export Outlets to Excel'),
                ),
              ],
            ),
        ],
      ),
      body: ResponsiveContent(
        maxWidth: 860,
        child: Column(
          children: [
            if (currentUser?.isCollection == true)
              Container(
                color: Colors.white,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        key: const ValueKey('collection_view_outlets_btn'),
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => setState(() => _collectionViewTab = 0),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: _collectionViewTab == 0
                                ? AppTheme.primary
                                : const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: _collectionViewTab == 0
                                  ? AppTheme.primary
                                  : AppTheme.border,
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.storefront_rounded,
                                size: 17,
                                color: _collectionViewTab == 0
                                    ? Colors.white
                                    : AppTheme.primary,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  'Outlets ($pendingShopCount Due)',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    color: _collectionViewTab == 0
                                        ? Colors.white
                                        : const Color(0xFF0F172A),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: InkWell(
                        key: const ValueKey('collection_view_maps_btn'),
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => setState(() => _collectionViewTab = 1),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: _collectionViewTab == 1
                                ? AppTheme.primary
                                : const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: _collectionViewTab == 1
                                  ? AppTheme.primary
                                  : AppTheme.border,
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.map_rounded,
                                size: 17,
                                color: _collectionViewTab == 1
                                    ? Colors.white
                                    : AppTheme.primary,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  'Maps ($pendingShopCount Due)',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    color: _collectionViewTab == 1
                                        ? Colors.white
                                        : const Color(0xFF0F172A),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (currentUser?.isCollection == true && _collectionViewTab == 1)
              Expanded(
                child: CollectionOutletMapCard(
                  key: const ValueKey('collection_maps_tab_view'),
                  provider: provider,
                  assignedRouteIds: currentUser!.effectiveAssignedRouteIds,
                  fillAvailableHeight: true,
                  initialRouteFilterId: isAllRoutes ? null : _selectedRouteId,
                  onCollect: (shop, bill) {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => MakeCollectionScreen(
                          initialPendingBillId: bill?.id,
                          initialBusiness: bill?.businessName,
                          initialRouteId: shop.routeId,
                        ),
                      ),
                    );
                  },
                  onRemind: (shop, dueAmount) {
                    showDialog(
                      context: context,
                      builder: (_) => SendReminderDialog(
                        shopName: shop.name,
                        mobileNumber: shop.mobileNumber,
                        businessName: provider.businesses.first,
                        salesmanName: provider.salesmanName,
                        balanceAmount: dueAmount,
                      ),
                    );
                  },
                  onAddLocation: (shop) => _showAddLocationDialog(context, shop),
                ),
              )
            else
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () async {
                    await LocationTrackingService().ensureFreshPosition();
                    await provider.syncAllWithCloud(
                      notify: true,
                      syncShopsAndRoutes: true,
                    );
                  },
                  child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverToBoxAdapter(
                      child: Column(
                        children: [
                          NearbyProximityTrigger(
                            auth: context.read<AuthProvider>(),
                            provider: provider,
                            hintWhenNearby:
                                'Location on • Outlets within 75 m float to top & highlight light green',
                            hintWhenOffline:
                                'Location off • Tap to highlight outlets within 75 m',
                          ),
                          // Route Dropdown Selector Bar
            Container(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
              color: Colors.white,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'ROUTE',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.8,
                            color: Colors.blueGrey,
                          ),
                        ),
                      ),
                      if (selectedRoute.id != 'all' &&
                          selectedRoute.id.isNotEmpty)
                        InkWell(
                          onTap: () async {
                            final result = await showDialog(
                              context: context,
                              builder: (ctx) => AddRouteDialog(
                                existingRoute: selectedRoute,
                              ),
                            );
                            if (result == 'deleted') {
                              setState(() {
                                _selectedRouteId = null;
                                _selectedShopId = null;
                              });
                            }
                          },
                          borderRadius: BorderRadius.circular(6),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.edit_outlined, size: 13, color: AppTheme.primary),
                                SizedBox(width: 4),
                                Text(
                                  'Edit Route',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: AppTheme.primary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (routes.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8.0),
                      child: Center(
                        child: (currentUser?.isDriver == true)
                            ? const Text(
                                'No route assigned to this driver account.',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Colors.blueGrey,
                                  fontWeight: FontWeight.w600,
                                ),
                              )
                            : TextButton.icon(
                                icon: const Icon(Icons.add, size: 16),
                                label: const Text(
                                  'Create your first beat (e.g. Chakan)',
                                ),
                                onPressed: () => showDialog(
                                  context: context,
                                  builder: (ctx) => const AddRouteDialog(),
                                ),
                              ),
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppTheme.border, width: 1.2),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          isExpanded: true,
                          value: isAllRoutes
                              ? 'all'
                              : (routes.any((r) => r.id == _selectedRouteId)
                                    ? _selectedRouteId
                                    : 'all'),
                          icon: const Icon(
                            Icons.keyboard_arrow_down_rounded,
                            color: AppTheme.primary,
                            size: 24,
                          ),
                          items: [
                            DropdownMenuItem<String>(
                              value: 'all',
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.alt_route_rounded,
                                    size: 18,
                                    color: AppTheme.primary,
                                  ),
                                  const SizedBox(width: 8),
                                  const Expanded(
                                    child: Text(
                                      'All Routes',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 14,
                                        color: Color(0xFF0F172A),
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppTheme.primary.withValues(
                                        alpha: 0.08,
                                      ),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      '${allVisibleOutlets.length} outlets',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: AppTheme.primary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            ...routes.map((r) {
                              final count = allVisibleOutlets
                                  .where((s) => s.routeId == r.id)
                                  .length;
                              return DropdownMenuItem<String>(
                                value: r.id,
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.location_on_outlined,
                                      size: 18,
                                      color: AppTheme.primary,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        r.name,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                          color: Color(0xFF0F172A),
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppTheme.primary.withValues(
                                          alpha: 0.08,
                                        ),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        '$count outlets',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: AppTheme.primary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }),
                          ],
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _selectedRouteId = val;
                                _selectedShopId = null;
                              });
                            }
                          },
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),

            // Outlet Dropdown, & Search
            Padding(
              padding: const EdgeInsets.all(12.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (selectedRoute.id.isNotEmpty) ...[
                    if (selectedRoute.description != null &&
                        selectedRoute.description!.isNotEmpty) ...[
                      Text(
                        selectedRoute.description!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.blueGrey.shade600,
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],

                    // Outlet Dropdown Selector for this Route
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppTheme.border, width: 1.2),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String?>(
                          value:
                              outletsInSelectedRoute.any(
                                (s) => s.id == _selectedShopId,
                              )
                              ? _selectedShopId
                              : null,
                          isExpanded: true,
                          icon: const Icon(
                            Icons.keyboard_arrow_down_rounded,
                            color: AppTheme.primary,
                            size: 22,
                          ),
                          hint: Row(
                            children: [
                              const Icon(
                                Icons.storefront_outlined,
                                size: 18,
                                color: AppTheme.primary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  outletsInSelectedRoute.isEmpty
                                      ? 'No outlets in ${selectedRoute.name}'
                                      : 'All Outlets in ${selectedRoute.name} (${outletsInSelectedRoute.length})',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                    color: Color(0xFF0F172A),
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                          selectedItemBuilder: (ctx) {
                            if (outletsInSelectedRoute.isEmpty) {
                              return [
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.storefront_outlined,
                                      size: 18,
                                      color: Colors.blueGrey,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'No outlets in ${selectedRoute.name}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: Colors.blueGrey.shade600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ];
                            }
                            return [
                              Row(
                                children: [
                                  const Icon(
                                    Icons.storefront_outlined,
                                    size: 18,
                                    color: AppTheme.primary,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'All Outlets in ${selectedRoute.name} (${outletsInSelectedRoute.length})',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13,
                                        color: Color(0xFF0F172A),
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                              ...outletsInSelectedRoute.map(
                                (s) => Row(
                                  children: [
                                    const Icon(
                                      Icons.store_outlined,
                                      size: 18,
                                      color: AppTheme.primary,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text.rich(
                                        TextSpan(
                                          text: provider.formatOutletDisplay(
                                            s.name,
                                          ),
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF0F172A),
                                          ),
                                          children: [
                                            if (s.address.trim().isNotEmpty)
                                              TextSpan(
                                                text: ' • ${s.address.trim()}',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.normal,
                                                  color:
                                                      Colors.blueGrey.shade600,
                                                ),
                                              ),
                                          ],
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ];
                          },
                          items: outletsInSelectedRoute.isEmpty
                              ? [
                                  DropdownMenuItem<String?>(
                                    value: null,
                                    child: Row(
                                      children: [
                                        const Icon(
                                          Icons.storefront_outlined,
                                          size: 18,
                                          color: Colors.blueGrey,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            'No outlets in ${selectedRoute.name}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 13,
                                              color: Colors.blueGrey.shade600,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ]
                              : [
                                  DropdownMenuItem<String?>(
                                    value: null,
                                    child: Row(
                                      children: [
                                        const Icon(
                                          Icons.storefront_outlined,
                                          size: 18,
                                          color: AppTheme.primary,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            'All Outlets in ${selectedRoute.name} (${outletsInSelectedRoute.length})',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 13,
                                              color: Color(0xFF0F172A),
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  ...outletsInSelectedRoute.map(
                                    (s) => DropdownMenuItem<String?>(
                                      value: s.id,
                                      child: Row(
                                        children: [
                                          const Icon(
                                            Icons.store_outlined,
                                            size: 18,
                                            color: AppTheme.primary,
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Column(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  provider.formatOutletDisplay(
                                                    s.name,
                                                  ),
                                                  style: const TextStyle(
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w600,
                                                    color: Color(0xFF0F172A),
                                                  ),
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                                if (s.address
                                                    .trim()
                                                    .isNotEmpty) ...[
                                                  const SizedBox(height: 1),
                                                  Text(
                                                    s.address.trim(),
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      color: Colors
                                                          .blueGrey
                                                          .shade600,
                                                      fontWeight:
                                                          FontWeight.w400,
                                                    ),
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                          onChanged: (val) {
                            setState(() => _selectedShopId = val);
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],

                  // Search Box
                  TextField(
                    decoration: InputDecoration(
                      hintText: 'Search outlet...',
                      prefixIcon: const Icon(Icons.search, size: 18),
                      isDense: true,
                      filled: true,
                      fillColor: Colors.white,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: AppTheme.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: AppTheme.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(
                          color: AppTheme.secondary,
                          width: 1.5,
                        ),
                      ),
                      suffixIcon: _shopSearch.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 16),
                              onPressed: () => setState(() => _shopSearch = ''),
                            )
                          : null,
                    ),
                    onChanged: (val) => setState(() => _shopSearch = val),
                  ),
                ],
              ),
            ),
                        ],
                      ),
                    ),

            // Outlets List
            if (routes.isEmpty &&
                currentUser != null &&
                !currentUser.bypassRouteScoping)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      24,
                      24,
                      24,
                      responsiveListBottomPadding(context),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.route_outlined,
                          size: 54,
                          color: Colors.amber.shade700,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'No Route Assigned Today',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Ask Super Admin to assign your beat to view routes and outlets (valid until 10:00 PM).',
                          style: TextStyle(
                            color: Colors.blueGrey.shade600,
                            fontSize: 12.5,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else if (shopsInRoute.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      24,
                      24,
                      24,
                      responsiveListBottomPadding(context),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.storefront_outlined,
                          size: 48,
                          color: Colors.blueGrey.shade200,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          _shopSearch.isNotEmpty
                              ? 'No outlets matching "$_shopSearch"'
                              : 'No outlets registered under "${selectedRoute.name}" yet',
                          style: TextStyle(
                            color: Colors.blueGrey.shade600,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 12),
                        ElevatedButton.icon(
                          icon: const Icon(Icons.add, size: 16),
                          label: Text('Add Outlet to ${selectedRoute.name}'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primary,
                          ),
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => AddShopScreen(
                                  initialRouteId: _selectedRouteId,
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else
              ValueListenableBuilder<({double latitude, double longitude})?>(
                valueListenable:
                    LocationTrackingService().livePositionNotifier,
                builder: (context, livePos, _) {
                  final sortedShopsInRoute = ShopProximityHelper.sortByProximity(
                    shopsInRoute,
                    shopFor: (s) => s,
                    currentPosition: livePos,
                  );
                  final crossFirm = ShopProximityHelper.computeCrossFirmFlags(
                    allBills: provider.pendingBills,
                    candidateShops: sortedShopsInRoute,
                    allShops: provider.allShops,
                    currentPosition: livePos,
                  );
                  return SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      12,
                      4,
                      12,
                      responsiveListBottomPadding(context),
                    ),
                    sliver: SliverList.builder(
                      itemCount: sortedShopsInRoute.length,
                      itemBuilder: (context, index) {
                            final shop = sortedShopsInRoute[index];
                            final balanceDue = provider.getTotalBalanceForShop(
                              shop.id,
                            );
                            final distMeters =
                                ShopProximityHelper.distanceMeters(
                                  shop: shop,
                                  currentPosition: livePos,
                                );
                            final isNearby =
                                ShopProximityHelper.isWithinRadius(distMeters);
                            final purvaDue =
                                crossFirm.purvaDueByShop[shop.id] ?? 0.0;
                            final manasDue =
                                crossFirm.manasDueByShop[shop.id] ?? 0.0;

                            return Card(
                              key: ValueKey('routes_outlet_card_${shop.id}'),
                              margin: const EdgeInsets.only(bottom: 8),
                              color: isNearby
                                  ? ShopProximityHelper.nearbyFillColor
                                  : Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                                side: BorderSide(
                                  color: isNearby
                                      ? ShopProximityHelper.nearbyBorderColor
                                      : const Color(0xFFE2E8F0),
                                  width: isNearby ? 1.5 : 1.0,
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(12.0),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (isNearby) ...[
                                      NearbyStoreBadge(
                                        distanceMeters: distMeters!,
                                      ),
                                      const SizedBox(height: 6),
                                    ],
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    StorePhotoThumbnail(
                                      photoSource: shop.storePhoto,
                                      width: 38,
                                      height: 38,
                                      viewerTitle: provider.formatOutletDisplay(
                                        shop.name,
                                      ),
                                      viewerSubtitle:
                                          shop.address.trim().isNotEmpty
                                          ? shop.address.trim()
                                          : null,
                                      fallback: Container(
                                        width: 38,
                                        height: 38,
                                        decoration: BoxDecoration(
                                          color: AppTheme.primary.withValues(
                                            alpha: 0.08,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          border: Border.all(
                                            color: AppTheme.border,
                                          ),
                                        ),
                                        child: Center(
                                          child: Text(
                                            provider
                                                    .formatOutletDisplay(
                                                      shop.name,
                                                    )
                                                    .isNotEmpty
                                                ? provider
                                                      .formatOutletDisplay(
                                                        shop.name,
                                                      )[0]
                                                      .toUpperCase()
                                                : 'S',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 16,
                                              color: AppTheme.primary,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            provider.formatOutletDisplay(
                                              shop.name,
                                            ),
                                            style: const TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF0F172A),
                                            ),
                                          ),
                                          if (shop.ownerName != null &&
                                              shop.ownerName!.isNotEmpty)
                                            Text(
                                              'Contact: ${shop.ownerName}',
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: Colors.blueGrey.shade600,
                                              ),
                                            ),
                                          const SizedBox(height: 3),
                                          Row(
                                            children: [
                                              const Icon(
                                                Icons.phone_outlined,
                                                size: 13,
                                                color: Colors.blueGrey,
                                              ),
                                              const SizedBox(width: 4),
                                              Expanded(
                                                child: Text(
                                                  shop.mobileNumber,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    color: Colors
                                                        .blueGrey
                                                        .shade800,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 2),
                                          Row(
                                            children: [
                                              const Icon(
                                                Icons.place_outlined,
                                                size: 13,
                                                color: Colors.blueGrey,
                                              ),
                                              const SizedBox(width: 4),
                                              Expanded(
                                                child: Text(
                                                  shop.address,
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    color: Colors
                                                        .blueGrey
                                                        .shade500,
                                                  ),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 6),
                                          // Actions Bar
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 6,
                                            crossAxisAlignment: WrapCrossAlignment.center,
                                            children: [
                                              InkWell(
                                                onTap: () => launchUrl(
                                                  Uri.parse(
                                                    'tel:${shop.mobileNumber}',
                                                  ),
                                                ),
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                                child: Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 4,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: const Color(
                                                      0xFF10B981,
                                                    ).withValues(alpha: 0.1),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          6,
                                                        ),
                                                    border: Border.all(
                                                      color: const Color(
                                                        0xFF10B981,
                                                      ).withValues(alpha: 0.3),
                                                    ),
                                                  ),
                                                  child: const Row(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      Icon(
                                                        Icons.call,
                                                        size: 14,
                                                        color: Color(
                                                          0xFF10B981,
                                                        ),
                                                      ),
                                                      SizedBox(width: 4),
                                                      Text(
                                                        'Call',
                                                        style: TextStyle(
                                                          fontSize: 11,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          color: Color(
                                                            0xFF10B981,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                              InkWell(
                                                onTap: () => launchUrl(
                                                  Uri.parse(
                                                    'sms:${shop.mobileNumber}',
                                                  ),
                                                ),
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                                child: Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 4,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: AppTheme.primary
                                                        .withValues(alpha: 0.1),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          6,
                                                        ),
                                                    border: Border.all(
                                                      color: AppTheme.primary
                                                          .withValues(
                                                            alpha: 0.3,
                                                          ),
                                                    ),
                                                  ),
                                                  child: const Row(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      Icon(
                                                        Icons.message_outlined,
                                                        size: 14,
                                                        color: AppTheme.primary,
                                                      ),
                                                      SizedBox(width: 4),
                                                      Text(
                                                        'SMS',
                                                        style: TextStyle(
                                                          fontSize: 11,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          color:
                                                              AppTheme.primary,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                              if (shop.hasLocation)
                                                InkWell(
                                                  onTap: () =>
                                                      _shareShopLocation(shop),
                                                  child: Container(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 8,
                                                          vertical: 3.5,
                                                        ),
                                                    decoration: BoxDecoration(
                                                      color: const Color(
                                                        0xFF10B981,
                                                      ).withValues(alpha: 0.1),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            5,
                                                          ),
                                                      border: Border.all(
                                                        color:
                                                            const Color(
                                                              0xFF10B981,
                                                            ).withValues(
                                                              alpha: 0.3,
                                                            ),
                                                      ),
                                                    ),
                                                    child: const Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Icon(
                                                          Icons.share_location,
                                                          size: 12,
                                                          color: Color(
                                                            0xFF059669,
                                                          ),
                                                        ),
                                                        SizedBox(width: 4),
                                                        Text(
                                                          'Share Location',
                                                          style: TextStyle(
                                                            fontSize: 11,
                                                            fontWeight:
                                                                FontWeight.w700,
                                                            color: Color(
                                                              0xFF059669,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                )
                                              else
                                                InkWell(
                                                  onTap: () =>
                                                      _showAddLocationDialog(
                                                        context,
                                                        shop,
                                                      ),
                                                  child: Container(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 8,
                                                          vertical: 3.5,
                                                        ),
                                                    decoration: BoxDecoration(
                                                      color: const Color(
                                                        0xFFF59E0B,
                                                      ).withValues(alpha: 0.12),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            5,
                                                          ),
                                                      border: Border.all(
                                                        color:
                                                            const Color(
                                                              0xFFF59E0B,
                                                            ).withValues(
                                                              alpha: 0.3,
                                                            ),
                                                      ),
                                                    ),
                                                    child: const Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Icon(
                                                          Icons
                                                              .add_location_alt_outlined,
                                                          size: 12,
                                                          color: Color(
                                                            0xFFD97706,
                                                          ),
                                                        ),
                                                        SizedBox(width: 4),
                                                        Text(
                                                          '+ Add Location',
                                                          style: TextStyle(
                                                            fontSize: 11,
                                                            fontWeight:
                                                                FontWeight.w700,
                                                            color: Color(
                                                              0xFFD97706,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                    PopupMenuButton<String>(
                                      icon: const Icon(
                                        Icons.more_vert,
                                        size: 20,
                                        color: Colors.blueGrey,
                                      ),
                                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                      padding: EdgeInsets.zero,
                                      tooltip: 'Options',
                                      onSelected: (val) async {
                                        if (val == 'photo' &&
                                            shop.hasStorePhoto) {
                                          StorePhotoThumbnail.openViewer(
                                            context,
                                            photoSource: shop.storePhoto!,
                                            title: provider.formatOutletDisplay(
                                              shop.name,
                                            ),
                                            subtitle:
                                                shop.address.trim().isNotEmpty
                                                ? shop.address.trim()
                                                : null,
                                          );
                                        } else if (val == 'bank') {
                                          FirmDetailsHelper.showQuickShareModal(
                                            context,
                                            recipientMobile: shop.mobileNumber,
                                            recipientName: shop.name,
                                          );
                                        } else if (val == 'loc_edit') {
                                          _showAddLocationDialog(context, shop);
                                        } else if (val == 'loc_share') {
                                          _shareShopLocation(shop);
                                        } else if (val == 'loc_delete') {
                                          _confirmAndDeleteLocation(shop);
                                        } else if (val == 'edit') {
                                          Navigator.push(
                                            context,
                                            MaterialPageRoute(
                                              builder: (_) => AddShopScreen(
                                                existingShop: shop,
                                              ),
                                            ),
                                          );
                                        } else if (val == 'delete') {
                                          _confirmAndDeleteShop(shop);
                                        }
                                      },
                                      itemBuilder: (ctx) => [
                                        if (shop.hasStorePhoto)
                                          const PopupMenuItem(
                                            value: 'photo',
                                            child: Row(
                                              children: [
                                                Icon(
                                                  Icons.photo_outlined,
                                                  size: 18,
                                                  color: AppTheme.primary,
                                                ),
                                                SizedBox(width: 8),
                                                Text('View Store Photo'),
                                              ],
                                            ),
                                          ),
                                        const PopupMenuItem(
                                          value: 'bank',
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.send_rounded,
                                                size: 18,
                                                color: Color(0xFF25D366),
                                              ),
                                              SizedBox(width: 8),
                                              Text('Send Bank Details'),
                                            ],
                                          ),
                                        ),
                                        PopupMenuItem(
                                          value: 'loc_edit',
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.location_on_outlined,
                                                size: 18,
                                                color: AppTheme.secondary,
                                              ),
                                              SizedBox(width: 8),
                                              Text(
                                                shop.hasLocation
                                                    ? 'Update Location'
                                                    : 'Add Location',
                                              ),
                                            ],
                                          ),
                                        ),
                                        if (shop.hasLocation)
                                          const PopupMenuItem(
                                            value: 'loc_share',
                                            child: Row(
                                              children: [
                                                Icon(
                                                  Icons.share_location,
                                                  size: 18,
                                                  color: AppTheme.secondary,
                                                ),
                                                SizedBox(width: 8),
                                                Text('Share Location Link'),
                                              ],
                                            ),
                                          ),
                                        if (shop.hasLocation)
                                          const PopupMenuItem(
                                            value: 'loc_delete',
                                            child: Row(
                                              children: [
                                                Icon(
                                                  Icons.location_off_outlined,
                                                  size: 18,
                                                  color: AppTheme.error,
                                                ),
                                                SizedBox(width: 8),
                                                Text(
                                                  'Delete Location',
                                                  style: TextStyle(
                                                    color: AppTheme.error,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        const PopupMenuItem(
                                          value: 'edit',
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.edit_outlined,
                                                size: 18,
                                                color: AppTheme.primary,
                                              ),
                                              SizedBox(width: 8),
                                              Text('Edit Store'),
                                            ],
                                          ),
                                        ),
                                        PopupMenuItem(
                                          value: 'delete',
                                          child: Row(
                                            children: const [
                                              Icon(
                                                Icons.delete_outline,
                                                size: 18,
                                                color: AppTheme.error,
                                              ),
                                              SizedBox(width: 8),
                                              Text(
                                                'Delete Store',
                                                style: TextStyle(
                                                  color: AppTheme.error,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                                if (balanceDue > 0 || manasDue > 0.50 || purvaDue > 0.50) ...[
                                  const Divider(height: 16),
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(
                                        child: Wrap(
                                          spacing: 6,
                                          runSpacing: 4,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            if (balanceDue > 0)
                                              Text(
                                                'Due: ${CurrencyFormatter.format(balanceDue)}',
                                                style: const TextStyle(
                                                  fontSize: 13,
                                                  color: AppTheme
                                                      .partialBadgeColor,
                                                  fontWeight: FontWeight.w800,
                                                ),
                                              ),
                                            if (purvaDue > 0.50 &&
                                                manasDue > 0.50) ...[
                                              CrossFirmDueBadge(
                                                otherFirmShortName: 'Manas',
                                                amount: manasDue,
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                      OutlinedButton.icon(
                                        icon: const Icon(
                                          Icons.notifications_active_outlined,
                                          size: 13,
                                          color: AppTheme.chequeColor,
                                        ),
                                        label: const Text(
                                          'Remind',
                                          style: TextStyle(
                                            color: AppTheme.chequeColor,
                                            fontSize: 12,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        style: OutlinedButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 6,
                                          ),
                                          side: const BorderSide(
                                            color: AppTheme.chequeColor,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                          ),
                                        ),
                                        onPressed: () {
                                          showDialog(
                                            context: context,
                                            builder: (ctx) =>
                                                SendReminderDialog(
                                                  shopName: shop.name,
                                                  mobileNumber:
                                                      shop.mobileNumber,
                                                  businessName:
                                                      provider.businesses.first,
                                                  salesmanName:
                                                      provider.salesmanName,
                                                  balanceAmount: balanceDue,
                                                ),
                                          );
                                        },
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
                  ],
                ),
                ),
              ),
          ],
        ),
      ),
      floatingActionButton: (currentUser?.isCollection == true &&
              _collectionViewTab == 1)
          ? null
          : FloatingActionButton.extended(
        heroTag: 'routes_fab_add_store',
        backgroundColor: AppTheme.primary,
        icon: const Icon(Icons.add_business_outlined, color: Colors.white),
        label: const Text(
          'Add Outlet',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
        onPressed: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => AddShopScreen(initialRouteId: _selectedRouteId),
            ),
          );
        },
      ),
    );
  }
}
