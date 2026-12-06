import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import '../core/database/database_helper.dart';
import '../core/database/database_tables.dart';
import '../models/party.dart';
import '../services/audit_service.dart';
import '../services/realtime_session_service.dart';
import '../services/supabase_service.dart';

class PartyRepository {
  final DatabaseHelper _dbHelper;

  PartyRepository({DatabaseHelper? dbHelper}) : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  Future<int> insertParty(Party party) async {
    final db = await _dbHelper.database;
    final id = await db.insert(
      DatabaseTables.tableParties,
      party.toMap(),
      conflictAlgorithm: ConflictAlgorithm.abort,
    );
    await recalculatePartyBalance(id);
    await AuditService.instance.log(
      entityType: 'PARTY',
      entityId: id,
      action: 'CREATE',
      details: 'Added ${party.type}: ${party.name}',
    );
    SupabaseService().pushSingleParty(party.copyWith(id: id).toMap(), id).catchError((_) => false);
    return id;
  }

  Future<int> updateParty(Party party) async {
    final db = await _dbHelper.database;
    final count = await db.update(
      DatabaseTables.tableParties,
      party.toMap(),
      where: 'id = ?',
      whereArgs: [party.id],
    );
    if (party.id != null) {
      await recalculatePartyBalance(party.id!);
      await AuditService.instance.log(
        entityType: 'PARTY',
        entityId: party.id,
        action: 'UPDATE',
        details: 'Updated ${party.name}',
      );
      SupabaseService().pushSingleParty(party.toMap(), party.id!).catchError((_) => false);
    }
    return count;
  }

  Future<Party?> getPartyById(int id) async {
    final db = await _dbHelper.database;
    final results = await db.query(
      DatabaseTables.tableParties,
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (results.isEmpty) return null;
    return Party.fromMap(results.first);
  }

  Future<List<Party>> getAllParties({
    String? type,
    String? searchQuery,
    bool includeArchived = false,
  }) async {
    final db = await _dbHelper.database;
    String whereClause = includeArchived ? '1=1' : 'is_archived = 0';
    final List<dynamic> whereArgs = [];

    if (type != null && type != 'all') {
      if (type == 'customer') {
        whereClause += ' AND (type IN ("customer", "wholesaler", "retailer", "both"))';
      } else if (type == 'supplier') {
        whereClause += ' AND (type IN ("supplier", "manufacturer", "material", "both"))';
      } else {
        whereClause += ' AND (type = ? OR type = "both")';
        whereArgs.add(type);
      }
    }

    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      whereClause += ' AND (name LIKE ? OR phone LIKE ?)';
      whereArgs.add('%${searchQuery.trim()}%');
      whereArgs.add('%${searchQuery.trim()}%');
    }

    final results = await db.query(
      DatabaseTables.tableParties,
      where: whereClause,
      whereArgs: whereArgs.isNotEmpty ? whereArgs : null,
      orderBy: 'name ASC',
    );

    return results.map((m) => Party.fromMap(m)).toList();
  }

  /// Check whether party can be deleted (prevent accidental deletion if transactions or bills exist)
  Future<bool> canDeleteParty(int partyId) async {
    final db = await _dbHelper.database;
    final docCount = Sqflite.firstIntValue(await db.rawQuery(
      'SELECT COUNT(*) FROM ${DatabaseTables.tableDocuments} WHERE party_id = ?',
      [partyId],
    )) ?? 0;

    final txCount = Sqflite.firstIntValue(await db.rawQuery(
      'SELECT COUNT(*) FROM ${DatabaseTables.tableTransactions} WHERE party_id = ?',
      [partyId],
    )) ?? 0;

    return docCount == 0 && txCount == 0;
  }

  /// Delete or archive party with automatic Recycle Bin & Supabase archive
  Future<bool> deleteParty(int partyId) async {
    final db = await _dbHelper.database;
    final party = await getPartyById(partyId);

    // Save to local deleted_records (Recycle Bin)
    if (party != null) {
      await db.insert(
        DatabaseTables.tableDeletedRecords,
        {
          'entity_type': 'party',
          'entity_id': partyId,
          'title': party.name,
          'subtitle': party.phone ?? party.address ?? '',
          'details_json': jsonEncode(party.toMap()),
          'deleted_at': DateTime.now().toIso8601String(),
          'is_restored': 0,
        },
      );

      // Archive in Supabase "deleted_records" table with 🔴 DELETED indicator!
      SupabaseService().archiveDeletedRecord(
        entityType: 'party',
        entityId: partyId,
        title: party.name,
        subtitle: party.phone ?? party.address,
        data: party.toMap(),
      ).catchError((_) => false);
    }

    final canDelete = await canDeleteParty(partyId);
    if (!canDelete) {
      // Soft-delete by archiving
      await db.update(
        DatabaseTables.tableParties,
        {'is_archived': 1, 'updated_at': DateTime.now().toIso8601String()},
        where: 'id = ?',
        whereArgs: [partyId],
      );
      await AuditService.instance.log(
        entityType: 'PARTY',
        entityId: partyId,
        action: 'DELETE',
        details: 'Archived party #$partyId (bills/payments exist)',
      );
      return false; // Indicating archived rather than permanently removed
    }

    await db.delete(
      DatabaseTables.tableParties,
      where: 'id = ?',
      whereArgs: [partyId],
    );
    await AuditService.instance.log(
      entityType: 'PARTY',
      entityId: partyId,
      action: 'DELETE',
      details: 'Permanently deleted party #$partyId',
    );
    return true;
  }

  /// Restore party from Recycle Bin
  Future<bool> restorePartyFromTrash(int recordId) async {
    final db = await _dbHelper.database;
    final res = await db.query(
      DatabaseTables.tableDeletedRecords,
      where: 'id = ?',
      whereArgs: [recordId],
    );
    if (res.isEmpty) return false;
    final row = res.first;
    final entityId = row['entity_id'] as int;
    final jsonStr = row['details_json'] as String;
    final data = jsonDecode(jsonStr) as Map<String, dynamic>;

    final existing = await getPartyById(entityId);
    int restoredId;
    if (existing != null) {
      await db.update(
        DatabaseTables.tableParties,
        {'is_archived': 0, 'updated_at': DateTime.now().toIso8601String()},
        where: 'id = ?',
        whereArgs: [entityId],
      );
      await recalculatePartyBalance(entityId);
      restoredId = entityId;
    } else {
      data.remove('id');
      data['is_archived'] = 0;
      restoredId = await insertParty(Party.fromMap(data));
    }

    await db.update(
      DatabaseTables.tableDeletedRecords,
      {'is_restored': 1},
      where: 'id = ?',
      whereArgs: [recordId],
    );

    final partyObj = await getPartyById(restoredId);
    if (partyObj != null) {
      SupabaseService().restoreCloudRecord(
        entityType: 'party',
        entityId: entityId,
        activeData: partyObj.toMap(),
      ).catchError((_) => false);
    }
    return restoredId > 0;
  }

  /// Recalculates live party balance based on opening balance, bills, and payments
  Future<int> recalculatePartyBalance(int partyId) async {
    final db = await _dbHelper.database;
    final partyMap = await getPartyById(partyId);
    if (partyMap == null) return 0;

    // Base opening balance (positive for receivable, negative for payable)
    int baseBalance = partyMap.balanceType == 'receivable'
        ? partyMap.openingBalancePaise
        : -partyMap.openingBalancePaise;

    // Total outward bills & unconverted delivery challans (excludes converted challans & cancelled)
    final billTotalResult = await db.rawQuery('''
      SELECT SUM(grand_total_paise) as total
      FROM ${DatabaseTables.tableDocuments}
      WHERE party_id = ? AND ${DatabaseTables.activeOutwardDocsWhere()} AND is_cancelled = 0
    ''', [partyId]);
    final billedSales = (billTotalResult.first['total'] as num?)?.toInt() ?? 0;

    // Total inward purchase bills & unconverted Kacha Maal challans (increases payable)
    final purchaseTotalResult = await db.rawQuery('''
      SELECT SUM(grand_total_paise) as total
      FROM ${DatabaseTables.tableDocuments}
      WHERE party_id = ? AND ${DatabaseTables.activeInwardDocsWhere()} AND is_cancelled = 0
    ''', [partyId]);
    final billedPurchases = (purchaseTotalResult.first['total'] as num?)?.toInt() ?? 0;

    // Total customer receipts
    final receiptsResult = await db.rawQuery('''
      SELECT SUM(amount_paise) as total
      FROM ${DatabaseTables.tableTransactions}
      WHERE party_id = ? AND transaction_type = 'customer_receipt'
    ''', [partyId]);
    final receipts = (receiptsResult.first['total'] as num?)?.toInt() ?? 0;

    // Total supplier payments made by us (reduces payable)
    final supplierPaymentsResult = await db.rawQuery('''
      SELECT SUM(amount_paise) as total
      FROM ${DatabaseTables.tableTransactions}
      WHERE party_id = ? AND transaction_type = 'supplier_payment'
    ''', [partyId]);
    final supplierPayments = (supplierPaymentsResult.first['total'] as num?)?.toInt() ?? 0;

    // Net balance: positive = business has to collect (Receivable), negative = business has to pay (Payable)
    final netBalance = baseBalance + billedSales - receipts - billedPurchases + supplierPayments;

    await db.update(
      DatabaseTables.tableParties,
      {
        'current_balance_paise': netBalance,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [partyId],
    );

    final updatedParty = await getPartyById(partyId);
    if (updatedParty != null) {
      SupabaseService().pushSingleParty(updatedParty.toMap(), partyId).catchError((_) => false);
    }

    RealtimeSessionService.instance.notifyLocalMutation();
    return netBalance;
  }

  /// Get party ledger entries in chronological order
  Future<List<Map<String, dynamic>>> getPartyLedger(int partyId) async {
    final db = await _dbHelper.database;
    final party = await getPartyById(partyId);
    if (party == null) return [];

    final List<Map<String, dynamic>> ledger = [];

    // 1. Opening Balance entry (always sorted first via sort_rank = 0)
    if (party.openingBalancePaise > 0) {
      ledger.add({
        'date': party.createdAt,
        'sort_rank': 0,
        'sort_id': 0,
        'description': 'Opening Balance (${party.balanceType.toUpperCase()})',
        'type': party.balanceType == 'receivable' ? 'debit' : 'credit',
        'debit_paise': party.balanceType == 'receivable' ? party.openingBalancePaise : 0,
        'credit_paise': party.balanceType == 'payable' ? party.openingBalancePaise : 0,
        'ref_doc': 'OPENING',
      });
    }

    // 2. Documents (Bills & Challans)
    final docs = await db.query(
      DatabaseTables.tableDocuments,
      where: 'party_id = ? AND is_cancelled = 0',
      whereArgs: [partyId],
      orderBy: 'doc_date ASC, id ASC',
    );
    final convertedRows = await db.rawQuery('''
      SELECT original_challan_id FROM ${DatabaseTables.tableDocuments}
      WHERE party_id = ? AND original_challan_id IS NOT NULL AND is_cancelled = 0
    ''', [partyId]);
    final convertedChallanIds = convertedRows
        .map((r) => (r['original_challan_id'] as num?)?.toInt())
        .whereType<int>()
        .toSet();

    for (final doc in docs) {
      final docId = (doc['id'] as num?)?.toInt() ?? 0;
      final docType = doc['doc_type'] as String;
      final docNum = doc['doc_number'] as String;
      final total = (doc['grand_total_paise'] as num).toInt();
      final date = doc['doc_date'] as String;

      if (docType == 'challan') {
        final notes = doc['notes'] as String? ?? '';
        final tradeType = (doc['trade_type'] as String?) ?? 'sale';
        final isPurchaseChallan = tradeType == 'purchase';
        final isConverted = notes.contains('[Converted to') ||
            (docId > 0 && convertedChallanIds.contains(docId));
        final paidAmt = (doc['paid_amount_paise'] as num?)?.toInt() ?? 0;
        final remAmt = (doc['remaining_balance_paise'] as num?)?.toInt() ?? total;
        ledger.add({
          'id': docId,
          'sort_rank': 1,
          'sort_id': docId,
          'date': date,
          'description': isPurchaseChallan
              ? (isConverted ? 'Kacha Maal Challan (Converted): $docNum' : 'Kacha Maal Challan (In): $docNum')
              : (isConverted ? 'Lace / Wholeseller Challan (Converted): $docNum' : 'Lace / Wholeseller Challan: $docNum'),
          'type': isConverted ? 'challan_converted' : (isPurchaseChallan ? 'credit' : 'debit'),
          'debit_paise': (isConverted || isPurchaseChallan) ? 0 : total,
          'credit_paise': (!isConverted && isPurchaseChallan) ? total : 0,
          'challan_amount_paise': total,
          'paid_amount_paise': paidAmt,
          'remaining_balance_paise': isConverted ? 0 : remAmt,
          'payment_status': doc['payment_status'] as String? ?? 'unpaid',
          'ref_doc': docNum,
          'trade_type': tradeType,
          'is_challan': true,
          'is_converted': isConverted,
        });
      } else if (docType == 'purchase_bill') {
        // Purchase bill increases payable (Credit in party ledger)
        ledger.add({
          'id': docId,
          'sort_rank': 1,
          'sort_id': docId,
          'date': date,
          'description': 'Purchase Bill #$docNum',
          'type': 'credit',
          'debit_paise': 0,
          'credit_paise': total,
          'ref_doc': docNum,
        });
      } else {
        // Sales bill increases receivable (Debit to party ledger)
        ledger.add({
          'id': docId,
          'sort_rank': 1,
          'sort_id': docId,
          'date': date,
          'description': docType == 'kaccha_bill' ? 'Kaccha Bill #$docNum' : 'Tax Invoice #$docNum',
          'type': 'debit',
          'debit_paise': total,
          'credit_paise': 0,
          'ref_doc': docNum,
        });
      }
    }

    // 3. Transactions (Receipts, Payments, Expenses/Income linked to party)
    final txs = await db.rawQuery('''
      SELECT t.*, d.doc_number as related_doc_number
      FROM ${DatabaseTables.tableTransactions} t
      LEFT JOIN ${DatabaseTables.tableDocuments} d ON t.related_doc_id = d.id
      WHERE t.party_id = ?
      ORDER BY t.transaction_date ASC, t.id ASC
    ''', [partyId]);

    for (final tx in txs) {
      final txId = (tx['id'] as num?)?.toInt() ?? 0;
      final txType = tx['transaction_type'] as String;
      final amount = (tx['amount_paise'] as num).toInt();
      final date = tx['transaction_date'] as String;
      final method = (tx['payment_method'] as String).toUpperCase();
      final relDocNum = tx['related_doc_number'] as String?;
      final ref = tx['reference_number'] as String?;
      final refTag = relDocNum != null && relDocNum.isNotEmpty
          ? '• #$relDocNum'
          : (ref != null && ref.isNotEmpty ? 'Ref: $ref' : '');

      if (txType == 'customer_receipt' || txType == 'other_income') {
        ledger.add({
          'id': txId,
          'sort_rank': 2,
          'sort_id': txId,
          'date': date,
          'description': 'Payment Received [$method] $refTag'.trim(),
          'type': 'credit',
          'debit_paise': 0,
          'credit_paise': amount,
          'ref_doc': relDocNum ?? ref ?? 'RECEIPT',
        });
      } else if (txType == 'supplier_payment' || txType == 'expense') {
        ledger.add({
          'id': txId,
          'sort_rank': 2,
          'sort_id': txId,
          'date': date,
          'description': 'Payment Made [$method] $refTag'.trim(),
          'type': 'debit',
          'debit_paise': amount,
          'credit_paise': 0,
          'ref_doc': relDocNum ?? ref ?? 'PAYMENT',
        });
      }
    }

    // Sort all entries deterministically: Opening first, then YYYY-MM-DD, docs before txs, then ID
    ledger.sort((a, b) {
      final rankA = a['sort_rank'] as int? ?? 1;
      final rankB = b['sort_rank'] as int? ?? 1;
      if (rankA == 0 && rankB != 0) return -1;
      if (rankB == 0 && rankA != 0) return 1;

      final dateA = (a['date'] as String);
      final dateB = (b['date'] as String);
      final keyA = dateA.length >= 10 ? dateA.substring(0, 10) : dateA;
      final keyB = dateB.length >= 10 ? dateB.substring(0, 10) : dateB;
      final dateCmp = keyA.compareTo(keyB);
      if (dateCmp != 0) return dateCmp;

      final rankCmp = rankA.compareTo(rankB);
      if (rankCmp != 0) return rankCmp;

      return (a['sort_id'] as int? ?? 0).compareTo(b['sort_id'] as int? ?? 0);
    });

    // Calculate running balance
    int running = 0;
    for (final item in ledger) {
      if (item['is_converted'] == true) {
        item['running_balance_paise'] = running;
        continue;
      }
      final debit = item['debit_paise'] as int;
      final credit = item['credit_paise'] as int;
      running += (debit - credit);
      item['running_balance_paise'] = running;
    }

    return ledger;
  }

  /// Summary statistics for the Parties & Khata Module Dashboard
  Future<Map<String, dynamic>> getPartySummaryStats() async {
    final db = await _dbHelper.database;
    final parties = await db.rawQuery('''
      SELECT p.id, ${DatabaseTables.livePartyBalanceExpr('p')} AS live_balance_paise
      FROM ${DatabaseTables.tableParties} p
      WHERE p.is_archived = 0
    ''');

    int receivablePaise = 0;
    int payablePaise = 0;
    int count = parties.length;
    int receivablePartiesCount = 0;
    int payablePartiesCount = 0;
    int settledPartiesCount = 0;

    for (final p in parties) {
      final bal = (p['live_balance_paise'] as num?)?.toInt() ?? 0;
      if (bal > 0) {
        receivablePaise += bal;
        receivablePartiesCount++;
      } else if (bal < 0) {
        payablePaise += bal.abs();
        payablePartiesCount++;
      } else {
        settledPartiesCount++;
      }
    }

    // Overdue count from unpaid/partial documents past due date
    final now = DateTime.now().toIso8601String().substring(0, 10);
    final overdueResult = await db.rawQuery('''
      SELECT COUNT(DISTINCT d.party_id) as overdue_count
      FROM ${DatabaseTables.tableDocuments} d
      JOIN ${DatabaseTables.tableParties} p ON p.id = d.party_id
      WHERE p.is_archived = 0
        AND ${DatabaseTables.activeOutwardDocsWhere('d')}
        AND d.remaining_balance_paise > 0
        AND d.is_cancelled = 0
        AND d.due_date IS NOT NULL
        AND SUBSTR(d.due_date, 1, 10) < ?
    ''', [now]);

    final overduePartiesCount = (overdueResult.first['overdue_count'] as num?)?.toInt() ?? 0;

    return {
      'totalParties': count,
      'receivableRupees': receivablePaise / 100.0,
      'payableRupees': payablePaise / 100.0,
      'overduePartiesCount': overduePartiesCount,
      'receivablePartiesCount': receivablePartiesCount,
      'payablePartiesCount': payablePartiesCount,
      'settledPartiesCount': settledPartiesCount,
    };
  }
}
