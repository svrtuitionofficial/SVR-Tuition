/// Share text content as a file (CSV exports, ICS calendars, receipts).
/// Replaces Blob + `<a download>` on the web.
library;

import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Writes [content] to `<cache>/exports/<fileName>` and opens the system share sheet.
/// Returns false when the user dismissed the sheet, so callers stop reporting "exported successfully"
/// for a share that never happened. A platform that cannot report a status counts as shared.
Future<bool> shareTextFile(String content, String fileName, String mimeType) async {
  final dir = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}exports');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  final file = File('${dir.path}${Platform.pathSeparator}$fileName');
  if (file.existsSync()) file.deleteSync();
  file.writeAsStringSync(content);
  final result = await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: mimeType)], title: fileName));
  return result.status != ShareResultStatus.dismissed;
}

Future<void> shareText(String message, [String? title]) async {
  await SharePlus.instance.share(ShareParams(text: message, title: title));
}

/// CSV cell quoting identical to web csv-export.ts
String csvCell(Object? value) {
  if (value == null) return '';
  // JS String(46.0) === '46'; Dart would print '46.0'.
  final s = value is num && value == value.truncate() ? value.toInt().toString() : value.toString();
  return RegExp(r'[",\n]').hasMatch(s) ? '"${s.replaceAll('"', '""')}"' : s;
}

String toCsv(List<String> headers, List<List<Object?>> rows) {
  return [headers.map(csvCell).join(','), ...rows.map((r) => r.map(csvCell).join(','))].join('\n');
}
