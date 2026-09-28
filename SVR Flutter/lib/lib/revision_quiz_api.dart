/// Weekly revision quiz: per-batch schedule (tutor) + the student-side "ensure" call. The backend builds each
/// student's personal quiz (SVR-TUITION src/lib/revision-quiz.ts); the app only schedules and triggers it.
library;

import '../core/api.dart';
import '../core/storage.dart';
import '../core/supabase.dart';
import '../models/json_helpers.dart';
import 'date_utils.dart' show getTodayIST;

/// Title prefix the backend gives generated quizzes (`REVISION_TITLE_PREFIX` in revision-quiz.ts).
const revisionTitlePrefix = 'Weekly Revision · ';
bool isRevisionQuiz(String title) => title.startsWith(revisionTitlePrefix);

/// Index = `weekday` column (0 = Sunday).
const revisionWeekdays = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];

final _timeRe = RegExp(r'^([01]\d|2[0-3]):([0-5]\d)$');
const _istOffset = Duration(hours: 5, minutes: 30);

class RevisionSchedule {
  final String batchId;
  final int weekday;
  final String timeIst;
  final int durationMinutes;
  final int questionCount;
  final bool enabled;
  const RevisionSchedule({required this.batchId, this.weekday = 0, this.timeIst = '10:00', this.durationMinutes = 20, this.questionCount = 10, this.enabled = true});

  factory RevisionSchedule.fromJson(Map<String, dynamic> j) => RevisionSchedule(
        batchId: (j['batch_id'] as String?) ?? '',
        weekday: asInt(j['weekday']) ?? 0,
        timeIst: (j['time_ist'] as String?) ?? '10:00',
        durationMinutes: asInt(j['duration_minutes']) ?? 20,
        questionCount: asInt(j['question_count']) ?? 10,
        enabled: j['enabled'] != false,
      );

  Map<String, dynamic> toJson() => {
        'batch_id': batchId,
        'weekday': weekday,
        'time_ist': timeIst,
        'duration_minutes': durationMinutes,
        'question_count': questionCount,
        'enabled': enabled,
      };
}

/// Next scheduled slot strictly after [now] (IST wall clock, returned as a UTC instant); null for a bad time.
DateTime? nextRevisionRun(int weekday, String timeIst, DateTime now) {
  final m = _timeRe.firstMatch(timeIst.trim());
  if (m == null || weekday < 0 || weekday > 6) return null;
  final ist = now.toUtc().add(_istOffset);
  final ahead = (weekday - ist.weekday % 7 + 7) % 7; // Dart: Mon = 1 … Sun = 7
  var run = DateTime.utc(ist.year, ist.month, ist.day + ahead, int.parse(m[1]!), int.parse(m[2]!)).subtract(_istOffset);
  if (!run.isAfter(now)) run = run.add(const Duration(days: 7));
  return run;
}

/// Schedules for the tutor's batches, keyed by batch id. Throws when the migration is missing (caller shows that).
Future<Map<String, RevisionSchedule>> loadRevisionSchedules(List<String> batchIds) async {
  if (batchIds.isEmpty) return const {};
  final rows = await supabase.from('revision_quiz_schedules').select('batch_id, weekday, time_ist, duration_minutes, question_count, enabled').inFilter('batch_id', batchIds);
  return {for (final r in rows) (r['batch_id'] as String): RevisionSchedule.fromJson(r)};
}

Future<void> saveRevisionSchedule(RevisionSchedule s) => supabase.from('revision_quiz_schedules').upsert(s.toJson(), onConflict: 'batch_id');

/// Student Quizzes screen, fire-and-forget: creates this week's revision quiz once its slot has passed.
/// Resolves to how many were created; any failure (offline, old backend, migration missing) is just 0.
Future<int> ensureRevisionQuizzes() async {
  try {
    return await _ensure();
  } catch (_) {
    return 0;
  }
}

Future<int> _ensure() async {
  final res = await api<Object?>('/api/revision-quizzes/ensure', method: 'POST');
  return res is Map ? asInt(res['created']) ?? 0 : 0;
}

final _ensuredThisSession = <String>{};

/// Dashboard entry point (a Vercel invocation per call, and the dashboard is every student's landing page):
/// at most one attempt per student per app session, and none once a call succeeded today (IST). The Quizzes
/// screen still calls [ensureRevisionQuizzes] on open, and the daily cron covers everyone else.
Future<int> ensureRevisionQuizzesDaily(String uid) async {
  if (!_ensuredThisSession.add(uid)) return 0;
  final key = 'svr:revision-ensured:$uid';
  final today = getTodayIST();
  if (Storage.getJSONSync<String?>(key, null) == today) return 0;
  try {
    final created = await _ensure();
    await Storage.setJSON(key, today);
    return created;
  } catch (_) {
    return 0; // offline / old backend: the next session tries again
  }
}
