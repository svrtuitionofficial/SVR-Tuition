import 'json_helpers.dart';

class ChatWindow {
  final String id;
  final String? batchId;
  final int? dayOfWeek;
  final String startTime;
  final String endTime;
  final bool isActive;
  final String? createdAt;
  final Map<String, dynamic> raw;

  const ChatWindow({
    required this.id,
    this.batchId,
    this.dayOfWeek,
    required this.startTime,
    required this.endTime,
    this.isActive = true,
    this.createdAt,
    this.raw = const {},
  });

  factory ChatWindow.fromJson(Map<String, dynamic> j) => ChatWindow(
        id: (j['id'] as String?) ?? '',
        batchId: j['batch_id'] as String?,
        dayOfWeek: asInt(j['day_of_week']),
        startTime: (j['start_time'] as String?) ?? '',
        endTime: (j['end_time'] as String?) ?? '',
        isActive: (j['is_active'] as bool?) ?? true,
        createdAt: j['created_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'batch_id': batchId,
        'day_of_week': dayOfWeek,
        'start_time': startTime,
        'end_time': endTime,
        'is_active': isActive,
        'created_at': createdAt,
      };
}
