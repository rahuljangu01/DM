import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_colors.dart';
import '../../core/localization/language_provider.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/share_helper.dart';
import '../../models/worker.dart';
import '../../models/worker_attendance.dart';
import '../../models/machine_katai_entry.dart';
import '../../repositories/worker_repository.dart';
import '../../widgets/empty_state.dart';

class KarigarReportScreen extends StatefulWidget {
  final WorkerRepository? repository;
  final int? initialWorkerId;

  const KarigarReportScreen({
    super.key,
    this.repository,
    this.initialWorkerId,
  });

  @override
  State<KarigarReportScreen> createState() => _KarigarReportScreenState();
}

class _KarigarReportScreenState extends State<KarigarReportScreen> {
  late WorkerRepository _repo;
  List<Worker> _workers = [];
  Worker? _selectedWorker;
  bool _isLoadingWorkers = true;
  bool _isLoadingReport = false;

  // Search & Filter
  final TextEditingController _searchController = TextEditingController();

  // Period: 'monthly', 'daywise', 'all'
  String _periodType = 'monthly';
  DateTime _currentMonth = DateTime(DateTime.now().year, DateTime.now().month, 1);
  DateTime _daywiseDate = DateTime.now();
  DateTimeRange? _customRange;

  // Loaded Report Data
  Map<String, dynamic>? _reportData;

  @override
  void initState() {
    super.initState();
    _repo = widget.repository ?? WorkerRepository();
    _loadWorkers();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadWorkers() async {
    setState(() => _isLoadingWorkers = true);
    final workers = await _repo.getAllWorkers();
    Worker? initial;
    if (widget.initialWorkerId != null) {
      initial = workers.where((w) => w.id == widget.initialWorkerId).firstOrNull;
    }
    initial ??= workers.firstOrNull;

    if (mounted) {
      setState(() {
        _workers = workers;
        _selectedWorker = initial;
        _isLoadingWorkers = false;
      });
      if (_selectedWorker != null) {
        _loadReport();
      }
    }
  }

  (String?, String?) _getDateRangeStrings() {
    final fmt = DateFormat('yyyy-MM-dd');
    if (_periodType == 'monthly') {
      final start = DateTime(_currentMonth.year, _currentMonth.month, 1);
      final lastDay = DateTime(_currentMonth.year, _currentMonth.month + 1, 0);
      return (fmt.format(start), fmt.format(lastDay));
    } else if (_periodType == 'daywise') {
      if (_customRange != null) {
        return (fmt.format(_customRange!.start), fmt.format(_customRange!.end));
      }
      final dateStr = fmt.format(_daywiseDate);
      return (dateStr, dateStr);
    } else {
      // 'all'
      return (null, null);
    }
  }

  Future<void> _loadReport() async {
    if (_selectedWorker == null || _selectedWorker!.id == null) return;
    setState(() => _isLoadingReport = true);
    final (start, end) = _getDateRangeStrings();
    final data = await _repo.getWorkerComprehensiveReport(
      workerId: _selectedWorker!.id!,
      startDate: start,
      endDate: end,
    );
    if (mounted) {
      setState(() {
        _reportData = data;
        _isLoadingReport = false;
      });
    }
  }

  void _shareReportViaWhatsApp(LanguageProvider lang) {
    if (_selectedWorker == null || _reportData == null) return;
    final w = _selectedWorker!;
    final data = _reportData!;
    final isHi = lang.isHindi;

    String periodLabel = '';
    if (_periodType == 'monthly') {
      periodLabel = DateFormat('MMMM yyyy').format(_currentMonth);
    } else if (_periodType == 'daywise') {
      if (_customRange != null) {
        periodLabel = '${DateFormat('dd/MM/yyyy').format(_customRange!.start)} से ${DateFormat('dd/MM/yyyy').format(_customRange!.end)}';
      } else {
        periodLabel = DateFormat('dd/MM/yyyy (EEEE)').format(_daywiseDate);
      }
    } else {
      periodLabel = isHi ? 'कुल (अब तक का पूरा रिकॉर्ड)' : 'All Time';
    }

    final presentDays = data['presentDays'] ?? 0;
    final absentDays = data['absentDays'] ?? 0;
    final halfDays = data['halfDays'] ?? 0;
    final totalWorkedHours = (data['totalWorkedHours'] as num?)?.toDouble() ?? 0.0;
    final totalLeaveHours = (data['totalLeaveHours'] as num?)?.toDouble() ?? 0.0;
    final totalOtHours = (data['totalOtHours'] as num?)?.toDouble() ?? 0.0;

    final totalKataiEntries = data['totalKataiEntries'] ?? 0;
    final totalKataiMeters = (data['totalKataiMeters'] as num?)?.toDouble() ?? 0.0;

    final totalAdvancePaise = data['totalAdvancePaise'] ?? 0;
    final totalWagePaidPaise = data['totalWagePaidPaise'] ?? 0;
    final totalEarnedPaise = data['totalEarnedPaise'] ?? 0;
    final netPayablePaise = data['netPayablePaise'] ?? 0;

    final whStr = totalWorkedHours.toStringAsFixed(totalWorkedHours.truncateToDouble() == totalWorkedHours ? 0 : 1);
    final lhStr = totalLeaveHours.toStringAsFixed(totalLeaveHours.truncateToDouble() == totalLeaveHours ? 0 : 1);
    final otStr = totalOtHours.toStringAsFixed(totalOtHours.truncateToDouble() == totalOtHours ? 0 : 1);

    final msg = isHi
        ? '''
📋 *DM LACE SURAT - कारीगर समग्र रिपोर्ट*
━━━━━━━━━━━━━━━━━━━━
👤 *कारीगर:* ${w.name} (${w.machineNumber ?? 'General'}, ${w.wageTypeDisplay(true)})
📱 *मोबाइल:* ${w.phone ?? '-'}
📅 *अवधि:* $periodLabel
━━━━━━━━━━━━━━━━━━━━
⏱️ *हाज़िरी व शिफ्ट घंटे (12 Hr/दिन आधार):*
• उपस्थित (P): $presentDays दिन
• अनुपस्थित (A): $absentDays दिन
• हाफ डे (H): $halfDays दिन
• कुल ड्यूटी समय: $whStr घंटे | छुट्टी: $lhStr घंटे
${totalOtHours > 0 ? '• ओवरटाइम: $otStr घंटे\n' : ''}
✂️ *कटाई उत्पादन:*
• कुल उत्पादन: ${totalKataiMeters.toStringAsFixed(1)} मीटर ($totalKataiEntries थान/रिकॉर्ड)

💰 *मासिक पगार व एडवांस हिसाब:*
• तय मासिक पगार: ₹ ${CurrencyFormatter.format(w.rateRupees, includeSymbol: false)} / माह
• अर्जित पगार: ₹ ${CurrencyFormatter.format(CurrencyFormatter.paiseToRupees(totalEarnedPaise), includeSymbol: false)}
• कुल एडवांस / खर्चा: ₹ ${CurrencyFormatter.format(CurrencyFormatter.paiseToRupees(totalAdvancePaise), includeSymbol: false)}
• चुकाया गया पगार: ₹ ${CurrencyFormatter.format(CurrencyFormatter.paiseToRupees(totalWagePaidPaise), includeSymbol: false)}
━━━━━━━━━━━━━━━━━━━━
⚖️ *${netPayablePaise >= 0 ? 'कारीगर को देना बाकी' : 'कारीगर से लेना बाकी (एडवांस)'}:* *₹ ${CurrencyFormatter.format(CurrencyFormatter.paiseToRupees(netPayablePaise.abs()), includeSymbol: false)}*
━━━━━━━━━━━━━━━━━━━━
🙏 _DM Lace Surat • सूरत टेक्सटाइल मार्केट_
'''
        : '''
📋 *DM LACE SURAT - Worker Performance Report*
━━━━━━━━━━━━━━━━━━━━
👤 *Worker:* ${w.name} (${w.machineNumber ?? 'General'}, ${w.wageTypeDisplay(false)})
📱 *Phone:* ${w.phone ?? '-'}
📅 *Period:* $periodLabel
━━━━━━━━━━━━━━━━━━━━
⏱️ *Attendance & Duty Hours (12 Hr Shift Basis):*
• Present (P): $presentDays days
• Absent (A): $absentDays days
• Half Day (H): $halfDays days
• Total Duty: $whStr hrs | Leave: $lhStr hrs
${totalOtHours > 0 ? '• Overtime: $otStr hrs\n' : ''}
✂️ *Production & Katai:*
• Total Output: ${totalKataiMeters.toStringAsFixed(1)} mtr ($totalKataiEntries entries)

💰 *Monthly Salary & Advances Settlement:*
• Base Salary: ₹ ${CurrencyFormatter.format(w.rateRupees, includeSymbol: false)} / mo
• Earned Salary: ₹ ${CurrencyFormatter.format(CurrencyFormatter.paiseToRupees(totalEarnedPaise), includeSymbol: false)}
• Advances Taken: ₹ ${CurrencyFormatter.format(CurrencyFormatter.paiseToRupees(totalAdvancePaise), includeSymbol: false)}
• Salary Paid Out: ₹ ${CurrencyFormatter.format(CurrencyFormatter.paiseToRupees(totalWagePaidPaise), includeSymbol: false)}
━━━━━━━━━━━━━━━━━━━━
⚖️ *${netPayablePaise >= 0 ? 'Net Payable to Worker' : 'Advance Receivable'}:* *₹ ${CurrencyFormatter.format(CurrencyFormatter.paiseToRupees(netPayablePaise.abs()), includeSymbol: false)}*
━━━━━━━━━━━━━━━━━━━━
🙏 _DM Lace Surat • Surat Textile Market_
''';

    ShareHelper.shareText(msg, subject: '${w.name} - DM Lace Surat Report');
  }

  void _selectWorkerModal(LanguageProvider lang) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        String modalQuery = '';
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final filtered = _workers.where((w) {
              final q = modalQuery.trim().toLowerCase();
              return q.isEmpty ||
                  w.name.toLowerCase().contains(q) ||
                  (w.machineNumber ?? '').toLowerCase().contains(q) ||
                  (w.phone ?? '').contains(q);
            }).toList();

            return Container(
              height: MediaQuery.of(ctx).size.height * 0.7,
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              child: Column(
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFFCBD5E1),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        lang.tr(en: 'Select Karigar', hi: 'कारीगर चुनें'),
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                      Text(
                        '${filtered.length} ${lang.tr(en: 'Workers', hi: 'कारीगर')}',
                        style: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    height: 42,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: TextField(
                      autofocus: false,
                      onChanged: (val) => setModalState(() => modalQuery = val),
                      decoration: InputDecoration(
                        hintText: lang.tr(en: 'Search karigar by name or machine...', hi: 'कारीगर या मशीन से खोजें...'),
                        hintStyle: const TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
                        prefixIcon: const Icon(Icons.search_rounded, size: 20, color: Color(0xFF64748B)),
                        border: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: filtered.isEmpty
                        ? Center(
                            child: Text(
                              lang.tr(en: 'No workers found', hi: 'कोई कारीगर नहीं मिला'),
                              style: const TextStyle(color: Color(0xFF94A3B8)),
                            ),
                          )
                        : ListView.separated(
                            itemCount: filtered.length,
                            separatorBuilder: (_, _) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                            itemBuilder: (ctx, i) {
                              final worker = filtered[i];
                              final isSelected = worker.id == _selectedWorker?.id;
                              return ListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                leading: CircleAvatar(
                                  radius: 18,
                                  backgroundColor: isSelected
                                      ? AppColors.primaryGold
                                      : const Color(0xFF0F172A).withValues(alpha: 0.08),
                                  child: Text(
                                    worker.name.isNotEmpty ? worker.name[0].toUpperCase() : 'W',
                                    style: TextStyle(
                                      color: isSelected ? Colors.black : const Color(0xFF0F172A),
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                                title: Text(
                                  worker.name,
                                  style: TextStyle(
                                    fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                                    fontSize: 14,
                                    color: isSelected ? AppColors.primaryNavy : const Color(0xFF0F172A),
                                  ),
                                ),
                                subtitle: Text(
                                  '${worker.machineNumber ?? 'General'} • ${worker.wageTypeDisplay(lang.isHindi)}',
                                  style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                ),
                                trailing: isSelected
                                    ? const Icon(Icons.check_circle_rounded, color: AppColors.primaryNavy, size: 20)
                                    : null,
                                onTap: () {
                                  Navigator.pop(ctx);
                                  setState(() => _selectedWorker = worker);
                                  _loadReport();
                                },
                              );
                            },
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.watch<LanguageProvider>();

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: Text(
          lang.tr(en: 'Karigar Performance Report', hi: 'कारीगर हाज़िरी व कटाई रिपोर्ट'),
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16.5),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: AppColors.goldLight),
            tooltip: lang.tr(en: 'Refresh', hi: 'रिफ्रेश'),
            onPressed: _loadReport,
          ),
          IconButton(
            icon: const Icon(Icons.share_rounded, color: AppColors.goldLight),
            tooltip: lang.tr(en: 'Share Report on WhatsApp', hi: 'व्हाट्सएप पर शेयर करें'),
            onPressed: () => _shareReportViaWhatsApp(lang),
          ),
        ],
      ),
      body: _isLoadingWorkers
          ? const Center(child: CircularProgressIndicator(color: AppColors.primaryGold))
          : _workers.isEmpty
              ? EmptyState(
                  icon: Icons.people_outline_rounded,
                  title: lang.isHindi ? 'कोई कारीगर नहीं है' : 'No Workers Registered',
                  message: lang.isHindi ? 'पहले कारीगर जोड़ें।' : 'Add workers first.',
                )
              : Column(
                  children: [
                    // 1. Karigar Selector Bar
                    _buildWorkerSelectorBar(lang),

                    // 2. Period Filter Selector (Monthly / Daywise / All)
                    _buildPeriodFilterBar(lang),

                    // 3. Report Content
                    Expanded(
                      child: _isLoadingReport
                          ? const Center(child: CircularProgressIndicator(color: AppColors.primaryGold))
                          : _reportData == null
                              ? const SizedBox()
                              : _buildReportBody(lang),
                    ),
                  ],
                ),
    );
  }

  // =========================================================================
  // 1. Worker Selector Bar
  // =========================================================================
  Widget _buildWorkerSelectorBar(LanguageProvider lang) {
    final w = _selectedWorker;
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: InkWell(
        onTap: () => _selectWorkerModal(lang),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFCBD5E1)),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: const Color(0xFF0F172A),
                child: Text(
                  w?.name.isNotEmpty == true ? w!.name[0].toUpperCase() : 'W',
                  style: const TextStyle(color: AppColors.primaryGold, fontWeight: FontWeight.bold, fontSize: 13),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      w?.name ?? lang.tr(en: 'Select Worker', hi: 'कारीगर चुनें'),
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: Color(0xFF0F172A)),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${w?.machineNumber ?? 'General'} • ${w?.wageTypeDisplay(lang.isHindi) ?? ''}',
                      style: const TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFFCBD5E1)),
                ),
                child: Row(
                  children: [
                    Text(
                      lang.tr(en: 'Change', hi: 'बदलें'),
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: AppColors.primaryNavy),
                    ),
                    const SizedBox(width: 2),
                    const Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: AppColors.primaryNavy),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // =========================================================================
  // 2. Period Filter Bar (Monthly / Daywise / All)
  // =========================================================================
  Widget _buildPeriodFilterBar(LanguageProvider lang) {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      child: Column(
        children: [
          Row(
            children: [
              _buildPeriodTabChip('monthly', lang.tr(en: 'Monthly', hi: 'मासिक हिसाब')),
              const SizedBox(width: 8),
              _buildPeriodTabChip('daywise', lang.tr(en: 'Daywise', hi: 'दैनिक / तारीख')),
              const SizedBox(width: 8),
              _buildPeriodTabChip('all', lang.tr(en: 'All Time', hi: 'कुल / अब तक')),
            ],
          ),
          const SizedBox(height: 8),
          // Sub-bar for navigating months or choosing date
          if (_periodType == 'monthly') ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left_rounded, size: 22, color: Color(0xFF334155)),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    onPressed: () {
                      setState(() {
                        _currentMonth = DateTime(_currentMonth.year, _currentMonth.month - 1, 1);
                      });
                      _loadReport();
                    },
                  ),
                  Text(
                    DateFormat('MMMM yyyy').format(_currentMonth),
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right_rounded, size: 22, color: Color(0xFF334155)),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    onPressed: () {
                      setState(() {
                        _currentMonth = DateTime(_currentMonth.year, _currentMonth.month + 1, 1);
                      });
                      _loadReport();
                    },
                  ),
                ],
              ),
            ),
          ] else if (_periodType == 'daywise') ...[
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _daywiseDate,
                        firstDate: DateTime(2025),
                        lastDate: DateTime.now().add(const Duration(days: 30)),
                      );
                      if (picked != null) {
                        setState(() {
                          _daywiseDate = picked;
                          _customRange = null;
                        });
                        _loadReport();
                      }
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.calendar_today_rounded, size: 14, color: AppColors.primaryNavy),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _customRange != null
                                  ? '${DateFormat('dd/MM').format(_customRange!.start)} - ${DateFormat('dd/MM/yy').format(_customRange!.end)}'
                                  : DateFormat('dd MMM yyyy, EEEE').format(_daywiseDate),
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Color(0xFF0F172A)),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.date_range_rounded, size: 14),
                  label: Text(lang.tr(en: 'Range', hi: 'अवधि')),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: AppColors.primaryNavy,
                    side: const BorderSide(color: Color(0xFFCBD5E1)),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    textStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () async {
                    final pickedRange = await showDateRangePicker(
                      context: context,
                      firstDate: DateTime(2025),
                      lastDate: DateTime.now().add(const Duration(days: 30)),
                      initialDateRange: _customRange ?? DateTimeRange(
                        start: DateTime.now().subtract(const Duration(days: 7)),
                        end: DateTime.now(),
                      ),
                    );
                    if (pickedRange != null) {
                      setState(() {
                        _customRange = pickedRange;
                      });
                      _loadReport();
                    }
                  },
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPeriodTabChip(String value, String label) {
    final isSelected = _periodType == value;
    return Expanded(
      child: InkWell(
        onTap: () {
          setState(() {
            _periodType = value;
            _customRange = null;
          });
          _loadReport();
        },
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: isSelected ? const Color(0xFF0F172A) : const Color(0xFFE2E8F0)),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                color: isSelected ? AppColors.primaryGold : const Color(0xFF475569),
                fontWeight: FontWeight.bold,
                fontSize: 12,
              ),
            ),
          ),
        ),
      ),
    );
  }

  // =========================================================================
  // 3. Report Body
  // =========================================================================
  Widget _buildReportBody(LanguageProvider lang) {
    final data = _reportData!;
    final presentDays = data['presentDays'] ?? 0;
    final absentDays = data['absentDays'] ?? 0;
    final halfDays = data['halfDays'] ?? 0;
    final totalWorkedHours = (data['totalWorkedHours'] as num?)?.toDouble() ?? 0.0;
    final totalLeaveHours = (data['totalLeaveHours'] as num?)?.toDouble() ?? 0.0;
    final totalOtHours = (data['totalOtHours'] as num?)?.toDouble() ?? 0.0;

    final totalKataiEntries = data['totalKataiEntries'] ?? 0;
    final totalKataiMeters = (data['totalKataiMeters'] as num?)?.toDouble() ?? 0.0;

    final totalAdvancePaise = data['totalAdvancePaise'] ?? 0;
    final totalWagePaidPaise = data['totalWagePaidPaise'] ?? 0;
    final totalEarnedPaise = data['totalEarnedPaise'] ?? 0;
    final netPayablePaise = data['netPayablePaise'] ?? 0;

    final List<Map<String, dynamic>> dayLogs = List<Map<String, dynamic>>.from(data['dayLogs'] ?? []);

    final whStr = totalWorkedHours.toStringAsFixed(totalWorkedHours.truncateToDouble() == totalWorkedHours ? 0 : 1);
    final lhStr = totalLeaveHours.toStringAsFixed(totalLeaveHours.truncateToDouble() == totalLeaveHours ? 0 : 1);
    final otStr = totalOtHours.toStringAsFixed(totalOtHours.truncateToDouble() == totalOtHours ? 0 : 1);

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 30),
      children: [
        // 1. Executive Master Settlement Card
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.primaryGold.withValues(alpha: 0.4)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.1),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.account_balance_wallet_rounded, color: AppColors.primaryGold, size: 18),
                      const SizedBox(width: 8),
                      Text(
                        lang.tr(en: 'NET SETTLEMENT / BALANCE', hi: 'कुल बाकी हिसाब पर्ची'),
                        style: const TextStyle(
                          color: AppColors.goldLight,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppColors.primaryGold.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppColors.primaryGold.withValues(alpha: 0.3)),
                    ),
                    child: Text(
                      '12 Hr / Shift Basis',
                      style: const TextStyle(color: AppColors.goldLight, fontSize: 10, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        netPayablePaise >= 0
                            ? lang.tr(en: 'Net Payable to Worker', hi: 'कारीगर को देना बाकी')
                            : lang.tr(en: 'Advance Receivable from Worker', hi: 'कारीगर से लेना बाकी (उठाव)'),
                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        CurrencyFormatter.format(CurrencyFormatter.paiseToRupees(netPayablePaise.abs())),
                        style: TextStyle(
                          color: netPayablePaise >= 0 ? const Color(0xFF4ADE80) : const Color(0xFFF87171),
                          fontSize: 24,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Divider(color: Color(0xFF334155), height: 1),
              const SizedBox(height: 10),
              // Mini Row: Total Earned, Advance, Paid
              Row(
                children: [
                  Expanded(
                    child: _buildExecutiveMicroCol(
                      label: lang.tr(en: 'Earned', hi: 'कुल कमाई'),
                      amountPaise: totalEarnedPaise,
                      textColor: const Color(0xFFE2E8F0),
                    ),
                  ),
                  Expanded(
                    child: _buildExecutiveMicroCol(
                      label: lang.tr(en: 'Advance', hi: 'उठाव / एडवांस'),
                      amountPaise: totalAdvancePaise,
                      textColor: const Color(0xFFFCA5A5),
                    ),
                  ),
                  Expanded(
                    child: _buildExecutiveMicroCol(
                      label: lang.tr(en: 'Paid', hi: 'चुकाया'),
                      amountPaise: totalWagePaidPaise,
                      textColor: const Color(0xFF93C5FD),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 14),

        // 2. Attendance & 12-Hour Shift Metrics
        Text(
          lang.tr(en: '12-Hour Shift & Attendance Analysis', hi: '12 घंटे शिफ्ट व हाज़िरी विश्लेषण'),
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFF0F172A)),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _buildMetricTile(
                icon: Icons.timer_outlined,
                iconColor: const Color(0xFF2563EB),
                bgColor: const Color(0xFFEFF6FF),
                title: lang.tr(en: 'Duty Hours', hi: 'ड्यूटी समय'),
                value: '$whStr Hr',
                subtitle: '$presentDays ${lang.tr(en: 'Present Days', hi: 'दिन P')}${totalOtHours > 0 ? ' (+$otStr OT)' : ' ($halfDays H)'}',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _buildMetricTile(
                icon: Icons.beach_access_rounded,
                iconColor: const Color(0xFFDC2626),
                bgColor: const Color(0xFFFEF2F2),
                title: lang.tr(en: 'Leave Hours', hi: 'छुट्टी समय'),
                value: '$lhStr Hr',
                subtitle: '$absentDays ${lang.tr(en: 'Absent Days', hi: 'दिन A')} ($halfDays H)',
              ),
            ),
          ],
        ),

        const SizedBox(height: 14),

        // 3. Katai Production Metrics
        Text(
          lang.tr(en: 'Production & Katai Summary', hi: 'मशीन कटाई व उत्पादन विवरण'),
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFF0F172A)),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _buildMetricTile(
                icon: Icons.content_cut_rounded,
                iconColor: const Color(0xFF059669),
                bgColor: const Color(0xFFECFDF5),
                title: lang.tr(en: 'Total Katai', hi: 'कुल कटाई'),
                value: '${totalKataiMeters.toStringAsFixed(1)} m',
                subtitle: '$totalKataiEntries ${lang.tr(en: 'Rolls / Entries', hi: 'थान / रिकॉर्ड')}',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _buildMetricTile(
                icon: Icons.account_balance_wallet_outlined,
                iconColor: const Color(0xFFD97706),
                bgColor: const Color(0xFFFFFBEB),
                title: lang.tr(en: 'Base Salary', hi: 'तय मासिक वेतन'),
                value: CurrencyFormatter.format(_selectedWorker?.rateRupees ?? 0.0),
                subtitle: lang.tr(en: 'Monthly Base Wage', hi: 'मासिक पगार आधार'),
              ),
            ),
          ],
        ),

        const SizedBox(height: 16),

        // 4. Day-by-Day Itemized Activity Timeline
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              lang.tr(en: 'Day-by-Day Production & Attendance', hi: 'दिनवार हाज़िरी व कटाई हिसाब'),
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFF0F172A)),
            ),
            Text(
              '${dayLogs.length} ${lang.tr(en: 'Days', hi: 'दिन')}',
              style: const TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        const SizedBox(height: 8),

        if (dayLogs.isEmpty) ...[
          Container(
            padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Center(
              child: Column(
                children: [
                  const Icon(Icons.event_busy_rounded, size: 36, color: Color(0xFF94A3B8)),
                  const SizedBox(height: 8),
                  Text(
                    lang.tr(
                      en: 'No activity recorded for this period.',
                      hi: 'इस चुनी गई अवधि में कोई हाज़िरी या कटाई रिकॉर्ड नहीं है।',
                    ),
                    style: const TextStyle(color: Color(0xFF64748B), fontSize: 12.5),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ] else ...[
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: dayLogs.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (ctx, i) {
              return _buildDayLogCard(dayLogs[i], lang);
            },
          ),
        ],
      ],
    );
  }

  Widget _buildExecutiveMicroCol({
    required String label,
    required int amountPaise,
    required Color textColor,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10.5, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 2),
        Text(
          CurrencyFormatter.format(CurrencyFormatter.paiseToRupees(amountPaise)),
          style: TextStyle(color: textColor, fontSize: 13, fontWeight: FontWeight.w800),
        ),
      ],
    );
  }

  Widget _buildMetricTile({
    required IconData icon,
    required Color iconColor,
    required Color bgColor,
    required String title,
    required String value,
    required String subtitle,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(color: bgColor, borderRadius: BorderRadius.circular(8)),
                child: Icon(icon, color: iconColor, size: 16),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: const TextStyle(fontSize: 10.5, color: Color(0xFF94A3B8), fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // Day-by-Day Log Card
  // =========================================================================
  Widget _buildDayLogCard(Map<String, dynamic> log, LanguageProvider lang) {
    final dateStr = log['date'] as String;
    final att = log['attendance'] as WorkerAttendance?;
    final List<MachineKataiEntry> kataiList = List<MachineKataiEntry>.from(log['kataiEntries'] ?? []);
    final double kataiMeters = (log['kataiMeters'] as num?)?.toDouble() ?? 0.0;
    final int advancePaise = (log['advancePaise'] as num?)?.toInt() ?? 0;
    final int wagePaidPaise = (log['wagePaidPaise'] as num?)?.toInt() ?? 0;

    DateTime? parsedDate;
    try {
      parsedDate = DateTime.parse(dateStr);
    } catch (_) {}

    final formattedDate = parsedDate != null
        ? DateFormat('dd MMM yyyy, EEEE').format(parsedDate)
        : dateStr;

    final status = att?.status ?? 'none';
    Color statusBadgeBg = const Color(0xFFF1F5F9);
    Color statusBadgeText = const Color(0xFF64748B);
    String statusLabel = lang.tr(en: 'No Record', hi: 'हाज़िरी नहीं');

    if (status == 'present') {
      statusBadgeBg = const Color(0xFFDCFCE7);
      statusBadgeText = const Color(0xFF15803D);
      statusLabel = 'P • 12 Hr Duty';
    } else if (status == 'absent') {
      statusBadgeBg = const Color(0xFFFEE2E2);
      statusBadgeText = const Color(0xFFB91C1C);
      statusLabel = 'A • 12 Hr Leave';
    } else if (status == 'half_day') {
      statusBadgeBg = const Color(0xFFFEF3C7);
      statusBadgeText = const Color(0xFFB45309);
      final wh = att?.workedHours ?? 6.0;
      final lh = att?.leaveHours ?? 6.0;
      final whStr = wh.toStringAsFixed(wh.truncateToDouble() == wh ? 0 : 1);
      final lhStr = lh.toStringAsFixed(lh.truncateToDouble() == lh ? 0 : 1);
      statusLabel = 'H • $whStr Hr ($lhStr Hr Leave)';
    }

    return Card(
      elevation: 0.5,
      margin: EdgeInsets.zero,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Row: Date & Attendance Badge
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    const Icon(Icons.calendar_today_rounded, size: 13, color: AppColors.primaryNavy),
                    const SizedBox(width: 6),
                    Text(
                      formattedDate,
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: statusBadgeBg,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    statusLabel,
                    style: TextStyle(
                      color: statusBadgeText,
                      fontWeight: FontWeight.bold,
                      fontSize: 10.5,
                    ),
                  ),
                ),
              ],
            ),

            // Katai Production Detail for this day
            if (kataiList.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFF0FDF4),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFBBF7D0)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.content_cut_rounded, size: 14, color: Color(0xFF16A34A)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${lang.tr(en: 'Katai Output', hi: 'कटाई उत्पादन')}: ${kataiMeters.toStringAsFixed(1)} m (${kataiList.length} ${lang.tr(en: 'entries', hi: 'थान/रिकॉर्ड')})',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF166534)),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFFDCFCE7),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        lang.tr(en: 'Monthly Base', hi: 'मासिक पगार'),
                        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF15803D)),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // Advances or Payments on this day
            if (advancePaise > 0 || wagePaidPaise > 0) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  if (advancePaise > 0) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEE2E2),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.arrow_downward_rounded, size: 11, color: Color(0xFFDC2626)),
                          const SizedBox(width: 3),
                          Text(
                            '${lang.tr(en: 'Advance', hi: 'उठाव')}: ₹ ${CurrencyFormatter.format(CurrencyFormatter.paiseToRupees(advancePaise), includeSymbol: false)}',
                            style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFFDC2626)),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (wagePaidPaise > 0) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.check_rounded, size: 11, color: Color(0xFF2563EB)),
                          const SizedBox(width: 3),
                          Text(
                            '${lang.tr(en: 'Paid', hi: 'चुकाया')}: ₹ ${CurrencyFormatter.format(CurrencyFormatter.paiseToRupees(wagePaidPaise), includeSymbol: false)}',
                            style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFF2563EB)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
