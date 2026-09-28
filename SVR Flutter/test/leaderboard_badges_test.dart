import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:svr_tuition/lib/badges.dart';
import 'package:svr_tuition/lib/leaderboard.dart';

LeaderboardEntry _e(String id, int rank, double avg, {int n = 3, double? best, double? prev, int prevN = 0}) =>
    LeaderboardEntry(rank: rank, studentId: id, name: id, avgPercent: avg, attempts: n, bestPercent: best, prevAvg: prev, prevAttempts: prevN);

void main() {
  group('periodRange', () {
    test('month, quarter (across a year boundary), leap February, all time', () {
      expect(periodRange(BoardPeriod.month, '2026-09-27'), (from: '2026-09-01', to: '2026-09-30'));
      expect(periodRange(BoardPeriod.quarter, '2026-09-27'), (from: '2026-07-01', to: '2026-09-30'));
      expect(periodRange(BoardPeriod.quarter, '2026-01-15'), (from: '2025-11-01', to: '2026-01-31'));
      expect(periodRange(BoardPeriod.month, '2028-02-10'), (from: '2028-02-01', to: '2028-02-29'));
      expect(periodRange(BoardPeriod.all, '2026-09-27'), (from: null, to: null));
    });
  });

  test('formatPct keeps one decimal at most', () {
    expect(formatPct(87.5), '87.5%');
    expect(formatPct(90), '90%');
    expect(formatPct(66.6666), '66.7%');
    expect(formatPct(99.96), '100%');
    expect(formatPct(0), '0%');
  });

  test('entry parses RPC rows (numeric as string or number, nulls) and round-trips through the cache', () {
    final e = LeaderboardEntry.fromJson({
      'rank': 2,
      'student_id': 's1',
      'display_name': '  Asha K. ',
      'avg_percent': '87.5',
      'attempts': 4,
      'best_percent': 100,
      'prev_avg': null,
      'prev_attempts': 0,
      'is_me': true,
    });
    expect((e.rank, e.name, e.avgPercent, e.attempts, e.bestPercent, e.prevAvg, e.isMe), (2, 'Asha K.', 87.5, 4, 100.0, null, true));
    final back = LeaderboardEntry.fromJson(e.toJson());
    expect((back.rank, back.name, back.avgPercent, back.bestPercent, back.isMe), (2, 'Asha K.', 87.5, 100.0, true));
    expect(LeaderboardEntry.fromJson({'student_id': 's2', 'display_name': ''}).name, 'Student');

    final board = Board.fromJson(Board(tests: [e], quizzes: const []).toJson());
    expect(board.of(BoardKind.tests).single.studentId, 's1');
    expect(board.of(BoardKind.quizzes), isEmpty);
    expect(Board.fromJson(const Board(unavailable: true).toJson()).unavailable, isTrue);
  });

  test('missing RPC is "unavailable"; permission and other errors are not', () {
    expect(isLeaderboardUnavailable(const PostgrestException(message: 'Could not find the function', code: 'PGRST202')), isTrue);
    expect(isLeaderboardUnavailable(const PostgrestException(message: 'function x does not exist', code: '42883')), isTrue);
    expect(isLeaderboardUnavailable(const PostgrestException(message: 'Not allowed', code: '42501')), isFalse);
    expect(isLeaderboardUnavailable(Exception('offline')), isFalse);
  });

  group('mostImprovedIds', () {
    test('largest positive gain wins, ties share, thin data and drops are ignored', () {
      final rows = [
        _e('a', 1, 90, prev: 80, prevN: 2), // +10
        _e('b', 2, 85, prev: 75, prevN: 3), // +10 (tie)
        _e('c', 3, 70, n: 1, prev: 30, prevN: 5), // +40 but one test this period
        _e('d', 4, 60, prev: 20, prevN: 1), // +40 but one test before
        _e('e', 5, 50, prev: 70, prevN: 4), // dropped
        _e('f', 6, 40), // no previous period
      ];
      expect(mostImprovedIds(rows), {'a', 'b'});
      expect(mostImprovedIds([_e('x', 1, 50, prev: 60, prevN: 3)]), isEmpty);
    });
  });

  test('monthAttendance counts this month up to today; late counts as attended', () {
    final rows = [
      {'date': '2026-08-31', 'status': 'absent'},
      {'date': '2026-09-01', 'status': 'present'},
      {'date': '2026-09-10', 'status': 'late'},
      {'date': '2026-09-20', 'status': 'present'},
      {'date': '2026-09-28', 'status': 'absent'}, // after today
      {'date': null, 'status': 'present'},
    ];
    expect(monthAttendance(rows, '2026-09-27'), (sessions: 3, attended: 3));
  });

  group('computeBadges', () {
    test('topper, quiz champion, perfect score, most improved, attendance star and streak in enum order', () {
      final board = Board(
        tests: [_e('me', 1, 92, best: 100, prev: 70, prevN: 2), _e('b', 2, 80)],
        quizzes: [_e('me', 1, 95), _e('b', 2, 60)],
      );
      final got = computeBadges(studentId: 'me', boards: [(batch: 'X', board: board)], attendance: (sessions: 8, attended: 8), homeworkStreak: 5);
      expect(got.map((b) => b.kind), [
        BadgeKind.batchTopper,
        BadgeKind.quizChampion,
        BadgeKind.perfectScore,
        BadgeKind.mostImproved,
        BadgeKind.attendanceStar,
        BadgeKind.homeworkStreak,
      ]);
      expect(got.first.detail, '#1 in tests'); // one batch: no batch name
      expect(got[3].detail, '+22 pts in tests');
      expect(got[4].detail, '8/8 classes this month');
    });

    test('top 3 for ranks 2–3 only; rank 4 earns nothing; a lone ranked student is not a topper', () {
      final tests = [_e('a', 1, 90), _e('b', 2, 80), _e('c', 3, 70), _e('d', 4, 60)];
      Iterable<BadgeKind> kinds(String id, List<LeaderboardEntry> t) => computeBadges(studentId: id, boards: [(batch: 'X', board: Board(tests: t))]).map((b) => b.kind);
      expect(kinds('c', tests), [BadgeKind.top3]);
      expect(kinds('d', tests), isEmpty);
      expect(kinds('a', [_e('a', 1, 90)]), isEmpty);
      // Dense ranks: two students tied at #1 both top the batch.
      expect(kinds('b', [_e('a', 1, 90), _e('b', 1, 90), _e('c', 2, 50)]), [BadgeKind.batchTopper]);
    });

    test('perfect quiz score, no attendance star with an absence or no sessions, streak below 5', () {
      final board = Board(tests: [_e('me', 2, 80, best: 95), _e('z', 1, 90)], quizzes: [_e('me', 2, 70, best: 100), _e('z', 1, 90)]);
      final got = computeBadges(studentId: 'me', boards: [(batch: 'X', board: board)], attendance: (sessions: 5, attended: 4), homeworkStreak: 4);
      expect(got, [const EarnedBadge(BadgeKind.top3, '#2 in tests'), const EarnedBadge(BadgeKind.perfectScore, '100% in a quiz')]);
      expect(computeBadges(studentId: 'me', attendance: (sessions: 0, attended: 0)), isEmpty);
    });

    test('several batches: first batch to earn a kind names it, no duplicates', () {
      final a = Board(tests: [_e('me', 1, 90), _e('x', 2, 50)]);
      final b = Board(tests: [_e('me', 1, 99), _e('y', 2, 40)], quizzes: [_e('me', 1, 80), _e('y', 2, 20)]);
      final got = computeBadges(studentId: 'me', boards: [(batch: 'Maths', board: a), (batch: 'Physics', board: b)]);
      expect(got, [const EarnedBadge(BadgeKind.batchTopper, '#1 in tests · Maths'), const EarnedBadge(BadgeKind.quizChampion, '#1 in quizzes · Physics')]);
    });
  });
}
