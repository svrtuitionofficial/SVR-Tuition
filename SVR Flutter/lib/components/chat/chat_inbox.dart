/// Pure helpers for the chat lists (who has unread messages, in what order). No Flutter, no I/O.
library;

/// Unread messages per sender from narrow rows (`sender_id` only). [only] keeps known peers (a student's tutors).
Map<String, int> unreadBySender(Iterable<Map<String, dynamic>> rows, {Set<String>? only}) {
  final out = <String, int>{};
  for (final r in rows) {
    final from = r['sender_id'];
    if (from is! String || from.isEmpty || (only != null && !only.contains(from))) continue;
    out[from] = (out[from] ?? 0) + 1;
  }
  return out;
}

/// Sender ids, most unread first (ties by id, so the order is stable between refreshes). At most [limit].
List<String> sendersByUnread(Map<String, int> unread, {int limit = 30}) {
  final ids = unread.keys.toList()
    ..sort((a, b) {
      final d = unread[b]!.compareTo(unread[a]!);
      return d != 0 ? d : a.compareTo(b);
    });
  return ids.length > limit ? ids.sublist(0, limit) : ids;
}

/// [pinned] (conversations with unread messages) first, then [page] without the ones already pinned.
List<T> pinUnreadFirst<T>(List<T> pinned, List<T> page, String Function(T) idOf) {
  if (pinned.isEmpty) return page;
  final top = {for (final p in pinned) idOf(p)};
  return [...pinned, for (final p in page) if (!top.contains(idOf(p))) p];
}

/// "99+" past two digits: the badge keeps its width on a 320 dp row.
String unreadLabel(int n) => n > 99 ? '99+' : '$n';
