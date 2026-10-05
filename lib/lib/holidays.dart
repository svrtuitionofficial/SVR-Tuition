/// Centre holidays (public.holidays, 20261006_admin_control.sql) for attendance and timetables.
///
/// Holidays are also mirrored into `tuition_timings.is_holiday` by a database trigger, so screens that already read
/// timings show them. Attendance should call [isHoliday] (or [holidayOn] for the name) before marking a register:
///   `final h = await holidayOn(date, batchId: batchId); if (h != null) { /* show "Holiday: ${h.name}" */ }`
library;

import '../core/supabase.dart';
import '../ui/setup_needed.dart' show isMissingSchema;

class Holiday {
  final String id;
  final String date; // yyyy-MM-dd
  final String name;
  /// Empty = the whole centre.
  final List<String> batchIds;
  final String? notifiedAt;
  const Holiday({required this.id, required this.date, required this.name, this.batchIds = const [], this.notifiedAt});

  bool get centreWide => batchIds.isEmpty;

  factory Holiday.fromJson(Map<String, dynamic> j) => Holiday(
        id: '${j['id']}',
        date: '${j['date']}',
        name: '${j['name'] ?? 'Holiday'}',
        batchIds: j['applies_to'] == 'batches' && j['batch_ids'] is List ? [for (final b in j['batch_ids'] as List) '$b'] : const [],
        notifiedAt: j['notified_at'] as String?,
      );
}

/// Whether [h] closes [batchId] (null = the centre as a whole) on [date].
bool holidayApplies(Holiday h, String date, String? batchId) => h.date == date && (h.centreWide || (batchId != null && h.batchIds.contains(batchId)));

/// The holiday in [list] that closes [batchId] on [date]; a centre-wide one wins.
Holiday? holidayFor(List<Holiday> list, String date, String? batchId) {
  final hits = list.where((h) => holidayApplies(h, date, batchId)).toList();
  return hits.where((h) => h.centreWide).firstOrNull ?? hits.firstOrNull;
}

/// The holiday closing [batchId] (or the centre) on [date], from `holidays`, else a holiday set directly in Daily
/// Timings (`tuition_timings.is_holiday`). Null on a normal day, before the migration runs, or offline.
Future<Holiday?> holidayOn(String date, {String? batchId}) async {
  try {
    final rows = await supabase.from('holidays').select('id, date, name, applies_to, batch_ids, notified_at').eq('date', date).limit(20);
    final h = holidayFor([for (final r in rows) Holiday.fromJson(r)], date, batchId);
    if (h != null) return h;
  } catch (e) {
    if (!isMissingSchema(e)) return null;
  }
  try {
    var q = supabase.from('tuition_timings').select('id, batch_id, holiday_reason').eq('date', date).eq('is_holiday', true);
    q = batchId == null ? q.isFilter('batch_id', null) : q.or('batch_id.is.null,batch_id.eq.$batchId');
    final rows = await q.limit(2);
    if (rows.isEmpty) return null;
    final r = rows.firstWhere((x) => x['batch_id'] == null, orElse: () => rows.first);
    return Holiday(id: '${r['id']}', date: date, name: '${r['holiday_reason'] ?? 'Holiday'}', batchIds: r['batch_id'] == null ? const [] : ['${r['batch_id']}']);
  } catch (_) {
    return null;
  }
}

/// True when [date] (yyyy-MM-dd) is a holiday for [batchId] (null = centre-wide only).
Future<bool> isHoliday(String date, [String? batchId]) async => (await holidayOn(date, batchId: batchId)) != null;
