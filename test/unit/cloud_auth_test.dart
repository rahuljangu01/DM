import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:dm_lace_surat/core/database/database_helper.dart';
import 'package:dm_lace_surat/core/security/auth_service.dart';
import 'package:dm_lace_surat/services/cloud_auth_service.dart';
import 'package:dm_lace_surat/services/realtime_session_service.dart';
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

    test('login fails and clears cache when Supabase confirms user was deleted', () async {
      await DatabaseHelper.instance.resetEverythingForFreshStart();
      CloudAuthService.enableTestMemoryCache = false;
      CloudAuthService.testClient = MockClient((request) async {
        // Server returns 200 [] -> user deleted in Supabase DB
        return http.Response('[]', 200);
      });
      addTearDown(() {
        CloudAuthService.testClient = null;
        CloudAuthService.enableTestMemoryCache = true;
      });

      final db = await DatabaseHelper.instance.database;
      await db.insert('app_users', {
        'name': 'Deleted User',
        'email': 'deleted@dmlace.com',
        'password_hash': AuthService.hashPassword('password123'),
        'created_at': DateTime.now().toIso8601String(),
      });

      final loginRes = await AuthService.login(
        email: 'deleted@dmlace.com',
        password: 'password123',
      );

      expect(loginRes.success, isFalse);
      expect(loginRes.error, contains('हटा दिया गया'));
      final remaining = await db.query('app_users', where: 'email = ?', whereArgs: ['deleted@dmlace.com']);
      expect(remaining, isEmpty);
    });

    test('RealtimeSessionService forces immediate logout on WebSocket DELETE event', () async {
      await DatabaseHelper.instance.resetEverythingForFreshStart();
      bool userExistsInCloud = false;
      CloudAuthService.enableTestMemoryCache = false;
      CloudAuthService.testClient = MockClient((request) async {
        if (request.method == 'POST' && request.url.path.contains('/users')) {
          userExistsInCloud = true;
          return http.Response('[]', 201);
        }
        if (request.method == 'GET' && request.url.path.contains('/users')) {
          return userExistsInCloud
              ? http.Response(
                  jsonEncode([
                    {
                      'user_key': 'socket_dmlace_com',
                      'email': 'socket@dmlace.com',
                      'name': 'Socket Test',
                      'password_hash': AuthService.hashPassword('password123'),
                    }
                  ]),
                  200,
                )
              : http.Response('[]', 200);
        }
        return http.Response('[]', 200);
      });
      addTearDown(() async {
        CloudAuthService.testClient = null;
        CloudAuthService.enableTestMemoryCache = true;
        await RealtimeSessionService.instance.stopWatching();
      });

      final signUpRes = await AuthService.signUp(
        name: 'Socket Test',
        email: 'socket@dmlace.com',
        password: 'password123',
      );
      expect(signUpRes.success, isTrue);

      final loginRes = await AuthService.login(
        email: 'socket@dmlace.com',
        password: 'password123',
      );
      expect(loginRes.success, isTrue);
      expect(await AuthService.isLoggedIn(), isTrue);

      bool revokedCallbackFired = false;
      await RealtimeSessionService.instance.startWatchingForCurrentUser(
        onSessionRevoked: () => revokedCallbackFired = true,
      );
      expect(RealtimeSessionService.instance.isWatching, isTrue);

      // Insert a sample party to verify account deletion clears ALL local user data too
      final db = await DatabaseHelper.instance.database;
      await db.insert('parties', {
        'name': 'Cascade Party',
        'type': 'customer',
        'created_at': DateTime.now().toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
      });

      // Simulate real-time WebSocket Postgres DELETE payload from Supabase `users` table
      await RealtimeSessionService.instance.handleRemoteDeletePayload({
        'user_key': 'socket_dmlace_com',
        'email': 'socket@dmlace.com',
      });

      expect(revokedCallbackFired, isTrue);
      expect(await AuthService.isLoggedIn(), isFalse);
      expect(await db.query('parties'), isEmpty);
      expect(await db.query('app_users'), isEmpty);
    });

    test('signUp rolls back local DB if Supabase rejects due to RLS permission error', () async {
      await DatabaseHelper.instance.resetEverythingForFreshStart();
      CloudAuthService.enableTestMemoryCache = false;
      CloudAuthService.testClient = MockClient((request) async {
        if (request.method == 'GET') return http.Response('[]', 200);
        return http.Response(
          jsonEncode({'code': '42501', 'message': 'new row violates row-level security policy for table "users"'}),
          401,
        );
      });
      addTearDown(() {
        CloudAuthService.testClient = null;
        CloudAuthService.enableTestMemoryCache = true;
      });

      final res = await AuthService.signUp(
        name: 'RLS User',
        email: 'rls@dmlace.com',
        password: 'password123',
      );
      expect(res.success, isFalse);
      expect(res.error, contains('RLS'));

      final db = await DatabaseHelper.instance.database;
      expect(await db.query('app_users', where: 'email = ?', whereArgs: ['rls@dmlace.com']), isEmpty);
    });

    test('pullFromCloud updates existing worker in place without cascade-deleting local attendance', () async {
      await DatabaseHelper.instance.resetEverythingForFreshStart();
      final db = await DatabaseHelper.instance.database;

      final workerId = await db.insert('workers', {
        'id': 1,
        'name': 'Raj',
        'wage_type': 'katai_piece',
        'rate_paise': 200,
        'opening_balance_paise': 0,
        'balance_type': 'payable',
        'current_balance_paise': 0,
        'is_active': 1,
        'created_at': '2026-12-01T10:00:00.000',
        'updated_at': '2026-12-01T10:00:00.000',
      });

      await db.insert('worker_attendance', {
        'worker_id': workerId,
        'date': '2026-12-03',
        'status': 'present',
        'worked_hours': 12.0,
        'leave_hours': 0.0,
        'overtime_hours': 0.0,
        'created_at': '2026-12-03T09:00:00.000',
      });

      SupabaseService.testClient = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path.endsWith('/workers')) {
          return http.Response(
            jsonEncode([
              {
                'id': 1,
                'user_id': 'test_user',
                'name': 'Raj',
                'wage_type': 'katai_piece',
                'rate_paise': 200,
                'opening_balance_paise': 0,
                'balance_type': 'payable',
                'current_balance_paise': 0,
                'is_active': 1,
                'is_deleted': false,
                'created_at': '2026-12-01T10:00:00.000',
                'updated_at': '2026-12-01T10:00:00.000',
              }
            ]),
            200,
          );
        }
        return http.Response('[]', 200);
      });
      addTearDown(() => SupabaseService.testClient = null);

      final syncRes = await SupabaseService().pullFromCloud();
      expect(syncRes.success, isTrue);

      // Attendance marked on 2026-12-03 MUST survive pullFromCloud() update of workers
      final attRows = await db.query(
        'worker_attendance',
        where: 'worker_id = ? AND date = ?',
        whereArgs: [workerId, '2026-12-03'],
      );
      expect(attRows.length, 1);
      expect(attRows.first['status'], 'present');
    });

    test('AuthService.login on fresh install pulls live workers and attendance from Supabase even without backups row', () async {
      await DatabaseHelper.instance.resetEverythingForFreshStart();
      CloudAuthService.enableTestMemoryCache = false;

      final passwordHash = AuthService.hashPassword('password123');
      final mockHandler = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path.endsWith('/users')) {
          return http.Response(
            jsonEncode([
              {
                'user_key': 'dmlacesurat_gmail_com',
                'email': 'dmlacesurat@gmail.com',
                'name': 'Kana Ram',
                'password_hash': passwordHash,
              }
            ]),
            200,
          );
        }
        if (request.method == 'GET' && path.endsWith('/backups')) {
          return http.Response('[]', 200);
        }
        if (request.method == 'GET' && path.endsWith('/workers')) {
          return http.Response(
            jsonEncode([
              {
                'id': 1,
                'user_id': 'dmlacesurat_gmail_com',
                'name': 'Raj',
                'wage_type': 'monthly',
                'rate_paise': 0,
                'opening_balance_paise': 0,
                'balance_type': 'payable',
                'current_balance_paise': 0,
                'is_active': 1,
                'is_deleted': false,
                'status': 'ACTIVE',
                'created_at': '2026-12-01T21:40:42.721303',
                'updated_at': '2026-12-01T21:40:42.721325',
              },
              {
                'id': 2,
                'user_id': 'dmlacesurat_gmail_com',
                'name': 'Shankar',
                'wage_type': 'monthly',
                'rate_paise': 0,
                'opening_balance_paise': 0,
                'balance_type': 'payable',
                'current_balance_paise': 0,
                'is_active': 1,
                'is_deleted': false,
                'status': 'ACTIVE',
                'created_at': '2026-12-01T21:40:52.821108',
                'updated_at': '2026-12-01T21:40:52.821122',
              },
            ]),
            200,
          );
        }
        if (request.method == 'GET' && path.endsWith('/worker_attendance')) {
          return http.Response(
            jsonEncode([
              {
                'id': 10,
                'user_id': 'dmlacesurat_gmail_com',
                'worker_id': 1,
                'date': '2026-12-03',
                'status': 'present',
                'worked_hours': 12.0,
                'leave_hours': 0.0,
                'overtime_hours': 0.0,
                'created_at': '2026-12-03T10:00:00.000',
              }
            ]),
            200,
          );
        }
        return http.Response('[]', 200);
      });

      CloudAuthService.testClient = mockHandler;
      SupabaseService.testClient = mockHandler;
      addTearDown(() {
        CloudAuthService.testClient = null;
        SupabaseService.testClient = null;
        CloudAuthService.enableTestMemoryCache = true;
      });

      final loginRes = await AuthService.login(
        email: 'dmlacesurat@gmail.com',
        password: 'password123',
      );
      expect(loginRes.success, isTrue);

      final db = await DatabaseHelper.instance.database;
      final workers = await db.query('workers', where: 'is_active = 1');
      expect(workers.length, 2);
      expect(workers.map((w) => w['name']).toList(), containsAll(['Raj', 'Shankar']));

      final att = await db.query('worker_attendance', where: 'date = ?', whereArgs: ['2026-12-03']);
      expect(att.length, 1);
      expect(att.first['status'], 'present');
    });

    test('pullFromCloud preserves local rows created after last sync time', () async {
      await DatabaseHelper.instance.resetEverythingForFreshStart();
      final db = await DatabaseHelper.instance.database;

      await db.insert(
        'app_settings',
        {
          'setting_key': SupabaseService.keyLastSync,
          'setting_value': '2026-12-05T10:00:00.000',
          'updated_at': '2026-12-05T10:00:00.000',
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      await db.insert('parties', {
        'id': 1,
        'name': 'Cloud Synced Party',
        'type': 'customer',
        'opening_balance_paise': 0,
        'balance_type': 'receivable',
        'current_balance_paise': 0,
        'is_archived': 0,
        'created_at': '2026-12-04T10:00:00.000',
        'updated_at': '2026-12-04T10:00:00.000',
      });
      await db.insert('parties', {
        'id': 99,
        'name': 'Offline Local Party After Sync',
        'type': 'customer',
        'opening_balance_paise': 0,
        'balance_type': 'receivable',
        'current_balance_paise': 5000000,
        'is_archived': 0,
        'created_at': '2026-12-06T09:00:00.000',
        'updated_at': '2026-12-06T09:00:00.000',
      });
      await db.insert('documents', {
        'id': 99,
        'doc_number': '191',
        'doc_type': 'challan',
        'trade_type': 'sale',
        'party_id': 99,
        'doc_date': '2026-12-06',
        'grand_total_paise': 5000000,
        'paid_amount_paise': 0,
        'remaining_balance_paise': 5000000,
        'payment_status': 'unpaid',
        'is_cancelled': 0,
        'created_at': '2026-12-06T09:05:00.000',
      });

      SupabaseService.testClient = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path.endsWith('/parties')) {
          return http.Response(
            jsonEncode([
              {
                'id': 1,
                'user_id': 'test_user',
                'name': 'Cloud Synced Party',
                'type': 'customer',
                'opening_balance_paise': 0,
                'balance_type': 'receivable',
                'current_balance_paise': 0,
                'is_archived': 0,
                'created_at': '2026-12-04T10:00:00.000',
                'updated_at': '2026-12-04T10:00:00.000',
              },
            ]),
            200,
          );
        }
        if (request.method == 'GET' && path.endsWith('/documents')) {
          return http.Response(
            jsonEncode([
              {
                'id': 1,
                'user_id': 'test_user',
                'doc_number': '1',
                'doc_type': 'challan',
                'trade_type': 'sale',
                'party_id': 1,
                'doc_date': '2026-12-04',
                'grand_total_paise': 100000,
                'paid_amount_paise': 0,
                'remaining_balance_paise': 100000,
                'payment_status': 'unpaid',
                'is_cancelled': 0,
                'created_at': '2026-12-04T11:00:00.000',
              },
            ]),
            200,
          );
        }
        return http.Response('[]', 200);
      });
      addTearDown(() => SupabaseService.testClient = null);

      final res = await SupabaseService().pullFromCloud();
      expect(res.success, isTrue);

      final localParty99 = await db.query('parties', where: 'id = 99 AND is_archived = 0');
      expect(localParty99.length, 1);

      final localDoc99 = await db.query('documents', where: 'id = 99 AND is_cancelled = 0');
      expect(localDoc99.length, 1);
      expect(localDoc99.first['doc_number'], '191');
    });
  });
}
