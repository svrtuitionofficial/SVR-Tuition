import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestTransformBuilder;

const _page = 1000;

/// Every row of an ordered query. PostgREST caps one response at 1000 rows, so a bare select of a
/// growing table (students, enrollments) silently truncated; below 1000 rows this is still one round trip.
Future<List<Map<String, dynamic>>> selectAll(PostgrestTransformBuilder<List<Map<String, dynamic>>> Function(int from, int to) page, {int cap = 20000}) async {
  final rows = <Map<String, dynamic>>[];
  for (var from = 0; from < cap; from += _page) {
    final data = await page(from, from + _page - 1);
    rows.addAll(data);
    if (data.length < _page) break;
  }
  return rows;
}

/// `.in()` id lists split at 200 so the request URL stays well under proxy limits.
Iterable<List<String>> idChunks(List<String> ids, [int size = 200]) sync* {
  for (var i = 0; i < ids.length; i += size) {
    yield ids.sublist(i, i + size > ids.length ? ids.length : i + size);
  }
}
