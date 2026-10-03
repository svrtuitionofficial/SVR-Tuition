import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/screens/admin/capacity_screen.dart';

CapacityBatch _b(String id, {Object? schedule, int? capacity = 30, int enrolled = 0}) =>
    CapacityBatch.fromRow({'id': id, 'name': id, 'subject': 'Maths', 'capacity': capacity, 'schedule': schedule}, enrolled);

void main() {
  test('parses days in any common spelling', () {
    expect([for (final d in ['monday', 'Mon', 'TUE', ' sunday ', 'wed.']) parseScheduleDay(d)], [0, 0, 1, 6, 2]);
    expect(parseScheduleDay('xyz'), isNull);
    expect(parseScheduleDay('mo'), isNull);
    expect(parseScheduleDay(null), isNull);
  });

  test('parses the start hour of a schedule time', () {
    expect(parseScheduleStartHour('16:00-17:30'), 16);
    expect(parseScheduleStartHour('7:30 - 9:00'), 7);
    expect(parseScheduleStartHour('4:30 PM - 6 PM'), 16);
    expect(parseScheduleStartHour('4pm'), 16);
    expect(parseScheduleStartHour('12 am'), 0);
    expect(parseScheduleStartHour('12:15 p.m.'), 12);
    expect(parseScheduleStartHour('Batch 2 at 18:00'), 18); // a bare number is not a time
    expect(parseScheduleStartHour('evening'), isNull);
    expect(parseScheduleStartHour('25:00'), isNull);
    expect(parseScheduleStartHour(''), isNull);
    expect(parseScheduleStartHour(42), isNull);
  });

  test('hour labels', () {
    expect([capacityHourLabel(0), capacityHourLabel(9), capacityHourLabel(12), capacityHourLabel(16), capacityHourLabel(null)], ['12 AM', '9 AM', '12 PM', '4 PM', 'Unscheduled']);
  });

  test('capacity defaults to 30 when missing or non-positive', () {
    expect(_b('a', capacity: null).capacity, 30);
    expect(_b('a', capacity: 0).capacity, 30);
    expect(_b('a', capacity: 12).capacity, 12);
  });

  test('buckets batches by hour x weekday, Unscheduled last, no-day batches aside', () {
    final batches = [
      _b('a', schedule: {'days': ['monday', 'wednesday'], 'time': '16:00-17:30'}, enrolled: 27),
      _b('b', schedule: {'days': ['monday'], 'time': '16:45-18:00'}, capacity: 20, enrolled: 5),
      _b('c', schedule: {'days': ['friday'], 'time': '7:00-8:00'}, enrolled: 3),
      _b('d', schedule: {'days': ['saturday'], 'time': 'after school'}, enrolled: 10),
      _b('e', schedule: {'days': [], 'time': ''}, enrolled: 1),
      _b('f', enrolled: 2),
    ];
    final g = buildCapacityGrid(batches);
    expect(g.rows, [7, 16, null]);
    expect(g.at(16, 0).map((b) => b.id), ['a', 'b']);
    expect(g.at(16, 2).map((b) => b.id), ['a']);
    expect(g.at(7, 4).map((b) => b.id), ['c']);
    expect(g.at(null, 5).map((b) => b.id), ['d']);
    expect(g.at(16, 6), isEmpty);
    expect(g.unplaced.map((b) => b.id), ['e', 'f']);
    final t = capacityTotals(g.at(16, 0));
    expect((t.enrolled, t.capacity), (32, 50));
    expect(t.fill, closeTo(0.64, 1e-9));
    expect(capacityTotals(const []).fill, 0);
  });

  test('ranks over 90% (fullest first) and under 40% (emptiest first)', () {
    final r = rankCapacity([_b('full', enrolled: 30), _b('over', enrolled: 33), _b('mid', enrolled: 15), _b('low', enrolled: 11), _b('empty')]);
    expect(r.over.map((b) => b.id), ['over', 'full']);
    expect(r.under.map((b) => b.id), ['empty', 'low']);
  });

  test('cache round trip', () {
    final b = _b('a', schedule: {'days': ['tue', 'thu'], 'time': '5 pm'}, enrolled: 9);
    final back = CapacityBatch.fromJson(b.toJson());
    expect((back.id, back.capacity, back.enrolled, back.hour), ('a', 30, 9, 17));
    expect(back.days, [1, 3]);
  });
}
