import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/api.dart';
import '../../core/storage.dart';
import '../../core/supabase.dart';
import '../../hooks/use_online.dart';
import '../../hooks/use_row_cache.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart';
import '../../lib/files.dart';
import '../../lib/isolates.dart';
import '../../lib/marks.dart';
import '../../lib/marks_csv.dart';
import '../../lib/monitoring.dart';
import '../../lib/offline_queue.dart';
import '../../lib/report_card.dart';
import '../../lib/upload.dart';
import '../../models/models.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../../lib/my_batches.dart';

class MarksheetPhoto {
  final String url;
  final String name;
  const MarksheetPhoto({required this.url, required this.name});
  Map<String, dynamic> toJson() => {'url': url, 'name': name};
  factory MarksheetPhoto.fromJson(Map<String, dynamic> j) => MarksheetPhoto(url: (j['url'] as String?) ?? '', name: (j['name'] as String?) ?? '');
}

/// Marks-entry row model (public so the card can be pumped in layout tests).
class StudentMark {
  final String studentId;
  final String? fullName;
  final String email;
  final num? score;
  final String remarks;
  final String? marksheetUrl;
  final String? marksheetFileName;
  final List<MarksheetPhoto> marksheetPhotos;
  const StudentMark({required this.studentId, this.fullName, required this.email, this.score, required this.remarks, this.marksheetUrl, this.marksheetFileName, required this.marksheetPhotos});

  StudentMark copyWith({num? score, bool clearScore = false, String? remarks, List<MarksheetPhoto>? marksheetPhotos}) => StudentMark(
        studentId: studentId,
        fullName: fullName,
        email: email,
        score: clearScore ? null : (score ?? this.score),
        remarks: remarks ?? this.remarks,
        marksheetUrl: marksheetUrl,
        marksheetFileName: marksheetFileName,
        marksheetPhotos: marksheetPhotos ?? this.marksheetPhotos,
      );

  Map<String, dynamic> toJson() => {
        'student_id': studentId,
        'full_name': fullName,
        'email': email,
        'score': score,
        'remarks': remarks,
        'marksheet_url': marksheetUrl,
        'marksheet_file_name': marksheetFileName,
        'marksheet_photos': [for (final p in marksheetPhotos) p.toJson()],
      };

  factory StudentMark.fromJson(Map<String, dynamic> j) => StudentMark(
        studentId: (j['student_id'] as String?) ?? '',
        fullName: j['full_name'] as String?,
        email: (j['email'] as String?) ?? '',
        score: j['score'] as num?,
        remarks: (j['remarks'] as String?) ?? '',
        marksheetUrl: j['marksheet_url'] as String?,
        marksheetFileName: j['marksheet_file_name'] as String?,
        marksheetPhotos: [for (final p in (j['marksheet_photos'] as List? ?? const [])) if (p is Map) MarksheetPhoto.fromJson(Map<String, dynamic>.from(p))],
      );
}

class _ReportCard {
  final String id;
  final ReportCardStudent card;
  const _ReportCard(this.id, this.card);
}

class _ReportCards {
  final ReportCardMeta meta;
  final List<_ReportCard> students;
  const _ReportCards({required this.meta, required this.students});
}

const _linkedTestPaperPrefix = '[TP:';
const _ttl = Duration(minutes: 20);

String? _getLinkedTestPaperId(String? text) {
  if (text == null || text.isEmpty) return null;
  final markerStart = text.contains('[TP:')
      ? text.indexOf('[TP:') + 4
      : text.contains('[linked_test_paper:')
          ? text.indexOf('[linked_test_paper:') + 19
          : -1;
  if (markerStart == -1) return null;
  final end = text.indexOf(']', markerStart);
  if (end == -1) return null;
  final id = text.substring(markerStart, end).trim();
  return id.isEmpty ? null : id;
}

String _toSafeSegment(String value) {
  final v = value.replaceAll(RegExp(r'[^a-zA-Z0-9 _-]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  return v.isEmpty ? 'general' : v;
}

Future<Map<String, dynamic>?> _readCache(String key) async {
  final c = await Storage.getJSON<Map<String, dynamic>?>(StorageKeys.cachePrefix + key, null);
  if (c == null) return null;
  final at = (c['at'] as num?)?.toInt() ?? 0;
  if (DateTime.now().millisecondsSinceEpoch - at >= _ttl.inMilliseconds) return null;
  final v = c['value'];
  return v is Map ? Map<String, dynamic>.from(v) : null;
}

Future<void> _writeCache(String key, Map<String, dynamic> value) => Storage.setJSON(StorageKeys.cachePrefix + key, {'at': DateTime.now().millisecondsSinceEpoch, 'value': value});

List<T> _list<T>(Object? v, T Function(Map<String, dynamic>) f) => [for (final x in (v as List? ?? const [])) if (x is Map) f(Map<String, dynamic>.from(x))];

/// Top-level so the closure sent to the isolate captures only its own arguments (a build-scope closure would drag
/// the widget context along and fail to serialise).
Future<List<CsvMarkRow>> _parseCsvOffThread(String text, List<StudentLite> students, num totalMarks) =>
    runHeavy(() => parseMarksCsv(text, students, totalMarks), size: text.length);

/// Raw marks from a typed cell, matching what the CSV import stores: "46" → 46, "46/60" → 46.
/// [parseScoreExpression] turns a fraction into a percent of 100, so "46/60" on a 60-mark exam was saved as
/// 77 and the card then read 128 %. The denominator is only a cross-check: it must equal the exam total.
/// Returns null for empty input and for anything outside 0..total (same rule as [parseMarksCsv]).
num? parseTypedMarks(String input, int totalMarks) {
  final t = input.trim();
  if (t.isEmpty) return null;
  final total = totalMarks <= 0 ? 100 : totalMarks;
  final slash = t.indexOf('/');
  num? earned;
  if (slash >= 0) {
    final outOf = num.tryParse(t.substring(slash + 1).trim());
    if (outOf == null || outOf != total) return null;
    earned = num.tryParse(t.substring(0, slash).trim());
  } else {
    earned = parseScoreExpression(t);
  }
  if (earned == null || earned < 0 || earned > total) return null;
  return earned;
}

/// Unsaved field text per student (score, remarks) — written per keystroke without a rebuild, applied on blur or save.
typedef _Draft = ({String score, String remarks});

class TutorMarksScreen extends HookConsumerWidget {
  const TutorMarksScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final profile = ref.watch(profileProvider)!;
    final userId = profile.id;

    final batches = useState<List<Batch>>(const []);
    final exams = useState<List<Exam>>(const []);
    final students = useState<List<StudentMark>>(const []);
    final selectedExam = useState('');
    // Reset the window on exam change only; a blur-commit rebuilds `students` and must not collapse "Show more".
    final studentRows = useWindowed(students.value, resetKeys: [selectedExam.value]);
    // Committing one student's score rebuilds `students`; hand Flutter the identical widget for every
    // other row so a blur repaints one card, not the whole roster.
    final rowCache = useRowCache();
    final initialMarkIds = useState<Set<String>>(const {});
    final loading = useState(true);
    final refreshing = useState(false);
    final saving = useState(false);
    final deleting = useState(false);
    final uploadingStudentId = useState<String?>(null);
    final selectedBatch = useState('all');
    final currentExam = useState<Exam?>(null);
    final drafts = useRef(<String, _Draft>{});
    // One focus node per visible score field, so "next" on a remarks keyboard lands on the next student's marks.
    final scoreFocus = useRef(<String, FocusNode>{});
    useEffect(() => () {
          for (final n in scoreFocus.value.values) {
            n.dispose();
          }
        }, const []);
    FocusNode focusFor(String id) => scoreFocus.value[id] ??= FocusNode(debugLabel: 'marks:$id');
    final pendingSync = useState(false);
    final syncFailure = useState(false);
    final lastSavedAt = useState<String?>(null);
    final buildingReports = useState(false);
    final selectedExamRef = useRef(selectedExam.value);
    selectedExamRef.value = selectedExam.value;
    final batchesRef = useRef(batches.value);
    batchesRef.value = batches.value;
    bool mounted() => context.mounted;

    // Callbacks read the live `.value`s; they re-create (and their effects re-run) only when the batch *ids*
    // change. Keyed on list identity, the cache paint + network result each re-ran the exam and roster
    // queries (up to ~5 roster loads per open, and a duplicate test-paper → exam insert race).
    final batchKey = batches.value.map((b) => b.id).join(',');
    final batchMap = useMemoized(() => {for (final b in batches.value) b.id: b}, [batches.value]);

    final fetchBatches = useCallback(() async {
      final cachedBase = await _readCache('tutor-marks:base:$userId');
      if (!mounted()) return;
      final cachedBatches = cachedBase == null ? const <Batch>[] : _list(cachedBase['batches'], Batch.fromJson);
      if (cachedBatches.isNotEmpty) {
        batches.value = cachedBatches;
        final sb = cachedBase!['selectedBatch'] as String?;
        if (sb != null && sb.isNotEmpty && selectedBatch.value == 'all') selectedBatch.value = sb;
        if (cachedBase['exams'] != null) exams.value = _list(cachedBase['exams'], Exam.fromJson);
        final se = cachedBase['selectedExam'] as String?;
        if (se != null && se.isNotEmpty && selectedExam.value.isEmpty) selectedExam.value = se;
        loading.value = false;
        if (!await isOnlineNow()) return;
      }
      try {
        final batchTutors = await tutorBatchLinkRows(userId);
        if (!mounted()) return;
        if (batchTutors.isNotEmpty) {
          final data = await supabase.from('batches').select('id, name, subject, is_active').inFilter('id', batchTutors.map((bt) => bt['batch_id'] as String).toList()).eq('is_active', true);
          if (!mounted()) return;
          batches.value = data.map(Batch.fromJson).toList();
        }
      } catch (e) {
        toast.error(errorMessage(e));
      }
      if (mounted()) loading.value = false;
    }, [userId]);

    final queryExams = useCallback((List<String> batchIds, String today) {
      var q = supabase.from('exams').select('*').inFilter('batch_id', batchIds).lte('exam_date', today);
      if (selectedBatch.value != 'all') q = q.eq('batch_id', selectedBatch.value);
      return q.order('exam_date', ascending: false);
    }, [selectedBatch.value]);

    final fetchExams = useCallback(() async {
      if (batches.value.isEmpty) {
        exams.value = const [];
        selectedExam.value = '';
        students.value = const [];
        currentExam.value = null;
        return;
      }
      final cacheKey = 'tutor-marks:exams:$userId:${selectedBatch.value}';
      final baseCacheKey = 'tutor-marks:base:$userId';
      final cached = await _readCache(cacheKey);
      if (!mounted()) return;
      final cachedExams = cached == null ? const <Exam>[] : _list(cached['exams'], Exam.fromJson);
      if (cachedExams.isNotEmpty) {
        exams.value = cachedExams;
        final se = cached!['selectedExam'] as String?;
        if (se != null && se.isNotEmpty && selectedExam.value.isEmpty) selectedExam.value = se;
        if (!await isOnlineNow()) return;
      }
      final batchIds = batches.value.map((b) => b.id).toList();
      final today = getTodayIST();
      // The test-paper lookup does not depend on the exam list: both reads go out together.
      var tpQuery = supabase.from('test_papers').select('id, title, description, batch_id, student_id, test_date, test_type').inFilter('batch_id', batchIds).isFilter('student_id', null).lte('test_date', today);
      if (selectedBatch.value != 'all') tpQuery = tpQuery.eq('batch_id', selectedBatch.value);
      final testPapersF = tpQuery.order('test_date', ascending: false).then<List<Map<String, dynamic>>?>((r) => r).catchError((_) => null);
      List<Exam> nextExams;
      try {
        nextExams = (await queryExams(batchIds, today)).map(Exam.fromJson).toList();
      } catch (e) {
        if (!mounted()) return;
        toast.error(errorMessage(e));
        exams.value = const [];
        selectedExam.value = '';
        students.value = const [];
        currentExam.value = null;
        return;
      }
      if (!mounted()) return;

      final testPaperData = await testPapersF;
      if (!mounted()) return;
      if (testPaperData != null && testPaperData.isNotEmpty) {
        final linkedPaperIds = nextExams.map((e) => _getLinkedTestPaperId(e.description)).whereType<String>().toSet();
        final examKeySet = nextExams.map((e) => '${e.batchId}::${e.examDate}::${e.name.toLowerCase().trim()}').toSet();
        final missing = testPaperData.where((p) {
          final batchId = p['batch_id'] as String?;
          if (batchId == null || batchId.isEmpty) return false;
          if (linkedPaperIds.contains(p['id'] as String)) return false;
          return !examKeySet.contains('$batchId::${p['test_date']}::${((p['title'] as String?) ?? '').toLowerCase().trim()}');
        }).toList();
        if (missing.isNotEmpty) {
          try {
            await supabase.from('exams').insert([
              for (final p in missing)
                {
                  'name': p['title'],
                  'description': '$_linkedTestPaperPrefix${p['id']}] ${p['description'] ?? ''}'.trim(),
                  'batch_id': p['batch_id'],
                  'category': p['test_type'] == 'tuition' ? 'tuition' : 'school',
                  'exam_date': p['test_date'],
                  // `test_papers` carries no total-marks column, so 100 is the only default available; the
                  // tutor corrects a 20-mark paper once via "Total Marks" in the exam header below.
                  'total_marks': 100,
                  'created_by': userId,
                },
            ]);
            try {
              nextExams = (await queryExams(batchIds, today)).map(Exam.fromJson).toList();
            } catch (_) {}
          } catch (createErr, st) {
            captureException(createErr, stack: st, context: {'op': 'Failed to sync test papers into exams'});
            toast.error('Some tests could not be prepared for marks entry');
          }
          if (!mounted()) return;
        }
      }
      exams.value = nextExams;
      final current = selectedExamRef.value;
      final examsJson = [for (final e in nextExams) e.toJson()];
      final batchesJson = [for (final b in batches.value) b.toJson()];
      if (nextExams.any((e) => e.id == current)) {
        await _writeCache(cacheKey, {'exams': examsJson, 'selectedExam': current});
        await _writeCache(baseCacheKey, {'batches': batchesJson, 'selectedBatch': selectedBatch.value, 'exams': examsJson, 'selectedExam': current});
        return;
      }
      final nextExamId = nextExams.firstOrNull?.id ?? '';
      selectedExam.value = nextExamId;
      if (nextExamId.isEmpty) currentExam.value = null;
      drafts.value.clear();
      students.value = const [];
      await _writeCache(cacheKey, {'exams': examsJson, 'selectedExam': nextExamId});
      await _writeCache(baseCacheKey, {'batches': batchesJson, 'selectedBatch': selectedBatch.value, 'exams': examsJson, 'selectedExam': nextExamId});
    }, [batchKey, selectedBatch.value, userId, queryExams]);

    final fetchStudentsAndMarks = useCallback(() async {
      loading.value = true;
      final examId = selectedExam.value;
      final exam = exams.value.where((e) => e.id == examId).firstOrNull;
      currentExam.value = exam;
      final cacheKey = 'tutor-marks:students:$userId:$examId';
      final cached = await _readCache(cacheKey);
      if (!mounted()) return;
      final cachedStudents = cached == null ? const <StudentMark>[] : _list(cached['students'], StudentMark.fromJson);
      if (cachedStudents.isNotEmpty) {
        students.value = cachedStudents;
        initialMarkIds.value = {for (final id in (cached!['initialMarkIds'] as List? ?? const [])) id.toString()};
        if (cached['exam'] is Map) currentExam.value = Exam.fromJson(Map<String, dynamic>.from(cached['exam'] as Map));
        loading.value = false;
        if (!await isOnlineNow()) return;
      }
      if (exam == null || exam.batchId.isEmpty) {
        students.value = const [];
        loading.value = false;
        return;
      }
      try {
        final enrollments = await supabase.from('enrollments').select('student_id').eq('batch_id', exam.batchId).eq('is_active', true);
        if (!mounted()) return;
        if (enrollments.isEmpty) {
          students.value = const [];
          loading.value = false;
          return;
        }
        final (profiles, existingMarks) = await (
          supabase.from('profiles').select('id, full_name, email').inFilter('id', enrollments.map((e) => e['student_id'] as String).toList()),
          supabase.from('marks').select('student_id, score, remarks, marksheet_url, marksheet_file_name, marksheet_photos').eq('exam_id', examId),
        ).wait;
        if (!mounted()) return;
        final marksMap = {for (final m in existingMarks) m['student_id'] as String: m};
        final list = [
          for (final p in profiles)
            () {
              final m = marksMap[p['id'] as String];
              final photos = m?['marksheet_photos'];
              return StudentMark(
                studentId: p['id'] as String,
                fullName: p['full_name'] as String?,
                email: (p['email'] as String?) ?? '',
                score: m?['score'] as num?,
                remarks: (m?['remarks'] as String?) ?? '',
                marksheetUrl: m?['marksheet_url'] as String?,
                marksheetFileName: m?['marksheet_file_name'] as String?,
                marksheetPhotos: photos is List ? [for (final x in photos) if (x is Map) MarksheetPhoto.fromJson(Map<String, dynamic>.from(x))] : const [],
              );
            }(),
        ];
        final ids = existingMarks.map((m) => m['student_id'] as String).toList();
        students.value = list;
        initialMarkIds.value = ids.toSet();
        drafts.value.clear();
        await _writeCache(cacheKey, {'students': [for (final s in list) s.toJson()], 'exam': exam.toJson(), 'initialMarkIds': ids});
      } catch (e) {
        if (!mounted()) return;
        toast.error(errorMessage(e));
        students.value = const [];
      }
      if (mounted()) loading.value = false;
    }, [selectedExam.value, userId]);

    useEffect(() {
      fetchBatches();
      return null;
    }, [fetchBatches]);
    useEffect(() {
      if (batches.value.isNotEmpty) fetchExams();
      return null;
    }, [selectedBatch.value, batchKey, fetchExams]);
    useEffect(() {
      if (selectedExam.value.isNotEmpty) fetchStudentsAndMarks();
      return null;
    }, [selectedExam.value, fetchStudentsAndMarks]);

    void updateStudent(String studentId, StudentMark Function(StudentMark) fn) => students.value = [for (final s in students.value) s.studentId == studentId ? fn(s) : s];

    void commitDraft(String studentId, _Draft d) {
      final parsed = parseTypedMarks(d.score, currentExam.value?.totalMarks ?? 100);
      updateStudent(studentId, (x) => x.copyWith(score: parsed, clearScore: parsed == null, remarks: d.remarks));
      drafts.value.remove(studentId);
    }

    /// Fields still focused (or never blurred) when Save / Report Cards is tapped: apply their text first.
    void flushDrafts() {
      for (final e in drafts.value.entries.toList()) {
        commitDraft(e.key, e.value);
      }
    }

    Future<void> uploadMarksheet(StudentMark student, ImageSourceKind source) async {
      final exam = currentExam.value;
      if (exam == null) {
        toast.error('Select an exam first');
        return;
      }
      final file = await pickImage(source, context);
      if (file == null) return;
      if (!(file.mimeType ?? '').startsWith('image/')) {
        toast.error('Please upload an image for marksheet');
        return;
      }
      if ((file.size ?? 0) > 10 * 1024 * 1024) {
        toast.error('Marksheet image must be 10MB or smaller');
        return;
      }
      final batchName = exam.batchId.isNotEmpty ? batchMap[exam.batchId]?.name ?? 'batch' : 'batch';
      final studentName = student.fullName ?? (student.email.isNotEmpty ? student.email : student.studentId.substring(0, 8));
      uploadingStudentId.value = student.studentId;
      try {
        final r = await uploadFile(file, UploadEntityType.marksheet, subPath: '${_toSafeSegment(batchName)}/${_toSafeSegment(exam.name)}/${_toSafeSegment(studentName)}');
        updateStudent(student.studentId, (e) => e.copyWith(marksheetPhotos: [...e.marksheetPhotos, MarksheetPhoto(url: r.url, name: r.fileName.isNotEmpty ? r.fileName : file.name)]));
        toast.success('Marksheet photo added');
      } catch (e) {
        toast.error(errorMessage(e, 'Failed to upload photo'));
      } finally {
        uploadingStudentId.value = null;
      }
    }

    void applyCsv(List<CsvMarkRow> csvRows) {
      final rows = csvRows.where((r) => r.studentId != null && r.include && r.score != null).toList();
      // First matching row wins, as before.
      final byStudent = <String, CsvMarkRow>{};
      for (final r in rows) {
        byStudent.putIfAbsent(r.studentId!, () => r);
      }
      students.value = [
        for (final s in students.value)
          if (byStudent[s.studentId] case final r?) s.copyWith(score: r.score) else s,
      ];
      drafts.value.clear();
      toast.success('${rows.length} mark${rows.length == 1 ? '' : 's'} filled in. Review and tap Save Marks.');
    }

    Future<void> importCsv() async {
      final exam = currentExam.value;
      if (exam == null) {
        toast.error('Select an exam first');
        return;
      }
      final file = await pickDocument();
      if (file == null) return;
      List<CsvMarkRow> rows;
      try {
        final text = await readTextFile(file.uri);
        rows = await _parseCsvOffThread(text, [for (final s in students.value) StudentLite(id: s.studentId, fullName: s.fullName, email: s.email)], exam.totalMarks == 0 ? 100 : exam.totalMarks);
        if (rows.isEmpty) {
          toast.error('No rows found. Expected columns: name or email, marks');
          return;
        }
      } catch (e) {
        toast.error(errorMessage(e, 'Could not read CSV file'));
        return;
      }
      if (!context.mounted) return;
      final applied = await showAppSheet<List<CsvMarkRow>>(
        context,
        title: 'Review imported marks',
        subtitle: 'Tap a row to exclude it. Unmatched names are skipped.',
        scroll: false,
        builder: (_) => _CsvReviewSheet(initial: rows),
      );
      if (applied != null) applyCsv(applied);
    }

    void removePhoto(String studentId, String url) => updateStudent(studentId, (e) => e.copyWith(marksheetPhotos: e.marksheetPhotos.where((p) => p.url != url).toList()));

    Future<void> saveMarks() async {
      if (selectedExam.value.isEmpty) {
        toast.error('Please select an exam');
        return;
      }
      flushDrafts();
      saving.value = true;
      syncFailure.value = false;
      try {
        final marksToSave = [
          for (final s in students.value)
            if (s.score != null)
              {
                'studentId': s.studentId,
                'score': s.score,
                'remarks': s.remarks.isEmpty ? null : s.remarks,
                'marksheetUrl': s.marksheetUrl,
                'marksheetFileName': s.marksheetFileName,
                'marksheetPhotos': [for (final p in s.marksheetPhotos) p.toJson()],
              },
        ];
        final deletedStudentIds = [for (final s in students.value) if (initialMarkIds.value.contains(s.studentId) && s.score == null) s.studentId];
        if (marksToSave.isEmpty && deletedStudentIds.isEmpty) {
          toast.error('Please enter at least one mark or keep existing ones');
          return;
        }
        final r = await sendOrQueue<Object?>(
          '/api/tutor/marks',
          {'examId': selectedExam.value, 'marks': marksToSave, 'deletedStudentIds': deletedStudentIds},
          QueueMeta(kind: 'marks-save', clientId: selectedExam.value, label: 'Exam Marks: ${currentExam.value?.name ?? 'exam'} · ${marksToSave.length} student score${marksToSave.length == 1 ? '' : 's'}'),
        );
        if (r.queued) {
          pendingSync.value = true;
          syncFailure.value = false;
          lastSavedAt.value = null;
          toast.info('Marks queued for sync. They will upload when you are back online.');
          return;
        }
        toast.success('Marks saved successfully');
        pendingSync.value = false;
        syncFailure.value = false;
        lastSavedAt.value = DateTime.now().toUtc().toIso8601String();
        await fetchStudentsAndMarks();
      } catch (e, st) {
        captureException(e, stack: st);
        toast.error(errorMessage(e, 'Failed to save marks'));
        syncFailure.value = true;
      } finally {
        saving.value = false;
      }
    }

    // Report cards: selected exam (live, incl. unsaved edits + remarks) + last 6 batch exams, rank, 90-day attendance.
    Future<void> buildReportCards() async {
      final exam = currentExam.value;
      if (exam == null || exam.batchId.isEmpty || students.value.isEmpty) return;
      flushDrafts();
      buildingReports.value = true;
      try {
        final ids = students.value.map((s) => s.studentId).toList();
        final results = await Future.wait([
          supabase.from('exams').select('id, name, exam_date, total_marks').eq('batch_id', exam.batchId).lte('exam_date', getTodayIST()).order('exam_date', ascending: false).limit(8),
          supabase.from('attendance').select('student_id, status').eq('batch_id', exam.batchId).gte('date', getDaysAgoIST(90)).inFilter('student_id', ids),
        ]);
        final batchExams = results[0];
        final att = results[1];
        final others = batchExams.where((e) => e['id'] != exam.id).take(6).toList();
        final otherMarks = others.isNotEmpty
            ? await supabase.from('marks').select('exam_id, student_id, score').inFilter('exam_id', others.map((e) => e['id'] as String).toList()).inFilter('student_id', ids)
            : const <Map<String, dynamic>>[];
        final markOf = {for (final m in otherMarks) '${m['exam_id']}:${m['student_id']}': m['score'] as num?};
        final attBy = <String, ({int present, int total})>{};
        for (final a in att) {
          final id = (a['student_id'] ?? '').toString();
          final p = attBy[id] ?? (present: 0, total: 0);
          attBy[id] = (present: p.present + (a['status'] != 'absent' ? 1 : 0), total: p.total + 1);
        }
        final scored = [for (final s in students.value) if (s.score != null) s.score!];
        String fmt(String d) => formatDisplayDateIST(d.length >= 10 ? d.substring(0, 10) : d, 'd MMM y');
        final batch = batchMap[exam.batchId];
        final total = exam.totalMarks == 0 ? 100 : exam.totalMarks;
        final cards = _ReportCards(
          meta: ReportCardMeta(
            batchName: batch?.name ?? 'Batch',
            subject: batch?.subject ?? '',
            examName: exam.name,
            tutorName: profile.fullName ?? 'Class Teacher',
            generatedOn: formatDisplayDateIST(DateTime.now(), 'd MMMM y'),
          ),
          students: [
            for (final s in students.value)
              () {
                return _ReportCard(
                  s.studentId,
                  ReportCardStudent(
                    name: s.fullName ?? s.email,
                    email: s.email,
                    rank: s.score == null ? null : 1 + scored.where((x) => x > s.score!).length,
                    classSize: students.value.length,
                    attendance: attBy[s.studentId] ?? (present: 0, total: 0),
                    remark: s.remarks,
                    rows: [
                      ReportCardRow(exam: exam.name, date: fmt(exam.examDate), score: s.score, total: total),
                      for (final e in others)
                        ReportCardRow(
                          exam: (e['name'] as String?) ?? '',
                          date: fmt((e['exam_date'] as String?) ?? ''),
                          score: markOf['${e['id']}:${s.studentId}'],
                          total: (e['total_marks'] as num?) == null || e['total_marks'] == 0 ? 100 : e['total_marks'] as num,
                        ),
                    ],
                  ),
                );
              }(),
          ],
        );
        if (!context.mounted) return;
        await showAppSheet<void>(
          context,
          title: 'Report Cards',
          subtitle: "${cards.meta.examName} · includes each student's remark",
          scroll: false,
          builder: (_) => _ReportCardsSheet(cards: cards),
        );
      } catch (e) {
        toast.error(errorMessage(e, 'Could not prepare report cards'));
      } finally {
        buildingReports.value = false;
      }
    }

    /// Exams auto-created from a test paper default to 100 marks (the paper carries no total), which makes
    /// every percentage on a 20-mark paper wrong. Let the tutor fix the exam total in place.
    Future<void> editTotalMarks(Exam exam) async {
      final next = await showAppSheet<int>(context, title: 'Total marks', subtitle: exam.name, builder: (_) => _TotalMarksSheet(initial: exam.totalMarks));
      if (next == null || next <= 0 || next == exam.totalMarks) return;
      try {
        await supabase.from('exams').update({'total_marks': next}).eq('id', exam.id);
        exams.value = [for (final e in exams.value) if (e.id == exam.id) Exam.fromJson({...e.toJson(), 'total_marks': next}) else e];
        currentExam.value = Exam.fromJson({...exam.toJson(), 'total_marks': next});
        toast.success('Total marks updated to $next');
      } catch (e) {
        toast.error(errorMessage(e, 'Could not update total marks'));
      }
    }

    Future<void> deleteExam() async {
      final exam = currentExam.value;
      if (selectedExam.value.isEmpty || exam == null) return;
      final isLinkedTest = (_getLinkedTestPaperId(exam.description) ?? _getLinkedTestPaperId(exam.name)) != null;
      var message = 'Are you sure you want to delete this result? All student marks for this test will be permanently removed.';
      if (isLinkedTest) message += '\n\nNote: This result is linked to a test paper. If you keep the test paper, this result entry will be automatically recreated next time you view this batch.';
      if (!await confirm(context, message, destructive: true, confirmLabel: 'Delete')) return;
      deleting.value = true;
      try {
        final deleteTestPaper = isLinkedTest && context.mounted ? await confirm(context, 'Delete the source test paper as well to prevent auto-recreation?', destructive: true, confirmLabel: 'Delete paper too', cancelLabel: 'Keep paper') : false;
        await api<Object?>('/api/tutor/marks?examId=${selectedExam.value}&deleteTestPaper=$deleteTestPaper', method: 'DELETE');
        toast.success('Result deleted successfully');
        selectedExam.value = '';
        students.value = const [];
        await fetchExams();
      } catch (e, st) {
        captureException(e, stack: st);
        toast.error(errorMessage(e, 'Failed to delete'));
      } finally {
        deleting.value = false;
      }
    }

    useEffect(() {
      return onQueueEvent((event, entry, result) {
        if (entry.meta.kind != 'marks-save' || entry.meta.clientId != selectedExam.value) return;
        if (event == QueueEvent.flushed) {
          pendingSync.value = false;
          syncFailure.value = false;
          lastSavedAt.value = DateTime.now().toUtc().toIso8601String();
          // Without this `initialMarkIds` still describes the pre-queue server state, so the next save
          // omits a cleared score from `deletedStudentIds` and the old mark survives.
          fetchStudentsAndMarks();
        } else {
          pendingSync.value = false;
          syncFailure.value = true;
          toast.error('Marks sync failed. Please review and save again.');
        }
      });
    }, [selectedExam.value, fetchStudentsAndMarks]);

    Future<void> onRefresh() async {
      refreshing.value = true;
      await fetchBatches();
      if (batchesRef.value.isNotEmpty) await fetchExams();
      if (selectedExamRef.value.isNotEmpty) await fetchStudentsAndMarks();
      refreshing.value = false;
    }

    final examOptions = [
      for (final e in exams.value) SelectOption(value: e.id, label: '${e.name} (${formatDisplayDate(e.examDate)})${e.batchId.isNotEmpty ? ' - ${batchMap[e.batchId]?.name ?? 'Batch'}' : ''}'),
    ];

    Widget meta(IconData icon, String text) => Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [Icon(icon, size: 13, color: c.mutedForeground), AppText(text, variant: TextVariant.small, tone: TextTone.muted)],
        );

    final exam = currentExam.value;

    return AppScreen(
      refreshing: refreshing.value,
      onRefresh: onRefresh,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Container(
            padding: const EdgeInsets.all(Spacing.xl),
            decoration: BoxDecoration(
              color: isDark ? c.card : Palette.violet[50],
              border: Border.all(color: isDark ? c.cardBorder : Palette.violet[100]!),
              borderRadius: BorderRadius.circular(Radii.xxl),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Spacing.sm,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: isDark ? c.surface : Palette.white, border: Border.all(color: c.border), borderRadius: BorderRadius.circular(Radii.full)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [Icon(LucideIcons.clipboardCheck, size: 12, color: c.mutedForeground), const AppText('Results Desk', variant: TextVariant.small, tone: TextTone.muted)],
                  ),
                ),
                const AppText('Previous Tests & Results', variant: TextVariant.title),
                const AppText('Open any completed test, enter marks and remarks, and optionally upload marksheet photos per student.', variant: TextVariant.caption, tone: TextTone.muted),
              ],
            ),
          ),
          if (loading.value && batches.value.isEmpty)
            const LoadingState()
          else if (batches.value.isEmpty)
            EmptyState(title: 'No batches assigned yet', icon: Icon(LucideIcons.award, size: 26, color: c.mutedForeground))
          else ...[
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  AppSelect<String>(
                    label: 'Filter Batch',
                    value: selectedBatch.value,
                    options: [const SelectOption(value: 'all', label: 'All Assigned Batches'), for (final b in batches.value) SelectOption(value: b.id, label: '${b.name} - ${b.subject}')],
                    onChanged: (v) => selectedBatch.value = v,
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    spacing: Spacing.sm,
                    children: [
                      Expanded(
                        child: AppSelect<String>(label: 'Select Previous Test', placeholder: 'Select an exam', value: selectedExam.value, options: examOptions, onChanged: (v) => selectedExam.value = v, searchable: true),
                      ),
                      if (selectedExam.value.isNotEmpty)
                        AppIconButton(label: 'Delete this result', onPressed: deleting.value ? null : deleteExam, icon: Icon(LucideIcons.trash2, size: 20, color: c.destructive)),
                    ],
                  ),
                  if (exams.value.isEmpty) const AppText('No completed tests found for the selected filter.', variant: TextVariant.caption, tone: TextTone.muted),
                ],
              ),
            ),
            if (exam != null)
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppText(exam.name, variant: TextVariant.heading),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Wrap(
                        spacing: Spacing.sm,
                        runSpacing: Spacing.sm,
                        children: [
                          meta(LucideIcons.calendar, formatDisplayDate(exam.examDate)),
                          Tap(
                            onTap: () => editTotalMarks(exam),
                            scale: 1,
                            semanticsLabel: 'Edit total marks',
                            child: meta(LucideIcons.award, 'Total Marks: ${exam.totalMarks} (edit)'),
                          ),
                          meta(LucideIcons.users, '${students.value.length} students'),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: Spacing.md),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 4,
                        children: [
                          Row(
                            spacing: Spacing.sm,
                            children: [
                              Expanded(
                                child: AppButton(
                                  title: saving.value ? 'Saving...' : syncFailure.value ? 'Retry Save' : pendingSync.value ? 'Queued' : 'Save Marks',
                                  onPressed: saveMarks,
                                  loading: saving.value,
                                  disabled: saving.value || students.value.isEmpty,
                                  icon: const Icon(LucideIcons.save, size: 16, color: Palette.white),
                                ),
                              ),
                              AppButton(title: 'Import CSV', variant: ButtonVariant.outline, onPressed: importCsv, disabled: saving.value || students.value.isEmpty, icon: Icon(LucideIcons.fileSpreadsheet, size: 16, color: c.foreground)),
                            ],
                          ),
                          AppButton(
                            title: buildingReports.value ? 'Preparing...' : 'Report Cards (PDF)',
                            variant: ButtonVariant.outline,
                            onPressed: buildReportCards,
                            loading: buildingReports.value,
                            disabled: buildingReports.value || students.value.isEmpty,
                            icon: Icon(LucideIcons.fileDown, size: 16, color: c.foreground),
                          ),
                          if (pendingSync.value)
                            AppText('Queued for sync', variant: TextVariant.small, color: Palette.amber[600], textAlign: TextAlign.center)
                          else if (syncFailure.value)
                            const AppText('Sync failed. Review and save again.', variant: TextVariant.small, tone: TextTone.destructive, textAlign: TextAlign.center)
                          else if (lastSavedAt.value != null)
                            AppText('Saved ${formatDisplayDateIST(lastSavedAt.value, 'hh:mm a')}', variant: TextVariant.small, tone: TextTone.muted, textAlign: TextAlign.center),
                        ],
                      ),
                    ),
                    if (loading.value)
                      const LoadingState()
                    else if (students.value.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: Spacing.xl),
                        child: AppText('No students enrolled in this batch', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.only(top: Spacing.md),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: Spacing.md,
                          children: [
                            for (final (i, s) in studentRows.visible.indexed)
                              // Every card's upload buttons disable while any upload runs, so the upload id is a dep.
                              rowCache(s.studentId, [s, exam.totalMarks, uploadingStudentId.value, i + 1 < studentRows.visible.length ? studentRows.visible[i + 1].studentId : null], () => MarksStudentCard(
                                    key: ValueKey(s.studentId),
                                    student: s,
                                    totalMarks: exam.totalMarks,
                                    uploading: uploadingStudentId.value,
                                    scoreFocus: focusFor(s.studentId),
                                    nextScoreFocus: i + 1 < studentRows.visible.length ? focusFor(studentRows.visible[i + 1].studentId) : null,
                                    onDraft: (d) => drafts.value[s.studentId] = d,
                                    onCommit: (d) => commitDraft(s.studentId, d),
                                    onRemovePhoto: (url) => removePhoto(s.studentId, url),
                                    onUpload: (source) => uploadMarksheet(s, source),
                                  )),
                            ShowMore(remaining: studentRows.remaining, pageSize: studentRows.pageSize, onTap: studentRows.showMore),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// One student's marks card. Owns its two text controllers so typing never rebuilds the roster: text is
/// stashed via [onDraft] per keystroke and applied via [onCommit] when a field loses focus.
class MarksStudentCard extends HookConsumerWidget {
  final StudentMark student;
  final int totalMarks;
  final String? uploading;
  final ValueChanged<({String score, String remarks})> onDraft;
  final ValueChanged<({String score, String remarks})> onCommit;
  final ValueChanged<String> onRemovePhoto;
  final ValueChanged<ImageSourceKind> onUpload;
  /// Focus of this card's marks field (owned by the roster) and of the next card's, for keyboard "next".
  final FocusNode? scoreFocus;
  final FocusNode? nextScoreFocus;
  const MarksStudentCard({
    super.key,
    required this.student,
    required this.totalMarks,
    required this.uploading,
    required this.onDraft,
    required this.onCommit,
    required this.onRemovePhoto,
    required this.onUpload,
    this.scoreFocus,
    this.nextScoreFocus,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final s = student;
    final total = totalMarks == 0 ? 100 : totalMarks;
    final percentage = s.score != null ? ((s.score! / total) * 100).round() : null;
    final scoreText = s.score == null ? '' : _n(s.score!);
    final scoreCtl = useTextEditingController(text: scoreText);
    final remarksCtl = useTextEditingController(text: s.remarks);
    // External change (fetch, CSV import, blur normalisation) → resync the fields.
    useEffect(() {
      if (scoreCtl.text != scoreText) scoreCtl.text = scoreText;
      return null;
    }, [scoreText]);
    useEffect(() {
      if (remarksCtl.text != s.remarks) remarksCtl.text = s.remarks;
      return null;
    }, [s.remarks]);

    void draft() => onDraft((score: scoreCtl.text, remarks: remarksCtl.text));
    void commit() {
      // Normalise to the raw mark ("46/60" on a 60-mark exam → "46") so the field shows what is stored.
      final typed = scoreCtl.text.trim();
      final parsed = parseTypedMarks(typed, total);
      if (parsed == null && typed.isNotEmpty) ref.read(toastProvider).error('Enter marks between 0 and $total (e.g. 46 or 46/$total)');
      scoreCtl.text = parsed == null ? '' : _n(parsed);
      onCommit((score: scoreCtl.text, remarks: remarksCtl.text));
    }

    return RepaintBoundary(
      child: Container(
        padding: const EdgeInsets.all(Spacing.md),
        decoration: BoxDecoration(color: c.surface, border: Border.all(color: c.border), borderRadius: BorderRadius.circular(Radii.lg)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppText(s.fullName ?? 'No name', variant: TextVariant.subheading, maxLines: 1),
            AppText(s.email, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
            Padding(
              padding: const EdgeInsets.only(top: Spacing.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                spacing: Spacing.sm,
                children: [
                  Expanded(
                    child: Focus(
                      onFocusChange: (has) {
                        if (!has) commit();
                      },
                      child: AppInput(
                        label: 'Marks (/$totalMarks)',
                        placeholder: '-',
                        keyboardType: const TextInputType.numberWithOptions(signed: true, decimal: true),
                        controller: scoreCtl,
                        focusNode: scoreFocus,
                        // Default "next" moves to this card's remarks field.
                        textInputAction: TextInputAction.next,
                        onChanged: (_) => draft(),
                      ),
                    ),
                  ),
                  if (percentage != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: AppText('$percentage%', variant: TextVariant.heading, color: percentage >= 40 ? Palette.green[600] : Palette.red[600]),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: Spacing.sm),
              child: Focus(
                onFocusChange: (has) {
                  if (!has) commit();
                },
                child: AppInput(
                  label: 'Remarks',
                  placeholder: 'Optional remarks',
                  controller: remarksCtl,
                  onChanged: (_) => draft(),
                  textInputAction: nextScoreFocus != null ? TextInputAction.next : TextInputAction.done,
                  // Skip this card's photo buttons: straight to the next student's marks (blur commits this card).
                  onSubmitted: () => nextScoreFocus != null ? nextScoreFocus!.requestFocus() : FocusScope.of(context).unfocus(),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: Spacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 6,
                children: [
                  const AppText('Marksheet (Optional)', variant: TextVariant.label),
                  if (s.marksheetPhotos.isEmpty)
                    const AppText('No marksheet uploaded', variant: TextVariant.small, tone: TextTone.muted, style: TextStyle(fontStyle: FontStyle.italic))
                  else
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (var i = 0; i < s.marksheetPhotos.length; i++)
                          Container(
                            key: ValueKey(s.marksheetPhotos[i].url),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.full)),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 8,
                              children: [
                                Semantics(
                                  link: true,
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => openExternal(s.marksheetPhotos[i].url, context: context),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      spacing: 4,
                                      children: [Icon(LucideIcons.fileImage, size: 14, color: c.primary), AppText('Photo ${i + 1}', variant: TextVariant.small, tone: TextTone.primary)],
                                    ),
                                  ),
                                ),
                                Semantics(
                                  button: true,
                                  label: 'Remove Photo',
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => onRemovePhoto(s.marksheetPhotos[i].url),
                                    child: Padding(padding: const EdgeInsets.all(4), child: Icon(LucideIcons.x, size: 14, color: c.destructive)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  // Both buttons side by side only when the card is wide enough for "Add Another Photo" + "Camera".
                  LayoutBuilder(
                    builder: (context, box) {
                      final upload = AppButton(
                        title: uploading == s.studentId ? 'Uploading...' : s.marksheetPhotos.isNotEmpty ? 'Add Another Photo' : 'Upload Photo',
                        size: ButtonSize.sm,
                        variant: ButtonVariant.outline,
                        onPressed: () => onUpload(ImageSourceKind.library),
                        loading: uploading == s.studentId,
                        disabled: uploading != null,
                        icon: Icon(LucideIcons.upload, size: 14, color: c.foreground),
                      );
                      final camera = AppButton(title: 'Camera', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => onUpload(ImageSourceKind.camera), disabled: uploading != null);
                      if (box.maxWidth < 300) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.sm, children: [upload, camera]);
                      return Row(spacing: Spacing.sm, children: [Expanded(child: upload), camera]);
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Total-marks prompt (the kit has `confirm()` but no text prompt).
class _TotalMarksSheet extends HookWidget {
  final int initial;
  const _TotalMarksSheet({required this.initial});

  @override
  Widget build(BuildContext context) {
    final ctl = useTextEditingController(text: '$initial');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppInput(label: 'Total marks', controller: ctl, keyboardType: TextInputType.number, placeholder: 'e.g. 20'),
        AppButton(title: 'Save', onPressed: () => Navigator.of(context).pop(int.tryParse(ctl.text.trim())), fullWidth: true),
      ],
    );
  }
}

/// "Review imported marks" sheet; pops with the rows to apply.
class _CsvReviewSheet extends HookConsumerWidget {
  final List<CsvMarkRow> initial;
  const _CsvReviewSheet({required this.initial});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final rows = useState(initial);
    final applyCount = rows.value.where((r) => r.studentId != null && r.include && r.score != null).length;
    // An imported CSV can carry a whole centre; page the review rows.
    final visible = useWindowed(rows.value, resetKeys: const []);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < visible.visible.length; i++)
                  Builder(
                    key: ValueKey('${rows.value[i].raw}-$i'),
                    builder: (_) {
                      final r = rows.value[i];
                      final ok = r.studentId != null && r.score != null;
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: ok
                            ? () => rows.value = [
                                  for (var j = 0; j < rows.value.length; j++)
                                    j == i ? CsvMarkRow(raw: r.raw, studentId: r.studentId, studentName: r.studentName, score: r.score, include: !r.include) : rows.value[j],
                                ]
                            : null,
                        child: Opacity(
                          opacity: ok && r.include ? 1 : 0.5,
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
                            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border))),
                            child: Row(
                              spacing: Spacing.sm,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      AppText(r.studentName ?? r.raw, variant: TextVariant.label, maxLines: 1),
                                      AppText(
                                        r.studentId == null
                                            ? 'No matching student'
                                            : r.score == null
                                                ? 'Invalid marks'
                                                : r.include
                                                    ? 'Will apply'
                                                    : 'Excluded',
                                        variant: TextVariant.small,
                                        tone: ok ? TextTone.muted : TextTone.destructive,
                                      ),
                                    ],
                                  ),
                                ),
                                AppText(r.score == null ? '—' : _n(r.score!), variant: TextVariant.heading, color: ok ? Palette.green[600] : c.mutedForeground),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ShowMore(remaining: visible.remaining, pageSize: visible.pageSize, onTap: visible.showMore),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: Spacing.md),
          child: Row(
            spacing: Spacing.sm,
            children: [
              Expanded(child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop())),
              Expanded(child: AppButton(title: 'Apply $applyCount', onPressed: () => Navigator.of(context).pop(rows.value))),
            ],
          ),
        ),
      ],
    );
  }
}

/// "Report Cards" sheet: share one PDF per student or all in one.
class _ReportCardsSheet extends HookConsumerWidget {
  final _ReportCards cards;
  const _ReportCardsSheet({required this.cards});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final sharingId = useState<String?>(null);
    final cardRows = useWindowed(cards.students, resetKeys: const []);

    Future<void> shareCards(List<ReportCardStudent> list, String label, String key) async {
      sharingId.value = key;
      try {
        await shareReportCards(cards.meta, list, label);
      } catch (e) {
        toast.error(errorMessage(e, 'Could not create PDF'));
      } finally {
        sharingId.value = null;
      }
    }

    return PopScope(
      canPop: sharingId.value == null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final rc in cardRows.visible)
                    Container(
                      key: ValueKey(rc.id),
                      padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
                      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border))),
                      child: Row(
                        spacing: Spacing.sm,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                AppText(rc.card.name, variant: TextVariant.label, maxLines: 1),
                                AppText(
                                  '${rc.card.rows[0].score == null ? '—' : _n(rc.card.rows[0].score!)}/${_n(rc.card.rows[0].total)}${rc.card.rank != null ? ' · Rank ${rc.card.rank}' : ''} · Attendance ${rc.card.attendance.total > 0 ? '${((rc.card.attendance.present / rc.card.attendance.total) * 100).round()}%' : '—'}',
                                  variant: TextVariant.small,
                                  tone: TextTone.muted,
                                ),
                              ],
                            ),
                          ),
                          AppButton(
                            title: 'Share',
                            size: ButtonSize.sm,
                            variant: ButtonVariant.outline,
                            onPressed: () => shareCards([rc.card], '${rc.card.name} ${cards.meta.examName} report card', rc.id),
                            loading: sharingId.value == rc.id,
                            disabled: sharingId.value != null,
                          ),
                        ],
                      ),
                    ),
                  ShowMore(remaining: cardRows.remaining, pageSize: cardRows.pageSize, onTap: cardRows.showMore),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.md),
            child: AppButton(
              title: sharingId.value == 'all' ? 'Preparing PDF...' : 'Share all ${cards.students.length} (one PDF)',
              onPressed: () => shareCards([for (final rc in cards.students) rc.card], '${cards.meta.batchName} ${cards.meta.examName} report cards', 'all'),
              loading: sharingId.value == 'all',
              disabled: sharingId.value != null,
              icon: const Icon(LucideIcons.fileDown, size: 16, color: Palette.white),
              fullWidth: true,
            ),
          ),
        ],
      ),
    );
  }
}

String _n(num v) => v == v.truncate() ? v.toInt().toString() : v.toString();
