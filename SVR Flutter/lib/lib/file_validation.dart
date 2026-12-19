import 'dart:math' as math;

/// File validation (ported from web src/lib/file-validation.ts) for picked native files.

/// Entity types that have upload limits (`FileEntityType` in types/database.ts).
enum FileEntityType { homework, homeworkSubmission, testPaper, testSubmission, chatAttachment, avatar, correctedSubmission }

const fileSizeLimits = <FileEntityType, int>{
  FileEntityType.homework: 10 * 1024 * 1024, // 10MB
  FileEntityType.homeworkSubmission: 10 * 1024 * 1024, // 10MB
  FileEntityType.testPaper: 20 * 1024 * 1024, // 20MB
  FileEntityType.testSubmission: 15 * 1024 * 1024, // 15MB
  FileEntityType.chatAttachment: 5 * 1024 * 1024, // 5MB
  FileEntityType.avatar: 2 * 1024 * 1024, // 2MB
  FileEntityType.correctedSubmission: 25 * 1024 * 1024, // 25MB
};

const allowedExtensions = <FileEntityType, List<String>>{
  FileEntityType.homework: ['pdf', 'doc', 'docx'],
  FileEntityType.homeworkSubmission: ['pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png'],
  FileEntityType.testPaper: ['pdf'],
  FileEntityType.testSubmission: ['pdf', 'jpg', 'jpeg', 'png'],
  FileEntityType.chatAttachment: ['pdf', 'jpg', 'jpeg', 'png', 'doc', 'docx', 'webm', 'm4a', 'ogg', 'mp3', 'wav'],
  FileEntityType.avatar: ['jpg', 'jpeg', 'png', 'webp'],
  FileEntityType.correctedSubmission: [],
};

const blockedCorrectedExtensions = <String>{
  'exe', 'bat', 'cmd', 'msi', 'sh', 'ps1', 'vbs', 'js', 'mjs', 'cjs', 'com', 'scr', 'jar', 'apk', 'dll', 'dmg', 'pkg', 'deb', 'rpm',
};

const maxFilesPerEntity = <FileEntityType, int>{
  FileEntityType.homework: 1,
  FileEntityType.homeworkSubmission: 3,
  FileEntityType.testPaper: 1,
  FileEntityType.testSubmission: 5,
  FileEntityType.chatAttachment: 1,
  FileEntityType.avatar: 1,
  FileEntityType.correctedSubmission: 1,
};

/// A file picked from the device (document picker / camera / gallery).
class PickedFile {
  /// Local file path (RN `uri`).
  final String uri;
  final String name;
  final int? size;
  final String? mimeType;
  const PickedFile({required this.uri, required this.name, this.size, this.mimeType});

  /// Alias for [uri].
  String get path => uri;
}

enum FileValidationErrorCode { fileTooLarge, invalidExtension, tooManyFiles, emptyFile }

class FileValidationResult {
  final bool valid;
  final String? error;
  final FileValidationErrorCode? errorCode;
  const FileValidationResult({required this.valid, this.error, this.errorCode});
}

String getFileExtension(String filename) {
  final parts = filename.split('.');
  return parts.length > 1 ? parts.last.toLowerCase() : '';
}

FileValidationResult validateFile(PickedFile? file, FileEntityType entityType, [int existingFileCount = 0]) {
  if (file == null || file.size == 0) {
    return const FileValidationResult(valid: false, error: 'File is empty or not provided', errorCode: FileValidationErrorCode.emptyFile);
  }
  final maxSize = fileSizeLimits[entityType]!;
  final size = file.size;
  if (size != null && size > maxSize) {
    final maxSizeMB = _num(maxSize / (1024 * 1024));
    final fileSizeMB = (size / (1024 * 1024)).toStringAsFixed(2);
    return FileValidationResult(valid: false, error: 'File size (${fileSizeMB}MB) exceeds maximum allowed (${maxSizeMB}MB)', errorCode: FileValidationErrorCode.fileTooLarge);
  }
  final extension = getFileExtension(file.name);
  if (entityType == FileEntityType.correctedSubmission) {
    if (extension.isNotEmpty && blockedCorrectedExtensions.contains(extension)) {
      return FileValidationResult(valid: false, error: 'Executable files (.$extension) are not allowed for safety.', errorCode: FileValidationErrorCode.invalidExtension);
    }
  } else {
    final allowed = allowedExtensions[entityType]!;
    if (!allowed.contains(extension)) {
      return FileValidationResult(valid: false, error: 'File type ".$extension" is not allowed. Allowed types: ${allowed.join(', ')}', errorCode: FileValidationErrorCode.invalidExtension);
    }
  }
  final maxFiles = maxFilesPerEntity[entityType]!;
  if (existingFileCount >= maxFiles) {
    return FileValidationResult(valid: false, error: 'Maximum number of files ($maxFiles) already uploaded', errorCode: FileValidationErrorCode.tooManyFiles);
  }
  return const FileValidationResult(valid: true);
}

/// JS number → string: integers print without ".0" (10 not 10.0).
String _num(double v) => v == v.roundToDouble() ? v.round().toString() : v.toString();

String formatFileSize(int bytes) {
  if (bytes == 0) return '0 Bytes';
  const k = 1024;
  const sizes = ['Bytes', 'KB', 'MB', 'GB'];
  final i = (math.log(bytes) / math.log(k)).floor();
  final v = double.parse((bytes / math.pow(k, i)).toStringAsFixed(2));
  return '${_num(v)} ${sizes[i]}';
}

String getFileLimitDescription(FileEntityType entityType) {
  final maxSize = _num(fileSizeLimits[entityType]! / (1024 * 1024));
  final maxFiles = maxFilesPerEntity[entityType]!;
  final extensions = allowedExtensions[entityType]!;
  return 'Max $maxFiles file${maxFiles > 1 ? 's' : ''}, up to ${maxSize}MB each. Allowed: ${extensions.join(', ')}';
}

bool isImageFile(String filename) => const ['jpg', 'jpeg', 'png', 'gif', 'webp', 'svg'].contains(getFileExtension(filename));

bool isDocumentFile(String filename) => const ['pdf', 'doc', 'docx', 'txt', 'rtf'].contains(getFileExtension(filename));

String getMimeType(String extension) {
  const mimeTypes = <String, String>{
    'pdf': 'application/pdf',
    'doc': 'application/msword',
    'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'png': 'image/png',
    'gif': 'image/gif',
    'webp': 'image/webp',
    'txt': 'text/plain',
    'md': 'text/markdown',
    'rtf': 'application/rtf',
    'csv': 'text/csv',
    'xls': 'application/vnd.ms-excel',
    'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'ppt': 'application/vnd.ms-powerpoint',
    'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'ics': 'text/calendar',
    'zip': 'application/zip',
  };
  return mimeTypes[extension] ?? 'application/octet-stream';
}
