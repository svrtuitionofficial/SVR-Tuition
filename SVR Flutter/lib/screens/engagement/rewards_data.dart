/// Streaks & rewards (S10) + marketing / ID-card helpers (A8, A9): models, pure logic and Supabase calls.
/// Points are only ever awarded server-side (supabase/migrations/20261006_engagement.sql); the app reads the ledger
/// and calls the RPCs (redeem_reward, decide_redemption, admin_adjust_points, ...).
library;

import '../../core/env.dart';
import '../../core/supabase.dart';
import '../../lib/date_utils.dart';

const engagementMigration = '20261006_engagement.sql';

int _int(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
String? _str(Object? v) => v is String && v.trim().isNotEmpty ? v : null;

// ------------------------------------------------------------------------------------------------ models

class RewardsOverview {
  final int balance, lifetimeEarned, weekEarned, currentStreak, longestStreak, freezeTokens, pendingRedemptions;
  final String today;
  final String? lastActiveDate;
  /// IST date → true when the day was bridged by a freeze token.
  final Map<String, bool> days;

  const RewardsOverview({
    this.balance = 0,
    this.lifetimeEarned = 0,
    this.weekEarned = 0,
    this.currentStreak = 0,
    this.longestStreak = 0,
    this.freezeTokens = 1,
    this.pendingRedemptions = 0,
    required this.today,
    this.lastActiveDate,
    this.days = const {},
  });

  factory RewardsOverview.fromJson(Map<String, dynamic> j) => RewardsOverview(
    balance: _int(j['balance']),
    lifetimeEarned: _int(j['lifetime_earned']),
    weekEarned: _int(j['week_earned']),
    currentStreak: _int(j['current_streak']),
    longestStreak: _int(j['longest_streak']),
    freezeTokens: _int(j['freeze_tokens']),
    pendingRedemptions: _int(j['pending_redemptions']),
    today: _str(j['today']) ?? getTodayIST(),
    lastActiveDate: _str(j['last_active_date']),
    days: {
      for (final d in (j['days'] as List? ?? const []))
        if (d is Map && d['day'] is String) d['day'] as String: d['frozen'] == true,
    },
  );

  /// Today already counted (no need to open the app again today).
  bool get activeToday => days.containsKey(today) || lastActiveDate == today;
}

class LedgerEntry {
  final String id, reason, createdAt;
  final int points;
  final String? note;
  const LedgerEntry({required this.id, required this.reason, required this.createdAt, required this.points, this.note});
  factory LedgerEntry.fromJson(Map<String, dynamic> j) =>
      LedgerEntry(id: '${j['id']}', reason: '${j['reason']}', createdAt: '${j['created_at']}', points: _int(j['points']), note: _str(j['note']));
}

class ChallengeProgress {
  final String id, title, kind;
  final String? description;
  final int target, progress, bonus;
  final bool completed, awarded;
  const ChallengeProgress({
    required this.id,
    required this.title,
    required this.kind,
    this.description,
    required this.target,
    required this.progress,
    required this.bonus,
    required this.completed,
    required this.awarded,
  });
  factory ChallengeProgress.fromJson(Map<String, dynamic> j) => ChallengeProgress(
    id: '${j['id']}',
    title: '${j['title']}',
    kind: '${j['kind']}',
    description: _str(j['description']),
    target: _int(j['target']),
    progress: _int(j['progress']),
    bonus: _int(j['bonus_points']),
    completed: j['completed'] == true,
    awarded: j['awarded'] == true,
  );

  /// 0..1 for the progress bar. Homework challenges with nothing due this week show empty.
  double get fraction => target <= 0 ? 0 : (progress / target).clamp(0, 1).toDouble();
}

class RewardItem {
  final String id, name;
  final String? description, imageUrl;
  final int cost;
  final int? stock;
  final bool isActive;
  const RewardItem({required this.id, required this.name, this.description, this.imageUrl, required this.cost, this.stock, this.isActive = true});
  factory RewardItem.fromJson(Map<String, dynamic> j) => RewardItem(
    id: '${j['id']}',
    name: '${j['name']}',
    description: _str(j['description']),
    imageUrl: _str(j['image_url']),
    cost: _int(j['cost_points']),
    stock: j['stock'] == null ? null : _int(j['stock']),
    isActive: j['is_active'] != false,
  );
  bool get outOfStock => stock != null && stock! <= 0;
}

class Redemption {
  final String id, studentId, itemName, status, createdAt;
  final int cost;
  final String? note, studentName;
  const Redemption({required this.id, required this.studentId, required this.itemName, required this.status, required this.createdAt, required this.cost, this.note, this.studentName});
  factory Redemption.fromJson(Map<String, dynamic> j) => Redemption(
    id: '${j['id']}',
    studentId: '${j['student_id']}',
    itemName: '${j['item_name']}',
    status: '${j['status']}',
    createdAt: '${j['created_at']}',
    cost: _int(j['cost_points']),
    note: _str(j['note']),
    studentName: j['student'] is Map ? _str((j['student'] as Map)['full_name']) : null,
  );
  bool get open => status == 'requested' || status == 'approved';
}

class WeeklyChallenge {
  final String id, title, kind;
  final String? description, batchId;
  final int target, bonus;
  final bool isActive;
  const WeeklyChallenge({required this.id, required this.title, required this.kind, this.description, this.batchId, required this.target, required this.bonus, required this.isActive});
  factory WeeklyChallenge.fromJson(Map<String, dynamic> j) => WeeklyChallenge(
    id: '${j['id']}',
    title: '${j['title']}',
    kind: '${j['kind']}',
    description: _str(j['description']),
    batchId: _str(j['batch_id']),
    target: _int(j['target']),
    bonus: _int(j['bonus_points']),
    isActive: j['is_active'] != false,
  );
}

class RewardsBundle {
  final RewardsOverview overview;
  final List<ChallengeProgress> challenges;
  final List<LedgerEntry> ledger;
  final List<Redemption> redemptions;
  final List<RewardItem> items;
  const RewardsBundle({required this.overview, this.challenges = const [], this.ledger = const [], this.redemptions = const [], this.items = const []});
}

// ------------------------------------------------------------------------------------------------ pure logic

const reasonLabels = <String, String>{
  'attendance': 'Attendance',
  'homework': 'Homework on time',
  'quiz': 'Quiz',
  'marks': 'Top score',
  'daily': 'Daily check-in',
  'streak_bonus': 'Streak bonus',
  'challenge': 'Weekly challenge',
  'redeem': 'Reward redeemed',
  'refund': 'Points returned',
  'manual': 'Adjusted by admin',
  'referral': 'Referral',
};

String reasonLabel(String reason) => reasonLabels[reason] ?? 'Points';

/// Ways to earn, shown to students and parents (mirrors the triggers in the migration).
const howToEarn = <({String label, String points})>[
  (label: 'Present in class', points: '+2'),
  (label: 'Homework submitted on time', points: '+5'),
  (label: 'Quiz submitted (more for higher scores)', points: '+2 to +10'),
  (label: 'Test score of 90% or more', points: '+10'),
  (label: 'Open the app every day', points: '+1'),
  (label: '7 / 30 / 100-day streak', points: '+20 / +50 / +150'),
  (label: 'Weekly challenges', points: 'Bonus'),
  (label: 'A friend joins with your code', points: '+100'),
];

const challengeKinds = <String, String>{
  'homework_all': 'Submit every homework due this week',
  'attendance_all': 'Attend every class (at least N classes)',
  'quiz_count': 'Submit N quizzes',
  'active_days': 'Open the app on N days',
  'points_earned': 'Earn N points',
};

/// Whether the kind uses the admin's target number (homework_all is "everything due").
bool challengeUsesTarget(String kind) => kind != 'homework_all';

/// Next streak milestone and how many days are left (null after 100).
({int milestone, int left})? nextMilestone(int streak) {
  for (final m in const [7, 30, 100]) {
    if (streak < m) return (milestone: m, left: m - streak);
  }
  return null;
}

enum DayState { active, frozen, missed, today, future, idle }

class CalendarCell {
  final String date;
  final int dayOfMonth;
  final DayState state;
  const CalendarCell(this.date, this.dayOfMonth, this.state);
}

/// [weeks] Monday-first rows ending with the current week. Days before the first ever activity read as idle
/// (not "missed"), so a new student does not see a wall of red.
List<List<CalendarCell>> streakCalendar(String today, Map<String, bool> days, {int weeks = 5}) {
  final t = DateTime.parse('${today}T12:00:00Z');
  final monday = t.subtract(Duration(days: t.weekday - 1));
  final start = monday.subtract(Duration(days: 7 * (weeks - 1)));
  final firstActive = days.keys.isEmpty ? null : (days.keys.toList()..sort()).first;
  return [
    for (var w = 0; w < weeks; w++)
      [
        for (var d = 0; d < 7; d++)
          () {
            final day = start.add(Duration(days: w * 7 + d));
            final iso = formatDateISO(day);
            final cmp = iso.compareTo(today);
            final DayState state;
            if (days.containsKey(iso)) {
              state = days[iso]! ? DayState.frozen : DayState.active;
            } else if (cmp > 0) {
              state = DayState.future;
            } else if (cmp == 0) {
              state = DayState.today;
            } else if (firstActive != null && iso.compareTo(firstActive) > 0) {
              state = DayState.missed;
            } else {
              state = DayState.idle;
            }
            return CalendarCell(iso, day.day, state);
          }(),
      ],
  ];
}

/// Printed on ID cards: `SVR-1A2B3C4D` from the profile id (stable, no extra column).
String studentCode(String id) {
  final hex = id.replaceAll('-', '').toUpperCase();
  return 'SVR-${hex.length >= 8 ? hex.substring(0, 8) : hex}';
}

/// QR on the ID card. The class QR (svr:class:v1:...) identifies a classroom, not a student, so students carry
/// their own plain payload.
String studentQrPayload(String id) => 'svr:student:$id';

/// Academic year runs June–May: "Valid till May 2027" for a card printed in Oct 2026, "Valid till May 2026" in Mar 2026.
String idCardValidity(DateTime now) => 'Valid till May ${now.month >= 6 ? now.year + 1 : now.year}';

/// "Asha Kumar Ravi" → "Asha R."
String firstNameInitial(String? fullName) {
  final parts = (fullName ?? '').trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return 'Student';
  if (parts.length == 1) return parts.first;
  return '${parts.first} ${parts.last[0].toUpperCase()}.';
}

String toppersUrl() => '${Env.apiUrl}/toppers';
String enquireUrl() => '${Env.apiUrl}/enquire';
String verifyUrl(String number) => '${Env.apiUrl}/verify/${Uri.encodeComponent(number)}';

String referralShareMessage(String code) =>
    'I study at SVR Tuition and love it! Use my referral code $code when you enquire about admission: ${enquireUrl()}?ref=$code';

String reviewRequestMessage(String studentName, String link) =>
    'Hello! Thank you for trusting SVR Tuition with ${firstNameInitial(studentName).split(' ').first}\'s studies. '
    'If you are happy with the classes, could you spare a minute to leave us a Google review? It really helps other parents find us: $link';

const certificateTypes = <String, String>{
  'completion': 'Course Completion',
  'achievement': 'Achievement',
  'topper': 'Topper',
  'participation': 'Participation',
};

String defaultCertificateTitle(String type) => switch (type) {
  'completion' => 'Successfully completed the course',
  'achievement' => 'Outstanding achievement',
  'topper' => 'Topper of the batch',
  _ => 'Active participation',
};

/// Validates the admin's reward item form. Returns field → error.
Map<String, String> validateRewardItem({required String name, required String cost, required String stock, required String imageUrl}) {
  final e = <String, String>{};
  if (name.trim().length < 2) e['name'] = 'Enter a name';
  final c = int.tryParse(cost.trim());
  if (c == null || c < 1 || c > 100000) e['cost'] = 'Cost must be 1 to 100000 points';
  if (stock.trim().isNotEmpty) {
    final s = int.tryParse(stock.trim());
    if (s == null || s < 0) e['stock'] = 'Stock must be 0 or more (blank = unlimited)';
  }
  if (imageUrl.trim().isNotEmpty && !imageUrl.trim().toLowerCase().startsWith('https://')) e['image'] = 'Image link must start with https://';
  return e;
}

/// Validates a manual adjustment: signed whole points (not 0, |n| ≤ 10000) and a reason.
String? validateAdjustment(String points, String reason) {
  final n = int.tryParse(points.trim().replaceAll('+', ''));
  if (n == null || n == 0 || n.abs() > 10000) return 'Enter points between -10000 and 10000 (not 0)';
  if (reason.trim().length < 3) return 'Give a reason (at least 3 characters)';
  return null;
}

/// Google review links people paste: g.page / maps / search.google / goo.gl short links.
bool isLikelyReviewLink(String s) {
  final u = Uri.tryParse(s.trim());
  return u != null && u.scheme == 'https' && u.host.isNotEmpty && RegExp(r'(google\.|g\.page|goo\.gl)').hasMatch(u.host);
}

// ------------------------------------------------------------------------------------------------ data

Future<RewardsBundle> loadRewards(String studentId, {required bool self}) async {
  if (self) {
    // Counts today for the streak even before the shell wires recordDailyActivity (idempotent per IST day).
    try {
      await supabase.rpc('record_daily_activity');
    } catch (_) {}
  }
  final res = await Future.wait<Object?>([
    supabase.rpc('rewards_overview', params: {'p_student': studentId}),
    supabase.rpc('my_challenges', params: {'p_student': studentId}),
    supabase.from('points_ledger').select('id, points, reason, note, created_at').eq('student_id', studentId).order('created_at', ascending: false).limit(100),
    supabase.from('reward_redemptions').select('id, student_id, item_name, cost_points, status, note, created_at').eq('student_id', studentId).order('created_at', ascending: false).limit(30),
    supabase.from('reward_items').select().eq('is_active', true).order('cost_points').limit(100),
  ]);
  return RewardsBundle(
    overview: RewardsOverview.fromJson(Map<String, dynamic>.from(res[0] as Map)),
    challenges: [for (final r in res[1] as List) ChallengeProgress.fromJson(Map<String, dynamic>.from(r as Map))],
    ledger: [for (final r in res[2] as List) LedgerEntry.fromJson(Map<String, dynamic>.from(r as Map))],
    redemptions: [for (final r in res[3] as List) Redemption.fromJson(Map<String, dynamic>.from(r as Map))],
    items: [for (final r in res[4] as List) RewardItem.fromJson(Map<String, dynamic>.from(r as Map))],
  );
}

/// Student id → display name for the admin pickers (active students, paged past the 1000-row cap).
Future<List<({String id, String name, String? avatarUrl})>> loadStudentNames() async {
  final rows = <Map<String, dynamic>>[];
  for (var from = 0; from < 20000; from += 1000) {
    final page = await supabase.from('profiles').select('id, full_name, email, avatar_url').eq('role', 'student').eq('is_active', true).order('full_name').range(from, from + 999);
    rows.addAll(page);
    if (page.length < 1000) break;
  }
  return [
    for (final r in rows) (id: '${r['id']}', name: _str(r['full_name']) ?? '${r['email'] ?? 'Student'}'.split('@').first, avatarUrl: _str(r['avatar_url'])),
  ];
}
