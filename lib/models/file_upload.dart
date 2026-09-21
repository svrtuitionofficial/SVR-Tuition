import 'json_helpers.dart';

class FileUpload {
  final String id;
  final String uploadedBy;
  final String bucketName;
  final String filePath;
  final String fileName;
  /// Bytes.
  final int fileSize;
  final String? mimeType;
  final String? entityType;
  final String? entityId;
  final bool isDeleted;
  final String? deletedAt;
  final String? deletedBy;
  final String? createdAt;
  final Map<String, dynamic> raw;

  const FileUpload({
    required this.id,
    required this.uploadedBy,
    required this.bucketName,
    required this.filePath,
    required this.fileName,
    this.fileSize = 0,
    this.mimeType,
    this.entityType,
    this.entityId,
    this.isDeleted = false,
    this.deletedAt,
    this.deletedBy,
    this.createdAt,
    this.raw = const {},
  });

  factory FileUpload.fromJson(Map<String, dynamic> j) => FileUpload(
        id: (j['id'] as String?) ?? '',
        uploadedBy: (j['uploaded_by'] as String?) ?? '',
        bucketName: (j['bucket_name'] as String?) ?? '',
        filePath: (j['file_path'] as String?) ?? '',
        fileName: (j['file_name'] as String?) ?? '',
        fileSize: asInt(j['file_size']) ?? 0,
        mimeType: j['mime_type'] as String?,
        entityType: j['entity_type'] as String?,
        entityId: j['entity_id'] as String?,
        isDeleted: (j['is_deleted'] as bool?) ?? false,
        deletedAt: j['deleted_at'] as String?,
        deletedBy: j['deleted_by'] as String?,
        createdAt: j['created_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'uploaded_by': uploadedBy,
        'bucket_name': bucketName,
        'file_path': filePath,
        'file_name': fileName,
        'file_size': fileSize,
        'mime_type': mimeType,
        'entity_type': entityType,
        'entity_id': entityId,
        'is_deleted': isDeleted,
        'deleted_at': deletedAt,
        'deleted_by': deletedBy,
        'created_at': createdAt,
      };
}
