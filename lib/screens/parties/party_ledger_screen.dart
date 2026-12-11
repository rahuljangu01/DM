import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/constants/app_colors.dart';
import '../../core/localization/language_provider.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/date_formatter.dart';
import '../../core/utils/share_helper.dart';
import '../../models/party.dart';
import '../../models/document.dart';
import '../../repositories/document_repository.dart';
import '../../repositories/party_repository.dart';
import '../../widgets/confirmation_dialog.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/party_avatar.dart';
import '../../widgets/upi_qr_dialog.dart';
import '../../services/pdf_service.dart';
import '../../services/realtime_session_service.dart';
import '../transactions/payment_entry_screen.dart';
import '../bills/bill_detail_screen.dart';
import '../bills/create_edit_bill_screen.dart';
import '../challans/create_edit_challan_screen.dart';
import 'add_edit_party_screen.dart';

class PartyLedgerScreen extends StatefulWidget {
  final int partyId;
  final PartyRepository? repository;

  const PartyLedgerScreen({super.key, required this.partyId, this.repository});

  @override
  State<PartyLedgerScreen> createState() => _PartyLedgerScreenState();
}

class _PartyLedgerScreenState extends State<PartyLedgerScreen> {
  late PartyRepository _repo;
  final DocumentRepository _docRepo = DocumentRepository();
  Party? _party;
  List<Map<String, dynamic>> _ledgerEntries = [];
  List<BusinessDocument> _partyChallans = [];
  bool _showChallansPanel = true;
  String _ledgerFilter = 'all'; // 'all', 'challans', 'bills_payments'
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _repo = widget.repository ?? PartyRepository();
    RealtimeSessionService.instance.cloudDataVersionNotifier.addListener(_onDataUpdated);
    _loadLedger();
  }

  @override
  void dispose() {
    RealtimeSessionService.instance.cloudDataVersionNotifier.removeListener(_onDataUpdated);
    super.dispose();
  }

  void _onDataUpdated() {
    if (mounted) _loadLedger();
  }

  Future<void> _loadLedger() async {
    setState(() => _isLoading = true);
    final party = await _repo.getPartyById(widget.partyId);
    final entries = await _repo.getPartyLedger(widget.partyId);
    final docs = await _docRepo.getDocuments(docType: 'challan', partyId: widget.partyId);
    final activeChallans = docs.where((d) => !d.isCancelled).toList();
    if (mounted) {
      setState(() {
        _party = party;
        _ledgerEntries = entries;
        _partyChallans = activeChallans;
        _isLoading = false;
      });
    }
  }

  void _shareLedgerSummary() {
    if (_party == null) return;
    final balance = _party!.currentBalanceRupees;
    final isReceivable = balance >= 0;

    HapticFeedback.lightImpact();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Text(
                  '${_party!.name} • ${Provider.of<LanguageProvider>(context, listen: false).tr(en: 'Share Ledger', hi: 'खाता शेयर करें')}',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primaryNavy,
                  ),
                ),
                const SizedBox(height: 14),
                // 1. PDF Statement Share
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E3A8A).withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.picture_as_pdf_rounded, color: Color(0xFF1E3A8A), size: 20),
                  ),
                  title: Text(
                    Provider.of<LanguageProvider>(context, listen: false).tr(
                      en: '📄 Share PDF Statement',
                      hi: '📄 PDF खाता विवरण शेयर करें',
                    ),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    Provider.of<LanguageProvider>(context, listen: false).tr(
                      en: 'Printable Surat market format PDF with bills & QR',
                      hi: 'सूरत मार्केट फ़ॉर्मेट में बिल व QR कोड सहित PDF',
                    ),
                    style: const TextStyle(fontSize: 11),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    PdfService.sharePartyLedgerPdf(
                      partyName: _party!.name,
                      partyPhone: _party!.phone,
                      partyAddress: _party!.address,
                      currentBalanceRupees: balance,
                      ledgerEntries: _ledgerEntries,
                    );
                  },
                ),
                // 2. UPI QR Code Modal
                if (isReceivable && balance > 0)
                  ListTile(
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.qr_code_2_rounded, color: Color(0xFF10B981), size: 20),
                    ),
                    title: Text(
                      Provider.of<LanguageProvider>(context, listen: false).tr(
                        en: '⚡ Collect Payment via UPI QR',
                        hi: '⚡ UPI QR कोड से पेमेंट लें',
                      ),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      Provider.of<LanguageProvider>(context, listen: false).tr(
                        en: 'Instant scan & pay via GPay / PhonePe / Paytm',
                        hi: 'GPay / PhonePe / Paytm से तुरंत स्कैन व पे',
                      ),
                      style: const TextStyle(fontSize: 11),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      UpiQrDialog.show(
                        context,
                        partyName: _party!.name,
                        amountRupees: balance.abs(),
                      );
                    },
                  ),
                // 3. Text Message Summary
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0284C7).withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.chat_bubble_outline_rounded, color: Color(0xFF0284C7), size: 20),
                  ),
                  title: Text(
                    Provider.of<LanguageProvider>(context, listen: false).tr(
                      en: '💬 Share Text Summary',
                      hi: '💬 केवल टेक्स्ट सारांश भेजें',
                    ),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    Provider.of<LanguageProvider>(context, listen: false).tr(
                      en: 'Quick WhatsApp ledger balance message',
                      hi: 'WhatsApp पर संक्षिप्त खाता बही संदेश',
                    ),
                    style: const TextStyle(fontSize: 11),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    final lang = Provider.of<LanguageProvider>(context, listen: false);
                    final isHi = lang.isHindi;
                    final message = isHi
                        ? '''
*DM LACE SURAT*
सूरत टेक्सटाइल मार्केट
----------------------------------------
खाता विवरण
पार्टी: ${_party!.name}
तारीख: ${DateFormatter.today()}
----------------------------------------
${isReceivable ? "बाकी रकम (लेना):" : "जमा रकम (देना):"} ₹ ${CurrencyFormatter.format(balance.abs())}
----------------------------------------
${isReceivable ? "कृपया बकाया राशि का भुगतान जल्द कराने की कृपा करें।" : "आपका खाता हमारे यहां जमा है।"}
धन्यवाद! • DM Lace Surat
'''
                        : '''
*DM LACE SURAT*
Surat Textile Market
----------------------------------------
Account Statement
Party: ${_party!.name}
Date: ${DateFormatter.today()}
----------------------------------------
${isReceivable ? "Balance Due:" : "Advance Deposit:"} ₹ ${CurrencyFormatter.format(balance.abs())}
----------------------------------------
${isReceivable ? "Please arrange payment at your earliest convenience." : "Your account has a credit balance."}
Thank You! • DM Lace Surat
''';
                    ShareHelper.shareText(message, subject: 'DM Lace Surat - ${_party!.name}');
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _makePhoneCall(String phone) async {
    final cleanPhone = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (cleanPhone.isEmpty) return;
    final Uri callUri = Uri(scheme: 'tel', path: cleanPhone);
    try {
      if (await canLaunchUrl(callUri)) {
        await launchUrl(callUri);
      } else {
        _copyPhone(phone);
      }
    } catch (_) {
      _copyPhone(phone);
    }
  }

  void _copyPhone(String phone) {
    Clipboard.setData(ClipboardData(text: phone));
    final lang = Provider.of<LanguageProvider>(context, listen: false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(lang.tr(en: 'Phone number copied: $phone', hi: 'फ़ोन नंबर कॉपी हो गया: $phone')),
        backgroundColor: AppColors.primaryNavy,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _openWhatsAppChat() async {
    if (_party == null || _party!.phone == null || _party!.phone!.isEmpty) return;
    var cleanPhone = _party!.phone!.replaceAll(RegExp(r'[^0-9]'), '');
    if (cleanPhone.length == 10) {
      cleanPhone = '91$cleanPhone';
    }
    final balance = _party!.currentBalanceRupees;
    final isReceivable = balance >= 0;
    final balanceText = '₹ ${CurrencyFormatter.format(balance.abs())}';

    final lang = Provider.of<LanguageProvider>(context, listen: false);
    final message = lang.isHindi
        ? '''
*DM LACE SURAT*
सूरत टेक्सटाइल मार्केट
----------------------------------------
खाता विवरण
पार्टी: ${_party!.name}
तारीख: ${DateFormatter.today()}
----------------------------------------
${isReceivable ? "बाकी रकम (लेना):" : "जमा रकम (देना):"} $balanceText
----------------------------------------
${isReceivable ? "कृपया बकाया राशि का भुगतान जल्द कराने की कृपा करें।" : "आपका खाता हमारे यहां जमा है।"}
धन्यवाद! • DM Lace Surat
'''
        : '''
*DM LACE SURAT*
Surat Textile Market
----------------------------------------
Account Statement
Party: ${_party!.name}
Date: ${DateFormatter.today()}
----------------------------------------
${isReceivable ? "Balance Due:" : "Advance Deposit:"} $balanceText
----------------------------------------
${isReceivable ? "Please arrange payment at your earliest convenience." : "Your account has a credit balance."}
Thank You! • DM Lace Surat
''';

    final Uri waUri = Uri.parse('https://wa.me/$cleanPhone?text=${Uri.encodeComponent(message)}');
    try {
      if (await canLaunchUrl(waUri)) {
        await launchUrl(waUri, mode: LaunchMode.externalApplication);
      } else {
        ShareHelper.shareText(message, subject: '${_party!.name} - DM Lace Surat');
      }
    } catch (_) {
      ShareHelper.shareText(message, subject: '${_party!.name} - DM Lace Surat');
    }
  }

  Future<void> _deleteParty() async {
    final canDelete = await _repo.canDeleteParty(widget.partyId);
    if (!mounted) return;

    if (!canDelete) {
      final confirmArchive = await ConfirmationDialog.show(
        context: context,
        title: 'Transactions Exist on Party',
        message: 'This party has bills or payments recorded. To preserve accounting integrity, this party will be archived instead of permanently deleted.',
        confirmText: 'Archive Party',
        isDestructive: false,
      );
      if (confirmArchive == true) {
        await _repo.deleteParty(widget.partyId);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Party archived successfully.')),
          );
          Navigator.of(context).pop();
        }
      }
    } else {
      final confirmDelete = await ConfirmationDialog.show(
        context: context,
        title: 'Delete Party',
        message: 'Are you sure you want to permanently delete this party? This action cannot be undone.',
        confirmText: 'Delete Permanently',
        isDestructive: true,
      );
      if (confirmDelete == true) {
        await _repo.deleteParty(widget.partyId);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Party deleted.')),
          );
          Navigator.of(context).pop();
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.watch<LanguageProvider>();
    if (_isLoading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Party Ledger')),
        body: const Center(child: CircularProgressIndicator(color: AppColors.primaryGold)),
      );
    }

    if (_party == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Party Not Found')),
        body: const Center(child: Text('Party could not be found.')),
      );
    }

    final balance = _party!.currentBalanceRupees;
    final isReceivable = balance >= 0;

    return Scaffold(
      backgroundColor: AppColors.backgroundLight,
      appBar: AppBar(
        title: Row(
          children: [
            PartyAvatar(
              name: _party!.name,
              imagePath: _party!.imagePath,
              size: 32,
              fontSize: 13,
              heroTag: 'party_avatar_${_party!.id}',
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _party!.name,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          if (_party!.phone != null && _party!.phone!.isNotEmpty) ...[
            IconButton(
              icon: const Icon(Icons.call_rounded, color: AppColors.goldLight),
              tooltip: 'कॉल करें (Call)',
              onPressed: () => _makePhoneCall(_party!.phone!),
            ),
            IconButton(
              icon: const Icon(Icons.chat_bubble_outline_rounded, color: Color(0xFF4ADE80)),
              tooltip: 'व्हाट्सएप्प (WhatsApp)',
              onPressed: _openWhatsAppChat,
            ),
          ],
          IconButton(
            icon: const Icon(Icons.qr_code_2_rounded, color: Color(0xFFFDE047)),
            tooltip: 'UPI QR कोड (भुगतान लें)',
            onPressed: () {
              UpiQrDialog.show(
                context,
                partyName: _party!.name,
                amountRupees: balance > 0 ? balance.abs() : 0,
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.share_outlined, color: AppColors.goldLight),
            onPressed: _shareLedgerSummary,
            tooltip: 'Share Statement',
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert, color: AppColors.goldLight),
            onSelected: (val) async {
              if (val == 'edit') {
                final res = await Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => AddEditPartyScreen(party: _party)),
                );
                if (res == true) _loadLedger();
              } else if (val == 'delete') {
                _deleteParty();
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: 'edit',
                child: Row(
                  children: [Icon(Icons.edit_outlined, size: 18), SizedBox(width: 8), Text('Edit Details')],
                ),
              ),
              const PopupMenuItem(
                value: 'delete',
                child: Row(
                  children: [Icon(Icons.delete_outline, size: 18, color: AppColors.payableRed), SizedBox(width: 8), Text('Delete / Archive', style: TextStyle(color: AppColors.payableRed))],
                ),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          // Header Card with Outstanding Status
          Container(
            color: AppColors.primaryNavy,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_party!.phone != null && _party!.phone!.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  InkWell(
                                    onTap: () => _copyPhone(_party!.phone!),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.phone_android_rounded, size: 13, color: AppColors.primaryGold),
                                        const SizedBox(width: 4),
                                        Text(
                                          _party!.phone!,
                                          style: const TextStyle(color: AppColors.goldLight, fontSize: 13, fontWeight: FontWeight.w600),
                                        ),
                                        const SizedBox(width: 4),
                                        const Icon(Icons.copy_rounded, size: 11, color: AppColors.textMuted),
                                      ],
                                    ),
                                  ),
                                  InkWell(
                                    onTap: () => _makePhoneCall(_party!.phone!),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.blue.withValues(alpha: 0.25),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(color: Colors.blue.withValues(alpha: 0.5)),
                                      ),
                                      child: const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.call_rounded, size: 10, color: Colors.lightBlueAccent),
                                          SizedBox(width: 3),
                                          Text('कॉल', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                                        ],
                                      ),
                                    ),
                                  ),
                                  InkWell(
                                    onTap: _openWhatsAppChat,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF25D366).withValues(alpha: 0.25),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(color: const Color(0xFF25D366).withValues(alpha: 0.5)),
                                      ),
                                      child: const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.chat_bubble_rounded, size: 10, color: Color(0xFF4ADE80)),
                                          SizedBox(width: 3),
                                          Text('WhatsApp', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (_party!.address != null && _party!.address!.isNotEmpty)
                            Text(
                              _party!.address!,
                              style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppColors.navySurface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.primaryGold.withValues(alpha: 0.3)),
                  ),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isReceivable ? 'NET RECEIVABLE (लेना बाकी)' : 'NET PAYABLE (देना बाकी)',
                            style: const TextStyle(
                              color: AppColors.goldLight,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            CurrencyFormatter.format(balance.abs()),
                            style: TextStyle(
                              color: isReceivable ? const Color(0xFF4ADE80) : const Color(0xFFF87171),
                              fontSize: 22,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ],
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFFDE047),
                              side: const BorderSide(color: Color(0xFFD4AF37)),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            icon: const Icon(Icons.qr_code_2_rounded, size: 16),
                            label: const Text('UPI QR', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                            onPressed: () {
                              UpiQrDialog.show(
                                context,
                                partyName: _party!.name,
                                amountRupees: balance > 0 ? balance.abs() : 0,
                              );
                            },
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.primaryGold,
                              foregroundColor: AppColors.primaryNavy,
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            icon: const Icon(Icons.currency_rupee_rounded, size: 16),
                            label: Text(
                              isReceivable ? 'Receive' : 'Pay',
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                            ),
                            onPressed: () async {
                              final txType = isReceivable ? 'customer_receipt' : 'supplier_payment';
                              await Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => PaymentEntryScreen(
                                    initialPartyId: _party!.id,
                                    initialTxType: txType,
                                    lockTxType: true,
                                  ),
                                ),
                              );
                              _loadLedger();
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Action Buttons Bar
          Container(
            color: AppColors.surfaceWhite,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.receipt_long, size: 15),
                    label: const Text('बिल (Bill)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      side: const BorderSide(color: Color(0xFFCBD5E1)),
                    ),
                    onPressed: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => CreateEditBillScreen(initialPartyId: _party!.id),
                        ),
                      );
                      _loadLedger();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.local_shipping_outlined, size: 15),
                    label: const Text('चालान', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      side: const BorderSide(color: Color(0xFFCBD5E1)),
                    ),
                    onPressed: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => CreateEditChallanScreen(initialPartyId: _party!.id),
                        ),
                      );
                      _loadLedger();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.call_received_rounded, size: 14, color: Color(0xFF15803D)),
                    label: Text(
                      lang.tr(en: 'Receive', hi: 'आया'),
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF15803D)),
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      side: const BorderSide(color: Color(0xFF86EFAC)),
                    ),
                    onPressed: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => PaymentEntryScreen(
                            initialPartyId: _party!.id,
                            initialTxType: 'customer_receipt',
                            lockTxType: true,
                          ),
                        ),
                      );
                      _loadLedger();
                    },
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.call_made_rounded, size: 14, color: Color(0xFFB91C1C)),
                    label: Text(
                      lang.tr(en: 'Pay', hi: 'दिया'),
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFFB91C1C)),
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      side: const BorderSide(color: Color(0xFFFCA5A5)),
                    ),
                    onPressed: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => PaymentEntryScreen(
                            initialPartyId: _party!.id,
                            initialTxType: 'supplier_payment',
                            lockTxType: true,
                          ),
                        ),
                      );
                      _loadLedger();
                    },
                  ),
                ),
              ],
            ),
          ),

          // Total Challan Summary Bar for this Party
          _buildPartyChallanSummaryCard(lang),

          // Filter Tabs: All | Only Challans | Bills & Payments
          Container(
            color: AppColors.surfaceWhite,
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Row(
              children: [
                _buildFilterTab(
                  id: 'all',
                  label: lang.tr(en: 'All (${_ledgerEntries.length})', hi: 'सभी (${_ledgerEntries.length})'),
                ),
                const SizedBox(width: 8),
                _buildFilterTab(
                  id: 'challans',
                  label: lang.tr(
                    en: 'Only Challans (${_partyChallans.length})',
                    hi: 'केवल चालान (${_partyChallans.length})',
                  ),
                ),
                const SizedBox(width: 8),
                _buildFilterTab(
                  id: 'bills_payments',
                  label: lang.tr(en: 'Bills & Pay', hi: 'बिल / पेमेंट'),
                ),
              ],
            ),
          ),

          if (_ledgerFilter == 'challans')
            Expanded(
              child: _partyChallans.isEmpty
                  ? EmptyState(
                      icon: Icons.local_shipping_outlined,
                      title: lang.tr(en: 'No Challans Yet', hi: 'कोई चालान नहीं'),
                      message: lang.tr(
                        en: 'No delivery challans recorded for this party yet.',
                        hi: 'इस पार्टी के लिए अभी तक कोई चालान नहीं बना है।',
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 24),
                      itemCount: _partyChallans.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) => _buildPartyChallanCard(_partyChallans[index], lang),
                    ),
            )
          else ...[
            _buildLedgerTotalsBar(lang),
            // Ledger Table / List Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: AppColors.surfaceMuted,
              child: const Row(
                children: [
                  Expanded(flex: 3, child: Text('Date & Detail', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.textSecondary))),
                  Expanded(flex: 2, child: Text('Debit (+)', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.textSecondary))),
                  Expanded(flex: 2, child: Text('Credit (-)', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.textSecondary))),
                  Expanded(flex: 2, child: Text('Balance', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.textSecondary))),
                ],
              ),
            ),

            // Ledger Entries
            Expanded(
              child: _filteredLedgerEntries.isEmpty
                  ? const EmptyState(
                      icon: Icons.history_rounded,
                      title: 'No Ledger Entries',
                      message: 'No bills, challans, or payments recorded for this party yet.',
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      itemCount: _filteredLedgerEntries.length,
                      separatorBuilder: (context, index) => const Divider(height: 1, indent: 16, endIndent: 16),
                      itemBuilder: (context, index) {
                        final item = _filteredLedgerEntries[index];
                        final isChallan = item['is_challan'] == true;
                        final isConverted = item['is_converted'] == true;
                        final debitPaise = item['debit_paise'] as int;
                        final creditPaise = item['credit_paise'] as int;
                        final runningPaise = item['running_balance_paise'] as int;
                        final dateStr = item['date'] as String;

                        return Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Date & Description
                              Expanded(
                                flex: 3,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      DateFormatter.format(DateFormatter.parse(dateStr)),
                                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textMuted),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      item['description'] as String,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: isChallan ? AppColors.secondaryNavy : AppColors.textPrimary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                              // Debit
                              Expanded(
                                flex: 2,
                                child: Text(
                                  debitPaise > 0
                                      ? CurrencyFormatter.formatSmartPaise(debitPaise)
                                      : '-',
                                  textAlign: TextAlign.right,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: isChallan ? AppColors.secondaryNavy : AppColors.textPrimary,
                                  ),
                                ),
                              ),

                              // Credit
                              Expanded(
                                flex: 2,
                                child: Text(
                                  creditPaise > 0 ? CurrencyFormatter.formatSmartPaise(creditPaise) : '-',
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.successGreen),
                                ),
                              ),

                              // Running Balance
                              Expanded(
                                flex: 2,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      isConverted
                                          ? '(Converted)'
                                          : CurrencyFormatter.formatSmartPaise(runningPaise.abs()),
                                      textAlign: TextAlign.right,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: isConverted
                                            ? AppColors.textMuted
                                            : (runningPaise >= 0 ? AppColors.receivableGreen : AppColors.payableRed),
                                      ),
                                    ),
                                    if (!isConverted)
                                      Text(
                                        runningPaise == 0
                                            ? lang.tr(en: 'Settled', hi: 'बराबर')
                                            : (runningPaise > 0
                                                ? lang.tr(en: 'Dr (Due)', hi: 'लेना')
                                                : lang.tr(en: 'Cr (Adv)', hi: 'देना')),
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w700,
                                          color: runningPaise == 0
                                              ? AppColors.textMuted
                                              : (runningPaise > 0 ? AppColors.receivableGreen : AppColors.payableRed),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLedgerTotalsBar(LanguageProvider lang) {
    final entries = _filteredLedgerEntries;
    final totalDebit = entries.fold<int>(0, (sum, e) => sum + ((e['debit_paise'] as int?) ?? 0));
    final totalCredit = entries.fold<int>(0, (sum, e) => sum + ((e['credit_paise'] as int?) ?? 0));
    final closingPaise = totalDebit - totalCredit;

    return Container(
      color: const Color(0xFFF8FAFC),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  lang.tr(en: 'Total Debit (+)', hi: 'कुल डेबिट (+)'),
                  style: const TextStyle(fontSize: 10, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                ),
                Text(
                  CurrencyFormatter.formatSmartPaise(totalDebit),
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppColors.primaryNavy),
                ),
              ],
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  lang.tr(en: 'Total Credit (-)', hi: 'कुल क्रेडिट (-)'),
                  style: const TextStyle(fontSize: 10, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                ),
                Text(
                  CurrencyFormatter.formatSmartPaise(totalCredit),
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppColors.successGreen),
                ),
              ],
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  lang.tr(en: 'Net Balance', hi: 'अंतिम बैलेंस'),
                  style: const TextStyle(fontSize: 10, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                ),
                Text(
                  '${CurrencyFormatter.formatSmartPaise(closingPaise.abs())} ${closingPaise >= 0 ? 'Dr' : 'Cr'}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    color: closingPaise >= 0 ? AppColors.receivableGreen : AppColors.payableRed,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Map<String, dynamic>> get _filteredLedgerEntries {
    if (_ledgerFilter == 'bills_payments') {
      return _ledgerEntries.where((e) => e['is_challan'] != true).toList();
    }
    return _ledgerEntries;
  }

  Widget _buildFilterTab({required String id, required String label}) {
    final selected = _ledgerFilter == id;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _ledgerFilter = id),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 6),
          decoration: BoxDecoration(
            color: selected ? AppColors.primaryNavy : const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected ? AppColors.primaryNavy : const Color(0xFFE2E8F0),
            ),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: selected ? AppColors.primaryGold : const Color(0xFF475569),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _payChallan(BusinessDocument c) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PaymentEntryScreen(
          initialPartyId: _party!.id,
          initialTxType: c.isPurchase ? 'supplier_payment' : 'customer_receipt',
          initialRelatedDocId: c.id,
          lockTxType: true,
          initialAmountRupees: c.remainingBalancePaise > 0
              ? c.remainingBalanceRupees
              : (c.grandTotalPaise > 0 ? c.grandTotalRupees : null),
        ),
      ),
    );
    _loadLedger();
  }

  Future<void> _deleteChallanFromParty(BusinessDocument c, LanguageProvider lang) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => ConfirmationDialog(
        title: lang.tr(en: 'Delete Challan?', hi: 'चालान डिलीट करें?'),
        message: lang.tr(
          en: 'Delete Challan #${c.docNumber}? It will move to Recycle Bin and update party balance.',
          hi: 'क्या चालान #${c.docNumber} डिलीट करना है? यह रीसायकल बिन में जाएगा और पार्टी का हिसाब अपडेट होगा।',
        ),
        confirmText: lang.tr(en: 'Delete', hi: 'डिलीट करें'),
        isDestructive: true,
      ),
    );
    if (confirmed == true && c.id != null) {
      await _docRepo.deleteDocument(c.id!);
      _loadLedger();
    }
  }

  Widget _buildPartyChallanCard(BusinessDocument c, LanguageProvider lang) {
    final isPaid = c.isSettledPaid;
    final isPartial = !isPaid && c.paidAmountPaise > 0 && c.remainingBalancePaise > 0;
    final isConverted = c.isConvertedChallan;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isPaid
              ? const Color(0xFF86EFAC)
              : (isPartial ? const Color(0xFFFCD34D) : const Color(0xFFE2E8F0)),
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () async {
          await Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => BillDetailScreen(documentId: c.id!)),
          );
          _loadLedger();
        },
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '#${c.docNumber}',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: AppColors.primaryNavy),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: c.isPurchase ? const Color(0xFFCCFBF1) : const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      c.isPurchase
                          ? lang.tr(en: 'Kacha Maal', hi: 'कच्चा माल')
                          : lang.tr(en: 'Wholeseller', hi: 'होलसेल'),
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        color: c.isPurchase ? const Color(0xFF0F766E) : const Color(0xFF92400E),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    DateFormatter.format(DateFormatter.parse(c.docDate)),
                    style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: isConverted
                          ? const Color(0xFFE2E8F0)
                          : (isPaid
                              ? const Color(0xFFDCFCE7)
                              : (isPartial ? const Color(0xFFFEF3C7) : const Color(0xFFFEE2E2))),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      isConverted
                          ? lang.tr(en: 'Converted', hi: 'बिल बन गया')
                          : (isPaid
                              ? lang.tr(en: 'PAID ✔', hi: 'पेमेंट हो गया ✔')
                              : (isPartial
                                  ? lang.tr(en: 'PARTIAL', hi: 'आंशिक बाकी')
                                  : lang.tr(en: 'UNPAID', hi: 'बाकी'))),
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: isConverted
                            ? const Color(0xFF475569)
                            : (isPaid
                                ? const Color(0xFF15803D)
                                : (isPartial ? const Color(0xFFB45309) : const Color(0xFFDC2626))),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${lang.tr(en: 'Total:', hi: 'कुल:')} ${CurrencyFormatter.formatPaise(c.grandTotalPaise, showDecimals: false)}',
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppColors.primaryNavy),
                        ),
                        if (c.paidAmountPaise > 0 || (!isPaid && !isConverted))
                          Text(
                            isPaid
                                ? lang.tr(en: 'Fully Settled', hi: 'पूरा जमा हो गया')
                                : '${lang.tr(en: 'Paid:', hi: 'जमा:')} ${CurrencyFormatter.formatPaise(c.paidAmountPaise, showDecimals: false)}  •  ${lang.tr(en: 'Due:', hi: 'बाकी:')} ${CurrencyFormatter.formatPaise(c.remainingBalancePaise, showDecimals: false)}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: isPaid ? const Color(0xFF15803D) : const Color(0xFFDC2626),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (!isPaid && !isConverted)
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primaryGold,
                        foregroundColor: AppColors.primaryNavy,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      icon: const Icon(Icons.payments_rounded, size: 14),
                      label: Text(
                        c.isPurchase
                            ? lang.tr(en: 'Pay', hi: 'पेमेंट दें')
                            : lang.tr(en: 'Receive', hi: 'पेमेंट लें'),
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900),
                      ),
                      onPressed: () => _payChallan(c),
                    ),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Color(0xFFDC2626)),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                    tooltip: lang.tr(en: 'Delete Challan', hi: 'चालान डिलीट करें'),
                    onPressed: () => _deleteChallanFromParty(c, lang),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPartyChallanSummaryCard(LanguageProvider lang) {
    final activeChallans = _partyChallans.where((c) => !c.isConvertedChallan).toList();
    final totalCount = activeChallans.length;
    final totalPaise = activeChallans.fold<int>(0, (sum, c) => sum + c.grandTotalPaise);
    final paidPaise = activeChallans.fold<int>(0, (sum, c) => sum + c.paidAmountPaise);
    final duePaise = activeChallans.fold<int>(0, (sum, c) => sum + c.remainingBalancePaise);

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.primaryGold.withValues(alpha: 0.45)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Row(
                  children: [
                    const Icon(Icons.local_shipping_rounded, size: 16, color: Color(0xFFD97706)),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        lang.tr(
                          en: 'Total Challan Account ($totalCount)',
                          hi: 'कुल चालान हिसाब ($totalCount चालान)',
                        ),
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.primaryNavy,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              if (totalCount > 0)
                InkWell(
                  onTap: () => setState(() => _showChallansPanel = !_showChallansPanel),
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Row(
                      children: [
                        Text(
                          _showChallansPanel
                              ? lang.tr(en: 'Hide', hi: 'छुपाएं')
                              : lang.tr(en: 'View All', hi: 'सभी देखें'),
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF2563EB),
                          ),
                        ),
                        Icon(
                          _showChallansPanel ? Icons.expand_less : Icons.expand_more,
                          size: 16,
                          color: const Color(0xFF2563EB),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _buildChallanMetricCell(
                  label: lang.tr(en: 'Total Challan', hi: 'कुल चालान रकम'),
                  value: CurrencyFormatter.formatPaise(totalPaise, showDecimals: false),
                  color: AppColors.primaryNavy,
                ),
              ),
              Expanded(
                child: _buildChallanMetricCell(
                  label: lang.tr(en: 'Paid', hi: 'जमा / हो गया'),
                  value: CurrencyFormatter.formatPaise(paidPaise, showDecimals: false),
                  color: const Color(0xFF15803D),
                ),
              ),
              Expanded(
                child: _buildChallanMetricCell(
                  label: lang.tr(en: 'Due', hi: 'बाकी चालान'),
                  value: totalCount == 0
                      ? '₹0'
                      : (duePaise <= 0 && totalPaise > 0
                          ? lang.tr(en: 'Paid ✔', hi: 'चुकता ✔')
                          : CurrencyFormatter.formatPaise(duePaise, showDecimals: false)),
                  color: duePaise > 0 ? const Color(0xFFDC2626) : (totalCount > 0 && totalPaise > 0 ? const Color(0xFF15803D) : AppColors.textMuted),
                ),
              ),
            ],
          ),
          if (_showChallansPanel && _partyChallans.isNotEmpty) ...[
            const Divider(height: 16),
            ..._partyChallans.map((c) {
              final isPaid = c.isSettledPaid;
              final isPartial = !isPaid && c.paidAmountPaise > 0 && c.remainingBalancePaise > 0;
              final isConverted = c.isConvertedChallan;
              return InkWell(
                onTap: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => BillDetailScreen(documentId: c.id!)),
                  );
                  _loadLedger();
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '#${c.docNumber} • ${DateFormatter.format(DateFormatter.parse(c.docDate))}',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF1E293B)),
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (isPartial)
                              Text(
                                '${lang.tr(en: 'Due:', hi: 'बाकी:')} ${CurrencyFormatter.formatPaise(c.remainingBalancePaise, showDecimals: false)}',
                                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFFB45309)),
                              ),
                          ],
                        ),
                      ),
                      Text(
                        CurrencyFormatter.formatPaise(c.grandTotalPaise, showDecimals: false),
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppColors.primaryNavy),
                      ),
                      const SizedBox(width: 6),
                      if (!isPaid && !isConverted)
                        InkWell(
                          onTap: () => _payChallan(c),
                          borderRadius: BorderRadius.circular(5),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(
                              color: AppColors.primaryGold,
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              lang.tr(en: 'Pay', hi: 'पेमेंट लें'),
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w900,
                                color: AppColors.primaryNavy,
                              ),
                            ),
                          ),
                        )
                      else
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: isPaid ? const Color(0xFFDCFCE7) : const Color(0xFFE2E8F0),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            isPaid
                                ? lang.tr(en: 'Paid ✔', hi: 'हो गया ✔')
                                : lang.tr(en: 'Converted', hi: 'बिल बन गया'),
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: isPaid ? const Color(0xFF15803D) : const Color(0xFF475569),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  Widget _buildChallanMetricCell({required String label, required String value, required Color color}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        Text(value, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: color)),
      ],
    );
  }
}
