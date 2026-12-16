import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../auth/auth_provider.dart';
import '../../components/calendar/calendar_agenda.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/calendar_events.dart';
import '../../lib/date_utils.dart' show getTodayIST;
import '../../shell/role_shell.dart';
import '../../ui/ui.dart';
import '../../lib/my_batches.dart';
import 'homework_screen.dart' show dueDay;

typedef _Row = Map<String, dynamic>;

final _dateOnly = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// JS `new Date(str).toISOString()`: date-only strings are UTC midnight.
String _toIso(String s) => (_dateOnly.hasMatch(s) ? DateTime.parse('${s}T00:00:00.000Z') : DateTime.parse(s)).toUtc().toIso8601String();

String _joinDesc(List<String?> parts) => parts.where((p) => p != null && p.isNotEmpty).join(' • ');

Map<String, dynamic> _encodeEvent(CalendarEventItem e) => {'id': e.id, 'title': e.title, 'description': e.description, 'start': e.start, 'end': e.end, 'location': e.location, 'category': e.category};

CalendarEventItem _decodeEvent(Map m) => CalendarEventItem(
      id: (m['id'] ?? '').toString(),
      title: (m['title'] ?? '').toString(),
      description: m['description'] as String?,
      start: (m['start'] ?? '').toString(),
      end: m['end'] as String?,
      location: m['location'] as String?,
      category: m['category'] as String?,
    );

/// Port of `src/screens/tutor/CalendarScreen.tsx`.
class TutorCalendarScreen extends HookConsumerWidget {
  const TutorCalendarScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(profileProvider.select((p) => p!.id));
    final q = useAsyncData<List<CalendarEventItem>>(
      () async {
        final today = getTodayIST();
        final links = await tutorBatchLinkRows(uid);
        final batchIds = links.map((r) => (r['batch_id'] ?? '').toString()).toList();
        if (batchIds.isEmpty) return <CalendarEventItem>[];
        final maxDate = DateTime.now().add(const Duration(days: 45)).toIso8601String().substring(0, 10);
        final results = await Future.wait<List<_Row>>([
          supabase.from('batches').select('id, name, subject, schedule').inFilter('id', batchIds).eq('is_active', true),
          supabase.from('exams').select('id, name, description, batch_id, category, exam_date, start_time, end_time').inFilter('batch_id', batchIds).gte('exam_date', today).order('exam_date', ascending: true),
          supabase.from('homework').select('id, title, description, due_date, batch_id').inFilter('batch_id', batchIds).not('due_date', 'is', null).gte('due_date', today).order('due_date', ascending: true),
          supabase.from('test_papers').select('id, title, description, test_date, batch_id').eq('uploaded_by', uid).gte('test_date', today).order('test_date', ascending: true),
          supabase.from('tuition_timings').select().gte('date', today).lte('date', maxDate),
        ]);
        final batches = results[0], exams = results[1], homework = results[2], testPapers = results[3], timings = results[4];
        final batchMap = {for (final b in batches) (b['id'] ?? '').toString(): b};
        final scheduleEvents = buildBatchScheduleEvents(
          [for (final b in batches) BatchScheduleLike(id: (b['id'] ?? '').toString(), name: (b['name'] ?? '').toString(), subject: b['subject'] as String?, schedule: b['schedule'])],
          daysAhead: 45,
          category: 'Class',
        );
        final examEvents = exams.map((exam) {
          final batch = batchMap[exam['batch_id']];
          final startTime = exam['start_time'] as String?;
          final endTime = exam['end_time'] as String?;
          final start = combineDateAndTime(exam['exam_date'] as String, startTime != null && startTime.isNotEmpty ? startTime : '09:00');
          final end = endTime != null && endTime.isNotEmpty ? combineDateAndTime(exam['exam_date'] as String, endTime) : addMinutes(start, 90);
          return CalendarEventItem(
            id: 'exam-${exam['id']}',
            title: (exam['name'] ?? '').toString(),
            description: _joinDesc([batch?['name'] as String?, exam['description'] as String?]),
            start: start,
            end: end,
            category: exam['category'] == 'school' ? 'School Exam' : 'Exam',
          );
        });
        // API-created homework stores `…T23:59:59.000Z`, which is 05:29 IST the NEXT morning: use the date part.
        final homeworkEvents = homework.where((h) => dueDay(h['due_date'] as String?) != null).map((h) {
          final dueStart = _toIso(dueDay(h['due_date'] as String?)!);
          final batch = batchMap[h['batch_id']];
          return CalendarEventItem(
            id: 'homework-${h['id']}',
            title: 'Homework Due: ${h['title']}',
            description: _joinDesc([batch?['name'] as String?, h['description'] as String?]),
            start: dueStart,
            end: addMinutes(dueStart, 60),
            category: 'Homework',
          );
        });
        final testPaperEvents = testPapers.map((paper) {
          final start = combineDateAndTime(paper['test_date'] as String, '08:00');
          final batch = paper['batch_id'] != null ? batchMap[paper['batch_id']] : null;
          return CalendarEventItem(
            id: 'paper-${paper['id']}',
            title: 'Test Paper: ${paper['title']}',
            description: _joinDesc([batch?['name'] as String?, paper['description'] as String?]),
            start: start,
            end: addMinutes(start, 60),
            category: 'Test Paper',
          );
        });
        final timingEvents = buildDailyTuitionTimingEvents(
          timings
              .where((t) => t['batch_id'] == null || batchIds.contains(t['batch_id']))
              .map((t) => {...t, 'batch_name': batchMap[t['batch_id']]?['name']})
              .toList(),
        );
        final all = [...scheduleEvents, ...timingEvents, ...examEvents, ...homeworkEvents, ...testPaperEvents];
        int ms(String s) => DateTime.tryParse(s)?.millisecondsSinceEpoch ?? 0;
        all.sort((a, b) => ms(a.start) - ms(b.start));
        return all;
      },
      cacheKey: 'tutor-calendar:$uid',
      keys: [uid],
      encode: (list) => list.map(_encodeEvent).toList(),
      decode: (j) => (j as List).whereType<Map>().map(_decodeEvent).toList(),
    );
    final data = q.data;
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Calendar'),
      body: AppScreen(
        onRefresh: q.refresh,
        child: CalendarAgenda(
          title: 'Teaching Calendar',
          subtitle: 'Track classes, exams, homework deadlines, and test paper schedules',
          events: data ?? const [],
          fileName: 'tutor-calendar',
          loading: q.loading && data == null,
          error: q.error,
          onRetry: q.refetch,
        ),
      ),
    );
  }
}
