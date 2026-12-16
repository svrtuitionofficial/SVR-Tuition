import 'dart:async';

import 'package:intl/intl.dart';

import '../../domain/models/portal_workflows_models.dart';
import '../services/portal_workflows_service.dart';

/// Repository translating raw API/Supabase rows into clean domain models and
/// enforcing validation/formatting rules across portal workflows.
class PortalWorkflowsRepository {
  final PortalWorkflowsService _service;

  const PortalWorkflowsRepository({PortalWorkflowsService? service})
      : _service = service ?? const PortalWorkflowsService();

  Future<QuizReview> getQuizReview({
    required String quizId,
    required String studentId,
  }) async {
    final raw = await _service.fetchStaffQuizReview(quizId: quizId, studentId: studentId);
    return QuizReview.fromRpcJson(raw);
  }

  Future<List<DailyBatchPlan>> getTodayBatchPlansForStudents(List<String> studentIds) async {
    final batchIds = await _service.fetchActiveBatchIdsForStudents(studentIds);
    if (batchIds.isEmpty) return const [];
    final rows = await _service.fetchTodayBatchTimings(
      dateIso: _service.todayIso(),
      batchIds: batchIds,
    );
    return [for (final r in rows) DailyBatchPlan.fromRow(r)];
  }

  Future<({List<String> saved, List<String> failed})> saveAttendanceForDates({
    required String batchId,
    required List<String> dates,
    required List<Map<String, Object?>> entries,
    void Function(String currentDate, int index, int total)? onProgress,
  }) async {
    final saved = <String>[];
    final failed = <String>[];
    for (var i = 0; i < dates.length; i++) {
      final date = dates[i];
      onProgress?.call(date, i, dates.length);
      try {
        await _service.saveAttendanceDay(batchId: batchId, date: date, entries: entries);
        saved.add(date);
      } catch (_) {
        failed.add(date);
      }
    }
    return (saved: saved, failed: failed);
  }

  Future<void> recordHeartbeat() => _service.touchActivity();

  Future<String?> getFormattedPeerLastSeen(String peerId) async {
    final iso = await _service.fetchPeerLastSeenIso(peerId);
    return formatLastSeenLabel(iso);
  }

  Future<Map<String, dynamic>> editMessage({
    required String messageId,
    required String text,
  }) =>
      _service.editChatMessage(messageId: messageId, text: text);

  /// WhatsApp-style relative formatting for a peer's `last_seen_at` ISO timestamp.
  static String? formatLastSeenLabel(String? iso, {DateTime? now}) {
    if (iso == null || iso.isEmpty) return null;
    final local = DateTime.tryParse(iso)?.toLocal();
    if (local == null) return null;
    final ref = (now ?? DateTime.now()).toLocal();
    final time = DateFormat('h:mm a').format(local).toLowerCase();
    final sameDay = local.year == ref.year && local.month == ref.month && local.day == ref.day;
    if (sameDay) return 'Last seen today at $time';
    final yesterday = ref.subtract(const Duration(days: 1));
    final isYesterday = local.year == yesterday.year && local.month == yesterday.month && local.day == yesterday.day;
    if (isYesterday) return 'Last seen yesterday at $time';
    return 'Last seen ${DateFormat('d MMM').format(local)} at $time';
  }

  /// Validate & construct an evaluation patch for homework or test submissions.
  static ({SubmissionEvaluationPayload? payload, String? error}) buildEvaluationPayload({
    required String grade,
    required String feedback,
    String? correctedFileUrl,
    String? correctedFileName,
    required String gradedBy,
    String? Function(String)? normalizeGrade,
    DateTime? now,
  }) {
    final trimmedGrade = grade.trim();
    final trimmedFeedback = feedback.trim();
    final cleanUrl = correctedFileUrl?.trim();
    final hasFile = cleanUrl != null && cleanUrl.isNotEmpty;
    final cleanName = hasFile ? (correctedFileName?.trim().isNotEmpty == true ? correctedFileName!.trim() : 'Corrected file') : null;

    String? normalizedGrade = trimmedGrade.isEmpty ? null : trimmedGrade;
    if (normalizeGrade != null) {
      final result = normalizeGrade(trimmedGrade);
      if (result == null) {
        return (payload: null, error: 'Enter grade as 80 or 80/100');
      }
      normalizedGrade = result.isEmpty ? null : result;
    }

    if (normalizedGrade == null && trimmedFeedback.isEmpty && !hasFile) {
      return (payload: null, error: 'Enter a grade, feedback note, or attach a corrected file');
    }

    return (
      payload: SubmissionEvaluationPayload(
        grade: normalizedGrade,
        feedback: trimmedFeedback.isEmpty ? null : trimmedFeedback,
        correctedFileUrl: hasFile ? cleanUrl : null,
        correctedFileName: cleanName,
        gradedBy: gradedBy,
        gradedAt: (now ?? DateTime.now()).toUtc().toIso8601String(),
      ),
      error: null,
    );
  }

  Future<void> saveSubmissionEvaluation({
    required SubmissionEvaluationKind kind,
    required String submissionId,
    required SubmissionEvaluationPayload payload,
  }) async {
    final table = kind == SubmissionEvaluationKind.homework ? 'homework_submissions' : 'test_submissions';
    await _service.updateSubmissionEvaluation(
      table: table,
      submissionId: submissionId,
      patch: payload.toSqlPatch(),
    );
    unawaited(_service.dispatchAssignmentNotifications());
  }
}
