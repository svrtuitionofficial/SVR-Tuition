import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/screens/tutor/dashboard_screen.dart';

int m(int h, [int min = 0]) => h * 60 + min;

void main() {
  test('schedule times parse to minutes since midnight', () {
    expect(parseScheduleSlot('5:00 PM'), (start: m(17), end: null));
    expect(parseScheduleSlot('17:00'), (start: m(17), end: null));
    expect(parseScheduleSlot('5-6 PM'), (start: m(17), end: m(18)));
    expect(parseScheduleSlot('4:30 PM - 5:30 PM'), (start: m(16, 30), end: m(17, 30)));
    expect(parseScheduleSlot('6:00 AM – 7:30 AM'), (start: m(6), end: m(7, 30)));
    expect(parseScheduleSlot('11-1 PM'), (start: m(11), end: m(13))); // borrowed PM would run backwards
    expect(parseScheduleSlot('11 AM - 1'), (start: m(11), end: m(13)));
    expect(parseScheduleSlot('12 AM'), (start: 0, end: null));
    expect(parseScheduleSlot('7.15 p.m.'), (start: m(19, 15), end: null));
  });

  test('unparseable times return null', () {
    for (final s in ['Time TBD', '', 'Evenings', '5-6', '13 PM', '25:00', '5:75 PM']) {
      expect(parseScheduleSlot(s), isNull, reason: s);
    }
  });

  test('classes sort by start time, TBD last in original order', () {
    final order = orderBySchedule(['TBD-a', '5:00 PM', 'TBD-b', '7:30 AM', '17:30'], (s) => s).map((r) => r.item).toList();
    expect(order, ['7:30 AM', '5:00 PM', '17:30', 'TBD-a', 'TBD-b']);
  });

  test('states follow IST now; only the first upcoming class is next', () {
    final slots = [(start: m(9), end: m(10)), (start: m(16), end: null), (start: m(17), end: m(18)), (start: m(19), end: null), null];
    expect(classStates(slots, m(16, 30)), [ClassState.done, ClassState.now, ClassState.next, ClassState.later, ClassState.tbd]);
    expect(classStates(slots, m(17)), [ClassState.done, ClassState.done, ClassState.now, ClassState.next, ClassState.tbd]); // no end = 60 min
    expect(classStates(slots, m(23)), [ClassState.done, ClassState.done, ClassState.done, ClassState.done, ClassState.tbd]);
  });
}
