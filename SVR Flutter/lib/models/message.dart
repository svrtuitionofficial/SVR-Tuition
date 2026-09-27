import 'json_helpers.dart';

class Message {
  final String id;
  final String senderId;
  final String receiverId;
  final String? text;
  final String? attachmentUrl;
  final String? attachmentName;
  final bool isRead;
  final String? deliveredAt;
  final bool isMuted;
  final String? mutedBy;
  final String? mutedAt;
  final bool isFlagged;
  final String? flaggedReason;
  final String? deletedAt;
  final String? createdAt;
  final Map<String, dynamic> raw;

  const Message({
    required this.id,
    required this.senderId,
    required this.receiverId,
    this.text,
    this.attachmentUrl,
    this.attachmentName,
    this.isRead = false,
    this.deliveredAt,
    this.isMuted = false,
    this.mutedBy,
    this.mutedAt,
    this.isFlagged = false,
    this.flaggedReason,
    this.deletedAt,
    this.createdAt,
    this.raw = const {},
  });

  factory Message.fromJson(Map<String, dynamic> j) => Message(
        id: (j['id'] as String?) ?? '',
        senderId: (j['sender_id'] as String?) ?? '',
        receiverId: (j['receiver_id'] as String?) ?? '',
        text: j['text'] as String?,
        attachmentUrl: j['attachment_url'] as String?,
        attachmentName: j['attachment_name'] as String?,
        isRead: (j['is_read'] as bool?) ?? false,
        deliveredAt: j['delivered_at'] as String?,
        isMuted: (j['is_muted'] as bool?) ?? false,
        mutedBy: j['muted_by'] as String?,
        mutedAt: j['muted_at'] as String?,
        isFlagged: (j['is_flagged'] as bool?) ?? false,
        flaggedReason: j['flagged_reason'] as String?,
        deletedAt: j['deleted_at'] as String?,
        createdAt: j['created_at'] as String?,
        raw: j,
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
        'is_muted': isMuted,
        'muted_by': mutedBy,
        'muted_at': mutedAt,
        'is_flagged': isFlagged,
        'flagged_reason': flaggedReason,
        'deleted_at': deletedAt,
        'created_at': createdAt,
      };

  /// `sender:profiles!sender_id(full_name)` embed.
  Map<String, dynamic>? get sender => asMap(raw['sender']);
}
