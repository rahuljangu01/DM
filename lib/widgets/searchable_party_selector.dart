import 'package:flutter/material.dart';
import '../core/constants/app_colors.dart';
import '../core/utils/currency_formatter.dart';
import '../models/party.dart';

/// Reusable searchable customer/party selector opening a live-filter bottom sheet.
class SearchablePartySelector extends StatelessWidget {
  final Party? selectedParty;
  final List<Party> parties;
  final String labelText;
  final String searchHintText;
  final String emptyText;
  final String? Function(Party?)? validator;
  final ValueChanged<Party> onSelected;
  final bool showBalance;

  const SearchablePartySelector({
    super.key,
    required this.selectedParty,
    required this.parties,
    required this.labelText,
    required this.onSelected,
    this.searchHintText = 'ग्राहक का नाम या नंबर खोजें...',
    this.emptyText = 'कोई पार्टी नहीं मिली',
    this.validator,
    this.showBalance = false,
  });

  Future<void> _openPickerSheet(BuildContext context, FormFieldState<Party> field) async {
    final searchCtrl = TextEditingController();
    final picked = await showModalBottomSheet<Party>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final q = searchCtrl.text.trim().toLowerCase();
            final filtered = q.isEmpty
                ? parties
                : parties.where((p) {
                    final nameMatch = p.name.toLowerCase().contains(q);
                    final phoneMatch = (p.phone ?? '').toLowerCase().contains(q);
                    return nameMatch || phoneMatch;
                  }).toList();

            final maxHeight = MediaQuery.of(ctx).size.height * 0.72;
            return Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 12,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 14,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxHeight),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: const Color(0xFFCBD5E1),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      labelText.replaceAll('*', '').trim(),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppColors.primaryNavy,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: searchCtrl,
                      autofocus: true,
                      decoration: InputDecoration(
                        hintText: searchHintText,
                        prefixIcon: const Icon(Icons.search_rounded, color: AppColors.primaryNavy),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                        suffixIcon: searchCtrl.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear_rounded, size: 18),
                                onPressed: () => setSheetState(() => searchCtrl.clear()),
                              )
                            : null,
                      ),
                      onChanged: (_) => setSheetState(() {}),
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 24),
                                child: Text(
                                  emptyText,
                                  style: const TextStyle(color: Color(0xFF64748B), fontSize: 13.5),
                                ),
                              ),
                            )
                          : ListView.separated(
                              shrinkWrap: true,
                              itemCount: filtered.length,
                              separatorBuilder: (_, _) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                              itemBuilder: (_, idx) {
                                final party = filtered[idx];
                                final isSelected = selectedParty?.id == party.id;
                                return ListTile(
                                  dense: true,
                                  selected: isSelected,
                                  selectedTileColor: AppColors.primaryGold.withValues(alpha: 0.12),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  leading: CircleAvatar(
                                    radius: 17,
                                    backgroundColor: isSelected
                                        ? AppColors.primaryNavy
                                        : AppColors.primaryNavy.withValues(alpha: 0.08),
                                    child: Text(
                                      party.name.isNotEmpty ? party.name[0].toUpperCase() : 'P',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 13,
                                        color: isSelected ? AppColors.primaryGold : AppColors.primaryNavy,
                                      ),
                                    ),
                                  ),
                                  title: Text(
                                    party.name,
                                    style: TextStyle(
                                      fontWeight: isSelected ? FontWeight.w800 : FontWeight.w700,
                                      fontSize: 14,
                                      color: const Color(0xFF0F172A),
                                    ),
                                  ),
                                  subtitle: (party.phone != null && party.phone!.trim().isNotEmpty) || showBalance
                                      ? Text(
                                          [
                                            if (party.phone != null && party.phone!.trim().isNotEmpty) party.phone!.trim(),
                                            if (showBalance) CurrencyFormatter.format(party.currentBalanceRupees),
                                          ].join(' • '),
                                          style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                                        )
                                      : null,
                                  trailing: isSelected
                                      ? const Icon(Icons.check_circle_rounded, color: AppColors.primaryNavy, size: 20)
                                      : null,
                                  onTap: () => Navigator.of(ctx).pop(party),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    searchCtrl.dispose();
    if (picked != null) {
      field.didChange(picked);
      onSelected(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FormField<Party>(
      key: ValueKey(selectedParty?.id),
      initialValue: selectedParty,
      validator: validator,
      builder: (field) {
        final display = selectedParty == null
            ? ''
            : (showBalance
                ? '${selectedParty!.name} (${CurrencyFormatter.format(selectedParty!.currentBalanceRupees)})'
                : selectedParty!.name);
        return InkWell(
          onTap: () => _openPickerSheet(context, field),
          borderRadius: BorderRadius.circular(10),
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: labelText,
              errorText: field.errorText,
              prefixIcon: const Icon(Icons.person_search_rounded, color: AppColors.primaryNavy),
              suffixIcon: const Icon(Icons.search_rounded, size: 20, color: Color(0xFF64748B)),
            ),
            child: Text(
              display.isNotEmpty ? display : labelText,
              style: TextStyle(
                fontSize: 14,
                fontWeight: display.isNotEmpty ? FontWeight.w700 : FontWeight.w400,
                color: display.isNotEmpty ? const Color(0xFF0F172A) : const Color(0xFF94A3B8),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
      },
    );
  }
}
