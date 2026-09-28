/// Monthly report cards: the server builds the PDF and emails it (SVR-TUITION src/lib/report-card/*); the app
/// picks the month + scope, drives the chunked email run, and hands WhatsApp messages to the user one at a time.
library;

import '../core/api.dart';
import '../core/supabase.dart';
import '../models/json_helpers.dart';
import 'date_utils.dart';
import 'my_batches.dart';

class ReportMonth {
  final int month;
  final int year;
  const ReportMonth(this.month, this.year);

  String get key => '$year-${month.toString().padLeft(2, '0')}';
  String get label => '${monthNames[month - 1]} $year';
  ReportMonth get previous => month == 1 ? ReportMonth(12, year - 1) : ReportMonth(month - 1, year);

  @override
  bool operator ==(Object other) => other is ReportMonth && other.month == month && other.year == year;
  @override
  int get hashCode => year * 12 + month;
}

/// The current IST month and the [count] - 1 before it, newest first. Index 1 (last month) is the default.
List<ReportMonth> recentReportMonths(DateTime now, {int count = 12}) {
  final p = getISTDateParts(now);
  final out = [ReportMonth(p.month, p.year)];
  while (out.length < count) {
    out.add(out.last.previous);
  }
  return out;
}

enum ReportScope { all, batch }

class ReportBatch {
  final String id;
  final String name;
  const ReportBatch(this.id, this.name);
  Map<String, dynamic> toJson() => {'id': id, 'name': name};
  factory ReportBatch.fromJson(Map<String, dynamic> j) => ReportBatch(j['id'] as String, (j['name'] as String?) ?? 'Batch');
}

/// Tutors: the batches they teach. Admins: every active batch. Sorted by name.
Future<List<ReportBatch>> reportCardBatches({required bool admin, required String uid}) async {
  final List<Map<String, dynamic>> rows;
  if (admin) {
    rows = await supabase.from('batches').select('id, name').eq('is_active', true);
  } else {
    final ids = [for (final l in await tutorBatchLinkRows(uid)) l['batch_id'] as String];
    rows = ids.isEmpty ? const [] : await supabase.from('batches').select('id, name').inFilter('id', ids);
  }
  return [for (final r in rows) ReportBatch.fromJson(r)]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

class RosterStudent {
  final String id;
  final String name;
  const RosterStudent(this.id, this.name);
}

/// One WhatsApp hand-off: a student + one distinct parent/student phone.
class WhatsAppTarget {
  final String studentId;
  final String studentName;
  final String phone;
  final String contactName;
  final String relation;
  final bool sent;
  const WhatsAppTarget({required this.studentId, required this.studentName, required this.phone, required this.contactName, required this.relation, this.sent = false});

  String get key => '$studentId|$phone';
  WhatsAppTarget markSent() => WhatsAppTarget(studentId: studentId, studentName: studentName, phone: phone, contactName: contactName, relation: relation, sent: true);

  factory WhatsAppTarget.fromJson(Map<String, dynamic> j) => WhatsAppTarget(
        studentId: j['studentId'] as String,
        studentName: (j['studentName'] as String?) ?? 'Student',
        phone: (j['phone'] as String?) ?? '',
        contactName: (j['contactName'] as String?) ?? '',
        relation: (j['relation'] as String?) ?? 'Parent',
        sent: j['sent'] == true,
      );
  Map<String, dynamic> toJson() => {'studentId': studentId, 'studentName': studentName, 'phone': phone, 'contactName': contactName, 'relation': relation, 'sent': sent};
}

/// `GET /api/report-cards/roster`: who is in scope, the WhatsApp queue and how many were already emailed.
/// [tracking] is false until report_card_sends is migrated (nothing can be marked as sent).
class ReportRoster {
  final List<RosterStudent> students;
  final List<WhatsAppTarget> whatsapp;
  final int emailed;
  final bool tracking;
  const ReportRoster({this.students = const [], this.whatsapp = const [], this.emailed = 0, this.tracking = true});

  factory ReportRoster.fromJson(Map<String, dynamic> j) => ReportRoster(
        students: [
          for (final s in asList(j['students']) ?? const [])
            if (asMap(s) case final m?) RosterStudent(m['id'] as String, (m['name'] as String?) ?? 'Student'),
        ],
        whatsapp: [
          for (final w in asList(j['whatsapp']) ?? const [])
            if (asMap(w) case final m?) WhatsAppTarget.fromJson(m),
        ],
        emailed: asInt(j['emailed']) ?? 0,
        tracking: j['tracking'] != false,
      );
  Map<String, dynamic> toJson() => {
        'students': [for (final s in students) {'id': s.id, 'name': s.name}],
        'whatsapp': [for (final w in whatsapp) w.toJson()],
        'emailed': emailed,
        'tracking': tracking,
      };
}

String _scopeQuery(ReportMonth m, ReportScope scope, String? batchId) =>
    'month=${m.month}&year=${m.year}&scope=${scope.name}${scope == ReportScope.batch && batchId != null ? '&batchId=${Uri.encodeQueryComponent(batchId)}' : ''}';

Future<ReportRoster> fetchReportRoster(ReportMonth m, ReportScope scope, String? batchId) async =>
    ReportRoster.fromJson(asMap(await api<Object?>('/api/report-cards/roster?${_scopeQuery(m, scope, batchId)}')) ?? const {});

/// One `POST /api/report-cards/send` answer.
class SendChunk {
  final int total, sent, skipped, failed, remaining;
  final String? cursor;
  final bool stoppedForLimit;
  final List<({String name, String reason})> failures;
  const SendChunk({this.total = 0, this.sent = 0, this.skipped = 0, this.failed = 0, this.remaining = 0, this.cursor, this.stoppedForLimit = false, this.failures = const []});

  factory SendChunk.fromJson(Map<String, dynamic> j) => SendChunk(
        total: asInt(j['total']) ?? 0,
        sent: asInt(j['sent']) ?? 0,
        skipped: asInt(j['skipped']) ?? 0,
        failed: asInt(j['failed']) ?? 0,
        remaining: asInt(j['remaining']) ?? 0,
        cursor: j['cursor'] as String?,
        stoppedForLimit: j['stoppedForLimit'] == true,
        failures: [
          for (final f in asList(j['failures']) ?? const [])
            if (asMap(f) case final m?) (name: (m['name'] as String?) ?? 'Student', reason: (m['reason'] as String?) ?? 'Failed'),
        ],
      );
}

/// Running totals of a whole email run.
class EmailRun {
  final int total, sent, skipped, failed, remaining;
  final bool stoppedForLimit;
  final List<({String name, String reason})> failures;
  const EmailRun({this.total = 0, this.sent = 0, this.skipped = 0, this.failed = 0, this.remaining = 0, this.stoppedForLimit = false, this.failures = const []});

  int get done => total - remaining;
  double get progress => total == 0 ? 1 : (done / total).clamp(0, 1).toDouble();

  EmailRun add(SendChunk c) => EmailRun(
        total: c.total,
        sent: sent + c.sent,
        skipped: skipped + c.skipped,
        failed: failed + c.failed,
        remaining: c.remaining,
        stoppedForLimit: c.stoppedForLimit,
        failures: [...failures, ...c.failures],
      );
}

/// Calls [chunk] with the previous cursor until nothing remains. Stops early on Gmail's daily limit, when a
/// call makes no progress (would loop forever), or when [cancelled] turns true (screen closed).
Future<EmailRun> runEmailChunks(Future<SendChunk> Function(String? cursor) chunk, {void Function(EmailRun run)? onProgress, bool Function()? cancelled}) async {
  var run = const EmailRun();
  String? cursor;
  while (true) {
    final c = await chunk(cursor);
    run = run.add(c);
    onProgress?.call(run);
    if (c.remaining <= 0 || c.stoppedForLimit || c.cursor == cursor || (cancelled?.call() ?? false)) return run;
    cursor = c.cursor;
  }
}

/// Emails [m]'s report cards for the scope, chunk by chunk (each call stays inside the server's time limit).
Future<EmailRun> sendReportCardsByEmail(ReportMonth m, ReportScope scope, String? batchId, {void Function(EmailRun run)? onProgress, bool Function()? cancelled}) =>
    runEmailChunks(
      (cursor) async => SendChunk.fromJson(asMap(await api<Object?>('/api/report-cards/send',
              method: 'POST',
              timeout: const Duration(seconds: 75),
              body: {
                'month': m.month,
                'year': m.year,
                'scope': scope.name,
                if (scope == ReportScope.batch) 'batchId': ?batchId,
                'channel': 'email',
                'cursor': ?cursor,
              })) ??
          const {}),
      onProgress: onProgress,
      cancelled: cancelled,
    );

/// `?format=json` of the PDF route: the numbers for the WhatsApp message + a signed 30-day PDF link.
class ReportCardSummary {
  final String link, studentName, monthLabel, feeStatus;
  final int? attendancePercent, averagePercent;
  /// Late arrivals this month and their total minutes; null when the server does not report them (older API).
  final int? lateCount, lateMinutes;
  final String grade;
  const ReportCardSummary({required this.link, required this.studentName, required this.monthLabel, required this.feeStatus, this.attendancePercent, this.averagePercent, this.lateCount, this.lateMinutes, this.grade = '-'});

  factory ReportCardSummary.fromJson(Map<String, dynamic> j) => ReportCardSummary(
        link: (j['link'] as String?) ?? '',
        studentName: (j['studentName'] as String?) ?? 'Student',
        monthLabel: (j['monthLabel'] as String?) ?? '',
        feeStatus: (j['feeStatus'] as String?) ?? '-',
        attendancePercent: asInt(j['attendancePercent']),
        averagePercent: asInt(j['averagePercent']),
        lateCount: asInt(j['lateCount'] ?? j['lateArrivals']),
        lateMinutes: asInt(j['lateMinutes'] ?? j['lateTotalMinutes']),
        grade: (j['grade'] as String?) ?? '-',
      );
}

String reportCardPdfPath(String studentId, ReportMonth m) => '/api/report-cards/pdf?studentId=${Uri.encodeQueryComponent(studentId)}&month=${m.month}&year=${m.year}';

Future<ReportCardSummary> fetchReportCardSummary(String studentId, ReportMonth m) async =>
    ReportCardSummary.fromJson(asMap(await api<Object?>('${reportCardPdfPath(studentId, m)}&format=json')) ?? const {});

/// Prefilled WhatsApp text: who, which month, the headline numbers and the PDF link.
String reportCardWhatsAppMessage(WhatsAppTarget t, ReportCardSummary s) {
  final greeting = t.relation == 'Student' ? 'Hi ${t.contactName}' : 'Dear ${t.contactName}';
  return [
    '$greeting,',
    '',
    'Monthly report card of ${s.studentName} for ${s.monthLabel}:',
    '• Attendance: ${s.attendancePercent == null ? '-' : '${s.attendancePercent}%'}',
    if (s.lateCount case final n? when n > 0) '• Late arrivals: $n${s.lateMinutes == null ? '' : ' (${s.lateMinutes} min total)'}',
    '• Average score: ${s.averagePercent == null ? '-' : '${s.averagePercent}% (Grade ${s.grade})'}',
    '• Fee: ${s.feeStatus}',
    '',
    'Report card (PDF): ${s.link}',
    '',
    '- SVR Tuition',
  ].join('\n');
}

/// Records a WhatsApp hand-off (RLS: staff, own sent_by, whatsapp + sent only). False when it could not be
/// stored (report_card_sends not migrated yet, offline): the queue still marks it locally.
Future<bool> markWhatsAppSent({required String studentId, required ReportMonth m, required String phone, required String sentBy}) async {
  try {
    await supabase.from('report_card_sends').insert({
      'student_id': studentId,
      'month': m.month,
      'year': m.year,
      'channel': 'whatsapp',
      'status': 'sent',
      'recipient': phone,
      'sent_by': sentBy,
    });
    return true;
  } catch (_) {
    return false;
  }
}
