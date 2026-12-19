import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../auth/auth_provider.dart';
import '../../components/timings/daily_timings_workspace.dart' show DashedBox;
import '../../core/api.dart';
import '../../core/storage.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_online.dart';
import '../../hooks/use_row_cache.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/date_utils.dart' show getTodayIST;
import '../../lib/confirm.dart';
import '../../lib/haptics.dart';
import '../../lib/holidays.dart' show Holiday, holidayOn;
import '../../lib/pool.dart';
import '../../lib/student_qr.dart';
import '../../lib/offline_queue.dart';
import '../../lib/whatsapp.dart';
import '../../models/batch.dart';
import '../../models/enums.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../../lib/my_batches.dart';
import 'components/multi_day_attendance.dart';

typedef _Row = Map<String, dynamic>;

/// Roster row model (public so the row widget can be pumped in layout tests).
class AttendanceStudent {
  final String id;
  final String? fullName;
  final String email;
  final AttendanceStatus status;
  final String? phone;
  /// Minutes late (1..600). Kept while toggling status so Late → Present → Late restores it; only sent for 'late'.
  final int? lateMinutes;
  const AttendanceStudent({required this.id, required this.fullName, required this.email, required this.status, this.phone, this.lateMinutes});
  AttendanceStudent withStatus(AttendanceStatus s) => AttendanceStudent(id: id, fullName: fullName, email: email, status: s, phone: phone, lateMinutes: lateMinutes);
  AttendanceStudent withLate(int? minutes) => AttendanceStudent(id: id, fullName: fullName, email: email, status: AttendanceStatus.late, phone: phone, lateMinutes: minutes);
  /// What the server stores: late minutes only on a 'late' row.
  int? get effectiveLate => status == AttendanceStatus.late ? lateMinutes : null;
  String get displayName => (fullName ?? '').isNotEmpty ? fullName! : email;
  Map<String, dynamic> toJson() => {'id': id, 'full_name': fullName, 'email': email, 'status': status.name, 'phone': phone, 'late_minutes': lateMinutes};
  factory AttendanceStudent.fromJson(Map<String, dynamic> j) => AttendanceStudent(
    id: (j['id'] ?? '').toString(),
    fullName: j['full_name'] as String?,
    email: (j['email'] ?? '').toString(),
    status: AttendanceStatus.parse(j['status'] as String?) ?? AttendanceStatus.absent,
    phone: j['phone'] as String?,
    lateMinutes: (j['late_minutes'] as num?)?.toInt(),
  );
}

/// Save-sheet entry: `lateMinutes` echoes the stored value back (omitting it wipes late_minutes and re-fires the
/// late alert). Notes are omitted on purpose: the route keeps the stored note when none is sent.
Map<String, Object?> attendanceEntry(AttendanceStudent s) => {
  'studentId': s.id,
  'status': s.status.name,
  if (s.effectiveLate != null) 'lateMinutes': s.effectiveLate,
};

/// Students the tutor has not marked yet (no saved row for the day, not tapped this session) and who are not
/// already present — "Mark remaining present" never overrides a deliberate or saved Absent/Late.
List<String> remainingUnmarked(List<AttendanceStudent> students, Set<String> savedIds, Set<String> touchedIds) => [
  for (final s in students)
    if (s.status != AttendanceStatus.present && !savedIds.contains(s.id) && !touchedIds.contains(s.id)) s.id,
];

/// Present-or-late share per student from attendance rows (`{student_id, status}`), rounded percent.
Map<String, int> monthlyAttendancePct(List<Map<String, dynamic>> rows) {
  final total = <String, int>{}, present = <String, int>{};
  for (final r in rows) {
    final id = (r['student_id'] ?? '').toString();
    total[id] = (total[id] ?? 0) + 1;
    if (r['status'] != 'absent') present[id] = (present[id] ?? 0) + 1;
  }
  return {for (final e in total.entries) e.key: ((present[e.key] ?? 0) / e.value * 100).round()};
}

const _cacheTtl = Duration(minutes: 20);

Map<String, AttendanceStatus> _buildStatusMap(List<AttendanceStudent> students) => {for (final s in students) s.id: s.status};

String _formatSavedAt(String? savedAt, bool isPending, bool isFailed) {
  if (savedAt == null || savedAt.isEmpty) return 'Not saved yet';
  final parsed = DateTime.tryParse(savedAt)?.toLocal();
  if (parsed == null) return 'Saved just now';
  final t = DateFormat('hh:mm a').format(parsed);
  if (isPending) return 'Queued for sync at $t';
  if (isFailed) return 'Sync failed at $t';
  return 'Last saved at $t';
}

/// Per-tutor "Auto-notify absentee families" toggle.
String _autoNotifyKey(String userId) => 'tutor-attendance:auto-notify-absent:$userId';
const _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

String _absenceText(AttendanceStudent s, String date, String batchName) {
  final day = DateFormat('d MMM y').format(DateTime.parse('${date}T12:00:00'));
  return 'Dear Parent, ${(s.fullName ?? '').isNotEmpty ? s.fullName : 'your ward'} was marked absent today ($day) for $batchName at SVR Tuition. Please reach out if this is unexpected.';
}

Future<void> _pushAbsenceAlert(AttendanceStudent s, String date, String batchName) => api<Object?>(
  '/api/notifications/send',
  body: {'title': 'Absence alert', 'message': _absenceText(s, date, batchName), 'recipients': 'family:${s.id}', 'type': 'class', 'priority': 'high', 'link': '/student/attendance'},
);

/// Remembers alerted student ids under `absent-alerts:<batch>:<date>` so a family is alerted once per day.
Future<void> _rememberAlerted(String alertKey, List<String> ids) async {
  final done = (await Storage.getJSON<List<dynamic>>(alertKey, const [])).map((e) => e.toString());
  await Storage.setJSON(alertKey, {...done, ...ids}.toList());
}

({Color bg, Color fg, Color solid}) _statusTone(AttendanceStatus s) => switch (s) {
  AttendanceStatus.present => (bg: Palette.green[100]!, fg: Palette.green[700]!, solid: Palette.green[500]!),
  AttendanceStatus.late => (bg: Palette.amber[100]!, fg: Palette.amber[700]!, solid: Palette.amber[500]!),
  AttendanceStatus.absent => (bg: Palette.red[100]!, fg: Palette.red[700]!, solid: Palette.red[500]!),
};

/// Port of `src/screens/tutor/AttendanceScreen.tsx`.
class TutorAttendanceScreen extends HookConsumerWidget {
  final String? batchId;
  final String? preset;
  const TutorAttendanceScreen({super.key, this.batchId, this.preset});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final userId = ref.watch(profileProvider.select((p) => p!.id));
    final today = useMemoized(getTodayIST, const []);

    final batches = useState<List<Batch>>(const []);
    final selectedBatch = useState<String>(batchId ?? '');
    final selectedDate = useState(today);
    final students = useState<List<AttendanceStudent>>(const []);
    final initialStatusByStudent = useState<Map<String, AttendanceStatus>>(const {});
    final selectedStudentIds = useState<List<String>>(const []);
    final searchQuery = useState('');
    final statusFilter = useState<AttendanceStatus?>(null); // null = all
    final lastSavedAt = useState<String?>(null);
    final pendingSync = useState(false);
    final syncFailure = useState(false);
    // Rows already on the server for this batch+date. Zero rows + untouched roster = an all-absent day that was never saved.
    final serverRows = useState(0);
    // Late minutes as loaded/saved (unsaved detection), ids with a saved row today, ids the tutor tapped this session.
    final initialLateByStudent = useState<Map<String, int?>>(const {});
    final savedIds = useState<Set<String>>(const {});
    final touchedIds = useState<Set<String>>(const {});
    final loading = useState(true);
    final saving = useState(false);
    // Dashboard "Quick mark": pre-set everyone present once, tutor only unticks absentees.
    final presetApplied = useRef(false);
    // batch+date key of the roster currently on screen: a failed refresh of the same sheet keeps it.
    final rosterKey = useRef<String?>(null);
    // Absentee ids whose auto alert is in flight: a quick re-save must not alert the same family twice.
    final alertsInFlight = useRef(<String>{});
    final autoNotify = useState(useMemoized(() => Storage.getJSONSync<bool>(_autoNotifyKey(userId), false), [userId]));

    final cacheKey = '${StorageKeys.cachePrefix}attendance:$userId:${selectedBatch.value}:${selectedDate.value}';
    bool mounted() => context.mounted;

    final fetchTutorBatches = useCallback(() async {
      loading.value = true;
      List<_Row> batchTutors;
      try {
        batchTutors = await tutorBatchLinkRows(userId);
      } catch (_) {
        toast.error('Unable to load your batch links');
        if (mounted()) loading.value = false;
        return;
      }
      if (!mounted()) return;
      if (batchTutors.isEmpty) {
        batches.value = const [];
        selectedBatch.value = '';
        students.value = const [];
        loading.value = false;
        return;
      }
      List<_Row> assigned;
      try {
        assigned = await supabase.from('batches').select().inFilter('id', batchTutors.map((bt) => (bt['batch_id'] ?? '').toString()).toList()).eq('is_active', true);
      } catch (_) {
        toast.error('Unable to load active batches');
        if (mounted()) loading.value = false;
        return;
      }
      if (!mounted()) return;
      final next = assigned.map(Batch.fromJson).toList()..sort((a, b) => a.name.compareTo(b.name));
      batches.value = next;
      final cur = selectedBatch.value;
      selectedBatch.value = cur.isNotEmpty && next.any((b) => b.id == cur) ? cur : (next.firstOrNull?.id ?? '');
      loading.value = false;
    }, [userId]);

    void resetRoster(List<AttendanceStudent> list, Map<String, AttendanceStatus> map, String? savedAt) {
      students.value = list;
      initialStatusByStudent.value = map;
      initialLateByStudent.value = {for (final s in list) s.id: s.effectiveLate};
      touchedIds.value = const {};
      selectedStudentIds.value = const [];
      searchQuery.value = '';
      statusFilter.value = null;
      lastSavedAt.value = savedAt;
    }

    Future<void> writeCache(String key, List<AttendanceStudent> list, Map<String, AttendanceStatus> map, String? savedAt, int rows, {bool pending = false, Iterable<String> saved = const []}) => Storage.setJSON(key, {
      'at': DateTime.now().millisecondsSinceEpoch,
      'value': {
        'students': list.map((s) => s.toJson()).toList(),
        'initialStatusByStudent': map.map((k, v) => MapEntry(k, v.name)),
        'savedAt': savedAt,
        'serverRows': rows,
        'savedIds': saved.toList(),
        'pending': pending,
      },
    });

    final fetchStudentsAndAttendance = useCallback(() async {
      final batch = selectedBatch.value;
      final date = selectedDate.value;
      final key = cacheKey;
      // Dashboard "Quick mark": everyone present, applied to the roster the server confirms (a cache paint
      // followed by the network reset must not silently fall back to all-absent).
      final presetPending = preset == 'present' && !presetApplied.value && batch == batchId && date == today;
      List<AttendanceStudent> allPresent(List<AttendanceStudent> l) => l.map((s) => s.withStatus(AttendanceStatus.present)).toList();
      void presetDone() {
        presetApplied.value = true;
        toast.info('Everyone marked present. Tap absentees, then save.');
      }
      // Switching batch/date fast: a slower load for the previous sheet must never paint its roster under the
      // newly selected one (Save would post it there). Every await re-checks the sheet is still selected.
      bool stale() => !mounted() || selectedBatch.value != batch || selectedDate.value != date;
      loading.value = true;
      if (rosterKey.value != key) {
        // Another sheet's roster must not stay on screen (or be savable) while this one loads.
        resetRoster(const [], const {}, null);
        rosterKey.value = null;
      }
      // Every flag below describes one batch+date. Clear them first or the previous sheet's state
      // (roster, server row count, "queued"/"failed") leaks onto this one.
      serverRows.value = 0;
      savedIds.value = const {};
      syncFailure.value = false;
      // The queue listener only runs while this batch+date is on screen; the queue itself is the truth
      // after leaving and coming back.
      final queued = (await getQueuedEntries('attendance-save')).any((e) => e.meta.clientId == '$batch:$date');
      if (stale()) return;
      pendingSync.value = queued;
      final cached = await Storage.getJSON<_Row?>(key, null);
      if (stale()) return;
      final cv = cached?['value'];
      final cachedStudents = cv is Map ? (cv['students'] as List?) : null;
      // Only a cache hit for *this* key licenses keeping a roster on screen when the network fetch fails.
      var rosterMatchesKey = false;
      if (cachedStudents != null && cachedStudents.isNotEmpty && DateTime.now().millisecondsSinceEpoch - ((cached!['at'] as num?)?.toInt() ?? 0) < _cacheTtl.inMilliseconds) {
        final list = cachedStudents.whereType<Map>().map((m) => AttendanceStudent.fromJson(Map<String, dynamic>.from(m))).toList();
        final rawMap = (cv as Map)['initialStatusByStudent'];
        final map = rawMap is Map ? {for (final e in rawMap.entries) e.key.toString(): AttendanceStatus.parse(e.value?.toString()) ?? AttendanceStatus.absent} : _buildStatusMap(list);
        resetRoster(list, map, cv['savedAt'] as String?);
        serverRows.value = (cv['serverRows'] as num?)?.toInt() ?? 0;
        final cachedSaved = cv['savedIds'];
        // Older cache entries lack savedIds: a saved sheet then counts everyone as marked (never auto-flips anyone).
        savedIds.value = cachedSaved is List ? {for (final id in cachedSaved) id.toString()} : (serverRows.value > 0 ? {for (final s in list) s.id} : const {});
        rosterKey.value = key;
        if (presetPending && serverRows.value == 0) students.value = allPresent(list);
        rosterMatchesKey = true;
        loading.value = false;
        if (!await isOnlineNow()) {
          if (presetPending && serverRows.value == 0 && !stale()) presetDone();
          return;
        }
        if (stale()) return;
      }
      try {
        final enrollments = await supabase.from('enrollments').select('student_id').eq('batch_id', batch).eq('is_active', true);
        if (stale()) return;
        if (enrollments.isEmpty) {
          resetRoster(const [], const {}, null);
          rosterKey.value = key;
          loading.value = false;
          return;
        }
        final profiles = await supabase.from('profiles').select().inFilter('id', enrollments.map((e) => (e['student_id'] ?? '').toString()).toList());
        if (stale()) return;
        List<Map<String, dynamic>> existing;
        try {
          existing = await supabase.from('attendance').select('student_id, status, late_minutes').eq('batch_id', batch).eq('date', date);
        } on PostgrestException catch (e) {
          // 20260930_attendance_late.sql not applied: no late_minutes column yet.
          if (e.code != '42703' && e.code != 'PGRST204') rethrow;
          existing = await supabase.from('attendance').select('student_id, status').eq('batch_id', batch).eq('date', date);
        }
        if (stale()) return;
        final attendanceMap = {for (final a in existing) (a['student_id'] ?? '').toString(): AttendanceStatus.parse(a['status'] as String?) ?? AttendanceStatus.absent};
        final lateMap = {for (final a in existing) (a['student_id'] ?? '').toString(): (a['late_minutes'] as num?)?.toInt()};
        serverRows.value = attendanceMap.length;
        String? str(Object? v) => v is String && v.isNotEmpty ? v : null;
        final list =
            profiles
                .map(
                  (p) => AttendanceStudent(
                    id: (p['id'] ?? '').toString(),
                    fullName: p['full_name'] as String?,
                    email: (p['email'] ?? '').toString(),
                    status: attendanceMap[p['id']] ?? AttendanceStatus.absent,
                    phone: str(p['father_phone']) ?? str(p['mother_phone']) ?? str(p['phone']),
                    lateMinutes: lateMap[p['id']],
                  ),
                )
                .toList()
              ..sort((a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
        final map = _buildStatusMap(list);
        resetRoster(list, map, null);
        savedIds.value = attendanceMap.keys.toSet();
        rosterKey.value = key;
        await writeCache(key, list, map, null, attendanceMap.length, saved: attendanceMap.keys);
        if (stale()) return;
        if (presetPending) {
          if (attendanceMap.isEmpty) {
            students.value = allPresent(list);
            presetDone();
          } else {
            // Already saved today: never overwrite recorded absentees with the preset.
            presetApplied.value = true;
            toast.info('Attendance already saved today. Review and update if needed.');
          }
        }
      } catch (_) {
        // Never leave the previous batch's roster under the newly selected one: saving it posts students
        // who are not enrolled here (API 400 "Some students are not actively enrolled"). The roster already
        // on screen for this exact batch+date (cache hit or an earlier load) is the one we may keep.
        if (stale()) return;
        if (!rosterMatchesKey && rosterKey.value != key) {
          resetRoster(const [], const {}, null);
          rosterKey.value = null;
          serverRows.value = 0;
        } else if (presetPending && serverRows.value == 0 && students.value.isNotEmpty) {
          presetDone();
        }
      } finally {
        if (!stale()) loading.value = false;
      }
    }, [cacheKey, selectedBatch.value, selectedDate.value]);

    useEffect(() {
      fetchTutorBatches();
      return null;
    }, [fetchTutorBatches]);
    // navigate() to an already-mounted TutorAttendance only updates params; keep the picker in sync.
    useEffect(() {
      if (batchId != null && batchId!.isNotEmpty) selectedBatch.value = batchId!;
      return null;
    }, [batchId]);
    useEffect(() {
      if (selectedBatch.value.isNotEmpty && selectedDate.value.isNotEmpty) fetchStudentsAndAttendance();
      return null;
    }, [selectedBatch.value, selectedDate.value, fetchStudentsAndAttendance]);

    final filteredStudents = useMemoized(() {
      final q = searchQuery.value.trim().toLowerCase();
      return students.value.where((s) {
        final name = s.displayName.toLowerCase();
        return (q.isEmpty || name.contains(q) || s.email.toLowerCase().contains(q)) && (statusFilter.value == null || s.status == statusFilter.value);
      }).toList();
    }, [searchQuery.value, statusFilter.value, students.value]);
    // Reset the window on filter changes only: a status toggle rebuilds `students` but must not collapse "Show more".
    final rosterRows = useWindowed(filteredStudents, resetKeys: [searchQuery.value, statusFilter.value, selectedBatch.value, selectedDate.value]);
    final rowCache = useRowCache();
    final filteredStudentIds = useMemoized(() => filteredStudents.map((s) => s.id).toList(), [filteredStudents]);
    final selectedStudentSet = useMemoized(() => selectedStudentIds.value.toSet(), [selectedStudentIds.value]);
    final unsavedStudentIds = useMemoized(
      () => students.value.where((s) => initialStatusByStudent.value[s.id] != s.status || initialLateByStudent.value[s.id] != s.effectiveLate).map((s) => s.id).toList(),
      [initialStatusByStudent.value, initialLateByStudent.value, students.value],
    );
    final unsavedStudentSet = useMemoized(() => unsavedStudentIds.toSet(), [unsavedStudentIds]);
    final allVisibleStudentsSelected = filteredStudentIds.isNotEmpty && filteredStudentIds.every(selectedStudentSet.contains);
    final selectedVisibleCount = filteredStudentIds.where(selectedStudentSet.contains).length;
    final hasUnsavedChanges = unsavedStudentIds.isNotEmpty;
    final canSave = hasUnsavedChanges || syncFailure.value || (students.value.isNotEmpty && serverRows.value == 0 && !pendingSync.value);
    final presentCount = students.value.where((s) => s.status == AttendanceStatus.present).length;
    final lateCount = students.value.where((s) => s.status == AttendanceStatus.late).length;
    final absentCount = students.value.where((s) => s.status == AttendanceStatus.absent).length;

    void touch(Iterable<String> ids) => touchedIds.value = {...touchedIds.value, ...ids};

    void updateAttendance(String id, AttendanceStatus status) {
      haptics.selection();
      touch([id]);
      students.value = students.value.map((s) => s.id == id ? s.withStatus(status) : s).toList();
    }

    void setLateMinutes(String id, int? minutes) {
      touch([id]);
      students.value = students.value.map((s) => s.id == id ? s.withLate(minutes) : s).toList();
    }

    Future<void> pickLateMinutes(AttendanceStudent s) async {
      final picked = await showAppSheet<int>(context, title: 'Minutes late', subtitle: s.displayName, builder: (_) => _LateMinutesSheet(initial: s.lateMinutes));
      if (picked == null || !mounted()) return;
      setLateMinutes(s.id, picked == 0 ? null : picked);
    }

    // Month-to-date attendance % per student (month of the selected date), shown next to each name.
    final monthStart = selectedDate.value.length >= 8 ? '${selectedDate.value.substring(0, 8)}01' : selectedDate.value;
    final monthPct = useAsyncData<Map<String, int>>(
      () async {
        final rows = <Map<String, dynamic>>[];
        // A 40-student batch passes PostgREST's 1000-row cap in under a month: page it.
        for (var from = 0;; from += 1000) {
          final page = await supabase
              .from('attendance')
              .select('student_id, status')
              .eq('batch_id', selectedBatch.value)
              .gte('date', monthStart)
              .lte('date', selectedDate.value)
              .order('date')
              .order('student_id')
              .range(from, from + 999);
          rows.addAll(page);
          if (page.length < 1000) break;
        }
        return monthlyAttendancePct(rows);
      },
      cacheKey: 'tutor-att-month:$userId:${selectedBatch.value}:${selectedDate.value}',
      keys: [selectedBatch.value, selectedDate.value, lastSavedAt.value],
      enabled: selectedBatch.value.isNotEmpty && selectedDate.value.isNotEmpty,
      refetchOnFocus: false,
      encode: (m) => m,
      decode: (j) => {for (final e in (j as Map).entries) e.key.toString(): (e.value as num).toInt()},
    );
    final monthPctMap = monthPct.data ?? const <String, int>{};

    final remainingIds = useMemoized(() => remainingUnmarked(students.value, savedIds.value, touchedIds.value), [students.value, savedIds.value, touchedIds.value]);

    void markRemainingPresent() {
      if (remainingIds.isEmpty) return;
      haptics.selection();
      final set = remainingIds.toSet();
      touch(set);
      students.value = students.value.map((s) => set.contains(s.id) ? s.withStatus(AttendanceStatus.present) : s).toList();
      toast.success('Marked ${set.length} remaining student${set.length == 1 ? '' : 's'} present');
    }

    void toggleStudentSelection(String id) {
      final prev = selectedStudentIds.value;
      selectedStudentIds.value = prev.contains(id) ? prev.where((x) => x != id).toList() : [...prev, id];
    }

    void toggleSelectAllVisible() {
      if (filteredStudentIds.isEmpty) return;
      final set = selectedStudentIds.value.toSet();
      if (filteredStudentIds.every(set.contains)) {
        selectedStudentIds.value = selectedStudentIds.value.where((id) => !filteredStudentIds.contains(id)).toList();
        return;
      }
      set.addAll(filteredStudentIds);
      selectedStudentIds.value = set.toList();
    }

    void applyBulkStatus(AttendanceStatus status, String target) {
      final ids = target == 'selected'
          ? selectedStudentIds.value
          : target == 'visible'
          ? filteredStudentIds
          : students.value.map((s) => s.id).toList();
      if (ids.isEmpty) {
        toast.error(target == 'selected' ? 'Select at least one student first' : 'No students available for this action');
        return;
      }
      final set = ids.toSet();
      touch(set);
      students.value = students.value.map((s) => set.contains(s.id) ? s.withStatus(status) : s).toList();
      toast.success('Marked ${ids.length} $target student${ids.length == 1 ? '' : 's'} as ${status.name}');
    }

    void openQuickCheckIn() {
      if (students.value.isEmpty) {
        toast.error('Load a batch roster first');
        return;
      }
      showAppSheet<void>(
        context,
        title: 'QR / ID Check-in',
        subtitle: 'Scan a student ID QR code or enter SVR-XXXXXXXX to mark Present.',
        builder: (_) => _QuickCheckInSheet(
          getStudents: () => students.value,
          onMarkPresent: (student) {
            touch({student.id});
            students.value = students.value.map((s) => s.id == student.id ? s.withStatus(AttendanceStatus.present) : s).toList();
            haptics.successPattern();
          },
        ),
      );
    }

    void setAutoNotify(bool v) {
      haptics.selection();
      autoNotify.value = v;
      Storage.setJSON(_autoNotifyKey(userId), v);
    }

    void discardChanges() {
      if (unsavedStudentIds.isEmpty) return;
      students.value = students.value
          .map((s) => AttendanceStudent(id: s.id, fullName: s.fullName, email: s.email, status: initialStatusByStudent.value[s.id] ?? s.status, phone: s.phone, lateMinutes: initialLateByStudent.value[s.id]))
          .toList();
      touchedIds.value = const {};
      toast.success('Unsaved changes discarded');
    }

    // Absentee alert: after saving today's sheet, offer 1-tap WhatsApp / push to each absent student's family (once per student per day).
    final alertKey = 'absent-alerts:${selectedBatch.value}:${selectedDate.value}';
    final batchName = batches.value.where((b) => b.id == selectedBatch.value).firstOrNull?.name;

    Future<void> promptAbsentees(List<AttendanceStudent> list) async {
      if (selectedDate.value != today) return;
      final done = (await Storage.getJSON<List<dynamic>>(alertKey, const [])).map((e) => e.toString()).toSet();
      final inFlight = alertsInFlight.value;
      final absentees = list.where((s) => s.status == AttendanceStatus.absent && !done.contains(s.id) && !inFlight.contains(s.id)).toList();
      if (absentees.isEmpty || !mounted()) return;
      if (autoNotify.value) {
        inFlight.addAll(absentees.map((s) => s.id));
        final date = selectedDate.value, name = batchName ?? 'class';
        final sent = <String>[];
        var lastError = '';
        // Personalised (student name in the text), so one call per family — bounded, not all at once.
        await runPool(absentees, 4, (s, _) async {
          try {
            await _pushAbsenceAlert(s, date, name);
            sent.add(s.id);
          } catch (e) {
            lastError = errorMessage(e, 'Request failed');
          }
        });
        if (sent.isNotEmpty) await _rememberAlerted(alertKey, sent);
        inFlight.removeAll(absentees.map((s) => s.id));
        if (sent.isNotEmpty) {
          toast.success('Absence alert sent to ${sent.length} famil${sent.length == 1 ? 'y' : 'ies'}');
        }
        final failed = absentees.length - sent.length;
        if (failed > 0) toast.error('Could not alert $failed famil${failed == 1 ? 'y' : 'ies'}', lastError);
        return;
      }
      await showAppSheet<void>(
        context,
        scroll: false,
        title: 'Notify ${absentees.length} absentee famil${absentees.length == 1 ? 'y' : 'ies'}?',
        subtitle: 'Parents get an instant alert. Skip if the absence was already informed.',
        builder: (_) => _AbsentAlertSheet(absentees: absentees, alertKey: alertKey, date: selectedDate.value, batchName: batchName ?? 'class'),
      );
    }

    // Holidays (Admin › Timetable): warn before marking a register on a closed day.
    final holiday = useAsyncData<Holiday?>(
      () => holidayOn(selectedDate.value, batchId: selectedBatch.value.isEmpty ? null : selectedBatch.value),
      keys: [selectedDate.value, selectedBatch.value],
      enabled: selectedDate.value.isNotEmpty,
    );

    Future<void> saveAttendance() async {
      if (selectedBatch.value.isEmpty || students.value.isEmpty) {
        toast.error('Select a batch with enrolled students');
        return;
      }
      final key = cacheKey;
      if (rosterKey.value != key) {
        toast.info('Still loading this sheet', 'Try again in a moment.');
        return;
      }
      final h = holiday.data;
      if (h != null) {
        final ok = await confirm(context, '${selectedDate.value} is marked as a holiday (${h.name}). Save attendance for this day anyway?', title: 'Holiday', confirmLabel: 'Save anyway');
        if (!ok || !context.mounted) return;
      }
      saving.value = true;
      try {
        final list = students.value;
        final payload = {
          'batchId': selectedBatch.value,
          'date': selectedDate.value,
          'entries': list.map(attendanceEntry).toList(),
        };
        final batchLabel = batchName ?? 'batch';
        final r = await sendOrQueue<_Row?>(
          '/api/tutor/attendance/save-sheet',
          payload,
          QueueMeta(kind: 'attendance-save', clientId: '${selectedBatch.value}:${selectedDate.value}', label: 'Attendance: $batchLabel · ${list.length} students · ${selectedDate.value}'),
        );
        if (!mounted()) return;
        final nextMap = _buildStatusMap(list);
        final allIds = [for (final s in list) s.id];
        // The sheet changed while the request was in flight: only the cache for the saved sheet is updated.
        final stillHere = rosterKey.value == key;
        void markSaved() {
          initialStatusByStudent.value = nextMap;
          initialLateByStudent.value = {for (final s in list) s.id: s.effectiveLate};
          savedIds.value = allIds.toSet();
          touchedIds.value = const {};
        }
        if (r.queued) {
          final now = DateTime.now().toUtc().toIso8601String();
          if (stillHere) {
            markSaved();
            lastSavedAt.value = now;
            pendingSync.value = true;
            syncFailure.value = false;
          }
          toast.info('You are offline. Attendance queued for sync.');
          await writeCache(key, list, nextMap, now, serverRows.value, pending: true, saved: allIds);
          return;
        }
        final summary = r.result?['summary'] is Map ? r.result!['summary'] as Map : const {};
        final savedAt = (summary['savedAt'] as String?) ?? DateTime.now().toUtc().toIso8601String();
        await writeCache(key, list, nextMap, savedAt, list.length, saved: allIds);
        if (!mounted() || !stillHere) {
          toast.success('Attendance saved');
          return;
        }
        markSaved();
        lastSavedAt.value = savedAt;
        pendingSync.value = false;
        syncFailure.value = false;
        serverRows.value = list.length;
        haptics.successPattern();
        toast.success('Attendance saved (${summary['changedRows'] ?? 0} updated, ${summary['unchangedRows'] ?? 0} unchanged)');
        promptAbsentees(list);
      } catch (error) {
        haptics.errorPattern();
        toast.error(errorMessage(error, 'Failed to save attendance'));
        if (mounted()) syncFailure.value = true;
      } finally {
        if (mounted()) saving.value = false;
      }
    }

    useEffect(() {
      final batch = selectedBatch.value, date = selectedDate.value;
      return onQueueEvent((event, entry, _) {
        if (entry.meta.kind != 'attendance-save' || entry.meta.clientId != '$batch:$date') return;
        if (event == QueueEvent.flushed) {
          pendingSync.value = false;
          syncFailure.value = false;
        } else {
          pendingSync.value = false;
          syncFailure.value = true;
          toast.error('Attendance sync failed. Please review and save again.');
        }
      });
    }, [selectedBatch.value, selectedDate.value]);

    /// Changing sheet / refreshing / leaving would silently drop unsaved marks: ask first.
    Future<bool> confirmDiscard() async {
      if (unsavedStudentIds.isEmpty || !mounted()) return true;
      return confirm(
        context,
        '${unsavedStudentIds.length} unsaved change${unsavedStudentIds.length == 1 ? '' : 's'} will be lost.',
        title: 'Discard unsaved attendance?',
        confirmLabel: 'Discard',
        cancelLabel: 'Keep editing',
        destructive: true,
      );
    }

    Future<void> changeBatch(String v) async {
      if (v != selectedBatch.value && await confirmDiscard()) selectedBatch.value = v;
    }

    Future<void> changeDate(String v) async {
      if (v != selectedDate.value && await confirmDiscard()) selectedDate.value = v;
    }

    Future<void> onRefresh() async {
      if (!await confirmDiscard()) return;
      await fetchTutorBatches();
      if (selectedBatch.value.isNotEmpty) await fetchStudentsAndAttendance();
    }

    final showRoster = selectedBatch.value.isNotEmpty && students.value.isNotEmpty;
    // The sticky bar grows with the user's text scale; keep the scroll inset in step so the last row stays reachable.
    // Phone landscape (~280 dp body): the bar collapses to one row so it covers less of the roster. Needs ~720 dp
    // for tally + status + buttons side by side; narrower landscape windows keep the two-row bar.
    final screen = MediaQuery.sizeOf(context);
    final compactBar = screen.height < 500 && screen.width >= 720;
    final saveBarHeight = (compactBar ? 84.0 : 124.0) * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6);

    Widget summaryCard(String label, int value, Color color) => AppCard(
      padding: const EdgeInsets.all(Spacing.md),
      child: Column(
        children: [
          AppText('$value', variant: TextVariant.title, color: color),
          AppText(label, variant: TextVariant.small, tone: TextTone.muted),
        ],
      ),
    );

    final body = AppScreen(
      onRefresh: onRefresh,
      bottomInset: showRoster ? saveBarHeight : 0,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          if (holiday.data case final h?)
            AppCard(
              color: isDark ? c.card : Palette.amber[50],
              borderColor: Palette.amber[300],
              child: Row(spacing: Spacing.md, children: [
                Icon(LucideIcons.partyPopper, size: 22, color: Palette.amber[700]),
                Expanded(child: AppText('Holiday: ${h.name}. No class is expected today.', variant: TextVariant.label)),
              ]),
            ),
          // Decorative intro; on a ~280 dp landscape body it would fill the screen before any control shows.
          if (screen.height >= 500)
          Container(
            padding: const EdgeInsets.all(Spacing.xl),
            decoration: BoxDecoration(
              color: isDark ? c.card : Palette.emerald[50],
              borderRadius: BorderRadius.circular(Radii.xxl),
              border: Border.all(color: isDark ? c.cardBorder : Palette.emerald[100]!),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Spacing.sm,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: isDark ? c.surface : Palette.white,
                    borderRadius: BorderRadius.circular(Radii.full),
                    border: Border.all(color: Palette.emerald[200]!),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      Icon(LucideIcons.users, size: 12, color: Palette.emerald[600]),
                      AppText('Attendance Workspace V2', variant: TextVariant.small, color: Palette.emerald[700]),
                    ],
                  ),
                ),
                const AppText('Mark Attendance', variant: TextVariant.title),
                const AppText('Update full class rosters quickly with row-level controls, selected bulk actions, and a sticky save state.', variant: TextVariant.caption, tone: TextTone.muted),
              ],
            ),
          ),
          if (batches.value.isEmpty && !loading.value)
            EmptyState(
              title: 'No batches assigned yet',
              description: 'Ask an admin to link you to a batch first.',
              icon: Icon(LucideIcons.users, size: 26, color: c.mutedForeground),
            )
          else ...[
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  AppSelect<String>(
                    label: 'Select Batch',
                    placeholder: 'Select a batch',
                    value: selectedBatch.value.isEmpty ? null : selectedBatch.value,
                    options: [for (final b in batches.value) SelectOption(value: b.id, label: '${b.name} - ${b.subject}')],
                    onChanged: changeBatch,
                  ),
                  if (selectedBatch.value.isNotEmpty)
                    MultiDayAttendance(
                      key: ValueKey(selectedBatch.value),
                      batchId: selectedBatch.value,
                      entries: [for (final s in students.value) if (selectedStudentIds.value.isEmpty || selectedStudentSet.contains(s.id)) attendanceEntry(s)],
                      onSaved: () {
                        fetchStudentsAndAttendance();
                      },
                    ),
                  DateField(label: 'Select Date', value: selectedDate.value, onChanged: changeDate, maximumDate: DateTime.now()),
                  AppInput(
                    label: 'Find Student',
                    placeholder: 'Search by name or email',
                    value: searchQuery.value,
                    onChanged: (v) => searchQuery.value = v,
                    left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
                  ),
                  Segmented<AttendanceStatus?>(
                    value: statusFilter.value,
                    options: const [
                      SegmentOption(value: null, label: 'All statuses'),
                      SegmentOption(value: AttendanceStatus.present, label: 'Present'),
                      SegmentOption(value: AttendanceStatus.late, label: 'Late'),
                      SegmentOption(value: AttendanceStatus.absent, label: 'Absent'),
                    ],
                    onChanged: (v) => statusFilter.value = v,
                    scrollable: true,
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    spacing: Spacing.sm,
                    children: [
                      Flexible(
                        child: AppText('Showing ${filteredStudents.length} of ${students.value.length}', variant: TextVariant.small, tone: TextTone.muted),
                      ),
                      AppButton(
                        title: 'Clear Selection',
                        variant: ButtonVariant.outline,
                        size: ButtonSize.sm,
                        onPressed: () => selectedStudentIds.value = const [],
                        disabled: selectedStudentIds.value.isEmpty,
                        icon: Icon(LucideIcons.refreshCcw, size: 14, color: c.foreground),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (showRoster)
              StatGrid(
                gap: Spacing.sm,
                children: [
                  summaryCard('Present', presentCount, Palette.green[600]!),
                  summaryCard('Late', lateCount, Palette.amber[600]!),
                  summaryCard('Absent', absentCount, Palette.red[600]!),
                  summaryCard('Unsaved', unsavedStudentIds.length, Palette.indigo[600]!),
                ],
              ),
            if (selectedBatch.value.isNotEmpty)
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      spacing: Spacing.sm,
                      children: [
                        Icon(LucideIcons.calendar, size: 18, color: c.foreground),
                        AppText('Students (${filteredStudents.length})', variant: TextVariant.heading),
                      ],
                    ),
                    const Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: AppText('Swipe a row right for Present, left for Absent.', variant: TextVariant.small, tone: TextTone.muted),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: Spacing.sm),
                      child: MergeSemantics(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setAutoNotify(!autoNotify.value),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: kTouchTarget),
                            child: Row(
                              spacing: Spacing.sm,
                              children: [
                                Icon(LucideIcons.bellRing, size: 18, color: c.mutedForeground),
                                const Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      AppText('Auto-notify absentee families', variant: TextVariant.label),
                                      AppText("After saving today's sheet, absent students' parents get a push alert automatically.", variant: TextVariant.small, tone: TextTone.muted),
                                    ],
                                  ),
                                ),
                                Switch.adaptive(value: autoNotify.value, onChanged: setAutoNotify, activeTrackColor: Palette.emerald[500]),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: Spacing.md),
                      child: Wrap(
                        spacing: Spacing.sm,
                        runSpacing: Spacing.sm,
                        children: [
                          if (remainingIds.isNotEmpty)
                            AppButton(
                              title: 'Mark remaining ${remainingIds.length} present',
                              variant: ButtonVariant.success,
                              size: ButtonSize.sm,
                              onPressed: markRemainingPresent,
                              icon: const Icon(LucideIcons.checkCheck, size: 14, color: Palette.white),
                            ),
                          AppButton(
                            title: allVisibleStudentsSelected ? 'Unselect Visible' : 'Select Visible',
                            variant: ButtonVariant.outline,
                            size: ButtonSize.sm,
                            onPressed: toggleSelectAllVisible,
                            disabled: filteredStudentIds.isEmpty,
                          ),
                          AppButton(title: 'All Present', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: () => applyBulkStatus(AttendanceStatus.present, 'all')),
                          AppButton(title: 'All Absent', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: () => applyBulkStatus(AttendanceStatus.absent, 'all')),
                          AppButton(title: 'Selected Present', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: () => applyBulkStatus(AttendanceStatus.present, 'selected')),
                          AppButton(title: 'Selected Late', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: () => applyBulkStatus(AttendanceStatus.late, 'selected')),
                          AppButton(title: 'Selected Absent', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: () => applyBulkStatus(AttendanceStatus.absent, 'selected')),
                          AppButton(
                            title: 'QR / ID Check-in',
                            variant: ButtonVariant.outline,
                            size: ButtonSize.sm,
                            onPressed: openQuickCheckIn,
                            disabled: students.value.isEmpty,
                            icon: Icon(LucideIcons.qrCode, size: 14, color: c.foreground),
                          ),
                        ],
                      ),
                    ),
                    if (selectedStudentIds.value.isNotEmpty || selectedVisibleCount > 0)
                      Container(
                        margin: const EdgeInsets.only(top: Spacing.md),
                        padding: const EdgeInsets.all(Spacing.sm),
                        decoration: BoxDecoration(
                          color: isDark ? const Color.fromRGBO(99, 102, 241, 0.15) : Palette.indigo[50],
                          border: Border.all(color: isDark ? const Color.fromRGBO(99, 102, 241, 0.4) : Palette.indigo[200]!),
                          borderRadius: BorderRadius.circular(Radii.md),
                        ),
                        child: AppText(
                          '${selectedStudentIds.value.length} selected overall, $selectedVisibleCount in current view',
                          variant: TextVariant.small,
                          color: isDark ? Palette.indigo[400] : Palette.indigo[700],
                        ),
                      ),
                    if (loading.value)
                      const LoadingState(label: 'Loading...')
                    else if (students.value.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: Spacing.xl),
                        child: AppText('No students enrolled in this batch', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
                      )
                    else if (filteredStudents.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: Spacing.md),
                        child: DashedBox(
                          color: c.border,
                          padding: const EdgeInsets.all(Spacing.xl),
                          child: const AppText('No students match the current search and status filters.', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
                        ),
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.only(top: Spacing.sm),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: Spacing.sm,
                          children: [
                            for (final s in rosterRows.visible)
                              // Identity-cached: only the toggled / (de)selected row rebuilds; callbacks read live notifiers.
                              rowCache(s.id, [s, selectedStudentSet.contains(s.id), unsavedStudentSet.contains(s.id), isDark, c, monthPctMap[s.id]], () => AttendanceRosterRow(
                                key: ValueKey(s.id),
                                student: s,
                                isSelected: selectedStudentSet.contains(s.id),
                                isUnsaved: unsavedStudentSet.contains(s.id),
                                isDark: isDark,
                                c: c,
                                monthPct: monthPctMap[s.id],
                                onToggleSelect: () => toggleStudentSelection(s.id),
                                onStatus: (status) => updateAttendance(s.id, status),
                                onLateTap: () => pickLateMinutes(students.value.firstWhere((x) => x.id == s.id, orElse: () => s)),
                              )),
                            ShowMore(remaining: rosterRows.remaining, pageSize: rosterRows.pageSize, onTap: rosterRows.showMore),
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

      // Live tally so the tutor sees the sheet's shape without scrolling back to the summary cards.
      final tally = Semantics(
        label: '$presentCount present, $lateCount late, $absentCount absent',
        excludeSemantics: true,
        child: Wrap(
          spacing: Spacing.md,
          runSpacing: 2,
          children: [
            for (final (status, n) in [(AttendanceStatus.present, presentCount), (AttendanceStatus.late, lateCount), (AttendanceStatus.absent, absentCount)])
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  Container(width: 8, height: 8, decoration: BoxDecoration(color: _statusTone(status).solid, shape: BoxShape.circle)),
                  AppText('$n', variant: TextVariant.label, style: _tabular),
                  AppText(status.name, variant: TextVariant.small, tone: TextTone.muted),
                ],
              ),
          ],
        ),
      );
      final saveStatus = Expanded(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.sm,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(LucideIcons.circleAlert, size: 16, color: hasUnsavedChanges ? Palette.amber[500] : Palette.emerald[500]),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppText(
                    syncFailure.value
                        ? 'Sync failed - please review and retry'
                        : hasUnsavedChanges
                        ? '${unsavedStudentIds.length} unsaved change${unsavedStudentIds.length == 1 ? '' : 's'}'
                        : 'All changes are saved',
                    variant: TextVariant.label,
                  ),
                  AppText(_formatSavedAt(lastSavedAt.value, pendingSync.value, syncFailure.value), variant: TextVariant.small, tone: TextTone.muted),
                ],
              ),
            ),
          ],
        ),
      );
      final saveActions = Row(
        spacing: Spacing.sm,
        children: [
          AppButton(title: 'Discard', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: discardChanges, disabled: !hasUnsavedChanges || saving.value),
          AppButton(
            title: saving.value
                ? 'Saving...'
                : hasUnsavedChanges
                ? 'Save ${unsavedStudentIds.length}'
                : syncFailure.value
                ? 'Retry Save'
                : pendingSync.value
                ? 'Queued'
                : 'Saved',
            size: ButtonSize.sm,
            onPressed: saveAttendance,
            disabled: !canSave || saving.value,
            loading: saving.value,
            icon: const Icon(LucideIcons.save, size: 16, color: Palette.white),
          ),
        ],
      );

      // Back with unsaved marks asks first (the sheet is otherwise lost silently).
      return PopScope(
        canPop: !hasUnsavedChanges,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop) return;
          if (await confirmDiscard() && context.mounted) Navigator.of(context).pop();
        },
        child: Scaffold(
        appBar: stackAppBar(context, ref, 'Attendance'),
        body: Stack(
          children: [
            Positioned.fill(child: body),
            if (showRoster)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: EdgeInsets.only(left: Spacing.md, right: Spacing.md, top: Spacing.md, bottom: MediaQuery.paddingOf(context).bottom + Spacing.sm),
                  decoration: BoxDecoration(
                    color: c.card,
                    border: Border(top: BorderSide(color: c.border)),
                  ),
                  child: compactBar
                      ? Row(spacing: Spacing.md, children: [tally, saveStatus, saveActions])
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 6,
                          children: [
                            tally,
                            Row(spacing: Spacing.md, children: [saveStatus, saveActions]),
                          ],
                        ),
                ),
              ),
          ],
        ),
      ));
    }
  }

  /// One roster row. Plain StatelessWidget (colours passed in) so [useRowCache] can hand Flutter the identical
  /// instance for untouched rows; the RepaintBoundary keeps a toggle from repainting the whole sheet.
  class AttendanceRosterRow extends StatelessWidget {
    final AttendanceStudent student;
    final bool isSelected;
    final bool isUnsaved;
    final bool isDark;
    final ThemeColors c;
    final VoidCallback onToggleSelect;
    final ValueChanged<AttendanceStatus> onStatus;
    /// Month-to-date attendance %, null while loading / no rows.
    final int? monthPct;
    /// Opens the minutes-late picker (shown on a Late row).
    final VoidCallback? onLateTap;
    const AttendanceRosterRow({
      super.key,
      required this.student,
      required this.isSelected,
      required this.isUnsaved,
      required this.isDark,
      required this.c,
      required this.onToggleSelect,
      required this.onStatus,
      this.monthPct,
      this.onLateTap,
    });

    Widget _statusBtn(AttendanceStatus status, IconData icon) {
      final active = student.status == status;
      return Semantics(
        button: true,
        selected: active,
        label: 'Mark ${student.displayName} ${status.name}',
        child: Material(
          color: active ? _statusTone(status).solid : c.muted,
          borderRadius: BorderRadius.circular(Radii.md),
          child: InkWell(
            borderRadius: BorderRadius.circular(Radii.md),
            onTap: () => onStatus(status),
            child: SizedBox(
              width: 40,
              height: kTouchTarget - 4,
              child: Icon(icon, size: 18, color: active ? Palette.white : c.foreground),
            ),
          ),
        ),
      );
    }

    /// Colour hint revealed under the row while swiping.
    Widget _swipeHint(AttendanceStatus status, IconData icon, Alignment align) => Container(
      alignment: align,
      padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
      decoration: BoxDecoration(color: _statusTone(status).solid, borderRadius: BorderRadius.circular(Radii.lg)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          Icon(icon, size: 18, color: Palette.white),
          Text(status == AttendanceStatus.present ? 'Present' : 'Absent', style: const TextStyle(color: Palette.white, fontWeight: FontWeight.w700)),
        ],
      ),
    );

    @override
    Widget build(BuildContext context) {
      final s = student;
      final tone = _statusTone(s.status);
      // Swipe right = Present, left = Absent. confirmDismiss returns false so the row springs back in place;
      // the horizontal drag recognizer leaves vertical scrolling and the tap controls untouched.
      return Dismissible(
        key: ValueKey('swipe-${s.id}'),
        dismissThresholds: const {DismissDirection.startToEnd: 0.25, DismissDirection.endToStart: 0.25},
        background: _swipeHint(AttendanceStatus.present, LucideIcons.check, Alignment.centerLeft),
        secondaryBackground: _swipeHint(AttendanceStatus.absent, LucideIcons.x, Alignment.centerRight),
        confirmDismiss: (dir) async {
          onStatus(dir == DismissDirection.startToEnd ? AttendanceStatus.present : AttendanceStatus.absent);
          return false;
        },
        child: RepaintBoundary(
        child: Container(
          padding: const EdgeInsets.all(Spacing.sm),
          decoration: BoxDecoration(
            color: isSelected ? (isDark ? const Color.fromRGBO(99, 102, 241, 0.12) : Palette.indigo[50]) : Colors.transparent,
            border: Border.all(color: isSelected ? Palette.indigo[400]! : c.border),
            borderRadius: BorderRadius.circular(Radii.lg),
          ),
          child: Row(
            spacing: Spacing.sm,
            children: [
              Semantics(
                checked: isSelected,
                label: 'Select ${s.displayName}',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onToggleSelect,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: isSelected ? Palette.indigo[600] : Colors.transparent,
                        border: Border.all(color: isSelected ? Palette.indigo[600]! : c.inputBorder, width: 2),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: isSelected ? const Icon(LucideIcons.check, size: 14, color: Palette.white) : null,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText((s.fullName ?? '').isNotEmpty ? s.fullName! : 'No name', variant: TextVariant.label, maxLines: 1),
                    AppText(s.email, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Wrap(
                        spacing: Spacing.sm,
                        runSpacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(color: isDark ? tone.solid.withValues(alpha: 0.2) : tone.bg, borderRadius: BorderRadius.circular(Radii.full)),
                            child: Text(
                              s.status.name.toUpperCase(),
                              style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.5, color: isDark ? tone.solid : tone.fg),
                            ),
                          ),
                          if (s.status == AttendanceStatus.late && onLateTap != null)
                            Semantics(
                              button: true,
                              label: s.lateMinutes == null ? 'Set minutes late for ${s.displayName}' : '${s.lateMinutes} minutes late, change',
                              excludeSemantics: true,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: onLateTap,
                                child: Container(
                                  constraints: const BoxConstraints(minHeight: 28),
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(border: Border.all(color: Palette.amber[400]!), borderRadius: BorderRadius.circular(Radii.full)),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    spacing: 3,
                                    children: [
                                      Icon(LucideIcons.timer, size: 12, color: isDark ? Palette.amber[400] : Palette.amber[700]),
                                      Text(s.lateMinutes == null ? '+ min' : '${s.lateMinutes} min', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: isDark ? Palette.amber[400] : Palette.amber[700])),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          if (monthPct != null)
                            AppText('$monthPct% this month', variant: TextVariant.small, color: monthPct! < 75 ? Palette.red[600] : c.mutedForeground),
                          if (isUnsaved) AppText('Unsaved', variant: TextVariant.small, color: Palette.indigo[500]),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                spacing: 6,
                children: [
                  _statusBtn(AttendanceStatus.present, LucideIcons.check),
                  _statusBtn(AttendanceStatus.late, LucideIcons.clock),
                  _statusBtn(AttendanceStatus.absent, LucideIcons.x),
                ],
              ),
          ],
        ),
      ),
        ),
    );
  }
}

/// Absentee family alert sheet: WhatsApp per student or push to all; each alerted id is remembered under `absent-alerts:<batch>:<date>`.
class _AbsentAlertSheet extends HookConsumerWidget {
  final List<AttendanceStudent> absentees;
  final String alertKey;
  final String date;
  final String batchName;
  const _AbsentAlertSheet({required this.absentees, required this.alertKey, required this.date, required this.batchName});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final list = useState(absentees);
    final alerting = useState(false);
    final progress = useState(0);

    Future<void> markAlerted(List<String> ids) async {
      await _rememberAlerted(alertKey, ids);
      if (!context.mounted) return;
      final next = list.value.where((s) => !ids.contains(s.id)).toList();
      if (next.isEmpty) {
        Navigator.of(context).pop();
      } else {
        list.value = next;
      }
    }

    Future<void> whatsappFamily(AttendanceStudent s) async {
      if (await openWhatsApp(s.phone, _absenceText(s, date, batchName))) {
        await markAlerted([s.id]);
      } else {
        toast.error('No parent phone number on this profile');
      }
    }

    Future<void> pushAllFamilies() async {
      final targets = list.value;
      alerting.value = true;
      progress.value = 0;
      final sent = <String>[];
      var lastError = '';
      // Personalised text per family, so one call each — 4 in flight instead of one after another.
      await runPool(targets, 4, (s, _) async {
        try {
          await _pushAbsenceAlert(s, date, batchName);
          sent.add(s.id);
        } catch (e) {
          lastError = errorMessage(e, 'Request failed');
        }
        if (context.mounted) progress.value++;
      });
      if (context.mounted) alerting.value = false;
      if (sent.isNotEmpty) {
        toast.success('Alert sent to ${sent.length} famil${sent.length == 1 ? 'y' : 'ies'}');
        await markAlerted(sent);
      }
      if (sent.length < targets.length) {
        final n = targets.length - sent.length;
        toast.error('Could not alert $n famil${n == 1 ? 'y' : 'ies'}', lastError);
      }
    }

    return PopScope(
      canPop: !alerting.value,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.sm,
                children: [
                  for (final s in list.value)
                    Container(
                      padding: const EdgeInsets.all(Spacing.sm),
                      decoration: BoxDecoration(
                        border: Border.all(color: c.border),
                        borderRadius: BorderRadius.circular(Radii.lg),
                      ),
                      child: Row(
                        spacing: Spacing.sm,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                AppText(s.displayName, variant: TextVariant.label, maxLines: 1),
                                AppText((s.phone ?? '').isNotEmpty ? s.phone! : 'No parent phone on file', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                              ],
                            ),
                          ),
                          if (toWhatsAppNumber(s.phone) != null)
                            AppButton(
                              title: 'WhatsApp',
                              size: ButtonSize.sm,
                              variant: ButtonVariant.outline,
                              onPressed: () => whatsappFamily(s),
                              disabled: alerting.value,
                              icon: Icon(LucideIcons.messageCircle, size: 14, color: Palette.green[600]),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.md),
            child: Row(
              spacing: Spacing.md,
              children: [
                Expanded(
                  child: AppButton(title: 'Skip', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop(), disabled: alerting.value),
                ),
                Expanded(
                  child: AppButton(
                    title: alerting.value ? 'Sending ${progress.value}/${list.value.length}…' : 'Push alert to all',
                    onPressed: pushAllFamilies,
                    loading: alerting.value,
                    disabled: alerting.value,
                    icon: const Icon(LucideIcons.bellRing, size: 16, color: Palette.white),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Quick minutes-late picker: one tap on a preset, or type a custom value (1–600). Pops 0 to clear.
class _LateMinutesSheet extends HookWidget {
  final int? initial;
  const _LateMinutesSheet({this.initial});

  static const _presets = [5, 10, 15, 20, 30, 45, 60];

  @override
  Widget build(BuildContext context) {
    final ctl = useTextEditingController(text: initial?.toString() ?? '');
    final error = useState<String?>(null);
    void submitCustom() {
      final m = int.tryParse(ctl.text.trim());
      if (m == null || m < 1 || m > 600) {
        error.value = 'Enter 1–600 minutes';
        return;
      }
      Navigator.of(context).pop(m);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        Wrap(
          spacing: Spacing.sm,
          runSpacing: Spacing.sm,
          children: [
            for (final m in _presets)
              AppButton(title: '$m min', size: ButtonSize.sm, variant: m == initial ? ButtonVariant.primary : ButtonVariant.outline, onPressed: () => Navigator.of(context).pop(m)),
          ],
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.sm,
          children: [
            Expanded(child: AppInput(placeholder: 'Custom minutes', controller: ctl, keyboardType: TextInputType.number, error: error.value, textInputAction: TextInputAction.done, onSubmitted: submitCustom)),
            AppButton(title: 'Set', onPressed: submitCustom),
          ],
        ),
        if (initial != null) AppButton(title: 'Clear minutes', variant: ButtonVariant.ghost, onPressed: () => Navigator.of(context).pop(0)),
      ],
    );
  }
}

class _QuickCheckInSheet extends HookConsumerWidget {
  final List<AttendanceStudent> Function() getStudents;
  final ValueChanged<AttendanceStudent> onMarkPresent;
  const _QuickCheckInSheet({required this.getStudents, required this.onMarkPresent});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final ctl = useTextEditingController();
    final focus = useFocusNode();
    final message = useState<String?>(null);
    final isError = useState(false);
    final checkedCount = useState(0);

    void submit([String? raw]) {
      final value = (raw ?? ctl.text).trim();
      if (value.isEmpty) return;
      final roster = getStudents();
      final id = matchStudentIdFromScan(value, roster.map((s) => s.id));
      if (id == null) {
        isError.value = true;
        message.value = 'No unique match in this batch for "$value".';
        focus.requestFocus();
        return;
      }
      final student = roster.firstWhere((s) => s.id == id);
      final alreadyPresent = student.status == AttendanceStatus.present;
      onMarkPresent(student);
      if (!alreadyPresent) checkedCount.value++;
      isError.value = false;
      message.value = alreadyPresent ? '${student.displayName} is already Present.' : 'Marked ${student.displayName} Present.';
      ctl.clear();
      focus.requestFocus();
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppInput(
          placeholder: 'svr:student:... or SVR-12345678',
          controller: ctl,
          focusNode: focus,
          autofocus: true,
          textInputAction: TextInputAction.done,
          onSubmitted: submit,
        ),
        AppButton(title: 'Mark Present', onPressed: () => submit(), icon: const Icon(LucideIcons.check, size: 16, color: Palette.white)),
        if (message.value != null)
          AppText(
            message.value!,
            variant: TextVariant.caption,
            color: isError.value ? c.destructive : Palette.emerald[700],
            fontWeight: FontWeight.w600,
          ),
        AppText(
          '${checkedCount.value} marked present this session. Remember to tap Save when done.',
          variant: TextVariant.small,
          tone: TextTone.muted,
        ),
      ],
    );
  }
}
