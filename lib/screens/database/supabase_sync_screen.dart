import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/database/database_helper.dart';
import '../../core/database/database_tables.dart';
import '../../core/localization/language_provider.dart';
import '../../services/supabase_service.dart';

class SupabaseSyncScreen extends StatefulWidget {
  const SupabaseSyncScreen({super.key});

  @override
  State<SupabaseSyncScreen> createState() => _SupabaseSyncScreenState();
}

class _SupabaseSyncScreenState extends State<SupabaseSyncScreen> {
  final SupabaseService _supabaseService = SupabaseService();
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _anonKeyController = TextEditingController();

  bool _isLoading = true;
  bool _isSyncing = false;
  bool _autoSyncEnabled = true;
  String? _lastSyncTime;

  int _localBillsCount = 0;
  int _localPhotosCount = 0;
  int _localTxsCount = 0;
  int _localCatalogCount = 0;
  int _localPartiesCount = 0;
  int _localWorkersCount = 0;
  int _localKataiCount = 0;

  @override
  void initState() {
    super.initState();
    _loadSettingsAndCounts();
  }

  @override
  void dispose() {
    _urlController.dispose();
    _anonKeyController.dispose();
    super.dispose();
  }

  Future<void> _loadSettingsAndCounts() async {
    setState(() => _isLoading = true);

    final url = await _supabaseService.getSupabaseUrl();
    final key = await _supabaseService.getAnonKey();
    final autoSync = await _supabaseService.isAutoSyncEnabled();
    final lastSync = await _supabaseService.getLastSyncTime();

    final db = await DatabaseHelper.instance.database;
    final bills = await db.rawQuery('SELECT COUNT(*) as cnt FROM ${DatabaseTables.tableDocuments};');
    final photos = await db.rawQuery(
        'SELECT COUNT(*) as cnt FROM ${DatabaseTables.tableDocuments} WHERE (image_path IS NOT NULL AND image_path != "") OR (image_base64 IS NOT NULL AND image_base64 != "") OR (image_url IS NOT NULL AND image_url != "");');
    final txs = await db.rawQuery('SELECT COUNT(*) as cnt FROM ${DatabaseTables.tableTransactions};');
    final catalog = await db.rawQuery('SELECT COUNT(*) as cnt FROM ${DatabaseTables.tableInventoryItems};');
    final parties = await db.rawQuery('SELECT COUNT(*) as cnt FROM ${DatabaseTables.tableParties};');
    final workers = await db.rawQuery('SELECT COUNT(*) as cnt FROM ${DatabaseTables.tableWorkers};');
    final katai = await db.rawQuery('SELECT COUNT(*) as cnt FROM ${DatabaseTables.tableMachineKataiEntries};');

    if (mounted) {
      setState(() {
        _urlController.text = url;
        _anonKeyController.text = key;
        _autoSyncEnabled = autoSync;
        _lastSyncTime = lastSync;
        _localBillsCount = (bills.first['cnt'] as int?) ?? 0;
        _localPhotosCount = (photos.first['cnt'] as int?) ?? 0;
        _localTxsCount = (txs.first['cnt'] as int?) ?? 0;
        _localCatalogCount = (catalog.first['cnt'] as int?) ?? 0;
        _localPartiesCount = (parties.first['cnt'] as int?) ?? 0;
        _localWorkersCount = (workers.first['cnt'] as int?) ?? 0;
        _localKataiCount = (katai.first['cnt'] as int?) ?? 0;
        _isLoading = false;
      });
    }
  }

  Future<void> _handleSyncNow(LanguageProvider lang) async {
    HapticFeedback.mediumImpact();
    setState(() => _isSyncing = true);

    final result = await _supabaseService.syncAllToCloud();

    if (!mounted) return;
    setState(() {
      _isSyncing = false;
      _lastSyncTime = result.timestamp.toIso8601String();
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(result.message),
        backgroundColor: result.success ? const Color(0xFF10B981) : Colors.red,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _saveSettings(LanguageProvider lang) async {
    await _supabaseService.saveSettings(
      supabaseUrl: _urlController.text.trim(),
      anonKey: _anonKeyController.text.trim(),
      autoSync: _autoSyncEnabled,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(lang.tr(en: 'Settings saved successfully!', hi: 'सेटिंग्स सफलतापूर्वक सुरक्षित हो गईं!')),
        backgroundColor: const Color(0xFF10B981),
      ),
    );
  }

  void _copySqlScript(LanguageProvider lang) {
    Clipboard.setData(const ClipboardData(text: _supabaseSqlSchema));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(lang.tr(
          en: 'Supabase SQL schema copied! Paste it in Supabase SQL Editor.',
          hi: 'Supabase SQL कोड कॉपी हो गया! इसे Supabase के SQL Editor में पेस्ट करें।',
        )),
        backgroundColor: const Color(0xFF2563EB),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lang = Provider.of<LanguageProvider>(context);

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: Text(
          lang.tr(en: 'Supabase Cloud Sync', hi: 'Supabase क्लाउड सिंक'),
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Top Status Card
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
                      ),
                      borderRadius: BorderRadius.circular(16),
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
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: const Color(0xFF3ECF8E).withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Icon(Icons.cloud_done_rounded, color: Color(0xFF3ECF8E), size: 28),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Supabase Database & Storage',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    lang.tr(
                                      en: '100% Free • Multi-tenant • Direct Photo Links',
                                      hi: '100% मुफ़्त • यूज़र-आधारित • डायरेक्ट फ़ोटो लिंक',
                                    ),
                                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Divider(color: Colors.white.withValues(alpha: 0.1)),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              lang.tr(en: 'Last Synced:', hi: 'अंतिम सिंक:'),
                              style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                            ),
                            Text(
                              _lastSyncTime != null
                                  ? _lastSyncTime!.substring(0, 16).replaceAll('T', ' ')
                                  : lang.tr(en: 'Never', hi: 'कभी नहीं'),
                              style: const TextStyle(color: Color(0xFF3ECF8E), fontWeight: FontWeight.bold, fontSize: 12),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),

                  // Action Buttons: Sync Now & Copy SQL
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: _isSyncing ? null : () => _handleSyncNow(lang),
                          icon: _isSyncing
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                )
                              : const Icon(Icons.sync_rounded),
                          label: Text(lang.tr(en: 'Sync Now', hi: 'अभी सिंक करें')),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF3ECF8E),
                            foregroundColor: Colors.black,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            elevation: 2,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      OutlinedButton.icon(
                        onPressed: () => _copySqlScript(lang),
                        icon: const Icon(Icons.code_rounded, size: 18),
                        label: Text(lang.tr(en: 'Copy SQL', hi: 'SQL कॉपी')),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF0F172A),
                          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          side: const BorderSide(color: Color(0xFFCBD5E1)),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 20),

                  // Local Data Overview Grid
                  Text(
                    lang.tr(en: 'LOCAL DATA COUNTS', hi: 'स्थानीय डेटा सारांश'),
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF64748B)),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _buildCountBadge('पार्टियां', '$_localPartiesCount', const Color(0xFF2563EB)),
                      const SizedBox(width: 8),
                      _buildCountBadge('बिल व चालान', '$_localBillsCount', const Color(0xFF10B981)),
                      const SizedBox(width: 8),
                      _buildCountBadge('डिज़ाइन फोटो', '$_localCatalogCount', const Color(0xFF9333EA)),
                      const SizedBox(width: 8),
                      _buildCountBadge('कारीगर', '$_localWorkersCount', const Color(0xFFEA580C)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _buildCountBadge('पर्ची फोटो', '$_localPhotosCount', const Color(0xFF0D9488)),
                      const SizedBox(width: 8),
                      _buildCountBadge('लेन-देन', '$_localTxsCount', const Color(0xFF4F46E5)),
                      const SizedBox(width: 8),
                      _buildCountBadge('कटाई एंट्रीज़', '$_localKataiCount', const Color(0xFFE11D48)),
                    ],
                  ),

                  const SizedBox(height: 24),

                  // Connection Settings Card
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          lang.tr(en: 'Supabase Credentials', hi: 'Supabase प्रोजेक्ट सेटिंग्स'),
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _urlController,
                          decoration: InputDecoration(
                            labelText: lang.tr(en: 'Project URL', hi: 'प्रोजेक्ट URL'),
                            hintText: 'https://xyzcompany.supabase.co',
                            prefixIcon: const Icon(Icons.link_rounded),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _anonKeyController,
                          obscureText: true,
                          decoration: InputDecoration(
                            labelText: lang.tr(en: 'Anon Key (Public)', hi: 'Anon पब्लिक Key'),
                            hintText: 'eyJhbGciOi...',
                            prefixIcon: const Icon(Icons.vpn_key_outlined),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                          ),
                        ),
                        const SizedBox(height: 12),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(lang.tr(en: 'Auto-sync in background', hi: 'बैकग्राउंड में ऑटो-सिंक')),
                          subtitle: Text(lang.tr(
                            en: 'Sync automatically when online',
                            hi: 'इंटरनेट होने पर अपने आप सुरक्षित सिंक करें',
                          )),
                          value: _autoSyncEnabled,
                          activeTrackColor: const Color(0xFF3ECF8E),
                          onChanged: (val) => setState(() => _autoSyncEnabled = val),
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: () => _saveSettings(lang),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF0F172A),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            child: Text(lang.tr(en: 'Save Settings', hi: 'सेटिंग्स सेव करें')),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 20),

                  // Open Supabase Web Console Button
                  Center(
                    child: TextButton.icon(
                      onPressed: () => launchUrl(
                        Uri.parse('https://supabase.com/dashboard'),
                        mode: LaunchMode.externalApplication,
                      ),
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: Text(lang.tr(en: 'Open Supabase Dashboard', hi: 'Supabase डैशबोर्ड खोलें')),
                      style: TextButton.styleFrom(foregroundColor: const Color(0xFF2563EB)),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildCountBadge(String label, String count, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.2)),
        ),
        child: Column(
          children: [
            Text(count, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: color)),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(fontSize: 10.5, color: color, fontWeight: FontWeight.w600),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

const String _supabaseSqlSchema = '''
-- ==========================================================
-- DM LACE SURAT - SUPABASE COMPLETE DATABASE & STORAGE SCHEMA
-- ==========================================================

-- 1. Users Table (Multi-tenant profile & auth)
CREATE TABLE IF NOT EXISTS public.users (
  id BIGINT,
  user_key TEXT UNIQUE NOT NULL,
  name TEXT,
  email TEXT,
  password_hash TEXT,
  phone TEXT,
  shop_name TEXT,
  role TEXT DEFAULT 'merchant_owner',
  last_login_at TIMESTAMPTZ,
  last_active_at TIMESTAMPTZ DEFAULT NOW(),
  created_at TIMESTAMPTZ DEFAULT NOW(),
  PRIMARY KEY (user_key)
);

-- 2. Parties Table
CREATE TABLE IF NOT EXISTS public.parties (
  id BIGINT,
  user_id TEXT NOT NULL,
  name TEXT NOT NULL,
  type TEXT DEFAULT 'customer',
  phone TEXT,
  address TEXT,
  opening_balance_paise BIGINT DEFAULT 0,
  balance_type TEXT DEFAULT 'receivable',
  current_balance_paise BIGINT DEFAULT 0,
  image_path TEXT,
  image_url TEXT,
  notes TEXT,
  is_archived INTEGER DEFAULT 0,
  is_deleted BOOLEAN DEFAULT FALSE,
  status TEXT DEFAULT 'ACTIVE',
  created_at TEXT,
  updated_at TEXT,
  PRIMARY KEY (id, user_id)
);

-- 3. Documents (Bills & Challans) Table
CREATE TABLE IF NOT EXISTS public.documents (
  id BIGINT,
  user_id TEXT NOT NULL,
  doc_number TEXT NOT NULL,
  doc_type TEXT DEFAULT 'bill',
  trade_type TEXT DEFAULT 'sale',
  party_id BIGINT,
  doc_date TEXT,
  due_date TEXT,
  subtotal_paise BIGINT DEFAULT 0,
  discount_paise BIGINT DEFAULT 0,
  tax_paise BIGINT DEFAULT 0,
  grand_total_paise BIGINT DEFAULT 0,
  paid_amount_paise BIGINT DEFAULT 0,
  remaining_balance_paise BIGINT DEFAULT 0,
  payment_status TEXT DEFAULT 'unpaid',
  is_converted_from_challan INTEGER DEFAULT 0,
  original_challan_id BIGINT,
  is_cancelled INTEGER DEFAULT 0,
  image_path TEXT,
  image_url TEXT,
  notes TEXT,
  is_deleted BOOLEAN DEFAULT FALSE,
  status TEXT DEFAULT 'ACTIVE',
  created_at TEXT,
  PRIMARY KEY (id, user_id)
);

-- 4. Catalog Items (Lace Designs with direct image URLs) Table
CREATE TABLE IF NOT EXISTS public.catalog_items (
  id BIGINT,
  user_id TEXT NOT NULL,
  design_code TEXT NOT NULL,
  item_name TEXT,
  unit TEXT DEFAULT 'meter',
  opening_quantity DOUBLE PRECISION DEFAULT 0,
  purchase_quantity DOUBLE PRECISION DEFAULT 0,
  sales_quantity DOUBLE PRECISION DEFAULT 0,
  current_stock DOUBLE PRECISION DEFAULT 0,
  purchase_rate_paise BIGINT DEFAULT 0,
  selling_rate_paise BIGINT DEFAULT 0,
  low_stock_warning_qty DOUBLE PRECISION DEFAULT 50,
  is_active INTEGER DEFAULT 1,
  category TEXT,
  width TEXT,
  colors TEXT,
  image_path TEXT,
  image_url TEXT,
  description TEXT,
  is_deleted BOOLEAN DEFAULT FALSE,
  status TEXT DEFAULT 'ACTIVE',
  created_at TEXT,
  updated_at TEXT,
  PRIMARY KEY (id, user_id)
);

-- 5. Workers (Karigars) Table
CREATE TABLE IF NOT EXISTS public.workers (
  id BIGINT,
  user_id TEXT NOT NULL,
  name TEXT NOT NULL,
  phone TEXT,
  machine_number TEXT,
  wage_type TEXT DEFAULT 'monthly_salary',
  rate_paise BIGINT DEFAULT 0,
  opening_balance_paise BIGINT DEFAULT 0,
  balance_type TEXT DEFAULT 'payable',
  current_balance_paise BIGINT DEFAULT 0,
  notes TEXT,
  is_active INTEGER DEFAULT 1,
  is_deleted BOOLEAN DEFAULT FALSE,
  status TEXT DEFAULT 'ACTIVE',
  created_at TEXT,
  updated_at TEXT,
  PRIMARY KEY (id, user_id)
);

-- 6. Worker Attendance Table
CREATE TABLE IF NOT EXISTS public.worker_attendance (
  id BIGINT,
  user_id TEXT NOT NULL,
  worker_id BIGINT,
  date TEXT,
  status TEXT DEFAULT 'present',
  worked_hours DOUBLE PRECISION DEFAULT 12.0,
  leave_hours DOUBLE PRECISION DEFAULT 0.0,
  overtime_hours DOUBLE PRECISION DEFAULT 0.0,
  notes TEXT,
  created_at TEXT,
  PRIMARY KEY (id, user_id)
);

-- 7. Worker Payments Table (Advances & Salary)
CREATE TABLE IF NOT EXISTS public.worker_payments (
  id BIGINT,
  user_id TEXT NOT NULL,
  worker_id BIGINT,
  date TEXT,
  payment_type TEXT DEFAULT 'advance',
  amount_paise BIGINT DEFAULT 0,
  payment_method TEXT DEFAULT 'cash',
  reference_no TEXT,
  notes TEXT,
  created_at TEXT,
  PRIMARY KEY (id, user_id)
);

-- 8. Machine Katai Table
CREATE TABLE IF NOT EXISTS public.machine_katai (
  id BIGINT,
  user_id TEXT NOT NULL,
  date TEXT,
  machine_number TEXT,
  worker_id BIGINT,
  design_code TEXT,
  shift TEXT DEFAULT 'day',
  quantity DOUBLE PRECISION DEFAULT 0.0,
  unit TEXT DEFAULT 'meter',
  rate_paise BIGINT DEFAULT 0,
  total_amount_paise BIGINT DEFAULT 0,
  notes TEXT,
  created_at TEXT,
  PRIMARY KEY (id, user_id)
);

-- 9. Transactions (Payments & Receipts) Table
CREATE TABLE IF NOT EXISTS public.transactions (
  id BIGINT,
  user_id TEXT NOT NULL,
  transaction_date TEXT,
  party_id BIGINT,
  transaction_type TEXT,
  amount_paise BIGINT DEFAULT 0,
  payment_method TEXT DEFAULT 'cash',
  reference_number TEXT,
  related_doc_id BIGINT,
  expense_category TEXT,
  notes TEXT,
  is_deleted BOOLEAN DEFAULT FALSE,
  created_at TEXT,
  PRIMARY KEY (id, user_id)
);

-- 10. Deleted Archive Collections (Removed items move here cleanly)
CREATE TABLE IF NOT EXISTS public.deleted_parties (
  id BIGINT,
  user_id TEXT NOT NULL,
  name TEXT,
  type TEXT,
  phone TEXT,
  address TEXT,
  current_balance_paise BIGINT DEFAULT 0,
  details_json TEXT,
  deleted_at TEXT,
  PRIMARY KEY (id, user_id)
);

CREATE TABLE IF NOT EXISTS public.deleted_documents (
  id BIGINT,
  user_id TEXT NOT NULL,
  doc_number TEXT,
  doc_type TEXT,
  party_id BIGINT,
  doc_date TEXT,
  grand_total_paise BIGINT DEFAULT 0,
  details_json TEXT,
  deleted_at TEXT,
  PRIMARY KEY (id, user_id)
);

CREATE TABLE IF NOT EXISTS public.deleted_catalog_items (
  id BIGINT,
  user_id TEXT NOT NULL,
  design_code TEXT,
  item_name TEXT,
  category TEXT,
  selling_rate_paise BIGINT DEFAULT 0,
  image_url TEXT,
  details_json TEXT,
  deleted_at TEXT,
  PRIMARY KEY (id, user_id)
);

CREATE TABLE IF NOT EXISTS public.deleted_workers (
  id BIGINT,
  user_id TEXT NOT NULL,
  name TEXT,
  phone TEXT,
  machine_number TEXT,
  rate_paise BIGINT DEFAULT 0,
  details_json TEXT,
  deleted_at TEXT,
  PRIMARY KEY (id, user_id)
);

CREATE TABLE IF NOT EXISTS public.deleted_transactions (
  id BIGINT,
  user_id TEXT NOT NULL,
  party_id BIGINT,
  transaction_type TEXT,
  amount_paise BIGINT DEFAULT 0,
  transaction_date TEXT,
  details_json TEXT,
  deleted_at TEXT,
  PRIMARY KEY (id, user_id)
);

-- 11. Deleted Records Master Index
CREATE TABLE IF NOT EXISTS public.deleted_records (
  id BIGSERIAL PRIMARY KEY,
  user_id TEXT NOT NULL,
  entity_type TEXT NOT NULL,
  entity_id BIGINT NOT NULL,
  title TEXT,
  subtitle TEXT,
  details_json TEXT,
  status TEXT DEFAULT '🔴 DELETED FROM FRONTEND (हटाया गया)',
  is_deleted BOOLEAN DEFAULT TRUE,
  is_restored INTEGER DEFAULT 0,
  deleted_at TEXT,
  UNIQUE (user_id, entity_type, entity_id)
);

-- 12. Full Shop JSON Backups Table
CREATE TABLE IF NOT EXISTS public.backups (
  user_key TEXT PRIMARY KEY,
  backup_json TEXT,
  updated_at TEXT
);

-- 13. Storage Buckets (Public for instant 1-click photo & video viewing)
INSERT INTO storage.buckets (id, name, public)
VALUES ('catalog_images', 'catalog_images', true),
       ('challan_slips', 'challan_slips', true)
ON CONFLICT (id) DO NOTHING;

-- Public Storage Policies (Allows anyone with link to view image/video directly)
DROP POLICY IF EXISTS "Public Access" ON storage.objects;
DROP POLICY IF EXISTS "Public Upload" ON storage.objects;
DROP POLICY IF EXISTS "Public Update" ON storage.objects;
DROP POLICY IF EXISTS "Public Delete" ON storage.objects;
CREATE POLICY "Public Access" ON storage.objects FOR SELECT USING (true);
CREATE POLICY "Public Upload" ON storage.objects FOR INSERT WITH CHECK (true);
CREATE POLICY "Public Update" ON storage.objects FOR UPDATE USING (true);
CREATE POLICY "Public Delete" ON storage.objects FOR DELETE USING (true);

-- 14. Unlock Tables & Grant API Permissions so Publishable Key can Read/Write/Delete
DO \$\$
DECLARE
  t text;
BEGIN
  FOR t IN
    SELECT tablename FROM pg_tables WHERE schemaname = 'public'
  LOOP
    EXECUTE format('ALTER TABLE public.%I DISABLE ROW LEVEL SECURITY;', t);
  END LOOP;
END \$\$;
GRANT USAGE ON SCHEMA public TO anon, authenticated;
GRANT ALL PRIVILEGES ON ALL TABLES IN SCHEMA public TO anon, authenticated;
GRANT ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA public TO anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON SEQUENCES TO anon, authenticated;

-- 15. Auto-Delete All User Data Across Every Table When User Account Is Deleted
CREATE OR REPLACE FUNCTION public.handle_user_delete_cascade()
RETURNS TRIGGER AS \$\$
BEGIN
  DELETE FROM public.parties WHERE user_id = OLD.user_key;
  DELETE FROM public.documents WHERE user_id = OLD.user_key;
  DELETE FROM public.catalog_items WHERE user_id = OLD.user_key;
  DELETE FROM public.workers WHERE user_id = OLD.user_key;
  DELETE FROM public.worker_attendance WHERE user_id = OLD.user_key;
  DELETE FROM public.worker_payments WHERE user_id = OLD.user_key;
  DELETE FROM public.machine_katai WHERE user_id = OLD.user_key;
  DELETE FROM public.transactions WHERE user_id = OLD.user_key;
  DELETE FROM public.deleted_parties WHERE user_id = OLD.user_key;
  DELETE FROM public.deleted_documents WHERE user_id = OLD.user_key;
  DELETE FROM public.deleted_catalog_items WHERE user_id = OLD.user_key;
  DELETE FROM public.deleted_workers WHERE user_id = OLD.user_key;
  DELETE FROM public.deleted_transactions WHERE user_id = OLD.user_key;
  DELETE FROM public.deleted_records WHERE user_id = OLD.user_key;
  DELETE FROM public.backups WHERE user_key = OLD.user_key;
  RETURN OLD;
END;
\$\$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS trg_user_delete_cascade ON public.users;
CREATE TRIGGER trg_user_delete_cascade
  AFTER DELETE ON public.users
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_user_delete_cascade();

-- 16. Enable Realtime WebSocket for Instant Logout & Live Home Sync
DO \$\$
DECLARE t text;
BEGIN
  FOR t IN SELECT unnest(ARRAY['users', 'parties', 'documents', 'catalog_items', 'workers', 'transactions'])
  LOOP
    EXECUTE format('ALTER TABLE public.%I REPLICA IDENTITY FULL;', t);
    IF NOT EXISTS (
      SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = t
    ) THEN
      EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I;', t);
    END IF;
  END LOOP;
END \$\$;
''';
