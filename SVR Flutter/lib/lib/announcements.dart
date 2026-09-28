import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../core/api.dart';
import '../core/supabase.dart';
import 'pool.dart';

/// Server limits (`/api/notifications/send` trims to these).
const announceTitleMax = 100;
const announceMessageMax = 500;

/// Most targets one send may name (the server refuses more).
const announceTargetsMax = 500;

/// A ready-made announcement the sender can start from.
class AnnounceTemplate {
  final String label;
  final String title;
  final String message;
  /// Notification type: drives the inbox category and the push channel.
  final String type;
  const AnnounceTemplate({required this.label, required this.title, required this.message, this.type = 'announcement'});
}

const announceTemplates = [
  AnnounceTemplate(label: 'Holiday', title: 'Holiday notice', message: 'The centre will be closed on <date> for <reason>. Classes resume on <date>.'),
  AnnounceTemplate(label: 'Class cancelled', title: 'Class cancelled', message: "Today's class is cancelled. The make-up class will be announced soon.", type: 'class'),
  AnnounceTemplate(label: 'Timing change', title: 'Change in class timing', message: 'From <date>, the class will be held from <time> to <time>. Please be on time.', type: 'class'),
  AnnounceTemplate(label: 'Test', title: 'Test announcement', message: 'A test on <chapter> will be held on <date>. Please prepare well.', type: 'test'),
  AnnounceTemplate(label: 'Fee reminder', title: 'Fee reminder', message: "This month's tuition fee is due. Please pay at the earliest and share the payment details in the app.", type: 'payment'),
  AnnounceTemplate(label: 'Parents meeting', title: 'Parents meeting', message: 'A parents meeting will be held on <date> at <time>. Your presence is requested.'),
];

/// One sent announcement (`announcements` table, migration 20261001_announcements.sql).
class Announcement {
  final String id;
  final String? senderId;
  final String? senderName;
  final String? senderRole;
  final String title;
  final String message;
  final List<String> recipients;
  final String? audienceLabel;
  final String type;
  final String priority;
  final bool includeParents;
  final bool emailed;
  final int recipientCount;
  final String createdAt;

  const Announcement({
    required this.id,
    this.senderId,
    this.senderName,
    this.senderRole,
    required this.title,
    required this.message,
    this.recipients = const [],
    this.audienceLabel,
    this.type = 'announcement',
    this.priority = 'normal',
    this.includeParents = false,
    this.emailed = false,
    this.recipientCount = 0,
    required this.createdAt,
  });

  factory Announcement.fromJson(Map<String, dynamic> j) => Announcement(
    id: (j['id'] ?? '').toString(),
    senderId: j['sender_id'] as String?,
    senderName: j['sender_name'] as String?,
    senderRole: j['sender_role'] as String?,
    title: (j['title'] ?? '').toString(),
    message: (j['message'] ?? '').toString(),
    recipients: [for (final r in (j['recipients'] as List? ?? const [])) r.toString()],
    audienceLabel: j['audience_label'] as String?,
    type: (j['type'] ?? 'announcement').toString(),
    priority: (j['priority'] ?? 'normal').toString(),
    includeParents: j['include_parents'] == true,
    emailed: j['emailed'] == true,
    recipientCount: (j['recipient_count'] as num?)?.toInt() ?? 0,
    createdAt: (j['created_at'] ?? '').toString(),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'sender_id': senderId,
    'sender_name': senderName,
    'sender_role': senderRole,
    'title': title,
    'message': message,
    'recipients': recipients,
    'audience_label': audienceLabel,
    'type': type,
    'priority': priority,
    'include_parents': includeParents,
    'emailed': emailed,
    'recipient_count': recipientCount,
    'created_at': createdAt,
  };

  bool get important => priority == 'high';

  /// "Maths A" as typed by the sender, else a readable form of the raw targets.
  String get audience => (audienceLabel ?? '').trim().isNotEmpty ? audienceLabel!.trim() : describeTargets(recipients);
}

/// Readable audience for raw targets when no label was stored.
String describeTargets(List<String> targets) {
  if (targets.isEmpty) return 'Recipients';
  if (targets.contains('all') && targets.contains('role:parent') && targets.contains('role:tutor')) return 'Everyone';
  int count(String prefix) => targets.where((t) => t.startsWith(prefix)).length;
  final parts = <String>[
    if (targets.contains('all') || targets.contains('role:student')) 'All students',
    if (targets.contains('role:parent')) 'All parents',
    if (targets.contains('role:tutor')) 'All tutors',
    if (count('batch:') case final n when n > 0) n == 1 ? '1 batch' : '$n batches',
    if (count('family:') case final n when n > 0) n == 1 ? '1 family' : '$n families',
    if (count('student:') case final n when n > 0) n == 1 ? '1 student' : '$n students',
  ];
  return parts.isEmpty ? 'Recipients' : parts.join(', ');
}

/// True when [includeParents] changes who is reached: 'family:' targets always include the parents and role
/// targets have none to add.
bool parentsOptionApplies(List<String> targets) => targets.any((t) => t == 'all' || t == 'role:student' || t.startsWith('batch:') || t.startsWith('student:'));

/// Form check; null when the announcement may be sent.
String? validateAnnouncement({required String title, required String message, required List<String> recipients}) {
  if (recipients.isEmpty) return 'Choose who should get this';
  if (recipients.length > announceTargetsMax) return 'Choose at most $announceTargetsMax recipients at a time';
  final t = title.trim(), m = message.trim();
  if (t.length < 3) return 'Add a title (at least 3 characters)';
  if (t.length > announceTitleMax) return 'Keep the title under $announceTitleMax characters';
  if (m.length < 5) return 'Write the message (at least 5 characters)';
  if (m.length > announceMessageMax) return 'Keep the message under $announceMessageMax characters';
  // Templates carry <date>-style blanks: sending one as is would reach families with the blank in it.
  if (RegExp(r'<[a-z ]+>').hasMatch('$t $m')) return 'Fill in the <…> blanks before sending';
  return null;
}

/// Body of `POST /api/notifications/send`. One target goes as a plain string (what every server version
/// understands), several as a list.
Map<String, dynamic> announceBody({
  required String title,
  required String message,
  required List<String> recipients,
  String? audienceLabel,
  String type = 'announcement',
  String priority = 'normal',
  String? link,
  bool includeParents = false,
  bool email = false,
}) => {
  'title': title.trim(),
  'message': message.trim(),
  'recipients': recipients.length == 1 ? recipients.first : recipients,
  'type': type,
  'priority': priority,
  'link': ?link,
  if (includeParents) 'includeParents': true,
  if (email) 'channels': {'email': true},
  'announce': true,
  if ((audienceLabel ?? '').trim().isNotEmpty) 'audienceLabel': audienceLabel!.trim(),
};

class AnnounceResult {
  final int recipientCount;
  final bool emailQueued;
  const AnnounceResult({required this.recipientCount, required this.emailQueued});
}

AnnounceResult _resultOf(Object? json) {
  final m = json is Map ? json : const {};
  return AnnounceResult(recipientCount: (m['recipientCount'] as num?)?.toInt() ?? 0, emailQueued: m['emailQueued'] == true);
}

/// Sends in-app + push (and email when asked) to [recipients]. Throws [ApiError] with the server's reason.
Future<AnnounceResult> sendAnnouncement({
  required String title,
  required String message,
  required List<String> recipients,
  String? audienceLabel,
  String type = 'announcement',
  String priority = 'normal',
  String? link,
  bool includeParents = false,
  bool email = false,
}) async {
  Map<String, dynamic> body(List<String> to) =>
      announceBody(title: title, message: message, recipients: to, audienceLabel: audienceLabel, type: type, priority: priority, link: link, includeParents: includeParents, email: email);
  // A bulk send to a large audience inserts rows and pushes before it answers.
  const timeout = Duration(seconds: 60);
  try {
    return _resultOf(await api<Object?>('/api/notifications/send', body: body(recipients), timeout: timeout));
  } on ApiError catch (e) {
    // A server from before list targets reads a list as "nobody": send the targets one by one instead.
    if (recipients.length < 2 || e.status != 400 || !e.message.toLowerCase().contains('no recipients')) rethrow;
    final results = await runPool(recipients, 4, (r, _) => api<Object?>('/api/notifications/send', body: body([r]), timeout: timeout));
    final sent = [for (final r in results) if (r case Fulfilled(:final value)) _resultOf(value)];
    if (sent.isEmpty) rethrow;
    return AnnounceResult(recipientCount: sent.fold(0, (n, r) => n + r.recipientCount), emailQueued: sent.any((r) => r.emailQueued));
  }
}

/// PostgREST >= 12 answers a missing table with PGRST205; older servers pass Postgres' 42P01 through.
bool isAnnouncementsTableMissing(Object? e) =>
    e is PostgrestException && (e.code == '42P01' || e.code == 'PGRST205' || (e.message.contains('announcements') && (e.message.contains('does not exist') || e.message.contains('schema cache'))));

const _columns = 'id, sender_id, sender_name, sender_role, title, message, recipients, audience_label, type, priority, include_parents, emailed, recipient_count, created_at';

/// History page, newest first; [before] is the `created_at` of the last row already shown (keyset: a new
/// announcement cannot shift the next page). RLS scopes the rows: all for admin, own for a tutor.
Future<List<Announcement>> fetchAnnouncements({String? before, required int limit}) async {
  var q = supabase.from('announcements').select(_columns);
  if (before != null && before.isNotEmpty) q = q.lt('created_at', before);
  final rows = await q.order('created_at', ascending: false).limit(limit);
  return rows.map(Announcement.fromJson).toList();
}

// ---------------------------------------------------------------- audience (pure)

enum AnnounceAudience { everyone, students, batches, parents, tutors, student }

/// Audiences a sender may pick: a tutor reaches only own batches and students (the server enforces it too).
List<AnnounceAudience> audiencesFor({required bool admin}) => admin ? AnnounceAudience.values : const [AnnounceAudience.batches, AnnounceAudience.student];

String audienceName(AnnounceAudience a) => switch (a) {
  AnnounceAudience.everyone => 'Everyone',
  AnnounceAudience.students => 'Students',
  AnnounceAudience.batches => 'Batches',
  AnnounceAudience.parents => 'Parents',
  AnnounceAudience.tutors => 'Tutors',
  AnnounceAudience.student => 'One student',
};

/// Server targets and the sender-facing label for a picked audience. Empty targets = nothing picked yet.
({List<String> targets, String label}) resolveAudience(
  AnnounceAudience audience, {
  Set<String> batchIds = const {},
  Map<String, String> batchNames = const {},
  String? studentId,
  String? studentName,
}) {
  switch (audience) {
    case AnnounceAudience.everyone:
      return (targets: const ['all', 'role:parent', 'role:tutor'], label: 'everyone');
    case AnnounceAudience.students:
      return (targets: const ['all'], label: 'all students');
    case AnnounceAudience.parents:
      return (targets: const ['role:parent'], label: 'all parents');
    case AnnounceAudience.tutors:
      return (targets: const ['role:tutor'], label: 'all tutors');
    case AnnounceAudience.batches:
      // Known batches only, in a stable order: a stale selection cannot name a batch that is gone.
      final ids = [for (final id in batchNames.keys) if (batchIds.contains(id)) id];
      final label = switch (ids.length) {
        0 => 'batches',
        1 || 2 => [for (final id in ids) batchNames[id]!].join(' and '),
        final n => '$n batches',
      };
      return (targets: [for (final id in ids) 'batch:$id'], label: label);
    case AnnounceAudience.student:
      final id = studentId ?? '';
      if (id.isEmpty) return (targets: const [], label: 'a student');
      final name = (studentName ?? '').trim();
      return (targets: ['student:$id'], label: name.isEmpty ? 'the student' : name);
  }
}

// ---------------------------------------------------------------- pickers (data)

typedef AnnounceBatch = ({String id, String name});
typedef AnnounceStudent = ({String id, String name, String? detail});

/// Batches the sender may message: every active batch for an admin, the ones they teach for a tutor.
Future<List<AnnounceBatch>> loadAnnounceBatches({required bool admin, required String uid}) async {
  List<Map<String, dynamic>> rows;
  if (admin) {
    rows = await supabase.from('batches').select('id, name').eq('is_active', true).order('name').limit(500);
  } else {
    final links = await supabase.from('batch_tutors').select('batch_id').eq('tutor_id', uid);
    final ids = [for (final l in links) (l['batch_id'] ?? '').toString()]..removeWhere((id) => id.isEmpty);
    if (ids.isEmpty) return const [];
    rows = await supabase.from('batches').select('id, name').inFilter('id', ids).eq('is_active', true).order('name');
  }
  return [for (final r in rows) (id: (r['id'] ?? '').toString(), name: (r['name'] ?? 'Batch').toString())];
}

/// PostgREST `or=` filters split on commas and brackets, `ilike` reads % and _ as wildcards: searched as text.
String announceSearchTerm(String raw) => raw.replaceAll(RegExp(r'[%_,()*\\"]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

AnnounceStudent _student(Map<String, dynamic> r) {
  final phone = (r['phone'] ?? '').toString().trim();
  return (id: (r['id'] ?? '').toString(), name: (r['full_name'] ?? 'Student').toString(), detail: phone.isEmpty ? null : phone);
}

/// Admin: server-side search over every student (first 30 by name when [query] is empty).
Future<List<AnnounceStudent>> searchAnnounceStudents(String query) async {
  final term = announceSearchTerm(query);
  var q = supabase.from('profiles').select('id, full_name, phone').eq('role', 'student');
  if (term.isNotEmpty) q = q.or('full_name.ilike.%$term%,phone.ilike.%$term%');
  final rows = await q.order('full_name').limit(30);
  return rows.map(_student).toList();
}

/// Tutor: the active students of the batches they teach (bounded by their own batches), by name.
Future<List<AnnounceStudent>> loadTutorStudents(String uid) async {
  final links = await supabase.from('batch_tutors').select('batch_id').eq('tutor_id', uid);
  final batchIds = [for (final l in links) (l['batch_id'] ?? '').toString()]..removeWhere((id) => id.isEmpty);
  if (batchIds.isEmpty) return const [];
  final ids = <String>{};
  for (var from = 0; ; from += 1000) {
    final page = await supabase.from('enrollments').select('student_id').inFilter('batch_id', batchIds).eq('is_active', true).order('student_id').range(from, from + 999);
    ids.addAll([for (final e in page) (e['student_id'] ?? '').toString()]);
    if (page.length < 1000) break;
  }
  ids.remove('');
  final all = ids.toList();
  final chunks = [for (var i = 0; i < all.length; i += 200) all.sublist(i, i + 200 > all.length ? all.length : i + 200)];
  final pages = await Future.wait([for (final c in chunks) supabase.from('profiles').select('id, full_name, phone').inFilter('id', c)]);
  return [for (final p in pages) ...p.map(_student)]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}
