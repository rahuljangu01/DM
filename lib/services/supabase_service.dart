import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart';
import '../core/database/database_helper.dart';
import '../core/database/database_tables.dart';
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

  static String _inferContentType(String filename) {
    final lower = filename.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.mp4')) return 'video/mp4';
    if (lower.endsWith('.mov')) return 'video/quicktime';
    if (lower.endsWith('.webm')) return 'video/webm';
    return 'image/jpeg';
  }

  /// Upload any image or video file directly to Supabase Storage Bucket (NO Cloudinary)
  Future<SupabaseUploadResult> uploadImageFile(
    File file, {
    String folder = 'catalog',
    String? customName,
  }) async {
    return uploadMediaFile(file, folder: folder, customName: customName);
  }

  /// Upload image or video file to Supabase Storage
  Future<SupabaseUploadResult> uploadMediaFile(
    File file, {
    String folder = 'catalog',
    String? customName,
  }) async {
    try {
      if (!file.existsSync()) {
        return const SupabaseUploadResult(success: false, errorMessage: 'File not found');
      }
      final bytes = await file.readAsBytes();
      final origPath = file.path.toLowerCase();
      String ext = '.jpg';
      if (origPath.endsWith('.png')) ext = '.png';
      if (origPath.endsWith('.webp')) ext = '.webp';
      if (origPath.endsWith('.mp4')) ext = '.mp4';
      if (origPath.endsWith('.mov')) ext = '.mov';
      if (origPath.endsWith('.webm')) ext = '.webm';

      final cleanName = customName?.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final fileName = cleanName != null
          ? '$cleanName$ext'
          : '${folder}_${DateTime.now().millisecondsSinceEpoch}$ext';
      return await uploadBytes(bytes, folder: folder, filename: fileName);
    } catch (e) {
      return SupabaseUploadResult(success: false, errorMessage: e.toString());
    }
  }

  /// Upload raw image or video bytes exclusively to Supabase Storage Bucket.
  /// Generates a direct, public, permanent URL that opens directly in any browser!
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
    final contentType = _inferContentType(actualFileName);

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
              'Content-Type': contentType,
              'x-upsert': 'true',
            },
            body: bytes,
          )
          .timeout(const Duration(seconds: 20));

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
        return SupabaseUploadResult(
          success: false,
          storagePath: storagePath,
          sizeBytes: bytes.length,
          errorMessage: 'Supabase Storage HTTP ${response.statusCode}: ${response.body}',
        );
      }
    } catch (e) {
      if (kDebugMode) print('Supabase Storage upload error: $e');
      return SupabaseUploadResult(
        success: false,
        storagePath: storagePath,
        sizeBytes: bytes.length,
        errorMessage: 'Supabase upload error: $e',
      );
    }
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

    Future<void> deleteIdsFromTable(String table, List<dynamic> ids) async {
      if (ids.isEmpty) return;
      try {
        final idList = ids.map((e) => e.toString()).toSet().join(',');
        await client
            .delete(
              Uri.parse('$supabaseUrl/rest/v1/$table?user_id=eq.$userKey&id=in.($idList)'),
              headers: _buildHeaders(anonKey),
            )
            .timeout(const Duration(seconds: 10));
      } catch (e) {
        if (kDebugMode) print('Supabase delete from $table failed: $e');
      }
    }

    Map<String, dynamic> decodeDetails(dynamic raw) {
      if (raw is String && raw.isNotEmpty) {
        try {
          final parsed = jsonDecode(raw);
          if (parsed is Map<String, dynamic>) return parsed;
        } catch (_) {}
      }
      return {};
    }

    try {
      // 1. Sync User Profile
      await postTable('users', [userProfile], onConflict: 'user_key');

      // 2. Sync Parties: ONLY active parties stay in `parties`; deleted/archived move to `deleted_parties`
      final activePartiesPayload = <Map<String, dynamic>>[];
      final deletedPartiesPayload = <Map<String, dynamic>>[];
      final deletedPartyIds = <dynamic>[];

      for (final p in parties) {
        final isArchived = (p['is_archived'] as int?) == 1;
        final row = {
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
          'status': isArchived ? '🔴 DELETED' : 'ACTIVE',
          'created_at': p['created_at'] ?? nowStr,
          'updated_at': p['updated_at'] ?? nowStr,
        };
        if (isArchived) {
          deletedPartyIds.add(p['id']);
          deletedPartiesPayload.add({
            'id': p['id'],
            'user_id': userKey,
            'name': p['name'],
            'type': p['type'] ?? 'customer',
            'phone': p['phone'],
            'address': p['address'],
            'current_balance_paise': p['current_balance_paise'] ?? 0,
            'details_json': jsonEncode(p),
            'deleted_at': p['updated_at'] ?? nowStr,
          });
        } else {
          activePartiesPayload.add(row);
        }
      }

      // Also include hard-deleted parties from deleted_records
      for (final dr in deletedRecords.where((r) => r['entity_type'] == 'party' && (r['is_restored'] ?? 0) == 0)) {
        final eid = dr['entity_id'];
        deletedPartyIds.add(eid);
        final details = decodeDetails(dr['details_json']);
        if (!deletedPartiesPayload.any((x) => x['id'] == eid)) {
          deletedPartiesPayload.add({
            'id': eid,
            'user_id': userKey,
            'name': details['name'] ?? dr['title'],
            'type': details['type'] ?? 'customer',
            'phone': details['phone'] ?? dr['subtitle'],
            'address': details['address'],
            'current_balance_paise': details['current_balance_paise'] ?? 0,
            'details_json': dr['details_json'] ?? '{}',
            'deleted_at': dr['deleted_at'] ?? nowStr,
          });
        }
      }

      if (await postTable('parties', activePartiesPayload, onConflict: 'id,user_id')) {
        syncedParties = activePartiesPayload.length;
      }
      await postTable('deleted_parties', deletedPartiesPayload, onConflict: 'id,user_id');
      await deleteIdsFromTable('parties', deletedPartyIds);

      // 3. Sync Documents (Bills & Challans): ONLY active in `documents`; cancelled/deleted in `deleted_documents`
      final activeDocsPayload = <Map<String, dynamic>>[];
      final deletedDocsPayload = <Map<String, dynamic>>[];
      final deletedDocIds = <dynamic>[];

      for (final d in documents) {
        final isCancelled = (d['is_cancelled'] as int?) == 1;
        final isChallan = d['doc_type'] == 'challan' ||
            (d['doc_number'] as String?)?.toUpperCase().startsWith('CH-') == true;

        String? imageUrl = d['image_url'] as String?;
        final imgPath = d['image_path'] as String?;
        final docNum = (d['doc_number'] as String?) ?? 'DOC_${d['id']}';

        if (!isCancelled &&
            (imageUrl == null || imageUrl.isEmpty || imageUrl.contains('firebasestorage')) &&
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

        if (isCancelled) {
          deletedDocIds.add(d['id']);
          deletedDocsPayload.add({
            'id': d['id'],
            'user_id': userKey,
            'doc_number': d['doc_number'],
            'doc_type': d['doc_type'],
            'party_id': d['party_id'],
            'doc_date': d['doc_date'],
            'grand_total_paise': d['grand_total_paise'] ?? 0,
            'details_json': jsonEncode(d),
            'deleted_at': nowStr,
          });
        } else {
          if (imageUrl != null && imageUrl.isNotEmpty) syncedSlipImages++;
          if (isChallan) {
            syncedChallans++;
          } else {
            syncedBills++;
          }
          activeDocsPayload.add({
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
            'is_deleted': false,
            'status': 'ACTIVE',
            'created_at': d['created_at'] ?? nowStr,
          });
        }
      }

      for (final dr in deletedRecords.where((r) =>
          (r['entity_type'] == 'bill' || r['entity_type'] == 'challan') && (r['is_restored'] ?? 0) == 0)) {
        final eid = dr['entity_id'];
        deletedDocIds.add(eid);
        final details = decodeDetails(dr['details_json']);
        if (!deletedDocsPayload.any((x) => x['id'] == eid)) {
          deletedDocsPayload.add({
            'id': eid,
            'user_id': userKey,
            'doc_number': details['doc_number'] ?? dr['title'],
            'doc_type': details['doc_type'] ?? dr['entity_type'],
            'party_id': details['party_id'],
            'doc_date': details['doc_date'],
            'grand_total_paise': details['grand_total_paise'] ?? 0,
            'details_json': dr['details_json'] ?? '{}',
            'deleted_at': dr['deleted_at'] ?? nowStr,
          });
        }
      }

      await postTable('documents', activeDocsPayload, onConflict: 'id,user_id');
      await postTable('deleted_documents', deletedDocsPayload, onConflict: 'id,user_id');
      await deleteIdsFromTable('documents', deletedDocIds);

      // 4. Sync Catalog Items: ONLY active in `catalog_items`; deleted in `deleted_catalog_items`
      final activeCatalogPayload = <Map<String, dynamic>>[];
      final deletedCatalogPayload = <Map<String, dynamic>>[];
      final deletedCatalogIds = <dynamic>[];

      for (final c in catalog) {
        final isInactive = (c['is_active'] as int?) == 0;
        String? imageUrl = c['image_url'] as String?;
        final imgPath = c['image_path'] as String?;
        final code = (c['design_code'] as String?) ?? 'DM_${c['id']}';

        if (!isInactive &&
            (imageUrl == null || imageUrl.isEmpty || imageUrl.contains('firebasestorage')) &&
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

        if (isInactive) {
          deletedCatalogIds.add(c['id']);
          deletedCatalogPayload.add({
            'id': c['id'],
            'user_id': userKey,
            'design_code': c['design_code'],
            'item_name': c['item_name'],
            'category': c['category'],
            'selling_rate_paise': c['selling_rate_paise'] ?? 0,
            'image_url': imageUrl,
            'details_json': jsonEncode(c),
            'deleted_at': nowStr,
          });
        } else {
          activeCatalogPayload.add({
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
            'is_active': 1,
            'category': c['category'],
            'width': c['width'],
            'colors': c['colors'],
            'image_path': c['image_path'],
            'image_url': imageUrl,
            'description': c['description'],
            'is_deleted': false,
            'status': 'ACTIVE',
            'created_at': c['created_at'] ?? nowStr,
          });
        }
      }

      if (await postTable('catalog_items', activeCatalogPayload, onConflict: 'id,user_id')) {
        syncedCatalog = activeCatalogPayload.length;
      }
      await postTable('deleted_catalog_items', deletedCatalogPayload, onConflict: 'id,user_id');
      await deleteIdsFromTable('catalog_items', deletedCatalogIds);

      // 5. Sync Workers (Karigars): ONLY active in `workers`; deleted in `deleted_workers`
      final activeWorkersPayload = <Map<String, dynamic>>[];
      final deletedWorkersPayload = <Map<String, dynamic>>[];
      final deletedWorkerIds = <dynamic>[];

      for (final w in workers) {
        final isInactive = (w['is_active'] as int?) == 0;
        if (isInactive) {
          deletedWorkerIds.add(w['id']);
          deletedWorkersPayload.add({
            'id': w['id'],
            'user_id': userKey,
            'name': w['name'],
            'phone': w['phone'],
            'machine_number': w['machine_number'],
            'rate_paise': w['rate_paise'] ?? 0,
            'details_json': jsonEncode(w),
            'deleted_at': w['updated_at'] ?? nowStr,
          });
        } else {
          activeWorkersPayload.add({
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
            'is_active': 1,
            'is_deleted': false,
            'status': 'ACTIVE',
            'created_at': w['created_at'] ?? nowStr,
            'updated_at': w['updated_at'] ?? nowStr,
          });
        }
      }

      if (await postTable('workers', activeWorkersPayload, onConflict: 'id,user_id')) {
        syncedWorkers = activeWorkersPayload.length;
      }
      await postTable('deleted_workers', deletedWorkersPayload, onConflict: 'id,user_id');
      await deleteIdsFromTable('workers', deletedWorkerIds);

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

      // 9. Sync Transactions (active in `transactions`; deleted in `deleted_transactions`)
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

      final deletedTxPayload = <Map<String, dynamic>>[];
      final deletedTxIds = <dynamic>[];
      for (final dr in deletedRecords.where((r) => r['entity_type'] == 'transaction' && (r['is_restored'] ?? 0) == 0)) {
        final eid = dr['entity_id'];
        deletedTxIds.add(eid);
        final details = decodeDetails(dr['details_json']);
        deletedTxPayload.add({
          'id': eid,
          'user_id': userKey,
          'party_id': details['party_id'],
          'transaction_type': details['transaction_type'],
          'amount_paise': details['amount_paise'] ?? 0,
          'transaction_date': details['transaction_date'],
          'details_json': dr['details_json'] ?? '{}',
          'deleted_at': dr['deleted_at'] ?? nowStr,
        });
      }
      await postTable('deleted_transactions', deletedTxPayload, onConflict: 'id,user_id');
      await deleteIdsFromTable('transactions', deletedTxIds);

      // 10. Sync Deleted Records Master Index
      final delPayload = deletedRecords.map((dr) => {
        'user_id': userKey,
        'entity_type': dr['entity_type'],
        'entity_id': dr['entity_id'],
        'title': dr['title'],
        'subtitle': dr['subtitle'],
        'details_json': dr['details_json'],
        'status': (dr['is_restored'] ?? 0) == 1 ? 'RESTORED' : '🔴 DELETED FROM FRONTEND (हटाया गया)',
        'is_deleted': (dr['is_restored'] ?? 0) == 0,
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

  /// Move deleted record out of active collection and store in deleted archive (`deleted_parties`, etc.)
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
      final mapData = data ?? <String, dynamic>{};

      // 1. Insert into dedicated deleted_<collection> table
      String? targetTable;
      String? deletedTable;
      Map<String, dynamic>? deletedRow;

      if (entityType == 'party') {
        targetTable = 'parties';
        deletedTable = 'deleted_parties';
        deletedRow = {
          'id': entityId,
          'user_id': userKey,
          'name': mapData['name'] ?? title,
          'type': mapData['type'] ?? 'customer',
          'phone': mapData['phone'] ?? subtitle,
          'address': mapData['address'],
          'current_balance_paise': mapData['current_balance_paise'] ?? 0,
          'details_json': actualDetails,
          'deleted_at': now,
        };
      } else if (entityType == 'bill' || entityType == 'challan') {
        targetTable = 'documents';
        deletedTable = 'deleted_documents';
        deletedRow = {
          'id': entityId,
          'user_id': userKey,
          'doc_number': mapData['doc_number'] ?? title,
          'doc_type': mapData['doc_type'] ?? entityType,
          'party_id': mapData['party_id'],
          'doc_date': mapData['doc_date'],
          'grand_total_paise': mapData['grand_total_paise'] ?? 0,
          'details_json': actualDetails,
          'deleted_at': now,
        };
      } else if (entityType == 'catalog') {
        targetTable = 'catalog_items';
        deletedTable = 'deleted_catalog_items';
        deletedRow = {
          'id': entityId,
          'user_id': userKey,
          'design_code': mapData['design_code'] ?? title,
          'item_name': mapData['item_name'] ?? subtitle,
          'category': mapData['category'],
          'selling_rate_paise': mapData['selling_rate_paise'] ?? 0,
          'image_url': mapData['image_url'],
          'details_json': actualDetails,
          'deleted_at': now,
        };
      } else if (entityType == 'worker') {
        targetTable = 'workers';
        deletedTable = 'deleted_workers';
        deletedRow = {
          'id': entityId,
          'user_id': userKey,
          'name': mapData['name'] ?? title,
          'phone': mapData['phone'] ?? subtitle,
          'machine_number': mapData['machine_number'],
          'rate_paise': mapData['rate_paise'] ?? 0,
          'details_json': actualDetails,
          'deleted_at': now,
        };
      } else if (entityType == 'transaction') {
        targetTable = 'transactions';
        deletedTable = 'deleted_transactions';
        deletedRow = {
          'id': entityId,
          'user_id': userKey,
          'party_id': mapData['party_id'],
          'transaction_type': mapData['transaction_type'],
          'amount_paise': mapData['amount_paise'] ?? 0,
          'transaction_date': mapData['transaction_date'],
          'details_json': actualDetails,
          'deleted_at': now,
        };
      }

      if (deletedTable != null && deletedRow != null) {
        await client
            .post(
              Uri.parse('$supabaseUrl/rest/v1/$deletedTable?on_conflict=id,user_id'),
              headers: headers,
              body: jsonEncode([deletedRow]),
            )
            .timeout(const Duration(seconds: 6));
      }

      // 2. Insert into master deleted_records index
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
                'is_restored': 0,
                'deleted_at': now,
              }
            ]),
          )
          .timeout(const Duration(seconds: 6));

      // 3. COMPLETELY REMOVE from the active collection (`parties`, `documents`, etc.)
      if (targetTable != null) {
        await client
            .delete(
              Uri.parse('$supabaseUrl/rest/v1/$targetTable?id=eq.$entityId&user_id=eq.$userKey'),
              headers: _buildHeaders(anonKey),
            )
            .timeout(const Duration(seconds: 6));
      }

      return true;
    } catch (_) {
      return false;
    }
  }

  /// Delete a row directly from an active Supabase table (used for katai entries / worker payments)
  Future<bool> deleteCloudRow({required String table, required int id}) async {
    try {
      final client = testClient ?? http.Client();
      final supabaseUrl = await getSupabaseUrl();
      final anonKey = await getAnonKey();
      final userKey = await getActiveUserKey();
      await client
          .delete(
            Uri.parse('$supabaseUrl/rest/v1/$table?id=eq.$id&user_id=eq.$userKey'),
            headers: _buildHeaders(anonKey),
          )
          .timeout(const Duration(seconds: 6));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Restore an entity from deleted archive back to its active collection in Supabase
  Future<bool> restoreCloudRecord({
    required String entityType,
    required int entityId,
    required Map<String, dynamic> activeData,
  }) async {
    try {
      final client = testClient ?? http.Client();
      final supabaseUrl = await getSupabaseUrl();
      final anonKey = await getAnonKey();
      final userKey = await getActiveUserKey();

      String? activeCollection;
      String? deletedTable;
      if (entityType == 'party') {
        activeCollection = 'parties';
        deletedTable = 'deleted_parties';
      } else if (entityType == 'bill' || entityType == 'challan') {
        activeCollection = 'documents';
        deletedTable = 'deleted_documents';
      } else if (entityType == 'catalog') {
        activeCollection = 'catalog_items';
        deletedTable = 'deleted_catalog_items';
      } else if (entityType == 'worker') {
        activeCollection = 'workers';
        deletedTable = 'deleted_workers';
      } else if (entityType == 'transaction') {
        activeCollection = 'transactions';
        deletedTable = 'deleted_transactions';
      }

      if (deletedTable != null) {
        await client
            .delete(
              Uri.parse('$supabaseUrl/rest/v1/$deletedTable?id=eq.$entityId&user_id=eq.$userKey'),
              headers: _buildHeaders(anonKey),
            )
            .timeout(const Duration(seconds: 6));
      }

      await client
          .patch(
            Uri.parse('$supabaseUrl/rest/v1/deleted_records?entity_type=eq.$entityType&entity_id=eq.$entityId&user_id=eq.$userKey'),
            headers: _buildHeaders(anonKey),
            body: jsonEncode({'is_restored': 1, 'is_deleted': false, 'status': 'RESTORED'}),
          )
          .timeout(const Duration(seconds: 6));

      if (activeCollection != null) {
        await pushSingleRecord(collection: activeCollection, id: entityId.toString(), data: activeData);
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

  Future<void> _safeUpsertRow(
    Database db,
    String table,
    Map<String, dynamic> row, {
    Map<String, Set<String>>? columnCache,
  }) async {
    Set<String>? allowedCols = columnCache?[table];
    if (allowedCols == null) {
      final info = await db.rawQuery('PRAGMA table_info($table);');
      allowedCols = info.map((c) => c['name']?.toString() ?? '').where((s) => s.isNotEmpty).toSet();
      columnCache?[table] = allowedCols;
    }
    final sanitized = <String, dynamic>{};
    for (final entry in row.entries) {
      if (allowedCols.contains(entry.key)) {
        sanitized[entry.key] = entry.value;
      }
    }
    final id = sanitized['id'];
    if (id == null) {
      await db.insert(table, sanitized, conflictAlgorithm: ConflictAlgorithm.abort);
      return;
    }
    final existing = await db.query(
      table,
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      final updateMap = Map<String, dynamic>.from(sanitized)..remove('id');
      await db.update(table, updateMap, where: 'id = ?', whereArgs: [id]);
    } else {
      await db.insert(table, sanitized, conflictAlgorithm: ConflictAlgorithm.abort);
    }
  }

  Future<bool> _rowExists(Database db, String table, int? id) async {
    if (id == null) return false;
    final rows = await db.query(table, columns: ['id'], where: 'id = ?', whereArgs: [id], limit: 1);
    return rows.isNotEmpty;
  }

  String? _normalizeDateStr(dynamic val) {
    if (val == null) return null;
    final s = val.toString().trim();
    if (s.length >= 10 && RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(s)) {
      return s.substring(0, 10);
    }
    return s;
  }

  /// Restore user records from Supabase down to local device (syncs edits, new rows, & deletions)
  Future<SupabaseSyncResult> pullFromCloud() async {
    final client = testClient ?? http.Client();
    final supabaseUrl = await getSupabaseUrl();
    final anonKey = await getAnonKey();
    final userKey = await getActiveUserKey();
    final db = await _dbHelper.database;
    final headers = _buildHeaders(anonKey);
    final tableColumnsCache = <String, Set<String>>{};

    try {
      int restoredBills = 0;
      int restoredParties = 0;
      int restoredCatalog = 0;
      int restoredWorkers = 0;
      int restoredTxs = 0;
      final lastSyncRaw = await getLastSyncTime();
      final lastSyncDt = lastSyncRaw != null ? DateTime.tryParse(lastSyncRaw) : null;

      // Never prune local rows created after the last completed cloud push (or if never pushed)
      bool shouldPruneMissingCloudRow(Map<String, dynamic> row) {
        if (lastSyncDt == null) return false;
        final createdStr = row['created_at'] as String?;
        if (createdStr == null || createdStr.isEmpty) return false;
        final createdDt = DateTime.tryParse(createdStr);
        if (createdDt == null) return false;
        return !createdDt.isAfter(lastSyncDt);
      }

      // Helper to pull a user-scoped collection
      Future<List<Map<String, dynamic>>?> fetchCloudTable(String table) async {
        try {
          final res = await client
              .get(
                Uri.parse('$supabaseUrl/rest/v1/$table?user_id=eq.$userKey&select=*'),
                headers: headers,
              )
              .timeout(const Duration(seconds: 10));
          if (res.statusCode == 200) {
            return (jsonDecode(res.body) as List)
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList();
          }
        } catch (_) {}
        return null;
      }

      // 1. Pull Parties (update-in-place so FK children are never cascade-deleted)
      final cloudParties = await fetchCloudTable('parties');
      if (cloudParties != null) {
        final activeIds = <int>{};
        for (final pMap in cloudParties) {
          final isDel = pMap['is_deleted'] == true;
          pMap.remove('user_id');
          pMap.remove('is_deleted');
          pMap.remove('status');
          if (!isDel && pMap['id'] is int) {
            activeIds.add(pMap['id'] as int);
            await _safeUpsertRow(db, DatabaseTables.tableParties, pMap, columnCache: tableColumnsCache);
            restoredParties++;
          }
        }
        // Mirror direct deletes made inside Supabase Table Editor (only for previously-synced rows)
        if (cloudParties.isNotEmpty) {
          final localRows = await db.query(DatabaseTables.tableParties, columns: ['id', 'created_at'], where: 'is_archived = 0');
          for (final lr in localRows) {
            final lid = lr['id'] as int;
            if (!activeIds.contains(lid) && shouldPruneMissingCloudRow(lr)) {
              await db.update(DatabaseTables.tableParties, {'is_archived': 1}, where: 'id = ?', whereArgs: [lid]);
            }
          }
        }
      }

      // 2. Pull Documents (Bills & Challans)
      final cloudDocs = await fetchCloudTable('documents');
      if (cloudDocs != null) {
        final activeIds = <int>{};
        // Insert base documents before challan-converted documents so original_challan_id FK succeeds
        cloudDocs.sort((a, b) {
          final ac = a['original_challan_id'] == null ? 0 : 1;
          final bc = b['original_challan_id'] == null ? 0 : 1;
          return ac.compareTo(bc);
        });
        for (final dMap in cloudDocs) {
          final isDel = dMap['is_deleted'] == true;
          dMap.remove('user_id');
          dMap.remove('is_deleted');
          dMap.remove('status');
          if (dMap['doc_date'] != null) {
            dMap['doc_date'] = _normalizeDateStr(dMap['doc_date']);
          }
          if (dMap['due_date'] != null) {
            dMap['due_date'] = _normalizeDateStr(dMap['due_date']);
          }
          if (!isDel && dMap['id'] is int) {
            final partyId = dMap['party_id'] as int?;
            if (!await _rowExists(db, DatabaseTables.tableParties, partyId)) continue;
            final origId = dMap['original_challan_id'] as int?;
            if (origId != null && !await _rowExists(db, DatabaseTables.tableDocuments, origId)) {
              dMap['original_challan_id'] = null;
            }
            activeIds.add(dMap['id'] as int);
            try {
              await _safeUpsertRow(db, DatabaseTables.tableDocuments, dMap, columnCache: tableColumnsCache);
              restoredBills++;
            } catch (_) {}
          }
        }
        if (cloudDocs.isNotEmpty) {
          final localRows = await db.query(DatabaseTables.tableDocuments, columns: ['id', 'created_at'], where: 'is_cancelled = 0');
          for (final lr in localRows) {
            final lid = lr['id'] as int;
            if (!activeIds.contains(lid) && shouldPruneMissingCloudRow(lr)) {
              await db.update(DatabaseTables.tableDocuments, {'is_cancelled': 1}, where: 'id = ?', whereArgs: [lid]);
            }
          }
        }
      }

      // 3. Pull Catalog
      final cloudCatalog = await fetchCloudTable('catalog_items');
      if (cloudCatalog != null) {
        final activeIds = <int>{};
        for (final cMap in cloudCatalog) {
          final isDel = cMap['is_deleted'] == true;
          cMap.remove('user_id');
          cMap.remove('is_deleted');
          cMap.remove('status');
          cMap.remove('updated_at');
          if (!isDel && cMap['id'] is int) {
            activeIds.add(cMap['id'] as int);
            try {
              await _safeUpsertRow(db, DatabaseTables.tableInventoryItems, cMap, columnCache: tableColumnsCache);
              restoredCatalog++;
            } catch (_) {}
          }
        }
        if (cloudCatalog.isNotEmpty) {
          final localRows = await db.query(DatabaseTables.tableInventoryItems, columns: ['id', 'created_at'], where: 'is_active = 1');
          for (final lr in localRows) {
            final lid = lr['id'] as int;
            if (!activeIds.contains(lid) && shouldPruneMissingCloudRow(lr)) {
              await db.update(DatabaseTables.tableInventoryItems, {'is_active': 0}, where: 'id = ?', whereArgs: [lid]);
            }
          }
        }
      }

      // 4. Pull Workers, Attendance, Katai, Worker Payments, Transactions
      final cloudWorkers = await fetchCloudTable('workers');
      if (cloudWorkers != null) {
        final activeIds = <int>{};
        for (final wMap in cloudWorkers) {
          final isDel = wMap['is_deleted'] == true;
          wMap.remove('user_id');
          wMap.remove('is_deleted');
          wMap.remove('status');
          if (!isDel && wMap['id'] is int) {
            activeIds.add(wMap['id'] as int);
            try {
              await _safeUpsertRow(db, DatabaseTables.tableWorkers, wMap, columnCache: tableColumnsCache);
              restoredWorkers++;
            } catch (_) {}
          }
        }
        if (cloudWorkers.isNotEmpty) {
          final localRows = await db.query(DatabaseTables.tableWorkers, columns: ['id', 'created_at'], where: 'is_active = 1');
          for (final lr in localRows) {
            final lid = lr['id'] as int;
            if (!activeIds.contains(lid) && shouldPruneMissingCloudRow(lr)) {
              await db.update(DatabaseTables.tableWorkers, {'is_active': 0}, where: 'id = ?', whereArgs: [lid]);
            }
          }
        }
      }

      final cloudTxs = await fetchCloudTable('transactions');
      if (cloudTxs != null) {
        final activeIds = <int>{};
        for (final tMap in cloudTxs) {
          final isDel = tMap['is_deleted'] == true;
          tMap.remove('user_id');
          tMap.remove('is_deleted');
          tMap.remove('status');
          if (tMap['transaction_date'] != null) {
            tMap['transaction_date'] = _normalizeDateStr(tMap['transaction_date']);
          }
          if (!isDel && tMap['id'] is int) {
            final partyId = tMap['party_id'] as int?;
            if (partyId != null && !await _rowExists(db, DatabaseTables.tableParties, partyId)) {
              continue;
            }
            final relDocId = tMap['related_doc_id'] as int?;
            if (relDocId != null && !await _rowExists(db, DatabaseTables.tableDocuments, relDocId)) {
              tMap['related_doc_id'] = null;
            }
            activeIds.add(tMap['id'] as int);
            try {
              await _safeUpsertRow(db, DatabaseTables.tableTransactions, tMap, columnCache: tableColumnsCache);
              restoredTxs++;
            } catch (_) {}
          }
        }
        if (cloudTxs.isNotEmpty) {
          final localRows = await db.query(DatabaseTables.tableTransactions, columns: ['id', 'created_at']);
          for (final lr in localRows) {
            final lid = lr['id'] as int;
            if (!activeIds.contains(lid) && shouldPruneMissingCloudRow(lr)) {
              await db.delete(DatabaseTables.tableTransactions, where: 'id = ?', whereArgs: [lid]);
            }
          }
        }
      }

      final cloudAtt = await fetchCloudTable('worker_attendance');
      if (cloudAtt != null) {
        for (final aMap in cloudAtt) {
          aMap.remove('user_id');
          if (aMap['date'] != null) {
            aMap['date'] = _normalizeDateStr(aMap['date']);
          }
          final workerId = aMap['worker_id'] as int?;
          final dateStr = aMap['date'] as String?;
          if (workerId == null || dateStr == null || !await _rowExists(db, DatabaseTables.tableWorkers, workerId)) {
            continue;
          }
          try {
            final byWorkerDate = await db.query(
              DatabaseTables.tableWorkerAttendance,
              columns: ['id'],
              where: 'worker_id = ? AND date = ?',
              whereArgs: [workerId, dateStr],
              limit: 1,
            );
            if (byWorkerDate.isNotEmpty) {
              final existingId = byWorkerDate.first['id'] as int;
              final updateMap = Map<String, dynamic>.from(aMap)..remove('id');
              await db.update(DatabaseTables.tableWorkerAttendance, updateMap, where: 'id = ?', whereArgs: [existingId]);
            } else {
              await _safeUpsertRow(db, DatabaseTables.tableWorkerAttendance, aMap, columnCache: tableColumnsCache);
            }
          } catch (_) {}
        }
      }

      final cloudWorkerPay = await fetchCloudTable('worker_payments');
      if (cloudWorkerPay != null) {
        for (final wpMap in cloudWorkerPay) {
          wpMap.remove('user_id');
          if (wpMap['date'] != null) {
            wpMap['date'] = _normalizeDateStr(wpMap['date']);
          }
          final workerId = wpMap['worker_id'] as int?;
          if (workerId == null || !await _rowExists(db, DatabaseTables.tableWorkers, workerId)) continue;
          try {
            await _safeUpsertRow(db, DatabaseTables.tableWorkerPayments, wpMap, columnCache: tableColumnsCache);
          } catch (_) {}
        }
      }

      final cloudKatai = await fetchCloudTable('machine_katai');
      if (cloudKatai != null) {
        for (final kMap in cloudKatai) {
          kMap.remove('user_id');
          if (kMap['date'] != null) {
            kMap['date'] = _normalizeDateStr(kMap['date']);
          }
          final workerId = kMap['worker_id'] as int?;
          if (workerId == null || !await _rowExists(db, DatabaseTables.tableWorkers, workerId)) continue;
          try {
            await _safeUpsertRow(db, DatabaseTables.tableMachineKataiEntries, kMap, columnCache: tableColumnsCache);
          } catch (_) {}
        }
      }

      // 5. Mirror explicit deleted archive tables (`deleted_parties`, `deleted_documents`, `deleted_catalog_items`, `deleted_workers`)
      Future<List<int>> fetchDeletedIds(String delTable) async {
        try {
          final r = await client
              .get(
                Uri.parse('$supabaseUrl/rest/v1/$delTable?user_id=eq.$userKey&select=id'),
                headers: headers,
              )
              .timeout(const Duration(seconds: 6));
          if (r.statusCode == 200) {
            return (jsonDecode(r.body) as List).map((e) => e['id'] as int).toList();
          }
        } catch (_) {}
        return [];
      }

      final delPartyIds = await fetchDeletedIds('deleted_parties');
      for (final pid in delPartyIds) {
        await db.update(DatabaseTables.tableParties, {'is_archived': 1}, where: 'id = ?', whereArgs: [pid]);
      }

      final delDocIds = await fetchDeletedIds('deleted_documents');
      for (final did in delDocIds) {
        await db.update(DatabaseTables.tableDocuments, {'is_cancelled': 1}, where: 'id = ?', whereArgs: [did]);
      }

      final delCatIds = await fetchDeletedIds('deleted_catalog_items');
      for (final cid in delCatIds) {
        await db.update(DatabaseTables.tableInventoryItems, {'is_active': 0}, where: 'id = ?', whereArgs: [cid]);
      }

      final delWorkerIds = await fetchDeletedIds('deleted_workers');
      for (final wid in delWorkerIds) {
        await db.update(DatabaseTables.tableWorkers, {'is_active': 0}, where: 'id = ?', whereArgs: [wid]);
      }

      await _dbHelper.repairAndSyncBalances(db);

      return SupabaseSyncResult(
        success: true,
        message: '✅ डेटाबेस से ताज़ा डेटा अपडेट हो गया!',
        billsSynced: restoredBills,
        partiesSynced: restoredParties,
        catalogSynced: restoredCatalog,
        workersSynced: restoredWorkers,
        transactionsSynced: restoredTxs,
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
