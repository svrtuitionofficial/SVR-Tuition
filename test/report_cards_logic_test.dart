import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/core/api.dart';
import 'package:svr_tuition/screens/shared/report_cards_screen.dart';

void main() {
  test('recentReportMonths: IST month first, wraps the year, never future, last month is index 1', () {
    final ms = recentReportMonths(DateTime.utc(2026, 1, 15, 6));
    expect(ms.length, 12);
    expect(ms[0], (month: 1, year: 2026));
    expect(ms[1], (month: 12, year: 2025));
    expect(ms[11], (month: 2, year: 2025));
    // 28 Feb 19:00 UTC is already 1 March in IST.
    expect(recentReportMonths(DateTime.utc(2026, 2, 28, 19))[0], (month: 3, year: 2026));
    expect(reportMonthLabel(ms[1]), 'December 2025');
  });

  const s = ReportCardSummary(link: 'https://x/pdf?token=t', studentName: 'Asha', monthLabel: 'September 2026', feeStatus: 'Paid', grade: 'A', attendancePercent: 92, averagePercent: 81.5, lateCount: 2, lateMinutes: 15);

  test('reportCardWhatsAppMessage: headline numbers, one-line note, greeting by relation', () {
    final msg = reportCardWhatsAppMessage(relation: 'Father', contactName: 'Ravi', s: s, note: ' Great work\n in algebra! ');
    expect(msg, startsWith('Dear Ravi,'));
    expect(msg, contains('• Attendance: 92%'));
    expect(msg, contains('• Late arrivals: 2 (15 min total)'));
    expect(msg, contains('• Average score: 81.5% (Grade A)'));
    expect(msg, contains("Tutor's note: Great work in algebra!"));
    expect(msg, contains('Report card (PDF): https://x/pdf?token=t'));

    final plain = reportCardWhatsAppMessage(relation: 'Student', contactName: 'Asha', s: const ReportCardSummary(link: 'l', studentName: 'Asha', monthLabel: 'm', feeStatus: 'Due', grade: '-'));
    expect(plain, startsWith('Hi Asha,'));
    expect(plain, isNot(contains('note')));
    expect(plain, isNot(contains('Late')));
    expect(plain, contains('• Average score: -'));
  });

  test('runEmailChunks: follows the cursor, accumulates, waits out a 429 and retries the same cursor', () async {
    final cursors = <String?>[];
    var calls = 0;
    final waited = <int>[];
    final run = await runEmailChunks(
      (cursor) async {
        cursors.add(cursor);
        calls++;
        if (calls == 2) throw ApiError(429, 'busy', {'retryAfter': 3});
        return cursor == null
            ? {'total': 5, 'sent': 2, 'skipped': 1, 'failed': 0, 'remaining': 2, 'cursor': 'c3'}
            : {'total': 5, 'sent': 1, 'skipped': 0, 'failed': 1, 'remaining': 0, 'cursor': 'c5', 'failures': [{'name': 'Bo', 'reason': 'no email'}]};
      },
      onWait: waited.add,
      wait: (_) async {},
    );
    expect(cursors, [null, 'c3', 'c3']);
    expect(waited, [3]);
    expect((run.sent, run.skipped, run.failed, run.remaining, run.done), (3, 1, 1, 0, 5));
    expect(run.failures, ['Bo: no email']);
  });

  test('runEmailChunks: stops when cancelled, on no progress, and rethrows other errors', () async {
    var calls = 0;
    await runEmailChunks((_) async {
      calls++;
      return {'total': 9, 'sent': 1, 'remaining': 8, 'cursor': 'c$calls'};
    }, cancelled: () => calls >= 2);
    expect(calls, 2);

    calls = 0;
    await runEmailChunks((_) async {
      calls++;
      return {'total': 9, 'remaining': 9, 'cursor': ''};
    });
    expect(calls, 1);

    expect(runEmailChunks((_) async => throw ApiError(503, 'down', {'code': 'unavailable'})), throwsA(isA<ApiError>()));
  });
}
