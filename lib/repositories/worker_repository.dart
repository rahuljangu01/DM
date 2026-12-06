import 'package:sqflite/sqflite.dart';
import '../core/database/database_helper.dart';
import '../core/database/database_tables.dart';
import '../models/worker.dart';
import '../models/worker_attendance.dart';
import '../models/machine_katai_entry.dart';
import '../models/worker_payment.dart';
import '../services/audit_service.dart';
import '../services/realtime_session_service.dart';
import '../services/supabase_service.dart';

class WorkerRepository {
  final DatabaseHelper _dbHelper;

  WorkerRepository({DatabaseHelper? dbHelper}) : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  // =========================================================================
  // 1. WORKERS CRUD
  // =========================================================================

  Future<int> insertWorker(Worker worker) async {
    final db = await _dbHelper.database;
    final id = await db.insert(
      DatabaseTables.tableWorkers,
      worker.toMap(),
      conflictAlgorithm: ConflictAlgorithm.abort,
    );
    await AuditService.instance.log(
      entityType: 'WORKER',
      entityId: id,
      action: 'CREATE',
      details: 'Added Karigar/Operator: ${worker.name} (Machine: ${worker.machineNumber ?? "General"})',
    );
    final wData = worker.toMap();
    wData['id'] = id;
    SupabaseService().pushSingleRecord(collection: 'workers', id: id.toString(), data: wData).catchError((_) => false);
    return id;
  }

  Future<int> updateWorker(Worker worker) async {
    final db = await _dbHelper.database;
    final count = await db.update(
      DatabaseTables.tableWorkers,
      worker.toMap(),
      where: 'id = ?',
      whereArgs: [worker.id],
    );
    if (worker.id != null) {
      await recalculateWorkerBalance(worker.id!);
      await AuditService.instance.log(
        entityType: 'WORKER',
        entityId: worker.id,
        action: 'UPDATE',
        details: 'Updated Karigar: ${worker.name}',
      );
      SupabaseService().pushSingleRecord(collection: 'workers', id: worker.id.toString(), data: worker.toMap()).catchError((_) => false);
    }
    return count;
  }

  Future<int> deleteWorker(int id) async {
    final worker = await getWorkerById(id);
    if (worker != null) {
      SupabaseService().archiveDeletedRecord(
        entityType: 'worker',
        entityId: id,
        title: worker.name,
        subtitle: worker.phone,
        data: worker.toMap(),
      ).catchError((_) => false);
    }

    final db = await _dbHelper.database;
    // Soft delete by setting is_active = 0
    final count = await db.update(
      DatabaseTables.tableWorkers,
      {'is_active': 0, 'updated_at': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [id],
    );
    await AuditService.instance.log(
      entityType: 'WORKER',
      entityId: id,
      action: 'DELETE',
      details: 'Deactivated Karigar ID: $id',
    );
    return count;
  }

  Future<Worker?> getWorkerById(int id) async {
    final db = await _dbHelper.database;
    final results = await db.query(
      DatabaseTables.tableWorkers,
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (results.isEmpty) return null;
    return Worker.fromMap(results.first);
  }

  Future<List<Worker>> getAllWorkers({bool onlyActive = true}) async {
    final db = await _dbHelper.database;
    final results = await db.query(
      DatabaseTables.tableWorkers,
      where: onlyActive ? 'is_active = 1' : null,
      orderBy: 'name ASC',
    );
    return results.map((m) => Worker.fromMap(m)).toList();
  }

  // =========================================================================
  // 2. ATTENDANCE OPERATIONS (हाजिरी)
  // =========================================================================

  Future<void> markAttendance({
    required int workerId,
    required String date,
    required String status,
    double? workedHours,
    double? leaveHours,
    double overtimeHours = 0.0,
    String? notes,
  }) async {
    final db = await _dbHelper.database;
    final defaultWorked = status == 'present' || status == 'overtime'
        ? 12.0
        : (status == 'half_day' ? 6.0 : 0.0);
    final defaultLeave = status == 'present' || status == 'overtime'
        ? 0.0
        : (status == 'half_day' ? 6.0 : 12.0);

    final finalWorked = workedHours ?? defaultWorked;
    final finalLeave = leaveHours ?? defaultLeave;

    final normalizedDate = date.trim().length >= 10 && RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(date.trim())
        ? date.trim().substring(0, 10)
        : date.trim();

    // Check if attendance already recorded for this worker on this date
    final existing = await db.query(
      DatabaseTables.tableWorkerAttendance,
      where: 'worker_id = ? AND date = ?',
      whereArgs: [workerId, normalizedDate],
      limit: 1,
    );

    final nowIso = DateTime.now().toIso8601String();
    int recordId;
    String createdAt = nowIso;

    if (existing.isNotEmpty) {
      recordId = existing.first['id'] as int;
      createdAt = existing.first['created_at'] as String? ?? nowIso;
      await db.update(
        DatabaseTables.tableWorkerAttendance,
        {
          'status': status,
          'worked_hours': finalWorked,
          'leave_hours': finalLeave,
          'overtime_hours': overtimeHours,
          'notes': notes,
        },
        where: 'id = ?',
        whereArgs: [recordId],
      );
    } else {
      recordId = await db.insert(
        DatabaseTables.tableWorkerAttendance,
        {
          'worker_id': workerId,
          'date': normalizedDate,
          'status': status,
          'worked_hours': finalWorked,
          'leave_hours': finalLeave,
          'overtime_hours': overtimeHours,
          'notes': notes,
          'created_at': nowIso,
        },
      );
    }

    await recalculateWorkerBalance(workerId);

    final attData = {
      'id': recordId,
      'worker_id': workerId,
      'date': normalizedDate,
      'status': status,
      'worked_hours': finalWorked,
      'leave_hours': finalLeave,
      'overtime_hours': overtimeHours,
      'notes': notes,
      'created_at': createdAt,
    };
    SupabaseService()
        .pushSingleRecord(
          collection: 'worker_attendance',
          id: recordId.toString(),
          data: attData,
        )
        .catchError((_) => false);
  }

  Future<List<WorkerAttendance>> getAttendanceForDate(String date) async {
    final db = await _dbHelper.database;
    final results = await db.rawQuery('''
      SELECT a.*, w.name as worker_name 
      FROM ${DatabaseTables.tableWorkerAttendance} a
      JOIN ${DatabaseTables.tableWorkers} w ON a.worker_id = w.id
      WHERE a.date = ? AND w.is_active = 1
      ORDER BY w.name ASC
    ''', [date]);

    return results.map((m) => WorkerAttendance.fromMap(m)).toList();
  }

  Future<Map<String, int>> getAttendanceSummary(String date) async {
    final db = await _dbHelper.database;
    final results = await db.rawQuery('''
      SELECT a.status, COUNT(*) as count
      FROM ${DatabaseTables.tableWorkerAttendance} a
      JOIN ${DatabaseTables.tableWorkers} w ON a.worker_id = w.id
      WHERE a.date = ? AND w.is_active = 1
      GROUP BY a.status
    ''', [date]);

    int present = 0;
    int absent = 0;
    int halfDay = 0;
    int overtime = 0;

    for (final row in results) {
      final st = row['status'] as String?;
      final cnt = (row['count'] as num?)?.toInt() ?? 0;
      if (st == 'present') present = cnt;
      if (st == 'absent') absent = cnt;
      if (st == 'half_day') halfDay = cnt;
      if (st == 'overtime') overtime = cnt;
    }

    return {
      'present': present,
      'absent': absent,
      'half_day': halfDay,
      'overtime': overtime,
      'total': present + absent + halfDay + overtime,
    };
  }

  /// Same-day Katai summary map grouped by worker_id for a given date.
  /// Used in daily attendance list to display production alongside P/A/H.
  Future<Map<int, Map<String, dynamic>>> getDailyKataiSummaryByWorker(String date) async {
    final db = await _dbHelper.database;
    final results = await db.rawQuery('''
      SELECT 
        worker_id,
        COUNT(*) as entries_count,
        COALESCE(SUM(quantity), 0) as total_qty,
        COALESCE(SUM(total_amount_paise), 0) as total_paise
      FROM ${DatabaseTables.tableMachineKataiEntries}
      WHERE date = ?
      GROUP BY worker_id
    ''', [date]);

    final map = <int, Map<String, dynamic>>{};
    for (final row in results) {
      final wid = (row['worker_id'] as num?)?.toInt();
      if (wid != null) {
        map[wid] = {
          'entriesCount': (row['entries_count'] as num?)?.toInt() ?? 0,
          'totalQty': (row['total_qty'] as num?)?.toDouble() ?? 0.0,
          'totalPaise': (row['total_paise'] as num?)?.toInt() ?? 0,
        };
      }
    }
    return map;
  }

  // =========================================================================
  // 3. MACHINE KATAI PRODUCTION (मशीन कटाई व उत्पादन)
  // =========================================================================

  Future<int> insertKataiEntry(MachineKataiEntry entry) async {
    final db = await _dbHelper.database;
    final id = await db.insert(
      DatabaseTables.tableMachineKataiEntries,
      entry.toMap(),
    );
    await recalculateWorkerBalance(entry.workerId);
    await AuditService.instance.log(
      entityType: 'KATAI',
      entityId: id,
      action: 'CREATE',
      details: 'Recorded ${entry.quantity}m on ${entry.machineNumber} (₹ ${(entry.totalAmountPaise / 100).toStringAsFixed(2)})',
    );
    final kData = entry.toMap();
    kData['id'] = id;
    SupabaseService().pushSingleRecord(collection: 'machine_katai', id: id.toString(), data: kData).catchError((_) => false);
    return id;
  }

  Future<int> deleteKataiEntry(int id) async {
    final db = await _dbHelper.database;
    final entryRow = await db.query(
      DatabaseTables.tableMachineKataiEntries,
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (entryRow.isEmpty) return 0;
    final workerId = entryRow.first['worker_id'] as int;

    final count = await db.delete(
      DatabaseTables.tableMachineKataiEntries,
      where: 'id = ?',
      whereArgs: [id],
    );
    SupabaseService().deleteCloudRow(table: 'machine_katai', id: id).catchError((_) => false);
    await recalculateWorkerBalance(workerId);
    return count;
  }

  Future<List<MachineKataiEntry>> getKataiEntries({
    String? date,
    String? machineNumber,
    int? workerId,
  }) async {
    final db = await _dbHelper.database;
    String whereClause = '1=1';
    final List<dynamic> whereArgs = [];

    if (date != null && date.isNotEmpty) {
      whereClause += ' AND k.date = ?';
      whereArgs.add(date);
    }
    if (machineNumber != null && machineNumber != 'all') {
      whereClause += ' AND k.machine_number = ?';
      whereArgs.add(machineNumber);
    }
    if (workerId != null) {
      whereClause += ' AND k.worker_id = ?';
      whereArgs.add(workerId);
    }

    final results = await db.rawQuery('''
      SELECT k.*, w.name as worker_name
      FROM ${DatabaseTables.tableMachineKataiEntries} k
      LEFT JOIN ${DatabaseTables.tableWorkers} w ON k.worker_id = w.id
      WHERE $whereClause
      ORDER BY k.date DESC, k.id DESC
    ''', whereArgs);

    return results.map((m) => MachineKataiEntry.fromMap(m)).toList();
  }

  Future<List<String>> getDistinctMachines() async {
    final db = await _dbHelper.database;
    final results = await db.rawQuery('''
      SELECT DISTINCT machine_number FROM ${DatabaseTables.tableMachineKataiEntries}
      UNION
      SELECT DISTINCT machine_number FROM ${DatabaseTables.tableWorkers}
      WHERE machine_number IS NOT NULL AND machine_number != ''
      ORDER BY machine_number ASC
    ''');

    final set = <String>{};
    for (final r in results) {
      final m = r['machine_number'] as String?;
      if (m != null && m.trim().isNotEmpty) set.add(m.trim());
    }
    if (set.isEmpty) {
      return ['Machine 1', 'Machine 2', 'Machine 3', 'Multihead #1'];
    }
    return set.toList();
  }

  // =========================================================================
  // 4. PAYMENTS & WAGE SETTLEMENTS (मजदूरी, उठाव / एडवांस)
  // =========================================================================

  Future<int> recordPayment(WorkerPayment payment) async {
    final db = await _dbHelper.database;
    final id = await db.insert(
      DatabaseTables.tableWorkerPayments,
      payment.toMap(),
    );
    await recalculateWorkerBalance(payment.workerId);
    final worker = await getWorkerById(payment.workerId);
    final workerLabel = worker?.name ?? 'Karigar #${payment.workerId}';
    final isAdv = payment.paymentType == 'advance' || payment.paymentType == 'kharcha_advance';
    final categoryLabel = isAdv ? 'कारीगर उठाव / एडवांस' : 'कारीगर मज़दूरी / वेतन';
    final txDate = payment.date.length >= 10 ? payment.date.substring(0, 10) : payment.date;
    final noteSuffix = (payment.notes != null && payment.notes!.trim().isNotEmpty)
        ? ' • ${payment.notes!.trim()}'
        : '';

    final txMap = <String, dynamic>{
      'transaction_date': txDate,
      'party_id': null,
      'transaction_type': 'expense',
      'amount_paise': payment.amountPaise,
      'payment_method': payment.paymentMethod,
      'reference_number': 'WP-$id',
      'related_doc_id': null,
      'expense_category': categoryLabel,
      'notes': '👷 $workerLabel$noteSuffix',
      'created_at': payment.createdAt,
    };
    final txId = await db.insert(DatabaseTables.tableTransactions, txMap);
    txMap['id'] = txId;
    SupabaseService().pushSingleRecord(collection: 'transactions', id: txId.toString(), data: txMap).catchError((_) => false);

    await AuditService.instance.log(
      entityType: 'WORKER_PAYMENT',
      entityId: id,
      action: 'CREATE',
      details: '${payment.paymentType}: ₹ ${(payment.amountPaise / 100).toStringAsFixed(2)} to $workerLabel',
    );
    final pData = payment.toMap();
    pData['id'] = id;
    SupabaseService().pushSingleRecord(collection: 'worker_payments', id: id.toString(), data: pData).catchError((_) => false);
    RealtimeSessionService.instance.notifyLocalMutation();
    return id;
  }

  Future<int> deletePayment(int id) async {
    final db = await _dbHelper.database;
    final row = await db.query(DatabaseTables.tableWorkerPayments, where: 'id = ?', whereArgs: [id], limit: 1);
    if (row.isEmpty) return 0;
    final workerId = row.first['worker_id'] as int;

    final linkedTxs = await db.query(
      DatabaseTables.tableTransactions,
      columns: ['id'],
      where: 'reference_number = ?',
      whereArgs: ['WP-$id'],
    );
    for (final txRow in linkedTxs) {
      final tid = txRow['id'] as int;
      await db.delete(DatabaseTables.tableTransactions, where: 'id = ?', whereArgs: [tid]);
      SupabaseService().deleteCloudRow(table: 'transactions', id: tid).catchError((_) => false);
    }

    final count = await db.delete(DatabaseTables.tableWorkerPayments, where: 'id = ?', whereArgs: [id]);
    SupabaseService().deleteCloudRow(table: 'worker_payments', id: id).catchError((_) => false);
    await recalculateWorkerBalance(workerId);
    RealtimeSessionService.instance.notifyLocalMutation();
    return count;
  }

  Future<List<WorkerPayment>> getWorkerPayments(int workerId, {String? startDate, String? endDate}) async {
    final db = await _dbHelper.database;
    String whereClause = 'p.worker_id = ?';
    final List<dynamic> whereArgs = [workerId];

    if (startDate != null && startDate.isNotEmpty) {
      whereClause += ' AND p.date >= ?';
      whereArgs.add(startDate);
    }
    if (endDate != null && endDate.isNotEmpty) {
      whereClause += ' AND p.date <= ?';
      whereArgs.add(endDate);
    }

    final results = await db.rawQuery('''
      SELECT p.*, w.name as worker_name
      FROM ${DatabaseTables.tableWorkerPayments} p
      LEFT JOIN ${DatabaseTables.tableWorkers} w ON p.worker_id = w.id
      WHERE $whereClause
      ORDER BY p.date DESC, p.id DESC
    ''', whereArgs);

    return results.map((m) => WorkerPayment.fromMap(m)).toList();
  }

  Future<Map<String, dynamic>> getWorkerWageSummary(int workerId, {String? startDate, String? endDate}) async {
    final db = await _dbHelper.database;

    // 1. Katai Earnings
    String kataiWhere = 'worker_id = ?';
    final List<dynamic> kataiArgs = [workerId];
    if (startDate != null) {
      kataiWhere += ' AND date >= ?';
      kataiArgs.add(startDate);
    }
    if (endDate != null) {
      kataiWhere += ' AND date <= ?';
      kataiArgs.add(endDate);
    }

    final kataiRes = await db.rawQuery('''
      SELECT COALESCE(SUM(quantity), 0) as total_qty, COALESCE(SUM(total_amount_paise), 0) as total_paise
      FROM ${DatabaseTables.tableMachineKataiEntries}
      WHERE $kataiWhere
    ''', kataiArgs);

    final totalKataiMeters = (kataiRes.first['total_qty'] as num?)?.toDouble() ?? 0.0;
    final totalKataiPaise = (kataiRes.first['total_paise'] as num?)?.toInt() ?? 0;

    // 2. Attendance count
    String attWhere = 'worker_id = ?';
    final List<dynamic> attArgs = [workerId];
    if (startDate != null) {
      attWhere += ' AND date >= ?';
      attArgs.add(startDate);
    }
    if (endDate != null) {
      attWhere += ' AND date <= ?';
      attArgs.add(endDate);
    }

    final attRes = await db.rawQuery('''
      SELECT 
        COALESCE(SUM(CASE WHEN status = 'present' OR status = 'overtime' THEN 1 ELSE 0 END), 0) as present_days,
        COALESCE(SUM(CASE WHEN status = 'half_day' THEN 0.5 ELSE 0 END), 0) as half_days,
        COALESCE(SUM(overtime_hours), 0) as total_ot
      FROM ${DatabaseTables.tableWorkerAttendance}
      WHERE $attWhere
    ''', attArgs);

    final presentDays = (attRes.first['present_days'] as num?)?.toInt() ?? 0;
    final halfDays = (attRes.first['half_days'] as num?)?.toDouble() ?? 0.0;
    final totalWorkedDays = presentDays + halfDays;
    final totalOtHours = (attRes.first['total_ot'] as num?)?.toDouble() ?? 0.0;

    // 3. Payments (Advances vs Wage settlements)
    String payWhere = 'worker_id = ?';
    final List<dynamic> payArgs = [workerId];
    if (startDate != null) {
      payWhere += ' AND date >= ?';
      payArgs.add(startDate);
    }
    if (endDate != null) {
      payWhere += ' AND date <= ?';
      payArgs.add(endDate);
    }

    final payRes = await db.rawQuery('''
      SELECT 
        COALESCE(SUM(CASE WHEN payment_type = 'advance' THEN amount_paise ELSE 0 END), 0) as total_advance,
        COALESCE(SUM(CASE WHEN payment_type = 'wage_payout' THEN amount_paise ELSE 0 END), 0) as total_wage_paid,
        COALESCE(SUM(CASE WHEN payment_type = 'bonus' THEN amount_paise ELSE 0 END), 0) as total_bonus
      FROM ${DatabaseTables.tableWorkerPayments}
      WHERE $payWhere
    ''', payArgs);

    final totalAdvancePaise = (payRes.first['total_advance'] as num?)?.toInt() ?? 0;
    final totalWagePaidPaise = (payRes.first['total_wage_paid'] as num?)?.toInt() ?? 0;
    final totalBonusPaise = (payRes.first['total_bonus'] as num?)?.toInt() ?? 0;

    // Worker's current balance (Monthly Salary base, less advances and payments)
    final worker = await getWorkerById(workerId);
    int earnedPaise = 0;
    if (worker != null) {
      if (worker.wageType == 'daily') {
        earnedPaise = (totalWorkedDays * worker.ratePaise).round();
      } else if (worker.wageType == 'katai_piece') {
        earnedPaise = totalKataiPaise;
      } else {
        // Monthly Salary base (मासिक वेतन)
        if (totalWorkedDays > 0) {
          earnedPaise = ((worker.ratePaise / 30.0) * totalWorkedDays).round();
        } else {
          earnedPaise = worker.ratePaise;
        }
      }
    }

    final netPayablePaise = earnedPaise + totalBonusPaise - totalAdvancePaise - totalWagePaidPaise;

    return {
      'totalKataiMeters': totalKataiMeters,
      'totalKataiPaise': totalKataiPaise,
      'totalWorkedDays': totalWorkedDays,
      'totalOtHours': totalOtHours,
      'totalAdvancePaise': totalAdvancePaise,
      'totalWagePaidPaise': totalWagePaidPaise,
      'totalBonusPaise': totalBonusPaise,
      'totalEarnedPaise': earnedPaise,
      'netPayablePaise': netPayablePaise,
    };
  }

  Future<void> recalculateWorkerBalance(int workerId) async {
    final summary = await getWorkerWageSummary(workerId);
    final netPayablePaise = summary['netPayablePaise'] as int;

    final db = await _dbHelper.database;
    await db.update(
      DatabaseTables.tableWorkers,
      {
        'current_balance_paise': netPayablePaise.abs(),
        'balance_type': netPayablePaise >= 0 ? 'payable' : 'advance',
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [workerId],
    );

    final updatedWorker = await getWorkerById(workerId);
    if (updatedWorker != null) {
      SupabaseService()
          .pushSingleRecord(
            collection: 'workers',
            id: workerId.toString(),
            data: updatedWorker.toMap(),
          )
          .catchError((_) => false);
    }
  }

  // =========================================================================
  // 5. COMPREHENSIVE KARIGAR REPORT (कारीगर समग्र हाजिरी व कटाई रिपोर्ट)
  // =========================================================================

  Future<Map<String, dynamic>> getWorkerComprehensiveReport({
    required int workerId,
    String? startDate,
    String? endDate,
  }) async {
    final db = await _dbHelper.database;
    final worker = await getWorkerById(workerId);

    // 1. Attendance records in date range
    String attWhere = 'a.worker_id = ?';
    final List<dynamic> attArgs = [workerId];
    if (startDate != null && startDate.isNotEmpty) {
      attWhere += ' AND a.date >= ?';
      attArgs.add(startDate);
    }
    if (endDate != null && endDate.isNotEmpty) {
      attWhere += ' AND a.date <= ?';
      attArgs.add(endDate);
    }

    final attRows = await db.rawQuery('''
      SELECT a.*, w.name as worker_name
      FROM ${DatabaseTables.tableWorkerAttendance} a
      JOIN ${DatabaseTables.tableWorkers} w ON a.worker_id = w.id
      WHERE $attWhere
      ORDER BY a.date ASC
    ''', attArgs);

    final attendanceList = attRows.map((m) => WorkerAttendance.fromMap(m)).toList();

    int presentDays = 0;
    int absentDays = 0;
    int halfDays = 0;
    double totalWorkedHours = 0.0;
    double totalLeaveHours = 0.0;
    double totalOtHours = 0.0;

    for (final att in attendanceList) {
      if (att.status == 'present' || att.status == 'overtime') {
        presentDays++;
      } else if (att.status == 'absent') {
        absentDays++;
      } else if (att.status == 'half_day') {
        halfDays++;
      }
      totalWorkedHours += att.workedHours;
      totalLeaveHours += att.leaveHours;
      totalOtHours += att.overtimeHours;
    }

    // 2. Katai Production records in date range
    String kataiWhere = 'k.worker_id = ?';
    final List<dynamic> kataiArgs = [workerId];
    if (startDate != null && startDate.isNotEmpty) {
      kataiWhere += ' AND k.date >= ?';
      kataiArgs.add(startDate);
    }
    if (endDate != null && endDate.isNotEmpty) {
      kataiWhere += ' AND k.date <= ?';
      kataiArgs.add(endDate);
    }

    final kataiRows = await db.rawQuery('''
      SELECT k.*, w.name as worker_name
      FROM ${DatabaseTables.tableMachineKataiEntries} k
      LEFT JOIN ${DatabaseTables.tableWorkers} w ON k.worker_id = w.id
      WHERE $kataiWhere
      ORDER BY k.date ASC, k.id ASC
    ''', kataiArgs);

    final kataiEntries = kataiRows.map((m) => MachineKataiEntry.fromMap(m)).toList();

    double totalKataiMeters = 0.0;
    int totalKataiPaise = 0;
    for (final k in kataiEntries) {
      totalKataiMeters += k.quantity;
      totalKataiPaise += k.totalAmountPaise;
    }

    // 3. Payment records in date range (Advances, Wage payouts, Bonuses)
    String payWhere = 'p.worker_id = ?';
    final List<dynamic> payArgs = [workerId];
    if (startDate != null && startDate.isNotEmpty) {
      payWhere += ' AND p.date >= ?';
      payArgs.add(startDate);
    }
    if (endDate != null && endDate.isNotEmpty) {
      payWhere += ' AND p.date <= ?';
      payArgs.add(endDate);
    }

    final payRows = await db.rawQuery('''
      SELECT p.*, w.name as worker_name
      FROM ${DatabaseTables.tableWorkerPayments} p
      LEFT JOIN ${DatabaseTables.tableWorkers} w ON p.worker_id = w.id
      WHERE $payWhere
      ORDER BY p.date ASC, p.id ASC
    ''', payArgs);

    final paymentsList = payRows.map((m) => WorkerPayment.fromMap(m)).toList();

    int totalAdvancePaise = 0;
    int totalWagePaidPaise = 0;
    int totalBonusPaise = 0;
    for (final p in paymentsList) {
      if (p.paymentType == 'advance') {
        totalAdvancePaise += p.amountPaise;
      } else if (p.paymentType == 'wage_payout') {
        totalWagePaidPaise += p.amountPaise;
      } else if (p.paymentType == 'bonus') {
        totalBonusPaise += p.amountPaise;
      }
    }

    // 4. Financial Calculations (Monthly Salary base, less advances and payments)
    int earnedPaise = 0;
    if (worker != null) {
      final totalWorkedDays = presentDays + (halfDays * 0.5);
      if (worker.wageType == 'daily') {
        earnedPaise = (totalWorkedDays * worker.ratePaise).round();
      } else if (worker.wageType == 'katai_piece') {
        earnedPaise = totalKataiPaise;
      } else {
        // Monthly Salary (मासिक पगार)
        if (totalWorkedDays > 0) {
          earnedPaise = ((worker.ratePaise / 30.0) * totalWorkedDays).round();
        } else {
          earnedPaise = worker.ratePaise;
        }
      }
    }
    final netPayablePaise = earnedPaise + totalBonusPaise - totalAdvancePaise - totalWagePaidPaise;

    // 5. Daywise merged calendar map
    final Map<String, Map<String, dynamic>> dayMap = {};

    for (final att in attendanceList) {
      dayMap.putIfAbsent(att.date, () => {
        'date': att.date,
        'attendance': null,
        'kataiEntries': <MachineKataiEntry>[],
        'kataiMeters': 0.0,
        'kataiPaise': 0,
        'payments': <WorkerPayment>[],
        'advancePaise': 0,
        'wagePaidPaise': 0,
      });
      dayMap[att.date]!['attendance'] = att;
    }

    for (final k in kataiEntries) {
      dayMap.putIfAbsent(k.date, () => {
        'date': k.date,
        'attendance': null,
        'kataiEntries': <MachineKataiEntry>[],
        'kataiMeters': 0.0,
        'kataiPaise': 0,
        'payments': <WorkerPayment>[],
        'advancePaise': 0,
        'wagePaidPaise': 0,
      });
      (dayMap[k.date]!['kataiEntries'] as List<MachineKataiEntry>).add(k);
      dayMap[k.date]!['kataiMeters'] = ((dayMap[k.date]!['kataiMeters'] as num?)?.toDouble() ?? 0.0) + k.quantity;
      dayMap[k.date]!['kataiPaise'] = ((dayMap[k.date]!['kataiPaise'] as num?)?.toInt() ?? 0) + k.totalAmountPaise;
    }

    for (final p in paymentsList) {
      dayMap.putIfAbsent(p.date, () => {
        'date': p.date,
        'attendance': null,
        'kataiEntries': <MachineKataiEntry>[],
        'kataiMeters': 0.0,
        'kataiPaise': 0,
        'payments': <WorkerPayment>[],
        'advancePaise': 0,
        'wagePaidPaise': 0,
      });
      (dayMap[p.date]!['payments'] as List<WorkerPayment>).add(p);
      if (p.paymentType == 'advance') {
        dayMap[p.date]!['advancePaise'] = ((dayMap[p.date]!['advancePaise'] as num?)?.toInt() ?? 0) + p.amountPaise;
      } else if (p.paymentType == 'wage_payout') {
        dayMap[p.date]!['wagePaidPaise'] = ((dayMap[p.date]!['wagePaidPaise'] as num?)?.toInt() ?? 0) + p.amountPaise;
      }
    }

    final sortedDates = dayMap.keys.toList()..sort((a, b) => b.compareTo(a)); // Latest date first
    final List<Map<String, dynamic>> dayLogs = sortedDates.map((d) => dayMap[d]!).toList();

    return {
      'worker': worker,
      'startDate': startDate,
      'endDate': endDate,
      'presentDays': presentDays,
      'absentDays': absentDays,
      'halfDays': halfDays,
      'totalWorkedHours': totalWorkedHours,
      'totalLeaveHours': totalLeaveHours,
      'totalOtHours': totalOtHours,
      'totalKataiEntries': kataiEntries.length,
      'totalKataiMeters': totalKataiMeters,
      'totalKataiPaise': totalKataiPaise,
      'totalAdvancePaise': totalAdvancePaise,
      'totalWagePaidPaise': totalWagePaidPaise,
      'totalBonusPaise': totalBonusPaise,
      'totalEarnedPaise': earnedPaise,
      'netPayablePaise': netPayablePaise,
      'dayLogs': dayLogs,
      'kataiEntries': kataiEntries,
      'attendanceList': attendanceList,
      'paymentsList': paymentsList,
    };
  }
}
