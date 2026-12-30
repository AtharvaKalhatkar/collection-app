import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/location_tracking_service.dart';
import '../utils/theme.dart';
import '../widgets/clean_ui.dart';
import 'home_dashboard_screen.dart';
import 'collections_list_screen.dart';
import 'routes_shops_screen.dart';
import 'live_staff_locations_screen.dart';
import 'profile_screen.dart';
import 'driver_dashboard_screen.dart';
import 'office_billing_hub_screen.dart';
import 'order_dashboard_screen.dart';
import 'location_dashboard_screen.dart';

class MainNavigationShell extends StatefulWidget {
  const MainNavigationShell({super.key});

  @override
  State<MainNavigationShell> createState() => _MainNavigationShellState();
}

class _MainNavigationShellState extends State<MainNavigationShell> {
  int _currentIndex = 0;
  DateTime? _lastBackPressTime;
  String? _lastSyncedUserId;
  String _lastSyncedRoutesKey = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final auth = context.read<AuthProvider>();
      if (auth.currentUser != null) {
        final u = auth.currentUser!;
        _lastSyncedUserId = u.id;
        _lastSyncedRoutesKey =
            '${u.effectiveAssignedRouteIds.join(',')}|${u.assignedShopIds.join(',')}';
        final provider = context.read<CollectionProvider>();
        provider.setCurrentUser(u);
        provider.updateProfile(
          name: u.name,
          phone: u.phone,
          role: u.roleDisplayName,
        );
        LocationTrackingService().startTracking(
          auth: auth,
          collectionProvider: provider,
        );
        if (mounted &&
            u.isOffice &&
            MediaQuery.sizeOf(context).width >= 960) {
          _navigateToTab(3);
        }
      }
    });
  }

  void _navigateToTab(int index) {
    if (_currentIndex != index) {
      setState(() {
        _currentIndex = index;
      });
      LocationTrackingService().ensureFreshPosition();
    }
  }

  @override
  void dispose() {
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final user = auth.currentUser;
    final isSuperAdmin = user?.isSuperAdmin == true;

    if (user != null) {
      final routesKey =
          '${user.effectiveAssignedRouteIds.join(',')}|${user.assignedShopIds.join(',')}';
      if (_lastSyncedUserId != user.id || _lastSyncedRoutesKey != routesKey) {
        _lastSyncedUserId = user.id;
        _lastSyncedRoutesKey = routesKey;
        final provider = context.read<CollectionProvider>();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          provider.setCurrentUser(user);
        });
      }
    }

    if (user?.isDriver == true) {
      return const DriverDashboardScreen();
    }

    if (user?.isOrder == true) {
      return const OrderDashboardScreen();
    }

    if (user?.isLocation == true) {
      return const LocationDashboardScreen();
    }

    final mediaSize = MediaQuery.sizeOf(context);
    final useNavRail = mediaSize.width >= 960;
    final isShortViewport = mediaSize.height < 520;
    final isOfficeLaptop = useNavRail && user?.isOffice == true;
    final isAdminLaptop = useNavRail && isSuperAdmin;

    late final List<WidgetBuilder> tabBuilders;
    late final List<NavigationRailDestination> railDestinations;

    if (isOfficeLaptop) {
      tabBuilders = [
        (_) => HomeDashboardScreen(
          onNavigateToRoutes: () => _navigateToTab(2),
          onNavigateToCollections: () => _navigateToTab(1),
          onNavigateToOrders: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const OrderDashboardScreen()),
          ),
          onNavigateToProfile: () => _navigateToTab(4),
          onNavigateToTracking: null,
        ),
        (_) => CollectionsListScreen(
          onBackToOverview: () => _navigateToTab(0),
        ),
        (_) => RoutesShopsScreen(
          onBackToOverview: () => _navigateToTab(0),
        ),
        (_) => OfficeBillingHubScreen(
          isEmbedded: true,
          onOpenOverview: () => _navigateToTab(0),
        ),
        (_) => ProfileScreen(
          onBackToOverview: () => _navigateToTab(0),
        ),
      ];
      railDestinations = const [
        NavigationRailDestination(
          icon: Icon(Icons.analytics_outlined),
          selectedIcon: Icon(Icons.analytics, color: AppTheme.primary),
          label: Text('Overview'),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.receipt_long_outlined),
          selectedIcon: Icon(Icons.receipt, color: AppTheme.primary),
          label: Text('Ledger'),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.storefront_outlined),
          selectedIcon: Icon(Icons.storefront, color: AppTheme.primary),
          label: Text('Outlets'),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.point_of_sale_outlined),
          selectedIcon: Icon(Icons.point_of_sale_rounded, color: AppTheme.primary),
          label: Text('Billing ERP'),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.person_outline),
          selectedIcon: Icon(Icons.person, color: AppTheme.primary),
          label: Text('Profile'),
        ),
      ];
    } else if (isAdminLaptop) {
      tabBuilders = [
        (_) => HomeDashboardScreen(
          onNavigateToRoutes: () => _navigateToTab(2),
          onNavigateToCollections: () => _navigateToTab(1),
          onNavigateToOrders: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const OrderDashboardScreen()),
          ),
          onNavigateToProfile: () => _navigateToTab(4),
          onNavigateToTracking: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const LiveStaffLocationsScreen()),
          ),
        ),
        (_) => CollectionsListScreen(
          onBackToOverview: () => _navigateToTab(0),
        ),
        (_) => RoutesShopsScreen(
          onBackToOverview: () => _navigateToTab(0),
        ),
        (_) => OfficeBillingHubScreen(
          isEmbedded: true,
          onOpenOverview: () => _navigateToTab(0),
        ),
        (_) => ProfileScreen(
          onBackToOverview: () => _navigateToTab(0),
        ),
      ];
      railDestinations = const [
        NavigationRailDestination(
          icon: Icon(Icons.analytics_outlined),
          selectedIcon: Icon(Icons.analytics, color: AppTheme.primary),
          label: Text('Overview'),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.receipt_long_outlined),
          selectedIcon: Icon(Icons.receipt, color: AppTheme.primary),
          label: Text('Ledger'),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.storefront_outlined),
          selectedIcon: Icon(Icons.storefront, color: AppTheme.primary),
          label: Text('Outlets'),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.point_of_sale_outlined),
          selectedIcon: Icon(Icons.point_of_sale_rounded, color: AppTheme.primary),
          label: Text('Billing ERP'),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.person_outline),
          selectedIcon: Icon(Icons.person, color: AppTheme.primary),
          label: Text('Profile'),
        ),
      ];
    } else {
      tabBuilders = <WidgetBuilder>[
        (_) => HomeDashboardScreen(
          onNavigateToRoutes: () => _navigateToTab(2),
          onNavigateToCollections: () => _navigateToTab(1),
          onNavigateToOrders: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const OrderDashboardScreen()),
          ),
          onNavigateToProfile: () => _navigateToTab(3),
          onNavigateToTracking: isSuperAdmin
              ? () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const LiveStaffLocationsScreen()),
                  )
              : null,
        ),
        (_) => CollectionsListScreen(
          onBackToOverview: () => _navigateToTab(0),
        ),
        (_) => RoutesShopsScreen(
          onBackToOverview: () => _navigateToTab(0),
        ),
        (_) => ProfileScreen(
          onBackToOverview: () => _navigateToTab(0),
        ),
      ];
      railDestinations = const [
        NavigationRailDestination(
          icon: Icon(Icons.analytics_outlined),
          selectedIcon: Icon(Icons.analytics, color: AppTheme.primary),
          label: Text('Overview'),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.receipt_long_outlined),
          selectedIcon: Icon(Icons.receipt_long, color: AppTheme.primary),
          label: Text('Ledger'),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.storefront_outlined),
          selectedIcon: Icon(Icons.storefront, color: AppTheme.primary),
          label: Text('Outlets'),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.person_outline),
          selectedIcon: Icon(Icons.person, color: AppTheme.primary),
          label: Text('Profile'),
        ),
      ];
    }

    const destinations = <NavigationDestination>[
      NavigationDestination(
        icon: Icon(Icons.analytics_outlined),
        selectedIcon: Icon(Icons.analytics, color: AppTheme.primary),
        label: 'Overview',
      ),
      NavigationDestination(
        icon: Icon(Icons.receipt_long_outlined),
        selectedIcon: Icon(Icons.receipt_long, color: AppTheme.primary),
        label: 'Ledger',
      ),
      NavigationDestination(
        icon: Icon(Icons.storefront_outlined),
        selectedIcon: Icon(Icons.storefront, color: AppTheme.primary),
        label: 'Outlets',
      ),
      NavigationDestination(
        icon: Icon(Icons.person_outline),
        selectedIcon: Icon(Icons.person, color: AppTheme.primary),
        label: 'Profile',
      ),
    ];

    final clampedIndex = _currentIndex.clamp(0, tabBuilders.length - 1);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_currentIndex != 0) {
          setState(() {
            _currentIndex = 0;
          });
          return;
        }

        final now = DateTime.now();
        if (_lastBackPressTime == null ||
            now.difference(_lastBackPressTime!) > const Duration(seconds: 2)) {
          _lastBackPressTime = now;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Press back again to exit'),
              duration: Duration(seconds: 2),
              behavior: SnackBarBehavior.floating,
            ),
          );
          return;
        }

        SystemNavigator.pop();
      },
      child: CallbackShortcuts(
        bindings: {
          if (_currentIndex != 0)
            const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false):
                () => _navigateToTab(0),
        },
        child: Scaffold(
        body: useNavRail
            ? Row(
                children: [
                  SafeArea(
                    right: false,
                    child: NavigationRail(
                      selectedIndex: clampedIndex,
                      onDestinationSelected: _navigateToTab,
                      labelType: NavigationRailLabelType.all,
                      backgroundColor: Colors.white,
                      indicatorColor: AppTheme.primary.withValues(alpha: 0.12),
                      destinations: railDestinations,
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: SmoothTabStack(
                      index: clampedIndex,
                      builders: tabBuilders,
                    ),
                  ),
                ],
              )
            : SmoothTabStack(
                index: clampedIndex,
                builders: tabBuilders,
              ),
        bottomNavigationBar: useNavRail
            ? null
            : Container(
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: AppTheme.border, width: 1)),
                ),
                child: SafeArea(
                  top: false,
                  child: NavigationBar(
                    height: isShortViewport ? 56 : 66,
                    selectedIndex: clampedIndex,
                    onDestinationSelected: _navigateToTab,
                    labelBehavior: isShortViewport
                        ? NavigationDestinationLabelBehavior.onlyShowSelected
                        : NavigationDestinationLabelBehavior.alwaysShow,
                    destinations: destinations,
                  ),
                ),
              ),
        ),
      ),
    );
  }
}
