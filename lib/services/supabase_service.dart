import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart';
import '../core/database/database_helper.dart';
import '../core/database/database_tables.dart';
import 'cloudinary_service.dart';
import 'cloud_auth_service.dart';

class SupabaseUploadResult {
  final bool success;
  final String? url;
  final String? storagePath;
  final String? errorMessage;
  final int? sizeBytes;

  const SupabaseUploadResult({
    required this.success,
    this.url,
    this.storagePath,
    this.errorMessage,
    this.sizeBytes,
  });
}

class SupabaseSyncResult {
  final bool success;
  final String message;
  final int billsSynced;
  final int challansSynced;
  final int slipImagesSynced;
  final int transactionsSynced;
  final int catalogSynced;
  final int partiesSynced;
  final int workersSynced;
  final DateTime timestamp;

  const SupabaseSyncResult({
    required this.success,
    required this.message,
    this.billsSynced = 0,
    this.challansSynced = 0,
    this.slipImagesSynced = 0,
    this.transactionsSynced = 0,
    this.catalogSynced = 0,
    this.partiesSynced = 0,
    this.workersSynced = 0,
    required this.timestamp,
  });
}

/// Comprehensive, 100% Free Supabase Backend & Storage Service.
/// Provides user-scoped multi-tenant data storage, direct openable image links,
/// offline resilience, and automatic frontend deletion indicators.
class SupabaseService {
  static const String keySupabaseUrl = 'supabase_url';
  static const String keySupabaseAnonKey = 'supabase_anon_key';
  static const String keyAutoSync = 'supabase_auto_sync';
  static const String keyLastSync = 'supabase_last_sync';

  // Configured live Supabase project for DM Lace Surat
  static const String defaultSupabaseUrl = 'https://rzgipazkqeszpvzezbzi.supabase.co';
  static const String defaultSupabaseAnonKey =
      'sb_publishable_qXw3RlwHFPsgridLimzESg_OmoO_zrS';

  final DatabaseHelper _dbHelper;

  @visibleForTesting
  static http.Client? testClient;

  SupabaseService({DatabaseHelper? dbHelper})
      : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  Future<String> getSupabaseUrl() async {
    final db = await _dbHelper.database;
    final res = await db.query(
      DatabaseTables.tableAppSettings,
      where: 'setting_key = ?',
      whereArgs: [keySupabaseUrl],
    );
    if (res.isNotEmpty) {
      final val = (res.first['setting_value'] as String?)?.trim() ?? '';
      if (val.isNotEmpty && !val.contains('dmlacesurat.supabase.co')) return val;
    }
    return defaultSupabaseUrl;
  }

  Future<String> getAnonKey() async {
    final db = await _dbHelper.database;
    final res = await db.query(
      DatabaseTables.tableAppSettings,
      where: 'setting_key = ?',
      whereArgs: [keySupabaseAnonKey],
    );
    if (res.isNotEmpty) {
      final val = (res.first['setting_value'] as String?)?.trim() ?? '';
      if (val.isNotEmpty && !val.contains('fake_dev_key') && !val.contains('public_anon_key')) {
        return val;
      }
    }
    return defaultSupabaseAnonKey;
  }

  Future<bool> isAutoSyncEnabled() async {
    final db = await _dbHelper.database;
    final res = await db.query(
      DatabaseTables.tableAppSettings,
      where: 'setting_key = ?',
      whereArgs: [keyAutoSync],
    );
    if (res.isNotEmpty) {
      return res.first['setting_value'] == '1';
    }
    return true;
  }

  Future<String?> getLastSyncTime() async {
    final db = await _dbHelper.database;
    final res = await db.query(
      DatabaseTables.tableAppSettings,
      where: 'setting_key = ?',
      whereArgs: [keyLastSync],
    );
    if (res.isNotEmpty) {
      return res.first['setting_value'] as String?;
    }
    return null;
  }

  Future<void> saveSettings({
    required String supabaseUrl,
    required String anonKey,
    required bool autoSync,
  }) async {
    final db = await _dbHelper.database;
    final now = DateTime.now().toIso8601String();
    await db.execute(
      'INSERT OR REPLACE INTO ${DatabaseTables.tableAppSettings} (setting_key, setting_value, updated_at) VALUES (?, ?, ?);',
      [keySupabaseUrl, supabaseUrl.trim(), now],
    );
    await db.execute(
      'INSERT OR REPLACE INTO ${DatabaseTables.tableAppSettings} (setting_key, setting_value, updated_at) VALUES (?, ?, ?);',
      [keySupabaseAnonKey, anonKey.trim(), now],
    );
    await db.execute(
      'INSERT OR REPLACE INTO ${DatabaseTables.tableAppSettings} (setting_key, setting_value, updated_at) VALUES (?, ?, ?);',
      [keyAutoSync, autoSync ? '1' : '0', now],
    );
  }

  Map<String, String> _buildHeaders(String anonKey, {bool upsert = false}) {
    return {
      'apikey': anonKey,
      'Authorization': 'Bearer $anonKey',
      'Content-Type': 'application/json',
      if (upsert) 'Prefer': 'resolution=merge-duplicates',
    };
  }

  /// Retrieve the active user's unique sanitized identifier (e.g. merchant_dmlacesurat_com)
  Future<String> getActiveUserKey() async {
    final db = await _dbHelper.database;
    final row = await db.query(
      DatabaseTables.tableAppSettings,
      where: 'setting_key = ?',
      whereArgs: ['auth_logged_in_email'],
    );
    if (row.isNotEmpty) {
      final email = (row.first['setting_value'] as String?)?.trim() ?? '';
      if (email.isNotEmpty) {
        return CloudAuthService.sanitizeEmail(email);
      }
    }
    try {
      final users = await db.query(DatabaseTables.tableAppUsers, limit: 1);
      if (users.isNotEmpty) {
        final email = (users.first['email'] as String?)?.trim() ?? '';
        if (email.isNotEmpty) {
          return CloudAuthService.sanitizeEmail(email);
        }
        final name = (users.first['name'] as String?)?.trim() ?? '';
        if (name.isNotEmpty) {
          return CloudAuthService.sanitizeEmail(name);
        }
      }
    } catch (_) {}
    return 'merchant_dmlacesurat_com';
  }

  /// Retrieve user profile for cloud multi-tenant registration
  Future<Map<String, dynamic>> getActiveUserProfile() async {
    final db = await _dbHelper.database;
    String email = '';
    String name = 'DM Lace Merchant';
    String shopName = 'DM LACE SURAT';
    String phone = '';

    final emailRow = await db.query(
      DatabaseTables.tableAppSettings,
      where: 'setting_key = ?',
      whereArgs: ['auth_logged_in_email'],
    );
    if (emailRow.isNotEmpty) {
      email = (emailRow.first['setting_value'] as String?)?.trim() ?? '';
    }

    final nameRow = await db.query(
      DatabaseTables.tableAppSettings,
      where: 'setting_key = ?',
      whereArgs: ['auth_logged_in_name'],
    );
    if (nameRow.isNotEmpty) {
      name = (nameRow.first['setting_value'] as String?)?.trim() ?? name;
    }

    try {
      final users = await db.query(DatabaseTables.tableAppUsers, limit: 1);
      if (users.isNotEmpty) {
        final u = users.first;
        if (email.isEmpty) email = (u['email'] as String?) ?? '';
        if ((u['name'] as String?)?.isNotEmpty == true) name = u['name'] as String;
        if ((u['shop_name'] as String?)?.isNotEmpty == true) shopName = u['shop_name'] as String;
        if ((u['phone'] as String?)?.isNotEmpty == true) phone = u['phone'] as String;
      }
    } catch (_) {}

    final userKey = email.isNotEmpty ? CloudAuthService.sanitizeEmail(email) : 'merchant_dmlacesurat_com';

    return {
      'user_key': userKey,
      'name': name,
      'email': email.isNotEmpty ? email : 'merchant@dmlacesurat.com',
      'phone': phone,
      'shop_name': shopName,
      'role': 'merchant_owner',
      'last_active_at': DateTime.now().toIso8601String(),
    };
  }

  /// Upload an image file directly to Supabase Storage Bucket
  Future<SupabaseUploadResult> uploadImageFile(
    File file, {
    String folder = 'catalog',
    String? customName,
  }) async {
    try {
      if (!file.existsSync()) {
        return const SupabaseUploadResult(success: false, errorMessage: 'File not found');
      }
      final bytes = await file.readAsBytes();
      final cleanName = customName?.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final fileName = cleanName != null
          ? '$cleanName.jpg'
          : '${folder}_${DateTime.now().millisecondsSinceEpoch}.jpg';
      return await uploadBytes(bytes, folder: folder, filename: fileName);
    } catch (e) {
      return SupabaseUploadResult(success: false, errorMessage: e.toString());
    }
  }

  /// Upload raw image bytes to Supabase Storage Bucket.
  /// Generates a direct, public, permanent URL that opens the image directly in any browser!
  Future<SupabaseUploadResult> uploadBytes(
    Uint8List bytes, {
    String folder = 'catalog',
    String? filename,
  }) async {
    final client = testClient ?? http.Client();
    final supabaseUrl = await getSupabaseUrl();
    final anonKey = await getAnonKey();
    final userKey = await getActiveUserKey();

    final actualFileName = filename ?? '${folder}_${DateTime.now().millisecondsSinceEpoch}.jpg';
    final bucket = folder == 'catalog' ? 'catalog_images' : 'challan_slips';
    final storagePath = '$userKey/$actualFileName';

    // Official Supabase Storage REST endpoint
    final uploadUri = Uri.parse('$supabaseUrl/storage/v1/object/$bucket/$storagePath');
    final directPublicUrl = '$supabaseUrl/storage/v1/object/public/$bucket/$storagePath';

    try {
      final response = await client
          .post(
            uploadUri,
            headers: {
              'apikey': anonKey,
              'Authorization': 'Bearer $anonKey',
              'Content-Type': 'image/jpeg',
              'x-upsert': 'true',
            },
            body: bytes,
          )
          .timeout(const Duration(seconds: 12));

      if (response.statusCode == 200 || response.statusCode == 201) {
        return SupabaseUploadResult(
          success: true,
          url: directPublicUrl,
          storagePath: storagePath,
          sizeBytes: bytes.length,
        );
      } else {
        if (kDebugMode) {
          print('Supabase Storage response ${response.statusCode}: ${response.body}');
        }
      }
    } catch (e) {
      if (kDebugMode) print('Supabase Storage upload error: $e');
    }

    // Direct Cloud CDN Fallback: Upload to Cloudinary so clicking the link
    // opens and displays the uploaded image directly in any browser if bucket not created yet.
    try {
      final cRes = await CloudinaryService(dbHelper: _dbHelper).uploadBytes(
        bytes,
        filename: actualFileName,
        tag: folder,
      );
      if (cRes.success && cRes.url != null && cRes.url!.isNotEmpty) {
        return SupabaseUploadResult(
          success: true,
          url: cRes.url!,
          storagePath: storagePath,
          sizeBytes: bytes.length,
        );
      }
    } catch (e) {
      if (kDebugMode) print('Cloudinary fallback upload error: $e');
    }

    return SupabaseUploadResult(
      success: false,
      storagePath: storagePath,
      sizeBytes: bytes.length,
      errorMessage: 'Upload failed or device is offline.',
    );
  }

  /// Sync all shop data to Supabase (User-scoped multi-tenant tables)
  Future<SupabaseSyncResult> syncAllToCloud() async {
    final client = testClient ?? http.Client();
    final supabaseUrl = await getSupabaseUrl();
    final anonKey = await getAnonKey();
    final userKey = await getActiveUserKey();
    final userProfile = await getActiveUserProfile();
    final db = await _dbHelper.database;

    final parties = await db.query(DatabaseTables.tableParties);
    final documents = await db.query(DatabaseTables.tableDocuments);
    final transactions = await db.query(DatabaseTables.tableTransactions);
    final catalog = await db.query(DatabaseTables.tableInventoryItems);
    final workers = await db.query(DatabaseTables.tableWorkers);
    final kataiEntries = await db.query(DatabaseTables.tableMachineKataiEntries);
    final attendance = await db.query(DatabaseTables.tableWorkerAttendance);
    final workerPayments = await db.query(DatabaseTables.tableWorkerPayments);
    final deletedRecords = await db.query(DatabaseTables.tableDeletedRecords);

    int syncedParties = 0;
    int syncedBills = 0;
    int syncedChallans = 0;
    int syncedSlipImages = 0;
    int syncedTxs = 0;
    int syncedCatalog = 0;
    int syncedWorkers = 0;
    String? firstError;

    final nowStr = DateTime.now().toIso8601String();
    final headers = _buildHeaders(anonKey, upsert: true);

    Future<bool> postTable(String table, List<Map<String, dynamic>> rows, {String? onConflict}) async {
      if (rows.isEmpty) return true;
      try {
        final uri = onConflict != null
            ? Uri.parse('$supabaseUrl/rest/v1/$table?on_conflict=$onConflict')
            : Uri.parse('$supabaseUrl/rest/v1/$table');
        final res = await client
            .post(uri, headers: headers, body: jsonEncode(rows))
            .timeout(const Duration(seconds: 12));
        if (res.statusCode >= 200 && res.statusCode < 300) {
          return true;
        }
        firstError ??= '$table (${res.statusCode}): ${res.body}';
        if (kDebugMode) print('Supabase sync $table failed: ${res.statusCode} ${res.body}');
        return false;
      } catch (e) {
        firstError ??= '$table error: $e';
        return false;
      }
    }

    try {
      // 1. Sync User Profile
      await postTable('users', [userProfile], onConflict: 'user_key');

      // 2. Sync Parties with user_id and active/deleted status
      final partiesPayload = parties.map((p) {
        final isArchived = (p['is_archived'] as int?) == 1;
        return {
          'id': p['id'],
          'user_id': userKey,
          'name': p['name'],
          'type': p['type'] ?? 'customer',
          'phone': p['phone'],
          'address': p['address'],
          'opening_balance_paise': p['opening_balance_paise'] ?? 0,
          'balance_type': p['balance_type'] ?? 'receivable',
          'current_balance_paise': p['current_balance_paise'] ?? 0,
          'image_path': p['image_path'],
          'image_url': p['image_url'],
          'notes': p['notes'],
          'is_archived': p['is_archived'] ?? 0,
          'is_deleted': isArchived,
          'status': isArchived ? '🔴 DELETED (हटाया गया)' : 'ACTIVE',
          'created_at': p['created_at'] ?? nowStr,
          'updated_at': p['updated_at'] ?? nowStr,
        };
      }).toList();

      if (await postTable('parties', partiesPayload, onConflict: 'id,user_id')) {
        syncedParties = partiesPayload.length;
      }

      // 3. Sync Documents (Bills & Challans) & Upload Missing Slip Photos
      final docsPayload = <Map<String, dynamic>>[];
      for (final d in documents) {
        final isCancelled = (d['is_cancelled'] as int?) == 1;
        final isChallan = d['doc_type'] == 'challan' ||
            (d['doc_number'] as String?)?.toUpperCase().startsWith('CH-') == true;

        String? imageUrl = d['image_url'] as String?;
        final imgPath = d['image_path'] as String?;
        final docNum = (d['doc_number'] as String?) ?? 'DOC_${d['id']}';

        if ((imageUrl == null || imageUrl.isEmpty || imageUrl.contains('firebasestorage')) &&
            imgPath != null &&
            imgPath.isNotEmpty) {
          try {
            if (imgPath.startsWith('assets/')) {
              final byteData = await rootBundle.load(imgPath);
              final res = await uploadBytes(
                byteData.buffer.asUint8List(),
                folder: 'challan_slips',
                filename: '${docNum.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')}.jpg',
              );
              if (res.success && res.url != null) {
                imageUrl = res.url;
                await db.update(DatabaseTables.tableDocuments, {'image_url': imageUrl},
                    where: 'id = ?', whereArgs: [d['id']]);
              }
            } else if (File(imgPath).existsSync()) {
              final res = await uploadImageFile(
                File(imgPath),
                folder: 'challan_slips',
                customName: docNum.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_'),
              );
              if (res.success && res.url != null) {
                imageUrl = res.url;
                await db.update(DatabaseTables.tableDocuments, {'image_url': imageUrl},
                    where: 'id = ?', whereArgs: [d['id']]);
              }
            }
          } catch (_) {}
        }

        if (imageUrl != null && imageUrl.isNotEmpty) syncedSlipImages++;
        if (isChallan) {
          syncedChallans++;
        } else {
          syncedBills++;
        }

        docsPayload.add({
          'id': d['id'],
          'user_id': userKey,
          'doc_number': d['doc_number'],
          'doc_type': d['doc_type'],
          'trade_type': d['trade_type'] ?? 'sale',
          'party_id': d['party_id'],
          'doc_date': d['doc_date'],
          'due_date': d['due_date'],
          'subtotal_paise': d['subtotal_paise'] ?? 0,
          'discount_paise': d['discount_paise'] ?? 0,
          'tax_paise': d['tax_paise'] ?? 0,
          'grand_total_paise': d['grand_total_paise'] ?? 0,
          'paid_amount_paise': d['paid_amount_paise'] ?? 0,
          'remaining_balance_paise': d['remaining_balance_paise'] ?? 0,
          'payment_status': d['payment_status'] ?? 'unpaid',
          'is_converted_from_challan': d['is_converted_from_challan'] ?? 0,
          'original_challan_id': d['original_challan_id'],
          'is_cancelled': d['is_cancelled'] ?? 0,
          'image_path': d['image_path'],
          'image_url': imageUrl,
          'notes': d['notes'],
          'is_deleted': isCancelled,
          'status': isCancelled ? '🔴 CANCELLED / DELETED (रद्द/हटाया गया)' : 'ACTIVE',
          'created_at': d['created_at'] ?? nowStr,
        });
      }

      await postTable('documents', docsPayload, onConflict: 'id,user_id');

      // 4. Sync Catalog Items & Upload Missing Design Photos
      final catalogPayload = <Map<String, dynamic>>[];
      for (final c in catalog) {
        final isInactive = (c['is_active'] as int?) == 0;
        String? imageUrl = c['image_url'] as String?;
        final imgPath = c['image_path'] as String?;
        final code = (c['design_code'] as String?) ?? 'DM_${c['id']}';

        if ((imageUrl == null || imageUrl.isEmpty || imageUrl.contains('firebasestorage')) &&
            imgPath != null &&
            imgPath.isNotEmpty) {
          try {
            if (File(imgPath).existsSync()) {
              final res = await uploadImageFile(
                File(imgPath),
                folder: 'catalog',
                customName: 'design_${code.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')}',
              );
              if (res.success && res.url != null) {
                imageUrl = res.url;
                await db.update(DatabaseTables.tableInventoryItems, {'image_url': imageUrl},
                    where: 'id = ?', whereArgs: [c['id']]);
              }
            }
          } catch (_) {}
        }

        catalogPayload.add({
          'id': c['id'],
          'user_id': userKey,
          'design_code': c['design_code'],
          'item_name': c['item_name'],
          'unit': c['unit'] ?? 'meter',
          'opening_quantity': c['opening_quantity'] ?? 0,
          'purchase_quantity': c['purchase_quantity'] ?? 0,
          'sales_quantity': c['sales_quantity'] ?? 0,
          'current_stock': c['current_stock'] ?? 0,
          'purchase_rate_paise': c['purchase_rate_paise'] ?? 0,
          'selling_rate_paise': c['selling_rate_paise'] ?? 0,
          'low_stock_warning_qty': c['low_stock_warning_qty'] ?? 50,
          'is_active': c['is_active'] ?? 1,
          'category': c['category'],
          'width': c['width'],
          'colors': c['colors'],
          'image_path': c['image_path'],
          'image_url': imageUrl,
          'description': c['description'],
          'is_deleted': isInactive,
          'status': isInactive ? '🔴 DELETED / ARCHIVED (हटाया गया)' : 'ACTIVE',
          'created_at': c['created_at'] ?? nowStr,
        });
      }

      if (await postTable('catalog_items', catalogPayload, onConflict: 'id,user_id')) {
        syncedCatalog = catalogPayload.length;
      }

      // 5. Sync Workers (Karigars)
      final workersPayload = workers.map((w) {
        final isInactive = (w['is_active'] as int?) == 0;
        return {
          'id': w['id'],
          'user_id': userKey,
          'name': w['name'],
          'phone': w['phone'],
          'machine_number': w['machine_number'],
          'wage_type': w['wage_type'] ?? 'monthly_salary',
          'rate_paise': w['rate_paise'] ?? 0,
          'opening_balance_paise': w['opening_balance_paise'] ?? 0,
          'balance_type': w['balance_type'] ?? 'payable',
          'current_balance_paise': w['current_balance_paise'] ?? 0,
          'notes': w['notes'],
          'is_active': w['is_active'] ?? 1,
          'is_deleted': isInactive,
          'status': isInactive ? '🔴 INACTIVE / DELETED (हटाया गया)' : 'ACTIVE',
          'created_at': w['created_at'] ?? nowStr,
          'updated_at': w['updated_at'] ?? nowStr,
        };
      }).toList();

      if (await postTable('workers', workersPayload, onConflict: 'id,user_id')) {
        syncedWorkers = workersPayload.length;
      }

      // 6. Sync Worker Attendance (Hours & Leave)
      final attPayload = attendance.map((a) => {
        'id': a['id'],
        'user_id': userKey,
        'worker_id': a['worker_id'],
        'date': a['date'],
        'status': a['status'] ?? 'present',
        'worked_hours': a['worked_hours'] ?? 12.0,
        'leave_hours': a['leave_hours'] ?? 0.0,
        'overtime_hours': a['overtime_hours'] ?? 0.0,
        'notes': a['notes'],
        'created_at': a['created_at'] ?? nowStr,
      }).toList();
      await postTable('worker_attendance', attPayload, onConflict: 'id,user_id');

      // 7. Sync Worker Payments (Advances & Monthly Salary)
      final payPayload = workerPayments.map((p) => {
        'id': p['id'],
        'user_id': userKey,
        'worker_id': p['worker_id'],
        'date': p['date'],
        'payment_type': p['payment_type'] ?? 'advance',
        'amount_paise': p['amount_paise'] ?? 0,
        'payment_method': p['payment_method'] ?? 'cash',
        'reference_no': p['reference_no'],
        'notes': p['notes'],
        'created_at': p['created_at'] ?? nowStr,
      }).toList();
      await postTable('worker_payments', payPayload, onConflict: 'id,user_id');

      // 8. Sync Machine Katai Entries
      final kataiPayload = kataiEntries.map((k) => {
        'id': k['id'],
        'user_id': userKey,
        'date': k['date'],
        'machine_number': k['machine_number'],
        'worker_id': k['worker_id'],
        'design_code': k['design_code'],
        'shift': k['shift'] ?? 'day',
        'quantity': k['quantity'] ?? 0.0,
        'unit': k['unit'] ?? 'meter',
        'rate_paise': k['rate_paise'] ?? 0,
        'total_amount_paise': k['total_amount_paise'] ?? 0,
        'notes': k['notes'],
        'created_at': k['created_at'] ?? nowStr,
      }).toList();
      await postTable('machine_katai', kataiPayload, onConflict: 'id,user_id');

      // 9. Sync Transactions
      final txPayload = transactions.map((t) => {
        'id': t['id'],
        'user_id': userKey,
        'transaction_date': t['transaction_date'],
        'party_id': t['party_id'],
        'transaction_type': t['transaction_type'],
        'amount_paise': t['amount_paise'] ?? 0,
        'payment_method': t['payment_method'] ?? 'cash',
        'reference_number': t['reference_number'],
        'related_doc_id': t['related_doc_id'],
        'expense_category': t['expense_category'],
        'notes': t['notes'],
        'is_deleted': false,
        'created_at': t['created_at'] ?? nowStr,
      }).toList();
      if (await postTable('transactions', txPayload, onConflict: 'id,user_id')) {
        syncedTxs = txPayload.length;
      }

      // 10. Sync Deleted Records (Recycle Bin with clear indicator)
      final delPayload = deletedRecords.map((dr) => {
        'user_id': userKey,
        'entity_type': dr['entity_type'],
        'entity_id': dr['entity_id'],
        'title': dr['title'],
        'subtitle': dr['subtitle'],
        'details_json': dr['details_json'],
        'status': '🔴 DELETED FROM FRONTEND (हटाया गया)',
        'is_deleted': true,
        'is_restored': dr['is_restored'] ?? 0,
        'deleted_at': dr['deleted_at'] ?? nowStr,
      }).toList();
      await postTable('deleted_records', delPayload, onConflict: 'user_id,entity_type,entity_id');

      // Cloud backup snapshot
      try {
        final userEmail = userProfile['email'] as String? ?? '';
        if (userEmail.isNotEmpty) {
          await CloudAuthService.saveBackupToCloud(userEmail);
        }
      } catch (_) {}

      // Update last sync time
      await db.execute(
        'INSERT OR REPLACE INTO ${DatabaseTables.tableAppSettings} (setting_key, setting_value, updated_at) VALUES (?, ?, ?);',
        [keyLastSync, nowStr, nowStr],
      );

      final isSuccess = firstError == null;
      return SupabaseSyncResult(
        success: true,
        message: isSuccess
            ? '✅ Supabase क्लाउड डेटाबेस व सभी फ़ोटो 100% सुरक्षित सिंक हो गए!'
            : '⚠️ लोकल सुरक्षित है, कुछ क्लाउड टेबल सिंक अधूरा रहा ($firstError)',
        billsSynced: syncedBills,
        challansSynced: syncedChallans,
        slipImagesSynced: syncedSlipImages,
        transactionsSynced: syncedTxs,
        catalogSynced: syncedCatalog,
        partiesSynced: syncedParties,
        workersSynced: syncedWorkers,
        timestamp: DateTime.now(),
      );
    } catch (e) {
      return SupabaseSyncResult(
        success: false,
        message: 'Sync error: $e',
        timestamp: DateTime.now(),
      );
    }
  }

  /// Archive deleted record in Supabase with explicit 🔴 DELETED indicator
  Future<bool> archiveDeletedRecord({
    required String entityType,
    required int entityId,
    required String title,
    String? subtitle,
    String? detailsJson,
    Map<String, dynamic>? data,
  }) async {
    try {
      final client = testClient ?? http.Client();
      final supabaseUrl = await getSupabaseUrl();
      final anonKey = await getAnonKey();
      final userKey = await getActiveUserKey();
      final now = DateTime.now().toIso8601String();
      final actualDetails = detailsJson ?? (data != null ? jsonEncode(data) : '{}');
      final headers = _buildHeaders(anonKey, upsert: true);

      // 1. Insert into deleted_records table
      await client
          .post(
            Uri.parse('$supabaseUrl/rest/v1/deleted_records?on_conflict=user_id,entity_type,entity_id'),
            headers: headers,
            body: jsonEncode([
              {
                'user_id': userKey,
                'entity_type': entityType,
                'entity_id': entityId,
                'title': title,
                'subtitle': subtitle,
                'details_json': actualDetails,
                'status': '🔴 DELETED FROM FRONTEND (हटाया गया)',
                'is_deleted': true,
                'deleted_at': now,
              }
            ]),
          )
          .timeout(const Duration(seconds: 6));

      // 2. Mark item as DELETED in active table
      String? targetTable;
      if (entityType == 'party') targetTable = 'parties';
      if (entityType == 'bill' || entityType == 'challan') targetTable = 'documents';
      if (entityType == 'catalog') targetTable = 'catalog_items';
      if (entityType == 'worker') targetTable = 'workers';
      if (entityType == 'transaction') targetTable = 'transactions';

      if (targetTable != null) {
        final patchBody = <String, dynamic>{'is_deleted': true};
        if (targetTable != 'transactions') {
          patchBody['status'] = '🔴 DELETED (हटाया गया)';
        }
        await client
            .patch(
              Uri.parse('$supabaseUrl/rest/v1/$targetTable?id=eq.$entityId&user_id=eq.$userKey'),
              headers: _buildHeaders(anonKey),
              body: jsonEncode(patchBody),
            )
            .timeout(const Duration(seconds: 6));
      }

      return true;
    } catch (_) {
      return false;
    }
  }

  /// Real-time single record push with smart collection -> Postgres table mapping
  Future<bool> pushSingleRecord({
    required String collection,
    required String id,
    required Map<String, dynamic> data,
  }) async {
    try {
      final client = testClient ?? http.Client();
      final supabaseUrl = await getSupabaseUrl();
      final anonKey = await getAnonKey();
      final userKey = await getActiveUserKey();

      String table = collection;
      String conflict = 'id,user_id';
      if (collection == 'bills' || collection == 'challans') {
        table = 'documents';
      } else if (collection == 'catalog') {
        table = 'catalog_items';
      }

      final payload = Map<String, dynamic>.from(data);
      payload['user_id'] = userKey;
      // Strip transient fields not present in strict Postgres tables
      payload.remove('image_base64');
      payload.remove('items_json');
      payload.remove('party_name');

      await client
          .post(
            Uri.parse('$supabaseUrl/rest/v1/$table?on_conflict=$conflict'),
            headers: _buildHeaders(anonKey, upsert: true),
            body: jsonEncode([payload]),
          )
          .timeout(const Duration(seconds: 6));

      return true;
    } catch (_) {
      return false;
    }
  }

  /// Push a single party
  Future<bool> pushSingleParty(Map<String, dynamic> partyMap, int id) async {
    return pushSingleRecord(collection: 'parties', id: id.toString(), data: partyMap);
  }

  /// Fetch a single document from Supabase
  Future<Map<String, dynamic>?> fetchSingleDocument(String id) async {
    try {
      final client = testClient ?? http.Client();
      final supabaseUrl = await getSupabaseUrl();
      final anonKey = await getAnonKey();
      final userKey = await getActiveUserKey();
      final res = await client
          .get(
            Uri.parse('$supabaseUrl/rest/v1/documents?id=eq.$id&user_id=eq.$userKey&select=*'),
            headers: _buildHeaders(anonKey),
          )
          .timeout(const Duration(seconds: 5));
      if (res.statusCode == 200 && res.body != '[]') {
        final list = jsonDecode(res.body) as List;
        if (list.isNotEmpty && list.first is Map) {
          return Map<String, dynamic>.from(list.first as Map);
        }
      }
    } catch (_) {}
    return null;
  }

  /// Automatically trigger sync in background if enabled
  void triggerAutoSync() {
    isAutoSyncEnabled().then((enabled) {
      if (enabled) {
        syncAllToCloud().catchError((e) {
          if (kDebugMode) print('Background Supabase Auto-sync info: $e');
          return SupabaseSyncResult(success: false, message: e.toString(), timestamp: DateTime.now());
        });
      }
    });
  }

  /// Restore user records from Supabase down to local device
  Future<SupabaseSyncResult> pullFromCloud() async {
    final client = testClient ?? http.Client();
    final supabaseUrl = await getSupabaseUrl();
    final anonKey = await getAnonKey();
    final userKey = await getActiveUserKey();
    final db = await _dbHelper.database;
    final headers = _buildHeaders(anonKey);

    try {
      int restoredBills = 0;
      int restoredParties = 0;
      int restoredCatalog = 0;

      // 1. Pull Parties for this user
      final partiesRes = await client
          .get(
            Uri.parse('$supabaseUrl/rest/v1/parties?user_id=eq.$userKey&is_deleted=eq.false'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 10));

      if (partiesRes.statusCode == 200 && partiesRes.body != '[]') {
        final list = jsonDecode(partiesRes.body) as List;
        for (final item in list) {
          final pMap = Map<String, dynamic>.from(item as Map);
          pMap.remove('user_id');
          pMap.remove('is_deleted');
          pMap.remove('status');
          await db.insert(
            DatabaseTables.tableParties,
            pMap,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          restoredParties++;
        }
      }

      // 2. Pull Documents (Bills & Challans)
      final docsRes = await client
          .get(
            Uri.parse('$supabaseUrl/rest/v1/documents?user_id=eq.$userKey&is_deleted=eq.false'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 10));

      if (docsRes.statusCode == 200 && docsRes.body != '[]') {
        final list = jsonDecode(docsRes.body) as List;
        for (final item in list) {
          final dMap = Map<String, dynamic>.from(item as Map);
          dMap.remove('user_id');
          dMap.remove('is_deleted');
          dMap.remove('status');
          await db.insert(
            DatabaseTables.tableDocuments,
            dMap,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          restoredBills++;
        }
      }

      // 3. Pull Catalog
      final catRes = await client
          .get(
            Uri.parse('$supabaseUrl/rest/v1/catalog_items?user_id=eq.$userKey&is_deleted=eq.false'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 10));

      if (catRes.statusCode == 200 && catRes.body != '[]') {
        final list = jsonDecode(catRes.body) as List;
        for (final item in list) {
          final cMap = Map<String, dynamic>.from(item as Map);
          cMap.remove('user_id');
          cMap.remove('is_deleted');
          cMap.remove('status');
          await db.insert(
            DatabaseTables.tableInventoryItems,
            cMap,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          restoredCatalog++;
        }
      }

      return SupabaseSyncResult(
        success: true,
        message: 'Supabase से आपका पूरा बहीखाता डेटा सफलतापूर्वक रीस्टोर हो गया!',
        billsSynced: restoredBills,
        partiesSynced: restoredParties,
        catalogSynced: restoredCatalog,
        timestamp: DateTime.now(),
      );
    } catch (e) {
      return SupabaseSyncResult(
        success: false,
        message: 'Pull error: $e',
        timestamp: DateTime.now(),
      );
    }
  }
}
