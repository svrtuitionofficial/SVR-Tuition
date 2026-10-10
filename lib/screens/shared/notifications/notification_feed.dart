import '../../../core/supabase.dart';
import '../../../lib/date_utils.dart';
import '../../../models/profile.dart';
import '../../../lib/my_batches.dart';

enum NotificationKind { message, homeworkDue, testDue, result, announcement, general }

/// Which table owns a row's read state: `messages.is_read`, `notifications.read`, or none (schedule reminders).
enum NotificationSource { message, stored, reminder }

const kMessagePage = 20;
const kStoredPage = 30;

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
        id: j['id']?.toString() ?? '',
        title: j['title']?.toString() ?? '',
        message: j['message']?.toString() ?? '',
        createdAt: j['createdAt']?.toString() ?? '',
        link: j['link']?.toString(),
        kind: NotificationKind.values.asNameMap()[j['kind']] ?? NotificationKind.general,
        isRead: j['isRead'] == true,
        senderName: j['senderName']?.toString(),
      );
}

// Sender names outlive a single load: realtime inserts, paging and refetches only query profiles never seen.
final _senderNames = <String, String?>{};

String _fallbackSender(UserRole role) => role == UserRole.tutor || role == UserRole.admin ? 'Student' : 'Tutor';

Future<void> _resolveSenders(Iterable<String> ids) async {
  final missing = ids.where((id) => !_senderNames.containsKey(id)).toSet().toList();
  if (missing.isEmpty) return;
  try {
    final profiles = await supabase.from('profiles').select('id, full_name').inFilter('id', missing);
    for (final id in missing) {
      _senderNames[id] = null;
    }
    for (final p in profiles) {
      _senderNames[p['id']?.toString() ?? ''] = p['full_name']?.toString();
    }
  } catch (_) {
    for (final id in missing) {
      _senderNames[id] = null;
    }
  }
}

/// `messages` row → feed item. Also used for realtime INSERT payloads.
NotificationItem messageItem(Map<String, dynamic> m, UserRole role) {
  final fallback = _fallbackSender(role);
  final senderId = m['sender_id']?.toString();
  final stored = senderId != null ? _senderNames[senderId] : null;
  final name = stored == null || stored.isEmpty ? fallback : stored;
  final text = m['text']?.toString();
  final attachment = m['attachment_name']?.toString();
  return NotificationItem(
    id: 'msg-${m['id']}',
    title: 'Message from $name',
    message: text != null && text.isNotEmpty ? text : (attachment != null && attachment.isNotEmpty ? 'Attached file: $attachment' : 'New message received'),
    createdAt: m['created_at']?.toString() ?? DateTime.now().toUtc().toIso8601String(),
    link: '/${role.name}/chat',
    kind: NotificationKind.message,
    isRead: m['is_read'] == true,
    senderName: name,
  );
}

/// `notifications` row → feed item. Also used for realtime INSERT payloads.
NotificationItem storedItem(Map<String, dynamic> n) {
  final title = n['title']?.toString();
  final message = n['message']?.toString();
  return NotificationItem(
    id: 'notif-${n['id']}',
    title: title != null && title.isNotEmpty ? title : 'Tuition Update',
    message: message != null && message.isNotEmpty ? message : 'You have an update.',
    createdAt: n['created_at']?.toString() ?? DateTime.now().toUtc().toIso8601String(),
    link: n['link']?.toString(),
    kind: NotificationKind.announcement,
    isRead: n['read'] == true || n['is_read'] == true,
    senderName: n['sender_name']?.toString(),
  );
}

Future<List<NotificationItem>> _messages(String uid, UserRole role, {required int limit, String? before}) async {
  var q = supabase.from('messages').select('id, sender_id, receiver_id, text, attachment_name, is_read, created_at').eq('receiver_id', uid);
  if (before != null) q = q.lt('created_at', before);
  final rows = await q.order('created_at', ascending: false).limit(limit);
  await _resolveSenders(rows.map((m) => m['sender_id']?.toString()).whereType<String>());
  return [for (final m in rows) messageItem(m, role)];
}

Future<List<NotificationItem>> _stored(String uid, {required int limit, String? before}) async {
  var q = supabase.from('notifications').select('id, title, message, link, read, created_at, sender_name').eq('user_id', uid);
  if (before != null) q = q.lt('created_at', before);
  final rows = await q.order('created_at', ascending: false).limit(limit);
  return [for (final n in rows) storedItem(n)];
}

Future<List<NotificationItem>> _reminders(String uid, UserRole role) async {
  if (role != UserRole.student) return const [];
  try {
    final enr = await studentEnrollmentRows(uid);
    final batchIds = enr.map((e) => e['batch_id']?.toString()).whereType<String>().where((id) => id.isNotEmpty).toList();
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
          final rawDue = h['due_date']?.toString() ?? '';
          final dueToday = rawDue.length >= 10 && rawDue.substring(0, 10) == today;
          return NotificationItem(
            id: 'hw-${h['id']}',
            title: dueToday ? '⏰ Homework Due Today' : '📅 Homework Due Tomorrow',
            message: '"${h['title'] ?? 'Homework'}" is due ${dueToday ? 'today' : 'tomorrow'}. Click to upload submission.',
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
          message: '"${t['title'] ?? 'Test Paper'}" is scheduled on ${t['test_date']}. Prepare well!',
          createdAt: now,
          link: '/student/test-papers',
          kind: NotificationKind.testDue,
          isRead: false,
        ),
    ];
  } catch (_) {
    return const [];
  }
}

List<NotificationItem> sortFeed(Iterable<NotificationItem> items) => items.toList()..sort((a, b) => b.at.compareTo(a.at));

/// Ported from NotificationPageClient (all roles): newest messages + stored notifications + (students)
/// homework/test reminders. The three sources load in parallel (they were a five-hop waterfall).
/// [messageLimit]/[storedLimit] grow with paging so a refetch keeps every row the user already scrolled to.
Future<List<NotificationItem>> fetchNotificationFeed(String uid, UserRole role, {int messageLimit = kMessagePage, int storedLimit = kStoredPage}) async {
  final parts = await Future.wait([
    _messages(uid, role, limit: messageLimit).catchError((_) => <NotificationItem>[]),
    _stored(uid, limit: storedLimit).catchError((_) => <NotificationItem>[]),
    _reminders(uid, role).catchError((_) => <NotificationItem>[]),
  ]);
  return sortFeed(parts.expand((p) => p));
}

/// One page older than the given cursors; a null cursor skips that source (already exhausted).
Future<({List<NotificationItem> items, int messages, int stored})> fetchOlderNotifications(String uid, UserRole role, {String? messagesBefore, String? storedBefore}) async {
  final parts = await Future.wait([
    messagesBefore == null ? Future.value(const <NotificationItem>[]) : _messages(uid, role, limit: kMessagePage, before: messagesBefore),
    storedBefore == null ? Future.value(const <NotificationItem>[]) : _stored(uid, limit: kStoredPage, before: storedBefore),
  ], eagerError: true);
  return (items: [...parts[0], ...parts[1]], messages: parts[0].length, stored: parts[1].length);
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
