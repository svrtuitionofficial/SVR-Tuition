import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../lib/date_utils.dart';

/// Stateless data service wrapping Supabase & REST API calls for portal workflows.
class PortalWorkflowsService {
  const PortalWorkflowsService();

  Future<Map<String, dynamic>> fetchStaffQuizReview({
    required String quizId,
    required String studentId,
  }) async {
    final res = await supabase.rpc('staff_quiz_review', params: {
      'p_quiz_id': quizId,
      'p_student_id': studentId,
    });
    if (res is Map) return Map<String, dynamic>.from(res);
    throw const FormatException('Unexpected quiz review response');
  }

  Future<List<String>> fetchActiveBatchIdsForStudents(List<String> studentIds) async {
    if (studentIds.isEmpty) return const [];
    final rows = await supabase
        .from('enrollments')
        .select('batch_id')
        .inFilter('student_id', studentIds)
        .eq('is_active', true);
    return {
      for (final r in rows)
        if (r['batch_id'] is String && (r['batch_id'] as String).isNotEmpty) r['batch_id'] as String,
    }.toList();
  }

  Future<List<Map<String, dynamic>>> fetchTodayBatchTimings({
    required String dateIso,
    required List<String> batchIds,
  }) async {
    if (batchIds.isEmpty) return const [];
    final rows = await supabase
        .from('tuition_timings')
        .select('*, batches(name)')
        .eq('date', dateIso)
        .inFilter('batch_id', batchIds);
    return [for (final r in rows) Map<String, dynamic>.from(r)];
  }

  Future<void> saveAttendanceDay({
    required String batchId,
    required String date,
    required List<Map<String, Object?>> entries,
  }) async {
    await api<Object?>('/api/tutor/attendance/save-sheet', body: {
      'batchId': batchId,
      'date': date,
      'entries': entries,
    });
  }

  Future<void> touchActivity() async {
    await supabase.rpc('touch_activity');
  }

  Future<String?> fetchPeerLastSeenIso(String peerId) async {
    final row = await supabase
        .from('user_activity')
        .select('last_seen_at')
        .eq('user_id', peerId)
        .maybeSingle();
    return row?['last_seen_at'] as String?;
  }

  Future<Map<String, dynamic>> editChatMessage({
    required String messageId,
    required String text,
  }) async {
    final res = await supabase.rpc('edit_chat_message', params: {
      'p_id': messageId,
      'p_text': text,
    });
    if (res is Map) return Map<String, dynamic>.from(res);
    return {'id': messageId, 'text': text.trim(), 'edited_at': DateTime.now().toUtc().toIso8601String()};
  }

  Future<void> updateSubmissionEvaluation({
    required String table,
    required String submissionId,
    required Map<String, dynamic> patch,
  }) async {
    await supabase.from(table).update(patch).eq('id', submissionId);
  }

  Future<void> dispatchAssignmentNotifications() async {
    try {
      await api<Object?>('/api/notifications/dispatch-assignments', body: const {});
    } catch (_) {
      // Queued in DB; server cron/next trigger retries delivery.
    }
  }

  String todayIso() => getTodayIST();
}
