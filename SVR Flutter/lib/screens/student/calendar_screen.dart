import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../components/calendar/calendar_agenda.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/calendar_events.dart';
import '../../lib/date_utils.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../../lib/my_batches.dart';

String? _join(List<String?> parts) {
  final s = parts.where((p) => p != null && p.isNotEmpty).join(' • ');
  return s.isEmpty ? null : s;
}

Map<String, dynamic> _encodeEvent(CalendarEventItem e) => {'id': e.id, 'title': e.title, 'description': e.description, 'start': e.start, 'end': e.end, 'location': e.location, 'category': e.category};

CalendarEventItem _decodeEvent(Map<String, dynamic> j) => CalendarEventItem(
      id: (j['id'] ?? '').toString(),
      title: (j['title'] ?? '').toString(),
      description: j['description'] as String?,
      start: (j['start'] ?? '').toString(),
      end: j['end'] as String?,
      location: j['location'] as String?,
      category: j['category'] as String?,
    );

int _ms(String s) => DateTime.tryParse(s)?.millisecondsSinceEpoch ?? 0;

Future<List<CalendarEventItem>> _loadEvents(String uid) async {
  final today = getTodayIST();
  final enr = await studentEnrollmentRows(uid);
  final batchIds = enr.map((e) => e['batch_id'].toString()).toList();
  Future<List<Map<String, dynamic>>> none() async => const [];
  final results = await Future.wait([
    batchIds.isNotEmpty ? supabase.from('batches').select('id, name, subject, schedule').inFilter('id', batchIds).eq('is_active', true) : none(),
    batchIds.isNotEmpty ? supabase.from('exams').select('id, name, description, batch_id, category, exam_date, start_time, end_time').inFilter('batch_id', batchIds).gte('exam_date', today).order('exam_date', ascending: true) : none(),
    batchIds.isNotEmpty ? supabase.from('homework').select('id, title, description, due_date, batch_id').inFilter('batch_id', batchIds).not('due_date', 'is', null).gte('due_date', today).order('due_date', ascending: true) : none(),
    // Batch papers and personal papers in one request (it used to be two, merged and de-duplicated here).
    supabase
        .from('test_papers')
        .select('id, title, description, test_date, batch_id')
        .or('student_id.eq.$uid${batchIds.isEmpty ? '' : ',batch_id.in.(${batchIds.join(',')})'}')
        .gte('test_date', today)
        .order('test_date', ascending: true),
  ]);
  final [batches, exams, homework, papers] = results;
  final batchList = batches.map((b) => BatchScheduleLike(id: b['id'].toString(), name: (b['name'] ?? '').toString(), subject: b['subject'] as String?, schedule: b['schedule'])).toList();
  final bn = {for (final b in batchList) b.id: b.name};
  final events = buildBatchScheduleEvents(batchList, daysAhead: 45, category: 'Class');
  for (final e in exams) {
    final start = combineDateAndTime(e['exam_date'].toString(), (e['start_time'] as String?)?.isNotEmpty == true ? e['start_time'] as String : '09:00');
    final endTime = e['end_time'] as String?;
    events.add(CalendarEventItem(
      id: 'exam-${e['id']}',
      title: (e['name'] ?? '').toString(),
      description: _join([bn[e['batch_id']], e['description'] as String?]),
      start: start,
      end: endTime != null && endTime.isNotEmpty ? combineDateAndTime(e['exam_date'].toString(), endTime) : addMinutes(start, 90),
      category: e['category'] == 'school' ? 'School Exam' : 'Exam',
    ));
  }
  for (final h in homework) {
    final start = combineDateAndTime(h['due_date'].toString(), '09:00');
    events.add(CalendarEventItem(
      id: 'homework-${h['id']}',
      title: 'Homework Due: ${h['title']}',
      description: _join([bn[h['batch_id']], h['description'] as String?]),
      start: start,
      end: addMinutes(start, 60),
      category: 'Homework',
    ));
  }
  for (final p in papers) {
    final id = p['id'].toString();
    final start = combineDateAndTime(p['test_date'].toString(), '08:00');
    final batchId = p['batch_id'] as String?;
    events.add(CalendarEventItem(
      id: 'paper-$id',
      title: 'Test Paper: ${p['title']}',
      description: _join([batchId != null ? bn[batchId] : null, p['description'] as String?]),
      start: start,
      end: addMinutes(start, 60),
      category: 'Test Paper',
    ));
  }
  // Each start is parsed once, not twice per comparison.
  final at = {for (final e in events) e.id: _ms(e.start)};
  events.sort((a, b) => at[a.id]!.compareTo(at[b.id]!));
  return events;
}

class StudentCalendarScreen extends HookConsumerWidget {
  const StudentCalendarScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(profileProvider.select((p) => p!.id));
    final res = useAsyncData<List<CalendarEventItem>>(
      () => _loadEvents(uid),
      cacheKey: 'student-calendar:$uid',
      keys: [uid],
      encode: (v) => v.map(_encodeEvent).toList(),
      decode: (j) => (j as List).whereType<Map>().map((m) => _decodeEvent(Map<String, dynamic>.from(m))).toList(),
    );
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Calendar'),
      body: AppScreen(
        onRefresh: res.refresh,
        refreshing: res.refreshing,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            Reveal(
              child: CalendarAgenda(
                title: 'Academic Calendar',
                subtitle: 'Track classes, exams, homework deadlines, and test papers',
                events: res.data ?? const [],
                fileName: 'student-calendar',
                loading: res.loading,
                error: res.error,
                onRetry: res.refetch,
              ),
            ),
            // Guided next step under the agenda's own empty state.
            if (!res.loading && res.error == null && (res.data?.isEmpty ?? false)) const _CalendarEmptyNextSteps(),
          ],
        ),
      ),
    );
  }
}

class _CalendarEmptyNextSteps extends ConsumerWidget {
  const _CalendarEmptyNextSteps();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.sm,
        children: [
          const AppText('Nothing scheduled yet', variant: TextVariant.subheading, fontWeight: FontWeight.w700),
          const AppText(
            'Classes, exams and homework deadlines from your batches appear here once they are scheduled. Until then, practise with a quiz.',
            variant: TextVariant.caption,
            tone: TextTone.muted,
          ),
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            children: [
              AppButton(
                title: 'Practice quizzes',
                size: ButtonSize.sm,
                icon: const Icon(LucideIcons.listChecks, size: 14, color: Palette.white),
                onPressed: () => context.push('/student/quizzes'),
              ),
              AppButton(
                title: 'Exam timetable',
                size: ButtonSize.sm,
                variant: ButtonVariant.outline,
                icon: Icon(LucideIcons.calendarDays, size: 14, color: c.primary),
                onPressed: () => context.push('/student/exams'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
