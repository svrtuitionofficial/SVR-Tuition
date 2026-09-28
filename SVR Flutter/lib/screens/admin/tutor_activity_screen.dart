import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_debounced.dart';
import '../../hooks/use_layout.dart';
import '../../lib/csv_export.dart' show fetchAllPages;
import '../../lib/date_utils.dart' show formatRelativeTime, getDaysAgoIST, getEndOfMonthIST, getISTDateParts, getTodayIST, monthNames;
import '../../lib/isolates.dart';
import '../../lib/whatsapp.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'attendance_insights_screen.dart' show VerificationBar;
import 'components/admin_data.dart';
import 'components/admin_list.dart';

typedef ActivityRow = Map<String, dynamic>;
typedef ActivityMonth = ({int month, int year});

/// One of a tutor's batches in the month.
class TutorBatchActivity {
  final String id, name;
  final int students;

  /// Days this batch had a register saved (by anyone).
  final int sheets;

  /// Class days without a register. A class day = a day the centre took attendance on a weekday this batch
  /// met at least once in the month.
  final int missedDays;
  final int toGrade;
  final int openDoubts;
  const TutorBatchActivity({
    required this.id,
    required this.name,
    required this.students,
    required this.sheets,
    required this.missedDays,
    required this.toGrade,
    required this.openDoubts,
  });

  factory TutorBatchActivity.fromJson(Map j) => TutorBatchActivity(
    id: '${j['id'] ?? ''}',
    name: '${j['name'] ?? 'Batch'}',
    students: _n(j['students']),
    sheets: _n(j['sheets']),
    missedDays: _n(j['missedDays']),
    toGrade: _n(j['toGrade']),
    openDoubts: _n(j['openDoubts']),
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'students': students,
    'sheets': sheets,
    'missedDays': missedDays,
    'toGrade': toGrade,
    'openDoubts': openDoubts,
  };
}

/// One tutor's month. Null figures = that source is not available (table not migrated / not readable).
class TutorActivity {
  final String id, name, email;
  final String? phone;
  final bool active;
  final List<TutorBatchActivity> batches;

  /// Distinct active students across the tutor's batches.
  final int students;

  /// Registers this tutor saved (a batch on a day counts once).
  final int sheets;
  final int? qrSaves, manualSaves;
  final int homework, tests;
  final int? doubtsAnswered;

  /// Latest attendance save or grading in the month (ISO timestamp).
  final String? lastActive;
  const TutorActivity({
    required this.id,
    required this.name,
    required this.email,
    required this.phone,
    required this.active,
    required this.batches,
    required this.students,
    required this.sheets,
    required this.qrSaves,
    required this.manualSaves,
    required this.homework,
    required this.tests,
    required this.doubtsAnswered,
    required this.lastActive,
  });

  int get missedDays => batches.fold(0, (a, b) => a + b.missedDays);
  int get toGrade => batches.fold(0, (a, b) => a + b.toGrade);
  int get openDoubts => batches.fold(0, (a, b) => a + b.openDoubts);

  /// Batches with students but not one register in the month.
  int get idleBatches => batches.where((b) => b.sheets == 0 && b.students > 0).length;

  /// Something the admin should look at: registers missing, a grading backlog, or doubts left open.
  bool get needsAttention => missedDays > 0 || idleBatches > 0 || toGrade >= 10 || openDoubts >= 5;

  factory TutorActivity.fromJson(Map j) => TutorActivity(
    id: '${j['id'] ?? ''}',
    name: '${j['name'] ?? ''}',
    email: '${j['email'] ?? ''}',
    phone: j['phone'] as String?,
    active: j['active'] != false,
    batches: [for (final b in (j['batches'] as List?) ?? const []) TutorBatchActivity.fromJson(b as Map)],
    students: _n(j['students']),
    sheets: _n(j['sheets']),
    qrSaves: (j['qrSaves'] as num?)?.toInt(),
    manualSaves: (j['manualSaves'] as num?)?.toInt(),
    homework: _n(j['homework']),
    tests: _n(j['tests']),
    doubtsAnswered: (j['doubtsAnswered'] as num?)?.toInt(),
    lastActive: j['lastActive'] as String?,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'email': email,
    'phone': phone,
    'active': active,
    'batches': [for (final b in batches) b.toJson()],
    'students': students,
    'sheets': sheets,
    'qrSaves': qrSaves,
    'manualSaves': manualSaves,
    'homework': homework,
    'tests': tests,
    'doubtsAnswered': doubtsAnswered,
    'lastActive': lastActive,
  };
}

int _n(Object? v) => (v as num?)?.toInt() ?? 0;

/// Pure fold of the month's rows into one record per tutor (runs in an isolate for big months).
/// [created] rows are `{kind: 'homework' | 'test', by}`, [graded] rows `{by, at}`; [pendingBatchIds] and
/// [openDoubtBatchIds] hold one batch id per ungraded submission / open doubt.
List<TutorActivity> aggregateTutorActivity({
  required List<ActivityRow> tutors,
  required List<ActivityRow> batchTutors,
  required List<ActivityRow> batches,
  required List<ActivityRow> enrollments,
  required List<ActivityRow> attendance,
  required List<ActivityRow>? checkins,
  required List<ActivityRow> created,
  required List<String> pendingBatchIds,
  required List<ActivityRow> graded,
  required List<ActivityRow>? replies,
  required List<String>? openDoubtBatchIds,
  required String today,
}) {
  final batchName = {for (final b in batches) '${b['id']}': '${b['name'] ?? 'Batch'}'};
  final studentsOf = <String, Set<String>>{};
  for (final e in enrollments) {
    final b = e['batch_id'], s = e['student_id'];
    if (b is String && s is String) (studentsOf[b] ??= {}).add(s);
  }

  final daysOf = <String, Set<String>>{}; // batch → days with a register
  final centreDays = <String>{};
  final savedBy = <String, Set<String>>{}; // tutor → 'batch|day'
  final last = <String, String>{};
  void seen(Object? who, Object? at) {
    if (who is String && at is String && at.compareTo(last[who] ?? '') > 0) last[who] = at;
  }

  for (final a in attendance) {
    final b = a['batch_id'], d = a['date'];
    if (b is! String || d is! String || d.compareTo(today) > 0) continue;
    centreDays.add(d);
    (daysOf[b] ??= {}).add(d);
    final by = a['marked_by'];
    if (by is String) {
      (savedBy[by] ??= {}).add('$b|$d');
      seen(by, a['created_at']);
    }
  }
  for (final g in graded) {
    seen(g['by'], g['at']);
  }

  // ponytail: class days are inferred (weekdays the batch met at least once this month × days the centre took
  // attendance); read batches.schedule instead once every batch has one.
  final weekday = {for (final d in centreDays) d: DateTime.tryParse(d)?.weekday ?? 0};
  int missed(String batch) {
    final days = daysOf[batch];
    if (days == null || days.isEmpty) return 0;
    final meets = {for (final d in days) weekday[d]};
    return centreDays.where((d) => !days.contains(d) && meets.contains(weekday[d])).length;
  }

  Map<String, int> tally(Iterable<Object?> keys) {
    final out = <String, int>{};
    for (final k in keys) {
      if (k is String) out[k] = (out[k] ?? 0) + 1;
    }
    return out;
  }

  final pending = tally(pendingBatchIds);
  final open = openDoubtBatchIds == null ? null : tally(openDoubtBatchIds);
  final homework = tally(created.where((c) => c['kind'] == 'homework').map((c) => c['by']));
  final tests = tally(created.where((c) => c['kind'] == 'test').map((c) => c['by']));
  final qr = checkins == null ? null : tally(checkins.where((c) => c['source'] == 'save').map((c) => c['tutor_id']));
  final manual = checkins == null ? null : tally(checkins.where((c) => c['source'] == 'manual').map((c) => c['tutor_id']));
  final answered = <String, Set<String>>{};
  for (final r in replies ?? const <ActivityRow>[]) {
    final by = r['sender_id'], d = r['doubt_id'];
    if (by is String && d is String) (answered[by] ??= {}).add(d);
  }
  final batchesOf = <String, List<String>>{};
  for (final l in batchTutors) {
    final t = l['tutor_id'], b = l['batch_id'];
    if (t is String && b is String && batchName.containsKey(b)) (batchesOf[t] ??= []).add(b);
  }

  final out = [
    for (final t in tutors)
      () {
        final id = '${t['id']}';
        final mine = [...?batchesOf[id]]..sort((a, b) => batchName[a]!.toLowerCase().compareTo(batchName[b]!.toLowerCase()));
        final name = '${t['full_name'] ?? ''}'.trim();
        return TutorActivity(
          id: id,
          name: name.isNotEmpty ? name : '${t['email'] ?? 'Tutor'}',
          email: '${t['email'] ?? ''}',
          phone: t['phone'] as String?,
          active: t['is_active'] != false,
          batches: [
            for (final b in mine)
              TutorBatchActivity(
                id: b,
                name: batchName[b]!,
                students: studentsOf[b]?.length ?? 0,
                sheets: daysOf[b]?.length ?? 0,
                missedDays: missed(b),
                toGrade: pending[b] ?? 0,
                openDoubts: open?[b] ?? 0,
              ),
          ],
          students: {for (final b in mine) ...?studentsOf[b]}.length,
          sheets: savedBy[id]?.length ?? 0,
          qrSaves: qr == null ? null : qr[id] ?? 0,
          manualSaves: manual == null ? null : manual[id] ?? 0,
          homework: homework[id] ?? 0,
          tests: tests[id] ?? 0,
          doubtsAnswered: replies == null ? null : answered[id]?.length ?? 0,
          lastActive: last[id],
        );
      }(),
  ];
  // Whoever needs a look first, then working tutors before deactivated ones, then by name.
  int rank(TutorActivity t) => !t.active ? 2 : (t.needsAttention ? 0 : 1);
  return out..sort((a, b) => rank(a) != rank(b) ? rank(a).compareTo(rank(b)) : a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

List<ActivityMonth> recentActivityMonths([int count = 6]) {
  final now = getISTDateParts(DateTime.now());
  return [for (var i = 0; i < count; i++) (month: (now.month - i - 1) % 12 + 1, year: now.year - ((i - now.month + 12) ~/ 12))];
}

String? _embeddedBatch(ActivityRow row, String key) {
  final v = row[key];
  final m = v is List ? (v.isEmpty ? null : v.first) : v;
  return m is Map ? m['batch_id'] as String? : null;
}

/// One parallel round of narrow, bounded queries for [m] (IST month), folded off the UI thread. The optional
/// sources (check-ins, quizzes, doubts, …) read as "not available" instead of failing the screen.
Future<List<TutorActivity>> loadTutorActivity(ActivityMonth m) async {
  String ym(int y, int mo) => '$y-${mo.toString().padLeft(2, '0')}';
  final start = '${ym(m.year, m.month)}-01';
  final end = getEndOfMonthIST(DateTime.utc(m.year, m.month, 15));
  final from = '${start}T00:00:00+05:30';
  final to = '${m.month == 12 ? ym(m.year + 1, 1) : ym(m.year, m.month + 1)}-01T00:00:00+05:30';
  // The grading backlog is "now", not the chosen month: what is still waiting from the last 120 days.
  final backlogSince = '${getDaysAgoIST(120)}T00:00:00+05:30';

  Future<List<ActivityRow>?> createdIn(String table, String by) =>
      optional(supabase.from(table).select(by).gte('created_at', from).lt('created_at', to).limit(5000));
  Future<List<ActivityRow>?> gradedIn(String table, String at) => optional(supabase.from(table).select('graded_by, $at').gte(at, from).lt(at, to).limit(5000));
  Future<List<ActivityRow>?> ungraded(String table, String embed) =>
      optional(supabase.from(table).select('id, $embed').or('grade.is.null,grade.eq.').gte('submitted_at', backlogSince).limit(5000));

  final r = await Future.wait<Object?>([
    supabase.from('profiles').select('id, full_name, email, phone, is_active').eq('role', 'tutor').order('full_name').order('id').limit(500),
    supabase.from('batch_tutors').select('batch_id, tutor_id').limit(5000),
    supabase.from('batches').select('id, name').eq('is_active', true).order('name').limit(1000),
    fetchAllPages((f, t) => supabase.from('enrollments').select('batch_id, student_id').eq('is_active', true).order('id').range(f, t), cap: 20000),
    // PostgREST answers at most 1000 rows per request: page through the month (bounded to 30k marks).
    fetchAllPages(
      cap: 30000,
      (f, t) => supabase.from('attendance').select('batch_id, date, marked_by, created_at').gte('date', start).lte('date', end).order('id').range(f, t),
    ),
    optional(
      supabase
          .from('attendance_checkins')
          .select('tutor_id, source')
          .gte('checkin_date', start)
          .lte('checkin_date', end)
          .inFilter('source', ['save', 'manual'])
          .limit(5000),
    ),
    createdIn('homework', 'created_by'),
    createdIn('test_papers', 'uploaded_by'),
    createdIn('exams', 'created_by'),
    createdIn('quizzes', 'created_by'),
    ungraded('homework_submissions', 'parent:homework_id(batch_id)'),
    ungraded('test_submissions', 'parent:test_paper_id(batch_id)'),
    gradedIn('homework_submissions', 'graded_at'),
    gradedIn('test_submissions', 'graded_at'),
    gradedIn('marks', 'updated_at'),
    optional(supabase.from('doubt_replies').select('sender_id, doubt_id').gte('created_at', from).lt('created_at', to).limit(5000)),
    optional(supabase.from('doubts').select('batch_id').eq('status', 'open').limit(5000)),
  ]);
  List<ActivityRow> rows(int i) => (r[i] as List<ActivityRow>?) ?? const [];

  final attendance = rows(4);
  final created = <ActivityRow>[
    for (final h in rows(6)) {'kind': 'homework', 'by': h['created_by']},
    for (final t in rows(7)) {'kind': 'test', 'by': t['uploaded_by']},
    for (final t in [...rows(8), ...rows(9)]) {'kind': 'test', 'by': t['created_by']},
  ];
  final pending = [
    for (final s in [...rows(10), ...rows(11)]) ?_embeddedBatch(s, 'parent'),
  ];
  final graded = <ActivityRow>[
    for (final g in [...rows(12), ...rows(13)]) {'by': g['graded_by'], 'at': g['graded_at']},
    for (final g in rows(14)) {'by': g['graded_by'], 'at': g['updated_at']},
  ];
  final tutors = rows(0), links = rows(1), batches = rows(2), enrollments = rows(3);
  final checkins = r[5] as List<ActivityRow>?, replies = r[15] as List<ActivityRow>?;
  final openDoubts = (r[16] as List<ActivityRow>?)?.map((d) => '${d['batch_id']}').toList();
  final today = getTodayIST();
  return runHeavy(
    () => aggregateTutorActivity(
      tutors: tutors,
      batchTutors: links,
      batches: batches,
      enrollments: enrollments,
      attendance: attendance,
      checkins: checkins,
      created: created,
      pendingBatchIds: pending,
      graded: graded,
      replies: replies,
      openDoubtBatchIds: openDoubts,
      today: today,
    ),
    size: (attendance.length + enrollments.length) * 64,
  );
}

/// What every tutor did in a month: registers saved and missed, QR-verified vs manual saves, homework and
/// tests set, the grading backlog and doubts. Route: /admin/tutor-activity.
class AdminTutorActivityScreen extends HookConsumerWidget {
  const AdminTutorActivityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final layout = useLayout();
    final months = useMemoized(recentActivityMonths);
    final month = useState<ActivityMonth>(months.first);
    final onlyFlagged = useState(false);
    final searchCtl = useTextEditingController();
    final search = useDebouncedText(searchCtl).trim().toLowerCase();
    final monthLabel = monthNames[month.value.month - 1];

    final q = useAsyncData<List<TutorActivity>>(
      () => loadTutorActivity(month.value),
      cacheKey: 'admin-tutor-activity:${month.value.year}-${month.value.month}',
      keys: [month.value],
      decode: (j) => [for (final t in j as List) TutorActivity.fromJson(t as Map)],
      encode: (v) => [for (final t in v) t.toJson()],
    );
    final all = q.data;
    final shown = useMemoized(
      () => [
        for (final t in all ?? const <TutorActivity>[])
          if ((!onlyFlagged.value || t.needsAttention) && (search.isEmpty || t.name.toLowerCase().contains(search) || t.email.toLowerCase().contains(search)))
            t,
      ],
      [all, onlyFlagged.value, search],
    );
    final flagged = useMemoized(() => (all ?? const <TutorActivity>[]).where((t) => t.needsAttention).length, [all]);

    Future<void> call(TutorActivity t) async {
      if (!await launchUrl(Uri(scheme: 'tel', path: t.phone))) toast.error('Could not start a call on this device');
    }

    Future<void> whatsapp(TutorActivity t) async {
      if (!await openWhatsApp(t.phone, 'Hello ${t.name}, this is SVR Tuition.')) toast.error('Could not open WhatsApp on this device');
    }

    void open(TutorActivity t) => showAppSheet<void>(
      context,
      title: t.name,
      subtitle: '$monthLabel ${month.value.year}',
      builder: (sheet) => TutorActivityDetail(
        tutor: t,
        monthLabel: monthLabel,
        onCall: () => call(t),
        onWhatsApp: () => whatsapp(t),
        onOpenBatch: (b) {
          Navigator.of(sheet).pop();
          context.push('/admin/attendance-register?batchId=${b.id}');
        },
      ),
    );

    final header = <Widget>[
      AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            AppSelect<ActivityMonth>(
              label: 'Month',
              value: month.value,
              onChanged: (v) => month.value = v,
              options: [for (final m in months) SelectOption(value: m, label: '${monthNames[m.month - 1]} ${m.year}')],
            ),
            AppInput(
              placeholder: 'Search tutor by name or email...',
              controller: searchCtl,
              left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
            ),
            Segmented<bool>(
              value: onlyFlagged.value,
              onChanged: (v) => onlyFlagged.value = v,
              options: [
                SegmentOption(value: false, label: 'All', count: all?.length),
                SegmentOption(value: true, label: 'Needs a look', count: all == null ? null : flagged),
              ],
            ),
          ],
        ),
      ),
      if (all != null && all.isNotEmpty) TutorActivitySummary(tutors: all),
    ];

    final Widget? placeholder = all == null
        ? (q.error != null ? ErrorState(error: q.error, onRetry: q.refetch) : const SkeletonList(count: 4, lines: 3))
        : shown.isEmpty
        ? EmptyState(
            title: all.isEmpty ? 'No tutors yet' : 'No tutor matches',
            description: all.isEmpty
                ? 'Add tutors from the Tutors tab to see their activity here.'
                : onlyFlagged.value && search.isEmpty
                ? 'Every tutor is up to date for $monthLabel.'
                : 'Try another name, or switch back to All.',
            icon: Icon(LucideIcons.userCog, size: 26, color: c.mutedForeground),
          )
        : null;

    // Tablets: two cards per row.
    final cols = layout.isTablet ? 2 : 1;
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Tutor activity'),
      body: AdminListView(
        header: header,
        placeholder: placeholder,
        onRefresh: q.refresh,
        gap: Spacing.md,
        itemCount: (shown.length / cols).ceil(),
        itemBuilder: (context, row) {
          Widget card(TutorActivity t) => TutorActivityCard(
            key: ValueKey(t.id),
            tutor: t,
            monthLabel: monthLabel,
            onOpen: () => open(t),
            onCall: () => call(t),
            onWhatsApp: () => whatsapp(t),
          );
          if (cols == 1) return card(shown[row]);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.md,
            children: [for (var i = row * cols; i < (row + 1) * cols; i++) Expanded(child: i < shown.length ? card(shown[i]) : const SizedBox.shrink())],
          );
        },
      ),
    );
  }
}

/// Centre-wide totals above the list.
class TutorActivitySummary extends StatelessWidget {
  final List<TutorActivity> tutors;
  const TutorActivitySummary({super.key, required this.tutors});

  @override
  Widget build(BuildContext context) {
    int sum(int Function(TutorActivity) f) => tutors.fold(0, (a, t) => a + f(t));
    final working = tutors.where((t) => t.lastActive != null).length;
    final missed = sum((t) => t.missedDays);
    final doubts = tutors.any((t) => t.doubtsAnswered != null);
    // A batch shared by two tutors shows in both rows: count each batch once here.
    final batches = {
      for (final t in tutors)
        for (final b in t.batches) b.id: b,
    };
    int each(int Function(TutorBatchActivity) f) => batches.values.fold(0, (a, b) => a + f(b));
    return StatGrid(
      gap: Spacing.sm,
      children: [
        StatTile(
          label: 'Tutors active',
          value: '$working/${tutors.length}',
          sub: 'Saved a register or graded',
          color: Palette.emerald[600],
          icon: Icon(LucideIcons.userCheck, size: 20, color: Palette.emerald[600]),
        ),
        StatTile(
          label: 'Registers saved',
          value: sum((t) => t.sheets),
          sub: 'Batch days marked',
          color: Palette.blue[600],
          icon: Icon(LucideIcons.clipboardCheck, size: 20, color: Palette.blue[600]),
        ),
        StatTile(
          label: 'Class days not marked',
          value: each((b) => b.missedDays),
          sub: missed == 0 ? 'Nothing missed' : 'Across all batches',
          color: missed == 0 ? Palette.emerald[600] : Palette.red[600],
          icon: Icon(LucideIcons.clipboardX, size: 20, color: missed == 0 ? Palette.emerald[600] : Palette.red[600]),
        ),
        StatTile(
          label: 'Waiting to be graded',
          value: each((b) => b.toGrade),
          sub: 'Homework and tests',
          color: Palette.amber[600],
          icon: Icon(LucideIcons.fileClock, size: 20, color: Palette.amber[600]),
        ),
        if (doubts)
          StatTile(
            label: 'Doubts still open',
            value: each((b) => b.openDoubts),
            sub: 'In all batches',
            color: Palette.teal[600],
            icon: Icon(LucideIcons.messageCircleQuestionMark, size: 20, color: Palette.teal[600]),
          ),
      ],
    );
  }
}

bool _has(String? s) => s != null && s.trim().isNotEmpty;

String _lastActive(TutorActivity t, String monthLabel) =>
    t.lastActive == null ? 'No activity in $monthLabel' : 'Last active ${formatRelativeTime(t.lastActive!)}';

/// Small "value over label" figure; [alert] tints it when the number needs a look.
class _Figure extends ConsumerWidget {
  final String label, value;
  final bool alert;
  const _Figure(this.label, this.value, {this.alert = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.sm, vertical: 6),
      decoration: BoxDecoration(
        color: alert ? Palette.red[500]!.withValues(alpha: 0.1) : c.surface,
        borderRadius: BorderRadius.circular(Radii.md),
        border: Border.all(color: alert ? Palette.red[500]!.withValues(alpha: 0.5) : c.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppText(
            value,
            variant: TextVariant.label,
            fontWeight: FontWeight.w800,
            color: alert ? Palette.red[600] : null,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          AppText(label, variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
        ],
      ),
    );
  }
}

/// Figures in equal columns: three across, two on narrow phones / large text.
class _FigureGrid extends StatelessWidget {
  final List<Widget> children;
  const _FigureGrid(this.children);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(1);
      final cols = (box.maxWidth / (96 * scale)).floor().clamp(1, 3);
      final w = (box.maxWidth - Spacing.sm * (cols - 1)) / cols;
      return Wrap(
        spacing: Spacing.sm,
        runSpacing: Spacing.sm,
        children: [for (final f in children) SizedBox(width: w, child: f)],
      );
    },
  );
}

/// One tutor in the list. Public so layout tests can pump it with fixed numbers.
class TutorActivityCard extends ConsumerWidget {
  final TutorActivity tutor;
  final String monthLabel;
  final VoidCallback onOpen, onCall, onWhatsApp;
  const TutorActivityCard({super.key, required this.tutor, required this.monthLabel, required this.onOpen, required this.onCall, required this.onWhatsApp});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final t = tutor;
    final saves = (t.qrSaves ?? 0) + (t.manualSaves ?? 0);
    return AppCard(
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.sm,
            children: [
              Avatar(name: t.name, email: t.email, size: 40),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText(t.name, variant: TextVariant.subheading, maxLines: 1, overflow: TextOverflow.ellipsis),
                    AppText(_lastActive(t, monthLabel), variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
                  ],
                ),
              ),
              if (!t.active)
                const AppBadge(label: 'Inactive', tone: BadgeTone.destructive)
              else if (t.needsAttention)
                const AppBadge(label: 'Needs a look', tone: BadgeTone.warning),
            ],
          ),
          _FigureGrid([
            _Figure('Batches', '${t.batches.length}'),
            _Figure('Students', '${t.students}'),
            _Figure('Registers saved', '${t.sheets}'),
            _Figure('Days not marked', '${t.missedDays}', alert: t.missedDays > 0),
            _Figure('To grade', '${t.toGrade}', alert: t.toGrade >= 10),
            _Figure('Homework · tests', '${t.homework} · ${t.tests}'),
            if (t.doubtsAnswered != null) _Figure('Doubts answered · open', '${t.doubtsAnswered} · ${t.openDoubts}', alert: t.openDoubts >= 5),
          ]),
          if (saves > 0) VerificationBar(label: 'Attendance saves', qr: t.qrSaves ?? 0, manual: t.manualSaves ?? 0),
          Row(
            spacing: Spacing.xs,
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: AppButton(
                    title: 'Details',
                    size: ButtonSize.sm,
                    variant: ButtonVariant.outline,
                    onPressed: onOpen,
                    icon: Icon(LucideIcons.listChecks, size: 15, color: c.foreground),
                  ),
                ),
              ),
              if (_has(t.phone)) ...[
                AppIconButton(
                  label: 'Call ${t.name}',
                  onPressed: onCall,
                  icon: Icon(LucideIcons.phone, size: 18, color: c.primary),
                ),
                AppIconButton(
                  label: 'WhatsApp ${t.name}',
                  onPressed: onWhatsApp,
                  icon: Icon(LucideIcons.messageCircle, size: 18, color: Palette.green[600]),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// Detail sheet body: every figure spelled out, then batch by batch.
class TutorActivityDetail extends ConsumerWidget {
  final TutorActivity tutor;
  final String monthLabel;
  final VoidCallback onCall, onWhatsApp;
  final ValueChanged<TutorBatchActivity> onOpenBatch;
  const TutorActivityDetail({
    super.key,
    required this.tutor,
    required this.monthLabel,
    required this.onCall,
    required this.onWhatsApp,
    required this.onOpenBatch,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final t = tutor;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppText(
          [if (t.email.isNotEmpty) t.email, if (_has(t.phone)) t.phone!, _lastActive(t, monthLabel)].join(' · '),
          variant: TextVariant.small,
          tone: TextTone.muted,
        ),
        if (_has(t.phone))
          Padding(
            padding: const EdgeInsets.only(top: Spacing.sm),
            child: Wrap(
              spacing: Spacing.sm,
              runSpacing: Spacing.sm,
              children: [
                AppButton(
                  title: 'Call',
                  size: ButtonSize.sm,
                  variant: ButtonVariant.outline,
                  onPressed: onCall,
                  icon: Icon(LucideIcons.phone, size: 15, color: c.primary),
                ),
                AppButton(
                  title: 'WhatsApp',
                  size: ButtonSize.sm,
                  variant: ButtonVariant.outline,
                  onPressed: onWhatsApp,
                  icon: Icon(LucideIcons.messageCircle, size: 15, color: Palette.green[600]),
                ),
              ],
            ),
          ),
        const SizedBox(height: Spacing.sm),
        KeyValue(label: 'Registers saved by this tutor', value: '${t.sheets}'),
        KeyValue(label: 'Class days with no register', value: '${t.missedDays}'),
        if (t.qrSaves != null) KeyValue(label: 'Saves with class QR / without', value: '${t.qrSaves} / ${t.manualSaves ?? 0}'),
        KeyValue(label: 'Homework set', value: '${t.homework}'),
        KeyValue(label: 'Tests and quizzes created', value: '${t.tests}'),
        KeyValue(label: 'Submissions waiting to be graded', value: '${t.toGrade}'),
        if (t.doubtsAnswered != null) ...[
          KeyValue(label: 'Doubts answered', value: '${t.doubtsAnswered}'),
          KeyValue(label: 'Doubts still open in their batches', value: '${t.openDoubts}'),
        ],
        Padding(
          padding: const EdgeInsets.only(top: Spacing.md, bottom: Spacing.xs),
          child: AppText('Batches (${t.batches.length})', variant: TextVariant.label),
        ),
        if (t.batches.isEmpty) const AppText('Not assigned to any active batch.', variant: TextVariant.small, tone: TextTone.muted),
        for (final b in t.batches)
          Semantics(
            key: ValueKey(b.id),
            button: true,
            label: 'Open the attendance register of ${b.name}',
            child: InkWell(
              onTap: () => onOpenBatch(b),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: kTouchTarget),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
                  child: Row(
                    spacing: Spacing.sm,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AppText(b.name, variant: TextVariant.label, maxLines: 2),
                            AppText(
                              [
                                '${b.students} student${b.students == 1 ? '' : 's'}',
                                b.sheets == 0 ? 'no register in $monthLabel' : '${b.sheets} day${b.sheets == 1 ? '' : 's'} marked',
                                if (b.missedDays > 0) '${b.missedDays} not marked',
                                if (b.toGrade > 0) '${b.toGrade} to grade',
                                if (b.openDoubts > 0) '${b.openDoubts} open doubt${b.openDoubts == 1 ? '' : 's'}',
                              ].join(' · '),
                              variant: TextVariant.small,
                              tone: b.missedDays > 0 || (b.sheets == 0 && b.students > 0) ? TextTone.destructive : TextTone.muted,
                            ),
                          ],
                        ),
                      ),
                      Icon(LucideIcons.chevronRight, size: 16, color: c.mutedForeground),
                    ],
                  ),
                ),
              ),
            ),
          ),
        const Padding(
          padding: EdgeInsets.only(top: Spacing.sm),
          child: AppText(
            'A class day is a day the centre took attendance on a weekday this batch met during the month. The grading backlog covers the last 120 days.',
            variant: TextVariant.small,
            tone: TextTone.muted,
          ),
        ),
      ],
    );
  }
}
