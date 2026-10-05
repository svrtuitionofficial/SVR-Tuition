import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../auth/roles.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_debounced.dart';
import '../../hooks/use_layout.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart';
import '../../lib/device_profile.dart';
import '../../lib/haptics.dart';
import '../../lib/isolates.dart';
import '../../lib/monitoring.dart';
import '../../lib/pool.dart';
import '../../lib/share.dart';
import '../../lib/upload.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

// ───────────────────────────── Pure CSV parsing + dry-run validation (unit-tested) ─────────────────────────────

/// One data line of the file: [line] is the 1-based line it starts on (quoted cells can span lines).
typedef CsvLine = ({int line, List<String> cells});

/// RFC 4180 CSV: quoted cells, `""` escapes, newlines inside quotes, CRLF / LF / CR, UTF-8 BOM. The delimiter
/// (`,` `;` or tab — Excel in some locales saves `;`) is picked from the header line. Blank lines are dropped.
({List<CsvLine> lines, List<String> problems}) parseCsvLines(String text) {
  final s = text.startsWith('﻿') ? text.substring(1) : text;
  final firstLine = s.split(RegExp(r'\r\n|\r|\n')).first;
  final delim = [',', ';', '\t'].reduce((a, b) => b.allMatches(firstLine).length > a.allMatches(firstLine).length ? b : a);
  final out = <CsvLine>[];
  final problems = <String>[];
  var row = <String>[];
  final cell = StringBuffer();
  var inQuotes = false;
  var line = 1, rowStart = 1, quoteStart = 1;
  void endRow() {
    row.add(cell.toString());
    cell.clear();
    if (row.any((c) => c.trim().isNotEmpty)) out.add((line: rowStart, cells: row));
    row = <String>[];
  }

  for (var i = 0; i < s.length; i++) {
    final ch = s[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < s.length && s[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        if (ch == '\n' || (ch == '\r' && (i + 1 >= s.length || s[i + 1] != '\n'))) line++;
        cell.write(ch);
      }
    } else if (ch == '"' && cell.toString().trim().isEmpty) {
      cell.clear();
      inQuotes = true;
      quoteStart = line;
    } else if (ch == delim) {
      row.add(cell.toString());
      cell.clear();
    } else if (ch == '\r' || ch == '\n') {
      if (ch == '\r' && i + 1 < s.length && s[i + 1] == '\n') i++;
      endRow();
      line++;
      rowStart = line;
    } else {
      cell.write(ch);
    }
  }
  if (inQuotes) problems.add('Line $quoteStart opens a quote that never closes, so the rest of the file was read as one cell');
  if (cell.isNotEmpty || row.isNotEmpty) endRow();
  return (lines: out, problems: problems);
}

/// Student fields the create API (`POST /api/admin/users`) accepts, plus `batch` for enrolment.
const importFields = ['full_name', 'email', 'password', 'phone', 'father_name', 'father_phone', 'mother_name', 'mother_phone', 'address', 'date_of_birth', 'batch'];

String _headerKey(String h) => h.toLowerCase().replaceAll("'", '').replaceAll(RegExp(r'[_\-./()#:]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

/// Normalised header → field. "Parent phone/name" land on the father fields (first guardian on the profile).
const importColumnAliases = <String, String>{
  'name': 'full_name', 'full name': 'full_name', 'fullname': 'full_name', 'student name': 'full_name', 'student': 'full_name',
  'email': 'email', 'email address': 'email', 'e mail': 'email', 'email id': 'email', 'mail': 'email', 'student email': 'email',
  'password': 'password', 'initial password': 'password', 'temporary password': 'password',
  'phone': 'phone', 'mobile': 'phone', 'phone number': 'phone', 'phone no': 'phone', 'mobile number': 'phone', 'mobile no': 'phone',
  'student phone': 'phone', 'student mobile': 'phone', 'contact': 'phone', 'contact number': 'phone', 'whatsapp': 'phone',
  'parent phone': 'father_phone', 'parent mobile': 'father_phone', 'guardian phone': 'father_phone', 'guardian mobile': 'father_phone',
  'father phone': 'father_phone', 'fathers phone': 'father_phone', 'father mobile': 'father_phone', 'fathers mobile': 'father_phone',
  'mother phone': 'mother_phone', 'mothers phone': 'mother_phone', 'mother mobile': 'mother_phone', 'mothers mobile': 'mother_phone',
  'parent name': 'father_name', 'guardian name': 'father_name', 'father name': 'father_name', 'fathers name': 'father_name',
  'mother name': 'mother_name', 'mothers name': 'mother_name',
  'address': 'address',
  'dob': 'date_of_birth', 'date of birth': 'date_of_birth', 'birth date': 'date_of_birth', 'birthdate': 'date_of_birth',
  'batch': 'batch', 'batch name': 'batch', 'class': 'batch',
};

/// Downloadable template: every recognised column, one example row.
const importTemplateCsv =
    'Full Name,Email,Password,Phone,Father Name,Father Phone,Mother Name,Mother Phone,Address,Date of Birth,Batch\n'
    'Priya Sharma,priya.sharma@example.com,welcome123,9876543210,Rakesh Sharma,9876543211,Anita Sharma,9876543212,"12 MG Road, Bengaluru",2012-04-15,Class 8 Maths\n';

class ImportRecord {
  final int line;
  final Map<String, String> fields;
  const ImportRecord(this.line, this.fields);
}

class ParsedImport {
  final List<ImportRecord> records;
  /// Problems that need the admin's OK before anything is written (unclosed quote, extra cells, unknown columns).
  final List<String> problems;
  /// Nothing importable (empty file, no name/email column).
  final String? fatal;
  const ParsedImport({this.records = const [], this.problems = const [], this.fatal});
}

ParsedImport parseStudentCsv(String text) {
  final parsed = parseCsvLines(text);
  if (parsed.lines.isEmpty) return const ParsedImport(fatal: 'The file is empty');
  final header = parsed.lines.first.cells;
  final problems = [...parsed.problems];
  final columns = <int, String>{};
  for (var i = 0; i < header.length; i++) {
    final h = header[i].trim();
    if (h.isEmpty) continue;
    final field = importColumnAliases[_headerKey(h)];
    if (field == null) {
      problems.add('Column "$h" is not recognised and will be ignored');
    } else if (columns.containsValue(field)) {
      problems.add('Column "$h" repeats an earlier column and will be ignored');
    } else {
      columns[i] = field;
    }
  }
  if (!columns.containsValue('full_name')) return ParsedImport(problems: problems, fatal: 'No name column found. Add a "Full Name" column (download the template).');
  if (!columns.containsValue('email')) return ParsedImport(problems: problems, fatal: 'No email column found. Add an "Email" column (download the template).');
  final records = <ImportRecord>[];
  for (final l in parsed.lines.skip(1)) {
    if (l.cells.length > header.length && l.cells.skip(header.length).any((c) => c.trim().isNotEmpty)) {
      problems.add('Line ${l.line} has ${l.cells.length} cells but the header has ${header.length}; the extra cells are ignored');
    }
    records.add(ImportRecord(l.line, {
      for (final e in columns.entries)
        if (e.key < l.cells.length) e.value: l.cells[e.key].trim(),
    }));
  }
  if (records.isEmpty) return ParsedImport(problems: problems, fatal: 'The file has a header but no student rows');
  return ParsedImport(records: records, problems: problems);
}

/// A matched active batch. [seatsLeft] null = unknown (count failed): never blocks.
class ImportBatch {
  final String id, name;
  final int? seatsLeft;
  const ImportBatch({required this.id, required this.name, this.seatsLeft});
}

class ImportRow {
  final int line;
  /// Normalised values (email lower-cased, phones without spaces/dashes, DOB as YYYY-MM-DD).
  final Map<String, String> fields;
  final List<String> errors;
  final ImportBatch? batch;
  const ImportRow({required this.line, required this.fields, this.errors = const [], this.batch});

  bool get ready => errors.isEmpty;
  String f(String k) => fields[k] ?? '';

  /// Body for `POST /api/admin/users` — same shape as the Add Student sheet (user_manager.dart).
  Map<String, Object?> createBody(String defaultPassword) => {
        'email': f('email'),
        'password': f('password').isNotEmpty ? f('password') : defaultPassword,
        'full_name': f('full_name'),
        'phone': f('phone'),
        'father_name': f('father_name'),
        'father_phone': f('father_phone'),
        'mother_name': f('mother_name'),
        'mother_phone': f('mother_phone'),
        'address': f('address'),
        'date_of_birth': f('date_of_birth'),
        'role': 'student',
      };
}

final emailRe = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
final _dmyRe = RegExp(r'^(\d{1,2})[/.\-](\d{1,2})[/.\-](\d{4})$');

String _normPhone(String v) => v.replaceAll(RegExp(r'[\s\-().]'), '');

/// DD/MM/YYYY (Indian spreadsheets) → YYYY-MM-DD; anything else is returned unchanged for validation.
String normalizeDob(String v) {
  final m = _dmyRe.firstMatch(v);
  if (m == null) return v;
  return '${m[3]}-${m[2]!.padLeft(2, '0')}-${m[1]!.padLeft(2, '0')}';
}

bool _validDate(String v) {
  if (!dateRe.hasMatch(v)) return false;
  final d = DateTime.tryParse(v);
  return d != null && formatDate(d) == v;
}

/// The web app stored batch names HTML-escaped (`Maths &amp; Science`, `Class 8 &#x2F; A`), so a name typed in
/// the CSV never matched. Decodes the named entities the server's sanitizer emits plus any numeric reference.
String decodeHtmlEntities(String v) {
  if (!v.contains('&')) return v;
  const named = {'amp': '&', 'quot': '"', 'apos': "'", 'lt': '<', 'gt': '>', 'nbsp': ' '};
  return v.replaceAllMapped(RegExp(r'&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);'), (m) {
    final e = m[1]!;
    if (e.startsWith('#x') || e.startsWith('#X')) {
      final n = int.tryParse(e.substring(2), radix: 16);
      return n == null ? m[0]! : String.fromCharCode(n);
    }
    if (e.startsWith('#')) {
      final n = int.tryParse(e.substring(1));
      return n == null ? m[0]! : String.fromCharCode(n);
    }
    return named[e.toLowerCase()] ?? m[0]!;
  });
}

/// Batch-name match key: entity-decoded, whitespace collapsed, lower-cased (the file and the DB both go through it).
String importBatchKey(String name) => decodeHtmlEntities(name).trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

/// Login list to hand out after an import: one line per account that was created, with the password it got.
String importLoginListCsv(List<ImportRow> rows, Map<int, ImportResult> results, String defaultPassword) => toCsv(
      ['Name', 'Email', 'Temporary Password'],
      [
        for (final r in rows)
          if (const {ImportOutcome.created, ImportOutcome.enrolled, ImportOutcome.enrolFailed}.contains(results[r.line]?.outcome))
            [r.f('full_name'), r.f('email'), r.f('password').isNotEmpty ? r.f('password') : defaultPassword],
      ],
    );

String formatDate(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// The dry run: every row gets its errors; nothing is written. [batchesByName] keys are lower-cased names of
/// ACTIVE batches; [existingEmails] lower-cased emails that already have a profile; [today] is YYYY-MM-DD (IST).
/// Seats are handed out in file order, so the rows past a batch's capacity are the ones flagged.
List<ImportRow> validateImport(
  List<ImportRecord> records, {
  required Map<String, ImportBatch> batchesByName,
  required Set<String> existingEmails,
  required String defaultPassword,
  required String today,
}) {
  final firstLineOfEmail = <String, int>{};
  final seatsUsed = <String, int>{};
  final out = <ImportRow>[];
  for (final r in records) {
    String raw(String k) => (r.fields[k] ?? '').trim();
    final fields = <String, String>{
      for (final k in importFields) k: raw(k),
      'email': raw('email').toLowerCase(),
      'phone': _normPhone(raw('phone')),
      'father_phone': _normPhone(raw('father_phone')),
      'mother_phone': _normPhone(raw('mother_phone')),
      'date_of_birth': normalizeDob(raw('date_of_birth')),
      'batch': raw('batch').replaceAll(RegExp(r'\s+'), ' '),
    };
    final errors = <String>[];
    if (fields['full_name']!.isEmpty) errors.add('Name is missing');
    final email = fields['email']!;
    if (email.isEmpty) {
      errors.add('Email is missing');
    } else if (!emailRe.hasMatch(email)) {
      errors.add('Invalid email');
    } else if (firstLineOfEmail.containsKey(email)) {
      errors.add('Duplicate email (same as line ${firstLineOfEmail[email]})');
    } else {
      firstLineOfEmail[email] = r.line;
      if (existingEmails.contains(email)) errors.add('Email already has an account');
    }
    const phoneLabels = {'phone': 'phone', 'father_phone': "father's phone", 'mother_phone': "mother's phone"};
    for (final e in phoneLabels.entries) {
      final v = fields[e.key]!;
      if (v.isNotEmpty && !phoneRe.hasMatch(v)) errors.add('Invalid ${e.value} (10-15 digits)');
    }
    final password = fields['password']!.isNotEmpty ? fields['password']! : defaultPassword;
    if (password.isEmpty) {
      errors.add('No password: add a Password column or set a default password');
    } else if (password.length < 6) {
      errors.add('Password must be at least 6 characters');
    }
    final dob = fields['date_of_birth']!;
    if (dob.isNotEmpty) {
      if (!_validDate(dob)) {
        errors.add('Date of birth must be YYYY-MM-DD or DD/MM/YYYY');
      } else if (dob.compareTo(today) > 0) {
        errors.add('Date of birth is in the future');
      }
    }
    final address = fields['address']!;
    if (address.isNotEmpty && address.length < 10) errors.add('Address must be at least 10 characters');
    ImportBatch? batch;
    final batchName = fields['batch']!;
    if (batchName.isNotEmpty) {
      batch = batchesByName[importBatchKey(batchName)];
      if (batch == null) {
        errors.add('Unknown batch "$batchName"');
      } else if (errors.isEmpty && batch.seatsLeft != null) {
        final used = seatsUsed[batch.id] ?? 0;
        if (used >= batch.seatsLeft!) {
          errors.add('Batch "${batch.name}" is full');
        } else {
          seatsUsed[batch.id] = used + 1;
        }
      }
    }
    out.add(ImportRow(line: r.line, fields: fields, errors: errors, batch: batch));
  }
  return out;
}

/// Error report: every row that cannot be (or was not) imported, with the reason.
String importErrorReportCsv(List<ImportRow> rows, Map<int, ImportResult> results) => toCsv(
      ['Line', 'Name', 'Email', 'Batch', 'Problem'],
      [
        for (final r in rows)
          if (!r.ready)
            [r.line, r.f('full_name'), r.f('email'), r.f('batch'), r.errors.join('; ')]
          else if (results[r.line] case final res? when res.message != null)
            [r.line, r.f('full_name'), r.f('email'), r.f('batch'), res.message],
      ],
    );

// ───────────────────────────── Commit results ─────────────────────────────

enum ImportOutcome { running, created, enrolled, enrolFailed, failed, cancelled }

class ImportResult {
  final ImportOutcome outcome;
  final String? message;
  const ImportResult(this.outcome, [this.message]);
}

/// Lower-cased emails among [emails] that already have a profile. `in.()` lists go 200 at a time; the original
/// and lower-cased spellings are both sent because profiles.email keeps whatever case the account was created with.
Future<Set<String>> _existingEmails(Iterable<String> emails) async {
  final values = {for (final e in emails) ...[e, e.toLowerCase()]}.where((e) => e.isNotEmpty).toList();
  final chunks = [for (var i = 0; i < values.length; i += 200) values.sublist(i, min(i + 200, values.length))];
  final res = await Future.wait(chunks.map((c) => supabase.from('profiles').select('email').inFilter('email', c)));
  return {for (final rows in res) for (final r in rows) (r['email'] as String? ?? '').toLowerCase()};
}

/// Active batches named in the file, with seats left (capacity − active enrolments, as batch_enrollments_screen).
Future<Map<String, ImportBatch>> _matchBatches(Set<String> lowerNames) async {
  if (lowerNames.isEmpty) return const {};
  final rows = await supabase.from('batches').select('id, name, capacity').eq('is_active', true);
  final matched = rows.where((b) => lowerNames.contains(importBatchKey(b['name'] as String? ?? ''))).toList();
  final counts = await Future.wait(matched.map((b) => supabase.from('enrollments').count(CountOption.exact).eq('batch_id', b['id'] as String).eq('is_active', true).then<int?>((n) => n, onError: (_) => null)));
  return {
    for (var i = 0; i < matched.length; i++)
      importBatchKey(matched[i]['name'] as String): ImportBatch(
        id: matched[i]['id'] as String,
        name: decodeHtmlEntities(matched[i]['name'] as String),
        seatsLeft: counts[i] == null ? null : max(((matched[i]['capacity'] as num?)?.toInt() ?? 0) - counts[i]!, 0),
      ),
  };
}

/// Top-level on purpose: an `Isolate.run` closure created inside a widget would capture (unsendable) hook state.
Future<ParsedImport> parseStudentCsvOffThread(String text) => runHeavy(() => parseStudentCsv(text), size: text.length);

/// Reads a picked file; Excel "CSV" saved in a Windows code page is not valid UTF-8, so fall back to Latin-1.
Future<String> _readCsv(String uri) async {
  final bytes = await File(uri.startsWith('file:') ? Uri.parse(uri).toFilePath() : uri).readAsBytes();
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes);
  }
}

// ───────────────────────────── Screen ─────────────────────────────

typedef _Ctx = ({Map<String, ImportBatch> batches, Set<String> existing});

class AdminImportScreen extends HookConsumerWidget {
  const AdminImportScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final layout = useLayout();
    final fileName = useState<String?>(null);
    final parsed = useState<ParsedImport?>(null);
    final ctx = useState<_Ctx?>(null);
    final ctxError = useState<Object?>(null);
    final busy = useState(false);
    final errorsOnly = useState(false);
    final results = useState<Map<int, ImportResult>>(const {});
    final running = useState(false);
    final cancelling = useState(false);
    final finished = useState(false);
    final abort = useRef<AbortController?>(null);
    final pwCtl = useTextEditingController();
    // Default password and account ids of the last run: the login list and "Retry failed" need them.
    final usedPw = useRef('');
    final createdIds = useRef(<int, String>{});
    final defaultPw = useDebouncedText(pwCtl);
    useEffect(() => () => abort.value?.abort(), const []);

    final rows = useMemoized(() {
      final p = parsed.value, x = ctx.value;
      if (p == null || x == null || p.fatal != null) return const <ImportRow>[];
      return validateImport(p.records, batchesByName: x.batches, existingEmails: x.existing, defaultPassword: defaultPw, today: getTodayIST());
    }, [parsed.value, ctx.value, defaultPw]);
    final readyCount = useMemoized(() => rows.where((r) => r.ready).length, [rows]);
    final visible = useMemoized(() => errorsOnly.value ? rows.where((r) => !r.ready || (results.value[r.line]?.message != null)).toList() : rows, [rows, errorsOnly.value, results.value]);
    final needsDefaultPw = parsed.value?.records.any((r) => (r.fields['password'] ?? '').isEmpty) ?? false;

    Future<void> check() async {
      final p = parsed.value;
      if (p == null || p.fatal != null) return;
      busy.value = true;
      ctxError.value = null;
      try {
        final emails = {for (final r in p.records) (r.fields['email'] ?? '').trim()}..remove('');
        final batchNames = {for (final r in p.records) importBatchKey(r.fields['batch'] ?? '')}..remove('');
        final both = await Future.wait([_existingEmails(emails), _matchBatches(batchNames)]);
        if (!context.mounted) return;
        ctx.value = (existing: both[0] as Set<String>, batches: both[1] as Map<String, ImportBatch>);
      } catch (e, st) {
        captureException(e, stack: st);
        if (context.mounted) ctxError.value = e;
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    Future<void> pick() async {
      final file = await pickDocument();
      if (file == null) return;
      final ext = file.name.toLowerCase().split('.').last;
      if (ext != 'csv' && ext != 'txt') {
        toast.error('Choose a .csv file', 'In Excel or Google Sheets: File → Save as / Download → CSV.');
        return;
      }
      busy.value = true;
      try {
        final text = await _readCsv(file.uri);
        final p = await parseStudentCsvOffThread(text);
        if (!context.mounted) return;
        fileName.value = file.name;
        parsed.value = p;
        ctx.value = null;
        results.value = const {};
        finished.value = false;
        errorsOnly.value = false;
        if (p.fatal != null) {
          haptics.errorPattern();
          busy.value = false;
          return;
        }
        await check();
      } catch (e, st) {
        captureException(e, stack: st);
        toast.error(errorMessage(e, 'Could not read the file'));
        if (context.mounted) busy.value = false;
      }
    }

    void reset() {
      fileName.value = null;
      parsed.value = null;
      ctx.value = null;
      ctxError.value = null;
      results.value = const {};
      finished.value = false;
      errorsOnly.value = false;
      createdIds.value = {};
    }

    void put(int line, ImportResult r) {
      if (context.mounted) results.value = {...results.value, line: r};
    }

    /// Creates the account (unless [existingId]: already created, only the enrolment failed) and enrols it.
    Future<void> importOne(ImportRow r, String pw, {String? existingId}) async {
      put(r.line, const ImportResult(ImportOutcome.running));
      var id = existingId;
      if (id == null) {
        try {
          final res = await api<Map<String, dynamic>>('/api/admin/users', method: 'POST', body: r.createBody(pw));
          id = (res['user'] as Map?)?['id'] as String?;
          if (id != null) createdIds.value[r.line] = id;
        } catch (e) {
          put(r.line, ImportResult(ImportOutcome.failed, errorMessage(e, 'Could not create the account')));
          return;
        }
      }
      if (r.batch == null || id == null) {
        put(r.line, const ImportResult(ImportOutcome.created));
        return;
      }
      try {
        // Brand-new student: no earlier enrolment to reactivate, so the insert branch of batch_enrollments_screen.
        await supabase.from('enrollments').insert({'student_id': id, 'batch_id': r.batch!.id, 'is_active': true});
        put(r.line, const ImportResult(ImportOutcome.enrolled));
      } catch (e) {
        put(r.line, ImportResult(ImportOutcome.enrolFailed, 'Account created, but enrolling in ${r.batch!.name} failed: ${errorMessage(e, 'unknown error')}'));
      }
    }

    Future<void> commit() async {
      final ready = rows.where((r) => r.ready).toList();
      final p = parsed.value;
      if (ready.isEmpty || p == null) return;
      final n = ready.length;
      final noun = 'student account${n == 1 ? '' : 's'}';
      final problems = p.problems;
      final ok = problems.isEmpty
          ? await confirm(context, 'Create $n $noun? Rows with errors are skipped.', title: 'Import students', confirmLabel: 'Import')
          : await confirm(
              context,
              'The file had ${problems.length} problem${problems.length == 1 ? '' : 's'}:\n${problems.take(4).map((s) => '• $s').join('\n')}${problems.length > 4 ? '\n…' : ''}\n\nCreate the $n ready $noun anyway?',
              title: 'Import despite file problems?',
              confirmLabel: 'Import anyway',
              destructive: true,
            );
      if (!ok || !context.mounted) return;
      haptics.mediumClick();
      final ctl = AbortController();
      abort.value = ctl;
      running.value = true;
      cancelling.value = false;
      results.value = const {};
      createdIds.value = {};

      final pw = defaultPw;
      usedPw.value = pw;
      await runPool<ImportRow, void>(ready, 3, (r, _) => importOne(r, pw), ctl);
      if (!context.mounted) return;
      results.value = {
        ...results.value,
        for (final r in ready)
          if (results.value[r.line] == null || results.value[r.line]!.outcome == ImportOutcome.running) r.line: const ImportResult(ImportOutcome.cancelled, 'Cancelled before import'),
      };
      running.value = false;
      finished.value = true;
      abort.value = null;
      final created = results.value.values.where((r) => const {ImportOutcome.created, ImportOutcome.enrolled, ImportOutcome.enrolFailed}.contains(r.outcome)).length;
      final failed = results.value.values.where((r) => r.outcome == ImportOutcome.failed || r.outcome == ImportOutcome.enrolFailed).length;
      if (failed == 0 && !ctl.aborted) {
        haptics.successPattern();
        toast.success('Imported $created student${created == 1 ? '' : 's'}');
      } else {
        haptics.errorPattern();
        toast.info('Imported $created of $n', failed > 0 ? '$failed need attention — download the error report.' : 'Import cancelled.');
      }
    }

    final retryable = [
      for (final r in rows)
        if (const {ImportOutcome.failed, ImportOutcome.enrolFailed, ImportOutcome.cancelled}.contains(results.value[r.line]?.outcome)) r,
    ];

    Future<void> retryFailed() async {
      if (retryable.isEmpty) return;
      haptics.mediumClick();
      final ctl = AbortController();
      abort.value = ctl;
      running.value = true;
      cancelling.value = false;
      final targets = [...retryable];
      await runPool<ImportRow, void>(targets, 3, (r, _) => importOne(r, usedPw.value, existingId: createdIds.value[r.line]), ctl);
      if (!context.mounted) return;
      running.value = false;
      abort.value = null;
      final stillBad = targets.where((r) => results.value[r.line]?.outcome != ImportOutcome.created && results.value[r.line]?.outcome != ImportOutcome.enrolled).length;
      if (stillBad == 0) {
        haptics.successPattern();
        toast.success('Retried ${targets.length} row${targets.length == 1 ? '' : 's'}', 'All of them went through');
      } else {
        haptics.errorPattern();
        toast.info('${targets.length - stillBad} of ${targets.length} went through', '$stillBad still need attention — see the row messages.');
      }
    }

    Future<void> share(String content, String name) async {
      try {
        await shareTextFile(content, name, 'text/csv');
      } catch (e) {
        toast.error(errorMessage(e, 'Could not share the file'));
      }
    }

    final p = parsed.value;
    final hasErrors = rows.length != readyCount || results.value.values.any((r) => r.message != null);

    final header = <Widget>[
      if (p == null && !busy.value)
        EmptyState(
          icon: Icon(LucideIcons.fileUp, size: 26, color: c.mutedForeground),
          title: 'Import students from a CSV',
          description: 'Columns: Full Name, Email, Password, Phone, Parent Phone, Batch (and more in the template). Nothing is created until you review the dry run.',
          action: pick,
          actionLabel: 'Choose CSV file',
        ),
      if (p == null && !busy.value)
        Center(
          child: AppButton(
            title: 'Download template',
            variant: ButtonVariant.ghost,
            size: ButtonSize.sm,
            icon: Icon(LucideIcons.download, size: 16, color: c.primary),
            onPressed: () => share(importTemplateCsv, 'student_import_template.csv'),
          ),
        ),
      if (p != null)
        AppCard(
          child: Row(
            spacing: Spacing.md,
            children: [
              Icon(LucideIcons.fileSpreadsheet, size: 22, color: c.primary),
              Expanded(child: AppText(fileName.value ?? 'CSV file', variant: TextVariant.label, maxLines: 2, overflow: TextOverflow.ellipsis)),
              AppButton(title: 'Change', size: ButtonSize.sm, variant: ButtonVariant.outline, disabled: running.value, onPressed: () => finished.value ? reset() : pick()),
            ],
          ),
        ),
      if (p?.fatal != null) EmptyState(icon: Icon(LucideIcons.fileX, size: 26, color: c.destructive), title: 'Cannot import this file', description: p!.fatal, action: pick, actionLabel: 'Choose another file'),
      if (p != null && p.problems.isNotEmpty) ImportProblemsCard(problems: p.problems),
      if (p != null && p.fatal == null && needsDefaultPw && !finished.value)
        AppInput(
          label: 'Default password',
          controller: pwCtl,
          enabled: !running.value,
          hint: 'Used for rows without a password (min 6 characters). Share it with those students.',
        ),
      if (busy.value) const SkeletonList(count: 3),
      if (!busy.value && ctxError.value != null) ErrorState(error: ctxError.value, title: 'Could not check the file against existing accounts', onRetry: check),
      if (rows.isNotEmpty) ...[
        ImportCounts(total: rows.length, ready: readyCount, results: results.value),
        if (hasErrors)
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            children: [
              AppChip(label: 'All rows', selected: !errorsOnly.value, onTap: () => errorsOnly.value = false),
              AppChip(label: 'Errors only', selected: errorsOnly.value, onTap: () => errorsOnly.value = true),
              AppButton(
                title: 'Error report',
                size: ButtonSize.sm,
                variant: ButtonVariant.ghost,
                icon: Icon(LucideIcons.download, size: 16, color: c.primary),
                onPressed: () => share(importErrorReportCsv(rows, results.value), 'student_import_errors_${getTodayIST()}.csv'),
              ),
            ],
          ),
      ],
    ];

    final cacheExtent = ref.watch(perfProvider.select((b) => b.listCacheExtent));
    Widget rowList() => visible.isEmpty && rows.isNotEmpty
        ? const SliverToBoxAdapter(child: EmptyState(title: 'No rows with errors', description: 'Every row is ready to import.'))
        : SliverList.builder(
            itemCount: visible.length,
            addAutomaticKeepAlives: false,
            itemBuilder: (_, i) => Padding(
              padding: const EdgeInsets.only(bottom: Spacing.sm),
              child: ImportRowTile(key: ValueKey(visible[i].line), row: visible[i], result: results.value[visible[i].line]),
            ),
          );
    final pad = EdgeInsets.all(layout.gutter);
    final headerSliver = SliverPadding(padding: pad, sliver: SliverList.list(children: [for (final w in header) Padding(padding: const EdgeInsets.only(bottom: Spacing.md), child: w)]));

    final Widget body = layout.isWide && rows.isNotEmpty
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: 380, child: CustomScrollView(slivers: [headerSliver])),
              VerticalDivider(width: 1, color: c.border),
              Expanded(child: CustomScrollView(scrollCacheExtent: ScrollCacheExtent.pixels(cacheExtent), slivers: [SliverPadding(padding: pad, sliver: rowList())])),
            ],
          )
        : Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: layout.contentMaxWidth ?? double.infinity),
              child: CustomScrollView(
                scrollCacheExtent: ScrollCacheExtent.pixels(cacheExtent),
                slivers: [
                  headerSliver,
                  if (rows.isNotEmpty) SliverPadding(padding: pad.copyWith(top: 0), sliver: rowList()),
                ],
              ),
            ),
          );

    final done = results.value.values.where((r) => r.outcome != ImportOutcome.running).length;
    return PopScope(
      canPop: !running.value,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) toast.info('Import in progress', 'Cancel it first, or wait for it to finish.');
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Import Students')),
        body: SafeArea(top: false, bottom: rows.isEmpty, child: body),
        bottomNavigationBar: rows.isEmpty
            ? null
            : ImportCommitBar(
                ready: readyCount,
                done: done,
                running: running.value,
                finished: finished.value,
                cancelling: cancelling.value,
                onImport: commit,
                onCancel: () {
                  abort.value?.abort();
                  cancelling.value = true;
                  haptics.lightClick();
                },
                onStartOver: reset,
                retryCount: retryable.length,
                onRetry: retryFailed,
                onShareLogins: () {
                  final csv = importLoginListCsv(rows, results.value, usedPw.value);
                  if (csv.split('\n').where((l) => l.trim().isNotEmpty).length <= 1) {
                    toast.info('No accounts were created', 'There is no login list to share yet.');
                    return;
                  }
                  share(csv, 'student_logins_${getTodayIST()}.csv');
                },
              ),
      ),
    );
  }
}

// ───────────────────────────── Public pieces (layout-tested) ─────────────────────────────

const _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

class ImportProblemsCard extends ConsumerWidget {
  final List<String> problems;
  const ImportProblemsCard({super.key, required this.problems});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = ref.watch(isDarkProvider);
    return Container(
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(
        color: isDark ? const Color.fromRGBO(245, 158, 11, 0.12) : Palette.amber[50],
        border: Border.all(color: isDark ? const Color.fromRGBO(245, 158, 11, 0.4) : Palette.amber[200]!),
        borderRadius: BorderRadius.circular(Radii.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 2,
        children: [
          AppText('File problems — you will be asked to confirm before importing', variant: TextVariant.label, color: isDark ? Palette.amber[400] : Palette.amber[700]),
          for (final s in problems.take(8)) AppText('• $s', variant: TextVariant.small, color: isDark ? Palette.amber[300] : Palette.amber[800]),
          if (problems.length > 8) AppText('…and ${problems.length - 8} more', variant: TextVariant.small, tone: TextTone.muted),
        ],
      ),
    );
  }
}

class ImportCounts extends StatelessWidget {
  final int total, ready;
  final Map<int, ImportResult> results;
  const ImportCounts({super.key, required this.total, required this.ready, this.results = const {}});

  @override
  Widget build(BuildContext context) {
    int count(Set<ImportOutcome> o) => results.values.where((r) => o.contains(r.outcome)).length;
    final created = count(const {ImportOutcome.created, ImportOutcome.enrolled, ImportOutcome.enrolFailed});
    final failed = count(const {ImportOutcome.failed});
    return Wrap(
      spacing: Spacing.sm,
      runSpacing: Spacing.sm,
      children: [
        _Count(label: 'rows', value: total, tone: BadgeTone.neutral),
        _Count(label: 'ready', value: ready, tone: BadgeTone.success),
        _Count(label: 'with errors', value: total - ready, tone: total == ready ? BadgeTone.neutral : BadgeTone.destructive),
        if (results.isNotEmpty) ...[
          _Count(label: 'created', value: created, tone: BadgeTone.primary),
          if (failed > 0) _Count(label: 'failed', value: failed, tone: BadgeTone.destructive),
        ],
      ],
    );
  }
}

class _Count extends ConsumerWidget {
  final String label;
  final int value;
  final BadgeTone tone;
  const _Count({required this.label, required this.value, required this.tone});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final col = badgeColors(tone, ref.watch(isDarkProvider));
    return Container(
      constraints: const BoxConstraints(minHeight: 32),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(color: col.bg, borderRadius: BorderRadius.circular(Radii.full)),
      child: AppText('$value $label', variant: TextVariant.label, color: col.fg, style: _tabular),
    );
  }
}

({String label, BadgeTone tone}) _statusOf(ImportRow row, ImportResult? res) => switch (res?.outcome) {
      ImportOutcome.running => (label: 'Importing…', tone: BadgeTone.info),
      ImportOutcome.created => (label: 'Created', tone: BadgeTone.success),
      ImportOutcome.enrolled => (label: 'Created + enrolled', tone: BadgeTone.success),
      ImportOutcome.enrolFailed => (label: 'Not enrolled', tone: BadgeTone.warning),
      ImportOutcome.failed => (label: 'Failed', tone: BadgeTone.destructive),
      ImportOutcome.cancelled => (label: 'Cancelled', tone: BadgeTone.neutral),
      null => row.ready ? (label: 'Ready', tone: BadgeTone.success) : (label: 'Error', tone: BadgeTone.destructive),
    };

/// One dry-run / import row. Own widget + repaint layer so a result update repaints one tile.
class ImportRowTile extends ConsumerWidget {
  final ImportRow row;
  final ImportResult? result;
  const ImportRowTile({super.key, required this.row, this.result});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final status = _statusOf(row, result);
    final messages = [...row.errors, ?result?.message];
    final name = row.f('full_name');
    final sub = [row.f('email'), if (row.f('phone').isNotEmpty) row.f('phone')].where((s) => s.isNotEmpty).join(' · ');
    return RepaintBoundary(
      child: Semantics(
        label: 'Line ${row.line}, ${name.isEmpty ? 'no name' : name}, ${status.label}',
        child: AppCard(
          padding: const EdgeInsets.all(Spacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.xs,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Spacing.sm,
                children: [
                  AppText('${row.line}', variant: TextVariant.small, tone: TextTone.muted, style: _tabular),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppText(name.isEmpty ? '(no name)' : name, variant: TextVariant.subheading, maxLines: 1, overflow: TextOverflow.ellipsis),
                        if (sub.isNotEmpty) AppText(sub, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2, overflow: TextOverflow.ellipsis),
                      ],
                    ),
                  ),
                  Flexible(child: AppBadge(label: status.label, tone: status.tone)),
                ],
              ),
              if (row.batch != null) Row(spacing: Spacing.xs, children: [Icon(LucideIcons.layers, size: 14, color: c.mutedForeground), Expanded(child: AppText(row.batch!.name, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, overflow: TextOverflow.ellipsis))]),
              for (final m in messages) AppText('• $m', variant: TextVariant.small, tone: result?.outcome == ImportOutcome.enrolFailed ? TextTone.muted : TextTone.destructive),
            ],
          ),
        ),
      ),
    );
  }
}

class ImportCommitBar extends ConsumerWidget {
  final int ready, done;
  final bool running, finished, cancelling;
  final VoidCallback onImport, onCancel, onStartOver;
  /// Rows that failed, half-failed (account but no enrolment) or were cancelled; offered for a retry when finished.
  final int retryCount;
  final VoidCallback? onRetry;
  /// Shares name / email / temporary password of the created accounts.
  final VoidCallback? onShareLogins;
  const ImportCommitBar({
    super.key,
    required this.ready,
    required this.done,
    required this.running,
    required this.finished,
    required this.cancelling,
    required this.onImport,
    required this.onCancel,
    required this.onStartOver,
    this.retryCount = 0,
    this.onRetry,
    this.onShareLogins,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final status = running
        ? (cancelling ? 'Stopping after the current rows…' : 'Importing $done of $ready')
        : finished
        ? 'Import finished: $done of $ready processed'
        : ready == 0
        ? 'Fix the errors in the file to import'
        : '$ready row${ready == 1 ? '' : 's'} ready. Rows with errors are skipped.';
    return Container(
      decoration: BoxDecoration(color: c.card, border: Border(top: BorderSide(color: c.border))),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.sm, Spacing.lg, Spacing.sm),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: Spacing.sm,
            children: [
              if (running || finished)
                ClipRRect(
                  borderRadius: BorderRadius.circular(Radii.full),
                  child: LinearProgressIndicator(value: ready == 0 ? 0 : done / ready, minHeight: 6, backgroundColor: c.muted, color: c.primary),
                ),
              if (finished && !running)
                AppText(status, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2, overflow: TextOverflow.ellipsis, style: _tabular),
              if (finished && !running)
                // Wrap, not Row: three actions do not fit one line at 320 dp / 1.6x text.
                Wrap(
                  spacing: Spacing.sm,
                  runSpacing: Spacing.xs,
                  alignment: WrapAlignment.end,
                  children: [
                    if (retryCount > 0 && onRetry != null)
                      AppButton(title: 'Retry $retryCount failed', size: ButtonSize.sm, onPressed: onRetry, icon: const Icon(LucideIcons.rotateCcw, size: 16, color: Palette.white)),
                    if (onShareLogins != null)
                      AppButton(title: 'Share login list', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: onShareLogins, icon: Icon(LucideIcons.share2, size: 16, color: c.foreground)),
                    AppButton(title: 'New import', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: onStartOver),
                  ],
                )
              else
                Row(
                  spacing: Spacing.md,
                  children: [
                    Expanded(child: AppText(status, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2, overflow: TextOverflow.ellipsis, style: _tabular)),
                    if (running)
                      AppButton(title: 'Cancel', size: ButtonSize.sm, variant: ButtonVariant.outline, disabled: cancelling, onPressed: onCancel)
                    else
                      AppButton(title: 'Import $ready', size: ButtonSize.sm, disabled: ready == 0, onPressed: onImport, icon: const Icon(LucideIcons.upload, size: 16, color: Palette.white)),
                  ],
                ),

            ],
          ),
        ),
      ),
    );
  }
}
