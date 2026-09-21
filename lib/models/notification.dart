/// `notifications` row. Named `AppNotification` to avoid clashing with Flutter's `Notification`.
class AppNotification {
  final String id;
  final String userId;
  final String title;
  final String message;
  final String? type;
  final String? link;
  final bool isRead;
  final bool read;
  final String? senderId;
  final String? senderName;
  final String? priority;
  final String? relatedId;
  final String? createdAt;
  final Map<String, dynamic> raw;

  const AppNotification({
    required this.id,
    required this.userId,
    required this.title,
    required this.message,
    this.type,
    this.link,
    this.isRead = false,
    this.read = false,
    this.senderId,
    this.senderName,
    this.priority,
    this.relatedId,
    this.createdAt,
    this.raw = const {},
  });

  factory AppNotification.fromJson(Map<String, dynamic> j) => AppNotification(
        id: (j['id'] as String?) ?? '',
        userId: (j['user_id'] as String?) ?? '',
        title: (j['title'] as String?) ?? '',
        message: (j['message'] as String?) ?? '',
        type: j['type'] as String?,
        link: j['link'] as String?,
        isRead: (j['is_read'] as bool?) ?? false,
        read: (j['read'] as bool?) ?? false,
        senderId: j['sender_id'] as String?,
        senderName: j['sender_name'] as String?,
        priority: j['priority'] as String?,
        relatedId: j['related_id'] as String?,
        createdAt: j['created_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'user_id': userId,
        'title': title,
        'message': message,
        'type': type,
        'link': link,
        'is_read': isRead,
        'read': read,
        'sender_id': senderId,
        'sender_name': senderName,
        'priority': priority,
        'related_id': relatedId,
        'created_at': createdAt,
      };
}
