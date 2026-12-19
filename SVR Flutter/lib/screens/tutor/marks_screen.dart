import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import '../../lib/device_tier.dart' show motionScale;
import '../../lib/files.dart';
import '../../lib/haptics.dart';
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
import 'marks_tools.dart';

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
    marksheetPhotos: [
      for (final p in (j['marksheet_photos'] as List? ?? const []))
        if (p is Map) MarksheetPhoto.fromJson(Map<String, dynamic>.from(p)),
    ],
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

List<T> _list<T>(Object? v, T Function(Map<String, dynamic>) f) => [
  for (final x in (v as List? ?? const []))
    if (x is Map) f(Map<String, dynamic>.from(x)),
];

/// Top-level so the closure sent to the isolate captures only its own arguments (a build-scope closure would drag
/// the widget context along and fail to serialise).
Future<List<CsvMarkRow>> _parseCsvOffThread(String text, List<StudentLite> students, num totalMarks) => runHeavy(() => parseMarksCsv(text, students, totalMarks), size: text.length);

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
    earned = int.tryParse(t.substring(0, slash).trim());
  } else {
    // marks.score is INTEGER: "46.5" or "4x" is rejected with an inline error, never silently truncated.
    earned = int.tryParse(t);
  }
  if (earned == null || earned < 0 || earned > total) return null;
  return earned;
}

/// Inline error for a typed marks cell, or null when it is empty or valid (same rule as [parseTypedMarks]).
String? marksInputError(String input, int totalMarks) {
  final t = input.trim();
  if (t.isEmpty || parseTypedMarks(t, totalMarks) != null) return null;
  final total = totalMarks <= 0 ? 100 : totalMarks;
  final n = num.tryParse(t.split('/').first.trim());
  if (n != null && n < 0) return "Marks can't be negative";
  if (n != null && n > total) return 'Max marks is $total';
  if (n != null && n != n.truncate()) return 'Whole marks only';
  return 'Enter marks like 46 or 46/$total';
}

final _absentCell = RegExp(r'^(a|ab|absent)$', caseSensitive: false);

/// One pasted spreadsheet cell, in roster order: a valid [score], an [absent] marker (blank / A / AB), or neither (invalid).
typedef PastedMark = ({String raw, num? score, bool absent});

/// Splits a copied spreadsheet column (newline / tab / comma separated) into cells. Blank cells are kept so the
/// following values stay aligned with the roster; trailing blanks (a copied column ends with a newline) are dropped.
List<PastedMark> parsePastedMarksColumn(String text, int totalMarks) {
  final cells = text.split(RegExp(r'\r\n|[\r\n\t,]')).map((c) => c.replaceAll('"', '').trim()).toList();
  while (cells.isNotEmpty && cells.last.isEmpty) {
    cells.removeLast();
  }
  return [for (final c in cells) (raw: c, score: parseTypedMarks(c, totalMarks), absent: c.isEmpty || _absentCell.hasMatch(c))];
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
    // Exam whose roster `students` holds (empty while a switch loads), and the roster as last loaded / saved:
    // Save only writes a roster that belongs to the selected exam, and "unsaved" = edits since that load.
    final loadedExamId = useState('');
    final loadedStudents = useRef<List<StudentMark>>(const []);
    final gridMode = useState(false);
    // Students whose typed marks are out of range / unparseable; Save stays disabled while any remain.
    final invalidIds = useState<Set<String>>(const {});
    // Bumped when drafts are discarded wholesale (fetch, CSV / paste fill) so every card resyncs its fields.
    final draftEpoch = useState(0);
    // One marks-field FocusNode per student so "next" on the keyboard jumps down the roster.
    // ponytail: nodes live for the screen's lifetime (one per student seen); prune if rosters get huge.
    final focusNodes = useRef(<String, FocusNode>{});
    useEffect(
      () => () {
        for (final n in focusNodes.value.values) {
          n.dispose();
        }
      },
      const [],
    );
    void resetDrafts() {
      drafts.value.clear();
      if (invalidIds.value.isNotEmpty) invalidIds.value = const {};
      draftEpoch.value++;
    }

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
          final data = await supabase.from('batches').select('*').inFilter('id', batchTutors.map((bt) => bt['batch_id'] as String).toList()).eq('is_active', true);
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

      List<Map<String, dynamic>>? testPaperData;
      try {
        Future<List<Map<String, dynamic>>> runTp(String cols) {
          var tpQuery = supabase
              .from('test_papers')
              .select(cols)
              .inFilter('batch_id', batchIds)
              .isFilter('student_id', null)
              .lte('test_date', today);
          if (selectedBatch.value != 'all') tpQuery = tpQuery.eq('batch_id', selectedBatch.value);
          return tpQuery.order('test_date', ascending: false);
        }
        try {
          testPaperData = await runTp('id, title, description, batch_id, student_id, test_date, test_type, total_marks');
        } catch (_) {
          // Older schemas without test_papers.total_marks fall back to the legacy column list.
          testPaperData = await runTp('id, title, description, batch_id, student_id, test_date, test_type');
        }
      } catch (_) {
        testPaperData = null;
      }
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
                  // Use the paper's max marks when available; fall back to 100 on legacy rows/schemas.
                  'total_marks': (() {
                    final m = (p['total_marks'] as num?)?.toInt();
                    return (m != null && m > 0) ? m : 100;
                  })(),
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
      resetDrafts();
      students.value = const [];
      await _writeCache(cacheKey, {'exams': examsJson, 'selectedExam': nextExamId});
      await _writeCache(baseCacheKey, {'batches': batchesJson, 'selectedBatch': selectedBatch.value, 'exams': examsJson, 'selectedExam': nextExamId});
    }, [batchKey, selectedBatch.value, userId, queryExams]);

    final fetchStudentsAndMarks = useCallback(() async {
      loading.value = true;
      final examId = selectedExam.value;
      // Switching exams fast: a slower load for exam A must never paint A's roster under exam B (Save would then
      // write A's marks into B). Every await re-checks that this exam is still the selected one.
      bool stale() => !mounted() || selectedExam.value != examId;
      if (loadedExamId.value != examId) {
        // Never leave the previous exam's roster (and its Save) on screen while this one loads.
        loadedExamId.value = '';
        students.value = const [];
        loadedStudents.value = const [];
        resetDrafts();
      }
      final exam = exams.value.where((e) => e.id == examId).firstOrNull;
      currentExam.value = exam;
      final cacheKey = 'tutor-marks:students:$userId:$examId';
      final cached = await _readCache(cacheKey);
      if (stale()) return;
      final cachedStudents = cached == null ? const <StudentMark>[] : _list(cached['students'], StudentMark.fromJson);
      if (cachedStudents.isNotEmpty) {
        students.value = cachedStudents;
        loadedStudents.value = cachedStudents;
        loadedExamId.value = examId;
        initialMarkIds.value = {for (final id in (cached!['initialMarkIds'] as List? ?? const [])) id.toString()};
        if (cached['exam'] is Map) currentExam.value = Exam.fromJson(Map<String, dynamic>.from(cached['exam'] as Map));
        loading.value = false;
        if (!await isOnlineNow() || stale()) return;
      }
      if (exam == null || exam.batchId.isEmpty) {
        students.value = const [];
        loading.value = false;
        return;
      }
      try {
        final enrollments = await supabase.from('enrollments').select('student_id').eq('batch_id', exam.batchId).eq('is_active', true);
        if (stale()) return;
        if (enrollments.isEmpty) {
          students.value = const [];
          loadedExamId.value = examId;
          loading.value = false;
          return;
        }
        final profiles = await supabase.from('profiles').select('*').inFilter('id', enrollments.map((e) => e['student_id'] as String).toList());
        final existingMarks = await supabase.from('marks').select('student_id, score, remarks, marksheet_url, marksheet_file_name, marksheet_photos').eq('exam_id', examId);
        if (stale()) return;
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
                marksheetPhotos: photos is List
                    ? [
                        for (final x in photos)
                          if (x is Map) MarksheetPhoto.fromJson(Map<String, dynamic>.from(x)),
                      ]
                    : const [],
              );
            }(),
        ];
        // Stable alphabetical order (as attendance): "Paste column" fills rows by position.
        list.sort((a, b) => (a.fullName ?? a.email).toLowerCase().compareTo((b.fullName ?? b.email).toLowerCase()));
        final ids = existingMarks.map((m) => m['student_id'] as String).toList();
        students.value = list;
        loadedStudents.value = list;
        loadedExamId.value = examId;
        initialMarkIds.value = ids.toSet();
        // The cache paint above may have shown an older exam (e.g. before a Total-marks edit); the list is the truth.
        currentExam.value = exam;
        resetDrafts();
        await _writeCache(cacheKey, {
          'students': [for (final s in list) s.toJson()],
          'exam': exam.toJson(),
          'initialMarkIds': ids,
        });
      } catch (e) {
        if (stale()) return;
        toast.error(errorMessage(e));
        // Keep a cache-painted roster (offline-ish failure); only clear when nothing for this exam is shown.
        if (loadedExamId.value != examId) students.value = const [];
      }
      if (!stale()) loading.value = false;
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

    bool hasUnsaved() {
      final now = students.value, was = loadedStudents.value;
      if (identical(now, was) && drafts.value.isEmpty) return false;
      final byId = {for (final s in was) s.studentId: s};
      bool changed(StudentMark s) {
        final o = byId[s.studentId];
        return o == null || o.score != s.score || o.remarks != s.remarks || o.marksheetPhotos.length != s.marksheetPhotos.length;
      }

      // A blur that re-commits the same text is not an edit; a typed-but-unblurred field is.
      final draftChanged = drafts.value.entries.any((e) {
        final o = byId[e.key];
        return o == null || e.value.score.trim() != (o.score == null ? '' : _n(o.score!)) || e.value.remarks != o.remarks;
      });
      return draftChanged || now.any(changed);
    }

    /// Refresh / exam or batch switch would drop typed marks: ask first. True when it is OK to continue.
    Future<bool> confirmDiscard() async {
      if (!hasUnsaved() || !context.mounted) return true;
      return confirm(context, 'You have marks that are not saved yet. Discard them?', title: 'Unsaved marks', confirmLabel: 'Discard', cancelLabel: 'Keep editing', destructive: true);
    }

    Future<void> changeExam(String id) async {
      if (id == selectedExam.value || !await confirmDiscard()) return;
      selectedExam.value = id;
    }

    Future<void> changeBatch(String id) async {
      if (id == selectedBatch.value || !await confirmDiscard()) return;
      selectedBatch.value = id;
    }

    void updateStudent(String studentId, StudentMark Function(StudentMark) fn) => students.value = [for (final s in students.value) s.studentId == studentId ? fn(s) : s];

    void commitDraft(String studentId, _Draft d) {
      final parsed = parseTypedMarks(d.score, currentExam.value?.totalMarks ?? 100);
      updateStudent(studentId, (x) => x.copyWith(score: parsed, clearScore: parsed == null, remarks: d.remarks));
      drafts.value.remove(studentId);
    }

    /// Per keystroke: stash the text (no rebuild) and rebuild the screen only when this row's validity flips.
    void onDraft(String studentId, _Draft d) {
      drafts.value[studentId] = d;
      final bad = marksInputError(d.score, currentExam.value?.totalMarks ?? 100) != null;
      if (bad == invalidIds.value.contains(studentId)) return;
      invalidIds.value = bad ? {...invalidIds.value, studentId} : ({...invalidIds.value}..remove(studentId));
    }

    /// Fields still focused (or never blurred) when Save / Report Cards is tapped: apply their text first.
    /// Invalid text stays a draft (shown with its inline error) instead of silently clearing the score.
    void flushDrafts() {
      for (final e in drafts.value.entries.toList()) {
        if (!invalidIds.value.contains(e.key)) commitDraft(e.key, e.value);
      }
    }

    void focusStudent(String id) {
      final node = focusNodes.value[id];
      final ctx = node?.context;
      if (node == null || ctx == null) return;
      node.requestFocus();
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.3,
        duration: Duration(milliseconds: (220 * motionScale).round()),
        curve: Curves.easeOut,
      );
    }

    /// Keyboard "next" on a marks field: jump to the next student's marks (paging in more rows if needed).
    /// Read through [focusNextRef] so identity-cached rows always call the current build's roster.
    void focusNext(String id) {
      final list = students.value;
      final i = list.indexWhere((s) => s.studentId == id);
      if (i < 0 || i + 1 >= list.length) {
        FocusManager.instance.primaryFocus?.unfocus();
        return;
      }
      final nextId = list[i + 1].studentId;
      if (i + 1 < studentRows.visible.length) return focusStudent(nextId);
      studentRows.showMore();
      WidgetsBinding.instance.addPostFrameCallback((_) => focusStudent(nextId));
    }

    final focusNextRef = useRef(focusNext);
    focusNextRef.value = focusNext;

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
        updateStudent(
          student.studentId,
          (e) => e.copyWith(
            marksheetPhotos: [
              ...e.marksheetPhotos,
              MarksheetPhoto(url: r.url, name: r.fileName.isNotEmpty ? r.fileName : file.name),
            ],
          ),
        );
        toast.success('Marksheet photo added');
      } catch (e) {
        toast.error(errorMessage(e, 'Failed to upload photo'));
      } finally {
        uploadingStudentId.value = null;
      }
    }

    void applyCsv(List<CsvMarkRow> csvRows) {
      final rows = csvRows.where((r) => r.studentId != null && r.include && r.score != null).toList();
      students.value = [
        for (final s in students.value)
          () {
            final r = rows.where((x) => x.studentId == s.studentId).firstOrNull;
            return r != null ? s.copyWith(score: r.score) : s;
          }(),
      ];
      resetDrafts();
      haptics.successPattern();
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

    /// "Paste column": a column of marks copied from a spreadsheet fills the roster top to bottom, after a preview.
    Future<void> pasteColumn() async {
      final exam = currentExam.value;
      final roster = students.value;
      if (exam == null || roster.isEmpty) return;
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
      final cells = parsePastedMarksColumn(text, exam.totalMarks == 0 ? 100 : exam.totalMarks);
      // ponytail: marks have no "absent" state (the API takes a score or nothing), so blank / A / AB cells
      // leave that student untouched; they still consume a row so later values stay aligned.
      final rows = [
        for (var i = 0; i < cells.length && i < roster.length; i++)
          if (!cells[i].absent)
            CsvMarkRow(raw: cells[i].raw, studentId: roster[i].studentId, studentName: roster[i].fullName ?? roster[i].email, score: cells[i].score, include: cells[i].score != null),
      ];
      final fill = rows.where((r) => r.include).length;
      if (fill == 0) {
        toast.error('No marks found on the clipboard', 'Copy a column of marks from your spreadsheet, then tap Paste column.');
        return;
      }
      haptics.lightClick();
      if (!context.mounted) return;
      final skipped = cells.take(roster.length).where((c) => c.absent).length;
      final extra = cells.length - roster.length;
      final applied = await showAppSheet<List<CsvMarkRow>>(
        context,
        title: 'Fill $fill student${fill == 1 ? '' : 's'}?',
        subtitle: [
          'Filled in roster order. Tap a row to exclude it.',
          if (skipped > 0) '$skipped blank/AB cell${skipped == 1 ? '' : 's'} skipped.',
          if (extra > 0) '$extra extra value${extra == 1 ? '' : 's'} ignored.',
        ].join(' '),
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
      final examId = selectedExam.value;
      if (loadedExamId.value != examId) {
        toast.info('Still loading this test', 'Try again in a moment.');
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
        final deletedStudentIds = [
          for (final s in students.value)
            if (initialMarkIds.value.contains(s.studentId) && s.score == null) s.studentId,
        ];
        if (marksToSave.isEmpty && deletedStudentIds.isEmpty) {
          toast.error('Please enter at least one mark or keep existing ones');
          return;
        }
        final saved = students.value;
        final savedExam = currentExam.value;
        final r = await sendOrQueue<Object?>('/api/tutor/marks', {
          'examId': examId,
          'marks': marksToSave,
          'deletedStudentIds': deletedStudentIds,
        }, QueueMeta(kind: 'marks-save', clientId: examId, label: 'Exam Marks: ${savedExam?.name ?? 'exam'} · ${marksToSave.length} student score${marksToSave.length == 1 ? '' : 's'}'));
        if (!mounted()) return;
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
        // Cache the saved roster first: the refetch paints the cache, which still held the pre-save marks.
        final savedIds = [
          for (final s in saved)
            if (s.score != null) s.studentId,
        ];
        await _writeCache('tutor-marks:students:$userId:$examId', {
          'students': [for (final s in saved) s.toJson()],
          if (savedExam != null) 'exam': savedExam.toJson(),
          'initialMarkIds': savedIds,
        });
        if (!mounted() || selectedExam.value != examId) return;
        initialMarkIds.value = savedIds.toSet();
        if (identical(students.value, saved)) loadedStudents.value = saved;
        await fetchStudentsAndMarks();
      } catch (e, st) {
        captureException(e, stack: st);
        toast.error(errorMessage(e, 'Failed to save marks'));
        syncFailure.value = true;
      } finally {
        if (mounted()) saving.value = false;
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
          () async {
            // 90 days of a class easily passes PostgREST's 1000-row cap: page it, or report-card attendance % is wrong.
            // The batch filter alone scopes it (an in.(ids) list would also overflow the URL on big rosters).
            final rows = <Map<String, dynamic>>[];
            for (var from = 0; ; from += 1000) {
              final page = await supabase
                  .from('attendance')
                  .select('student_id, status')
                  .eq('batch_id', exam.batchId)
                  .gte('date', getDaysAgoIST(90))
                  .order('date')
                  .order('student_id')
                  .range(from, from + 999);
              rows.addAll(page);
              if (page.length < 1000) return rows;
            }
          }(),
        ]);
        final batchExams = results[0];
        final attByStudent = <String, List<Map<String, dynamic>>>{};
        for (final a in results[1]) {
          (attByStudent[(a['student_id'] ?? '').toString()] ??= []).add(a);
        }
        final others = batchExams.where((e) => e['id'] != exam.id).take(6).toList();
        final otherMarks = others.isNotEmpty
            ? await supabase.from('marks').select('exam_id, student_id, score').inFilter('exam_id', others.map((e) => e['id'] as String).toList()).inFilter('student_id', ids)
            : const <Map<String, dynamic>>[];
        final markOf = {for (final m in otherMarks) '${m['exam_id']}:${m['student_id']}': m['score'] as num?};
        final scored = [
          for (final s in students.value)
            if (s.score != null) s.score!,
        ];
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
                final rows = attByStudent[s.studentId] ?? const <Map<String, dynamic>>[];
                return _ReportCard(
                  s.studentId,
                  ReportCardStudent(
                    name: s.fullName ?? s.email,
                    email: s.email,
                    rank: s.score == null ? null : 1 + scored.where((x) => x > s.score!).length,
                    classSize: students.value.length,
                    attendance: (present: rows.where((a) => a['status'] != 'absent').length, total: rows.length),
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
      final next = await showAppSheet<int>(
        context,
        title: 'Total marks',
        subtitle: exam.name,
        builder: (_) => _TotalMarksSheet(initial: exam.totalMarks),
      );
      if (next == null || next <= 0 || next == exam.totalMarks) return;
      try {
        await supabase.from('exams').update({'total_marks': next}).eq('id', exam.id);
        exams.value = [
          for (final e in exams.value)
            if (e.id == exam.id) Exam.fromJson({...e.toJson(), 'total_marks': next}) else e,
        ];
        final updated = Exam.fromJson({...exam.toJson(), 'total_marks': next});
        currentExam.value = updated;
        toast.success('Total marks updated to $next');
        // Keep both caches in step, or the next cache paint (Save refetch, reopen) snaps back to the old total.
        final studentsKey = 'tutor-marks:students:$userId:${exam.id}';
        final sc = await _readCache(studentsKey);
        if (sc != null) await _writeCache(studentsKey, {...sc, 'exam': updated.toJson()});
        final examsKey = 'tutor-marks:exams:$userId:${selectedBatch.value}';
        final ec = await _readCache(examsKey);
        if (ec != null) {
          await _writeCache(examsKey, {
            ...ec,
            'exams': [for (final e in exams.value) e.toJson()],
          });
        }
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
        final deleteTestPaper = isLinkedTest && context.mounted
            ? await confirm(context, 'Delete the source test paper as well to prevent auto-recreation?', destructive: true, confirmLabel: 'Delete paper too', cancelLabel: 'Keep paper')
            : false;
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

    /// Inline "New test": create the exam here and jump straight into marks entry for it.
    Future<void> newTest() async {
      if (!await confirmDiscard() || !context.mounted) return;
      final created = await showAppSheet<Exam>(
        context,
        title: 'New test',
        subtitle: 'Then enter marks for the class',
        builder: (_) => NewTestSheet(batches: batches.value, userId: userId, initialBatch: selectedBatch.value != 'all' ? selectedBatch.value : currentExam.value?.batchId),
      );
      if (created == null || !mounted()) return;
      exams.value = [
        created,
        for (final e in exams.value)
          if (e.id != created.id) e,
      ]..sort((a, b) => b.examDate.compareTo(a.examDate));
      // Drafts were confirmed-discarded above; mark them clean so the switch does not ask again.
      resetDrafts();
      loadedStudents.value = students.value;
      if (selectedBatch.value != 'all' && selectedBatch.value != created.batchId) selectedBatch.value = created.batchId;
      selectedExam.value = created.id;
    }

    Future<void> onRefresh() async {
      if (!await confirmDiscard()) return;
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
      children: [
        Icon(icon, size: 13, color: c.mutedForeground),
        AppText(text, variant: TextVariant.small, tone: TextTone.muted),
      ],
    );

    final exam = currentExam.value;
    final enteredCount = students.value.where((s) => s.score != null).length;
    final invalidCount = invalidIds.value.length;
    final stats = useMemoized(() => marksStats(students.value.map((s) => s.score), exam?.totalMarks ?? 100), [students.value, exam?.totalMarks]);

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
                  decoration: BoxDecoration(
                    color: isDark ? c.surface : Palette.white,
                    border: Border.all(color: c.border),
                    borderRadius: BorderRadius.circular(Radii.full),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      Icon(LucideIcons.clipboardCheck, size: 12, color: c.mutedForeground),
                      const AppText('Results Desk', variant: TextVariant.small, tone: TextTone.muted),
                    ],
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
            EmptyState(
              title: 'No batches assigned yet',
              icon: Icon(LucideIcons.award, size: 26, color: c.mutedForeground),
            )
          else ...[
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  AppSelect<String>(
                    label: 'Filter Batch',
                    value: selectedBatch.value,
                    options: [
                      const SelectOption(value: 'all', label: 'All Assigned Batches'),
                      for (final b in batches.value) SelectOption(value: b.id, label: '${b.name} - ${b.subject}'),
                    ],
                    onChanged: changeBatch,
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    spacing: Spacing.sm,
                    children: [
                      Expanded(
                        child: AppSelect<String>(
                          label: 'Select Previous Test',
                          placeholder: 'Select an exam',
                          value: selectedExam.value,
                          options: examOptions,
                          onChanged: changeExam,
                          searchable: true,
                        ),
                      ),
                      if (selectedExam.value.isNotEmpty)
                        AppIconButton(
                          label: 'Delete this result',
                          onPressed: deleting.value ? null : deleteExam,
                          icon: Icon(LucideIcons.trash2, size: 20, color: c.destructive),
                        ),
                    ],
                  ),
                  if (exams.value.isEmpty) const AppText('No completed tests found for the selected filter.', variant: TextVariant.caption, tone: TextTone.muted),
                  AppButton(
                    title: 'New test',
                    size: ButtonSize.sm,
                    variant: ButtonVariant.outline,
                    onPressed: newTest,
                    icon: Icon(LucideIcons.plus, size: 14, color: c.foreground),
                    fullWidth: true,
                  ),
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
                          Tap(onTap: () => editTotalMarks(exam), scale: 1, semanticsLabel: 'Edit total marks', child: meta(LucideIcons.award, 'Total Marks: ${exam.totalMarks} (edit)')),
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
                          AppButton(
                            title: saving.value
                                ? 'Saving...'
                                : syncFailure.value
                                ? 'Retry Save'
                                : pendingSync.value
                                ? 'Queued'
                                : 'Save Marks',
                            onPressed: saveMarks,
                            loading: saving.value,
                            disabled: saving.value || students.value.isEmpty || invalidCount > 0,
                            icon: const Icon(LucideIcons.save, size: 16, color: Palette.white),
                            fullWidth: true,
                          ),
                          if (students.value.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                spacing: Spacing.sm,
                                children: [
                                  Expanded(
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(Radii.full),
                                      child: LinearProgressIndicator(
                                        value: enteredCount / students.value.length,
                                        minHeight: 4,
                                        backgroundColor: c.muted,
                                        color: enteredCount == students.value.length ? Palette.green[500] : c.primary,
                                      ),
                                    ),
                                  ),
                                  AppText(
                                    '$enteredCount / ${students.value.length} entered',
                                    variant: TextVariant.small,
                                    tone: TextTone.muted,
                                    style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
                                  ),
                                ],
                              ),
                            ),
                          if (invalidCount > 0)
                            AppText('Fix $invalidCount invalid mark${invalidCount == 1 ? '' : 's'} to save', variant: TextVariant.small, tone: TextTone.destructive, textAlign: TextAlign.center),
                          Row(
                            spacing: Spacing.sm,
                            children: [
                              Expanded(
                                child: AppButton(
                                  title: 'Import CSV',
                                  variant: ButtonVariant.outline,
                                  onPressed: importCsv,
                                  disabled: saving.value || students.value.isEmpty,
                                  icon: Icon(LucideIcons.fileSpreadsheet, size: 16, color: c.foreground),
                                ),
                              ),
                              Expanded(
                                child: AppButton(
                                  title: 'Paste column',
                                  variant: ButtonVariant.outline,
                                  onPressed: pasteColumn,
                                  disabled: saving.value || students.value.isEmpty,
                                  icon: Icon(LucideIcons.clipboardPaste, size: 16, color: c.foreground),
                                ),
                              ),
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
                    else ...[
                      if (stats != null)
                        Padding(
                          padding: const EdgeInsets.only(top: Spacing.md),
                          child: MarksStatsCard(stats: stats, totalMarks: exam.totalMarks, rosterSize: students.value.length),
                        ),
                      Padding(
                        padding: const EdgeInsets.only(top: Spacing.md),
                        child: Segmented<bool>(
                          value: gridMode.value,
                          onChanged: (v) {
                            // Apply any focused field's text before its widget is swapped out.
                            FocusManager.instance.primaryFocus?.unfocus();
                            gridMode.value = v;
                          },
                          options: const [
                            SegmentOption(value: false, label: 'Cards'),
                            SegmentOption(value: true, label: 'Quick grid'),
                          ],
                        ),
                      ),
                      if (gridMode.value)
                        Padding(
                          padding: const EdgeInsets.only(top: Spacing.sm),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const AppText('Type marks and press Next to move down. Paste column fills from the top.', variant: TextVariant.small, tone: TextTone.muted),
                              for (final s in studentRows.visible)
                                rowCache(
                                  'g:${s.studentId}',
                                  [s, exam.totalMarks, draftEpoch.value],
                                  () => MarksGridRow(
                                    key: ValueKey('g:${s.studentId}'),
                                    student: s,
                                    totalMarks: exam.totalMarks,
                                    epoch: draftEpoch.value,
                                    focusNode: focusNodes.value.putIfAbsent(s.studentId, () => FocusNode(debugLabel: 'marks-${s.studentId}')),
                                    onNext: () => focusNextRef.value(s.studentId),
                                    onDraft: (d) => onDraft(s.studentId, d),
                                    onCommit: (d) => commitDraft(s.studentId, d),
                                  ),
                                ),
                              ShowMore(remaining: studentRows.remaining, pageSize: studentRows.pageSize, onTap: studentRows.showMore),
                            ],
                          ),
                        )
                      else
                        Padding(
                          padding: const EdgeInsets.only(top: Spacing.md),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: Spacing.md,
                            children: [
                              for (final s in studentRows.visible)
                                rowCache(
                                  s.studentId,
                                  [s, exam.totalMarks, uploadingStudentId.value == s.studentId, uploadingStudentId.value != null, draftEpoch.value],
                                  () => MarksStudentCard(
                                    key: ValueKey(s.studentId),
                                    student: s,
                                    totalMarks: exam.totalMarks,
                                    uploading: uploadingStudentId.value,
                                    epoch: draftEpoch.value,
                                    focusNode: focusNodes.value.putIfAbsent(s.studentId, () => FocusNode(debugLabel: 'marks-${s.studentId}')),
                                    onNext: () => focusNextRef.value(s.studentId),
                                    onDraft: (d) => onDraft(s.studentId, d),
                                    onCommit: (d) => commitDraft(s.studentId, d),
                                    onRemovePhoto: (url) => removePhoto(s.studentId, url),
                                    onUpload: (source) => uploadMarksheet(s, source),
                                  ),
                                ),
                              ShowMore(remaining: studentRows.remaining, pageSize: studentRows.pageSize, onTap: studentRows.showMore),
                            ],
                          ),
                        ),
                    ],
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// Quick-grid row: name | marks | remarks on one line. Same draft/commit contract as [MarksStudentCard];
/// keyboard Next on marks jumps to the next student's marks.
class MarksGridRow extends HookConsumerWidget {
  final StudentMark student;
  final int totalMarks;
  final ValueChanged<({String score, String remarks})> onDraft;
  final ValueChanged<({String score, String remarks})> onCommit;
  final FocusNode? focusNode;
  final VoidCallback? onNext;
  final int epoch;
  const MarksGridRow({super.key, required this.student, required this.totalMarks, required this.onDraft, required this.onCommit, this.focusNode, this.onNext, this.epoch = 0});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final s = student;
    final total = totalMarks == 0 ? 100 : totalMarks;
    final scoreText = s.score == null ? '' : _n(s.score!);
    final scoreCtl = useTextEditingController(text: scoreText);
    final remarksCtl = useTextEditingController(text: s.remarks);
    useEffect(() {
      if (scoreCtl.text != scoreText) scoreCtl.text = scoreText;
      return null;
    }, [scoreText, epoch]);
    useEffect(() {
      if (remarksCtl.text != s.remarks) remarksCtl.text = s.remarks;
      return null;
    }, [s.remarks, epoch]);
    final scoreError = useListenableSelector(scoreCtl, () => marksInputError(scoreCtl.text, total));

    void draft() => onDraft((score: scoreCtl.text, remarks: remarksCtl.text));
    void commit() {
      final typed = scoreCtl.text.trim();
      final parsed = parseTypedMarks(typed, total);
      if (parsed == null && typed.isNotEmpty) return;
      scoreCtl.text = parsed == null ? '' : _n(parsed);
      onCommit((score: scoreCtl.text, remarks: remarksCtl.text));
    }

    final pct = s.score != null ? (s.score! / total * 100).round() : null;
    return RepaintBoundary(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.border)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              spacing: Spacing.sm,
              children: [
                Expanded(
                  flex: 5,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppText(s.fullName ?? s.email, variant: TextVariant.label, maxLines: 2),
                      if (pct != null) AppText('$pct%', variant: TextVariant.small, color: pct >= 40 ? Palette.green[600] : Palette.red[600]),
                    ],
                  ),
                ),
                SizedBox(
                  width: 76,
                  child: Focus(
                    onFocusChange: (has) {
                      if (!has) commit();
                    },
                    child: AppInput(
                      placeholder: '/$total',
                      keyboardType: _marksKeyboard,
                      textInputAction: TextInputAction.next,
                      focusNode: focusNode,
                      onSubmitted: onNext,
                      controller: scoreCtl,
                      onChanged: (_) => draft(),
                    ),
                  ),
                ),
                Expanded(
                  flex: 4,
                  child: Focus(
                    onFocusChange: (has) {
                      if (!has) commit();
                    },
                    child: AppInput(placeholder: 'Remark', controller: remarksCtl, textInputAction: TextInputAction.done, onChanged: (_) => draft()),
                  ),
                ),
              ],
            ),
            if (scoreError != null) AppText(scoreError, variant: TextVariant.small, tone: TextTone.destructive, textAlign: TextAlign.end),
          ],
        ),
      ),
    );
  }
}

/// iOS `number` is a bare digit pad with no Next key and no '/'; signed+decimal gives the numbers-and-punctuation
/// keyboard there ('/' for "46/60", and a return key so Next moves down). Android shows its numeric pad with Next.
const _marksKeyboard = TextInputType.numberWithOptions(signed: true, decimal: true);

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

  /// Marks-field focus node owned by the screen, so keyboard "next" can reach the next card.
  final FocusNode? focusNode;

  /// Keyboard "next" on the marks field.
  final VoidCallback? onNext;

  /// Changes when the screen discards all drafts; forces the fields to resync with [student].
  final int epoch;
  const MarksStudentCard({
    super.key,
    required this.student,
    required this.totalMarks,
    required this.uploading,
    required this.onDraft,
    required this.onCommit,
    required this.onRemovePhoto,
    required this.onUpload,
    this.focusNode,
    this.onNext,
    this.epoch = 0,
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
    // External change (fetch, CSV import / paste, blur normalisation) → resync the fields.
    useEffect(() {
      if (scoreCtl.text != scoreText) scoreCtl.text = scoreText;
      return null;
    }, [scoreText, epoch]);
    useEffect(() {
      if (remarksCtl.text != s.remarks) remarksCtl.text = s.remarks;
      return null;
    }, [s.remarks, epoch]);
    // Rebuilds this card only when the inline error text changes, not per keystroke.
    final scoreError = useListenableSelector(scoreCtl, () => marksInputError(scoreCtl.text, total));

    void draft() => onDraft((score: scoreCtl.text, remarks: remarksCtl.text));
    void commit() {
      // Normalise to the raw mark ("46/60" on a 60-mark exam → "46") so the field shows what is stored.
      final typed = scoreCtl.text.trim();
      final parsed = parseTypedMarks(typed, total);
      // Invalid: keep the text and its inline error; Save stays disabled until the tutor fixes it.
      if (parsed == null && typed.isNotEmpty) return;
      scoreCtl.text = parsed == null ? '' : _n(parsed);
      onCommit((score: scoreCtl.text, remarks: remarksCtl.text));
    }

    return RepaintBoundary(
      child: Container(
        padding: const EdgeInsets.all(Spacing.md),
        decoration: BoxDecoration(
          color: c.surface,
          border: Border.all(color: c.border),
          borderRadius: BorderRadius.circular(Radii.lg),
        ),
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
                        keyboardType: _marksKeyboard,
                        textInputAction: TextInputAction.next,
                        focusNode: focusNode,
                        onSubmitted: onNext,
                        error: scoreError,
                        controller: scoreCtl,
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
                child: AppInput(label: 'Remarks', placeholder: 'Optional remarks', controller: remarksCtl, onChanged: (_) => draft()),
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
                    const AppText(
                      'No marksheet uploaded',
                      variant: TextVariant.small,
                      tone: TextTone.muted,
                      style: TextStyle(fontStyle: FontStyle.italic),
                    )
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
                                      children: [
                                        Icon(LucideIcons.fileImage, size: 14, color: c.primary),
                                        AppText('Photo ${i + 1}', variant: TextVariant.small, tone: TextTone.primary),
                                      ],
                                    ),
                                  ),
                                ),
                                Semantics(
                                  button: true,
                                  label: 'Remove Photo',
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => onRemovePhoto(s.marksheetPhotos[i].url),
                                    child: Padding(
                                      padding: const EdgeInsets.all(4),
                                      child: Icon(LucideIcons.x, size: 14, color: c.destructive),
                                    ),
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
                        title: uploading == s.studentId
                            ? 'Uploading...'
                            : s.marksheetPhotos.isNotEmpty
                            ? 'Add Another Photo'
                            : 'Upload Photo',
                        size: ButtonSize.sm,
                        variant: ButtonVariant.outline,
                        onPressed: () => onUpload(ImageSourceKind.library),
                        loading: uploading == s.studentId,
                        disabled: uploading != null,
                        icon: Icon(LucideIcons.upload, size: 14, color: c.foreground),
                      );
                      final camera = AppButton(title: 'Camera', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => onUpload(ImageSourceKind.camera), disabled: uploading != null);
                      if (box.maxWidth < 300) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.sm, children: [upload, camera]);
                      return Row(
                        spacing: Spacing.sm,
                        children: [
                          Expanded(child: upload),
                          camera,
                        ],
                      );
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
                            decoration: BoxDecoration(
                              border: Border(bottom: BorderSide(color: c.border)),
                            ),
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
              Expanded(
                child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop()),
              ),
              Expanded(
                child: AppButton(title: 'Apply $applyCount', onPressed: () => Navigator.of(context).pop(rows.value)),
              ),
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
        await shareReportCards(cards.meta, list, label, context: context);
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
                      decoration: BoxDecoration(
                        border: Border(bottom: BorderSide(color: c.border)),
                      ),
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
