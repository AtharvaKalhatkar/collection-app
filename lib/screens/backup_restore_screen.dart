import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../providers/collection_provider.dart';
import '../services/portable_backup_service.dart';
import '../widgets/offline_storage_backup_dialog.dart';

class BackupRestoreScreen extends StatefulWidget {
  final PortableBackupService? backupService;
  const BackupRestoreScreen({super.key, this.backupService});
  static Future<void> open(BuildContext context) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const BackupRestoreScreen()));
  @override
  State<BackupRestoreScreen> createState() => _BackupRestoreScreenState();
}

class _BackupRestoreScreenState extends State<BackupRestoreScreen> {
  bool busy = false;
  String? message;
  bool error = false;
  Map<String, dynamic>? cloud;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run(_refresh));
  }

  CollectionProvider get provider => context.read<CollectionProvider>();
  PortableBackupService get service =>
      widget.backupService ?? PortableBackupService(provider.currentUser!);
  void progress(String text) {
    if (mounted) setState(() => message = text);
  }

  Future<void> _refresh() async {
    cloud = await service.listCloud();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy || provider.currentUser?.isSuperAdmin != true) return;
    setState(() {
      busy = true;
      error = false;
      message = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted)
        setState(() {
          error = true;
          message = e.toString();
        });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _restore(PortableBackup backup) async {
    if (!mounted) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Restore this device?'),
        content: const Text(
          'This replaces local data for both Purva and Manas. Existing cloud records are not overwritten. Sync and editing will pause so you can review the restored records first.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Restore data'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    progress('Saving a safety copy of current device data…');
    await service.saveCloud(await provider.buildOfflineDatabaseBackupBytes());
    await service.restorePhotos(backup, progress: progress);
    progress('Restoring validated data…');
    final result = await provider.restoreOfflineDatabaseBackup(backup.vault);
    progress(
      'Restored ${result.salesBills} sales bills, ${result.purchaseBills} purchases, ${result.orders} orders and ${result.collections} receipts. Review your data, then resume sync below.',
    );
  }

  Future<void> _upload() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['zip', 'json'],
    );
    if (files.isEmpty) return;
    progress('Checking backup file…');
    final backup = PortableBackupService.decode(
      await files.first.xFile.readAsBytes(),
    );
    await _restore(backup);
  }

  String date(Object? raw) {
    final value = DateTime.tryParse(raw?.toString() ?? '');
    return value == null
        ? 'Not available yet'
        : DateFormat('dd MMM yyyy, hh:mm a').format(value.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<CollectionProvider>();
    final allowed = p.currentUser?.isSuperAdmin == true;
    final snapshots = (cloud?['snapshots'] as List?) ?? const [];
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Backup & Restore'),
          automaticallyImplyLeading: !busy,
        ),
        body: !allowed
            ? const Center(
                child: Text(
                  'Sign in as Super Admin to back up or restore all data.',
                ),
              )
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      const Text(
                        'Purva + Manas • All data',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Bills, receipts, ledgers, stock, orders, settings and staff data. Download a complete file to include uploaded bill, outlet, product and fuel photos.',
                      ),
                      const SizedBox(height: 20),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Automatic backup',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                'Cloud records and uploaded photos: hourly, even when the app is closed. Local device data: hourly while Super Admin is using the app and online. Unsynced data on other devices is included after those devices sync.',
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'Server copy: ${date(cloud?['server']?['createdAt'])}',
                              ),
                              Text(
                                'Device copy: ${snapshots.isEmpty ? 'No verified copy yet' : date((snapshots.first as Map)['createdAt'])}',
                              ),
                              const Text(
                                'Older backups are retained. Backups remain private and survive clearing this app.',
                              ),
                              if (p.backupError != null)
                                Text(
                                  p.backupError!,
                                  style: const TextStyle(color: Colors.red),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          FilledButton.icon(
                            onPressed: busy
                                ? null
                                : () => _run(() async {
                                    progress('Saving a verified cloud copy…');
                                    if (!await p.triggerManualBackup())
                                      throw StateError(
                                        p.backupError ??
                                            'Resume sync before creating a new backup.',
                                      );
                                    progress(
                                      'Backing up cloud records and photos…',
                                    );
                                    await service.backUpServer();
                                    await _refresh();
                                    progress(
                                      'Cloud data backup saved and checksum verified.',
                                    );
                                  }),
                            icon: const Icon(Icons.cloud_upload_outlined),
                            label: const Text('Back up now'),
                          ),
                          OutlinedButton.icon(
                            onPressed: busy
                                ? null
                                : () => _run(() async {
                                    await p.exportCompleteBackup(
                                      progress: progress,
                                    );
                                    progress(
                                      'Complete backup downloaded. Keep this file in a safe place; it contains private business and staff data.',
                                    );
                                  }),
                            icon: const Icon(Icons.download),
                            label: const Text('Download all data + photos'),
                          ),
                          OutlinedButton.icon(
                            onPressed: busy ? null : () => _run(_upload),
                            icon: const Icon(Icons.upload_file),
                            label: const Text('Upload / restore backup'),
                          ),
                        ],
                      ),
                      if (busy) ...[
                        const SizedBox(height: 16),
                        const LinearProgressIndicator(),
                      ],
                      if (message != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: Text(
                            message!,
                            style: TextStyle(
                              color: error
                                  ? Colors.red.shade700
                                  : Colors.teal.shade800,
                            ),
                          ),
                        ),
                      if (p.restorePaused)
                        Card(
                          color: const Color(0xfffff4d5),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Recovery mode: editing and cloud sync are paused. Review the restored records. Resuming sync merges them with current cloud data and sends saved pending changes.',
                                ),
                                const SizedBox(height: 8),
                                FilledButton(
                                  onPressed: busy
                                      ? null
                                      : () => _run(() async {
                                          await p.resumeAfterBackupRestore();
                                          progress(
                                            'Recovery mode ended. Cloud sync resumed.',
                                          );
                                        }),
                                  child: const Text('Resume cloud sync'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Saved device backups',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: busy ? null : () => _run(_refresh),
                            icon: const Icon(Icons.refresh),
                          ),
                        ],
                      ),
                      const Text(
                        'After clearing software, sign in as Super Admin and restore a saved copy here, or upload your downloaded file. Current cloud photos remain available.',
                      ),
                      if (snapshots.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(16),
                          child: Text(
                            'No device copies found. Use Back up now to create the first copy.',
                          ),
                        ),
                      for (final snapshot in snapshots.take(10))
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.cloud_done_outlined),
                          title: Text(date(snapshot['createdAt'])),
                          subtitle: Text(
                            '${((snapshot['size'] as num? ?? 0) / 1024).toStringAsFixed(0)} KB • Both firms',
                          ),
                          trailing: TextButton(
                            onPressed: busy
                                ? null
                                : () => _run(() async {
                                    progress('Verifying cloud backup…');
                                    final bytes = await service.readCloud(
                                      Map<String, dynamic>.from(
                                        snapshot as Map,
                                      ),
                                    );
                                    await _restore(
                                      PortableBackupService.decode(bytes),
                                    );
                                  }),
                            child: const Text('Restore'),
                          ),
                        ),
                      const Divider(),
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => OfflineStorageBackupDialog.show(context),
                        child: const Text(
                          'Local data file / desktop backup folders',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
