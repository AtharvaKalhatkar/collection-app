import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Client for uploading, checking, and deleting app images on Cloudflare R2
/// via the free `purva-photos` Worker proxy (zero egress cost, 10 GB free tier).
class R2StorageService {
  R2StorageService({http.Client? httpClient}) : _http = httpClient;

  static const String workerBaseUrl =
      'https://purva-photos.kalhatkaratharva01.workers.dev';
  static const String uploadSecret = 'purva_r2_upload_2026';

  final http.Client? _http;
  bool? _cachedReady;

  http.Client get _client => _http ?? http.Client();

  /// True when [url] points to our Cloudflare R2 Worker host.
  static bool isR2Url(String? url) {
    final trimmed = url?.trim() ?? '';
    if (trimmed.isEmpty) return false;
    return trimmed.startsWith('$workerBaseUrl/');
  }

  /// Extracts the bucket object key (e.g. `pending_bills/123_0.jpg`) from an R2 URL.
  static String? extractKeyFromUrl(String? url) {
    final trimmed = url?.trim() ?? '';
    if (!isR2Url(trimmed)) return null;
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null) return null;
    final path = parsed.path.startsWith('/')
        ? parsed.path.substring(1)
        : parsed.path;
    final clean = path.trim();
    return clean.isEmpty ? null : clean;
  }

  void clearReadyCache() => _cachedReady = null;

  /// Verifies the Cloudflare R2 Worker and its `BUCKET` binding are live.
  Future<bool> checkReady({bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedReady == true) return true;
    final ownsClient = _http == null;
    final client = _client;
    try {
      final res = await client
          .get(Uri.parse('$workerBaseUrl/health'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map &&
            decoded['ok'] == true &&
            decoded['bucket'] == true) {
          _cachedReady = true;
          return true;
        }
      }
      _cachedReady = false;
      return false;
    } catch (e) {
      debugPrint('R2 health check notice: $e');
      _cachedReady = false;
      return false;
    } finally {
      if (ownsClient) client.close();
    }
  }

  /// Uploads raw image [bytes] under [key] (`pending_bills/...`, `receipts/...`,
  /// or `products/...`) to Cloudflare R2 and returns the public URL, or `null`
  /// on offline/network error so callers preserve inline fallback data safely.
  Future<String?> uploadBytes({
    required String key,
    required Uint8List bytes,
    String contentType = 'image/jpeg',
  }) async {
    if (bytes.isEmpty) return null;
    final cleanKey = key.trim().replaceFirst(RegExp(r'^/+'), '');
    if (cleanKey.isEmpty) return null;

    final ownsClient = _http == null;
    final client = _client;
    try {
      final uri = Uri.parse('$workerBaseUrl/$cleanKey');
      final res = await client
          .put(
            uri,
            headers: {
              'Content-Type': contentType,
              'x-purva-key': uploadSecret,
            },
            body: bytes,
          )
          .timeout(const Duration(seconds: 25));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        _cachedReady = true;
        try {
          final decoded = jsonDecode(res.body);
          if (decoded is Map) {
            final url = decoded['url']?.toString().trim() ?? '';
            if (url.isNotEmpty) return url;
          }
        } catch (_) {}
        return '$workerBaseUrl/$cleanKey?v=${DateTime.now().millisecondsSinceEpoch}';
      }
      debugPrint('R2 upload failed ($cleanKey): HTTP ${res.statusCode} ${res.body}');
      return null;
    } catch (e) {
      debugPrint('R2 upload notice ($cleanKey): $e');
      return null;
    } finally {
      if (ownsClient) client.close();
    }
  }

  /// Deletes an object [key] from Cloudflare R2; returns `false` cleanly on error.
  Future<bool> deleteObject(String key) async {
    final cleanKey = key.trim().replaceFirst(RegExp(r'^/+'), '');
    if (cleanKey.isEmpty) return false;

    final ownsClient = _http == null;
    final client = _client;
    try {
      final res = await client
          .delete(
            Uri.parse('$workerBaseUrl/$cleanKey'),
            headers: {'x-purva-key': uploadSecret},
          )
          .timeout(const Duration(seconds: 12));
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (e) {
      debugPrint('R2 delete notice ($cleanKey): $e');
      return false;
    } finally {
      if (ownsClient) client.close();
    }
  }

  /// Deletes an object from R2 when [url] belongs to our R2 Worker host.
  Future<bool> deleteByUrl(String? url) {
    final key = extractKeyFromUrl(url);
    if (key == null) return Future.value(false);
    return deleteObject(key);
  }
}
