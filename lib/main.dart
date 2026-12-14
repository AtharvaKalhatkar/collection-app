import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'services/location_tracking_service.dart';
import 'services/supabase_service.dart';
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
    await SupabaseService().init();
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
        title: 'Purva Enterprises',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        builder: (context, child) {
          final windowMediaQuery = MediaQuery.of(context);
          // Clamp text scale factor between 0.85 and 1.15 so accessibility scaling
          // remains legible without breaking compact rows or overflowing controls.
          final clampedScaler = windowMediaQuery.textScaler.clamp(
            minScaleFactor: 0.85,
            maxScaleFactor: 1.15,
          );

          return MediaQuery(
            data: windowMediaQuery.copyWith(textScaler: clampedScaler),
            child: child ?? const SizedBox.shrink(),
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
              if (_isDesktopErpHost && (auth.currentUser?.isOffice ?? false)) {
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

/// Windows, Linux and macOS open straight into the office ERP: desk billing
/// runs on Tally-style F-keys and never needs the phone navigation shell.
bool get _isDesktopErpHost =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS);
