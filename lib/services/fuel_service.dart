import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../models/fuel_entry.dart';
import '../models/user_model.dart';

class FuelServiceException implements Exception {
  final String message;
  final int? statusCode;
  const FuelServiceException(this.message, {this.statusCode});
  @override
  String toString() => message;
}

class FuelService {
  static const baseUrl = 'https://purva-fuel.kalhatkaratharva01.workers.dev';
  final http.Client? _http;
  FuelService({http.Client? client}) : _http = client;

  Map<String, String> _headers(UserModel user) => {
    'x-staff-auth': base64Encode(
      utf8.encode(jsonEncode({'id': user.id, 'password': user.actualPassword})),
    ),
  };
  void _require(UserModel user, {required bool admin}) {
    if (!user.isActive || (admin ? !user.isSuperAdmin : !user.isDriver)) {
      throw FuelServiceException(
        admin
            ? 'Only Super Admin can view or delete fuel records.'
            : 'Only a driver can submit a fuel entry.',
      );
    }
  }

  Future<http.Response> _send(http.BaseRequest request) async {
    final client = _http ?? http.Client();
    try {
      final response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 35));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        String? message;
        try {
          message = (jsonDecode(response.body) as Map)['error'] as String?;
        } catch (_) {}
        throw FuelServiceException(
          message ?? 'Could not complete the request. Please retry.',
          statusCode: response.statusCode,
        );
      }
      return response;
    } on FuelServiceException {
      rethrow;
    } catch (_) {
      throw const FuelServiceException(
        'Connection interrupted. Please retry; a submitted entry will not be duplicated.',
      );
    } finally {
      if (_http == null) client.close();
    }
  }

  Future<List<String>> loadVehicles(UserModel user) async {
    _require(user, admin: false);
    final request = http.Request('GET', Uri.parse('$baseUrl/vehicles'))
      ..headers.addAll(_headers(user));
    final response = await _send(request);
    return List<String>.from(
      (jsonDecode(response.body) as Map)['vehicles'] as List,
    );
  }

  Future<void> upload(UserModel user, FuelEntry entry, Uint8List photo) async {
    _require(user, admin: false);
    final request = http.MultipartRequest('POST', Uri.parse('$baseUrl/entries'))
      ..headers.addAll(_headers(user))
      ..fields['entry'] = jsonEncode(entry.toJson())
      ..files.add(
        http.MultipartFile.fromBytes('photo', photo, filename: 'fuel.jpg'),
      );
    await _send(request);
  }

  Future<List<FuelEntry>> list(UserModel user, String date) async {
    _require(user, admin: true);
    final entries = <FuelEntry>[];
    String? cursor;
    final seenCursors = <String>{};
    do {
      final uri = Uri.parse(
        '$baseUrl/entries',
      ).replace(queryParameters: {'date': date, 'cursor': ?cursor});
      final response = await _send(
        http.Request('GET', uri)..headers.addAll(_headers(user)),
      );
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      entries.addAll(
        (data['entries'] as List).map(
          (e) => FuelEntry.fromJson(Map<String, dynamic>.from(e as Map)),
        ),
      );
      cursor = data['cursor'] as String?;
      if (cursor != null && !seenCursors.add(cursor)) {
        throw const FuelServiceException(
          'Could not load all records. Please refresh.',
        );
      }
    } while (cursor != null);
    entries.sort((a, b) => b.capturedAt.compareTo(a.capturedAt));
    return entries;
  }

  Future<Uint8List> photo(UserModel user, FuelEntry entry) async {
    _require(user, admin: true);
    final response = await _send(
      http.Request(
        'GET',
        Uri.parse('$baseUrl/entries/${entry.date}/${entry.id}/photo'),
      )..headers.addAll(_headers(user)),
    );
    return response.bodyBytes;
  }

  Future<void> delete(UserModel user, FuelEntry entry) async {
    _require(user, admin: true);
    await _send(
      http.Request(
        'DELETE',
        Uri.parse('$baseUrl/entries/${entry.date}/${entry.id}'),
      )..headers.addAll(_headers(user)),
    );
  }
}
