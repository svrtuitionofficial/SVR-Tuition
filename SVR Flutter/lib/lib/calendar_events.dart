import 'package:collection/collection.dart';

import 'date_utils.dart';
import 'share.dart';

class CalendarEventItem {
  final String id;
  final String title;
  final String? description;
  final String start;
  final String? end;
  final String? location;
  final String? category;

  const CalendarEventItem({required this.id, required this.title, this.description, required this.start, this.end, this.location, this.category});
}

typedef _TimeParts = ({int hour, int minute});

/// Minimal shape of a batch row needed for schedule events (`schedule` is the raw JSON column).
class BatchScheduleLike {
  final String id;
  final String name;
  final String? subject;
  final Object? schedule;
  const BatchScheduleLike({required this.id, required this.name, this.subject, this.schedule});
}

/// Minimal shape of a `tuition_timings` row (raw JSON map keys, snake_case).
typedef TuitionTimingLike = Map<String, dynamic>;

const _weekdayIndex = <String, int>{'sunday': 0, 'monday': 1, 'tuesday': 2, 'wednesday': 3, 'thursday': 4, 'friday': 5, 'saturday': 6};

int _clamp(int value, int min, int max) => value < min ? min : (value > max ? max : value);

final _timeRe = RegExp(r'(\d{1,2}):(\d{2})');
final _dateOnlyRe = RegExp(r'^\d{4}-\d{2}-\d{2}$');

_TimeParts? _parseTime(String? text) {
  if (text == null || text.isEmpty) return null;
  final m = _timeRe.firstMatch(text);
  if (m == null) return null;
  return (hour: _clamp(int.parse(m[1]!), 0, 23), minute: _clamp(int.parse(m[2]!), 0, 59));
}

({_TimeParts start, _TimeParts? end})? _parseTimeRange(String? text) {
  if (text == null || text.isEmpty) return null;
  final matches = _timeRe.allMatches(text).toList();
  if (matches.isEmpty) return null;
  final start = (hour: _clamp(int.parse(matches[0][1]!), 0, 23), minute: _clamp(int.parse(matches[0][2]!), 0, 59));
  final end = matches.length > 1 ? (hour: _clamp(int.parse(matches[1][1]!), 0, 23), minute: _clamp(int.parse(matches[1][2]!), 0, 59)) : null;
  return (start: start, end: end);
}

/// JS `new Date(str)`: date-only strings are UTC midnight, everything else per ISO offset. Result in local time.
DateTime? _jsDate(String s) {
  final d = _dateOnlyRe.hasMatch(s) ? DateTime.tryParse('${s}T00:00:00.000Z') : DateTime.tryParse(s);
  return d?.toLocal();
}

/// JS `Date.toISOString()` (always UTC with exactly 3 fraction digits).
String _iso(DateTime d) => DateTime.fromMillisecondsSinceEpoch(d.millisecondsSinceEpoch, isUtc: true).toIso8601String();

String addMinutes(String dateIso, int minutes) {
  final date = _jsDate(dateIso);
  if (date == null) return dateIso;
  return _iso(date.add(Duration(minutes: minutes)));
}

String combineDateAndTime(String dateInput, [String? timeInput, String fallbackTime = '09:00']) {
  final date = _jsDate(dateInput);
  if (date == null) return _iso(DateTime.now());
  final time = _parseTime(timeInput) ?? _parseTime(fallbackTime) ?? (hour: 9, minute: 0);
  return _iso(DateTime(date.year, date.month, date.day, time.hour, time.minute));
}

int _byStart(CalendarEventItem a, CalendarEventItem b) =>
    (_jsDate(a.start)?.millisecondsSinceEpoch ?? 0).compareTo(_jsDate(b.start)?.millisecondsSinceEpoch ?? 0);

List<CalendarEventItem> buildBatchScheduleEvents(List<BatchScheduleLike> batches, {int daysAhead = 30, int defaultDurationMinutes = 90, String category = 'Class'}) {
  final now = DateTime.now();
  final startDate = DateTime(now.year, now.month, now.day);
  final events = <CalendarEventItem>[];

  for (final batch in batches) {
    final schedule = batch.schedule;
    if (schedule is! Map) continue;

    final daysValue = schedule['days'] is List ? schedule['days'] as List : const [];
    final dayIndexes = daysValue.map((day) => _weekdayIndex[day.toString().toLowerCase()]).whereType<int>().toList();
    if (dayIndexes.isEmpty) continue;

    final parsedRange = _parseTimeRange(schedule['time'] is String ? schedule['time'] as String : null);
    final startTime = parsedRange?.start ?? (hour: 9, minute: 0);

    for (var offset = 0; offset < daysAhead; offset += 1) {
      final dayDate = DateTime(startDate.year, startDate.month, startDate.day + offset);
      if (!dayIndexes.contains(dayDate.weekday % 7)) continue; // JS getDay(): Sunday = 0

      final eventStartDate = DateTime(dayDate.year, dayDate.month, dayDate.day, startTime.hour, startTime.minute);
      final end = parsedRange?.end;
      final eventEndDate = end != null
          ? DateTime(dayDate.year, dayDate.month, dayDate.day, end.hour, end.minute)
          : eventStartDate.add(Duration(minutes: defaultDurationMinutes));

      final dateKey = formatDateIST(dayDate);
      events.add(CalendarEventItem(
        id: 'batch-${batch.id}-$dateKey',
        title: '${batch.name} Class',
        description: (batch.subject ?? '').isEmpty ? null : batch.subject,
        start: _iso(eventStartDate),
        end: _iso(eventEndDate),
        category: category,
      ));
    }
  }

  mergeSort(events, compare: _byStart); // stable, like Array.prototype.sort
  return events;
}

List<CalendarEventItem> buildDailyTuitionTimingEvents(List<TuitionTimingLike> timings) {
  final events = <CalendarEventItem>[];
  String? str(Object? v) => v is String && v.isNotEmpty ? v : null;

  for (final t in timings) {
    final id = str(t['id']) ?? t['date'] as String;
    final date = t['date'] as String;
    final batchName = str(t['batch_name']);

    if (t['is_holiday'] == true) {
      final start = combineDateAndTime(date, '08:00');
      events.add(CalendarEventItem(
        id: 'holiday-$id',
        title: '🏖️ Holiday: ${str(t['holiday_reason']) ?? 'Tuition Closed'}',
        description: batchName != null ? 'Batch: $batchName' : 'Center-Wide Holiday',
        start: start,
        end: addMinutes(start, 60),
        category: 'Holiday',
      ));
      continue;
    }

    final morningStart = str(t['morning_start_time']);
    if (t['morning_active'] == true && morningStart != null) {
      final start = combineDateAndTime(date, morningStart);
      final morningEnd = str(t['morning_end_time']);
      final end = morningEnd != null ? combineDateAndTime(date, morningEnd) : addMinutes(start, 120);
      final mDesc = [str(t['morning_subject']), str(t['morning_notes'])].whereType<String>().join(' · ');
      events.add(CalendarEventItem(
        id: 'timing-morning-$id',
        title: '☀️ Morning Tuition: ${batchName ?? 'All Batches'}',
        description: mDesc.isEmpty ? null : mDesc,
        start: start,
        end: end,
        category: 'Morning Tuition',
      ));
    }

    final eveningStart = str(t['evening_start_time']);
    if (t['evening_active'] == true && eveningStart != null) {
      final start = combineDateAndTime(date, eveningStart);
      final eveningEnd = str(t['evening_end_time']);
      final end = eveningEnd != null ? combineDateAndTime(date, eveningEnd) : addMinutes(start, 180);
      final eDesc = [str(t['evening_subject']), str(t['evening_notes'])].whereType<String>().join(' · ');
      events.add(CalendarEventItem(
        id: 'timing-evening-$id',
        title: '🌙 Evening Tuition: ${batchName ?? 'All Batches'}',
        description: eDesc.isEmpty ? null : eDesc,
        start: start,
        end: end,
        category: 'Evening Tuition',
      ));
    }
  }

  mergeSort(events, compare: _byStart); // stable, like Array.prototype.sort
  return events;
}

// RFC 5545 DATE-TIME has no fractional seconds: drop them entirely (RN only strips ".000", leaving DTSTAMP invalid when ms != 0).
String _toUtcIcsDate(String dateIso) => _iso(_jsDate(dateIso) ?? DateTime.now()).replaceAll(RegExp(r'[-:]'), '').replaceFirst(RegExp(r'\.\d+'), '');

String _normalizeEnd(String start, String? end) {
  if (end != null && end.isNotEmpty) return end;
  final startDate = _jsDate(start) ?? DateTime.now();
  return _iso(startDate.add(const Duration(hours: 1)));
}

String _escapeIcs(String value) => value.replaceAll(r'\', r'\\').replaceAll(';', r'\;').replaceAll(',', r'\,').replaceAll('\n', r'\n');

String buildIcs(List<CalendarEventItem> events) {
  final lines = ['BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//SVR Tuition//Calendar//EN', 'CALSCALE:GREGORIAN'];

  for (final event in events) {
    final uid = '${event.id}@svrtuition';
    final dtStart = _toUtcIcsDate(event.start);
    final dtEnd = _toUtcIcsDate(_normalizeEnd(event.start, event.end));

    lines.add('BEGIN:VEVENT');
    lines.add('UID:$uid');
    lines.add('DTSTAMP:${_toUtcIcsDate(_iso(DateTime.now()))}');
    lines.add('DTSTART:$dtStart');
    lines.add('DTEND:$dtEnd');
    lines.add('SUMMARY:${_escapeIcs(event.title)}');
    if (event.description != null && event.description!.isNotEmpty) lines.add('DESCRIPTION:${_escapeIcs(event.description!)}');
    if (event.location != null && event.location!.isNotEmpty) lines.add('LOCATION:${_escapeIcs(event.location!)}');
    lines.add('END:VEVENT');
  }

  lines.add('END:VCALENDAR');
  return '${lines.join('\r\n')}\r\n';
}

Future<void> downloadIcs(List<CalendarEventItem> events, String fileName) async {
  await shareTextFile(buildIcs(events), fileName.endsWith('.ics') ? fileName : '$fileName.ics', 'text/calendar');
}

String getGoogleCalendarLink(CalendarEventItem event) {
  final start = _toUtcIcsDate(event.start);
  final end = _toUtcIcsDate(_normalizeEnd(event.start, event.end));
  // URLSearchParams keeps `key=` for empty values; Uri(queryParameters:) would emit a bare `key`.
  final params = {
    'action': 'TEMPLATE',
    'text': event.title,
    'dates': '$start/$end',
    'details': event.description ?? '',
    'location': event.location ?? '',
  }.entries.map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}').join('&');
  return 'https://calendar.google.com/calendar/render?$params';
}
