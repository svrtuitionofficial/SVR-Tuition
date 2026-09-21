import 'json_helpers.dart';

class FileLimit {
  final String id;
  final String entityType;
  final int maxFileSizeMb;
  final int maxFilesPerEntity;
  final List<String> allowedExtensions;
  final String? updatedAt;
  final Map<String, dynamic> raw;

  const FileLimit({
    required this.id,
    required this.entityType,
    this.maxFileSizeMb = 0,
    this.maxFilesPerEntity = 1,
    this.allowedExtensions = const [],
    this.updatedAt,
    this.raw = const {},
  });

  factory FileLimit.fromJson(Map<String, dynamic> j) => FileLimit(
        id: (j['id'] as String?) ?? '',
        entityType: (j['entity_type'] as String?) ?? '',
        maxFileSizeMb: asInt(j['max_file_size_mb']) ?? 0,
        maxFilesPerEntity: asInt(j['max_files_per_entity']) ?? 1,
        allowedExtensions: asStringList(j['allowed_extensions']) ?? const [],
        updatedAt: j['updated_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'entity_type': entityType,
        'max_file_size_mb': maxFileSizeMb,
        'max_files_per_entity': maxFilesPerEntity,
        'allowed_extensions': allowedExtensions,
        'updated_at': updatedAt,
      };
}
