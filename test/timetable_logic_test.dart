import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/holidays.dart';
import 'package:svr_tuition/screens/admin/timetable/timetable_logic.dart';

TtBatch b(String id, Set<String> days, String start, String end, {List<String> tutors = const [], String? room, int students = 0}) =>
    TtBatch(id: id, name: 'Batch $id', days: days, start: start, end: end, tutorIds: tutors, roomId: room, students: students);

void main() {
  test('same tutor at overlapping times on the same day is a clash; touching times are not', () {
    final clashes = detectClashes([
      b('a', {'monday', 'wednesday'}, '16:00', '17:30', tutors: ['t1']),
      b('b', {'monday'}, '17:00', '18:00', tutors: ['t1', 't2']),
      b('c', {'wednesday'}, '17:30', '18:30', tutors: ['t1']), // starts when a ends
      b('d', {'tuesday'}, '16:00', '17:00', tutors: ['t1']),
    ]);
    expect(clashes.length, 1);
    final c = clashes.single;
    expect(c.kind, ClashKind.tutor);
    expect(c.day, 'monday');
    expect(c.batchIds, ['a', 'b']);
    expect(c.tutorId, 't1');
    expect((c.startMin, c.endMin), (17 * 60, 17 * 60 + 30));
  });

  test('room overlap and over-capacity', () {
    final clashes = detectClashes([
      b('a', {'friday'}, '10:00', '11:00', room: 'r1', students: 12),
      b('b', {'friday'}, '10:30', '', room: 'r1'), // no end → 60 min assumed
      b('c', {'friday'}, '10:00', '11:00', room: 'r2', students: 5),
    ], roomCapacity: {'r1': 10, 'r2': null});
    expect(clashes.map((c) => c.kind), [ClashKind.room, ClashKind.capacity]);
    expect(clashes.last.batchIds, ['a']);
  });

  test('unscheduled batches are ignored; slots sorted by day then time', () {
    final slots = slotsOf([
      b('x', {'tuesday', 'monday'}, '18:00', '19:00'),
      b('y', {'monday'}, '07:00', '08:00'),
      b('z', {}, '07:00', '08:00'),
      b('w', {'monday'}, 'soon', ''),
    ]);
    expect(slots.map((s) => '${s.day}:${s.batch.id}'), ['monday:y', 'monday:x', 'tuesday:x']);
  });

  test('lanes: overlapping classes sit side by side, later ones reuse free lanes', () {
    final slots = slotsOf([
      b('a', {'monday'}, '16:00', '17:00'),
      b('b', {'monday'}, '16:30', '17:30'),
      b('c', {'monday'}, '17:00', '18:00'),
    ]);
    final l = assignLanes(slots);
    expect(l.lane, [0, 1, 0]);
    expect(l.lanes, 2);
  });

  test('time helpers', () {
    expect(hhmmToMin('7:05'), 425);
    expect(hhmmToMin('25:00'), isNull);
    expect(minToHhmm(425), '07:05');
    expect(minTo12h(0), '12:00 am');
    expect(minTo12h(13 * 60 + 5), '1:05 pm');
  });

  test('holidays: centre-wide wins, batch holidays only close their batches', () {
    final list = [
      Holiday.fromJson({'id': '1', 'date': '2026-10-20', 'name': 'Exam break', 'applies_to': 'batches', 'batch_ids': ['b1']}),
      Holiday.fromJson({'id': '2', 'date': '2026-10-21', 'name': 'Diwali', 'applies_to': 'all', 'batch_ids': []}),
    ];
    expect(holidayFor(list, '2026-10-20', 'b1')!.name, 'Exam break');
    expect(holidayFor(list, '2026-10-20', 'b2'), isNull);
    expect(holidayFor(list, '2026-10-20', null), isNull);
    expect(holidayFor(list, '2026-10-21', 'b2')!.name, 'Diwali');
    expect(list.last.centreWide, isTrue);
  });
}
