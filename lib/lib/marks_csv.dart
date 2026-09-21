import 'dart:io';

class CsvMarkRow {
  final String raw;
  final String? studentId;
  final String? studentName;
  final num? score;
  final bool include;
  const CsvMarkRow({required this.raw, this.studentId, this.studentName, this.score, required this.include});
}

class StudentLite {
  final String id;
  final String? fullName;
  final String email;
  const StudentLite({required this.id, this.fullName, required this.email});
}

/// Reads a picked file (path or file:// URI) as text.
Future<String> readTextFile(String uri) {
  final path = uri.startsWith('file:') ? Uri.parse(uri).toFilePath() : uri;
  return File(path).readAsString();
}

String _norm(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

final _numberRe = RegExp(r'^\d+(\.\d+)?$');
final _headerRe = RegExp(r'name|email|mark|score', caseSensitive: false);

/// Parse "name or email, marks" rows (comma / tab / semicolon separated, optional header).
/// Matches students by exact email, then exact full name, then unique name prefix.
/// ponytail: no fuzzy matching; unmatched rows are shown to the tutor and skipped.
List<CsvMarkRow> parseMarksCsv(String text, List<StudentLite> students, num totalMarks) {
  final byEmail = {for (final s in students) _norm(s.email): s};
  final byName = {for (final s in students) if (s.fullName != null && s.fullName!.isNotEmpty) _norm(s.fullName!): s};
  final rows = <CsvMarkRow>[];
  for (final line in text.split(RegExp(r'\r?\n'))) {
    if (line.trim().isEmpty) continue;
    final cells = line.split(RegExp(r'[,\t;]')).map((c) => c.replaceAll(RegExp(r'^"|"$'), '').trim()).toList();
    if (cells.length < 2) continue;
    final key = cells[0];
    final scoreCell = cells.skip(1).firstWhere(_numberRe.hasMatch, orElse: () => cells[1]);
    final score = _numberRe.hasMatch(scoreCell) ? num.parse(scoreCell) : null;
    // Skip header rows like "Name,Marks"
    if (score == null && rows.isEmpty && _headerRe.hasMatch(line)) continue;
    final k = _norm(key);
    var student = byEmail[k] ?? byName[k];
    if (student == null) {
      final prefix = students.where((s) => s.fullName != null && s.fullName!.isNotEmpty && _norm(s.fullName!).startsWith(k)).toList();
      if (prefix.length == 1) student = prefix[0];
    }
    final valid = score != null && score >= 0 && score <= totalMarks;
    rows.add(CsvMarkRow(
      raw: key,
      studentId: student?.id,
      studentName: student == null ? null : (student.fullName ?? student.email),
      score: valid ? score : null,
      include: student != null && valid,
    ));
  }
  return rows;
}
