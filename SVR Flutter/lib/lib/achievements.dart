/// Parent-visible achievements: a newly earned badge, a streak milestone or a met weekly goal is reported once
/// to `POST /api/student/achievements` (the server notifies linked parents once per key). Fire-and-forget: old
/// servers answer 404 and any failure is ignored. A local set of reported keys keeps it to one call per key.
library;

import 'dart:async';

import '../core/api.dart';
import '../core/storage.dart';
import 'badges.dart';
import 'date_utils.dart';
import 'student_streak.dart';

class Achievement {
  final String key;
  final String title;
  const Achievement(this.key, this.title);

  @override
  bool operator ==(Object other) => other is Achievement && other.key == key && other.title == title;

  @override
  int get hashCode => Object.hash(key, title);

  @override
  String toString() => 'Achievement($key, $title)';
}

const achievementTitleMax = 80;

/// Streak / goal badges are reported as milestones (below), not a second time as badges.
const _milestoneKinds = {BadgeKind.studyStreak7, BadgeKind.studyStreak30, BadgeKind.weeklyGoal};

String _clip(String s) => s.length <= achievementTitleMax ? s : '${s.substring(0, achievementTitleMax - 1).trimRight()}…';

/// Achievements earned now and not yet in [reported], in a stable order.
/// Keys: `streak:<days>:<day the milestone was reached>` (stable for one run of active days),
/// `goal:<ISO week>`, `badge:<kind>:<YYYY-MM>` (badges are monthly).
List<Achievement> newAchievements({StudyStreak? streak, List<EarnedBadge> badges = const [], required String todayIso, Set<String> reported = const {}}) {
  final out = <Achievement>[];
  final seen = <String>{...reported};
  void add(String key, String title) {
    if (seen.add(key)) out.add(Achievement(key, _clip(title)));
  }

  if (streak != null && streak.runStart != null) {
    for (final m in streakMilestones) {
      if (streak.current >= m) add('streak:$m:${addDaysIST(m - 1, streak.runStart)}', '$m-day study streak');
    }
  }
  if (streak != null && streak.weekActive > 0 && streak.goalMet) {
    add('goal:${isoWeekKey(todayIso)}', 'Weekly study goal met (${streak.weekActive}/${streak.weeklyGoal} days)');
  }
  final month = todayIso.substring(0, 7);
  for (final b in badges) {
    if (_milestoneKinds.contains(b.kind)) continue;
    add('badge:${b.kind.name}:$month', '${b.title} badge: ${b.detail}');
  }
  return out;
}

String reportedAchievementsKey(String uid) => '${StorageKeys.cachePrefix}achievements-reported:$uid';

/// Newest keys kept; older ones are for weeks/months that can never be earned again.
const _reportedKeep = 200;

Set<String> readReportedAchievements(String uid) => {...?Storage.getJSONSync<List<dynamic>?>(reportedAchievementsKey(uid), null)?.whereType<String>()};

/// Keys being sent in this process: two widgets reporting the same badge at once make one call.
final _sending = <String>{};

/// Reports what [newAchievements] finds for [uid]. Never throws, never awaits the network for the caller.
void reportAchievements(String uid, {StudyStreak? streak, List<EarnedBadge> badges = const [], String? todayIso}) {
  if (uid.isEmpty) return;
  final reported = readReportedAchievements(uid);
  final fresh = [
    for (final a in newAchievements(streak: streak, badges: badges, todayIso: todayIso ?? getTodayIST(), reported: reported))
      if (_sending.add('$uid|${a.key}')) a,
  ];
  if (fresh.isEmpty) return;
  // Marked before sending: "at most once per key" wins over "certainly delivered" (the server dedupes too).
  final all = [...reported, for (final a in fresh) a.key];
  unawaited(Storage.setJSON(reportedAchievementsKey(uid), all.length > _reportedKeep ? all.sublist(all.length - _reportedKeep) : all));
  for (final a in fresh) {
    unawaited(api<Object?>('/api/student/achievements', body: {'key': a.key, 'title': a.title}).then<void>((_) {}, onError: (_) {}));
  }
}
