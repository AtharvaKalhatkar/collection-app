import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/backup_restore_screen.dart';
import 'package:daily_collection_app/services/portable_backup_service.dart';
import 'package:daily_collection_app/services/storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final admin = UserModel(
    id: 'admin',
    name: 'Admin',
    phone: '9999999999',
    password: 'test',
    role: UserRole.superAdmin,
  );
  for (final width in [360.0, 1280.0]) {
    testWidgets('backup controls fit ${width.toInt()}px screen', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final provider = CollectionProvider(autoInitialize: false)
        ..setCurrentUser(admin);
      addTearDown(provider.dispose);
      final service = PortableBackupService(
        admin,
        client: MockClient(
          (_) async => http.Response('{"snapshots":[],"server":null}', 200),
        ),
      );
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: MaterialApp(home: BackupRestoreScreen(backupService: service)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Back up now'), findsOneWidget);
      expect(find.text('Upload / restore backup'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  test(
    'all persisted data types survive clearing application storage',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('app_sales_bills_v1', []);
      await prefs.setString('erp_settings_v1', '{"purva":"a","manas":"b"}');
      await prefs.setStringList('app_managed_vehicles_v1', ['MH14 TEST']);
      await prefs.setInt('invoice_sequence', 44);
      await prefs.setDouble('rate', 12.75);
      await prefs.setBool('flag', true);
      await prefs.setString('current_logged_in_user_id_v1', 'admin');
      await prefs.setString(StorageService.businessJournalKey, 'stale');
      final storage = StorageService();
      final bytes = await storage.exportOfflineVaultJsonBytes();
      final decoded = PortableBackupService.decode(bytes);
      final entries = jsonDecode(utf8.decode(bytes))['entries'] as Map;
      expect(entries.containsKey(StorageService.businessJournalKey), false);
      expect(entries.containsKey('current_logged_in_user_id_v1'), false);
      await prefs.clear();
      await storage.restoreOfflineVaultJsonBytes(decoded.vault);
      expect(prefs.getInt('invoice_sequence'), 44);
      expect(prefs.getDouble('rate'), 12.75);
      expect(prefs.getBool('flag'), true);
      expect(prefs.getStringList('app_managed_vehicles_v1'), ['MH14 TEST']);
      expect(prefs.getString('erp_settings_v1'), '{"purva":"a","manas":"b"}');
      expect(prefs.getBool('backup_restore_paused_v1'), true);
    },
  );
  test('malformed values and record count never clear existing data', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('important', 'keep me');
    for (final value in [
      {
        'format': StorageService.offlineVaultFormat,
        'entryCount': 1,
        'entries': {
          'a': {'t': 'i', 'v': 'not integer'},
        },
      },
      {
        'format': StorageService.offlineVaultFormat,
        'entryCount': 2,
        'entries': {
          'a': {'t': 's', 'v': 'a'},
        },
      },
      {
        'format': 'unrelated',
        'entryCount': 1,
        'entries': {
          'a': {'t': 's', 'v': 'a'},
        },
      },
    ]) {
      await expectLater(
        StorageService().restoreOfflineVaultJsonBytes(
          Uint8List.fromList(utf8.encode(jsonEncode(value))),
        ),
        throwsFormatException,
      );
      expect(prefs.getString('important'), 'keep me');
    }
  });
  test(
    'complete archive includes photo bytes and verifies every member',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('settings', 'both firms');
      final vault = await StorageService().exportOfflineVaultJsonBytes();
      final photo = Uint8List.fromList([1, 2, 3, 4]);
      final service = PortableBackupService(
        admin,
        client: MockClient((r) async {
          if (r.url.path == '/media')
            return http.Response(
              jsonEncode({
                'assets': [
                  {
                    'store': 'fuel',
                    'key': 'entries/date/id.jpg',
                    'customMetadata': {'entry': 'driver'},
                    'contentType': 'image/jpeg',
                  },
                ],
              }),
              200,
            );
          return http.Response.bytes(photo, 200);
        }),
      );
      final bytes = await service.exportArchive(vault);
      final restored = PortableBackupService.decode(bytes);
      expect(restored.vault, vault);
      expect(restored.assets.single['customMetadata'], {'entry': 'driver'});
      expect(restored.files['photos/0'], photo);
      final damaged = ZipDecoder().decodeBytes(bytes);
      final altered = Archive();
      for (final f in damaged.files) {
        altered.addFile(
          f.name == 'data.json' ? ArchiveFile('data.json', 2, [123, 125]) : f,
        );
      }
      expect(
        () => PortableBackupService.decode(
          Uint8List.fromList(ZipEncoder().encode(altered)!),
        ),
        throwsFormatException,
      );
    },
  );
  test('cloud acknowledgement checksum must match uploaded bytes', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('settings', 'saved');
    final bytes = await StorageService().exportOfflineVaultJsonBytes();
    final service = PortableBackupService(
      admin,
      client: MockClient(
        (r) async => http.Response(jsonEncode({'checksum': 'wrong'}), 200),
      ),
    );
    await expectLater(service.saveCloud(bytes), throwsStateError);
    final good = PortableBackupService(
      admin,
      client: MockClient(
        (r) async => http.Response(
          jsonEncode({'checksum': sha256.convert(bytes).toString()}),
          200,
        ),
      ),
    );
    expect(await good.saveCloud(bytes), contains('checksum'));
  });
  test(
    'failed photo read cannot produce a misleading complete archive',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('settings', 'saved');
      final bytes = await StorageService().exportOfflineVaultJsonBytes();
      final service = PortableBackupService(
        admin,
        client: MockClient(
          (r) async => r.url.path == '/media'
              ? http.Response(
                  jsonEncode({
                    'assets': [
                      {'store': 'photos', 'key': 'missing'},
                    ],
                  }),
                  200,
                )
              : http.Response('missing', 404),
        ),
      );
      await expectLater(service.exportArchive(bytes), throwsStateError);
    },
  );
}
