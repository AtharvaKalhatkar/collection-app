import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persisted display zoom / density controller for the Accounting & Billing ERP.
///
/// Windows laptops commonly default to 125%–150% OS DPI scaling, which leaves
/// 1366×768 screens with a cramped, zoomed-in billing canvas (~1093×614 logical).
/// Defaulting Windows ERP to 85% (with quick preset switching `75%..100%` and
/// `Ctrl + - / + / 0` shortcuts) restores crisp spreadsheet-like workspace density
/// while keeping Mobile / Web untouched at 100% by default.
class ErpDisplayScaleService {
  static final ErpDisplayScaleService _instance =
      ErpDisplayScaleService._internal();
  factory ErpDisplayScaleService() => _instance;
  ErpDisplayScaleService._internal()
    : scaleNotifier = ValueNotifier<double>(platformDefaultScale);

  static const String _prefKey = 'erp_desktop_ui_scale_v1';
  static const List<double> presets = <double>[
    0.75,
    0.80,
    0.85,
    0.90,
    0.95,
    1.00,
  ];

  static double get platformDefaultScale =>
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) ? 0.85 : 1.0;

  final ValueNotifier<double> scaleNotifier;
  bool _initialized = false;

  double get currentScale => scaleNotifier.value;

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getDouble(_prefKey);
      if (saved != null && saved >= 0.70 && saved <= 1.15) {
        scaleNotifier.value = saved;
      }
    } catch (_) {
      // Fall back silently to platform default when prefs unavailable.
    }
  }

  Future<void> setScale(double scale) async {
    final clamped = (scale.clamp(0.75, 1.05) * 100).round() / 100.0;
    if ((scaleNotifier.value - clamped).abs() < 0.005) return;
    scaleNotifier.value = clamped;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_prefKey, clamped);
    } catch (_) {
      // Best-effort persistence (e.g. unit tests without binding).
    }
  }

  Future<void> zoomOut() async {
    final current = scaleNotifier.value;
    for (int i = presets.length - 1; i >= 0; i--) {
      if (presets[i] < current - 0.01) {
        await setScale(presets[i]);
        return;
      }
    }
    await setScale(presets.first);
  }

  Future<void> zoomIn() async {
    final current = scaleNotifier.value;
    for (final preset in presets) {
      if (preset > current + 0.01) {
        await setScale(preset);
        return;
      }
    }
    await setScale(presets.last);
  }

  Future<void> resetToDefault() => setScale(platformDefaultScale);
}
