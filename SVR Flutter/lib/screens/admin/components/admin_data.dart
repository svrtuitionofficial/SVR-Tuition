import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../../core/supabase.dart';

/// Search text safe inside a PostgREST `or=(…ilike.%term%…)` filter: the grammar's reserved characters
/// (`,` `(` `)` `"` `\`) and the wildcards (`%` `*`) are dropped, whitespace collapsed.
String ilikeTerm(String input) => input.replaceAll(RegExp(r'[%*,()"\\]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

/// PostgREST `or=` filter matching a person by name, email or phone. Students also match on their parents'
/// names and numbers (kept on the student profile), so a call from an unknown number finds the child.
/// [term] must come from [ilikeTerm].
String profileSearchOr(String role, String term) => [
  for (final col in ['full_name', 'email', 'phone', if (role == 'student') ...['father_name', 'father_phone', 'mother_name', 'mother_phone']]) '$col.ilike.%$term%',
].join(',');

/// Batches by name or standard. [term] must come from [ilikeTerm].
String batchSearchOr(String term) => [for (final col in const ['name', 'subject']) '$col.ilike.%$term%'].join(',');

/// Column not deployed yet (e.g. `attendance.late_minutes` before its migration): 42703 / PGRST204.
bool isMissingColumn(Object e, String column) =>
    e is PostgrestException &&
    (e.code == '42703' || e.code == 'PGRST204' || (e.message.contains(column) && (e.message.contains('does not exist') || e.message.contains('schema cache'))));

/// Table not deployed yet: PGRST205 (PostgREST ≥ 12) or Postgres' 42P01.
bool isMissingTable(Object e) =>
    e is PostgrestException &&
    (e.code == '42P01' ||
        e.code == 'PGRST205' ||
        e.message.contains('Could not find the table') ||
        (e.message.contains('relation') && e.message.contains('does not exist')));

/// Runs [query] with `', <column>'` to append to its select list; once the column turns out to be missing it
/// runs again with `''`, so a screen keeps working before the migration that adds [column].
Future<T> withOptionalColumn<T>(String column, Future<T> Function(String extra) query) async {
  try {
    return await query(', $column');
  } catch (e) {
    if (!isMissingColumn(e, column)) rethrow;
    return query('');
  }
}

/// Optional dashboard figure: any failure (missing table, RLS, offline) reads as "not available" instead of
/// failing the whole board.
Future<T?> optional<T>(Future<T> f) => f.then<T?>((v) => v, onError: (Object _) => null);

/// RPC not deployed yet: PGRST202 (not in PostgREST's schema cache) or Postgres' 42883.
bool isMissingFunction(Object e) =>
    e is PostgrestException && (e.code == 'PGRST202' || e.code == '42883' || e.message.contains('Could not find the function'));

/// One status row of `payment_totals()`: how many payments and their sum in paise.
typedef PaymentTotal = ({int count, int amount});

int _int(Object? v) => v is num ? v.round() : (num.tryParse('${v ?? ''}')?.round() ?? 0);

/// `payment_totals()` rows → status → (count, paise). Tolerates numerics sent as strings.
Map<String, PaymentTotal> parsePaymentTotals(Object? rows) => {
  for (final r in rows is List ? rows : const [])
    if (r is Map && r['status'] != null) '${r['status']}': (count: _int(r['count']), amount: _int(r['amount'])),
};

/// Fee totals per status summed by Postgres (`public.payment_totals`, admin only): [from] / [to] are IST days
/// on `created_at`, both inclusive, null = no bound. Null when the function is not available, so the caller
/// keeps its own query.
Future<Map<String, PaymentTotal>?> loadPaymentTotals({String? from, String? to}) async {
  try {
    return parsePaymentTotals(await supabase.rpc('payment_totals', params: {'p_from': from, 'p_to': to}));
  } catch (_) {
    return null;
  }
}
