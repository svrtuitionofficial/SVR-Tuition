import 'package:intl/intl.dart';

/// Chat row as the conversation UI sees it (RN `ChatMessage`): a `messages` row plus the two
/// optimistic flags the sender keeps locally.
class ChatMessage {
  final String id;
  final String senderId;
  final String receiverId;
  final String? text;
  final String? attachmentUrl;
  final String? attachmentName;
  final bool isRead;
  /// Set by the receiver's device once it has fetched the message (double grey tick).
  final String? deliveredAt;
  /// Soft "delete for everyone": content is cleared and both sides show a placeholder.
  final String? deletedAt;
  final String createdAt;
  /// The message this one quotes (`messages.reply_to_id`); null when not a reply or before the migration.
  final String? replyToId;
  final bool isPending;
  final bool isFailed;

  const ChatMessage({
    required this.id,
    required this.senderId,
    required this.receiverId,
    this.text,
    this.attachmentUrl,
    this.attachmentName,
    this.isRead = false,
    this.deliveredAt,
    this.deletedAt,
    required this.createdAt,
    this.replyToId,
    this.isPending = false,
    this.isFailed = false,
  });

  factory ChatMessage.fromJson(Map<String, dynamic> j) => ChatMessage(
        id: (j['id'] ?? '').toString(),
        senderId: (j['sender_id'] ?? '').toString(),
        receiverId: (j['receiver_id'] ?? '').toString(),
        text: j['text'] as String?,
        attachmentUrl: j['attachment_url'] as String?,
        attachmentName: j['attachment_name'] as String?,
        isRead: (j['is_read'] as bool?) ?? false,
        deliveredAt: j['delivered_at'] as String?,
        deletedAt: j['deleted_at'] as String?,
        createdAt: (j['created_at'] ?? DateTime.now().toUtc().toIso8601String()).toString(),
        replyToId: j['reply_to_id'] as String?,
        isPending: (j['is_pending'] as bool?) ?? false,
        isFailed: (j['is_failed'] as bool?) ?? false,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'sender_id': senderId,
        'receiver_id': receiverId,
        'text': text,
        'attachment_url': attachmentUrl,
        'attachment_name': attachmentName,
        'is_read': isRead,
        'delivered_at': deliveredAt,
        'deleted_at': deletedAt,
        'created_at': createdAt,
        'reply_to_id': replyToId,
        'is_pending': isPending,
        'is_failed': isFailed,
      };

  /// `{ ...m, field: value }`. Nullable text/attachment fields use the `clear*` flags to set null.
  ChatMessage copyWith({
    String? id,
    String? text,
    bool clearText = false,
    String? attachmentUrl,
    bool clearAttachmentUrl = false,
    String? attachmentName,
    bool clearAttachmentName = false,
    bool? isRead,
    String? deliveredAt,
    String? deletedAt,
    String? createdAt,
    String? replyToId,
    bool? isPending,
    bool? isFailed,
  }) =>
      ChatMessage(
        id: id ?? this.id,
        senderId: senderId,
        receiverId: receiverId,
        text: clearText ? null : (text ?? this.text),
        attachmentUrl: clearAttachmentUrl ? null : (attachmentUrl ?? this.attachmentUrl),
        attachmentName: clearAttachmentName ? null : (attachmentName ?? this.attachmentName),
        isRead: isRead ?? this.isRead,
        deliveredAt: deliveredAt ?? this.deliveredAt,
        deletedAt: deletedAt ?? this.deletedAt,
        createdAt: createdAt ?? this.createdAt,
        replyToId: replyToId ?? this.replyToId,
        isPending: isPending ?? this.isPending,
        isFailed: isFailed ?? this.isFailed,
      );

  DateTime get createdDate => (DateTime.tryParse(createdAt) ?? DateTime.now()).toLocal();
}

/// Merge a realtime UPDATE row (ticks, delete-for-everyone) into a local message.
ChatMessage applyMessageUpdate(ChatMessage x, Map<String, dynamic> m) {
  final deleted = m['deleted_at'] as String?;
  // Unchanged row keeps its instance, so its bubble is not rebuilt.
  if (deleted == null && ((m['is_read'] as bool?) ?? x.isRead) == x.isRead && ((m['delivered_at'] as String?) ?? x.deliveredAt) == x.deliveredAt) return x;
  final next = x.copyWith(isRead: (m['is_read'] as bool?) ?? x.isRead, deliveredAt: (m['delivered_at'] as String?) ?? x.deliveredAt);
  final deletedAt = m['deleted_at'] as String?;
  if (deletedAt == null) return next;
  return next.copyWith(deletedAt: deletedAt, clearText: true, clearAttachmentUrl: true, clearAttachmentName: true);
}

/// Message being replied to, with its sender label resolved ("You" / peer name) for the composer bar.
typedef ChatReply = ({ChatMessage message, String sender});

class ConversationPeer {
  final String id;
  final String name;
  final String? email;
  final String roleLabel;
  final String? profileChip;
  final String? statusLine;
  const ConversationPeer({required this.id, required this.name, this.email, required this.roleLabel, this.profileChip, this.statusLine});
}

String chatSenderLabel(ChatMessage m, ConversationPeer peer) => m.senderId == peer.id ? peer.name : 'You';

final _space = RegExp(r'\s+');

/// One-line preview of a message for reply quotes: text with whitespace collapsed, else the attachment.
String chatSnippet(ChatMessage m) {
  final t = (m.text ?? '').trim();
  if (t.isNotEmpty) return (t.length > 200 ? t.substring(0, 200) : t).replaceAll(_space, ' ');
  if (m.attachmentUrl != null) return isImageAttachment(m.attachmentName, m.attachmentUrl) ? '📷 Photo' : '📎 ${m.attachmentName ?? 'Attachment'}';
  return 'Message';
}

/// Loaded (non-deleted) messages whose text contains [q], case-insensitive.
List<ChatMessage> searchLoadedMessages(List<ChatMessage> messages, String q) {
  final needle = q.toLowerCase();
  return [for (final m in messages) if ((m.deletedAt ?? '').isEmpty && (m.text ?? '').toLowerCase().contains(needle)) m];
}

/// Local hits plus server hits, deduped by id, newest first.
List<ChatMessage> mergeChatSearch(List<ChatMessage> local, List<ChatMessage> remote) {
  final seen = <String>{};
  final out = [for (final m in [...local, ...remote]) if (seen.add(m.id)) m];
  out.sort((a, b) => b.createdDate.compareTo(a.createdDate));
  return out;
}

final _imageRe = RegExp(r'\.(png|jpe?g|webp|gif|svg)$', caseSensitive: false);

bool isImageAttachment(String? name, String? url) {
  final target = ((name != null && name.isNotEmpty) ? name : (url ?? '')).split('?')[0].toLowerCase();
  return _imageRe.hasMatch(target);
}

// Built once: DateFormat parses its pattern on construction, and these run for every bubble and day chip.
final _dayFmt = DateFormat('MMM d');
final _timeFmt = DateFormat('hh:mm a');

bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// Today / Yesterday / "Mar 12" (en-US short month, numeric day).
String chatDayLabel(String iso) {
  final d = (DateTime.tryParse(iso) ?? DateTime.now()).toLocal();
  final now = DateTime.now();
  if (_sameDay(d, now)) return 'Today';
  if (_sameDay(d, now.subtract(const Duration(days: 1)))) return 'Yesterday';
  return _dayFmt.format(d);
}

/// `toLocaleTimeString('en-IN', { hour: '2-digit', minute: '2-digit', hour12: true })` → "09:05 am".
String chatTime(String iso) {
  final d = (DateTime.tryParse(iso) ?? DateTime.now()).toLocal();
  return _timeFmt.format(d).toLowerCase();
}

/// `d.toDateString()` equivalent key for grouping rows by day.
String chatDayKey(String iso) {
  final d = (DateTime.tryParse(iso) ?? DateTime.now()).toLocal();
  return '${d.year}-${d.month}-${d.day}';
}
