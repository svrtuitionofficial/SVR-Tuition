/// Share text content as a file (CSV exports, ICS calendars, receipts).
/// Replaces Blob + `<a download>` on the web.
library;

import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

typedef CsvFile = ({String content, String name});

/// UTF-8 byte-order mark: without it Excel opens a UTF-8 CSV as ANSI and mangles ₹ and Indian names.
const utf8Bom = '﻿';

/// [content] as written to disk: CSV gets the BOM once.
String fileContent(String content, String mimeType) => mimeType == 'text/csv' && !content.startsWith(utf8Bom) ? '$utf8Bom$content' : content;

Future<XFile> _write(String content, String fileName, String mimeType) async {
  final dir = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}exports');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  final file = File('${dir.path}${Platform.pathSeparator}$fileName');
  if (file.existsSync()) file.deleteSync();
  file.writeAsStringSync(fileContent(content, mimeType));
  return XFile(file.path, mimeType: mimeType);
}

/// Writes [content] to `<cache>/exports/<fileName>` and opens the system share sheet.
/// Returns false when the user dismissed the sheet, so callers stop reporting "exported successfully"
/// for a share that never happened. A platform that cannot report a status counts as shared.
Future<bool> shareTextFile(String content, String fileName, String mimeType) => shareTextFiles([(content: content, name: fileName)], mimeType, title: fileName);

/// Several files in ONE share sheet (Export All), same dismissed → false contract as [shareTextFile].
Future<bool> shareTextFiles(List<CsvFile> files, String mimeType, {String? title}) async {
  final xs = [for (final f in files) await _write(f.content, f.name, mimeType)];
  final result = await SharePlus.instance.share(ShareParams(files: xs, title: title ?? '${files.length} files'));
  return result.status != ShareResultStatus.dismissed;
}

Future<void> shareText(String message, [String? title]) async {
  await SharePlus.instance.share(ShareParams(text: message, title: title));
}

/// CSV cell quoting identical to web csv-export.ts, plus formula-injection hardening: a text cell starting
/// with = + - @ (or tab / CR) is prefixed with ' so Excel / Sheets show it instead of evaluating it.
/// Numbers are left alone (a negative amount stays a number).
String csvCell(Object? value) {
  if (value == null) return '';
  // JS String(46.0) === '46'; Dart would print '46.0'.
  var s = value is num ? (value.isFinite && value == value.truncate() ? value.toInt().toString() : value.toString()) : value.toString();
  if (value is! num && s.isNotEmpty && '=+-@\t\r'.contains(s[0])) s = "'$s";
  return RegExp(r'[",\n\r]').hasMatch(s) ? '"${s.replaceAll('"', '""')}"' : s;
}

String toCsv(List<String> headers, List<List<Object?>> rows) {
  return [headers.map(csvCell).join(','), ...rows.map((r) => r.map(csvCell).join(','))].join('\n');
}
