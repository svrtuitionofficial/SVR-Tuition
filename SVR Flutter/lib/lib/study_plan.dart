/// Per-exam study plan: a topic checklist kept on this phone (Storage, under the read-cache prefix so sign-out
/// wipes it). Prefilled from the exam description the first time it is opened.
library;

import '../core/storage.dart';

class StudyItem {
  final String text;
  final bool done;
  const StudyItem(this.text, {this.done = false});

  StudyItem copyWith({String? text, bool? done}) => StudyItem(text ?? this.text, done: done ?? this.done);

  // Short keys, and never `at`: Storage.pruneCache treats `{at, ...}` maps as expiring read-cache entries.
  Map<String, dynamic> toJson() => {'t': text, 'd': done};

  static StudyItem? fromJson(Object? j) {
    if (j is! Map) return null;
    final t = j['t'];
    return t is String && t.trim().isNotEmpty ? StudyItem(t, done: j['d'] == true) : null;
  }

  @override
  bool operator ==(Object other) => other is StudyItem && other.text == text && other.done == done;

  @override
  int get hashCode => Object.hash(text, done);
}

const studyTopicMaxLength = 120;
const studyPlanMaxItems = 40;

final _split = RegExp(r'[\n\r,;]+');
final _bullet = RegExp(r'^\s*(?:[-*•·]+|\d{1,2}[.)])\s*');

/// Topics from an exam description: one per line / comma / semicolon, bullets and numbering stripped,
/// duplicates (case-insensitive) dropped.
List<StudyItem> prefillTopics(String? description) {
  if (description == null || description.trim().isEmpty) return const [];
  final seen = <String>{};
  final out = <StudyItem>[];
  for (final raw in description.split(_split)) {
    var t = raw.replaceFirst(_bullet, '').trim();
    if (t.isEmpty) continue;
    if (t.length > studyTopicMaxLength) t = t.substring(0, studyTopicMaxLength).trim();
    if (!seen.add(t.toLowerCase())) continue;
    out.add(StudyItem(t));
    if (out.length >= studyPlanMaxItems) break;
  }
  return out;
}

({int done, int total}) studyProgress(List<StudyItem> items) => (done: items.where((i) => i.done).length, total: items.length);

String studyPlanKey(String uid, String planId) => '${StorageKeys.cachePrefix}study-plan:$uid:$planId';

/// The saved plan, or null when this exam has never been opened on this phone.
List<StudyItem>? readStudyPlan(String uid, String planId) {
  final raw = Storage.getJSONSync<Object?>(studyPlanKey(uid, planId), null);
  if (raw is! List) return null;
  return [for (final j in raw) ?StudyItem.fromJson(j)];
}

/// Saved plan, else the description prefill.
List<StudyItem> loadStudyPlan(String uid, String planId, String? description) => readStudyPlan(uid, planId) ?? prefillTopics(description);

Future<void> saveStudyPlan(String uid, String planId, List<StudyItem> items) =>
    Storage.setJSON(studyPlanKey(uid, planId), [for (final i in items.take(studyPlanMaxItems)) i.toJson()]);
