import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/supabase.dart';
import '../../../hooks/use_async_data.dart';
import '../../../hooks/use_windowed.dart';
import '../../../lib/date_utils.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../components/paged_select.dart';
import 'student_contact_sheet.dart';

class Absentee {
  final String id, name;
  final List<String> batches;
  final Map<String, dynamic> profile;
  const Absentee({required this.id, required this.name, required this.batches, required this.profile});
}

/// Today's `absent` marks → one entry per student (a student absent in two batches is listed once), by name.
List<Absentee> groupAbsentees(List<Map<String, dynamic>> rows) {
  final byId = <String, Absentee>{};
  for (final r in rows) {
    final id = r['student_id'];
    if (id is! String) continue;
    final s = r['student'] is Map ? Map<String, dynamic>.from(r['student'] as Map) : <String, dynamic>{};
    final batch = r['batch'] is Map ? (r['batch'] as Map)['name'] : null;
    final name = s['full_name'] is String && (s['full_name'] as String).trim().isNotEmpty ? (s['full_name'] as String).trim() : (s['email'] as String? ?? 'Student');
    final a = byId[id] ??= Absentee(id: id, name: name, batches: [], profile: s);
    if (batch is String && batch.isNotEmpty && !a.batches.contains(batch)) a.batches.add(batch);
  }
  return byId.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

String absenceMessage(String name) => 'Dear Parent, $name was marked absent at SVR Tuition today (${formatDisplayDate(getTodayIST())}). Please let us know the reason. Thank you.';

Future<List<Absentee>> _load() async {
  final rows = await selectAll((f, t) => supabase
      .from('attendance')
      .select('student_id, batch:batches(name), student:profiles!attendance_student_id_fkey(full_name, $studentContactColumns)')
      .eq('date', getTodayIST())
      .eq('status', 'absent')
      .order('id')
      .range(f, t));
  return groupAbsentees(rows);
}

/// Today's absent students with one-tap Call / WhatsApp to the parent; a row opens every number + the student.
Future<void> showAbsenteesSheet(BuildContext context) => showAppSheet<void>(
      context,
      title: 'Absent today',
      subtitle: formatDisplayDate(getTodayIST()),
      builder: (_) => _AbsenteesBody(host: context),
    );

class _AbsenteesBody extends HookConsumerWidget {
  final BuildContext host;
  const _AbsenteesBody({required this.host});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final q = useAsyncData<List<Absentee>>(_load, refetchOnFocus: false);
    final list = q.data ?? const <Absentee>[];
    final w = useWindowed(list);

    if (q.loading && q.data == null) return const SkeletonList(count: 4, lines: 2);
    if (q.error != null && q.data == null) return ErrorState(error: q.error, onRetry: q.refetch);
    if (list.isEmpty) {
      return EmptyState(
        icon: Icon(LucideIcons.partyPopper, size: 26, color: c.mutedForeground),
        title: 'No absentees marked today',
        description: 'Students marked absent by tutors today show up here with their parents’ numbers.',
        actionLabel: 'Refresh',
        action: q.refetch,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        AppText('${list.length} student${list.length == 1 ? '' : 's'} · tap a name for every number', variant: TextVariant.caption, tone: TextTone.muted),
        for (final a in w.visible)
          () {
            final first = studentContacts(a.profile).firstOrNull;
            return ListRow(
              key: ValueKey(a.id),
              title: a.name,
              subtitle: [if (a.batches.isNotEmpty) a.batches.join(', '), first == null ? 'No phone on file' : first.label].join(' · '),
              chevron: false,
              onTap: () => showStudentContactSheet(host, studentId: a.id, name: a.name, subtitle: a.batches.join(', '), reasons: const ['Marked absent today'], reasonsTitle: 'Attendance', message: absenceMessage(a.name)),
              right: first == null ? null : ContactButtons(phone: first.phone, message: absenceMessage(a.name), who: 'parent of ${a.name}'),
            );
          }(),
        ShowMore(remaining: w.remaining, pageSize: w.pageSize, onTap: w.showMore),
      ],
    );
  }
}
