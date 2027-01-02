class ShopModel {
  final String id;
  final String name;
  final String routeId;
  final String routeName;
  final String mobileNumber;
  final String address;
  final String? ownerName;
  final String? locationUrl;
  final double? latitude;
  final double? longitude;
  final bool isGstRegistered;
  final String gstin;
  final String panNo;
  final String? storePhoto;
  final DateTime createdAt;

  ShopModel({
    required this.id,
    required this.name,
    required this.routeId,
    required this.routeName,
    required this.mobileNumber,
    required this.address,
    this.ownerName,
    this.locationUrl,
    this.latitude,
    this.longitude,
    this.isGstRegistered = false,
    this.gstin = '',
    this.panNo = '',
    this.storePhoto,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  /// Returns a valid Google Maps URL if either locationUrl or lat/lng coordinates exist
  String? get mapsUrl {
    if (locationUrl != null && locationUrl!.trim().isNotEmpty) {
      final trimmed = locationUrl!.trim();
      if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
        return trimmed;
      }
      return 'https://maps.google.com/?q=${Uri.encodeComponent(trimmed)}';
    }
    if (latitude != null && longitude != null) {
      return 'https://maps.google.com/?q=$latitude,$longitude';
    }
    return null;
  }

  bool get hasLocation => mapsUrl != null && mapsUrl!.isNotEmpty;

  bool get hasGst => isGstRegistered && gstin.trim().isNotEmpty;

  /// Compact locality/address for party selection; do not invent an address.
  String get shortAddress {
    final clean = address.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (clean.isEmpty) return routeName.trim();
    if (clean.length <= 65) return clean;
    final prefix = clean.substring(0, 62);
    final cut = prefix.lastIndexOf(' ');
    return '${cut > 35 ? prefix.substring(0, cut) : prefix}…';
  }

  bool get hasStorePhoto =>
      storePhoto != null && storePhoto!.trim().isNotEmpty;

  /// Columns present on the Supabase `shops` table.
  Map<String, dynamic> toSupabaseJson() {
    return {
      'id': id,
      'name': name,
      'routeId': routeId,
      'routeName': routeName,
      'mobileNumber': mobileNumber,
      'address': address,
      'ownerName': ownerName,
      'locationUrl': locationUrl,
      'latitude': latitude,
      'longitude': longitude,
      'createdAt': createdAt.toIso8601String(),
    };
  }

  Map<String, dynamic> toJson() {
    final cleanGstin = gstin.trim().toUpperCase();
    final cleanPan = panNo.trim().toUpperCase();
    final cleanPhoto = storePhoto?.trim() ?? '';
    return {
      ...toSupabaseJson(),
      if (isGstRegistered) 'isGstRegistered': true,
      if (cleanGstin.isNotEmpty) 'gstin': cleanGstin,
      if (cleanPan.isNotEmpty) 'panNo': cleanPan,
      if (cleanPhoto.isNotEmpty) 'storePhoto': cleanPhoto,
    };
  }

  factory ShopModel.fromJson(Map<String, dynamic> json) {
    final rawGstin = (json['gstin'] as String? ?? '').trim().toUpperCase();
    final rawPan = (json['panNo'] as String? ?? '').trim().toUpperCase();
    final derivedPan =
        rawPan.isEmpty && rawGstin.length >= 12 ? rawGstin.substring(2, 12) : rawPan;
    final rawReg = json['isGstRegistered'];
    final isReg = rawReg is bool ? rawReg : rawGstin.isNotEmpty;
    final rawPhoto = (json['storePhoto'] as String? ?? '').trim();
    return ShopModel(
      id: json['id'] as String,
      name: json['name'] as String,
      routeId: json['routeId'] as String,
      routeName: json['routeName'] as String? ?? 'General Route',
      mobileNumber: json['mobileNumber'] as String? ?? '',
      address: json['address'] as String? ?? '',
      ownerName: json['ownerName'] as String?,
      locationUrl: json['locationUrl'] as String?,
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      isGstRegistered: isReg,
      gstin: isReg ? rawGstin : '',
      panNo: isReg ? derivedPan : '',
      storePhoto: rawPhoto.isNotEmpty ? rawPhoto : null,
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'] as String) ?? DateTime.now()
          : DateTime.now(),
    );
  }

  ShopModel copyWith({
    String? id,
    String? name,
    String? routeId,
    String? routeName,
    String? mobileNumber,
    String? address,
    String? ownerName,
    String? locationUrl,
    double? latitude,
    double? longitude,
    bool? isGstRegistered,
    String? gstin,
    String? panNo,
    String? storePhoto,
    DateTime? createdAt,
    bool clearLocation = false,
    bool clearStorePhoto = false,
  }) {
    return ShopModel(
      id: id ?? this.id,
      name: name ?? this.name,
      routeId: routeId ?? this.routeId,
      routeName: routeName ?? this.routeName,
      mobileNumber: mobileNumber ?? this.mobileNumber,
      address: address ?? this.address,
      ownerName: ownerName ?? this.ownerName,
      locationUrl: clearLocation ? null : (locationUrl ?? this.locationUrl),
      latitude: clearLocation ? null : (latitude ?? this.latitude),
      longitude: clearLocation ? null : (longitude ?? this.longitude),
      isGstRegistered: isGstRegistered ?? this.isGstRegistered,
      gstin: gstin ?? this.gstin,
      panNo: panNo ?? this.panNo,
      storePhoto: clearStorePhoto ? null : (storePhoto ?? this.storePhoto),
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
