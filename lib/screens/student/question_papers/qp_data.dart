import 'package:flutter/material.dart';

import '../../../core/api.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';

class RootFolder {
  final String? id;
  final String driveFolderId;
  final String name;
  final String? description;
  const RootFolder({this.id, required this.driveFolderId, required this.name, this.description});

  factory RootFolder.fromJson(Map<String, dynamic> j) => RootFolder(
        id: j['id'] as String?,
        driveFolderId: (j['drive_folder_id'] ?? '').toString(),
        name: (j['name'] ?? '').toString(),
        description: j['description'] as String?,
      );
  Map<String, dynamic> toJson() => {'id': id, 'drive_folder_id': driveFolderId, 'name': name, 'description': description};
}

class DriveFolder {
  final String id;
  final String name;
  const DriveFolder({required this.id, required this.name});
  factory DriveFolder.fromJson(Map<String, dynamic> j) => DriveFolder(id: (j['id'] ?? '').toString(), name: (j['name'] ?? '').toString());
  Map<String, dynamic> toJson() => {'id': id, 'name': name};
}

class DriveFile {
  final String id;
  final String name;
  final String mimeType;
  final String webViewLink;
  final String? webContentLink;
  final String? thumbnailLink;
  const DriveFile({required this.id, required this.name, required this.mimeType, required this.webViewLink, this.webContentLink, this.thumbnailLink});

  factory DriveFile.fromJson(Map<String, dynamic> j) => DriveFile(
        id: (j['id'] ?? '').toString(),
        name: (j['name'] ?? '').toString(),
        mimeType: (j['mimeType'] ?? '').toString(),
        webViewLink: (j['webViewLink'] ?? '').toString(),
        webContentLink: j['webContentLink'] as String?,
        thumbnailLink: j['thumbnailLink'] as String?,
      );
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'mimeType': mimeType, 'webViewLink': webViewLink, 'webContentLink': webContentLink, 'thumbnailLink': thumbnailLink};
}

class Crumb {
  final String id;
  final String name;
  const Crumb(this.id, this.name);
}

class FolderContents {
  final List<DriveFolder> folders;
  final List<DriveFile> files;
  const FolderContents({required this.folders, required this.files});

  factory FolderContents.fromJson(Map<String, dynamic> j) => FolderContents(
        folders: [for (final f in (j['folders'] as List?) ?? const []) DriveFolder.fromJson(Map<String, dynamic>.from(f as Map))],
        files: [for (final f in (j['files'] as List?) ?? const []) DriveFile.fromJson(Map<String, dynamic>.from(f as Map))],
      );
  Map<String, dynamic> toJson() => {'folders': [for (final f in folders) f.toJson()], 'files': [for (final f in files) f.toJson()]};
}

/// Assigned root folders. `question_paper_assignments` / `question_paper_folders` carry no RLS policy for
/// students, so the direct select could only ever fail: the API route is the single source.
Future<List<RootFolder>> loadRoots(String uid) async {
  try {
    final res = await api<Map<String, dynamic>>('/api/student/question-papers');
    return [for (final f in (res['folders'] as List?) ?? const []) RootFolder.fromJson(Map<String, dynamic>.from(f as Map))];
  } catch (_) {
    return const [];
  }
}

class FileTypeInfo {
  final String label, ext;
  final BadgeTone tone;
  final Color color, bg, border, glow;
  const FileTypeInfo({required this.label, required this.ext, required this.tone, required this.color, required this.bg, required this.border, required this.glow});
}

FileTypeInfo fileType(String mime) {
  final m = mime.toLowerCase();
  if (m.contains('pdf')) {
    return FileTypeInfo(label: 'PDF Document', ext: 'PDF', tone: BadgeTone.destructive, color: Palette.rose[600]!, bg: const Color.fromRGBO(244, 63, 94, 0.12), border: const Color.fromRGBO(244, 63, 94, 0.28), glow: Palette.rose[500]!);
  }
  if (m.startsWith('image')) {
    return FileTypeInfo(label: 'Image Asset', ext: 'IMG', tone: BadgeTone.success, color: Palette.emerald[600]!, bg: const Color.fromRGBO(16, 185, 129, 0.12), border: const Color.fromRGBO(16, 185, 129, 0.28), glow: Palette.emerald[500]!);
  }
  if (m.contains('word') || m.contains('document')) {
    return FileTypeInfo(label: 'Word Document', ext: 'DOC', tone: BadgeTone.primary, color: Palette.blue[600]!, bg: const Color.fromRGBO(59, 130, 246, 0.12), border: const Color.fromRGBO(59, 130, 246, 0.28), glow: Palette.blue[500]!);
  }
  if (m.contains('sheet') || m.contains('excel')) {
    return FileTypeInfo(label: 'Spreadsheet', ext: 'XLS', tone: BadgeTone.success, color: Palette.emerald[600]!, bg: const Color.fromRGBO(16, 185, 129, 0.12), border: const Color.fromRGBO(16, 185, 129, 0.28), glow: Palette.emerald[500]!);
  }
  return FileTypeInfo(label: 'Study Document', ext: 'FILE', tone: BadgeTone.violet, color: Palette.indigo[600]!, bg: const Color.fromRGBO(99, 102, 241, 0.12), border: const Color.fromRGBO(99, 102, 241, 0.28), glow: Palette.indigo[500]!);
}

/// Backend download route + a safe display name (adds `.pdf` when the Drive name has no extension).
({String url, String name}) fileDownloadUrl(DriveFile f) {
  final trimmed = f.name.trim();
  final clean = trimmed.isNotEmpty ? (RegExp(r'\.[a-z0-9]+$', caseSensitive: false).hasMatch(trimmed) ? trimmed : '$trimmed.pdf') : 'file-${f.id}.pdf';
  return (url: '/api/student/question-papers/download/${Uri.encodeComponent(clean)}?fileId=${f.id}', name: clean);
}
