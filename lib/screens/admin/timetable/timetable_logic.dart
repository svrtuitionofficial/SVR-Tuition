/// Weekly timetable + clash detection (pure; unit-tested in test/timetable_logic_test.dart).
/// Built from `batches.schedule` `{days: ['monday', ...], time: 'HH:mm-HH:mm'}` (see batches_screen.dart).
library;

import '../batches_screen.dart' show kWeekdays, parseBatchSchedule;

class TtBatch {
  final String id, name, subject;
  final Set<String> days;
  final String start, end; // HH:mm or ''
  final String? roomId;
  final List<String> tutorIds;
  final int students; // active enrollments
  final int? capacity; // batches.capacity
  const TtBatch({
    required this.id,
    required this.name,
    this.subject = '',
    this.days = const {},
    this.start = '',
    this.end = '',
    this.roomId,
    this.tutorIds = const [],
    this.students = 0,
    this.capacity,
  });

  factory TtBatch.fromRow(Map<String, dynamic> row, {List<String> tutorIds = const [], int students = 0}) {
    final s = parseBatchSchedule(row['schedule']);
    return TtBatch(
      id: '${row['id']}',
      name: '${row['name'] ?? 'Batch'}',
      subject: '${row['subject'] ?? ''}',
      days: s.days,
      start: s.start,
      end: s.end,
      roomId: row['room_id'] as String?,
      tutorIds: tutorIds,
      students: students,
      capacity: (row['capacity'] as num?)?.toInt(),
    );
  }

  bool get scheduled => days.isNotEmpty && hhmmToMin(start) != null;

  TtBatch copyWith({Set<String>? days, String? start, String? end, String? roomId, bool clearRoom = false}) => TtBatch(
        id: id,
        name: name,
        subject: subject,
        days: days ?? this.days,
        start: start ?? this.start,
        end: end ?? this.end,
        roomId: clearRoom ? null : (roomId ?? this.roomId),
        tutorIds: tutorIds,
        students: students,
        capacity: capacity,
      );
}

/// A batch's class on one weekday. [assumedEnd]: no end time saved, so 60 minutes is assumed.
class TtSlot {
  final TtBatch batch;
  final String day;
  final int startMin, endMin;
  final bool assumedEnd;
  const TtSlot(this.batch, this.day, this.startMin, this.endMin, {this.assumedEnd = false});
}

int? hhmmToMin(String t) {
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(t.trim());
  if (m == null) return null;
  final h = int.parse(m[1]!), mi = int.parse(m[2]!);
  if (h > 23 || mi > 59) return null;
  return h * 60 + mi;
}

String minToHhmm(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

/// 16:00 → "4:00 pm".
String minTo12h(int m) {
  final h = m ~/ 60, mi = m % 60;
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '$h12:${mi.toString().padLeft(2, '0')} ${h < 12 ? 'am' : 'pm'}';
}

const assumedClassMinutes = 60;

/// Every weekly class, sorted by day then start.
List<TtSlot> slotsOf(Iterable<TtBatch> batches) {
  final out = <TtSlot>[];
  for (final b in batches) {
    final s = hhmmToMin(b.start);
    if (s == null) continue;
    final e = hhmmToMin(b.end);
    final assumed = e == null || e <= s;
    for (final d in b.days) {
      out.add(TtSlot(b, d, s, assumed ? s + assumedClassMinutes : e, assumedEnd: assumed));
    }
  }
  out.sort((a, b) {
    final d = kWeekdays.indexOf(a.day).compareTo(kWeekdays.indexOf(b.day));
    return d != 0 ? d : (a.startMin != b.startMin ? a.startMin.compareTo(b.startMin) : a.batch.name.compareTo(b.batch.name));
  });
  return out;
}

enum ClashKind { tutor, room, capacity }

class Clash {
  final ClashKind kind;
  final String? day;
  final List<String> batchIds;
  final String? tutorId;
  final String? roomId;
  final int? startMin, endMin;
  const Clash(this.kind, this.batchIds, {this.day, this.tutorId, this.roomId, this.startMin, this.endMin});

  String get key => '${kind.name}|$day|${batchIds.join(',')}|$tutorId|$roomId';
}

bool _overlap(TtSlot a, TtSlot b) => a.startMin < b.endMin && b.startMin < a.endMin;

/// Same tutor in two batches at overlapping times, two batches in one room at overlapping times, and batches with
/// more active students than their room holds. [roomCapacity]: room id → seats (null = unknown).
List<Clash> detectClashes(Iterable<TtBatch> batches, {Map<String, int?> roomCapacity = const {}}) {
  final slots = slotsOf(batches);
  final out = <String, Clash>{};
  for (var i = 0; i < slots.length; i++) {
    for (var j = i + 1; j < slots.length; j++) {
      final a = slots[i], b = slots[j];
      if (a.day != b.day) break; // sorted by day
      if (a.batch.id == b.batch.id || !_overlap(a, b)) continue;
      final ids = [a.batch.id, b.batch.id]..sort();
      final s = a.startMin > b.startMin ? a.startMin : b.startMin;
      final e = a.endMin < b.endMin ? a.endMin : b.endMin;
      for (final t in a.batch.tutorIds.where(b.batch.tutorIds.contains)) {
        final c = Clash(ClashKind.tutor, ids, day: a.day, tutorId: t, startMin: s, endMin: e);
        out[c.key] = c;
      }
      if (a.batch.roomId != null && a.batch.roomId == b.batch.roomId) {
        final c = Clash(ClashKind.room, ids, day: a.day, roomId: a.batch.roomId, startMin: s, endMin: e);
        out[c.key] = c;
      }
    }
  }
  for (final b in batches) {
    final cap = b.roomId == null ? null : roomCapacity[b.roomId];
    if (cap != null && b.students > cap) {
      final c = Clash(ClashKind.capacity, [b.id], roomId: b.roomId);
      out[c.key] = c;
    }
  }
  final list = out.values.toList()
    ..sort((x, y) {
      final k = x.kind.index.compareTo(y.kind.index);
      if (k != 0) return k;
      final d = kWeekdays.indexOf(x.day ?? '').compareTo(kWeekdays.indexOf(y.day ?? ''));
      return d != 0 ? d : (x.startMin ?? 0).compareTo(y.startMin ?? 0);
    });
  return list;
}

/// Side-by-side lanes for overlapping classes on one day (tablet grid). Returns lane index per slot and lane count.
({List<int> lane, int lanes}) assignLanes(List<TtSlot> daySlots) {
  final ends = <int>[];
  final lane = <int>[];
  for (final s in daySlots) {
    var l = ends.indexWhere((end) => end <= s.startMin);
    if (l < 0) {
      ends.add(s.endMin);
      l = ends.length - 1;
    } else {
      ends[l] = s.endMin;
    }
    lane.add(l);
  }
  return (lane: lane, lanes: ends.isEmpty ? 1 : ends.length);
}

/// Today's weekday key (`monday` …) for a DateTime.
String weekdayKey(DateTime d) => kWeekdays[d.weekday - 1];
