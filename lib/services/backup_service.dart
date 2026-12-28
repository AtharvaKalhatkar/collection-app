import 'dart:typed_data';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/user_model.dart';
import 'portable_backup_service.dart';

/// A successful backup means a verified copy outside this device.
class BackupService {
  static const keyLastBackup = 'last_verified_cloud_backup_v2';
  static const autoBackupInterval = Duration(hours: 1);
  Future<DateTime?> getLastBackupTime() async {
    final millis = (await SharedPreferences.getInstance()).getInt(
      keyLastBackup,
    );
    return millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);
  }

  Future<DateTime?> getLatestBackupTimeShared() => getLastBackupTime();
  Future<bool> createBackup({
    required Uint8List vault,
    required UserModel user,
  }) async {
    await PortableBackupService(user).saveCloud(vault);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(keyLastBackup, DateTime.now().millisecondsSinceEpoch);
    return true;
  }
}
