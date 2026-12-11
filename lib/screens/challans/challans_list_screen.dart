import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_colors.dart';
import '../../core/localization/language_provider.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/date_formatter.dart';
import '../../models/document.dart';
import '../../repositories/document_repository.dart';
import '../../services/realtime_session_service.dart';
import '../../widgets/badge_chip.dart';
import '../../widgets/confirmation_dialog.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/compact_fab.dart';
import '../../widgets/interactive_slip_viewer.dart';
import '../bills/bill_detail_screen.dart';
import '../transactions/payment_entry_screen.dart';
import 'create_edit_challan_screen.dart';

class ChallansListScreen extends StatefulWidget {
  final DocumentRepository? repository;

  const ChallansListScreen({super.key, this.repository});

  @override
  State<ChallansListScreen> createState() => _ChallansListScreenState();
}

class _ChallansListScreenState extends State<ChallansListScreen> {
  late DocumentRepository _repo;
  List<BusinessDocument> _challans = [];
  bool _isLoading = true;
  String _searchQuery = '';
  String _paymentFilter = 'all'; // 'all', 'paid', 'unpaid'
  String _tradeFilter = 'all'; // 'all', 'sale' (wholeseller), 'purchase' (kacha maal)
  bool _selectionMode = false;
  final Set<int> _selectedIds = {};
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _repo = widget.repository ?? DocumentRepository();
    RealtimeSessionService.instance.cloudDataVersionNotifier.addListener(_loadChallans);
    _loadChallans();
  }

  @override
  void dispose() {
    RealtimeSessionService.instance.cloudDataVersionNotifier.removeListener(_loadChallans);
    _searchController.dispose();
    super.dispose();
  }

  bool _isChallanPaid(BusinessDocument doc) {
    return doc.isSettledPaid;
  }

  List<BusinessDocument> get _filteredChallans {
    Iterable<BusinessDocument> list = _challans;
    if (_tradeFilter == 'purchase') {
      list = list.where((d) => d.isPurchase);
    } else if (_tradeFilter == 'sale') {
      list = list.where((d) => !d.isPurchase);
    }
    if (_paymentFilter == 'paid') {
      list = list.where(_isChallanPaid);
    } else if (_paymentFilter == 'unpaid') {
      list = list.where((d) => !_isChallanPaid(d) && !d.isCancelled);
    }
    return list.toList();
  }

  Future<void> _loadChallans() async {
    setState(() => _isLoading = true);
    final list = await _repo.getDocuments(
      docType: 'challan',
      searchQuery: _searchQuery,
    );
    if (mounted) {
      setState(() {
        _challans = list.where((d) => !d.isCancelled).toList();
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.watch<LanguageProvider>();

    return Scaffold(
      backgroundColor: AppColors.backgroundLight,
      appBar: AppBar(
        leading: _selectionMode
            ? IconButton(
                icon: const Icon(Icons.close_rounded),
                onPressed: () => setState(() {
                  _selectionMode = false;
                  _selectedIds.clear();
                }),
              )
            : null,
        title: Text(
          _selectionMode
              ? '${_selectedIds.length} ${lang.tr(en: 'Selected', hi: 'चुने गए')}'
              : (lang.isHindi ? 'डिलीवरी चालान' : 'Delivery Challans'),
        ),
        actions: _selectionMode
            ? [
                IconButton(
                  tooltip: lang.tr(en: 'Select All / Clear', hi: 'सभी चुनें / हटाएं'),
                  icon: Icon(
                    _selectedIds.length == _filteredChallans.where((c) => c.id != null).length && _selectedIds.isNotEmpty
                        ? Icons.deselect_rounded
                        : Icons.select_all_rounded,
                  ),
                  onPressed: () => _toggleSelectAll(),
                ),
                if (_selectedIds.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => _deleteSelectedChallans(lang),
                    icon: const Icon(Icons.delete_forever_rounded, color: Color(0xFFFCA5A5), size: 20),
                    label: Text(
                      lang.tr(en: 'Delete', hi: 'डिलीट (${_selectedIds.length})'),
                      style: const TextStyle(color: Color(0xFFFCA5A5), fontWeight: FontWeight.w800),
                    ),
                  ),
              ]
            : [
                if (_filteredChallans.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => setState(() => _selectionMode = true),
                    icon: const Icon(Icons.checklist_rounded, color: AppColors.primaryGold, size: 19),
                    label: Text(
                      lang.tr(en: 'Multi Delete', hi: 'कई चुनें'),
                      style: const TextStyle(color: AppColors.primaryGold, fontSize: 12, fontWeight: FontWeight.w800),
                    ),
                  ),
              ],
      ),
      body: Column(
        children: [
          _buildChallanSummaryStrip(lang),
          // Search Bar
          Container(
            color: AppColors.surfaceWhite,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Column(
              children: [
                TextField(
                  controller: _searchController,
                  decoration: InputDecoration(
                    hintText: 'Search challan # or customer...',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 18),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                              _loadChallans();
                            },
                          )
                        : null,
                  ),
                  onChanged: (val) {
                    setState(() => _searchQuery = val);
                    _loadChallans();
                  },
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _buildTradeChip('all', lang.tr(en: 'All Types', hi: 'सभी चालान')),
                      const SizedBox(width: 6),
                      _buildTradeChip('sale', lang.tr(en: '✨ Lace / Wholeseller', hi: '✨ लेस / होलसेल')),
                      const SizedBox(width: 6),
                      _buildTradeChip('purchase', lang.tr(en: '🧶 Kacha Maal (In)', hi: '🧶 कच्चा माल खरीद')),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    _buildFilterChip('all', lang.tr(en: 'All', hi: 'सभी')),
                    const SizedBox(width: 6),
                    _buildFilterChip('unpaid', lang.tr(en: 'Pending Pay', hi: 'बाकी पेमेंट')),
                    const SizedBox(width: 6),
                    _buildFilterChip('paid', lang.tr(en: 'Paid ✔️', hi: 'पेमेंट हो गया ✔️')),
                  ],
                ),
              ],
            ),
          ),

          // Challan List
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator(color: AppColors.primaryGold))
                : _filteredChallans.isEmpty
                    ? EmptyState(
                        icon: Icons.local_shipping_outlined,
                        title: 'No Delivery Challans Found',
                        message: _searchQuery.isNotEmpty
                            ? 'No challans matched "$_searchQuery".'
                            : 'Dispatch lace material with delivery challans for approval before invoicing.',
                      )
                    : RefreshIndicator(
                        color: AppColors.primaryGold,
                        onRefresh: _loadChallans,
                        child: ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: _filteredChallans.length,
                          separatorBuilder: (context, index) => const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final doc = _filteredChallans[index];
                            return _buildChallanCard(doc, lang);
                          },
                        ),
                      ),
          ),
        ],
      ),
      bottomNavigationBar: _selectionMode && _selectedIds.isNotEmpty
          ? SafeArea(
              child: Container(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                ),
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFDC2626),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.delete_forever_rounded, size: 20),
                  label: Text(
                    lang.tr(
                      en: 'Delete ${_selectedIds.length} Selected Challan(s)',
                      hi: 'चुने गए ${_selectedIds.length} चालान डिलीट करें',
                    ),
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                  ),
                  onPressed: () => _deleteSelectedChallans(lang),
                ),
              ),
            )
          : null,
      floatingActionButton: _selectionMode
          ? null
          : CompactFab(
              heroTag: 'fab_challans',
              icon: Icons.add_rounded,
              label: lang.isHindi ? 'नया चालान' : 'New Challan',
              onTap: () => _navigateToCreateChallan(),
            ),
    );
  }

  Widget _buildChallanSummaryStrip(LanguageProvider lang) {
    final active = _filteredChallans.where((d) => !d.isCancelled && !d.isConvertedChallan).toList();
    final totalPaise = active.fold<int>(0, (sum, d) => sum + d.grandTotalPaise);
    final duePaise = active.fold<int>(0, (sum, d) => sum + d.remainingBalancePaise);
    final dueLabel = _tradeFilter == 'purchase'
        ? lang.tr(en: 'Payable Due', hi: 'कच्चा माल बाकी')
        : lang.tr(en: 'Pending Due', hi: 'बाकी लेना');
    return Container(
      width: double.infinity,
      color: AppColors.primaryNavy,
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
      child: Row(
        children: [
          Expanded(
            child: _buildSummaryCell(
              lang.tr(en: 'Total Challans', hi: 'कुल चालान'),
              '${active.length}',
              Colors.white,
            ),
          ),
          Expanded(
            child: _buildSummaryCell(
              lang.tr(en: 'Total Value', hi: 'कुल रकम'),
              CurrencyFormatter.formatPaise(totalPaise, showDecimals: false),
              AppColors.primaryGold,
            ),
          ),
          Expanded(
            child: _buildSummaryCell(
              dueLabel,
              CurrencyFormatter.formatPaise(duePaise, showDecimals: false),
              duePaise > 0 ? const Color(0xFFFCA5A5) : const Color(0xFF86EFAC),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTradeChip(String id, String label) {
    final selected = _tradeFilter == id;
    final activeColor = id == 'purchase' ? const Color(0xFF0F766E) : AppColors.primaryNavy;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          color: selected ? Colors.white : activeColor,
        ),
      ),
      selected: selected,
      selectedColor: activeColor,
      backgroundColor: const Color(0xFFF8FAFC),
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      onSelected: (_) => setState(() => _tradeFilter = id),
    );
  }

  Widget _buildSummaryCell(String label, String value, Color valueColor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 10.5, color: Colors.white70, fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        Text(value, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: valueColor)),
      ],
    );
  }

  Widget _buildFilterChip(String id, String label) {
    final selected = _paymentFilter == id;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: selected ? Colors.white : AppColors.primaryNavy,
        ),
      ),
      selected: selected,
      selectedColor: AppColors.primaryNavy,
      backgroundColor: const Color(0xFFF1F5F9),
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      onSelected: (_) => setState(() => _paymentFilter = id),
    );
  }

  Widget _buildChallanCard(BusinessDocument doc, LanguageProvider lang) {
    final isConverted = doc.isConvertedChallan;
    final isPaid = _isChallanPaid(doc);
    final isPartial = !isPaid && doc.paidAmountPaise > 0 && doc.remainingBalancePaise > 0;
    final hasSlipPhoto = doc.hasImage || (doc.imageBase64 != null && doc.imageBase64!.isNotEmpty);
    final isSelected = doc.id != null && _selectedIds.contains(doc.id);

    return Card(
      color: isSelected ? const Color(0xFFEFF6FF) : AppColors.surfaceWhite,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isSelected ? AppColors.primaryNavy : Colors.transparent,
          width: isSelected ? 1.5 : 0,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onLongPress: () {
          if (doc.id == null) return;
          setState(() {
            _selectionMode = true;
            _selectedIds.add(doc.id!);
          });
        },
        onTap: () async {
          if (_selectionMode && doc.id != null) {
            setState(() {
              if (isSelected) {
                _selectedIds.remove(doc.id!);
              } else {
                _selectedIds.add(doc.id!);
              }
            });
            return;
          }
          await Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => BillDetailScreen(documentId: doc.id!)),
          );
          _loadChallans();
        },
        child: Padding(
          padding: const EdgeInsets.all(14.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (_selectionMode)
                          Checkbox(
                            value: isSelected,
                            visualDensity: VisualDensity.compact,
                            activeColor: AppColors.primaryNavy,
                            onChanged: doc.id == null
                                ? null
                                : (checked) {
                                    setState(() {
                                      if (checked == true) {
                                        _selectedIds.add(doc.id!);
                                      } else {
                                        _selectedIds.remove(doc.id!);
                                      }
                                    });
                                  },
                          ),
                        Text(
                          doc.docNumber,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: AppColors.secondaryNavy,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: doc.isPurchase ? const Color(0xFFCCFBF1) : const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            doc.isPurchase
                                ? lang.tr(en: 'KACHA MAAL', hi: 'कच्चा माल')
                                : lang.tr(en: 'LACE / WHOLESELLER', hi: 'लेस / होलसेल'),
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: doc.isPurchase ? const Color(0xFF0F766E) : const Color(0xFF92400E),
                            ),
                          ),
                        ),
                        if (hasSlipPhoto)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF3C7),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: const Color(0xFFFCD34D)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.photo_camera_rounded, size: 11, color: Color(0xFFB45309)),
                                const SizedBox(width: 3),
                                Text(
                                  lang.tr(en: 'With Photo', hi: 'फोटो सहित'),
                                  style: const TextStyle(color: Color(0xFF92400E), fontSize: 10, fontWeight: FontWeight.w800),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  BadgeChip(
                    label: isPaid
                        ? (lang.isHindi ? 'पेमेंट हो गया' : 'PAID')
                        : (isPartial
                            ? (lang.isHindi ? 'आंशिक पेमेंट' : 'PARTIAL')
                            : (isConverted ? 'CONVERTED' : 'DISPATCHED')),
                    type: isPaid
                        ? BadgeType.paid
                        : (isPartial || !isConverted ? BadgeType.partial : BadgeType.paid),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // Photo thumbnail if attached
                  if (hasSlipPhoto) ...[
                    GestureDetector(
                      onTap: () => InteractiveSlipViewer.show(
                        context,
                        imagePath: doc.imagePath,
                        imageBase64: doc.imageBase64,
                        title: '${doc.docNumber} • ${doc.partyName ?? ""}',
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          width: 52,
                          height: 52,
                          color: const Color(0xFFF1F5F9),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (doc.imagePath != null && File(doc.imagePath!).existsSync())
                                Image.file(File(doc.imagePath!), fit: BoxFit.cover)
                              else if (doc.imagePath != null && doc.imagePath!.startsWith('assets/'))
                                Image.asset(doc.imagePath!, fit: BoxFit.cover)
                              else if (doc.imageBase64 != null && doc.imageBase64!.isNotEmpty)
                                Image.memory(base64Decode(doc.imageBase64!), fit: BoxFit.cover)
                              else
                                const Icon(Icons.receipt_rounded, color: Color(0xFF94A3B8)),
                              Positioned(
                                bottom: 2,
                                right: 2,
                                child: Container(
                                  padding: const EdgeInsets.all(2),
                                  decoration: BoxDecoration(
                                    color: Colors.black87,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: const Icon(Icons.zoom_in, size: 10, color: Colors.white),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          doc.partyName ?? 'Party #${doc.partyId}',
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Dispatch Date: ${DateFormatter.format(DateFormatter.parse(doc.docDate))}',
                          style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        CurrencyFormatter.format(doc.grandTotalRupees),
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.primaryNavy),
                      ),
                      if (isPartial)
                        Text(
                          '${lang.tr(en: 'Paid', hi: 'जमा')}: ${CurrencyFormatter.formatPaise(doc.paidAmountPaise, showDecimals: false)} • ${lang.tr(en: 'Due', hi: 'बाकी')}: ${CurrencyFormatter.formatPaise(doc.remainingBalancePaise, showDecimals: false)}',
                          style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFFB45309)),
                        )
                      else if (!isPaid && !isConverted && doc.remainingBalancePaise > 0)
                        Text(
                          '${lang.tr(en: 'Due', hi: 'बाकी')}: ${CurrencyFormatter.formatPaise(doc.remainingBalancePaise, showDecimals: false)}',
                          style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFFDC2626)),
                        ),
                    ],
                  ),
                ],
              ),
              const Divider(height: 18),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFF0F172A),
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: const Icon(Icons.visibility_outlined, size: 15, color: Color(0xFF0284C7)),
                    label: Text(lang.isHindi ? 'विवरण' : 'Details', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF0284C7))),
                    onPressed: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => BillDetailScreen(documentId: doc.id!)),
                      );
                      _loadChallans();
                    },
                  ),
                  if (isPaid)
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFDCFCE7),
                        foregroundColor: const Color(0xFF15803D),
                        elevation: 0,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                          side: const BorderSide(color: Color(0xFF86EFAC)),
                        ),
                      ),
                      icon: const Icon(Icons.check_circle_rounded, size: 15),
                      label: Text(
                        lang.isHindi ? 'पेमेंट हो गया' : 'Payment Done',
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                      ),
                      onPressed: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => BillDetailScreen(documentId: doc.id!)),
                        );
                        _loadChallans();
                      },
                    )
                  else if (!doc.isCancelled && doc.remainingBalancePaise > 0)
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFEFF6FF),
                        foregroundColor: const Color(0xFF2563EB),
                        elevation: 0,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                          side: const BorderSide(color: Color(0xFFBFDBFE)),
                        ),
                      ),
                      icon: const Icon(Icons.payment_rounded, size: 15),
                      label: Text(
                        doc.isPurchase
                            ? (lang.isHindi ? 'भुगतान दें' : 'Pay')
                            : (lang.isHindi ? 'पेमेंट लें' : 'Collect Pay'),
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                      ),
                      onPressed: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => PaymentEntryScreen(
                              initialPartyId: doc.partyId,
                              initialRelatedDocId: doc.id,
                              initialTxType: doc.isPurchase ? 'supplier_payment' : 'customer_receipt',
                              initialAmountRupees: doc.remainingBalanceRupees,
                              lockTxType: true,
                            ),
                          ),
                        );
                        _loadChallans();
                      },
                    ),
                  IconButton(
                    tooltip: lang.tr(en: 'Delete Challan', hi: 'चालान डिलीट करें'),
                    icon: const Icon(Icons.delete_outline_rounded, color: AppColors.payableRed, size: 20),
                    visualDensity: VisualDensity.compact,
                    onPressed: () async {
                      final confirm = await ConfirmationDialog.show(
                        context: context,
                        title: lang.tr(en: 'Delete Challan?', hi: 'चालान डिलीट करें?'),
                        message: lang.tr(
                          en: 'Are you sure you want to delete Challan #${doc.docNumber}?',
                          hi: 'क्या आप वाकई चालान #${doc.docNumber} को हटाना चाहते हैं?',
                        ),
                        confirmText: lang.tr(en: 'Delete', hi: 'डिलीट करें'),
                        isDestructive: true,
                      );
                      if (confirm == true && doc.id != null) {
                        await _repo.deleteDocument(doc.id!);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(lang.tr(
                                en: 'Challan #${doc.docNumber} deleted',
                                hi: 'चालान #${doc.docNumber} डिलीट हो गया',
                              )),
                            ),
                          );
                        }
                        _loadChallans();
                      }
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _toggleSelectAll() {
    final visibleIds = _filteredChallans.map((d) => d.id).whereType<int>().toSet();
    setState(() {
      if (_selectedIds.length == visibleIds.length && visibleIds.isNotEmpty) {
        _selectedIds.clear();
      } else {
        _selectedIds
          ..clear()
          ..addAll(visibleIds);
      }
    });
  }

  Future<void> _deleteSelectedChallans(LanguageProvider lang) async {
    final count = _selectedIds.length;
    if (count == 0) return;

    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: lang.tr(en: 'Delete $count Challans?', hi: 'क्या $count चालान डिलीट करें?'),
      message: lang.tr(
        en: 'Delete $count selected challans? They will move to Recycle Bin and party balances will update automatically.',
        hi: 'क्या चुने गए $count चालान डिलीट करने हैं? ये रीसायकल बिन में जाएंगे और पार्टी का हिसाब अपडेट हो जाएगा।',
      ),
      confirmText: lang.tr(en: 'Delete All ($count)', hi: 'सभी डिलीट करें ($count)'),
      isDestructive: true,
    );
    if (confirmed != true) return;

    final toDelete = _selectedIds.toList();
    for (final id in toDelete) {
      await _repo.deleteDocument(id);
    }

    if (mounted) {
      setState(() {
        _selectionMode = false;
        _selectedIds.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            lang.tr(
              en: '$count challans deleted',
              hi: '$count चालान सफलतापूर्वक डिलीट हो गए',
            ),
          ),
        ),
      );
      _loadChallans();
    }
  }

  Future<void> _navigateToCreateChallan() async {
    final res = await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const CreateEditChallanScreen()),
    );
    if (res == true) {
      _loadChallans();
    }
  }
}
