/// File picking + upload via the existing `/api/drive/upload` route
/// (replaces web `<input type="file">` + src/lib/upload-file.ts).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:image_picker/image_picker.dart' hide PickedFile;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/api.dart';
import '../core/env.dart';
import '../core/supabase.dart';
import 'file_validation.dart';
import 'permissions.dart';
import 'upload_progress.dart';

enum UploadStorage { googleDrive, supabase }

class UploadResult {
  final String url;
  final String? downloadUrl;
  final String? fileId;
  final String fileName;
  final UploadStorage storage;
  final bool? secure;
  const UploadResult({required this.url, this.downloadUrl, this.fileId, required this.fileName, required this.storage, this.secure});

  factory UploadResult.fromJson(Map<String, dynamic> j) => UploadResult(
        url: (j['url'] ?? '').toString(),
        downloadUrl: j['downloadUrl']?.toString(),
        fileId: j['fileId']?.toString(),
        fileName: (j['fileName'] ?? '').toString(),
        storage: j['storage'] == 'supabase' ? UploadStorage.supabase : UploadStorage.googleDrive,
        secure: j['secure'] as bool?,
      );
}

enum UploadEntityType { testPaper, testSubmission, marksheet, homework, homeworkSubmission, correctedSubmission, chatAttachment, avatar, paymentProof, material, doubtAttachment }

/// Wire value sent as the `entityType` multipart field (snake_case, as the web route expects).
extension UploadEntityTypeWire on UploadEntityType {
  String get wire => switch (this) {
        UploadEntityType.testPaper => 'test_paper',
        UploadEntityType.testSubmission => 'test_submission',
        UploadEntityType.marksheet => 'marksheet',
        UploadEntityType.homework => 'homework',
        UploadEntityType.homeworkSubmission => 'homework_submission',
        UploadEntityType.correctedSubmission => 'corrected_submission',
        UploadEntityType.chatAttachment => 'chat_attachment',
        UploadEntityType.avatar => 'avatar',
        UploadEntityType.paymentProof => 'payment_proof',
        UploadEntityType.material => 'material',
        UploadEntityType.doubtAttachment => 'doubt_attachment',
      };
}

const _extToMime = <String, List<String>>{
  'pdf': ['application/pdf'],
  'doc': ['application/msword'],
  'docx': ['application/vnd.openxmlformats-officedocument.wordprocessingml.document'],
  'jpg': ['image/jpeg'],
  'jpeg': ['image/jpeg'],
  'png': ['image/png'],
  'webp': ['image/webp'],
};

const _bucketMap = <UploadEntityType, String>{
  UploadEntityType.avatar: 'avatars',
  UploadEntityType.chatAttachment: 'chat-attachments',
  UploadEntityType.doubtAttachment: 'chat-attachments',
  UploadEntityType.paymentProof: 'payment-proofs',
  UploadEntityType.material: 'homework',
  UploadEntityType.homework: 'homework',
  UploadEntityType.homeworkSubmission: 'homework',
  UploadEntityType.correctedSubmission: 'homework',
  UploadEntityType.marksheet: 'homework',
  UploadEntityType.testPaper: 'test-papers',
  UploadEntityType.testSubmission: 'test-submissions',
};

final _storageObjectRe = RegExp(r'/storage/v1/object/(?:public|sign|authenticated)/([^/?]+)/([^?]+)');

/// Turn a stored file URL into something viewable now. Supabase Storage objects (other than public avatars)
/// get a fresh short-lived signed URL minted with the viewer's session, so Storage RLS decides access and
/// old signed links in the DB never need to stay valid. Backend `/api/files/*` tokens go through resolveFileUrl.
Future<String> resolveStoredFileUrl(String url, [int ttlSeconds = 600]) async {
  final m = _storageObjectRe.firstMatch(url);
  if (m != null && m.group(1) != 'avatars') {
    try {
      final signed = await supabase.storage.from(m.group(1)!).createSignedUrl(Uri.decodeComponent(m.group(2)!), ttlSeconds);
      if (signed.isEmpty) throw ApiError(403, 'You do not have access to this file');
      return signed;
    } catch (_) {
      throw ApiError(403, 'You do not have access to this file');
    }
  }
  return resolveFileUrl(url);
}

/// Pick a document from the system picker. `accept` = extensions like ['pdf','doc'].
Future<PickedFile?> pickDocument([List<String>? accept]) async {
  final exts = accept?.where((e) => _extToMime.containsKey(e.toLowerCase())).map((e) => e.toLowerCase()).toList();
  final result = await FilePicker.pickFiles(
    type: exts != null && exts.isNotEmpty ? FileType.custom : FileType.any,
    allowedExtensions: exts != null && exts.isNotEmpty ? exts : null,
  );
  final a = result.firstOrNull;
  if (a == null || a.path == null) return null;
  int? size;
  try {
    size = await a.xFile.length();
  } catch (_) {}
  return PickedFile(uri: a.path!, name: a.name, size: size, mimeType: getMimeType(getFileExtension(a.name)));
}

enum ImageSourceKind { library, camera }

/// Pick an image from the gallery or camera (used for answer-sheet scans and marksheet photos).
/// With a [context], a blocked permission shows the "Open Settings" alert (RN `ensurePermission`);
/// without one, image_picker runs the OS prompt itself.
Future<PickedFile?> pickImage([ImageSourceKind source = ImageSourceKind.library, BuildContext? context]) async {
  if (context != null && !await ensurePermission(context, source == ImageSourceKind.camera ? PermissionKind.camera : PermissionKind.photos)) return null;
  final XFile? a;
  try {
    a = await ImagePicker().pickImage(source: source == ImageSourceKind.camera ? ImageSource.camera : ImageSource.gallery, imageQuality: 70);
  } catch (_) {
    return null;
  }
  if (a == null) return null;
  var name = a.name.isNotEmpty ? a.name : 'photo-${DateTime.now().millisecondsSinceEpoch}.jpg';
  final ext = getFileExtension(name);
  if (ext.isEmpty || !const ['jpg', 'jpeg', 'png', 'webp'].contains(ext)) name = '$name.jpg';
  final mimeType = a.mimeType ?? getMimeType(getFileExtension(name));
  int? size;
  try {
    size = await a.length();
  } catch (_) {}
  return PickedFile(uri: a.path, name: name, size: size, mimeType: mimeType);
}

/// Ask the user: camera or gallery or document.
Future<PickedFile?> pickAttachment(BuildContext context, {bool allowDocuments = true, List<String>? documentExtensions, bool allowCamera = true}) async {
  final choice = await showModalBottomSheet<Future<PickedFile?> Function()>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ListTile(title: Text('Attach file', style: TextStyle(fontWeight: FontWeight.w700))),
          if (allowCamera) ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Take Photo'), onTap: () => Navigator.of(ctx).pop(() => pickImage(ImageSourceKind.camera, context))),
          ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Choose Photo'), onTap: () => Navigator.of(ctx).pop(() => pickImage(ImageSourceKind.library, context))),
          if (allowDocuments) ListTile(leading: const Icon(Icons.description_outlined), title: const Text('Choose Document'), onTap: () => Navigator.of(ctx).pop(() => pickDocument(documentExtensions))),
          ListTile(leading: const Icon(Icons.close), title: const Text('Cancel'), onTap: () => Navigator.of(ctx).pop()),
        ],
      ),
    ),
  );
  return choice == null ? null : choice();
}

class UploadFileOptions {
  final String? batchId;
  /// Byte-level progress (0..1). The global UploadProgressBanner shows it regardless.
  final void Function(double fraction, int bytesSent, int totalBytes)? onProgress;
  /// Hide from the global banner (e.g. tiny avatar uploads).
  final bool silent;
  const UploadFileOptions({this.batchId, this.onProgress, this.silent = false});
}

class UploadCancelledError implements Exception {
  final String message = 'Upload cancelled';
  @override
  String toString() => message;
}

ApiError _parseUploadError(int status, String bodyText) {
  // Non-JSON body = the request never reached the route (e.g. proxy 307 -> /login when the
  // deployed API lacks Bearer support). Surface the status so it is diagnosable from the toast.
  Object? errorData = {'error': 'Upload failed (HTTP $status)'};
  try {
    if (bodyText.isNotEmpty) errorData = jsonDecode(bodyText);
  } catch (_) {}
  final m = errorData is Map ? errorData : const {};
  final primaryError = m['error'] is String ? (m['error'] as String).trim() : '';
  final detailError = m['details'] is String ? (m['details'] as String).trim() : '';
  // Mirrors web uploadFile error precedence (details over generic "Upload failed").
  final message = primaryError.isNotEmpty && primaryError.toLowerCase() != 'upload failed'
      ? primaryError
      : detailError.isNotEmpty
          ? detailError
          : primaryError.isNotEmpty
              ? primaryError
              : 'Upload failed';
  return ApiError(status, message, errorData);
}

/// Reads the bytes of a local file safely.
Future<Uint8List> getFileBytes(String uri) async {
  try {
    final bytes = await File(uri).readAsBytes();
    if (bytes.isNotEmpty) return bytes;
  } catch (_) {}
  try {
    final bytes = await XFile(uri).readAsBytes();
    if (bytes.isNotEmpty) return bytes;
  } catch (_) {}
  throw Exception('Unable to read selected file from device');
}

/// Upload a file directly to Supabase Storage.
/// Used directly for avatars, and as a resilient fallback when Drive/Next.js API is unreachable.
Future<UploadResult> uploadToSupabaseStorage(PickedFile file, UploadEntityType entityType, [String subPath = 'general', UploadFileOptions options = const UploadFileOptions()]) async {
  final bucket = _bucketMap[entityType] ?? 'homework';
  final cleanSubPath = (subPath.isEmpty ? 'general' : subPath).replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
  final rawName = file.name.isNotEmpty ? file.name : 'file-${DateTime.now().millisecondsSinceEpoch}';
  final cleanFileName = rawName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
  final storagePath = '$cleanSubPath/${DateTime.now().millisecondsSinceEpoch}-$cleanFileName';
  final mimeType = file.mimeType ?? getMimeType(getFileExtension(cleanFileName));

  var cancelled = false;
  final jobId = options.silent ? null : startUploadJob(file.name, file.size ?? 0, () => cancelled = true);

  try {
    final bytes = await getFileBytes(file.uri);
    if (cancelled) throw UploadCancelledError();

    final half = (bytes.length * 0.5).floor();
    if (jobId != null) updateUploadJob(jobId, half, bytes.length);
    options.onProgress?.call(0.5, half, bytes.length);

    try {
      await supabase.storage.from(bucket).uploadBinary(storagePath, bytes, fileOptions: FileOptions(contentType: mimeType, cacheControl: '3600', upsert: false));
    } on StorageException catch (e) {
      throw ApiError(400, e.message.isNotEmpty ? e.message : 'Storage upload failed', e);
    }

    if (cancelled) throw UploadCancelledError();

    if (jobId != null) updateUploadJob(jobId, bytes.length, bytes.length);
    options.onProgress?.call(1, bytes.length, bytes.length);

    String accessUrl;
    var isSecure = false;

    if (bucket == 'avatars') {
      accessUrl = supabase.storage.from(bucket).getPublicUrl(storagePath);
    } else if (bucket == 'payment-proofs') {
      // Store a token-free object reference, never a bearer link: every viewer re-signs it with their own
      // session through resolveStoredFileUrl, so Storage RLS decides who sees the screenshot.
      final base = Env.supabaseUrl.replaceFirst(RegExp(r'/$'), '');
      accessUrl = '$base/storage/v1/object/authenticated/$bucket/$storagePath';
      isSecure = true;
    } else {
      // Everything else gets a signed URL; viewers re-sign on open via resolveStoredFileUrl (RLS decides access).
      String? signed;
      try {
        signed = await supabase.storage.from(bucket).createSignedUrl(storagePath, 60 * 60 * 24 * 7);
      } catch (_) {}
      if (signed != null && signed.isNotEmpty) {
        accessUrl = signed;
        isSecure = true;
      } else {
        accessUrl = supabase.storage.from(bucket).getPublicUrl(storagePath);
      }
    }

    return UploadResult(url: accessUrl, downloadUrl: accessUrl, fileName: cleanFileName, storage: UploadStorage.supabase, secure: isSecure);
  } catch (err) {
    if (cancelled) throw UploadCancelledError();
    rethrow;
  } finally {
    if (jobId != null) finishUploadJob(jobId);
  }
}

/// Upload a picked file to `/api/drive/upload` (multipart, Bearer auth) with real byte progress.
Future<UploadResult> _uploadToDrive(PickedFile file, UploadEntityType entityType, String subPath, UploadFileOptions opts) async {
  final token = await getAccessToken();
  final mimeType = file.mimeType ?? getMimeType(getFileExtension(file.name));
  final url = Uri.parse('${Env.apiUrl}/api/drive/upload');
  final f = File(file.uri);
  final total = await f.length();

  var cancelled = false;
  final client = http.Client();
  final jobId = opts.silent
      ? null
      : startUploadJob(file.name, file.size ?? total, () {
          cancelled = true;
          client.close();
        });

  var sent = 0;
  final counted = f.openRead().map((chunk) {
    sent += chunk.length;
    if (jobId != null) updateUploadJob(jobId, sent, total);
    opts.onProgress?.call(total != 0 ? sent / total : 0, sent, total);
    return chunk;
  });

  final req = http.MultipartRequest('POST', url)
    ..headers['Accept'] = 'application/json'
    ..fields['entityType'] = entityType.wire
    ..fields['subPath'] = subPath
    ..files.add(http.MultipartFile('file', counted, total, filename: file.name, contentType: MediaType.parse(mimeType)));
  if (token != null) req.headers['Authorization'] = 'Bearer $token';
  if (opts.batchId != null) req.fields['batchId'] = opts.batchId!;
  final isDoubt = entityType == UploadEntityType.doubtAttachment || subPath.startsWith('doubts');
  if (isDoubt && Env.doubtsFolderId.isNotEmpty) {
    req.fields['folderId'] = Env.doubtsFolderId;
    req.fields['driveFolderId'] = Env.doubtsFolderId;
  }

  try {
    final streamed = await client.send(req).timeout(const Duration(seconds: 45));
    final res = await http.Response.fromStream(streamed);
    final body = utf8.decode(res.bodyBytes);
    if (res.statusCode < 200 || res.statusCode >= 300) throw _parseUploadError(res.statusCode, body);
    try {
      return UploadResult.fromJson(jsonDecode(body) as Map<String, dynamic>);
    } on ApiError {
      rethrow;
    } catch (_) {
      throw ApiError(res.statusCode, 'Upload failed: unexpected server response', body);
    }
  } catch (e) {
    if (cancelled) throw UploadCancelledError();
    rethrow;
  } finally {
    client.close();
    if (jobId != null) finishUploadJob(jobId);
  }
}

/// Upload a picked file. Avatars upload directly to Supabase Storage's public bucket.
/// Other files attempt Drive upload first, falling back to Supabase Storage if the endpoint fails.
/// [batchId] is the RN string-overload shorthand for `UploadFileOptions(batchId:)`.
Future<UploadResult> uploadFile(PickedFile file, UploadEntityType entityType, {String subPath = 'general', UploadFileOptions? options, String? batchId}) async {
  final opts = options ?? UploadFileOptions(batchId: batchId);

  // Avatars always upload directly to Supabase Storage's public 'avatars' bucket.
  // Payment proofs go straight to the private 'payment-proofs' bucket under <student_id>/: the Drive route makes
  // files "anyone with the link" readable and returns an uploader-bound token admins cannot open.
  if (entityType == UploadEntityType.avatar || entityType == UploadEntityType.paymentProof) {
    return uploadToSupabaseStorage(file, entityType, subPath, opts);
  }

  // Attempt Google Drive upload first; fall back to Supabase Storage if the endpoint fails.
  try {
    return await _uploadToDrive(file, entityType, subPath, opts);
  } on UploadCancelledError {
    rethrow;
  } catch (driveErr) {
    debugPrint('[uploadFile] Drive upload failed, falling back to Supabase Storage: ${errorMessage(driveErr)}');
    return uploadToSupabaseStorage(file, entityType, subPath, opts);
  }
}
