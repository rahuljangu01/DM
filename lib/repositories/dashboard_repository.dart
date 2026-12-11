import 'package:intl/intl.dart';
import '../core/database/database_helper.dart';
import '../core/database/database_tables.dart';
import '../models/dashboard_summary.dart';
import 'transaction_repository.dart';

class DashboardRepository {
  final DatabaseHelper _dbHelper;
  final TransactionRepository _txRepo;

  DashboardRepository({DatabaseHelper? dbHelper, TransactionRepository? txRepo})
      : _dbHelper = dbHelper ?? DatabaseHelper.instance,
        _txRepo = txRepo ?? TransactionRepository(dbHelper: dbHelper ?? DatabaseHelper.instance);

  Future<DashboardSummary> getDashboardSummary({String period = 'today'}) async {
    final db = await _dbHelper.database;
    final now = DateTime.now();
    final todayStr = DateFormat('yyyy-MM-dd').format(now);

    // Determine period date filter:
    // 'today': today only
    // 'week': past 7 days (rolling week) to today
    // 'month': 1st of current month (or past 30 days) to today
    // 'all': all historical records without date limit
    String? startFilterDate;
    if (period == 'today') {
      startFilterDate = todayStr;
    } else if (period == 'week') {
      final startOfWeek = now.subtract(const Duration(days: 6));
      startFilterDate = DateFormat('yyyy-MM-dd').format(DateTime(startOfWeek.year, startOfWeek.month, startOfWeek.day));
    } else if (period == 'month') {
      final monthFirst = DateTime(now.year, now.month, 1);
      final startOfMonth = now.day < 7 ? now.subtract(const Duration(days: 29)) : monthFirst;
      startFilterDate = DateFormat('yyyy-MM-dd').format(DateTime(startOfMonth.year, startOfMonth.month, startOfMonth.day));
    } else {
      // 'all'
      startFilterDate = null;
    }

    // 1. Receipts in period
    final receiptsRes = startFilterDate != null
        ? await db.rawQuery('''
            SELECT SUM(amount_paise) as total
            FROM ${DatabaseTables.tableTransactions}
            WHERE SUBSTR(transaction_date, 1, 10) >= ? AND SUBSTR(transaction_date, 1, 10) <= ? AND transaction_type = 'customer_receipt'
          ''', [startFilterDate, todayStr])
        : await db.rawQuery('''
            SELECT SUM(amount_paise) as total
            FROM ${DatabaseTables.tableTransactions}
            WHERE transaction_type = 'customer_receipt'
          ''');
    final periodReceipts = ((receiptsRes.first['total'] as num?)?.toDouble() ?? 0.0) / 100.0;

    // 2. Payments in period
    final paymentsRes = startFilterDate != null
        ? await db.rawQuery('''
            SELECT SUM(amount_paise) as total
            FROM ${DatabaseTables.tableTransactions}
            WHERE SUBSTR(transaction_date, 1, 10) >= ? AND SUBSTR(transaction_date, 1, 10) <= ? AND transaction_type = 'supplier_payment'
          ''', [startFilterDate, todayStr])
        : await db.rawQuery('''
            SELECT SUM(amount_paise) as total
            FROM ${DatabaseTables.tableTransactions}
            WHERE transaction_type = 'supplier_payment'
          ''');
    final periodPayments = ((paymentsRes.first['total'] as num?)?.toDouble() ?? 0.0) / 100.0;

    // 3. Receivables & Payables for period:
    // Both 'all' and scoped periods compute directly from source documents & transactions
    // so cached party balances or unlinked payments can never cause All Time < This Month.
    double totalReceivables = 0.0;
    double totalPayables = 0.0;
    int customerCount = 0;
    int supplierCount = 0;

    if (startFilterDate == null) {
      final partyBalances = await db.rawQuery('''
        SELECT p.type, ${DatabaseTables.livePartyBalanceExpr('p')} AS live_balance_paise
        FROM ${DatabaseTables.tableParties} p
        WHERE p.is_archived = 0
      ''');
      for (final p in partyBalances) {
        final bal = (p['live_balance_paise'] as num?)?.toDouble() ?? 0.0;
        final type = p['type'] as String? ?? 'customer';
        if (type == 'customer' || type == 'both') customerCount++;
        if (type == 'supplier' || type == 'both') supplierCount++;

        if (bal > 0) {
          totalReceivables += (bal / 100.0);
        } else if (bal < 0) {
          totalPayables += (bal.abs() / 100.0);
        }
      }
    } else {
      // Period Receivables & Payables: unpaid outward/inward docs in period, capped per-party
      // by that party's actual live net balance so advances/unlinked payments don't misreport dues.
      final periodPartyRows = await db.rawQuery('''
        SELECT
          p.id,
          COALESCE(SUM(CASE
            WHEN SUBSTR(d.doc_date, 1, 10) >= ? AND SUBSTR(d.doc_date, 1, 10) <= ?
              AND ${DatabaseTables.activeOutwardDocsWhere('d')} AND d.is_cancelled = 0
            THEN d.remaining_balance_paise ELSE 0 END), 0) AS period_outward_unpaid_paise,
          COALESCE(SUM(CASE
            WHEN SUBSTR(d.doc_date, 1, 10) >= ? AND SUBSTR(d.doc_date, 1, 10) <= ?
              AND ${DatabaseTables.activeInwardDocsWhere('d')} AND d.is_cancelled = 0
            THEN d.remaining_balance_paise ELSE 0 END), 0) AS period_inward_unpaid_paise,
          ${DatabaseTables.livePartyBalanceExpr('p')} AS live_balance_paise
        FROM ${DatabaseTables.tableParties} p
        LEFT JOIN ${DatabaseTables.tableDocuments} d ON d.party_id = p.id
        WHERE p.is_archived = 0
        GROUP BY p.id
      ''', [startFilterDate, todayStr, startFilterDate, todayStr]);

      for (final row in periodPartyRows) {
        final periodOutwardUnpaid = (row['period_outward_unpaid_paise'] as num?)?.toInt() ?? 0;
        final periodInwardUnpaid = (row['period_inward_unpaid_paise'] as num?)?.toInt() ?? 0;
        final liveBal = (row['live_balance_paise'] as num?)?.toInt() ?? 0;
        if (periodOutwardUnpaid > 0 && liveBal > 0) {
          final due = periodOutwardUnpaid < liveBal ? periodOutwardUnpaid : liveBal;
          totalReceivables += due / 100.0;
          customerCount++;
        }
        if (periodInwardUnpaid > 0 && liveBal < 0) {
          final netPayable = -liveBal;
          final due = periodInwardUnpaid < netPayable ? periodInwardUnpaid : netPayable;
          totalPayables += due / 100.0;
          supplierCount++;
        }
      }
    }

    // 4. Cash and Bank Balances for period:
    // If 'all': entire physical shop cash & bank account balances
    // If period ('today', 'week', 'month'): exact signed liquid movement during that period (no synthetic 40/60 split)
    double cashBalance = 0.0;
    double bankBalance = 0.0;
    double periodInflow = 0.0;
    double periodOutflow = 0.0;
    double periodExpenses = 0.0;

    if (startFilterDate == null) {
      final liquidBalances = await _txRepo.getLiquidBalances();
      cashBalance = liquidBalances['cash'] ?? 0.0;
      bankBalance = liquidBalances['bank'] ?? 0.0;
      periodInflow = liquidBalances['inflow'] ?? 0.0;
      periodOutflow = liquidBalances['outflow'] ?? 0.0;
      periodExpenses = liquidBalances['expenses'] ?? 0.0;
    } else {
      final periodTxList = await db.rawQuery('''
        SELECT transaction_type, amount_paise, payment_method
        FROM ${DatabaseTables.tableTransactions}
        WHERE SUBSTR(transaction_date, 1, 10) >= ? AND SUBSTR(transaction_date, 1, 10) <= ?
      ''', [startFilterDate, todayStr]);

      final periodBalances = TransactionRepository.calculateLiquidFromRows(periodTxList);
      cashBalance = periodBalances['cash'] ?? 0.0;
      bankBalance = periodBalances['bank'] ?? 0.0;
      periodInflow = periodBalances['inflow'] ?? 0.0;
      periodOutflow = periodBalances['outflow'] ?? 0.0;
      periodExpenses = periodBalances['expenses'] ?? 0.0;
    }

    // 5. Sales in period (Kaccha bills, tax invoices, and unconverted delivery challans)
    final salesRes = startFilterDate != null
        ? await db.rawQuery('''
            SELECT SUM(grand_total_paise) as total
            FROM ${DatabaseTables.tableDocuments}
            WHERE SUBSTR(doc_date, 1, 10) >= ? AND SUBSTR(doc_date, 1, 10) <= ? AND ${DatabaseTables.activeOutwardDocsWhere()} AND is_cancelled = 0
          ''', [startFilterDate, todayStr])
        : await db.rawQuery('''
            SELECT SUM(grand_total_paise) as total
            FROM ${DatabaseTables.tableDocuments}
            WHERE ${DatabaseTables.activeOutwardDocsWhere()} AND is_cancelled = 0
          ''');
    final periodSales = ((salesRes.first['total'] as num?)?.toDouble() ?? 0.0) / 100.0;

    // 6. Purchases in period (supplier payment transactions or purchase entries)
    final purchasesRes = startFilterDate != null
        ? await db.rawQuery('''
            SELECT SUM(amount_paise) as total
            FROM ${DatabaseTables.tableTransactions}
            WHERE SUBSTR(transaction_date, 1, 10) >= ? AND SUBSTR(transaction_date, 1, 10) <= ? AND transaction_type = 'supplier_payment'
          ''', [startFilterDate, todayStr])
        : await db.rawQuery('''
            SELECT SUM(amount_paise) as total
            FROM ${DatabaseTables.tableTransactions}
            WHERE transaction_type = 'supplier_payment'
          ''');
    final periodPurchases = ((purchasesRes.first['total'] as num?)?.toDouble() ?? 0.0) / 100.0;

    // 7. Overdue Payments
    final overdueRes = await db.rawQuery('''
      SELECT COUNT(*) as count, SUM(d.remaining_balance_paise) as total
      FROM ${DatabaseTables.tableDocuments} d
      JOIN ${DatabaseTables.tableParties} p ON p.id = d.party_id
      WHERE p.is_archived = 0
        AND d.due_date IS NOT NULL AND SUBSTR(d.due_date, 1, 10) < ?
        AND ${DatabaseTables.activeOutwardDocsWhere('d')}
        AND d.remaining_balance_paise > 0
        AND d.is_cancelled = 0
    ''', [todayStr]);
    final overdueCount = (overdueRes.first['count'] as num?)?.toInt() ?? 0;
    final overdueAmount = ((overdueRes.first['total'] as num?)?.toDouble() ?? 0.0) / 100.0;

    // 8. Monthly Trends for last 6 months
    final List<MonthlyTrendPoint> monthlyTrends = [];
    for (int i = 5; i >= 0; i--) {
      final monthDate = DateTime(now.year, now.month - i, 1);
      final monthLabel = DateFormat('MMM').format(monthDate);
      final monthPrefix = DateFormat('yyyy-MM').format(monthDate);

      // Monthly sales
      final mSalesRes = await db.rawQuery('''
        SELECT SUM(grand_total_paise) as total
        FROM ${DatabaseTables.tableDocuments}
        WHERE doc_date LIKE ? AND ${DatabaseTables.activeOutwardDocsWhere()} AND is_cancelled = 0
      ''', ['$monthPrefix%']);
      final mSales = ((mSalesRes.first['total'] as num?)?.toDouble() ?? 0.0) / 100.0;

      // Monthly collections / receipts
      final mReceiptsRes = await db.rawQuery('''
        SELECT SUM(amount_paise) as total
        FROM ${DatabaseTables.tableTransactions}
        WHERE transaction_date LIKE ? AND transaction_type = 'customer_receipt'
      ''', ['$monthPrefix%']);
      final mReceipts = ((mReceiptsRes.first['total'] as num?)?.toDouble() ?? 0.0) / 100.0;

      // Monthly expenses
      final mExpRes = await db.rawQuery('''
        SELECT SUM(amount_paise) as total
        FROM ${DatabaseTables.tableTransactions}
        WHERE transaction_date LIKE ? AND transaction_type = 'expense'
      ''', ['$monthPrefix%']);
      final mExp = ((mExpRes.first['total'] as num?)?.toDouble() ?? 0.0) / 100.0;

      monthlyTrends.add(MonthlyTrendPoint(
        month: monthLabel,
        sales: mSales,
        receipts: mReceipts,
        expenses: mExp,
      ));
    }

    // 8B. Weekly Trends for last 7 rolling days
    final List<MonthlyTrendPoint> weeklyTrends = [];
    for (int i = 6; i >= 0; i--) {
      final dayDate = now.subtract(Duration(days: i));
      final dayStr = DateFormat('yyyy-MM-dd').format(dayDate);
      final dayLabel = DateFormat('d MMM').format(dayDate);

      // Daily sales
      final dSalesRes = await db.rawQuery('''
        SELECT SUM(grand_total_paise) as total
        FROM ${DatabaseTables.tableDocuments}
        WHERE SUBSTR(doc_date, 1, 10) = ? AND ${DatabaseTables.activeOutwardDocsWhere()} AND is_cancelled = 0
      ''', [dayStr]);
      final dSales = ((dSalesRes.first['total'] as num?)?.toDouble() ?? 0.0) / 100.0;

      // Daily collections / receipts
      final dReceiptsRes = await db.rawQuery('''
        SELECT SUM(amount_paise) as total
        FROM ${DatabaseTables.tableTransactions}
        WHERE SUBSTR(transaction_date, 1, 10) = ? AND transaction_type = 'customer_receipt'
      ''', [dayStr]);
      final dReceipts = ((dReceiptsRes.first['total'] as num?)?.toDouble() ?? 0.0) / 100.0;

      // Daily expenses
      final dExpRes = await db.rawQuery('''
        SELECT SUM(amount_paise) as total
        FROM ${DatabaseTables.tableTransactions}
        WHERE SUBSTR(transaction_date, 1, 10) = ? AND transaction_type = 'expense'
      ''', [dayStr]);
      final dExp = ((dExpRes.first['total'] as num?)?.toDouble() ?? 0.0) / 100.0;

      weeklyTrends.add(MonthlyTrendPoint(
        month: dayLabel,
        sales: dSales,
        receipts: dReceipts,
        expenses: dExp,
      ));
    }

    // 9. Inventory Stock Health (Total Stock & Low Stock Items)
    int lowStockCount = 0;
    double totalStockQty = 0.0;
    try {
      final lowStockRes = await db.rawQuery('''
        SELECT COUNT(*) as cnt
        FROM ${DatabaseTables.tableInventoryItems}
        WHERE is_active = 1 AND current_stock <= low_stock_warning_qty
      ''');
      lowStockCount = (lowStockRes.first['cnt'] as num?)?.toInt() ?? 0;

      final allStockRes = await db.rawQuery('''
        SELECT SUM(current_stock) as total_qty
        FROM ${DatabaseTables.tableInventoryItems}
        WHERE is_active = 1
      ''');
      totalStockQty = (allStockRes.first['total_qty'] as num?)?.toDouble() ?? 0.0;
    } catch (_) {}

    // 10. Recent Transactions Feed
    final List<RecentActivityItem> recentActivities = [];
    try {
      final recentTxRes = startFilterDate != null
          ? await db.rawQuery('''
              SELECT t.amount_paise, t.transaction_type, t.transaction_date, t.payment_method, t.notes, p.name as party_name
              FROM ${DatabaseTables.tableTransactions} t
              LEFT JOIN ${DatabaseTables.tableParties} p ON t.party_id = p.id
              WHERE SUBSTR(t.transaction_date, 1, 10) >= ? AND SUBSTR(t.transaction_date, 1, 10) <= ?
              ORDER BY t.transaction_date DESC, t.id DESC
              LIMIT 10
            ''', [startFilterDate, todayStr])
          : await db.rawQuery('''
              SELECT t.amount_paise, t.transaction_type, t.transaction_date, t.payment_method, t.notes, p.name as party_name
              FROM ${DatabaseTables.tableTransactions} t
              LEFT JOIN ${DatabaseTables.tableParties} p ON t.party_id = p.id
              ORDER BY t.transaction_date DESC, t.id DESC
              LIMIT 10
            ''');

      for (final r in recentTxRes) {
        final type = r['transaction_type'] as String? ?? '';
        final partyName = (r['party_name'] as String?)?.trim();
        final notes = (r['notes'] as String?)?.trim();
        final amt = ((r['amount_paise'] as num?)?.toDouble() ?? 0.0) / 100.0;
        final date = r['transaction_date'] as String? ?? '';
        final method = (r['payment_method'] as String? ?? 'CASH').toUpperCase();

        final bool isCredit = type == 'customer_receipt' ||
            type == 'other_income' ||
            type == 'owner_capital' ||
            type == 'bank_to_cash';
        String title = (partyName != null && partyName.isNotEmpty)
            ? partyName
            : (notes != null && notes.isNotEmpty ? notes : 'Shop Transaction');
        String subtitle = '$method • $date';
        if (type == 'customer_receipt') subtitle = 'Received ($method) • $date';
        if (type == 'supplier_payment') subtitle = 'Paid to Party ($method) • $date';
        if (type == 'expense') {
          if (partyName == null || partyName.isEmpty) {
            title = (notes != null && notes.isNotEmpty) ? notes : 'Shop Expense (Kharcha)';
          }
          subtitle = 'Expense ($method) • $date';
        }
        if (type == 'other_income') subtitle = 'Other Income ($method) • $date';
        if (type == 'owner_capital') subtitle = 'Opening / Capital ($method) • $date';
        if (type == 'owner_withdrawal') subtitle = 'Owner Withdrawal ($method) • $date';
        if (type == 'bank_to_cash') {
          title = 'Bank ➔ Shop Cash';
          subtitle = 'Cash Transfer • $date';
        }
        if (type == 'cash_to_bank') {
          title = 'Shop Cash ➔ Bank';
          subtitle = 'Bank Deposit • $date';
        }

        recentActivities.add(RecentActivityItem(
          title: title,
          subtitle: subtitle,
          amount: amt,
          isCredit: isCredit,
          date: date,
          badge: method,
        ));
      }
    } catch (_) {}

    // 11. Gross & Net Profit Calculation for selected period
    double estimatedProfit = 0.0;
    try {
      final pnlSalesRes = startFilterDate != null
          ? await db.rawQuery('''
              SELECT SUM(grand_total_paise) as total_sales
              FROM ${DatabaseTables.tableDocuments}
              WHERE SUBSTR(doc_date, 1, 10) >= ? AND SUBSTR(doc_date, 1, 10) <= ? AND ${DatabaseTables.activeOutwardDocsWhere()} AND is_cancelled = 0
            ''', [startFilterDate, todayStr])
          : await db.rawQuery('''
              SELECT SUM(grand_total_paise) as total_sales
              FROM ${DatabaseTables.tableDocuments}
              WHERE ${DatabaseTables.activeOutwardDocsWhere()} AND is_cancelled = 0
            ''');
      final periodSalesTotal = ((pnlSalesRes.first['total_sales'] as num?)?.toDouble() ?? 0.0) / 100.0;

      final pnlExpRes = startFilterDate != null
          ? await db.rawQuery('''
              SELECT SUM(amount_paise) as total_expenses
              FROM ${DatabaseTables.tableTransactions}
              WHERE SUBSTR(transaction_date, 1, 10) >= ? AND SUBSTR(transaction_date, 1, 10) <= ? AND transaction_type = 'expense'
            ''', [startFilterDate, todayStr])
          : await db.rawQuery('''
              SELECT SUM(amount_paise) as total_expenses
              FROM ${DatabaseTables.tableTransactions}
              WHERE transaction_type = 'expense'
            ''');
      final periodExpensesTotal = ((pnlExpRes.first['total_expenses'] as num?)?.toDouble() ?? 0.0) / 100.0;

      final costRes = startFilterDate != null
          ? await db.rawQuery('''
              SELECT SUM(di.quantity * COALESCE(inv.purchase_rate_paise, di.rate_paise * 0.65)) as total_cost
              FROM ${DatabaseTables.tableDocumentItems} di
              JOIN ${DatabaseTables.tableDocuments} d ON di.document_id = d.id
              LEFT JOIN ${DatabaseTables.tableInventoryItems} inv ON di.inventory_item_id = inv.id
              WHERE SUBSTR(d.doc_date, 1, 10) >= ? AND SUBSTR(d.doc_date, 1, 10) <= ? AND ${DatabaseTables.activeOutwardDocsWhere('d')} AND d.is_cancelled = 0
            ''', [startFilterDate, todayStr])
          : await db.rawQuery('''
              SELECT SUM(di.quantity * COALESCE(inv.purchase_rate_paise, di.rate_paise * 0.65)) as total_cost
              FROM ${DatabaseTables.tableDocumentItems} di
              JOIN ${DatabaseTables.tableDocuments} d ON di.document_id = d.id
              LEFT JOIN ${DatabaseTables.tableInventoryItems} inv ON di.inventory_item_id = inv.id
              WHERE ${DatabaseTables.activeOutwardDocsWhere('d')} AND d.is_cancelled = 0
            ''');
      final totalCost = ((costRes.first['total_cost'] as num?)?.toDouble() ?? 0.0) / 100.0;

      final grossProfit = periodSalesTotal - totalCost;
      estimatedProfit = grossProfit - periodExpensesTotal;
      if (estimatedProfit < 0 && periodSalesTotal == 0) {
        estimatedProfit = 0.0;
      }
    } catch (_) {}

    return DashboardSummary(
      period: period,
      todayReceipts: periodReceipts,
      todayPayments: periodPayments,
      todayInflow: periodInflow,
      todayOutflow: periodOutflow,
      todayExpenses: periodExpenses,
      totalReceivables: totalReceivables,
      totalPayables: totalPayables,
      cashBalance: cashBalance,
      bankBalance: bankBalance,
      todaySales: periodSales,
      todayPurchases: periodPurchases,
      overdueAmount: overdueAmount,
      overdueCount: overdueCount,
      customerCount: customerCount,
      supplierCount: supplierCount,
      lowStockCount: lowStockCount,
      totalStockQty: totalStockQty,
      estimatedProfit: estimatedProfit,
      monthlyTrends: monthlyTrends,
      weeklyTrends: weeklyTrends,
      recentActivities: recentActivities,
    );
  }
}
