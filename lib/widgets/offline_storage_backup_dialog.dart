import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../services/supabase_service.dart';
import '../utils/quick_alert.dart';

/// Shows local/desktop offline storage status, vault path, record counts,
/// one-click portable JSON backup export/restore, and cloud sync trigger.
class OfflineStorageBackupDialog extends StatefulWidget {
  const OfflineStorageBackupDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (_) => const OfflineStorageBackupDialog(),
    );
  }

  @override
  State<OfflineStorageBackupDialog> createState() =>
      _OfflineStorageBackupDialogState();
}

class _OfflineStorageBackupDialogState
    extends State<OfflineStorageBackupDialog> {
  bool _busy = false;
  String? _statusMessage;

  Future<void> _saveToVaultNow(CollectionProvider provider) async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      await provider.flushDesktopOfflineVaultNow();
      await provider.createManualDesktopTallyBackupNow();
      final ok = await provider.triggerManualBackup();
      if (!ok) throw StateError(provider.backupError ?? 'Super Admin login is required for cloud backup.');
      if (!mounted) return;
      setState(() {
        _statusMessage = provider.isDesktopVaultActive
            ? 'All bills archived & Tally backup saved to disk.'
            : 'Cloud data copy saved and verified.';
      });
    } catch (e) {
      if (!mounted) return;
      QuickAlert.error(context, 'Failed to flush offline vault: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _chooseBackupFolder(CollectionProvider provider) async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final picked = await FilePicker.getDirectoryPath(
        dialogTitle: 'Select Tally-style Auto Backup & Bills Folder',
      );
      if (!mounted) return;
      if (picked == null || picked.trim().isEmpty) {
        setState(() => _busy = false);
        return;
      }
      await provider.setDesktopCustomBackupDirectoryPath(picked.trim());
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Auto backup & bill folder set to: ${picked.trim()}';
      });
    } catch (e) {
      if (!mounted) return;
      QuickAlert.error(context, 'Failed to change backup folder: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resetBackupFolder(CollectionProvider provider) async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      await provider.setDesktopCustomBackupDirectoryPath(null);
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Backup folder reset to Documents\\Purva Enterprises ERP.';
      });
    } catch (e) {
      if (!mounted) return;
      QuickAlert.error(context, 'Failed to reset backup folder: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportPortableBackup(CollectionProvider provider) async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      await provider.exportOfflineDatabaseBackup();
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Portable offline backup (.json) exported.';
      });
    } catch (e) {
      if (!mounted) return;
      QuickAlert.error(context, 'Export backup failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restorePortableBackup(CollectionProvider provider) async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (!mounted) return;
      if (files.isEmpty) {
        setState(() => _busy = false);
        return;
      }
      final file = files.first;
      final bytes = await file.xFile.readAsBytes();
      if (!mounted) return;
      if (bytes.isEmpty) {
        QuickAlert.error(context, 'Selected backup file is empty.');
        setState(() => _busy = false);
        return;
      }

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dlgCtx) => AlertDialog(
          title: const Text('Restore Offline Backup?'),
          content: Text(
            'Replace local data on this device with "${file.name}"? '
            'Your existing cloud records stay intact until synced.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dlgCtx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dlgCtx, true),
              child: const Text('Restore Now'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) {
        setState(() => _busy = false);
        return;
      }

      final res = await provider.restoreOfflineDatabaseBackup(bytes);
      if (!mounted) return;
      setState(() {
        _statusMessage =
            'Restored ${res.restoredKeys} data keys: '
            '${res.salesBills} sales bills, ${res.purchaseBills} purchases, '
            '${res.orders} orders, ${res.collections} receipts, '
            '${res.pendingBills} pending bills.';
      });
    } catch (e) {
      if (!mounted) return;
      QuickAlert.error(context, 'Restore failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _syncNow(CollectionProvider provider) async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final ok = await provider.syncAllWithCloud(notify: true);
      if (!mounted) return;
      setState(() {
        _statusMessage = ok
            ? 'Cloud sync completed and saved to offline vault.'
            : 'Offline or cloud unreachable — all changes remain saved locally.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final pendingCount = provider.pendingCloudWriteCount;
    final vaultPath = provider.desktopVaultFilePath;
    final backupRootPath = provider.desktopBackupRootDirectoryPath;
    final customBackupPath = provider.desktopCustomBackupDirectoryPath;
    final savedAt = provider.lastDesktopVaultSavedAt;
    final autoBackupAt = provider.lastDesktopAutoBackupAt;
    final archivedCount = provider.desktopArchivedBillsCount;
    final customProductsCount = OrderCatalogService.customProducts.length;
    final totalCatalogCount = OrderCatalogService.allProducts.length;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F766E).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.storage_rounded,
                        color: Color(0xFF0F766E),
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Offline Storage & PC Backup',
                            style: TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          ValueListenableBuilder<bool>(
                            valueListenable: SupabaseService().cloudOnlineNotifier,
                            builder: (context, isOnline, _) {
                              final label = isOnline
                                  ? (pendingCount > 0
                                      ? 'Cloud Online • $pendingCount pending upload (saved locally)'
                                      : 'Cloud Online • Synced & saved offline')
                                  : 'Offline Mode • Changes saved locally (${pendingCount > 0 ? "$pendingCount queued" : "up to date"})';
                              return Text(
                                label,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: isOnline
                                      ? const Color(0xFF15803D)
                                      : const Color(0xFFB45309),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: _busy ? null : () => Navigator.pop(context),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.verified_user_outlined,
                            size: 16,
                            color: Color(0xFF0F766E),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              provider.isDesktopVaultActive
                                  ? 'Desktop Atomic Vault Active'
                                  : 'Local App Storage Active',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          ),
                          if (savedAt != null)
                            Text(
                              'Saved ${DateFormat('hh:mm:ss a').format(savedAt)}',
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF64748B),
                              ),
                            ),
                        ],
                      ),
                      if (vaultPath != null) ...[
                        const SizedBox(height: 6),
                        SelectableText(
                          vaultPath,
                          style: const TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            color: Color(0xFF334155),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (provider.isDesktopVaultActive && backupRootPath != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF0FDFA),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF99F6E4)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.folder_copy_outlined,
                              size: 16,
                              color: Color(0xFF0F766E),
                            ),
                            const SizedBox(width: 6),
                            const Expanded(
                              child: Text(
                                'Auto Bills (Year/Month/Invoice) & Tally Backups',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                            ),
                            if (autoBackupAt != null)
                              Text(
                                'Auto ${DateFormat('hh:mm a').format(autoBackupAt)}',
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF0F766E),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        SelectableText(
                          backupRootPath,
                          style: const TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF134E4A),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Bills\\<Year>\\<Month>\\<InvoiceNo>.pdf+.json ($archivedCount archived) • Backups\\Daily & Snapshots',
                          style: const TextStyle(
                            fontSize: 10.5,
                            color: Color(0xFF475569),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            OutlinedButton.icon(
                              key: const ValueKey('offline_change_backup_dir_btn'),
                              onPressed: _busy
                                  ? null
                                  : () => _chooseBackupFolder(provider),
                              icon: const Icon(
                                Icons.drive_folder_upload_outlined,
                                size: 15,
                              ),
                              label: const Text('Change Backup Folder'),
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                            if (customBackupPath != null)
                              TextButton.icon(
                                key: const ValueKey(
                                  'offline_reset_backup_dir_btn',
                                ),
                                onPressed: _busy
                                    ? null
                                    : () => _resetBackupFolder(provider),
                                icon: const Icon(Icons.restart_alt, size: 15),
                                label: const Text('Use Default Folder'),
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _StatChip('Sales Bills', '${provider.salesBills.length}'),
                    _StatChip(
                      'Purchase Bills',
                      '${provider.purchaseBills.length}',
                    ),
                    _StatChip('Booked Orders', '${provider.salesOrders.length}'),
                    _StatChip('Receipts', '${provider.collections.length}'),
                    _StatChip(
                      'Pending Bills',
                      '${provider.allPendingBills.length}',
                    ),
                    _StatChip('Dispatches', '${provider.deliveryDispatches.length}'),
                    _StatChip(
                      'Debit/Credit Notes',
                      '${provider.debitNotes.length + provider.creditNotes.length}',
                    ),
                    _StatChip(
                      'Purchase Orders',
                      '${provider.purchaseOrders.length}',
                    ),
                    _StatChip(
                      'Outlets & Routes',
                      '${provider.allShops.length} / ${provider.routes.length}',
                    ),
                    _StatChip(
                      'Catalog SKUs (Custom)',
                      '$totalCatalogCount ($customProductsCount)',
                    ),
                    _StatChip(
                      'Pending Cloud Sync',
                      '$pendingCount',
                      highlight: pendingCount > 0,
                    ),
                  ],
                ),
                if (_statusMessage != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFECFDF5),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF6EE7B7)),
                    ),
                    child: Text(
                      _statusMessage!,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF065F46),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('offline_save_backup_btn'),
                      onPressed:
                          _busy ? null : () => _exportPortableBackup(provider),
                      icon: const Icon(Icons.download_rounded, size: 17),
                      label: const Text('Download local data (.json)'),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('offline_restore_backup_btn'),
                      onPressed:
                          _busy ? null : () => _restorePortableBackup(provider),
                      icon: const Icon(Icons.restore_rounded, size: 17),
                      label: const Text('Restore Backup (.json)'),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('offline_flush_vault_btn'),
                      onPressed:
                          _busy ? null : () => _saveToVaultNow(provider),
                      icon: const Icon(Icons.save_rounded, size: 17),
                      label: const Text('Back up to cloud'),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('offline_sync_cloud_btn'),
                      onPressed: _busy ? null : () => _syncNow(provider),
                      icon: const Icon(Icons.cloud_sync_outlined, size: 17),
                      label: const Text('Sync Cloud Now'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatChip extends StatelessWidget {
  final String label;
  final String value;
  final bool highlight;

  const _StatChip(this.label, this.value, {this.highlight = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: highlight ? const Color(0xFFFEF3C7) : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: highlight ? const Color(0xFFF59E0B) : const Color(0xFFCBD5E1),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: Color(0xFF475569),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              color: highlight
                  ? const Color(0xFF92400E)
                  : const Color(0xFF0F172A),
            ),
          ),
        ],
      ),
    );
  }
}
