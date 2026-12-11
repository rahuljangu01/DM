import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_colors.dart';
import '../../core/localization/language_provider.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/date_formatter.dart';
import '../../models/party.dart';
import '../../models/document.dart';
import '../../models/transaction.dart';
import '../../repositories/document_repository.dart';
import '../../repositories/party_repository.dart';
import '../../repositories/transaction_repository.dart';
import '../../services/supabase_service.dart';
import '../../widgets/searchable_party_selector.dart';

class PaymentEntryScreen extends StatefulWidget {
  final int? initialPartyId;
  final String? initialTxType;
  final int? initialRelatedDocId;
  final double? initialAmountRupees;
  final bool lockTxType;
  final TransactionRepository? txRepository;
  final PartyRepository? partyRepository;

  const PaymentEntryScreen({
    super.key,
    this.initialPartyId,
    this.initialTxType,
    this.initialRelatedDocId,
    this.initialAmountRupees,
    this.lockTxType = false,
    this.txRepository,
    this.partyRepository,
  });

  @override
  State<PaymentEntryScreen> createState() => _PaymentEntryScreenState();
}

class _PaymentEntryScreenState extends State<PaymentEntryScreen> {
  final _formKey = GlobalKey<FormState>();
  late TransactionRepository _txRepo;
  late PartyRepository _partyRepo;
  final DocumentRepository _docRepo = DocumentRepository();

  DateTime _txDate = DateTime.now();
  String _txType = 'expense';
  Party? _selectedParty;
  List<Party> _parties = [];
  List<BusinessDocument> _allOpenDocs = [];
  List<BusinessDocument> _partyDocs = [];
  int? _selectedDocId;

  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _challanNumberController = TextEditingController();
  final TextEditingController _notesController = TextEditingController();
  final TextEditingController _customExpenseCategoryController = TextEditingController();
  String _paymentMethod = 'cash'; // 'cash' or 'upi'
  String _selectedExpenseCategory = 'चाय/पानी';
  bool _isLoading = true;
  bool _isSaving = false;

  List<Map<String, String>> _getQuickExpenseChips(LanguageProvider lang) => [
    {
      'label': lang.tr(en: '☕ Tea / Water', hi: '☕ चाय/पानी'),
      'category': 'चाय/पानी',
    },
    {
      'label': lang.tr(en: '🛺 Carting / Freight', hi: '🛺 रिक्शा/भाड़ा'),
      'category': 'रिक्शा/भाड़ा',
    },
    {
      'label': lang.tr(en: '📦 Packing Material', hi: '📦 पैकिंग सामान'),
      'category': 'पैकिंग सामान',
    },
    {
      'label': lang.tr(en: '💡 Shop / Electricity', hi: '💡 दुकान/बिजली'),
      'category': 'दुकान खर्च',
    },
    {
      'label': lang.tr(en: '⚙️ Machine Parts', hi: '⚙️ मशीनरी सामान'),
      'category': 'मशीनरी सामान',
    },
    {
      'label': lang.tr(en: '🧵 Raw Material', hi: '🧵 कच्चा माल'),
      'category': 'कच्चा माल',
    },
    {
      'label': lang.tr(en: '📝 Other Expense', hi: '📝 अन्य खर्च'),
      'category': 'अन्य खर्च',
    },
  ];

  @override
  void initState() {
    super.initState();
    _txRepo = widget.txRepository ?? TransactionRepository();
    _partyRepo = widget.partyRepository ?? PartyRepository();

    if (widget.initialTxType != null) {
      _txType = widget.initialTxType!;
    } else if (widget.initialPartyId != null) {
      _txType = 'supplier_payment';
    }

    if (widget.initialAmountRupees != null && widget.initialAmountRupees! > 0) {
      _amountController.text = widget.initialAmountRupees!.toStringAsFixed(0);
    }
    _selectedDocId = widget.initialRelatedDocId;

    _loadData();
  }

  Future<void> _loadPartyDocs(int? partyId, {bool preserveChallanText = false}) async {
    if (partyId == null) {
      if (mounted) {
        setState(() {
          _partyDocs = [];
          if (!preserveChallanText) _challanNumberController.clear();
        });
      }
      return;
    }
    final allPartyDocs = await _docRepo.getDocuments(partyId: partyId);
    final openDocs = allPartyDocs
        .where((d) => !d.isCancelled && !d.isConvertedChallan && (d.remainingBalancePaise > 0 || d.id == _selectedDocId))
        .toList();
    if (mounted) {
      BusinessDocument? preselected;
      setState(() {
        _partyDocs = openDocs;
        if (_selectedDocId != null) {
          preselected = openDocs.where((d) => d.id == _selectedDocId).firstOrNull;
          if (preselected == null) {
            _selectedDocId = null;
          } else if (!preserveChallanText && _challanNumberController.text.trim().isEmpty) {
            _challanNumberController.text = preselected!.docNumber;
          }
        }
      });
    }
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    final parties = await _partyRepo.getAllParties();
    final allDocs = await _docRepo.getDocuments();
    final openDocs = allDocs
        .where((d) => !d.isCancelled && !d.isConvertedChallan && d.remainingBalancePaise > 0)
        .toList();

    Party? matchedParty;
    if (widget.initialPartyId != null) {
      matchedParty = parties.where((p) => p.id == widget.initialPartyId).firstOrNull;
    } else if (widget.initialRelatedDocId != null) {
      final initialDoc = allDocs.where((d) => d.id == widget.initialRelatedDocId).firstOrNull;
      if (initialDoc != null) {
        matchedParty = parties.where((p) => p.id == initialDoc.partyId).firstOrNull;
      }
    }

    if (mounted) {
      setState(() {
        _parties = parties;
        _allOpenDocs = openDocs;
        _selectedParty = matchedParty;
        _isLoading = false;
      });
      await _loadPartyDocs(matchedParty?.id);
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _challanNumberController.dispose();
    _notesController.dispose();
    _customExpenseCategoryController.dispose();
    super.dispose();
  }

  BusinessDocument? get _selectedDoc {
    if (_selectedDocId == null) return null;
    return _partyDocs.where((d) => d.id == _selectedDocId).firstOrNull ??
        _allOpenDocs.where((d) => d.id == _selectedDocId).firstOrNull;
  }

  void _onChallanNumberChanged(String raw) {
    final q = raw.trim().toLowerCase();
    if (q.isEmpty) {
      setState(() => _selectedDocId = null);
      return;
    }

    BusinessDocument? findMatch(List<BusinessDocument> list) {
      return list.where((d) => d.docNumber.toLowerCase() == q).firstOrNull ??
          list.where((d) => d.docNumber.toLowerCase().endsWith('-$q') || d.docNumber.toLowerCase().endsWith('/$q')).firstOrNull;
    }

    final matched = findMatch(_partyDocs) ?? findMatch(_allOpenDocs);
    if (matched == null) {
      if (_selectedDocId != null) {
        setState(() => _selectedDocId = null);
      }
      return;
    }

    final matchedParty = (_selectedParty?.id == matched.partyId)
        ? _selectedParty
        : _parties.where((p) => p.id == matched.partyId).firstOrNull;

    setState(() {
      _selectedDocId = matched.id;
      if (matchedParty != null && _selectedParty?.id != matchedParty.id) {
        _selectedParty = matchedParty;
      }
    });
    if (matchedParty != null && !_partyDocs.any((d) => d.id == matched.id)) {
      _loadPartyDocs(matchedParty.id, preserveChallanText: true);
    }
  }

  Future<void> _selectDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _txDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(
              primary: AppColors.primaryNavy,
              onPrimary: AppColors.primaryGold,
              onSurface: AppColors.primaryNavy,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() => _txDate = picked);
    }
  }

  Future<void> _openQuickAddPartyDialog(LanguageProvider lang) async {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();

    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          lang.tr(en: 'Add New Party', hi: 'नई पार्टी जोड़ें'),
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              autofocus: true,
              decoration: InputDecoration(
                labelText: lang.tr(en: 'Business / Firm Name *', hi: 'व्यापारी / फर्म का नाम *'),
                hintText: lang.tr(en: 'e.g. Chun Lace, Sant Ashish', hi: 'उदा. चुन लेस, संत आशिष'),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: phoneCtrl,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                labelText: lang.tr(en: 'Mobile Number (Optional)', hi: 'मोबाइल नंबर (वैकल्पिक)'),
                hintText: '9876543210',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(lang.tr(en: 'Cancel', hi: 'रद्द करें')),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryNavy,
              foregroundColor: AppColors.primaryGold,
            ),
            onPressed: () async {
              if (nameCtrl.text.trim().isEmpty) return;
              final newParty = Party(
                name: nameCtrl.text.trim(),
                phone: phoneCtrl.text.trim().isEmpty ? null : phoneCtrl.text.trim(),
                type: _txType == 'supplier_payment' ? 'supplier' : 'customer',
              );
              final newId = await _partyRepo.insertParty(newParty);
              if (newId > 0 && ctx.mounted) {
                Navigator.pop(ctx, true);
              }
            },
            child: Text(lang.tr(en: 'Save', hi: 'सुरक्षित करें')),
          ),
        ],
      ),
    );

    if (result == true) {
      final updatedParties = await _partyRepo.getAllParties();
      if (mounted) {
        setState(() {
          _parties = updatedParties;
          _selectedParty = updatedParties.isNotEmpty ? updatedParties.last : null;
        });
      }
    }
  }

  Future<void> _saveTransaction(LanguageProvider lang) async {
    if (!_formKey.currentState!.validate()) return;

    final amountRupees = CurrencyFormatter.parseDouble(_amountController.text);
    if (amountRupees <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(lang.tr(en: 'Please enter a valid amount', hi: 'कृपया वैध रकम भरें')),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    if (_txType != 'expense' && _selectedParty == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(lang.tr(en: 'Please select a party', hi: 'कृपया व्यापारी / पार्टी का नाम चुनें')),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      String? expenseCat;
      if (_txType == 'expense') {
        if (_selectedExpenseCategory == 'अन्य खर्च') {
          final custom = _customExpenseCategoryController.text.trim();
          expenseCat = custom.isNotEmpty ? custom : (lang.isHindi ? 'अन्य खर्च' : 'Other Expense');
        } else {
          expenseCat = _selectedExpenseCategory;
        }
      }

      final notesText = _notesController.text.trim().isNotEmpty
          ? _notesController.text.trim()
          : (_txType == 'expense' ? expenseCat : null);

      final targetDocId = _txType == 'expense' ? null : (_selectedDocId ?? widget.initialRelatedDocId);
      final typedRef = _challanNumberController.text.trim();

      final tx = BusinessTransaction(
        transactionDate: DateFormatter.toIso(_txDate).substring(0, 10),
        partyId: _selectedParty?.id,
        partyName: _selectedParty?.name,
        transactionType: _txType,
        amountPaise: CurrencyFormatter.rupeesToPaise(amountRupees),
        paymentMethod: _paymentMethod,
        referenceNumber: typedRef.isNotEmpty ? typedRef : null,
        relatedDocId: targetDocId,
        expenseCategory: expenseCat,
        notes: notesText,
      );

      final txId = await _txRepo.insertTransaction(tx, allocatedDocId: targetDocId);

      // Real-time Cloud Mirroring
      try {
        final syncService = SupabaseService();
        final cloudMap = Map<String, dynamic>.from(tx.toMap());
        cloudMap['id'] = txId;
        if (_selectedParty != null) {
          cloudMap['party_name'] = _selectedParty!.name;
        }
        await syncService.pushSingleRecord(
          collection: 'transactions',
          id: txId.toString(),
          data: cloudMap,
        );
        syncService.triggerAutoSync();
      } catch (_) {}

      if (mounted) {
        String msg = lang.tr(
          en: '✅ Expense ($expenseCat) recorded!',
          hi: '✅ खर्चा ($expenseCat) दर्ज हो गया!',
        );
        if (_txType == 'supplier_payment') {
          msg = lang.tr(en: '✅ Party payment recorded!', hi: '✅ पार्टी को भुगतान दर्ज हो गया!');
        } else if (_txType == 'customer_receipt') {
          msg = lang.tr(en: '✅ Party receipt recorded!', hi: '✅ पार्टी से जमा रकम दर्ज हो गई!');
        }

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg), backgroundColor: const Color(0xFF0F172A)),
        );
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(lang.tr(en: 'Error: $e', hi: 'त्रुटि: $e')),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  String _screenTitle(LanguageProvider lang) {
    if (_txType == 'customer_receipt') {
      return lang.tr(en: 'Receive Payment (Money In)', hi: 'पैसे आए (Receive Entry)');
    }
    if (_txType == 'supplier_payment') {
      return lang.tr(en: 'Make Payment (Money Out)', hi: 'पेमेंट दिया (Payment Entry)');
    }
    return lang.tr(en: 'Shop Expense', hi: 'दुकान का खर्चा');
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.watch<LanguageProvider>();

    if (_isLoading) {
      return Scaffold(
        appBar: AppBar(title: Text(_screenTitle(lang))),
        body: const Center(child: CircularProgressIndicator(color: AppColors.primaryGold)),
      );
    }

    final isReceive = _txType == 'customer_receipt';
    final isExpense = _txType == 'expense';
    final btnBg = isReceive
        ? const Color(0xFF15803D)
        : (isExpense ? const Color(0xFFB45309) : const Color(0xFF0F172A));
    final btnFg = isReceive || isExpense ? Colors.white : const Color(0xFFD4AF37);

    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F9),
      appBar: AppBar(
        title: Text(
          _screenTitle(lang),
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
        ),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 32),
          children: [
            // Show mode switcher only when not locked to a dedicated Receive / Payment / Expense flow
            if (!widget.lockTxType) ...[
              _buildTypeSelector(lang),
              const SizedBox(height: 14),
            ],

            // 2. Main Details Card
            _buildDetailsCard(lang),

            const SizedBox(height: 20),

            // 3. Save Button
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: btnBg,
                  foregroundColor: btnFg,
                  elevation: 2.5,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: _isSaving ? null : () => _saveTransaction(lang),
                child: _isSaving
                    ? SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(color: btnFg, strokeWidth: 2.5),
                      )
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            isExpense
                                ? Icons.coffee_rounded
                                : (isReceive ? Icons.call_received_rounded : Icons.call_made_rounded),
                            color: btnFg,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            isExpense
                                ? lang.tr(en: 'Save Expense', hi: 'खर्चा दर्ज करें')
                                : (isReceive
                                    ? lang.tr(en: 'Save Receive Entry', hi: 'पैसे आए सेव करें')
                                    : lang.tr(en: 'Save Payment Entry', hi: 'पेमेंट सेव करें')),
                            style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900),
                          ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 1. 3 Big Clear Pills: 1) दुकान खर्च  2) पार्टी को दिया  3) पार्टी से मिला
  Widget _buildTypeSelector(LanguageProvider lang) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      padding: const EdgeInsets.all(5),
      child: Row(
        children: [
          // 1. Expense
          Expanded(
            child: _buildTypeButton(
              type: 'expense',
              icon: Icons.coffee_rounded,
              label: lang.tr(en: 'Shop Expense', hi: 'दुकान खर्च'),
              activeColor: const Color(0xFFD97706),
              activeBg: const Color(0xFF0F172A),
            ),
          ),
          const SizedBox(width: 5),
          // 2. Paid to Party
          Expanded(
            child: _buildTypeButton(
              type: 'supplier_payment',
              icon: Icons.arrow_upward_rounded,
              label: lang.tr(en: 'Paid to Party', hi: 'पार्टी को दिया'),
              activeColor: const Color(0xFFF87171),
              activeBg: const Color(0xFF0F172A),
            ),
          ),
          const SizedBox(width: 5),
          // 3. Received from Party
          Expanded(
            child: _buildTypeButton(
              type: 'customer_receipt',
              icon: Icons.arrow_downward_rounded,
              label: lang.tr(en: 'Party Receipt', hi: 'पार्टी से मिला'),
              activeColor: const Color(0xFF4ADE80),
              activeBg: const Color(0xFF0F172A),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTypeButton({
    required String type,
    required IconData icon,
    required String label,
    required Color activeColor,
    required Color activeBg,
  }) {
    final isSelected = _txType == type;

    return GestureDetector(
      onTap: () {
        HapticFeedback.lightImpact();
        setState(() {
          _txType = type;
        });
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        decoration: BoxDecoration(
          color: isSelected ? activeBg : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: isSelected ? Border.all(color: activeColor, width: 1.2) : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 15,
              color: isSelected ? activeColor : const Color(0xFF64748B),
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: isSelected ? activeColor : const Color(0xFF475569),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 2. Main Details Card
  Widget _buildDetailsCard(LanguageProvider lang) {
    final chips = _getQuickExpenseChips(lang);

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Case 1: Daily Expense Preset Chips
          if (_txType == 'expense') ...[
            Text(
              lang.tr(en: 'Expense Type (1-Tap Select)', hi: 'खर्च का प्रकार (1-टैप चुनें)'),
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Color(0xFF1E293B)),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: chips.map((c) {
                final isSelected = _selectedExpenseCategory == c['category'];
                return ChoiceChip(
                  label: Text(
                    c['label']!,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                      color: isSelected ? const Color(0xFFFDE047) : const Color(0xFF334155),
                    ),
                  ),
                  selected: isSelected,
                  selectedColor: const Color(0xFF0F172A),
                  backgroundColor: const Color(0xFFF1F5F9),
                  showCheckmark: false,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  side: BorderSide(
                    color: isSelected ? const Color(0xFFD4AF37) : const Color(0xFFCBD5E1),
                    width: isSelected ? 1.2 : 0.8,
                  ),
                  onSelected: (selected) {
                    if (selected) {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _selectedExpenseCategory = c['category']!;
                        if (_selectedExpenseCategory != 'अन्य खर्च') {
                          _customExpenseCategoryController.clear();
                        }
                      });
                    }
                  },
                );
              }).toList(),
            ),

            // If "अन्य खर्च" is selected: show dedicated manual input field
            if (_selectedExpenseCategory == 'अन्य खर्च') ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7).withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFF59E0B), width: 1.2),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.edit_note_rounded, size: 18, color: Color(0xFFB45309)),
                        const SizedBox(width: 6),
                        Text(
                          lang.tr(
                            en: 'What is this expense for? (Name) *',
                            hi: 'किस चीज़ का खर्च है? (खर्च का नाम लिखें) *',
                          ),
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 12.5,
                            color: Color(0xFF92400E),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _customExpenseCategoryController,
                      autofocus: true,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                      decoration: InputDecoration(
                        isDense: true,
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        hintText: lang.tr(
                          en: 'e.g. Stationery, Cleaning, Printing, Repair...',
                          hi: 'उदा. स्टेशनरी, ऑफिस सफाई, प्रिंटिंग, रिपेयर...',
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: const BorderSide(color: Color(0xFFD97706)),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: const BorderSide(color: Color(0xFF0F172A), width: 1.5),
                        ),
                      ),
                      validator: (val) {
                        if (_txType == 'expense' && _selectedExpenseCategory == 'अन्य खर्च') {
                          if (val == null || val.trim().isEmpty) {
                            return lang.tr(
                              en: 'Please enter expense name (e.g. Stationery)',
                              hi: 'कृपया खर्च का नाम लिखें (उदा. स्टेशनरी)',
                            );
                          }
                        }
                        return null;
                      },
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
          ],

          // Case 2: Party Selection (for Party Payments & Receipts)
          if (_txType != 'expense') ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    _txType == 'supplier_payment'
                        ? lang.tr(en: 'Paid to Supplier / Party *', hi: 'व्यापारी / पार्टी को दिया *')
                        : lang.tr(en: 'Received from Customer / Party *', hi: 'व्यापारी / पार्टी से मिला *'),
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Color(0xFF1E293B)),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  onTap: () => _openQuickAddPartyDialog(lang),
                  child: Row(
                    children: [
                      const Icon(Icons.add_circle_outline_rounded, size: 15, color: Color(0xFF2563EB)),
                      const SizedBox(width: 3),
                      Text(
                        lang.tr(en: '+ New Party', hi: '+ नई पार्टी'),
                        style: const TextStyle(color: Color(0xFF2563EB), fontWeight: FontWeight.w800, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            SearchablePartySelector(
              selectedParty: _selectedParty,
              parties: _parties,
              showBalance: true,
              labelText: _txType == 'supplier_payment'
                  ? lang.tr(en: 'Select Supplier / Party', hi: 'व्यापारी / पार्टी चुनें')
                  : lang.tr(en: 'Select Customer / Party', hi: 'पार्टी का नाम चुनें / खोजें'),
              searchHintText: lang.tr(en: 'Search party name or phone...', hi: 'पार्टी का नाम या नंबर लिखकर खोजें...'),
              emptyText: lang.tr(en: 'No matching party found', hi: 'कोई पार्टी नहीं मिली'),
              onSelected: (p) {
                setState(() {
                  _selectedParty = p;
                  _selectedDocId = null;
                  _challanNumberController.clear();
                });
                _loadPartyDocs(p.id);
              },
              validator: (p) => p == null ? lang.tr(en: 'Select party', hi: 'पार्टी चुनें') : null,
            ),
            const SizedBox(height: 12),
            Text(
              lang.tr(
                en: 'Challan / Bill No. (Optional)',
                hi: 'चालान / बिल नंबर (वैकल्पिक)',
              ),
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: Color(0xFF475569)),
            ),
            const SizedBox(height: 6),
            TextFormField(
              controller: _challanNumberController,
              onChanged: _onChallanNumberChanged,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
              decoration: InputDecoration(
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                hintText: lang.tr(en: 'Type no. e.g. 191 or tap pick icon', hi: 'उदा. 191 लिखें या लिस्ट से चुनें'),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                prefixIcon: const Icon(Icons.tag_rounded, size: 19, color: Color(0xFF64748B)),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_challanNumberController.text.isNotEmpty)
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          _challanNumberController.clear();
                          setState(() => _selectedDocId = null);
                        },
                      ),
                    if (_partyDocs.isNotEmpty)
                      PopupMenuButton<int>(
                        tooltip: lang.tr(en: 'Pick Open Challan / Bill', hi: 'बाकी चालान / बिल चुनें'),
                        icon: const Icon(Icons.arrow_drop_down_circle_outlined, color: AppColors.primaryNavy),
                        onSelected: (docId) {
                          final matched = _partyDocs.where((d) => d.id == docId).firstOrNull;
                          if (matched == null) return;
                          setState(() {
                            _selectedDocId = docId;
                            _challanNumberController.text = matched.docNumber;
                            if (_amountController.text.trim().isEmpty && matched.remainingBalanceRupees > 0) {
                              _amountController.text = matched.remainingBalanceRupees.toStringAsFixed(0);
                            }
                          });
                        },
                        itemBuilder: (_) => _partyDocs.map((d) {
                          final kind = d.isChallan ? 'Challan' : 'Bill';
                          return PopupMenuItem<int>(
                            value: d.id!,
                            child: Text(
                              '$kind #${d.docNumber} • ${lang.tr(en: 'Due', hi: 'बाकी')} ${CurrencyFormatter.formatSmartPaise(d.remainingBalancePaise)}',
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                            ),
                          );
                        }).toList(),
                      ),
                  ],
                ),
              ),
            ),
            if (_selectedDoc != null) _buildSelectedDocImpactCard(_selectedDoc!, lang),
            const SizedBox(height: 16),
          ],

          // Amount Field (Big and Bold)
          Text(
            lang.tr(en: 'Amount (₹) *', hi: 'रकम (Amount ₹) *'),
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: Color(0xFF1E293B)),
          ),
          const SizedBox(height: 7),
          TextFormField(
            controller: _amountController,
            onChanged: (_) => setState(() {}),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
            decoration: InputDecoration(
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              prefixIcon: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Text('₹', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: Color(0xFFD4AF37))),
              ),
              hintText: _txType == 'expense' ? '50' : '5000',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFF0F172A), width: 1.8),
              ),
            ),
            validator: (val) {
              if (val == null || val.trim().isEmpty) {
                return lang.tr(en: 'Please enter amount', hi: 'रकम दर्ज करें');
              }
              final n = CurrencyFormatter.parseDouble(val.trim());
              if (n <= 0) {
                return lang.tr(en: 'Please enter valid amount', hi: 'वैध रकम दर्ज करें');
              }
              return null;
            },
          ),

          const SizedBox(height: 16),

          // Date & Payment Mode in One Row
          Row(
            children: [
              // Date
              Expanded(
                flex: 5,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      lang.tr(en: 'Date *', hi: 'तारीख *'),
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, color: Color(0xFF1E293B)),
                    ),
                    const SizedBox(height: 6),
                    InkWell(
                      onTap: _selectDate,
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
                        decoration: BoxDecoration(
                          border: Border.all(color: const Color(0xFFCBD5E1)),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.calendar_today_rounded, size: 15, color: Color(0xFF64748B)),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                DateFormatter.format(_txDate),
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              // Payment Method Toggle (Cash vs UPI)
              Expanded(
                flex: 6,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      lang.tr(en: 'Mode *', hi: 'माध्यम *'),
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, color: Color(0xFF1E293B)),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                      ),
                      child: Row(
                        children: [
                          _buildModeOption('cash', lang.tr(en: '💵 Cash', hi: '💵 नकद'), const Color(0xFFFDE047)),
                          _buildModeOption('upi', '📱 UPI', const Color(0xFF38BDF8)),
                          _buildModeOption('bank', lang.tr(en: '🏦 Bank', hi: '🏦 बैंक'), const Color(0xFF4ADE80)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 16),

          // Optional Description / Notes
          Text(
            _txType == 'expense'
                ? lang.tr(en: 'Remarks / Notes (Optional)', hi: 'विवरण (वैकल्पिक टिप्पणी)')
                : lang.tr(en: 'Notes / Remarks (Optional)', hi: 'नोट्स / टिप्पणी (वैकल्पिक)'),
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, color: Color(0xFF1E293B)),
          ),
          const SizedBox(height: 6),
          TextFormField(
            controller: _notesController,
            decoration: InputDecoration(
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              hintText: _getNotesHint(lang),
              prefixIcon: const Icon(Icons.edit_note_rounded, size: 20, color: Color(0xFF64748B)),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModeOption(String method, String label, Color activeTextColor) {
    final isSelected = _paymentMethod == method;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _paymentMethod = method),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? const Color(0xFF0F172A) : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: isSelected ? activeTextColor : const Color(0xFF475569),
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSelectedDocImpactCard(BusinessDocument doc, LanguageProvider lang) {
    final enteredRupees = CurrencyFormatter.parseDouble(_amountController.text.trim());
    final enteredPaise = CurrencyFormatter.rupeesToPaise(enteredRupees);
    final newPaidPaise = (doc.paidAmountPaise + enteredPaise).clamp(0, doc.grandTotalPaise);
    final newRemainingPaise = (doc.grandTotalPaise - newPaidPaise).clamp(0, doc.grandTotalPaise);
    final willBePaid = doc.grandTotalPaise > 0 && newPaidPaise >= doc.grandTotalPaise;
    final kind = doc.isChallan ? lang.tr(en: 'Challan', hi: 'चालान') : lang.tr(en: 'Bill', hi: 'बिल');

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: willBePaid ? const Color(0xFFF0FDF4) : const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: willBePaid ? const Color(0xFF86EFAC) : const Color(0xFFFCD34D),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$kind #${doc.docNumber} • ${lang.tr(en: 'Total:', hi: 'कुल:')} ${CurrencyFormatter.formatPaise(doc.grandTotalPaise, showDecimals: false)}',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: willBePaid ? const Color(0xFFDCFCE7) : const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  willBePaid
                      ? lang.tr(en: 'WILL MARK PAID ✔', hi: 'पेमेंट पूरा होगा ✔')
                      : lang.tr(en: 'PARTIAL (NOT PAID)', hi: 'आंशिक (बाकी रहेगा)'),
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    color: willBePaid ? const Color(0xFF15803D) : const Color(0xFFB45309),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${lang.tr(en: 'Current Due:', hi: 'अभी बाकी:')} ${CurrencyFormatter.formatPaise(doc.remainingBalancePaise, showDecimals: false)}',
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
              ),
              Text(
                '${lang.tr(en: 'After Entry Due:', hi: 'बाद में बाकी:')} ${CurrencyFormatter.formatPaise(newRemainingPaise, showDecimals: false)}',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w900,
                  color: willBePaid ? const Color(0xFF15803D) : const Color(0xFFDC2626),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _getNotesHint(LanguageProvider lang) {
    if (_txType != 'expense') {
      return lang.tr(en: 'e.g. Cheque number or reference', hi: 'उदा. चेक नंबर या हवाला विवरण');
    }
    switch (_selectedExpenseCategory) {
      case 'चाय/पानी':
        return lang.tr(en: 'e.g. Evening tea 5 cups', hi: 'उदा. शाम की चाय 5 कप');
      case 'रिक्शा/भाड़ा':
        return lang.tr(en: 'e.g. Ring road to shop tempo freight', hi: 'उदा. रिंग रोड से दुकान टेम्पो भाड़ा');
      case 'पैकिंग सामान':
        return lang.tr(en: 'e.g. Box, tape or plastic cover', hi: 'उदा. बॉक्स, टेप या प्लास्टिक कवर');
      case 'दुकान खर्च':
        return lang.tr(en: 'e.g. Electricity bill or shop maintenance', hi: 'उदा. बिजली बिल या दुकान मेंटेनेंस');
      case 'मशीनरी सामान':
        return lang.tr(en: 'e.g. Lace machine needle, oil, belt or parts', hi: 'उदा. लेस मशीन सुई, तेल, बेल्ट या पार्ट्स');
      case 'कच्चा माल':
        return lang.tr(en: 'e.g. Zari, yarn, roll or raw cloth', hi: 'उदा. ज़री, धागा, रोल या कच्चा कपड़ा');
      case 'अन्य खर्च':
        return lang.tr(en: 'e.g. Bill/receipt no. or extra remarks', hi: 'उदा. बिल/रसीद नंबर या अतिरिक्त विवरण');
      default:
        return lang.tr(en: 'e.g. Extra expense remarks', hi: 'उदा. खर्च का अतिरिक्त विवरण');
    }
  }
}
