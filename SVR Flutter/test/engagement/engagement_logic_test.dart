import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:svr_tuition/lib/home_widget_sync.dart';
import 'package:svr_tuition/lib/pdf_brand.dart';
import 'package:svr_tuition/screens/engagement/id_card_pdf.dart';
import 'package:svr_tuition/screens/engagement/rewards_data.dart';
import 'package:svr_tuition/screens/engagement/student_picker.dart';

void main() {
  group('streak calendar', () {
    test('5 Monday-first weeks ending with this week; states', () {
      // 2026-10-06 is a Tuesday.
      final rows = streakCalendar('2026-10-06', {'2026-10-01': false, '2026-10-03': true, '2026-10-05': false});
      expect(rows, hasLength(5));
      expect(rows.every((r) => r.length == 7), isTrue);
      expect(rows.last.first.date, '2026-10-05'); // Monday of this week
      expect(rows.first.first.date, '2026-09-07');
      DayState at(String d) => rows.expand((r) => r).firstWhere((c) => c.date == d).state;
      expect(at('2026-10-05'), DayState.active);
      expect(at('2026-10-03'), DayState.frozen);
      expect(at('2026-10-02'), DayState.missed); // after the first active day, not active
      expect(at('2026-09-30'), DayState.idle); // before any activity: not shown as missed
      expect(at('2026-10-06'), DayState.today);
      expect(at('2026-10-07'), DayState.future);
    });

    test('new student: nothing missed', () {
      final cells = streakCalendar('2026-10-06', const {}).expand((r) => r);
      expect(cells.where((c) => c.state == DayState.missed), isEmpty);
    });
  });

  test('milestones', () {
    expect(nextMilestone(0), (milestone: 7, left: 7));
    expect(nextMilestone(7), (milestone: 30, left: 23));
    expect(nextMilestone(99), (milestone: 100, left: 1));
    expect(nextMilestone(100), isNull);
  });

  test('overview parsing and activeToday', () {
    final o = RewardsOverview.fromJson({
      'balance': 45,
      'lifetime_earned': '60',
      'current_streak': 4,
      'freeze_tokens': 0,
      'today': '2026-10-06',
      'days': [
        {'day': '2026-10-05', 'frozen': true},
        {'day': '2026-10-06', 'frozen': false},
      ],
    });
    expect(o.balance, 45);
    expect(o.lifetimeEarned, 60);
    expect(o.days, {'2026-10-05': true, '2026-10-06': false});
    expect(o.activeToday, isTrue);
    expect(RewardsOverview.fromJson({'today': '2026-10-06'}).activeToday, isFalse);
  });

  test('challenge progress fraction', () {
    ChallengeProgress ch(int p, int t) => ChallengeProgress(id: 'c', title: 't', kind: 'quiz_count', target: t, progress: p, bonus: 5, completed: false, awarded: false);
    expect(ch(1, 4).fraction, 0.25);
    expect(ch(9, 4).fraction, 1);
    expect(ch(0, 0).fraction, 0); // homework_all with nothing due
  });

  test('ID card helpers', () {
    expect(studentCode('1a2b3c4d-0000-0000-0000-000000000000'), 'SVR-1A2B3C4D');
    expect(studentQrPayload('abc'), 'svr:student:abc');
    expect(idCardValidity(DateTime(2026, 10, 6)), 'Valid till May 2027');
    expect(idCardValidity(DateTime(2026, 3, 1)), 'Valid till May 2026');
    expect(idCardValidity(DateTime(2026, 6, 1)), 'Valid till May 2027');
    expect(firstNameInitial('Asha Kumar Ravi'), 'Asha R.');
    expect(firstNameInitial('  Bala '), 'Bala');
    expect(firstNameInitial(null), 'Student');
  });

  test('10 CR80 cards fit inside an A4 page without overlapping', () {
    for (var i = 0; i < cardsPerSheet; i++) {
      final s = sheetSlot(i);
      expect(s.x, greaterThanOrEqualTo(0));
      expect(s.y, greaterThanOrEqualTo(0));
      expect(s.x + cr80Width, lessThanOrEqualTo(PdfPageFormat.a4.width));
      expect(s.y + cr80Height, lessThanOrEqualTo(PdfPageFormat.a4.height - 16)); // room for the cut note
    }
    expect(sheetSlot(1).x - sheetSlot(0).x, greaterThan(cr80Width));
    expect(sheetSlot(2).y - sheetSlot(0).y, greaterThan(cr80Height));
    expect(sheetSlot(10), sheetSlot(0)); // next page starts over
  });

  test('form validation', () {
    expect(validateRewardItem(name: 'Pen', cost: '50', stock: '', imageUrl: ''), isEmpty);
    expect(validateRewardItem(name: 'P', cost: '0', stock: '-1', imageUrl: 'http://x').keys, containsAll(['name', 'cost', 'stock', 'image']));
    expect(validateAdjustment('25', 'Helped at the fair'), isNull);
    expect(validateAdjustment('0', 'reason'), isNotNull);
    expect(validateAdjustment('20000', 'reason'), isNotNull);
    expect(validateAdjustment('5', 'no'), isNotNull);
    expect(isLikelyReviewLink('https://g.page/r/abc/review'), isTrue);
    expect(isLikelyReviewLink('https://search.google.com/local/writereview?placeid=x'), isTrue);
    expect(isLikelyReviewLink('http://g.page/r/abc'), isFalse);
    expect(isLikelyReviewLink('https://example.com'), isFalse);
  });

  test('student filter: search name / batch, batch only', () {
    const a = StudentPick(id: '1', name: 'Asha', batchIds: ['b1'], batchNames: ['Maths 10']);
    const b = StudentPick(id: '2', name: 'Bala', email: 'bala@x.com', batchIds: ['b2'], batchNames: ['Science 9']);
    expect(filterPicks([a, b], '', ''), [a, b]);
    expect(filterPicks([a, b], 'sci', ''), [b]);
    expect(filterPicks([a, b], 'BALA@', ''), [b]);
    expect(filterPicks([a, b], '', 'b1'), [a]);
    expect(filterPicks([a, b], 'asha', 'b2'), isEmpty);
  });

  test('referral + review messages carry the code / link', () {
    expect(referralShareMessage('AB12CD'), contains('ref=AB12CD'));
    expect(reviewRequestMessage('Asha Kumar', 'https://g.page/r/x/review'), allOf(contains('Asha'), contains('https://g.page/r/x/review')));
  });

  group('home widget payload', () {
    final now = DateTime.utc(2026, 10, 6, 5); // 10:30 IST
    test('classes, homework, fee due, streak', () {
      final p = widgetPayload(
        role: 'student',
        name: 'Asha',
        now: now,
        classes: ['4:00 PM  Maths', '5:30 PM  Science', '6:30 PM  English', '7:30 PM  Tamil'],
        homework: const [WidgetHomework('Algebra ex 3', dueToday: true), WidgetHomework('Essay', dueToday: false)],
        feeDuePaise: 150000,
        streak: 5,
      );
      expect(p['svr_base'], 'svrtuition://student');
      expect(p['svr_classes'], '4:00 PM  Maths\n5:30 PM  Science\n6:30 PM  English\n+1 more');
      expect(p['svr_homework'], 'Today: Algebra ex 3\nTomorrow: Essay');
      expect(p['svr_homework_count'], '1 due today');
      expect(p['svr_fee'], contains('fee due'));
      expect(p['svr_fee_due'], '1');
      expect(p['svr_streak'], '🔥 5');
      expect(p['svr_date'], '2026-10-06');
      expect(p['svr_signed_in'], '1');
    });

    test('holiday, nothing due, paid, no streak data', () {
      final p = widgetPayload(role: 'parent', name: '', now: now, classes: const ['x'], holiday: 'Diwali', homework: const [], feeDuePaise: 0);
      expect(p['svr_classes'], 'Holiday: Diwali');
      expect(p['svr_homework'], 'No homework due today or tomorrow');
      expect(p['svr_homework_count'], '0');
      expect(p['svr_fee'], 'Fees paid ✓');
      expect(p['svr_streak'], '');
      expect(p['svr_base'], 'svrtuition://parent');
    });

    test('payment under verification', () {
      expect(widgetPayload(role: 'student', name: 'A', now: now, classes: const [], homework: const [], feeDuePaise: 0, feeVerifying: true)['svr_fee'], 'Payment being verified');
    });
  });

  group('PDF builders (Helvetica fallback, no network)', () {
    const assets = PdfAssets();
    test('ID cards: sheet and single', () async {
      final cards = [for (var i = 0; i < 12; i++) IdCardData(id: '0000000$i-aaaa-bbbb-cccc-dddddddddddd', name: 'Student With A Rather Long Name $i', batch: 'Class 10 Maths', phone: '9876543210')];
      final sheet = await buildIdCardsPdf(cards, assets, sheet: true, validity: 'Valid till May 2027');
      final single = await buildIdCardsPdf(cards.take(2).toList(), assets, sheet: false, validity: 'Valid till May 2027');
      expect(String.fromCharCodes(sheet.take(5)), '%PDF-');
      expect(String.fromCharCodes(single.take(5)), '%PDF-');
      // A broken photo must fall back to initials, not throw.
      final bad = await buildIdCardsPdf([cards.first.withPhoto(Uint8List.fromList([1, 2, 3]))], assets, sheet: false, validity: 'x');
      expect(bad.length, greaterThan(500));
    });

    test('certificates', () async {
      final bytes = await buildCertificatesPdf(const [
        CertificateData(number: 'SVR-2026-00001', name: 'Asha Kumar Ravi', type: 'topper', title: 'Topper of the batch', issuedOn: '6 Oct 2026', verifyUrl: 'https://svr-tuition.vercel.app/verify/SVR-2026-00001', description: 'Scored 98% in the final test'),
      ], assets);
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    });
  });
}
