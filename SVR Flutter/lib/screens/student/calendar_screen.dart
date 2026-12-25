import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../auth/auth_provider.dart';
import '../../components/calendar/calendar_agenda.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/calendar_events.dart';
import '../../lib/date_utils.dart';
import '../../lib/work_done.dart';
import '../../models/work_done_entry.dart';
import '../../lib/files.dart' show downloadAndShare;
import '../../shell/role_shell.dart';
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

Future<List<CalendarEventItem>> _loadEvents(String uid, DateTime month) async {
  final monthStart = month.toIso8601String().substring(0, 10);
  final nextMonth = DateTime(month.year, month.month + 1).toIso8601String().substring(0, 10);
  final enr = await studentEnrollmentRows(uid);
  final batchIds = enr.map((e) => e['batch_id'].toString()).toList();
  Future<List<Map<String, dynamic>>> none() async => const [];
  final results = await Future.wait([
    batchIds.isNotEmpty ? supabase.from('batches').select('id, name, subject, schedule').inFilter('id', batchIds).eq('is_active', true) : none(),
    batchIds.isNotEmpty ? supabase.from('exams').select('id, name, description, batch_id, category, exam_date, start_time, end_time').inFilter('batch_id', batchIds).gte('exam_date', monthStart).lt('exam_date', nextMonth).order('exam_date', ascending: true) : none(),
    supabase.from('homework').select('id, title, description, due_date, batch_id').not('due_date', 'is', null).gte('due_date', monthStart).lt('due_date', nextMonth).order('due_date', ascending: true),
    batchIds.isNotEmpty ? supabase.from('test_papers').select('id, title, description, test_date, batch_id').inFilter('batch_id', batchIds).gte('test_date', monthStart).lt('test_date', nextMonth).order('test_date', ascending: true) : none(),
    supabase.from('test_papers').select('id, title, description, test_date, batch_id').eq('student_id', uid).gte('test_date', monthStart).lt('test_date', nextMonth).order('test_date', ascending: true),
    supabase.rpc('student_quizzes')
        .gte('created_at', '${monthStart}T00:00:00+05:30').lt('created_at', '${nextMonth}T00:00:00+05:30')
        .select('id, title, batch_name, created_at'),
  ]);
  final [batches, exams, homework, batchPapers, ownPapers, quizzes] = results;
  final batchList = batches.map((b) => BatchScheduleLike(id: b['id'].toString(), name: (b['name'] ?? '').toString(), subject: b['subject'] as String?, schedule: b['schedule'])).toList();
  final bn = {for (final b in batchList) b.id: b.name};
  final events = buildBatchScheduleEvents(batchList, daysAhead: 45, category: 'Class').where((event) => event.start.startsWith(monthStart.substring(0, 7))).toList();
  final timings = await supabase.from('tuition_timings').select().gte('date', monthStart).lt('date', nextMonth);
  events.addAll(buildDailyTuitionTimingEvents(timings.where((t) => t['batch_id'] == null || batchIds.contains(t['batch_id'])).map((t) => {...t, 'batch_name': bn[t['batch_id']]}).toList()));
  try {
    final monthEnd = DateTime(month.year, month.month + 1, 0).toIso8601String().substring(0, 10);
    final raw = await supabase.rpc('get_shared_work_done', params: {'p_month_start': monthStart, 'p_month_end': monthEnd, 'p_student_id': null});
    final shared = (raw as List? ?? const []).whereType<Map>().map((m) => SharedWorkDoneEntry.fromJson(Map<String, dynamic>.from(m))).toList();
    events.addAll(buildSharedWorkDoneEvents(shared));
  } catch (_) {
    // Graceful fallback before the work-done migration is deployed.
  }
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
  final seen = <String>{};
  for (final p in [...batchPapers, ...ownPapers]) {
    final id = p['id'].toString();
    if (seen.contains(id)) continue;
    seen.add(id);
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
  for (final quiz in quizzes) {
    events.add(CalendarEventItem(
      id: 'quiz-${quiz['id']}',
      title: (quiz['title'] ?? '').toString(),
      description: _join([quiz['batch_name'] as String?, 'Quiz creation date']),
      start: quiz['created_at'].toString(),
      category: 'Quiz',
    ));
  }
  events.sort((a, b) => _ms(a.start).compareTo(_ms(b.start)));
  return events;
}

class StudentCalendarScreen extends HookConsumerWidget {
  const StudentCalendarScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(profileProvider.select((p) => p!.id));
    final today = DateTime.parse(getTodayIST());
    final month = useState(DateTime(today.year, today.month));
    final selected = month.value;
    final res = useAsyncData<List<CalendarEventItem>>(
      () => _loadEvents(uid, selected),
      cacheKey: 'student-calendar:$uid:${selected.year}-${selected.month}',
      keys: [uid, selected],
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
          children: [
            Row(
              children: [
                IconButton(tooltip: 'Previous month', onPressed: () => month.value = DateTime(selected.year, selected.month - 1), icon: const Icon(Icons.chevron_left)),
                Expanded(child: Text(MaterialLocalizations.of(context).formatMonthYear(selected), textAlign: TextAlign.center)),
                IconButton(tooltip: 'Next month', onPressed: () => month.value = DateTime(selected.year, selected.month + 1), icon: const Icon(Icons.chevron_right)),
              ],
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.download),
              label: const Text('Download offline study pack'),
              onPressed: () async {
                final toast = ref.read(toastProvider);
                try {
                  await downloadAndShare('/api/student/study-pack', 'svr-study-pack-${getTodayIST()}.txt', resolveRedirect: false);
                } catch (_) {
                  if (context.mounted) toast.error('Could not download the study pack. Check your connection and try again.');
                }
              },
            ),
            CalendarAgenda(
              title: 'Academic Calendar',
              subtitle: 'Track classes, exams, homework deadlines, test papers, and quizzes',
              events: res.data ?? const [],
              fileName: 'student-calendar',
              loading: res.loading,
              error: res.error,
              onRetry: res.refetch,
            ),
          ],
        ),
      ),
    );
  }
}
