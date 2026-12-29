import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import 'package:geolocator/geolocator.dart';
import '../models/fuel_entry.dart';
import '../providers/auth_provider.dart';
import '../services/fuel_service.dart';
import '../services/fuel_photo_service.dart';
import '../services/fuel_map_service.dart';
import '../services/fuel_amount_service.dart';
import '../utils/theme.dart';

class FuelUploadScreen extends StatefulWidget {
  final FuelService? service;
  final Future<FuelCapture?> Function(BuildContext)? capture;
  final Future<int?> Function(Uint8List)? extractAmount;
  final Future<Position> Function()? locate;
  final FuelMapService? mapService;
  const FuelUploadScreen({
    super.key,
    this.service,
    this.capture,
    this.extractAmount,
    this.locate,
    this.mapService,
  });
  @override
  State<FuelUploadScreen> createState() => _FuelUploadScreenState();
}

class _FuelUploadScreenState extends State<FuelUploadScreen> {
  late final FuelService _service = widget.service ?? FuelService();
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  List<String> _vehicles = [];
  String? _vehicle, _error;
  String _fuel = 'CNG';
  bool _loading = true, _busy = false, _submitted = false;
  bool _capturing = false;
  int _captureOperation = 0;
  String? _status;
  FuelCapture? _capture;
  FuelEntry? _submission;
  Uint8List? _stamped;
  FuelMapContext? _mapContext;
  Future<FuelMapContext>? _mapRequest;
  bool _loadingMap = false;
  bool _readingAmount = false;
  int _amountOperation = 0, _amountRevision = 0;
  int? _suggestedAmount;
  String? _amountMessage;
  bool _locating = false;
  String? _locationError;
  int _locationOperation = 0;
  Completer<void>? _locationCancellation;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadVehicles());
  }

  @override
  void dispose() {
    _stopLocation();
    _amount.dispose();
    _capture = null;
    _stamped = null;
    super.dispose();
  }

  Future<void> _loadVehicles() async {
    if (!mounted) return;
    final user = context.read<AuthProvider>().currentUser;
    if (user?.isDriver != true) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final vehicles = await _service.loadVehicles(user!);
      if (mounted) {
        setState(() {
          _vehicles = vehicles;
          if (!_vehicles.contains(_vehicle)) {
            _vehicle = vehicles.isNotEmpty ? vehicles.first : null;
          }
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _takePhoto() async {
    _stopLocation();
    final operation = ++_captureOperation;
    ++_amountOperation;
    setState(() {
      _readingAmount = false;
      _suggestedAmount = null;
      _amountMessage = null;
      _busy = true;
      _capturing = true;
      _status = 'Opening camera…';
      _error = null;
      _capture = null;
      _mapContext = null;
      _mapRequest = null;
      _loadingMap = false;
      _locationError = null;
      _locating = false;
    });
    // Native camera is another Activity. Request GPS after returning, while
    // this app is foreground, instead of expiring its deadline in the camera.
    try {
      final result = await (widget.capture != null
          ? widget.capture!(context)
          : captureFuelPhoto(
              context,
              onStatus: (status) {
                if (mounted && operation == _captureOperation) {
                  setState(() => _status = status);
                }
              },
            ));
      if (mounted && operation == _captureOperation && result != null) {
        setState(() => _capture = result);
        unawaited(_readAmount(result));
        if (!result.hasLocation) {
          unawaited(_attachLocation(result, _requestLocation()));
        } else {
          _stopLocation();
          _loadMap(result);
        }
      } else if (operation == _captureOperation) {
        _stopLocation();
      }
    } catch (e) {
      if (mounted && operation == _captureOperation) {
        _stopLocation();
        setState(() => _error = 'Could not capture photo. $e');
      }
    } finally {
      if (mounted && operation == _captureOperation) {
        setState(() {
          _busy = false;
          _capturing = false;
          _status = null;
        });
      }
    }
  }

  void _stopLocation() {
    ++_locationOperation;
    final cancellation = _locationCancellation;
    if (cancellation != null && !cancellation.isCompleted) {
      cancellation.complete();
    }
    _locationCancellation = null;
  }

  Future<({Position? position, String? error})> _requestLocation() async {
    final cancellation = Completer<void>();
    _locationCancellation = cancellation;
    try {
      final position = await (widget.locate != null
          ? widget.locate!().timeout(const Duration(seconds: 30))
          : getFuelPosition(cancelled: cancellation.future));
      return (position: position, error: null);
    } catch (e) {
      return (position: null, error: e.toString());
    } finally {
      if (!cancellation.isCompleted) cancellation.complete();
    }
  }

  Future<void> _attachLocation(
    FuelCapture photo,
    Future<({Position? position, String? error})> request,
  ) async {
    final operation = ++_locationOperation;
    setState(() {
      _locating = true;
      _locationError = null;
    });
    var result = await request;
    if (!mounted ||
        operation != _locationOperation ||
        !identical(_capture, photo)) {
      return;
    }
    // A long camera session can outlive its warm fix. Request a new one once.
    if (result.position != null &&
        !isUsableFuelPosition(result.position!, DateTime.now())) {
      result = await _requestLocation();
      if (!mounted ||
          operation != _locationOperation ||
          !identical(_capture, photo)) {
        return;
      }
    }
    final position = result.position;
    setState(() {
      _locating = false;
      if (position == null) {
        _locationError =
            result.error ??
            'GPS is not ready. Your photo is kept. Tap Retry GPS.';
      } else if (!isUsableFuelPosition(position, DateTime.now())) {
        _locationError =
            'GPS is not accurate enough. Your photo is kept. Tap Retry GPS near the pump.';
      } else if (position.timestamp
              .toUtc()
              .difference(photo.capturedAt.toUtc())
              .abs() >
          const Duration(minutes: 2)) {
        _locationError =
            'This photo is over two minutes old. Retake it at the pump to attach an accurate capture location.';
      } else {
        _capture = photo.withPosition(position);
        _loadMap(_capture!);
      }
    });
  }

  void _loadMap(FuelCapture photo) {
    final operation = _captureOperation;
    _loadingMap = true;
    final request = (widget.mapService ?? FuelMapService())
        .load(photo.latitude!, photo.longitude!)
        .timeout(
          const Duration(seconds: 5),
          onTimeout: () => const FuelMapContext(),
        )
        .catchError((_) => const FuelMapContext());
    _mapRequest = request;
    unawaited(
      request.then((value) {
        if (!mounted ||
            operation != _captureOperation ||
            !identical(_mapRequest, request) ||
            _submitted) {
          return;
        }
        setState(() {
          _loadingMap = false;
          if (_submission == null) _mapContext = value;
        });
      }),
    );
  }

  void _retryLocation() {
    final photo = _capture;
    if (photo == null || _locating || _busy) return;
    _stopLocation();
    unawaited(_attachLocation(photo, _requestLocation()));
  }

  Future<void> _openLocationSettings(bool app) async {
    try {
      final opened = await (app
          ? Geolocator.openAppSettings()
          : Geolocator.openLocationSettings());
      if (!opened) throw StateError('Settings unavailable');
    } catch (_) {
      if (mounted) {
        setState(
          () => _locationError =
              'Open phone Settings → Apps → Purva Enterprises → Permissions → Location. Allow while using the app and enable Precise location.',
        );
      }
    }
  }

  Future<void> _readAmount(FuelCapture capture) async {
    final operation = ++_amountOperation;
    final revision = _amountRevision;
    final wasEmpty = _amount.text.trim().isEmpty;
    setState(() => _readingAmount = true);
    int? amount;
    try {
      amount = await (widget.extractAmount ?? FuelAmountService().extract)(
        capture.bytes,
      ).timeout(const Duration(seconds: 30));
    } catch (_) {}
    if (!mounted || operation != _amountOperation || _submission != null) {
      return;
    }
    setState(() {
      _readingAmount = false;
      if (amount == null || amount <= 0 || amount > 100000000) {
        _amountMessage =
            'Could not read the amount clearly. Enter it manually.';
      } else if (wasEmpty &&
          revision == _amountRevision &&
          _amount.text.trim().isEmpty) {
        _amount.text = (amount / 100).toStringAsFixed(2);
        _amountMessage =
            'Amount read from photo. Please check before uploading.';
      } else {
        _suggestedAmount = amount;
        _amountMessage =
            'Photo amount: ₹${(amount / 100).toStringAsFixed(2)}. Your entered amount was kept.';
      }
    });
  }

  void _cancelCapture() {
    _stopLocation();
    ++_captureOperation;
    setState(() {
      _busy = false;
      _capturing = false;
      _status = null;
      _locating = false;
    });
  }

  Future<void> _upload() async {
    if (_busy || !(_form.currentState?.validate() ?? false)) return;
    if (_vehicle == null || !_vehicles.contains(_vehicle)) {
      setState(
        () => _error =
            'No vehicle assigned. Ask the office to assign your vehicle in Delivery Dispatch.',
      );
      return;
    }
    if (_capture == null) {
      setState(() => _error = 'Take a geo-tagged photo first.');
      return;
    }
    if (!_capture!.hasLocation) {
      setState(
        () => _locationError =
            'Attach GPS before uploading. Your photo and amount are kept.',
      );
      return;
    }
    final user = context.read<AuthProvider>().currentUser;
    if (user?.isDriver != true) return;
    setState(() {
      ++_amountOperation;
      _readingAmount = false;
      _busy = true;
      _status = 'Preparing photo…';
      _error = null;
    });
    try {
      final c = _capture!;
      if (_submission == null && _mapRequest != null) {
        _status = 'Adding location stamp…';
        _mapContext = await _mapRequest!.timeout(
          const Duration(seconds: 5),
          onTimeout: () => _mapContext ?? const FuelMapContext(),
        );
      }
      _submission ??= FuelEntry(
        id: const Uuid().v4(),
        date: FuelEntry.dateKey(c.capturedAt),
        driverId: user!.id,
        driverName: user.plainName,
        vehicleNumber: _vehicle!,
        fuelType: _fuel,
        pumpName: '',
        address: _mapContext?.address.isNotEmpty == true
            ? _mapContext!.address
            : c.address,
        amountPaise: (double.parse(_amount.text) * 100).round(),
        capturedAt: c.capturedAt,
        locationCapturedAt: c.locationCapturedAt!,
        latitude: c.latitude!,
        longitude: c.longitude!,
        accuracy: c.accuracy!,
      );
      _stamped ??= await stampFuelPhoto(
        c,
        _submission!,
        mapContext: _mapContext,
      );
      if (mounted) setState(() => _status = 'Uploading fuel entry…');
      await _service.upload(user!, _submission!, _stamped!);
      if (mounted) {
        setState(() {
          _submitted = true;
          _capture = null;
          _stamped = null;
          _submission = null;
          _amount.clear();
          _amountMessage = null;
          _suggestedAmount = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          // A rejected request was not saved. Allow correction or a fresh photo.
          // Uncertain network failures keep the same ID and bytes for safe retry.
          if (_stamped == null ||
              (e is FuelServiceException &&
                  [400, 401, 403, 413].contains(e.statusCode))) {
            _submission = null;
            _stamped = null;
          }
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().currentUser;
    if (user?.isDriver != true) {
      return Scaffold(
        appBar: AppBar(title: const Text('Fuel entry')),
        body: const Center(child: Text('Driver login required.')),
      );
    }
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('CNG / Petrol entry'),
          backgroundColor: AppTheme.primary,
          foregroundColor: Colors.white,
          iconTheme: const IconThemeData(color: Colors.white),
          titleTextStyle: const TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
          leading: IconButton(
            key: const ValueKey('fuel_back'),
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back, color: Colors.white),
            onPressed: _busy ? null : () => Navigator.of(context).maybePop(),
          ),
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: _submitted
                ? _success()
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: Form(
                      key: _form,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Record a refill',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Choose the fuel and take a photo. Check the amount read from the photo before uploading.',
                          ),
                          const SizedBox(height: 20),
                          TextFormField(
                            initialValue: user!.plainName,
                            readOnly: true,
                            decoration: const InputDecoration(
                              labelText: 'Driver',
                              prefixIcon: Icon(Icons.person_outline),
                            ),
                          ),
                          const SizedBox(height: 16),
                          if (_loading)
                            const LinearProgressIndicator()
                          else if (_vehicles.length == 1)
                            TextFormField(
                              key: ValueKey('fuel_vehicle_$_vehicle'),
                              initialValue: _vehicle,
                              readOnly: true,
                              decoration: const InputDecoration(
                                labelText: 'Assigned vehicle',
                                prefixIcon: Icon(Icons.local_shipping_outlined),
                              ),
                            )
                          else
                            DropdownButtonFormField<String>(
                              key: ValueKey(
                                'fuel_vehicle_${_vehicles.join('|')}',
                              ),
                              initialValue: _vehicle,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Assigned vehicle',
                              ),
                              items: _vehicles
                                  .map(
                                    (v) => DropdownMenuItem(
                                      value: v,
                                      child: Text(v),
                                    ),
                                  )
                                  .toList(),
                              onChanged:
                                  _busy ||
                                      _submission != null ||
                                      _vehicles.isEmpty
                                  ? null
                                  : (v) => setState(() => _vehicle = v),
                              validator: (v) =>
                                  v == null ? 'Select a vehicle.' : null,
                            ),
                          if (!_loading && _vehicles.isEmpty)
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'No vehicle assigned. Ask the office to assign your vehicle in Delivery Dispatch.',
                                ),
                                TextButton(
                                  onPressed: _loadVehicles,
                                  child: const Text('Refresh assigned vehicle'),
                                ),
                              ],
                            ),
                          const SizedBox(height: 16),
                          DropdownButtonFormField<String>(
                            key: const ValueKey('fuel_type'),
                            initialValue: _fuel,
                            decoration: const InputDecoration(
                              labelText: 'Fuel',
                            ),
                            items: ['CNG', 'Petrol']
                                .map(
                                  (v) => DropdownMenuItem(
                                    value: v,
                                    child: Text(v),
                                  ),
                                )
                                .toList(),
                            onChanged: _busy || _submission != null
                                ? null
                                : (v) => setState(() => _fuel = v!),
                          ),
                          const SizedBox(height: 16),
                          if (_submission == null)
                            OutlinedButton.icon(
                              key: const ValueKey('fuel_camera'),
                              onPressed: _busy || _loading || _vehicles.isEmpty
                                  ? null
                                  : _takePhoto,
                              icon: const Icon(Icons.camera_alt_outlined),
                              label: Text(
                                _capture == null
                                    ? 'Take photo'
                                    : 'Retake photo',
                              ),
                            ),
                          if (_capture != null && _submission == null) ...[
                            const SizedBox(height: 12),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Image.memory(
                                _capture!.bytes,
                                height: 180,
                                fit: BoxFit.cover,
                              ),
                            ),
                          ],
                          if (_capture != null) ...[
                            const SizedBox(height: 8),
                            if (_capture!.hasLocation)
                              Text(
                                'GPS attached • accuracy ±${_capture!.accuracy!.round()} m',
                                style: const TextStyle(
                                  color: Colors.teal,
                                  fontWeight: FontWeight.w700,
                                ),
                              )
                            else if (_locating)
                              const Text(
                                'Connecting GPS… Your photo is kept. You can check or edit the amount now.',
                              ),
                            if (_locationError != null)
                              Text(
                                _locationError!,
                                style: const TextStyle(
                                  color: Colors.deepOrange,
                                ),
                              ),
                            if (!_capture!.hasLocation && !_locating)
                              TextButton.icon(
                                key: const ValueKey('fuel_retry_gps'),
                                onPressed: _busy ? null : _retryLocation,
                                icon: const Icon(Icons.my_location),
                                label: const Text('Retry GPS'),
                              ),
                            if (_locationError != null && !kIsWeb)
                              Wrap(
                                children: [
                                  TextButton(
                                    onPressed: () =>
                                        _openLocationSettings(false),
                                    child: const Text('Location settings'),
                                  ),
                                  TextButton(
                                    onPressed: () =>
                                        _openLocationSettings(true),
                                    child: const Text('App permissions'),
                                  ),
                                ],
                              ),
                          ],
                          if (_capture?.hasLocation == true &&
                              _submission == null) ...[
                            if (_loadingMap)
                              const Padding(
                                padding: EdgeInsets.only(top: 8),
                                child: Text(
                                  'Loading map and address…',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                            if (_mapContext != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (_mapContext!.mapPng != null)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          right: 10,
                                        ),
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          child: Image.memory(
                                            _mapContext!.mapPng!,
                                            width: 100,
                                            height: 100,
                                            semanticLabel:
                                                'Map of captured GPS location',
                                          ),
                                        ),
                                      ),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            _mapContext!.title.isEmpty
                                                ? 'GPS location recorded'
                                                : _mapContext!.title,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          Text(
                                            _mapContext!.address.isEmpty
                                                ? 'Map/address unavailable. GPS coordinates will appear on the photo.'
                                                : _mapContext!.address,
                                            style: const TextStyle(
                                              fontSize: 12,
                                            ),
                                          ),
                                          if (_mapContext!.mapPng != null ||
                                              _mapContext!.address.isNotEmpty)
                                            const Text(
                                              '© OpenStreetMap contributors\nopenstreetmap.org/copyright',
                                              style: TextStyle(fontSize: 10),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                          const SizedBox(height: 16),
                          TextFormField(
                            key: const ValueKey('fuel_amount'),
                            controller: _amount,
                            onChanged: (_) => _amountRevision++,
                            readOnly: _busy || _submission != null,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                RegExp(r'[0-9.]'),
                              ),
                            ],
                            decoration: const InputDecoration(
                              labelText: 'Amount paid',
                              prefixText: '₹ ',
                            ),
                            validator: (v) {
                              final n = double.tryParse(v ?? '');
                              return n == null ||
                                      !n.isFinite ||
                                      n <= 0 ||
                                      n > 1000000 ||
                                      !RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(v!)
                                  ? 'Enter a valid amount (up to two decimals).'
                                  : null;
                            },
                          ),
                          if (_readingAmount)
                            const Text(
                              'Reading amount from photo… You can also type it now.',
                            ),
                          if (_amountMessage != null)
                            Text(
                              _amountMessage!,
                              style: const TextStyle(fontSize: 13),
                            ),
                          if (_capture != null &&
                              !_readingAmount &&
                              _submission == null)
                            TextButton.icon(
                              key: const ValueKey('fuel_retry_amount'),
                              onPressed: _busy
                                  ? null
                                  : () => _readAmount(_capture!),
                              icon: const Icon(Icons.document_scanner_outlined),
                              label: const Text('Read amount again'),
                            ),
                          if (_suggestedAmount != null && _submission == null)
                            TextButton(
                              key: const ValueKey('fuel_use_photo_amount'),
                              onPressed: _busy
                                  ? null
                                  : () => setState(() {
                                      _amount.text = (_suggestedAmount! / 100)
                                          .toStringAsFixed(2);
                                      _amountRevision++;
                                      _suggestedAmount = null;
                                      _amountMessage =
                                          'Amount read from photo. Please check before uploading.';
                                    }),
                              child: const Text('Use amount from photo'),
                            ),
                          if (_busy)
                            const Padding(
                              padding: EdgeInsets.all(12),
                              child: LinearProgressIndicator(),
                            ),
                          if (_status != null)
                            Text(_status!, textAlign: TextAlign.center),
                          if (_capturing)
                            TextButton(
                              key: const ValueKey('fuel_cancel_capture'),
                              onPressed: _cancelCapture,
                              child: const Text('Cancel'),
                            ),
                          if (_error != null)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Text(
                                _error!,
                                style: const TextStyle(color: Colors.red),
                              ),
                            ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            key: const ValueKey('fuel_upload'),
                            onPressed:
                                _busy ||
                                    _loading ||
                                    _vehicles.isEmpty ||
                                    _capture?.hasLocation != true
                                ? null
                                : _upload,
                            icon: const Icon(Icons.cloud_upload_outlined),
                            label: Text(
                              _submission == null
                                  ? 'Upload fuel entry'
                                  : 'Retry upload',
                            ),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'After upload, only Super Admin can view the photo or delete the entry.',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.blueGrey,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _success() => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.check_circle, size: 64, color: Colors.teal),
        const SizedBox(height: 16),
        const Text(
          'Fuel entry uploaded',
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        const Text(
          'Super Admin can now view the photo and refill details.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Done'),
        ),
      ],
    ),
  );
}
