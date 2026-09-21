import 'json_helpers.dart';

class Batch {
  final String id;
  final String name;
  final String? description;
  final String subject;
  final int capacity;
  final Object? schedule;
  final bool isActive;
  final String? createdAt;
  final String? updatedAt;
  final Map<String, dynamic> raw;

  const Batch({
    required this.id,
    required this.name,
    this.description,
    required this.subject,
    this.capacity = 0,
    this.schedule,
    this.isActive = true,
    this.createdAt,
    this.updatedAt,
    this.raw = const {},
  });

  factory Batch.fromJson(Map<String, dynamic> j) => Batch(
        id: (j['id'] as String?) ?? '',
        name: (j['name'] as String?) ?? '',
        description: j['description'] as String?,
        subject: (j['subject'] as String?) ?? '',
        capacity: asInt(j['capacity']) ?? 0,
        schedule: j['schedule'],
        isActive: (j['is_active'] as bool?) ?? true,
        createdAt: j['created_at'] as String?,
        updatedAt: j['updated_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        'subject': subject,
        'capacity': capacity,
        'schedule': schedule,
        'is_active': isActive,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  /// `batch_tutors(tutor_id, profiles(full_name))` embed.
  List<Map<String, dynamic>> get batchTutors =>
      (asList(raw['batch_tutors']) ?? const []).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
}
