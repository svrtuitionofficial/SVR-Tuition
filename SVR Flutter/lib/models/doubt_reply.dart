import 'json_helpers.dart';

class DoubtReply {
  final String id;
  final String doubtId;
  final String senderId;
  final String? text;
  final String? attachmentUrl;
  final String? attachmentName;
  final String? createdAt;
  final Map<String, dynamic> raw;

  const DoubtReply({
    required this.id,
    required this.doubtId,
    required this.senderId,
    this.text,
    this.attachmentUrl,
    this.attachmentName,
    this.createdAt,
    this.raw = const {},
  });

  factory DoubtReply.fromJson(Map<String, dynamic> j) => DoubtReply(
        id: (j['id'] as String?) ?? '',
        doubtId: (j['doubt_id'] as String?) ?? '',
        senderId: (j['sender_id'] as String?) ?? '',
        text: j['text'] as String?,
        attachmentUrl: j['attachment_url'] as String?,
        attachmentName: j['attachment_name'] as String?,
        createdAt: j['created_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'doubt_id': doubtId,
        'sender_id': senderId,
        'text': text,
        'attachment_url': attachmentUrl,
        'attachment_name': attachmentName,
        'created_at': createdAt,
      };

  /// `sender:profiles(...)` embed.
  Map<String, dynamic>? get sender => asMap(raw['sender'] ?? raw['profiles']);
}
