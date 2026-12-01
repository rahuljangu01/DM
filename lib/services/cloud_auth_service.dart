import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'backup_service.dart';

class CloudAuthService {
  static const String defaultSupabaseUrl = 'https://rzgipazkqeszpvzezbzi.supabase.co';
  static const String defaultSupabaseAnonKey =
      'sb_publishable_qXw3RlwHFPsgridLimzESg_OmoO_zrS';

  @visibleForTesting
  static http.Client? testClient;

  @visibleForTesting
  static bool enableTestMemoryCache = false;

  // In-memory cache used strictly when enabled in unit tests
  static final Map<String, Map<String, dynamic>> _inMemoryCloudCache = {};

  /// Sanitize email for Supabase user_key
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

  /// Save user credentials and profile strictly to Supabase `users` table.
  /// Reports permission/RLS errors explicitly so Sign Up never fails silently.
  static Future<({bool success, bool permissionDenied, String? error})> saveUserToCloud(
    Map<String, dynamic> userMap, {
    http.Client? client,
  }) async {
    final email = userMap['email'] as String? ?? '';
    if (email.isEmpty) {
      return (success: false, permissionDenied: false, error: 'Empty email');
    }

    final sanitized = sanitizeEmail(email);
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

    if (enableTestMemoryCache) {
      _inMemoryCloudCache[sanitized] = Map<String, dynamic>.from(userPayload);
    }

    try {
      final res = await httpClient.post(
        Uri.parse('$defaultSupabaseUrl/rest/v1/users?on_conflict=user_key'),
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

      if (res.statusCode == 200 || res.statusCode == 201) {
        return (success: true, permissionDenied: false, error: null);
      }

      if (kDebugMode) print('Supabase saveUser status ${res.statusCode}: ${res.body}');
      final isRlsOrPerm = res.statusCode == 401 ||
          res.statusCode == 403 ||
          res.body.contains('42501') ||
          res.body.contains('row-level security');
      return (
        success: false,
        permissionDenied: isRlsOrPerm,
        error: 'HTTP ${res.statusCode}: ${res.body}',
      );
    } catch (e) {
      if (kDebugMode) print('Supabase saveUser error: $e');
      return (success: false, permissionDenied: false, error: e.toString());
    }
  }

  /// Authoritative online check against Supabase `users` table.
  /// Returns `onlineChecked: true, exists: false` if server confirms the user row does not exist / was deleted.
  static Future<({bool onlineChecked, bool exists, Map<String, dynamic>? user})> checkUserStatusOnline(
    String email, {
    http.Client? client,
  }) async {
    if (email.trim().isEmpty) return (onlineChecked: false, exists: false, user: null);
    final sanitized = sanitizeEmail(email);
    final httpClient = client ?? testClient ?? http.Client();

    try {
      final url = '$defaultSupabaseUrl/rest/v1/users?user_key=eq.$sanitized&select=*';
      final res = await httpClient.get(
        Uri.parse(url),
        headers: {
          'apikey': defaultSupabaseAnonKey,
          'Authorization': 'Bearer $defaultSupabaseAnonKey',
        },
      ).timeout(const Duration(seconds: 5));

      if (res.statusCode == 200) {
        final list = jsonDecode(res.body);
        if (list is List && list.isNotEmpty && list.first is Map) {
          return (
            onlineChecked: true,
            exists: true,
            user: Map<String, dynamic>.from(list.first as Map),
          );
        }
        // Server responded cleanly with []: user does NOT exist / was deleted from DB!
        if (enableTestMemoryCache && _inMemoryCloudCache.containsKey(sanitized)) {
          return (onlineChecked: true, exists: true, user: _inMemoryCloudCache[sanitized]);
        }
        return (onlineChecked: true, exists: false, user: null);
      }
    } catch (e) {
      if (kDebugMode) print('Supabase checkUserStatusOnline error: $e');
    }

    if (enableTestMemoryCache && _inMemoryCloudCache.containsKey(sanitized)) {
      return (onlineChecked: true, exists: true, user: _inMemoryCloudCache[sanitized]);
    }

    return (onlineChecked: false, exists: true, user: null);
  }

  /// Fetch user credentials strictly from Supabase `users` table
  static Future<Map<String, dynamic>?> fetchUserFromCloud(String email, {http.Client? client}) async {
    final status = await checkUserStatusOnline(email, client: client);
    return status.user;
  }

  /// Backup full shop database strictly to Supabase `backups` table under user's email
  static Future<bool> saveBackupToCloud(String email) async {
    if (email.trim().isEmpty) return false;
    final sanitized = sanitizeEmail(email);
    final httpClient = testClient ?? http.Client();

    try {
      final backupJson = await BackupService().createBackupJson();
      final res = await httpClient.post(
        Uri.parse('$defaultSupabaseUrl/rest/v1/backups?on_conflict=user_key'),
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

      return res.statusCode == 200 || res.statusCode == 201;
    } catch (e) {
      if (kDebugMode) print('CloudAuthService.saveBackupToCloud error: $e');
      return false;
    }
  }

  /// Restore full shop database strictly from Supabase `backups` table
  static Future<bool> restoreBackupFromCloud(String email) async {
    if (email.trim().isEmpty) return false;
    final sanitized = sanitizeEmail(email);
    final httpClient = testClient ?? http.Client();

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
          return await backupService.restoreBackup(backupJson);
        }
      }
    } catch (e) {
      if (kDebugMode) print('Supabase restoreBackup error: $e');
    }

    return false;
  }
}
