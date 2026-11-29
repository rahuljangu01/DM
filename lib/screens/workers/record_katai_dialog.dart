import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_colors.dart';
import '../../models/worker.dart';
import '../../models/machine_katai_entry.dart';
import '../../core/localization/language_provider.dart';
import '../../repositories/worker_repository.dart';

class RecordKataiDialog extends StatefulWidget {
  final WorkerRepository repository;
  final List<Worker> workers;
  final List<String> machines;
  final Worker? preselectedWorker;
  final DateTime? initialDate;

  const RecordKataiDialog({
    super.key,
    required this.repository,
    required this.workers,
    required this.machines,
    this.preselectedWorker,
    this.initialDate,
  });

  static Future<bool?> show(
    BuildContext context, {
    required WorkerRepository repository,
    required List<Worker> workers,
    required List<String> machines,
    Worker? preselectedWorker,
    DateTime? initialDate,
  }) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => RecordKataiDialog(
        repository: repository,
        workers: workers,
        machines: machines,
        preselectedWorker: preselectedWorker,
        initialDate: initialDate,
      ),
    );
  }

  @override
  State<RecordKataiDialog> createState() => _RecordKataiDialogState();
}

class _RecordKataiDialogState extends State<RecordKataiDialog> {
  final _formKey = GlobalKey<FormState>();

  late DateTime _selectedDate;
  int? _selectedWorkerId;
  String? _selectedMachine;
  String _shift = 'day'; // 'day', 'night'
  String _unit = 'meter'; // 'meter', 'piece', 'than'

  late TextEditingController _designController;
  late TextEditingController _qtyController;
  late TextEditingController _notesController;

  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _selectedDate = widget.initialDate ?? DateTime.now();
    _designController = TextEditingController();
    _qtyController = TextEditingController();
    _notesController = TextEditingController();

    if (widget.preselectedWorker != null) {
      _selectedWorkerId = widget.preselectedWorker!.id;
      if (widget.preselectedWorker!.machineNumber != null && widget.preselectedWorker!.machineNumber!.isNotEmpty) {
        _selectedMachine = widget.preselectedWorker!.machineNumber;
      }
    } else if (widget.workers.isNotEmpty) {
      _selectedWorkerId = widget.workers.first.id;
      if (widget.workers.first.machineNumber != null && widget.workers.first.machineNumber!.isNotEmpty) {
        _selectedMachine = widget.workers.first.machineNumber;
      }
    }

    if (_selectedMachine == null && widget.machines.isNotEmpty) {
      _selectedMachine = widget.machines.first;
    }
  }

  @override
  void dispose() {
    _designController.dispose();
    _qtyController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _onWorkerChanged(int? workerId) {
    setState(() {
      _selectedWorkerId = workerId;
      if (workerId != null) {
        final worker = widget.workers.firstWhere((w) => w.id == workerId);
        if (worker.machineNumber != null && worker.machineNumber!.isNotEmpty) {
          _selectedMachine = worker.machineNumber;
        }
      }
    });
  }

  Future<void> _selectDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2025),
      lastDate: DateTime.now().add(const Duration(days: 30)),
    );
    if (picked != null) {
      setState(() => _selectedDate = picked);
    }
  }

  Future<void> _save() async {
    final lang = Provider.of<LanguageProvider>(context, listen: false);
    if (!_formKey.currentState!.validate()) return;
    if (_selectedWorkerId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(lang.tr(en: 'Please select worker', hi: 'कृपया कारीगर चुनें'))),
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      final dateStr = DateFormat('yyyy-MM-dd').format(_selectedDate);
      final qty = double.parse(_qtyController.text.trim());

      final entry = MachineKataiEntry(
        date: dateStr,
        machineNumber: _selectedMachine ?? 'Machine 1',
        workerId: _selectedWorkerId!,
        designCode: _designController.text.trim().isEmpty ? null : _designController.text.trim(),
        shift: _shift,
        quantity: qty,
        unit: _unit,
        ratePaise: 0,
        totalAmountPaise: 0,
        notes: _notesController.text.trim().isEmpty ? null : _notesController.text.trim(),
      );

      await widget.repository.insertKataiEntry(entry);

      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(lang.tr(en: 'Error saving entry: $e', hi: 'कटाई एंट्री सेव करने में त्रुटि: $e')), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = Provider.of<LanguageProvider>(context);
    final dateDisplay = DateFormat('dd MMM yyyy (EEEE)').format(_selectedDate);

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.amber.shade100,
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.precision_manufacturing_rounded, color: Colors.amber, size: 24),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              lang.tr(en: 'Record Machine Katai', hi: 'मशीन कटाई दर्ज करें'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 440,
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Date Picker
                InkWell(
                  onTap: _selectDate,
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.backgroundLight,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.borderLight),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.calendar_month_rounded, size: 18, color: AppColors.primaryNavy),
                        const SizedBox(width: 8),
                        Text(
                          dateDisplay,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                        const Spacer(),
                        Text(
                          lang.tr(en: 'Change', hi: 'बदलें'),
                          style: const TextStyle(color: AppColors.primaryNavy, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Machine Selector
                DropdownButtonFormField<String>(
                  initialValue: _selectedMachine,
                  decoration: InputDecoration(
                    labelText: '${lang.tr(en: 'Machine Number', hi: 'मशीन नंबर')} *',
                    prefixIcon: const Icon(Icons.settings_outlined),
                  ),
                  items: widget.machines.map((m) {
                    return DropdownMenuItem(value: m, child: Text(m));
                  }).toList(),
                  onChanged: (val) => setState(() => _selectedMachine = val),
                  validator: (v) => (v == null || v.isEmpty) ? lang.tr(en: 'Select machine', hi: 'मशीन चुनें') : null,
                ),
                const SizedBox(height: 12),

                // Worker Selector
                DropdownButtonFormField<int>(
                  initialValue: _selectedWorkerId,
                  decoration: InputDecoration(
                    labelText: '${lang.tr(en: 'Worker / Operator', hi: 'कारीगर / ऑपरेटर')} *',
                    prefixIcon: const Icon(Icons.person_outline_rounded),
                  ),
                  items: widget.workers.map((w) {
                    return DropdownMenuItem(
                      value: w.id,
                      child: Text('${w.name} ${w.machineNumber != null ? "(${w.machineNumber})" : ""}'),
                    );
                  }).toList(),
                  onChanged: _onWorkerChanged,
                  validator: (v) => v == null ? lang.tr(en: 'Select worker', hi: 'कारीगर चुनें') : null,
                ),
                const SizedBox(height: 12),

                // Shift & Unit Selection
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _shift,
                        decoration: InputDecoration(
                          labelText: lang.tr(en: 'Shift', hi: 'शिफ्ट'),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        ),
                        items: [
                          DropdownMenuItem(value: 'day', child: Text(lang.tr(en: 'Day Shift', hi: 'दिन'))),
                          DropdownMenuItem(value: 'night', child: Text(lang.tr(en: 'Night Shift', hi: 'रात'))),
                        ],
                        onChanged: (val) => setState(() => _shift = val ?? 'day'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _unit,
                        decoration: InputDecoration(
                          labelText: lang.tr(en: 'Unit', hi: 'इकाई'),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        ),
                        items: [
                          DropdownMenuItem(value: 'meter', child: Text(lang.tr(en: 'Meters', hi: 'मीटर'))),
                          DropdownMenuItem(value: 'than', child: Text(lang.tr(en: 'Thans', hi: 'थान'))),
                          DropdownMenuItem(value: 'piece', child: Text(lang.tr(en: 'Pieces', hi: 'पीस'))),
                        ],
                        onChanged: (val) => setState(() => _unit = val ?? 'meter'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Design / Lace Code
                TextFormField(
                  controller: _designController,
                  decoration: InputDecoration(
                    labelText: lang.tr(en: 'Design / Lace Code', hi: 'डिज़ाइन / लेस का नाम'),
                    hintText: 'e.g. DM-ZARI-101, 2-Inch Golden Border',
                    prefixIcon: const Icon(Icons.style_outlined),
                  ),
                ),
                const SizedBox(height: 12),

                // Production Quantity (Meters / Thaan)
                TextFormField(
                  controller: _qtyController,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: '${lang.tr(en: 'Production Output (Meters / Pieces)', hi: 'कटाई उत्पादन (मीटर / थान)')} *',
                    hintText: 'e.g. 450',
                    prefixIcon: const Icon(Icons.straighten_rounded),
                    suffixText: _unit,
                  ),
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) return lang.tr(en: 'Enter quantity', hi: 'मात्रा भरें');
                    if (double.tryParse(v.trim()) == null || double.parse(v.trim()) <= 0) {
                      return lang.tr(en: 'Enter valid number', hi: 'सही संख्या दें');
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),

                // Monthly Salary Basis Notice
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFBFDBFE)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.info_outline_rounded, size: 16, color: Color(0xFF2563EB)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          lang.tr(
                            en: 'Production tracking only. Karigar compensation is based on Monthly Salary.',
                            hi: 'मशीन उत्पादन रिकॉर्ड (कारीगर का वेतन मासिक आधार पर तय है)।',
                          ),
                          style: const TextStyle(fontSize: 11, color: Color(0xFF1E40AF), fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Notes
                TextFormField(
                  controller: _notesController,
                  decoration: InputDecoration(
                    labelText: lang.tr(en: 'Notes / Remarks', hi: 'रिमार्क / टिप्पणी'),
                    hintText: lang.tr(en: 'e.g. Work completed smoothly', hi: 'e.g. धागा टूटने से 1 घंटा लेट, पूरा माल ओके'),
                    prefixIcon: const Icon(Icons.note_alt_outlined),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
          child: Text(lang.tr(en: 'Cancel', hi: 'रद्द करें')),
        ),
        ElevatedButton(
          onPressed: _isSaving ? null : _save,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primaryNavy,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          ),
          child: _isSaving
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
              : Text(lang.tr(en: 'Save Katai', hi: 'कटाई सेव करें')),
        ),
      ],
    );
  }
}
