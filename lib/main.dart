import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'services/erp_display_scale_service.dart';
import 'services/location_tracking_service.dart';
import 'services/supabase_service.dart';
import 'widgets/auto_dismiss_scaffold_messenger.dart';
import 'widgets/desktop_keyboard_workspace.dart';
import 'providers/collection_provider.dart';
import 'providers/auth_provider.dart';
import 'screens/main_navigation_shell.dart';
import 'screens/login_screen.dart';
import 'screens/office_billing_hub_screen.dart';
import 'utils/theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Set system UI chrome for seamless Android status and navigation bars
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Colors.white,
      systemNavigationBarIconBrightness: Brightness.dark,
      systemNavigationBarDividerColor: Colors.transparent,
    ),
  );

  try {
    await ErpDisplayScaleService().init().timeout(const Duration(seconds: 2));
  } catch (e) {
    debugPrint('Display preference startup notice: $e');
  }
  try {
    await SupabaseService().init().timeout(const Duration(seconds: 4));
  } catch (e) {
    debugPrint('Supabase startup notice: $e');
  }
  runApp(const DailyCollectionApp());
}

class DailyCollectionApp extends StatefulWidget {
  const DailyCollectionApp({super.key});

  @override
  State<DailyCollectionApp> createState() => _DailyCollectionAppState();
}

class _DailyCollectionAppState extends State<DailyCollectionApp>
    with WidgetsBindingObserver {
  CollectionProvider? _collectionProviderRef;
  DateTime? _lastResumeSyncAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !SupabaseService().isTestMode) {
      LocationTrackingService().onAppResumed();
      final now = DateTime.now();
      if (_lastResumeSyncAt == null ||
          now.difference(_lastResumeSyncAt!).inSeconds >= 45) {
        _lastResumeSyncAt = now;
        _collectionProviderRef?.syncLightweightOperationalIfStale(
          minAge: const Duration(seconds: 45),
          notify: true,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthProvider()),
        ChangeNotifierProxyProvider<AuthProvider, CollectionProvider>(
          create: (_) => CollectionProvider(),
          update: (_, auth, collection) {
            final provider = collection ?? CollectionProvider();
            _collectionProviderRef = provider;
            provider.onUsersSynced = auth.applySyncedUsers;
            LocationTrackingService().syncWithAuth(
              auth: auth,
              collectionProvider: provider,
            );
            return provider;
          },
        ),
      ],
      child: MaterialApp(
        title: isWindowsErpHost ? 'Purva & Manas ERP' : 'Purva Enterprises',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        scrollBehavior: const _AppScrollBehavior(),
        builder: (context, child) {
          final windowMediaQuery = MediaQuery.of(context);
          // Clamp text scale factor between 0.85 and 1.15 so accessibility scaling
          // remains legible without breaking compact rows or overflowing controls.
          final clampedScaler = windowMediaQuery.textScaler.clamp(
            minScaleFactor: 0.85,
            maxScaleFactor: 1.15,
          );

          return AutoDismissScaffoldMessenger(
            child: ValueListenableBuilder<double>(
              valueListenable: ErpDisplayScaleService().scaleNotifier,
              builder: (context, uiScale, _) {
                final isTouchWeb =
                    kIsWeb &&
                    (defaultTargetPlatform == TargetPlatform.iOS ||
                        defaultTargetPlatform == TargetPlatform.android);
                final screen = isTouchWeb
                    ? (child ?? const SizedBox.shrink())
                    : DesktopKeyboardWorkspace(
                        child: child ?? const SizedBox.shrink(),
                      );
                if ((uiScale - 1.0).abs() <= 0.005) {
                  return MediaQuery(
                    data: windowMediaQuery.copyWith(textScaler: clampedScaler),
                    child: screen,
                  );
                }
                return LayoutBuilder(
                  builder: (context, constraints) {
                    final logicalW = constraints.maxWidth.isFinite
                        ? constraints.maxWidth
                        : windowMediaQuery.size.width;
                    final logicalH = constraints.maxHeight.isFinite
                        ? constraints.maxHeight
                        : windowMediaQuery.size.height;
                    if (logicalW <= 0 || logicalH <= 0) {
                      return MediaQuery(
                        data: windowMediaQuery.copyWith(
                          textScaler: clampedScaler,
                        ),
                        child: screen,
                      );
                    }
                    final scaledSize = Size(
                      logicalW / uiScale,
                      logicalH / uiScale,
                    );
                    return SizedBox(
                      width: logicalW,
                      height: logicalH,
                      child: OverflowBox(
                        alignment: Alignment.topLeft,
                        minWidth: scaledSize.width,
                        maxWidth: scaledSize.width,
                        minHeight: scaledSize.height,
                        maxHeight: scaledSize.height,
                        child: Transform.scale(
                          scale: uiScale,
                          alignment: Alignment.topLeft,
                          child: MediaQuery(
                            data: windowMediaQuery.copyWith(
                              size: scaledSize,
                              padding: windowMediaQuery.padding / uiScale,
                              viewPadding:
                                  windowMediaQuery.viewPadding / uiScale,
                              viewInsets: windowMediaQuery.viewInsets / uiScale,
                              textScaler: clampedScaler,
                            ),
                            child: screen,
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          );
        },
        home: Consumer<AuthProvider>(
          builder: (context, auth, _) {
            if (auth.isLoading) {
              return const Scaffold(
                backgroundColor: Color(0xFF0F172A),
                body: Center(
                  child: CircularProgressIndicator(color: Colors.white),
                ),
              );
            }
            if (auth.isAuthenticated) {
              final canUseErp = auth.currentUser?.canAccessBillingErp ?? false;
              if (isWindowsErpHost) {
                if (canUseErp) {
                  return const OfficeBillingHubScreen(isEmbedded: true);
                }
                return _WindowsErpAccessOnlyScreen(auth: auth);
              }
              if (_isDesktopErpHost && canUseErp) {
                return const OfficeBillingHubScreen(isEmbedded: true);
              }
              return const MainNavigationShell();
            }
            return const LoginScreen();
          },
        ),
      ),
    );
  }
}

/// Windows builds act as a dedicated Tally-style Accounting & Billing ERP app.
bool get isWindowsErpHost =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

/// Windows, Linux and macOS open straight into the office ERP: desk billing
/// runs on Tally-style F-keys and never needs the phone navigation shell.
bool get _isDesktopErpHost =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS);

class _AppScrollBehavior extends MaterialScrollBehavior {
  const _AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
  };

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    if (kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      return const BouncingScrollPhysics(
        decelerationRate: ScrollDecelerationRate.fast,
      );
    }
    return super.getScrollPhysics(context);
  }

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    // Skip stretch/glow overscroll shaders on WebGL PWA for smoother iOS/mobile scrolling.
    if (kIsWeb) return child;
    return super.buildOverscrollIndicator(context, child, details);
  }
}

class _WindowsErpAccessOnlyScreen extends StatelessWidget {
  final AuthProvider auth;

  const _WindowsErpAccessOnlyScreen({required this.auth});

  @override
  Widget build(BuildContext context) {
    final user = auth.currentUser;
    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Card(
            elevation: 2,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.desktop_windows_rounded,
                    size: 48,
                    color: Color(0xFF1E3A5F),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Windows Desktop ERP Only',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${user?.plainName ?? 'This user'} (${user?.roleDisplayName ?? 'Field Staff'}) does not have Accounting & Billing ERP permission.\n\nPlease sign in with Office Staff or Super Admin credentials, or use the mobile app for field work.',
                    style: const TextStyle(
                      fontSize: 13,
                      color: Color(0xFF475569),
                      height: 1.4,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      key: const ValueKey('erp_non_billing_sign_out_btn'),
                      onPressed: () => auth.logout(),
                      icon: const Icon(Icons.logout_rounded),
                      label: const Text('Sign Out & Switch Account'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
