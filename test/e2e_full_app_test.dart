import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:dm_lace_surat/core/database/database_helper.dart';
import 'package:dm_lace_surat/core/database/sample_data_seeder.dart';
import 'package:dm_lace_surat/screens/catalog/catalog_screen.dart';
import 'package:dm_lace_surat/screens/settings/settings_screen.dart';
import 'package:dm_lace_surat/core/localization/language_provider.dart';
import 'package:dm_lace_surat/core/security/auth_service.dart';
import 'package:dm_lace_surat/core/security/privacy_provider.dart';
import 'package:dm_lace_surat/core/theme/app_theme.dart';
import 'package:dm_lace_surat/models/document.dart';
import 'package:dm_lace_surat/models/document_item.dart';
import 'package:dm_lace_surat/models/worker.dart';
import 'package:dm_lace_surat/models/worker_payment.dart';
import 'package:dm_lace_surat/repositories/dashboard_repository.dart';
import 'package:dm_lace_surat/repositories/document_repository.dart';
import 'package:dm_lace_surat/repositories/party_repository.dart';
import 'package:dm_lace_surat/repositories/transaction_repository.dart';
import 'package:dm_lace_surat/repositories/worker_repository.dart';
import 'package:dm_lace_surat/screens/bills/bill_detail_screen.dart';
import 'package:dm_lace_surat/screens/bills/bills_list_screen.dart';
import 'package:dm_lace_surat/screens/cashbook/cashbook_screen.dart';
import 'package:dm_lace_surat/screens/challans/challans_list_screen.dart';
import 'package:dm_lace_surat/screens/challans/create_edit_challan_screen.dart';
import 'package:dm_lace_surat/screens/dues/due_tracking_screen.dart';
import 'package:dm_lace_surat/screens/inventory/inventory_catalog_hub_screen.dart';
import 'package:dm_lace_surat/screens/main_navigation_screen.dart';
import 'package:dm_lace_surat/screens/more/more_menu_screen.dart';
import 'package:dm_lace_surat/screens/parties/add_edit_party_screen.dart';
import 'package:dm_lace_surat/screens/parties/parties_list_screen.dart';
import 'package:dm_lace_surat/screens/parties/party_ledger_screen.dart';
import 'package:dm_lace_surat/screens/reports/reports_screen.dart';
import 'package:dm_lace_surat/screens/workers/karigar_report_screen.dart';
import 'package:dm_lace_surat/screens/workers/worker_ledger_screen.dart';
import 'package:dm_lace_surat/screens/workers/worker_management_screen.dart';
import 'package:dm_lace_surat/widgets/searchable_party_selector.dart';
import 'package:dm_lace_surat/services/auto_email_dispatch_service.dart';
import 'package:dm_lace_surat/services/cloud_auth_service.dart';
import 'package:dm_lace_surat/services/supabase_service.dart';

Widget _wrapScreen(Widget child) {
  return MultiProvider(
    key: UniqueKey(),
    providers: [
      ChangeNotifierProvider<LanguageProvider>.value(value: LanguageProvider()),
      ChangeNotifierProvider<PrivacyProvider>(create: (_) => PrivacyProvider()),
    ],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      home: child,
    ),
  );
}

Future<void> _setPhoneViewport(WidgetTester tester) async {
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1.0;
}

Future<void> _pumpSettleSafe(WidgetTester tester, {int steps = 10}) async {
  await tester.pump();
  for (int i = 0; i < steps; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 70)));
    await tester.pump(const Duration(milliseconds: 70));
  }
}

Future<void> _pumpUntilLoaded(WidgetTester tester) async {
  await tester.pump();
  for (int i = 0; i < 25; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 60));
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      break;
    }
  }
  await _pumpSettleSafe(tester, steps: 3);
}

Future<void> _enter(WidgetTester tester, Finder finder, String text) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.enterText(finder, text);
  await _pumpSettleSafe(tester, steps: 2);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await _pumpSettleSafe(tester);
}

Future<BusinessDocument?> _findDocByNumber(DocumentRepository repo, String docNo) async {
  final docs = await repo.getDocuments();
  for (final d in docs) {
    if (d.docNumber.trim() == docNo) return d;
  }
  return null;
}

void main() {
  late PartyRepository partyRepo;
  late DocumentRepository docRepo;
  late TransactionRepository txRepo;
  late DashboardRepository dashboardRepo;
  late WorkerRepository workerRepo;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    AutoEmailDispatchService.enablePeriodicTimer = false;
    AuthService.bypassAuthForTesting = true;
    CloudAuthService.enableTestMemoryCache = true;
    SupabaseService.testClient = MockClient((_) async => http.Response('[]', 200));

    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    DatabaseHelper.resetForTesting(null, inMemoryDatabasePath);
    await DatabaseHelper.instance.database;

    partyRepo = PartyRepository();
    docRepo = DocumentRepository();
    txRepo = TransactionRepository();
    dashboardRepo = DashboardRepository();
    workerRepo = WorkerRepository();
  });

  tearDownAll(() async {
    SupabaseService.testClient = null;
    final db = await DatabaseHelper.instance.database;
    await db.close();
  });

  testWidgets('E2E Full App Flow: Every Screen Entry, Duplicate Check, Multi-Delete, Convert, Cashbook, Karigars, Ledgers & Dashboard Breakdown', (WidgetTester tester) async {
    await _setPhoneViewport(tester);
    addTearDown(tester.view.resetPhysicalSize);

    // -------------------------------------------------------------------------
    // 1. Add Parties via UI (AddEditPartyScreen)
    // -------------------------------------------------------------------------
    await tester.pumpWidget(_wrapScreen(const AddEditPartyScreen()));
    await _pumpSettleSafe(tester);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Name / Business Name *'),
      'Ramesh Lace',
    );
    await tester.tap(find.text('Add Opening Balance & Notes (Optional)'));
    await _pumpSettleSafe(tester);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Opening Amount (₹)'),
      '500',
    );
    await tester.tap(find.text('Save'));
    await _pumpSettleSafe(tester);

    await tester.pumpWidget(_wrapScreen(const AddEditPartyScreen()));
    await _pumpSettleSafe(tester);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Name / Business Name *'),
      'Suresh Yarn',
    );
    await tester.tap(find.text('Save'));
    await _pumpSettleSafe(tester);

    final allParties = (await tester.runAsync(() => partyRepo.getAllParties()))!;
    final ramesh = allParties.firstWhere((p) => p.name == 'Ramesh Lace');
    final suresh = allParties.firstWhere((p) => p.name == 'Suresh Yarn');
    expect(ramesh.openingBalancePaise, 50000);
    expect(ramesh.currentBalancePaise, 50000);
    expect(suresh.currentBalancePaise, 0);

    // -------------------------------------------------------------------------
    // 2. Challans UI: Type 1 (Sale), Duplicate Block, Type 2 (Kacha Maal)
    // -------------------------------------------------------------------------
    await tester.pumpWidget(_wrapScreen(const CreateEditChallanScreen()));
    await _pumpSettleSafe(tester);

    await _enter(tester, find.widgetWithText(TextFormField, 'Challan Number *'), 'CH-901');
    await _tap(tester, find.byType(SearchablePartySelector).first);
    await _tap(tester, find.text('Ramesh Lace').last);

    await _enter(tester, find.widgetWithText(TextFormField, 'Design No. / Name'), 'Gold Zari Border');
    await _enter(tester, find.widgetWithText(TextFormField, 'Qty'), '10');
    await _enter(tester, find.widgetWithText(TextFormField, 'Rate ₹'), '120');

    await _tap(tester, find.text('Save Wholeseller Lace Challan'));

    final ch901 = (await tester.runAsync(() => _findDocByNumber(docRepo, 'CH-901')))!;
    expect(ch901.tradeType, 'sale');
    expect(ch901.grandTotalPaise, 120000);

    // Duplicate check
    await tester.pumpWidget(_wrapScreen(const CreateEditChallanScreen()));
    await _pumpSettleSafe(tester);
    await _enter(tester, find.widgetWithText(TextFormField, 'Challan Number *'), 'CH-901');
    expect(find.text('Challan #CH-901 already exists in database!'), findsOneWidget);

    // Type 2: Kacha Maal (In) Challan CH-902 (50 * 80 = ₹ 4,000)
    await _tap(tester, find.text('🧶 Kacha Maal (In)'));
    await _enter(tester, find.widgetWithText(TextFormField, 'Challan Number *'), 'CH-902');
    await _tap(tester, find.byType(SearchablePartySelector).first);
    await _tap(tester, find.text('Suresh Yarn').last);

    await _enter(tester, find.widgetWithText(TextFormField, 'Design No. / Name'), 'Raw Nylon Thread');
    await _enter(tester, find.widgetWithText(TextFormField, 'Qty'), '50');
    await _enter(tester, find.widgetWithText(TextFormField, 'Rate ₹'), '80');

    await _tap(tester, find.text('Save Kacha Maal Challan'));

    final ch902 = (await tester.runAsync(() => _findDocByNumber(docRepo, 'CH-902')))!;
    expect(ch902.tradeType, 'purchase');
    expect(ch902.grandTotalPaise, 400000);

    // Temp challan CH-903 for Multi Delete
    final todayStr = DateTime.now().toIso8601String().substring(0, 10);
    await tester.runAsync(() => docRepo.createDocument(
      BusinessDocument(
        docNumber: 'CH-903',
        docType: 'challan',
        tradeType: 'sale',
        partyId: ramesh.id!,
        docDate: todayStr,
        subtotalPaise: 10000,
        grandTotalPaise: 10000,
        remainingBalancePaise: 10000,
        items: [
          DocumentItem(itemName: 'Temp Item', quantity: 1, ratePaise: 10000, lineTotalPaise: 10000),
        ],
      ),
    ));

    // -------------------------------------------------------------------------
    // 3. ChallansListScreen: No Convert button in list + Multi Delete works
    // -------------------------------------------------------------------------
    await tester.pumpWidget(_wrapScreen(const ChallansListScreen()));
    await _pumpSettleSafe(tester);

    expect(find.textContaining('CH-901'), findsWidgets);
    expect(find.textContaining('CH-902'), findsWidgets);
    expect(find.textContaining('CH-903'), findsWidgets);
    expect(find.text('Convert to Bill'), findsNothing);

    await tester.tap(find.text('Multi Delete'));
    await _pumpSettleSafe(tester);
    await _tap(tester, find.textContaining('CH-903').first);
    await tester.tap(find.text('Delete').first);
    await _pumpSettleSafe(tester);
    await tester.tap(find.text('Delete All (1)'));
    await _pumpSettleSafe(tester, steps: 12);

    expect(await tester.runAsync(() => _findDocByNumber(docRepo, 'CH-903')), isNull);
    expect(await tester.runAsync(() => _findDocByNumber(docRepo, 'CH-901')), isNotNull);
    expect(await tester.runAsync(() => _findDocByNumber(docRepo, 'CH-902')), isNotNull);

    // -------------------------------------------------------------------------
    // 4. BillDetailScreen: Convert Challan CH-901 to Bill + Verify BillsListScreen
    // -------------------------------------------------------------------------
    await tester.pumpWidget(_wrapScreen(BillDetailScreen(documentId: ch901.id!)));
    await _pumpSettleSafe(tester);

    final convertBtn = find.text('Convert Challan to Bill');
    await tester.ensureVisible(convertBtn);
    await tester.tap(convertBtn);
    await _pumpSettleSafe(tester);

    await tester.tap(find.text('Convert & Post to Ledger'));
    await _pumpSettleSafe(tester);

    final updatedRameshAfterConvert = (await tester.runAsync(() => partyRepo.getPartyById(ramesh.id!)))!;
    expect(updatedRameshAfterConvert.currentBalancePaise, 170000); // 500 opening + 1200 bill

    await tester.pumpWidget(_wrapScreen(const BillsListScreen()));
    await _pumpSettleSafe(tester);
    expect(find.textContaining('Ramesh Lace'), findsWidgets);

    // -------------------------------------------------------------------------
    // 5. CashbookScreen & PaymentEntryScreen: Separate Receive / Pay / Kharcha
    // -------------------------------------------------------------------------
    await tester.pumpWidget(_wrapScreen(const CashbookScreen()));
    await _pumpSettleSafe(tester);

    expect(find.text('Receive'), findsWidgets);
    expect(find.text('Pay Party'), findsOneWidget);
    expect(find.text('Kharcha'), findsOneWidget);

    // 5a. Receive ₹ 700 cash from Ramesh Lace
    await _tap(tester, find.text('Receive').last);
    expect(find.text('Shop Expense'), findsNothing);

    await _tap(tester, find.byType(SearchablePartySelector).first);
    await _tap(tester, find.text('Ramesh Lace').last);

    await _enter(tester, find.widgetWithText(TextFormField, '5000'), '700');
    await _tap(tester, find.text('Save Receive Entry'));

    // 5b. Pay Party ₹ 1,500 cash to Suresh Yarn
    await _tap(tester, find.text('Pay Party'));
    await _tap(tester, find.byType(SearchablePartySelector).first);
    await _tap(tester, find.text('Suresh Yarn').last);

    await _enter(tester, find.widgetWithText(TextFormField, '5000'), '1500');
    await _tap(tester, find.text('Save Payment Entry'));

    // 5c. Kharcha ₹ 200 cash expense
    await _tap(tester, find.text('Kharcha'));
    await _enter(tester, find.widgetWithText(TextFormField, '50'), '200');
    await _tap(tester, find.text('Save Expense'));

    final liquidAfterCashbook = (await tester.runAsync(() => txRepo.getLiquidBalances()))!;
    expect(liquidAfterCashbook['cash'], -1000.0);

    // -------------------------------------------------------------------------
    // 6. PartyLedgerScreen Verification (Ramesh Lace & Suresh Yarn)
    // -------------------------------------------------------------------------
    await tester.pumpWidget(_wrapScreen(PartyLedgerScreen(partyId: ramesh.id!)));
    await _pumpSettleSafe(tester);
    expect(find.textContaining('1,000'), findsWidgets);
    expect(find.textContaining('Opening'), findsWidgets);

    await tester.pumpWidget(_wrapScreen(PartyLedgerScreen(partyId: suresh.id!)));
    await _pumpSettleSafe(tester);
    expect(find.textContaining('2,500'), findsWidgets);

    // -------------------------------------------------------------------------
    // 7. Karigar Hub UI + Katai + Wage Payout -> Cashbook
    // -------------------------------------------------------------------------
    final workerId = (await tester.runAsync(() => workerRepo.insertWorker(
      Worker(
        name: 'Mohan Karigar',
        machineNumber: 'Machine 1',
        wageType: 'monthly',
        ratePaise: 1500000,
      ),
    )))!;

    await tester.pumpWidget(_wrapScreen(const WorkerManagementScreen()));
    await _pumpSettleSafe(tester);

    expect(find.text('Karigar & Katai Hub'), findsOneWidget);
    expect(find.text('Mohan Karigar'), findsOneWidget);
    expect(find.textContaining('Hr'), findsNothing);

    await tester.tap(find.text('P').first);
    await _pumpSettleSafe(tester);

    // Tap worker profile on Attendance tab -> Record Katai dialog!
    await tester.tap(find.text('Mohan Karigar'));
    await _pumpSettleSafe(tester);

    expect(find.text('Record Katai'), findsWidgets);
    expect(find.text('Shift'), findsNothing);
    expect(find.text('Production Output (Meters / Pieces)'), findsNothing);

    await tester.enterText(find.widgetWithText(TextFormField, 'Katai *'), '150');
    await _pumpSettleSafe(tester);
    await tester.tap(find.text('Save Katai'));
    await _pumpSettleSafe(tester);

    expect(find.textContaining('Katai: 150.0 m'), findsOneWidget);

    await tester.tap(find.text('Katai'));
    await _pumpSettleSafe(tester);
    expect(find.text('TOTAL KATAI'), findsOneWidget);
    expect(find.text('150.0'), findsOneWidget);
    expect(find.text('Day Shift'), findsNothing);
    expect(find.text('Night Shift'), findsNothing);

    // Record ₹ 300 advance payout to Mohan -> reflects in Cashbook!
    await tester.runAsync(() => workerRepo.recordPayment(
      WorkerPayment(
        workerId: workerId,
        date: todayStr,
        amountPaise: 30000,
        paymentType: 'advance',
        paymentMethod: 'cash',
        notes: 'Weekly advance',
      ),
    ));
    final liquidAfterWages = (await tester.runAsync(() => txRepo.getLiquidBalances()))!;
    expect(liquidAfterWages['cash'], -1300.0);

    await tester.pumpWidget(_wrapScreen(WorkerLedgerScreen(workerId: workerId, repository: workerRepo)));
    await _pumpSettleSafe(tester);
    expect(find.text('Mohan Karigar'), findsWidgets);
    expect(find.text('Day Shift'), findsNothing);

    await tester.pumpWidget(_wrapScreen(const KarigarReportScreen()));
    await _pumpSettleSafe(tester);
    expect(find.textContaining('Mohan Karigar'), findsWidgets);

    // -------------------------------------------------------------------------
    // 8. Dashboard & Cash Breakdown + Other Screens
    // -------------------------------------------------------------------------
    final todayDash = (await tester.runAsync(() => dashboardRepo.getDashboardSummary(period: 'today')))!;
    final allDash = (await tester.runAsync(() => dashboardRepo.getDashboardSummary(period: 'all')))!;

    expect(todayDash.cashBalance, -1300.0);
    expect(todayDash.todayInflow, 700.0);
    expect(todayDash.todayOutflow, 2000.0); // 1500 supplier + 200 kharcha + 300 karigar
    expect(todayDash.todayExpenses, 500.0); // 200 + 300
    expect(todayDash.totalReceivables, 1000.0);
    expect(todayDash.totalPayables, 2500.0);
    expect(allDash.cashBalance, -1300.0);

    await tester.pumpWidget(_wrapScreen(const MainNavigationScreen()));
    await _pumpSettleSafe(tester);

    expect(find.textContaining('1,300.00'), findsWidgets);
    expect(find.textContaining('1,000.00'), findsWidgets);
    expect(find.textContaining('2,500.00'), findsWidgets);
    expect(find.textContaining('700.00'), findsWidgets);
    // Cash Breakdown formula & entries visible right on Dashboard without ₹₹ bug!
    expect(find.textContaining('Cash Breakdown'), findsOneWidget);
    expect(find.textContaining('In +₹ 700.00  −  Out ₹ 2,000.00  =  -₹ 1,300.00'), findsWidgets);
    expect(find.textContaining('₹₹'), findsNothing);

    await _tap(tester, find.text('All Time'));
    expect(find.textContaining('1,300.00'), findsWidgets);

    await tester.pumpWidget(_wrapScreen(const DueTrackingScreen()));
    await _pumpSettleSafe(tester);
    expect(find.textContaining('Ramesh Lace'), findsWidgets); // Receivable bill shown
    expect(find.textContaining('1,200'), findsWidgets);

    await tester.pumpWidget(_wrapScreen(const ReportsScreen()));
    await _pumpSettleSafe(tester);

    await tester.pumpWidget(_wrapScreen(const PartiesListScreen()));
    await _pumpSettleSafe(tester);
    expect(find.textContaining('Ramesh Lace'), findsWidgets);

    await tester.pumpWidget(_wrapScreen(const InventoryCatalogHubScreen()));
    await _pumpSettleSafe(tester);

    await tester.pumpWidget(_wrapScreen(MoreMenuScreen(onDataReload: () {})));
    await _pumpSettleSafe(tester);
  });

  testWidgets('Seed 5-Per-Module Sample Data: Verifies 5 distinct entries in every module, every page, and exact ledger/dashboard math', (WidgetTester tester) async {
    await _setPhoneViewport(tester);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.runAsync(() => SampleDataSeeder.seedFivePerModuleSampleData(wipeFirst: true));
    // Calling again with wipeFirst: false must stay idempotent without duplicates
    await tester.runAsync(() => SampleDataSeeder.seedFivePerModuleSampleData(wipeFirst: false));

    final parties = (await tester.runAsync(() => partyRepo.getAllParties()))!;
    final challans = (await tester.runAsync(() => docRepo.getDocuments(docType: 'challan')))!;
    final bills = (await tester.runAsync(() => docRepo.getDocuments()))!.where((d) => !d.isChallan).toList();
    final txs = (await tester.runAsync(() => txRepo.getTransactions()))!;
    final workers = (await tester.runAsync(() => workerRepo.getAllWorkers()))!;
    final katai = (await tester.runAsync(() => workerRepo.getKataiEntries()))!;
    final invRows = (await tester.runAsync(() async {
      final db = await DatabaseHelper.instance.database;
      return db.query('inventory_items');
    }))!;
    final payRows = (await tester.runAsync(() async {
      final db = await DatabaseHelper.instance.database;
      return db.query('worker_payments');
    }))!;

    expect(parties.length, 5);
    expect(invRows.length, 5);
    expect(challans.length, 6); // 5 active challans (DC-501..DC-505) + 1 converted (DC-500)
    expect(bills.length, 5); // KB-501, INV-502, KB-503, PB-504, and converted KB/bill
    expect(txs.length, greaterThanOrEqualTo(10)); // receipts, payments, expenses, capital, other income, cash_to_bank, karigar payouts
    expect(workers.length, 5);
    expect(katai.length, 5);
    expect(payRows.length, 5);

    // Check Dashboard math identity: Inflow - Outflow == Cash + Bank (All Time & Today)
    for (final period in ['today', 'all']) {
      final summary = (await tester.runAsync(() => dashboardRepo.getDashboardSummary(period: period)))!;
      expect(
        (summary.cashBalance + summary.bankBalance - (summary.todayInflow - summary.todayOutflow)).abs(),
        lessThan(0.01),
      );
    }

    // Pump & verify every screen renders all 5-each sample data cleanly with zero overflows
    await tester.pumpWidget(_wrapScreen(const MainNavigationScreen()));
    await _pumpSettleSafe(tester);
    expect(find.textContaining('Cash Breakdown'), findsOneWidget);

    await tester.pumpWidget(_wrapScreen(const PartiesListScreen()));
    await _pumpSettleSafe(tester);
    expect(find.textContaining('Shree Balaji Wholesale'), findsWidgets);
    expect(find.textContaining('Jay Ambe Yarn Mill'), findsWidgets);

    final balaji = parties.firstWhere((p) => p.name == 'Shree Balaji Wholesale');
    await tester.pumpWidget(_wrapScreen(PartyLedgerScreen(partyId: balaji.id!)));
    await _pumpSettleSafe(tester);
    expect(find.textContaining('Opening'), findsWidgets);
    expect(find.textContaining('Shree Balaji Wholesale'), findsWidgets);

    await tester.pumpWidget(_wrapScreen(const ChallansListScreen()));
    await _pumpUntilLoaded(tester);
    await tester.scrollUntilVisible(
      find.textContaining('DC-504'),
      180.0,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.textContaining('DC-504'), findsWidgets);
    await tester.scrollUntilVisible(
      find.textContaining('DC-501'),
      180.0,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.textContaining('DC-501'), findsWidgets);

    await tester.pumpWidget(_wrapScreen(const BillsListScreen()));
    await _pumpUntilLoaded(tester);
    await tester.scrollUntilVisible(
      find.textContaining('KB-501'),
      180.0,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.textContaining('KB-501'), findsWidgets);
    await tester.scrollUntilVisible(
      find.textContaining('INV-502'),
      180.0,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.textContaining('INV-502'), findsWidgets);

    await tester.pumpWidget(_wrapScreen(const CashbookScreen()));
    await _pumpUntilLoaded(tester);
    expect(find.textContaining('Receive'), findsWidgets);

    await tester.pumpWidget(_wrapScreen(const DueTrackingScreen()));
    await _pumpUntilLoaded(tester);
    expect(find.textContaining('Shree Balaji Wholesale'), findsWidgets);

    await tester.pumpWidget(_wrapScreen(const InventoryCatalogHubScreen()));
    await _pumpUntilLoaded(tester);
    expect(find.textContaining('Zari'), findsWidgets);

    await tester.pumpWidget(_wrapScreen(const CatalogScreen()));
    await _pumpUntilLoaded(tester);
    expect(find.textContaining('SM-'), findsWidgets);

    await tester.pumpWidget(_wrapScreen(const WorkerManagementScreen()));
    await _pumpUntilLoaded(tester);
    expect(find.textContaining('Kishore Jadeja'), findsWidgets);

    final raju = workers.firstWhere((w) => w.name == 'Raju Solanki');
    await tester.pumpWidget(_wrapScreen(WorkerLedgerScreen(workerId: raju.id!, repository: workerRepo)));
    await _pumpUntilLoaded(tester);
    expect(find.textContaining('Raju Solanki'), findsWidgets);

    await tester.pumpWidget(_wrapScreen(const KarigarReportScreen()));
    await _pumpUntilLoaded(tester);
    expect(find.textContaining('Kishore Jadeja'), findsWidgets);

    await tester.pumpWidget(_wrapScreen(const ReportsScreen()));
    await _pumpUntilLoaded(tester);

    await tester.pumpWidget(_wrapScreen(const SettingsScreen()));
    await _pumpUntilLoaded(tester);
    await tester.scrollUntilVisible(
      find.textContaining('Load 5-Each Test Sample Data'),
      200.0,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.textContaining('Load 5-Each Test Sample Data'), findsOneWidget);

    await tester.pumpWidget(_wrapScreen(MoreMenuScreen(onDataReload: () {})));
    await _pumpUntilLoaded(tester);
  });
}
