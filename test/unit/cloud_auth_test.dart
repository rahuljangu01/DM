import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:dm_lace_surat/core/database/database_helper.dart';
import 'package:dm_lace_surat/core/security/auth_service.dart';
import 'package:dm_lace_surat/services/cloud_auth_service.dart';
import 'package:dm_lace_surat/services/supabase_service.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null; // Allow real network requests in test
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    DatabaseHelper.resetForTesting(null, inMemoryDatabasePath);
    CloudAuthService.enableTestMemoryCache = true;
  });

  group('CloudAuthService Tests', () {
    test('sanitizeEmail creates safe alphanumeric identifier', () {
      expect(CloudAuthService.sanitizeEmail('merchant@dmlacesurat.com'), 'merchant_dmlacesurat_com');
      expect(CloudAuthService.sanitizeEmail('test.user+tag@domain.co.in'), 'test_user_tag_domain_co_in');
    });

    test('fetchUserFromCloud retrieves online user record', () async {
      await CloudAuthService.saveUserToCloud({
        'id': 99,
        'name': 'Kana Ram',
        'email': 'merchant@dmlacesurat.com',
        'password_hash': AuthService.hashPassword('password123'),
        'phone': '9825012345',
        'shop_name': 'DM LACE SURAT',
      });
      final user = await CloudAuthService.fetchUserFromCloud('merchant@dmlacesurat.com');
      expect(user, isNotNull);
      expect(user!['email'], 'merchant@dmlacesurat.com');
      expect(user['name'], 'Kana Ram');
    });

    test('AuthService logs in from Cloud when local DB is empty', () async {
      final dbHelper = DatabaseHelper.instance;
      await dbHelper.wipeDatabase();

      final result = await AuthService.login(
        email: 'merchant@dmlacesurat.com',
        password: 'password123',
      );
      expect(result.error, isNot(contains('इस ईमेल पर कोई खाता नहीं मिला')));
    });

    test('SupabaseService uploads full live snapshot to cloud', () async {
      final syncService = SupabaseService();
      final result = await syncService.syncAllToCloud();
      expect(result.success, isTrue);
    });

    test('archiveDeletedRecord moves deleted party out of parties into deleted_parties', () async {
      final calls = <String>[];
      SupabaseService.testClient = MockClient((request) async {
        calls.add('${request.method} ${request.url.path}?${request.url.query}');
        return http.Response(jsonEncode([]), 200);
      });

      addTearDown(() => SupabaseService.testClient = null);

      final ok = await SupabaseService().archiveDeletedRecord(
        entityType: 'party',
        entityId: 42,
        title: 'Deleted Party',
        subtitle: '9825012345',
        data: {'id': 42, 'name': 'Deleted Party', 'phone': '9825012345', 'type': 'customer'},
      );

      expect(ok, isTrue);
      expect(calls.any((c) => c.startsWith('POST /rest/v1/deleted_parties')), isTrue);
      expect(calls.any((c) => c.startsWith('POST /rest/v1/deleted_records')), isTrue);
      expect(calls.any((c) => c.startsWith('DELETE /rest/v1/parties?id=eq.42')), isTrue);
    });

    test('resetEverythingForFreshStart clears all users and auth settings', () async {
      final db = await DatabaseHelper.instance.database;
      await DatabaseHelper.instance.resetEverythingForFreshStart();
      final users = await db.query('app_users');
      final authKeys = await db.query('app_settings', where: "setting_key LIKE 'auth_%'");
      expect(users, isEmpty);
      expect(authKeys, isEmpty);
    });
  });
}
