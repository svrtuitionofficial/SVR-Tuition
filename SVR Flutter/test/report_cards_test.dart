import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/report_cards_api.dart';

void main() {
  group('recentReportMonths', () {
    test('uses the IST month, newest first, default (index 1) is last month', () {
      // 20:00 UTC on 31 Jan = 01:30 IST on 1 Feb.
      final m = recentReportMonths(DateTime.utc(2026, 1, 31, 20), count: 3);
      expect(m.map((x) => x.key), ['2026-02', '2026-01', '2025-12']);
      expect(m[1].label, 'January 2026');
    });

    test('crosses the year boundary', () {
      final m = recentReportMonths(DateTime.utc(2026, 1, 10));
      expect(m.length, 12);
      expect(m[1], const ReportMonth(12, 2025));
      expect(m.last, const ReportMonth(2, 2025));
    });
  });

  group('runEmailChunks', () {
    SendChunk chunk({int total = 5, int sent = 0, int skipped = 0, int failed = 0, required int remaining, String? cursor, bool limit = false, List<({String name, String reason})> failures = const []}) =>
        SendChunk(total: total, sent: sent, skipped: skipped, failed: failed, remaining: remaining, cursor: cursor, stoppedForLimit: limit, failures: failures);

    test('passes the cursor along and adds up every chunk', () async {
      final cursors = <String?>[];
      final answers = [
        chunk(sent: 2, remaining: 3, cursor: 'b'),
        chunk(sent: 1, skipped: 1, failed: 1, remaining: 0, cursor: 'e', failures: [(name: 'Ravi', reason: 'Mailbox unavailable')]),
      ];
      final progress = <int>[];
      final run = await runEmailChunks((c) async {
        cursors.add(c);
        return answers[cursors.length - 1];
      }, onProgress: (r) => progress.add(r.done));
      expect(cursors, [null, 'b']);
      expect(progress, [2, 5]);
      expect((run.sent, run.skipped, run.failed, run.remaining, run.progress), (3, 1, 1, 0, 1.0));
      expect(run.failures.single.name, 'Ravi');
    });

    test('stops on the Gmail daily limit', () async {
      var calls = 0;
      final run = await runEmailChunks((_) async {
        calls++;
        return chunk(sent: 2, remaining: 3, cursor: 'b', limit: true);
      });
      expect(calls, 1);
      expect(run.stoppedForLimit, isTrue);
      expect(run.remaining, 3);
    });

    test('stops when a call makes no progress instead of looping forever', () async {
      var calls = 0;
      await runEmailChunks((_) async {
        calls++;
        return chunk(remaining: 5, cursor: null);
      });
      expect(calls, 1);
    });

    test('stops when cancelled', () async {
      var calls = 0;
      await runEmailChunks((c) async => chunk(sent: 1, remaining: 4 - calls, cursor: 'c${++calls}'), cancelled: () => calls >= 2);
      expect(calls, 2);
    });

    test('an empty scope counts as done', () {
      expect(const EmailRun().progress, 1);
    });
  });

  group('JSON', () {
    test('parses a send chunk', () {
      final c = SendChunk.fromJson({
        'total': 40,
        'sent': 20,
        'skipped': 3,
        'failed': 1,
        'remaining': 16,
        'cursor': 'abc',
        'stoppedForLimit': false,
        'failures': [
          {'studentId': 's1', 'name': 'Asha', 'reason': 'No valid email for the student or linked parents'},
        ],
      });
      expect((c.total, c.sent, c.remaining, c.cursor), (40, 20, 16, 'abc'));
      expect(c.failures.single.reason, contains('No valid email'));
    });

    test('roster round-trips through the cache encoding', () {
      final r = ReportRoster.fromJson({
        'students': [
          {'id': 's1', 'name': 'Asha'},
        ],
        'whatsapp': [
          {'studentId': 's1', 'studentName': 'Asha', 'phone': '98765 43210', 'contactName': 'Ramesh', 'relation': 'Father', 'sent': true},
        ],
        'emailed': 1,
        'tracking': false,
      });
      final back = ReportRoster.fromJson(r.toJson());
      expect(back.students.single.name, 'Asha');
      expect(back.whatsapp.single.sent, isTrue);
      expect(back.whatsapp.single.key, 's1|98765 43210');
      expect((back.emailed, back.tracking), (1, false));
      expect(const ReportRoster().tracking, isTrue);
    });
  });

  test('WhatsApp message carries the numbers and the PDF link', () {
    const s = ReportCardSummary(link: 'https://svr.example/api/report-cards/pdf?token=t', studentName: 'Asha', monthLabel: 'August 2026', feeStatus: 'Paid', attendancePercent: 92, averagePercent: 78, grade: 'A');
    const parent = WhatsAppTarget(studentId: 's1', studentName: 'Asha', phone: '9876543210', contactName: 'Ramesh', relation: 'Father');
    final msg = reportCardWhatsAppMessage(parent, s);
    expect(msg, startsWith('Dear Ramesh,'));
    for (final part in ['Asha', 'August 2026', 'Attendance: 92%', 'Average score: 78% (Grade A)', 'Fee: Paid', s.link]) {
      expect(msg, contains(part));
    }

    const student = WhatsAppTarget(studentId: 's1', studentName: 'Asha', phone: '9876543210', contactName: 'Asha', relation: 'Student');
    const empty = ReportCardSummary(link: 'l', studentName: 'Asha', monthLabel: 'August 2026', feeStatus: 'Due');
    final m2 = reportCardWhatsAppMessage(student, empty);
    expect(m2, startsWith('Hi Asha,'));
    expect(m2, contains('Attendance: -'));
    expect(m2, contains('Average score: -'));
  });

  test('PDF path encodes the student and month', () {
    expect(reportCardPdfPath('s 1', const ReportMonth(8, 2026)), '/api/report-cards/pdf?studentId=s+1&month=8&year=2026');
  });

  test('late arrivals line appears only when the server reports them', () {
    const t = WhatsAppTarget(studentId: 's1', studentName: 'Asha', phone: '9876543210', contactName: 'Ramesh', relation: 'Father');
    final late = ReportCardSummary.fromJson({'link': 'l', 'studentName': 'Asha', 'monthLabel': 'Sep 2026', 'feeStatus': 'Paid', 'lateCount': 3, 'lateMinutes': 45});
    expect(reportCardWhatsAppMessage(t, late), contains('• Late arrivals: 3 (45 min total)'));
    final none = ReportCardSummary.fromJson({'link': 'l', 'studentName': 'Asha', 'monthLabel': 'Sep 2026', 'feeStatus': 'Paid'});
    expect(reportCardWhatsAppMessage(t, none), isNot(contains('Late arrivals')));
  });
}
