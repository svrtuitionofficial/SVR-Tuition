// Logic checks for lib/lib/* + core/* (ports of scripts/api-retry.check.ts and the RN semantics the screens rely on).
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:svr_tuition/core/retry.dart';
import 'package:svr_tuition/core/storage.dart';
import 'package:svr_tuition/lib/calendar_events.dart';
import 'package:svr_tuition/lib/date_utils.dart';
import 'package:svr_tuition/lib/marks.dart';
import 'package:svr_tuition/lib/offline_queue.dart';
import 'package:svr_tuition/lib/payment_status.dart';
import 'package:svr_tuition/lib/report_card.dart';
import 'package:svr_tuition/lib/tuition_dues.dart';
import 'package:svr_tuition/lib/upi_payment.dart';
import 'package:svr_tuition/lib/whatsapp.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Storage.init();
  });

  group('retry (scripts/api-retry.check.ts)', () {
    test('transient classification', () {
      expect(isTransientError(Exception('Network request failed')), isTrue);
      expect(isTransientError(ApiError(503, 'gateway')), isTrue);
      expect(isTransientError(ApiError(429, 'slow down')), isTrue);
      expect(isTransientError(ApiError(404, 'nope')), isFalse);
      expect(isTransientError(ApiError(401, 'auth')), isFalse);
      expect(isNetworkError(ApiError(503, 'x')), isFalse);
      expect(errorMessage(ApiError(400, 'bad')), 'bad');
      expect(errorMessage(null, 'fb'), 'fb');
    });

    test('two retries then success; 4xx is final; gives up after retries', () async {
      var calls = 0;
      expect(await withRetry(() async { if (++calls < 3) throw ApiError(502, 'bad gateway'); return 'ok'; }, retries: 2, baseMs: 1), 'ok');
      expect(calls, 3);
      calls = 0;
      await expectLater(withRetry(() async { calls++; throw ApiError(400, 'bad request'); }, retries: 2, baseMs: 1), throwsA(isA<ApiError>()));
      expect(calls, 1);
      calls = 0;
      await expectLater(withRetry(() async { calls++; throw Exception('Network request failed'); }, retries: 2, baseMs: 1), throwsException);
      expect(calls, 3);
    });
  });

  group('date utils (IST +05:30, no DST)', () {
    test('day boundary at 18:30Z', () {
      expect(formatDateIST(DateTime.utc(2026, 3, 31, 18, 29, 59)), '2026-03-31');
      expect(formatDateIST(DateTime.utc(2026, 3, 31, 18, 30)), '2026-04-01');
      expect(getISTDateParts(DateTime.utc(2026, 3, 31, 18, 30)).hour, 0);
      expect(getISTDateParts(DateTime.utc(2026, 12, 31, 18, 30)).year, 2027);
      expect(formatDateIST(DateTime.utc(2026, 3, 31, 18, 30).millisecondsSinceEpoch), '2026-04-01');
      expect(formatDateIST('2026-03-31T18:30:00Z'), '2026-04-01');
    });

    test('day arithmetic', () {
      expect(getDaysAgoIST(1, '2026-01-01'), '2025-12-31');
      expect(getTomorrowIST('2024-02-28'), '2024-02-29');
      expect(getYesterdayIST('2024-03-01'), '2024-02-29');
      expect(getStartOfWeekIST('2026-04-05'), '2026-03-30'); // Sunday → previous Monday
      expect(getStartOfWeekIST('2026-03-30'), '2026-03-30'); // Monday stays
      expect(getEndOfMonthIST('2026-12-05'), '2026-12-31');
      expect(formatDateISO(DateTime(2026, 1, 9)), '2026-01-09');
    });

    test('rupees rounding and decimals', () {
      expect(formatRupees(1050), '₹11'); // 10.5 → half away from zero
      expect(formatRupees(1049), '₹10');
      expect(formatRupees(99950, decimals: true), '₹999.50');
      expect(formatRupees(100000000, decimals: true), '₹10,00,000.00');
      expect(formatRupees(0), '₹0');
      expect(formatIndianNumber(0.5), '0.5');
      expect(formatIndianNumber(1234567.891, maxFractionDigits: 2), '12,34,567.89');
    });

    test('relative time buckets', () {
      final now = DateTime.now();
      expect(formatRelativeTime(now.subtract(const Duration(minutes: 5)).toIso8601String()), '5m ago');
      expect(formatRelativeTime(now.subtract(const Duration(hours: 3)).toIso8601String()), '3h ago');
      expect(formatRelativeTime(now.subtract(const Duration(days: 5)).toIso8601String()), matches(RegExp(r'^\d{1,2} [A-Z][a-z]{2}( \d{4})?$')));
      expect(formatRelativeTime(now.subtract(const Duration(days: 400)).toIso8601String()), matches(RegExp(r'^\d{1,2} [A-Z][a-z]{2} \d{4}$')));
    });
  });

  group('calendar events / ICS', () {
    const ev = CalendarEventItem(id: 'batch-1-2026-04-01', title: 'Maths, Class; A\\B', description: 'Line1\nLine2', start: '2026-04-01T04:00:00.000Z', end: '2026-04-01T05:00:00.000Z', location: 'SVR');

    test('buildIcs escapes RFC 5545 text and uses CRLF + Z timestamps', () {
      final ics = buildIcs([ev]);
      final lines = ics.split('\r\n');
      expect(lines.first, 'BEGIN:VCALENDAR');
      expect(lines, contains('PRODID:-//SVR Tuition//Calendar//EN'));
      expect(lines, contains('UID:batch-1-2026-04-01@svrtuition'));
      expect(lines, contains('DTSTART:20260401T040000Z'));
      expect(lines, contains('DTEND:20260401T050000Z'));
      expect(lines, contains(r'SUMMARY:Maths\, Class\; A\\B'));
      expect(lines, contains(r'DESCRIPTION:Line1\nLine2'));
      expect(lines, contains('LOCATION:SVR'));
      expect(lines.where((l) => l.startsWith('DTSTAMP:')).single, matches(RegExp(r'^DTSTAMP:\d{8}T\d{6}Z$')));
      expect(ics, endsWith('END:VCALENDAR\r\n'));
    });

    test('missing end defaults to +1h; google link encodes like URLSearchParams', () {
      const noEnd = CalendarEventItem(id: 'x', title: 'Maths Class', start: '2026-04-01T04:00:00.000Z');
      expect(buildIcs([noEnd]), contains('DTEND:20260401T050000Z'));
      expect(getGoogleCalendarLink(noEnd), 'https://calendar.google.com/calendar/render?action=TEMPLATE&text=Maths+Class&dates=20260401T040000Z%2F20260401T050000Z&details=&location=');
    });

    test('combineDateAndTime / addMinutes are local-wall-clock like JS setHours', () {
      final iso = combineDateAndTime('2026-04-01', '08:30');
      final d = DateTime.parse(iso).toLocal();
      expect((d.year, d.month, d.day, d.hour, d.minute), (2026, 4, 1, 8, 30));
      expect(combineDateAndTime('2026-04-01', null), combineDateAndTime('2026-04-01', '09:00'));
      expect(DateTime.parse(addMinutes(iso, 90)).difference(DateTime.parse(iso)).inMinutes, 90);
      expect(addMinutes('garbage', 5), 'garbage');
    });

    test('tuition timing events', () {
      final events = buildDailyTuitionTimingEvents([
        {'id': 't1', 'date': '2026-04-01', 'is_holiday': true, 'holiday_reason': 'Pongal'},
        {'id': 't2', 'date': '2026-04-02', 'morning_active': true, 'morning_start_time': '06:00', 'morning_end_time': '08:00', 'batch_name': 'G10'},
        {'id': 't3', 'date': '2026-04-02', 'evening_active': true, 'evening_start_time': '17:00'},
      ]);
      expect(events.map((e) => e.id), ['holiday-t1', 'timing-morning-t2', 'timing-evening-t3']);
      expect(events[0].title, '🏖️ Holiday: Pongal');
      expect(events[0].description, 'Center-Wide Holiday');
      expect(events[1].title, '☀️ Morning Tuition: G10');
      expect(events[2].title, '🌙 Evening Tuition: All Batches');
      expect(DateTime.parse(events[2].end!).difference(DateTime.parse(events[2].start)).inMinutes, 180);
    });

    test('batch schedule events honour weekday + time range', () {
      final events = buildBatchScheduleEvents([const BatchScheduleLike(id: 'b', name: 'Grade 10', subject: 'Maths', schedule: {'days': ['Monday', 'friday'], 'time': '17:00 - 19:30'})], daysAhead: 14);
      expect(events.length, 4);
      for (final e in events) {
        final s = DateTime.parse(e.start).toLocal();
        expect(s.weekday == DateTime.monday || s.weekday == DateTime.friday, isTrue);
        expect((s.hour, s.minute), (17, 0));
        expect(DateTime.parse(e.end!).difference(DateTime.parse(e.start)).inMinutes, 150);
        expect(e.title, 'Grade 10 Class');
        expect(e.description, 'Maths');
      }
      expect(buildBatchScheduleEvents([const BatchScheduleLike(id: 'b', name: 'x', schedule: 'Mon 5pm')]), isEmpty);
    });
  });

  group('UPI pending record (2h TTL)', () {
    test('save / read / expire', () async {
      const target = PendingUpiTarget(paymentId: 'p1', amountPaise: 150000, label: 'March', monthsList: [PendingUpiMonth(month: 3, year: 2026, amountPaise: 150000)]);
      await savePendingUpi(studentId: 's1', target: target, paidAmount: '1500', accountIndex: 1);
      expect(await hasPendingUpi(), isTrue);
      final p = await getPendingUpi('s1');
      expect(p, isNotNull);
      expect(p!.target.monthsList!.single.month, 3);
      expect(p.accountIndex, 1);
      expect(await getPendingUpi('other'), isNull);
      expect(await getPendingUpi(null), isNull);

      // Expired entry is cleared on read.
      final stale = PendingUpi(studentId: 's1', target: target, paidAmount: '1500', accountIndex: 0, at: DateTime.now().millisecondsSinceEpoch - 3 * 60 * 60 * 1000);
      await Storage.setJSON('svr:pending-upi', stale.toJson());
      expect(await hasPendingUpi(), isFalse);
      expect(await getPendingUpi('s1'), isNull);
      expect(await Storage.getJSON<Object?>('svr:pending-upi', null), isNull);
    });
  });

  group('offline queue', () {
    test('entry serialisation round-trips every field', () {
      final e = QueueEntry(id: '1-abc', path: '/api/attendance', method: 'PATCH', body: {'a': 1}, createdAt: 42, retryCount: 3, lastError: 'boom', meta: const QueueMeta(kind: 'attendance-save', clientId: 'c1', label: 'Attendance · G10'));
      final back = QueueEntry.fromJson(e.toJson());
      expect(back.id, '1-abc');
      expect(back.method, 'PATCH');
      expect(back.body, {'a': 1});
      expect(back.createdAt, 42);
      expect(back.retryCount, 3);
      expect(back.lastError, 'boom');
      expect(back.meta.label, 'Attendance · G10');
      expect(QueueEntry.fromJson(const {'meta': {}}).method, 'POST');
      expect(describeQueueEntry(back), 'Attendance · G10');
      expect(describeQueueEntry(QueueEntry(id: 'x', path: '/p', method: 'POST', body: null, createdAt: 0, retryCount: 0, meta: const QueueMeta(kind: 'marks-save', clientId: 'c'))), 'Marks entry · results');
      expect(describeQueueEntry(QueueEntry(id: 'x', path: '/p', method: 'POST', body: null, createdAt: 0, retryCount: 0, meta: const QueueMeta(kind: 'some-thing', clientId: 'c'))), 'some thing');
    });

    test('enqueue dedupes by kind+clientId and persists; remove emits failed', () async {
      await enqueue(path: '/a', method: 'POST', body: {'v': 1}, meta: const QueueMeta(kind: 'k', clientId: 'c'));
      await enqueue(path: '/a', method: 'POST', body: {'v': 2}, meta: const QueueMeta(kind: 'k', clientId: 'c'));
      final other = await enqueue(path: '/b', method: 'POST', body: null, meta: const QueueMeta(kind: 'k2', clientId: 'c'));
      final q = await getQueuedEntries();
      expect(q.length, 2);
      expect((q.first.body as Map)['v'], 2);
      expect((await getQueuedEntries('k2')).single.id, other.id);
      expect(await Storage.getJSON<List<dynamic>>(StorageKeys.offlineQueue, const []), hasLength(2));

      QueueEntry? failed;
      final off = onQueueEvent((ev, entry, _) { if (ev == QueueEvent.failed) failed = entry; });
      await removeQueueEntry(other.id);
      off();
      expect(failed?.lastError, 'Discarded by user');
      expect((await getQueuedEntries()).length, 1);
    });
  });

  group('storage', () {
    test('pruneCache evicts stale and unparseable entries only', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await Storage.setJSON('svr:cache:old', {'at': now - 10 * 86400000, 'value': 1});
      await Storage.setJSON('svr:cache:fresh', {'at': now, 'value': 2});
      await Storage.setJSON('svr:cache:noat', {'value': 3});
      await Storage.setJSON('svr:cache:garbage', 'x');
      await Storage.setJSON('svr:theme', 'dark');
      expect(await Storage.pruneCache(StorageKeys.cachePrefix, const Duration(days: 7)), 1); // 'x' is valid JSON, so only `old`
      expect(await Storage.keysWithPrefix(StorageKeys.cachePrefix), unorderedEquals(['svr:cache:fresh', 'svr:cache:noat', 'svr:cache:garbage']));
      await Storage.removeByPrefix('svr:cache:');
      expect(await Storage.keysWithPrefix('svr:'), ['svr:theme']);
    });
  });

  group('tuition dues', () {
    test('computeStudentDues statuses, fee inference, totals', () {
      final y = DateTime.now().year - 1; // whole target year is in the past → deterministic
      final payments = <Map<String, dynamic>>[
        {'month': 4, 'year': y, 'status': 'paid', 'amount': 150000},
        {'month': 5, 'year': y, 'status': 'pending', 'amount': 150000, 'waived_at': '2025-05-01T00:00:00Z'},
        {'month': 6, 'year': y, 'status': 'pending', 'amount': 150000, 'transaction_id': 'UTR1'},
        {'month': 7, 'year': y, 'status': 'pending', 'amount': 150000},
        {'month': 8, 'year': y, 'status': 'confirmed', 'amount': 0, 'description': 'Fee'}, // paid-like + 0 → exempt
      ];
      final s = computeStudentDues(null, payments, y, feeStart: (month: 3, year: y));
      expect(s.monthlyFeePaise, 150000);
      expect(s.months.map((m) => m.status).toList(), [
        MonthStatus.notEnrolled, MonthStatus.notEnrolled, MonthStatus.overdue, MonthStatus.paid, MonthStatus.exempt, MonthStatus.verifying,
        MonthStatus.overdue, MonthStatus.exempt, MonthStatus.overdue, MonthStatus.overdue, MonthStatus.overdue, MonthStatus.overdue,
      ]);
      expect(s.months[4].amountPaise, 0);
      expect(s.months[4].label, 'May (Exempt)');
      expect(s.months[6].paymentRecord?['month'], 7);
      expect(s.months[2].label, 'March (Past Due)');
      expect(s.months[0].canPay, isFalse);
      expect(s.previousDuesPaise, 6 * 150000);
      expect(s.totalDuePaise, 6 * 150000);
      expect(s.totalPaidPaise, 150000);
      expect(s.thisYearPaidPaise, 150000);
      expect(s.unpaidMonths.first.month, 3);
      expect(s.oldestUnpaidMonth?.month, 3);
      expect(s.currentMonthState, isNull);
      expect(s.advanceMonths, isEmpty);
      expect(s.availableYears.first, DateTime.now().year);
      expect(s.availableYears, contains(y));
      expect(s.availableYears, equals([...s.availableYears]..sort((a, b) => b - a)));
    });

    test('defaults: ₹1,000 fee, join from created_at', () {
      final y = DateTime.now().year - 1;
      final s = computeStudentDues('$y-06-15T10:00:00Z', const [], y);
      expect(s.monthlyFeePaise, 100000);
      expect(s.months[4].status, MonthStatus.notEnrolled);
      expect(s.months[5].status, MonthStatus.overdue);
      expect(computeStudentDues(null, const [], y, customFeePaise: 5).monthlyFeePaise, 5);
      expect(isExemptPaymentRecord({'status': 'paid', 'amount': 0}), isTrue);
      expect(isExemptPaymentRecord({'status': 'pending', 'notes': 'Waived by admin'}), isTrue);
      expect(isExemptPaymentRecord({'status': 'paid', 'amount': 10}), isFalse);
    });
  });

  test('payment status normalisation', () {
    expect(normalizePaymentStatus(' Confirmed '), 'paid');
    expect(normalizePaymentStatus('REJECTED'), 'failed');
    expect(normalizePaymentStatus('weird'), isNull);
    expect(normalizePaymentStatus(null), isNull);
    expect(normalizeVerificationStatus('pending'), isNull);
    expect(normalizeAdminRecordStatus('refunded'), 'refunded');
    expect(isPaidLikePaymentStatus('confirmed'), isTrue);
    expect(isPendingPaymentStatus('Pending'), isTrue);
    expect(formatPaymentStatusLabel('confirmed'), 'Paid');
    expect(formatPaymentStatusLabel('weird'), 'Weird');
    expect(formatPaymentStatusLabel(''), 'Unknown');
    expect(formatPaymentStatusLabel(3), 'Unknown');
  });

  test('report card html escapes and grades', () {
    const meta = ReportCardMeta(batchName: 'G10', subject: 'Maths', examName: 'Unit 1', tutorName: 'Ms <T>', generatedOn: '1 Apr 2026');
    const s = ReportCardStudent(name: 'A & B', email: 'a@x.com', rank: 0, classSize: 20, attendance: (present: 18, total: 20), remark: '  ', rows: [ReportCardRow(exam: 'Unit 1', date: '1 Apr', score: 46, total: 60), ReportCardRow(exam: 'Unit 0', date: '1 Mar', score: null, total: 50)]);
    final html = reportCardHtml(meta, [s]);
    expect(html, contains('A &amp; B'));
    expect(html, contains('Ms &lt;T&gt;'));
    expect(html, contains('<b>46/60</b>'));
    expect(html, contains('<b>—</b><span>Class rank of 20</span>'));
    expect(html, contains('<b>90%</b><span>Attendance (18/20)</span>'));
    expect(html, contains('<b>A</b><span>Grade · Avg 77%</span>')); // 46/60 = 77%
    expect(html, contains('<td class="num">— / 50</td><td class="num">—</td><td class="num">—</td>'));
    expect(html, contains('<span class="muted">—</span>'));
  });

  test('whatsapp number normalisation', () {
    expect(toWhatsAppNumber('98765 43210'), '919876543210');
    expect(toWhatsAppNumber('+91 98765-43210'), '919876543210');
    expect(toWhatsAppNumber('09876543210'), '919876543210');
    expect(toWhatsAppNumber('4412345678901'), '4412345678901');
    expect(toWhatsAppNumber('12345'), isNull);
    expect(toWhatsAppNumber(null), isNull);
  });

  test('parseScoreExpression mirrors parseInt/parseFloat', () {
    expect(parseScoreExpression('46/60'), 77);
    expect(parseScoreExpression(' 45 '), 45);
    expect(parseScoreExpression('45abc'), 45);
    expect(parseScoreExpression('45.9'), 45);
    expect(parseScoreExpression('abc'), isNull);
    expect(parseScoreExpression('1/0'), isNull);
    expect(parseScoreExpression('1/2/3'), isNull);
    expect(parseScoreExpression(''), isNull);
  });

  test('UPI link builders (every scheme)', () {
    const pay = PaymentDetails(amount: 1500, studentId: 's', studentName: 'n', description: 'March 2026');
    const q = 'pa=9344628724%40ybl&pn=SVR%20Tuition&am=1500.00&cu=INR&tn=Fee%20payment%20-%20March%202026';
    expect(generateUPILink(pay), 'upi://pay?$q');
    expect(generatePhonePeLink(pay), 'phonepe://pay?$q');
    expect(generatePaytmLink(pay), 'paytmmp://pay?$q');
    const acc = UpiAccount(id: 'x', label: 'x', upiId: 'a@b', phone: '1', merchantName: 'Shop & Co');
    expect(buildGPayDeepLink(const GPayDeepLinkOptions(amountRupees: 10, transactionNote: 'Note'), acc), 'gpay://upi/pay?pa=a%40b&pn=Shop%20%26%20Co&cu=INR&tn=Note&am=10.00');
    expect(buildPhonePeDeepLink(), 'phonepe://pay?pa=9344628724%40ybl&pn=SVR%20Tuition&cu=INR&tn=Fee%20payment%20-%20SVR%20Tuition');
    expect(UpiAccount.fromJson(acc.toJson()).merchantName, 'Shop & Co');
    expect(PaymentGatewaysConfig.fromJson({'accounts': [acc.toJson()]}).accounts.single.upiId, 'a@b');
  });
}
