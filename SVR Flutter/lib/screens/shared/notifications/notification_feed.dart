import '../../../core/supabase.dart';
import '../../../lib/date_utils.dart';
import '../../../models/profile.dart';
import '../../../lib/my_batches.dart';

/// [academic], [attendance] and [fees] come from a stored row's `type`/`link` (see [kindFor]).
enum NotificationKind { message, homeworkDue, testDue, result, announcement, general, academic, attendance, fees }

/// Which table owns a row's read state: `messages.is_read`, `notifications.read`, or none (schedule reminders).
enum NotificationSource { message, stored, reminder }

final _attendanceRe = RegExp(r'attendance|\blate\b|\blate[_-]|absent');
final _chatRe = RegExp(r'\b(chat|message)');
final _feesRe = RegExp(r'\bfees?\b|\b(payment|dues|invoice|receipt)');
final _resultRe = RegExp(r'\b(result|mark|grade|report|score)');
final _academicRe = RegExp(r'\b(homework|tests?\b|test[_-]|quiz|class|exam|summary|assignment|doubt|material|leave)');

/// Category of a stored `notifications` row from its existing `type` and `link` (no extra columns). The type
/// decides first, then the deep link; anything unrecognised is an announcement.
NotificationKind kindFor(String? type, String? link) {
  NotificationKind? match(String v) => v.isEmpty
      ? null
      : _attendanceRe.hasMatch(v) || v.contains('/attendance')
          ? NotificationKind.attendance
          : _chatRe.hasMatch(v)
              ? NotificationKind.message
              : _feesRe.hasMatch(v) || v.contains('/payments') || v.contains('/fees')
                  ? NotificationKind.fees
                  : _resultRe.hasMatch(v)
                      ? NotificationKind.result
                      : _academicRe.hasMatch(v)
                          ? NotificationKind.academic
                          : null;
  // `test_paper` and `fee-reminder` alike: underscores would otherwise defeat the word boundaries.
  return match((type ?? '').toLowerCase().replaceAll('_', '-')) ?? match((link ?? '').toLowerCase()) ?? NotificationKind.announcement;
}

class NotificationItem {
  final String id;
  final String title;
  final String message;
  final String createdAt;
  final String? link;
  final NotificationKind kind;
  final bool isRead;
  final String? senderName;

  /// Epoch ms of [createdAt], parsed once: sorting and day-grouping run on every rebuild of the feed.
  final int at;

  NotificationItem({required this.id, required this.title, required this.message, required this.createdAt, this.link, required this.kind, required this.isRead, this.senderName})
      : at = DateTime.tryParse(createdAt)?.millisecondsSinceEpoch ?? 0;

  NotificationItem copyWith({bool? isRead, String? title, String? message}) =>
      NotificationItem(id: id, title: title ?? this.title, message: message ?? this.message, createdAt: createdAt, link: link, kind: kind, isRead: isRead ?? this.isRead, senderName: senderName);

  NotificationItem read() => isRead ? this : copyWith(isRead: true);

  NotificationSource get source => id.startsWith('msg-')
      ? NotificationSource.message
      : id.startsWith('notif-')
          ? NotificationSource.stored
          : NotificationSource.reminder;

  /// Primary key of the backing row (`msg-<uuid>` → `<uuid>`).
  String get rowId => id.substring(id.indexOf('-') + 1);

  /// Homework-due / upcoming-test items are derived from the schedule on every load and have no stored
  /// read state, so counting them as unread meant "Mark all read" never reached "All caught up".
  bool get isReminder => kind == NotificationKind.homeworkDue || kind == NotificationKind.testDue;

  bool get isUnread => !isRead && !isReminder;

  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'message': message, 'createdAt': createdAt, 'link': link, 'kind': kind.name, 'isRead': isRead, 'senderName': senderName};

  factory NotificationItem.fromJson(Map<String, dynamic> j) => NotificationItem(
        id: j['id'] as String,
        title: j['title'] as String,
        message: j['message'] as String,
        createdAt: j['createdAt'] as String,
        link: j['link'] as String?,
        kind: NotificationKind.values.asNameMap()[j['kind']] ?? NotificationKind.general,
        isRead: j['isRead'] == true,
        senderName: j['senderName'] as String?,
      );
}

// Sender names outlive a single load: realtime inserts, paging and refetches only query profiles never seen.
final _senderNames = <String, String?>{};

String _fallbackSender(UserRole role) => role == UserRole.tutor || role == UserRole.admin ? 'Student' : 'Tutor';

Future<void> _resolveSenders(Iterable<String> ids) async {
  final missing = ids.where((id) => !_senderNames.containsKey(id)).toSet().toList();
  if (missing.isEmpty) return;
  final profiles = await supabase.from('profiles').select('id, full_name').inFilter('id', missing);
  for (final id in missing) {
    _senderNames[id] = null;
  }
  for (final p in profiles) {
    _senderNames[p['id'] as String] = p['full_name'] as String?;
  }
}

/// `messages` row → feed item. Also used for realtime INSERT payloads.
NotificationItem messageItem(Map<String, dynamic> m, UserRole role) {
  final fallback = _fallbackSender(role);
  final stored = _senderNames[m['sender_id']];
  final name = stored == null || stored.isEmpty ? fallback : stored;
  final text = m['text'] as String?;
  final attachment = m['attachment_name'] as String?;
  return NotificationItem(
    id: 'msg-${m['id']}',
    title: 'Message from $name',
    message: text != null && text.isNotEmpty ? text : (attachment != null ? 'Attached file: $attachment' : 'New message received'),
    createdAt: m['created_at'] as String,
    link: '/${role.name}/chat',
    kind: NotificationKind.message,
    isRead: m['is_read'] == true,
    senderName: name,
  );
}

/// `notifications` row → feed item. Also used for realtime INSERT payloads.
NotificationItem storedItem(Map<String, dynamic> n) {
  final title = n['title'] as String?;
  final message = n['message'] as String?;
  return NotificationItem(
    id: 'notif-${n['id']}',
    title: title != null && title.isNotEmpty ? title : 'Tuition Update',
    message: message != null && message.isNotEmpty ? message : 'You have an update.',
    createdAt: n['created_at'] as String,
    link: n['link'] as String?,
    kind: kindFor(n['type'] as String?, n['link'] as String?),
    isRead: n['read'] == true,
    senderName: n['sender_name'] as String?,
  );
}

Future<List<NotificationItem>> _messages(String uid, UserRole role, {required int limit, String? before}) async {
  var q = supabase.from('messages').select('id, sender_id, receiver_id, text, attachment_name, is_read, created_at').eq('receiver_id', uid);
  if (before != null) q = q.lt('created_at', before);
  final rows = await q.order('created_at', ascending: false).limit(limit);
  await _resolveSenders(rows.map((m) => m['sender_id']).whereType<String>());
  return [for (final m in rows) messageItem(m, role)];
}

Future<List<NotificationItem>> _stored(String uid, {required int limit, String? before}) async {
  var q = supabase.from('notifications').select('id, title, message, type, link, read, created_at, sender_name').eq('user_id', uid);
  if (before != null) q = q.lt('created_at', before);
  final rows = await q.order('created_at', ascending: false).limit(limit);
  return [for (final n in rows) storedItem(n)];
}

Future<List<NotificationItem>> _reminders(String uid, UserRole role) async {
  if (role != UserRole.student) return const [];
  final enr = await studentEnrollmentRows(uid);
  final batchIds = enr.map((e) => e['batch_id'] as String).toList();
  if (batchIds.isEmpty) return const [];
  final today = getTodayIST();
  final tomorrow = getTomorrowIST();
  final results = await Future.wait([
    supabase.from('homework').select('id, title, due_date').inFilter('batch_id', batchIds).gte('due_date', today).lte('due_date', tomorrow).limit(5),
    supabase.from('test_papers').select('id, title, test_date').inFilter('batch_id', batchIds).gte('test_date', today).order('test_date', ascending: true).limit(3),
  ]);
  final now = DateTime.now().toUtc().toIso8601String();
  return [
    for (final h in results[0])
      () {
        final dueToday = '${h['due_date']}'.substring(0, 10) == today;
        return NotificationItem(
          id: 'hw-${h['id']}',
          title: dueToday ? '⏰ Homework Due Today' : '📅 Homework Due Tomorrow',
          message: '"${h['title']}" is due ${dueToday ? 'today' : 'tomorrow'}. Click to upload submission.',
          createdAt: now,
          link: '/student/homework',
          kind: NotificationKind.homeworkDue,
          isRead: false,
        );
      }(),
    for (final t in results[1])
      NotificationItem(
        id: 'test-${t['id']}',
        title: '📝 Upcoming Test Paper',
        message: '"${t['title']}" is scheduled on ${t['test_date']}. Prepare well!',
        createdAt: now,
        link: '/student/test-papers',
        kind: NotificationKind.testDue,
        isRead: false,
      ),
  ];
}

List<NotificationItem> sortFeed(Iterable<NotificationItem> items) => items.toList()..sort((a, b) => b.at.compareTo(a.at));

/// Ported from NotificationPageClient (all roles): newest messages + stored notifications + (students)
/// homework/test reminders, as keyset pages: newest first, strictly older than [after] (the last row shown).
/// Each source is asked for [size] rows and the merge keeps the newest [size]: rows cut from one source come
/// back on the next page, so the two streams interleave correctly and a realtime insert cannot shift a page.
/// Schedule reminders (students) ride on the first page only.
Future<List<NotificationItem>> fetchFeedPage(String uid, UserRole role, {NotificationItem? after, required int size}) async {
  final before = after?.createdAt;
  // Started first so it runs alongside the two row queries; a reminder failure must not blank the inbox.
  final reminders = after == null ? _reminders(uid, role).catchError((Object _) => const <NotificationItem>[]) : null;
  final parts = await Future.wait([
    _messages(uid, role, limit: size, before: before),
    _stored(uid, limit: size, before: before),
  ], eagerError: true);
  final rows = sortFeed(parts.expand((p) => p));
  final page = rows.length > size ? rows.sublist(0, size) : rows;
  return reminders == null ? page : [...await reminders, ...page];
}

/// Merge by id (incoming wins) and re-sort; returns [prev] itself when nothing changed so callers can skip a rebuild.
List<NotificationItem> mergeFeed(List<NotificationItem> prev, Iterable<NotificationItem> incoming) {
  if (incoming.isEmpty) return prev;
  final byId = {for (final i in prev) i.id: i};
  for (final i in incoming) {
    byId[i.id] = i;
  }
  return sortFeed(byId.values);
}

/// Resolve sender names for realtime message inserts before they are turned into items.
Future<void> resolveSenders(Iterable<String> ids) => _resolveSenders(ids);

enum NotificationGroup { dueSoon, today, yesterday, thisWeek, earlier }

extension NotificationGroupLabel on NotificationGroup {
  String get label => switch (this) {
        NotificationGroup.dueSoon => 'Due soon',
        NotificationGroup.today => 'Today',
        NotificationGroup.yesterday => 'Yesterday',
        NotificationGroup.thisWeek => 'Earlier this week',
        NotificationGroup.earlier => 'Earlier',
      };
}

const _dayMs = Duration.millisecondsPerDay;
const _weekMs = 6 * Duration.millisecondsPerDay;

/// Schedule reminders pin to the top; everything else buckets by the device's calendar day.
NotificationGroup groupOf(NotificationItem item, int startOfTodayMs) => item.isReminder
    ? NotificationGroup.dueSoon
    : switch (startOfTodayMs - item.at) {
        <= 0 => NotificationGroup.today,
        <= _dayMs => NotificationGroup.yesterday,
        <= _weekMs => NotificationGroup.thisWeek,
        _ => NotificationGroup.earlier,
      };
