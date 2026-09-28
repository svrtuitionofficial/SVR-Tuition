/// Pure badge rules: leaderboard rows (lib/lib/leaderboard.dart), month attendance and the homework streak
/// (lib/lib/progress_stats.dart) in, earned badges out. No Flutter, no I/O.
library;

import 'leaderboard.dart';

enum BadgeKind {
  batchTopper('Batch Topper'),
  top3('Top 3'),
  quizChampion('Quiz Champion'),
  perfectScore('Perfect Score'),
  mostImproved('Most Improved'),
  attendanceStar('Attendance Star'),
  homeworkStreak('Homework Streak'),
  studyStreak7('7-Day Streak'),
  studyStreak30('30-Day Streak'),
  weeklyGoal('Weekly Goal');

  final String title;
  const BadgeKind(this.title);
}

class EarnedBadge {
  final BadgeKind kind;
  final String detail;
  const EarnedBadge(this.kind, this.detail);

  String get title => kind.title;

  @override
  bool operator ==(Object other) => other is EarnedBadge && other.kind == kind && other.detail == detail;

  @override
  int get hashCode => Object.hash(kind, detail);

  @override
  String toString() => '${kind.name}($detail)';
}

/// Rank badges need a real contest: being #1 of one ranked student is not "topping" the batch.
const minRankedForRankBadges = 2;
/// Homework handed in on time, consecutively.
const homeworkStreakForBadge = 5;
/// Consecutive active study days (lib/lib/student_streak.dart) for the streak badges; the longer one replaces the shorter.
const studyStreakForBadge = 7;
const studyStreakLongForBadge = 30;
/// Scores needed in BOTH the period and the previous one before "Most Improved" compares averages.
const minAttemptsForImprovement = 2;

/// Students with the largest positive jump in average vs the previous equal period (ties all win).
Set<String> mostImprovedIds(List<LeaderboardEntry> rows) {
  var best = 0.0;
  final ids = <String>{};
  for (final r in rows) {
    final prev = r.prevAvg;
    if (prev == null || r.attempts < minAttemptsForImprovement || r.prevAttempts < minAttemptsForImprovement) continue;
    final gain = r.avgPercent - prev;
    if (gain <= 0) continue;
    if (gain > best + 1e-9) {
      best = gain;
      ids
        ..clear()
        ..add(r.studentId);
    } else if ((gain - best).abs() <= 1e-9) {
      ids.add(r.studentId);
    }
  }
  return ids;
}

/// Month-to-date sessions (on/before [todayIso]) and how many were attended (present or late, as on the
/// Attendance screen). [rows]: `attendance.select('date, status')`.
({int sessions, int attended}) monthAttendance(List<Map<String, dynamic>> rows, String todayIso) {
  final from = '${todayIso.substring(0, 7)}-01';
  var sessions = 0, attended = 0;
  for (final r in rows) {
    final d = r['date'];
    if (d is! String || d.length < 10) continue;
    final day = d.substring(0, 10);
    if (day.compareTo(from) < 0 || day.compareTo(todayIso) > 0) continue;
    sessions++;
    if (r['status'] == 'present' || r['status'] == 'late') attended++;
  }
  return (sessions: sessions, attended: attended);
}

/// Every badge [studentId] has earned, one per kind (the first batch that earns it names it), in [BadgeKind]
/// order. [boards]: one entry per batch; the batch name is shown only when there is more than one.
List<EarnedBadge> computeBadges({
  required String studentId,
  List<({String batch, Board board})> boards = const [],
  ({int sessions, int attended})? attendance,
  int homeworkStreak = 0,
  int studyStreak = 0,
  ({int active, int goal})? week,
}) {
  final earned = <BadgeKind, String>{};
  void add(BadgeKind k, String detail) => earned.putIfAbsent(k, () => detail);
  final named = boards.length > 1;

  for (final b in boards) {
    String where(String s) => named ? '$s · ${b.batch}' : s;
    final tests = b.board.tests, quizzes = b.board.quizzes;
    final t = entryFor(tests, studentId), q = entryFor(quizzes, studentId);
    if (t != null && tests.length >= minRankedForRankBadges) {
      if (t.rank == 1) {
        add(BadgeKind.batchTopper, where('#1 in tests'));
      } else if (t.rank <= 3) {
        add(BadgeKind.top3, where('#${t.rank} in tests'));
      }
    }
    if (q != null && q.rank == 1 && quizzes.length >= minRankedForRankBadges) add(BadgeKind.quizChampion, where('#1 in quizzes'));
    if (t != null && t.bestPercent >= 100) {
      add(BadgeKind.perfectScore, where('100% in a test'));
    } else if (q != null && q.bestPercent >= 100) {
      add(BadgeKind.perfectScore, where('100% in a quiz'));
    }
    if (t != null && mostImprovedIds(tests).contains(studentId)) {
      add(BadgeKind.mostImproved, where('+${formatPct(t.avgPercent - t.prevAvg!).replaceAll('%', '')} pts in tests'));
    }
  }
  if (attendance != null && attendance.sessions > 0 && attendance.attended == attendance.sessions) {
    add(BadgeKind.attendanceStar, '${attendance.sessions}/${attendance.sessions} classes this month');
  }
  if (homeworkStreak >= homeworkStreakForBadge) add(BadgeKind.homeworkStreak, '$homeworkStreak on time in a row');
  if (studyStreak >= studyStreakLongForBadge) {
    add(BadgeKind.studyStreak30, '$studyStreak study days in a row');
  } else if (studyStreak >= studyStreakForBadge) {
    add(BadgeKind.studyStreak7, '$studyStreak study days in a row');
  }
  if (week != null && week.goal > 0 && week.active >= week.goal) add(BadgeKind.weeklyGoal, '${week.active}/${week.goal} active days this week');

  return [for (final k in BadgeKind.values) if (earned[k] case final d?) EarnedBadge(k, d)];
}
