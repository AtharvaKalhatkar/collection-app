enum UserRole { superAdmin, office, salesman, collection, driver, order, location }

class UserModel {
  final String id;
  final String phone;
  final String name;
  final UserRole role;
  final String password;
  final List<String> assignedRouteIds;
  final List<String> assignedShopIds;
  final DateTime? routeExpiresAt;
  final bool isActive;
  final DateTime createdAt;
  final DateTime? lastLoginAt;
  final double? latitude;
  final double? longitude;
  final DateTime? locationUpdatedAt;
  final String? locationLandmark;

  UserModel({
    required this.id,
    required this.phone,
    required this.name,
    required this.role,
    required this.password,
    this.assignedRouteIds = const [],
    this.assignedShopIds = const [],
    this.routeExpiresAt,
    this.isActive = true,
    DateTime? createdAt,
    this.lastLoginAt,
    this.latitude,
    this.longitude,
    this.locationUpdatedAt,
    this.locationLandmark,
  }) : createdAt = createdAt ?? DateTime.now();

  /// Computes next 10:00 PM (22:00) cutoff for route assignments.
  /// Any assignment before 10:00 PM expires tonight at 10:00 PM; assignments
  /// made at/after 10:00 PM stay valid until 10:00 PM tomorrow.
  static DateTime computeNext10PmExpiry([DateTime? now]) {
    final ref = now ?? DateTime.now();
    final tonight10Pm = DateTime(ref.year, ref.month, ref.day, 22, 0, 0);
    if (ref.isBefore(tonight10Pm)) return tonight10Pm;
    return tonight10Pm.add(const Duration(days: 1));
  }

  bool isRoutesExpiredAt([DateTime? now]) {
    if (bypassRouteScoping || isLocation) return false;
    if (assignedRouteIds.isEmpty) return false;
    if (routeExpiresAt == null) return false;
    return !(now ?? DateTime.now()).isBefore(routeExpiresAt!);
  }

  List<String> get effectiveAssignedRouteIds =>
      isRoutesExpiredAt() ? const [] : assignedRouteIds;

  String get roleDisplayName {
    switch (role) {
      case UserRole.superAdmin:
        return 'Super Admin';
      case UserRole.office:
        return 'Office Staff';
      case UserRole.salesman:
        return 'Sales & Collection';
      case UserRole.collection:
        return 'Collection';
      case UserRole.driver:
        return 'Delivery Driver';
      case UserRole.order:
        return 'Sales / Order Booking';
      case UserRole.location:
        return 'Location';
    }
  }

  bool get isSuperAdmin => role == UserRole.superAdmin;
  bool get isOffice => role == UserRole.office;
  bool get isSalesman => role == UserRole.salesman;
  bool get isCollection => role == UserRole.collection;
  bool get isDriver => role == UserRole.driver;
  bool get isOrder => role == UserRole.order;
  bool get isLocation => role == UserRole.location;

  /// Akash works across all routes/tasks without needing route assignment, while
  /// retaining full permission to assign routes to other field staff.
  bool get isAkashUser =>
      id == 'user_sales_akash' ||
      phone == '9309862465' ||
      plainName.toLowerCase() == 'akash';

  bool get bypassRouteScoping => isSuperAdmin || isOffice || isAkashUser;

  static String cleanPlainName(String name) {
    var s = name.replaceAll(RegExp(r'\s*\([^)]*\)'), '').trim();
    s = s
        .replaceAll(
          RegExp(
            r'\s*-\s*(Office Staff|Sales & Collection|Sales|Collection|Driver|Helper|Super Admin|Office|Order Booking|Order|Location)$',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
    return s.isEmpty ? name : s;
  }

  String get plainName => cleanPlainName(name);

  /// Route assignment is limited to management logins and the designated Akash account.
  bool get canAssignRoutes => isSuperAdmin || isOffice || isAkashUser;

  /// Order Booking & Booked Orders visibility:
  /// Enabled for Super Admin, Office Staff, Sales & Collection, and Sales (Order).
  /// Hidden for dedicated Collection-only and Driver logins.
  bool get canAccessOrders => isSuperAdmin || isOffice || isSalesman || isOrder;

  /// Only Super Admin and Office Staff have permission to access Tally integration Hub
  bool get canAccessTally => isSuperAdmin || isOffice;

  /// Only Office Staff & Super Admin can access Laptop Purchase, Sales Billing & Dispatch ERP
  bool get canAccessBillingErp => isSuperAdmin || isOffice;

  /// Only Super Admin, Office/Billing Staff, and Akash can edit already-uploaded Pending Bills.
  bool get canEditPendingBills => isSuperAdmin || isOffice || isAkashUser;

  /// Only Super Admin and Akash can edit recorded invoice payments from Ledger.
  bool get canEditRecordedPayments => isSuperAdmin || isAkashUser;

  bool get hasLocation => latitude != null && longitude != null;

  String get mapsUrl =>
      hasLocation ? 'https://maps.google.com/?q=$latitude,$longitude' : '';

  bool get isOnline {
    if (locationUpdatedAt == null) return false;
    return DateTime.now().difference(locationUpdatedAt!).inMinutes < 15;
  }

  bool get isLocationFresh {
    if (locationUpdatedAt == null) return false;
    return DateTime.now().difference(locationUpdatedAt!).inHours < 4;
  }

  String get locationTimeAgo {
    if (locationUpdatedAt == null) return 'Never';
    final diff = DateTime.now().difference(locationUpdatedAt!);
    if (diff.inSeconds < 60) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  /// Returns clean password without embedded metadata
  String get actualPassword {
    final idx = password.indexOf(':::');
    return idx >= 0 ? password.substring(0, idx) : password;
  }

  /// Normalizes phone number into 10 standard digits, or preserves alphanumeric usernames like 'user1'
  static String normalizePhone(String input) {
    final trimmed = input.trim();
    if (RegExp(r'[a-zA-Z]').hasMatch(trimmed)) {
      return trimmed.toLowerCase().replaceAll(' ', '');
    }
    final digits = trimmed.replaceAll(RegExp(r'\D'), '');
    if (digits.length > 10) {
      return digits.substring(digits.length - 10);
    }
    return digits;
  }

  UserModel copyWith({
    String? id,
    String? phone,
    String? name,
    UserRole? role,
    String? password,
    List<String>? assignedRouteIds,
    List<String>? assignedShopIds,
    DateTime? routeExpiresAt,
    bool clearRouteExpiry = false,
    bool? isActive,
    DateTime? createdAt,
    DateTime? lastLoginAt,
    double? latitude,
    double? longitude,
    DateTime? locationUpdatedAt,
    String? locationLandmark,
  }) {
    final nextRoutes = assignedRouteIds ?? this.assignedRouteIds;
    final nextShops = assignedShopIds ?? this.assignedShopIds;
    final DateTime? nextExpiry = (clearRouteExpiry || nextRoutes.isEmpty)
        ? null
        : (routeExpiresAt ?? this.routeExpiresAt);
    return UserModel(
      id: id ?? this.id,
      phone: phone ?? this.phone,
      name: name ?? this.name,
      role: role ?? this.role,
      password: password ?? this.password,
      assignedRouteIds: nextRoutes,
      assignedShopIds: nextShops,
      routeExpiresAt: nextExpiry,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt ?? this.createdAt,
      lastLoginAt: lastLoginAt ?? this.lastLoginAt,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      locationUpdatedAt: locationUpdatedAt ?? this.locationUpdatedAt,
      locationLandmark: locationLandmark ?? this.locationLandmark,
    );
  }

  Map<String, dynamic> toJson() {
    final cleanPass = actualPassword;
    var storedPassword = cleanPass;
    if (assignedRouteIds.isNotEmpty) {
      storedPassword += ':::routes=${assignedRouteIds.join(',')}';
      if (routeExpiresAt != null) {
        storedPassword += ':::routeExp=${routeExpiresAt!.toIso8601String()}';
      }
    }
    if (assignedShopIds.isNotEmpty) {
      storedPassword += ':::shops=${assignedShopIds.join(',')}';
    }
    if (hasLocation) {
      final timeStr = (locationUpdatedAt ?? DateTime.now()).toIso8601String();
      final cleanLandmark = (locationLandmark ?? '')
          .replaceAll(':::', '')
          .replaceAll(',', ';');
      storedPassword += ':::loc=$latitude,$longitude,$timeStr,$cleanLandmark';
    }

    return {
      'id': id,
      'phone': normalizePhone(phone),
      'name': name,
      'role': role.name,
      'password': storedPassword,
      'isActive': isActive,
      'createdAt': createdAt.toIso8601String(),
      'lastLoginAt': lastLoginAt?.toIso8601String(),
    };
  }

  factory UserModel.fromJson(Map<String, dynamic> json) {
    UserRole parsedRole = UserRole.salesman;
    final roleStr = (json['role'] as String? ?? '').toLowerCase();
    if (roleStr == 'superadmin' || roleStr == 'super_admin') {
      parsedRole = UserRole.superAdmin;
    } else if (roleStr == 'office') {
      parsedRole = UserRole.office;
    } else if (roleStr == 'collection') {
      parsedRole = UserRole.collection;
    } else if (roleStr == 'driver') {
      parsedRole = UserRole.driver;
    } else if (roleStr == 'order' ||
        roleStr == 'order_man' ||
        roleStr == 'orderman' ||
        roleStr.contains('order')) {
      parsedRole = UserRole.order;
    } else if (roleStr == 'location' ||
        roleStr == 'loc' ||
        roleStr.contains('location')) {
      parsedRole = UserRole.location;
    } else {
      parsedRole = UserRole.salesman;
    }

    final rawPassword = json['password'] as String? ?? 'pass123';
    final String parsedPassword = rawPassword.contains(':::')
        ? rawPassword.split(':::').first
        : rawPassword;
    List<String> assignedRoutes = [];
    List<String> assignedShops = [];
    DateTime? parsedRouteExpiry;
    if (rawPassword.contains(':::routes=')) {
      final parts = rawPassword.split(':::routes=');
      if (parts.length > 1 && parts[1].isNotEmpty) {
        final routePart = parts[1].split(':::').first;
        assignedRoutes = routePart
            .split(',')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
      }
    }
    if (rawPassword.contains(':::routeExp=')) {
      final expStr = rawPassword
          .split(':::routeExp=')
          .last
          .split(':::')
          .first
          .trim();
      parsedRouteExpiry = DateTime.tryParse(expStr);
    }
    if (rawPassword.contains(':::shops=')) {
      final shopPart = rawPassword.split(':::shops=').last.split(':::').first;
      assignedShops = shopPart
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
    }
    if (json['assignedRouteIds'] is List) {
      assignedRoutes = (json['assignedRouteIds'] as List)
          .map((e) => e.toString())
          .toList();
    }
    if (json['assignedShopIds'] is List) {
      assignedShops = (json['assignedShopIds'] as List)
          .map((e) => e.toString().trim())
          .where((s) => s.isNotEmpty)
          .toList();
    }
    if (json['routeExpiresAt'] != null) {
      parsedRouteExpiry = DateTime.tryParse(json['routeExpiresAt'].toString());
    }

    double? lat;
    double? lng;
    DateTime? locTime;
    String? landmark;

    if (rawPassword.contains(':::loc=')) {
      try {
        final locPart = rawPassword.split(':::loc=').last.split(':::').first;
        final pieces = locPart.split(',');
        if (pieces.length >= 2) {
          lat = double.tryParse(pieces[0].trim());
          lng = double.tryParse(pieces[1].trim());
        }
        if (pieces.length >= 3 && pieces[2].trim().isNotEmpty) {
          locTime = DateTime.tryParse(pieces[2].trim());
        }
        if (pieces.length >= 4 && pieces[3].trim().isNotEmpty) {
          landmark = pieces.sublist(3).join(',').replaceAll(';', ',').trim();
        }
      } catch (_) {}
    }

    if (json['latitude'] != null) {
      lat = double.tryParse(json['latitude'].toString());
    }
    if (json['longitude'] != null) {
      lng = double.tryParse(json['longitude'].toString());
    }
    if (json['locationLandmark'] != null) {
      landmark = json['locationLandmark'].toString();
    }

    return UserModel(
      id:
          json['id'] as String? ??
          'user_${DateTime.now().millisecondsSinceEpoch}',
      phone: normalizePhone(json['phone'] as String? ?? ''),
      name: cleanPlainName(json['name'] as String? ?? 'Staff Member'),
      role: parsedRole,
      password: parsedPassword,
      assignedRouteIds: assignedRoutes,
      assignedShopIds: assignedShops,
      routeExpiresAt: (parsedRole == UserRole.location || assignedRoutes.isEmpty)
          ? null
          : parsedRouteExpiry,
      isActive: json['isActive'] as bool? ?? true,
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'] as String) ?? DateTime.now()
          : DateTime.now(),
      lastLoginAt: json['lastLoginAt'] != null
          ? DateTime.tryParse(json['lastLoginAt'] as String)
          : null,
      latitude: lat,
      longitude: lng,
      locationUpdatedAt: locTime,
      locationLandmark: landmark,
    );
  }

  /// Initial accounts specified by user
  static List<UserModel> getInitialUsers() {
    return [
      UserModel(
        id: 'user_super_admin',
        phone: '9921977636',
        name: 'Super Admin',
        role: UserRole.superAdmin,
        password: 'pass123',
      ),
      UserModel(
        id: 'user_office_1',
        phone: '7620995547',
        name: 'Office Staff 1',
        role: UserRole.office,
        password: 'pass123',
      ),
      UserModel(
        id: 'user_office_2',
        phone: '8605131764',
        name: 'Office Staff 2',
        role: UserRole.office,
        password: 'pass123',
      ),
      UserModel(
        id: 'user_sales_akash',
        phone: '9309862465',
        name: 'Akash',
        role: UserRole.salesman,
        password: 'pass123',
      ),
      UserModel(
        id: 'user_sales_atharva',
        phone: '8390768833',
        name: 'Atharva',
        role: UserRole.salesman,
        password: 'pass123',
      ),
      UserModel(
        id: 'user_driver_user1',
        phone: 'user1',
        name: 'Driver (user1)',
        role: UserRole.driver,
        password: 'pass123',
        assignedRouteIds: const [],
      ),
      UserModel(
        id: 'user_order_1',
        phone: 'order1',
        name: 'Order 1',
        role: UserRole.order,
        password: 'pass123',
        assignedRouteIds: const [],
      ),
      UserModel(
        id: 'user_location_1',
        phone: 'location1',
        name: 'Location 1',
        role: UserRole.location,
        password: 'pass123',
        assignedRouteIds: const [],
        assignedShopIds: const [],
      ),
    ];
  }
}
