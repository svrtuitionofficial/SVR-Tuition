import '../../core/api.dart';

/// Max targets one `/api/notifications/send` call accepts (route's MAX_TARGETS).
const _maxTargets = 500;

/// One identical notification to many students in as few calls as possible (the route merges targets and
/// rate-limits per call, so a per-student loop burns the 300/hour budget). [body] is the route body minus
/// `recipients`. Returns the recipient count the server reported; throws when every chunk failed.
Future<int> notifyStudents(List<String> studentIds, Map<String, Object?> body, {bool includeParents = false}) async {
  final ids = studentIds.toSet().toList();
  if (ids.isEmpty) return 0;
  var reached = 0;
  Object? lastError;
  var anyOk = false;
  for (var i = 0; i < ids.length; i += _maxTargets) {
    final chunk = ids.sublist(i, i + _maxTargets > ids.length ? ids.length : i + _maxTargets);
    try {
      final res = await api<Object?>('/api/notifications/send', body: {
        ...body,
        'recipients': [for (final id in chunk) 'student:$id'],
        if (includeParents) 'includeParents': true,
      });
      anyOk = true;
      final n = res is Map ? res['recipientCount'] : null;
      reached += n is num ? n.toInt() : chunk.length;
    } catch (e) {
      lastError = e;
    }
  }
  if (!anyOk && lastError != null) throw lastError;
  return reached;
}
