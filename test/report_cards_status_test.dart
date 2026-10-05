import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/screens/shared/report_cards_screen.dart';

void main() {
  final roster = RcRoster.fromJson({
    'students': [
      {'id': 'a', 'name': 'Asha'},
      {'id': 'b', 'name': 'Bala'},
      {'id': 'c', 'name': 'Chitra'},
      {'id': 'd', 'name': ''},
    ],
    'whatsapp': [
      {'studentId': 'a', 'phone': '98765 43210', 'contactName': 'Ravi', 'relation': 'Father', 'sent': false},
      {'studentId': 'a', 'phone': '+91 9000000001', 'contactName': 'Asha', 'relation': 'Student', 'sent': false},
      {'studentId': 'b', 'phone': '9123456789', 'contactName': 'Mala', 'relation': 'Mother', 'sent': true},
    ],
    'emailed': 1,
    'emailedIds': ['c'],
  });

  test('roster parses names, targets and emailed ids', () {
    expect(roster.students.map((s) => s.name), ['Asha', 'Bala', 'Chitra', 'Student']);
    expect(roster.targets['a']!.length, 2);
    expect(roster.queue, 3);
    expect(roster.emailedIds, {'c'});
  });

  test('statuses merge send history, roster flags and local WhatsApp hand-offs', () {
    final st = buildRcStatuses(roster, [
      {'student_id': 'a', 'channel': 'email', 'status': 'failed', 'error': 'Mailbox full', 'sent_at': '2026-10-02T10:00:00Z'},
      {'student_id': 'a', 'channel': 'whatsapp', 'status': 'sent', 'recipient': '919876543210'},
      {'student_id': 'b', 'channel': 'email', 'status': 'sent', 'recipient': 'mala@x.com', 'sent_at': '2026-10-01T09:00:00Z'},
      {'student_id': 'b', 'channel': 'email', 'status': 'failed', 'error': 'old failure'},
      {'student_id': 'd', 'channel': 'email', 'status': 'skipped', 'error': ''},
    ], sentHere: {'a|+91 9000000001'});

    expect(st['a']!.emailed, isFalse);
    expect(st['a']!.emailProblem, 'Mailbox full');
    expect((st['a']!.waSent, st['a']!.waTotal, st['a']!.waDone), (2, 2, true)); // last-10-digit match + local hand-off
    expect(st['b']!.emailed, isTrue);
    expect(st['b']!.emailedTo, 'mala@x.com');
    expect(st['b']!.emailProblem, isNull); // emailed wins over an older failure
    expect(st['c']!.emailed, isTrue); // from roster emailedIds
    expect(st['d']!.emailProblem, 'No email address on file');
    expect(st['d']!.noContact, isTrue);

    final counts = rcFilterCounts(roster.students, st);
    expect(counts[RcFilter.all], 4);
    expect(counts[RcFilter.emailed], 2);
    expect(counts[RcFilter.failed], 2);
    expect(counts[RcFilter.noContact], 2);
    expect(counts[RcFilter.pending], 1); // d: nothing sent anywhere
    expect(filterRcStudents(roster.students, st, RcFilter.all, 'ch').map((s) => s.id), ['c']);
    expect(filterRcStudents(roster.students, st, RcFilter.failed, '').map((s) => s.id), ['a', 'd']);
  });

  test('fixReportCardLink swaps a localhost origin for the API origin and keeps the token', () {
    expect(
      fixReportCardLink('http://localhost:3000/api/report-cards/pdf?token=abc.def', 'https://svr-tuition.vercel.app'),
      'https://svr-tuition.vercel.app/api/report-cards/pdf?token=abc.def',
    );
    expect(fixReportCardLink('https://svr.example/api/report-cards/pdf?token=t', 'https://svr-tuition.vercel.app'), 'https://svr.example/api/report-cards/pdf?token=t');
    expect(fixReportCardLink('', 'https://x'), '');
    expect(ReportCardSummary.fromJson({'link': 'http://127.0.0.1:3000/api/report-cards/pdf?token=z'}).link, startsWith('https://'));
  });
}
