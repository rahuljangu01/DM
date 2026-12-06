import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:dm_lace_surat/core/database/database_helper.dart';
import 'package:dm_lace_surat/repositories/transaction_repository.dart';
import 'package:dm_lace_surat/repositories/worker_repository.dart';
import 'package:dm_lace_surat/models/worker.dart';
import 'package:dm_lace_surat/models/machine_katai_entry.dart';
import 'package:dm_lace_surat/models/worker_payment.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    DatabaseHelper.resetForTesting(null, inMemoryDatabasePath);
  });

  group('WorkerManagement & Production Tests', () {
    late DatabaseHelper dbHelper;
    late WorkerRepository repo;

    setUp(() async {
      dbHelper = DatabaseHelper.instance;
      await dbHelper.wipeDatabase();
      repo = WorkerRepository(dbHelper: dbHelper);
    });

    test('Worker lifecycle: insert, get, update, distinct machines', () async {
      final worker = Worker(
        name: 'Ramesh Bhai',
        phone: '9825100001',
        machineNumber: 'Machine 1',
        wageType: 'katai_piece',
        ratePaise: 250, // ₹ 2.50
      );

      final id = await repo.insertWorker(worker);
      expect(id, isPositive);

      final list = await repo.getAllWorkers();
      expect(list.length, 1);
      expect(list.first.name, 'Ramesh Bhai');
      expect(list.first.rateRupees, 2.50);

      final machines = await repo.getDistinctMachines();
      expect(machines, contains('Machine 1'));
    });

    test('Attendance tracking: mark present, absent, half_day & daily summary', () async {
      final workerId = await repo.insertWorker(Worker(
        name: 'Suresh Bhai',
        machineNumber: 'Machine 2',
        wageType: 'daily',
        ratePaise: 50000, // ₹ 500
      ));

      await repo.markAttendance(workerId: workerId, date: '2026-11-17', status: 'present');

      final summary = await repo.getAttendanceSummary('2026-11-17');
      expect(summary['present'], 1);
      expect(summary['absent'], 0);

      // Change to half_day
      await repo.markAttendance(workerId: workerId, date: '2026-11-17', status: 'half_day');
      final updatedSummary = await repo.getAttendanceSummary('2026-11-17');
      expect(updatedSummary['present'], 0);
      expect(updatedSummary['half_day'], 1);
    });

    test('Production & Katai tracking with wage calculation', () async {
      final workerId = await repo.insertWorker(Worker(
        name: 'Mukesh Bhai',
        machineNumber: 'Machine 3',
        wageType: 'katai_piece',
        ratePaise: 200, // ₹ 2.00 / meter
      ));

      // Record 500 meters cut
      final katai = MachineKataiEntry(
        date: '2026-11-17',
        machineNumber: 'Machine 3',
        workerId: workerId,
        designCode: 'DM-ZARI-101',
        shift: 'day',
        quantity: 500.0,
        unit: 'meter',
        ratePaise: 200,
        totalAmountPaise: 100000, // ₹ 1,000
      );

      final kataiId = await repo.insertKataiEntry(katai);
      expect(kataiId, isPositive);

      // Record ₹ 300 advance given
      await repo.recordPayment(WorkerPayment(
        workerId: workerId,
        date: '2026-11-17',
        paymentType: 'advance',
        amountPaise: 30000, // ₹ 300
        paymentMethod: 'cash',
      ));

      // Record ₹ 200 wage settlement
      await repo.recordPayment(WorkerPayment(
        workerId: workerId,
        date: '2026-11-17',
        paymentType: 'wage_payout',
        amountPaise: 20000, // ₹ 200
        paymentMethod: 'cash',
      ));

      final wageSummary = await repo.getWorkerWageSummary(workerId);
      expect(wageSummary['totalEarnedPaise'], 100000); // ₹ 1,000 earned
      expect(wageSummary['totalAdvancePaise'], 30000);  // ₹ 300 advance
      expect(wageSummary['totalWagePaidPaise'], 20000); // ₹ 200 wage paid
      // Net Payable = Earned (1000) - Advance (300) - Paid (200) = ₹ 500
      expect(wageSummary['netPayablePaise'], 50000);
    });

    test('12-Hour Shift Duty & Leave Hours tracking with Surat convention', () async {
      final workerId = await repo.insertWorker(Worker(
        name: 'Dinesh Bhai',
        machineNumber: 'Machine 4',
        wageType: 'katai_piece',
        ratePaise: 250,
      ));

      // 1. Present -> 12 Hr worked, 0 Hr leave
      await repo.markAttendance(workerId: workerId, date: '2026-11-20', status: 'present');
      var list = await repo.getAttendanceForDate('2026-11-20');
      expect(list.first.workedHours, 12.0);
      expect(list.first.leaveHours, 0.0);
      expect(list.first.hoursDisplay(true), contains('12 Hr पूरी ड्यूटी'));

      // 2. Absent -> 0 Hr worked, 12 Hr leave
      await repo.markAttendance(workerId: workerId, date: '2026-11-21', status: 'absent');
      list = await repo.getAttendanceForDate('2026-11-21');
      expect(list.first.workedHours, 0.0);
      expect(list.first.leaveHours, 12.0);
      expect(list.first.hoursDisplay(true), contains('0 Hr ड्यूटी (12 Hr छुट्टी)'));

      // 3. Half Day with custom 8 Hr duty, 4 Hr leave
      await repo.markAttendance(
        workerId: workerId,
        date: '2026-11-22',
        status: 'half_day',
        workedHours: 8.0,
        leaveHours: 4.0,
      );
      list = await repo.getAttendanceForDate('2026-11-22');
      expect(list.first.workedHours, 8.0);
      expect(list.first.leaveHours, 4.0);
      expect(list.first.hoursDisplay(true), contains('8 Hr ड्यूटी (4 Hr छुट्टी)'));
    });

    test('Same-day Katai summary query returns per-worker totals', () async {
      final w1 = await repo.insertWorker(Worker(name: 'Worker 1', ratePaise: 200));
      final w2 = await repo.insertWorker(Worker(name: 'Worker 2', ratePaise: 200));

      await repo.insertKataiEntry(MachineKataiEntry(
        date: '2026-11-25',
        machineNumber: 'Machine 1',
        workerId: w1,
        quantity: 120.0,
        ratePaise: 200,
        totalAmountPaise: 24000,
      ));
      await repo.insertKataiEntry(MachineKataiEntry(
        date: '2026-11-25',
        machineNumber: 'Machine 1',
        workerId: w1,
        quantity: 80.0,
        ratePaise: 200,
        totalAmountPaise: 16000,
      ));
      await repo.insertKataiEntry(MachineKataiEntry(
        date: '2026-11-25',
        machineNumber: 'Machine 2',
        workerId: w2,
        quantity: 250.0,
        ratePaise: 200,
        totalAmountPaise: 50000,
      ));

      final summaryMap = await repo.getDailyKataiSummaryByWorker('2026-11-25');
      expect(summaryMap[w1]!['entriesCount'], 2);
      expect(summaryMap[w1]!['totalQty'], 200.0);
      expect(summaryMap[w1]!['totalPaise'], 40000);

      expect(summaryMap[w2]!['entriesCount'], 1);
      expect(summaryMap[w2]!['totalQty'], 250.0);
      expect(summaryMap[w2]!['totalPaise'], 50000);
    });

    test('getWorkerComprehensiveReport aggregates attendance, katai, and payments', () async {
      final workerId = await repo.insertWorker(Worker(
        name: 'Govind Bhai',
        machineNumber: 'Machine 5',
        wageType: 'katai_piece',
        ratePaise: 300,
      ));

      // Attendance: Day 1 Present (12h), Day 2 Half Day (6h duty, 6h leave), Day 3 Absent (12h leave)
      await repo.markAttendance(workerId: workerId, date: '2026-11-01', status: 'present', workedHours: 12.0, leaveHours: 0.0);
      await repo.markAttendance(workerId: workerId, date: '2026-11-02', status: 'half_day', workedHours: 6.0, leaveHours: 6.0);
      await repo.markAttendance(workerId: workerId, date: '2026-11-03', status: 'absent', workedHours: 0.0, leaveHours: 12.0);

      // Katai on Day 1: 300m @ ₹3 = ₹900
      await repo.insertKataiEntry(MachineKataiEntry(
        date: '2026-11-01',
        machineNumber: 'Machine 5',
        workerId: workerId,
        quantity: 300.0,
        ratePaise: 300,
        totalAmountPaise: 90000,
      ));

      // Advance on Day 2: ₹200
      await repo.recordPayment(WorkerPayment(
        workerId: workerId,
        date: '2026-11-02',
        paymentType: 'advance',
        amountPaise: 20000,
        paymentMethod: 'cash',
      ));

      final report = await repo.getWorkerComprehensiveReport(
        workerId: workerId,
        startDate: '2026-11-01',
        endDate: '2026-11-30',
      );

      expect(report['presentDays'], 1);
      expect(report['halfDays'], 1);
      expect(report['absentDays'], 1);
      expect(report['totalWorkedHours'], 18.0); // 12 + 6
      expect(report['totalLeaveHours'], 18.0);  // 0 + 6 + 12
      expect(report['totalKataiMeters'], 300.0);
      expect(report['totalKataiPaise'], 90000); // ₹ 900
      expect(report['totalAdvancePaise'], 20000); // ₹ 200
      expect(report['netPayablePaise'], 70000); // ₹ 900 - ₹ 200 = ₹ 700
      expect((report['dayLogs'] as List).length, 3);
    });

    test('Attendance on 2026-12-03 persists across 2026-12-04 & daily/katai_piece zero-katai wage calculation', () async {
      final wId = await repo.insertWorker(Worker(
        name: 'Raj',
        machineNumber: 'Machine 1',
        wageType: 'katai_piece',
        ratePaise: 300,
      ));

      await repo.markAttendance(workerId: wId, date: '2026-12-03', status: 'present');
      await repo.markAttendance(workerId: wId, date: '2026-12-04', status: 'half_day', workedHours: 6.0, leaveHours: 6.0);

      // Re-reading 2026-12-03 after working on 2026-12-04 must still show present
      final dec3Att = await repo.getAttendanceForDate('2026-12-03');
      expect(dec3Att.length, 1);
      expect(dec3Att.first.status, 'present');

      // katai_piece with 0 katai must earn 0 (must not fall back to monthly salary)
      final summary = await repo.getWorkerWageSummary(wId);
      expect(summary['totalEarnedPaise'], 0);
      expect(summary['netPayablePaise'], 0);
    });

    test('Worker salary/advance payouts automatically reflect on Payment Ledger and reverse cleanly on delete', () async {
      final txRepo = TransactionRepository(dbHelper: dbHelper);
      final wId = await repo.insertWorker(Worker(name: 'Mahesh Bhai', ratePaise: 50000));

      final wpId = await repo.recordPayment(WorkerPayment(
        workerId: wId,
        date: '2026-12-06',
        paymentType: 'wage_payout',
        amountPaise: 150000, // ₹ 1,500
        paymentMethod: 'cash',
        notes: 'Hafta payment',
      ));

      var txs = await txRepo.getTransactions(searchQuery: 'Mahesh');
      expect(txs.length, 1);
      expect(txs.first.transactionType, 'expense');
      expect(txs.first.amountRupees, 1500.0);
      expect((await txRepo.getLiquidBalances())['cash'], -1500.0);

      await repo.deletePayment(wpId);
      txs = await txRepo.getTransactions(searchQuery: 'Mahesh');
      expect(txs, isEmpty);
      expect((await txRepo.getLiquidBalances())['cash'], 0.0);
    });
  });
}
