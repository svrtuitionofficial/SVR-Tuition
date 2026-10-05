import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/supabase.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../admin/components/paged_select.dart';

/// One active student for bulk actions (ID cards, certificates, consent).
class StudentPick {
  final String id, name;
  final String? email, phone, avatarUrl;
  final List<String> batchIds, batchNames;
  const StudentPick({required this.id, required this.name, this.email, this.phone, this.avatarUrl, this.batchIds = const [], this.batchNames = const []});
  String? get batchLabel => batchNames.isEmpty ? null : batchNames.join(', ');
}

String? _s(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;

/// Active students + their active batches (paged past the 1000-row cap), sorted by name.
Future<({List<StudentPick> students, List<({String id, String name})> batches})> loadStudentPicks() async {
  final res = await Future.wait([
    selectAll((f, t) => supabase.from('profiles').select('id, full_name, email, phone, father_phone, mother_phone, avatar_url').eq('role', 'student').eq('is_active', true).order('full_name').range(f, t)),
    selectAll((f, t) => supabase.from('enrollments').select('student_id, batch:batch_id(id, name, is_active)').eq('is_active', true).order('id').range(f, t)),
  ]);
  final byStudent = <String, List<({String id, String name})>>{};
  final batches = <String, String>{};
  for (final e in res[1]) {
    final b = e['batch'];
    if (b is! Map || b['is_active'] == false) continue;
    final entry = (id: '${b['id']}', name: '${b['name']}');
    batches[entry.id] = entry.name;
    (byStudent['${e['student_id']}'] ??= []).add(entry);
  }
  final students = [
    for (final p in res[0])
      StudentPick(
        id: '${p['id']}',
        name: _s(p['full_name']) ?? (_s(p['email'])?.split('@').first ?? 'Student'),
        email: _s(p['email']),
        phone: _s(p['father_phone']) ?? _s(p['mother_phone']) ?? _s(p['phone']),
        avatarUrl: _s(p['avatar_url']),
        batchIds: [for (final b in byStudent['${p['id']}'] ?? const <({String id, String name})>[]) b.id],
        batchNames: [for (final b in byStudent['${p['id']}'] ?? const <({String id, String name})>[]) b.name],
      ),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  final batchList = [for (final e in batches.entries) (id: e.key, name: e.value)]..sort((a, b) => a.name.compareTo(b.name));
  return (students: students, batches: batchList);
}

/// Search by name / email / batch name, optionally one batch only ('' = all).
List<StudentPick> filterPicks(List<StudentPick> all, String query, String batchId) {
  final q = query.trim().toLowerCase();
  return [
    for (final s in all)
      if ((batchId.isEmpty || s.batchIds.contains(batchId)) &&
          (q.isEmpty || s.name.toLowerCase().contains(q) || (s.email ?? '').toLowerCase().contains(q) || s.batchNames.any((b) => b.toLowerCase().contains(q))))
        s,
  ];
}

/// Search + batch filter + "select all" header for a student list (render as the first sliver).
class StudentFilterBar extends ConsumerWidget {
  final TextEditingController search;
  final String batchId;
  final List<({String id, String name})> batches;
  final ValueChanged<String> onBatch;
  final int visible, selected;
  final bool allVisibleSelected;
  final VoidCallback onToggleAll;
  const StudentFilterBar({
    super.key,
    required this.search,
    required this.batchId,
    required this.batches,
    required this.onBatch,
    required this.visible,
    required this.selected,
    required this.allVisibleSelected,
    required this.onToggleAll,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        AppInput(controller: search, placeholder: 'Search students or batches', left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground)),
        AppSelect<String>(
          value: batchId,
          searchable: batches.length > 8,
          options: [const SelectOption(value: '', label: 'All batches'), for (final b in batches) SelectOption(value: b.id, label: b.name)],
          onChanged: onBatch,
        ),
        Row(
          children: [
            Expanded(
              child: Tap(
                onTap: visible == 0 ? null : onToggleAll,
                semanticsLabel: allVisibleSelected ? 'Clear selection' : 'Select all shown',
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
                  child: Row(
                    spacing: Spacing.sm,
                    children: [
                      Icon(allVisibleSelected && visible > 0 ? LucideIcons.squareCheck : LucideIcons.square, size: 20, color: c.primary),
                      Flexible(child: AppText(allVisibleSelected && visible > 0 ? 'Clear all' : 'Select all $visible', variant: TextVariant.label, color: c.primary, maxLines: 1)),
                    ],
                  ),
                ),
              ),
            ),
            AppText('$selected selected', variant: TextVariant.caption, tone: TextTone.muted),
          ],
        ),
      ],
    );
  }
}

class StudentPickRow extends ConsumerWidget {
  final StudentPick s;
  final bool selected;
  final VoidCallback onTap;
  final Widget? trailing;
  const StudentPickRow({super.key, required this.s, required this.selected, required this.onTap, this.trailing});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
        child: Row(
          spacing: Spacing.md,
          children: [
            Icon(selected ? LucideIcons.squareCheck : LucideIcons.square, size: 20, color: selected ? c.primary : c.mutedForeground),
            Avatar(name: s.name, email: s.email, url: s.avatarUrl, size: 36),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  AppText(s.name, variant: TextVariant.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                  AppText(s.batchLabel ?? 'No active batch', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}
