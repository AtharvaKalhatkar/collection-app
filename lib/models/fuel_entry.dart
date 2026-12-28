class FuelEntry {
  final String id, date, driverId, driverName, vehicleNumber, fuelType;
  final String pumpName, address;
  final int amountPaise;
  final DateTime capturedAt, locationCapturedAt;
  final double latitude, longitude, accuracy;

  const FuelEntry({
    required this.id,
    required this.date,
    required this.driverId,
    required this.driverName,
    required this.vehicleNumber,
    required this.fuelType,
    required this.pumpName,
    required this.address,
    required this.amountPaise,
    required this.capturedAt,
    required this.locationCapturedAt,
    required this.latitude,
    required this.longitude,
    required this.accuracy,
  });

  double get amount => amountPaise / 100;
  DateTime get indiaCapturedAt =>
      capturedAt.toUtc().add(const Duration(hours: 5, minutes: 30));
  static String dateKey(DateTime value) {
    final india = value.toUtc().add(const Duration(hours: 5, minutes: 30));
    return '${india.year}-${india.month.toString().padLeft(2, '0')}-${india.day.toString().padLeft(2, '0')}';
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'date': date,
    'driverId': driverId,
    'driverName': driverName,
    'vehicleNumber': vehicleNumber,
    'fuelType': fuelType,
    'pumpName': pumpName,
    'address': address,
    'amountPaise': amountPaise,
    'capturedAt': capturedAt.toUtc().toIso8601String(),
    'locationCapturedAt': locationCapturedAt.toUtc().toIso8601String(),
    'latitude': latitude,
    'longitude': longitude,
    'accuracy': accuracy,
  };
  factory FuelEntry.fromJson(Map<String, dynamic> json) => FuelEntry(
    id: json['id'] as String,
    date: json['date'] as String,
    driverId: json['driverId'] as String,
    driverName: json['driverName'] as String,
    vehicleNumber: json['vehicleNumber'] as String,
    fuelType: json['fuelType'] as String,
    pumpName: json['pumpName'] as String? ?? '',
    address: json['address'] as String? ?? '',
    amountPaise: (json['amountPaise'] as num).toInt(),
    capturedAt: DateTime.parse(json['capturedAt'] as String),
    locationCapturedAt: DateTime.parse(json['locationCapturedAt'] as String),
    latitude: (json['latitude'] as num).toDouble(),
    longitude: (json['longitude'] as num).toDouble(),
    accuracy: (json['accuracy'] as num).toDouble(),
  );
}
