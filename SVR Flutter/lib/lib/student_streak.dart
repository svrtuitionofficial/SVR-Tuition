/// Study streak + weekly goal. A day (IST) is "active" when the student handed in homework or a test paper,
/// finished a quiz, or was marked present/late. Pure rules first; one bounded fetch (last [streakWindowDays]
/// days, four narrow date-only reads in parallel) and the locally stored weekly goal at the bottom.
library;

import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../core/storage.dart';
import '../core/supabase.dart';
import 'badges.dart' show studyStreakForBadge, studyStreakLongForBadge;
import 'date_utils.dart';

const streakWindowDays = 60;
const streakMilestones = [studyStreakForBadge, studyStreakLongForBadge];
const defaultWeeklyGoal = 5, minWeeklyGoal = 3, maxWeeklyGoal = 7;

class StudyStreak {
  /// Consecutive active days ending today, or yesterday when today has nothing yet.
  final int current;
  final int best;

  /// Active days in this IST week (Monday..today).
  final int weekActive;
  final int weeklyGoal;

  /// First day of the current run (null when [current] is 0).
  final String? runStart;
  final bool activeToday;
  const StudyStreak({this.current = 0, this.best = 0, this.weekActive = 0, this.weeklyGoal = defaultWeeklyGoal, this.runStart, this.activeToday = false});

  bool get goalMet => weekActive >= weeklyGoal;
}

/// IST calendar days of timestamps / `YYYY-MM-DD` dates; blanks and unparseable values are skipped.
Set<String> activeDaysFrom(Iterable<Object?> stamps) => {
  for (final s in stamps)
    if (s is String && s.isNotEmpty) formatDateIST(s),
}..remove('');

String _next(String day) => addDaysIST(1, day);

StudyStreak computeStreak(Iterable<String> activeDays, String todayIso, {int weeklyGoal = defaultWeeklyGoal}) {
  final days = activeDays.where((d) => d.compareTo(todayIso) <= 0).toSet();
  final activeToday = days.contains(todayIso);
  var cursor = activeToday ? todayIso : addDaysIST(-1, todayIso);
  var current = 0;
  String? runStart;
  while (days.contains(cursor)) {
    current++;
    runStart = cursor;
    cursor = addDaysIST(-1, cursor);
  }
  var best = 0, run = 0;
  String? prev;
  for (final d in days.toList()..sort()) {
    run = prev != null && _next(prev) == d ? run + 1 : 1;
    if (run > best) best = run;
    prev = d;
  }
  final weekStart = getStartOfWeekIST(todayIso);
  final weekActive = days.where((d) => d.compareTo(weekStart) >= 0).length;
  return StudyStreak(
    current: current,
    best: best < current ? current : best,
    weekActive: weekActive,
    weeklyGoal: clampWeeklyGoal(weeklyGoal),
    runStart: runStart,
    activeToday: activeToday,
  );
}

/// ISO-8601 week of a `YYYY-MM-DD` day, e.g. `2026-W40`.
String isoWeekKey(String dayIso) {
  final p = dayIso.split('-').map(int.parse).toList();
  final d = DateTime.utc(p[0], p[1], p[2]);
  final thursday = d.add(Duration(days: 4 - d.weekday));
  final week = thursday.difference(DateTime.utc(thursday.year)).inDays ~/ 7 + 1;
  return '${thursday.year}-W${week.toString().padLeft(2, '0')}';
}

int clampWeeklyGoal(Object? v) => v is num ? v.toInt().clamp(minWeeklyGoal, maxWeeklyGoal) : defaultWeeklyGoal;

// ---------------------------------------------------------------- I/O

/// useAsyncData key for [fetchActiveDays]; the dashboard and the badges section share it (one request, one cache).
String studyStreakCacheKey(String uid) => 'study-streak:v1:$uid';

/// A server that answered with an error (table/column not deployed, RLS for a parent) degrades to "no activity"
/// from that source; network errors propagate so the read cache keeps the last good value.
Future<List<Map<String, dynamic>>> _safe(Future<List<Map<String, dynamic>>> q) async {
  try {
    return await q;
  } on PostgrestException {
    return const [];
  }
}

/// Sorted active IST days within the last [streakWindowDays] days (today included).
Future<List<String>> fetchActiveDays(String uid, String todayIso) async {
  final from = addDaysIST(-(streakWindowDays - 1), todayIso);
  // IST midnight as UTC: a `+05:30` offset would reach PostgREST as a space.
  final fromTs = DateTime.parse('${from}T00:00:00+05:30').toUtc().toIso8601String();
  const cap = 500;
  final r = await Future.wait([
    _safe(supabase.from('homework_submissions').select('submitted_at').eq('student_id', uid).gte('submitted_at', fromTs).limit(cap)),
    _safe(supabase.from('test_submissions').select('submitted_at').eq('student_id', uid).gte('submitted_at', fromTs).limit(cap)),
    _safe(supabase.from('quiz_submissions').select('submitted_at').eq('student_id', uid).gte('submitted_at', fromTs).limit(cap)),
    // Status filtered here, not in SQL: `late` is not in the enum on servers without the late-attendance migration.
    _safe(supabase.from('attendance').select('date, status').eq('student_id', uid).gte('date', from).limit(cap)),
  ]);
  final days = activeDaysFrom([
    for (final rows in r.take(3))
      for (final x in rows) x['submitted_at'],
    for (final x in r[3])
      if (x['status'] == 'present' || x['status'] == 'late') x['date'],
  ]);
  return days.where((d) => d.compareTo(from) >= 0 && d.compareTo(todayIso) <= 0).toList()..sort();
}

String weeklyGoalKey(String uid) => '${StorageKeys.cachePrefix}study-goal:$uid';

int readWeeklyGoal(String uid) => clampWeeklyGoal(Storage.getJSONSync<Object?>(weeklyGoalKey(uid), null));

Future<void> saveWeeklyGoal(String uid, int goal) => Storage.setJSON(weeklyGoalKey(uid), clampWeeklyGoal(goal));
