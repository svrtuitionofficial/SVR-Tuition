import '../models/timings.dart' show formatTimeRange;
import '../models/work_done_entry.dart';
import 'calendar_events.dart';

enum WorkDoneBulkMode { single, weekdays, monFri, saturdays, allMonth }

const List<String> commonWorkDoneSubjects = [
  'Mathematics',
  'Science',
  'Physics',
  'Chemistry',
  'Biology',
  'English',
  'Social Science',
  'Tamil',
  'Hindi',
  'Computer Science',
];

class WorkDonePrivacyFlags {
  final bool showToStudent;
  final bool showSubject;
  final bool showTiming;
  final bool showTopic;
  final bool showPortions;
  final bool showPages;
  final bool showTutor;
  final bool showNotes;

  const WorkDonePrivacyFlags({
    this.showToStudent = false,
    this.showSubject = true,
    this.showTiming = true,
    this.showTopic = true,
    this.showPortions = true,
    this.showPages = true,
    this.showTutor = true,
    this.showNotes = false,
  });

  factory WorkDonePrivacyFlags.fromEntry(WorkDoneEntry e) => WorkDonePrivacyFlags(
        showToStudent: e.showToStudent,
        showSubject: e.showSubject,
        showTiming: e.showTiming,
        showTopic: e.showTopic,
        showPortions: e.showPortions,
        showPages: e.showPages,
        showTutor: e.showTutor,
        showNotes: e.showNotes,
      );

  WorkDonePrivacyFlags copyWith({
    bool? showToStudent,
    bool? showSubject,
    bool? showTiming,
    bool? showTopic,
    bool? showPortions,
    bool? showPages,
    bool? showTutor,
    bool? showNotes,
  }) =>
      WorkDonePrivacyFlags(
        showToStudent: showToStudent ?? this.showToStudent,
        showSubject: showSubject ?? this.showSubject,
        showTiming: showTiming ?? this.showTiming,
        showTopic: showTopic ?? this.showTopic,
        showPortions: showPortions ?? this.showPortions,
        showPages: showPages ?? this.showPages,
        showTutor: showTutor ?? this.showTutor,
        showNotes: showNotes ?? this.showNotes,
      );
}

const WorkDonePrivacyFlags defaultWorkDonePrivacy = WorkDonePrivacyFlags();
const int totalWorkDonePrivacyFields = 7;

int countVisibleFields(WorkDonePrivacyFlags flags) {
  var c = 0;
  if (flags.showSubject) c++;
  if (flags.showTiming) c++;
  if (flags.showTopic) c++;
  if (flags.showPortions) c++;
  if (flags.showPages) c++;
  if (flags.showTutor) c++;
  if (flags.showNotes) c++;
  return c;
}

bool hasAnyVisibleField(WorkDonePrivacyFlags flags) => countVisibleFields(flags) > 0;

final _dateRe = RegExp(r'^\d{4}-\d{2}-\d{2}$');
final _timeRe = RegExp(r'^[0-2][0-9]:[0-5][0-9]$');

Map<String, String> validateWorkDoneDraft({
  required String scopeType,
  required String? batchId,
  required String? studentId,
  required String entryDate,
  required String startTime,
  required String endTime,
  required String subject,
  required WorkDonePrivacyFlags privacy,
}) {
  final errors = <String, String>{};
  if (scopeType == 'batch' && (batchId == null || batchId.isEmpty)) {
    errors['batch_id'] = 'Select a batch';
  }
  if (scopeType == 'student' && (studentId == null || studentId.isEmpty)) {
    errors['student_id'] = 'Select a student';
  }
  if (!_dateRe.hasMatch(entryDate)) {
    errors['entry_date'] = 'Pick a valid date';
  }
  final s = subject.trim();
  if (s.isEmpty) {
    errors['subject'] = 'Subject is required';
  } else if (s.length > 120) {
    errors['subject'] = 'Subject must be 120 characters or fewer';
  }
  final st = startTime.trim();
  final et = endTime.trim();
  if (st.isNotEmpty && !_timeRe.hasMatch(st)) errors['start_time'] = 'Invalid start time';
  if (et.isNotEmpty && !_timeRe.hasMatch(et)) errors['end_time'] = 'Invalid end time';
  if (st.isNotEmpty && et.isNotEmpty && et.compareTo(st) <= 0) {
    errors['end_time'] = 'End time must be after start time';
  }
  if (privacy.showToStudent && !hasAnyVisibleField(privacy)) {
    errors['privacy'] = 'Select at least one field to share with students';
  }
  return errors;
}

/// Expands a repeat mode into YYYY-MM-DD strings within the given 1-indexed [month].
/// [selectedWeekdays] uses JS weekday numbers (0 = Sun ... 6 = Sat).
List<String> expandBulkDates({
  required int year,
  required int month,
  required String anchorDate,
  required WorkDoneBulkMode bulkMode,
  Iterable<int> selectedWeekdays = const [],
}) {
  if (bulkMode == WorkDoneBulkMode.single) {
    return anchorDate.isEmpty ? const [] : [anchorDate];
  }
  final totalDays = DateTime.utc(year, month + 1, 0).day;
  final mm = month.toString().padLeft(2, '0');
  final set = selectedWeekdays.toSet();
  final out = <String>[];
  for (var day = 1; day <= totalDays; day++) {
    final dow = DateTime.utc(year, month, day).weekday % 7; // Sunday = 0
    final dd = day.toString().padLeft(2, '0');
    final dateStr = '$year-$mm-$dd';
    final keep = switch (bulkMode) {
      WorkDoneBulkMode.allMonth => true,
      WorkDoneBulkMode.monFri => dow >= 1 && dow <= 5,
      WorkDoneBulkMode.saturdays => dow == 6,
      WorkDoneBulkMode.weekdays => set.contains(dow),
      WorkDoneBulkMode.single => false,
    };
    if (keep) out.add(dateStr);
  }
  return out;
}

String formatWorkDoneTimeRange(String? startTime, String? endTime) {
  if (startTime == null || startTime.isEmpty) return '';
  return formatTimeRange(startTime, endTime, fallback: '');
}

String formatWorkDoneSummary({
  String? subject,
  String? startTime,
  String? endTime,
  String? topic,
  String? portionsCompleted,
  String? pagesCompleted,
  String? tutorName,
  String? notes,
}) {
  final parts = <String>[];
  void add(String? v, {String prefix = ''}) {
    final t = v?.trim() ?? '';
    if (t.isNotEmpty) parts.add('$prefix$t');
  }

  add(subject);
  add(formatWorkDoneTimeRange(startTime, endTime));
  add(topic);
  add(portionsCompleted);
  add(pagesCompleted, prefix: 'p. ');
  add(tutorName);
  add(notes);
  return parts.join(' • ');
}

String buildSharedWorkDonePreview({
  required String subject,
  required String startTime,
  required String endTime,
  required String topic,
  required String portionsCompleted,
  required String pagesCompleted,
  required String notes,
  required WorkDonePrivacyFlags privacy,
  String? tutorName,
}) {
  if (!privacy.showToStudent) return 'Hidden from students and parents';
  final summary = formatWorkDoneSummary(
    subject: privacy.showSubject ? subject : null,
    startTime: privacy.showTiming ? (startTime.isEmpty ? null : startTime) : null,
    endTime: privacy.showTiming ? (endTime.isEmpty ? null : endTime) : null,
    topic: privacy.showTopic ? topic : null,
    portionsCompleted: privacy.showPortions ? portionsCompleted : null,
    pagesCompleted: privacy.showPages ? pagesCompleted : null,
    tutorName: privacy.showTutor ? tutorName : null,
    notes: privacy.showNotes ? notes : null,
  );
  return summary.isEmpty ? 'Shared (no visible details filled in yet)' : summary;
}

List<CalendarEventItem> buildSharedWorkDoneEvents(List<SharedWorkDoneEntry> entries) {
  final events = <CalendarEventItem>[];
  for (final e in entries) {
    final start = combineDateAndTime(e.entryDate, (e.startTime ?? '').isNotEmpty ? e.startTime : '09:00');
    final end = (e.endTime ?? '').isNotEmpty ? combineDateAndTime(e.entryDate, e.endTime) : addMinutes(start, 60);
    final subj = e.subject?.trim() ?? '';
    final topic = e.topic?.trim() ?? '';
    final title = subj.isNotEmpty ? (topic.isNotEmpty ? '$subj: $topic' : subj) : (topic.isNotEmpty ? topic : 'Class Update');

    final desc = <String>[];
    if (e.scopeType == 'student') {
      desc.add('Personal Session');
    } else if ((e.batchName?.trim() ?? '').isNotEmpty) {
      desc.add(e.batchName!.trim());
    }
    if ((e.portionsCompleted?.trim() ?? '').isNotEmpty) desc.add('Portions: ${e.portionsCompleted!.trim()}');
    if ((e.pagesCompleted?.trim() ?? '').isNotEmpty) desc.add('Pages: ${e.pagesCompleted!.trim()}');
    if ((e.tutorName?.trim() ?? '').isNotEmpty) desc.add('Tutor: ${e.tutorName!.trim()}');
    if ((e.notes?.trim() ?? '').isNotEmpty) desc.add(e.notes!.trim());

    events.add(CalendarEventItem(
      id: 'work-done-${e.id}',
      title: title,
      description: desc.isEmpty ? null : desc.join(' • '),
      start: start,
      end: end,
      category: 'Work Done',
    ));
  }
  events.sort((a, b) => (DateTime.tryParse(a.start)?.millisecondsSinceEpoch ?? 0).compareTo(DateTime.tryParse(b.start)?.millisecondsSinceEpoch ?? 0));
  return events;
}

/// Storage key for remembering a tutor's preferred privacy preset per scope.
String privacyPresetStorageKey(String scope, String? targetId) => 'work-done-privacy:$scope:${targetId ?? 'default'}';

/// Formats a WhatsApp-ready summary containing ONLY student-visible entries and checked fields.
String formatWorkDoneWhatsAppMessage(List<WorkDoneEntry> entries, String scopeLabel, String dateOrMonthLabel) {
  final shared = entries.where((e) => e.showToStudent).toList();
  if (shared.isEmpty) return '';

  final lines = <String>['*SVR Tuition — Work Done*', '$scopeLabel • $dateOrMonthLabel', ''];
  for (final e in shared) {
    final parts = <String>[];
    if (e.showSubject && e.subject.trim().isNotEmpty) parts.add('*${e.subject.trim()}*');
    if (e.showTiming) {
      final t = formatWorkDoneTimeRange(e.startTime, e.endTime);
      if (t.isNotEmpty) parts.add('($t)');
    }
    lines.add('• ${parts.isEmpty ? 'Class Update' : parts.join(' ')}');
    if (e.showTopic && (e.topic?.trim() ?? '').isNotEmpty) lines.add('  Topic: ${e.topic!.trim()}');
    if (e.showPortions && (e.portionsCompleted?.trim() ?? '').isNotEmpty) lines.add('  Portions: ${e.portionsCompleted!.trim()}');
    if (e.showPages && (e.pagesCompleted?.trim() ?? '').isNotEmpty) lines.add('  Pages: ${e.pagesCompleted!.trim()}');
    if (e.showTutor && (e.tutorNameSnapshot?.trim() ?? '').isNotEmpty) lines.add('  Tutor: ${e.tutorNameSnapshot!.trim()}');
    if (e.showNotes && (e.notes?.trim() ?? '').isNotEmpty) lines.add('  Note: ${e.notes!.trim()}');
  }
  return lines.join('\n');
}

/// Returns YYYY-MM-DD for the Monday of the week preceding [anchorDate].
String previousWeekMonday(String anchorDate) {
  final base = DateTime.parse('${anchorDate}T12:00:00Z');
  final dow = base.weekday % 7; // Sun = 0, Mon = 1 ...
  final diffToCurrentMonday = dow == 0 ? -6 : 1 - dow;
  final target = base.add(Duration(days: diffToCurrentMonday - 7));
  return target.toIso8601String().substring(0, 10);
}

/// Returns YYYY-MM-DD for the calendar day before [dateStr].
String previousDayIso(String dateStr) {
  final base = DateTime.parse('${dateStr}T12:00:00Z');
  return base.subtract(const Duration(days: 1)).toIso8601String().substring(0, 10);
}

/// Formats a monthly WhatsApp summary grouped by date, containing ONLY
/// student-visible entries and checked fields.
String formatWorkDoneWhatsAppMonthlyMessage(List<WorkDoneEntry> entries, String scopeLabel, String monthLabel) {
  final shared = entries.where((e) => e.showToStudent).toList()
    ..sort((a, b) {
      final d = a.entryDate.compareTo(b.entryDate);
      return d != 0 ? d : (a.startTime ?? '').compareTo(b.startTime ?? '');
    });
  if (shared.isEmpty) return '';

  final byDate = <String, List<WorkDoneEntry>>{};
  for (final e in shared) {
    (byDate[e.entryDate] ??= []).add(e);
  }

  final lines = <String>['*SVR Tuition — Monthly Work Done*', '$scopeLabel • $monthLabel'];
  for (final entry in byDate.entries) {
    lines.add('');
    lines.add('*${entry.key}*');
    for (final e in entry.value) {
      final parts = <String>[];
      if (e.showSubject && e.subject.trim().isNotEmpty) parts.add(e.subject.trim());
      if (e.showTiming) {
        final t = formatWorkDoneTimeRange(e.startTime, e.endTime);
        if (t.isNotEmpty) parts.add('($t)');
      }
      lines.add('• ${parts.isEmpty ? 'Class Update' : parts.join(' ')}');
      if (e.showTopic && (e.topic?.trim() ?? '').isNotEmpty) lines.add('  Topic: ${e.topic!.trim()}');
      if (e.showPortions && (e.portionsCompleted?.trim() ?? '').isNotEmpty) lines.add('  Portions: ${e.portionsCompleted!.trim()}');
      if (e.showPages && (e.pagesCompleted?.trim() ?? '').isNotEmpty) lines.add('  Pages: ${e.pagesCompleted!.trim()}');
      if (e.showTutor && (e.tutorNameSnapshot?.trim() ?? '').isNotEmpty) lines.add('  Tutor: ${e.tutorNameSnapshot!.trim()}');
      if (e.showNotes && (e.notes?.trim() ?? '').isNotEmpty) lines.add('  Note: ${e.notes!.trim()}');
    }
  }
  return lines.join('\n');
}
