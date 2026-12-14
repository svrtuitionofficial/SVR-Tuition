/// Loads what the dues engine needs to price one student's months (fee rules, their batches' plans, their overrides,
/// their enrollments) as raw rows, so the screens can cache it with the payments. See `feeScheduleFromRaw`.
library;

import '../../core/supabase.dart';
import '../../lib/monitoring.dart';
import '../../ui/setup_needed.dart' show isMissingSchema;

Map<String, dynamic>? _cachedRules;
DateTime? _cachedRulesAt;

Future<Map<String, dynamic>?> _getFeeRules() async {
  final now = DateTime.now();
  if (_cachedRules != null && _cachedRulesAt != null && now.difference(_cachedRulesAt!).inMinutes < 10) {
    return _cachedRules;
  }
  try {
    final r = await supabase.from('fee_rules').select().limit(1).maybeSingle();
    _cachedRules = r;
    _cachedRulesAt = now;
    return r;
  } catch (_) {
    return _cachedRules;
  }
}

/// Raw fee config for [studentId], or null when fee automation is not set up yet (migration not run) or could not be
/// read. Null keeps the old pricing, so a family's fee screen never breaks on this.
Future<Map<String, dynamic>?> loadFeeConfig(String studentId) async {
  try {
    final res = await Future.wait<Object?>([
      _getFeeRules(),
      supabase.from('enrollments').select('batch_id, enrolled_at, is_active').eq('student_id', studentId).limit(50),
      supabase.from('student_fee_overrides').select().eq('student_id', studentId).order('valid_from').limit(100),
    ]);
    final enrollments = (res[1] as List).cast<Map<String, dynamic>>();
    final batchIds = {for (final e in enrollments) if (e['is_active'] != false && e['batch_id'] != null) '${e['batch_id']}'}.toList();
    final plans = batchIds.isEmpty
        ? const <Map<String, dynamic>>[]
        : await supabase.from('fee_plans').select('id, batch_id, monthly_fee, effective_from').inFilter('batch_id', batchIds).limit(500);
    return {'rules': res[0], 'plans': plans, 'overrides': res[2], 'enrollments': enrollments};
  } catch (e, st) {
    if (!isMissingSchema(e)) captureException(e, stack: st, context: {'where': 'loadFeeConfig'});
    return null;
  }
}
