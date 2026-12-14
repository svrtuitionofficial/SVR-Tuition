/// Opening / downloading files that the backend serves through 302 redirect chains
/// (Drive preview, signed Supabase URLs, token-gated /api/files routes).
/// Replaces `<iframe>`, `target="_blank"` and `<a download>` on the web.
/// Downloads go through the persistent cache in ./downloads — cached files open offline.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../hooks/use_online.dart';
import 'downloads.dart';
import 'file_validation.dart';
import 'safe_url.dart';
import 'upload.dart' show resolveStoredFileUrl;

Future<void> _shareLocal(File file, [String? name]) async {
  final n = name ?? file.uri.pathSegments.last;
  final mime = getMimeType(getFileExtension(n));
  try {
    await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: mime, name: n)], title: n));
  } catch (_) {
    // No share target (rare): hand the file to a viewer instead.
    await OpenFilex.open(file.path, type: mime);
  }
}

/// Resolve a backend/API/Drive URL and open it in the in-app browser; offline, hand over the cached copy instead.
Future<void> openFile(String pathOrUrl) async {
  final local = await cachedFile(pathOrUrl);
  if (local != null && !(await isOnlineNow())) return _shareLocal(local);
  // Stored URLs come from chat/homework rows: never hand intent:/file:/javascript: links to the OS.
  // Storage buckets are private now: stored public/signed object URLs 404 ("Bucket not found") unless re-signed.
  final url = safeWebUrl(await resolveStoredFileUrl(pathOrUrl));
  if (url == null) throw Exception('This link is invalid or unsupported.');
  final uri = Uri.parse(url);
  if (!await launchUrl(uri, mode: LaunchMode.inAppBrowserView)) {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

/// Open an external website link (Google Calendar, Drive webViewLink, etc.).
/// Callers fire this from onPressed without a catch: with a [context] the user is told instead of a rejection.
Future<void> openExternal(String? raw, {BuildContext? context}) async {
  final url = safeWebUrl(raw);
  if (url == null) {
    if (context != null && context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Cannot open link'),
          content: const Text('This link is invalid or unsupported.'),
          actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('OK'))],
        ),
      );
    }
    return;
  }
  final uri = Uri.parse(url);
  try {
    if (!await launchUrl(uri, mode: LaunchMode.inAppBrowserView)) throw Exception('in-app browser unavailable');
  } catch (_) {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

/// Download a file (cache-first, Bearer auth on our backend) and hand it to the system share sheet
/// ("Save to Files" / open with viewer). Returns the local file path.
Future<String> downloadAndShare(String pathOrUrl, String fileName, {bool? resolveRedirect}) async {
  final file = await downloadToCache(DownloadItem(url: pathOrUrl, name: fileName, resolveRedirect: resolveRedirect));
  await _shareLocal(file, fileName);
  return file.path;
}
