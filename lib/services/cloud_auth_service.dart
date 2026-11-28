import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'backup_service.dart';

class CloudAuthService {
  static const String cloudName = 'a9zkyw5b';
  static const String uploadPreset = 'dm_slips';
  static const String _uploadUrl = 'https://api.cloudinary.com/v1_1/$cloudName/raw/upload';
  static const String _downloadBaseUrl = 'https://res.cloudinary.com/$cloudName/raw/upload';
  static const String defaultFirebaseProjectId = 'dm-lace-surat';

  @visibleForTesting
  static http.Client? testClient;

  /// Sanitize email for Cloudinary public_id & Firebase RTDB node key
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

  /// Save user credentials and profile to the online cloud database (Firebase + Cloudinary)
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

    bool firebaseSuccess = false;
    try {
      final firebaseRtdbUrl =
          'https://$defaultFirebaseProjectId-default-rtdb.firebaseio.com/users/$sanitized.json';
      final resFb = await httpClient
          .put(
            Uri.parse(firebaseRtdbUrl),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(userPayload),
          )
          .timeout(const Duration(seconds: 8));
      firebaseSuccess = resFb.statusCode == 200 || resFb.statusCode == 201;
    } catch (e) {
      if (kDebugMode) print('Firebase saveUser error: $e');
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

    return firebaseSuccess || cloudinarySuccess;
  }

  /// Fetch user credentials from online cloud database (checks Firebase RTDB first, falls back to Cloudinary)
  static Future<Map<String, dynamic>?> fetchUserFromCloud(String email, {http.Client? client}) async {
    if (email.trim().isEmpty) return null;
    final sanitized = sanitizeEmail(email);
    final httpClient = client ?? testClient ?? http.Client();

    // 1. Try Firebase Realtime Database
    try {
      final firebaseRtdbUrl =
          'https://$defaultFirebaseProjectId-default-rtdb.firebaseio.com/users/$sanitized.json';
      final resFb = await httpClient.get(Uri.parse(firebaseRtdbUrl)).timeout(const Duration(seconds: 6));
      if (resFb.statusCode == 200 && resFb.body.isNotEmpty && resFb.body != 'null') {
        final decoded = jsonDecode(resFb.body);
        if (decoded is Map<String, dynamic> && decoded['email'] != null) {
          return decoded;
        }
      }
    } catch (e) {
      if (kDebugMode) print('Firebase fetchUser error: $e');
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
          // Sync it back to Firebase for future fast access
          saveUserToCloud(decoded, client: httpClient).catchError((_) => false);
          return decoded;
        }
      }
    } catch (e) {
      if (kDebugMode) print('CloudAuthService.fetchUserFromCloud error: $e');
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

      // Firebase backup
      try {
        final firebaseRtdbUrl =
            'https://$defaultFirebaseProjectId-default-rtdb.firebaseio.com/backups/$sanitized.json';
        await httpClient.put(
          Uri.parse(firebaseRtdbUrl),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'backup_json': backupJson,
            'updated_at': DateTime.now().toIso8601String(),
          }),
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

    // 1. Try Firebase backup first
    try {
      final firebaseRtdbUrl =
          'https://$defaultFirebaseProjectId-default-rtdb.firebaseio.com/backups/$sanitized.json';
      final resFb = await httpClient.get(Uri.parse(firebaseRtdbUrl)).timeout(const Duration(seconds: 8));
      if (resFb.statusCode == 200 && resFb.body.isNotEmpty && resFb.body != 'null') {
        final decoded = jsonDecode(resFb.body);
        if (decoded is Map<String, dynamic> && decoded['backup_json'] != null) {
          final backupJson = decoded['backup_json'] as String;
          final backupService = BackupService();
          final success = await backupService.restoreBackup(backupJson);
          if (success) return true;
        }
      }
    } catch (e) {
      if (kDebugMode) print('Firebase restoreBackup error: $e');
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
