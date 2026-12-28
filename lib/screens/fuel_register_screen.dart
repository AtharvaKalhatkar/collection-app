import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/fuel_entry.dart';
import '../providers/auth_provider.dart';
import '../services/fuel_service.dart';
import '../utils/theme.dart';

class FuelRegisterScreen extends StatefulWidget {
  final FuelService? service;
  const FuelRegisterScreen({super.key, this.service});
  @override
  State<FuelRegisterScreen> createState() => _FuelRegisterScreenState();
}

class _FuelRegisterScreenState extends State<FuelRegisterScreen> {
  late final FuelService _service = widget.service ?? FuelService();
  String _date = FuelEntry.dateKey(DateTime.now());
  List<FuelEntry> _entries = [];
  bool _loading = true;
  String? _error;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    if (!mounted) return;
    final user = context.read<AuthProvider>().currentUser;
    if (user?.isSuperAdmin != true) return;
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
      _entries = [];
    });
    try {
      final entries = await _service.list(user!, _date);
      if (mounted && request == _request) setState(() => _entries = entries);
    } catch (e) {
      if (mounted && request == _request) setState(() => _error = e.toString());
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  Future<void> _pickDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(_date),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (selected != null && mounted) {
      setState(() => _date = DateFormat('yyyy-MM-dd').format(selected));
      await _load();
    }
  }

  Future<void> _open(FuelEntry entry) async {
    final user = context.read<AuthProvider>().currentUser;
    if (user?.isSuperAdmin != true) return;
    final removed = await showDialog<bool>(
      context: context,
      builder: (_) => _FuelPhotoDialog(entry: entry, service: _service),
    );
    if (removed == true && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (context.watch<AuthProvider>().currentUser?.isSuperAdmin != true) {
      return Scaffold(
        appBar: AppBar(title: const Text('CNG / Petrol records')),
        body: const Center(child: Text('Super Admin access required.')),
      );
    }
    final money = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 2,
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('CNG / Petrol records'),
        backgroundColor: AppTheme.primary,
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white),
        actionsIconTheme: const IconThemeData(color: Colors.white),
        titleTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 12,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        OutlinedButton.icon(
                          key: const ValueKey('fuel_date'),
                          onPressed: _pickDate,
                          icon: const Icon(Icons.calendar_month),
                          label: Text(
                            DateFormat(
                              'dd MMM yyyy',
                            ).format(DateTime.parse(_date)),
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            setState(
                              () => _date = FuelEntry.dateKey(DateTime.now()),
                            );
                            _load();
                          },
                          child: const Text('Today'),
                        ),
                        const Text('Capture date • India time'),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Tap a refill to view its GPS photo and details.',
                    ),
                    const SizedBox(height: 8),
                    if (!_loading && _error == null)
                      Text(
                        '${_entries.length} refills • ${_entries.map((e) => e.vehicleNumber).toSet().length} vehicles • ${money.format(_entries.fold<int>(0, (s, e) => s + e.amountPaise) / 100)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 18,
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!),
                              TextButton(
                                onPressed: _load,
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : _entries.isEmpty
                    ? const Center(child: Text('No refills on this date.'))
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                        itemCount: _entries.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final e = _entries[index];
                          return Card(
                            child: InkWell(
                              key: ValueKey('fuel_entry_${e.id}'),
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => _open(e),
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      e.vehicleNumber,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 18,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      '${e.driverName} • ${DateFormat('hh:mm a').format(e.indiaCapturedAt)}',
                                    ),
                                    if (e.pumpName.isNotEmpty) Text(e.pumpName),
                                    if (e.address.isNotEmpty) Text(e.address),
                                    const SizedBox(height: 12),
                                    Wrap(
                                      spacing: 16,
                                      runSpacing: 8,
                                      children: [
                                        Text(
                                          '${e.fuelType} • ${money.format(e.amount)}',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w800,
                                            color: AppTheme.primary,
                                            fontSize: 17,
                                          ),
                                        ),
                                        const Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.photo_camera_outlined,
                                              size: 18,
                                            ),
                                            SizedBox(width: 6),
                                            Text('View GPS photo'),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FuelPhotoDialog extends StatefulWidget {
  final FuelEntry entry;
  final FuelService service;
  const _FuelPhotoDialog({required this.entry, required this.service});
  @override
  State<_FuelPhotoDialog> createState() => _FuelPhotoDialogState();
}

class _FuelPhotoDialogState extends State<_FuelPhotoDialog> {
  Uint8List? _photo;
  String? _error;
  bool _loading = true, _deleting = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    if (!mounted) return;
    final user = context.read<AuthProvider>().currentUser;
    if (user?.isSuperAdmin != true) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final photo = await widget.service.photo(user!, widget.entry);
      if (mounted) setState(() => _photo = photo);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _delete() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete fuel entry?'),
        content: const Text(
          'This permanently removes the entry and its photo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    final user = context.read<AuthProvider>().currentUser;
    if (user?.isSuperAdmin != true) return;
    setState(() {
      _deleting = true;
      _error = null;
    });
    try {
      await widget.service.delete(user!, widget.entry);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _deleting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (context.watch<AuthProvider>().currentUser?.isSuperAdmin != true) {
      _photo = null;
      return const AlertDialog(content: Text('Super Admin access required.'));
    }
    final e = widget.entry;
    return PopScope(
      canPop: !_deleting,
      child: AlertDialog(
        title: Text('${e.vehicleNumber} • ${e.fuelType}'),
        content: SizedBox(
          width: 720,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${e.driverName} • ₹${e.amount.toStringAsFixed(2)}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                if (e.pumpName.isNotEmpty) Text(e.pumpName),
                if (e.address.isNotEmpty) Text(e.address),
                Text(
                  '${DateFormat('dd MMM yyyy, hh:mm a').format(e.indiaCapturedAt)} IST',
                ),
                SelectableText(
                  'GPS ${e.latitude.toStringAsFixed(6)}, ${e.longitude.toStringAsFixed(6)} • ±${e.accuracy.round()} m',
                ),
                TextButton.icon(
                  icon: const Icon(Icons.location_on_outlined),
                  label: const Text('Open GPS location in Maps'),
                  onPressed: () async {
                    final uri = Uri.https('www.google.com', '/maps/search/', {
                      'api': '1',
                      'query': '${e.latitude},${e.longitude}',
                    });
                    try {
                      if (!await launchUrl(
                        uri,
                        mode: LaunchMode.externalApplication,
                      )) {
                        throw StateError('Could not open Maps.');
                      }
                    } catch (_) {
                      if (mounted) {
                        setState(
                          () => _error =
                              'Could not open Maps. Use the GPS coordinates above.',
                        );
                      }
                    }
                  },
                ),
                const SizedBox(height: 12),
                if (_loading) const Center(child: CircularProgressIndicator()),
                if (_photo != null)
                  InteractiveViewer(
                    child: Image.memory(
                      _photo!,
                      fit: BoxFit.contain,
                      gaplessPlayback: false,
                    ),
                  ),
                if (_error != null)
                  Text(_error!, style: const TextStyle(color: Colors.red)),
                if (!_loading && _photo == null)
                  TextButton(
                    onPressed: _load,
                    child: const Text('Retry photo'),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: _deleting ? null : _delete,
            icon: const Icon(Icons.delete_outline, color: Colors.red),
            label: Text(_deleting ? 'Deleting…' : 'Delete entry'),
          ),
          TextButton(
            onPressed: _deleting ? null : () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}
