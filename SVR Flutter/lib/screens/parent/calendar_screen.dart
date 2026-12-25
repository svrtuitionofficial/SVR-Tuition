import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../components/calendar/calendar_agenda.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/calendar_events.dart';
import '../../lib/date_utils.dart';
import '../../lib/work_done.dart';
import '../../models/work_done_entry.dart';
import '../../models/profile.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'components/read_only_notice.dart';
import 'components/student_selector.dart';
import 'hooks/use_linked_students.dart';

/// Event plus the children it concerns (drives the local student filter; not rendered).
class _FamilyEvent {
  final CalendarEventItem event;
  final List<String> studentIds;
  const _FamilyEvent(this.event, this.studentIds);

  Map<String, dynamic> toJson() => {
        'id': event.id,
        'title': event.title,
        'description': event.description,
        'start': event.start,
        'end': event.end,
        'location': event.location,
        'category': event.category,
        'studentIds': studentIds,
      };
  factory _FamilyEvent.fromJson(Map<String, dynamic> j) => _FamilyEvent(
        CalendarEventItem(
          id: j['id'] as String,
          title: j['title'] as String,
          description: j['description'] as String?,
          start: j['start'] as String,
          end: j['end'] as String?,
          location: j['location'] as String?,
          category: j['category'] as String?,
        ),
        ((j['studentIds'] as List?) ?? const []).map((e) => e.toString()).toList(),
      );
}

typedef _Row = Map<String, dynamic>;

List<_Row> _rows(Object? v) => (v as List).map((e) => (e as Map).cast<String, dynamic>()).toList();

String? _str(Object? v) => v is String && v.isNotEmpty ? v : null;

Future<List<_FamilyEvent>> _loadEvents(List<Profile> students) async {
  final studentIds = students.map((s) => s.id).toList();
  if (studentIds.isEmpty) return [];
  final today = getTodayIST();
  final nameById = {for (final s in students) s.id: _str(s.fullName) ?? 'Student'};
  final enrollments = await supabase.from('enrollments').select('student_id, batch_id').inFilter('student_id', studentIds).eq('is_active', true);
  final batchIds = enrollments.map((e) => e['batch_id'] as String).toSet().toList();
  final none = Future<List<_Row>>.value(const []);
  final results = await Future.wait<List<_Row>>([
    batchIds.isNotEmpty ? supabase.from('batches').select('id, name, subject, schedule').inFilter('id', batchIds).eq('is_active', true) : none,
    batchIds.isNotEmpty ? supabase.from('exams').select('id, name, description, batch_id, category, exam_date, start_time, end_time').inFilter('batch_id', batchIds).gte('exam_date', today).order('exam_date', ascending: true) : none,
    batchIds.isNotEmpty ? supabase.from('homework').select('id, title, description, due_date, batch_id').inFilter('batch_id', batchIds).not('due_date', 'is', null).gte('due_date', today).order('due_date', ascending: true) : none,
    batchIds.isNotEmpty ? supabase.from('test_papers').select('id, title, description, test_date, batch_id, student_id').inFilter('batch_id', batchIds).gte('test_date', today).order('test_date', ascending: true) : none,
    supabase.from('test_papers').select('id, title, description, test_date, batch_id, student_id').inFilter('student_id', studentIds).gte('test_date', today).order('test_date', ascending: true),
    supabase.from('payments').select('id, student_id, description, due_date, amount, status').inFilter('student_id', studentIds).eq('status', 'pending').not('due_date', 'is', null).order('due_date', ascending: true),
  ]);
  final [batches, exams, homework, batchPapers, directPapers, payments] = results;

  final batchList = _rows(batches);
  final batchMap = {for (final b in batchList) b['id'] as String: b};
  final batchStudents = <String, List<String>>{};
  for (final e in enrollments) {
    batchStudents.putIfAbsent(e['batch_id'] as String, () => []).add(e['student_id'] as String);
  }
  String? audience(String batchId) {
    final ids = batchStudents[batchId] ?? const [];
    final names = ids.map((id) => nameById[id]).whereType<String>().toSet();
    return names.isNotEmpty ? 'Students: ${names.join(', ')}' : null;
  }

  String? join(List<String?> parts) {
    final s = parts.where((p) => p != null && p.isNotEmpty).join(' • ');
    return s.isEmpty ? null : s;
  }

  String? batchName(String? id) => id == null ? null : _str(batchMap[id]?['name']);
  final batchByName = {for (final b in batchList) b['name'] as String: b['id'] as String};

  final schedule = buildBatchScheduleEvents(
    [for (final b in batchList) BatchScheduleLike(id: b['id'] as String, name: (b['name'] as String?) ?? '', subject: b['subject'] as String?, schedule: b['schedule'])],
    daysAhead: 45,
    category: 'Class',
  );
  final events = <_FamilyEvent>[
    for (final ev in schedule)
      () {
        final batchId = batchByName[ev.title.endsWith(' Class') ? ev.title.substring(0, ev.title.length - 6) : ev.title];
        return _FamilyEvent(
          CalendarEventItem(id: ev.id, title: ev.title, description: join([ev.description, batchId != null ? audience(batchId) : null]), start: ev.start, end: ev.end, location: ev.location, category: ev.category),
          batchId != null ? batchStudents[batchId] ?? const [] : const [],
        );
      }(),
  ];
  final maxDate = DateTime.now().add(const Duration(days: 45)).toIso8601String().substring(0, 10);
  final timings = await supabase.from('tuition_timings').select().gte('date', today).lte('date', maxDate);
  for (final t in timings) {
    final bid = t['batch_id'] as String?;
    if (bid != null && !batchIds.contains(bid)) continue;
    for (final event in buildDailyTuitionTimingEvents([{...t, 'batch_name': batchName(bid)}])) {
      events.add(_FamilyEvent(event, bid == null ? studentIds : batchStudents[bid] ?? []));
    }
  }
  try {
    final byId = <String, (SharedWorkDoneEntry, Set<String>)>{};
    for (final sid in studentIds) {
      final raw = await supabase.rpc('get_shared_work_done', params: {'p_month_start': today, 'p_month_end': maxDate, 'p_student_id': sid});
      for (final m in (raw as List? ?? const []).whereType<Map>()) {
        final item = SharedWorkDoneEntry.fromJson(Map<String, dynamic>.from(m));
        final cur = byId[item.id];
        if (cur != null) {
          cur.$2.add(sid);
        } else {
          byId[item.id] = (item, {sid});
        }
      }
    }
    for (final (item, sids) in byId.values) {
      for (final ev in buildSharedWorkDoneEvents([item])) {
        events.add(_FamilyEvent(ev, sids.toList()));
      }
    }
  } catch (_) {
    // Graceful fallback before the work-done migration is deployed.
  }
  for (final e in exams) {
    final batchId = e['batch_id'] as String;
    final examDate = e['exam_date'] as String;
    final start = combineDateAndTime(examDate, _str(e['start_time']) ?? '09:00');
    final endTime = _str(e['end_time']);
    events.add(_FamilyEvent(
      CalendarEventItem(
        id: 'exam-${e['id']}',
        title: e['name'] as String,
        description: join([batchName(batchId), audience(batchId), e['description'] as String?]),
        start: start,
        end: endTime != null ? combineDateAndTime(examDate, endTime) : addMinutes(start, 90),
        category: e['category'] == 'school' ? 'School Exam' : 'Exam',
      ),
      batchStudents[batchId] ?? const [],
    ));
  }
  for (final h in homework) {
    final batchId = h['batch_id'] as String;
    final start = addMinutes(h['due_date'] as String, 0); // new Date(due_date).toISOString()
    events.add(_FamilyEvent(
      CalendarEventItem(
        id: 'homework-${h['id']}',
        title: 'Homework Due: ${h['title']}',
        description: join([batchName(batchId), audience(batchId), h['description'] as String?]),
        start: start,
        end: addMinutes(start, 60),
        category: 'Homework',
      ),
      batchStudents[batchId] ?? const [],
    ));
  }
  final papers = <String, _Row>{};
  for (final p in [...batchPapers, ...directPapers]) {
    papers[p['id'] as String] = p;
  }
  for (final p in papers.values) {
    final batchId = p['batch_id'] as String?;
    final studentId = p['student_id'] as String?;
    final start = combineDateAndTime(p['test_date'] as String, '08:00');
    final direct = studentId != null ? nameById[studentId] : null;
    events.add(_FamilyEvent(
      CalendarEventItem(
        id: 'paper-${p['id']}',
        title: 'Test Paper: ${p['title']}',
        description: join([batchName(batchId), direct != null ? 'Student: $direct' : null, batchId != null ? audience(batchId) : null, p['description'] as String?]),
        start: start,
        end: addMinutes(start, 60),
        category: 'Test Paper',
      ),
      [...(batchId != null ? batchStudents[batchId] ?? const [] : const <String>[]), ?studentId],
    ));
  }
  for (final p in payments) {
    final studentId = p['student_id'] as String;
    final start = combineDateAndTime(p['due_date'] as String, '10:00');
    final amount = (p['amount'] as num?) ?? 0;
    events.add(_FamilyEvent(
      CalendarEventItem(
        id: 'payment-${p['id']}',
        title: 'Fee Due: ${nameById[studentId] ?? 'Student'}',
        description: [_str(p['description']) ?? 'Monthly tuition fee', 'Amount: INR ${formatIndianNumber(amount / 100)}'].join(' • '),
        start: start,
        end: addMinutes(start, 30),
        category: 'Fee Due',
      ),
      [studentId],
    ));
  }
  int ms(String s) => DateTime.tryParse(s)?.millisecondsSinceEpoch ?? 0;
  mergeSort(events, compare: (a, b) => ms(a.event.start).compareTo(ms(b.event.start))); // stable, like Array.prototype.sort
  return events;
}

class ParentCalendarScreen extends HookConsumerWidget {
  const ParentCalendarScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ls = useLinkedStudents(ref);
    final idsKey = ls.students.map((s) => s.id).join(',');
    final q = useAsyncData<List<_FamilyEvent>>(
      () => _loadEvents(ls.students),
      cacheKey: 'parent-calendar:${ls.uid}',
      keys: [idsKey],
      enabled: ls.students.isNotEmpty,
      encode: (v) => v.map((e) => e.toJson()).toList(),
      decode: (j) => (j as List).map((e) => _FamilyEvent.fromJson((e as Map).cast<String, dynamic>())).toList(),
    );
    // The child filter is the selection shared (and persisted) with the other four parent tabs; "All"
    // is a local widening of it, so switching children here follows the parent everywhere else.
    final showAll = useState(false);
    final filter = showAll.value ? 'all' : (ls.selectedId ?? 'all');
    final events = useMemoized(
      () => [
        for (final e in q.data ?? const <_FamilyEvent>[])
          if (filter == 'all' || e.studentIds.contains(filter)) e.event,
      ],
      [q.data, filter],
    );
    final loading = (ls.loading && ls.students.isEmpty) || (q.loading && q.data == null);
    Future<void> refresh() async {
      await Future.wait([ls.refresh(), q.refresh()]);
    }

    return AppScreen(
      refreshing: ls.refreshing || q.refreshing,
      onRefresh: refresh,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          StudentSelector(
            students: ls.students,
            value: filter,
            onChange: (v) {
              showAll.value = v == 'all';
              if (v != 'all') ls.select(v);
            },
            allLabel: 'All',
          ),
          if (ls.loading && ls.students.isEmpty)
            const LoadingState()
          else if (ls.error != null && ls.students.isEmpty)
            ErrorState(error: ls.error, onRetry: ls.refetch)
          else if (ls.students.isEmpty)
            const NoStudentsLinked()
          else
            CalendarAgenda(
              title: 'Family Calendar',
              subtitle: "Track your child's classes, exams, homework, and pending fee due dates",
              events: events,
              fileName: 'parent-calendar',
              loading: loading,
              error: ls.error ?? q.error,
              onRetry: () {
                ls.refetch();
                q.refetch();
              },
            ),
        ],
      ),
    );
  }
}
