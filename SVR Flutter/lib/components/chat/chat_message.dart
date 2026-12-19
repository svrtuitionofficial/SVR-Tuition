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
  final String? editedAt;
  final String? deliveredAt;
  /// Soft "delete for everyone": content is cleared and both sides show a placeholder.
  final String? deletedAt;
  final String createdAt;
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
    this.editedAt,
    this.deliveredAt,
    this.deletedAt,
    required this.createdAt,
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
        editedAt: j['edited_at'] as String?,
        deliveredAt: j['delivered_at'] as String?,
        deletedAt: j['deleted_at'] as String?,
        createdAt: (j['created_at'] ?? DateTime.now().toUtc().toIso8601String()).toString(),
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
        'edited_at': editedAt,
        'delivered_at': deliveredAt,
        'deleted_at': deletedAt,
        'created_at': createdAt,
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
    String? editedAt,
    String? deliveredAt,
    String? deletedAt,
    String? createdAt,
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
        editedAt: editedAt ?? this.editedAt,
        deliveredAt: deliveredAt ?? this.deliveredAt,
        deletedAt: deletedAt ?? this.deletedAt,
        createdAt: createdAt ?? this.createdAt,
        isPending: isPending ?? this.isPending,
        isFailed: isFailed ?? this.isFailed,
      );

  DateTime get createdDate => (DateTime.tryParse(createdAt) ?? DateTime.now()).toLocal();
}

/// Merge a realtime UPDATE row (ticks, delete-for-everyone) into a local message.
ChatMessage applyMessageUpdate(ChatMessage x, Map<String, dynamic> m) {
  final next = x.copyWith(text: m['text'] as String?, editedAt: m['edited_at'] as String?, isRead: (m['is_read'] as bool?) ?? x.isRead, deliveredAt: (m['delivered_at'] as String?) ?? x.deliveredAt);
  final deletedAt = m['deleted_at'] as String?;
  if (deletedAt == null) return next;
  return next.copyWith(deletedAt: deletedAt, clearText: true, clearAttachmentUrl: true, clearAttachmentName: true);
}

class ConversationPeer {
  final String id;
  final String name;
  final String? email;
  final String roleLabel;
  final String? profileChip;
  final String? statusLine;
  const ConversationPeer({required this.id, required this.name, this.email, required this.roleLabel, this.profileChip, this.statusLine});
}

final _imageRe = RegExp(r'\.(png|jpe?g|webp|gif|svg)$', caseSensitive: false);
final _audioRe = RegExp(r'\.(webm|m4a|ogg|mp3|wav)$', caseSensitive: false);

bool isImageAttachment(String? name, String? url) {
  final target = ((name != null && name.isNotEmpty) ? name : (url ?? '')).split('?')[0].toLowerCase();
  return _imageRe.hasMatch(target);
}

bool isAudioAttachment(String? name, String? url) {
  final target = ((name != null && name.isNotEmpty) ? name : (url ?? '')).split('?')[0].toLowerCase();
  return _audioRe.hasMatch(target);
}

bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// Today / Yesterday / "Mar 12" (en-US short month, numeric day).
String chatDayLabel(String iso) {
  final d = (DateTime.tryParse(iso) ?? DateTime.now()).toLocal();
  final now = DateTime.now();
  if (_sameDay(d, now)) return 'Today';
  if (_sameDay(d, now.subtract(const Duration(days: 1)))) return 'Yesterday';
  return DateFormat('MMM d').format(d);
}

/// `toLocaleTimeString('en-IN', { hour: '2-digit', minute: '2-digit', hour12: true })` → "09:05 am".
String chatTime(String iso) {
  final d = (DateTime.tryParse(iso) ?? DateTime.now()).toLocal();
  return DateFormat('hh:mm a').format(d).toLowerCase();
}

/// `d.toDateString()` equivalent key for grouping rows by day.
String chatDayKey(String iso) {
  final d = (DateTime.tryParse(iso) ?? DateTime.now()).toLocal();
  return '${d.year}-${d.month}-${d.day}';
}
