import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/screens/ops/ops_logic.dart';

Lead _lead(String id, String status, {String source = 'walk_in', DateTime? created, DateTime? converted, DateTime? followUp}) =>
    Lead(id: id, name: 'L$id', status: status, source: source, createdAt: created, convertedAt: converted, nextFollowUpAt: followUp);

void main() {
  group('renderTemplate (mirrors the server)', () {
    test('fills, falls back and leaves unknown braces', () {
      expect(
        renderTemplate('Dear {parent}, {Student} owes {amount} for {month}. {foo}', {'parent': 'Ravi', 'student': 'Anu', 'month': 'October 2026'}),
        'Dear Ravi, Anu owes the fee for October 2026. {foo}',
      );
      expect(renderTemplate('{batch}', {'batch': '  X  '}), 'X');
    });
    test('lists used placeholders', () => expect(usedPlaceholders(['{student} {x}', '{AMOUNT}']), {'student', 'amount'}));
  });

  group('funnelStats', () {
    final t0 = DateTime.utc(2026, 9, 1);
    final leads = [
      _lead('1', 'new', source: 'website', created: t0),
      _lead('2', 'joined', source: 'website', created: t0, converted: t0.add(const Duration(days: 4))),
      _lead('3', 'joined', source: 'referral', created: t0, converted: t0.add(const Duration(days: 2))),
      _lead('4', 'lost', source: 'referral', created: t0),
    ];
    final s = funnelStats(leads);
    test('counts stages, conversion and days to join', () {
      expect(s.total, 4);
      expect(s.joined, 2);
      expect(s.open, 1);
      expect(s.byStage['lost'], 1);
      expect(s.conversion, 50);
      expect(s.avgDaysToConvert, 3);
    });
    test('groups by source', () {
      expect(s.bySource['website'], (leads: 2, joined: 1));
      expect(s.bySource['referral'], (leads: 2, joined: 1));
    });
    test('empty is safe', () {
      final e = funnelStats(const []);
      expect(e.conversion, 0);
      expect(e.avgDaysToConvert, isNull);
    });
  });

  test('dueFollowUps: open leads due before the end of the IST day, oldest first', () {
    final now = DateTime.utc(2026, 10, 6, 6); // 11:30 IST
    final leads = [
      _lead('a', 'new', followUp: DateTime.utc(2026, 10, 6, 17)), // 22:30 IST today
      _lead('b', 'contacted', followUp: DateTime.utc(2026, 10, 5, 3)), // overdue
      _lead('c', 'new', followUp: DateTime.utc(2026, 10, 6, 19)), // 00:30 IST tomorrow
      _lead('d', 'joined', followUp: DateTime.utc(2026, 10, 5)),
    ];
    expect(dueFollowUps(leads, now).map((l) => l.id), ['b', 'a']);
  });

  test('Lead.matches searches name, parent, area and phone digits', () {
    const l = Lead(id: '1', name: 'Anu Ravi', parentName: 'Ravi Kumar', parentPhone: '9876543210', area: 'Anna Nagar');
    expect(l.matches('kumar'), isTrue);
    expect(l.matches('543'), isTrue);
    expect(l.matches('nagar'), isTrue);
    expect(l.matches('12'), isFalse);
    expect(l.contactPhone, '9876543210');
  });

  test('normalizeIndianMobile', () {
    expect(normalizeIndianMobile('+91 98765-43210'), '9876543210');
    expect(normalizeIndianMobile('09876543210'), '9876543210');
    expect(normalizeIndianMobile('919876543210'), '9876543210');
    expect(normalizeIndianMobile('5876543210'), isNull);
    expect(normalizeIndianMobile(''), isNull);
  });

  test('generatePassword is long enough and avoids look-alikes', () {
    final p = generatePassword(Random(1));
    expect(p.length, greaterThanOrEqualTo(10));
    expect(p.contains(RegExp(r'[0O1lI]')), isFalse);
    expect(RegExp(r'^Svr@[A-Za-z]{5}[2-9]{4}$').hasMatch(p), isTrue);
  });

  test('enquiryLink encodes the referral code', () {
    expect(enquiryLink('https://x.app/'), 'https://x.app/enquire');
    expect(enquiryLink('https://x.app', ref: 'AB 12'), 'https://x.app/enquire?ref=AB+12');
  });

  test('istInstant converts IST wall time whatever the phone zone', () {
    expect(istInstant('2026-10-06', '17:30'), DateTime.utc(2026, 10, 6, 12));
    expect(istInstant('2026-10-06', '25:00'), isNull);
    expect(istInstant(null, '10:00'), isNull);
    expect(formatIstShort(DateTime.utc(2026, 10, 6, 12)), 'Tue 6 Oct, 5:30 pm');
  });

  test('meeting links', () {
    expect(cleanMeetingUrl(' https://meet.google.com/abc-defg-hij '), 'https://meet.google.com/abc-defg-hij');
    expect(cleanMeetingUrl('http://zoom.us/j/1'), isNull);
    expect(cleanMeetingUrl('javascript:alert(1)'), isNull);
    expect(cleanMeetingUrl('https://meet.jit.si/a b'), isNull);
    expect(meetingProvider('https://us02web.zoom.us/j/1'), 'Zoom');
    expect(meetingProvider('https://meet.jit.si/svr'), 'Jitsi');
  });

  test('joins → attendance', () {
    final joins = firstJoins([
      {'student_id': 's1', 'joined_at': '2026-10-06T10:05:00Z'},
      {'student_id': 's1', 'joined_at': '2026-10-06T10:01:00Z'},
      {'student_id': 's2', 'joined_at': 'bad'},
    ]);
    expect(joins, {'s1': DateTime.utc(2026, 10, 6, 10, 1)});
    expect(attendanceFromJoins(['s1', 's2'], joins.keys.toSet()), {'s1': 'present', 's2': 'absent'});
  });
}
