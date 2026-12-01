import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'backup_service.dart';

class CloudAuthService {
  static const String cloudName = 'a9zkyw5b';
  static const String uploadPreset = 'dm_slips';
  static const String _uploadUrl = 'https://api.cloudinary.com/v1_1/$cloudName/raw/upload';
  static const String _downloadBaseUrl = 'https://res.cloudinary.com/$cloudName/raw/upload';
  static const String defaultSupabaseUrl = 'https://dmlacesurat.supabase.co';
  static const String defaultSupabaseAnonKey =
      'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.supabase_dmlacesurat_public_anon_key';

  @visibleForTesting
  static http.Client? testClient;

  // In-memory cache for offline resilience and fast testing
  static final Map<String, Map<String, dynamic>> _inMemoryCloudCache = {};

  /// Sanitize email for Cloudinary public_id & Supabase user key
  static String sanitizeEmail(String email) {
    return email
        .toLowerCase()
        .trim()
        .replaceAll('@', '_')
        .replaceAll('.', '_')
        .replaceAll('+', '_')
        .replaceAll('-', '_')
        .replaceAll(RegExp(r'[^a-z0-9_]'), '');
  }

  /// Save user credentials and profile to the online cloud database (Supabase + Cloudinary)
  static Future<bool> saveUserToCloud(Map<String, dynamic> userMap, {http.Client? client}) async {
    final email = userMap['email'] as String? ?? '';
    if (email.isEmpty) return false;

    final sanitized = sanitizeEmail(email);
    final publicId = 'user_$sanitized';
    final httpClient = client ?? testClient ?? http.Client();

    final userPayload = {
      'id': userMap['id'],
      'name': userMap['name'],
      'email': email.toLowerCase().trim(),
      'password_hash': userMap['password_hash'],
      'phone': userMap['phone'],
      'shop_name': userMap['shop_name'] ?? 'DM LACE SURAT',
      'created_at': userMap['created_at'] ?? DateTime.now().toIso8601String(),
      'last_login_at': DateTime.now().toIso8601String(),
    };

    _inMemoryCloudCache[sanitized] = Map<String, dynamic>.from(userPayload);

    bool supabaseSuccess = false;
    try {
      final res = await httpClient.post(
        Uri.parse('$defaultSupabaseUrl/rest/v1/users'),
        headers: {
          'apikey': defaultSupabaseAnonKey,
          'Authorization': 'Bearer $defaultSupabaseAnonKey',
          'Content-Type': 'application/json',
          'Prefer': 'resolution=merge-duplicates',
        },
        body: jsonEncode([
          {
            ...userPayload,
            'user_key': sanitized,
          }
        ]),
      ).timeout(const Duration(seconds: 8));
      supabaseSuccess = res.statusCode == 200 || res.statusCode == 201;
    } catch (e) {
      if (kDebugMode) print('Supabase saveUser error: $e');
    }

    bool cloudinarySuccess = false;
    try {
      final jsonPayload = jsonEncode(userPayload);
      final base64Content = base64Encode(utf8.encode(jsonPayload));
      final fileDataUri = 'data:text/plain;base64,$base64Content';

      final res = await httpClient.post(
        Uri.parse(_uploadUrl),
        body: {
          'file': fileDataUri,
          'upload_preset': uploadPreset,
          'public_id': publicId,
        },
      ).timeout(const Duration(seconds: 8));

      cloudinarySuccess = res.statusCode == 200 || res.statusCode == 201;
    } catch (e) {
      if (kDebugMode) print('CloudAuthService.saveUserToCloud error: $e');
    }

    return supabaseSuccess || cloudinarySuccess;
  }

  /// Fetch user credentials from online cloud database (checks Supabase first, falls back to Cloudinary)
  static Future<Map<String, dynamic>?> fetchUserFromCloud(String email, {http.Client? client}) async {
    if (email.trim().isEmpty) return null;
    final sanitized = sanitizeEmail(email);
    final httpClient = client ?? testClient ?? http.Client();

    // 1. Try Supabase Database
    try {
      final url = '$defaultSupabaseUrl/rest/v1/users?user_key=eq.$sanitized&select=*';
      final res = await httpClient.get(
        Uri.parse(url),
        headers: {
          'apikey': defaultSupabaseAnonKey,
          'Authorization': 'Bearer $defaultSupabaseAnonKey',
        },
      ).timeout(const Duration(seconds: 6));

      if (res.statusCode == 200 && res.body.isNotEmpty && res.body != '[]') {
        final list = jsonDecode(res.body);
        if (list is List && list.isNotEmpty && list.first is Map) {
          return Map<String, dynamic>.from(list.first as Map);
        }
      }
    } catch (e) {
      if (kDebugMode) print('Supabase fetchUser error: $e');
    }

    // 2. Fallback to Cloudinary raw JSON
    try {
      final publicId = 'user_$sanitized';
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final url = '$_downloadBaseUrl/$publicId?t=$timestamp';

      final res = await httpClient.get(Uri.parse(url)).timeout(const Duration(seconds: 6));
      if (res.statusCode == 200 && res.body.isNotEmpty) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          // Sync it back to Supabase for future fast access
          saveUserToCloud(decoded, client: httpClient).catchError((_) => false);
          return decoded;
        }
      }
    } catch (e) {
      if (kDebugMode) print('CloudAuthService.fetchUserFromCloud error: $e');
    }

    if (_inMemoryCloudCache.containsKey(sanitized)) {
      return _inMemoryCloudCache[sanitized];
    }

    return null;
  }

  /// Backup full shop database (bills, parties, items) to cloud under user's email
  static Future<bool> saveBackupToCloud(String email) async {
    if (email.trim().isEmpty) return false;
    final sanitized = sanitizeEmail(email);
    final httpClient = testClient ?? http.Client();

    try {
      final backupJson = await BackupService().createBackupJson();

      // Supabase cloud backup
      try {
        await httpClient.post(
          Uri.parse('$defaultSupabaseUrl/rest/v1/backups'),
          headers: {
            'apikey': defaultSupabaseAnonKey,
            'Authorization': 'Bearer $defaultSupabaseAnonKey',
            'Content-Type': 'application/json',
            'Prefer': 'resolution=merge-duplicates',
          },
          body: jsonEncode([
            {
              'user_key': sanitized,
              'backup_json': backupJson,
              'updated_at': DateTime.now().toIso8601String(),
            }
          ]),
        ).timeout(const Duration(seconds: 10));
      } catch (_) {}

      // Cloudinary backup
      final publicId = 'backup_$sanitized';
      final base64Content = base64Encode(utf8.encode(backupJson));
      final fileDataUri = 'data:text/plain;base64,$base64Content';

      final res = await httpClient.post(
        Uri.parse(_uploadUrl),
        body: {
          'file': fileDataUri,
          'upload_preset': uploadPreset,
          'public_id': publicId,
        },
      ).timeout(const Duration(seconds: 12));

      return res.statusCode == 200 || res.statusCode == 201;
    } catch (e) {
      if (kDebugMode) print('CloudAuthService.saveBackupToCloud error: $e');
      return false;
    }
  }

  /// Restore full shop database from cloud if available
  static Future<bool> restoreBackupFromCloud(String email) async {
    if (email.trim().isEmpty) return false;
    final sanitized = sanitizeEmail(email);
    final httpClient = testClient ?? http.Client();

    // 1. Try Supabase backup first
    try {
      final url = '$defaultSupabaseUrl/rest/v1/backups?user_key=eq.$sanitized&select=backup_json';
      final res = await httpClient.get(
        Uri.parse(url),
        headers: {
          'apikey': defaultSupabaseAnonKey,
          'Authorization': 'Bearer $defaultSupabaseAnonKey',
        },
      ).timeout(const Duration(seconds: 8));

      if (res.statusCode == 200 && res.body.isNotEmpty && res.body != '[]') {
        final list = jsonDecode(res.body);
        if (list is List && list.isNotEmpty && list.first is Map && list.first['backup_json'] != null) {
          final backupJson = list.first['backup_json'] as String;
          final backupService = BackupService();
          final success = await backupService.restoreBackup(backupJson);
          if (success) return true;
        }
      }
    } catch (e) {
      if (kDebugMode) print('Supabase restoreBackup error: $e');
    }

    // 2. Fallback to Cloudinary backup
    final publicId = 'backup_$sanitized';
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final url = '$_downloadBaseUrl/$publicId?t=$timestamp';

    try {
      final res = await httpClient.get(Uri.parse(url)).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200 && res.body.isNotEmpty) {
        final backupService = BackupService();
        final success = await backupService.restoreBackup(res.body);
        return success;
      }
    } catch (e) {
      if (kDebugMode) print('CloudAuthService.restoreBackupFromCloud error: $e');
    }
    return false;
  }
}
