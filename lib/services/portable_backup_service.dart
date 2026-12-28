import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import '../models/user_model.dart';
import 'storage_service.dart';

class PortableBackup {
  final Uint8List vault;
  final List<Map<String, dynamic>> assets;
  final Map<String, Uint8List> files;
  const PortableBackup(this.vault, this.assets, this.files);
}

class PortableBackupService {
  static const baseUrl = 'https://purva-backups.kalhatkaratharva01.workers.dev';
  final UserModel user;
  final http.Client? client;
  PortableBackupService(this.user, {this.client});
  Map<String, String> get headers {
    if (!user.isSuperAdmin || !user.isActive) {
      throw StateError('Only Super Admin can access full backups.');
    }
    return {
      'x-staff-auth': base64Encode(
        utf8.encode(
          jsonEncode({'id': user.id, 'password': user.actualPassword}),
        ),
      ),
    };
  }

  Future<http.Response> _send(http.BaseRequest request) async {
    request.headers.addAll(headers);
    final c = client ?? http.Client();
    try {
      final r = await c
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(minutes: 3));
      if (r.statusCode < 200 || r.statusCode >= 300) {
        throw StateError(
          'Backup request failed (${r.statusCode}). Check connection and Super Admin login.',
        );
      }
      return r;
    } finally {
      if (client == null) c.close();
    }
  }

  Future<Map<String, dynamic>> saveCloud(Uint8List vault) async {
    StorageService.validateTypedVault(jsonDecode(utf8.decode(vault)));
    final r = await _send(
      http.Request('POST', Uri.parse('$baseUrl/snapshots'))
        ..headers['Content-Type'] = 'application/json'
        ..bodyBytes = vault,
    );
    final saved = jsonDecode(r.body) as Map<String, dynamic>;
    if (saved['checksum'] != sha256.convert(vault).toString())
      throw StateError('Cloud backup verification failed.');
    return saved;
  }

  Future<Map<String, dynamic>> listCloud() async =>
      jsonDecode(
            (await _send(
              http.Request('GET', Uri.parse('$baseUrl/snapshots')),
            )).body,
          )
          as Map<String, dynamic>;

  Future<void> backUpServer() async {
    await _send(http.Request('POST', Uri.parse('$baseUrl/server-backup')));
  }

  Future<Uint8List> readCloud(Map<String, dynamic> snapshot) async {
    final r = await _send(
      http.Request(
        'GET',
        Uri.parse(
          '$baseUrl/snapshot',
        ).replace(queryParameters: {'key': snapshot['key'] as String}),
      ),
    );
    if (sha256.convert(r.bodyBytes).toString() != snapshot['checksum'])
      throw StateError('Backup checksum failed.');
    StorageService.validateTypedVault(jsonDecode(r.body));
    return r.bodyBytes;
  }

  Future<Uint8List> exportArchive(
    Uint8List vault, {
    void Function(String)? progress,
  }) async {
    StorageService.validateTypedVault(jsonDecode(utf8.decode(vault)));
    progress?.call('Listing uploaded photos…');
    final response = await _send(
      http.Request('GET', Uri.parse('$baseUrl/media')),
    );
    final assets = (jsonDecode(response.body)['assets'] as List)
        .map((a) => Map<String, dynamic>.from(a as Map))
        .toList();
    final archive = Archive()
      ..addFile(ArchiveFile('data.json', vault.length, vault));
    var total = vault.length;
    var done = 0;
    Future<void> readPhoto(int i) async {
      final a = assets[i];
      final r = await _send(
        http.Request('POST', Uri.parse('$baseUrl/media/read'))
          ..headers['Content-Type'] = 'application/json'
          ..body = jsonEncode(a),
      );
      total += r.bodyBytes.length;
      if (total > 300 * 1024 * 1024)
        throw StateError(
          'Photos exceed this device’s 300 MB export limit. Automatic server copies remain available. Use a smaller archive from support.',
        );
      a['file'] = 'photos/$i';
      a['sha256'] = sha256.convert(r.bodyBytes).toString();
      archive.addFile(
        ArchiveFile(a['file'] as String, r.bodyBytes.length, r.bodyBytes),
      );
      progress?.call('Backing up photos: ${++done} of ${assets.length}…');
    }

    for (var start = 0; start < assets.length; start += 4) {
      await Future.wait([
        for (var i = start; i < assets.length && i < start + 4; i++)
          readPhoto(i),
      ]);
    }
    final manifest = utf8.encode(
      jsonEncode({
        'format': 'purva_complete_backup_v1',
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'dataSha256': sha256.convert(vault).toString(),
        'assets': assets,
      }),
    );
    archive.addFile(ArchiveFile('manifest.json', manifest.length, manifest));
    progress?.call('Preparing download…');
    return Uint8List.fromList(ZipEncoder().encode(archive)!);
  }

  /// Validate every member before any preference or photo write.
  static PortableBackup decode(Uint8List bytes) {
    if (bytes.length > 350 * 1024 * 1024)
      throw const FormatException('Backup is too large for this device.');
    if (bytes.length > 2 && bytes[0] == 0x50 && bytes[1] == 0x4b) {
      final zip = ZipDecoder().decodeBytes(bytes, verify: true);
      if (zip.files.length > 30000 ||
          zip.files.fold<int>(0, (n, f) => n + f.size) > 350 * 1024 * 1024)
        throw const FormatException('Backup exceeds restore limits.');
      final files = <String, Uint8List>{};
      for (final f in zip.files) {
        if (!f.isFile || files.containsKey(f.name))
          throw const FormatException('Duplicate or invalid backup entry.');
        files[f.name] = Uint8List.fromList(f.content as List<int>);
      }
      final manifestBytes = files['manifest.json'];
      final vault = files['data.json'];
      if (manifestBytes == null || vault == null)
        throw const FormatException('Backup is missing its manifest or data.');
      final m = jsonDecode(utf8.decode(manifestBytes)) as Map;
      if (m['format'] != 'purva_complete_backup_v1' ||
          m['dataSha256'] != sha256.convert(vault).toString())
        throw const FormatException('Data checksum failed.');
      StorageService.validateTypedVault(jsonDecode(utf8.decode(vault)));
      final assets = (m['assets'] as List)
          .map((a) => Map<String, dynamic>.from(a as Map))
          .toList();
      for (final a in assets) {
        final data = files[a['file']];
        if (data == null ||
            sha256.convert(data).toString() != a['sha256'] ||
            !['photos', 'fuel', 'legacy'].contains(a['store']) ||
            a['key'] is! String)
          throw const FormatException('Photo checksum or reference failed.');
      }
      return PortableBackup(vault, assets, files);
    }
    StorageService.validateTypedVault(jsonDecode(utf8.decode(bytes)));
    return PortableBackup(bytes, const [], const {});
  }

  Future<void> restorePhotos(
    PortableBackup backup, {
    void Function(String)? progress,
  }) async {
    for (var i = 0; i < backup.assets.length; i++) {
      final a = backup.assets[i];
      progress?.call('Checking photo ${i + 1} of ${backup.assets.length}…');
      final request =
          http.MultipartRequest('POST', Uri.parse('$baseUrl/media/restore'))
            ..fields['asset'] = jsonEncode(a)
            ..files.add(
              http.MultipartFile.fromBytes(
                'file',
                backup.files[a['file']]!,
                filename: 'photo',
              ),
            );
      await _send(request);
    }
  }
}
