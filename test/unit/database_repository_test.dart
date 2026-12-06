import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:dm_lace_surat/core/database/database_helper.dart';
import 'package:dm_lace_surat/core/database/sample_data_seeder.dart';
import 'package:dm_lace_surat/core/utils/currency_formatter.dart';
import 'package:dm_lace_surat/models/party.dart';
import 'package:dm_lace_surat/models/document.dart';
import 'package:dm_lace_surat/models/document_item.dart';
import 'package:dm_lace_surat/models/transaction.dart';
import 'package:dm_lace_surat/repositories/party_repository.dart';
import 'package:dm_lace_surat/repositories/document_repository.dart';
import 'package:dm_lace_surat/repositories/transaction_repository.dart';
import 'package:dm_lace_surat/repositories/inventory_repository.dart';
import 'package:dm_lace_surat/repositories/dashboard_repository.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    DatabaseHelper.resetForTesting(null, inMemoryDatabasePath);
  });

  late DatabaseHelper dbHelper;
  late PartyRepository partyRepo;
  late DocumentRepository docRepo;
  late TransactionRepository txRepo;
  late InventoryRepository invRepo;
  late DashboardRepository dashboardRepo;

  setUp(() async {
    dbHelper = DatabaseHelper.instance;
    await dbHelper.wipeDatabase();
    partyRepo = PartyRepository(dbHelper: dbHelper);
    docRepo = DocumentRepository(dbHelper: dbHelper, partyRepo: partyRepo);
    txRepo = TransactionRepository(dbHelper: dbHelper, partyRepo: partyRepo);
    invRepo = InventoryRepository(dbHelper: dbHelper);
    dashboardRepo = DashboardRepository(dbHelper: dbHelper, txRepo: txRepo);
  });

  test('Party balance accurately tracks opening balance, sales bills, and payments', () async {
    // 1. Create Customer with opening balance ₹ 10,000 receivable
    final customerId = await partyRepo.insertParty(Party(
      name: 'Surat Saree Palace',
      type: 'customer',
      phone: '9898001122',
      openingBalancePaise: CurrencyFormatter.rupeesToPaise(10000.0),
      balanceType: 'receivable',
    ));

    var party = await partyRepo.getPartyById(customerId);
    expect(party?.currentBalanceRupees, 10000.0);

    // 2. Issue a Kaccha Bill for ₹ 15,000 with advance payment ₹ 5,000
    // Net addition to balance should be + ₹ 15,000 billed - ₹ 5,000 received = + ₹ 10,000
    // Total balance becomes ₹ 20,000
    final billId = await docRepo.createDocument(
      BusinessDocument(
        docNumber: 'KB-2026-TEST-01',
        docType: 'kaccha_bill',
        partyId: customerId,
        docDate: '2026-10-25',
        items: [
          DocumentItem(
            itemName: 'Zari Lace 3-Inch',
            quantity: 150,
            unit: 'meter',
            ratePaise: CurrencyFormatter.rupeesToPaise(100.0), // 150 * 100 = 15,000
          ),
        ],
      ),
      advancePaymentPaise: CurrencyFormatter.rupeesToPaise(5000.0),
    );

    party = await partyRepo.getPartyById(customerId);
    expect(party?.currentBalanceRupees, 20000.0);

    final bill = await docRepo.getDocumentById(billId);
    expect(bill?.grandTotalRupees, 15000.0);
    expect(bill?.paidAmountRupees, 5000.0);
    expect(bill?.remainingBalanceRupees, 10000.0);
    expect(bill?.paymentStatus, 'partial');

    // 3. Receive remaining payment of ₹ 10,000 against this bill
    await txRepo.insertTransaction(
      BusinessTransaction(
        transactionDate: '2026-10-25',
        partyId: customerId,
        transactionType: 'customer_receipt',
        amountPaise: CurrencyFormatter.rupeesToPaise(10000.0),
        paymentMethod: 'upi',
      ),
      allocatedDocId: billId,
    );

    party = await partyRepo.getPartyById(customerId);
    expect(party?.currentBalanceRupees, 10000.0); // Only opening balance remains

    final updatedBill = await docRepo.getDocumentById(billId);
    expect(updatedBill?.paidAmountRupees, 15000.0);
    expect(updatedBill?.remainingBalanceRupees, 0.0);
    expect(updatedBill?.paymentStatus, 'paid');
  });

  test('Delivery challan updates party balance and sales without double-counting after conversion', () async {
    final customerId = await partyRepo.insertParty(Party(
      name: 'Shree Krishna Boutiques',
      type: 'customer',
      openingBalancePaise: 0,
      balanceType: 'receivable',
    ));

    // Zero-amount challan must stay unpaid, never false 'paid'
    final zeroChallanId = await docRepo.createDocument(
      BusinessDocument(
        docNumber: 'DC-ZERO',
        docType: 'challan',
        partyId: customerId,
        docDate: '2026-10-25',
      ),
    );
    final zeroDoc = await docRepo.getDocumentById(zeroChallanId);
    expect(zeroDoc?.paymentStatus, 'unpaid');
    expect(zeroDoc?.isSettledPaid, false);

    // Create Delivery Challan for ₹ 8,000 worth of lace
    final challanId = await docRepo.createDocument(
      BusinessDocument(
        docNumber: 'DC-2026-TEST-01',
        docType: 'challan',
        partyId: customerId,
        docDate: '2026-10-25',
        items: [
          DocumentItem(
            itemName: 'Embroidered Border',
            quantity: 40,
            unit: 'piece',
            ratePaise: CurrencyFormatter.rupeesToPaise(200.0),
          ),
        ],
      ),
    );

    // Active unconverted Challan must reflect in party balance and dashboard receivables/sales
    var party = await partyRepo.getPartyById(customerId);
    expect(party?.currentBalanceRupees, 8000.0);
    var summary = await dashboardRepo.getDashboardSummary(period: 'all');
    expect(summary.totalReceivables, 8000.0);
    expect(summary.todaySales, 8000.0);

    // Now convert the Challan into a Kaccha Bill
    final convertedBillId = await docRepo.convertChallanToInvoice(
      challanId: challanId,
      targetDocType: 'kaccha_bill',
    );

    expect(convertedBillId, isNotNull);

    // Party balance & sales must remain ₹ 8,000 (no double counting with converted challan)
    party = await partyRepo.getPartyById(customerId);
    expect(party?.currentBalanceRupees, 8000.0);
    summary = await dashboardRepo.getDashboardSummary(period: 'all');
    expect(summary.totalReceivables, 8000.0);
    expect(summary.todaySales, 8000.0);

    final convertedBill = await docRepo.getDocumentById(convertedBillId);
    expect(convertedBill?.isConvertedFromChallan, true);
    expect(convertedBill?.originalChallanId, challanId);
  });

  test('Challan payment updates due, received, partial status and final paid status accurately', () async {
    final partyId = await partyRepo.insertParty(Party(
      name: 'Mahalaxmi Laces',
      type: 'customer',
      openingBalancePaise: 0,
      balanceType: 'receivable',
    ));

    final challanId = await docRepo.createDocument(
      BusinessDocument(
        docNumber: '191',
        docType: 'challan',
        partyId: partyId,
        docDate: DateTime.now().toIso8601String().substring(0, 10),
        items: [
          DocumentItem(
            itemName: 'Design 30 - 18 Mtr',
            quantity: 100,
            unit: 'Pcs',
            ratePaise: CurrencyFormatter.rupeesToPaise(500.0),
          ),
        ],
      ),
    );

    // Initially ₹50,000 due, unpaid
    var doc = await docRepo.getDocumentById(challanId);
    expect(doc?.grandTotalRupees, 50000.0);
    expect(doc?.remainingBalanceRupees, 50000.0);
    expect(doc?.paymentStatus, 'unpaid');
    expect((await partyRepo.getPartyById(partyId))?.currentBalanceRupees, 50000.0);

    // Pay ₹30,000 against Challan #191
    await txRepo.insertTransaction(
      BusinessTransaction(
        transactionDate: DateTime.now().toIso8601String().substring(0, 10),
        partyId: partyId,
        transactionType: 'customer_receipt',
        amountPaise: CurrencyFormatter.rupeesToPaise(30000.0),
        paymentMethod: 'upi',
        referenceNumber: '191',
        relatedDocId: challanId,
      ),
      allocatedDocId: challanId,
    );

    doc = await docRepo.getDocumentById(challanId);
    expect(doc?.paidAmountRupees, 30000.0);
    expect(doc?.remainingBalanceRupees, 20000.0);
    expect(doc?.paymentStatus, 'partial');
    expect(doc?.isSettledPaid, false);

    // Party balance = 20,000, Dashboard Receivables = 20,000, Dashboard Receipts = 30,000
    expect((await partyRepo.getPartyById(partyId))?.currentBalanceRupees, 20000.0);
    var dash = await dashboardRepo.getDashboardSummary(period: 'all');
    expect(dash.totalReceivables, 20000.0);
    expect(dash.todayReceipts, 30000.0);
    expect(dash.todaySales, 50000.0);

    // Pay remaining ₹20,000 against Challan #191 -> Paid!
    await txRepo.insertTransaction(
      BusinessTransaction(
        transactionDate: DateTime.now().toIso8601String().substring(0, 10),
        partyId: partyId,
        transactionType: 'customer_receipt',
        amountPaise: CurrencyFormatter.rupeesToPaise(20000.0),
        paymentMethod: 'cash',
        referenceNumber: '191',
        relatedDocId: challanId,
      ),
      allocatedDocId: challanId,
    );

    doc = await docRepo.getDocumentById(challanId);
    expect(doc?.paidAmountRupees, 50000.0);
    expect(doc?.remainingBalanceRupees, 0.0);
    expect(doc?.paymentStatus, 'paid');
    expect(doc?.isSettledPaid, true);
    expect((await partyRepo.getPartyById(partyId))?.currentBalanceRupees, 0.0);
  });

  test('All Time Market Dues never falls behind This Month even if cached party balance was stale or unlinked payment exists', () async {
    final todayStr = DateTime.now().toIso8601String().substring(0, 10);
    final partyId = await partyRepo.insertParty(Party(
      name: 'Keshav Textiles',
      type: 'customer',
      openingBalancePaise: CurrencyFormatter.rupeesToPaise(10500.0),
      balanceType: 'receivable',
    ));

    // Create a ₹40,000 Challan in this month
    await docRepo.createDocument(
      BusinessDocument(
        docNumber: '555',
        docType: 'challan',
        partyId: partyId,
        docDate: todayStr,
        items: [
          DocumentItem(
            itemName: 'Design 12 - 18 Mtr',
            quantity: 40,
            unit: 'Pcs',
            ratePaise: CurrencyFormatter.rupeesToPaise(1000.0),
          ),
        ],
      ),
    );

    // Simulate legacy stale cached balance (`10500`) in parties table
    final db = await dbHelper.database;
    await db.update('parties', {'current_balance_paise': 1050000}, where: 'id = ?', whereArgs: [partyId]);

    var monthDash = await dashboardRepo.getDashboardSummary(period: 'month');
    var allDash = await dashboardRepo.getDashboardSummary(period: 'all');
    expect(monthDash.totalReceivables, 40000.0);
    expect(allDash.totalReceivables, 50500.0);
    expect(allDash.totalReceivables, greaterThanOrEqualTo(monthDash.totalReceivables));

    // Also repairAndSyncBalances fixes cached parties column cleanly
    await dbHelper.repairAndSyncBalances(db);
    expect((await partyRepo.getPartyById(partyId))?.currentBalanceRupees, 50500.0);

    // Suppose customer pays ₹35,000 WITHOUT linking to Challan #555 (on-account)
    await txRepo.insertTransaction(BusinessTransaction(
      transactionDate: todayStr,
      partyId: partyId,
      transactionType: 'customer_receipt',
      amountPaise: CurrencyFormatter.rupeesToPaise(35000.0),
      paymentMethod: 'cash',
    ));

    monthDash = await dashboardRepo.getDashboardSummary(period: 'month');
    allDash = await dashboardRepo.getDashboardSummary(period: 'all');
    expect(allDash.totalReceivables, 15500.0);
    expect(monthDash.totalReceivables, 15500.0);
    expect(allDash.totalReceivables, greaterThanOrEqualTo(monthDash.totalReceivables));
  });

  test('Party ledger sorts Opening first, orders same-day docs before receipts, and closes to exact net balance', () async {
    final partyId = await partyRepo.insertParty(Party(
      name: 'Precision Ledger Party',
      type: 'customer',
      openingBalancePaise: CurrencyFormatter.rupeesToPaise(1000.50),
      balanceType: 'receivable',
    ));

    // Dated earlier than party.createdAt! Must still come AFTER Opening Balance row
    final ch1Id = await docRepo.createDocument(
      BusinessDocument(
        docNumber: '101',
        docType: 'challan',
        partyId: partyId,
        docDate: '2026-11-01',
        items: [
          DocumentItem(itemName: 'Zari Roll', quantity: 10, unit: 'Pcs', ratePaise: CurrencyFormatter.rupeesToPaise(250.0)),
        ],
      ),
    );

    // Same-day receipt on 2026-11-01 -> must follow doc on same date
    await txRepo.insertTransaction(
      BusinessTransaction(
        transactionDate: '2026-11-01',
        partyId: partyId,
        transactionType: 'customer_receipt',
        amountPaise: CurrencyFormatter.rupeesToPaise(1500.0),
        paymentMethod: 'upi',
        relatedDocId: ch1Id,
      ),
      allocatedDocId: ch1Id,
    );

    // Convert ch1 into Bill -> must NOT double-count debit
    await docRepo.convertChallanToInvoice(
      challanId: ch1Id,
      targetDocType: 'kaccha_bill',
    );

    final ledger = await partyRepo.getPartyLedger(partyId);
    expect(ledger.first['ref_doc'], 'OPENING');
    expect(ledger.first['running_balance_paise'], 100050);

    // Sum of debits minus credits across ledger must strictly equal currentBalancePaise
    final totalDr = ledger.fold<int>(0, (s, e) => s + (e['debit_paise'] as int));
    final totalCr = ledger.fold<int>(0, (s, e) => s + (e['credit_paise'] as int));
    final party = await partyRepo.getPartyById(partyId);
    expect(totalDr - totalCr, party?.currentBalancePaise);
    expect(totalDr - totalCr, 200050); // 1000.50 + 2500.00 - 1500.00 = 2000.50
    expect(CurrencyFormatter.formatSmartPaise(totalDr - totalCr), '₹ 2,000.50');
  });

  test('Duplicate challan number is blocked while in DB and allowed again after delete', () async {
    final partyId = await partyRepo.insertParty(Party(name: 'Test Lace Firm', type: 'customer'));

    final firstId = await docRepo.createDocument(
      BusinessDocument(
        docNumber: 'CH-191',
        docType: 'challan',
        partyId: partyId,
        docDate: '2026-12-06',
        items: [DocumentItem(itemName: 'Design 30', quantity: 5, unit: 'Pcs', ratePaise: 10000)],
      ),
    );
    expect(firstId, isPositive);
    expect(await docRepo.isDocNumberExists('ch-191 '), isTrue);

    await expectLater(
      docRepo.createDocument(
        BusinessDocument(
          docNumber: 'ch-191',
          docType: 'challan',
          partyId: partyId,
          docDate: '2026-12-06',
        ),
      ),
      throwsA(isA<DuplicateDocNumberException>()),
    );

    // Deleting Challan #CH-191 frees the number for reuse
    await docRepo.deleteDocument(firstId);
    expect(await docRepo.isDocNumberExists('CH-191'), isFalse);

    final reusedId = await docRepo.createDocument(
      BusinessDocument(
        docNumber: 'CH-191',
        docType: 'challan',
        partyId: partyId,
        docDate: '2026-12-06',
      ),
    );
    expect(reusedId, isPositive);
  });

  test('Both Challan types (Kacha Maal purchase vs Wholeseller lace sale) track Payables and Receivables accurately', () async {
    final supplierId = await partyRepo.insertParty(Party(name: 'Zari Raw Supplier', type: 'supplier'));
    final wholesellerId = await partyRepo.insertParty(Party(name: 'Surat Wholeseller', type: 'customer'));

    // 1. Kacha Maal Purchase Challan (₹ 12,000) -> increases Payable (negative balance)
    final kmId = await docRepo.createDocument(
      BusinessDocument(
        docNumber: 'KM-101',
        docType: 'challan',
        tradeType: 'purchase',
        partyId: supplierId,
        docDate: DateTime.now().toIso8601String().substring(0, 10),
        items: [DocumentItem(itemName: 'Raw Zari Thread', quantity: 10, unit: 'Pcs', ratePaise: 120000)],
      ),
    );

    // 2. Lace / Wholeseller Sale Challan (₹ 30,000) -> increases Receivable (positive balance)
    await docRepo.createDocument(
      BusinessDocument(
        docNumber: 'WH-201',
        docType: 'challan',
        tradeType: 'sale',
        partyId: wholesellerId,
        docDate: DateTime.now().toIso8601String().substring(0, 10),
        items: [DocumentItem(itemName: 'Finished Gold Lace', quantity: 30, unit: 'Pcs', ratePaise: 100000)],
      ),
    );

    expect((await partyRepo.getPartyById(supplierId))?.currentBalanceRupees, -12000.0);
    expect((await partyRepo.getPartyById(wholesellerId))?.currentBalanceRupees, 30000.0);

    final dash = await dashboardRepo.getDashboardSummary(period: 'all');
    expect(dash.totalReceivables, 30000.0);
    expect(dash.totalPayables, 12000.0);
    expect(dash.todaySales, 30000.0);

    // Pay ₹ 5,000 against Kacha Maal Challan -> ₹ 7,000 payable left
    await txRepo.insertTransaction(
      BusinessTransaction(
        transactionDate: DateTime.now().toIso8601String().substring(0, 10),
        partyId: supplierId,
        transactionType: 'supplier_payment',
        amountPaise: 500000,
        paymentMethod: 'cash',
        relatedDocId: kmId,
      ),
      allocatedDocId: kmId,
    );
    expect((await partyRepo.getPartyById(supplierId))?.currentBalanceRupees, -7000.0);
    expect((await docRepo.getDocumentById(kmId))?.remainingBalanceRupees, 7000.0);
  });

  test('Cash and Bank transfers preserve total liquid funds without creating fake income/expense', () async {
    // Initial capital of ₹ 1,00,000 into Bank
    await txRepo.insertTransaction(BusinessTransaction(
      transactionDate: '2026-10-25',
      transactionType: 'owner_capital',
      amountPaise: CurrencyFormatter.rupeesToPaise(100000.0),
      paymentMethod: 'bank_transfer',
    ));

    var balances = await txRepo.getLiquidBalances();
    expect(balances['cash'], 0.0);
    expect(balances['bank'], 100000.0);
    expect(balances['total'], 100000.0);

    // Transfer ₹ 30,000 from Bank to Cash drawer
    await txRepo.insertTransaction(BusinessTransaction(
      transactionDate: '2026-10-25',
      transactionType: 'bank_to_cash',
      amountPaise: CurrencyFormatter.rupeesToPaise(30000.0),
      paymentMethod: 'cash',
    ));

    balances = await txRepo.getLiquidBalances();
    expect(balances['cash'], 30000.0);
    expect(balances['bank'], 70000.0);
    expect(balances['total'], 100000.0); // Total remains strictly unchanged!
  });

  test('Today dashboard cash balance shows exact net cash (-900) instead of synthetic 40% fallback', () async {
    final todayStr = DateTime.now().toIso8601String().substring(0, 10);
    final partyId = await partyRepo.insertParty(Party(name: 'Cash Check Party', type: 'both'));

    await txRepo.insertTransaction(BusinessTransaction(
      transactionDate: todayStr,
      partyId: partyId,
      transactionType: 'customer_receipt',
      amountPaise: 10000, // ₹ 100 received in cash
      paymentMethod: 'cash',
    ));
    await txRepo.insertTransaction(BusinessTransaction(
      transactionDate: todayStr,
      partyId: partyId,
      transactionType: 'supplier_payment',
      amountPaise: 100000, // ₹ 1,000 paid in cash
      paymentMethod: 'cash',
    ));

    final todayDash = await dashboardRepo.getDashboardSummary(period: 'today');
    final allDash = await dashboardRepo.getDashboardSummary(period: 'all');

    expect(todayDash.todayReceipts, 100.0);
    expect(todayDash.cashBalance, -900.0); // Exact 100 - 1000, never 40.0!
    expect(todayDash.bankBalance, 0.0);
    expect(todayDash.totalPayables, 0.0); // Advance payment is not unpaid Supplier Dues!
    expect(allDash.cashBalance, -900.0);
    expect(allDash.bankBalance, 0.0);
    expect(allDash.totalPayables, 0.0);
  });

  test('SampleDataSeeder populates rich realistic Surat lace dataset across periods and clears cleanly', () async {
    // 1. Seed sample data
    await SampleDataSeeder.seedSampleData();

    final parties = await partyRepo.getAllParties();
    expect(parties.length, greaterThanOrEqualTo(5));

    final items = await invRepo.getItems();
    expect(items.length, greaterThanOrEqualTo(5));

    final docs = await docRepo.getDocuments();
    expect(docs.length, greaterThanOrEqualTo(5));

    // 2. Test Period filtering for Today, Week, Month, All Time
    final todaySummary = await dashboardRepo.getDashboardSummary(period: 'today');
    final weekSummary = await dashboardRepo.getDashboardSummary(period: 'week');
    final monthSummary = await dashboardRepo.getDashboardSummary(period: 'month');
    final allSummary = await dashboardRepo.getDashboardSummary(period: 'all');

    // Today must have positive activity
    expect(todaySummary.todaySales, greaterThan(0));
    expect(todaySummary.todayReceipts, greaterThan(0));

    // Week sales must be >= today's sales
    expect(weekSummary.todaySales, greaterThanOrEqualTo(todaySummary.todaySales));

    // Month sales must be >= week's sales
    expect(monthSummary.todaySales, greaterThanOrEqualTo(weekSummary.todaySales));

    // All time sales must be >= month's sales
    expect(allSummary.todaySales, greaterThanOrEqualTo(monthSummary.todaySales));

    // Receivables must grow across periods
    expect(allSummary.totalReceivables, greaterThanOrEqualTo(monthSummary.totalReceivables));
    expect(monthSummary.totalReceivables, greaterThanOrEqualTo(weekSummary.totalReceivables));
    expect(weekSummary.totalReceivables, greaterThanOrEqualTo(todaySummary.totalReceivables));

    // Payables must grow across periods
    expect(allSummary.totalPayables, greaterThanOrEqualTo(monthSummary.totalPayables));
    expect(monthSummary.totalPayables, greaterThanOrEqualTo(weekSummary.totalPayables));
    expect(weekSummary.totalPayables, greaterThanOrEqualTo(todaySummary.totalPayables));

    // 3. Test clearAllData wipes everything back to a clean slate
    await SampleDataSeeder.clearAllData();

    final clearedParties = await partyRepo.getAllParties();
    expect(clearedParties.isEmpty, true);

    final clearedDocs = await docRepo.getDocuments();
    expect(clearedDocs.isEmpty, true);

    final clearedItems = await invRepo.getItems();
    expect(clearedItems.isEmpty, true);
  });
}
