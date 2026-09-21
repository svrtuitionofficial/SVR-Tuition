import 'json_helpers.dart';

class BatchMaterial {
  final String id;
  final String batchId;
  final String uploadedBy;
  final String title;
  final String? description;
  final String fileUrl;
  final String? fileName;
  final String? createdAt;
  final Map<String, dynamic> raw;

  const BatchMaterial({
    required this.id,
    required this.batchId,
    required this.uploadedBy,
    required this.title,
    this.description,
    required this.fileUrl,
    this.fileName,
    this.createdAt,
    this.raw = const {},
  });

  factory BatchMaterial.fromJson(Map<String, dynamic> j) => BatchMaterial(
        id: (j['id'] as String?) ?? '',
        batchId: (j['batch_id'] as String?) ?? '',
        uploadedBy: (j['uploaded_by'] as String?) ?? '',
        title: (j['title'] as String?) ?? '',
        description: j['description'] as String?,
        fileUrl: (j['file_url'] as String?) ?? '',
        fileName: j['file_name'] as String?,
        createdAt: j['created_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'batch_id': batchId,
        'uploaded_by': uploadedBy,
        'title': title,
        'description': description,
        'file_url': fileUrl,
        'file_name': fileName,
        'created_at': createdAt,
      };

  /// `batch:batches(name)` embed.
  Map<String, dynamic>? get batch => asMap(raw['batch'] ?? raw['batches']);
}
