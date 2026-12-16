import 'json_helpers.dart';

class TuitionTiming {
  final String id;
  final String? batchId;
  final String date;
  final String? morningStartTime;
  final String? morningEndTime;
  final bool morningActive;
  final String? morningSubject;
  final String? morningNotes;
  final String? eveningStartTime;
  final String? eveningEndTime;
  final bool eveningActive;
  final String? eveningSubject;
  final String? eveningNotes;
  final bool isHoliday;
  final String? holidayReason;
  final String? createdBy;
  final String? updatedBy;
  final String? createdAt;
  final String? updatedAt;
  final Map<String, dynamic> raw;

  const TuitionTiming({
    required this.id,
    this.batchId,
    required this.date,
    this.morningStartTime,
    this.morningEndTime,
    this.morningActive = false,
    this.morningSubject,
    this.morningNotes,
    this.eveningStartTime,
    this.eveningEndTime,
    this.eveningActive = false,
    this.eveningSubject,
    this.eveningNotes,
    this.isHoliday = false,
    this.holidayReason,
    this.createdBy,
    this.updatedBy,
    this.createdAt,
    this.updatedAt,
    this.raw = const {},
  });

  factory TuitionTiming.fromJson(Map<String, dynamic> j) => TuitionTiming(
        id: (j['id'] as String?) ?? '',
        batchId: j['batch_id'] as String?,
        date: (j['date'] as String?) ?? '',
        morningStartTime: j['morning_start_time'] as String?,
        morningEndTime: j['morning_end_time'] as String?,
        morningActive: (j['morning_active'] as bool?) ?? false,
        morningSubject: j['morning_subject'] as String?,
        morningNotes: j['morning_notes'] as String?,
        eveningStartTime: j['evening_start_time'] as String?,
        eveningEndTime: j['evening_end_time'] as String?,
        eveningActive: (j['evening_active'] as bool?) ?? false,
        eveningSubject: j['evening_subject'] as String?,
        eveningNotes: j['evening_notes'] as String?,
        isHoliday: (j['is_holiday'] as bool?) ?? false,
        holidayReason: j['holiday_reason'] as String?,
        createdBy: j['created_by'] as String?,
        updatedBy: j['updated_by'] as String?,
        createdAt: j['created_at'] as String?,
        updatedAt: j['updated_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'batch_id': batchId,
        'date': date,
        'morning_start_time': morningStartTime,
        'morning_end_time': morningEndTime,
        'morning_active': morningActive,
        'morning_subject': morningSubject,
        'morning_notes': morningNotes,
        'evening_start_time': eveningStartTime,
        'evening_end_time': eveningEndTime,
        'evening_active': eveningActive,
        'evening_subject': eveningSubject,
        'evening_notes': eveningNotes,
        'is_holiday': isHoliday,
        'holiday_reason': holidayReason,
        'created_by': createdBy,
        'updated_by': updatedBy,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  /// `batch:batches(name)` / `batches:batch_id(...)` embed.
  Map<String, dynamic>? get batch => asMap(raw['batch'] ?? raw['batches']);
}
