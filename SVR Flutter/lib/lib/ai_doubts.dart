import 'package:flutter/foundation.dart';

import '../core/api.dart';
import '../models/models.dart';

/// AI Tutor, the Doubt Desk's first responder: client side of `POST /api/doubts/:id/ai`.
/// The server posts the answer as a `doubt_replies` row with `is_ai = true` and no sender.

const kMaxAiRepliesPerDoubt = 3;
const kAiDisclaimer = 'AI answer — your tutor will also check';

/// Doubt ids with an AI answer in flight. The thread shows "thinking…" and refetches when its id leaves the set.
final aiPendingDoubts = ValueNotifier<Set<String>>(const {});

/// Flips to false for the session once the server says the feature is off / not migrated (503), hiding "Ask AI".
final aiTutorAvailable = ValueNotifier<bool>(true);

bool isAiReply(DoubtReply r) => r.raw['is_ai'] == true;

int aiReplyCount(Iterable<DoubtReply> replies) => replies.where(isAiReply).length;

/// Only the asking student, only while the doubt is open, under the per-doubt cap, one call at a time.
bool canAskAi({required bool isStudent, required DoubtStatus status, required int aiReplies, required bool pending}) =>
    isStudent && status == DoubtStatus.open && aiReplies < kMaxAiRepliesPerDoubt && !pending;

/// Sender ids worth a profile lookup: AI rows have no sender (`''` after parsing) and '' is not a valid uuid.
List<String> senderIdsToResolve(String studentId, Iterable<DoubtReply> replies) =>
    {studentId, ...replies.map((r) => r.senderId)}.where((id) => id.isNotEmpty).toList();

/// Returns the posted AI reply; null when the feature is unavailable (503, or 404 while the route is not deployed)
/// or a call for this doubt is already in flight. Limits (429), timeouts and refusals throw with a readable message.
Future<DoubtReply?> askAiTutor(String doubtId) async {
  if (aiPendingDoubts.value.contains(doubtId)) return null;
  aiPendingDoubts.value = {...aiPendingDoubts.value, doubtId};
  try {
    // The server's provider chain (Gemini first, then any fallbacks) must finish within 50 s of the request.
    final res = await api<dynamic>('/api/doubts/$doubtId/ai', body: const <String, dynamic>{}, timeout: const Duration(seconds: 55));
    final row = asMap(asMap(res)?['reply']);
    return row == null ? null : DoubtReply.fromJson(row);
  } on ApiError catch (e) {
    if (e.status != 503 && e.status != 404) rethrow;
    aiTutorAvailable.value = false;
    return null;
  } finally {
    aiPendingDoubts.value = {...aiPendingDoubts.value}..remove(doubtId);
  }
}
