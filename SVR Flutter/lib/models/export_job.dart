import 'enums.dart';
import 'json_helpers.dart';

class ExportJob {
  final String id;
  final String exportType;
  final ExportStatus status;
  final Object? filters;
  final String? fileUrl;
  final String? fileName;
  final int? recordCount;
  final String requestedBy;
  final String? startedAt;
  final String? completedAt;
  final String? errorMessage;
  final String? createdAt;
  final Map<String, dynamic> raw;

  const ExportJob({
    required this.id,
    required this.exportType,
    this.status = ExportStatus.pending,
    this.filters,
    this.fileUrl,
    this.fileName,
    this.recordCount,
    required this.requestedBy,
    this.startedAt,
    this.completedAt,
    this.errorMessage,
    this.createdAt,
    this.raw = const {},
  });

  factory ExportJob.fromJson(Map<String, dynamic> j) => ExportJob(
        id: (j['id'] as String?) ?? '',
        exportType: (j['export_type'] as String?) ?? '',
        status: ExportStatus.parse(j['status'] as String?) ?? ExportStatus.pending,
        filters: j['filters'],
        fileUrl: j['file_url'] as String?,
        fileName: j['file_name'] as String?,
        recordCount: asInt(j['record_count']),
        requestedBy: (j['requested_by'] as String?) ?? '',
        startedAt: j['started_at'] as String?,
        completedAt: j['completed_at'] as String?,
        errorMessage: j['error_message'] as String?,
        createdAt: j['created_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'export_type': exportType,
        'status': status.name,
        'filters': filters,
        'file_url': fileUrl,
        'file_name': fileName,
        'record_count': recordCount,
        'requested_by': requestedBy,
        'started_at': startedAt,
        'completed_at': completedAt,
        'error_message': errorMessage,
        'created_at': createdAt,
      };
}
