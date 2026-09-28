import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../auth/auth_provider.dart';
import '../../components/attendance/attendance_history_sheet.dart';
import '../../components/attendance/quick_attendance.dart';
import '../../components/timings/daily_timings_workspace.dart' show DashedBox;
import '../../core/api.dart';
import '../../core/storage.dart';
import '../../core/supabase.dart';
import '../../hooks/use_online.dart';
import '../../hooks/use_row_cache.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/class_qr.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart' show formatDisplayDateIST, getDaysAgoIST, getTodayIST, isValidDateString;
import '../../lib/device_tier.dart' show downloadConcurrency;
import '../../lib/haptics.dart';
import '../../lib/leave_requests.dart';
import '../../lib/offline_queue.dart';
import '../../lib/permissions.dart';
import '../../lib/pool.dart';
import '../../lib/whatsapp.dart';
import '../../models/batch.dart';
import '../../models/enums.dart';
import '../../models/profile.dart' show UserRole;
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../../lib/my_batches.dart';
import 'attendance_register_screen.dart' show routeQueryParam;

typedef _Row = Map<String, dynamic>;

/// Roster row model (public so the row widget can be pumped in layout tests).
class AttendanceStudent {
  final String id;
  final String? fullName;
  final String email;
  final AttendanceStatus status;
  final String? phone;
  /// Minutes late; only meaningful with [AttendanceStatus.late].
  final int? lateMinutes;
  /// Register note already on the server row (e.g. 'Approved leave').
  final String? note;
  const AttendanceStudent({required this.id, required this.fullName, required this.email, required this.status, this.phone, this.lateMinutes, this.note});

  /// Present / absent clear the late time; late keeps [lateMinutes] (or the current one when re-marking late).
  AttendanceStudent withStatus(AttendanceStatus s, {int? lateMinutes}) => AttendanceStudent(
    id: id,
    fullName: fullName,
    email: email,
    status: s,
    phone: phone,
    lateMinutes: s == AttendanceStatus.late ? (lateMinutes ?? (status == AttendanceStatus.late ? this.lateMinutes : null)) : null,
    note: note,
  );

  /// Status plus late time, the unit "unsaved" is measured in ('late:30', 'present').
  String get markKey => status == AttendanceStatus.late && lateMinutes != null ? 'late:$lateMinutes' : status.name;

  /// Back from [markKey]; old caches stored bare status names, which parse the same way.
  AttendanceStudent withMarkKey(String key) {
    final i = key.indexOf(':');
    final st = AttendanceStatus.parse(i < 0 ? key : key.substring(0, i)) ?? status;
    return AttendanceStudent(id: id, fullName: fullName, email: email, status: st, phone: phone, lateMinutes: i < 0 ? null : int.tryParse(key.substring(i + 1)), note: note);
  }

  String get displayName => (fullName ?? '').isNotEmpty ? fullName! : email;
  Map<String, dynamic> toJson() => {'id': id, 'full_name': fullName, 'email': email, 'status': status.name, 'phone': phone, 'late_minutes': lateMinutes, 'note': note};
  factory AttendanceStudent.fromJson(Map<String, dynamic> j) => AttendanceStudent(
    id: (j['id'] ?? '').toString(),
    fullName: j['full_name'] as String?,
    email: (j['email'] ?? '').toString(),
    status: AttendanceStatus.parse(j['status'] as String?) ?? AttendanceStatus.absent,
    phone: j['phone'] as String?,
    lateMinutes: (j['late_minutes'] as num?)?.toInt(),
    note: j['note'] as String?,
  );
}

/// save-sheet `entries[]` for one row: `lateMinutes` only with status late, the leave note only for an absentee on leave.
Map<String, dynamic> attendanceEntry(AttendanceStudent s, {bool onLeave = false, String leaveNote = 'Approved leave'}) => {
  'studentId': s.id,
  'status': s.status.name,
  if (s.status == AttendanceStatus.late && s.lateMinutes != null) 'lateMinutes': s.lateMinutes,
  if (s.status == AttendanceStatus.absent && onLeave) 'note': leaveNote,
};

// `attendance.late_minutes` lands with a backend migration; until then the register reads without it.
var _lateColumnMissing = false;

bool _isMissingColumn(Object e) => e is PostgrestException && (e.code == '42703' || e.code == 'PGRST204' || e.message.contains('late_minutes'));

/// Existing rows for one register, with late minutes when the column exists.
Future<List<Map<String, dynamic>>> _existingRows(String batch, String date) async {
  if (!_lateColumnMissing) {
    try {
      return await supabase.from('attendance').select('student_id, status, notes, late_minutes').eq('batch_id', batch).eq('date', date);
    } catch (e) {
      if (!_isMissingColumn(e)) rethrow;
      _lateColumnMissing = true;
    }
  }
  return supabase.from('attendance').select('student_id, status, notes').eq('batch_id', batch).eq('date', date);
}

/// [raw] when it is a real `yyyy-MM-dd` date no later than [today]; null otherwise (the screen then opens today).
String? registerDateOrNull(String? raw, String today) => raw != null && isValidDateString(raw) && raw.compareTo(today) <= 0 ? raw : null;

/// "Copy from last class": the previous register's marks laid over [roster] as unsaved marks. A late arrival last
/// time counts as came (present, no time); students on approved leave for the open date and students who were not
/// in that register keep the mark they have.
List<AttendanceStudent> copyFromLastClass(List<AttendanceStudent> roster, Iterable<Map<String, dynamic>> lastRows, Set<String> onLeave) {
  final last = {for (final r in lastRows) (r['student_id'] ?? '').toString(): AttendanceStatus.parse(r['status'] as String?)};
  return [
    for (final s in roster)
      switch (onLeave.contains(s.id) ? null : last[s.id]) {
        null => s,
        AttendanceStatus.absent => s.withStatus(AttendanceStatus.absent),
        _ => s.withStatus(AttendanceStatus.present),
      },
  ];
}

/// The most recent register of [batch] saved before [before]: its date and marks. Null when there is none.
Future<({String date, List<Map<String, dynamic>> rows})?> _lastRegister(String batch, String before) async {
  final latest = await supabase.from('attendance').select('date').eq('batch_id', batch).lt('date', before).order('date', ascending: false).limit(1);
  final date = latest.firstOrNull?['date']?.toString() ?? '';
  if (date.length < 10) return null;
  final day = date.substring(0, 10);
  return (date: day, rows: await supabase.from('attendance').select('student_id, status').eq('batch_id', batch).eq('date', day).limit(1000));
}

const _cacheTtl = Duration(minutes: 20);

/// `attendance.notes` for a student absent on an approved leave.
const _leaveNote = 'Approved leave';

Map<String, String> _buildStatusMap(List<AttendanceStudent> students) => {for (final s in students) s.id: s.markKey};

String _formatSavedAt(String? savedAt, bool isPending, bool isFailed) {
  if (savedAt == null || savedAt.isEmpty) return 'Not saved yet';
  final parsed = DateTime.tryParse(savedAt)?.toLocal();
  if (parsed == null) return 'Saved just now';
  final t = DateFormat('hh:mm a').format(parsed);
  if (isPending) return 'Queued for sync at $t';
  if (isFailed) return 'Sync failed at $t';
  return 'Last saved at $t';
}

({Color bg, Color fg, Color solid}) _statusTone(AttendanceStatus s) => switch (s) {
  AttendanceStatus.present => (bg: Palette.green[100]!, fg: Palette.green[700]!, solid: Palette.green[500]!),
  AttendanceStatus.late => (bg: Palette.amber[100]!, fg: Palette.amber[700]!, solid: Palette.amber[500]!),
  AttendanceStatus.absent => (bg: Palette.red[100]!, fg: Palette.red[700]!, solid: Palette.red[500]!),
};

/// Port of `src/screens/tutor/AttendanceScreen.tsx`. Also the admin register ('/admin/attendance'): an admin
/// (by role, or [admin] when routed explicitly) gets every active batch with the same modes, late times and past dates.
class TutorAttendanceScreen extends HookConsumerWidget {
  final String? batchId;
  final String? preset;
  final bool? admin;
  /// Register to open (`yyyy-MM-dd`, e.g. a day tapped in the monthly register); today when absent, invalid or in the future.
  final String? date;
  const TutorAttendanceScreen({super.key, this.batchId, this.preset, this.admin, this.date});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final userId = ref.watch(profileProvider.select((p) => p!.id));
    final isAdmin = admin ?? ref.watch(roleProvider) == UserRole.admin;
    final today = useMemoized(getTodayIST, const []);
    final yesterday = useMemoized(() => getDaysAgoIST(1), const []);

    // Until the route passes `date` to the constructor, read it from the location ('/tutor/attendance?date=…').
    final openDate = registerDateOrNull(date ?? routeQueryParam(context, 'date'), today);
    final batches = useState<List<Batch>>(const []);
    final selectedBatch = useState<String>(batchId ?? '');
    final selectedDate = useState(openDate ?? today);
    // Looking up the previous class for "Copy from last class".
    final copying = useState(false);
    final students = useState<List<AttendanceStudent>>(const []);
    // Server state per student as [AttendanceStudent.markKey] ('present', 'late:30'); the diff is the unsaved set.
    final initialStatusByStudent = useState<Map<String, String>>(const {});
    final selectedStudentIds = useState<List<String>>(const []);
    final searchQuery = useState('');
    final statusFilter = useState<AttendanceStatus?>(null); // null = all
    final lastSavedAt = useState<String?>(null);
    final pendingSync = useState(false);
    final syncFailure = useState(false);
    // Rows already on the server for this batch+date. Zero rows + untouched roster = an all-absent day that was never saved.
    final serverRows = useState(0);
    final loading = useState(true);
    final saving = useState(false);
    // Dashboard "Quick mark": pre-set everyone present once, tutor only unticks absentees.
    final presetApplied = useRef(false);
    // Students with an approved leave covering the selected date: "On leave" chip, kept absent, no absence alert.
    final onLeave = useState<Set<String>>(const {});
    // Marking mode picked above the roster; while set, a row tap toggles present/absent.
    final mode = useState<MarkMode?>(null);
    // Printed class QR scanned today; sent as `classQr` with every save it covers.
    final scan = useState<ScannedClassQr?>(null);
    final verifying = useState(false);

    final cacheKey = '${StorageKeys.cachePrefix}attendance:$userId:${selectedBatch.value}:${selectedDate.value}';
    bool mounted() => context.mounted;

    final fetchTutorBatches = useCallback(() async {
      loading.value = true;
      // The picker only shows name + subject: no need for descriptions/schedules of every batch.
      const cols = 'id, name, subject, is_active';
      List<_Row> assigned;
      if (isAdmin) {
        try {
          assigned = await supabase.from('batches').select(cols).eq('is_active', true).order('name').limit(500);
        } catch (_) {
          toast.error('Unable to load active batches');
          if (mounted()) loading.value = false;
          return;
        }
        if (!mounted()) return;
        final next = assigned.map(Batch.fromJson).toList();
        batches.value = next;
        final cur = selectedBatch.value;
        selectedBatch.value = cur.isNotEmpty && next.any((b) => b.id == cur) ? cur : (next.firstOrNull?.id ?? '');
        loading.value = false;
        return;
      }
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
      try {
        assigned = await supabase.from('batches').select(cols).inFilter('id', batchTutors.map((bt) => (bt['batch_id'] ?? '').toString()).toList()).eq('is_active', true);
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
    }, [userId, isAdmin]);

    void resetRoster(List<AttendanceStudent> list, Map<String, String> map, String? savedAt, [Set<String> leave = const {}]) {
      onLeave.value = leave;
      mode.value = null;
      students.value = list;
      initialStatusByStudent.value = map;
      selectedStudentIds.value = const [];
      searchQuery.value = '';
      statusFilter.value = null;
      lastSavedAt.value = savedAt;
    }

    Future<void> writeCache(String key, List<AttendanceStudent> list, Map<String, String> map, String? savedAt, int rows, {bool pending = false}) => Storage.setJSON(key, {
      'at': DateTime.now().millisecondsSinceEpoch,
      'value': {
        'students': list.map((s) => s.toJson()).toList(),
        'onLeave': onLeave.value.toList(),
        'initialStatusByStudent': map,
        'savedAt': savedAt,
        'serverRows': rows,
        'pending': pending,
      },
    });

    final fetchStudentsAndAttendance = useCallback(() async {
      final batch = selectedBatch.value;
      final date = selectedDate.value;
      final key = cacheKey;
      loading.value = true;
      // Every flag below describes one batch+date. Clear them first or the previous sheet's state
      // (roster, server row count, "queued"/"failed") leaks onto this one.
      serverRows.value = 0;
      syncFailure.value = false;
      // The queue listener only runs while this batch+date is on screen; the queue itself is the truth
      // after leaving and coming back.
      pendingSync.value = (await getQueuedEntries('attendance-save')).any((e) => e.meta.clientId == '$batch:$date');
      if (!mounted()) return;
      final cached = await Storage.getJSON<_Row?>(key, null);
      if (!mounted()) return;
      final cv = cached?['value'];
      final cachedStudents = cv is Map ? (cv['students'] as List?) : null;
      // Only a cache hit for *this* key licenses keeping a roster on screen when the network fetch fails.
      var rosterMatchesKey = false;
      if (cachedStudents != null && cachedStudents.isNotEmpty && DateTime.now().millisecondsSinceEpoch - ((cached!['at'] as num?)?.toInt() ?? 0) < _cacheTtl.inMilliseconds) {
        final list = cachedStudents.whereType<Map>().map((m) => AttendanceStudent.fromJson(Map<String, dynamic>.from(m))).toList();
        final rawMap = (cv as Map)['initialStatusByStudent'];
        final map = rawMap is Map ? {for (final e in rawMap.entries) e.key.toString(): (e.value ?? 'absent').toString()} : _buildStatusMap(list);
        resetRoster(list, map, cv['savedAt'] as String?, {for (final id in (cv['onLeave'] as List?) ?? const []) id.toString()});
        serverRows.value = (cv['serverRows'] as num?)?.toInt() ?? 0;
        rosterMatchesKey = true;
        loading.value = false;
        if (!await isOnlineNow()) return;
        if (!mounted()) return;
      }
      try {
        final enrollments = await supabase.from('enrollments').select('student_id').eq('batch_id', batch).eq('is_active', true);
        if (!mounted()) return;
        if (enrollments.isEmpty) {
          resetRoster(const [], const {}, null);
          loading.value = false;
          return;
        }
        final ids = enrollments.map((e) => (e['student_id'] ?? '').toString()).toList();
        // Independent reads run together; the leave lookup never throws (no table yet = nobody on leave).
        final (profiles, existing, leave) = await (
          supabase.from('profiles').select('id, full_name, email, phone, father_phone, mother_phone').inFilter('id', ids),
          _existingRows(batch, date),
          approvedLeaveStudentIds(ids, date),
        ).wait;
        if (!mounted()) return;
        final attendanceMap = {for (final a in existing) (a['student_id'] ?? '').toString(): a};
        serverRows.value = attendanceMap.length;
        String? str(Object? v) => v is String && v.isNotEmpty ? v : null;
        final list = profiles.map((p) {
          final a = attendanceMap[p['id']];
          final status = AttendanceStatus.parse(a?['status'] as String?) ?? AttendanceStatus.absent;
          return AttendanceStudent(
            id: (p['id'] ?? '').toString(),
            fullName: p['full_name'] as String?,
            email: (p['email'] ?? '').toString(),
            status: status,
            phone: str(p['father_phone']) ?? str(p['mother_phone']) ?? str(p['phone']),
            lateMinutes: status == AttendanceStatus.late ? (a?['late_minutes'] as num?)?.toInt() : null,
            note: str(a?['notes']),
          );
        }).toList()..sort((a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
        final map = _buildStatusMap(list);
        resetRoster(list, map, null, leave);
        await writeCache(key, list, map, null, attendanceMap.length);
      } catch (_) {
        // Never leave the previous batch's roster under the newly selected one: saving it posts students
        // who are not enrolled here (API 400 "Some students are not actively enrolled"). A cache hit for
        // this exact batch+date is the one roster we may keep.
        if (mounted() && !rosterMatchesKey) {
          resetRoster(const [], const {}, null);
          serverRows.value = 0;
        }
      } finally {
        if (mounted()) loading.value = false;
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
      if (openDate != null) selectedDate.value = openDate;
      return null;
    }, [openDate]);
    useEffect(() {
      if (selectedBatch.value.isNotEmpty && selectedDate.value.isNotEmpty) fetchStudentsAndAttendance();
      return null;
    }, [selectedBatch.value, selectedDate.value, fetchStudentsAndAttendance]);
    useEffect(() {
      if (preset != 'present' || presetApplied.value || students.value.isEmpty || selectedBatch.value != batchId) return null;
      presetApplied.value = true;
      students.value = students.value.map((s) => onLeave.value.contains(s.id) ? s : s.withStatus(AttendanceStatus.present)).toList();
      mode.value = MarkMode.allPresent;
      toast.info('Everyone marked present. Tap absentees, then save.');
      return null;
    }, [students.value.length, preset, batchId, selectedBatch.value]);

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
    final unsavedStudentIds = useMemoized(() => students.value.where((s) => initialStatusByStudent.value[s.id] != s.markKey).map((s) => s.id).toList(), [initialStatusByStudent.value, students.value]);
    final unsavedStudentSet = useMemoized(() => unsavedStudentIds.toSet(), [unsavedStudentIds]);
    final allVisibleStudentsSelected = filteredStudentIds.isNotEmpty && filteredStudentIds.every(selectedStudentSet.contains);
    final selectedVisibleCount = filteredStudentIds.where(selectedStudentSet.contains).length;
    final hasUnsavedChanges = unsavedStudentIds.isNotEmpty;
    final canSave = hasUnsavedChanges || syncFailure.value || (students.value.isNotEmpty && serverRows.value == 0 && !pendingSync.value);
    final counts = useMemoized(() {
      var present = 0, late = 0, absent = 0;
      for (final s in students.value) {
        switch (s.status) {
          case AttendanceStatus.present:
            present++;
          case AttendanceStatus.late:
            late++;
          case AttendanceStatus.absent:
            absent++;
        }
      }
      return (present: present, late: late, absent: absent);
    }, [students.value]);
    final presentCount = counts.present, lateCount = counts.late, absentCount = counts.absent;
    // The server notifies families of late arrivals on save; say so only while this sheet has an unsaved late mark.
    final lateUnsaved = lateCount > 0 && students.value.any((s) => s.status == AttendanceStatus.late && unsavedStudentSet.contains(s.id));

    void setStudent(String id, AttendanceStudent Function(AttendanceStudent s) fn) => students.value = [for (final s in students.value) s.id == id ? fn(s) : s];

    /// Late asks for the time (10 min / 30 min / 1 hr / 2 hr / custom); present and absent apply at once.
    Future<void> updateAttendance(String id, AttendanceStatus status) async {
      if (status != AttendanceStatus.late) {
        haptics.selection();
        setStudent(id, (s) => s.withStatus(status));
        return;
      }
      final cur = students.value.where((s) => s.id == id).firstOrNull;
      if (cur == null) return;
      final picked = await showLateMinutesSheet(context, studentName: cur.displayName, current: cur.lateMinutes);
      if (picked == null || !mounted()) return;
      // "Late, no time" must clear an earlier time, so build the row explicitly rather than through withStatus.
      setStudent(id, (s) => AttendanceStudent(id: s.id, fullName: s.fullName, email: s.email, status: AttendanceStatus.late, phone: s.phone, lateMinutes: picked.minutes, note: s.note));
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
      // Approved leave stays absent under bulk present/late; only an explicit selection overrides it.
      final set = ids.toSet();
      if (status != AttendanceStatus.absent && target != 'selected') set.removeAll(onLeave.value);
      students.value = students.value.map((s) => set.contains(s.id) ? s.withStatus(status) : s).toList();
      toast.success('Marked ${set.length} $target student${set.length == 1 ? '' : 's'} as ${status.name}');
    }

    /// Starts the sheet over in [m]: "All present except…" marks everyone present (approved leave keeps its status),
    /// "Select present" marks everyone absent; a row tap then toggles present/absent and the tutor saves once.
    /// Asks first when that would replace marks already made.
    Future<void> setMode(MarkMode m) async {
      if (students.value.isEmpty || m == mode.value) return;
      if (hasUnsavedChanges) {
        final ok = await confirm(
          context,
          'This replaces the marks you have made on this sheet so far.',
          title: m == MarkMode.allPresent ? 'Mark everyone present?' : 'Start everyone absent?',
          confirmLabel: 'Continue',
        );
        if (!ok || !mounted()) return;
      }
      haptics.lightClick();
      students.value = [
        for (final s in students.value)
          m == MarkMode.selectPresent
              ? s.withStatus(AttendanceStatus.absent)
              : onLeave.value.contains(s.id)
              ? s
              : s.withStatus(AttendanceStatus.present),
      ];
      mode.value = m;
    }

    void toggleQuick(String id) {
      haptics.selection();
      students.value = students.value.map((s) => s.id == id ? s.withStatus(s.status == AttendanceStatus.absent ? AttendanceStatus.present : AttendanceStatus.absent) : s).toList();
    }

    void discardChanges() {
      if (unsavedStudentIds.isEmpty) return;
      students.value = students.value.map((s) => s.withMarkKey(initialStatusByStudent.value[s.id] ?? s.markKey)).toList();
      mode.value = null;
      toast.success('Unsaved changes discarded');
    }

    /// Prefills the sheet from the last saved class of this batch. Marks stay unsaved until the tutor saves.
    Future<void> copyLastClass() async {
      if (copying.value || students.value.isEmpty) return;
      if (hasUnsavedChanges) {
        final ok = await confirm(context, 'This replaces the marks you have made on this sheet so far.', title: 'Copy from last class?', confirmLabel: 'Copy');
        if (!ok || !mounted()) return;
      }
      final batch = selectedBatch.value, date = selectedDate.value;
      copying.value = true;
      try {
        final last = await _lastRegister(batch, date);
        // The tutor moved to another sheet while this one was loading.
        if (!mounted() || batch != selectedBatch.value || date != selectedDate.value) return;
        if (last == null || last.rows.isEmpty) {
          toast.info('No earlier class saved for this batch');
          return;
        }
        students.value = copyFromLastClass(students.value, last.rows, onLeave.value);
        mode.value = null;
        haptics.lightClick();
        toast.success('Copied from ${formatDisplayDateIST(last.date, 'EEE, d MMM')}', 'Review the marks, then save.');
      } catch (e) {
        toast.error(errorMessage(e, 'Could not load the last class'));
      } finally {
        if (mounted()) copying.value = false;
      }
    }

    // Absentee alert: after saving today's sheet, offer 1-tap WhatsApp / push to each absent student's family (once per student per day).
    final alertKey = 'absent-alerts:${selectedBatch.value}:${selectedDate.value}';
    final batchName = batches.value.where((b) => b.id == selectedBatch.value).firstOrNull?.name;

    Future<void> promptAbsentees(List<AttendanceStudent> list) async {
      if (selectedDate.value != today) return;
      final done = (await Storage.getJSON<List<dynamic>>(alertKey, const [])).map((e) => e.toString()).toSet();
      final absentees = list.where((s) => s.status == AttendanceStatus.absent && !done.contains(s.id) && !onLeave.value.contains(s.id)).toList();
      if (absentees.isEmpty || !mounted()) return;
      await showAppSheet<void>(
        context,
        scroll: false,
        title: 'Notify ${absentees.length} absentee famil${absentees.length == 1 ? 'y' : 'ies'}?',
        subtitle: 'Parents get an instant alert. Skip if the absence was already informed.',
        builder: (_) => _AbsentAlertSheet(absentees: absentees, alertKey: alertKey, date: selectedDate.value, batchName: batchName ?? 'class'),
      );
    }

    Future<QrBatch?> pickQrBatch(List<QrBatch> options) => showAppSheet<QrBatch>(
      context,
      title: 'Which batch are you taking?',
      subtitle: 'This QR is for the whole centre.',
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final b in options)
            ListRow(title: b.name, left: Icon(LucideIcons.users, size: 18, color: c.mutedForeground), onTap: () => Navigator.of(ctx).pop(b)),
        ],
      ),
    );

    /// Printed class QR → verify with the server (it logs the check-in) → open that batch for today. Offline, the
    /// payload decides which batch opens and the server checks the code when the save syncs.
    Future<void> scanClassQr() async {
      if (verifying.value) return;
      if (!await ensurePermission(context, PermissionKind.camera)) {
        toast.info('Camera not available', 'Mark attendance manually on the roster.');
        return;
      }
      if (!context.mounted) return;
      final qr = await Navigator.of(context).push<ClassQr>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const ClassQrScannerPage()));
      if (qr == null || !mounted()) return;
      verifying.value = true;
      try {
        ClassQrCheck? check;
        try {
          if (await isOnlineNow()) check = await verifyClassQr(qr);
        } catch (e) {
          if (!isNetworkError(e)) rethrow;
        }
        if (!mounted()) return;
        final options = check?.batches ?? [for (final b in batches.value) if (qr.batchId == null || b.id == qr.batchId) (id: b.id, name: b.name)];
        if (options.isEmpty) {
          haptics.errorPattern();
          toast.error(qr.batchId == null ? 'No active batches to open' : 'This QR is for a batch you do not teach');
          return;
        }
        final target = options.length == 1 ? options.first : await pickQrBatch(options);
        if (target == null || !mounted()) return;
        final batchFor = check != null ? check.batchId : qr.batchId;
        final label = check?.label?.trim() ?? '';
        scan.value = ScannedClassQr(qr: qr, batchId: batchFor, date: today, label: label.isNotEmpty ? label : (batchFor == null ? 'Whole centre' : target.name), verified: check != null);
        if (!batches.value.any((b) => b.id == target.id)) {
          invalidateMyBatches(); // linked after this screen loaded its list
          await fetchTutorBatches();
          if (!mounted()) return;
        }
        // Same batch + today already open: nothing reloads, marks made before the scan stay.
        selectedDate.value = today;
        selectedBatch.value = target.id;
        haptics.successPattern();
      } catch (e) {
        haptics.errorPattern();
        toast.error(errorMessage(e, 'Could not check this QR code'));
      } finally {
        if (mounted()) verifying.value = false;
      }
    }

    Future<void> saveAttendance() async {
      if (selectedBatch.value.isEmpty || students.value.isEmpty) {
        toast.error('Select a batch with enrolled students');
        return;
      }
      if (saving.value) return;
      // The server rejects future dates; catch a picker/clock mismatch before queueing a doomed save.
      if (selectedDate.value.compareTo(getTodayIST()) > 0) {
        toast.error('Attendance cannot be marked for a future date');
        return;
      }
      saving.value = true;
      final scanned = scan.value;
      final classQr = scanned != null && scanned.covers(selectedBatch.value, selectedDate.value) ? scanned.qr : null;
      try {
        final list = students.value;
        // The leave note travels only through save-sheet (batch-assignment checked). The route drops it until it
        // persists entries[].note -> attendance.notes; there is no direct client write to attendance.
        final payload = {
          'batchId': selectedBatch.value,
          'date': selectedDate.value,
          'entries': [for (final s in list) attendanceEntry(s, onLeave: onLeave.value.contains(s.id), leaveNote: _leaveNote)],
          // Travels inside the queued body too: an offline scan is checked by the server when the save syncs.
          if (classQr != null) 'classQr': classQr.toJson(),
        };
        final batchLabel = batchName ?? 'batch';
        final r = await sendOrQueue<_Row?>(
          '/api/tutor/attendance/save-sheet',
          payload,
          QueueMeta(kind: 'attendance-save', clientId: '${selectedBatch.value}:${selectedDate.value}', label: 'Attendance: $batchLabel · ${list.length} students · ${selectedDate.value}'),
        );
        if (!mounted()) return;
        final nextMap = _buildStatusMap(list);
        if (r.queued) {
          final now = DateTime.now().toUtc().toIso8601String();
          initialStatusByStudent.value = nextMap;
          lastSavedAt.value = now;
          pendingSync.value = true;
          syncFailure.value = false;
          mode.value = null;
          toast.info('You are offline. Attendance queued for sync.');
          await writeCache(cacheKey, list, nextMap, now, serverRows.value, pending: true);
          return;
        }
        final summary = r.result?['summary'] is Map ? r.result!['summary'] as Map : const {};
        final savedAt = (summary['savedAt'] as String?) ?? DateTime.now().toUtc().toIso8601String();
        initialStatusByStudent.value = nextMap;
        lastSavedAt.value = savedAt;
        pendingSync.value = false;
        syncFailure.value = false;
        serverRows.value = list.length;
        mode.value = null;
        await writeCache(cacheKey, list, nextMap, savedAt, list.length);
        haptics.successPattern();
        toast.success('Attendance saved (${summary['changedRows'] ?? 0} updated, ${summary['unchangedRows'] ?? 0} unchanged)');
        promptAbsentees(list);
      } catch (error) {
        haptics.errorPattern();
        // Server's own reason, e.g. "Scan the class QR code to take attendance" when the centre requires a scan.
        toast.error(errorMessage(error, 'Failed to save attendance'));
        if (mounted()) {
          syncFailure.value = true;
          // A rejected code (renewed or deactivated by the admin) is dropped so the card asks for a fresh scan.
          if (classQr != null && error is ApiError && error.status == 403) scan.value = null;
        }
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
          // lastError carries the server's reason (e.g. a class QR that was renewed while the save waited offline).
          toast.error('Attendance sync failed. Please review and save again.', entry.lastError);
        }
      });
    }, [selectedBatch.value, selectedDate.value]);

    Future<void> onRefresh() async {
      await fetchTutorBatches();
      if (selectedBatch.value.isNotEmpty) await fetchStudentsAndAttendance();
    }

    final showRoster = selectedBatch.value.isNotEmpty && students.value.isNotEmpty;
    final qrForSheet = scan.value != null && scan.value!.covers(selectedBatch.value, selectedDate.value) ? scan.value : null;
    // The sticky bar grows with the user's text scale; keep the scroll inset in step so the last row stays reachable.
    final saveBarHeight = 96.0 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6);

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
              title: isAdmin ? 'No active batches' : 'No batches assigned yet',
              description: isAdmin ? 'Create or reactivate a batch to take attendance.' : 'Ask an admin to link you to a batch first.',
              icon: Icon(LucideIcons.users, size: 26, color: c.mutedForeground),
            )
          else ...[
            ClassQrCard(scan: qrForSheet, busy: verifying.value, onScan: scanClassQr),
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
                    onChanged: (v) => selectedBatch.value = v,
                  ),
                  DateField(label: 'Select Date', value: selectedDate.value, onChanged: (v) => selectedDate.value = v, maximumDate: DateTime.now()),
                  // Any past register can be opened and corrected; future dates stay closed (picker max = today).
                  Wrap(
                    spacing: Spacing.sm,
                    runSpacing: Spacing.sm,
                    children: [
                      AppChip(label: 'Today', outline: true, selected: selectedDate.value == today, onTap: () => selectedDate.value = today),
                      AppChip(label: 'Yesterday', outline: true, selected: selectedDate.value == yesterday, onTap: () => selectedDate.value = yesterday),
                    ],
                  ),
                  if (selectedDate.value != today)
                    Container(
                      padding: const EdgeInsets.all(Spacing.sm),
                      decoration: BoxDecoration(
                        color: isDark ? const Color.fromRGBO(245, 158, 11, 0.12) : Palette.amber[50],
                        border: Border.all(color: isDark ? const Color.fromRGBO(245, 158, 11, 0.35) : Palette.amber[200]!),
                        borderRadius: BorderRadius.circular(Radii.md),
                      ),
                      child: Row(
                        spacing: Spacing.sm,
                        children: [
                          Icon(LucideIcons.history, size: 16, color: Palette.amber[600]),
                          Expanded(
                            child: AppText(
                              'Editing the register for ${formatDisplayDateIST(selectedDate.value, 'EEE, d MMM y')}. Only changes you save are updated.',
                              variant: TextVariant.small,
                              color: isDark ? Palette.amber[400] : Palette.amber[700],
                            ),
                          ),
                        ],
                      ),
                    ),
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
            if (showRoster) AttendanceModeSwitch(mode: mode.value, onLeaveCount: onLeave.value.length, onChanged: setMode),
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
            if (showRoster && lateUnsaved)
              Row(
                spacing: 6,
                children: [
                  Icon(LucideIcons.bellRing, size: 14, color: c.mutedForeground),
                  const Expanded(child: AppText('Family will be notified of late arrivals', variant: TextVariant.small, tone: TextTone.muted)),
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
                        Expanded(child: AppText('Students (${filteredStudents.length})', variant: TextVariant.heading, maxLines: 1)),
                        AppIconButton(
                          label: 'Monthly register',
                          onPressed: () => context.push(Uri(path: '${isAdmin ? '/admin' : '/tutor'}/attendance-register', queryParameters: {'batchId': selectedBatch.value}).toString()),
                          icon: Icon(LucideIcons.table, size: 18, color: c.foreground),
                        ),
                        if (serverRows.value > 0)
                          AppButton(
                            title: 'History',
                            variant: ButtonVariant.ghost,
                            size: ButtonSize.sm,
                            onPressed: () => showAttendanceHistorySheet(
                              context,
                              batchId: selectedBatch.value,
                              date: selectedDate.value,
                              batchName: batchName ?? 'Batch',
                              names: {for (final s in students.value) s.id: s.displayName},
                            ),
                            icon: Icon(LucideIcons.rotateCcwClock, size: 14, color: c.foreground),
                          ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: Spacing.md),
                      child: Wrap(
                        spacing: Spacing.sm,
                        runSpacing: Spacing.sm,
                        children: [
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
                            title: 'Copy from last class',
                            variant: ButtonVariant.outline,
                            size: ButtonSize.sm,
                            onPressed: copyLastClass,
                            loading: copying.value,
                            disabled: students.value.isEmpty || loading.value,
                            icon: Icon(LucideIcons.copy, size: 14, color: c.foreground),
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
                              rowCache(s.id, [s, selectedStudentSet.contains(s.id), unsavedStudentSet.contains(s.id), isDark, c, onLeave.value.contains(s.id), mode.value != null], () => AttendanceRosterRow(
                                key: ValueKey(s.id),
                                student: s,
                                isSelected: selectedStudentSet.contains(s.id),
                                isUnsaved: unsavedStudentSet.contains(s.id),
                                isDark: isDark,
                                c: c,
                                onToggleSelect: () => toggleStudentSelection(s.id),
                                onStatus: (status) => updateAttendance(s.id, status),
                                onLeave: onLeave.value.contains(s.id),
                                onTapBody: mode.value != null ? () => toggleQuick(s.id) : null,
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

      return Scaffold(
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
                  child: Row(
                    spacing: Spacing.md,
                    children: [
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: Spacing.sm,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Icon(
                                syncFailure.value
                                    ? LucideIcons.triangleAlert
                                    : hasUnsavedChanges
                                    ? LucideIcons.circleAlert
                                    : pendingSync.value
                                    ? LucideIcons.cloudOff
                                    : LucideIcons.circleCheck,
                                size: 16,
                                color: syncFailure.value ? Palette.red[500] : (hasUnsavedChanges || pendingSync.value ? Palette.amber[500] : Palette.emerald[500]),
                              ),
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
                                        : pendingSync.value
                                        ? 'Saved on this phone · waiting to sync'
                                        : 'All changes are saved',
                                    variant: TextVariant.label,
                                  ),
                                  AppText(_formatSavedAt(lastSavedAt.value, pendingSync.value, syncFailure.value), variant: TextVariant.small, tone: TextTone.muted),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      Row(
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
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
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
    /// Approved leave covers the selected date.
    final bool onLeave;
    /// Quick mode: tapping the name toggles present/absent.
    final VoidCallback? onTapBody;
    const AttendanceRosterRow({
      super.key,
      required this.student,
      required this.isSelected,
      required this.isUnsaved,
      required this.isDark,
      required this.c,
      required this.onToggleSelect,
      required this.onStatus,
      this.onLeave = false,
      this.onTapBody,
    });

    Widget _statusBtn(AttendanceStatus status, IconData icon) {
      final active = student.status == status;
      return Semantics(
        button: true,
        selected: active,
        label: status == AttendanceStatus.late ? 'Mark ${student.displayName} late, pick minutes' : 'Mark ${student.displayName} ${status.name}',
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

    Widget _tapBody(Widget child) => onTapBody == null
        ? child
        : Semantics(
            button: true,
            label: 'Mark ${student.displayName} ${student.status == AttendanceStatus.absent ? 'present' : 'absent'}',
            child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTapBody, child: child),
          );

    @override
    Widget build(BuildContext context) {
      final s = student;
      final tone = _statusTone(s.status);
      return RepaintBoundary(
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
                child: _tapBody(Column(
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
                              s.status == AttendanceStatus.late && s.lateMinutes != null ? 'LATE · ${formatLateMinutes(s.lateMinutes!).toUpperCase()}' : s.status.name.toUpperCase(),
                              style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.5, color: isDark ? tone.solid : tone.fg),
                            ),
                          ),
                          if (onLeave)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(139, 92, 246, 0.2) : Palette.violet[50], borderRadius: BorderRadius.circular(Radii.full)),
                              child: Text(
                                'ON LEAVE',
                                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.5, color: isDark ? const Color(0xffc4b5fd) : Palette.violet[600]),
                              ),
                            ),
                          if (isUnsaved) AppText('Unsaved', variant: TextVariant.small, color: Palette.indigo[500]),
                        ],
                      ),
                    ),
                    // Stored register note (the leave note already shows as the chip above).
                    if ((s.note ?? '').isNotEmpty && !(onLeave && s.note == _leaveNote))
                      Padding(padding: const EdgeInsets.only(top: 2), child: AppText(s.note!, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1)),
                  ],
                )),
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

    String absenceText(AttendanceStudent s) {
      final day = DateFormat('d MMM y').format(DateTime.parse('${date}T12:00:00'));
      return 'Dear Parent, ${(s.fullName ?? '').isNotEmpty ? s.fullName : 'your ward'} was marked absent today ($day) for $batchName at SVR Tuition. Please reach out if this is unexpected.';
    }

    Future<void> markAlerted(List<String> ids) async {
      final done = (await Storage.getJSON<List<dynamic>>(alertKey, const [])).map((e) => e.toString());
      await Storage.setJSON(alertKey, {...done, ...ids}.toList());
      if (!context.mounted) return;
      final next = list.value.where((s) => !ids.contains(s.id)).toList();
      if (next.isEmpty) {
        Navigator.of(context).pop();
      } else {
        list.value = next;
      }
    }

    Future<void> whatsappFamily(AttendanceStudent s) async {
      if (await openWhatsApp(s.phone, absenceText(s))) {
        await markAlerted([s.id]);
      } else {
        toast.error('No parent phone number on this profile');
      }
    }

    Future<void> pushAllFamilies() async {
      final targets = list.value;
      alerting.value = true;
      final sent = <String>[];
      var lastError = '';
      // A 40-student batch was 40 sequential round trips; a few in flight at once, bounded by the device budget.
      final results = await runPool(targets, downloadConcurrency, (s, _) => api<Object?>('/api/notifications/send', body: {'title': 'Absence alert', 'message': absenceText(s), 'recipients': 'family:${s.id}', 'type': 'class', 'priority': 'high', 'link': '/student/attendance'}));
      for (var i = 0; i < targets.length; i++) {
        switch (results[i]) {
          case Fulfilled():
            sent.add(targets[i].id);
          case Rejected(:final reason):
            lastError = errorMessage(reason, 'Request failed');
        }
      }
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
                    title: alerting.value ? 'Sending...' : 'Push alert to all',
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
